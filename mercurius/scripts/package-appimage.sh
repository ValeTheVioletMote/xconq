#!/bin/bash
# Build and package the launchable Mercurius progress preview AppImage.
# Output: <repo>/out/Xconq-mercurius.AppImage
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

"$script_dir/build.sh"

if command -v podman >/dev/null 2>&1; then
  "$script_dir/in-container.sh" bash -lc 'bash mercurius/scripts/package-inner.sh'
else
  echo "podman is required for the reproducible AppImage packaging image" >&2
  exit 1
fi

ls -lh "$repo_root/out/Xconq-mercurius.AppImage"
