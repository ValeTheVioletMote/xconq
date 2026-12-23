#!/bin/bash
# Run a command in the pinned Mercurius development container.
# Usage: in-container.sh COMMAND [ARGS...]
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
image=${MERCURIUS_CONTAINER_IMAGE:-localhost/mercurius-dev:latest}

if ! command -v podman >/dev/null 2>&1; then
  echo "podman is required for the containerized build" >&2
  exit 1
fi

if ! podman image exists "$image" >/dev/null 2>&1; then
  echo "building container image $image" >&2
  podman build -t "$image" -f "$repo_root/mercurius/containers/dev.Containerfile" "$repo_root"
fi

exec podman run --rm \
  -v "$repo_root:/src" -w /src \
  "$image" "$@"
