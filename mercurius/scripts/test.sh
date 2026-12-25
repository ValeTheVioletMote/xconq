#!/bin/bash
# M0-M12 verification lane: build Odin app, run package tests, inventory golden,
# historical oracle init/trace/full-state goldens, AI parity lanes, and the SDL3
# headless/X11 platform spike.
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

echo "OK: Mercurius M0-M12 verification lane passed"
