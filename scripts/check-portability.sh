#!/bin/bash
# Static guardrail: Mercurius game/core/UI Odin code must stay portable and must
# not exclude Windows as a compile target. Linux-only host/packaging helpers are
# allowed in scripts, but Odin sources should use portable core APIs and SDL3.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$repo_root"

mapfile -t odin_files < <(find app engine gdl net oracle preview spikes tools trace ui -type f -name '*.odin' | LC_ALL=C sort)
if [ "${#odin_files[@]}" -eq 0 ]; then
  echo "ERROR: no Odin sources found" >&2
  exit 1
fi

fail=0
for f in "${odin_files[@]}"; do
  if grep -nE 'core:sys/(posix|linux|darwin|unix|freebsd)|vendor:(x11|glfw|raylib|wgpu|vulkan)|when[[:space:]]+ODIN_OS|ODIN_OS[[:space:]]*(==|!=)' "$f"; then
    echo "portability issue in $f (OS-specific import/conditional or OS-excluding backend)" >&2
    fail=1
  fi
  if grep -nE '"/proc/|"/dev/' "$f"; then
    echo "portability issue in $f (hard-coded Unix-only path)" >&2
    fail=1
  fi
done
if [ "$fail" -ne 0 ]; then
  exit 1
fi

echo "OK: ${#odin_files[@]} Odin files use portable core/SDL3 APIs; Windows target retained"
