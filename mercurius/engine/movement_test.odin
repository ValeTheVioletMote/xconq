package engine

import "core:testing"

// M5 movement verification: terrain/connection/border/coating costs, transport
// occupancy and capacity, ZOC, supply/starvation, hazards, movement tasks,
// people/control changes, fog view maintenance, and deterministic replay.

m5_slot :: proc(rt: ^Runtime, id: i32) -> int {
	return mv_find_unit_dead_or_alive(&rt.st, id)
}

m5_exec :: proc(t: ^testing.T, rt: ^Runtime, line: string, settle: bool = true) -> Command_Outcome {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	command_destroy(&cmd)
	if settle {
		_ = runtime_run_turn(rt)
	}
	return out
}

m5_expect_line :: proc(t: ^testing.T, rt: ^Runtime, out: ^Command_Outcome, expected: string) {
	testing.expect(t, out.has_action_line)
	text := runtime_action_line_outcome(rt, out)
	defer delete(text)
	testing.expect_value(t, text, expected)
}

m5_stack_contains :: proc(st: ^Init_State, x, y: i32, slot: int) -> bool {
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		if cur == slot { return true }
		cur = int(st.units[cur].nexthere)
	}
	return false
}

@(test)
movement_terrain_connection_border_and_coating_costs_match_oracle :: proc(t: ^testing.T) {
	rt, err := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_terrain.g", 12345,
	)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	cases := [?]struct{ line, expected: string }{
		{"(1 1 move 5 6 0)", "s1 T 1 (4,6) tries [move 5 6 0] - action-done"},
		{"(1 2 move 5 5 0)", "s1 T 2 (4,5) tries [move 5 5 0] - action-done"},
		{"(1 3 move 5 4 0)", "s1 T 3 (4,4) tries [move 5 4 0] - action-done"},
		{"(1 4 move 5 3 0)", "s1 T 4 (4,3) tries [move 5 3 0] - action-done"},
		{"(1 5 move 5 2 0)", "s1 T 5 (4,2) tries [move 5 2 0] - action-done"},
	}
	for c in cases {
		out := m5_exec(t, &rt, c.line)
		testing.expect_value(t, out.result_code, RESULT_DONE)
		m5_expect_line(t, &rt, &out, c.expected)
	}
	expected := [?]struct{ id: i32, x, y, acp: i32 }{
		{1, 5, 6, 10}, // plains enter + leave
		{2, 5, 5, 19}, // road connection traversal cost 1
		{3, 5, 4, 10}, // river border crossing adds table cost 0
		{4, 5, 3, 7},  // mud coating adds 3
		{5, 5, 2, 8},  // hills enter cost 7
	}
	for e in expected {
		slot := m5_slot(&rt, e.id)
		u := &rt.st.units[slot]
		testing.expect_value(t, u.x, e.x)
		testing.expect_value(t, u.y, e.y)
		testing.expect_value(t, u.acp, e.acp)
		testing.expect(t, u.alive)
		testing.expect(t, u.plan_present)
		testing.expect_value(t, u.plan_wait, false)
	}

	// Direct cost functions use parsed tables/layers and not coarse BFS.
	s1 := m5_slot(&rt, 1)
	tank_ut := int(rt.st.units[s1].utype)
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 4, 3, 0, 5, 3, 0), i32(13))
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 4, 5, 0, 5, 5, 0), i32(1))
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 4, 4, 0, 5, 4, 0), i32(10))
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 4, 2, 0, 5, 2, 0), i32(12))
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 5, 6, 0, 5, 6, 0), i32(0))
	testing.expect_value(t, mv_total_move_cost(&rt.st, tank_ut, -1, 5, 6, 0, 6, 6, 0), i32(10))
}

@(test)
movement_transport_occupancy_capacity_and_carried_position_updates :: proc(t: ^testing.T) {
	// Capacity rejects a third occupant until one disembarks.
	rt, err := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_transport_full.g", 12345,
	)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	barge := m5_slot(&rt, 1)
	t2 := m5_slot(&rt, 2)
	t3 := m5_slot(&rt, 3)
	t4 := m5_slot(&rt, 4)

	out := m5_exec(t, &rt, "(1 2 enter 1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 2 (4,5) tries [enter \"s1 B 1 (5,5)\"] - action-done")
	testing.expect_value(t, rt.st.units[t2].transport_id, i32(barge))
	testing.expect_value(t, rt.st.units[barge].occupant, i32(t2))

	out = m5_exec(t, &rt, "(1 3 enter 1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt.st.units[t3].transport_id, i32(barge))
	testing.expect_value(t, rt.st.units[t2].nexthere, i32(t3))

	out = m5_exec(t, &rt, "(1 4 enter 1)")
	testing.expect_value(t, out.result_code, RESULT_ERROR)
	m5_expect_line(t, &rt, &out, "s1 T 4 (5,4) tries [enter \"s1 B 1 (5,5)\"] - action-error")
	testing.expect(t, int(rt.st.units[t4].transport_id) < 0)

	out = m5_exec(t, &rt, "(1 2 move 5 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 2 (5,5,in1) tries [move 5 5 0] - action-done")
	testing.expect(t, int(rt.st.units[t2].transport_id) < 0)
	testing.expect(t, m5_stack_contains(&rt.st, 5, 5, t2))
	testing.expect_value(t, rt.st.units[barge].occupant, i32(t3))

	out = m5_exec(t, &rt, "(1 4 enter 1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt.st.units[t4].transport_id, i32(barge))
	testing.expect_value(t, rt.st.units[t2].acp, i32(17))
	testing.expect_value(t, rt.st.units[t3].acp, i32(18))
	testing.expect_value(t, rt.st.units[t4].acp, i32(18))

	// A moving transport carries occupants' coordinates with it.
	rt2, err2 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_transport.g", 12345,
	)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	barge2 := m5_slot(&rt2, 2)
	tank1 := m5_slot(&rt2, 1)

	out = m5_exec(t, &rt2, "(1 1 enter 2)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt2.st.units[tank1].transport_id, i32(barge2))
	out = m5_exec(t, &rt2, "(1 2 move 6 6 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt2.st.units[barge2].x, i32(6))
	testing.expect_value(t, rt2.st.units[tank1].x, i32(6))
	testing.expect_value(t, rt2.st.units[tank1].transport_id, i32(barge2))
	testing.expect_value(t, rt2.st.units[barge2].acp, i32(3))
	testing.expect_value(t, rt2.st.units[tank1].acp, i32(2))

	out = m5_exec(t, &rt2, "(1 1 move 6 6 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect(t, int(rt2.st.units[tank1].transport_id) < 0)
	testing.expect(t, m5_stack_contains(&rt2.st, 6, 6, tank1))
	testing.expect_value(t, rt2.st.units[tank1].acp, i32(1))

	out = m5_exec(t, &rt2, "(1 1 enter 3)")
	testing.expect_value(t, out.result_code, RESULT_ERROR)
	m5_expect_line(t, &rt2, &out, "s1 T 1 (6,6) tries [enter \"s1 T 3 (8,6)\"] - action-error")
	_ = out
}

@(test)
movement_tasks_move_dir_move_to_occupy_and_pickup_match_oracle :: proc(t: ^testing.T) {
	// move-dir task executes two adjacent moves and counts actual moves.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m5_tasks.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	out := m5_exec(t, &rt, "(1 1 task move-dir 1 2)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	q := runtime_query_plan(&rt, 1)
	testing.expect_value(t, len(q.tasks), 0)
	testing.expect_value(t, q.last_task_outcome, Task_Outcome.Complete)
	testing.expect_value(t, q.waiting_for_tasks, true)
	query_plan_result_destroy(&q)
	s := m5_slot(&rt, 1)
	u := &rt.st.units[s]
	testing.expect_value(t, u.x, i32(6))
	testing.expect_value(t, u.y, i32(6))
	testing.expect_value(t, u.acp, i32(8))
	testing.expect_value(t, u.actualmoves, i32(2))

	// occupy task approaches and enters the target transport.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m5_tasks.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = m5_exec(t, &rt2, "(1 1 task occupy 2 0 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	barge := m5_slot(&rt2, 2)
	tank := m5_slot(&rt2, 1)
	testing.expect_value(t, rt2.st.units[tank].transport_id, i32(barge))
	testing.expect_value(t, rt2.st.units[barge].x, i32(7))
	testing.expect_value(t, rt2.st.units[barge].y, i32(6))
	testing.expect_value(t, rt2.st.units[tank].x, i32(7))
	testing.expect_value(t, rt2.st.units[tank].y, i32(6))
	testing.expect_value(t, rt2.st.units[tank].acp, i32(6))
	q = runtime_query_plan(&rt2, 1)
	testing.expect_value(t, len(q.tasks), 0)
	testing.expect_value(t, q.last_task_outcome, Task_Outcome.Complete)
	testing.expect_value(t, q.waiting_for_tasks, true)
	query_plan_result_destroy(&q)

	// pickup task approaches the occupant and boards it.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m5_tasks.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = m5_exec(t, &rt3, "(1 2 task pickup 1 0 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	barge = m5_slot(&rt3, 2)
	tank = m5_slot(&rt3, 1)
	testing.expect_value(t, rt3.st.units[tank].transport_id, i32(barge))
	testing.expect_value(t, rt3.st.units[barge].x, i32(5))
	testing.expect_value(t, rt3.st.units[barge].y, i32(6))
	testing.expect_value(t, rt3.st.units[barge].acp, i32(8))
	testing.expect_value(t, rt3.st.units[barge].plan_reserve, true)
	testing.expect_value(t, rt3.st.units[barge].plan_wait, false)
	q = runtime_query_plan(&rt3, 2)
	testing.expect_value(t, len(q.tasks), 0)
	testing.expect_value(t, q.reserve, true)
	query_plan_result_destroy(&q)

	// move-to task path choices and completion match oracle traces.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m5_path.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	out = m5_exec(t, &rt4, "(1 1 task move-to 8 8 0 0 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	s = m5_slot(&rt4, 1)
	testing.expect_value(t, rt4.st.units[s].x, i32(8))
	testing.expect_value(t, rt4.st.units[s].y, i32(8))
	testing.expect_value(t, rt4.st.units[s].acp, i32(24))
	testing.expect_value(t, rt4.st.units[s].plan_wait, true)

	rt5, err5 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_path_mixed.g", 12345,
	)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	out = m5_exec(t, &rt5, "(1 1 task move-to 9 9 0 0 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	s = m5_slot(&rt5, 1)
	testing.expect_value(t, rt5.st.units[s].x, i32(9))
	testing.expect_value(t, rt5.st.units[s].y, i32(9))
	testing.expect_value(t, rt5.st.units[s].acp, i32(6))
	testing.expect_value(t, rt5.st.units[s].plan_wait, true)
	_ = out
}

@(test)
movement_zoc_ranges_and_blocking_paths_match_oracle :: proc(t: ^testing.T) {
	// ZOC cost accounting for moving into/out of unfriendly ZOC.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m5_zoc.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	out := m5_exec(t, &rt, "(1 1 move 5 7 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 1 (4,7) tries [move 5 7 0] - action-done")
	out = m5_exec(t, &rt, "(1 3 move 5 6 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 3 (4,6) tries [move 5 6 0] - action-done")
	testing.expect_value(t, rt.st.units[m5_slot(&rt, 1)].acp, i32(16))
	testing.expect_value(t, rt.st.units[m5_slot(&rt, 3)].acp, i32(18))
	enemy := m5_slot(&rt, 2)
	testing.expect_value(
		t, mv_zoc_range(&rt.st, enemy, int(rt.st.units[m5_slot(&rt, 1)].utype)), i32(1),
	)

	// Range-1 traverse blocking is suppressed when a friendly unit is in the
	// destination cell.
	rt2, err2 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_zoc_block.g", 12345,
	)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = m5_exec(t, &rt2, "(1 1 move 3 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt2.st.units[m5_slot(&rt2, 1)].acp, i32(18))
	out = m5_exec(t, &rt2, "(1 4 move 7 5 0)")
	testing.expect_value(t, out.result_code, RESULT_MOVE_BLOCKING_ZOC)
	m5_expect_line(t, &rt2, &out, "s1 T 4 (6,5) tries [move 7 5 0] - blocking-zoc")
	testing.expect_value(t, rt2.st.units[m5_slot(&rt2, 4)].x, i32(6))
	testing.expect_value(t, rt2.st.units[m5_slot(&rt2, 4)].acp, i32(20))

	// Range-2 ring blocking.
	rt3, err3 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_zoc_range2.g", 12345,
	)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = m5_exec(t, &rt3, "(1 1 move 4 5 0)")
	testing.expect_value(t, out.result_code, RESULT_MOVE_BLOCKING_ZOC)
	m5_expect_line(t, &rt3, &out, "s1 T 1 (5,5) tries [move 4 5 0] - blocking-zoc")
	out = m5_exec(t, &rt3, "(1 1 move 6 5 0)")
	testing.expect_value(t, out.result_code, RESULT_MOVE_BLOCKING_ZOC)
	testing.expect_value(t, rt3.st.units[m5_slot(&rt3, 1)].x, i32(5))
	testing.expect_value(t, rt3.st.units[m5_slot(&rt3, 1)].acp, i32(20))
	testing.expect(
		t, mv_in_blocking_zoc(&rt3.st, m5_slot(&rt3, 1), 4, 5, 0),
	)
	_ = out
}

@(test)
movement_supply_starvation_and_hazards_match_oracle :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m5_supply.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	out := m5_exec(t, &rt, "(1 1 move 4 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 1 (3,5) tries [move 4 5 0] - action-done")
	s := m5_slot(&rt, 1)
	u := &rt.st.units[s]
	testing.expect_value(t, len(u.supply), 1)
	testing.expect_value(t, u.supply[0], i64(2))
	testing.expect_value(t, u.hp, i32(10))
	testing.expect_value(t, u.acp, i32(19))
	testing.expect_value(t, u.plan_supply_is_low, false)
	testing.expect(t, u.alive)

	out = m5_exec(t, &rt, "(1 1 move 5 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	u = &rt.st.units[s]
	testing.expect_value(t, u.supply[0], i64(1))
	testing.expect_value(t, u.hp, i32(10))
	testing.expect_value(t, u.acp, i32(18))
	testing.expect_value(t, u.plan_supply_is_low, true)
	testing.expect(t, u.alive)

	out = m5_exec(t, &rt, "(1 1 move 6 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	u = &rt.st.units[s]
	testing.expect_value(t, u.supply[0], i64(0))
	testing.expect(t, !u.alive)
	testing.expect_value(t, u.hp, i32(0))
	testing.expect_value(t, u.x, i32(-1))
	testing.expect_value(t, u.y, i32(-1))
	testing.expect_value(t, u.plan_present, false)
	testing.expect_value(t, u.acp, i32(18))

	// Vanish/wreck terrain and pre-action type descriptions in action lines.
	rt2, err2 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_hazards.g", 12345,
	)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	h1 := m5_slot(&rt2, 1)
	h2 := m5_slot(&rt2, 2)
	h3 := m5_slot(&rt2, 3)
	out = m5_exec(t, &rt2, "(1 1 move 5 5 0)")
	testing.expect_value(t, out.result_code, RESULT_MOVE_UNIT_GONE)
	m5_expect_line(t, &rt2, &out, "s1 T 1 (4,5) tries [move 5 5 0] - unit-gone")
	h1u := &rt2.st.units[h1]
	testing.expect(t, h1u.alive)
	testing.expect_value(t, h1u.x, i32(5))
	testing.expect_value(t, h1u.y, i32(5))
	testing.expect_value(t, h1u.hp, i32(5))
	testing.expect(t, int(h1u.utype) != int(rt2.st.units[h3].utype))

	out = m5_exec(t, &rt2, "(1 2 move 5 4 0)")
	testing.expect_value(t, out.result_code, RESULT_MOVE_UNIT_GONE)
	m5_expect_line(t, &rt2, &out, "s1 T 2 (4,4) tries [move 5 4 0] - unit-gone")
	h2u := &rt2.st.units[h2]
	testing.expect(t, !h2u.alive)
	testing.expect_value(t, h2u.x, i32(-1))
	testing.expect_value(t, h2u.y, i32(-1))
	testing.expect_value(t, h2u.hp, i32(0))

	out = m5_exec(t, &rt2, "(1 3 move 5 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt2, &out, "s1 T 3 (4,3) tries [move 5 5 0] - action-done")
	h3u := &rt2.st.units[h3]
	testing.expect(t, h3u.alive)
	testing.expect_value(t, h3u.x, i32(5))
	testing.expect_value(t, h3u.y, i32(5))
	testing.expect_value(t, h3u.acp, i32(4))
}

@(test)
movement_people_control_fog_and_deterministic_replay :: proc(t: ^testing.T) {
	rt, err := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_people_control.g", 12345,
	)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	before := runtime_query_cell(&rt, 4, 5)
	testing.expect(t, before.has_people && before.has_control)
	testing.expect_value(t, before.people_side, i32(2))
	testing.expect_value(t, before.control_side, i32(2))
	out := m5_exec(t, &rt, "(1 1 move 4 5 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	m5_expect_line(t, &rt, &out, "s1 T 1 (3,5) tries [move 4 5 0] - action-done")
	after := runtime_query_cell(&rt, 4, 5)
	testing.expect_value(t, after.people_side, i32(1))
	testing.expect_value(t, after.control_side, i32(1))

	// Fog movement maintains side view layers without leaking hidden units.
	rtf, errf := runtime_init_game("lib", "mercurius/tests/fixtures/m5_fog.g", 12345)
	defer runtime_destroy(&rtf)
	testing.expect_value(t, errf, "")
	side_slot := init_side_index_by_id(&rtf.st, 1)
	testing.expect(t, side_slot >= 0)
	testing.expect(t, len(rtf.st.sides[side_slot].terrain_view_vals) > 0)
	view_before := make([]i16, len(rtf.st.sides[side_slot].terrain_view_vals))
	defer delete(view_before)
	copy(view_before, rtf.st.sides[side_slot].terrain_view_vals[:])
	for line in ([]string{
		"(1 1 move 6 5 0)",
		"(1 1 move 7 5 0)",
		"(1 1 task move-to 8 8 0 0 0)",
	}) {
		_ = m5_exec(t, &rtf, line)
	}
	changed := false
	for i := 0; i < len(view_before) && i < len(rtf.st.sides[side_slot].terrain_view_vals); i += 1 {
		if view_before[i] != rtf.st.sides[side_slot].terrain_view_vals[i] { changed = true; break }
	}
	testing.expect(t, changed, "moving unit should update side terrain views")
	ft := m5_slot(&rtf, 1)
	testing.expect_value(t, rtf.st.units[ft].x, i32(8))
	testing.expect_value(t, rtf.st.units[ft].y, i32(8))
	testing.expect_value(t, rtf.st.units[ft].acp, i32(14))
	testing.expect(t, i_uv_first_at(&rtf.st, side_slot, 8, 8) >= 0)

	// Identical fixture/seed/scripts replay to identical mutable state.
	rtd1, errd1 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_path_mixed.g", 12345,
	)
	defer runtime_destroy(&rtd1)
	testing.expect_value(t, errd1, "")
	rtd2, errd2 := runtime_init_game(
		"lib", "mercurius/tests/fixtures/m5_path_mixed.g", 12345,
	)
	defer runtime_destroy(&rtd2)
	testing.expect_value(t, errd2, "")
	for line in ([]string{"(1 1 task move-to 9 9 0 0 0)"}) {
		_ = m5_exec(t, &rtd1, line)
		_ = m5_exec(t, &rtd2, line)
	}
	testing.expect_value(t, rtd1.st.rng_state, rtd2.st.rng_state)
	testing.expect_value(t, rtd1.st.units[m5_slot(&rtd1, 1)].x, rtd2.st.units[m5_slot(&rtd2, 1)].x)
	testing.expect_value(t, rtd1.st.units[m5_slot(&rtd1, 1)].y, rtd2.st.units[m5_slot(&rtd2, 1)].y)
	testing.expect_value(t, rtd1.st.units[m5_slot(&rtd1, 1)].acp, rtd2.st.units[m5_slot(&rtd2, 1)].acp)
	s1 := runtime_to_state(&rtd1)
	defer state_destroy(&s1)
	s2 := runtime_to_state(&rtd2)
	defer state_destroy(&s2)
	b1 := state_serialize(&s1)
	defer delete(b1)
	b2 := state_serialize(&s2)
	defer delete(b2)
	testing.expect_value(t, len(b1), len(b2))
	if len(b1) == len(b2) {
		for i := 0; i < len(b1); i += 1 {
			if b1[i] != b2[i] {
				testing.expect(t, false, "M5 replay state serialization differs")
				break
			}
		}
	}
}

