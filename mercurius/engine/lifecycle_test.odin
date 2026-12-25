package engine

import "core:testing"

// M8 turn-lifecycle verification: dynamic side addition, player-spec parsing,
// priority/doctrine/view initialization, game-over command rejection, and
// turn-end unit fates / environment payload checks covered by oracle traces.

l8_expect_spec :: proc(
	t: ^testing.T,
	st: ^Init_State,
	spec: string,
	name, config, display, ai: string,
	adv: i32,
) {
	pidx := i_add_player(st)
	i_parse_player_spec(st, pidx, spec)
	pl := st.players[pidx]
	testing.expect_value(t, pl.name, name)
	testing.expect_value(t, pl.configname, config)
	testing.expect_value(t, pl.displayname, display)
	testing.expect_value(t, pl.aitypename, ai)
	testing.expect_value(t, pl.advantage, adv)
}

@(test)
lifecycle_player_spec_parsing_canonicalization_matches_historical_order :: proc(t: ^testing.T) {
	st := init_state_new(12345)
	defer init_state_destroy(&st)

	l8_expect_spec(t, &st, "*", "", "", "", "", 0)
	l8_expect_spec(t, &st, "foo,ai/cfg@Disp+7", "foo", "cfg", "Disp", "ai", 7)
	l8_expect_spec(t, &st, ",ai", "", "", "", "ai", 0)
	l8_expect_spec(t, &st, "@Only+0", "", "", "Only", "", 1)
	l8_expect_spec(t, &st, "+abc", "", "", "", "", 1)
	l8_expect_spec(t, &st, "*+5", "", "", "*", "", 5)
	l8_expect_spec(t, &st, "foo@disp,ai/cfg", "foo", "", "disp,ai/cfg", "", 0)
	l8_expect_spec(t, &st, "foo+5@disp,ai", "", "", "foo", "", 5)
	l8_expect_spec(t, &st, "foo/bar@Disp,ai", "foo", "bar", "Disp,ai", "", 0)
	l8_expect_spec(t, &st, "foo+32768", "", "", "foo", "", 32767)
	l8_expect_spec(t, &st, "foo+-3", "", "", "foo", "", 1)
	l8_expect_spec(t, &st, "foo+  12", "", "", "foo", "", 12)
	l8_expect_spec(t, &st, "", "", "", "", "", 0)

	// Re-parsing an existing player replaces owned strings without leaking
	// the prior values, including an empty fallback.
	pidx := i_add_player(&st)
	i_parse_player_spec(&st, pidx, "old,one/cfg@Display+2")
	i_parse_player_spec(&st, pidx, "new@New+4")
	pl := &st.players[pidx]
	testing.expect_value(t, pl.name, "new")
	testing.expect_value(t, pl.displayname, "New")
	testing.expect_value(t, pl.aitypename, "one")
	testing.expect_value(t, pl.configname, "cfg")
	testing.expect_value(t, pl.advantage, i32(4))
}

@(test)
lifecycle_dynamic_side_addition_builds_player_side_state :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m8_addside.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	st := &rt.st
	testing.expect_value(t, len(st.sides), 3)
	testing.expect_value(t, i_real_side_count(st), 2)
	testing.expect_value(t, len(st.players), 2)
	testing.expect_value(t, len(st.doctrines), 3)
	testing.expect_value(t, st.sides[0].priority, i32(1))
	testing.expect_value(t, st.sides[1].priority, i32(2))
	testing.expect_value(t, st.sides[2].priority, i32(3))
	testing.expect(t, st.sides[1].self_unit >= 0)
	testing.expect(t, st.sides[2].self_unit >= 0)
	old_view_rows := len(st.view_sim.cover)

	// First side request accepted; empty request maps to ",ai"; third request
	// is rejected by sides-max capacity (2 existing + 2 pending + 1 > 4).
	out, cmd, cerr := runtime_execute_line(&rt, `(0 0 add-player "Alpha,ai/cfg@Display+7")`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	out, cmd, cerr = runtime_execute_line(&rt, `(0 0 add-player "")`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	out, cmd, cerr = runtime_execute_line(&rt, `(0 0 add-player "Gamma")`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	testing.expect_value(t, len(st.pending_side_specs), 2)
	testing.expect_value(t, st.pending_side_specs[0], "Alpha,ai/cfg@Display+7")
	testing.expect_value(t, st.pending_side_specs[1], ",ai")

	// Native text form with a quoted display name containing spaces.
	out, cmd, cerr = runtime_execute_line(&rt, `side 0 add-player "Beta Gamma@Disp Name+3"`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	testing.expect_value(t, len(st.pending_side_specs), 2) // capacity still full

	out, cmd, cerr = runtime_execute_line(&rt, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt)

	testing.expect_value(t, len(st.sides), 5)
	testing.expect_value(t, i_real_side_count(st), 4)
	testing.expect_value(t, len(st.doctrines), 5)
	testing.expect_value(t, len(st.pending_side_specs), 0)
	testing.expect_value(t, len(st.view_sim.cover), old_view_rows + 2)
	testing.expect_value(t, len(st.side_lists), 5)

	s3 := &st.sides[3]
	testing.expect_value(t, s3.id, i32(3))
	testing.expect(t, s3.ingame)
	testing.expect_value(t, s3.player_id, i32(2))
	testing.expect(t, s3.has_player)
	testing.expect_value(t, s3.priority, i32(4))
	testing.expect_value(t, s3.default_doctrine, i32(4))
	testing.expect_value(t, len(s3.udoctrines), len(st.units_def.rows))
	for d in s3.udoctrines { testing.expect_value(t, d, i32(4)) }
	testing.expect_value(t, s3.self_unit, i32(-1))
	testing.expect_value(t, len(s3.gaincounts), len(st.units_def.rows) * 4)
	for v in s3.gaincounts { testing.expect_value(t, v, i32(0)) }
	testing.expect_value(t, len(s3.counts), len(st.units_def.rows))
	for v in s3.counts { testing.expect_value(t, v, i32(1)) }
	testing.expect_value(t, len(s3.tech), len(st.units_def.rows))
	for v in s3.tech { testing.expect_value(t, v, i32(0)) }
	testing.expect_value(t, len(st.side_lists[3]), 0)
	testing.expect_value(t, len(st.view_sim.cover[3]), 0)
	testing.expect_value(t, st.view_sim.side_has_view[3], false)
	testing.expect_value(t, s3.view_initialized, false)

	// First player retains parsed fields/advantage and links to side 3.
	testing.expect_value(t, len(st.players), 4)
	p2 := &st.players[2]
	testing.expect_value(t, p2.id, i32(2))
	testing.expect_value(t, p2.name, "Alpha")
	testing.expect_value(t, p2.configname, "cfg")
	testing.expect_value(t, p2.displayname, "Display")
	testing.expect_value(t, p2.aitypename, "mplayer")
	testing.expect_value(t, p2.advantage, i32(7))
	testing.expect_value(t, p2.side_id, i32(3))

	// Second request "", -> ",ai" creates side 4 / player 3 with side advantage.
	s4 := &st.sides[4]
	testing.expect_value(t, s4.id, i32(4))
	testing.expect_value(t, s4.player_id, i32(3))
	testing.expect_value(t, s4.priority, i32(5))
	testing.expect_value(t, s4.default_doctrine, i32(5))
	testing.expect_value(t, len(s4.udoctrines), len(st.units_def.rows))
	for d in s4.udoctrines { testing.expect_value(t, d, i32(5)) }
	testing.expect_value(t, st.view_sim.side_has_view[4], false)
	p3 := &st.players[3]
	testing.expect_value(t, p3.id, i32(3))
	testing.expect_value(t, p3.name, "")
	testing.expect_value(t, p3.configname, "")
	testing.expect_value(t, p3.displayname, "")
	testing.expect_value(t, p3.aitypename, "mplayer")
	testing.expect_value(t, p3.advantage, i32(1))
	testing.expect_value(t, p3.side_id, i32(4))
	testing.expect(t, !st.need_ai_for_new_side)
	testing.expect(t, ai_side_has_ai(st, 4))

	// Capacity is now exhausted: another request queues nothing.
	out, cmd, cerr = runtime_execute_line(&rt, `(0 0 add-player "Late")`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	testing.expect_value(t, len(st.pending_side_specs), 0)
}

@(test)
lifecycle_add_player_rejected_after_game_over :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m8_endturn.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	out, cmd, cerr := runtime_execute_line(&rt, "(1 1 finall)")
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	_ = runtime_run_turn(&rt)
	testing.expect(t, rt.st.endofgame)

	out, cmd, cerr = runtime_execute_line(&rt, `(0 0 add-player "Late")`)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	testing.expect_value(t, out.reason, Reject_Reason.GameOver)
	command_destroy(&cmd)
	testing.expect_value(t, len(rt.st.pending_side_specs), 0)
}
