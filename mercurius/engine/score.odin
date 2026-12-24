package engine

// Minimal historical scorekeeper and side-loss/victory support used by
// combat-era traces. Full scorekeeper expression semantics are completed in
// M9; this implements the exact legacy last-side-wins side effects and
// game-end event sequence needed when combat eliminates a side.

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
		sc_all_sides_draw(st)
		sc_end_the_game(st)
		return
	}
	for i := 0; i < len(st.sides); i += 1 {
		if st.sides[i].ingame && sc_side_has_display(st, i) { return }
	}
	sc_end_the_game(st)
}

sc_sk_when_matches :: proc(sk: ^I_Scorekeeper, keyword: string) -> bool {
	if sk.when_val.kind == .Sym { return sk.when_val.text == keyword }
	if sk.when_val.kind == .List && len(sk.when_val.list) > 0 {
		head := sk.when_val.list[0]
		if head.kind == .Sym && head.text == keyword { return true }
	}
	return false
}

sc_sk_applicable :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper) -> bool {
	if !st.sides[side_slot].ingame { return false }
	// M6 scorekeepers use the default ALLSIDES mask; explicit applies-to is
	// evaluated by M9.
	_ = sk
	return true
}

sc_eval_last_side_wins :: proc(st: ^Init_State, sk: ^I_Scorekeeper) {
	if st.num_sides_originally < 2 { return }
	winner := -1
	numleft := 0
	for si := 0; si < len(st.sides); si += 1 {
		if sc_inactive_indepside(st, si) { continue }
		if !sc_sk_applicable(st, si, sk) { continue }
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

sc_eval_sk_form :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, form: I_Val) {
	// Minimal M6 surface: last-side-wins, win, lose, end.
	if form.kind == .Sym {
		switch form.text {
		case "last-side-wins":
			_ = side_slot
			sc_eval_last_side_wins(st, sk)
		case "win":
			if st.sides[side_slot].ingame && !st.score_only_checking {
				sc_side_wins(st, side_slot, sk.id)
			}
		case "lose":
			if st.sides[side_slot].ingame && !st.score_only_checking {
				sc_side_loses(st, side_slot, -1, sk.id)
			}
		case "end":
			if !st.score_only_checking { sc_all_sides_draw(st) }
		}
		return
	}
	if form.kind == .List && len(form.list) > 0 {
		if form.list[0].kind == .Sym {
			switch form.list[0].text {
			case "last-side-wins":
				sc_eval_last_side_wins(st, sk)
			case "win":
				if st.sides[side_slot].ingame && !st.score_only_checking {
					sc_side_wins(st, side_slot, sk.id)
				}
			case "lose":
				if st.sides[side_slot].ingame && !st.score_only_checking {
					sc_side_loses(st, side_slot, -1, sk.id)
				}
			case "end":
				if !st.score_only_checking { sc_all_sides_draw(st) }
			}
		}
	}
}

sc_run_scorekeeper :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper) {
	sc_eval_sk_form(st, side_slot, sk, sk.body)
}

sc_check_post_event_scores :: proc(st: ^Init_State) {
	for ski := 0; ski < len(st.scorekeepers); ski += 1 {
		sk := &st.scorekeepers[ski]
		if !sc_sk_when_matches(sk, "after-event") { continue }
		if sk.trigger.kind != .Nil && !sk.triggered { continue }
		for si := 0; si < len(st.sides); si += 1 {
			if sc_sk_applicable(st, si, sk) {
				sc_run_scorekeeper(st, si, sk)
			}
		}
	}
}

sc_check_post_turn_scores :: proc(st: ^Init_State) {
	// C check_post_turn_scores runs when when is nil or after-turn.
	for ski := 0; ski < len(st.scorekeepers); ski += 1 {
		sk := &st.scorekeepers[ski]
		if sk.when_val.kind != .Nil && !sc_sk_when_matches(sk, "after-turn") { continue }
		if sk.body.kind == .Sym && sk.body.text == "last-side-wins" {
			sc_eval_last_side_wins(st, sk)
			continue
		}
		for si := 0; si < len(st.sides); si += 1 {
			if sc_sk_applicable(st, si, sk) {
				sc_run_scorekeeper(st, si, sk)
			}
		}
	}
}
