
# This project: logos_forum (LP-0026)

Forked from [jzaki/forum-sample-app](https://github.com/jzaki/forum-sample-app).
See [README.md](README.md) for architecture and [FURPS.md](FURPS.md) for
submission status. Work is tracked as GitHub issues, not a local TODO file.

- **Nix is not installed on the host.** All builds run inside
  `./docker/nix-shell.sh <command>` (a disposable container wrapping
  `nixos/nix` with flakes enabled). Don't try `nix build` directly on the host.
- **`nix build` takes a while on first run** (compiles a lot of Qt/C++ from
  source with no binary cache configured) — run it with `run_in_background` and
  wait for the notification rather than blocking on it.
- **Gotcha: no semicolons anywhere in `metadata.json`.** `CMakeLists.txt` does
  `string(JSON MODULE_NAME GET ${METADATA_JSON} name)` with an *unquoted*
  variable — CMake splits unquoted arguments on `;`, so a semicolon in any
  JSON field (most likely `description`) silently corrupts what CMake sees,
  surfacing as a confusing "JSON failed parsing" error pointing at an
  unrelated line/column. Use a period or dash instead.
- The UI is HTML/JS/CSS in a QtWebView (`src/qml/WebResources.js`,
  `src/qml/Main.qml`), not native QML widgets — see README's Architecture
  section before touching either file.
- `docker/nix-shell.sh` persists `/nix` in a named Docker volume
  (`logos-forum-nix-store`) across invocations, not the `--rm`'d container.
  Without that it re-fetches the entire Qt binary cache and re-clones any
  non-Nix-cached git dependency (e.g. nwaku's own native deps) from scratch
  every single run. If build caching seems to have reset, check this volume
  still exists (`docker volume ls`) before assuming something else broke.
- **`nix run` is not a quick smoke test.** It builds a standalone two-instance
  dev harness that compiles `delivery_module`'s entire nwaku/Nim networking
  stack from source (no public binary cache for it) — this did not finish in
  ~47 minutes even with a warm `/nix` volume. `nix build .#lgx` (the
  Basecamp-packaging target) is much lighter and does *not* need this — it
  just repackages the already-built module artifact.
- **To test the web UI's own logic without a live backend**: extract the HTML
  from `src/qml/WebResources.js` (strip the `.pragma library` / `var html =`
  wrapper and un-escape `` \` ``/`\$`/`\\`), serve it with a plain HTTP server,
  and drive it in a real browser. Simulate the backend by calling
  `window.__onBackendEvent({type: "props"|"topicReceived"|..., ...})` directly
  in the page's console/JS — this is the exact shape `Main.qml` sends, so it
  exercises the real rendering/dispatch logic without needing the native
  build. Read dispatched actions back with `window.__drainOutbox()`. This
  caught a real bug (the Delete-account button) that `nix build` alone
  wouldn't have.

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
