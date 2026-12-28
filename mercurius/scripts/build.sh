#!/bin/bash
# Build the Mercurius headless CLI and the M1 SDL3 platform spike.
# Outputs stay under out/mercurius/bin/ (ignored by git).
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

"$script_dir/fetch-odin.sh"

run_build() {
  local runner=()
  if [ "${MERCURIUS_NATIVE:-0}" != "1" ] && command -v podman >/dev/null 2>&1; then
    runner=("$script_dir/in-container.sh")
  fi
  "${runner[@]}" bash -lc '
    set -euo pipefail
    mkdir -p out/mercurius/bin out/mercurius/lib
    cc -O2 -fPIC -c mercurius/ui/font_system.c -o out/mercurius/lib/font_system.o
    out/odin/odin build mercurius/app -collection:mercurius=mercurius \
      -out:out/mercurius/bin/xconq -o:speed \
      -extra-linker-flags:out/mercurius/lib/font_system.o
    out/odin/odin build mercurius/spikes/sdl3 -collection:mercurius=mercurius \
      -out:out/mercurius/bin/mercurius-sdl3-spike -o:speed
    out/odin/odin build mercurius/preview -collection:mercurius=mercurius \
      -out:out/mercurius/bin/mercurius -o:speed \
      -extra-linker-flags:out/mercurius/lib/font_system.o
    out/odin/odin build mercurius/tools/gen_defs -collection:mercurius=mercurius \
      -out:out/mercurius/bin/gen-defs -o:speed
  '
}

run_build
echo "built: out/mercurius/bin/xconq"
echo "built: out/mercurius/bin/mercurius-sdl3-spike"
echo "built: out/mercurius/bin/mercurius"
echo "built: out/mercurius/bin/gen-defs"
