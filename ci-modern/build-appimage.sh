#!/bin/bash
# Entry point for the modernized build:
#   1. build the ci-modern/Containerfile (Ubuntu 18.04/glibc 2.27,
#      Tcl/Tk 9 built from source),
#   2. run ci-modern/inner-build.sh inside it (strict build, glibc-floor
#      check, staged-AppDir smoke test, pack).
#
# Output lands in <repo>/out/Xconq-modern.AppImage unless overridden:
#   ci-modern/build-appimage.sh [output-dir]
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-"$root/out"}
image=xconq-modern-build:latest

echo "== [1/2] Building CI image $image =="
podman build -t "$image" -f "$root/ci-modern/Containerfile" "$root/ci-modern"

echo "== [2/2] Building and packaging Xconq (modern Tcl/Tk 9 build) =="
mkdir -p "$out"
podman run --rm \
  -v "$root:/src:ro" \
  -v "$out:/out" \
  "$image" bash /src/ci-modern/inner-build.sh

echo "== Result =="
ls -l "$out/Xconq-modern.AppImage"
