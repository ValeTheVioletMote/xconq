#!/bin/bash
# Fetch and verify the pinned Odin compiler release into out/odin.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
version=dev-2026-12
sha256_linux=ba6a84b22abf05827792352b859a573ddca5c25c7fd1743ca9194609b11fec01
url="https://github.com/odin-lang/Odin/releases/download/${version}/odin-linux-amd64-${version}.tar.gz"

out_root="$repo_root/out"
odin_root="$out_root/odin"
download_dir="$out_root/odin-download"
archive="$download_dir/odin-linux-amd64-${version}.tar.gz"

if [ -x "$odin_root/odin" ] && "$odin_root/odin" version 2>/dev/null | grep -q "$version"; then
  echo "Odin $version already present at $odin_root"
  exit 0
fi

mkdir -p "$download_dir"
if [ ! -f "$archive" ] || ! printf '%s  %s\n' "$sha256_linux" "$archive" | sha256sum -c - >/dev/null 2>&1; then
  curl -fL --max-time 180 -o "$archive.tmp" "$url"
  printf '%s  %s\n' "$sha256_linux" "$archive.tmp" | sha256sum -c -
  mv "$archive.tmp" "$archive"
fi

rm -rf "$odin_root"
mkdir -p "$odin_root"
tar -xzf "$archive" -C "$odin_root" --strip-components=1
"$odin_root/odin" version
