package engine

// M7 economy/production/construction/research/supply task handlers ported
// from kernel/task.c, kernel/actions.c, kernel/unit.c, and kernel/aiunit2.cc.
// These mirror historical task outcomes, agenda rewrites, predicates, and RNG
// draw ordering rather than simplifying task behavior.

Econ_Search_Pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool

econ_find_unit_alive :: proc(st: ^Init_State, id: i32) -> int {
	if id <= 0 { return -1 }
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.alive && u.id == id { return i }
	}
	return -1
}

econ_search_around :: proc(st: ^Init_State, x0, y0, range, incr: i32,
	pred: Econ_Search_Pred, data: rawptr) -> (i32, i32, bool) {
	area := &st.area
	maxdist := max(min(range, area.width), min(range, area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= maxdist {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := i_dopp(dir + clockwise)
				x := x1 + i * DIRX[dir2] * incr
				y := y1 + i * DIRY[dir2] * incr
				if i_inside_area(st, x, y) {
					xw := i_wrapx(st, x)
					if pred(st, xw, y, data) {
						return xw, y, true
					}
				}
			}
		}
		dist += incr
	}
	return 0, 0, false
}

// ---- Task agenda helpers ----

econ_push_move_to_task :: proc(st: ^Init_State, slot: int, x_in, y_in, dist: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	x := x_in
	y := y_in
	if !i_in_area(st, x, y) {
		x = st.area.width / 2
		y = st.area.height / 2
	}
	t := Task_State{kind = i32(Task_Index.Move_To)}
	t.args[0] = x
	t.args[1] = y
	t.args[2] = 0
	t.args[3] = dist
	t.args[4] = MV_EITHERWAY
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_build_task :: proc(st: ^Init_State, slot: int, id, cp: i32) {
	t := Task_State{kind = i32(Task_Index.Build)}
	t.args[0] = id
	t.args[1] = cp
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_set_build_task :: proc(st: ^Init_State, slot: int, id, cp: i32) {
	t := Task_State{kind = i32(Task_Index.Build)}
	t.args[0] = id
	t.args[1] = cp
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

econ_push_construct_task :: proc(st: ^Init_State, slot: int, u: int, run, transid, x, y: i32) {
	t := Task_State{kind = i32(Task_Index.Construct)}
	t.args[0] = i32(u)
	t.args[1] = run
	t.args[2] = transid
	t.args[3] = x
	t.args[4] = y
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_develop_task :: proc(st: ^Init_State, slot: int, u2, techgoal: i32) {
	t := Task_State{kind = i32(Task_Index.Develop)}
	t.args[0] = u2
	t.args[1] = techgoal
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_produce_task :: proc(st: ^Init_State, slot: int, m, n: i32) {
	t := Task_State{kind = i32(Task_Index.Produce)}
	t.args[0] = m
	t.args[1] = n
	t.args[2] = 0
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_occupy_task :: proc(st: ^Init_State, slot: int, transport_slot: int) {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return }
	t := Task_State{kind = i32(Task_Index.Occupy)}
	t.args[0] = st.units[transport_slot].id
	t.args[1] = MV_EITHERWAY
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_repair_task :: proc(st: ^Init_State, slot: int, id, hp: i32) {
	t := Task_State{kind = i32(Task_Index.Repair)}
	t.args[0] = id
	t.args[1] = hp
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

econ_push_resupply_task :: proc(st: ^Init_State, slot: int, m: i32) {
	t := Task_State{kind = i32(Task_Index.Resupply)}
	t.args[0] = m
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

// ---- Action preparation helpers matching kernel/actions.c ----

econ_prep_produce_action :: proc(st: ^Init_State, actor_slot, producer_slot: int, m, amount: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || producer_slot < 0 || producer_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Produce)}
	a.args[0] = m
	a.args[1] = amount
	a.actee = st.units[producer_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_extract_action :: proc(st: ^Init_State, actor_slot, extractor_slot: int, x, y, m, amount: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || extractor_slot < 0 || extractor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Extract)}
	a.args[0] = x
	a.args[1] = y
	a.args[2] = m
	a.args[3] = amount
	a.actee = st.units[extractor_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_transfer_action :: proc(st: ^Init_State, actor_slot, from_slot, to_slot: int, m, amount: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || from_slot < 0 || from_slot >= len(st.units) ||
		to_slot < 0 || to_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Transfer)}
	a.args[0] = m
	a.args[1] = amount
	a.args[2] = st.units[to_slot].id
	a.actee = st.units[from_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_develop_action :: proc(st: ^Init_State, actor_slot, developer_slot, new_u: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || developer_slot < 0 || developer_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Develop)}
	a.args[0] = i32(new_u)
	a.actee = st.units[developer_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_toolup_action :: proc(st: ^Init_State, actor_slot, constructor_slot, u3: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || constructor_slot < 0 || constructor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Tool_Up)}
	a.args[0] = i32(u3)
	a.actee = st.units[constructor_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_create_in_action :: proc(st: ^Init_State, actor_slot, creator_slot, new_u, dest_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || creator_slot < 0 || creator_slot >= len(st.units) ||
		dest_slot < 0 || dest_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Create_In)}
	a.args[0] = i32(new_u)
	a.args[1] = st.units[dest_slot].id
	a.actee = st.units[creator_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_create_at_action :: proc(st: ^Init_State, actor_slot, creator_slot, new_u: int, x, y, z: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || creator_slot < 0 || creator_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Create_At)}
	a.args[0] = i32(new_u)
	a.args[1] = x
	a.args[2] = y
	a.args[3] = z
	a.actee = st.units[creator_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_build_action :: proc(st: ^Init_State, actor_slot, builder_slot, newunit_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || builder_slot < 0 || builder_slot >= len(st.units) ||
		newunit_slot < 0 || newunit_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Build)}
	a.args[0] = st.units[newunit_slot].id
	a.actee = st.units[builder_slot].id
	return ph_action_prep(st, actor_slot, a)
}

econ_prep_repair_action :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || repairer_slot < 0 || repairer_slot >= len(st.units) ||
		repairee_slot < 0 || repairee_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Repair)}
	a.args[0] = st.units[repairee_slot].id
	a.actee = st.units[repairer_slot].id
	return ph_action_prep(st, repairer_slot, a)
}

econ_prep_disband_action :: proc(st: ^Init_State, actor_slot, disbanded_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || disbanded_slot < 0 || disbanded_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Disband)}
	a.actee = st.units[disbanded_slot].id
	return ph_action_prep(st, actor_slot, a)
}

// ---- Ability / range helpers used by tasks ----

econ_u_can_carry :: proc(st: ^Init_State, u1, u2: int) -> bool {
	return i_uu_capacity_x(st, u1, u2) > 0 || i_uu_size(st, u2, u1) <= i_u_capacity(st, u1)
}

econ_u_is_transport :: proc(st: ^Init_State, u: int) -> bool {
	if i_type_max_speed(st, u) <= 0 { return false }
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if econ_u_can_carry(st, u, u2) { return true }
	}
	return false
}

econ_u_could_be_on :: proc(st: ^Init_State, u, t: int) -> bool {
	if i_t_capacity(st, t) < i_c_u_size(st, u, t) && i_ct_capacity_x(st, u, t) <= 0 { return false }
	return true
}

econ_u_is_carrier :: proc(st: ^Init_State, u: int) -> bool {
	if !econ_u_is_transport(st, u) { return false }
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if !econ_u_can_carry(st, u, u2) { continue }
		for t := 0; t < nt; t += 1 {
			if econ_u_could_be_on(st, u, t) && !econ_u_could_be_on(st, u2, t) {
				return false
			}
		}
	}
	return true
}

econ_type_can_occupy_terrain :: proc(st: ^Init_State, u, t: int) -> bool {
	if i_t_capacity(st, t) >= i_c_u_size(st, u, t) { return true }
	if i_ct_capacity_x(st, u, t) > 0 { return true }
	return false
}

econ_type_can_have_enough_mp_speed :: proc(st: ^Init_State, u: int, mp_in, speed: i32) -> bool {
	mp := mp_in - i32(i_u_prop_int(st, u, "free-mp"))
	if mp < 0 { mp = 0 }
	if speed != 0 {
		acpcost := (mp * 100) / speed
		acpcost = max(acpcost, i32(i_u_prop_int(st, u, "acp-to-move")))
		acpcost = max(acpcost, 1)
		if action_type_can_have_enough_acp(st, u, acpcost) { return true }
	}
	return false
}

econ_type_can_have_enough_mp :: proc(st: ^Init_State, u: int, mp_in: i32) -> bool {
	return econ_type_can_have_enough_mp_speed(st, u, mp_in, i_type_max_speed(st, u))
}

econ_type_can_move_in_terrain_speed :: proc(st: ^Init_State, u, t: int, speed: i32) -> bool {
	mpcost := itable_get(st, "mp-to-enter-terrain", u, t) + itable_get(st, "mp-to-leave-terrain", u, t)
	return econ_type_can_have_enough_mp_speed(st, u, mpcost, speed)
}

econ_type_can_move_in_terrain :: proc(st: ^Init_State, u, t: int) -> bool {
	return econ_type_can_move_in_terrain_speed(st, u, t, i_type_max_speed(st, u))
}

econ_terrain_always_impassable :: proc(st: ^Init_State, u, t: int) -> bool {
	if i_ut_vanishes_on(st, u, t) != 0 { return true }
	if i_ut_wrecks_on(st, u, t) != 0 { return true }
	mpcost := itable_get(st, "mp-to-enter-terrain", u, t)
	return !econ_type_can_have_enough_mp(st, u, mpcost)
}

Econ_Mobile_Flags :: struct { ground, naval, air: bool }

econ_mobile_flags_for_type :: proc(st: ^Init_State, u: int) -> (mf: Econ_Mobile_Flags) {
	if !i_u_mobile(st, u) { return mf }
	mf.air = true
	nt := len(st.terrain.rows)
	for t := 0; t < nt; t += 1 {
		if i_t_is_connection(st, t) || i_t_is_border(st, t) || i_t_is_coating(st, t) { continue }
		if econ_type_can_move_in_terrain(st, u, t) &&
			econ_type_can_occupy_terrain(st, u, t) &&
			i_type_survives_in_terrain(st, u, t) {
			if i_t_liquid(st, t) != 0 { mf.naval = true } else { mf.ground = true }
		} else {
			mf.air = false
		}
	}
	return mf
}

econ_direct_access_to :: proc(st: ^Init_State, unit_slot: int, x, y: i32) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := int(st.units[unit_slot].utype)
	ux := st.units[unit_slot].x
	uy := st.units[unit_slot].y
	mf := econ_mobile_flags_for_type(st, u)
	if mf.air { return true }
	lc := i_landsea_regions_cached(st)
	ci := i_cell_index(st, ux, uy)
	if ci < 0 || ci >= len(lc.cells) { return false }
	start_reg := lc.cells[ci]
	if mf.ground {
		if i_t_liquid(st, int(i_terrain_at(st, ux, uy))) == 0 &&
			i_t_liquid(st, int(i_terrain_at(st, x, y))) == 0 {
			cj := i_cell_index(st, x, y)
			if cj >= 0 && cj < len(lc.cells) && start_reg == lc.cells[cj] { return true }
		}
	}
	if mf.naval {
		if i_t_liquid(st, int(i_terrain_at(st, ux, uy))) != 0 {
			cj := i_cell_index(st, x, y)
			if cj >= 0 && cj < len(lc.cells) && start_reg == lc.cells[cj] { return true }
			// Cells within range 1 of destination.
			for y2 := y - 1; y2 <= y + 1; y2 += 1 {
				for x2 := x - 1; x2 <= x + 1; x2 += 1 {
					if i_in_area(st, x2, y2) && econ_cell_is_within_range(x2, y2, 1, x, y) {
						cj := i_cell_index(st, x2, y2)
						if cj >= 0 && cj < len(lc.cells) && start_reg == lc.cells[cj] { return true }
					}
				}
			}
		} else {
			for y1 := uy - 1; y1 <= uy + 1; y1 += 1 {
				for x1 := ux - 1; x1 <= ux + 1; x1 += 1 {
					if !i_in_area(st, x1, y1) || !econ_cell_is_within_range(x1, y1, 1, ux, uy) { continue }
					if i_t_liquid(st, int(i_terrain_at(st, x1, y1))) == 0 { continue }
					cr := i_cell_index(st, x1, y1)
					if cr < 0 || cr >= len(lc.cells) { continue }
					reg := lc.cells[cr]
					cj := i_cell_index(st, x, y)
					if cj >= 0 && cj < len(lc.cells) && reg == lc.cells[cj] { return true }
					for y2 := y - 1; y2 <= y + 1; y2 += 1 {
						for x2 := x - 1; x2 <= x + 1; x2 += 1 {
							if i_in_area(st, x2, y2) && econ_cell_is_within_range(x2, y2, 1, x, y) {
								cj2 := i_cell_index(st, x2, y2)
								if cj2 >= 0 && cj2 < len(lc.cells) && reg == lc.cells[cj2] { return true }
							}
						}
					}
				}
			}
		}
	}
	return false
}

econ_acp_max_wo_effects :: proc(st: ^Init_State, u: int) -> i32 {
	if i_u_prop_int(st, u, "acp-independent") != 0 { return 0 }
	acp: i32 = 0
	amax := i32(i_u_prop_int(st, u, "acp-max"))
	tmax := i32(i_u_prop_int(st, u, "acp-per-turn-max"))
	if amax != -1 {
		acp = amax
	} else if tmax != -1 {
		acp = tmax
	} else {
		acp = i32(i_u_prop_int(st, u, "acp-per-turn"))
	}
	acp = max(acp, i32(i_u_prop_int(st, u, "acp-per-turn-min")))
	acp = max(acp, i32(i_u_prop_int(st, u, "acp-min")))
	return acp
}

econ_acp_per_turn_max_wo_effects :: proc(st: ^Init_State, u: int) -> i32 {
	if i_u_prop_int(st, u, "acp-independent") != 0 { return 0 }
	acp := i32(i_u_prop_int(st, u, "acp-per-turn"))
	tmax := i32(i_u_prop_int(st, u, "acp-per-turn-max"))
	if tmax != -1 && acp > tmax { acp = tmax }
	acp = max(acp, i32(i_u_prop_int(st, u, "acp-per-turn-min")))
	amax := i32(i_u_prop_int(st, u, "acp-max"))
	if amax != -1 && acp > amax { acp = amax }
	acp = max(acp, i32(i_u_prop_int(st, u, "acp-min")))
	return acp
}

econ_type_max_night_acp_from_any_terrains :: proc(st: ^Init_State, u: int) -> i32 {
	// Historical kernel/actions.c leaves maxacp unreset across u3 types, so
	// each type inherits the running maximum of all lower-numbered types.
	nt := len(st.terrain.rows)
	nu := len(st.units_def.rows)
	best: i32 = 0
	for u3 := 0; u3 < nu && u3 <= u; u3 += 1 {
		for t := 0; t < nt; t += 1 {
			if !i_t_is_cell(st, t) { continue }
			v := itable_get(st, "night-adds-acp", u3, t)
			if v > best { best = v }
		}
	}
	return best
}

econ_type_max_acp_from_any_occs :: proc(st: ^Init_State, u: int) -> i32 {
	// Same historical running-maximum cache quirk as above.
	nu := len(st.units_def.rows)
	best: i32 = 0
	for u3 := 0; u3 < nu && u3 <= u; u3 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			v := itable_get(st, "occupant-adds-acp", u3, u2)
			if v != 0 && i_type_can_occupy_empty_type(st, u2, u3) {
				if v > best { best = v }
			}
		}
	}
	return best
}

econ_type_max_acp :: proc(st: ^Init_State, u: int) -> i32 {
	amax := i32(i_u_prop_int(st, u, "acp-max"))
	if amax >= 0 { return amax }
	return i32(i_u_prop_int(st, u, "acp-per-turn")) +
		econ_type_max_night_acp_from_any_terrains(st, u) +
		econ_type_max_acp_from_any_occs(st, u)
}

econ_real_operating_range_best :: proc(st: ^Init_State, unit_slot: int) -> i32 {
	unit := &st.units[unit_slot]
	if int(unit.transport_id) >= 0 && int(unit.transport_id) < len(st.units) {
		tr := &st.units[unit.transport_id]
		if i_u_mobile(st, int(tr.utype)) && !econ_u_is_carrier(st, int(tr.utype)) {
			return econ_real_operating_range_best(st, int(unit.transport_id))
		}
	}
	u := int(unit.utype)
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	maxdim := st.area.maxdim
	bestrange: i32 = 0
	for t := 0; t < nt; t += 1 {
		if econ_terrain_always_impassable(st, u, t) { continue }
		tbestrange := maxdim
		for m := 0; m < nm; m += 1 {
			consump: i32 = 0
			moves := (econ_type_max_acp(st, u) * i_type_max_speed(st, u)) / 100
			cpm := itable_get(st, "consumption-per-move", u, m)
			if cpm > 0 { consump = moves * cpm }
			if moves <= 0 { moves = 1 }
			bc := itable_get(st, "base-consumption", u, m)
			if bc > 0 && bc > consump { consump = bc }
			bp := itable_get(st, "base-production", u, m)
			prod := (bp * itable_get(st, "productivity", u, t)) / 100
			prod += (bp * itable_get(st, "productivity-adjacent", u, t)) / 100
			if prod > 0 {
				consump = max(0, consump - prod)
			}
			if consump > 0 {
				supp := i32(unit.supply[m]) if m < len(unit.supply) else 0
				range := (supp * moves) / consump
				if range < tbestrange { tbestrange = range }
			}
		}
		if tbestrange > bestrange { bestrange = tbestrange }
	}
	return bestrange
}

econ_hp_per_turn_est :: proc(st: ^Init_State, unit_slot: int, u2: int) -> i32 {
	unit := &st.units[unit_slot]
	u := int(unit.utype)
	side_slot := int(unit.side)
	if !econ_could_repair_type(st, u, u2) && itable_get(st, "auto-repair", u, u2) <= 0 {
		return 0
	}
	nm := len(st.materials.rows)
	repairs: i32 = 0x7fffffff
	for m := 0; m < nm; m += 1 {
		coperr := itable_get(st, "consumption-per-repaired", u2, m) +
			itable_get(st, "consumption-per-repair", u, m)
		if coperr == 0 { continue }
		if ph_could_take_from_treasury(st, u, side_slot, m) {
			treas: i32 = 0
			if side_slot >= 0 && side_slot < len(st.sides) && m < len(st.sides[side_slot].treasury) {
				treas = i32(st.sides[side_slot].treasury[m])
			}
			if treas / coperr < repairs { repairs = treas / coperr }
		} else {
			supp := i32(unit.supply[m]) if m < len(unit.supply) else 0
			if supp / coperr < repairs { repairs = supp / coperr }
		}
	}
	if i_u_prop_int(st, u, "acp-independent") == 0 &&
		econ_could_repair_type(st, u, u2) &&
		itable_get(st, "acp-to-repair", u, u2) > 0 {
		acpp := econ_acp_per_turn_max_wo_effects(st, u)
		acpr := itable_get(st, "acp-to-repair", u, u2)
		if acpp / acpr < repairs { repairs = acpp / acpr }
	}
	hpr := itable_get(st, "hp-per-repair", u, u2)
	hp := i64(repairs) * i64(hpr / 100)
	if hpr % 100 != 0 {
		hp += (i64(repairs) * i64(hpr % 100)) / 100
	}
	return i32(hp)
}

econ_any_auto_repair :: proc(st: ^Init_State) -> bool {
	nu := len(st.units_def.rows)
	for u := 0; u < nu; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "auto-repair", u, u2) > 0 { return true }
		}
	}
	return false
}

// ---- AI construction feasibility checks (kernel/aiunit.cc/aiunit2.cc) ----

econ_direct_occupants_list :: proc(st: ^Init_State, transport_slot: int) -> [dynamic]int {
	out := make([dynamic]int)
	if transport_slot < 0 || transport_slot >= len(st.units) { return out }
	occ := int(st.units[transport_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		append(&out, occ)
		occ = int(st.units[occ].nexthere)
	}
	return out
}

econ_can_be_on_ai :: proc(st: ^Init_State, u: int, side_slot: int, x, y: i32,
	without: []i32) -> i32 {
	if !i_inside_area(st, x, y) { return RESULT_MOVE_CANNOT_LEAVE_WORLD }
	tv := i_terrain_view_val(st, side_slot, x, y)
	if tv == 0 { return RESULT_OK }
	t := int(tv - 1)
	if !econ_u_could_be_on(st, u, t) { return RESULT_CANNOT_DO }
	nu := len(st.units_def.rows)
	capx := make([]i32, nu); defer delete(capx)
	for u2 := 0; u2 < nu; u2 += 1 { capx[u2] = i_ct_capacity_x(st, u2, t) }
	sztot: i32 = 0
	wo := make([]i32, nu); defer delete(wo)
	if len(without) >= nu {
		for u2 := 0; u2 < nu; u2 += 1 { wo[u2] = without[u2] }
	}
	for u2 := 0; u2 < nu; u2 += 1 {
		cap := i_ct_capacity_x(st, u2, t)
		if cap > 0 {
			add := wo[u2] if wo[u2] < cap else cap
			capx[u2] += add
			wo[u2] = max(0, wo[u2] - cap)
		}
		sub := wo[u2] * i_c_u_size(st, u2, t)
		tcap := i_t_capacity(st, t)
		if sub > tcap { sub = tcap }
		sztot -= sub
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 && cur < len(st.units) {
		u2 := int(st.units[cur].utype)
		if capx[u2] > 0 {
			capx[u2] -= 1
		} else {
			sztot += i_c_u_size(st, u2, t)
			if sztot >= i_t_capacity(st, t) { return RESULT_MOVE_DEST_FULL }
		}
		cur = int(st.units[cur].nexthere)
	}
	sztot += i_c_u_size(st, u, t)
	if capx[u] == 0 && sztot > i_t_capacity(st, t) { return RESULT_MOVE_DEST_FULL }
	return RESULT_OK
}

econ_can_be_on_known_ai :: proc(st: ^Init_State, u: int, side_slot: int, x, y: i32,
	without: []i32) -> i32 {
	rslt := econ_can_be_on_ai(st, u, side_slot, x, y, without)
	if rslt != RESULT_OK { return rslt }
	if i_terrain_view_val(st, side_slot, x, y) == 0 { return RESULT_ERROR }
	return RESULT_OK
}

econ_productivity_on_known :: proc(st: ^Init_State, u: int, side_slot: int, x, y: i32,
	out: []i32) {
	for i := 0; i < len(out); i += 1 { out[i] = 0 }
	// Historical aiunit.cc productivity_on_known compares terrain_view to
	// itself and returns zeroed productivity; preserve that behavior.
	_ = st; _ = u; _ = side_slot; _ = x; _ = y
}

econ_can_survive_on_known_ai :: proc(st: ^Init_State, u: int, side_slot: int,
	x, y: i32, without: []i32) -> i32 {
	rslt := econ_can_be_on_known_ai(st, u, side_slot, x, y, without)
	if rslt != RESULT_OK { return rslt }
	tv := i_terrain_view_val(st, side_slot, x, y)
	t := int(tv - 1)
	if itable_get(st, "accident-vanish-chance", u, t) != 0 ||
		i_ut_vanishes_on(st, u, t) != 0 || i_ut_wrecks_on(st, u, t) != 0 {
		return RESULT_CANNOT_DO
	}
	nm := len(st.materials.rows)
	prods := make([]i32, nm); defer delete(prods)
	econ_productivity_on_known(st, u, side_slot, x, y, prods)
	for m := 0; m < nm; m += 1 {
		if itable_get(st, "hp-per-starve", u, m) <= 0 { continue }
		amtprod := (itable_get(st, "base-production", u, m) * prods[m]) / 100
		if itable_get(st, "base-consumption", u, m) > amtprod {
			if !i_u_mobile(st, u) { return RESULT_NO_MATERIAL }
		}
	}
	return RESULT_OK
}

econ_can_be_in_ai :: proc(st: ^Init_State, u2: int, side_slot: int, transport_slot: int) -> i32 {
	tr := &st.units[transport_slot]
	u := int(tr.utype)
	if !i_trusted_side(st, side_slot, int(tr.side)) { return RESULT_CANNOT_DO }
	if !i_hu_completed(st, transport_slot) {
		if itable_get(st, "can-occupy-incomplete", u2, u) == 0 {
			return RESULT_MOVE_DEST_FULL
		}
	}
	nu := len(st.units_def.rows)
	capx := make([]i32, nu); defer delete(capx)
	for u3 := 0; u3 < nu; u3 += 1 { capx[u3] = i_uu_capacity_x(st, u, u3) }
	occs := econ_direct_occupants_list(st, transport_slot)
	defer delete(occs)
	sztot: i32 = 0
	numoccs: i32 = 0
	numsame: i32 = 0
	ucap := i_u_capacity(st, u)
	for occ in occs {
		u3 := int(st.units[occ].utype)
		numoccs += 1
		if capx[u3] > 0 {
			capx[u3] -= 1
		} else {
			sztot += i_uu_size(st, u3, u)
			if sztot >= ucap { return RESULT_MOVE_DEST_FULL }
			if u3 == u2 { numsame += 1 }
		}
	}
	otmax := i_u_prop_int(st, u, "occupant-total-max")
	if otmax >= 0 && numoccs >= i32(otmax) { return RESULT_MOVE_DEST_FULL }
	omax := i_uu_occ_max(st, u, u2)
	if omax >= 0 && numsame >= omax { return RESULT_MOVE_DEST_FULL }
	sztot += i_uu_size(st, u2, u)
	if capx[u2] == 0 && sztot > ucap { return RESULT_MOVE_DEST_FULL }
	return RESULT_OK
}

econ_can_create_in_ai :: proc(st: ^Init_State, actor_slot, creator_slot, u3, transport_slot: int) -> i32 {
	if transport_slot < 0 || transport_slot >= len(st.units) || !i_hu_in_play(st, transport_slot) {
		return RESULT_ERROR
	}
	x := st.units[transport_slot].x
	y := st.units[transport_slot].y
	rslt := econ_can_create_common(st, actor_slot, creator_slot, u3, x, y, false, -1, nil)
	if !action_check_valid(rslt) { return rslt }
	u2 := int(st.units[creator_slot].utype)
	side_slot := int(st.units[actor_slot].side)
	// Visibility of transport (see-all or unit view).
	see_all := init_globals_get_int(st, "see-all") != 0 ||
		st.view_sim.see_all || st.view_sim.terrain_seen
	if !see_all {
		if i_uv_find(st, side_slot, transport_slot) < 0 { return RESULT_CANNOT_DO }
	}
	// Special unconditional merge case.
	if i_u_prop_int(st, int(st.units[transport_slot].utype), "advanced") != 0 &&
		int(st.units[creator_slot].transport_id) == transport_slot &&
		int(st.units[transport_slot].utype) == u3 {
		return RESULT_OK
	}
	// Check permissions up the transport chain.
	parent := int(st.units[transport_slot].transport_id)
	for parent >= 0 && parent < len(st.units) {
		if int(st.units[parent].transport_id) < 0 { break }
		if !i_trusted_side(st, side_slot, int(st.units[parent].side)) {
			return RESULT_CANNOT_DO
		}
		parent = int(st.units[parent].transport_id)
	}
	_ = u2
	return econ_can_be_in_ai(st, u3, side_slot, transport_slot)
}

econ_can_create_at_ai :: proc(st: ^Init_State, actor_slot, creator_slot, u3: int, x, y: i32) -> i32 {
	rslt := econ_can_create_common(st, actor_slot, creator_slot, u3, x, y, false, -1, nil)
	if !action_check_valid(rslt) { return rslt }
	u2 := int(st.units[creator_slot].utype)
	side_slot := int(st.units[actor_slot].side)
	if i_terrain_view_val(st, side_slot, x, y) == 0 { return RESULT_CANNOT_DO }
	rslt = econ_can_survive_on_known_ai(st, u3, side_slot, x, y, nil)
	if !action_check_valid(rslt) {
		if !(x == st.units[creator_slot].x && y == st.units[creator_slot].y &&
			rslt == RESULT_MOVE_DEST_FULL) {
			return rslt
		}
	}
	nu := len(st.units_def.rows)
	without := make([]i32, nu); defer delete(without)
	without[u2] = 1
	return econ_can_survive_on_known_ai(st, u3, side_slot, x, y, without)
}

// ---- Build / construct / develop tasks ----

econ_test_for_buildable :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^Econ_Test_Buildable_List)(data)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u := &st.units[cur]
		if i_hu_in_play(st, cur) && !i_hu_completed(st, cur) &&
			int(u.utype) == ctx.utype &&
			int(u.side) == int(st.units[ctx.builder_slot].side) {
			ctx.found_slot = cur
			return true
		}
		cur = next
	}
	return false
}

Econ_Test_Buildable_List :: struct {
	builder_slot: int,
	utype:        int,
	found_slot:   int,
}

econ_find_unit_to_complete :: proc(st: ^Init_State, unit_slot: int, task: ^Task_State) -> int {
	if unit_slot < 0 || unit_slot >= len(st.units) || task == nil { return -1 }
	u := &st.units[unit_slot]
	u2 := int(task.args[0])
	if task.args[1] != 0 {
		occ := econ_find_unit_alive(st, task.args[1])
		if occ >= 0 && i_hu_in_play(st, occ) && int(st.units[occ].utype) == u2 &&
			!i_hu_completed(st, occ) {
			return occ
		}
	}
	// Direct occupants.
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if i_hu_in_play(st, occ) && !i_hu_completed(st, occ) &&
			int(st.units[occ].utype) == u2 &&
			int(st.units[occ].side) == int(u.side) {
			return occ
		}
		occ = next
	}
	// Units in the same cell stack.
	cur := i_stack_at(st, u.x, u.y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if i_hu_in_play(st, cur) && !i_hu_completed(st, cur) &&
			int(st.units[cur].utype) == u2 &&
			int(st.units[cur].side) == int(u.side) {
			return cur
		}
		cur = next
	}
	// Nearby buildable unit.
	range := itable_get(st, "build-range", int(u.utype), u2)
	if range > 0 {
		ctx := Econ_Test_Buildable_List{builder_slot = unit_slot, utype = u2, found_slot = -1}
		_, _, ok := econ_search_around(st, u.x, u.y, range, 1, econ_test_for_buildable, &ctx)
		if ok { return ctx.found_slot }
	}
	return -1
}

econ_do_toolup_subtask :: proc(st: ^Init_State, constructor_slot: int, uc: int) -> Task_Outcome {
	if !i_hu_in_play(st, constructor_slot) || !i_hu_completed(st, constructor_slot) { return .Failed }
	if uc < 0 || uc >= len(st.units_def.rows) { return .Failed }
	if econ_has_enough_tooling(st, constructor_slot, uc) { return .Incomplete }
	rslt := econ_can_toolup_for(st, constructor_slot, constructor_slot, uc)
	if !action_check_valid(rslt) { return .Failed }
	if econ_prep_toolup_action(st, constructor_slot, constructor_slot, uc) {
		return .Prepped_Action
	}
	return .Failed
}

econ_do_build_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { return .Failed }
	builder := &st.units[slot]
	buildee_slot := econ_find_unit_alive(st, task.args[0])
	if buildee_slot < 0 || !i_hu_in_play(st, buildee_slot) { return .Failed }
	if i_hu_completed(st, buildee_slot) { return .Complete }
	uc := int(st.units[buildee_slot].utype)
	st.units[slot].creation_id = -1
	side_slot := int(builder.side)
	if !econ_side_can_build(st, side_slot, uc) { return .Failed }
	if !econ_has_enough_tooling(st, slot, uc) {
		return econ_do_toolup_subtask(st, slot, uc)
	}
	rslt := econ_can_build(st, slot, slot, buildee_slot)
	if action_check_valid(rslt) {
		_ = econ_prep_build_action(st, slot, slot, buildee_slot)
		return .Prepped_Action
	}
	if rslt == RESULT_NO_MATERIAL || rslt == RESULT_NO_ACP {
		ph_set_unit_reserve(st, slot, true, false)
		return .Incomplete
	}
	return .Failed
}

econ_do_develop_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	u := int(st.units[slot].utype)
	u2 := int(task.args[0])
	lev := task.args[1]
	side_slot := int(st.units[slot].side)
	if side_slot < 0 || side_slot >= len(st.sides) || u2 < 0 || u2 >= len(st.units_def.rows) {
		return .Failed
	}
	s := &st.sides[side_slot]
	tech := i32(0)
	if u2 < len(s.tech) { tech = s.tech[u2] }
	if tech > i32(i_u_prop_int(st, u2, "tech-max")) { return .Failed }
	if tech >= lev { return .Complete }
	if itable_get(st, "acp-to-develop", u, u2) <= 0 { return .Failed }
	if action_check_valid(econ_check_develop_action(st, slot, slot, u2)) {
		_ = econ_prep_develop_action(st, slot, slot, u2)
		return .Prepped_Action
	}
	return .Incomplete if task.execnum < 3 else .Failed
}

econ_do_disband_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	if action_check_valid(action_check_disband(st, slot, slot)) {
		_ = econ_prep_disband_action(st, slot, slot)
		return .Prepped_Action
	}
	return .Incomplete if task.execnum < 5 else .Failed
}

econ_do_produce_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	m := int(task.args[0])
	if m < 0 || m >= len(st.materials.rows) { return .Failed }
	tot := task.args[1]
	sofar := task.args[2]
	if tot < 0 || sofar < 0 || sofar > tot { return .Failed }
	if sofar >= tot { return .Complete }
	ut := int(st.units[slot].utype)
	amt := itable_get(st, "material-per-production", ut, m)
	if amt < 0 { return .Failed }
	if amt > 0 && i64(sofar) > i64(0x7fffffff) - i64(amt) {
		amt = 0x7fffffff - sofar
	}
	if action_check_valid(econ_check_produce_action(st, slot, slot, i32(m), amt)) {
		task.args[2] += amt
		_ = econ_prep_produce_action(st, slot, slot, i32(m), amt)
		return .Prepped_Action
	}
	return .Failed
}

econ_do_construct_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { return .Failed }
	uc := int(task.args[0])
	run := task.args[1]
	if uc < 0 || uc >= len(st.units_def.rows) { return .Failed }
	if run <= 0 { return .Complete }
	transid := task.args[2]
	transport_slot := econ_find_unit_alive(st, transid)
	if transport_slot < 0 || !i_hu_in_play(st, transport_slot) {
		x := task.args[3]
		y := task.args[4]
		if !i_inside_area(st, x, y) { return .Failed }
	}
	creation_slot := econ_find_unit_alive(st, st.units[slot].creation_id)
	if creation_slot >= 0 && i_hu_in_play(st, creation_slot) {
		st.units[slot].creation_id = -1
		task.args[1] -= 1
		creation_id := st.units[creation_slot].id
		creation_cp := i32(i_u_prop_int(st, int(st.units[creation_slot].utype), "cp"))
		if task.args[1] != 0 {
			econ_push_build_task(st, slot, creation_id, creation_cp)
		} else {
			econ_set_build_task(st, slot, creation_id, creation_cp)
		}
		u := &st.units[slot]
		if !u.plan_present || len(u.tasks) == 0 || u.tasks[0].kind != i32(Task_Index.Build) {
			return .Failed
		}
		u.tasks[0].args[1] = creation_id
		ph_sync_plan_tasks_ival(st, slot)
		return .Incomplete
	}
	side_slot := int(st.units[slot].side)
	if !econ_side_can_build(st, side_slot, uc) { return .Failed }
	if !econ_has_enough_tooling(st, slot, uc) {
		return econ_do_toolup_subtask(st, slot, uc)
	}
	rslt: i32 = RESULT_CANNOT_DO
	if transport_slot >= 0 && i_hu_in_play(st, transport_slot) {
		rslt = econ_can_create_in_ai(st, slot, slot, uc, transport_slot)
		if action_check_valid(rslt) {
			_ = econ_prep_create_in_action(st, slot, slot, uc, transport_slot)
			return .Prepped_Action
		}
	} else {
		x := task.args[3]
		y := task.args[4]
		rslt = econ_can_create_at_ai(st, slot, slot, uc, x, y)
		if action_check_valid(rslt) {
			_ = econ_prep_create_at_action(st, slot, slot, uc, x, y, 0)
			return .Prepped_Action
		}
	}
	if rslt == RESULT_NO_MATERIAL || rslt == RESULT_NO_ACP {
		ph_set_unit_reserve(st, slot, true, false)
		return .Incomplete
	}
	return .Failed
}

// ---- Repair / resupply tasks ----

econ_do_repair_self_subtask :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { return .Failed }
	u := int(st.units[slot].utype)
	side_slot := int(st.units[slot].side)
	if side_slot < 0 || side_slot >= len(st.sides) { return .Failed }
	tx := st.units[slot].x
	ty := st.units[slot].y
	if i_u_prop_int(st, u, "hp-recovery") > 0 {
		ph_set_unit_reserve(st, slot, true, false)
		return .Incomplete
	}
	// Check if anyone else is tasked with repairing us.
	if side_slot < len(st.side_lists) {
		list := make([dynamic]i32, len(st.side_lists[side_slot]))
		copy(list[:], st.side_lists[side_slot][:])
		defer delete(list)
		for s32 in list {
			unit2_slot := int(s32)
			if unit2_slot < 0 || unit2_slot >= len(st.units) || unit2_slot == slot { continue }
			if !i_hu_in_play(st, unit2_slot) || !i_hu_completed(st, unit2_slot) { continue }
			u2unit := &st.units[unit2_slot]
			if !u2unit.plan_present || len(u2unit.tasks) == 0 { continue }
			u2 := int(u2unit.utype)
			ti := 0
			if u2unit.tasks[ti].kind == i32(Task_Index.Move_To) &&
				itable_get(st, "auto-repair-range", u2, u) >=
				i_distance(st, u2unit.tasks[ti].args[0], u2unit.tasks[ti].args[1], tx, ty) {
				ti += 1
			}
			if ti < len(u2unit.tasks) && u2unit.tasks[ti].kind == i32(Task_Index.Move_To) &&
				itable_get(st, "repair-range", u2, u) >=
				i_distance(st, u2unit.tasks[ti].args[0], u2unit.tasks[ti].args[1], tx, ty) {
				ti += 1
			}
			if ti < len(u2unit.tasks) && u2unit.tasks[ti].kind == i32(Task_Index.Occupy) {
				ti += 1
			}
			if ti >= len(u2unit.tasks) || u2unit.tasks[ti].kind != i32(Task_Index.Repair) { continue }
			if st.units[slot].id != u2unit.tasks[ti].args[0] { continue }
			ph_set_unit_reserve(st, slot, true, false)
			return .Incomplete
		}
	}
	if !econ_any_auto_repair(st) { return .Failed }
	// Find an immobile side unit that can auto-repair us.
	unitbest := -1
	scorebest: i32 = -1
	if side_slot < len(st.side_lists) {
		list := make([dynamic]i32, len(st.side_lists[side_slot]))
		copy(list[:], st.side_lists[side_slot][:])
		defer delete(list)
		for s32 in list {
			unit2_slot := int(s32)
			if unit2_slot < 0 || unit2_slot >= len(st.units) || unit2_slot == slot { continue }
			if !i_hu_in_play(st, unit2_slot) || !i_hu_completed(st, unit2_slot) { continue }
			u2 := int(st.units[unit2_slot].utype)
			if i_u_mobile(st, u2) { continue }
			dist := i_distance(st, st.units[unit2_slot].x, st.units[unit2_slot].y, tx, ty)
			dist = max(0, dist - itable_get(st, "auto-repair-range", u2, u))
			if !i_u_mobile(st, u) && dist > 0 { continue }
			score := econ_hp_per_turn_est(st, unit2_slot, u) / i_isqrt(dist + 1)
			if score > scorebest {
				scorebest = score
				unitbest = unit2_slot
			}
		}
	}
	if scorebest > 0 && unitbest >= 0 {
		u2 := int(st.units[unitbest].utype)
		dist := i_distance(st, st.units[unitbest].x, st.units[unitbest].y,
			st.units[slot].x, st.units[slot].y)
		dist = max(0, dist - itable_get(st, "auto-repair-range", u2, u))
		if dist > 0 {
			if itable_get(st, "auto-repair-range", u2, u) >= 0 {
				econ_push_move_to_task(st, slot, st.units[unitbest].x, st.units[unitbest].y,
					itable_get(st, "auto-repair-range", u2, u))
			} else {
				econ_push_occupy_task(st, slot, unitbest)
				econ_push_move_to_task(st, slot, st.units[unitbest].x, st.units[unitbest].y, 1)
			}
		} else {
			ph_set_unit_reserve(st, slot, true, false)
		}
		return .Incomplete
	}
	return .Failed
}

econ_do_repair_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { return .Failed }
	repairee_slot := econ_find_unit_alive(st, task.args[0])
	if repairee_slot < 0 || !i_hu_in_play(st, repairee_slot) { return .Failed }
	u := int(st.units[slot].utype)
	u2 := int(st.units[repairee_slot].utype)
	side_slot := int(st.units[slot].side)
	if side_slot < 0 || side_slot >= len(st.sides) { return .Failed }
	hpgoal := task.args[1]
	if hpgoal <= 0 { return .Failed }
	hpmax := i32(i_u_prop_int(st, u2, "hp-max"))
	if hpgoal > hpmax { hpgoal = hpmax }
	if st.units[repairee_slot].hp >= hpgoal { return .Complete }
	if action_check_valid(econ_can_repair(st, slot, slot, repairee_slot)) {
		_ = econ_prep_repair_action(st, slot, slot, repairee_slot)
		return .Prepped_Action
	}
	if ph_can_auto_repair(st, slot, repairee_slot) {
		if slot == repairee_slot {
			rslt := econ_do_repair_self_subtask(st, repairee_slot, task)
			if rslt != .Failed { return rslt }
		} else {
			ph_set_unit_reserve(st, slot, true, false)
			return .Incomplete
		}
	}
	return .Failed
}

Econ_Resupply_Ctx :: struct {
	unit_slot: int,
	tmpx, tmpy: i32,
	tmpm: int,
	lowm: [dynamic]int,
}

econ_can_auto_resupply_self :: proc(st: ^Init_State, unit_slot: int, lowm: []int) -> bool {
	u := int(st.units[unit_slot].utype)
	t := int(i_terrain_at(st, st.units[unit_slot].x, st.units[unit_slot].y))
	for m in lowm {
		if (itable_get(st, "base-production", u, m) *
			itable_get(st, "productivity", u, t)) <=
			itable_get(st, "base-consumption", u, m) {
			return false
		}
	}
	return true
}

econ_resupply_here :: proc(st: ^Init_State, x, y: i32, ctx: ^Econ_Resupply_Ctx) -> int {
	slots := make([dynamic]int)
	defer delete(slots)
	econ_collect_stack_with_occs(st, x, y, &slots)
	tmpunit := &st.units[ctx.unit_slot]
	tu := int(tmpunit.utype)
	for cand_slot in slots {
		if cand_slot < 0 || cand_slot >= len(st.units) || cand_slot == ctx.unit_slot { continue }
		unit := &st.units[cand_slot]
		u := int(unit.utype)
		if !i_unit_trusts_unit(st, cand_slot, ctx.unit_slot) { continue }
		supp: i64 = 0
		if ctx.tmpm >= 0 && ctx.tmpm < len(unit.supply) { supp = unit.supply[ctx.tmpm] }
		if supp == 0 { continue }
		r1 := itable_get(st, "out-length", u, ctx.tmpm)
		r2 := itable_get(st, "in-length", tu, ctx.tmpm)
		range := min(r1, r2)
		if range < 0 { continue }
		if range < i_distance(st, unit.x, unit.y, ctx.tmpx, ctx.tmpy) { continue }
		if range == 0 && !i_can_occupy_transport(st, tu, cand_slot) { continue }
		return cand_slot
	}
	return -1
}

Econ_Resupply_Target_Pred :: struct {
	st:  ^Init_State,
	ctx: ^Econ_Resupply_Ctx,
}

econ_can_resupply_from_here :: proc(st: ^Init_State, x, y: i32, ctx: ^Econ_Resupply_Ctx) -> bool {
	if !econ_direct_access_to(st, ctx.unit_slot, x, y) { return false }
	u := int(st.units[ctx.unit_slot].utype)
	if !i_type_survives_in_cell(st, u, x, y) || !i_type_can_occupy_cell(st, u, x, y) {
		space := false
		slots := make([dynamic]int)
		defer delete(slots)
		econ_collect_stack_with_occs(st, x, y, &slots)
		for cand_slot in slots {
			ut := int(st.units[cand_slot].utype)
			if i_type_can_occupy_empty_type(st, u, ut) { space = true; break }
		}
		if !space { return false }
	}
	nm := len(ctx.lowm)
	foundm := make([]bool, nm)
	defer delete(foundm)
	for i := 0; i < nm; i += 1 {
		ctx.tmpm = ctx.lowm[i]
		ctx.tmpx = x
		ctx.tmpy = y
		ph: bool = false
		if econ_resupply_here(st, x, y, ctx) >= 0 {
			ph = true
		} else {
			pr := Econ_Resupply_Target_Pred{st = st, ctx = ctx}
			_, _, ok := econ_search_around(st, x, y,
				itable_get(st, "in-length", u, ctx.lowm[i]), 1,
				econ_resupply_pred, &pr)
			if ok { ph = true }
		}
		foundm[i] = ph
	}
	for i := 0; i < nm; i += 1 {
		if !foundm[i] { return false }
	}
	return true
}

econ_resupply_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	p := (^Econ_Resupply_Target_Pred)(data)
	return econ_resupply_here(st, x, y, p.ctx) >= 0
}

econ_can_resupply_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	p := (^Econ_Resupply_Target_Pred)(data)
	return econ_can_resupply_from_here(st, x, y, p.ctx)
}

econ_do_resupply_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	u := int(st.units[slot].utype)
	ux := st.units[slot].x
	uy := st.units[slot].y
	nm := len(st.materials.rows)
	if nm == 0 || len(st.units[slot].supply) == 0 { return .Complete }
	ctx := Econ_Resupply_Ctx{unit_slot = slot}
	defer delete(ctx.lowm)
	m := int(task.args[0])
	if m == -1 {
		for mi := 0; mi < nm; mi += 1 {
			if st.units[slot].supply[mi] < i64(itable_get(st, "unit-storage-x", u, mi)) {
				append(&ctx.lowm, mi)
			}
		}
	} else {
		if m < 0 || m >= nm { return .Failed }
		if st.units[slot].supply[m] < i64(itable_get(st, "unit-storage-x", u, m)) {
			append(&ctx.lowm, m)
		}
	}
	if len(ctx.lowm) == 0 { return .Complete }
	if action_check_valid(econ_check_extract_action(st, slot, slot, ux, uy, i32(ctx.lowm[0]), 1)) {
		_ = econ_prep_extract_action(st, slot, slot, ux, uy, i32(ctx.lowm[0]), 1)
		return .Prepped_Action
	}
	if econ_can_auto_resupply_self(st, slot, ctx.lowm[:]) {
		ph_set_unit_reserve(st, slot, true, false)
		return .Incomplete
	}
	if econ_can_resupply_from_here(st, ux, uy, &ctx) {
		if int(st.units[slot].transport_id) < 0 {
			for mi in ctx.lowm {
				ctx.tmpm = mi
				ctx.tmpx = ux
				ctx.tmpy = uy
				cand := econ_resupply_here(st, ux, uy, &ctx)
				if cand >= 0 {
					if i_can_occupy_transport(st, u, cand) {
						_ = mv_action_prep_enter(st, slot, slot, cand)
						return .Prepped_Action
					}
				}
			}
		}
		ph_set_unit_reserve(st, slot, true, false)
		return .Incomplete
	}
	range := econ_real_operating_range_best(st, slot)
	pr := Econ_Resupply_Target_Pred{st = st, ctx = &ctx}
	x, y, ok := econ_search_around(st, ux, uy, range, 1, econ_can_resupply_pred, &pr)
	if ok {
		econ_push_move_to_task(st, slot, x, y, 0)
		return .Incomplete
	}
	return .Failed
}

// ---- Collect task ----

Econ_Collect_Ctx :: struct {
	unit_slot: int,
	tmpm:      int,
}

econ_aux_collect_here :: proc(st: ^Init_State, slot: int, ctx: ^Econ_Collect_Ctx) -> int {
	if slot < 0 || slot >= len(st.units) { return -1 }
	u := &st.units[slot]
	ut := int(u.utype)
	if slot != ctx.unit_slot && i_unit_trusts_unit(st, slot, ctx.unit_slot) {
		supp: i64 = 0
		if ctx.tmpm >= 0 && ctx.tmpm < len(u.supply) { supp = u.supply[ctx.tmpm] }
		if (supp < i64(itable_get(st, "unit-storage-x", ut, ctx.tmpm)) ||
			itable_get(st, "gives-to-treasury", ut, ctx.tmpm) != 0) &&
			!i_u_mobile(st, ut) {
			return slot
		}
	}
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if econ_aux_collect_here(st, occ, ctx) >= 0 { return occ }
		occ = next
	}
	return -1
}

econ_collect_here :: proc(st: ^Init_State, x, y: i32, ctx: ^Econ_Collect_Ctx) -> int {
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		found := econ_aux_collect_here(st, cur, ctx)
		if found >= 0 { return found }
		cur = next
	}
	return -1
}

econ_collect_test_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^Econ_Collect_Ctx)(data)
	return econ_collect_here(st, x, y, ctx) >= 0
}

econ_extractable_test_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^Econ_Collect_Ctx)(data)
	if len(st.materials.rows) > 0 && ctx.tmpm >= 0 && ctx.tmpm < len(st.materials.rows) &&
		i_material_cell_defined(st, ctx.tmpm) && i_material_at(st, x, y, ctx.tmpm) > 0 {
		return true
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u := &st.units[cur]
		if i_hu_in_play(st, cur) && i_side_slot_is_indep(st, int(u.side)) &&
			ctx.tmpm >= 0 && ctx.tmpm < len(u.supply) && u.supply[ctx.tmpm] > 0 {
			return true
		}
		cur = next
	}
	return false
}

econ_do_collect_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	u := &st.units[slot]
	m := int(task.args[0])
	x := task.args[1]
	y := task.args[2]
	if m < 0 || m >= len(st.materials.rows) || len(u.supply) == 0 || !i_in_area(st, x, y) {
		return .Failed
	}
	ctx := Econ_Collect_Ctx{unit_slot = slot, tmpm = m}
	ut := int(u.utype)
	storage := i64(itable_get(st, "unit-storage-x", ut, m))
	if m < len(u.supply) && u.supply[m] == storage {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
			if !ok { continue }
			collector := econ_collect_here(st, x1, y1, &ctx)
			if collector >= 0 {
				_ = econ_transfer_supply(st, slot, collector, m, i32(st.units[slot].supply[m]))
				if st.units[slot].supply[m] == storage { return .Failed }
				econ_push_move_to_task(st, slot, task.args[1], task.args[2], 0)
				return .Incomplete
			}
		}
		range := econ_real_operating_range_best(st, slot)
		cx, cy, ok := econ_search_around(st, st.units[slot].x, st.units[slot].y,
			range, 1, econ_collect_test_pred, &ctx)
		if ok {
			econ_push_move_to_task(st, slot, cx, cy, 1)
			return .Incomplete
		}
		if init_rng_probability(st, 10) {
			ph_set_unit_reserve(st, slot, true, false)
		}
		return .Failed
	}
	if i_distance(st, st.units[slot].x, st.units[slot].y, x, y) > 1 {
		econ_push_move_to_task(st, slot, x, y, 1)
		return .Incomplete
	}
	if action_check_valid(econ_check_extract_action(st, slot, slot, x, y, i32(m), 1)) {
		_ = econ_prep_extract_action(st, slot, slot, x, y, i32(m), 1)
		return .Prepped_Action
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u3 := &st.units[cur]
		if i_hu_in_play(st, cur) && int(u3.side) == int(st.units[slot].side) &&
			econ_type_max_acp(st, int(u3.utype)) == 0 {
			if action_check_valid(econ_check_transfer_action(st, slot, cur, slot, i32(m), 1)) {
				_ = econ_prep_transfer_action(st, slot, cur, slot, i32(m), 1)
				return .Prepped_Action
			}
		}
		cur = next
	}
	ex, ey, ok := econ_search_around(st, x, y, 3, 1, econ_extractable_test_pred, &ctx)
	if ok {
		econ_push_move_to_task(st, slot, ex, ey, 1)
		task.args[1] = ex
		task.args[2] = ey
		return .Incomplete
	}
	return .Failed
}
