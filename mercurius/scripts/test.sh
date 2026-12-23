#!/bin/bash
# M0/M1 verification lane: build Odin app, run package tests, inventory golden,
# historical oracle init/trace goldens, and the SDL3 headless/X11 platform spike.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"

"$script_dir/check-portability.sh"
"$script_dir/fetch-odin.sh"
"$script_dir/build-oracle.sh"
"$script_dir/build.sh"
"$script_dir/gen-defs.sh" --check

run_in_container() {
  if [ "${MERCURIUS_NATIVE:-0}" != "1" ] && command -v podman >/dev/null 2>&1; then
    "$script_dir/in-container.sh" bash -lc "$1"
  else
    bash -lc "$1"
  fi
}

echo "== Odin package tests =="
run_in_container '
  set -euo pipefail
  for pkg in gdl engine trace ui oracle; do
    echo "-- odin test mercurius/$pkg"
    out/odin/odin test "mercurius/$pkg" -collection:mercurius=mercurius \
      -define:ODIN_TEST_THREADS=1
  done
'

bin="$repo_root/out/mercurius/bin/xconq"
tmp="$repo_root/out/mercurius/tmp"
mkdir -p "$tmp"

echo "== CLI and inventory golden =="
"$bin" version | grep -q '^Mercurius '
"$bin" inventory --out "$tmp/inventory.tsv" >/dev/null
diff -u mercurius/tests/golden/inventory.tsv "$tmp/inventory.tsv"
grep -q '^action=24 task=17 plan=6 command=104 table=321 ' <("$bin" inventory)

echo "== GDL parser/model and generated definitions =="
"$bin" gdl-parse lib/duel.g | grep -q 'parsed 10 top-level forms'
"$bin" gdl-check | grep -q 'GDL library files parsed without diagnostics'
"$bin" gdl-model --module duel --state \
  | grep -q 'state types=3 tables=2 globals=6 sides=2 units=2 .* roundtrip=ok'

echo "== Trace parser fixtures =="
"$bin" trace-check mercurius/tests/traces/duel_move.ftrace | grep -q 'oracle=1 ferrugo=1'
"$bin" trace-check mercurius/tests/traces/combat.ftrace | grep -q 'oracle=1 ferrugo=1'
if "$bin" trace-check mercurius/tests/traces/malformed_missing_game.ftrace >/dev/null 2>&1; then
  echo "malformed trace unexpectedly accepted" >&2
  exit 1
fi

echo "== Historical oracle initialization golden =="
"$bin" oracle-init --module duel > "$tmp/duel_init.txt"
diff -u mercurius/tests/golden/duel_init.txt "$tmp/duel_init.txt"

echo "== Historical oracle trace events/state =="
"$bin" oracle-trace mercurius/tests/traces/duel_move.ftrace > "$tmp/duel_move_1.txt"
"$bin" oracle-trace mercurius/tests/traces/duel_move.ftrace > "$tmp/duel_move_2.txt"
cmp "$tmp/duel_move_1.txt" "$tmp/duel_move_2.txt"
awk '/^\[events\]$/{p=1;next}/^\[state\]$/{p=0}p' "$tmp/duel_move_1.txt" \
  | diff -u mercurius/tests/golden/duel_move_events.txt -
if grep -Eq 'elapsed-real-time|zz-run-serial-number|run-serial-number|\(filename ' "$tmp/duel_move_1.txt"; then
  echo "nondeterministic save fields were not removed" >&2
  exit 1
fi

"$bin" oracle-trace mercurius/tests/traces/combat.ftrace > "$tmp/combat_1.txt"
"$bin" oracle-trace mercurius/tests/traces/combat.ftrace > "$tmp/combat_2.txt"
cmp "$tmp/combat_1.txt" "$tmp/combat_2.txt"
awk '/^\[events\]$/{p=1;next}/^\[state\]$/{p=0}p' "$tmp/combat_1.txt" \
  | diff -u mercurius/tests/golden/combat_events.txt -
grep -q '(hp 8)' "$tmp/combat_1.txt"
grep -q '(acp-per-turn 2)' "$tmp/combat_1.txt"

echo "== SDL3 software-framebuffer platform spike and preview =="
run_in_container '
  set -euo pipefail
  export SDL_VIDEODRIVER=dummy
  out=$(out/mercurius/bin/mercurius-sdl3-spike --frames 2)
  echo "$out"
  echo "$out" | grep -q "SDL3 spike OK"
  echo "$out" | grep -q "clipboard=mercurius-clipboard-spike"

  preview=$(out/mercurius/bin/mercurius --frames 1 --screenshot out/mercurius/tmp/preview.ppm)
  echo "$preview"
  echo "$preview" | grep -q "Mercurius preview OK"
  test -s out/mercurius/tmp/preview.ppm

  # Also exercise the real X11 window backend under a private Xvfb.
  Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp >out/mercurius/tmp/mercurius-xvfb.log 2>&1 &
  xp=$!
  trap "kill $xp 2>/dev/null || true" EXIT
  sleep 1
  DISPLAY=:99 XDG_RUNTIME_DIR=/tmp out/mercurius/bin/mercurius-sdl3-spike --frames 2 \
    | grep -q "SDL3 spike OK"
  DISPLAY=:99 XDG_RUNTIME_DIR=/tmp out/mercurius/bin/mercurius --frames 1 \
    | grep -q "Mercurius preview OK"
  kill $xp 2>/dev/null || true
  wait $xp 2>/dev/null || true
  trap - EXIT
'

echo "OK: Mercurius M0-M2 verification lane passed"
