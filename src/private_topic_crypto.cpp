#include "private_topic_crypto.h"

#include <memory>

#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/rand.h>

namespace private_topic_crypto {

namespace {

using EvpPkeyPtr = std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)>;
using EvpPkeyCtxPtr = std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)>;
using EvpCipherCtxPtr = std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)>;

EvpPkeyPtr makePkey(EVP_PKEY *p) { return EvpPkeyPtr(p, EVP_PKEY_free); }
EvpPkeyCtxPtr makePkeyCtx(EVP_PKEY_CTX *p) { return EvpPkeyCtxPtr(p, EVP_PKEY_CTX_free); }
EvpCipherCtxPtr makeCipherCtx(EVP_CIPHER_CTX *p) { return EvpCipherCtxPtr(p, EVP_CIPHER_CTX_free); }

// HKDF-SHA256 (RFC 5869), Expand-only output truncated to 32 bytes -- the
// only size this module ever needs (a single AES-256 key). `info` binds the
// derived key to its purpose so the same ECDH secret can't be replayed
// across different uses.
QByteArray hkdfSha256(const QByteArray &ikm, const QByteArray &salt,
                       const QByteArray &info) {
  unsigned char prk[EVP_MAX_MD_SIZE];
  unsigned int prkLen = 0;
  // Extract: PRK = HMAC-SHA256(salt, IKM)
  if (!HMAC(EVP_sha256(),
            reinterpret_cast<const unsigned char *>(salt.constData()),
            salt.size(),
            reinterpret_cast<const unsigned char *>(ikm.constData()),
            ikm.size(), prk, &prkLen))
    return QByteArray();

  // Expand: T(1) = HMAC-SHA256(PRK, info || 0x01) -- exactly 32 bytes of
  // output needed, so a single round suffices.
  QByteArray t1Input = info;
  t1Input.append(char(0x01));
  unsigned char okm[EVP_MAX_MD_SIZE];
  unsigned int okmLen = 0;
  if (!HMAC(EVP_sha256(), prk, prkLen,
            reinterpret_cast<const unsigned char *>(t1Input.constData()),
            t1Input.size(), okm, &okmLen))
    return QByteArray();

  return QByteArray(reinterpret_cast<const char *>(okm), kAeadKeyBytes);
}

// Derives the AEAD key two parties agree on: ECDH(myPriv, peerPub), then
// HKDF-bound to a fixed label so this key is never reused for anything else.
QByteArray deriveSealKey(const QByteArray &myPrivateKey,
                         const QByteArray &peerPublicKey) {
  const QByteArray shared = x25519SharedSecret(myPrivateKey, peerPublicKey);
  if (shared.isEmpty())
    return QByteArray();
  return hkdfSha256(shared, QByteArray(), QByteArrayLiteral("logos_forum/sealed_box/v1"));
}

} // namespace

X25519KeyPair generateX25519KeyPair() {
  X25519KeyPair result;
  auto ctx = makePkeyCtx(EVP_PKEY_CTX_new_id(EVP_PKEY_X25519, nullptr));
  if (!ctx || EVP_PKEY_keygen_init(ctx.get()) <= 0)
    return result;
  EVP_PKEY *raw = nullptr;
  if (EVP_PKEY_keygen(ctx.get(), &raw) <= 0)
    return result;
  auto pkey = makePkey(raw);

  unsigned char pub[kX25519KeyBytes];
  unsigned char priv[kX25519KeyBytes];
  size_t pubLen = sizeof(pub);
  size_t privLen = sizeof(priv);
  if (EVP_PKEY_get_raw_public_key(pkey.get(), pub, &pubLen) <= 0 ||
      EVP_PKEY_get_raw_private_key(pkey.get(), priv, &privLen) <= 0)
    return result;

  result.publicKey = QByteArray(reinterpret_cast<const char *>(pub), int(pubLen));
  result.privateKey = QByteArray(reinterpret_cast<const char *>(priv), int(privLen));
  return result;
}

QByteArray x25519SharedSecret(const QByteArray &privateKey,
                               const QByteArray &peerPublicKey) {
  if (privateKey.size() != kX25519KeyBytes || peerPublicKey.size() != kX25519KeyBytes)
    return QByteArray();

  auto priv = makePkey(EVP_PKEY_new_raw_private_key(
      EVP_PKEY_X25519, nullptr,
      reinterpret_cast<const unsigned char *>(privateKey.constData()),
      privateKey.size()));
  auto peer = makePkey(EVP_PKEY_new_raw_public_key(
      EVP_PKEY_X25519, nullptr,
      reinterpret_cast<const unsigned char *>(peerPublicKey.constData()),
      peerPublicKey.size()));
  if (!priv || !peer)
    return QByteArray();

  auto ctx = makePkeyCtx(EVP_PKEY_CTX_new(priv.get(), nullptr));
  if (!ctx || EVP_PKEY_derive_init(ctx.get()) <= 0 ||
      EVP_PKEY_derive_set_peer(ctx.get(), peer.get()) <= 0)
    return QByteArray();

  size_t secretLen = 0;
  if (EVP_PKEY_derive(ctx.get(), nullptr, &secretLen) <= 0 ||
      secretLen != kX25519KeyBytes)
    return QByteArray();

  unsigned char secret[kX25519KeyBytes];
  if (EVP_PKEY_derive(ctx.get(), secret, &secretLen) <= 0)
    return QByteArray();

  return QByteArray(reinterpret_cast<const char *>(secret), int(secretLen));
}

QByteArray aeadEncrypt(const QByteArray &key, const QByteArray &plaintext,
                       const QByteArray &aad) {
  if (key.size() != kAeadKeyBytes)
    return QByteArray();

  QByteArray nonce(kAeadNonceBytes, Qt::Uninitialized);
  if (RAND_bytes(reinterpret_cast<unsigned char *>(nonce.data()), nonce.size()) != 1)
    return QByteArray();

  auto ctx = makeCipherCtx(EVP_CIPHER_CTX_new());
  if (!ctx)
    return QByteArray();

  if (EVP_EncryptInit_ex(ctx.get(), EVP_aes_256_gcm(), nullptr, nullptr, nullptr) <= 0)
    return QByteArray();
  if (EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_SET_IVLEN, kAeadNonceBytes, nullptr) <= 0)
    return QByteArray();
  if (EVP_EncryptInit_ex(
          ctx.get(), nullptr, nullptr,
          reinterpret_cast<const unsigned char *>(key.constData()),
          reinterpret_cast<const unsigned char *>(nonce.constData())) <= 0)
    return QByteArray();

  int outLen = 0;
  if (!aad.isEmpty() &&
      EVP_EncryptUpdate(ctx.get(), nullptr, &outLen,
                         reinterpret_cast<const unsigned char *>(aad.constData()),
                         aad.size()) <= 0)
    return QByteArray();

  QByteArray ciphertext(plaintext.size(), Qt::Uninitialized);
  int ciphertextLen = 0;
  if (EVP_EncryptUpdate(
          ctx.get(), reinterpret_cast<unsigned char *>(ciphertext.data()), &outLen,
          reinterpret_cast<const unsigned char *>(plaintext.constData()),
          plaintext.size()) <= 0)
    return QByteArray();
  ciphertextLen = outLen;

  if (EVP_EncryptFinal_ex(
          ctx.get(), reinterpret_cast<unsigned char *>(ciphertext.data()) + ciphertextLen,
          &outLen) <= 0)
    return QByteArray();
  ciphertextLen += outLen;
  ciphertext.resize(ciphertextLen);

  QByteArray tag(kAeadTagBytes, Qt::Uninitialized);
  if (EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_GET_TAG, kAeadTagBytes,
                          tag.data()) <= 0)
    return QByteArray();

  return nonce + ciphertext + tag;
}

bool aeadDecrypt(const QByteArray &key, const QByteArray &sealed,
                  QByteArray &outPlaintext, const QByteArray &aad) {
  outPlaintext.clear();
  if (key.size() != kAeadKeyBytes ||
      sealed.size() < kAeadNonceBytes + kAeadTagBytes)
    return false;

  const QByteArray nonce = sealed.left(kAeadNonceBytes);
  const QByteArray tag = sealed.right(kAeadTagBytes);
  const QByteArray ciphertext =
      sealed.mid(kAeadNonceBytes, sealed.size() - kAeadNonceBytes - kAeadTagBytes);

  auto ctx = makeCipherCtx(EVP_CIPHER_CTX_new());
  if (!ctx)
    return false;

  if (EVP_DecryptInit_ex(ctx.get(), EVP_aes_256_gcm(), nullptr, nullptr, nullptr) <= 0)
    return false;
  if (EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_SET_IVLEN, kAeadNonceBytes, nullptr) <= 0)
    return false;
  if (EVP_DecryptInit_ex(
          ctx.get(), nullptr, nullptr,
          reinterpret_cast<const unsigned char *>(key.constData()),
          reinterpret_cast<const unsigned char *>(nonce.constData())) <= 0)
    return false;

  int outLen = 0;
  if (!aad.isEmpty() &&
      EVP_DecryptUpdate(ctx.get(), nullptr, &outLen,
                         reinterpret_cast<const unsigned char *>(aad.constData()),
                         aad.size()) <= 0)
    return false;

  QByteArray plaintext(ciphertext.size(), Qt::Uninitialized);
  int plaintextLen = 0;
  if (EVP_DecryptUpdate(
          ctx.get(), reinterpret_cast<unsigned char *>(plaintext.data()), &outLen,
          reinterpret_cast<const unsigned char *>(ciphertext.constData()),
          ciphertext.size()) <= 0)
    return false;
  plaintextLen = outLen;

  if (EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_SET_TAG, kAeadTagBytes,
                          const_cast<char *>(tag.constData())) <= 0)
    return false;

  // EVP_DecryptFinal_ex returning <= 0 means the tag didn't verify -- wrong
  // key or tampered ciphertext. Must not surface any plaintext in that case.
  if (EVP_DecryptFinal_ex(
          ctx.get(), reinterpret_cast<unsigned char *>(plaintext.data()) + plaintextLen,
          &outLen) <= 0)
    return false;
  plaintextLen += outLen;
  plaintext.resize(plaintextLen);

  outPlaintext = plaintext;
  return true;
}

QByteArray sealedBoxSeal(const QByteArray &plaintext,
                          const QByteArray &recipientPublicKey) {
  if (recipientPublicKey.size() != kX25519KeyBytes)
    return QByteArray();

  const X25519KeyPair ephemeral = generateX25519KeyPair();
  if (ephemeral.publicKey.isEmpty())
    return QByteArray();

  const QByteArray key = deriveSealKey(ephemeral.privateKey, recipientPublicKey);
  if (key.isEmpty())
    return QByteArray();

  const QByteArray sealed = aeadEncrypt(key, plaintext);
  if (sealed.isEmpty() && !plaintext.isEmpty())
    return QByteArray();

  return ephemeral.publicKey + sealed;
}

bool sealedBoxOpen(const QByteArray &sealed, const QByteArray &privateKey,
                    QByteArray &outPlaintext) {
  outPlaintext.clear();
  if (sealed.size() < kX25519KeyBytes + kAeadNonceBytes + kAeadTagBytes)
    return false;

  const QByteArray ephemeralPublicKey = sealed.left(kX25519KeyBytes);
  const QByteArray aeadBlob = sealed.mid(kX25519KeyBytes);

  const QByteArray key = deriveSealKey(privateKey, ephemeralPublicKey);
  if (key.isEmpty())
    return false;

  return aeadDecrypt(key, aeadBlob, outPlaintext);
}

QByteArray generateSymmetricKey() {
  QByteArray key(kAeadKeyBytes, Qt::Uninitialized);
  if (RAND_bytes(reinterpret_cast<unsigned char *>(key.data()), key.size()) != 1)
    return QByteArray();
  return key;
}

} // namespace private_topic_crypto
