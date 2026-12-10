# Logos Forum

A privacy-preserving forum app for the Logos stack, built for
[Lambda Prize LP-0026](https://github.com/logos-co/lambda-prize/blob/master/prizes/LP-0026.md).

Forked from [jzaki/forum-sample-app](https://github.com/jzaki/forum-sample-app) (the
RFP's reference example) and extended with alias/anonymous posting modes and
private, group-encrypted topics.

> **Status: work in progress, functional.** The sections below are updated as
> work lands — see the [issue tracker](https://github.com/bleu/logos-forum/issues)
> for live status. "What's missing" further down is kept honest on purpose:
> if it's not checked off, it hasn't been verified yet.

## What it is

A Basecamp `ui_qml` module: topics and replies are posted over
[Logos Delivery](https://github.com/logos-co/logos-delivery-module) (Waku-based
messaging), signed with [keystore_signer](https://github.com/jzaki/keystore-signer-module),
and persisted in a local-first CRDT store (`cloud_data_core`, vendored under `lib/`)
that can optionally back up to [Logos Storage](https://github.com/logos-co/logos-storage-module).

### Functionality

- **Topics & replies** — create a topic, reply to any topic, browse threads.
- **Three posting modes**, chosen per post:
  - **Signed** — posted under one of your install's accounts (a `keystore_signer`
    key); the author address is shown and the post is cryptographically signed.
  - **Alias** — a free-text display name of your choosing, with no signing key
    attached at all (not bound to anything cryptographic).
  - **Anonymous** — no author, no alias, no signature; nothing identifies who posted.
- **Multiple accounts** — hold several signing identities, create, switch,
  rename, or delete them. See `src/logos_forum_backend.cpp`'s `loadAccounts()`
  for how accounts map onto `keystore_signer` keys.
- **Private, group-encrypted topics** (beyond the RFP's base scope) — invite
  specific members by their encryption key; only they (and you) can read the
  topic's title/body. See **Private Topics** in [`FURPS.md`](FURPS.md) for the
  design, and below for how this was verified.
- **Offline-friendly** — posts are written to the local store and queued for
  broadcast whether or not the network node is up; the backlog restores on
  restart.

## Architecture

```
Native QML UI (src/qml/Main.qml) — topics list, thread view, composer,
        |          account/private-topic modals; all forum state lives here
        |  (QtRO replica — PROPs/SLOTs/SIGNALs from src/logos_forum.rep)
C++ backend (src/logos_forum_backend.{h,cpp})
        |
cloud_data_core (lib/) — local-first CRDT store, SQLite-backed
        |                                   |
DeliveryModuleTransport              StorageModuleBlobStore
        |                                   |
   delivery_module                    storage_module
   (keystore_signer for signing, private_topic_crypto.{h,cpp} for X25519 envelope encryption)
```

The UI is **native QML**, bound directly to the backend replica's properties
and signals/slots — no WebView, no HTML/JS bridge. An earlier version of this
module rendered the UI as an HTML/JS/CSS page inside a `QtWebView`
(see issue [#3](https://github.com/bleu/logos-forum/issues/3)); that approach
was abandoned after extensive diagnosis showed the page's own JavaScript
could not be made to execute reliably inside WKWebView on macOS, regardless
of loading method (`loadHtml()`, file-based loading, or runtime script
injection). Rather than keep fighting a WebView/JS bridge that
intermittently refused to run its own code, the UI was rewritten directly in
QML, which removes that entire class of bug by binding straight to the
backend.

See [`helper-mds/`](helper-mds/) for how Logos modules load/run in Basecamp, and
[`skills/`](skills/) for the authoring procedures this module follows.

## Build & run

**Requires Nix with flakes enabled**, installed natively on your machine (not
inside a container — running the heavy `nix run` target below inside
Docker-on-macOS did not finish compiling in under an hour; natively it
completes well within one). The
[Determinate Systems installer](https://github.com/DeterminateSystems/nix-installer)
is a straightforward way to get this on macOS or Linux.

```sh
# Build the module (first run downloads/builds a lot of Qt/C++; a few minutes)
nix build -L

# Build the portable Basecamp artifact (.lgx)
nix build .#lgx -L

# Run the app standalone (native window, real backend, real network node) —
# NOT a quick command the first time: it compiles delivery_module's entire
# native networking stack (nwaku, lsquic, ls-qpack, etc.) from source, since
# there's no public binary cache for it. Budget 20–50 minutes on a first run;
# subsequent runs reuse the Nix store and are fast.
nix run .
```

When `nix run .` finishes building and launches, you should see a window
titled "logos_forum" with:
- a status line progressing from "Starting…" to a subscribed/connected state,
- an account automatically minted and shown in the top-right ("Account 1"),
- an empty topic feed with a "Create a topic" panel on the right.

From there you can create topics, reply, switch posting mode (signed / alias
/ anonymous), create additional accounts, and create/invite private topics —
all of this is live against the real backend and local store, not a mock.

### Testing with two accounts locally

The binary accepts `--user-dir <path>` to isolate keystore/signing identity
per instance (useful for having two different accounts open at once on one
machine). **Known limitation, confirmed via `lsof`:** this isolates the
signing/encryption identity (genuinely different `keystore_signer` keys per
instance) but *not* this module's own local document store — three
concurrent instances were observed with the identical `cloud_data.sqlite3`
file open (same inode). This is a gap in the host app's `ViewModuleHost`
(it doesn't route `--user-dir` through to a view module's own backend
plugin the way it does for regular `logos_core_load_module`-loaded modules),
not something in this repo's code — see "What's missing" below. It's still
useful for testing multi-account UI flows (switch, rename, delete, and even
private-topic encryption/decryption, since the shared store means the
ciphertext is already present locally for every instance) against genuinely
different signing/encryption keys in the same window.

### Loading in a real Basecamp install

Verified step by step, including the one non-obvious gotcha:

```sh
# 1. Build this module's installable package
nix build .#lgx -L

# 2. Build Basecamp itself (heavy, from-source — comparable to the nix run
#    compile above; only needed once)
nix build github:logos-co/logos-basecamp#app -o result-basecamp -L

# 3. Install this module into a Basecamp data directory via lgpm (the same
#    package-manager CLI Basecamp's own UI uses — find it under
#    logos-package-manager-cli in your Nix store, or build it directly:
#    nix build github:logos-co/logos-package-manager#cli)
lgpm --modules-dir <user-dir>/modules --ui-plugins-dir <user-dir>/plugins \
  install --file result/logos-logos_forum-module.lgx
```

**At this point Basecamp will show "Missing Dependencies" when you try to
open Forum** — unlike `nix run .` (which bakes a merged dependency set in
at build time), real Basecamp resolves dependencies purely from what's
installed in its own `modules/` directory at runtime. Install each one the
same way, one `nix build <flake>#<name>-lgx` + `lgpm install` per module
(the dialog names them one layer at a time, as each prior layer resolves):

```sh
nix build github:logos-co/logos-delivery-module/v0.4.0#lgx -o result-delivery
nix build github:jzaki/keystore-signer-module#lgx -o result-keystore
nix build github:logos-co/logos-delivery-module/v0.4.0#rln_module-lgx -o result-rln
nix build github:logos-co/logos-delivery-module/v0.4.0#rln_lez_module-lgx -o result-rln-lez
nix build github:logos-co/logos-delivery-module/v0.4.0#membership_allocation_client_module-lgx -o result-mac
# lgpm install --file <each .lgx above> the same way as step 3
```

`storage_module` is the one dependency you *don't* need to install
separately — Basecamp ships it as one of its own bundled core modules.

```sh
# 4. Launch Basecamp against that same data directory
result-basecamp/bin/LogosBasecamp --user-dir <user-dir>
```

Once all five dependencies are installed alongside `logos_forum`, searching
"Forum" in Basecamp opens it directly — confirmed working end to end.
Alternatively, once published to a module catalog (see below), Basecamp's
own package manager UI can install everything through Settings →
Repositories instead of the manual `lgpm` steps above.

## Deployment / addresses

This app has **no on-chain program/contract addresses** — it's pure
peer-to-peer messaging over `delivery_module` (Waku pub/sub), with no smart
contract deployed by this repo. The closest analogous identifiers are its
content topics, which any Logos Delivery node subscribing to them can read:

- `/logos-forum/1/topics/proto` — new topics
- `/logos-forum/1/replies/proto` — replies to any topic

(`kAppName = "logos-forum"`, version `1`, per `src/logos_forum_backend.cpp`;
format is LIP-23's `/<app-name>/<version>/<collection>/proto`, built by
`cloud_data_core::sync_engine::contentTopicForDoc`.) Both are unbucketed by
design — every post in the forum arrives on one of these two topics, rather
than fragmenting into many narrow per-document topics (see FURPS.md's
Performance section for why).

Separately, the `rln_lez_module` wallet address auto-generated for RLN
membership registration (visible in that module's logs on first run) is a
real on-chain-adjacent identifier, but it's infrastructure plumbing for
anti-spam rate-limiting, not a deployment artifact of this app — see
FURPS.md's Testnet 0.4 entry for what it's for and why registration
currently can't complete on `logos.test`.

## What's missing / known gaps

Verified working: backend (topics, replies, three posting modes, multi-
account management), native QML UI for all of the above, private-topic
creation/invite with **confirmed ciphertext at rest** (inspected the raw
local SQLite document directly — title/body are encrypted blobs, not
plaintext, for a private topic; see [`FURPS.md`](FURPS.md#private-topics-beyond-rfp-scope)),
served in a live module catalog — add
`https://raw.githubusercontent.com/bleu/logos-modules-release-base/main/logos-repo.json`
to Basecamp's package manager (Settings → Repositories) to install
`logos_forum` from it directly; verified by fetching the published
`index.json` itself, not just assuming the release pipeline worked — and
**loading inside a real Basecamp install**, confirmed by actually opening
it there. Note that opening it requires `delivery_module`,
`keystore_signer`, `rln_module`, `rln_lez_module`, and
`membership_allocation_client_module` to also be installed in that same
Basecamp instance (Basecamp resolves dependencies at runtime from what's
installed, unlike the standalone `nix run .` harness, which bakes them in
at build time) — `storage_module` is the one exception, since Basecamp
ships it as one of its own bundled core modules already. See
[`FURPS.md`](FURPS.md) for the exact commands used to build and install
each one, and a real bug this process caught and fixed along the way
(`metadata.json` was missing the required 256x256 icon, which made
packaging fail outright).

Not yet done, in rough priority order:

1. **Orphaned-reply recovery ("reconstruct a topic from its title") is not
   implemented in the native UI.** The backend slot (`reconstructTopic`)
   still exists and works; there's no UI hook for it yet.
2. **No automated test suite yet** (neither the fork nor this project has
   one). Candidates: C++ unit tests for `private_topic_crypto` (pure
   functions, fast, no `nix run` needed), and Qt Quick Test for the QML UI's
   own logic.
3. **Standalone website** (a separate, non-Basecamp frontend) — scoped in
   [#10](https://github.com/bleu/logos-forum/issues/10), not started.
4. **Windows build of the module-catalog release fails** — not this repo's
   bug: `keystore_signer`/`storage_module` don't publish a Windows-target
   LIDL contract this catalog's module-builder can consume. darwin-arm64
   and linux-amd64/arm64 all build and are live in the catalog; see
   FURPS.md's module-catalog entry for the exact error and why.

Resolved since the above was written: RLN membership funding was the actual
blocker for real peer-to-peer delivery (connectivity itself was never the
issue — 40-54 live relay connections were observed); once a test wallet was
funded manually (out of band, via the official `lez-wallet` CLI — no
in-app faucet path works on this testnet, see FURPS.md's Testnet 0.4 entry),
a real send reached `delivery_module`'s network-validated "Delivered" state,
and cross-install delivery of both public and private topics was separately
confirmed between a standalone instance and a genuinely separate Basecamp
install. The demo video is also recorded (script at
[`DEMO_SCRIPT.md`](DEMO_SCRIPT.md)); see [`FURPS.md`](FURPS.md) for the link.

## Roadmap

Tracked as GitHub issue epics — see the
[issue tracker](https://github.com/bleu/logos-forum/issues) for current
status on each:

- [#5](https://github.com/bleu/logos-forum/issues/5) — Reliability: offline
  catch-up + retry-on-send-fail (partially done; see "What's missing" above
  for the delivery-state-UI gap).
- [#6](https://github.com/bleu/logos-forum/issues/6) — Basecamp packaging +
  module catalog listing.
- [#7](https://github.com/bleu/logos-forum/issues/7) — Submission deliverables:
  README (this file), CI, demo video, FURPS self-assessment.
- [#8](https://github.com/bleu/logos-forum/issues/8) — Diagnose peer
  connectivity (currently believed upstream-blocked, see above).
- [#9](https://github.com/bleu/logos-forum/issues/9) — Private topics
  (backend + UI implemented and verified at the storage layer; real
  cross-install round trip still open, blocked on #8 and the harness
  isolation gap above).
- [#10](https://github.com/bleu/logos-forum/issues/10) — Standalone website,
  not started.

## License

Dual-licensed under [MIT](LICENSE-MIT) and [Apache 2.0](LICENSE-APACHE-v2), per
the Lambda Prize eligibility requirements.

---

> This is an independent community project intended to demonstrate some of the
> capabilities and potential uses of the Logos technology stack. It has not been
> reviewed, audited, approved, or endorsed by Logos or the Institute of Free
> Technology. The project, including its code, documentation, views, and
> functionality, is the sole responsibility of its contributor(s).
