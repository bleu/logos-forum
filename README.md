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
# Build the module (first run downloads/builds a lot of Qt/C++; a few minutes)
./docker/nix-shell.sh nix build -L

# Build the portable Basecamp artifact (.lgx) -- see below
./docker/nix-shell.sh nix build .#lgx -L

# Drop into an interactive shell inside the container
./docker/nix-shell.sh
```

`docker/nix-shell.sh` mounts a **named Docker volume** at `/nix` (not the
`--rm`'d container layer), so the Nix store persists across invocations --
without that, every single command would re-fetch the Qt binary cache and
re-clone any non-Nix-cached git dependencies from scratch.

**`nix run` (the standalone two-instance dev harness) is not a quick command.**
Unlike `nix build`, it compiles `delivery_module`'s entire native networking
stack (nwaku and its own native dependencies -- lsquic, ls-qpack, etc.) from
source, since there's no public binary cache for it. In this project's actual
dev environment (Docker Desktop on macOS, to keep Nix off the host) that did
not finish even after ~47 minutes. It may complete in a beefier/native-Linux
environment, or with a pre-warmed cache; budget for it, don't expect it fast.

### Packaging for Basecamp

`nix build .#lgx` produces a portable module artifact (verified: correct
`manifest.json`, a platform variant with `logos_forum_plugin.so` +
`qml/Main.qml` + `qml/WebResources.js`, no vendored dependency binaries --
Basecamp supplies `delivery_module`/`storage_module`/`keystore_signer`
separately via its package manager). This target is *not* the heavy one above
-- it reuses the already-built module artifact and just repackages it.

TODO (tracked in the issue tracker):
- Verify `nix run` actually bootstraps against Logos testnet 0.4 (two
  instances exchanging posts) -- blocked on build time/resources, see above
  and `FURPS.md`.
- Verify loading the built `.lgx` in an actual Basecamp install (we don't have
  one in this environment; building `logos-basecamp` itself is a comparably
  heavy from-source compile).
- Publish a pre-built artifact to a Logos module catalog.
- Record the narrated demo video and finish the FURPS self-assessment
  (`FURPS.md`).

## License

Dual-licensed under [MIT](LICENSE-MIT) and [Apache 2.0](LICENSE-APACHE-v2), per
the Lambda Prize eligibility requirements.

---

> This is an independent community project intended to demonstrate some of the
> capabilities and potential uses of the Logos technology stack. It has not been
> reviewed, audited, approved, or endorsed by Logos or the Institute of Free
> Technology. The project, including its code, documentation, views, and
> functionality, is the sole responsibility of its contributor(s).
