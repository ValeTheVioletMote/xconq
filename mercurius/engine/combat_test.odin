package engine

import "core:testing"

// M6 combat verification: attack/fire/capture/overrun/detonate actions,
// model-0/model-1 semantics, protection, detonation/terrain damage, capture/
// garrison/surrender/self-unit side loss, stats/events/past units, combat
// tasks, fog-safe action state, and invalid-target/range/ammo/ACP rejects.

c6_slot :: proc(rt: ^Runtime, id: i32) -> int {
	return mv_find_unit_dead_or_alive(&rt.st, id)
}

c6_exec :: proc(t: ^testing.T, rt: ^Runtime, line: string) -> Command_Outcome {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(rt)
	return out
}

c6_line :: proc(t: ^testing.T, rt: ^Runtime, out: ^Command_Outcome, expected: string) {
	testing.expect(t, out.has_action_line)
	text := runtime_action_line_outcome(rt, out)
	defer delete(text)
	testing.expect_value(t, text, expected)
}

c6_type :: proc(rt: ^Runtime, name: string) -> int {
	for r, i in rt.st.units_def.rows {
		if r.name == name { return i }
	}
	return -1
}

c6_side :: proc(rt: ^Runtime, id: i32) -> int {
	return init_side_index_by_id(&rt.st, id)
}

c6_ttype :: proc(rt: ^Runtime, name: string) -> int {
	for r, i in rt.st.terrain.rows {
		if r.name == name { return i }
	}
	return -1
}

c6_expect_events :: proc(t: ^testing.T, rt: ^Runtime, types: []i32) {
	testing.expect_value(t, len(rt.st.hist_events), len(types))
	n := min(len(rt.st.hist_events), len(types))
	for i := 0; i < n; i += 1 {
		testing.expect_value(t, rt.st.hist_events[i].type, types[i])
	}
}

@(test)
combat_attack_counterattack_miss_and_statistics_match_oracle :: proc(t: ^testing.T) {
	// Model-0 hit/damage and per-side attack/hit statistics.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	out := c6_exec(t, &rt, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	c6_line(t, &rt, &out, "s1 I 1 (2,2) tries [attack \"s2 I 2 (2,3)\" 100] - action-done")
	a := c6_slot(&rt, 1)
	d := c6_slot(&rt, 2)
	testing.expect_value(t, rt.st.units[a].hp, i32(10))
	testing.expect_value(t, rt.st.units[a].acp, i32(4))
	testing.expect_value(t, rt.st.units[d].hp, i32(7))
	testing.expect_value(t, rt.st.units[d].hp2, i32(7))
	testing.expect_value(t, rt.st.units[d].acp, i32(4))
	inf := c6_type(&rt, "infantry")
	s1 := c6_side(&rt, 1)
	testing.expect_value(t, rt.st.sides[s1].atkstats[inf][inf], i32(1))
	testing.expect_value(t, rt.st.sides[s1].hitstats[inf][inf], i32(3))
	c6_expect_events(t, &rt, []i32{2, 4, 16})
	testing.expect_value(t, rt.st.hist_events[2].observers, i32(4))
	testing.expect_value(t, rt.st.hist_events[2].data[0], i32(2))
	testing.expect_value(t, rt.st.hist_events[2].data[1], i32(10))
	testing.expect_value(t, rt.st.hist_events[2].data[2], i32(7))

	// Counterattack damages the attacker too, in defender-then-attacker order.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_counter.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = c6_exec(t, &rt2, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt2.st.units[c6_slot(&rt2, 1)].hp, i32(7))
	testing.expect_value(t, rt2.st.units[c6_slot(&rt2, 2)].hp, i32(7))
	c6_expect_events(t, &rt2, []i32{2, 4, 16, 16})
	testing.expect_value(t, rt2.st.hist_events[2].data[0], i32(2))
	testing.expect_value(t, rt2.st.hist_events[3].data[0], i32(1))

	// Seeded miss: no damage event, zero hit statistics, ACP still spent.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_miss.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = c6_exec(t, &rt3, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect_value(t, rt3.st.units[c6_slot(&rt3, 2)].hp, i32(10))
	testing.expect_value(t, rt3.st.units[c6_slot(&rt3, 1)].acp, i32(4))
	s1m := c6_side(&rt3, 1)
	testing.expect_value(t, rt3.st.sides[s1m].atkstats[inf][inf], i32(1))
	testing.expect_value(t, rt3.st.sides[s1m].hitstats[inf][inf], i32(0))
	c6_expect_events(t, &rt3, []i32{2, 4})
}

@(test)
combat_capture_wreck_retreat_surrender_garrison_and_self_unit :: proc(t: ^testing.T) {
	// Kill, wreck, and capture consequences.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m6_capture.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	lines := [?]string{
		"(1 1 attack 2 100)",
		"(1 3 attack 4 100)",
		"(1 5 capture 6)",
		"(1 9 capture 10)",
	}
	results := [?]i32{RESULT_DONE, RESULT_DONE, RESULT_CAPTURE_SUCCEEDED, RESULT_CAPTURE_SUCCEEDED}
	for line, i in lines {
		out := c6_exec(t, &rt, line)
		testing.expect_value(t, out.result_code, results[i])
	}
	u2 := &rt.st.units[c6_slot(&rt, 2)]
	u4 := &rt.st.units[c6_slot(&rt, 4)]
	u6 := &rt.st.units[c6_slot(&rt, 6)]
	u10 := &rt.st.units[c6_slot(&rt, 10)]
	testing.expect(t, !u2.alive)
	testing.expect_value(t, u2.hp, i32(0))
	testing.expect_value(t, u2.hp2, i32(-3))
	testing.expect(t, !u4.alive)
	testing.expect_value(t, u6.side, i32(c6_side(&rt, 1)))
	testing.expect_value(t, u6.origside, i32(2))
	testing.expect_value(t, u6.number, i32(1))
	testing.expect_value(t, u10.number, i32(2))
	testing.expect_value(t, rt.st.units[c6_slot(&rt, 5)].actualmoves, i32(1))
	c6_expect_events(t, &rt, []i32{2, 4, 21, 21, 17, 17})
	testing.expect_value(t, len(rt.st.past_units), 4)
	testing.expect_value(t, rt.st.past_units[2].id, i32(-4))
	testing.expect_value(t, rt.st.hist_events[4].observers, i32(6))
	testing.expect_value(t, rt.st.hist_events[4].data[0], i32(-4))
	testing.expect_value(t, rt.st.hist_events[4].data[1], i32(5))

	// Wrecked unit type conversion preserves position and records wreck event.
	rtw, errw := runtime_init_game("lib", "mercurius/tests/fixtures/m6_wreck.g", 12345)
	defer runtime_destroy(&rtw)
	testing.expect_value(t, errw, "")
	outw := c6_exec(t, &rtw, "(1 1 attack 2 100)")
	testing.expect_value(t, outw.result_code, RESULT_DONE)
	wreck := c6_type(&rtw, "wreck")
	w2 := &rtw.st.units[c6_slot(&rtw, 2)]
	testing.expect_value(t, w2.utype, i32(wreck))
	testing.expect_value(t, w2.hp, i32(3))
	testing.expect_value(t, w2.hp2, i32(3))
	testing.expect_value(t, w2.x, i32(2))
	testing.expect_value(t, w2.y, i32(3))
	c6_expect_events(t, &rtw, []i32{2, 4, 22})
	testing.expect_value(t, rtw.st.hist_events[2].observers, i32(-1))
	testing.expect_value(t, rtw.st.hist_events[2].data[0], i32(-2))
	testing.expect_value(t, rtw.st.hist_events[2].data[1], i32(2))

	// Retreat moves the defender and charges retreat ACP.
	rtr, errr := runtime_init_game("lib", "mercurius/tests/fixtures/m6_retreat.g", 12345)
	defer runtime_destroy(&rtr)
	testing.expect_value(t, errr, "")
	out := c6_exec(t, &rtr, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	tgt := &rtr.st.units[c6_slot(&rtr, 2)]
	testing.expect_value(t, tgt.x, i32(2))
	testing.expect_value(t, tgt.y, i32(4))
	testing.expect_value(t, tgt.acp, i32(3))
	testing.expect_value(t, tgt.actualmoves, i32(1))
	c6_expect_events(t, &rtr, []i32{2, 4})

	// Surrender captures the loser's last unit and ends the game with events.
	rts, errs := runtime_init_game("lib", "mercurius/tests/fixtures/m6_surrender.g", 12345)
	defer runtime_destroy(&rts)
	testing.expect_value(t, errs, "")
	out = c6_exec(t, &rts, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	s1s := c6_side(&rts, 1)
	s2s := c6_side(&rts, 2)
	testing.expect_value(t, rts.st.sides[s1s].status, i32(1))
	testing.expect_value(t, rts.st.sides[s2s].status, i32(-1))
	testing.expect(t, !rts.st.sides[s1s].ingame)
	testing.expect(t, !rts.st.sides[s2s].ingame)
	testing.expect(t, rts.st.sides[s2s].finished_turn)
	captured := &rts.st.units[c6_slot(&rts, 2)]
	testing.expect_value(t, captured.side, i32(s1s))
	testing.expect_value(t, captured.origside, i32(2))
	testing.expect_value(t, captured.number, i32(1))
	c6_expect_events(t, &rts, []i32{2, 4, 17, 9, 11, 7, 3})
	testing.expect_value(t, rts.st.hist_events[3].data[0], i32(2))
	testing.expect_value(t, rts.st.hist_events[3].data[1], i32(1))
	testing.expect_value(t, rts.st.hist_events[4].data[0], i32(1))
	testing.expect_value(t, rts.st.hist_events[4].data[1], i32(1))

	// Garrison capture consumes the builder and records garrisoned event data.
	rtg, errg := runtime_init_game("lib", "mercurius/tests/fixtures/m6_garrison.g", 12345)
	defer runtime_destroy(&rtg)
	testing.expect_value(t, errg, "")
	out = c6_exec(t, &rtg, "(1 1 capture 2)")
	testing.expect_value(t, out.result_code, RESULT_CAPTURE_SUCCEEDED)
	builder := &rtg.st.units[c6_slot(&rtg, 1)]
	newu := &rtg.st.units[c6_slot(&rtg, 2)]
	testing.expect(t, !builder.alive)
	testing.expect_value(t, builder.hp, i32(0))
	testing.expect_value(t, newu.side, i32(c6_side(&rtg, 1)))
	testing.expect_value(t, newu.plan_creation_turn, i32(1))
	testing.expect_value(t, newu.number, i32(1))
	c6_expect_events(t, &rtg, []i32{2, 4, 17, 26})
	testing.expect_value(t, rtg.st.hist_events[2].data[0], i32(-2))
	testing.expect_value(t, rtg.st.hist_events[2].data[1], i32(-3))
	testing.expect_value(t, rtg.st.hist_events[3].data[0], i32(-3))
	testing.expect_value(t, rtg.st.hist_events[3].data[1], i32(2))

	// Killing a side's self unit invokes resurrect_self_unit and side loss.
	rtl, errl := runtime_init_game("lib", "mercurius/tests/fixtures/m6_self.g", 12345)
	defer runtime_destroy(&rtl)
	testing.expect_value(t, errl, "")
	out = c6_exec(t, &rtl, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	s1l := c6_side(&rtl, 1)
	s2l := c6_side(&rtl, 2)
	testing.expect_value(t, rtl.st.sides[s1l].self_unit, i32(c6_slot(&rtl, 1)))
	testing.expect_value(t, rtl.st.sides[s2l].self_unit, i32(-1))
	testing.expect_value(t, rtl.st.sides[s1l].status, i32(1))
	testing.expect_value(t, rtl.st.sides[s2l].status, i32(-1))
	c6_expect_events(t, &rtl, []i32{2, 4, 21, 9, 11, 7, 3})
	testing.expect_value(t, rtl.st.hist_events[3].data[0], i32(2))
	testing.expect_value(t, rtl.st.hist_events[3].data[1], i32(-2))
}

@(test)
combat_fire_detonate_terrain_occupant_model1_and_encounters :: proc(t: ^testing.T) {
	// Fire-at, fire-into, and self detonation damage and statistics.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m6_fire.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	lines := [?]string{
		"(1 1 fire-at 2 -1)",
		"(1 3 fire-into 7 4 0 -1)",
		"(1 5 detonate 8 3 0)",
	}
	for line in lines {
		out := c6_exec(t, &rt, line)
		testing.expect_value(t, out.result_code, RESULT_DONE)
	}
	hp_expected := [?]struct{ id, hp, acp: i32 }{
		{1, 10, 4}, {2, 7, 4}, {3, 10, 4}, {4, 5, 4}, {5, 8, 4}, {6, 8, 5},
	}
	for e in hp_expected {
		u := &rt.st.units[c6_slot(&rt, e.id)]
		testing.expect_value(t, u.hp, e.hp)
		testing.expect_value(t, u.hp2, e.hp)
		testing.expect_value(t, u.acp, e.acp)
	}
	c6_expect_events(t, &rt, []i32{2, 4, 16, 16, 16, 16, 16})
	rifle := c6_type(&rt, "rifle")
	target := c6_type(&rt, "target")
	s1 := c6_side(&rt, 1)
	testing.expect_value(t, rt.st.sides[s1].atkstats[rifle][rifle], i32(1))
	testing.expect_value(t, rt.st.sides[s1].atkstats[rifle][target], i32(4))
	testing.expect_value(t, rt.st.sides[s1].hitstats[rifle][rifle], i32(2))
	testing.expect_value(t, rt.st.sides[s1].hitstats[rifle][target], i32(10))

	// Multi-unit stack fire into: first target dies, second takes overflow.
	rts, errs := runtime_init_game("lib", "mercurius/tests/fixtures/m6_stack_fire.g", 12345)
	defer runtime_destroy(&rts)
	testing.expect_value(t, errs, "")
	out := c6_exec(t, &rts, "(1 1 fire-into 2 4 0 -1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect(t, !rts.st.units[c6_slot(&rts, 2)].alive)
	testing.expect_value(t, rts.st.units[c6_slot(&rts, 3)].hp, i32(2))
	testing.expect_value(t, len(rts.st.past_units), 1)
	testing.expect_value(t, rts.st.past_units[0].id, i32(-2))
	c6_expect_events(t, &rts, []i32{2, 4, 21})

	// Occupant protection: occupant is hit and killed, barge also damaged.
	rto, erro := runtime_init_game("lib", "mercurius/tests/fixtures/m6_occupant.g", 12345)
	defer runtime_destroy(&rto)
	testing.expect_value(t, erro, "")
	out = c6_exec(t, &rto, "(1 1 fire-into 2 4 0 -1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	barge := &rto.st.units[c6_slot(&rto, 2)]
	testing.expect_value(t, barge.hp, i32(5))
	testing.expect(t, !barge.plan_present)
	testing.expect(t, !rto.st.units[c6_slot(&rto, 3)].alive)
	c6_expect_events(t, &rto, []i32{2, 4, 21, 16})
	testing.expect_value(t, rto.st.hist_events[2].data[0], i32(-2))
	testing.expect_value(t, rto.st.hist_events[3].data[0], i32(2))
	testing.expect_value(t, rto.st.hist_events[3].data[2], i32(5))

	// Detonation damages nearby terrain and chains through blasts-into-ttype.
	rtt, errt := runtime_init_game("lib", "mercurius/tests/fixtures/m6_terrain.g", 12345)
	defer runtime_destroy(&rtt)
	testing.expect_value(t, errt, "")
	out = c6_exec(t, &rtt, "(1 1 detonate 2 3 0)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	crater := c6_ttype(&rtt, "crater")
	plains := c6_ttype(&rtt, "plains")
	crater_cells := [?]struct{x, y: i32}{
		{2, 3}, {2, 2}, {3, 2}, {1, 3}, {3, 3}, {1, 4}, {2, 4},
	}
	for c in crater_cells {
		testing.expect_value(t, int(i_terrain_at(&rtt.st, c.x, c.y)), crater)
	}
	testing.expect_value(t, int(i_terrain_at(&rtt.st, 2, 5)), plains)
	count := 0
	for t := 0; t < len(rtt.st.terrain_cells); t += 1 {
		if int(rtt.st.terrain_cells[t]) == crater { count += 1 }
	}
	testing.expect_value(t, count, 7)
	c6_expect_events(t, &rtt, []i32{2, 4})

	// Model-1 multi-round overrun and combat damage events.
	rtm, errm := runtime_init_game("lib", "mercurius/tests/fixtures/m6_model1.g", 12345)
	defer runtime_destroy(&rtm)
	testing.expect_value(t, errm, "")
	out = c6_exec(t, &rtm, "(1 1 overrun 2 3 0 100)")
	testing.expect_value(t, out.result_code, RESULT_OVERRUN_SUCCEEDED)
	tank := &rtm.st.units[c6_slot(&rtm, 1)]
	testing.expect_value(t, tank.hp, i32(7))
	testing.expect(t, !rtm.st.units[c6_slot(&rtm, 2)].alive)
	testing.expect_value(t, rtm.st.units[c6_slot(&rtm, 3)].hp, i32(5))
	c6_expect_events(t, &rtm, []i32{2, 4, 16, 16, 21})
	testing.expect_value(t, rtm.st.hist_events[2].observers, i32(2))
	testing.expect_value(t, rtm.st.hist_events[3].observers, i32(4))

	// Model-1 encounter results: vanish, type change, weighted choice.
	rte, erre := runtime_init_game("lib", "mercurius/tests/fixtures/m6_encounter.g", 12345)
	defer runtime_destroy(&rte)
	testing.expect_value(t, erre, "")
	out = c6_exec(t, &rte, "(1 1 overrun 2 3 0 100)")
	testing.expect_value(t, out.result_code, RESULT_OVERRUN_SUCCEEDED)
	testing.expect(t, !rte.st.units[c6_slot(&rte, 2)].alive)
	testing.expect_value(t, len(rte.st.past_units), 1)
	c6_expect_events(t, &rte, []i32{2, 4, 21})

	rte2, erre2 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_encounter2.g", 12345)
	defer runtime_destroy(&rte2)
	testing.expect_value(t, erre2, "")
	out = c6_exec(t, &rte2, "(1 1 overrun 2 3 0 100)")
	testing.expect_value(t, out.result_code, RESULT_OVERRUN_SUCCEEDED)
	kn := c6_type(&rte2, "knight")
	newk := &rte2.st.units[c6_slot(&rte2, 2)]
	testing.expect_value(t, newk.utype, i32(kn))
	testing.expect_value(t, newk.side, i32(c6_side(&rte2, 1)))
	testing.expect_value(t, newk.hp, i32(8))
	c6_expect_events(t, &rte2, []i32{2, 4, 34})
	testing.expect_value(t, rte2.st.hist_events[2].observers, i32(-1))
	testing.expect_value(t, rte2.st.hist_events[2].data[0], i32(-2))
	testing.expect_value(t, rte2.st.hist_events[2].data[1], i32(2))

	rte3, erre3 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_encounter3.g", 12345)
	defer runtime_destroy(&rte3)
	testing.expect_value(t, erre3, "")
	out = c6_exec(t, &rte3, "(1 1 overrun 2 3 0 100)")
	testing.expect_value(t, out.result_code, RESULT_OVERRUN_SUCCEEDED)
	testing.expect_value(t, rte3.st.units[c6_slot(&rte3, 2)].utype, i32(c6_type(&rte3, "knight")))
}

@(test)
combat_rejections_los_acp_and_fog_state :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m6_reject.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	lines := [?]string{
		"(1 1 attack 2 100)",
		"(1 3 attack 4 100)",
		"(1 5 attack 6 100)",
		"(1 7 attack 8 100)",
		"(1 9 attack 9 100)",
		"(1 9 attack 10 100)",
		"(1 1 fire-into 0 0 0 -1)",
		"(1 1 detonate 6 6 0)",
		"(1 1 overrun 6 6 0 100)",
		"(1 1 overrun 2 3 0 0)",
	}
	results := [?]i32{
		RESULT_NO_AMMO, RESULT_TOO_FAR, RESULT_TOO_FAR, RESULT_NO_AMMO,
		RESULT_ERROR, RESULT_ERROR, RESULT_FIRE_INTO_OUTSIDE_WORLD,
		RESULT_TOO_FAR, RESULT_TOO_FAR, RESULT_ERROR,
	}
	for line, i in lines {
		out := c6_exec(t, &rt, line)
		testing.expect_value(t, out.result_code, results[i])
	}
	c6_expect_events(t, &rt, []i32{2, 4})

	rta, erra := runtime_init_game("lib", "mercurius/tests/fixtures/m6_acp.g", 12345)
	defer runtime_destroy(&rta)
	testing.expect_value(t, erra, "")
	out := c6_exec(t, &rta, "(1 1 attack 2 100)")
	testing.expect_value(t, out.result_code, RESULT_NO_ACP)
	testing.expect_value(t, rta.st.units[c6_slot(&rta, 1)].acp, i32(5))
	c6_expect_events(t, &rta, []i32{2, 4})

	rtl, errl := runtime_init_game("lib", "mercurius/tests/fixtures/m6_los.g", 12345)
	defer runtime_destroy(&rtl)
	testing.expect_value(t, errl, "")
	out = c6_exec(t, &rtl, "(1 1 fire-at 2 -1)")
	testing.expect_value(t, out.result_code, RESULT_FIRE_BLOCKED)
	testing.expect_value(t, rtl.st.units[c6_slot(&rtl, 1)].acp, i32(5))
	c6_expect_events(t, &rtl, []i32{2, 4})

	// Protection modifiers: occupant/transport, stack, and cellwide protections
	// alter hit chance and legacy RNG draws deterministically.
	rtp, errp := runtime_init_game("lib", "mercurius/tests/fixtures/m6_protection.g", 10)
	defer runtime_destroy(&rtp)
	testing.expect_value(t, errp, "")
	plines := [?]string{
		"(1 1 fire-into 2 4 0 -1)",
		"(1 4 fire-at 5 -1)",
		"(1 7 fire-at 8 -1)",
	}
	for line in plines {
		outp := c6_exec(t, &rtp, line)
		testing.expect_value(t, outp.result_code, RESULT_DONE)
	}
	testing.expect_value(t, rtp.st.units[c6_slot(&rtp, 8)].hp, i32(5))
	testing.expect_value(t, rtp.st.units[c6_slot(&rtp, 8)].acp, i32(4))
	testing.expect_value(t, rtp.st.units[c6_slot(&rtp, 3)].hp, i32(10))
	testing.expect_value(t, rtp.st.units[c6_slot(&rtp, 5)].hp, i32(10))
	c6_expect_events(t, &rtp, []i32{2, 4, 16})
	testing.expect_value(t, rtp.st.hist_events[2].observers, i32(4))
	testing.expect_value(t, rtp.st.hist_events[2].data[0], i32(8))
	testing.expect_value(t, rtp.st.hist_events[2].data[2], i32(5))

	// Fog fixture: action succeeds and far unseen enemy remains unaffected.
	rtf, errf := runtime_init_game("lib", "mercurius/tests/fixtures/m6_fog.g", 12345)
	defer runtime_destroy(&rtf)
	testing.expect_value(t, errf, "")
	out = c6_exec(t, &rtf, "(1 1 fire-at 2 -1)")
	testing.expect_value(t, out.result_code, RESULT_DONE)
	testing.expect(t, !rtf.st.units[c6_slot(&rtf, 2)].alive)
	testing.expect_value(t, rtf.st.units[c6_slot(&rtf, 3)].hp, i32(5))
	c6_expect_events(t, &rtf, []i32{2, 4, 21})
	s1f := c6_side(&rtf, 1)
	testing.expect_value(t, i_terrain_view_val(&rtf.st, s1f, 2, 2) != 0, true)
	testing.expect_value(t, i_uv_find(&rtf.st, s1f, c6_slot(&rtf, 3)), -1)
}

@(test)
combat_tasks_capture_hit_position_and_direct_hit_unit :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m6_task_capture.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	out := c6_exec(t, &rt, "(1 1 task capture 2 1 1)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	u1 := &rt.st.units[c6_slot(&rt, 1)]
	u2 := &rt.st.units[c6_slot(&rt, 2)]
	testing.expect_value(t, u2.side, i32(c6_side(&rt, 1)))
	testing.expect_value(t, u2.origside, i32(2))
	testing.expect_value(t, u2.number, i32(1))
	testing.expect_value(t, u1.x, i32(2))
	testing.expect_value(t, u1.y, i32(3))
	testing.expect_value(t, u1.acp, i32(3))
	testing.expect_value(t, u1.actualmoves, i32(1))
	testing.expect_value(t, len(u1.tasks), 0)
	testing.expect(t, u1.plan_wait)
	c6_expect_events(t, &rt, []i32{2, 4, 17})
	testing.expect_value(t, rt.st.hist_events[2].data[0], i32(-2))
	testing.expect_value(t, rt.st.hist_events[2].data[1], i32(1))

	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_task_hitpos.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	out = c6_exec(t, &rt2, "(1 1 task hit-pos 2 4 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	rifle := &rt2.st.units[c6_slot(&rt2, 1)]
	target := &rt2.st.units[c6_slot(&rt2, 2)]
	testing.expect_value(t, target.hp, i32(1))
	testing.expect_value(t, rifle.acp, i32(2))
	testing.expect_value(t, len(rifle.tasks), 0)
	c6_expect_events(t, &rt2, []i32{2, 4, 16, 16, 16})
	testing.expect_value(t, rt2.st.hist_events[2].data[3 - 1], i32(7))
	testing.expect_value(t, rt2.st.hist_events[4].data[3 - 1], i32(1))

	// Empty target beyond range queues a move-to task and retries hit-pos.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_task_fallback.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out = c6_exec(t, &rt3, "(1 1 task hit-pos 10 10 0)")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	rf := &rt3.st.units[c6_slot(&rt3, 1)]
	testing.expect_value(t, rf.x, i32(11))
	testing.expect_value(t, rf.y, i32(7))
	testing.expect_value(t, rf.acp, i32(0))
	testing.expect_value(t, rf.actualmoves, i32(5))
	testing.expect_value(t, len(rf.tasks), 2)
	testing.expect_value(t, rf.tasks[0].kind, i32(Task_Index.Move_To))
	testing.expect_value(t, rf.tasks[0].args[0], i32(10))
	testing.expect_value(t, rf.tasks[0].args[1], i32(10))
	testing.expect_value(t, rf.tasks[1].kind, i32(Task_Index.Hit_Pos))
	testing.expect_value(t, rf.tasks[1].args[0], i32(10))
	testing.expect_value(t, rf.tasks[1].args[1], i32(10))

	// Direct capture task: CAPTURE bit wins over ATTACK/FIRE when both valid.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_task_capture.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	slot := c6_slot(&rt4, 1)
	cap_task := Task_State{
		kind = i32(Task_Index.Capture),
		args = {2, CM_CAPTURE_METHOD_CAPTURE | CM_CAPTURE_METHOD_ATTACK, 1, 0, 0, 0},
	}
	ph_add_task(&rt4.st, slot, ADD_TO_AGENDA_AS_FIFO, cap_task)
	_ = runtime_run_turn(&rt4)
	testing.expect_value(t, rt4.st.units[c6_slot(&rt4, 2)].side, i32(c6_side(&rt4, 1)))
	testing.expect_value(t, len(rt4.st.units[slot].tasks), 0)
	testing.expect_value(t, rt4.st.units[slot].acp, i32(3))

	// Direct hit-unit task with n>0 attempts multiple fires and stops at n.
	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m6_task_hitpos.g", 12345)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	slot5 := c6_slot(&rt5, 1)
	hit_task := Task_State{
		kind = i32(Task_Index.Hit_Unit),
		args = {2, CM_HIT_METHOD_FIRE, 2, 0, 0, 0},
	}
	ph_add_task(&rt5.st, slot5, ADD_TO_AGENDA_AS_FIFO, hit_task)
	_ = runtime_run_turn(&rt5)
	testing.expect_value(t, rt5.st.units[c6_slot(&rt5, 2)].hp, i32(4))
	testing.expect_value(t, rt5.st.units[slot5].acp, i32(3))
	testing.expect_value(t, len(rt5.st.units[slot5].tasks), 0)
	c6_expect_events(t, &rt5, []i32{2, 4, 16, 16})
}
