
# This project: logos_forum (LP-0026)

Forked from [jzaki/forum-sample-app](https://github.com/jzaki/forum-sample-app).
See [README.md](README.md) for architecture and [FURPS.md](FURPS.md) for
submission status. Work is tracked as GitHub issues, not a local TODO file.

- **Nix is installed natively on this host** (flakes enabled) — just run
  `nix build`/`nix run` directly, no Docker wrapper needed. (An earlier
  iteration of this project assumed Nix wasn't available on the host and
  routed everything through `docker/nix-shell.sh`; that script still exists
  and works if you genuinely don't have Nix, but running the heavy `nix run`
  target inside Docker-on-macOS did not finish compiling within an hour,
  while native Nix completes well within one — prefer native.)
- **`nix build` takes a while on first run** (compiles a lot of Qt/C++ from
  source with no binary cache configured) — run it with `run_in_background` and
  wait for the notification rather than blocking on it.
- **Gotcha: no semicolons anywhere in `metadata.json`.** `CMakeLists.txt` does
  `string(JSON MODULE_NAME GET ${METADATA_JSON} name)` with an *unquoted*
  variable — CMake splits unquoted arguments on `;`, so a semicolon in any
  JSON field (most likely `description`) silently corrupts what CMake sees,
  surfacing as a confusing "JSON failed parsing" error pointing at an
  unrelated line/column. Use a period or dash instead.
- **Gotcha: `nix run .` with `src = ./.;` in `flake.nix` only sees
  git-tracked files.** Nix flakes resolve a local path source against the
  git index, not the raw filesystem — a new file you haven't `git add`ed yet
  is invisible to the build even though it's not gitignored. If a new QML
  sibling file (or anything else under the flake's source) seems to vanish
  in the built artifact with no error, check `git status` before assuming
  the build system is broken.
- The UI is **native QML** (`src/qml/Main.qml`), bound directly to the
  backend replica's PROPs/SIGNALs/SLOTs — no WebView, no HTML/JS bridge. An
  earlier iteration used an HTML/JS/CSS page inside a `QtWebView`
  (`src/qml/WebResources.js`, now deleted); that was abandoned after
  extensive diagnosis showed the page's own JavaScript could not be made to
  execute reliably inside WKWebView on macOS regardless of loading method
  (see issue #3 and `FURPS.md`'s Approach section for the full story). Don't
  reintroduce a WebView for this UI without re-reading that history first.
- **`nix run` is not a quick smoke test.** It builds a standalone dev harness
  that compiles `delivery_module`'s entire nwaku/Nim networking stack from
  source (no public binary cache for it) — budget 20–50 minutes on a cold
  Nix store, fast on a warm one. `nix build .#lgx` (the Basecamp-packaging
  target) is much lighter and does *not* need this — it just repackages the
  already-built module artifact.
- **Testing two local instances**: the standalone binary accepts
  `--user-dir <path>` (or launch via `nix run . -- --user-dir <path>`) to
  isolate keystore/signing identity per instance — confirmed this mints a
  genuinely separate account key. It does **not** currently isolate this
  module's own local CRDT store (`identityDir()` in
  `logos_forum_backend.cpp` falls back to the shared `AppDataLocation` path
  unless `LOGOS_USER_DIR` is set as an actual environment variable, which
  `--user-dir` does not do for this module) — two instances will show the
  same locally-cached topics regardless. Fixing this cleanly would mean
  routing `identityDir()` through whatever directory keystore_signer itself
  resolves `--user-dir` to.
- **No automated test suite exists yet.** The most direct next step for
  backend logic is a plain C++ test of `private_topic_crypto`'s pure
  functions (keygen/seal/open) — no `nix run` or even a running backend
  needed. For the UI, Qt Quick Test (`QtTest` + `TestCase` in QML) is the
  native equivalent of what used to be a browser-based WebView test; there
  is no browser-based shortcut available anymore since the UI is native QML.

# Idea to Logos App (NOT web frameworks)

See [helper-mds/module-considerations.md](helper-mds/module-considerations.md#starting-with-an-idea)

For networking, use logos-delivery (see skills below).
For storage, use logos-storage from logos-co github.
For blockchain, use logos-blockchain and logos-execution-zone repos from logos-blockchain github account.

# ref-repos
Refers to manully checked out repos for AI agents to refer to, .gitignor'ed since they are not part of the app.

If a skill refers to a logos repo, check ref-repos. If not present, consider cloning it. eg `cd ref-repos && git clone git@github.com:logos-co/logos-tutorial.git`

# Modules
Information about module glue and loading [here](helper-mds/module-actions.md), and broader lifecycle information [here](helper-mds/module-info.md).


## Skills
Reusable procedures live in `skills/`. Read the relevant one before the matching task:
- [rename-logos-module](skills/rename-logos-module/SKILL.md) — rename a Logos C++ module end to end.
- [use-another-module](skills/use-another-module/SKILL.md) — make one module call/subscribe to another via the generated `modules().<dep>` wrapper.
- [use-delivery-module](skills/use-delivery-module/SKILL.md) — send/receive messages over the Logos network using `delivery_module`.
- [use-design-system](skills/use-design-system/SKILL.md) — use the design system (compatible with basecamp) in a ui module of an app
- [surface-metadata-in-ui](skills/surface-metadata-in-ui/SKILL.md) — display a metadata.json value (e.g. version) in the QML UI via CMake → compile-def → backend PROP → QML binding.

## IDE clangd errors
Verify a module actually builds with `nix build` (via `./docker/nix-shell.sh`
in this repo, not plain `nix build` — see above). IDE/clangd errors on
generated headers before that build has run are false positives; see
[helper-mds/module-actions.md](helper-mds/module-actions.md)'s "Generating a
module's in-between (generated) files" section. (This replaces a dead link to
a `verify-module-builds.md` that doesn't exist upstream either.)
