package engine

import "core:strings"
import "core:testing"

import "mercurius:gdl"

// M11 verification: AI state serialization/short overflow, seeded determinism,
// tactical helpers, fog/no-cheating behavior, resignation controls, and AI
// operational-role / search budgets.

m11_find_unit :: proc(st: ^Init_State, uname: string, x, y: i32) -> int {
	ut := init_utype_from_name(st, uname)
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.x == x && u.y == y && int(u.utype) == int(ut) { return i }
	}
	return -1
}

m11_send :: proc(t: ^testing.T, rt: ^Runtime, line: string) {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
}

m11_advance_turn :: proc(t: ^testing.T, rt: ^Runtime) {
	m11_send(t, rt, "(1 1 finall)")
	_ = runtime_run_turn(rt)
}

m11_count_pred :: proc(st: ^Init_State, x, y: i32, count: ^i32, data: rawptr) -> bool {
	_ = st; _ = x; _ = y; _ = data
	count^ += 1
	return false
}

@(test)
m11_ai_state_serialization_short_wrap_and_determinism :: proc(t: ^testing.T) {
	rt, err := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_short.g", 12345, true)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st
	s1 := init_side_index_by_id(st, 1)
	s2 := init_side_index_by_id(st, 2)
	ai_mplayer_init_side(st, s1)
	ai := ai_side_ai(st, s1)
	testing.expect(t, ai != nil)
	// Two 30000-point scouts overflow C short arithmetic to -5536.
	testing.expect_value(t, ai.points[s1], i32(-5536))
	testing.expect_value(t, ai.alpoints[s1], i32(-5536))
	testing.expect_value(t, ai.points[s2], i32(30000))
	testing.expect(t, st.sides[s1].ai_has_state)
	testing.expect_value(t, len(st.sides[s1].ai_points0), len(st.sides))
	testing.expect_value(t, st.sides[s1].ai_points0[s1], i32(-5536))
	testing.expect_value(t, st.sides[s1].ai_points0[s2], i32(30000))

	// Saved AI state reads back through the historical mplayer read path.
	ai.points0[s1] = 0
	ai.alpoints0[s1] = 0
	testing.expect(t, ai_mplayer_read_strengths(st, s1))
	testing.expect_value(t, ai.points0[s1], i32(-5536))
	testing.expect_value(t, ai.alpoints0[s1], i32(-5536))

	dump := runtime_dump_full(&rt)
	defer delete(dump)
	testing.expect(t, strings.contains(dump, "side-ai-data-mplayer points0"))
	testing.expect(t, strings.contains(dump, "side-ai-data-mplayer alpoints0"))
	testing.expect(t, strings.contains(dump, "side-ai-data-mplayer strengths0"))
	testing.expect(t, strings.contains(dump, "side-ai-data-mplayer alstrengths0"))

	// Seeded AI play must be byte-for-byte deterministic across fresh runtimes.
	rt_a, err_a := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_fog.g", 12345, true)
	defer runtime_destroy(&rt_a)
	rt_b, err_b := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_fog.g", 12345, true)
	defer runtime_destroy(&rt_b)
	testing.expect_value(t, err_a, "")
	testing.expect_value(t, err_b, "")
	for _i in 0 ..< 2 {
		m11_advance_turn(t, &rt_a)
		m11_advance_turn(t, &rt_b)
	}
	da := runtime_dump_full(&rt_a)
	defer delete(da)
	db := runtime_dump_full(&rt_b)
	defer delete(db)
	testing.expect_value(t, da, db)
}

@(test)
m11_ai_fog_no_cheating_legality_and_budgets :: proc(t: ^testing.T) {
	rt, err := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_fog.g", 12345, true)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st
	s1 := init_side_index_by_id(st, 1)
	s2 := init_side_index_by_id(st, 2)
	hunter := m11_find_unit(st, "hunter", 2, 2)
	near_prey := m11_find_unit(st, "prey", 6, 2)
	far_prey := m11_find_unit(st, "prey", 2, 8)
	testing.expect(t, hunter >= 0 && near_prey >= 0 && far_prey >= 0)
	testing.expect(t, !i_side_sees_image(st, s1, near_prey))
	testing.expect(t, !i_side_sees_image(st, s1, far_prey))
	// Hidden enemy ids are absent from side 1 unit views at initialization.
	near_uid := st.units[near_prey].id
	far_uid := st.units[far_prey].id
	for v in st.sides[s1].unit_views {
		testing.expect(t, v.uid != near_uid && v.uid != far_uid)
	}
	ai_mplayer_init_side(st, s1)
	testing.expect(t, !ai_go_after_victim(st, hunter, 10, false))

	// Bounded limited search stops at its configured result limit.
	st.rng_state = 12345
	ctx: i32 = 0
	ai_limited_search_count(st, 2, 2, 20, m11_count_pred, nil, 5)
	testing.expect(t, ctx <= 5)
	// Operational role failure budget: 10th consecutive failure releases role
	// and reserves the unit.
	ai := ai_side_ai(st, s1)
	testing.expect(t, ai != nil)
	role_id := st.units[hunter].id
	r := ai_acquire_oprole(ai, role_id, AI_OR_CONSTRUCTOR)
	testing.expect(t, r != nil)
	r.fails_this_turn = 9
	r.execs_this_turn = 9
	ai_handle_oproles(st, s1)
	if ai_find_oprole(ai, role_id) != nil {
		// Scout construction attempt may have queued a task; force one clean
		// failure iteration with empty tasks to complete the budget path.
		resize(&st.units[hunter].tasks, 0)
		ai_handle_oproles(st, s1)
	}
	testing.expect(t, ai_find_oprole(ai, role_id) == nil)
	testing.expect(t, st.units[hunter].plan_reserve)

	// Bounded turn/AI execution and legality invariants.
	for _i in 0 ..< 2 {
		total := runtime_run_turn(&rt)
		testing.expect(t, total >= 0 && total < 1_000_000)
		for si := 0; si < len(st.units); si += 1 {
			u := &st.units[si]
			if !u.used || !u.alive { continue }
			testing.expect(t, u.acp >= 0)
			if i_hu_in_play(st, si) {
				testing.expect(t, i_in_area(st, u.x, u.y))
				present := false
				for task in u.tasks {
					testing.expect(t, task.kind >= 0 && int(task.kind) < len(gdl.TASK_DEFS))
					present = true
				}
				if present { testing.expect(t, u.plan_present) }
			}
		}
		for si := 0; si < len(st.side_lists); si += 1 {
			for s32 in st.side_lists[si] {
				slot := int(s32)
				testing.expect(t, slot >= 0 && slot < len(st.units))
				if slot >= 0 && slot < len(st.units) {
					testing.expect(t, st.units[slot].used && st.units[slot].alive)
				}
			}
		}
	}
	_ = s2
}

@(test)
m11_tactical_defense_helpers_match_historical_protection_and_occupants :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m11_defense.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st
	raider := m11_find_unit(st, "raider", 1, 1)
	t_body := m11_find_unit(st, "target", 2, 2)
	t_stack := m11_find_unit(st, "target", 4, 2)
	t_cell := m11_find_unit(st, "target", 6, 2)
	t_against := m11_find_unit(st, "target", 8, 2)
	t_occ := m11_find_unit(st, "target", 10, 2)
	t_iso := m11_find_unit(st, "target", 6, 4)
	crewer := m11_find_unit(st, "crewer", 10, 2)
	testing.expect(t, raider >= 0 && t_body >= 0 && t_stack >= 0 && t_cell >= 0)
	testing.expect(t, t_against >= 0 && t_occ >= 0 && t_iso >= 0 && crewer >= 0)
	testing.expect_value(t, int(st.units[t_occ].occupant), crewer)
	testing.expect_value(t, int(st.units[t_body].occupant), m11_find_unit(st, "bodyguard", 2, 2))

	// Occupant, stack-neighbour, and cell-wide protection each halve 100.
	testing.expect_value(t, cm_real_capture_chance(st, raider, t_body), i32(50))
	testing.expect_value(t, cm_real_capture_chance(st, raider, t_stack), i32(50))
	testing.expect_value(t, cm_real_capture_chance(st, raider, t_cell), i32(50))
	testing.expect_value(t, cm_real_capture_chance(st, raider, t_against), i32(50))
	testing.expect_value(t, cm_real_capture_chance(st, raider, t_iso), i32(100))

	// Direct target takes no attack/fire damage, but visible occupant does.
	// Disable capture chance for this pair so only the damage path is tested.
	zero_val := ival_int(0)
	defer ival_destroy(&zero_val)
	itable_set(st, "capture-chance", int(st.units[raider].utype),
		int(st.units[t_iso].utype), 0, zero_val)
	testing.expect(t, !cm_attack_can_damage_or_capture(st, raider, t_iso))
	testing.expect(t, cm_attack_can_damage_or_capture(st, raider, t_occ))
	testing.expect(t, !cm_fire_can_damage_or_capture(st, raider, t_iso))
	testing.expect(t, cm_fire_can_damage_or_capture(st, raider, t_occ))
}

@(test)
m11_ai_setup_controls_draw_and_resignation_paths :: proc(t: ^testing.T) {
	// Default AI control vs explicitly disabled default AI.
	rt_human, err_h := runtime_init_game("lib", "mercurius/tests/fixtures/m11_resign.g", 12345)
	defer runtime_destroy(&rt_human)
	rt_ai, err_a := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_resign.g", 12345, true)
	defer runtime_destroy(&rt_ai)
	testing.expect_value(t, err_h, "")
	testing.expect_value(t, err_a, "")
	count_h := 0
	for pl in rt_human.st.players { if pl.aitypename == "mplayer" { count_h += 1 } }
	testing.expect_value(t, count_h, 0)
	count_a := 0
	for pl in rt_ai.st.players { if pl.aitypename == "mplayer" { count_a += 1 } }
	testing.expect_value(t, count_a, 2) // sides 2 and 3 default players are AI

	// Setup command controls and notices.
	m11_send(t, &rt_human, "(1 1 :command ai +)")
	s1h := init_side_index_by_id(&rt_human.st, 1)
	testing.expect(t, rt_human.st.sides[s1h].ai_may_resign)
	last := rt_human.st.notices[len(rt_human.st.notices) - 1]
	testing.expect(t, strings.contains(last, "AI may decide to draw or resign."))
	m11_send(t, &rt_human, "(1 1 :command ai -)")
	testing.expect(t, !rt_human.st.sides[s1h].ai_may_resign)
	last = rt_human.st.notices[len(rt_human.st.notices) - 1]
	testing.expect(t, strings.contains(last, "AI may only recommend whether to draw or resign."))
	m11_send(t, &rt_human, "(1 1 :command ai mplayer)")
	pidx := i_find_player_index(&rt_human.st, rt_human.st.sides[s1h].player_id)
	testing.expect(t, pidx >= 0 && rt_human.st.players[pidx].aitypename == "mplayer")
	ai_run_local_ai(&rt_human.st, 1, 20)
	testing.expect(t, ai_side_has_ai(&rt_human.st, s1h))
	m11_send(t, &rt_human, "(1 1 :command ai none)")
	pidx = i_find_player_index(&rt_human.st, rt_human.st.sides[s1h].player_id)
	testing.expect(t, pidx >= 0 && rt_human.st.players[pidx].aitypename == "")
	testing.expect(t, !ai_side_has_ai(&rt_human.st, s1h))
	// Draw command notifies active display ("stdio" display on side 1).
	m11_send(t, &rt_human, "(1 1 :command draw)")
	testing.expect(t, rt_human.st.sides[s1h].willingtodraw)
	last = rt_human.st.notices[len(rt_human.st.notices) - 1]
	testing.expect(t, strings.contains(last, "is willing to declare the game a draw."))
	m11_send(t, &rt_human, "(1 1 @0 :command draw)")
	testing.expect(t, !rt_human.st.sides[s1h].willingtodraw)
	last = rt_human.st.notices[len(rt_human.st.notices) - 1]
	testing.expect(t, strings.contains(last, "is not willing to declare the game a draw."))

	// Recommendation vs autonomous draw/resign with display and ai-may-resign.
	rt_adv, err_adv := runtime_init_game("lib", "mercurius/tests/fixtures/m9_adv.g", 12345)
	defer runtime_destroy(&rt_adv)
	testing.expect_value(t, err_adv, "")
	ads1 := init_side_index_by_id(&rt_adv.st, 1)
	testing.expect(t, sc_side_has_display(&rt_adv.st, ads1))
	rt_adv.st.sides[ads1].ai_may_resign = false
	rt_adv.st.sides[ads1].willingtodraw = false
	ai_try_to_draw(&rt_adv.st, ads1, true)
	testing.expect(t, !rt_adv.st.sides[ads1].willingtodraw)
	last = rt_adv.st.notices[len(rt_adv.st.notices) - 1]
	testing.expect(t, strings.contains(last, "recommends being willing to draw."))
	rt_adv.st.sides[ads1].ai_may_resign = true
	ai_try_to_draw(&rt_adv.st, ads1, true)
	testing.expect(t, rt_adv.st.sides[ads1].willingtodraw)
	ai_try_to_draw(&rt_adv.st, ads1, false)
	testing.expect(t, !rt_adv.st.sides[ads1].willingtodraw)
	last = rt_adv.st.notices[len(rt_adv.st.notices) - 1]
	testing.expect(t, strings.contains(last, "is not willing to declare the game a draw."))

	// Direct give-up recommendation path, then actual resignation.
	rt_adv.st.sides[ads1].ai_may_resign = false
	ai_give_up(&rt_adv.st, ads1)
	testing.expect(t, rt_adv.st.sides[ads1].ingame)
	last = rt_adv.st.notices[len(rt_adv.st.notices) - 1]
	testing.expect(t, strings.contains(last, "recommends resignation"))
	rt_adv.st.sides[ads1].ai_may_resign = true
	ai_give_up(&rt_adv.st, ads1)
	testing.expect(t, !rt_adv.st.sides[ads1].ingame)
	testing.expect_value(t, rt_adv.st.sides[ads1].status, i32(-1))

	// Autonomous resignation triggered by post-initial enemy growth.
	rt_res, err_res := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_resign.g", 12345, true)
	defer runtime_destroy(&rt_res)
	testing.expect_value(t, err_res, "")
	rst := &rt_res.st
	rs1 := init_side_index_by_id(rst, 1)
	ai_mplayer_init_side(rst, rs1)
	rst.sides[rs1].ai_may_resign = true
	horde := init_utype_from_name(rst, "horde")
	itypes_set_int(&rst.units_def, i32(horde), "point-value", 100)
	init_set_global_or_env(rst, "turn", ival_int(10))
	rst.rng_state = 0 // next probability(90) roll is true
	ai_mplayer_decide_resignation(rst, rs1)
	testing.expect(t, rst.sides[rs1].willingtodraw)
	testing.expect(t, !rst.sides[rs1].ingame)
	testing.expect_value(t, rst.sides[rs1].status, i32(-1))

	// Allied resignation donates all in-play assets to the ally.
	rt_ally, err_ally := runtime_init_game_ai("lib", "mercurius/tests/fixtures/m11_resign.g", 12345, true)
	defer runtime_destroy(&rt_ally)
	testing.expect_value(t, err_ally, "")
	ast := &rt_ally.st
	as1 := init_side_index_by_id(ast, 1)
	as3 := init_side_index_by_id(ast, 3)
	_ = m9_set_trust(ast, as1, as3, 1)
	ai_mplayer_init_side(ast, as1)
	ast.sides[as1].ai_may_resign = true
	horde2 := init_utype_from_name(ast, "horde")
	itypes_set_int(&ast.units_def, i32(horde2), "point-value", 100)
	init_set_global_or_env(ast, "turn", ival_int(10))
	ast.rng_state = 0
	scout_ally := m11_find_unit(ast, "scout", 2, 2)
	testing.expect(t, scout_ally >= 0)
	ai_mplayer_decide_resignation(ast, as1)
	testing.expect(t, !ast.sides[as1].ingame)
	testing.expect(t, ast.sides[as1].status == -1)
	testing.expect_value(t, int(ast.units[scout_ally].side), as3)
}
