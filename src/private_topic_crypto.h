#pragma once

#include <QByteArray>
#include <QPair>

/**
 * @brief X25519 key generation + "sealed box" envelope encryption for private
 * topics (see FURPS.md's Private Topics design).
 *
 * keystore_signer (this app's only key-management module) exposes signing
 * only — createKey/publicKey/sign/listKeys/deleteKey, no ECDH or decrypt (see
 * its .lidl) — so encryption keys are generated and held directly by this
 * module, not isolated through keystore_signer. This is a deliberate,
 * different trust boundary from the signed-posting identity: the raw X25519
 * private key lives in this process/this module's own storage.
 *
 * The "sealed box" construction (same shape as libsodium's
 * crypto_box_seal/_open, reimplemented here on OpenSSL's EVP_PKEY_X25519
 * since libsodium isn't already in this build's dependency graph): the
 * sender generates a one-time ephemeral X25519 keypair, ECDH's it against the
 * recipient's long-term public key, derives an AEAD key via HKDF-SHA256, and
 * seals the plaintext. The recipient re-derives the same shared secret from
 * their own private key and the embedded ephemeral public key (ECDH is
 * symmetric). No sender authentication is implied or needed here — the
 * forum's existing signing layer covers "who posted this", independent of
 * "who can read this".
 */
namespace private_topic_crypto {

constexpr int kX25519KeyBytes = 32;
constexpr int kAeadKeyBytes = 32;    // AES-256-GCM key
constexpr int kAeadNonceBytes = 12;  // GCM standard nonce size
constexpr int kAeadTagBytes = 16;    // GCM standard tag size

struct X25519KeyPair {
  QByteArray publicKey;   // 32 raw bytes
  QByteArray privateKey;  // 32 raw bytes
};

/// Generates a fresh X25519 keypair. Returns an empty keypair (both fields
/// empty) on failure (OpenSSL error) -- callers must check before persisting.
X25519KeyPair generateX25519KeyPair();

/// Raw X25519 ECDH: produces the 32-byte shared secret for (privateKey,
/// peerPublicKey). Not used directly as a key -- see sealedBoxSeal/Open,
/// which run it through HKDF first. Returns empty on failure.
QByteArray x25519SharedSecret(const QByteArray &privateKey,
                               const QByteArray &peerPublicKey);

/// Seals `plaintext` to `recipientPublicKey` (a 32-byte X25519 public key).
/// Returns a single self-contained blob: ephemeralPublicKey(32) || nonce(12)
/// || ciphertext || tag(16). Empty QByteArray on failure.
QByteArray sealedBoxSeal(const QByteArray &plaintext,
                          const QByteArray &recipientPublicKey);

/// Opens a blob produced by sealedBoxSeal using the recipient's own private
/// key. Returns false (and clears outPlaintext) if the blob is malformed or
/// the AEAD tag doesn't verify (wrong key, or tampered ciphertext).
bool sealedBoxOpen(const QByteArray &sealed, const QByteArray &privateKey,
                    QByteArray &outPlaintext);

/// AES-256-GCM encrypt under a key already derived elsewhere (used for the
/// topic-key-encrypted post bodies, where the key is the topic's own shared
/// symmetric key, not derived per-recipient). Returns nonce(12) ||
/// ciphertext || tag(16). Empty on failure.
QByteArray aeadEncrypt(const QByteArray &key, const QByteArray &plaintext,
                       const QByteArray &aad = QByteArray());

/// Inverse of aeadEncrypt. Returns false on a bad key/tampered ciphertext.
bool aeadDecrypt(const QByteArray &key, const QByteArray &sealed,
                  QByteArray &outPlaintext,
                  const QByteArray &aad = QByteArray());

/// A fresh random 256-bit symmetric key, for a new private topic's topic key.
QByteArray generateSymmetricKey();

} // namespace private_topic_crypto
