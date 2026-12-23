#!/bin/bash
# Regenerate/check Mercurius's checked-in Odin definitions from kernel/*.def.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

if [ "${MERCURIUS_NATIVE:-0}" != "1" ] && command -v podman >/dev/null 2>&1; then
  "$script_dir/in-container.sh" bash -lc '
    set -euo pipefail
    out/odin/odin build mercurius/tools/gen_defs -collection:mercurius=mercurius \
      -out:out/mercurius/bin/gen-defs -o:speed
    if [ "${1:-}" = "--check" ]; then
      out/mercurius/bin/gen-defs --check
    else
      out/mercurius/bin/gen-defs
    fi
  ' bash "${1:-}"
else
  out/odin/odin build mercurius/tools/gen_defs -collection:mercurius=mercurius \
    -out:out/mercurius/bin/gen-defs -o:speed
  if [ "${1:-}" = "--check" ]; then
    out/mercurius/bin/gen-defs --check
  else
    out/mercurius/bin/gen-defs
  fi
fi
