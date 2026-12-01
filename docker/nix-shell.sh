#!/usr/bin/env bash
# Run a command inside the project's Nix build container.
# Usage: docker/nix-shell.sh <command...>
# With no args, drops into an interactive shell.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
IMAGE_TAG="logos-forum-nix:latest"
# Named volume (not the --rm'd container layer) so the Nix store persists
# across invocations -- without this, every run re-fetches everything from
# cache.nixos.org and re-clones any non-Nix-cached git dependencies (e.g.
# nwaku's own native deps pulled in by `nix run`) from scratch.
STORE_VOLUME="logos-forum-nix-store"

docker build -q -f docker/Dockerfile.nix -t "$IMAGE_TAG" docker >/dev/null
docker volume create "$STORE_VOLUME" >/dev/null

TTY_FLAG=""
if [ -t 0 ] && [ -t 1 ]; then
  TTY_FLAG="-it"
fi

docker run --rm $TTY_FLAG \
  -v "$(pwd):/work" \
  -v "$STORE_VOLUME:/nix" \
  -w /work \
  "$IMAGE_TAG" \
  "${@:-bash}"
