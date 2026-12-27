#!/bin/bash
# P6 automated mouse-only acceptance matrix: real pointer/hot-region events for
# menus, setup, map actions, dynamic action panel, unit list, minimap, zoom and
# deterministic replay golden comparison (no click-cell/select-unit shortcuts).
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

bin="$repo_root/out/mercurius/bin/xconq"
tmp="$repo_root/out/mercurius/tmp/p6_mouse_matrix"
rm -rf "$tmp"
mkdir -p "$tmp"

for spec in \
  "attack:mercurius/tests/fixtures/m6_attack.g" \
  "transport:mercurius/tests/fixtures/m5_transport.g" \
  "econ:mercurius/tests/fixtures/m7_economy.g" \
  "research:mercurius/tests/fixtures/m17_research.g" \
  "weather:mercurius/tests/fixtures/m10_weather_fog.g"; do
  name=${spec%%:*}
  game=${spec#*:}
  "$bin" save-state --game "$game" --seed 12345 \
    --out "$tmp/$name.mrcs" --save-root . >/dev/null
done

template="mercurius/tests/ui/m17_mouse_only_matrix.ui"
if grep -Eq '^[[:space:]]*(click-cell|select-unit|choose-action|menu|command|open)[[:space:]]' "$template"; then
  echo "mouse-only matrix unexpectedly uses non-pointer shortcuts" >&2
  exit 1
fi
for run in 1 2; do
  sed -e "s|@TMP@|$tmp|g" -e "s|@RUN@|$run|g" "$template" > "$tmp/mouse_$run.ui"
  "$bin" ui-script --lib lib --save-root "$tmp" --script "$tmp/mouse_$run.ui" \
    > "$tmp/mouse_$run.out" 2> "$tmp/mouse_$run.err"
  test ! -s "$tmp/mouse_$run.err"
  test -s "$tmp/mouse_$run.out"
done
cmp "$tmp/mouse_1.out" "$tmp/mouse_2.out"
cmp "$tmp/mouse_1.ppm" "$tmp/mouse_2.ppm"
grep -q 'action-done' "$tmp/mouse_1.out"
grep -q 'ok disembark' "$tmp/mouse_1.out"
grep -q 'ok research' "$tmp/mouse_1.out"
grep -q 'Start.*fantasy' "$tmp/mouse_1.out"
grep -q 'Start.*galaxy' "$tmp/mouse_1.out"
grep -q 'Start.*ww2s-42' "$tmp/mouse_1.out"
grep -q 'Start.*duel' "$tmp/mouse_1.out"

echo "OK: P6 mouse-only matrix passed (dual-run deterministic)"
