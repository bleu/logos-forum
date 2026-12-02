# Solution: LP-0026 — Logos Forum

**Submitted by:** TBD

> **Draft — in progress.** This is maintained alongside development, not written
> after the fact. Checkboxes and claims reflect what has actually been verified
> at each point; see the [issue tracker](https://github.com/lgahdl/logos-forum/issues)
> for current status.

## Summary

Logos Forum is a Basecamp `ui_qml` module for topic/reply forum discussion over
the Logos stack, with three selectable posting identities per post (signed
account, free-text alias, or fully anonymous) so a user can choose how much of
themselves to attach to any given post — directly addressing LP-0026's
privacy-under-discussion goal without forcing a single identity model on every
user. Beyond the RFP's base scope, it also supports private, group-encrypted
topics (X25519 envelope encryption — see Private Topics below), built at the
user's request beyond what the RFP requires.

## Repository

- **Repo:** <https://github.com/lgahdl/logos-forum>

## Approach

Forked [jzaki/forum-sample-app](https://github.com/jzaki/forum-sample-app) (the
RFP's own reference example) rather than starting from zero: it already
implements the hard, non-obvious parts correctly — a local-first CRDT store
(`cloud_data_core`) synced over `delivery_module`, content-addressed topic ids
(hash of the title, so a reply that outruns its topic can be reconciled once
the title is known), per-post delivery-state tracking, and multi-account
signing identities via `keystore_signer`. Reinventing that would have spent the
whole budget re-deriving decisions the example had already made and documented.

Two deliberate departures from the fork:

1. **UI: HTML/JS/CSS in a QtWebView, not native QML.** The sample's UI is a
   hand-built QML master-detail view. We instead host a single self-contained
   HTML page in a `QtWebView` (`src/qml/WebResources.js`), with the QML layer
   reduced to a pure bridge (forward backend PROPs/SIGNALs to the page; drain
   an action queue from the page back into backend SLOT calls — QtWebView has
   no `QWebChannel`, so this mirrors `logos-co/logos-webview-app`'s drain-pump
   pattern). Rejected alternative: keep the native QML UI — it works, but
   iterating on layout/interaction polish in QML is slower, and the RFP
   explicitly scores on "feel/polish" and coherent navigation, which is a
   better fit for ordinary web UI tooling.
2. **Identity: alias and anonymous posting modes, on top of the fork's accounts.**
   The fork already covers "unique id" (a signed account) and manual identity
   rotation (switch/delete accounts). It had no way to post without a signing
   key at all. Added `alias` (a free-text label, not bound to any key) and
   `anonymous` (no author, no alias, no signature) as explicit per-post choices
   in the message envelope, `.rep` contract, and backend — see
   `src/forum_message.h`, `src/logos_forum.rep`, `src/logos_forum_backend.cpp`.

### Why the Logos stack

A forum for discussion people are afraid to have in the open needs: (a) no
single server that can be subpoenaed, pressured, or simply taken down to erase
a conversation, and (b) no central identity system that a host operator could
be compelled to deanonymize. `delivery_module` (Waku-based pub/sub messaging)
gives (a) — posts propagate peer-to-peer over content topics, with no forum
server in the loop at all. `keystore_signer`'s per-caller key isolation plus
the alias/anonymous modes give (b) — a user's identity is whatever they choose
it to be per post, not an account a platform operator controls. A centralized
alternative (even a well-run one) reintroduces exactly the single point of
legal/technical pressure this RFP's motivation section is about.

### What was tried and didn't fit

Considered keeping `example_forum`'s exact LIP-23 content-topic app-name
(`"example-forum"`) to minimize the diff. Rejected: that would make our forum
share a network topic with every other deployment of the unmodified sample
app, mixing unrelated traffic. Changed to `"logos-forum"`
(`src/logos_forum_backend.cpp`'s `kAppName`).

## Private Topics (beyond RFP scope)

Added at the user's request, beyond what LP-0026 requires (it lists
group-encrypted posts as an optional V2 feature, not base scope).

**Why not keystore_signer:** it's the only key-management module this app
depends on, and its entire API is `createKey`/`publicKey`/`sign`/`listKeys`/
`deleteKey` (confirmed by reading its `.lidl` directly) — no ECDH, no decrypt,
by design (it's built around never exposing key material for anything but
signing). Real per-member asymmetric encryption is therefore not
implementable through it at all.

**Design (implemented):** each account gets a second keypair — X25519, for
encryption, generated and held directly by this module (`private_topic_crypto.{h,cpp}`,
OpenSSL's EVP API) rather than isolated through keystore_signer. This is a
different, less-isolated trust boundary than signing, by necessity, not
oversight — documented as such in the code.

- **Creating a private topic:** a random 256-bit symmetric topic key is
  generated. It's sealed (X25519 ECDH + HKDF-SHA256 + AES-256-GCM, the same
  construction as libsodium's `crypto_box_seal`/`_open`) to the creator plus
  each invited member's X25519 public key as a "wrap", stored alongside the
  topic. Title/body are encrypted with the topic key before the post is
  signed and stored exactly like any other post (signing covers whatever
  bytes it's given — it doesn't care that they're ciphertext).
- **Reading:** on receipt, every wrap is trial-decrypted against every
  account this install holds until one opens (or none do). A topic we hold no
  wrap for is "locked" — title/body are never even attempted to render, and a
  reply posted to a locked topic is refused client-side rather than silently
  sent in plaintext (`m_knownPrivateTopics` tracks every private topic ever
  seen, locked or not, specifically to make this refusal possible).
- **Inviting a member later:** seals the already-known topic key to their
  public key and appends one more wrap to the stored topic document — no
  re-encryption of existing posts needed, since they're all under the same
  topic key already.
- **What this does not give you:** forward secrecy, or retroactive protection
  on *removing* a member — they already decrypted whatever they could while a
  member, and nothing stops them keeping that key. Documented honestly rather
  than oversold; the same limitation basically every "remove from a group
  chat" feature has.

**Verified (browser-driven UI test):** create-private-topic dispatch payload
(member key list parsed correctly from one-per-line input), locked vs.
unlocked topic rendering (locked shows no composer/no Invite button, no
title/body — just an access-denied message), the Invite modal, and the
share-my-key modal. **Not yet verified:** a real end-to-end encrypt/decrypt
round trip against a live backend (the browser test only exercises the UI
layer, same caveat as the rest of this document's UI-only verifications) —
next step is a native two-account test.

## Success Criteria Checklist

- [x] Ability to have one or more accounts to post from — multi-account
      signing identity (create/select/rename/delete), inherited from the fork.
- [x] Ability to create new topics and reply to existing ones.
- [x] Option to reply via unique id, alias (with optional uid), or without
      revealing any id — signed / alias / anonymous posting modes.
- [x] Considered privacy implications of a stable identity vs. rotation — see
      Reliability/Usability notes below; rotation is manual (switch or delete
      an account) rather than automatic, a deliberate choice (see Usability).
- [~] Testnet 0.4 end-to-end — **node bootstrap confirmed working** on a native
      macOS build (`nix run .`, no Docker): status line reached "Subscribed —
      waiting for peers" (the real status `refreshStatus()` reports once
      `delivery_module`'s node started *and* the backend's subscribe to both
      content topics succeeded — not a fallback/error string), a real
      `keystore_signer` account was minted and shown, and creating a topic
      appeared instantly (confirms the local-first write path end to end).
      What's still unverified is actual **peer-to-peer message exchange**, and
      this now looks environment/infra-blocked rather than something more
      `nix run` attempts would resolve: `delivery_module`'s discv5 discovery
      reported `Random lookup complete found=0` every ~60s for 20+ minutes
      straight (`notConnectedPeers=6`, `totalConnections=0/150` unchanged the
      whole time) against the `logos.test` preset. Ruled out: a blanket local
      network/UDP block (tested working), Tailscale interference (confirmed
      not routing general traffic). Found direct evidence this is a known
      upstream issue: Logos's own roadmap
      (`logos-co/roadmap/content/messaging/roadmap/milestones/2026-fleet-stability.md`)
      has an open milestone explicitly naming `logos.test` ("Logos testnet
      staging fleet") with an unresolved deliverable reading "Resolve known
      fleet stability issues ... **Discovery issues** blocking DST
      benchmarking" — the exact symptom here — and states outright that
      `logos.test`/`logos.dev` have no monitoring/dashboards yet, so even the
      Logos team can't currently confirm this fleet's live status from a
      dashboard. A 2026-06-22 update separately documents a real past incident
      ("Diagnosed degraded `logos.test` bootstrap fleet issues", wrong
      external IPs). Conclusion: most likely the Logos delivery team's own
      acknowledged, open discovery/stability problem on this staging fleet,
      not something in this repo's control to fix. The earlier
      environment-limitation note (Docker-on-macOS couldn't compile nwaku in
      ~47min) is separately resolved: native Nix on the host's own hardware
      gets through the full build in well under an hour.
- [~] Basecamp GUI loadable with local build instructions — `nix build .#lgx`
      produces a correctly-structured portable module artifact (verified by
      extracting it: `manifest.json` with the right name/dependencies/hashes,
      a `linux-arm64-dev` variant containing `logos_forum_plugin.so` +
      `qml/Main.qml` + `qml/WebResources.js`, no vendored dependency
      binaries — Basecamp supplies `delivery_module`/`storage_module`/
      `keystore_signer` separately). What's unverified is actually loading
      this artifact into a real Basecamp install, which this environment
      doesn't have (building Basecamp itself is a comparably heavy
      from-source compile to the nwaku issue above).
- [ ] Served pre-built in a Logos module catalog — not yet done.
- [x] CI green on default branch — [nix build on push/PR](https://github.com/lgahdl/logos-forum/actions), passing.
- [ ] Narrated video demo — not yet recorded.

## FURPS Self-Assessment

### Functionality

Topics and replies, three posting modes (signed/alias/anonymous) selectable
per post, multi-account identity management, local persistence with backlog
restore on restart, and placeholder-topic recovery for out-of-order replies.
Not implemented: images/attachments (RFP marks this V2/optional), private
(encrypted-for-a-group) posts, multiple distinct forums (everything is one
shared forum, matching the RFP's base scope).

### Usability

Single-pane topic list + thread view, inline composer, visible delivery state
per post (pending/propagated/sent/failed) so a post into an empty network
doesn't look identical to a healthy send. Identity rotation is manual by
design: automatic rotation would make a user's own post history
harder for *them* to recognize as theirs, trading a marginal privacy gain for
a confusing experience — the RFP asks that this tradeoff be *considered*, not
that automatic rotation be built.

**UI logic verified directly**, independent of the native build/runtime
limitations above: extracted the embedded HTML from `WebResources.js`, served
it standalone, and drove it in a real Chromium browser via
`window.__onBackendEvent(...)` calls simulating backend PROPs/signals (the
exact shape the QML bridge sends). Confirmed working: topic/reply creation
with correct dispatch payloads for all three posting modes, signed/alias/
anonymous author-label rendering, placeholder-topic backfill for an orphaned
reply and its restore flow, account create/rename modals, account selection,
and the error banner. Found and fixed one real bug this way: the Delete
account button was a silent no-op (not visually disabled) when only one
account existed — now mirrors the backend's refusal, matching the original
native QML's `enabled: accountsModel.count > 1`. This is real verification of
the UI/bridge contract, not just "it builds" — what it does *not* cover is the
QtWebView host itself (the actual native embedding), which needs the
Basecamp/testnet verification noted above.

### Reliability

Posts are written to the local store and queued for broadcast whether or not
the network node is up (gated on store readiness, not node readiness) —
**confirmed live**: creating a topic with zero peers connected appeared in the
UI instantly, with its delivery badge honestly stuck at "sending…" rather than
falsely claiming success, because `delivery_module` has no peer to relay to
yet. That's the design working as intended (see Usability's note on not
hiding a node that's publishing into the void).

Inherited from the fork's `cloud_data_core` engine: a cold-start backfill on
subscribe via `delivery_module.storeQuery` (Waku store protocol) for messages
missed while offline, and an outbox that re-issues an unresolved send until
delivery_module reports success or failure. Caveat: `storeQuery` is flagged
upstream as unstable, and actual peer-to-peer propagation (does a "sending…"
post ever actually reach another instance) is still unverified — next step is
running a second `nix run .` instance to see if they discover each other over
testnet 0.4 and exchange a post.

### Performance

Not yet measured at the application level. The engine subscribes to exactly
two content topics (topics + replies, unbucketed) rather than per-document
topics, which is a deliberate choice to receive every post in the forum
rather than flood many narrow topics.

One measured data point, about the *build* rather than the app: `nix build`
(the module artifact CI validates) completes in minutes using cache.nixos.org
binaries for Qt/etc. `nix run` (the standalone dev harness that bundles a
*real running* `delivery_module` node) is far heavier — it compiles nwaku's
native dependency tree (lsquic, ls-qpack, nim-merkletree, and nwaku itself)
from source, with no public binary cache. In a Docker-on-macOS sandbox this
didn't finish in ~47 minutes; on native Nix on the host's own hardware (no
virtualization layer) it completed well within an hour and the app launched
successfully. Lesson: this heavy build is a real cost of the inherited
`delivery_module`/nwaku stack, but it's tractable on ordinary developer
hardware once Nix runs natively rather than inside a resource-capped
container.

### Supportability

Inherited architecture docs (`helper-mds/`, `skills/`) describe the general
Logos module mechanics and are still accurate. Module-specific design
decisions are documented as code comments at the point of the decision
(`src/logos_forum_backend.{h,cpp}`, `src/forum_message.h`) rather than in a
separate design doc that could drift from the code. No automated test suite
yet (the fork had none either). CI is configured and green (GitHub Actions,
`nix build` on every push/PR).

## Supporting Materials

- RFP: <https://github.com/logos-co/lambda-prize/blob/master/prizes/LP-0026.md>
- Reference example: <https://github.com/jzaki/forum-sample-app>
- Demo video: TBD — script drafted at [`DEMO_SCRIPT.md`](DEMO_SCRIPT.md)

## Terms & Conditions

Not yet submitted — this document will be finalized and the T&Cs box checked
at actual submission time, not before the work it describes is verified.
