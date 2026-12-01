#!/usr/bin/env bash
# Run a command inside the project's Nix build container.
# Usage: docker/nix-shell.sh <command...>
# With no args, drops into an interactive shell.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
IMAGE_TAG="logos-forum-nix:latest"

docker build -q -f docker/Dockerfile.nix -t "$IMAGE_TAG" docker >/dev/null

TTY_FLAG=""
if [ -t 0 ] && [ -t 1 ]; then
  TTY_FLAG="-it"
fi

docker run --rm $TTY_FLAG \
  -v "$(pwd):/work" \
  -w /work \
  "$IMAGE_TAG" \
  "${@:-bash}"
