{
  description = "Logos Forum — Logos ui_qml module (C++ backend + QML view)";

  inputs = {
    # Bumped 0.2.6 -> 0.3.1 (matching delivery_module v0.4.0's own pin below)
    # because our top-level logos-cpp-generator run — which parses the .lidl
    # of every dependency, not just the ones we call directly — chokes on
    # delivery_module's .lidl once optional_dependencies (libp2p_module) are
    # wired in: "Unexpected token 'optional_depends' in module body". 0.2.6's
    # generator predates that LIDL syntax. Previously pinned to 0.2.6 to
    # match cloud_data_core (vendored under lib/, see storage_module_blob_store.*)
    # codegen; watch for any symbol-shape fallout there after this bump.
    logos-module-builder.url = "github:logos-co/logos-module-builder/0.3.1";
    # Core module dependency — must match metadata.json "dependencies".
    # Pinned to v0.4.0 (bumped from v0.2.1, which pinned a nwaku build from
    # 2026-08-25 — stale enough that the logos.test fleet's bootstrap peer
    # identities had since rotated, so every Noise handshake failed with
    # "peer id doesn't match" and the node never saw a single peer; see
    # issue #8 / FURPS.md). v0.4.0 pins a nwaku build from 2026-11-28,
    # matching a manual standalone test confirmed working against the live
    # fleet. Tried v0.3.3 first (hoping to avoid the RLN/libp2p_module
    # dependency entirely) but its build fails outright — "optional" there
    # still references `LogosModules.liblogos_rln_module`/`.libp2p_module`
    # unconditionally in generated code, so it needs them wired up anyway.
    # v0.4.0 declares libp2p_module as an optional_dependency too, and its
    # own flake pins logos-module-builder 0.3.1 specifically to wire that up
    # (metadata.json's optional_dependencies codegen support landed between
    # 0.2.6 and 0.3.1). Do NOT add a logos-module-builder.follows override
    # here like storage_module/keystore_signer have below — forcing
    # delivery_module onto our 0.2.6 pin breaks optional_dependency codegen,
    # producing "no member named 'libp2p_module' in 'LogosModules'" and
    # missing libp2p_module_api.h/logos_async_result.h at compile time.
    # Let it resolve its own logos-module-builder independently.
    delivery_module.url = "github:logos-co/logos-delivery-module/v0.4.0";
    # Core module dependency — must match metadata.json "dependencies".
    # Backs cloud_data_core's durability/snapshot bridge (BlobStore). Bumped
    # v2.1.2 -> v2.1.3 (pure patch release, no API changes we call) because
    # module-builder 0.3.1's LIDL generator now reserves the method name
    # "version" for module-identity introspection; v2.1.2's plugin header
    # still had its own `StdLogosResult version()` RPC, which collided
    # ("declares 'version() -> result', but 'version' is reserved ... must
    # be 'version() -> tstr'"). v2.1.3 renames it to `libstorageVersion()`
    # (we don't call it from this repo, so the rename is a no-op for us).
    storage_module.url = "github:logos-co/logos-storage-module/v2.1.3";
    storage_module.inputs.logos-module-builder.follows = "logos-module-builder";
    # Core module dependency — must match metadata.json "dependencies".
    # Using jzaki/keystore-signer-module for per-caller key isolation.
    keystore_signer.url = "github:jzaki/keystore-signer-module";
  };

  outputs = inputs@{ logos-module-builder, ... }:
    logos-module-builder.lib.mkLogosQmlModule {
      src = ./.;
      configFile = ./metadata.json;
      flakeInputs = inputs;
    };
}
