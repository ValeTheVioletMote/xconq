#!/bin/bash
# Entry point for the preservation build. Runs the whole pipeline:
#   1. build the ci/Containerfile (toolchain + appimagetool),
#   2. run ci/inner-build.sh inside it (build, stage, pack).
#
# Output lands in <repo>/out/ unless overridden:
#   ci/build-appimage.sh [output-dir]
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-"$root/out"}
image=xconq-2024-build:latest

echo "== [1/2] Building CI image $image =="
podman build -t "$image" -f "$root/ci/Containerfile" "$root/ci"

echo "== [2/2] Building and packaging Xconq =="
mkdir -p "$out"
# The repo is mounted read-only; all work happens in the container and in $out.
podman run --rm \
  -v "$root:/src:ro" \
  -v "$out:/out" \
  "$image" bash /src/ci/inner-build.sh

echo "== Result =="
ls -l "$out"
