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
machine). **Known limitation:** this currently isolates the signing identity
but *not* this module's own local document store (see "What's missing"
below) — so two instances on the same machine will show the same locally-
cached topics/replies regardless of `--user-dir`. It's still useful for
testing multi-account UI flows (switch, rename, delete) against two genuinely
different signing keys in the same window.

## What's missing / known gaps

Verified working: backend (topics, replies, three posting modes, multi-
account management), native QML UI for all of the above, private-topic
creation/invite with **confirmed ciphertext at rest** (inspected the raw
local SQLite document directly — title/body are encrypted blobs, not
plaintext, for a private topic; see [`FURPS.md`](FURPS.md#private-topics-beyond-rfp-scope)).

Not yet done, in rough priority order:

1. **Real peer-to-peer delivery between separate installs is unverified.**
   Two problems compound here, neither of which is this app's own bug:
   - The `logos.test` staging fleet currently shows `0` peer connections for
     this node (`discv5` discovery finds nothing) — tracked as a likely
     upstream fleet issue in
     [#8](https://github.com/bleu/logos-forum/issues/8), with sourced
     evidence from Logos's own roadmap.
   - This dev harness's `--user-dir` isolates the keystore but not this
     module's own local CRDT store, so two local instances currently share
     one SQLite file — a real cross-install test needs either a harness fix
     or two genuinely separate machines.
2. **Delivery-state indicators (pending/propagated/sent/failed) are logged,
   not shown in the UI.** The earlier WebView UI surfaced these as badges;
   the native QML rewrite does not yet. Small, contained fix.
3. **Orphaned-reply recovery ("reconstruct a topic from its title") is not
   implemented in the native UI.** The backend slot (`reconstructTopic`)
   still exists and works; there's no UI hook for it yet.
4. **Basecamp packaging is built but not load-tested in a real Basecamp
   install** — this environment doesn't have one (building Basecamp itself
   is a comparably heavy from-source compile). `.lgx` structure has been
   verified by extracting it.
5. **Not published to a Logos module catalog.**
6. **No automated test suite yet** (neither the fork nor this project has
   one). Candidates: C++ unit tests for `private_topic_crypto` (pure
   functions, fast, no `nix run` needed), and Qt Quick Test for the QML UI's
   own logic.
7. **Standalone website** (a separate, non-Basecamp frontend) — scoped in
   [#10](https://github.com/bleu/logos-forum/issues/10), not started.
8. **No demo video yet.**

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
