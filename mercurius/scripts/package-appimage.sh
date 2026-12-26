#!/bin/bash
# Build and package the launchable Mercurius AppImage using the pinned glibc
# 2.31 packaging image, then verify the resulting artifact glibc floor.
# Output: <repo>/out/Xconq-mercurius.AppImage
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

if ! command -v podman >/dev/null 2>&1; then
  echo "podman is required for the reproducible AppImage packaging image" >&2
  exit 1
fi

image=${MERCURIUS_PACKAGE_IMAGE:-localhost/mercurius-package:latest}
if ! podman image exists "$image" >/dev/null 2>&1; then
  echo "building packaging image $image"
  podman build -t "$image" -f mercurius/containers/package.Containerfile "$repo_root"
fi

podman run --rm   -v "$repo_root:/src" -w /src   "$image" bash -lc 'bash mercurius/scripts/build.sh && bash mercurius/scripts/package-inner.sh'

ls -lh "$repo_root/out/Xconq-mercurius.AppImage"
