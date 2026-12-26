package engine

// M7 turn economy: backdrop model 1 redistribution, turn-end consumption and
// starvation, and side-level research. Ported from kernel/economy.c,
// kernel/run.c, kernel/ai.c and kernel/supply.c helpers.

// ---- Geometry helpers shared by model-1 economy ----

econ_cell_is_within_range :: proc(x, y, n, x1, y1: i32) -> bool {
	return !(x - x1 > n || x1 - x > n || y - y1 > n || y1 - y > n ||
		x + y - x1 - y1 > n || x1 + y1 - x - y > n)
}

// ---- Backdrop model 1 material handlers ----

MH_Kind :: enum u8 { Unit, Treasury, Cell }

Material_Handler :: struct {
	kind:      MH_Kind,
	unit_slot: int,
	side_slot: int,
	x, y:      i32,
	cap:       i64,
	doclevel:  i64,
}

econ_mh_store_get :: proc(st: ^Init_State, h: Material_Handler, m: int) -> i64 {
	switch h.kind {
	case .Unit:
		if h.unit_slot < 0 || h.unit_slot >= len(st.units) { return 0 }
		return st.units[h.unit_slot].supply[m]
	case .Treasury:
		if h.side_slot < 0 || h.side_slot >= len(st.sides) { return 0 }
		if m < len(st.sides[h.side_slot].treasury) { return st.sides[h.side_slot].treasury[m] }
		return 0
	case .Cell:
		return i_material_at(st, h.x, h.y, m)
	}
	return 0
}

econ_mh_store_set :: proc(st: ^Init_State, h: Material_Handler, m: int, v: i64) {
	switch h.kind {
	case .Unit:
		if h.unit_slot >= 0 && h.unit_slot < len(st.units) { st.units[h.unit_slot].supply[m] = v }
	case .Treasury:
		if h.side_slot >= 0 && h.side_slot < len(st.sides) {
			for len(st.sides[h.side_slot].treasury) <= m { append(&st.sides[h.side_slot].treasury, 0) }
			st.sides[h.side_slot].treasury[m] = v
		}
	case .Cell:
		i_set_material_at(st, h.x, h.y, m, v)
	}
}

econ_make_mh_unit :: proc(st: ^Init_State, m: int, slot: int) -> (Material_Handler, bool) {
	if slot < 0 || slot >= len(st.units) { return {}, false }
	u := &st.units[slot]
	if !u.used || !u.alive || len(u.supply) == 0 { return {}, false }
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { return {}, false }
	ut := int(u.utype)
	cap := i64(itable_get(st, "unit-storage-x", ut, m))
	if u.supply[m] <= 0 && cap <= 0 { return {}, false }
	doclevel: i64 = 0
	if init_globals_get_int(st, "backdrop-ignore-doctrine") == 0 {
		rsply: i64 = 50
		doc := i_unit_doctrine(st, slot)
		if doc != nil { rsply = i64(doc.resupply_percent) }
		doclevel = (rsply * cap) / 100
	}
	return Material_Handler{kind = .Unit, unit_slot = slot, x = u.x, y = u.y, cap = cap, doclevel = doclevel}, true
}

econ_make_mh_treasury :: proc(st: ^Init_State, m: int, side_slot: int) -> (Material_Handler, bool) {
	if side_slot < 0 || side_slot >= len(st.sides) { return {}, false }
	if !i_side_has_treasury(st, side_slot, m) { return {}, false }
	return Material_Handler{kind = .Treasury, side_slot = side_slot,
		cap = init_globals_get_int(st, "treasury-size"), doclevel = 0}, true
}

econ_make_mh_cell :: proc(st: ^Init_State, m: int, x, y: i32) -> (Material_Handler, bool) {
	if !i_in_area(st, x, y) { return {}, false }
	t := int(i_terrain_at(st, x, y))
	cap := i64(itable_get(st, "terrain-storage-x", t, m))
	if cap <= 0 { return {}, false }
	// Historical allocate_area_material allocates a zero layer.
	i_ensure_material_layer(st, m)
	return Material_Handler{kind = .Cell, x = x, y = y, cap = cap, doclevel = 0}, true
}

econ_mh_can_transfer :: proc(st: ^Init_State, m: int, from, to: Material_Handler) -> bool {
	switch from.kind {
	case .Unit:
		u := &st.units[from.unit_slot]
		ut := int(u.utype)
		switch to.kind {
		case .Unit:
			if !i_unit_trusts_unit(st, from.unit_slot, to.unit_slot) { return false }
			if !econ_cell_is_within_range(from.x, from.y,
				i32(itable_get(st, "out-length", ut, m)), to.x, to.y) { return false }
			ut2 := int(st.units[to.unit_slot].utype)
			return econ_cell_is_within_range(to.x, to.y,
				i32(itable_get(st, "in-length", ut2, m)), from.x, from.y)
		case .Treasury:
			return int(u.side) == to.side_slot &&
				itable_get(st, "gives-to-treasury", ut, m) != 0
		case .Cell:
			tt := int(i_terrain_at(st, to.x, to.y))
			return econ_cell_is_within_range(from.x, from.y,
				i32(itable_get(st, "unit-to-terrain-in-length", tt, m)), to.x, to.y)
		}
	case .Treasury:
		if to.kind != .Unit || from.side_slot != int(st.units[to.unit_slot].side) { return false }
		return itable_get(st, "takes-from-treasury", int(st.units[to.unit_slot].utype), m) != 0
	case .Cell:
		switch to.kind {
		case .Unit:
			ut2 := int(st.units[to.unit_slot].utype)
			if !econ_cell_is_within_range(from.x, from.y,
				i32(itable_get(st, "terrain-to-unit-in-length", ut2, m)), to.x, to.y) { return false }
			tf := int(i_terrain_at(st, from.x, from.y))
			return econ_cell_is_within_range(to.x, to.y,
				i32(itable_get(st, "terrain-to-unit-out-length", tf, m)), from.x, from.y)
		case .Cell:
			tto := int(i_terrain_at(st, to.x, to.y))
			tfr := int(i_terrain_at(st, from.x, from.y))
			in_len := i32(itable_get(st, "terrain-to-terrain-in-length", tto, m))
			out_len := i32(itable_get(st, "terrain-to-terrain-out-length", tfr, m))
			dir := i_vec_approx_dir(to.x - from.x, to.y - from.y)
			nt := len(st.terrain.rows)
			for t := 0; t < nt; t += 1 {
				if !i_aux_defined(st, t) { continue }
				if i_t_is_coating(st, t) {
					if i_aux_at(st, from.x, from.y, t) != 0 {
						out_len += i32(itable_get(st, "terrain-to-terrain-out-length", t, m))
					}
					if i_aux_at(st, to.x, to.y, t) != 0 {
						in_len += i32(itable_get(st, "terrain-to-terrain-in-length", t, m))
					}
				} else {
					if dir >= 0 && i_border_at(st, from.x, from.y, dir, t) {
						out_len += i32(itable_get(st, "terrain-to-terrain-out-length", t, m))
					}
					if dir >= 0 && i_border_at(st, to.x, to.y, i_dopp(dir), t) {
						in_len += i32(itable_get(st, "terrain-to-terrain-in-length", t, m))
					}
				}
			}
			return econ_cell_is_within_range(from.x, from.y, min(in_len, out_len), to.x, to.y)
		case .Treasury:
			return false
		}
	}
	return false
}

econ_mh_gap :: proc(st: ^Init_State, m: int, from, to: Material_Handler) -> i64 {
	fs := econ_mh_store_get(st, from, m)
	ts := econ_mh_store_get(st, to, m)
	g1 := to.cap - ts
	g2 := fs - ts
	if fs - from.cap > g2 { g2 = fs - from.cap }
	return min(g1, g2)
}

econ_check_maxgap :: proc(st: ^Init_State, m: int, from: Material_Handler,
	cand: Material_Handler, maxgap: ^i64, tiesize: ^i32, mh_to: ^Material_Handler) {
	if !econ_mh_can_transfer(st, m, from, cand) { return }
	gap := econ_mh_gap(st, m, from, cand)
	if gap > maxgap^ { tiesize^ = 0 }
	if gap >= maxgap^ {
		tiesize^ += 1
		if init_rng_xrandom(st, tiesize^) == 0 {
			maxgap^ = gap
			mh_to^ = cand
		}
	}
}

econ_mh_for_all_cells_in_range :: proc(st: ^Init_State, cx, cy, range: i32,
	from: Material_Handler, m: int, maxgap: ^i64, tiesize: ^i32, mh_to: ^Material_Handler) {
	// for_all_cells_within_range unrolled (no wrap/clip in loop bounds).
	x1 := cx - range
	for x1 <= cx + range {
		y1 := max(cy - range, cy - range + cx - x1)
		yend := min(cy + range, cy + range + cx - x1)
		for y1 <= yend {
			cand, ok := econ_make_mh_cell(st, m, x1, y1)
			if ok { econ_check_maxgap(st, m, from, cand, maxgap, tiesize, mh_to) }
			y1 += 1
		}
		x1 += 1
	}
}

econ_distribute_materials_1 :: proc(st: ^Init_State) {
	nm := len(st.materials.rows)
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	if nm == 0 || nu == 0 { return }
	// Compute max terrain-to-terrain length.
	max_in_length: i32 = 0
	max_out_length: i32 = 0
	for m := 0; m < nm; m += 1 {
		max_length: i32 = 0
		max_mod: i32 = 0
		for t := 0; t < nt; t += 1 {
			if i_t_is_cell(st, t) {
				max_length = max(max_length, i32(itable_get(st, "terrain-to-terrain-in-length", t, m)))
			} else {
				max_mod += max(i32(0), i32(itable_get(st, "terrain-to-terrain-in-length", t, m)))
			}
		}
		max_in_length = max(max_in_length, max_length + max_mod)
		max_length = 0
		max_mod = 0
		for t := 0; t < nt; t += 1 {
			if i_t_is_cell(st, t) {
				max_length = max(max_length, i32(itable_get(st, "terrain-to-terrain-out-length", t, m)))
			} else {
				max_mod += max(i32(0), i32(itable_get(st, "terrain-to-terrain-out-length", t, m)))
			}
		}
		max_out_length = max(max_out_length, max_length + max_mod)
	}
	max_tt := max(i32(0), min(max_in_length, max_out_length))

	for m := 0; m < nm; m += 1 {
		from_list := make([dynamic]Material_Handler)
		// Count/populate sides, cells, units in historical order.
		for si := 0; si < len(st.sides); si += 1 {
			if h, ok := econ_make_mh_treasury(st, m, si); ok { append(&from_list, h) }
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				if h, ok := econ_make_mh_cell(st, m, x, y); ok { append(&from_list, h) }
			}
		}
		uorder := make([dynamic]i32, len(st.unit_order))
		copy(uorder[:], st.unit_order[:])
		for s32 in uorder {
			if h, ok := econ_make_mh_unit(st, m, int(s32)); ok { append(&from_list, h) }
		}
		delete(uorder)
		if len(from_list) <= 0 { delete(from_list); continue }
		// Shuffle exactly like historical loop.
		for i := 0; i < len(from_list) - 1; i += 1 {
			j := i + int(init_rng_xrandom(st, i32(len(from_list) - i)))
			if j != i {
				tmp := from_list[i]
				from_list[i] = from_list[j]
				from_list[j] = tmp
			}
		}
		// Process each source handler.
		for fi := 0; fi < len(from_list); fi += 1 {
			from := from_list[fi]
			for econ_mh_store_get(st, from, m) > from.doclevel {
				maxgap: i64 = 0
				tiesize: i32 = 0
				mh_to: Material_Handler
				// Treasury recipients.
				for si := 0; si < len(st.sides); si += 1 {
					if h, ok := econ_make_mh_treasury(st, m, si); ok {
						econ_check_maxgap(st, m, from, h, &maxgap, &tiesize, &mh_to)
					}
				}
				range: i32 = -1
				switch from.kind {
				case .Unit:
					ut := int(st.units[from.unit_slot].utype)
					range = i32(itable_get(st, "unit-to-terrain-out-length", ut, m))
				case .Cell:
					tf := int(i_terrain_at(st, from.x, from.y))
					range = i32(itable_get(st, "terrain-to-terrain-out-length", tf, m))
					for t := 0; t < nt; t += 1 {
						if i_aux_defined(st, t) && i_aux_at(st, from.x, from.y, t) != 0 {
							range += max(i32(itable_get(st, "terrain-to-terrain-out-length", t, m)), 0)
						}
					}
					range = min(range, max_tt)
					if range == 0 { range = -1 }
				case .Treasury:
					range = -1
				}
				econ_mh_for_all_cells_in_range(st, from.x, from.y, range, from, m, &maxgap, &tiesize, &mh_to)
				// Unit recipients (global unit list newest-first).
				uorder2 := make([dynamic]i32, len(st.unit_order))
				copy(uorder2[:], st.unit_order[:])
				for s32 in uorder2 {
					if h, ok := econ_make_mh_unit(st, m, int(s32)); ok {
						econ_check_maxgap(st, m, from, h, &maxgap, &tiesize, &mh_to)
					}
				}
				delete(uorder2)
				if maxgap <= 0 { break }
				from_amt := econ_mh_store_get(st, from, m)
				cap_left := from_amt - from.doclevel
				if (maxgap + 3) / 4 < cap_left { maxgap = (maxgap + 3) / 4 } else { maxgap = cap_left }
				econ_mh_store_set(st, mh_to, m, econ_mh_store_get(st, mh_to, m) + maxgap)
				// Re-fetch source handler because handler may reference unit/cell/treasury;
				// updates go directly to underlying storage.
				econ_mh_store_set(st, from_list[fi], m, from_amt - maxgap)
			}
		}
		delete(from_list)
	}
}

// ---- Turn-end consumption ----

econ_maybe_starve :: proc(st: ^Init_State, slot: int, partial: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	nm := len(st.materials.rows)
	hploss: i32 = 0
	for m := 0; m < nm; m += 1 {
		if u.supply[m] <= 0 {
			starv := itable_get(st, "hp-per-starve", ut, m)
			if starv > 0 {
				oneloss := i_prob_fraction(st, i32(starv))
				if oneloss > hploss { hploss = oneloss }
			}
		}
	}
	if hploss > 0 {
		if hploss >= u.hp || partial {
			u.hp2 -= hploss
			ph_damage_unit(st, slot, PH_DMG_STARVATION, -1)
		}
	}
}

econ_run_all_consumption :: proc(st: ^Init_State) {
	nm := len(st.materials.rows)
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	// People consumption.
	any_people := false
	for m1 := 0; m1 < nm && !any_people; m1 += 1 {
		for m2 := 0; m2 < nm; m2 += 1 {
			if itable_get(st, "people-consumption", m1, m2) > 0 { any_people = true; break }
		}
	}
	if any_people {
		any_cell := false
		for m := 0; m < nm; m += 1 { if i_material_cell_defined(st, m) { any_cell = true; break } }
		if any_cell {
			for m1 := 0; m1 < nm; m1 += 1 {
				if !i_material_cell_defined(st, m1) { continue }
				for m2 := 0; m2 < nm; m2 += 1 {
					if !i_material_cell_defined(st, m2) { continue }
					consum := itable_get(st, "people-consumption", m1, m2)
					if consum <= 0 { continue }
					for x := i32(0); x < st.area.width; x += 1 {
						for y := i32(0); y < st.area.height; y += 1 {
							if !i_x_in_area(st, x, y) { continue }
							old := i_material_at(st, x, y, m2)
							newamt := old - i64(consum)
							if newamt < 0 {
								newamt = 0
								t := int(i_terrain_at(st, x, y))
								chance := i32(itable_get(st, "change-on-exhaustion-chance", t, m2))
								et := i32(itable_get(st, "terrain-exhaustion-type", t, m2))
								if init_rng_probability(st, chance) && et >= 0 {
									cm_change_terrain_type(st, x, y, et)
								}
							}
							i_set_material_at(st, x, y, m2, newamt)
						}
					}
				}
			}
		}
	}
	// Terrain consumption.
	any_cell_consum := false
	for t := 0; t < nt && !any_cell_consum; t += 1 {
		for m := 0; m < nm; m += 1 {
			if itable_get(st, "terrain-consumption", t, m) > 0 { any_cell_consum = true; break }
		}
	}
	if any_cell_consum {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				t := int(i_terrain_at(st, x, y))
				willchange := false
				newtype: i32 = 0
				for m := 0; m < nm; m += 1 {
					if !i_material_cell_defined(st, m) { continue }
					consum := itable_get(st, "terrain-consumption", t, m)
					old := i_material_at(st, x, y, m)
					newamt := old - i64(consum)
					if newamt < 0 {
						newamt = 0
						chance := i32(itable_get(st, "change-on-exhaustion-chance", t, m))
						et := i32(itable_get(st, "terrain-exhaustion-type", t, m))
						if !willchange && init_rng_probability(st, chance) && et >= 0 {
							willchange = true
							newtype = et
						}
					}
					i_set_material_at(st, x, y, m, newamt)
				}
				if willchange { cm_change_terrain_type(st, x, y, newtype) }
			}
		}
	}
	// Unit base consumption.
	any_base := false
	for u := 0; u < nu && !any_base; u += 1 {
		for m := 0; m < nm; m += 1 {
			if itable_get(st, "base-consumption", u, m) > 0 { any_base = true; break }
		}
	}
	if any_base {
		uorder := make([dynamic]i32, len(st.unit_order))
		copy(uorder[:], st.unit_order[:])
		defer delete(uorder)
		for s32 in uorder {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			if !ph_is_active(st, slot) { continue }
			u := &st.units[slot]
			ut := int(u.utype)
			checkstarve := false
			for m := 0; m < nm; m += 1 {
				bc := itable_get(st, "base-consumption", ut, m)
				if bc <= 0 { continue }
				as_occ := itable_get(st, "consumption-as-occupant", ut, m)
				if int(u.transport_id) >= 0 && as_occ == 0 { continue }
				usedup: i32 = 0
				if u.act_present {
					usedup = u.actualmoves * itable_get(st, "consumption-per-move", ut, m)
				}
				consump := bc
				if int(u.transport_id) >= 0 { consump = (consump * as_occ) / 100 }
				if usedup < consump {
					need := consump - usedup
					if i_side_has_treasury(st, int(u.side), m) &&
						itable_get(st, "takes-from-treasury", ut, m) != 0 &&
						itable_get(st, "unit-storage-x", ut, m) <= 0 &&
						int(u.side) >= 0 && int(u.side) < len(st.sides) &&
						m < len(st.sides[int(u.side)].treasury) &&
						st.sides[int(u.side)].treasury[m] >= i64(need) {
						st.sides[int(u.side)].treasury[m] -= i64(need)
					} else {
						u.supply[m] -= i64(need)
					}
				}
				if u.supply[m] <= 0 { checkstarve = true }
			}
			if u.alive && u.plan_present && !u.plan_supply_is_low && i_past_halfway_point(st, slot) {
				u.plan_supply_is_low = true
			}
			_ = checkstarve
		}
	}
	// Unit starvation.
	any_starve := false
	for u := 0; u < nu && !any_starve; u += 1 {
		for m := 0; m < nm; m += 1 {
			if itable_get(st, "hp-per-starve", u, m) > 0 { any_starve = true; break }
		}
	}
	if any_starve {
		uorder := make([dynamic]i32, len(st.unit_order))
		copy(uorder[:], st.unit_order[:])
		defer delete(uorder)
		for s32 in uorder {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			if !ph_is_active(st, slot) { continue }
			econ_maybe_starve(st, slot, true)
		}
	}
}

// ---- Research ----

econ_advance_id_from_val :: proc(st: ^Init_State, v: I_Val) -> int {
	a := v
	owned := false
	if a.kind == .Sym {
		a = init_eval_symbol(st, a.text)
		owned = true
	}
	na := len(st.advances.rows)
	id := -1
	if a.kind == .Type && a.type_kind == .Advance {
		id = int(a.type_id)
	} else if n, ok := ival_as_num(a); ok {
		id = int(n)
	}
	if owned { ival_destroy(&a) }
	if id < 0 || id >= na { return -1 }
	return id
}

econ_research_choice_item :: proc(st: ^Init_State, item: I_Val) -> (a: int, weight: i32, weighted: bool, ok: bool) {
	na := len(st.advances.rows)
	weight = 1
	candidate := item
	owned := false
	if item.kind == .Sym {
		candidate = init_eval_symbol(st, item.text)
		owned = true
	} else if item.kind == .List {
		if len(item.list) < 2 { return -1, 1, false, false }
		head := item.list[0]
		if head.kind == .Int || head.kind == .Fixed || head.kind == .Roll {
			if n, nok := ival_as_num(head); nok { weight = i32(n) }
			weighted = true
		}
		candidate = item.list[1]
	}
	defer if owned { ival_destroy(&candidate) }
	if candidate.kind == .Type && candidate.type_kind == .Advance {
		id := int(candidate.type_id)
		if id >= 0 && id < na { return id, weight, weighted, true }
	}
	return -1, weight, weighted, false
}

econ_choose_research_goal_from_list :: proc(st: ^Init_State, list: I_Val, side_slot: int, totalweight: ^i32) -> int {
	if side_slot < 0 || side_slot >= len(st.sides) { return -1 }
	if list.kind != .List || len(list.list) == 0 { return -1 }
	na := len(st.advances.rows)
	s := &st.sides[side_slot]
	if totalweight^ <= 0 {
		for item in list.list {
			a, weight, _, ok := econ_research_choice_item(st, item)
			if !ok { return -1 }
			if a < 0 || a >= na { return -1 }
			if i_side_advance_done(st, side_slot, a) { continue }
			if a < len(s.research_precluded) && s.research_precluded[a] != 0 { continue }
			totalweight^ += weight
		}
	}
	if totalweight^ == 0 { return -1 }
	n := init_rng_xrandom(st, totalweight^)
	sofar: i32 = 0
	for item in list.list {
		a, weight, weighted, ok := econ_research_choice_item(st, item)
		if !ok { return -1 }
		if a < 0 || a >= na { return -1 }
		if i_side_advance_done(st, side_slot, a) { continue }
		if a < len(s.research_precluded) && s.research_precluded[a] != 0 { continue }
		if weighted {
			sofar += weight
		} else {
			sofar += 1
		}
		if sofar > n { return a }
	}
	return -1
}

econ_research_goal_choice_to_id :: proc(st: ^Init_State, choice: I_Val) -> int {
	na := len(st.advances.rows)
	v := choice
	owned := false
	if v.kind == .Sym {
		v = init_eval_symbol(st, v.text)
		owned = true
	} else if v.kind == .List {
		// eval list: recursively evaluate each element, preserving list
		out := ival_list()
		for it in v.list {
			ev := init_eval_val(st, it)
			if ev.kind == .Sym { ev = init_eval_symbol(st, ev.text) }
			append(&out.list, ev)
		}
		v = out
		owned = true
	}
	defer if owned { ival_destroy(&v) }
	if v.kind == .Type && v.type_kind == .Advance {
		id := int(v.type_id)
		if id >= 0 && id < na { return id }
	}
	return -1
}

econ_total_worth :: proc(st: ^Init_State, ut: int) -> i32 {
	v: i64 = 0
	for name in ([?]string{
		"ai-base-worth", "ai-explorer-worth", "ai-prod-enhancer-worth",
	}) {
		p := i_u_prop_int(st, ut, name)
		if p > 0 { v += p }
	}
	return i32(v)
}

econ_research_graph :: proc(st: ^Init_State) -> (cycles: bool, synopsis: [dynamic][dynamic]bool) {
	na := len(st.advances.rows)
	synopsis = make([dynamic][dynamic]bool, 0, na)
	for a := 0; a < na; a += 1 {
		row := make([dynamic]bool)
		resize(&row, na)
		for a2 := 0; a2 < na; a2 += 1 {
			row[a2] = itable_get(st, "advance-needed-to-research", a, a2) != 0
		}
		append(&synopsis, row)
	}
	updated := true
	for updated {
		updated = false
		for a := 0; a < na; a += 1 {
			for a2 := 0; a2 < na; a2 += 1 {
				if !synopsis[a][a2] { continue }
				if a == a2 { return true, synopsis }
				for a3 := 0; a3 < na; a3 += 1 {
					if synopsis[a2][a3] && !synopsis[a][a3] {
						synopsis[a][a3] = true
						updated = true
					}
				}
				if updated { break }
			}
			if updated { break }
		}
	}
	return false, synopsis
}

econ_advance_leads_to_goal :: proc(st: ^Init_State, side_slot: int, a: int,
	cycles: bool, synopsis: [dynamic][dynamic]bool) -> bool {
	if cycles { return false }
	s := &st.sides[side_slot]
	na := len(st.advances.rows)
	goal := int(s.advance_goal)
	if goal < 0 || goal >= na { return false }
	if a == goal { return true }
	if a < len(s.research_precluded) && s.research_precluded[a] != 0 { return false }
	if goal < len(synopsis) && a < len(synopsis[goal]) { return synopsis[goal][a] }
	return false
}

econ_research_integrate_worth :: proc(st: ^Init_State, side_slot: int, a: int,
	tmp: []i32, numdeps: ^i32) -> i32 {
	s := &st.sides[side_slot]
	na := len(st.advances.rows)
	if econ_side_can_research(st, side_slot, a) {
		if tmp[a] > 0 { return tmp[a] }
		return 0
	}
	if i_side_advance_done(st, side_slot, a) { return 0 }
	aval: i32 = 0
	for a2 := 0; a2 < na; a2 += 1 {
		if itable_get(st, "advance-needed-to-research", a, a2) != 0 {
			if i_side_advance_done(st, side_slot, a2) { continue }
			numdeps^ += 1
			aval += econ_research_integrate_worth(st, side_slot, a2, tmp, numdeps)
		}
	}
	return aval
}

econ_ai_pick_side_research_goal :: proc(st: ^Init_State, side_slot: int) {
	na := len(st.advances.rows)
	nu := len(st.units_def.rows)
	if na == 0 { return }
	s := &st.sides[side_slot]
	if side_slot == 0 &&
		(init_globals_get_int(st, "indepside-can-research") != 1 ||
		 init_globals_get_int(st, "indepside-has-treasury") != 1) {
		return
	}
	goal := int(s.advance_goal)
	if goal >= 0 && goal < na &&
		!(goal < len(s.research_precluded) && s.research_precluded[goal] != 0) {
		return
	}
	ng := init_globals_get_lisp(st, "ai-initial-research-goals")
	defer ival_destroy(&ng)
	if ng.kind != .Nil {
		chosen := -1
		if ng.kind == .List {
			ntot: i32 = 0
			chosen = econ_choose_research_goal_from_list(st, ng, side_slot, &ntot)
		} else {
			ev := init_eval_val(st, ng)
			chosen = econ_research_goal_choice_to_id(st, ev)
			ival_destroy(&ev)
		}
		if chosen >= 0 && chosen < na {
			s.advance_goal = i32(chosen)
			ival_destroy(&ng)
			return
		}
	}
	ival_destroy(&ng)
	if len(s.research_precluded) < na {
		for len(s.research_precluded) < na { append(&s.research_precluded, 0) }
	}
	tmp := make([]i32, na)
	defer delete(tmp)
	for a := 0; a < na; a += 1 { tmp[a] = -1 }
	for a := 0; a < na; a += 1 {
		aval: i64 = 0
		if i_side_advance_done(st, side_slot, a) { continue }
		if a < len(s.research_precluded) && s.research_precluded[a] != 0 { continue }
		for a2 := 0; a2 < na; a2 += 1 {
			if itable_get(st, "advance-needed-to-research", a2, a) != 0 { aval += 1 }
		}
		for u := 0; u < nu; u += 1 {
			uval := i64(ai_total_worth(st, u))
			if uval > 0 {
				aval += uval * i64(itable_get(st, "advance-needed-to-build", u, a))
				aval += uval * i64(itable_get(st, "advance-to-change-type", u, a))
			}
		}
		if aval > 0 {
			tmp[a] = i32(aval)
		} else {
			tmp[a] = -i32(i_a_prop_int(st, a, "rp"))
		}
	}
	cycles, synopsis := econ_research_graph(st)
	defer {
		for row in synopsis { delete(row) }
		delete(synopsis)
	}
	if cycles {
		for a := 0; a < na; a += 1 {
			if !econ_side_can_research(st, side_slot, a) { tmp[a] = 0 }
		}
	} else {
		tmparray := make([]i32, na)
		defer delete(tmparray)
		for a := 0; a < na; a += 1 {
			numdeps: i32 = 0
			if !(a < len(s.research_precluded) && s.research_precluded[a] != 0) &&
				!i_side_advance_done(st, side_slot, a) {
				tmparray[a] += econ_research_integrate_worth(st, side_slot, a, tmp, &numdeps)
			}
			if tmparray[a] > 0 && numdeps != 0 {
				tmparray[a] = (tmparray[a] / numdeps) + 1
			}
		}
		copy(tmp, tmparray)
	}
	// Historical intermediate-knockout block is compiled out (#if 0 no-op).
	ntot: i32 = 0
	for a := 0; a < na; a += 1 {
		if tmp[a] > 0 { ntot += tmp[a] }
	}
	n := init_rng_xrandom(st, ntot)
	ntot = 0
	for a := 0; a < na; a += 1 {
		if tmp[a] > 0 {
			ntot += tmp[a]
			if ntot > n {
				s.advance_goal = i32(a)
				return
			}
		}
	}
}

econ_ai_pick_side_research :: proc(st: ^Init_State, side_slot: int) {
	na := len(st.advances.rows)
	if na == 0 || side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	if s.current_advance >= 0 && int(s.current_advance) < na { return }
	if s.advance_goal >= 0 && int(s.advance_goal) < na {
		if int(s.advance_goal) < len(s.research_precluded) && s.research_precluded[int(s.advance_goal)] != 0 {
			s.advance_goal = -1
		}
	}
	if !(s.advance_goal >= 0 && int(s.advance_goal) < na) {
		econ_ai_pick_side_research_goal(st, side_slot)
	}
	cycles, synopsis := econ_research_graph(st)
	defer {
		for row in synopsis { delete(row) }
		delete(synopsis)
	}
	if s.advance_goal >= 0 && int(s.advance_goal) < na {
		goal := int(s.advance_goal)
		for a := 0; a < na; a += 1 {
			if econ_side_can_research(st, side_slot, a) &&
				((cycles && a == goal) || econ_advance_leads_to_goal(st, side_slot, a, cycles, synopsis)) {
				s.current_advance = i32(a)
				return
			}
		}
		s.advance_goal = -1
	}
	for a := 0; a < na; a += 1 {
		if econ_side_can_research(st, side_slot, a) {
			s.current_advance = i32(a)
			return
		}
	}
}

econ_update_research_display :: proc(st: ^Init_State, side_slot: int) {
	if len(st.advances.rows) == 0 { return }
	if init_globals_get_int(st, "side-can-research") == 0 { return }
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	if st.sides[side_slot].current_advance == -3 {
		econ_ai_pick_side_research(st, side_slot)
	}
}

econ_apply_next_research_goal :: proc(st: ^Init_State, side_slot: int, from_a: int, totalweight: ^i32) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	na := len(st.advances.rows)
	ng, ok := itypes_get_lisp(&st.advances, i32(from_a), "ai-next-goal")
	defer ival_destroy(&ng)
	if !ok || ng.kind == .Nil { return }
	chosen := -1
	if ng.kind == .List {
		chosen = econ_choose_research_goal_from_list(st, ng, side_slot, totalweight)
	} else {
		ev := init_eval_val(st, ng)
		chosen = econ_research_goal_choice_to_id(st, ev)
		ival_destroy(&ev)
	}
	if chosen >= 0 && chosen < na {
		st.sides[side_slot].advance_goal = i32(chosen)
	}
}

econ_run_side_research :: proc(st: ^Init_State) {
	na := len(st.advances.rows)
	nm := len(st.materials.rows)
	if na == 0 { return }
	if init_globals_get_int(st, "side-can-research") == 0 { return }
	totalweight: i32 = 0
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if si == 0 &&
			(init_globals_get_int(st, "indepside-can-research") != 1 ||
			 init_globals_get_int(st, "indepside-has-treasury") != 1) {
			continue
		}
		if s.current_advance == -1 { continue } // NONATYPE
		if s.current_advance == -3 { // NOADVANCE
			if sc_side_has_ai(st, si) {
				// AI planning hooked by M11.
			} else if s.autoresearch {
				econ_ai_pick_side_research(st, si)
			}
			continue
		}
		a := int(s.current_advance)
		if a < 0 || a >= na { continue }
		maxrp: i64 = 2000000000
		for m := 0; m < nm; m += 1 {
			consump := i64(itable_get(st, "advance-consumption-per-rp", a, m))
			if consump > 0 {
				if !i_side_has_treasury(st, si, m) { return }
				rp := s.treasury[m] / consump
				if rp < maxrp { maxrp = rp }
			}
		}
		// Historical C calls run_error (fatal) when maxrp stayed at VARHI;
		// for non-fatal continuation clamp against the remaining RP below.
		need := i64(i_a_prop_int(st, a, "rp")) - i64(s.advances[a])
		if maxrp > need { maxrp = need }
		if maxrp > 0 {
			s.advances[a] += i32(maxrp)
			if i_side_advance_done(st, si, a) || i64(s.advances[a]) >= i64(i_a_prop_int(st, a, "rp")) {
				s.advances[a] = -2
				econ_update_canresearch_vector(st, si)
				econ_update_canbuild_vector(st, si)
				s.current_advance = -3
				if s.advance_goal == i32(a) {
					s.advance_goal = -1
					econ_apply_next_research_goal(st, si, a, &totalweight)
				}
				if sc_side_has_ai(st, si) {
					// AI planning hooked by M11.
				} else if s.autoresearch {
					econ_ai_pick_side_research(st, si)
				}
				if sc_side_has_display(st, si) {
					econ_update_research_display(st, si)
				}
			}
			for m := 0; m < nm; m += 1 {
				consump := i64(itable_get(st, "advance-consumption-per-rp", a, m))
				if consump > 0 { s.treasury[m] -= maxrp * consump }
			}
		}
	}
}
