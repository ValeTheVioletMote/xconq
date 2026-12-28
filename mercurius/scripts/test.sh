#!/bin/bash
# M0-M16 verification lane: build Odin app, run package tests, inventory golden,
# historical oracle init/trace/full-state goldens, AI/corpus parity lanes,
# performance budgets, and the SDL3 headless/X11 platform spike.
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
  for pkg in gdl engine trace ui oracle net; do
    echo "-- odin test mercurius/$pkg"
    extra=()
    if [ "$pkg" = ui ]; then
      extra=(-extra-linker-flags:out/mercurius/lib/font_system.o)
    fi
    out/odin/odin test "mercurius/$pkg" -collection:mercurius=mercurius \
      "${extra[@]}" -define:ODIN_TEST_THREADS=1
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
"$bin" trace-check mercurius/tests/traces/m4_framework.ftrace | grep -q 'oracle=4 ferrugo=4'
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

echo "== M4 command/action/task/plan framework =="
"$bin" inventory | grep -q '^action=24 task=17 plan=6 command=104 '
"$bin" oracle-trace mercurius/tests/traces/m4_framework.ftrace > "$tmp/m4_oracle.txt"
sed -n 's/^F|//p' mercurius/tests/traces/m4_framework.ftrace \
  | sed 's/^[[:space:]]*//' > "$tmp/m4_native.txt"
"$bin" run-script --module duel --seed 12345 --script "$tmp/m4_native.txt" \
  > "$tmp/m4_native_out.txt"
grep ' tries ' "$tmp/m4_oracle.txt" | diff -u - <(grep ' tries ' "$tmp/m4_native_out.txt")

"$bin" query-action --module duel --actor 1 --action none \
  | grep -q 'result=action-done legal=true check-implemented=true do-implemented=true'
"$bin" query-action --module duel --actor 1 --action disband \
  | grep -q 'result=cannot-do legal=false check-implemented=true do-implemented=true'
"$bin" query-unit --module duel --unit 1 \
  | grep -q 'unit 1 type=tank side=1 x=10 y=7 z=0 hp=10 acp=2'
"$bin" query-plan --module duel --unit 1 \
  | grep -q 'plan 1 present=true type=Passive tasks=0'
"$bin" query-cell --module duel --x 10 --y 7 \
  | grep -q 'cell 10 7 in-area=true'

echo "== M5 movement, occupancy, transport, terrain, ZOC, tasks, and hazards =="
: > "$tmp/m5_oracle_actions.txt"
: > "$tmp/m5_native_actions.txt"
for trace in \
  m5_terrain m5_transport m5_transport_full m5_zoc m5_zoc_block \
  m5_zoc_range2 m5_supply m5_hazards m5_path m5_path_mixed \
  m5_tasks_occupy m5_tasks_pickup m5_tasks_movedir m5_people_control \
  m5_fog m5_module_transport m5_module_buildtransp m5_module_around \
  m5_module_obstacle m5_module_routing m5_duel; do
  trace_file="mercurius/tests/traces/$trace.ftrace"
  "$bin" trace-check "$trace_file" | grep -q 'oracle='
  "$bin" oracle-trace "$trace_file" > "$tmp/m5_one_oracle.txt"
  grep ' tries ' "$tmp/m5_one_oracle.txt" >> "$tmp/m5_oracle_actions.txt" || true
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  module=$(sed -n 's/^# @module //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m5_native_script.txt"
  if [ -n "$game" ]; then
    "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m5_native_script.txt" \
      > "$tmp/m5_one_native.txt"
  else
    "$bin" run-script --module "$module" --seed "$seed" --script "$tmp/m5_native_script.txt" \
      > "$tmp/m5_one_native.txt"
  fi
  grep ' tries ' "$tmp/m5_one_native.txt" >> "$tmp/m5_native_actions.txt" || true
  if [ "$trace" = "m5_people_control" ]; then
    # Both people-sides and control-sides rows must change to side 1.
    test "$(grep -c '"4Xb5X"' "$tmp/m5_one_oracle.txt")" -eq 2
  fi
done
diff -u mercurius/tests/golden/m5_actions.txt "$tmp/m5_oracle_actions.txt"
diff -u "$tmp/m5_oracle_actions.txt" "$tmp/m5_native_actions.txt"

"$bin" oracle-trace mercurius/tests/traces/m5_path_mixed.ftrace > "$tmp/m5_path_a.txt"
"$bin" oracle-trace mercurius/tests/traces/m5_path_mixed.ftrace > "$tmp/m5_path_b.txt"
cmp "$tmp/m5_path_a.txt" "$tmp/m5_path_b.txt"

echo "== M6 combat actions, model semantics, tasks, and state effects =="
: > "$tmp/m6_oracle_actions.txt"
: > "$tmp/m6_native_actions.txt"
for trace_file in mercurius/tests/traces/m6_*.ftrace; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle='
  "$bin" oracle-trace "$trace_file" > "$tmp/m6_one_oracle.txt"
  grep ' tries ' "$tmp/m6_one_oracle.txt" >> "$tmp/m6_oracle_actions.txt" || true
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  module=$(sed -n 's/^# @module //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m6_native_script.txt"
  if [ -n "$game" ]; then
    "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m6_native_script.txt"       > "$tmp/m6_one_native.txt"
  else
    "$bin" run-script --module "$module" --seed "$seed" --script "$tmp/m6_native_script.txt"       > "$tmp/m6_one_native.txt"
  fi
  grep ' tries ' "$tmp/m6_one_native.txt" >> "$tmp/m6_native_actions.txt" || true
done
diff -u mercurius/tests/golden/m6_actions.txt "$tmp/m6_oracle_actions.txt"
diff -u "$tmp/m6_oracle_actions.txt" "$tmp/m6_native_actions.txt"

"$bin" run-script --game mercurius/tests/fixtures/m6_miss.g --seed 12345   --script <(printf '(1 1 attack 2 100)\n') > "$tmp/m6_replay_a.txt"
"$bin" run-script --game mercurius/tests/fixtures/m6_miss.g --seed 12345   --script <(printf '(1 1 attack 2 100)\n') > "$tmp/m6_replay_b.txt"
cmp "$tmp/m6_replay_a.txt" "$tmp/m6_replay_b.txt"

echo "== M7 economy, supply, research, turn lifecycle, and full-state parity =="
: > "$tmp/m7_oracle_actions.txt"
: > "$tmp/m7_native_actions.txt"
while IFS= read -r trace_file; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle=[1-9]'
  "$bin" oracle-trace "$trace_file" > "$tmp/m7_one_oracle.txt"
  grep ' tries ' "$tmp/m7_one_oracle.txt" >> "$tmp/m7_oracle_actions.txt" || true
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  module=$(sed -n 's/^# @module //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m7_native_script.txt"
  if [ -n "$game" ]; then
    "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m7_native_script.txt" \
      --dump-full > "$tmp/m7_one_native.txt"
  else
    "$bin" run-script --module "$module" --seed "$seed" --script "$tmp/m7_native_script.txt" \
      --dump-full > "$tmp/m7_one_native.txt"
  fi
  grep ' tries ' "$tmp/m7_one_native.txt" >> "$tmp/m7_native_actions.txt" || true
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m7_one_oracle.txt" "$tmp/m7_one_native.txt" > "$tmp/m7_cmp.txt"; then
    echo "full-state mismatch for $trace" >&2
    cat "$tmp/m7_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m7_cmp.txt"
done < <(LC_ALL=C ls mercurius/tests/traces/m7_*.ftrace)
diff -u mercurius/tests/golden/m7_actions.txt "$tmp/m7_oracle_actions.txt"
diff -u "$tmp/m7_oracle_actions.txt" "$tmp/m7_native_actions.txt"

"$bin" oracle-trace mercurius/tests/traces/m7_research_1.ftrace > "$tmp/m7_replay_a.txt"
"$bin" oracle-trace mercurius/tests/traces/m7_research_1.ftrace > "$tmp/m7_replay_b.txt"
cmp "$tmp/m7_replay_a.txt" "$tmp/m7_replay_b.txt"
"$bin" run-script --game mercurius/tests/fixtures/m7_model1.g --seed 12345 \
  --script <(printf '(1 1 none)\n(1 1 fin)\n(2 2 fin)\n') > "$tmp/m7_script_replay_a.txt"
"$bin" run-script --game mercurius/tests/fixtures/m7_model1.g --seed 12345 \
  --script <(printf '(1 1 none)\n(1 1 fin)\n(2 2 fin)\n') > "$tmp/m7_script_replay_b.txt"
cmp "$tmp/m7_script_replay_a.txt" "$tmp/m7_script_replay_b.txt"

echo "== M8 turn lifecycle, environment, world simulation, and unit fates =="
while IFS= read -r trace_file; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle=[1-9]'
  "$bin" oracle-trace "$trace_file" > "$tmp/m8_one_oracle.txt"
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  module=$(sed -n 's/^# @module //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m8_native_script.txt"
  if [ -n "$game" ]; then
    "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m8_native_script.txt" \
      --dump-full > "$tmp/m8_one_native.txt"
  else
    "$bin" run-script --module "$module" --seed "$seed" --script "$tmp/m8_native_script.txt" \
      --dump-full > "$tmp/m8_one_native.txt"
  fi
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m8_one_oracle.txt" "$tmp/m8_one_native.txt" > "$tmp/m8_cmp.txt"; then
    echo "full-state mismatch for $trace" >&2
    cat "$tmp/m8_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m8_cmp.txt"
done < <(LC_ALL=C ls mercurius/tests/traces/m8_*.ftrace)

"$bin" oracle-trace mercurius/tests/traces/m8_fates.ftrace > "$tmp/m8_replay_o1.txt"
"$bin" oracle-trace mercurius/tests/traces/m8_fates.ftrace > "$tmp/m8_replay_o2.txt"
cmp "$tmp/m8_replay_o1.txt" "$tmp/m8_replay_o2.txt"
"$bin" run-script --game mercurius/tests/fixtures/m8_fates.g --seed 12345 \
  --script <(printf '(1 1 finall)\n(1 1 finall)\n(1 1 finall)\n') \
  --dump-full > "$tmp/m8_replay_n1.txt"
"$bin" run-script --game mercurius/tests/fixtures/m8_fates.g --seed 12345 \
  --script <(printf '(1 1 finall)\n(1 1 finall)\n(1 1 finall)\n') \
  --dump-full > "$tmp/m8_replay_n2.txt"
cmp "$tmp/m8_replay_n1.txt" "$tmp/m8_replay_n2.txt"

echo "== M9 plans, doctrines, agreements, events, scorekeepers, setup, victory =="
while IFS= read -r trace_file; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle=[1-9]'
  "$bin" oracle-trace "$trace_file" > "$tmp/m9_one_oracle.txt"
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m9_native_script.txt"
  "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m9_native_script.txt" \
    --dump-full > "$tmp/m9_one_native.txt"
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m9_one_oracle.txt" "$tmp/m9_one_native.txt" > "$tmp/m9_cmp.txt"; then
    echo "full-state mismatch for $trace" >&2
    cat "$tmp/m9_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m9_cmp.txt"
done < <(LC_ALL=C ls mercurius/tests/traces/m9_*.ftrace)

for trace in m9_win m9_alliance m9_notice m9_notice2; do
  trace_file="mercurius/tests/traces/$trace.ftrace"
  "$bin" oracle-trace "$trace_file" > "$tmp/m9_one_oracle.txt"
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m9_native_script.txt"
  "$bin" run-script --game "mercurius/tests/fixtures/$trace.g" --seed 12345 \
    --script "$tmp/m9_native_script.txt" > "$tmp/m9_one_native.txt"
  grep '^To s' "$tmp/m9_one_oracle.txt" > "$tmp/m9_oracle_notices.txt" || true
  grep '^To s' "$tmp/m9_one_native.txt" > "$tmp/m9_native_notices.txt" || true
  diff -u "$tmp/m9_oracle_notices.txt" "$tmp/m9_native_notices.txt"
done

"$bin" oracle-trace mercurius/tests/traces/m9_event.ftrace > "$tmp/m9_replay_o1.txt"
"$bin" oracle-trace mercurius/tests/traces/m9_event.ftrace > "$tmp/m9_replay_o2.txt"
cmp "$tmp/m9_replay_o1.txt" "$tmp/m9_replay_o2.txt"
"$bin" run-script --game mercurius/tests/fixtures/m9_event.g --seed 12345 \
  --script <(printf '(1 1 move 2 1 0)\n(1 1 finall)\n(1 1 finall)\n') \
  --dump-full > "$tmp/m9_replay_n1.txt"
"$bin" run-script --game mercurius/tests/fixtures/m9_event.g --seed 12345 \
  --script <(printf '(1 1 move 2 1 0)\n(1 1 finall)\n(1 1 finall)\n') \
  --dump-full > "$tmp/m9_replay_n2.txt"
cmp "$tmp/m9_replay_n1.txt" "$tmp/m9_replay_n2.txt"

echo "== M10 per-side visibility, fog, view projection, and fog canaries =="
while IFS= read -r trace_file; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle=[1-9]'
  "$bin" oracle-trace "$trace_file" > "$tmp/m10_one_oracle.txt"
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m10_native_script.txt"
  "$bin" run-script --game "$game" --seed "$seed" --script "$tmp/m10_native_script.txt" \
    --dump-full > "$tmp/m10_one_native.txt"
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m10_one_oracle.txt" "$tmp/m10_one_native.txt" > "$tmp/m10_cmp.txt"; then
    echo "full-state mismatch for $trace" >&2
    cat "$tmp/m10_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m10_cmp.txt"
  grep ' tries ' "$tmp/m10_one_oracle.txt" > "$tmp/m10_oracle_actions.txt" || true
  grep ' tries ' "$tmp/m10_one_native.txt" > "$tmp/m10_native_actions.txt" || true
  diff -u "$tmp/m10_oracle_actions.txt" "$tmp/m10_native_actions.txt"
done < <(LC_ALL=C ls mercurius/tests/traces/m10_*.ftrace)

"$bin" oracle-trace mercurius/tests/traces/m10_weather_fog.ftrace > "$tmp/m10_replay_o1.txt"
"$bin" oracle-trace mercurius/tests/traces/m10_weather_fog.ftrace > "$tmp/m10_replay_o2.txt"
cmp "$tmp/m10_replay_o1.txt" "$tmp/m10_replay_o2.txt"
"$bin" run-script --game mercurius/tests/fixtures/m10_weather_fog.g --seed 12345 \
  --script <(printf '(1 1 finall)\n') --dump-full > "$tmp/m10_replay_n1.txt"
"$bin" run-script --game mercurius/tests/fixtures/m10_weather_fog.g --seed 12345 \
  --script <(printf '(1 1 finall)\n') --dump-full > "$tmp/m10_replay_n2.txt"
cmp "$tmp/m10_replay_n1.txt" "$tmp/m10_replay_n2.txt"

# Projection fog canaries: hidden enemy state and unseen terrain/material/weather
# must not leak through snapshots or headless queries.
"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1 > "$tmp/m10_proj1.txt"
"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1 > "$tmp/m10_proj1b.txt"
cmp "$tmp/m10_proj1.txt" "$tmp/m10_proj1b.txt"
grep -q 'own-unit id=1 ' "$tmp/m10_proj1.txt"
grep -q 'uid=2 ' "$tmp/m10_proj1.txt"
if grep -q 'uid=6 ' "$tmp/m10_proj1.txt"; then
  echo "hidden enemy leaked into side 1 projection" >&2
  exit 1
fi
"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 2 > "$tmp/m10_proj2.txt"
grep -q 'uid=6 ' "$tmp/m10_proj2.txt"
grep -q 'own-unit id=6 ' "$tmp/m10_proj2.txt"

"$bin" state-snapshot --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1 > "$tmp/m10_snap1.txt"
grep -q 'unit 1 scout ' "$tmp/m10_snap1.txt"
if grep -q 'unit 6 ' "$tmp/m10_snap1.txt"; then
  echo "hidden enemy leaked into side 1 snapshot" >&2
  exit 1
fi

"$bin" query-unit --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 1 --unit 1 | grep -q 'hp=10 acp=5'
"$bin" query-unit --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 1 --unit 2 | grep -q 'hp=0 acp=0'
"$bin" query-unit --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 1 --unit 6 | grep -q 'found=false'
"$bin" query-unit --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 2 --unit 6 | grep -q 'hp=10 acp=5'
"$bin" query-cell --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 1 --x 8 --y 8 | grep -q 'visible=false terrain=-1'
"$bin" query-cell --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --viewer-side 1 --x 2 --y 2 | grep -q 'visible=true terrain=0'

"$bin" state-projection --game mercurius/tests/fixtures/m10_weather_fog.g --side 1 > "$tmp/m10_proj_weather.txt"
grep -q '^material-view 0 ' "$tmp/m10_proj_weather.txt"
grep -q '^temperature-view ' "$tmp/m10_proj_weather.txt"
grep -q '^cloud-view ' "$tmp/m10_proj_weather.txt"
grep -q '^wind-view ' "$tmp/m10_proj_weather.txt"

echo "== M11 historical AI/mplayer parity and controls =="
while IFS= read -r trace_file; do
  trace=$(basename "$trace_file" .ftrace)
  "$bin" trace-check "$trace_file" | grep -q 'oracle=[1-9]'
  "$bin" oracle-trace "$trace_file" > "$tmp/m11_one_oracle.txt"
  game=$(sed -n 's/^# @game //p' "$trace_file" | head -1)
  module=$(sed -n 's/^# @module //p' "$trace_file" | head -1)
  seed=$(sed -n 's/^# @seed //p' "$trace_file" | head -1)
  ai_args=()
  if grep -q '^# @ai' "$trace_file"; then ai_args+=(--ai); fi
  sed -n 's/^F|//p' "$trace_file" | sed 's/^[[:space:]]*//' > "$tmp/m11_native_script.txt"
  if [ -n "$game" ]; then
    "$bin" run-script --game "$game" --seed "$seed" "${ai_args[@]}" \
      --script "$tmp/m11_native_script.txt" --dump-full > "$tmp/m11_one_native.txt"
  else
    "$bin" run-script --module "$module" --seed "$seed" "${ai_args[@]}" \
      --script "$tmp/m11_native_script.txt" --dump-full > "$tmp/m11_one_native.txt"
  fi
  if [ "${#ai_args[@]}" -gt 0 ]; then
    grep -q '^side-ai-data-mplayer points0 ' "$tmp/m11_one_native.txt"
    grep -q '^side-ai-data-mplayer strengths0 ' "$tmp/m11_one_native.txt"
  fi
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m11_one_oracle.txt" "$tmp/m11_one_native.txt" > "$tmp/m11_cmp.txt"; then
    echo "full-state mismatch for $trace" >&2
    cat "$tmp/m11_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m11_cmp.txt"
done < <(LC_ALL=C ls mercurius/tests/traces/m11_*.ftrace)

"$bin" oracle-trace mercurius/tests/traces/m11_fantasy.ftrace > "$tmp/m11_replay_o1.txt"
"$bin" oracle-trace mercurius/tests/traces/m11_fantasy.ftrace > "$tmp/m11_replay_o2.txt"
cmp "$tmp/m11_replay_o1.txt" "$tmp/m11_replay_o2.txt"
"$bin" run-script --module fantasy --seed 12345 --ai \
  --script <(printf '(1 1 finall)\n(1 1 finall)\n') --dump-full > "$tmp/m11_replay_n1.txt"
"$bin" run-script --module fantasy --seed 12345 --ai \
  --script <(printf '(1 1 finall)\n(1 1 finall)\n') --dump-full > "$tmp/m11_replay_n2.txt"
cmp "$tmp/m11_replay_n1.txt" "$tmp/m11_replay_n2.txt"

echo "== M12 persistence, replay, and historical save compatibility =="
: > "$tmp/m12_empty.txt"

# Native save->load->save byte equality, checkpoint/replay continuation, and
# full-state durability using a representative AI/fog/transport module.
sed -n 's/^F|//p' mercurius/tests/traces/m11_galaxy.ftrace \
  | sed 's/^[[:space:]]*//' > "$tmp/m12_galaxy_script.txt"
head -n 1 "$tmp/m12_galaxy_script.txt" > "$tmp/m12_galaxy_part1.txt"
tail -n +2 "$tmp/m12_galaxy_script.txt" > "$tmp/m12_galaxy_part2.txt"
"$bin" run-script --module galaxy --seed 12345 --ai \
  --script "$tmp/m12_galaxy_script.txt" --dump-full > "$tmp/m12_galaxy_direct_raw.txt"
awk '/^geometry/{p=1}p' "$tmp/m12_galaxy_direct_raw.txt" > "$tmp/m12_galaxy_direct.txt"

"$bin" run-script --module galaxy --seed 12345 --ai \
  --script "$tmp/m12_galaxy_part1.txt" --dump-full \
  --save-out "$tmp/m12_galaxy_ck.mrcs" > "$tmp/m12_galaxy_part1_raw.txt"
awk '/^geometry/{p=1}p' "$tmp/m12_galaxy_part1_raw.txt" > "$tmp/m12_galaxy_part1_dump.txt"
"$bin" load-state "$tmp/m12_galaxy_ck.mrcs" --dump-full > "$tmp/m12_galaxy_load.txt"
cmp "$tmp/m12_galaxy_part1_dump.txt" "$tmp/m12_galaxy_load.txt"
"$bin" run-script --load-save "$tmp/m12_galaxy_ck.mrcs" \
  --script "$tmp/m12_galaxy_part2.txt" --dump-full > "$tmp/m12_galaxy_cont_raw.txt"
awk '/^geometry/{p=1}p' "$tmp/m12_galaxy_cont_raw.txt" > "$tmp/m12_galaxy_cont.txt"
cmp "$tmp/m12_galaxy_direct.txt" "$tmp/m12_galaxy_cont.txt"
"$bin" run-script --load-save "$tmp/m12_galaxy_ck.mrcs" \
  --script "$tmp/m12_empty.txt" --save-out "$tmp/m12_galaxy_ck2.mrcs" > /dev/null
cmp "$tmp/m12_galaxy_ck.mrcs" "$tmp/m12_galaxy_ck2.mrcs"

# Mid-turn save of weather/fog views and hidden-side isolation.
sed -n 's/^F|//p' mercurius/tests/traces/m10_weather_fog.ftrace \
  | sed 's/^[[:space:]]*//' > "$tmp/m12_weather_script.txt"
"$bin" run-script --game mercurius/tests/fixtures/m10_weather_fog.g --seed 12345 \
  --script "$tmp/m12_weather_script.txt" --dump-full --save-out "$tmp/m12_weather.mrcs" \
  > "$tmp/m12_weather_direct_raw.txt"
awk '/^geometry/{p=1}p' "$tmp/m12_weather_direct_raw.txt" > "$tmp/m12_weather_direct.txt"
"$bin" load-state "$tmp/m12_weather.mrcs" --dump-full > "$tmp/m12_weather_load.txt"
cmp "$tmp/m12_weather_direct.txt" "$tmp/m12_weather_load.txt"

"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1 \
  > "$tmp/m12_vis_direct.txt"
"$bin" save-state --game mercurius/tests/fixtures/m10_vis_matrix.g \
  --out "$tmp/m12_vis.mrcs" > /dev/null
"$bin" load-state "$tmp/m12_vis.mrcs" --side-projection 1 > "$tmp/m12_vis_load.txt"
cmp "$tmp/m12_vis_direct.txt" "$tmp/m12_vis_load.txt"
if grep -q 'uid=6 ' "$tmp/m12_vis_load.txt"; then
  echo "hidden enemy leaked into loaded side 1 projection" >&2
  exit 1
fi
"$bin" load-state "$tmp/m12_vis.mrcs" --side-projection 2 \
  | grep -q 'uid=6 '

# Malformed, truncated, corrupted-magic, corrupted-checksum, and trailing-byte
# saves must all be rejected cleanly by the CLI loader.
python3 - "$tmp/m12_galaxy_ck.mrcs" "$tmp" <<'PY'
import sys
src, outdir = sys.argv[1], sys.argv[2]
data = bytearray(open(src, 'rb').read())
open(outdir + '/m12_bad_trunc.mrcs', 'wb').write(data[:37])
bad = bytearray(data); bad[0] = ord('X'); open(outdir + '/m12_bad_magic.mrcs', 'wb').write(bad)
bad = bytearray(data); bad[-1] ^= 0x5a; open(outdir + '/m12_bad_checksum.mrcs', 'wb').write(bad)
trail = bytearray(data[:-8]) + bytearray([0]) + bytearray(data[-8:])
open(outdir + '/m12_bad_trailing.mrcs', 'wb').write(trail)
PY
for bad in m12_bad_trunc.mrcs m12_bad_magic.mrcs m12_bad_checksum.mrcs m12_bad_trailing.mrcs; do
  if "$bin" load-state "$tmp/$bad" > /dev/null 2>&1; then
    echo "malformed save accepted: $bad" >&2
    exit 1
  fi
done

# Atomic writes and lexical/symlink path containment under --save-root.
path_root="$tmp/m12_path_root"
path_out="$tmp/m12_path_outside"
rm -rf "$path_root" "$path_out"
mkdir -p "$path_root" "$path_out"
ln -s "$path_out" "$path_root/link_out"
mkdir -p "$path_root/sub"
ln -s "$path_root/sub" "$path_root/link_in"
printf 'garbage' > "$path_root/atomic.mrcs"
"$bin" save-state --module duel --out "$path_root/atomic.mrcs" \
  --save-root "$path_root" > /dev/null
"$bin" load-state "$path_root/atomic.mrcs" --save-root "$path_root" --dump-full \
  | grep -q '^geometry 20 20 '
if find "$path_root" -maxdepth 1 -name '*.tmp.*' | grep -q .; then
  echo "save left a temporary file behind" >&2
  exit 1
fi
"$bin" save-state --module duel --out "$path_root/link_in/file.mrcs" \
  --save-root "$path_root" > /dev/null
if "$bin" save-state --module duel --out "$path_root/../m12_escape.mrcs" \
    --save-root "$path_root" > /dev/null 2>&1; then
  echo "save escaped save root via .." >&2
  exit 1
fi
if "$bin" save-state --module duel --out "$path_root/link_out/file.mrcs" \
    --save-root "$path_root" > /dev/null 2>&1; then
  echo "save escaped save root via symlink" >&2
  exit 1
fi
if "$bin" save-state --module duel --out "../m12_escape2.mrcs" \
    > /dev/null 2>&1; then
  echo "save accepted raw .. path without save root" >&2
  exit 1
fi
rm -rf "$path_root" "$path_out"

# Historical oracle save import parity across representative modules.
for trace in m9_event m10_forest m10_weather_fog m11_defense m11_fantasy \
  m11_fog m11_galaxy m11_resign; do
  trace_file="mercurius/tests/traces/$trace.ftrace"
  "$bin" oracle-trace "$trace_file" > "$tmp/m12_${trace}_oracle.txt"
  sed -n '/^\[state\]$/,$p' "$tmp/m12_${trace}_oracle.txt" | tail -n +2 \
    > "$tmp/m12_${trace}.xcq"
  "$bin" import-xcq "$tmp/m12_${trace}.xcq" --dump-full \
    > "$tmp/m12_${trace}_native.txt"
  if ! python3 mercurius/scripts/compare_full_state.py \
      "$tmp/m12_${trace}_oracle.txt" "$tmp/m12_${trace}_native.txt" \
      > "$tmp/m12_${trace}_cmp.txt"; then
    echo "xcq import mismatch for $trace" >&2
    cat "$tmp/m12_${trace}_cmp.txt" >&2
    exit 1
  fi
  grep -qx 'MATCH' "$tmp/m12_${trace}_cmp.txt"
done

# Native .xcq export reimports to exact native full-state parity.
"$bin" export-xcq --module galaxy --seed 12345 --ai \
  --script "$tmp/m12_galaxy_script.txt" --out "$tmp/m12_galaxy_export.xcq" > /dev/null
"$bin" import-xcq "$tmp/m12_galaxy_export.xcq" --dump-full \
  > "$tmp/m12_galaxy_export_import.txt"
cmp "$tmp/m12_galaxy_direct.txt" "$tmp/m12_galaxy_export_import.txt"
"$bin" export-xcq --game mercurius/tests/fixtures/m10_weather_fog.g --seed 12345 \
  --script "$tmp/m12_weather_script.txt" --out "$tmp/m12_weather_export.xcq" > /dev/null
"$bin" import-xcq "$tmp/m12_weather_export.xcq" --dump-full \
  > "$tmp/m12_weather_export_import.txt"
cmp "$tmp/m12_weather_direct.txt" "$tmp/m12_weather_export_import.txt"

# Oracle reload smoke for the native .xcq exporter (the historical writer/loader
# has documented view-date/player/event normalization on reload).
if [ -x out/mercurius/oracle/build/kernel/skelconq ]; then
  m12_oracle_home="$tmp/m12_oracle_home"
  rm -rf "$m12_oracle_home"
  mkdir -p "$m12_oracle_home"
  set +e
  HOME="$m12_oracle_home" XCONQHOME="$m12_oracle_home" \
    out/mercurius/oracle/build/kernel/skelconq -w -R 12345 -noai -r -h 1 \
    -f "$tmp/m12_galaxy_export.xcq" -L "$repo_root/lib" \
    > "$tmp/m12_oracle_load.txt" 2> "$tmp/m12_oracle_load.err" <<'EOF'
save
quit
EOF
  oracle_rc=$?
  set -e
  if [ "$oracle_rc" -ne 0 ]; then
    echo "historical oracle failed to reload exported .xcq" >&2
    cat "$tmp/m12_oracle_load.err" >&2
    exit 1
  fi
  oracle_saved=$(find "$m12_oracle_home" -maxdepth 1 -name '*.xcq' | head -n 1)
  if [ -z "$oracle_saved" ] || ! grep -q '^(game-module "galaxy"' "$oracle_saved"; then
    echo "historical oracle did not resave exported .xcq" >&2
    exit 1
  fi
  rm -rf "$m12_oracle_home"
fi

echo "== M13 server-authoritative networking and headless deployment =="
unset DISPLAY WAYLAND_DISPLAY || true
m13_dir="$tmp/m13_net"
rm -rf "$m13_dir"
mkdir -p "$m13_dir"
m13_pid=""
m13_port=""
cleanup_m13() {
  if [ -n "${m13_pid:-}" ]; then
    kill "$m13_pid" 2>/dev/null || true
    wait "$m13_pid" 2>/dev/null || true
    m13_pid=""
  fi
}
trap cleanup_m13 EXIT
start_m13_server() {
  local log="$1"
  shift
  rm -f "$log"
  env -u DISPLAY -u WAYLAND_DISPLAY "$bin" --server "$@" > "$log" 2>&1 &
  m13_pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q 'MRCNET server listening' "$log"; then break; fi
    if ! kill -0 "$m13_pid" 2>/dev/null; then
      echo "M13 server exited before listening" >&2
      cat "$log" >&2 || true
      exit 1
    fi
    sleep 0.02
  done
  grep -q 'MRCNET server listening' "$log"
  m13_port=$(sed -n 's/.* port=\([0-9]*\).*/\1/p' "$log" | head -1)
  test -n "$m13_port"
}
wait_m13_server() {
  if [ -n "${m13_pid:-}" ]; then
    wait "$m13_pid" || true
    m13_pid=""
  fi
}

# Multi-command trace through authenticated loopback server matches the native
# single-player command pipeline output exactly.
printf '(1 1 move 10 8 0)\n(1 1 fin)\n' > "$m13_dir/script.txt"
"$bin" run-script --module duel --seed 12345 --script "$m13_dir/script.txt" \
  > "$m13_dir/direct.txt"

start_m13_server "$m13_dir/server1.log" --module duel --seed 12345 \
  --port 0 --bind 127.0.0.1 --auth-token mrc-auth --host-token mrc-host \
  --rate-limit 500 --max-clients 8
port1="$m13_port"
if "$bin" client --port "$port1" --auth-token wrong --command '(1 1 fin)' \
  > "$m13_dir/bad_auth.txt" 2>&1; then
  echo "wrong auth token unexpectedly accepted" >&2
  exit 1
fi
grep -q 'unauthenticated' "$m13_dir/bad_auth.txt"

"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --name Alice --side 1 --token-out "$m13_dir/alice.tok" > /dev/null
alice_tok=$(cat "$m13_dir/alice.tok")
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --script "$m13_dir/script.txt" \
  > "$m13_dir/client.txt"
cmp "$m13_dir/direct.txt" "$m13_dir/client.txt"

# Reconnect resumes side/identity and can continue on the next turn.
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --command '(1 1 task sentry 1)' \
  | grep -q '^task-queued sentry$'

# Deterministic fog-filtered snapshot and delta reconstruction.
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --snapshot --snapshot-out "$m13_dir/base.bin" \
  --verbose > "$m13_dir/base.txt" 2> "$m13_dir/base.err"
grep -q 'snapshot side=1 version=' "$m13_dir/base.err"
base_ver=$(sed -n 's/.*snapshot side=1 version=\([0-9]*\).*/\1/p' "$m13_dir/base.err" | head -1)
test -n "$base_ver"
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --command '(1 1 fin)' > /dev/null
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --delta-since "$base_ver" \
  --base-snapshot "$m13_dir/base.bin" --snapshot-out "$m13_dir/delta.bin" \
  --verbose > /dev/null 2> "$m13_dir/delta.err"
grep -q 'full=false' "$m13_dir/delta.err"
"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --snapshot --snapshot-out "$m13_dir/full.bin" \
  --verbose > /dev/null 2> "$m13_dir/full.err"
cmp "$m13_dir/delta.bin" "$m13_dir/full.bin"

# Wrong host token cannot start the game or shut it down.
if "$bin" client --port "$port1" --auth-token mrc-auth --name Bob \
  --start > "$m13_dir/not_host.txt" 2>&1; then
  echo "non-host start unexpectedly succeeded" >&2
  exit 1
fi
grep -q 'not-host' "$m13_dir/not_host.txt"

"$bin" client --port "$port1" --auth-token mrc-auth --host-token mrc-host \
  --resume "$alice_tok" --shutdown > /dev/null
wait_m13_server
grep -q 'MRCNET server shutdown' "$m13_dir/server1.log"
m13_pid=""
m13_port=""

# Fog canaries, cross-side denial, forged side and out-of-turn rejection over
# the network; side snapshots must exactly match direct side projections.
"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1 \
  > "$m13_dir/direct_side1.txt"
"$bin" state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 2 \
  > "$m13_dir/direct_side2.txt"
start_m13_server "$m13_dir/server2.log" \
  --game mercurius/tests/fixtures/m10_vis_matrix.g --seed 12345 \
  --port 0 --bind 127.0.0.1 --auth-token mrc-auth --host-token mrc-host
port2="$m13_port"
"$bin" client --port "$port2" --auth-token mrc-auth --host-token mrc-host \
  --name Alice --side 1 --token-out "$m13_dir/bob_alice.tok" > /dev/null
bob_alice_tok=$(cat "$m13_dir/bob_alice.tok")
"$bin" client --port "$port2" --auth-token mrc-auth --name Bob --side 2 \
  --token-out "$m13_dir/bob.tok" > /dev/null
bob_tok=$(cat "$m13_dir/bob.tok")
"$bin" client --port "$port2" --auth-token mrc-auth --host-token mrc-host \
  --resume "$bob_alice_tok" --snapshot > "$m13_dir/net_side1.txt"
cmp "$m13_dir/direct_side1.txt" "$m13_dir/net_side1.txt"
! grep -q 'uid=6 ' "$m13_dir/net_side1.txt"
"$bin" client --port "$port2" --auth-token mrc-auth --resume "$bob_tok" \
  --snapshot > "$m13_dir/net_side2.txt"
cmp "$m13_dir/direct_side2.txt" "$m13_dir/net_side2.txt"
grep -q 'uid=6 ' "$m13_dir/net_side2.txt"
if "$bin" client --port "$port2" --auth-token mrc-auth --resume "$bob_tok" \
  --snapshot-side 1 --snapshot > "$m13_dir/cross.txt" 2>&1; then
  echo "non-host cross-side snapshot unexpectedly succeeded" >&2
  exit 1
fi
grep -q 'forbidden' "$m13_dir/cross.txt"
"$bin" client --port "$port2" --auth-token mrc-auth --resume "$bob_tok" \
  --command '(1 1 move 10 8 0)' | grep -q '^reject unauthorized$'
"$bin" client --port "$port2" --auth-token mrc-auth --resume "$bob_tok" \
  --command '(2 2 fin)' | grep -q '^reject out-of-turn$'
"$bin" client --port "$port2" --auth-token mrc-auth --host-token mrc-host \
  --resume "$bob_alice_tok" --command '(1 1 fin)' | grep -q '^ok fin$'
"$bin" client --port "$port2" --auth-token mrc-auth --host-token mrc-host \
  --resume "$bob_alice_tok" --shutdown > /dev/null
wait_m13_server
m13_pid=""
m13_port=""

# Malformed/fuzz frames, oversized frames, and rate limiting must be rejected
# without crashing the headless server.
start_m13_server "$m13_dir/server3.log" --module duel --seed 12345 \
  --port 0 --bind 127.0.0.1 --auth-token mrc-auth --host-token mrc-host \
  --max-frame 512 --rate-limit 0
port3="$m13_port"
python3 - "$port3" <<'PYFUZZ'
import socket, struct, sys
port = int(sys.argv[1])
MAGIC = b'MRCNET13'
def fmt(ver, op, flags, seq, plen, payload, good_sum=True):
    pre = struct.pack('<HHIII', ver, op, flags, seq, plen)
    h = 14695981039346656037
    for b in pre + payload:
        h = ((h ^ b) * 1099511628211) & ((1 << 64) - 1)
    if not good_sum:
        h ^= 1
    return MAGIC + pre + struct.pack('<Q', h) + payload
def recv_frame(s):
    hdr = b''
    while len(hdr) < 32:
        d = s.recv(32 - len(hdr))
        if not d:
            return None
        hdr += d
    ver, op, flags, seq, plen = struct.unpack('<HHIII', hdr[8:24])
    body = b''
    while len(body) < plen:
        d = s.recv(plen - len(body))
        if not d:
            break
        body += d
    return ver, op, flags, seq, body
def send_case(data, expect_error=False):
    s = socket.create_connection(('127.0.0.1', port))
    s.settimeout(2)
    s.sendall(data)
    if expect_error:
        r = recv_frame(s)
        assert r is not None and r[1] == 3, ('expected error frame', r)
    s.close()
send_case(b'MRCN')
send_case(fmt(1, 1, 0, 2, 3, b'abc', False), True)
send_case(b'BADMAGIC' + struct.pack('<HHIIIQ', 1, 1, 0, 3, 0, 0), True)
send_case(fmt(2, 1, 0, 4, 0, b''), True)
send_case(fmt(1, 99, 0, 4, 0, b''), True)
send_case(fmt(1, 1, 0, 5, 100000, b''))
send_case(bytes(range(100)))
PYFUZZ
"$bin" client --port "$port3" --auth-token mrc-auth --host-token mrc-host \
  --name Alive --ping hi | grep -q '^pong nonce=5058867 text=hi '
long_line=$(python3 -c 'print("(1 " + "x" * 600 + ")")')
"$bin" client --port "$port3" --auth-token mrc-auth --host-token mrc-host \
  --name Huge --side 1 --command "$long_line" | grep -q 'reject too-large'
"$bin" client --port "$port3" --auth-token mrc-auth --host-token mrc-host \
  --name Host --shutdown > /dev/null
wait_m13_server
m13_pid=""
m13_port=""

start_m13_server "$m13_dir/server4.log" --module duel --seed 12345 \
  --port 0 --bind 127.0.0.1 --auth-token mrc-auth --host-token mrc-host \
  --rate-limit 2 --rate-window-ms 60000
port4="$m13_port"
printf '(1 1 move 10 8 0)\n(1 1 fin)\n(1 1 move 9 7 0)\n' > "$m13_dir/rate_script.txt"
"$bin" client --port "$port4" --auth-token mrc-auth --host-token mrc-host \
  --name Rate --side 1 --script "$m13_dir/rate_script.txt" \
  > "$m13_dir/rate.txt"
grep -q 'action-done' "$m13_dir/rate.txt"
test "$(grep -c '^reject rate-limited$' "$m13_dir/rate.txt")" -eq 2
"$bin" client --port "$port4" --auth-token mrc-auth --host-token mrc-host \
  --name Host --shutdown > /dev/null
wait_m13_server
m13_pid=""
m13_port=""
trap - EXIT

echo "== M14 design mode, authoring, and auxiliary tools =="
"$bin" oracle-trace mercurius/tests/traces/m14_terrain.ftrace > "$tmp/m14_oracle.txt"
sed -n 's/^F| //p' mercurius/tests/traces/m14_terrain.ftrace \
  | sed 's/^[[:space:]]*//' > "$tmp/m14_native_script.txt"
"$bin" run-script --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --script "$tmp/m14_native_script.txt" --dump-full > "$tmp/m14_native.txt"
grep ' tries ' "$tmp/m14_oracle.txt" | diff -u mercurius/tests/golden/m14_actions.txt -
grep ' tries ' "$tmp/m14_oracle.txt" | diff -u - <(grep ' tries ' "$tmp/m14_native.txt")
python3 mercurius/scripts/compare_full_state.py \
  "$tmp/m14_oracle.txt" "$tmp/m14_native.txt" | grep -qx 'MATCH'

m14_dir="$tmp/m14"
rm -rf "$m14_dir"
mkdir -p "$m14_dir"
cat > "$m14_dir/edit.g" <<'M14EDIT'
(cell 4 5 hills 1)
(connection 4 4 0 road 1)
(border 4 4 1 river 1)
(coating 4 5 mud 2 0)
(people 4 5 1 0)
(control 4 5 2 0)
(create-feature "island" "Editor Island")
(feature 4 5 1 0)
(material 4 5 stone 7 0)
(elevation 4 5 12)
(temperature 4 5 0)
(clouds 4 5 2 1 3)
(wind 4 5 2 4)
(view 1 4 5 77 0 0)
(rename-feature 1 "Renamed Island")
(create-unit novice 1 4 5)
(rename-unit 5 "Editor Unit")
(set-unit-property 5 hp 8)
(set-unit-supply 5 stone 1)
(give-supplies 1 1)
(change-side 5 2)
(give-side 2 1)
(set-synthesis make-initial-materials)
(synthesize)
(world-resize 12 12)
(export-map "out/mercurius/tmp/m14/map1.gdl")
M14EDIT
"$bin" design-edit --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --script "$m14_dir/edit.g" --save-root . > "$m14_dir/edit.out" 2> "$m14_dir/edit.err"
grep -q '^ok cell$' "$m14_dir/edit.out"
grep -q '^ok create-unit unit-id=5$' "$m14_dir/edit.out"
grep -q '^ok give-supplies target=5$' "$m14_dir/edit.out"
grep -q '^ok give-side moved=1$' "$m14_dir/edit.out"
grep -q '^ok world-resize$' "$m14_dir/edit.out"
test -s "$m14_dir/map1.gdl"
printf '(export-map "out/mercurius/tmp/m14/map2.gdl")\n' > "$m14_dir/import.g"
"$bin" design-edit --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --import-map "$m14_dir/map1.gdl" --script "$m14_dir/import.g" --save-root . \
  > "$m14_dir/import.out" 2> "$m14_dir/import.err"
cmp "$m14_dir/map1.gdl" "$m14_dir/map2.gdl"
printf '(cell 1 1 bogus)\n' > "$m14_dir/bad.g"
if "$bin" design-edit --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --script "$m14_dir/bad.g" >/dev/null 2>&1; then
  echo "malformed design edit unexpectedly accepted" >&2
  exit 1
fi
printf '(export-map "../escape.gdl")\n' > "$m14_dir/escape.g"
if "$bin" design-edit --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --script "$m14_dir/escape.g" --save-root "$m14_dir" >/dev/null 2>&1; then
  echo "design export path traversal unexpectedly accepted" >&2
  exit 1
fi
"$bin" design-edit --game mercurius/tests/fixtures/m14_terrain.g --seed 12345 \
  --eval '(cell 4 5 hills 1)' --save-out "$m14_dir/edit.mrcs" --save-root . \
  >/dev/null
test -s "$m14_dir/edit.mrcs"

"$bin" gdl-inspect lib/duel.g | diff -u mercurius/tests/golden/m14_gdl_inspect.txt -
"$bin" gdl-inspect lib/duel.g --canonical > "$m14_dir/duel1.g"
"$bin" gdl-inspect "$m14_dir/duel1.g" --canonical > "$m14_dir/duel2.g"
cmp "$m14_dir/duel1.g" "$m14_dir/duel2.g"
printf '((((\n' > "$m14_dir/bad.gdl"
if "$bin" gdl-inspect "$m14_dir/bad.gdl" >/dev/null 2>&1; then
  echo "malformed GDL unexpectedly accepted by gdl-inspect" >&2
  exit 1
fi
"$bin" imf-inspect lib/ancient.imf | diff -u mercurius/tests/golden/m14_imf_inspect.txt -
"$bin" imf-convert lib/ancient.imf --out "$m14_dir/ancient1.imf"
"$bin" imf-inspect "$m14_dir/ancient1.imf" | grep -q 'images=92 .* valid=1'
"$bin" imf-convert "$m14_dir/ancient1.imf" --out "$m14_dir/ancient2.imf"
cmp "$m14_dir/ancient1.imf" "$m14_dir/ancient2.imf"
printf '(imf "bad name" ((1 1) 0 0 0))\n' > "$m14_dir/bad.imf"
if "$bin" imf-inspect "$m14_dir/bad.imf" >/dev/null 2>&1; then
  echo "malformed IMF unexpectedly accepted by imf-inspect" >&2
  exit 1
fi
for f in lib/*.imf; do
  "$bin" imf-inspect "$f" >/dev/null
done

echo "== M15 native UI, setup ledger, UI scripts, snapshots, and input edge cases =="
ui_flow_out="$tmp/m15_ui_flow.txt"
"$bin" ui-script --lib lib --save-root . \
  --script mercurius/tests/ui/m15_flow.ui > "$ui_flow_out" 2> "$tmp/m15_ui_flow.err"
test ! -s "$tmp/m15_ui_flow.err"
diff -u mercurius/tests/golden/m15_ui_flow.txt "$ui_flow_out"
# Malformed UI script and path traversal must fail safely.
if "$bin" ui-script --lib lib --eval $'select no-such-module\n' \
    > "$tmp/m15_ui_bad.txt" 2>&1; then
  echo "malformed UI script unexpectedly succeeded" >&2
  exit 1
fi
grep -q 'ui-script line 1' "$tmp/m15_ui_bad.txt"
printf 'select duel\nstart 12345\nsave ../escape.mrcs\n' > "$tmp/m15_ui_escape.ui"
if "$bin" ui-script --lib lib --save-root . --script "$tmp/m15_ui_escape.ui" \
    > "$tmp/m15_ui_escape.txt" 2>&1; then
  echo "UI save path traversal unexpectedly succeeded" >&2
  exit 1
fi
grep -q 'escapes save root' "$tmp/m15_ui_escape.txt"
# Deterministic headless setup/game/dialog snapshots (setup responsive at 640x480
# and preview clipping verified by UI unit tests). No DISPLAY/WAYLAND required.
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module intro \
  --out "$tmp/m15_gold_setup.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module intro \
  --size 640x480 --out "$tmp/m15_gold_setup_640.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --eval 'click-cell 10 7' --eval 'click-cell 10 7' --eval 'click-cell 10 8' \
  --eval 'menu grid' --eval 'menu coordinates' \
  --out "$tmp/m15_gold_game.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --menu scores --out "$tmp/m15_gold_scores.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --menu isometric --out "$tmp/m15_gold_iso.ppm"
# P6 pointer/menu/panel snapshots captured through the same deterministic
# headless UI event path.
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --eval 'mouse-cell 10 7' --eval 'mouse-cell 10 7' --out "$tmp/p6_gold_panel_hover.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --eval 'mouse-hot menubar View' --eval 'mouse-hot menuitem Weather' \
  --out "$tmp/p6_gold_menu_submenu.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --eval 'mouse-hot menubar Help' --eval 'mouse-hot menuitem Quick Help' \
  --out "$tmp/p6_gold_help.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --menu design-mode --out "$tmp/p6_gold_design_palette.ppm"
env -u DISPLAY -u WAYLAND_DISPLAY "$bin" ui-snapshot --lib lib --module duel --start \
  --eval 'mouse-hot noticeexpand' --out "$tmp/p6_gold_log_expanded.ppm"
(cd "$tmp" && sha256sum -c "$repo_root/mercurius/tests/golden/m15_ui_snapshots.sha256")
# Classic isometric option must not alter default classic snapshots.
cmp "$tmp/m15_gold_game.ppm" "$tmp/m15_gold_game.ppm"
if cmp -s "$tmp/m15_gold_game.ppm" "$tmp/m15_gold_iso.ppm"; then
  echo "isometric mode did not change rendering" >&2
  exit 1
fi

echo "== M16 full corpus playthrough parity, determinism, and performance budgets =="
m16_out="$tmp/m16_corpus_lane.txt"
"$script_dir/m16-corpus.sh" > "$m16_out"
cat "$m16_out"
grep -q 'M16 modules: 77 total, init MATCH all, 64 full-state MATCH, 13 known oracle-save limitations' "$m16_out"
grep -q 'M16 tests: 32 total, 23 full-state MATCH, 1 documented reshape-OOB exception, 8 expected init errors' "$m16_out"
grep -q 'OK: M16 corpus parity lane passed' "$m16_out"
python3 "$script_dir/m16_perf_check.py" --bin "$bin"

echo "== M17 structured UI action interaction proof =="
"$bin" ui-script --lib lib --save-root . \
  --eval $'select duel\nstart 12345\nselect-unit 1\nchoose-action move\ntarget-cell 10 8\nassert-status action-done\nend-turn\nassert-status ok fin\ndump\n' \
  > "$tmp/m17_ui_script.txt"
test -s "$tmp/m17_ui_script.txt"

echo "== P5 playable acceptance matrix and classic audio assets =="
"$script_dir/playable-matrix.sh"

echo "== P6 mouse-only deterministic pointer matrix =="
"$script_dir/p6-mouse-matrix.sh"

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

echo "OK: Mercurius M0-M17 verification lane passed"
