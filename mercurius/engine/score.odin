package engine

import "core:fmt"
import "core:strings"

// Historical scorekeeper, side-loss/victory, draw, game-end, and side-class
// handling ported from kernel/score.c and kernel/side.c. M6 introduced the
// minimal last-side-wins path; M9 completes expression/scoping/ranking
// behavior, post-action/post-event triggers, and side-class masks.

sc_side_has_display :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if !s.has_player || s.player_id < 0 { return false }
	for pl in st.players {
		if pl.id == s.player_id {
			return len(pl.displayname) > 0
		}
	}
	return false
}

sc_side_has_ai :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if s.has_player && s.player_id >= 0 {
		for pl in st.players {
			if pl.id == s.player_id && len(pl.aitypename) > 0 { return true }
		}
	}
	return false
}

sc_active_display :: proc(st: ^Init_State, side_slot: int) -> bool {
	return sc_side_has_display(st, side_slot)
}

sc_inactive_indepside :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot != 0 { return false }
	return !sc_side_has_ai(st, side_slot) && !sc_side_has_display(st, side_slot)
}

sc_unit_point_value :: proc(st: ^Init_State, slot: int) -> i32 {
	u := &st.units[slot]
	if u.cp > 0 && !i_hu_completed(st, slot) { return 0 }
	if u.point_value >= 0 { return u.point_value }
	return i32(i_u_prop_int(st, int(u.utype), "point-value"))
}

sc_side_point_value :: proc(st: ^Init_State, side_slot: int) -> i32 {
	if side_slot < 0 || side_slot >= len(st.sides) { return 0 }
	total: i32 = 0
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used || !u.alive { continue }
		if int(u.side) != side_slot { continue }
		if (i_hu_in_play(st, i) && i_hu_completed(st, i)) || u.cp < 0 {
			total += sc_unit_point_value(st, i)
		}
	}
	return total
}

sc_side_has_allies :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	for si := 0; si < len(st.sides); si += 1 {
		if !st.sides[si].ingame || si == side_slot { continue }
		if i_trusted_side(st, si, side_slot) { return true }
	}
	return false
}

sc_side_alliance_point_value :: proc(st: ^Init_State, side_slot: int) -> i32 {
	if side_slot < 0 || side_slot >= len(st.sides) { return 0 }
	total: i32 = 0
	for si := 0; si < len(st.sides); si += 1 {
		if !st.sides[si].ingame { continue }
		if si == side_slot || i_trusted_side(st, si, side_slot) {
			total += sc_side_point_value(st, si)
		}
	}
	return total
}

// Authoritative equivalent of kernel/nlang.c:side_score_desc. Ranking
// scorekeepers display side/alliance point values rather than the generic
// numeric score counters.
sc_side_score_desc :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper) -> string {
	if sk == nil || !sk.keepscore { return strings.clone("") }
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if len(sk.title) > 0 {
		strings.write_string(&b, sk.title)
	} else {
		strings.write_string(&b, "Score")
		if len(st.scorekeepers) > 1 { fmt.sbprintf(&b, " %d", sk.id) }
	}
	strings.write_string(&b, ": ")
	if sk.body.kind == .Sym && sk.body.text == "last-side-wins" {
		fmt.sbprintf(&b, "%d", sc_side_point_value(st, side_slot))
	} else if sk.body.kind == .Sym && sk.body.text == "last-alliance-wins" {
		if sc_side_has_allies(st, side_slot) {
			fmt.sbprintf(&b, "%d (%d alone)", sc_side_alliance_point_value(st, side_slot),
				sc_side_point_value(st, side_slot))
		} else {
			fmt.sbprintf(&b, "%d", sc_side_point_value(st, side_slot))
		}
	} else if sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
		fmt.sbprintf(&b, "%d", st.sides[side_slot].scores[sk.scorenum])
	}
	return strings.clone(strings.to_string(b))
}

sc_side_score_summary :: proc(st: ^Init_State, side_slot: int) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return strings.clone("") }
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	wrote := false
	for &sk in st.scorekeepers {
		if !sk.keepscore { continue }
		desc := sc_side_score_desc(st, side_slot, &sk)
		if len(desc) > 0 {
			if wrote { strings.write_string(&b, "; ") }
			strings.write_string(&b, desc)
			wrote = true
		}
		delete(desc)
	}
	return strings.clone(strings.to_string(b))
}

sc_side_primary_score :: proc(st: ^Init_State, side_slot: int) -> i64 {
	if side_slot < 0 || side_slot >= len(st.sides) { return 0 }
	for &sk in st.scorekeepers {
		if !sk.keepscore { continue }
		if sk.body.kind == .Sym && sk.body.text == "last-side-wins" {
			return i64(sc_side_point_value(st, side_slot))
		}
		if sk.body.kind == .Sym && sk.body.text == "last-alliance-wins" {
			if sc_side_has_allies(st, side_slot) {
				return i64(sc_side_alliance_point_value(st, side_slot))
			}
			return i64(sc_side_point_value(st, side_slot))
		}
		if sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
			return st.sides[side_slot].scores[sk.scorenum]
		}
	}
	return 0
}

sc_record_event :: proc(st: ^Init_State, hevt: i32, observers: i32, data: []i32) {
	ph_record_event_n(st, hevt, observers, data)
}

sc_remove_side_from_game :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	st.sides[side_slot].ingame = false
}

sc_finish_turn :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	s.finished_turn = true
	if init_globals_get_int(st, "use-side-priority") != 0 {
		nextpriority: i32 = 9999
		for s2 in st.sides {
			if !s2.finished_turn && s2.priority < nextpriority {
				nextpriority = s2.priority
			}
		}
		if nextpriority > st.curpriority {
			st.curpriority = nextpriority
		}
	}
}

sc_side_wins :: proc(st: ^Init_State, side_slot: int, why: i32) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	s.status = 1
	sc_remove_side_from_game(st, side_slot)
	sc_record_event(st, 11, -1, []i32{s.id, why}) // side-won
}

sc_side_loses :: proc(st: ^Init_State, side_slot: int, side2_slot: int, why: i32) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	if !s.ingame { return }
	if side_slot == 0 && !sc_side_has_display(st, side_slot) { return }
	target := side2_slot
	if target == side_slot { target = -1 }
	if target >= 0 && target < len(st.sides) && !st.sides[target].ingame {
		target = -1
	}
	if s.controlled_by >= 0 {
		cidx := init_side_index_by_id(st, s.controlled_by)
		if cidx >= 0 && st.sides[cidx].ingame { target = cidx }
	}
	if target >= 0 && target < len(st.sides) {
		// Dispose of all the losing side's units to the winner.
		for i := 0; i < len(st.units); i += 1 {
			u := &st.units[i]
			if !u.used { continue }
			if int(u.side) != side_slot { continue }
			if i_hu_in_play(st, i) {
				ux := u.x; uy := u.y
				ph_change_unit_side(st, i, target, 9, -1) // H_SIDE_LOST
				if st.view_sim.active && i_in_area(st, ux, uy) {
					i_sim_all_see_cell(st, &st.view_sim, ux, uy)
				}
			} else {
				init_unit_set_side(st, i, target)
			}
		}
		if st.people_def || st.control_def {
			sid := i8(s.id)
			s2id := i8(st.sides[target].id)
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_in_area(st, x, y) { continue }
					changed := false
					if st.people_def && i_people_side_at(st, x, y) == sid {
						i_set_people_side_at(st, x, y, s2id)
						changed = true
					}
					if st.control_def && i_control_side_at(st, x, y) == sid {
						i_set_control_side_at(st, x, y, s2id)
						changed = true
					}
					if changed && st.view_sim.active {
						i_sim_all_see_cell(st, &st.view_sim, x, y)
					}
				}
			}
		}
		if !st.view_sim.see_all && st.view_sim.active {
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if i_in_area(st, x, y) { i_sim_set_cover(&st.view_sim, st, side_slot, x, y, 0) }
				}
			}
		}
	} else if len(st.sides) > 0 && st.sides[0].ingame {
		// Advanced units become independent.
		for i := 0; i < len(st.units); i += 1 {
			u := &st.units[i]
			if !u.used || int(u.side) != side_slot { continue }
			if i_u_prop_int(st, int(u.utype), "advanced") == 0 { continue }
			if i_hu_in_play(st, i) {
				ux := u.x; uy := u.y
				ph_change_unit_side(st, i, 0, 9, -1)
				if st.view_sim.active && i_in_area(st, ux, uy) {
					i_sim_all_see_cell(st, &st.view_sim, ux, uy)
				}
			} else {
				init_unit_set_side(st, i, 0)
			}
		}
	}
	s = &st.sides[side_slot]
	s.status = -1
	sc_remove_side_from_game(st, side_slot)
	// Record after removal so an event-triggered scorekeeper won't recurse.
	sc_record_event(st, 9, -1, []i32{s.id, why}) // side-lost
	prev_checking := st.score_only_checking
	st.score_only_checking = true
	sc_check_post_turn_scores(st)
	st.score_only_checking = prev_checking
	if st.score_we_have_a_winner {
		for i := 0; i < len(st.sides); i += 1 {
			if st.sides[i].ingame { sc_finish_turn(st, i) }
		}
	}
}

sc_all_sides_draw :: proc(st: ^Init_State) {
	drew := make([dynamic]i32)
	defer delete(drew)
	for i := 0; i < len(st.sides); i += 1 {
		if st.sides[i].ingame {
			st.sides[i].status = 0
			sc_remove_side_from_game(st, i)
			append(&drew, st.sides[i].id)
		}
	}
	for sid in drew {
		sc_record_event(st, 10, -1, []i32{sid}) // side-withdrew
	}
}

sc_end_history :: proc(st: ^Init_State) {
	if !st.history_started || st.history_ended { return }
	sc_record_event(st, 3, -1, nil) // log-ended
	st.history_ended = true
}

sc_end_the_game :: proc(st: ^Init_State) {
	if st.endofgame { return }
	m9_notify_all_sides(st, "END OF THE GAME!")
	sc_record_event(st, 7, -1, nil) // game-ended
	st.endofgame = true
	sc_end_history(st)
	st.view_sim.show_all = true
}

sc_all_others_willing_to_quit :: proc(st: ^Init_State) -> bool {
	for s in st.sides {
		if !s.willingtodraw { return false }
	}
	return true
}

sc_test_for_game_end :: proc(st: ^Init_State) {
	if sc_all_others_willing_to_quit(st) {
		m9_notify_all_sides(st, "All sides have agreed to declare a draw.")
		sc_all_sides_draw(st)
		sc_end_the_game(st)
		return
	}
	for i := 0; i < len(st.sides); i += 1 {
		if st.sides[i].ingame && sc_side_has_display(st, i) { return }
	}
	m9_notify_all_sides(st, "All sides with displays are out of the game.")
	sc_end_the_game(st)
}

// ---- Side class masks ----

sc_side_in_set :: proc(side_id: i32, mask: i64) -> bool {
	if side_id < 0 || side_id >= 63 { return false }
	return (mask & (i64(1) << u32(side_id))) != 0
}

sc_add_side_to_set :: proc(side_id: i32, mask: i64) -> i64 {
	if side_id < 0 || side_id >= 63 { return mask }
	return mask | (i64(1) << u32(side_id))
}

sc_fn_test_side_in_sideclass :: proc(st: ^Init_State, osclass: I_Val, side_slot: int) -> bool {
	if ival_is_nil(osclass) { return false }
	#partial switch osclass.kind {
	case .Text:
		if side_slot != 0 {
			s := &st.sides[side_slot]
			if len(s.sideclass) == 0 { return false }
			return s.sideclass == osclass.text
		}
		return osclass.text == "independent"
	case .Int, .Fixed:
		n, _ := ival_as_num(osclass)
		return i64(st.sides[side_slot].id) == n
	case .List:
		for it in osclass.list {
			if sc_fn_test_side_in_sideclass(st, it, side_slot) { return true }
		}
		return false
	}
	// Historical permissive fallback for garbled sideclass expressions.
	return true
}

sc_eval_sideclass_boolean :: proc(st: ^Init_State, expr: I_Val, side_slot: int, dflt: bool) -> bool {
	if ival_is_nil(expr) { return dflt }
	if expr.kind == .List && len(expr.list) > 0 && expr.list[0].kind == .Sym {
		op := expr.list[0].text
		if op == "and" {
			a := sc_eval_sideclass_boolean(st, expr.list[1] if len(expr.list) > 1 else ival_nil(), side_slot, dflt)
			b := sc_eval_sideclass_boolean(st, expr.list[2] if len(expr.list) > 2 else ival_nil(), side_slot, dflt)
			return a && b
		}
		if op == "or" {
			a := sc_eval_sideclass_boolean(st, expr.list[1] if len(expr.list) > 1 else ival_nil(), side_slot, dflt)
			b := sc_eval_sideclass_boolean(st, expr.list[2] if len(expr.list) > 2 else ival_nil(), side_slot, dflt)
			return a || b
		}
		if op == "not" {
			return !sc_eval_sideclass_boolean(st, expr.list[1] if len(expr.list) > 1 else ival_nil(), side_slot, dflt)
		}
	}
	return sc_fn_test_side_in_sideclass(st, expr, side_slot)
}

sc_finalize_scorekeepers :: proc(st: ^Init_State) {
	for &sk in st.scorekeepers {
		sk.whomask = -1 // ALLSIDES
		sk.knowntomask = -1
		if !ival_is_nil(sk.who) {
			mask: i64 = 0
			for si := 0; si < len(st.sides); si += 1 {
				if sc_eval_sideclass_boolean(st, sk.who, si, false) {
					mask = sc_add_side_to_set(st.sides[si].id, mask)
				}
			}
			sk.whomask = mask
		}
		if !ival_is_nil(sk.knownto) {
			mask: i64 = 0
			for si := 0; si < len(st.sides); si += 1 {
				if sc_eval_sideclass_boolean(st, sk.knownto, si, false) {
					mask = sc_add_side_to_set(st.sides[si].id, mask)
				}
			}
			sk.knowntomask = mask
		}
	}
}

sc_sk_applicable :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	return st.sides[side_slot].ingame && sc_side_in_set(st.sides[side_slot].id, sk.whomask)
}

// ---- Ranking scorekeepers ----

sc_eval_last_side_wins :: proc(st: ^Init_State, sk: ^I_Scorekeeper) {
	if st.num_sides_originally < 2 { return }
	winner := -1
	numleft := 0
	for si := 0; si < len(st.sides); si += 1 {
		if sc_inactive_indepside(st, si) { continue }
		if !sc_side_in_set(st.sides[si].id, sk.whomask) { continue }
		if st.sides[si].ingame {
			points := sc_side_point_value(st, si)
			if points == 0 {
				if !st.score_only_checking {
					sc_side_loses(st, si, -1, sk.id)
				}
			} else {
				numleft += 1
				winner = si
			}
		}
	}
	if numleft == 1 {
		st.score_we_have_a_winner = true
		if !st.score_only_checking && winner >= 0 {
			sc_side_wins(st, winner, sk.id)
		}
	}
}

sc_eval_last_alliance_wins :: proc(st: ^Init_State, sk: ^I_Scorekeeper) {
	if st.num_sides_originally < 2 { return }
	nsides := len(st.sides)
	sidepoints := make([]i64, nsides)
	defer delete(sidepoints)
	alliancepoints := make([]i64, nsides)
	defer delete(alliancepoints)
	for si := 0; si < nsides; si += 1 {
		if st.sides[si].ingame {
			sidepoints[si] = i64(sc_side_point_value(st, si))
		}
	}
	for si := 0; si < nsides; si += 1 {
		if st.sides[si].ingame {
			for sj := 0; sj < nsides; sj += 1 {
				if si == sj || i_trusted_side(st, si, sj) {
					alliancepoints[si] += sidepoints[sj]
				}
			}
		}
	}
	winner := -1
	numleft := 0
	for si := 0; si < nsides; si += 1 {
		if sc_inactive_indepside(st, si) { continue }
		if !sc_side_in_set(st.sides[si].id, sk.whomask) { continue }
		if st.sides[si].ingame {
			if alliancepoints[si] == 0 {
				if !st.score_only_checking {
					sc_side_loses(st, si, -1, sk.id)
				}
			} else {
				numleft += 1
				winner = si
			}
		}
	}
	if numleft == 0 { return }
	alliancewins := true
	for si := 0; si < nsides; si += 1 {
		if sc_inactive_indepside(st, si) { continue }
		if !sc_side_in_set(st.sides[si].id, sk.whomask) { continue }
		if st.sides[si].ingame && si != 0 && si != winner &&
			!i_trusted_side(st, winner, si) {
			alliancewins = false
			break
		}
	}
	if alliancewins {
		st.score_we_have_a_winner = true
		for si := 0; si < nsides; si += 1 {
			if sc_inactive_indepside(st, si) { continue }
			if !sc_side_in_set(st.sides[si].id, sk.whomask) { continue }
			if st.sides[si].ingame && (si == winner || i_trusted_side(st, winner, si)) {
				if !st.score_only_checking {
					sc_side_wins(st, si, sk.id)
				}
			}
		}
	}
}

sc_run_scorekeeper :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper) {
	res := sc_eval_sk_form(st, side_slot, sk, sk.body)
	ival_destroy(&res)
}

sc_generate_effective_whomask :: proc(st: ^Init_State, sk: ^I_Scorekeeper) -> i64 {
	if ival_is_nil(sk.when_val) || sk.when_val.kind != .List {
		return sk.whomask
	}
	if len(sk.when_val.list) < 2 {
		// cdr(when) is nil.
		return 0
	}
	first := sk.when_val.list[1]
	if first.kind == .List {
		mask: i64 = 0
		for si := 0; si < len(st.sides); si += 1 {
			if !sc_sk_applicable(st, si, sk) { continue }
			ev := sc_eval_sk_test(st, si, sk, first)
			nonnil := !ival_is_nil(ev)
			ival_destroy(&ev)
			if nonnil {
				mask = sc_add_side_to_set(st.sides[si].id, mask)
			}
		}
		return mask
	}
	if first.kind == .Int || first.kind == .Fixed {
		n, _ := ival_as_num(first)
		if n <= init_globals_get_int(st, "turn") { return sk.whomask }
		return 0
	}
	return 0
}

// ---- Scorekeeper triggers ----

sc_check_pre_turn_scores :: proc(st: ^Init_State) {
	for &sk in st.scorekeepers {
		if !(sk.when_val.kind == .Sym && sk.when_val.text == "before-turn") { continue }
		for si := 0; si < len(st.sides); si += 1 {
			if sc_sk_applicable(st, si, &sk) {
				sc_run_scorekeeper(st, si, &sk)
			}
		}
	}
}

sc_check_post_action_scores :: proc(st: ^Init_State) {
	for &sk in st.scorekeepers {
		if !(sk.when_val.kind == .Sym && sk.when_val.text == "after-action") { continue }
		if !ival_is_nil(sk.trigger) && !sk.triggered { continue }
		for si := 0; si < len(st.sides); si += 1 {
			if sc_sk_applicable(st, si, &sk) {
				sc_run_scorekeeper(st, si, &sk)
			}
		}
	}
}

sc_check_post_event_scores :: proc(st: ^Init_State) {
	for &sk in st.scorekeepers {
		if !(sk.when_val.kind == .Sym && sk.when_val.text == "after-event") { continue }
		if !ival_is_nil(sk.trigger) && !sk.triggered { continue }
		for si := 0; si < len(st.sides); si += 1 {
			if sc_sk_applicable(st, si, &sk) {
				sc_run_scorekeeper(st, si, &sk)
			}
		}
	}
}

sc_check_post_turn_scores :: proc(st: ^Init_State) {
	for &sk in st.scorekeepers {
		wv := sk.when_val
		if !ival_is_nil(wv) && wv.kind == .List {
			wv = wv.list[0] if len(wv.list) > 0 else ival_nil()
		}
		if !ival_is_nil(wv) && !(wv.kind == .Sym && wv.text == "after-turn") {
			continue
		}
		ewhomask := sc_generate_effective_whomask(st, &sk)
		if ewhomask == 0 { continue }
		if sk.body.kind == .Sym && sk.body.text == "last-side-wins" {
			sc_eval_last_side_wins(st, &sk)
		} else if sk.body.kind == .Sym && sk.body.text == "last-alliance-wins" {
			sc_eval_last_alliance_wins(st, &sk)
		} else {
			for si := 0; si < len(st.sides); si += 1 {
				if sc_side_in_set(st.sides[si].id, ewhomask) {
					sc_run_scorekeeper(st, si, &sk)
				}
			}
		}
	}
}
