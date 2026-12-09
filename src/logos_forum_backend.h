#pragma once

#include <memory>

#include <QHash>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVector>

#include "cloud_data_core/engine.h"
#include "delivery_module_transport.h"
#include "forum_message.h"
#include "logos_ui_plugin_context.h"
#include "private_topic_crypto.h"
#include "rep_logos_forum_source.h"
#include "storage_module_blob_store.h"

/**
 * @brief UI backend for Logos Forum (universal authoring model).
 *
 * Posts live in a local-first CRDT store: `cloud_data_core::CloudDataEngine`
 * (vendored under lib/, from cloud-data-module) owns an embedded SQLite
 * database, merges concurrent writes, and syncs over `delivery_module`.
 * This backend supplies the two adapters that engine needs
 * (`DeliveryModuleTransport`, `StorageModuleBlobStore`) and translates between
 * its documents and the view's signals:
 *
 *   - `createTopic` / `replyToTopic` sign the post (unless posted
 *     `anonymous`), then `put()` it into the `kTopicsCollection` /
 *     `kRepliesCollection` collection. The write lands locally first and
 *     broadcasts second, so a post survives a restart even if it never
 *     reaches the network.
 *   - every materialized change — a local `put`, a merged remote op, or a row
 *     replayed from disk at startup — arrives on one path
 *     (`handleDocumentChanged`) and fans out to the `topicReceived` /
 *     `replyReceived` signals the QML view threads into a forum.
 *   - `loadBacklog()` hands the view everything the store already holds, which
 *     is what makes the forum survive open/close. The view pulls it once its
 *     replica is up, because a signal emitted during bootstrap would reach no
 *     replica at all (see the .rep).
 *
 * The engine is what persists; `storage_module` only backs its optional
 * snapshot bridge, which stays inert unless the user has a storage node up.
 *
 * You write only this class and the `.rep` view contract. The `*Plugin` /
 * `*Interface` classes, `Q_PLUGIN_METADATA`, `initLogos` and QtRO registration
 * are generated around it.
 *
 * It derives:
 *   - `LogosForumSimpleSource` — generated from logos_forum.rep; implement
 *     its slots and feed its PROPs (e.g. `setStatus(...)`), which auto-sync to
 *     every QML replica.
 *   - `LogosUiPluginContext` — gives `onContextReady()` plus `modules()`, the
 *     Qt-typed caller and event subscriptions for the `delivery_module` and
 *     `keystore_signer` dependencies declared in metadata.json.
 *
 * Posts are signed under one of this install's accounts: loadAccounts() opens
 * (or, on first run, mints) a set of keystore_signer keys on bootstrap and
 * selects one, and publish() signs every outgoing message with the selected
 * key before sending. The view can create, switch, rename and delete accounts
 * through the .rep slots. See loadAccounts()'s doc comment for the on-disk
 * layout and its known limitations.
 *
 * The C++ backend runs in its own isolated `ui-host` process; lifecycle hooks
 * and delivery events log to `std::cerr`, visible in the host's stderr stream.
 */
class LogosForumBackend : public LogosForumSimpleSource,
                            public LogosUiPluginContext {
public:
  LogosForumBackend();
  ~LogosForumBackend() override;

  // .rep SLOTs — broadcast a new forum topic / a reply on the shared topic.
  // `alias` is an optional display label independent of the signing identity;
  // `anonymous` posts with no signer at all (empty author/sig). Each returns
  // an empty string on success, or an error description.
  QString createTopic(QString title, QString body, QString alias,
                       bool anonymous) override;
  QString replyToTopic(QString topicId, QString body, QString alias,
                        bool anonymous) override;

  // Private (group-encrypted) topics — see logos_forum.rep and
  // private_topic_crypto.h for the scheme.
  QString createPrivateTopic(QString title, QString body,
                              QStringList memberEncPublicKeys, QString alias,
                              bool anonymous) override;
  QString inviteToPrivateTopic(QString topicId,
                                QString memberEncPublicKey) override;

  // Locally restore a placeholder topic from its (hash-verified) title. See the
  // .rep contract. Returns "" on success, or an error description.
  QString reconstructTopic(QString topicId, QString title) override;

  // Every post the local store already holds, as the JSON array documented in
  // the .rep. Pulled by the view once its replica is up — see the .rep's
  // doc comment for why this is a slot and not a burst of startup signals.
  QString loadBacklog() override;

  // A message's local lifecycle timeline. See the .rep's doc comment.
  QString loadHistory(QString messageId) override;

  // .rep SLOTs — account management. Each returns "" on success or an error
  // description, and routes every state change through publishAccountState()
  // so myAddress / myLabel / accountsJson can never drift apart.
  //
  // createAccount mints a key under m_credential and selects it (an empty
  // label becomes "Account N"); selectAccount switches which key signs from
  // here on; renameAccount touches only app-side metadata; deleteAccount
  // destroys the key irreversibly, refuses the last remaining account, and
  // re-selects another if it removed the selected one.
  QString createAccount(QString label) override;
  QString selectAccount(QString keyId) override;
  QString renameAccount(QString keyId, QString label) override;
  QString deleteAccount(QString keyId) override;

protected:
  // The backend's "start": fired once after the context is wired (so modules()
  // is live). Schedules bootstrap() off the return path.
  void onContextReady() override;

private:
  // Wires delivery_module events, then createNode + subscribe + start.
  // Deferred off onContextReady() because node creation is synchronous and can
  // block briefly — returning promptly lets the QML replica reach Valid sooner.
  void bootstrap();

  // Subscribe to kTopic and flip nodeReady. Retries itself on failure (up to
  // kMaxSubscribeAttempts) — a subscribe that fails once used to leave the app
  // permanently unable to receive, with composing disabled and no way back
  // short of a restart.
  //
  // Called before start(), and again from nodeStarted if that first attempt
  // didn't take. Idempotent: several paths into it can legitimately land.
  void subscribeToForum();

  // Re-derive the status PROP from the last connectionStateChanged value. A
  // no-op until subscribeToForum() succeeds, since bootstrap's own progress
  // messages own the status until then.
  void refreshStatus();

  // Resolve one of our own sends: map a delivery_module requestId back to the
  // ForumMessage id it was for and report `state` ("propagated" / "sent" /
  // "failed") to the view. Ignores request ids we don't know — delivery_module
  // is shared, so other apps' sends surface here too.
  void settleSend(const QString &requestId, const QString &state,
                  const QString &detail);

  // Opens (or, on first run, mints) this install's accounts and selects one.
  // Fills m_credential / m_accounts / m_keyId and publishes the account PROPs.
  //
  // Layout under identityDir() (an app-private dir this plugin picks itself —
  // ui_qml plugins get no host-provisioned instancePersistencePath, unlike
  // core modules; keystore-signer-module's own key storage lives in *its*
  // instancePersistencePath, not here):
  //   keystore_signer_credential — 256-bit bearer secret, generated on first run, hex on disk
  //   accounts.json              — { version, selected, accounts[{keyId,label,createdAt}] }
  //   key_id                     — legacy single-identity file, read once to
  //                                migrate a pre-accounts install, then ignored
  //
  // Every account is a key under the *one* credential, so the keystore itself
  // enumerates them: listKeys() is the source of truth for which accounts
  // exist, and accounts.json only adds the labels and the selection. That
  // makes reconciliation the load path's main job — accounts.json can name
  // keys the keystore has never seen (a Basecamp --user-dir whose module_data
  // is new), and the keystore can hold keys accounts.json has lost. Dropping
  // the former beats keeping identities whose every publish() would fail to
  // sign; adopting the latter beats minting duplicates beside them. Losing an
  // account label is recoverable; losing the key is not, so reconciliation
  // never deletes keys.
  //
  // The credential is not a user secret — there is no login — it only exists
  // because keystore-signer-module partitions key namespaces by caller secret.
  // Storing it next to the keystore it isolates protects against nothing; it's
  // structural plumbing for per-caller isolation, not a security boundary.
  // Holding several accounts under it does not change that: they share one
  // namespace and one plaintext credential, so they are separate *identities*,
  // not separate security domains. A real secret-at-rest story (OS keychain,
  // user passphrase, etc.) is a follow-up if this ever needs to resist a local
  // attacker.
  void loadAccounts();

  // Read-or-mint the bearer credential (m_credential). Returns false if it
  // could not be established, in which case no account work can proceed.
  bool ensureCredential();

  // Mint a fresh keystore_signer key and append it to m_accounts as `label`.
  // Returns "" on success (with *outKeyId set), else an error description.
  QString mintAccount(const QString &label, QString *outKeyId);

  // Persist m_accounts + the selection to accounts.json. Returns false on a
  // write failure (the in-memory state stands, so the session keeps working).
  bool saveAccounts();

  // Set m_keyId from the selection and push myAddress / myLabel / accountsJson
  // to the view. The single point that writes those three PROPs.
  void publishAccountState();

  // Index of `keyId` in m_accounts, or -1. Accounts are few, so linear is fine.
  int indexOfAccount(const QString &keyId) const;

  // An unused "Account N" label, N counting up from m_accounts.size() + 1.
  QString defaultAccountLabel() const;

  // This app's private data directory (not shared with other Logos modules),
  // scoped to the Basecamp data tree (LOGOS_USER_DIR) when there is one so the
  // accounts track the keystore_signer instance that holds their keys.
  QString identityDir() const;

  // Sign `msg` with the selected account (setting its author/sig fields) and
  // put() it into its collection. Returns "" on success, or an error string;
  // fails if no account is ready yet (see loadAccounts()). No local echo is
  // needed any more — put() reports the write back through
  // handleDocumentChanged() before it returns. If `anonymous` is true, no
  // signing happens at all: author/sig are left empty and readiness doesn't
  // depend on an account existing. `isPrivate`/`wrapsBase64` are only set by
  // createPrivateTopic (a reply to an already-private topic still goes
  // through here with isPrivate=true but an empty wraps list — see
  // replyToTopic). When isPrivate, msg.title/msg.body must already be
  // ciphertext (base64) by the time they reach here — publish() signs and
  // stores whatever bytes it's given, it doesn't do the encrypting itself.
  QString publish(ForumMessage msg, bool anonymous, bool isPrivate = false,
                  const QStringList &wrapsBase64 = QStringList());

  // Trial-decrypts `wraps` (each a base64 sealed box) against every account's
  // encryption private key this install holds, stopping at the first that
  // opens. Returns true (and sets *outTopicKey) iff we hold a wrap — i.e. iff
  // this install is a member of the private topic that produced `wraps`.
  bool tryUnlockPrivateTopic(const QStringList &wraps,
                              QByteArray *outTopicKey) const;

  // Encryption-key half of account bookkeeping, parallel to the signing-key
  // helpers above: generates an X25519 keypair in mintAccount() (persisted in
  // accounts.json alongside the keystore_signer key id — see Account), and
  // publishAccountState() publishes the selected one as myEncPublicKey.
  // There is no keystore_signer-backed equivalent: that module has no
  // ECDH/decrypt primitive (see private_topic_crypto.h), so this key pair's
  // private half is held directly in m_accounts, in plaintext on disk, same
  // security posture as m_credential today.
  QByteArray selectedEncPrivateKey() const;

  // Persisted cache of private topics this install can currently read:
  // topicId -> topic symmetric key, populated by tryUnlockPrivateTopic() the
  // first time a wrap for us is found (on receipt or at creation) so later
  // restarts don't need to re-trial-decrypt. Loaded/saved alongside accounts.
  bool loadPrivateTopicKeys();
  bool savePrivateTopicKeys() const;

  // Build the adapters and the engine, open the local store, and replay what
  // it already holds. Returns false if the store could not be opened, in which
  // case composing stays disabled. Called once from bootstrap().
  bool openEngine();

  // The engine's single report of a materialized document change, whatever
  // caused it (local put, merged remote op, or startup replay). Decodes the
  // document and fans it out to topicReceived / replyReceived.
  void handleDocumentChanged(const std::string &collectionId,
                             const std::string &docId, const std::string &json);

  // Record which of our posts a delivery request id belongs to, by decoding
  // the op the transport just published. Feeds settleSend().
  void notePublished(const std::string &requestId,
                     const std::vector<uint8_t> &payload);

  // Fan a decoded message out to the matching .rep signal (topicReceived for a
  // topic, replyReceived for a reply). `timestamp` is ns since the Unix epoch.
  // `isPrivate`/`locked` only affect the topicReceived path -- see the .rep.
  void emitForumMessage(const ForumMessage &msg, qint64 timestamp,
                        bool isPrivate = false, bool locked = false);

  // Resolves a private topic's title/body in place: on success (we hold a
  // wrap, cached or found in `wrapsBase64`) they become plaintext and
  // *locked is set false; otherwise both are cleared and *locked is set
  // true. Always adds topicId to m_knownPrivateTopics. Shared by
  // handleDocumentChanged (live) and loadBacklog (restore on restart) so the
  // unlock/decrypt logic exists in exactly one place.
  void resolvePrivateTopic(const QString &topicId, const QStringList &wrapsBase64,
                           QString *title, QString *body, bool *locked);

  // Decrypts a reply's body against its topic's cached key, if this install
  // has it; clears *body otherwise (the reply is as locked as its topic --
  // see the .rep's replyReceived doc comment, there is no separate signal
  // field for it).
  void resolvePrivateReply(const QString &topicId, QString *body);

  // LIP-23 content-topic app segment, and the two collections every post
  // belongs to. The engine derives the actual topics from these
  // (`/logos-forum/1/<collection>/proto`, unbucketed — see kBucketBytes),
  // so every instance of the app shares one forum.
  static const char kAppName[];
  static const char kTopicsCollection[];
  static const char kRepliesCollection[];

  // One content topic per collection rather than the engine's default 256
  // hash buckets: a forum wants every post in a collection, including ones
  // from peers it has never heard of, which a per-doc bucket cannot deliver.
  // See cloud_data_core::sync_engine::contentTopicForDoc.
  static constexpr int kBucketBytes = 0;

  // One signing identity: a keystore_signer key id plus the app-side metadata
  // the keystore doesn't hold. `label` is a display name the user can change;
  // `createdAt` is ms since the Unix epoch, kept so adopted keys of unknown age
  // still sort stably.
  struct Account {
    QString keyId;
    QString label;
    qint64 createdAt = 0;
    // X25519 encryption keypair for private topics -- see
    // selectedEncPrivateKey()'s doc comment for why this lives here rather
    // than in keystore_signer. Backfilled in loadAccounts() for any account
    // persisted before this field existed (encPublicKey empty on load), so
    // every account ends up with one without a separate migration step.
    QByteArray encPublicKey;
    QByteArray encPrivateKey;
  };

  // Every account this install holds, oldest first. Empty until loadAccounts()
  // completes (and, if the keystore is unreachable, after it too).
  QVector<Account> m_accounts;

  // The selected account's key id (hex-encoded) — the key publish() signs with.
  // Empty until an account is ready; publish() gates on this the same way it
  // gates on nodeReady(). Always equal to m_accounts[i].keyId for some i, or
  // empty; publishAccountState() is what maintains that. Mirrored to the view
  // as the myAddress PROP.
  QString m_keyId;

  // True once subscribe(kTopic) has succeeded. Guards the several paths into
  // subscribeToForum() against each other, and gates refreshStatus().
  bool m_subscribed = false;

  // How many times subscribeToForum() has asked delivery_module to subscribe.
  // Bounds the retry so a genuinely broken node doesn't retry forever.
  int m_subscribeAttempts = 0;

  // The last connectionStateChanged value (Connected / PartiallyConnected /
  // Disconnected), or empty before the first one arrives. The only honest
  // account of connectivity this app gets — a successful local subscribe says
  // nothing about whether any peer will ever relay to us.
  QString m_connectionState;

  // Private topics this install can currently read: topicId -> topic
  // symmetric key (32 raw bytes). Populated by tryUnlockPrivateTopic()
  // whenever a wrap addressed to one of our accounts is found, whether at
  // creation (immediately) or on receipt (once, then cached). A private
  // topic/reply we have no entry for here is "locked" -- see the .rep.
  QHash<QString, QByteArray> m_privateTopicKeys;

  // Every topicId we've ever seen marked private=true, whether or not we
  // hold a wrap for it. Lets replyToTopic() refuse a plaintext reply to a
  // *locked* private topic instead of silently falling back to treating an
  // unrecognized topicId as public -- see its doc comment.
  QSet<QString> m_knownPrivateTopics;

  // Our in-flight sends: delivery_module requestId -> ForumMessage id. Entries
  // live from the send until the network validates or rejects the message
  // (settleSend()); "propagated" is a waypoint and keeps the entry.
  QHash<QString, QString> m_pendingSends;

  // The local-first store and its two module adapters. Declared in this order
  // so the engine (which holds references to both) is destroyed first.
  std::unique_ptr<DeliveryModuleTransport> m_transport;
  std::unique_ptr<StorageModuleBlobStore> m_blobStore;
  std::unique_ptr<cloud_data_core::CloudDataEngine> m_engine;

  // This install's keystore-signer-module credential (256-bit bearer secret),
  // kept in memory so publish() can pass it to the signing call directly.
  // Enables per-caller key isolation in keystore-signer-module; every account
  // is a key within this one credential's namespace.
  QByteArray m_credential;
};
