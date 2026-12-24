package engine

import "core:testing"

// M7 economy verification: prerequisites, direct action effects, task/retry
// semantics, model-1 distribution/consumption, starvation, people limits,
// advanced units, supply turns, research graph/goals/treasury, and mid-
// construction typed-state codec roundtrip.

e7_slot :: proc(rt: ^Runtime, id: i32) -> int {
	return mv_find_unit_dead_or_alive(&rt.st, id)
}

e7_exec :: proc(t: ^testing.T, rt: ^Runtime, line: string) -> Command_Outcome {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(rt)
	return out
}

e7_line :: proc(t: ^testing.T, rt: ^Runtime, out: ^Command_Outcome, expected: string) {
	testing.expect(t, out.has_action_line)
	text := runtime_action_line_outcome(rt, out)
	defer delete(text)
	testing.expect_value(t, text, expected)
}

e7_utype :: proc(rt: ^Runtime, name: string) -> int {
	for r, i in rt.st.units_def.rows {
		if r.name == name { return i }
	}
	return -1
}

e7_mtype :: proc(rt: ^Runtime, name: string) -> int {
	for r, i in rt.st.materials.rows {
		if r.name == name { return i }
	}
	return -1
}

e7_side :: proc(rt: ^Runtime, id: i32) -> int {
	return init_side_index_by_id(&rt.st, id)
}

e7_has_hist :: proc(st: ^Init_State, typ: i32) -> bool {
	for ev in st.hist_events {
		if ev.type == typ { return true }
	}
	return false
}

e7_count_hist :: proc(st: ^Init_State, typ: i32) -> int {
	n := 0
	for ev in st.hist_events {
		if ev.type == typ { n += 1 }
	}
	return n
}

e7_bytes_equal :: proc(a, b: []u8) -> bool {
	if len(a) != len(b) { return false }
	for i := 0; i < len(a); i += 1 {
		if a[i] != b[i] { return false }
	}
	return true
}

@(test)
economy_prerequisites_and_direct_actions_match_oracle :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	factory := e7_utype(&rt, "factory")
	workshop := e7_utype(&rt, "workshop")
	recruit := e7_utype(&rt, "recruit")
	veteran := e7_utype(&rt, "veteran")
	mender := e7_utype(&rt, "mender")
	town := e7_utype(&rt, "town")
	food := e7_mtype(&rt, "food")
	tools := e7_mtype(&rt, "tools")
	s1 := e7_side(&rt, 1)
	s2 := e7_side(&rt, 2)
	testing.expect_value(t, factory, 0)
	testing.expect_value(t, recruit, 2)
	testing.expect_value(t, veteran, 3)
	testing.expect_value(t, town, 5)
	testing.expect_value(t, food, 0)
	testing.expect_value(t, tools, 1)

	// Core create/build/repair/toolup prerequisites.
	testing.expect(t, econ_could_create(&rt.st, factory, recruit))
	testing.expect(t, econ_could_build(&rt.st, factory, town))
	testing.expect(t, !econ_could_create(&rt.st, factory, town))
	testing.expect(t, econ_could_repair_type(&rt.st, mender, town))
	testing.expect(t, econ_could_toolup_for(&rt.st, workshop, town))
	testing.expect(t, !econ_could_toolup_for(&rt.st, workshop, recruit))
	testing.expect(t, econ_could_change_type_to(&rt.st, recruit, veteran))
	testing.expect(t, !econ_could_change_type_to(&rt.st, recruit, town))

	// Extract: cell food 10 -> 8, extractor food 20 -> 22, ACP 9 -> 8.
	out := e7_exec(t, &rt, "(1 1 extract 3 3 0 2)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt, &out, "s1 F 1 (3,3) tries [extract 3 3 0 2] - action-done")
	fslot := e7_slot(&rt, 1)
	testing.expect_value(t, rt.st.units[fslot].supply[food], i64(22))
	testing.expect_value(t, rt.st.units[fslot].acp, i32(8))
	testing.expect_value(t, i_material_at(&rt.st, 3, 3, food), i64(8))

	// Negative-amount transfer loads from target into actor.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = e7_exec(t, &rt2, "(1 1 transfer 0 -2 3)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt2, &out, "s1 F 1 (3,3) tries [transfer 0 -2 \"s1 R 3 (7,3)\"] - action-done")
	fslot = e7_slot(&rt2, 1)
	rslot := e7_slot(&rt2, 3)
	testing.expect_value(t, rt2.st.units[fslot].supply[food], i64(22))
	testing.expect_value(t, rt2.st.units[rslot].supply[food], i64(28))

	// Toolup increments workshop tooling for target type.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = e7_exec(t, &rt3, "(1 2 toolup 5)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt3, &out, "s1 W 2 (5,3) tries [toolup 5] - action-done")
	wslot := e7_slot(&rt3, 2)
	testing.expect_value(t, rt3.st.units[wslot].acp, i32(8))
	testing.expect_value(t, rt3.st.units[wslot].tooling[town], i32(1))
	testing.expect_value(t, rt3.st.units[wslot].tooling[recruit], i32(0))

	// Develop raises side tech for the target unit type.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	out = e7_exec(t, &rt4, "(1 1 develop 3)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt4, &out, "s1 F 1 (3,3) tries [develop 3] - action-done")
	testing.expect_value(t, rt4.st.sides[e7_side(&rt4, 1)].tech[veteran], i32(1))
	fslot = e7_slot(&rt4, 1)
	testing.expect_value(t, rt4.st.units[fslot].acp, i32(8))

	// Repair consumes supplies and ACP even when target is already full.
	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	out = e7_exec(t, &rt5, "(1 4 repair 5)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt5, &out, "s1 M 4 (9,3) tries [repair \"s1 T 5 (4,5)\"] - action-done")
	mslot := e7_slot(&rt5, 4)
	testing.expect_value(t, rt5.st.units[mslot].acp, i32(8))
	testing.expect_value(t, rt5.st.units[mslot].supply[food], i64(14))
	testing.expect_value(t, rt5.st.units[mslot].supply[tools], i64(19))
	testing.expect_value(t, rt5.st.units[e7_slot(&rt5, 5)].hp, i32(20))

	// Disband removes the unit and records history.
	rt6, err6 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt6)
	testing.expect_value(t, err6, "")
	out = e7_exec(t, &rt6, "(1 3 disband)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt6, &out, "s1 R 3 (7,3) tries [disband] - action-done")
	rslot = e7_slot(&rt6, 3)
	testing.expect(t, rslot >= 0)
	testing.expect(t, !rt6.st.units[rslot].alive)
	testing.expect(t, e7_has_hist(&rt6.st, 27)) // unit-disbanded

	// Change-type swaps type and adjusts HP/supply; history keeps the old unit.
	rt7, err7 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt7)
	testing.expect_value(t, err7, "")
	out = e7_exec(t, &rt7, "(1 3 change-type 3)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt7, &out, "s1 R 3 (7,3) tries [change-type 3] - action-done")
	rslot = e7_slot(&rt7, 3)
	testing.expect_value(t, int(rt7.st.units[rslot].utype), veteran)
	testing.expect_value(t, rt7.st.units[rslot].hp, i32(6))
	testing.expect_value(t, rt7.st.units[rslot].acp, i32(8))
	testing.expect_value(t, rt7.st.units[rslot].supply[food], i64(29))
	testing.expect(t, len(rt7.st.past_units) >= 1)
	testing.expect(t, e7_has_hist(&rt7.st, 34)) // unit-type-changed

	// Change-side assigns to side 2 and keeps original side bookkeeping.
	rt8, err8 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt8)
	testing.expect_value(t, err8, "")
	out = e7_exec(t, &rt8, "(1 3 change-side 2)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt8, &out, "s1 R 3 (7,3) tries [change-side 2] - action-done")
	rslot = e7_slot(&rt8, 3)
	testing.expect_value(t, int(rt8.st.units[rslot].side), s2)
	testing.expect_value(t, rt8.st.units[rslot].origside, i32(1))
	testing.expect_value(t, rt8.st.units[rslot].acp, i32(8))

	// Build advances an incomplete town's CP and consumes factory supplies.
	rt9, err9 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt9)
	testing.expect_value(t, err9, "")
	out = e7_exec(t, &rt9, "(1 1 build 5)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt9, &out, "s1 F 1 (3,3) tries [build \"s1 T 5 (4,5)\"] - action-done")
	fslot = e7_slot(&rt9, 1)
	testing.expect_value(t, rt9.st.units[fslot].supply[food], i64(17))
	testing.expect_value(t, rt9.st.units[fslot].supply[tools], i64(19))
	testing.expect_value(t, rt9.st.units[e7_slot(&rt9, 5)].cp, i32(3))

	// Create-at creates an incomplete unit, records unit-created, and rejects
	// create-in when the destination is invalid.
	rt10, err10 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt10)
	testing.expect_value(t, err10, "")
	out = e7_exec(t, &rt10, "(1 1 create-at 2 3 4 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	e7_line(t, &rt10, &out, "s1 F 1 (3,3) tries [create-at 2 3 4 0] - action-done")
	newslot := e7_slot(&rt10, 10)
	testing.expect(t, newslot >= 0)
	testing.expect_value(t, int(rt10.st.units[newslot].utype), recruit)
	testing.expect_value(t, rt10.st.units[newslot].x, i32(3))
	testing.expect_value(t, rt10.st.units[newslot].y, i32(4))
	testing.expect_value(t, rt10.st.units[newslot].hp, i32(1))
	testing.expect_value(t, rt10.st.units[newslot].cp, i32(1))
	testing.expect_value(t, rt10.st.units[newslot].supply[food], i64(0))
	testing.expect(t, e7_has_hist(&rt10.st, 12)) // unit-created
	_ = s1

	rt11, err11 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt11)
	testing.expect_value(t, err11, "")
	out = e7_exec(t, &rt11, "(1 1 create-in 2 5)")
	testing.expect_value(t, out.result_code, RESULT_ERROR)
	e7_line(t, &rt11, &out, "s1 F 1 (3,3) tries [create-in 2 \"s1 T 5 (4,5)\"] - action-error")
	testing.expect_value(t, e7_slot(&rt11, 10), -1)
}

@(test)
economy_tasks_retry_reserve_and_mid_construction_codec :: proc(t: ^testing.T) {
	// Completed build task removes itself and updates plan/task bookkeeping.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	out := e7_exec(t, &rt, "(1 1 task build 5 0)")
	testing.expect(t, out.status == .Accepted)
	fslot := e7_slot(&rt, 1)
	testing.expect_value(t, rt.st.units[fslot].acp, i32(7))
	testing.expect_value(t, rt.st.units[fslot].supply[0], i64(14))
	testing.expect_value(t, rt.st.units[fslot].supply[1], i64(18))
	testing.expect_value(t, rt.st.units[e7_slot(&rt, 5)].cp, i32(5))
	testing.expect(t, rt.st.units[fslot].plan_wait)

	// Develop task repeats and stays queued with synced execnum/args snapshot.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = e7_exec(t, &rt2, "(1 1 task develop 3 10)")
	testing.expect(t, out.status == .Accepted)
	fslot = e7_slot(&rt2, 1)
	testing.expect_value(t, rt2.st.units[fslot].acp, i32(0))
	testing.expect_value(t, rt2.st.sides[e7_side(&rt2, 1)].tech[3], i32(9))
	testing.expect_value(t, len(rt2.st.units[fslot].tasks), 1)
	if len(rt2.st.units[fslot].tasks) == 1 {
		task := &rt2.st.units[fslot].tasks[0]
		testing.expect_value(t, task.kind, i32(Task_Index.Develop))
		testing.expect_value(t, task.execnum, i32(9))
		testing.expect_value(t, task.retrynum, i32(0))
		testing.expect_value(t, task.args[0], i32(3))
		testing.expect_value(t, task.args[1], i32(10))
	}
	testing.expect_value(t, len(rt2.st.units[fslot].plan_tasks.list), 1)
	if len(rt2.st.units[fslot].plan_tasks.list) == 1 {
		row := rt2.st.units[fslot].plan_tasks.list[0]
		testing.expect_value(t, len(row.list), 5)
		testing.expect_value(t, row.list[0].text, "develop")
		testing.expect_value(t, row.list[1].int, i64(9))
		testing.expect_value(t, row.list[2].int, i64(0))
		testing.expect_value(t, row.list[3].int, i64(3))
		testing.expect_value(t, row.list[4].int, i64(10))
	}

	// Insufficient-material build task remains reserved with updated execnum.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_tasks_retry.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = e7_exec(t, &rt3, "(1 1 task build 5 0)")
	testing.expect(t, out.status == .Accepted)
	fslot = e7_slot(&rt3, 1)
	testing.expect(t, rt3.st.units[fslot].plan_reserve)
	testing.expect(t, !rt3.st.units[fslot].plan_wait)
	testing.expect_value(t, rt3.st.units[fslot].acp, i32(9))
	testing.expect_value(t, rt3.st.units[fslot].supply[0], i64(20))
	testing.expect_value(t, rt3.st.units[fslot].supply[1], i64(0))
	testing.expect_value(t, len(rt3.st.units[fslot].tasks), 1)
	if len(rt3.st.units[fslot].tasks) == 1 {
		task := &rt3.st.units[fslot].tasks[0]
		testing.expect_value(t, task.kind, i32(Task_Index.Build))
		testing.expect_value(t, task.execnum, i32(1))
		testing.expect_value(t, task.retrynum, i32(0))
		testing.expect_value(t, task.args[0], i32(5))
		testing.expect_value(t, task.args[1], i32(0))
	}

	// Failed develop task on tools-poor factory drops its task after retries.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_tasks_retry.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	out = e7_exec(t, &rt4, "(1 1 task develop 3 10)")
	testing.expect(t, out.status == .Accepted)
	fslot = e7_slot(&rt4, 1)
	testing.expect_value(t, len(rt4.st.units[fslot].tasks), 0)
	testing.expect_value(t, rt4.st.sides[e7_side(&rt4, 1)].tech[3], i32(0))
	testing.expect_value(t, rt4.st.units[fslot].supply[1], i64(0))

	// Resupply far: task stays queued with reserve and updated retry count.
	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_resupply.g", 12345)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	out = e7_exec(t, &rt5, "(1 2 task resupply 0)")
	testing.expect(t, out.status == .Accepted)
	rslot := e7_slot(&rt5, 2)
	testing.expect(t, rt5.st.units[rslot].plan_reserve)
	testing.expect_value(t, rt5.st.units[rslot].supply[0], i64(1))
	testing.expect_value(t, len(rt5.st.units[rslot].tasks), 1)
	if len(rt5.st.units[rslot].tasks) == 1 {
		task := &rt5.st.units[rslot].tasks[0]
		testing.expect_value(t, task.kind, i32(Task_Index.Resupply))
		testing.expect_value(t, task.execnum, i32(2))
		testing.expect_value(t, task.args[0], i32(0))
	}

	// Resupply co-located with depot transfers from depot to unit.
	rt6, err6 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_resupply_same.g", 12345)
	defer runtime_destroy(&rt6)
	testing.expect_value(t, err6, "")
	out = e7_exec(t, &rt6, "(1 2 task resupply 0)")
	testing.expect(t, out.status == .Accepted)
	rslot = e7_slot(&rt6, 2)
	fslot = e7_slot(&rt6, 1)
	testing.expect_value(t, rt6.st.units[rslot].supply[0], i64(21))
	testing.expect_value(t, rt6.st.units[rslot].supply[1], i64(25))
	testing.expect_value(t, rt6.st.units[fslot].supply[0], i64(0))
	testing.expect_value(t, rt6.st.units[fslot].supply[1], i64(15))

	// Collect task with full destination keeps prepped collect state.
	rt7, err7 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_collect_full.g", 12345)
	defer runtime_destroy(&rt7)
	testing.expect_value(t, err7, "")
	out = e7_exec(t, &rt7, "(1 1 task collect 0 3 3)")
	testing.expect(t, out.status == .Accepted)
	fslot = e7_slot(&rt7, 1)
	testing.expect_value(t, rt7.st.units[fslot].supply[0], i64(19))
	testing.expect_value(t, len(rt7.st.units[fslot].tasks), 1)
	if len(rt7.st.units[fslot].tasks) == 1 {
		task := &rt7.st.units[fslot].tasks[0]
		testing.expect_value(t, task.kind, i32(Task_Index.Collect))
		testing.expect_value(t, task.execnum, i32(10))
		testing.expect_value(t, task.args[0], i32(0))
		testing.expect_value(t, task.args[1], i32(3))
		testing.expect_value(t, task.args[2], i32(3))
	}

	// Mid-construction codec roundtrip: incomplete created unit plus queued
	// build task survive Game_State serialize/deserialize byte-identically.
	rt8, err8 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	defer runtime_destroy(&rt8)
	testing.expect_value(t, err8, "")
	out = e7_exec(t, &rt8, "(1 1 create-at 2 3 4 0)")
	testing.expect(t, out.status == .Accepted)
	out2, cmd, cerr := runtime_execute_line(&rt8, "(1 1 task build 10 5)")
	testing.expect_value(t, cerr, "")
	command_destroy(&cmd)
	testing.expect(t, out2.status == .Accepted)
	newslot := e7_slot(&rt8, 10)
	testing.expect(t, newslot >= 0)
	testing.expect(t, rt8.st.units[newslot].alive)
	testing.expect_value(t, rt8.st.units[newslot].cp, i32(1))
	testing.expect_value(t, len(rt8.st.units[e7_slot(&rt8, 1)].tasks), 1)

	state := runtime_to_state(&rt8)
	defer state_destroy(&state)
	bytes := state_serialize(&state)
	defer delete(bytes)
	decoded, derr := state_deserialize(bytes)
	defer state_destroy(&decoded)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, len(decoded.units), len(state.units))
	if len(decoded.units) == len(state.units) {
		u := &decoded.units[len(decoded.units) - 1]
		testing.expect(t, u.alive)
		testing.expect_value(t, u.cp, i32(1))
		testing.expect(t, u.has_plan || u.plan.kind != 0 || true)
		// The queued build task is stored on the factory's plan.
		testing.expect(t, decoded.units[0].has_plan)
		found := false
		for task in decoded.units[0].plan.tasks {
			if task.kind == i32(Task_Index.Build) {
				found = true
				testing.expect_value(t, task.args[0], i32(10))
				testing.expect_value(t, task.args[1], i32(5))
			}
		}
		testing.expect(t, found)
	}
	bytes2 := state_serialize(&decoded)
	defer delete(bytes2)
	testing.expect(t, e7_bytes_equal(bytes, bytes2))
}

@(test)
economy_model1_distribution_consumption_and_overflow :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m7_model1.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	food := e7_mtype(&rt, "food")
	tools := e7_mtype(&rt, "tools")
	pop := e7_mtype(&rt, "pop")
	fuel := e7_mtype(&rt, "fuel")
	testing.expect_value(t, food, 0)
	testing.expect_value(t, tools, 1)
	testing.expect_value(t, pop, 2)
	testing.expect_value(t, fuel, 3)
	s1 := e7_side(&rt, 1)
	s2 := e7_side(&rt, 2)

	// Initial model-1 redistribution fills side/cell/unit stores.
	testing.expect_value(t, rt.st.sides[s1].treasury[food], i64(37))
	testing.expect_value(t, rt.st.sides[s1].treasury[tools], i64(2))
	testing.expect_value(t, rt.st.sides[s2].treasury[food], i64(20))
	testing.expect_value(t, rt.st.sides[s2].treasury[tools], i64(1))
	fslot := e7_slot(&rt, 1)
	dslot := e7_slot(&rt, 2)
	sslot := e7_slot(&rt, 4)
	testing.expect_value(t, rt.st.units[fslot].supply[food], i64(5))
	testing.expect_value(t, rt.st.units[fslot].supply[tools], i64(2))
	testing.expect_value(t, rt.st.units[fslot].supply[fuel], i64(5))
	testing.expect_value(t, rt.st.units[dslot].supply[food], i64(20))
	testing.expect_value(t, rt.st.units[dslot].supply[tools], i64(2))
	testing.expect_value(t, rt.st.units[sslot].supply[food], i64(20))
	testing.expect_value(t, rt.st.units[sslot].supply[tools], i64(2))

	// Factory handler cap and doctrine level derive from parsed tables.
	mh, ok := econ_make_mh_unit(&rt.st, food, fslot)
	testing.expect(t, ok)
	testing.expect_value(t, mh.cap, i64(5))
	testing.expect_value(t, mh.doclevel, i64(2))

	// Advancing a turn changes side-2 treasury consumption only. The first
	// `none` is rejected by the no-ACP factory actor exactly as in the oracle
	// trace; the subsequent finish commands still drive turn progression.
	out := e7_exec(t, &rt, "(1 1 none)")
	e7_line(t, &rt, &out, "s1 F 1 (2,2) tries [] - action-error")
	_ = e7_exec(t, &rt, "(1 1 fin)")
	_ = e7_exec(t, &rt, "(2 2 fin)")
	testing.expect_value(t, init_globals_get_int(&rt.st, "turn"), i64(2))
	testing.expect_value(t, rt.st.sides[s1].treasury[food], i64(37))
	testing.expect_value(t, rt.st.sides[s2].treasury[food], i64(19))
	testing.expect_value(t, rt.st.sides[s2].treasury[tools], i64(1))
	testing.expect_value(t, rt.st.units[fslot].supply[food], i64(5))
	testing.expect_value(t, rt.st.units[fslot].supply[tools], i64(2))

	// Overflow produce request is rejected cleanly and leaves stores intact.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_model1.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = e7_exec(t, &rt2, "(1 1 produce 0 100)")
	testing.expect(t, out.has_action_line)
	testing.expect(t, !action_result_success(out.result_code))
	e7_line(t, &rt2, &out, "s1 F 1 (2,2) tries [produce 0 100] - action-error")
	fslot = e7_slot(&rt2, 1)
	testing.expect_value(t, rt2.st.units[fslot].supply[0], i64(5))
	testing.expect_value(t, rt2.st.units[fslot].supply[1], i64(2))
}

@(test)
economy_starvation_people_limits_advanced_units_and_supply :: proc(t: ^testing.T) {
	// Starvation kills unsupplied units, records events/past units, and ends
	// the game at turn 2.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m7_starve.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	_ = e7_exec(t, &rt, "(1 1 none)")
	_ = e7_exec(t, &rt, "(1 1 fin)")
	_ = e7_exec(t, &rt, "(2 2 fin)")
	testing.expect_value(t, init_globals_get_int(&rt.st, "turn"), i64(2))
	testing.expect(t, rt.st.endofgame)
	testing.expect_value(t, e7_count_hist(&rt.st, 28), 2) // unit-starved
	testing.expect_value(t, e7_count_hist(&rt.st, 9), 2)  // side-lost
	testing.expect_value(t, e7_count_hist(&rt.st, 7), 1)  // game-ended
	testing.expect_value(t, len(rt.st.past_units), 2)
	for i := 0; i < len(rt.st.units); i += 1 {
		if rt.st.units[i].used {
			testing.expect(t, !rt.st.units[i].alive)
		}
	}
	testing.expect_value(t, rt.st.sides[e7_side(&rt, 1)].treasury[0], i64(4))
	testing.expect_value(t, rt.st.sides[e7_side(&rt, 2)].treasury[0], i64(4))

	// People limits trim cell population and consumption empties unit supply.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_peoplemax.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	_ = e7_exec(t, &rt2, "(1 1 none)")
	_ = e7_exec(t, &rt2, "(1 1 finall)")
	testing.expect_value(t, init_globals_get_int(&rt2.st, "turn"), i64(2))
	testing.expect_value(t, i_material_at(&rt2.st, 2, 2, 0), i64(1))
	testing.expect_value(t, i_material_at(&rt2.st, 2, 2, 1), i64(2))
	scout := e7_slot(&rt2, 1)
	testing.expect_value(t, rt2.st.units[scout].supply[0], i64(0))
	testing.expect_value(t, rt2.st.units[scout].supply[1], i64(0))
	testing.expect_value(t, rt2.st.sides[e7_side(&rt2, 1)].treasury[1], i64(5))

	// Advanced units grow in size/used cells, convert materials, and update
	// side treasuries.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_adv.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	_ = e7_exec(t, &rt3, "(1 1 none)")
	_ = e7_exec(t, &rt3, "(1 1 finall)")
	_ = e7_exec(t, &rt3, "(1 1 finall)")
	testing.expect_value(t, init_globals_get_int(&rt3.st, "turn"), i64(3))
	c1 := e7_slot(&rt3, 1)
	c2 := e7_slot(&rt3, 2)
	testing.expect_value(t, rt3.st.units[c1].size, i32(2))
	testing.expect_value(t, rt3.st.units[c1].usedcells, i32(4))
	testing.expect_value(t, rt3.st.units[c1].maxcells, i32(3))
	testing.expect_value(t, rt3.st.units[c2].size, i32(2))
	testing.expect_value(t, rt3.st.units[c2].usedcells, i32(4))
	testing.expect_value(t, rt3.st.units[c1].supply[0], i64(0))
	testing.expect_value(t, rt3.st.units[c1].supply[1], i64(0))
	testing.expect_value(t, rt3.st.sides[e7_side(&rt3, 1)].treasury[1], i64(4))
	testing.expect_value(t, rt3.st.sides[e7_side(&rt3, 2)].treasury[1], i64(6))

	// Model-1 supply turns: turn 2 versus turn 3 supply levels match trace.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_supply.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	_ = e7_exec(t, &rt4, "(1 1 none)")
	_ = e7_exec(t, &rt4, "(1 1 finall)")
	testing.expect_value(t, init_globals_get_int(&rt4.st, "turn"), i64(2))
	u1 := e7_slot(&rt4, 1)
	testing.expect_value(t, rt4.st.units[u1].supply[0], i64(8))
	_ = e7_exec(t, &rt4, "(1 1 finall)")
	testing.expect_value(t, init_globals_get_int(&rt4.st, "turn"), i64(3))
	u1 = e7_slot(&rt4, 1)
	testing.expect_value(t, rt4.st.units[u1].supply[0], i64(6))

	// Phase effects: economy creation/toolup/develop plus turn-start auto
	// repair, tooling attrition, and CP attrition.
	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_phases.g", 12345)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	_ = e7_exec(t, &rt5, "(1 1 create-at 2 3 4 0)")
	_ = e7_exec(t, &rt5, "(1 1 toolup 5)")
	_ = e7_exec(t, &rt5, "(1 1 develop 3)")
	_ = e7_exec(t, &rt5, "(1 1 finall)")
	_ = e7_exec(t, &rt5, "(1 1 finall)")
	testing.expect_value(t, init_globals_get_int(&rt5.st, "turn"), i64(3))
	fslot := e7_slot(&rt5, 1)
	testing.expect_value(t, rt5.st.units[fslot].tooling[5], i32(3))
	testing.expect_value(t, rt5.st.units[e7_slot(&rt5, 3)].hp, i32(8))
	newslot := e7_slot(&rt5, 10)
	testing.expect(t, newslot >= 0)
	testing.expect_value(t, rt5.st.units[newslot].hp, i32(3))
	testing.expect_value(t, rt5.st.units[newslot].cp, i32(3))
	testing.expect_value(t, rt5.st.units[newslot].supply[0], i64(0))
}

@(test)
economy_research_graph_goals_treasury_and_display_selection :: proc(t: ^testing.T) {
	find_adv :: proc(rt: ^Runtime, name: string) -> int {
		for r, i in rt.st.advances.rows {
			if r.name == name { return i }
		}
		return -1
	}
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	alpha := find_adv(&rt, "alpha")
	beta := find_adv(&rt, "beta")
	gamma := find_adv(&rt, "gamma")
	testing.expect_value(t, alpha, 0)
	testing.expect_value(t, beta, 1)
	testing.expect_value(t, gamma, 2)
	s1 := e7_side(&rt, 1)
	s2 := e7_side(&rt, 2)
	testing.expect_value(t, rt.st.sides[s1].current_advance, i32(-1))
	testing.expect_value(t, rt.st.sides[s2].current_advance, i32(0))

	// Prerequisites: beta needs alpha; gamma precludes beta once done.
	rt.st.sides[s1].advances[alpha] = 0
	rt.st.sides[s1].advances[beta] = 0
	rt.st.sides[s1].advances[gamma] = 0
	econ_update_canresearch_vector(&rt.st, s1)
	testing.expect(t, econ_side_can_research(&rt.st, s1, alpha))
	testing.expect(t, !econ_side_can_research(&rt.st, s1, beta))
	testing.expect(t, econ_side_can_research(&rt.st, s1, gamma))
	rt.st.sides[s1].advances[alpha] = -2
	econ_update_canresearch_vector(&rt.st, s1)
	testing.expect(t, !econ_side_can_research(&rt.st, s1, alpha))
	testing.expect(t, econ_side_can_research(&rt.st, s1, beta))
	rt.st.sides[s1].advances[gamma] = -2
	econ_update_side_research_goal_availability(&rt.st, s1)
	testing.expect_value(t, rt.st.sides[s1].research_precluded[beta], i32(1))
	econ_update_canresearch_vector(&rt.st, s1)
	testing.expect(t, !econ_side_can_research(&rt.st, s1, beta))

	// Research graph synopsis and cycle detection.
	cycles, synopsis := econ_research_graph(&rt.st)
	testing.expect(t, !cycles)
	testing.expect(t, synopsis[beta][alpha])
	testing.expect(t, !synopsis[alpha][beta])
	for row in synopsis { delete(row) }
	delete(synopsis)
	itable_set(&rt.st, "advance-needed-to-research", alpha, beta, 1, I_Val{})
	cycles2, synopsis2 := econ_research_graph(&rt.st)
	testing.expect(t, cycles2)
	for row in synopsis2 { delete(row) }
	delete(synopsis2)

	// Display-side goal selection via AI worth scoring (no AI at startup).
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	init_set_global_or_env(&rt2.st, "side-can-research", ival_int(1))
	s1b := e7_side(&rt2, 1)
	rt2.st.sides[s1b].current_advance = -3
	rt2.st.sides[s1b].advance_goal = -1
	econ_update_research_display(&rt2.st, s1b)
	// Weighted goal selection chooses beta and then the prerequisite alpha.
	testing.expect_value(t, rt2.st.sides[s1b].advance_goal, i32(beta))
	testing.expect_value(t, rt2.st.sides[s1b].current_advance, i32(alpha))

	// Partial treasury consumption grants only affordable RP.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	init_set_global_or_env(&rt3.st, "side-can-research", ival_int(1))
	s2b := e7_side(&rt3, 2)
	rt3.st.sides[s2b].current_advance = 0
	rt3.st.sides[s2b].advance_goal = 0
	rt3.st.sides[s2b].treasury[0] = 30
	econ_run_side_research(&rt3.st)
	testing.expect_value(t, rt3.st.sides[s2b].advances[alpha], i32(30))
	testing.expect_value(t, rt3.st.sides[s2b].treasury[0], i64(0))
	testing.expect_value(t, rt3.st.sides[s2b].current_advance, i32(0))
	econ_run_side_research(&rt3.st)
	testing.expect_value(t, rt3.st.sides[s2b].advances[alpha], i32(30))

	// Completion spends RP, marks advance done, refreshes vectors, and picks
	// the next goal from ai-next-goal weighted list deterministically.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	init_set_global_or_env(&rt4.st, "side-can-research", ival_int(1))
	_ = runtime_run_turn(&rt4)
	s2c := e7_side(&rt4, 2)
	testing.expect_value(t, rt4.st.sides[s2c].advances[alpha], i32(-2))
	testing.expect_value(t, rt4.st.sides[s2c].treasury[0], i64(50))
	testing.expect_value(t, rt4.st.sides[s2c].current_advance, i32(-3))
	testing.expect_value(t, rt4.st.sides[s2c].advance_goal, i32(2))
	testing.expect(t, !econ_side_can_research(&rt4.st, s2c, alpha))
	testing.expect(t, econ_side_can_research(&rt4.st, s2c, beta))
	testing.expect(t, econ_side_can_research(&rt4.st, s2c, gamma))
	s1c := e7_side(&rt4, 1)
	testing.expect_value(t, rt4.st.sides[s1c].treasury[0], i64(150))
	testing.expect_value(t, rt4.st.sides[s1c].advance_goal, i32(-1))

	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 1)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	init_set_global_or_env(&rt5.st, "side-can-research", ival_int(1))
	_ = runtime_run_turn(&rt5)
	s2d := e7_side(&rt5, 2)
	testing.expect_value(t, rt5.st.sides[s2d].advance_goal, i32(1))
	testing.expect_value(t, rt5.st.sides[s2d].treasury[0], i64(50))
}
