package engine

// M7 turn-end phases (kernel/run2.c). Full environment/world simulation is
// completed in M8; phases required by economy/supply/consumption parity are
// ported here in historical order.

turn_flush_dead_units :: proc(st: ^Init_State) {
	w := 0
	for i := 0; i < len(st.unit_order); i += 1 {
		slot := int(st.unit_order[i])
		if slot >= 0 && slot < len(st.units) {
			u := &st.units[slot]
			if u.used && u.alive {
				st.unit_order[w] = st.unit_order[i]
				w += 1
			} else {
				u.used = false
				u.id = -1
			}
		}
	}
	resize(&st.unit_order, w)
	i_flush_dead_units(st)
}

turn_run_environment_effects :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		eff := i_u_prop_lisp(st, u, "temperature-attrition")
		if eff.kind != .Nil { any = true }
		ival_destroy(&eff)
	}
	if !any { return }
	if !st.temps_def { return }
	uorder := make([dynamic]i32, len(st.unit_order))
	copy(uorder[:], st.unit_order[:])
	defer delete(uorder)
	for s32 in uorder {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_is_active(st, slot) { continue }
		u := &st.units[slot]
		ut := int(u.utype)
		eff := i_u_prop_lisp(st, ut, "temperature-attrition")
		if eff.kind != .Nil && eff.kind == .List {
			protected := false
			tr := int(u.transport_id)
			if tr >= 0 && tr < len(st.units) {
				protected = itable_get(st, "temperature-protection",
					int(st.units[tr].utype), ut) != 0
			}
			if !protected {
				dmg: i32 = 0
				err := i_interpolate_in_list(i_temp_at(st, u.x, u.y), eff.list[:], &dmg)
				if err != 0 { dmg = 0 }
				n := i_prob_fraction(st, dmg)
				if n >= u.hp && u.alive {
					ph_rescue_occupants(st, slot)
					ph_kill_unit(st, slot, 29)
				} else if n > 0 && u.alive {
					u.hp -= n
					u.hp2 -= n
				}
			}
		}
		ival_destroy(&eff)
	}
}

turn_run_people_side_changes :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	any_change := false
	for u := 0; u < nu && !any_change; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "people-surrender-chance", u, t) > 0 {
				any_change = true
				break
			}
		}
	}
	if !any_change { return }
	if !st.people_def { return }
	surrenders := make([]bool, nu)
	defer delete(surrenders)
	for u := 0; u < nu; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "people-surrender-chance", u, t) > 0 {
				surrenders[u] = true
				break
			}
		}
	}
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			if i_stack_at(st, x, y) < 0 { continue }
			cur := i_stack_at(st, x, y)
			for cur >= 0 {
				next := int(st.units[cur].nexthere)
				u := &st.units[cur]
				ut := int(u.utype)
				if surrenders[ut] {
					chance := mv_people_surrender_chance(st, ut, x, y)
					if init_rng_probability(st, chance) {
						mv_change_people_side_around(st, x, y, ut, int(u.side))
					}
				}
				cur = next
			}
		}
	}
}

turn_run_people_limits :: proc(st: ^Init_State) {
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	any_max := false
	for t := 0; t < nt; t += 1 {
		if i_t_prop_int(st, t, "people-max") >= 0 { any_max = true; break }
	}
	if !any_max { return }
	any_cell := false
	for m := 0; m < nm; m += 1 { if i_material_cell_defined(st, m) { any_cell = true; break } }
	if !any_cell { return }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			t := int(i_terrain_at(st, x, y))
			pmax := i32(i_t_prop_int(st, t, "people-max"))
			if pmax >= 0 {
				num: i64 = 0
				for m := 0; m < nm; m += 1 {
					if i_material_cell_defined(st, m) {
						num += i_material_at(st, x, y, m) * i_m_prop_int(st, m, "people")
					}
				}
				if num > i64(pmax) {
					ratio := (i64(pmax) * 100) / num
					for m := 0; m < nm; m += 1 {
						if i_m_prop_int(st, m, "people") > 0 && i_material_cell_defined(st, m) {
							amt := i_material_at(st, x, y, m)
							if amt > 0 {
								newamt := (amt * ratio) / 100
								i_set_material_at(st, x, y, m, newamt)
							}
						}
					}
				}
			}
		}
	}
}

turn_run_disappearances :: proc(st: ^Init_State) {
	any := false
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.disappear >= 0 { any = true; break }
	}
	if !any { return }
	curturn := i32(init_globals_get_int(st, "turn"))
	uorder := make([dynamic]i32, len(st.unit_order))
	copy(uorder[:], st.unit_order[:])
	defer delete(uorder)
	for s32 in uorder {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used || !u.alive { continue }
		if i_hu_in_play(st, slot) && u.disappear >= 0 && u.disappear <= curturn {
			ph_kill_unit(st, slot, PH_H_UNIT_LEFT_WORLD)
		}
	}
}

i_run_turn_end :: proc(st: ^Init_State) {
	// finish_movement only updates display counters in historical code.
	econ_run_all_consumption(st)
	turn_run_environment_effects(st)
	turn_run_people_side_changes(st)
	turn_run_people_limits(st)
	turn_flush_dead_units(st)
	// flush_stale_views and check_post_turn_scores.
	sc_check_post_turn_scores(st)
	turn_run_disappearances(st)
	last_turn := init_globals_get_int(st, "last-turn")
	curturn := init_globals_get_int(st, "turn")
	if i64(curturn) >= last_turn {
		extra := i32(init_globals_get_int(st, "extra-turn-chance"))
		if !init_rng_probability(st, extra) {
			sc_end_the_game(st)
		}
	}
}
