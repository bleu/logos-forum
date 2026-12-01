# Logos Forum

A privacy-preserving forum app for the Logos stack, built for
[Lambda Prize LP-0026](https://github.com/logos-co/lambda-prize/blob/master/prizes/LP-0026.md).

Forked from [jzaki/forum-sample-app](https://github.com/jzaki/forum-sample-app) (the
RFP's reference example) and extended with alias/anonymous posting modes and an
HTML/JS forum UI in place of the sample's native QML UI.

> **Status: work in progress.** This README is updated as functionality lands —
> see the [issue tracker](https://github.com/lgahdl/logos-forum/issues) for what's
> done vs. outstanding. Claims below are only made once verified; anything not yet
> confirmed is marked TODO rather than assumed working.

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
- **Multiple accounts** — hold several signing identities, switch, rename, or
  delete them (manual identity rotation). See [`skills/`](skills/) and
  `src/logos_forum_backend.cpp`'s `loadAccounts()` for how accounts map onto
  `keystore_signer` keys.
- **Offline-friendly** — posts are written to the local store and queued for
  broadcast whether or not the network node is up; the backlog restores on
  restart (`loadBacklog()`), and a post's delivery state (`pending` ->
  `propagated` -> `sent`/`failed`) is tracked and surfaced in the UI.
- **Placeholder topic recovery** — a reply that outruns its topic (out-of-order
  delivery) shows as a placeholder; pasting the topic's title (shared
  out-of-band) restores it locally once its hash matches.

## Architecture

```
HTML/JS/CSS forum UI (src/qml/WebResources.js)
        |  (postMessage-style bridge: outbox queue + event push)
QML bridge (src/qml/Main.qml) — QtWebView host, no UI logic of its own
        |  (QtRO replica — PROPs/SLOTs/SIGNALs from src/logos_forum.rep)
C++ backend (src/logos_forum_backend.{h,cpp})
        |
cloud_data_core (lib/) — local-first CRDT store, SQLite-backed
        |                                   |
DeliveryModuleTransport              StorageModuleBlobStore
        |                                   |
   delivery_module                    storage_module
   (keystore_signer for signing)
```

The UI is a single self-contained HTML document embedded in `WebResources.js`
(QtWebView has no reliable `qrc:`/`file:` loading story across platforms, so it's
loaded via `WebView.loadHtml()` rather than as a sibling resource). All forum
state (topic list, threads, placeholders) lives in the page's own JS; the QML
layer is a pure bridge forwarding backend PROPs/SIGNALs to the page and backend
SLOT calls back from it.

See [`helper-mds/`](helper-mds/) for how Logos modules load/run in Basecamp, and
[`skills/`](skills/) for the authoring procedures this module follows
(renaming, using another module, using the design system, etc.) — both
inherited from the upstream example and still accurate for the general Logos
module mechanics.

## Build & run

Nix is required by the Logos module toolchain but is **not installed on the
host** for this project — all builds run inside a disposable Docker container
(`docker/Dockerfile.nix`) with Nix + flakes enabled, so the host system stays
untouched.

```sh
# Build the module (first build compiles a lot of Qt/C++ from source; slow)
./docker/nix-shell.sh nix build -L

# Drop into an interactive shell inside the container
./docker/nix-shell.sh

# Inside the container: fast dev loop (single-module harness, not Basecamp)
nix run
```

TODO (tracked in the issue tracker):
- Verify `nix run` end-to-end against Logos testnet 0.4 (two instances exchanging
  posts).
- Verify loading the built `.lgx` in an actual Basecamp install.
- Publish a pre-built artifact to a Logos module catalog.
- Record the narrated demo video and complete the FURPS self-assessment
  (`FURPS.md`, once written).

## License

Dual-licensed under [MIT](LICENSE-MIT) and [Apache 2.0](LICENSE-APACHE-v2), per
the Lambda Prize eligibility requirements.

---

> This is an independent community project intended to demonstrate some of the
> capabilities and potential uses of the Logos technology stack. It has not been
> reviewed, audited, approved, or endorsed by Logos or the Institute of Free
> Technology. The project, including its code, documentation, views, and
> functionality, is the sole responsibility of its contributor(s).
