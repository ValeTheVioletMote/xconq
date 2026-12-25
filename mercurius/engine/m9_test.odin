package engine

import "core:strings"
import "core:testing"

import "mercurius:gdl"

// M9 verification: scorekeeper expressions/scoping/victory, plans/standing
// orders/formations, doctrines, setup rules, agreements, events/notices, and
// command paths not reachable through the skeleton oracle input syntax.

m9_eval_text :: proc(t: ^testing.T, st: ^Init_State, text: string) -> I_Val {
	parsed := gdl.parse_source("m9-expr", text)
	defer gdl.parsed_source_destroy(&parsed)
	testing.expect(t, len(parsed.diagnostics) == 0, text)
	testing.expect_value(t, len(parsed.exprs), 1)
	form := ival_from_expr(parsed.exprs[0])
	defer ival_destroy(&form)
	sk: ^I_Scorekeeper = &st.scorekeepers[0] if len(st.scorekeepers) > 0 else nil
	return sc_eval_expr(st, 0, sk, form)
}

m9_list_nums :: proc(t: ^testing.T, v: I_Val, expected: []i64) {
	testing.expect_value(t, v.kind, I_Kind.List)
	testing.expect_value(t, len(v.list), len(expected))
	for x, i in expected {
		if i < len(v.list) {
			n, ok := ival_as_num(v.list[i])
			testing.expect(t, ok)
			testing.expect_value(t, n, x)
		}
	}
}

m9_quoted_expect :: proc(t: ^testing.T, rt: ^Runtime, line: string) {
	out, cmd, err := runtime_execute_line(rt, line)
	defer command_destroy(&cmd)
	testing.expect_value(t, err, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
}

@(test)
m9_score_expression_arithmetic_boolean_and_list_quirks :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_model.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st

	v := m9_eval_text(t, st, "(+ 5 6)")
	testing.expect_value(t, v.kind, I_Kind.Int)
	testing.expect_value(t, v.int, i64(11))
	ival_destroy(&v)
	v = m9_eval_text(t, st, "(+)")
	testing.expect_value(t, v.int, i64(0)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(*)")
	testing.expect_value(t, v.int, i64(1)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(- -5)")
	testing.expect_value(t, v.int, i64(5)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(- -5 2 -7)")
	testing.expect_value(t, v.int, i64(0)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(/ 15 25)")
	testing.expect_value(t, v.int, i64(0)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(+ nil 25)")
	testing.expect_value(t, v.int, i64(25)); ival_destroy(&v)
	v = m9_eval_text(t, st, "(/ 15 0)")
	testing.expect_value(t, v.kind, I_Kind.Nil); ival_destroy(&v)

	v = m9_eval_text(t, st, "(+ 1 (2 3))")
	m9_list_nums(t, v, []i64{3, 4}); ival_destroy(&v)
	v = m9_eval_text(t, st, "(+ (1 -1) (2 4))")
	m9_list_nums(t, v, []i64{3, 3}); ival_destroy(&v)

	// Historical remove-list scalar quirk and compare/boolean quirks.
	v = m9_eval_text(t, st, `(remove-list 1 (1 2))`)
	testing.expect_value(t, v.kind, I_Kind.Nil); ival_destroy(&v)
	v = m9_eval_text(t, st, `(remove-list (1 2) (1 3 2 4))`)
	m9_list_nums(t, v, []i64{3, 4}); ival_destroy(&v)
	v = m9_eval_text(t, st, `(remove-list () (1 1 2))`)
	m9_list_nums(t, v, []i64{1, 1, 2}); ival_destroy(&v)
	// 'not' is a self-evaluating bound symbol historically, so list forms
	// evaluate as ordinary lists rather than boolean special forms.
	v = m9_eval_text(t, st, `(not (true))`)
	testing.expect_value(t, v.kind, I_Kind.List); ival_destroy(&v)
	v = m9_eval_text(t, st, `(not)`)
	testing.expect_value(t, v.kind, I_Kind.List); ival_destroy(&v)
	v = m9_eval_text(t, st, `(= 2 2 3)`)
	testing.expect_value(t, v.kind, I_Kind.Nil); ival_destroy(&v)
	v = m9_eval_text(t, st, `(< 1 2 3)`)
	testing.expect_value(t, v.int, i64(1)); ival_destroy(&v)
	v = m9_eval_text(t, st, `(+ 1 "x")`)
	testing.expect_value(t, v.kind, I_Kind.Nil); ival_destroy(&v)
}

@(test)
m9_scorekeeper_scoring_triggers_and_victory_paths :: proc(t: ^testing.T) {
	// Score arithmetic, when gating, applies-to/keep-score, trigger skipping.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_score.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(rt.st.scorekeepers), 3)
	testing.expect_value(t, rt.st.scorekeepers[0].keepscore, true)
	testing.expect_value(t, rt.st.scorekeepers[1].keepscore, false)
	testing.expect_value(t, rt.st.scorekeepers[0].whomask, i64(6))
	testing.expect_value(t, rt.st.scorekeepers[1].whomask, i64(4))
	s1 := init_side_index_by_id(&rt.st, 1)
	s2 := init_side_index_by_id(&rt.st, 2)
	testing.expect_value(t, rt.st.sides[s1].scores[0], i64(3))
	testing.expect_value(t, rt.st.sides[s2].scores[0], i64(3))
	m9_quoted_expect(t, &rt, "(1 1 finall)")
	_ = runtime_run_turn(&rt)
	m9_quoted_expect(t, &rt, "(1 1 finall)")
	_ = runtime_run_turn(&rt)
	testing.expect_value(t, rt.st.sides[s1].scores[0], i64(9))
	testing.expect_value(t, rt.st.sides[s2].scores[0], i64(9))
	testing.expect_value(t, rt.st.sides[0].scores[0], i64(3)) // indep initial

	// after-action (triggered) / after-event / after-turn accumulation.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_event.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	testing.expect_value(t, len(rt2.st.scorekeepers), 3)
	out, cmd, cerr := runtime_execute_line(&rt2, "(1 1 move 2 1 0)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt2)
	_, cmd, _ = runtime_execute_line(&rt2, "(1 1 finall)")
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt2)
	s1 = init_side_index_by_id(&rt2.st, 1)
	testing.expect_value(t, rt2.st.sides[s1].scores[0], i64(2))
	testing.expect_value(t, rt2.st.sides[s1].scores[1], i64(35))
	testing.expect_value(t, rt2.st.sides[s1].scores[2], i64(7))

	// last-side-wins victory, elimination, end-of-game events and notices.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_win.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	out, cmd, cerr = runtime_execute_line(&rt3, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt3)
	s1 = init_side_index_by_id(&rt3.st, 1)
	s2 = init_side_index_by_id(&rt3.st, 2)
	testing.expect_value(t, rt3.st.sides[s1].status, i32(1))
	testing.expect_value(t, rt3.st.sides[s2].status, i32(-1))
	testing.expect_value(t, rt3.st.sides[s1].ingame, false)
	testing.expect_value(t, rt3.st.sides[s2].ingame, false)
	testing.expect(t, len(rt3.st.hist_events) >= 6)
	found_lost := false; found_won := false; found_end := false
	for ev in rt3.st.hist_events {
		if ev.type == 9 { found_lost = true }
		if ev.type == 11 { found_won = true }
		if ev.type == 7 { found_end = true }
	}
	testing.expect(t, found_lost && found_won && found_end)
	notice_blob := strings.builder_make()
	defer strings.builder_destroy(&notice_blob)
	for n in rt3.st.notices { strings.write_string(&notice_blob, n); strings.write_byte(&notice_blob, '\n') }
	ns := strings.to_string(notice_blob)
	testing.expect(t, strings.contains(ns, "lost!") || strings.contains(ns, "lost"))
	testing.expect(t, strings.contains(ns, "won!") || strings.contains(ns, "won"))

	// last-alliance-wins with mutual trust makes both sides winners.
	rt4, err4 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_alliance.g", 12345)
	defer runtime_destroy(&rt4)
	testing.expect_value(t, err4, "")
	out, cmd, cerr = runtime_execute_line(&rt4, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt4)
	s1 = init_side_index_by_id(&rt4.st, 1)
	s2 = init_side_index_by_id(&rt4.st, 2)
	testing.expect_value(t, rt4.st.sides[s1].status, i32(1))
	testing.expect_value(t, rt4.st.sides[s2].status, i32(1))

	// Loss with controller transfers all units and records unit-acquired.
	rt5, err5 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_lose.g", 12345)
	defer runtime_destroy(&rt5)
	testing.expect_value(t, err5, "")
	out, cmd, cerr = runtime_execute_line(&rt5, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt5)
	s1 = init_side_index_by_id(&rt5.st, 1)
	s2 = init_side_index_by_id(&rt5.st, 2)
	testing.expect_value(t, rt5.st.sides[s2].status, i32(-1))
	testing.expect_value(t, rt5.st.sides[s1].status, i32(0))
	acquired := 0
	for ev in rt5.st.hist_events { if ev.type == 18 { acquired += 1 } }
	testing.expect(t, acquired >= 1)
}

@(test)
m9_notices_and_narratives_match_historical_tables :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_notice.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	out, cmd, cerr := runtime_execute_line(&rt, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt)

	has_goodbye := false
	has_victory := false
	for n in rt.st.notices {
		if strings.contains(n, "Goodbye, side!") { has_goodbye = true }
		if strings.contains(n, "Victory!") { has_victory = true }
	}
	testing.expect(t, has_goodbye)
	testing.expect(t, has_victory)
	ev_found := false
	for ev in rt.st.hist_events {
		if ev.type == 9 {
			desc := m9_historical_event_desc(&rt.st, 0, ev)
			defer delete(desc)
			testing.expect_value(t, desc, "History: side lost")
			ev_found = true
			break
		}
	}
	testing.expect(t, ev_found)
}

@(test)
m9_standing_orders_and_formations_execute_like_historical_engine :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_order.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	s1 := init_side_index_by_id(&rt.st, 1)
	u1 := action_find_unit_alive(&rt.st, 1)
	testing.expect(t, u1 >= 0)
	m9_quoted_expect(t, &rt, "(1 1 finall)")
	_ = runtime_run_turn(&rt)
	u1 = action_find_unit_alive(&rt.st, 1)
	testing.expect_value(t, rt.st.units[u1].x, i32(3))
	testing.expect(t, len(rt.st.units[u1].tasks) > 0)
	testing.expect(t, len(rt.st.sides[s1].orders) == 1)

	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_form.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	u2 := action_find_unit_alive(&rt2.st, 2)
	testing.expect(t, u2 >= 0)
	testing.expect_value(t, rt2.st.units[u2].plan_funit_id, i32(1))
	m9_quoted_expect(t, &rt2, "(1 1 finall)")
	_ = runtime_run_turn(&rt2)
	u2 = action_find_unit_alive(&rt2.st, 2)
	testing.expect_value(t, rt2.st.units[u2].y, i32(5))
	testing.expect(t, len(rt2.st.units[u2].tasks) > 0)
}

@(test)
m9_doctrine_setup_commands_and_agreement_lifecycle :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_doc.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st
	alpha := i_find_doctrine_by_name(st, "alpha")
	beta := i_find_doctrine_by_name(st, "beta")
	testing.expect(t, alpha >= 0 && beta >= 0)
	testing.expect_value(t, st.doctrines[alpha].resupply_percent, i32(11))
	testing.expect_value(t, st.doctrines[alpha].rearm_percent, i32(22))
	testing.expect_value(t, st.doctrines[alpha].repair_percent, i32(33))
	testing.expect_value(t, st.doctrines[alpha].resupply_complete, i32(100))
	testing.expect_value(t, st.doctrines[alpha].rearm_complete, i32(100))
	testing.expect_value(t, st.doctrines[alpha].repair_complete, i32(100))
	testing.expect_value(t, st.doctrines[alpha].min_turns_food, i32(5))
	testing.expect_value(t, st.doctrines[alpha].min_distance_fuel, i32(20))
	testing.expect_value(t, st.doctrines[alpha].locked, i32(2))
	testing.expect_value(t, st.doctrines[beta].resupply_percent, i32(44))
	testing.expect_value(t, st.doctrines[alpha].construction_run[0], i32(2))
	testing.expect_value(t, st.doctrines[alpha].construction_run[1], i32(1))
	s1 := init_side_index_by_id(st, 1)
	testing.expect_value(t, st.sides[s1].default_doctrine, st.doctrines[alpha].id)
	testing.expect_value(t, st.sides[s1].udoctrines[1], st.doctrines[beta].id)

	// Locked doctrine refuses change; unlocked beta changes.
	m9_quoted_expect(t, &rt, "(1 1 :command doctrine set beta resupply 30)")
	beta = i_find_doctrine_by_name(st, "beta")
	testing.expect_value(t, st.doctrines[beta].resupply_percent, i32(30))
	out, cmd, cerr := runtime_execute_line(&rt, "(1 1 :command doctrine set alpha repair 40)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	command_destroy(&cmd)
	alpha = i_find_doctrine_by_name(st, "alpha")
	testing.expect_value(t, st.doctrines[alpha].repair_percent, i32(33))

	// Name, formation, trust, submit/release, draw and disarmament commands.
	u1 := action_find_unit_alive(st, 1)
	u2 := action_find_unit_alive(st, 2)
	testing.expect(t, u1 >= 0 && u2 >= 0)
	m9_quoted_expect(t, &rt, `(1 1 :command name "Alpha Scout")`)
	testing.expect_value(t, st.units[u1].name, "Alpha Scout")
	name_events := 0
	for ev in st.hist_events { if ev.type == 35 { name_events += 1 } }
	testing.expect_value(t, name_events, 1)
	m9_quoted_expect(t, &rt, `(1 1 :command name "Alpha Scout")`)
	name_events = 0
	for ev in st.hist_events { if ev.type == 35 { name_events += 1 } }
	testing.expect_value(t, name_events, 1)

	m9_quoted_expect(t, &rt, "(1 1 :command formation 2 1 0 1 1)")
	testing.expect_value(t, st.units[u1].plan_funit_id, st.units[u2].id)
	testing.expect_value(t, m9_goal_type_name(st.units[u1].plan_formation), "keep-formation")
	m9_quoted_expect(t, &rt, "(1 1 :command formation none)")
	testing.expect_value(t, st.units[u1].plan_funit_id, i32(-1))
	testing.expect(t, ival_is_nil(st.units[u1].plan_formation))

	m9_quoted_expect(t, &rt, "(1 1 :command trust 2)")
	testing.expect_value(t, st.sides[s1].trusts[2], i32(1))
	m9_quoted_expect(t, &rt, "(1 1 :command distrust 2)")
	testing.expect_value(t, st.sides[s1].trusts[2], i32(0))
	m9_quoted_expect(t, &rt, "(1 1 :command submit 2)")
	testing.expect_value(t, st.sides[s1].controlled_by, i32(2))
	m9_quoted_expect(t, &rt, "(2 2 :command release 1)")
	testing.expect_value(t, st.sides[s1].controlled_by, i32(-1))
	m9_quoted_expect(t, &rt, "(1 1 :command draw)")
	testing.expect_value(t, st.sides[s1].willingtodraw, true)
	m9_quoted_expect(t, &rt, "(1 1 @0 :command draw)")
	testing.expect_value(t, st.sides[s1].willingtodraw, false)

	// Text standing order command (add-at-front, condition matching, cancel).
	s1 = init_side_index_by_id(st, 1)
	before_orders := len(st.sides[s1].orders)
	m9_quoted_expect(t, &rt, "(1 1 :command if scout at 1,1 move-to 5,4)")
	testing.expect_value(t, len(st.sides[s1].orders), before_orders + 1)
	o := st.sides[s1].orders[0]
	testing.expect_value(t, o.condtype, SOrder_Cond.At)
	testing.expect_value(t, o.a1, i32(1))
	testing.expect_value(t, o.a2, i32(1))
	testing.expect_value(t, o.task.kind, i32(Task_Index.Move_To))
	m9_quoted_expect(t, &rt, "(1 1 :command if scout at 1,1 nil)")
	testing.expect_value(t, len(st.sides[s1].orders), before_orders)

	// AI toggle and resignation.
	m9_quoted_expect(t, &rt, "(1 1 :command ai)")
	p0 := i_find_player_index(st, st.sides[s1].player_id)
	testing.expect_value(t, st.players[p0].aitypename, "mplayer")
	m9_quoted_expect(t, &rt, "(1 1 :command ai none)")
	testing.expect_value(t, st.players[p0].aitypename, "")
	m9_quoted_expect(t, &rt, "(1 1 :command ai +)")
	testing.expect_value(t, st.sides[s1].ai_may_resign, true)

	// Resignation through command path on a fresh state.
	rt_res, err_res := runtime_init_game("lib", "mercurius/tests/fixtures/m9_lose.g", 12345)
	defer runtime_destroy(&rt_res)
	testing.expect_value(t, err_res, "")
	m9_quoted_expect(t, &rt_res, "(2 2 :command resign)")
	rs2 := init_side_index_by_id(&rt_res.st, 2)
	testing.expect_value(t, rt_res.st.sides[rs2].ingame, false)
	testing.expect_value(t, rt_res.st.sides[rs2].status, i32(-1))
}

@(test)
m9_setup_advantage_classes_and_agreement_full_lifecycle :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_adv.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(rt.st.players), 2)
	testing.expect_value(t, rt.st.players[0].advantage, i32(5))
	testing.expect_value(t, rt.st.players[1].advantage, i32(3))
	s1 := init_side_index_by_id(&rt.st, 1)
	s2 := init_side_index_by_id(&rt.st, 2)
	testing.expect_value(t, i_actual_advantage(&rt.st, s1), i32(5))
	testing.expect_value(t, i_actual_advantage(&rt.st, s2), i32(3))
	testing.expect(t, m9_find_side_spec(&rt.st, "1") == s1)
	testing.expect(t, m9_find_side_spec(&rt.st, "One") == s1)
	testing.expect_value(t, m9_find_side_spec(&rt.st, "missing"), -1)
	testing.expect(t, m9_set_trust(&rt.st, s1, s2, 1))

	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_classes.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	scout := init_utype_from_name(&rt2.st, "scout")
	tank := init_utype_from_name(&rt2.st, "tank")
	cs1 := init_side_index_by_id(&rt2.st, 1)
	cs2 := init_side_index_by_id(&rt2.st, 2)
	testing.expect(t, i_type_allowed_on_side(&rt2.st, scout, cs1))
	testing.expect(t, !i_type_allowed_on_side(&rt2.st, scout, cs2))
	testing.expect(t, !i_type_allowed_on_side(&rt2.st, tank, cs1))
	testing.expect(t, i_type_allowed_on_side(&rt2.st, tank, cs2))
	unit_count := 0
	for u in rt2.st.units { if u.used && u.alive { unit_count += 1 } }
	testing.expect_value(t, unit_count, 2)

	// Agreement lifecycle and commands.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_model.g", 12345)
	defer runtime_destroy(&rt3)
	testing.expect_value(t, err3, "")
	as1 := init_side_index_by_id(&rt3.st, 1)
	as2 := init_side_index_by_id(&rt3.st, 2)
	m9_quoted_expect(t, &rt3, "(1 1 :command agreement-draft Pact)")
	testing.expect_value(t, len(rt3.st.agreements), 1)
	ag := &rt3.st.agreements[0]
	testing.expect_value(t, ag.id, i32(1))
	testing.expect_value(t, ag.name, "Pact")
	testing.expect_value(t, ag.state, AG_DRAFT)
	testing.expect_value(t, ag.drafters, m9_side_mask_bit(&rt3.st, as1))
	testing.expect_value(t, ag.drafters & m9_side_mask_bit(&rt3.st, as2), i64(0))

	m9_quoted_expect(t, &rt3, "(1 1 :command agreement-term 1 mutual defense)")
	testing.expect(t, ag.terms.kind == I_Kind.List && len(ag.terms.list) == 1)
	testing.expect_value(t, ag.terms.list[0].text, "mutual defense")

	m9_quoted_expect(t, &rt3, "(1 1 :command agreement-propose 1)")
	testing.expect_value(t, ag.state, AG_PROPOSED)
	testing.expect_value(t, ag.proposers, m9_side_mask_bit(&rt3.st, as1))
	testing.expect_value(t, ag.signers,
		m9_side_mask_bit(&rt3.st, as1) | m9_side_mask_bit(&rt3.st, as2))

	m9_quoted_expect(t, &rt3, "(1 1 :command agreement-sign 1)")
	testing.expect_value(t, ag.state, AG_PROPOSED)
	testing.expect_value(t, ag.willing, m9_side_mask_bit(&rt3.st, as1))
	m9_quoted_expect(t, &rt3, "(2 2 :command agreement-sign 1)")
	testing.expect_value(t, ag.state, AG_IN_FORCE)
	testing.expect_value(t, ag.willing,
		m9_side_mask_bit(&rt3.st, as1) | m9_side_mask_bit(&rt3.st, as2))

	// Malformed agreement commands and unknown doctrine names reject cleanly.
	out, cmd, cerr := runtime_execute_line(&rt3, "(1 1 :command agreement-propose 99)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	command_destroy(&cmd)
	out, cmd, cerr = runtime_execute_line(&rt3, "(1 1 :command doctrine set missing resupply 10)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	command_destroy(&cmd)
}

@(test)
m9_history_forms_descriptors_combat_notices_and_patterns :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_history.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	st := &rt.st
	pi := m9_find_past_unit_index(st, -2)
	testing.expect(t, pi >= 0)
	if pi >= 0 {
		pu := &st.past_units[pi]
		testing.expect_value(t, pu.utype, i32(init_utype_from_name(st, "scout")))
		testing.expect_value(t, pu.x, i32(3))
		testing.expect_value(t, pu.y, i32(4))
		testing.expect_value(t, pu.name, "Old Scout")
		testing.expect_value(t, pu.number, i32(7))
	}
	testing.expect(t, len(st.hist_events) >= 4)
	if len(st.hist_events) >= 2 {
		testing.expect_value(t, st.hist_events[0].type, i32(2)) // loaded log-started
		testing.expect_value(t, st.hist_events[0].startdate, i32(0))
		testing.expect_value(t, st.hist_events[1].type, i32(9)) // loaded side-lost
		testing.expect_value(t, st.hist_events[1].observers, i32(0))
		testing.expect_value(t, st.hist_events[1].data[0], i32(1))
		testing.expect_value(t, st.hist_events[1].data[1], i32(2))
	}
	ev_mk := I_Hist_Event{type = 25, startdate = 0, observers = -1}
	ev_mk.data[0] = -2
	pat_ok := gdl.parse_source("pat", "(unit-vanished scout)")
	defer gdl.parsed_source_destroy(&pat_ok)
	pat_bad := gdl.parse_source("pat", "(unit-vanished tank)")
	defer gdl.parsed_source_destroy(&pat_bad)
	if len(pat_ok.exprs) == 1 && len(pat_bad.exprs) == 1 {
		p1 := ival_from_expr(pat_ok.exprs[0]); defer ival_destroy(&p1)
		p2 := ival_from_expr(pat_bad.exprs[0]); defer ival_destroy(&p2)
		testing.expect(t, m9_pattern_matches_event(st, p1, ev_mk))
		testing.expect(t, !m9_pattern_matches_event(st, p2, ev_mk))
	}
	// Loaded side-lost event descriptor with scorekeeper reason.
	if len(st.hist_events) >= 2 {
		s1 := init_side_index_by_id(st, 1)
		desc := m9_historical_event_desc(st, s1, st.hist_events[1])
		defer delete(desc)
		testing.expect_value(t, desc, "you lost! (scorekeeper 2)")
	}
	// Number placeholder in vanished pattern resolves to past-unit handle.
	lis_parse := gdl.parse_source("lis", `(0 " poof")`)
	defer gdl.parsed_source_destroy(&lis_parse)
	if len(lis_parse.exprs) == 1 {
		lis := ival_from_expr(lis_parse.exprs[0]); defer ival_destroy(&lis)
		s1 := init_side_index_by_id(st, 1)
		msg := m9_event_desc_from_list(st, s1, lis, ev_mk)
		defer delete(msg)
		testing.expect(t, strings.contains(msg, "Old Scout"))
		testing.expect(t, strings.contains(msg, "poof"))
	}
	title_str := m9_short_side_title(st, init_side_index_by_id(st, 1))
	testing.expect_value(t, title_str, "One")
	delete(title_str)

	// Combat notices default and action-notices paths, plus revolt/surrender
	// direct notices during turn phases.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_notice2.g", 12345)
	defer runtime_destroy(&rt2)
	testing.expect_value(t, err2, "")
	m9_quoted_expect(t, &rt2, "(1 1 finall)")
	_ = runtime_run_turn(&rt2)
	has_revolt := false
	has_capture := false
	for n in rt2.st.notices {
		if strings.contains(n, "revolts, comes over to your side!") { has_revolt = true }
		if strings.contains(n, "captures your soldier!") { has_capture = true }
	}
	testing.expect(t, has_revolt)
	testing.expect(t, has_capture)

	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_model.g", 12345)
	defer runtime_destroy(&rt3)
	u1 := action_find_unit_alive(&rt3.st, 1)
	u2 := action_find_unit_alive(&rt3.st, 2)
	testing.expect(t, u1 >= 0 && u2 >= 0)
	m9_report_combat(&rt3.st, u1, u2, "capture")
	found_capture := false
	for n in rt3.st.notices {
		if strings.contains(n, "captures") { found_capture = true }
	}
	testing.expect(t, found_capture)
}

@(test)
m9_score_masks_triggers_run_replan_research_and_text_order_edges :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_score.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(rt.st.scorekeepers), 3)
	sk0 := &rt.st.scorekeepers[0]
	sk1 := &rt.st.scorekeepers[1]
	sk2 := &rt.st.scorekeepers[2]
	testing.expect_value(t, sk0.whomask, i64(6))
	testing.expect_value(t, sk0.knowntomask, i64(-1))
	testing.expect_value(t, sk1.whomask, i64(4))
	testing.expect_value(t, sk2.whomask, i64(-1))
	// Triggered gating: after-action scorekeeper with trigger but triggered=0
	// is skipped until triggered becomes nonzero.
	s1 := init_side_index_by_id(&rt.st, 1)
	before := rt.st.sides[s1].scores[1]
	sc_check_post_action_scores(&rt.st)
	testing.expect_value(t, rt.st.sides[s1].scores[1], before)
	sk2.triggered = true
	sc_check_post_action_scores(&rt.st)
	testing.expect_value(t, rt.st.sides[s1].scores[1], before + 100)

	// Text standing orders: quoted names, named-unit at/near quirk, direction
	// codes, near condition, and malformed inputs.
	rt2, err2 := runtime_init_game("lib", "mercurius/tests/fixtures/m9_model.g", 12345)
	defer runtime_destroy(&rt2)
	st := &rt2.st
	as1 := init_side_index_by_id(st, 1)
	u := action_find_unit_alive(st, 1)
	testing.expect(t, u >= 0)
	m9_quoted_expect(t, &rt2, `(1 1 :command name "Alpha Scout")`)
	order_base := len(st.sides[as1].orders)
	testing.expect(t, m9_parse_text_standing_order(st, as1, `scout at "Alpha Scout" move-to 4,5`))
	testing.expect_value(t, len(st.sides[as1].orders), order_base + 1)
	o := st.sides[as1].orders[0]
	testing.expect_value(t, o.condtype, SOrder_Cond.At)
	testing.expect_value(t, o.a1, i32(0))
	testing.expect_value(t, o.a2, i32(0))
	testing.expect_value(t, o.task.args[0], i32(4))
	testing.expect_value(t, o.task.args[1], i32(5))
	testing.expect(t, m9_parse_text_standing_order(st, as1, "all within 2 3,3 move-dir NE 1"))
	testing.expect_value(t, len(st.sides[as1].orders), order_base + 2)
	o = st.sides[as1].orders[0]
	testing.expect_value(t, o.condtype, SOrder_Cond.Near)
	testing.expect_value(t, o.a3, i32(2))
	testing.expect_value(t, o.a1, i32(3))
	testing.expect_value(t, o.a2, i32(3))
	testing.expect_value(t, o.task.kind, i32(Task_Index.Move_Dir))
	testing.expect_value(t, o.task.args[0], i32(0)) // NE
	testing.expect_value(t, o.task.args[1], i32(1))
	testing.expect(t, m9_parse_text_standing_order(st, as1, "scout at 3,3 move-dir y 2"))
	o = st.sides[as1].orders[0]
	testing.expect_value(t, o.task.args[0], i32(5)) // y == NW
	testing.expect(t, !m9_parse_text_standing_order(st, as1, "bogus at 1,1 sentry 1"))
	testing.expect(t, !m9_parse_text_standing_order(st, as1, "scout at 1,1 move-dir nope 1"))
	testing.expect_value(t, len(st.sides[as1].orders), order_base + 3)
	testing.expect(t, m9_parse_text_standing_order(st, as1, "scout at 3,3 nil"))
	// Cancellation matches condition only, so the at-3,3 order is removed.
	testing.expect_value(t, len(st.sides[as1].orders), order_base + 2)

	// run enables autofinish for positive turn counts; replan resets all side
	// units' plans; c-rate stays accepted without conversion tables.
	s1b := init_side_index_by_id(st, 1)
	testing.expect_value(t, st.sides[s1b].autofinish, false)
	m9_quoted_expect(t, &rt2, "(1 1 :command run 2)")
	testing.expect_value(t, st.sides[s1b].autofinish, true)
	ub := action_find_unit_alive(st, 1)
	testing.expect(t, ub >= 0)
	st.units[ub].plan_wait = true
	st.units[ub].plan_type = 4
	m9_quoted_expect(t, &rt2, "(1 1 :command replan)")
	testing.expect_value(t, st.units[ub].plan_type, PLAN_PASSIVE_INDEX)
	testing.expect_value(t, st.units[ub].plan_wait, false)
	m9_quoted_expect(t, &rt2, "(1 1 :command c-rate 1 2)")
	out, cmd, cerr := runtime_execute_line(&rt2, "(1 1 :command ai help)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	p0 := i_find_player_index(st, st.sides[s1b].player_id)
	testing.expect(t, len(st.players[p0].aitypename) == 0)

	// research command: rejects when side-can-research is false, sets topic
	// indices when enabled, and rejects ambiguous/unknown names.
	rt3, err3 := runtime_init_game("lib", "mercurius/tests/fixtures/m7_research.g", 12345)
	defer runtime_destroy(&rt3)
	rs1 := init_side_index_by_id(&rt3.st, 1)
	out, cmd, cerr = runtime_execute_line(&rt3, "(1 1 :command research beta)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	command_destroy(&cmd)
	init_set_global_or_env(&rt3.st, "side-can-research", ival_int(1))
	out, cmd, cerr = runtime_execute_line(&rt3, "(1 1 :command research beta)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	beta_idx: i32 = -1
	for ar, ai in rt3.st.advances.rows {
		if ar.name == "beta" { beta_idx = i32(ai); break }
	}
	testing.expect(t, beta_idx >= 0)
	testing.expect_value(t, rt3.st.sides[rs1].current_advance, beta_idx)
	m9_quoted_expect(t, &rt3, "(1 1 :command research nothing)")
	testing.expect_value(t, rt3.st.sides[rs1].current_advance, i32(-1))
	out, cmd, cerr = runtime_execute_line(&rt3, "(1 1 :command research nope)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	command_destroy(&cmd)
}
