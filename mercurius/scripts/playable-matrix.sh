#!/bin/bash
# P5 automated playable matrix: representative modules/genres and every core
# player-facing flow through structured UI commands, plus deterministic replay,
# audio-asset decode, fog/weather projection, and AI-turn frame/leak smoke.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

bin="$repo_root/out/mercurius/bin/xconq"
tmp="$repo_root/out/mercurius/tmp/m17_playable_matrix"
rm -rf "$tmp"
mkdir -p "$tmp"

# Build deterministic fixture checkpoints used by the structured UI scenarios.
for spec in \
  "attack:mercurius/tests/fixtures/m6_attack.g" \
  "transport:mercurius/tests/fixtures/m5_transport.g" \
  "econ:mercurius/tests/fixtures/m7_economy.g" \
  "research:mercurius/tests/fixtures/m17_research.g" \
  "terrain:mercurius/tests/fixtures/m17_terrain.g" \
  "weather:mercurius/tests/fixtures/m10_weather_fog.g"; do
  name=${spec%%:*}
  game=${spec#*:}
  "$bin" save-state --game "$game" --seed 12345 \
    --out "$tmp/$name.mrcs" --save-root . >/dev/null
done

template="mercurius/tests/ui/m17_playable_matrix.ui"
if grep -Eq '^[[:space:]]*command[[:space:]]' "$template"; then
  echo "playable matrix unexpectedly uses raw command syntax" >&2
  exit 1
fi
for run in 1 2; do
  sed -e "s|@TMP@|$tmp|g" -e "s|@RUN@|$run|g" "$template" > "$tmp/matrix_$run.ui"
  "$bin" ui-script --lib lib --save-root . --script "$tmp/matrix_$run.ui" \
    > "$tmp/matrix_$run.out" 2> "$tmp/matrix_$run.err"
  test ! -s "$tmp/matrix_$run.err"
  test -s "$tmp/matrix_$run.out"
done
cmp "$tmp/matrix_1.out" "$tmp/matrix_2.out"
cmp "$tmp/weather_1.ppm" "$tmp/weather_2.ppm"
grep -q 'action-done' "$tmp/matrix_1.out"
grep -q 'ok fin' "$tmp/matrix_1.out"
grep -q 'ok research' "$tmp/matrix_1.out"
grep -q 'Design edit undone' "$tmp/matrix_1.out"

# Fog/weather projection invariants (hidden weather views are side-filtered).
"$bin" state-projection --game mercurius/tests/fixtures/m10_weather_fog.g --side 1 \
  > "$tmp/weather_proj_a.txt"
"$bin" state-projection --game mercurius/tests/fixtures/m10_weather_fog.g --side 1 \
  > "$tmp/weather_proj_b.txt"
cmp "$tmp/weather_proj_a.txt" "$tmp/weather_proj_b.txt"
grep -q '^wind-view ' "$tmp/weather_proj_a.txt"
grep -q '^cloud-view ' "$tmp/weather_proj_a.txt"
grep -q '^material-view ' "$tmp/weather_proj_a.txt"

# Classic audio assets decode and scale headlessly without opening a device.
"$bin" audio-probe --sounds sounds --cue laser --volume 80 \
  | grep -q '^audio cue=laser samples=[1-9][0-9]* rate=22050 ok=true$'
"$bin" audio-probe --sounds sounds --cue pop --volume 100 \
  | grep -q '^audio cue=pop samples=[1-9][0-9]* rate=22050 ok=true$'
if "$bin" audio-probe --sounds sounds --cue ../laser >/dev/null 2>&1; then
  echo "audio-probe accepted unsafe cue name" >&2
  exit 1
fi

# AI-active incremental turn stepping + framebuffer draw (leak tracking is
# enforced by the Odin UI package test lane).
"$bin" ui-benchmark --module fantasy --start --frames 30 \
  | tee "$tmp/fantasy_bench.txt"
grep -q 'avg_ms=' "$tmp/fantasy_bench.txt"

echo "OK: P5 playable matrix passed"
