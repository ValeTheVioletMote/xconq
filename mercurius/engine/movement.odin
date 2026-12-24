package engine

// M5 movement, occupancy, transport, terrain cost, and ZOC rules ported from
// kernel/move.c, kernel/unit.c, and the movement portions of kernel/task.c.
// All rule data comes from the parsed historical tables/modules; no coarse
// pathfinding or terrain shortcuts are used here.

MV_OVER_NOTHING :: i32(0)
MV_OVER_OWN     :: i32(1)
MV_OVER_BORDER  :: i32(2)
MV_OVER_ALL     :: i32(3)

MV_EITHERWAY      :: i32(0)
MV_LEFTTHENRIGHT  :: i32(1)
MV_RIGHTTHENLEFT  :: i32(2)
MV_LEFTONLY       :: i32(3)
MV_RIGHTONLY      :: i32(4)

mv_find_unit_dead_or_alive :: proc(st: ^Init_State, id: i32) -> int {
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.id == id { return i }
	}
	return -1
}

mv_angle_with :: proc(d1, d2: i32) -> i32 {
	a := ((d1 - d2 + 6) % 6 + 6) % 6
	b := ((d2 - d1 + 6) % 6 + 6) % 6
	return min(a, b)
}

mv_closest_dir :: proc(dx, dy: i32) -> i32 {
	for d := i32(0); d < NUMDIRS; d += 1 {
		if DIRX[d] == dx && DIRY[d] == dy { return d }
	}
	return -1
}

mv_max_zoc_range :: proc(st: ^Init_State) -> i32 {
	best: i32 = -1
	nu := len(st.units_def.rows)
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			r := itable_get(st, "zoc-range", u1, u2)
			if r > best { best = r }
		}
	}
	return best
}

mv_max_detonate_approach_range :: proc(st: ^Init_State) -> i32 {
	best: i32 = -1
	nu := len(st.units_def.rows)
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			r := itable_get(st, "detonate-on-approach-range", u1, u2)
			if r > best { best = r }
		}
	}
	return best
}

mv_any_tracking :: proc(st: ^Init_State) -> bool {
	nu := len(st.units_def.rows)
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "track-chance", u1, u2) > 0 { return true }
		}
	}
	return false
}

mv_any_people_side_changes :: proc(st: ^Init_State) -> bool {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	for u := 0; u < nu; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "people-surrender-chance", u, t) > 0 { return true }
		}
	}
	return false
}

mv_any_people_surrenders :: proc(st: ^Init_State, ut: int) -> bool {
	nt := len(st.terrain.rows)
	for t := 0; t < nt; t += 1 {
		if itable_get(st, "people-surrender-chance", ut, t) > 0 { return true }
	}
	return false
}

mv_type_survives_in_terrain :: proc(st: ^Init_State, u, t: int) -> bool {
	return i_ut_vanishes_on(st, u, t) == 0 && i_ut_wrecks_on(st, u, t) == 0
}

mv_damaged_value :: proc(st: ^Init_State, slot: int, effect: I_Val, maxval: i32) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	if effect.kind == .List {
		rslt: i32 = 0
		err := i_interpolate_in_list(u.hp, effect.list[:], &rslt)
		if err == 0 { return rslt }
	}
	_ = ut
	return 100
}

mv_number_member :: proc(x: i32, lis: I_Val) -> bool {
	if lis.kind != .List { return false }
	for v in lis.list {
		if n, ok := ival_as_num(v); ok && i32(n) == x { return true }
	}
	return false
}

mv_wind_value :: proc(st: ^Init_State, slot: int, angle, force: i32, effect: I_Val, maxval: i32) -> i32 {
	_ = st
	_ = slot
	if effect.kind == .List {
		for head in effect.list {
			if head.kind != .List || len(head.list) < 2 { continue }
			key := head.list[0]
			val := head.list[1]
			matches := false
			if n, ok := ival_as_num(key); ok && key.kind != .Type && i32(n) == angle {
				matches = true
			} else if key.kind == .Sym {
				matches = true
			} else if key.kind == .List && mv_number_member(angle, key) {
				matches = true
			}
			if !matches { continue }
			if n, ok := ival_as_num(val); ok && val.kind != .Type {
				return i32(n)
			}
			if val.kind == .List {
				rslt: i32 = 0
				if err := i_interpolate_in_list(force, val.list[:], &rslt); err == 0 {
					return rslt
				}
			}
			return maxval
		}
	}
	return maxval
}

mv_unit_speed :: proc(st: ^Init_State, slot: int, nx, ny: i32) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	u := &st.units[slot]
	if u.hp <= 0 { return 0 }
	ut := int(u.utype)
	speed := i32(i_u_prop_int(st, ut, "speed"))
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if i_hu_in_play(st, occ) && i_hu_completed(st, occ) {
			speed += itable_get(st, "occupant-adds-speed", ut, int(st.units[occ].utype))
		}
		occ = next
	}
	if u.hp < i32(i_u_prop_int(st, ut, "hp-max")) {
		eff := i_u_prop_lisp(st, ut, "speed-damage-effect")
		if eff.kind != .Nil {
			speed = mv_damaged_value(st, slot, eff, speed)
		}
		ival_destroy(&eff)
	}
	if st.winds_def {
		eff := i_u_prop_lisp(st, ut, "speed-wind-effect")
		if eff.kind != .Nil {
			dir := mv_closest_dir(nx - u.x, ny - u.y)
			if dir >= 0 {
				angle1 := mv_angle_with(dir, i_wind_dir_at(st, u.x, u.y))
				wv1 := mv_wind_value(st, slot, angle1, i_wind_force_at(st, u.x, u.y), eff, 10000)
				angle2 := mv_angle_with(dir, i_wind_dir_at(st, nx, ny))
				wv2 := mv_wind_value(st, slot, angle2, i_wind_force_at(st, nx, ny), eff, 10000)
				speed = (speed * ((wv1 + wv2) / 2)) / 100
			}
		}
		ival_destroy(&eff)
	}
	if u.occupant >= 0 {
		totocceff: i32 = 100
		totoccdenom: i32 = 100
		occ = int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			if i_hu_in_play(st, occ) && i_hu_completed(st, occ) {
				occeff := itable_get(st, "occupant-multiplies-speed", ut, int(st.units[occ].utype))
				if occeff != 100 {
					totocceff *= occeff
					totoccdenom *= 100
				}
			}
			occ = next
		}
		speed = (speed * totocceff) / totoccdenom
	}
	speed = max(speed, i32(i_u_prop_int(st, ut, "speed-min")))
	speed = min(speed, i32(i_u_prop_int(st, ut, "speed-max")))
	return speed
}

mv_unit_trusts_unit :: proc(st: ^Init_State, u1, u2: int) -> bool {
	a := &st.units[u1]; b := &st.units[u2]
	return int(a.side) == int(b.side) || i_trusted_side(st, int(a.side), int(b.side))
}

mv_can_occupy_transport :: proc(st: ^Init_State, u_type: int, transport_slot: int) -> bool {
	return i_can_occupy_transport(st, u_type, transport_slot)
}

mv_type_can_occupy_empty_type :: proc(st: ^Init_State, u0, u2: int) -> bool {
	return i_type_can_occupy_empty_type(st, u0, u2)
}

mv_type_max_speed :: proc(st: ^Init_State, u: int) -> i32 {
	return i_type_max_speed(st, u)
}

mv_has_enough_mp :: proc(st: ^Init_State, actor_slot, mover_slot: int, mp: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || mover_slot < 0 || mover_slot >= len(st.units) {
		return false
	}
	if !i_can_be_actor(st, actor_slot) { return false }
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	if !actor.act_present { return false }
	speed := mv_unit_speed(st, mover_slot, mover.x, mover.y)
	return ((actor.acp * speed) / 100 + i32(i_u_prop_int(st, int(mover.utype), "free-mp"))) >= mp
}

mv_can_have_enough_mp :: proc(st: ^Init_State, actor_slot, mover_slot: int, mp: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) || mover_slot < 0 || mover_slot >= len(st.units) {
		return false
	}
	if !i_can_be_actor(st, actor_slot) { return false }
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	at := int(actor.utype)
	mt := int(mover.utype)
	base_acp := i32(i_u_prop_int(st, at, "acp-per-turn"))
	umax := i32(i_u_prop_int(st, at, "acp-max"))
	maxacp := umax if umax > 0 else base_acp
	if umax <= 0 { maxacp = i_new_acp_for_turn(st, actor_slot) }
	minacp := i32(i_u_prop_int(st, at, "acp-min"))
	speed := mv_unit_speed(st, mover_slot, mover.x, mover.y)
	free_mp := i32(i_u_prop_int(st, mt, "free-mp"))
	return (((maxacp - minacp) * speed) / 100 + free_mp) >= mp
}

mv_could_move :: proc(st: ^Init_State, actor_type, mover_type: int) -> bool {
	if i_u_prop_int(st, actor_type, "acp-independent") != 0 { return false }
	if i_u_prop_int(st, mover_type, "acp-to-move") <= 0 { return false }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		to_move := itable_get(st, "material-to-move", mover_type, m)
		if to_move > 0 {
			stor := itable_get(st, "unit-storage-x", mover_type, m)
			if stor == 0 {
				if itable_get(st, "takes-from-treasury", mover_type, m) == 0 { return false }
			} else if stor < to_move {
				return false
			}
		}
		cons := itable_get(st, "consumption-per-move", mover_type, m)
		if cons > 0 {
			stor := itable_get(st, "unit-storage-x", mover_type, m)
			if stor == 0 {
				if itable_get(st, "takes-from-treasury", mover_type, m) == 0 { return false }
			} else if stor < cons {
				return false
			}
		}
	}
	return true
}

mv_can_move :: proc(st: ^Init_State, actor_slot, mover_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) { return RESULT_ERROR }
	if !i_hu_in_play(st, mover_slot) { return RESULT_ERROR }
	mover := &st.units[mover_slot]
	actor := &st.units[actor_slot]
	u2 := int(mover.utype)
	if !mv_could_move(st, int(actor.utype), u2) { return RESULT_CANNOT_DO }
	if !actor.act_present { return RESULT_CANNOT_DO }
	acp := i32(i_u_prop_int(st, u2, "acp-to-move"))
	if !action_can_have_enough_acp(st, actor_slot, max(i32(0), acp)) { return RESULT_CANNOT_DO }
	if !action_has_enough_acp(st, actor_slot, max(i32(0), acp)) { return RESULT_NO_ACP }
	if !ph_has_supply_to_act(st, mover_slot) { return RESULT_NO_MATERIAL }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if mover.supply[m] < i64(itable_get(st, "material-to-move", u2, m)) {
			return RESULT_NO_MATERIAL
		}
		if mover.supply[m] < i64(itable_get(st, "consumption-per-move", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

mv_can_move_via_conn :: proc(st: ^Init_State, unit_slot: int, nx, ny: i32) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := &st.units[unit_slot]
	dir := mv_closest_dir(nx - u.x, ny - u.y)
	if dir < 0 { return false }
	nt := len(st.terrain.rows)
	for c := 0; c < nt; c += 1 {
		if !i_t_is_connection(st, c) { continue }
		if !i_aux_defined(st, c) { continue }
		if dir >= 0 && i_connection_at(st, u.x, u.y, dir, c) &&
			i_ut_vanishes_on(st, int(u.utype), c) == 0 &&
			i_ut_wrecks_on(st, int(u.utype), c) == 0 {
			return true
		}
	}
	return false
}

mv_border_slide_possible :: proc(st: ^Init_State, u_type: int, ox, oy, nx, ny: i32) -> bool {
	dx := nx - ox
	dy := ny - oy
	dir: i32 = -1
	if dx == -2 && dy == 1 {
		dir = 5 // NORTHWEST
	} else if dx == -1 {
		if dy == -1 { dir = 4 } else if dy == 2 { dir = 0 } else { return false }
	} else if dx == 1 {
		if dy == -2 { dir = 2 } else if dy == 1 { dir = 1 } else { return false }
	} else if dx == 2 && dy == -1 {
		dir = 2 // SOUTHEAST
	} else {
		return false
	}
	bdir := i_dleft(i_dleft(dir))
	bx, by, ok := i_point_in_dir(st, ox, oy, dir)
	_ = ok
	nt := len(st.terrain.rows)
	for b := 0; b < nt; b += 1 {
		if !i_t_is_border(st, b) { continue }
		if i_aux_defined(st, b) && i_border_at(st, bx, by, bdir, b) &&
			i_utable_compat(st, "mp-to-traverse", u_type, b) >= 0 {
			return true
		}
	}
	return false
}

i_utable_compat :: proc(st: ^Init_State, name: string, u: int, t: int) -> i32 {
	return itable_get(st, name, u, t)
}

mv_in_blocking_zoc :: proc(st: ^Init_State, unit_slot: int, x, y, z: i32) -> bool {
	_ = z
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	unit := &st.units[unit_slot]
	u := int(unit.utype)
	maxr := mv_max_zoc_range(st)
	if maxr < 0 { return false }
	t := int(i_terrain_at(st, x, y))
	// Same-cell blockers.
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := int(st.units[cur].utype)
		range := mv_zoc_range(st, cur, u)
		if range >= 0 && i_hu_in_play(st, cur) && i_hu_completed(st, cur) &&
			!i_trusted_side(st, int(unit.side), int(st.units[cur].side)) &&
			itable_get(st, "mp-to-enter-own", u, u2) < 0 &&
			itable_get(st, "zoc-into-terrain", u2, t) != 0 &&
			itable_get(st, "zoc-from-terrain-effect", u2, t) > 0 {
			return true
		}
		cur = next
	}
	if maxr >= 1 {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_point_in_dir(st, x, y, dir)
			if !ok { continue }
			t1 := int(i_terrain_at(st, x1, y1))
			cur = i_stack_at(st, x1, y1)
			for cur >= 0 {
				next := int(st.units[cur].nexthere)
				u2 := int(st.units[cur].utype)
				range := mv_zoc_range(st, cur, u)
				active := i_hu_in_play(st, cur) && i_hu_completed(st, cur)
				if range >= 1 && active &&
					!i_trusted_side(st, int(unit.side), int(st.units[cur].side)) &&
					itable_get(st, "mp-to-enter-zoc", u, u2) < 0 &&
					itable_get(st, "zoc-into-terrain", u2, t) != 0 &&
					itable_get(st, "zoc-from-terrain-effect", u2, t1) > 0 {
					return true
				}
				if range >= 1 && active &&
					!i_trusted_side(st, int(unit.side), int(st.units[cur].side)) &&
					itable_get(st, "mp-to-traverse-zoc", u, u2) < 0 &&
					i_distance(st, unit.x, unit.y, x1, y1) <= range &&
					itable_get(st, "zoc-into-terrain", u2, t) != 0 &&
					itable_get(st, "zoc-from-terrain-effect", u2, t1) > 0 &&
					!mv_any_friendly_at(st, unit_slot, x, y) {
					return true
				}
				cur = next
			}
		}
	}
	if maxr >= 2 {
		dist := min(maxr, st.area.maxdim)
		y1b := y - dist
		y2b := y + dist
		y0 := (y1b + y2b) / 2 // y (kept separate for clarity)
		_ = y0
		yy := y1b
		for yy <= y2b {
			if i_between(1, yy, st.area.height - 2) {
				x1b := x - (yy < y ? (yy - y1b) : dist)
				x2b := x + (yy > y ? (y2b - yy) : dist)
				xx := x1b
				for xx <= x2b {
					if i_in_area(st, xx, yy) && i_distance(st, xx, yy, x, y) >= 2 {
						wx := i_wrapx(st, xx)
						cur = i_stack_at(st, wx, yy)
						for cur >= 0 {
							next := int(st.units[cur].nexthere)
							u2 := int(st.units[cur].utype)
							range := mv_zoc_range(st, cur, u)
							if range >= i_distance(st, wx, yy, unit.x, unit.y) &&
								i_hu_in_play(st, cur) && i_hu_completed(st, cur) &&
								!i_trusted_side(st, int(unit.side), int(st.units[cur].side)) &&
								itable_get(st, "mp-to-enter-zoc", u, u2) < 0 &&
								itable_get(st, "zoc-into-terrain", u2, int(i_terrain_at(st, unit.x, unit.y))) != 0 &&
								itable_get(st, "zoc-from-terrain-effect", u2, int(i_terrain_at(st, wx, yy))) > 0 {
								return true
							}
							cur = next
						}
					}
					xx += 1
				}
			}
			yy += 1
		}
	}
	return false
}

mv_any_friendly_at :: proc(st: ^Init_State, unit_slot: int, x, y: i32) -> bool {
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if mv_unit_trusts_unit(st, unit_slot, cur) { return true }
		cur = next
	}
	return false
}

mv_zoc_range :: proc(st: ^Init_State, source_slot: int, target_type: int) -> i32 {
	if source_slot < 0 || source_slot >= len(st.units) { return 0 }
	src := &st.units[source_slot]
	ut := int(src.utype)
	r := itable_get(st, "zoc-range", ut, target_type)
	though := i_terrain_at(st, src.x, src.y)
	effect := itable_get(st, "zoc-from-terrain-effect", ut, int(though))
	return (r * effect) / 100
}

mv_total_move_cost :: proc(st: ^Init_State, u: int, u2: int, x1, y1, z1, x2, y2, z2: i32) -> i32 {
	_ = z1
	_ = z2
	dist := i_distance(st, x1, y1, x2, y2)
	if dist == 0 {
		if z2 != z1 { return 1 }
		return 0
	} else if dist > 1 {
		return dist
	}
	cost: i32 = 0
	ferry: i32 = 0
	if u2 != -1 {
		cost += itable_get(st, "mp-to-leave-unit", u, u2)
		ferry = itable_get(st, "ferry-on-departure", u2, u)
	}
	if ferry < MV_OVER_OWN {
		cost += itable_get(st, "mp-to-leave-terrain", u, int(i_terrain_at(st, x1, y1)))
		nt := len(st.terrain.rows)
		for c := 0; c < nt; c += 1 {
			if i_t_is_coating(st, c) && i_aux_defined(st, c) && i_aux_at(st, x1, y1, c) > 0 {
				cost += itable_get(st, "mp-to-leave-terrain", u, c)
			}
		}
	}
	if ferry < MV_OVER_BORDER {
		dir := mv_closest_dir(x2 - x1, y2 - y1)
		if dir >= 0 {
			nt := len(st.terrain.rows)
			for b := 0; b < nt; b += 1 {
				if !i_t_is_border(st, b) { continue }
				if i_aux_defined(st, b) && i_border_at(st, x1, y1, dir, b) {
					cost += itable_get(st, "mp-to-enter-terrain", u, b)
				}
			}
		}
	}
	if ferry < MV_OVER_ALL {
		cost += itable_get(st, "mp-to-enter-terrain", u, int(i_terrain_at(st, x2, y2)))
		nt := len(st.terrain.rows)
		for c := 0; c < nt; c += 1 {
			if i_t_is_coating(st, c) && i_aux_defined(st, c) && i_aux_at(st, x2, y2, c) > 0 {
				cost += itable_get(st, "mp-to-enter-terrain", u, c)
			}
		}
	}
	nt := len(st.terrain.rows)
	dir := mv_closest_dir(x2 - x1, y2 - y1)
	if dir >= 0 {
		for c := 0; c < nt; c += 1 {
			if !i_t_is_connection(st, c) || !i_aux_defined(st, c) { continue }
			if i_connection_at(st, x1, y1, dir, c) {
				trav := itable_get(st, "mp-to-traverse", u, c)
				if trav >= 0 {
					conn := itable_get(st, "mp-to-enter-terrain", u, c) + trav +
						itable_get(st, "mp-to-leave-terrain", u, c)
					if conn < cost { cost = conn }
				}
			}
		}
	}
	if !i_inside_area(st, x2, y2) {
		cost += itable_get(st, "mp-to-leave-world", u, 0)
	}
	if cost < 1 { cost = 1 }
	return cost
}

mv_total_entry_cost :: proc(st: ^Init_State, u1, u3: int, x1, y1, z1: i32, u2: int, x2, y2, z2: i32) -> i32 {
	_ = z1
	_ = z2
	cost: i32 = 0
	ferryout: i32 = MV_OVER_NOTHING
	ferryin := itable_get(st, "ferry-on-entry", u2, u1)
	dir := mv_closest_dir(x2 - x1, y2 - y1)
	if u3 != -1 {
		cost += itable_get(st, "mp-to-leave-unit", u1, u3)
		ferryout = itable_get(st, "ferry-on-departure", u3, u1)
	}
	if ferryout < MV_OVER_OWN && ferryin < MV_OVER_ALL && dir >= 0 {
		cost += itable_get(st, "mp-to-leave-terrain", u1, int(i_terrain_at(st, x1, y1)))
	}
	if ferryout < MV_OVER_BORDER && ferryin < MV_OVER_BORDER && dir >= 0 {
		nt := len(st.terrain.rows)
		for b := 0; b < nt; b += 1 {
			if !i_t_is_border(st, b) { continue }
			if i_aux_defined(st, b) && i_border_at(st, x1, y1, dir, b) {
				cost += itable_get(st, "mp-to-enter-terrain", u1, b)
			}
		}
	}
	if ferryout < MV_OVER_ALL && ferryin < MV_OVER_OWN {
		cost += itable_get(st, "mp-to-enter-terrain", u1, int(i_terrain_at(st, x2, y2)))
	}
	nt := len(st.terrain.rows)
	if dir >= 0 {
		for c := 0; c < nt; c += 1 {
			if !i_t_is_connection(st, c) || !i_aux_defined(st, c) { continue }
			if i_connection_at(st, x1, y1, dir, c) {
				trav := itable_get(st, "mp-to-traverse", u1, c)
				if trav >= 0 {
					conn := itable_get(st, "mp-to-enter-terrain", u1, c) + trav +
						itable_get(st, "mp-to-leave-terrain", u1, c)
					if conn < cost { cost = conn }
				}
			}
		}
	}
	cost += itable_get(st, "mp-to-enter-unit", u1, u2)
	if cost < 1 { cost = 1 }
	return cost
}

mv_zoc_cost_update :: proc(st: ^Init_State, mover_slot: int, ox, oy, x, y: i32, mpcost: ^i32) {
	mover := &st.units[mover_slot]
	u := int(mover.utype)
	x0 := mover.x
	y0 := mover.y
	dist := i_distance(st, x0, y0, x, y)
	odist := i_distance(st, ox, oy, x, y)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2slot := cur
		if i_hu_in_play(st, u2slot) && i_hu_completed(st, u2slot) {
			u2 := int(st.units[u2slot].utype)
			range := mv_zoc_range(st, u2slot, u)
			if dist <= range {
				if odist <= range {
					if !i_trusted_side(st, int(mover.side), int(st.units[u2slot].side)) &&
						itable_get(st, "zoc-into-terrain", u2, int(i_terrain_at(st, x0, y0))) != 0 {
						cost := itable_get(st, "mp-to-traverse-zoc", u, u2)
						if cost > mpcost^ { mpcost^ = cost }
					}
				} else {
					if !i_trusted_side(st, int(mover.side), int(st.units[u2slot].side)) &&
						itable_get(st, "zoc-into-terrain", u2, int(i_terrain_at(st, x0, y0))) != 0 {
						cost := itable_get(st, "mp-to-enter-zoc", u, u2)
						if cost > mpcost^ { mpcost^ = cost }
					}
				}
			} else if odist <= range {
				if !i_trusted_side(st, int(mover.side), int(st.units[u2slot].side)) &&
					itable_get(st, "zoc-into-terrain", u2, int(i_terrain_at(st, x0, y0))) != 0 {
					cost := itable_get(st, "mp-to-leave-zoc", u, u2)
					if cost > mpcost^ { mpcost^ = cost }
				}
			}
		}
		cur = next
	}
}

mv_zoc_move_cost :: proc(st: ^Init_State, mover_slot: int, ox, oy, oz: i32) -> i32 {
	_ = oz
	if mover_slot < 0 || mover_slot >= len(st.units) { return 0 }
	unit := &st.units[mover_slot]
	maxr := mv_max_zoc_range(st)
	if maxr < 0 { return 0 }
	if !i_hu_in_play(st, mover_slot) { return 0 }
	mpcost: i32 = 0
	x := unit.x
	y := unit.y
	u := int(unit.utype)
	t1 := int(i_terrain_at(st, ox, oy))
	t2 := int(i_terrain_at(st, x, y))
	if maxr == 0 || maxr == 1 {
		cur := i_stack_at(st, ox, oy)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			u2slot := cur
			if i_hu_in_play(st, u2slot) && i_hu_completed(st, u2slot) {
				u2 := int(st.units[u2slot].utype)
				range := mv_zoc_range(st, u2slot, u)
				if int(st.units[u2slot].side) != int(unit.side) && range >= 0 &&
					itable_get(st, "zoc-into-terrain", u2, t1) != 0 {
					c := itable_get(st, "mp-to-leave-zoc", u, u2)
					if c > mpcost { mpcost = c }
				}
			}
			cur = next
		}
		cur = i_stack_at(st, x, y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			u2slot := cur
			if i_hu_in_play(st, u2slot) && i_hu_completed(st, u2slot) {
				u2 := int(st.units[u2slot].utype)
				range := mv_zoc_range(st, u2slot, u)
				if int(st.units[u2slot].side) != int(unit.side) && range >= 0 &&
					itable_get(st, "zoc-into-terrain", u2, t2) != 0 {
					c := itable_get(st, "mp-to-enter-zoc", u, u2)
					if c > mpcost { mpcost = c }
				}
			}
			cur = next
		}
	}
	if maxr > 0 {
		if maxr == 1 {
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				x1, y1, ok := i_point_in_dir(st, ox, oy, dir)
				if !ok { continue }
				cur := i_stack_at(st, x1, y1)
				for cur >= 0 {
					next := int(st.units[cur].nexthere)
					u2slot := cur
					// Historical code uses in_play (not is_active) here.
					if i_hu_in_play(st, u2slot) {
						u2 := int(st.units[u2slot].utype)
						range := mv_zoc_range(st, u2slot, u)
						if int(st.units[u2slot].side) != int(unit.side) && range >= 1 &&
							itable_get(st, "zoc-into-terrain", u2, t1) != 0 {
							c := itable_get(st, "mp-to-leave-zoc", u, u2)
							if c > mpcost { mpcost = c }
						}
					}
					cur = next
				}
			}
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				x1, y1, ok := i_point_in_dir(st, x, y, dir)
				if !ok { continue }
				cur := i_stack_at(st, x1, y1)
				for cur >= 0 {
					next := int(st.units[cur].nexthere)
					u2slot := cur
					if i_hu_in_play(st, u2slot) && i_hu_completed(st, u2slot) {
						u2 := int(st.units[u2slot].utype)
						range := mv_zoc_range(st, u2slot, u)
						if int(st.units[u2slot].side) != int(unit.side) && range >= 1 &&
							itable_get(st, "zoc-into-terrain", u2, t2) != 0 {
							c := itable_get(st, "mp-to-enter-zoc", u, u2)
							if c > mpcost { mpcost = c }
						}
					}
					cur = next
				}
			}
		} else {
			distmax := maxr + i_distance(st, ox, oy, x, y)
			dist := min(distmax, st.area.maxdim)
			y1b := oy - dist
			y2b := oy + dist
			yy := y1b
			for yy <= y2b {
				if i_between(1, yy, st.area.height - 2) {
					x1b := ox - (yy < oy ? (yy - y1b) : dist)
					x2b := ox + (yy > oy ? (y2b - yy) : dist)
					xx := x1b
					for xx <= x2b {
						if i_in_area(st, xx, yy) {
							wx := i_wrapx(st, xx)
							mv_zoc_cost_update(st, mover_slot, ox, oy, wx, yy, &mpcost)
						}
						xx += 1
					}
				}
				yy += 1
			}
		}
	}
	return mpcost
}

mv_choose_move_dirs :: proc(
	st: ^Init_State,
	slot: int,
	tx, ty: i32,
	shortest: bool,
	use_plausible: bool,
	use_sort: bool,
	dirs: []i32,
) -> int {
	unit := &st.units[slot]
	dist := i_distance(st, unit.x, unit.y, tx, ty)
	dx := tx - unit.x
	dy := ty - unit.y
	if st.area.xwrap {
		dxa := (tx + st.area.width) - unit.x
		if abs(dx) > abs(dxa) { dx = dxa }
		dxa = (tx - st.area.width) - unit.x
		if abs(dx) > abs(dxa) { dx = dxa }
	}
	if dx == 0 && dy == 0 { return -1 }
	axis: i32 = -1
	hextant: i32 = -1
	if dx == 0 {
		axis = 0 if dy > 0 else 3
	} else if dy == 0 {
		axis = 1 if dx > 0 else 4
	} else if dx == -dy {
		axis = 5 if dy > 0 else 2
	} else if dx > 0 {
		if dy > 0 { hextant = 1 }
		else if abs(dx) > abs(dy) { hextant = 2 } else { hextant = 3 }
	} else {
		if dy < 0 { hextant = 4 }
		else if abs(dx) > abs(dy) { hextant = 5 } else { hextant = 0 }
	}
	numdirs := 0
	d1: i32 = -1
	d2: i32 = -1
	if axis >= 0 {
		d1 = axis
		d2 = axis
		if !use_plausible || mv_plausible_move_dir(st, slot, d1) {
			dirs[numdirs] = d1; numdirs += 1
		}
	}
	if hextant >= 0 {
		d1 = i_dleft(hextant)
		d2 = hextant
		if !use_plausible || mv_plausible_move_dir(st, slot, d1) {
			dirs[numdirs] = d1; numdirs += 1
		}
		if !use_plausible || mv_plausible_move_dir(st, slot, d2) {
			dirs[numdirs] = d2; numdirs += 1
		}
	}
	if numdirs > 1 && use_sort {
		mv_sort_directions(st, slot, dirs, numdirs)
	}
	if dist > 1 && !shortest {
		shortestnumdirs := numdirs
		d3 := i_dleft(d1)
		d4 := i_dright(d2)
		if !use_plausible || mv_plausible_move_dir(st, slot, d3) {
			dirs[numdirs] = d3; numdirs += 1
		}
		if !use_plausible || mv_plausible_move_dir(st, slot, d4) {
			dirs[numdirs] = d4; numdirs += 1
		}
		if numdirs > shortestnumdirs + 1 && use_sort {
			mv_sort_directions(st, slot, dirs[shortestnumdirs:numdirs], numdirs - shortestnumdirs)
		}
	}
	return numdirs
}

mv_plausible_move_dir :: proc(st: ^Init_State, slot: int, dir: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	unit := &st.units[slot]
	u := int(unit.utype)
	ux := unit.x
	uy := unit.y
	nx, ny, _ := i_point_in_dir(st, ux, uy, dir)
	if i_stack_at(st, nx, ny) >= 0 { return true }
	t := int(i_terrain_at(st, nx, ny))
	if (i_ut_vanishes_on(st, u, t) != 0 || i_ut_wrecks_on(st, u, t) != 0) &&
		!mv_can_move_via_conn(st, slot, nx, ny) {
		return false
	}
	speed := mv_unit_speed(st, slot, nx, ny)
	newacp := i_new_acp_for_turn(st, slot)
	if itable_get(st, "mp-to-enter-terrain", u, t) <= (newacp * speed) / 100 {
		return true
	}
	u2 := int(st.units[unit.transport_id].utype) if int(unit.transport_id) >= 0 && int(unit.transport_id) < len(st.units) else -1
	totcost := mv_total_move_cost(st, u, u2, ux, uy, 0, nx, ny, 0)
	maxprop := i32(i_u_prop_int(st, u, "acp-max"))
	base := maxprop if maxprop > 0 else newacp
	maxmpavail := ((base - i32(i_u_prop_int(st, u, "acp-min"))) * speed) / 100 +
		i32(i_u_prop_int(st, u, "free-mp"))
	if maxmpavail >= totcost { return true }
	nt := len(st.terrain.rows)
	for c := 0; c < nt; c += 1 {
		if !i_t_is_connection(st, c) || !i_aux_defined(st, c) { continue }
		if i_connection_at(st, ux, uy, dir, c) {
			cost := itable_get(st, "mp-to-traverse", u, c)
			if cost >= 0 {
				if itable_get(st, "mp-to-enter-terrain", u, c) + cost +
					itable_get(st, "mp-to-leave-terrain", u, c) <= (newacp * speed) / 100 {
					return true
				}
			}
		}
	}
	return false
}

mv_compare_directions :: proc(
	st: ^Init_State,
	slot: int,
	xs: []i32,
	ys: []i32,
	terrs: []i32,
	i0, i1: int,
	any_people_surrenders: bool,
) -> i32 {
	unit := &st.units[slot]
	u := int(unit.utype)
	u2 := -1
	if int(unit.transport_id) >= 0 && int(unit.transport_id) < len(st.units) {
		u2 = int(st.units[unit.transport_id].utype)
	}
	t0 := int(terrs[i0])
	t1 := int(terrs[i1])
	cost0 := mv_total_move_cost(st, u, u2, unit.x, unit.y, 0, xs[i0], ys[i0], 0)
	cost1 := mv_total_move_cost(st, u, u2, unit.x, unit.y, 0, xs[i1], ys[i1], 0)
	if cost0 != cost1 { return cost0 - cost1 }
	p := itable_get(st, "productivity", u, t1) - itable_get(st, "productivity", u, t0)
	if p != 0 { return p }
	l := itable_get(st, "mp-to-leave-terrain", u, t1) - itable_get(st, "mp-to-leave-terrain", u, t0)
	if l != 0 { return l }
	a := itable_get(st, "accident-hit-chance", u, t1) - itable_get(st, "accident-hit-chance", u, t0)
	if a != 0 { return a }
	v := itable_get(st, "visibility", u, t1) - itable_get(st, "visibility", u, t0)
	if v != 0 { return v }
	ps0: i32 = 0
	ps1: i32 = 0
	if any_people_surrenders && st.people_def {
		s := st.sides[int(unit.side)].id if int(unit.side) >= 0 && int(unit.side) < len(st.sides) else 0
		ps0 = i32(i_people_side_at(st, xs[i0], ys[i0]))
		ps1 = i32(i_people_side_at(st, xs[i1], ys[i1]))
		surr0 := itable_get(st, "people-surrender-chance", u, t0) * (1 if (ps0 != i32(NOBODY) && s != ps0) else 0)
		surr1 := itable_get(st, "people-surrender-chance", u, t1) * (1 if (ps1 != i32(NOBODY) && s != ps1) else 0)
		if surr0 != surr1 { return i32(surr1 - surr0) }
	}
	if st.control_def {
		s := st.sides[int(unit.side)].id if int(unit.side) >= 0 && int(unit.side) < len(st.sides) else 0
		_ = s
		// Upstream reuses ps0/ps1 here even when people layers are absent.
		surr0 := 1 if (ps0 != i32(NOBODY) && s != ps0) else 0
		surr1 := 1 if (ps1 != i32(NOBODY) && s != ps1) else 0
		if surr0 != surr1 { return i32(surr1 - surr0) }
	}
	return 0
}

mv_sort_directions :: proc(st: ^Init_State, slot: int, dirs: []i32, numdirs: int) {
	unit := &st.units[slot]
	nt := len(st.units_def.rows)
	_ = nt
	xs: [8]i32
	ys: [8]i32
	terrs: [8]i32
	any_ps := mv_any_people_surrenders(st, int(unit.utype))
	for i := 0; i < numdirs; i += 1 {
		x1, y1, _ := i_point_in_dir(st, unit.x, unit.y, dirs[i])
		xs[i] = x1
		ys[i] = y1
		terrs[i] = i32(i_terrain_at(st, x1, y1))
	}
	if numdirs == 2 {
		cmp := mv_compare_directions(st, slot, xs[:], ys[:], terrs[:], 0, 1, any_ps)
		if cmp > 0 || (cmp == 0 && init_rng_flip_coin(st)) {
			tmp := dirs[0]; dirs[0] = dirs[1]; dirs[1] = tmp
		}
	} else if numdirs > 2 {
		// Stable insertion sort matching glibc qsort's stable merge behavior.
		for i := 1; i < numdirs; i += 1 {
			j := i
			for j > 0 {
				cmp := mv_compare_directions(st, slot, xs[:], ys[:], terrs[:], j - 1, j, any_ps)
				if cmp <= 0 { break }
				tmpx := xs[j]; xs[j] = xs[j-1]; xs[j-1] = tmpx
				tmpy := ys[j]; ys[j] = ys[j-1]; ys[j-1] = tmpy
				tmpt := terrs[j]; terrs[j] = terrs[j-1]; terrs[j-1] = tmpt
				tmpd := dirs[j]; dirs[j] = dirs[j-1]; dirs[j-1] = tmpd
				j -= 1
			}
		}
		if mv_compare_directions(st, slot, xs[:], ys[:], terrs[:], 0, 1, any_ps) == 0 &&
			init_rng_flip_coin(st) {
			tmp := dirs[0]; dirs[0] = dirs[1]; dirs[1] = tmp
		}
	}
}

mv_change_cell_aux_rec :: proc(st: ^Init_State, slot: int, x0, y0, x, y: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	u.prevx = x0
	u.prevy = y0
	// set_unit_position semantics.
	u.x = x
	u.y = y
	if u.z != 0 && (u.z & 1) == 0 {
		ut := int(u.utype)
		t := int(i_terrain_at(st, x, y))
		tmpz := u.z / 2
		tmpz = min(tmpz, i32(itable_get(st, "altitude-max", ut, t)))
		tmpz = max(tmpz, i32(itable_get(st, "altitude-min", ut, t)))
		u.z = tmpz * 2
	}
	if st.view_sim.active {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), x0, y0, x, y)
	}
	// vision range 0 glimpses adjacent terrain.
	if i_u_prop_int(st, int(u.utype), "vision-range") == 0 && int(u.transport_id) < 0 &&
		st.view_sim.active && !st.view_sim.see_all && !st.view_sim.terrain_seen && int(u.side) >= 0 &&
		int(u.side) < len(st.sides) {
		side_idx := int(u.side)
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
			if ok && i_terrain_view_val(st, side_idx, x1, y1) == 0 {
				i_set_tview_val(st, &st.view_sim, side_idx, x1, y1, i_terrain_at(st, x1, y1) + 1)
			}
		}
	}
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		mv_change_cell_aux_rec(st, occ, x0, y0, x, y)
		occ = next
	}
}

mv_change_cell :: proc(st: ^Init_State, slot: int, x, y: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !i_inside_area(st, x, y) { return false }
	if !i_type_can_occupy_cell(st, int(u.utype), x, y) { return false }
	ux := u.x
	uy := u.y
	tr := int(u.transport_id)
	if tr >= 0 {
		i_unlink_occupant(st, slot)
	} else {
		i_remove_from_cell_stack(st, slot, ux, uy)
	}
	i_add_unit_to_cell_stack(st, slot, x, y)
	mv_change_cell_aux_rec(st, slot, ux, uy, x, y)
	if st.view_sim.active {
		i_sim_all_see_leave(st, &st.view_sim, slot, ux, uy, tr < 0)
		i_sim_all_see_occupy(st, &st.view_sim, slot, x, y, true)
	}
	return true
}

mv_free_used_cells :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	reach := u.reach
	ux := u.x
	uy := u.y
	if st.users_def && reach >= 0 {
		x1: i32 = ux - reach
		for x1 <= ux + reach {
			y1 := max(uy - reach, uy - reach + ux - x1)
			yend := min(uy + reach, uy + reach + ux - x1)
			for y1 <= yend {
				if i_inside_area(st, x1, y1) && i_user_at(st, x1, y1) == u.id {
					i_set_user_at(st, x1, y1, 0)
				}
				y1 += 1
			}
			x1 += 1
		}
	}
	u.usedcells = 0
}

mv_maybe_lose_track :: proc(st: ^Init_State, slot: int, nx, ny: i32) {
	u := &st.units[slot]
	ut := int(u.utype)
	chance := itable_get(st, "lose-track-chance", ut, int(i_terrain_at(st, nx, ny)))
	if chance <= 0 { return }
	for si := 0; si < len(st.sides); si += 1 {
		if i_sim_side_tracking_unit(st, si, slot) && init_rng_xrandom(st, 10000) < chance {
			// Historical source calls remove_side_from_set without assigning;
			// preserve the bug and its RNG consumption.
		}
	}
}

mv_maybe_track :: proc(st: ^Init_State, slot: int) {
	if !mv_any_tracking(st) { return }
	u := &st.units[slot]
	x0 := u.x
	y0 := u.y
	ut := int(u.utype)
	cur := i_stack_at(st, x0, y0)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := &st.units[cur]
		if cur != slot && i_hu_in_play(st, cur) && int(u2.side) != int(u.side) && int(u2.side) >= 0 && int(u2.side) < len(st.sides) {
			chance := itable_get(st, "track-chance", int(u2.utype), ut)
			if init_rng_xrandom(st, 10000) < chance {
				// Historical no-assignment bug preserved.
			}
		}
		cur = next
	}
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, x0, y0, dir)
		if !ok { continue }
		cur = i_stack_at(st, x1, y1)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			u2 := &st.units[cur]
			if cur != slot && i_hu_in_play(st, cur) && int(u2.side) != int(u.side) && int(u2.side) >= 0 && int(u2.side) < len(st.sides) {
				chance := itable_get(st, "track-chance", int(u2.utype), ut)
				if init_rng_xrandom(st, 10000) < chance {
					// Historical no-assignment bug preserved.
				}
			}
			cur = next
		}
	}
}

mv_people_surrender_chance :: proc(st: ^Init_State, ut: int, x, y: i32) -> i32 {
	chance := itable_get(st, "people-surrender-chance", ut, int(i_terrain_at(st, x, y)))
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if i_m_prop_int(st, m, "people") > 0 && i_material_cell_defined(st, m) {
			peop := i_material_at(st, x, y, m)
			if peop > 0 {
				chance = (chance * itable_get(st, "people-surrender-effect", ut, m)) / 100
			}
		}
	}
	return chance
}

mv_change_people_side_around :: proc(st: ^Init_State, x, y: i32, ut: int, side_slot: int) {
	if !st.people_def { return }
	pop := i_people_side_at(st, x, y)
	if int(pop) == int(NOBODY) { return }
	sid := st.sides[side_slot].id if side_slot >= 0 && side_slot < len(st.sides) else 0
	if int(pop) == int(sid) { return }
	oldside := init_side_index_by_id(st, i32(pop))
	if oldside >= 0 && i_trusted_side(st, side_slot, oldside) { return }
	i_set_people_side_at(st, x, y, i8(sid))
	if st.view_sim.active {
		for s2 := 0; s2 < len(st.sides); s2 += 1 {
			if s2 == side_slot || i_trusted_side(st, side_slot, s2) {
				i_sim_add_cover_mult(st, s2, x, y, 1)
			}
		}
		for s2 := 0; s2 < len(st.sides); s2 += 1 {
			if !i_trusted_side(st, side_slot, s2) &&
				(s2 == oldside || (oldside >= 0 && i_trusted_side(st, oldside, s2))) {
				i_sim_add_cover_mult(st, s2, x, y, -1)
			}
		}
	}
}

mv_change_control_side_around :: proc(st: ^Init_State, x, y: i32, ut: int, side_slot: int) {
	if !st.control_def { return }
	con := i_control_side_at(st, x, y)
	if int(con) == int(NOBODY) || int(con) < 0 { return }
	sid := st.sides[side_slot].id if side_slot >= 0 && side_slot < len(st.sides) else 0
	if int(con) == int(sid) { return }
	oldside := init_side_index_by_id(st, i32(con))
	if oldside >= 0 && i_trusted_side(st, side_slot, oldside) { return }
	s := sid
	if st.people_def {
		pop := i_people_side_at(st, x, y)
		if int(pop) != int(NOBODY) {
			peopside := init_side_index_by_id(st, i32(pop))
			if peopside >= 0 && i_trusted_side(st, side_slot, peopside) {
				s = i32(pop)
			}
		}
	}
	i_set_control_side_at(st, x, y, i8(s))
	if st.view_sim.active {
		for s2 := 0; s2 < len(st.sides); s2 += 1 {
			if s2 == side_slot || i_trusted_side(st, side_slot, s2) {
				i_sim_add_cover_mult(st, s2, x, y, 1)
			}
		}
		for s2 := 0; s2 < len(st.sides); s2 += 1 {
			if !i_trusted_side(st, side_slot, s2) &&
				(s2 == oldside || (oldside >= 0 && i_trusted_side(st, oldside, s2))) {
				i_sim_add_cover_mult(st, s2, x, y, -1)
			}
		}
	}
	_ = ut
}

i_sim_add_cover_mult :: proc(st: ^Init_State, side_slot: int, x, y: i32, v: i32) {
	if !st.view_sim.active || side_slot < 0 || side_slot >= len(st.view_sim.cover) { return }
	if !i_in_area(st, x, y) { return }
	i_sim_add_cover(&st.view_sim, st, side_slot, x, y, v)
}

mv_maybe_starve :: proc(st: ^Init_State, slot: int, partial: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	hploss: i32 = 0
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if u.supply[m] <= 0 {
			starv := itable_get(st, "hp-per-starve", ut, m)
			if starv > 0 {
				oneloss := i_prob_fraction(st, starv)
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

mv_consume_move_supplies :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	nm := len(st.materials.rows)
	checkstarve := false
	for m := 0; m < nm; m += 1 {
		cons := i64(itable_get(st, "consumption-per-move", ut, m))
		if cons > 0 {
			u.supply[m] -= cons
			if u.supply[m] <= 0 {
				u.supply[m] = 0
				checkstarve = true
			}
		}
	}
	if checkstarve { mv_maybe_starve(st, slot, false) }
	u = &st.units[slot]
	if u.alive && u.plan_present && !u.plan_supply_is_low && i_past_halfway_point(st, slot) {
		u.plan_supply_is_low = true
	}
}

mv_move_unit :: proc(st: ^Init_State, slot: int, nx, ny: i32) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 1 }
	u := &st.units[slot]
	ut := int(u.utype)
	ox := u.x
	oy := u.y
	oz := u.z
	nz := oz
	u3 := -1
	if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
		u3 = int(st.units[u.transport_id].utype)
	}
	mv_maybe_lose_track(st, slot, nx, ny)
	u = &st.units[slot]
	if i_u_prop_int(st, ut, "advanced") != 0 {
		mv_free_used_cells(st, slot)
	}
	u = &st.units[slot]
	if int(u.transport_id) < 0 {
		_ = mv_change_cell(st, slot, nx, ny)
	} else {
		i_leave_cell(st, slot)
		_ = i_enter_cell(st, slot, nx, ny)
	}
	u = &st.units[slot]
	mv_maybe_track(st, slot)
	if mv_max_detonate_approach_range(st) >= 0 {
		// Detonation-on-approach lives with M6; the dispatch is explicit here.
		mv_detonate_on_approach(st, slot)
		if !st.units[slot].alive { return 1 }
	}
	u = &st.units[slot]
	if st.people_def && mv_any_people_side_changes(st) &&
		init_rng_probability(st, mv_people_surrender_chance(st, ut, nx, ny)) {
		mv_change_people_side_around(st, nx, ny, ut, int(u.side))
	}
	u = &st.units[slot]
	if st.control_def {
		t := int(i_terrain_at(st, nx, ny))
		if itable_get(st, "control-range", ut, t) >= 0 {
			mv_change_control_side_around(st, nx, ny, ut, int(u.side))
		}
	}
	u = &st.units[slot]
	i_kick_out_enemy_users(st, int(u.side), nx, ny)
	if i_u_prop_int(st, int(u.utype), "advanced") != 0 {
		i_allocate_used_cells(st, slot)
	}
	mv_consume_move_supplies(st, slot)
	return mv_total_move_cost(st, ut, u3, ox, oy, oz, nx, ny, nz)
}

mv_detonate_on_approach :: proc(st: ^Init_State, slot: int) {
	// Minimal M6-facing approach detonation mirror.
	maxr := mv_max_detonate_approach_range(st)
	if maxr < 0 { return }
	unit := &st.units[slot]
	x0 := unit.x
	y0 := unit.y
	distmax := min(maxr, st.area.maxdim)
	y1 := y0 - distmax
	y2 := y0 + distmax
	yy := y1
	for yy <= y2 {
		if i_between(1, yy, st.area.height - 2) {
			x1 := x0 - (yy < y0 ? (yy - y1) : distmax)
			x2 := x0 + (yy > y0 ? (y2 - yy) : distmax)
			xx := x1
			for xx <= x2 {
				if i_in_area(st, xx, yy) {
					wx := i_wrapx(st, xx)
					dist := i_distance(st, x0, y0, wx, yy)
					cur := i_stack_at(st, wx, yy)
					for cur >= 0 {
						next := int(st.units[cur].nexthere)
						u2 := &st.units[cur]
						if int(u2.side) != int(unit.side) &&
							dist <= itable_get(st, "detonate-on-approach-range", int(u2.utype), int(unit.utype)) {
							ph_detonate_unit(st, cur)
						}
						cur = next
					}
				}
				xx += 1
			}
		}
		yy += 1
	}
}

mv_side_thinks_type_can_occupy_cell :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	t := int(i_terrain_at(st, x, y))
	if i_t_capacity(st, t) <= 0 && i_ct_capacity_x(st, u, t) <= 0 { return false }
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	numthistype: i32 = 0
	fullness: i32 = 0
	uv := i_uv_first_at(st, side_slot, x, y)
	for uv >= 0 {
		next := i_uv_next_top(st, side_slot, uv, x, y)
		u2 := int(st.sides[side_slot].unit_views[uv].utype)
		if u2 >= 0 && u2 < nu {
			counts[u2] += 1
			if u2 == u { numthistype += 1 }
			if counts[u2] > i_ct_capacity_x(st, u2, t) {
				fullness += i_c_u_size(st, u2, t)
			}
		}
		uv = next
	}
	if numthistype + 1 <= i_ct_capacity_x(st, u, t) { return true }
	return fullness + i_c_u_size(st, u, t) <= i_t_capacity(st, t)
}

mv_side_thinks_type_can_occupy :: proc(st: ^Init_State, side_slot: int, u: int, view_idx: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if view_idx < 0 || view_idx >= len(st.sides[side_slot].unit_views) { return false }
	v := &st.sides[side_slot].unit_views[view_idx]
	utrans := int(v.utype)
	if v.complete == 0 && itable_get(st, "acp-to-build", u, utrans) < 1 &&
		i_u_prop_int(st, utrans, "cp-per-self-build") < 1 {
		return false
	}
	ucap := i_u_capacity(st, utrans)
	uucap := i_uu_capacity_x(st, utrans, u)
	if ucap <= 0 && uucap <= 0 { return false }
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	numthistype: i32 = 0
	numalltypes: i32 = 0
	occvolume: i32 = 0
	numfacilities: i32 = 0
	nummobiles: i32 = 0
	oc := v.occupant
	for oc >= 0 && oc < len(st.sides[side_slot].unit_views) {
		ov := &st.sides[side_slot].unit_views[oc]
		o := int(ov.utype)
		numalltypes += 1
		if o >= 0 && o < nu { counts[o] += 1 }
		if o == u { numthistype += 1 }
		if i_u_facility(st, o) { numfacilities += 1 }
		if i_u_mobile(st, o) { nummobiles += 1 }
		if o >= 0 && o < nu && counts[o] > i_uu_capacity_x(st, utrans, o) {
			occvolume += i_uu_size(st, o, utrans)
		}
		oc = ov.nexthere
	}
	if numthistype + 1 <= uucap { return true }
	occmax := i_uu_occ_max(st, utrans, u)
	if occmax >= 0 && numthistype + 1 - uucap > occmax { return false }
	fmax := i_u_prop_int(st, utrans, "facility-total-max")
	if fmax >= 0 && i_u_facility(st, u) && numfacilities + 1 > i32(fmax) { return false }
	mmax := i_u_prop_int(st, utrans, "mobile-total-max")
	if mmax >= 0 && i_u_mobile(st, u) && nummobiles + 1 > i32(mmax) { return false }
	totmax := i_u_prop_int(st, utrans, "occupant-total-max")
	if totmax >= 0 && numalltypes + 1 > i32(totmax) { return false }
	return occvolume + i_uu_size(st, u, utrans) <= ucap
}

mv_side_thinks_it_can_put_type_at :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if i_terrain_view_val(st, side_slot, x, y) == 0 { return true }
	if mv_side_thinks_type_can_occupy_cell(st, side_slot, u, x, y) &&
		i_type_survives_in_cell(st, u, x, y) {
		return true
	}
	uv := i_uv_first_at(st, side_slot, x, y)
	for uv >= 0 {
		next := i_uv_next_top(st, side_slot, uv, x, y)
		v := &st.sides[side_slot].unit_views[uv]
		other := init_side_index_by_id(st, v.siden)
		enemy := other < 0 || !i_trusted_side(st, other, side_slot)
		if !enemy && mv_side_thinks_type_can_occupy(st, side_slot, u, uv) {
			return true
		}
		uv = next
	}
	return false
}

mv_check_move :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> i32 {
	rslt := mv_can_move(st, actor_slot, mover_slot)
	if rslt != RESULT_OK { return rslt }
	if !i_in_area(st, x, y) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	u := int(actor.utype)
	u2 := int(mover.utype)
	ox := mover.x
	oy := mover.y
	oz := mover.z
	acpavail := actor.acp
	if !i_inside_area(st, x, y) && i_u_prop_int(st, u2, "mp-to-leave-world") < 0 {
		return RESULT_MOVE_CANNOT_LEAVE_WORLD
	}
	dist := i_distance(st, ox, oy, x, y)
	move_range := i32(i_u_prop_int(st, u2, "move-range"))
	if (dist == 2 && !mv_border_slide_possible(st, u2, ox, oy, x, y)) && dist > move_range {
		return RESULT_TOO_FAR
	}
	if z > 0 { return RESULT_TOO_FAR }
	if mv_in_blocking_zoc(st, actor_slot, x, y, z) { return RESULT_MOVE_BLOCKING_ZOC }
	u3 := -1
	if int(mover.transport_id) >= 0 && int(mover.transport_id) < len(st.units) {
		u3 = int(st.units[mover.transport_id].utype)
	}
	totcost := mv_total_move_cost(st, u2, u3, ox, oy, oz, x, y, z)
	save_x := mover.x
	save_y := mover.y
	save_z := mover.z
	mover.x = x
	mover.y = y
	mover.z = z
	totcost += mv_zoc_move_cost(st, mover_slot, ox, oy, oz)
	mover = &st.units[mover_slot]
	mover.x = save_x
	mover.y = save_y
	mover.z = save_z
	speed := mv_unit_speed(st, mover_slot, x, y)
	if speed == 0 && !(ox == x && oy == y && oz == z) {
		return RESULT_CANNOT_DO
	}
	if !mv_can_have_enough_mp(st, actor_slot, mover_slot, totcost) {
		return RESULT_CANNOT_DO
	}
	mpavail := (acpavail * speed) / 100
	if i_u_prop_int(st, u, "acp-min") < 0 {
		mpavail = ((acpavail - i32(i_u_prop_int(st, u, "acp-min"))) * speed) / 100
	}
	if mpavail <= 0 && !(ox == x && oy == y && oz == z) {
		return RESULT_MOVE_NO_MP
	}
	if mpavail + i32(i_u_prop_int(st, u2, "free-mp")) < totcost {
		return RESULT_MOVE_NO_MP
	}
	if !i_type_can_occupy_cell(st, u2, x, y) {
		return RESULT_MOVE_DEST_FULL
	}
	return RESULT_OK
}

mv_do_move :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) || mover_slot < 0 || mover_slot >= len(st.units) {
		return RESULT_ERROR
	}
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	u := int(actor.utype)
	u2 := int(mover.utype)
	t := int(i_terrain_at(st, x, y))
	ox := mover.x
	oy := mover.y
	oz := mover.z
	speed: i32 = 100
	mpcost: i32 = 1
	acpcost: i32 = 1
	nummoves: i32 = 0
	rslt: i32 = RESULT_ERROR
	dist := i_distance(st, ox, oy, x, y)
	actor_transport := int(actor.transport_id)
	if dist == 0 {
		if actor_transport >= 0 && z == actor.z {
			if i_ut_vanishes_on(st, u2, t) != 0 && !mv_can_move_via_conn(st, mover_slot, x, y) {
				ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
				rslt = RESULT_MOVE_UNIT_GONE
			} else if i_ut_wrecks_on(st, u2, t) != 0 && !mv_can_move_via_conn(st, mover_slot, x, y) {
				if i_u_prop_int(st, u2, "wrecked-type") < 0 {
					ph_kill_unit(st, actor_slot, PH_H_UNIT_WRECKED)
				} else {
					wrecked := int(i_u_prop_int(st, u2, "wrecked-type"))
					if i_ut_vanishes_on(st, wrecked, t) == 0 {
						speed = mv_unit_speed(st, mover_slot, x, y)
						mpcost = mv_move_unit(st, mover_slot, x, y)
					}
					ph_wreck_unit(st, mover_slot, PH_H_UNIT_WRECKED, PH_WRECK_TERRAIN, t, -1)
					if i_ut_vanishes_on(st, u2, t) != 0 {
						ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
					}
				}
				rslt = RESULT_MOVE_UNIT_GONE
			} else {
				mpcost = mv_move_unit(st, mover_slot, x, y)
			}
		} else {
			st.units[mover_slot].z = z
		}
		acpcost = 1
		nummoves = 1
		rslt = RESULT_DONE
	} else if dist == 1 || (dist == 2 && mv_border_slide_possible(st, u2, ox, oy, x, y)) {
		if !i_inside_area(st, x, y) {
			ph_kill_unit(st, mover_slot, PH_H_UNIT_LEFT_WORLD)
			rslt = RESULT_DONE
		} else if i_ut_vanishes_on(st, u2, t) != 0 && !mv_can_move_via_conn(st, mover_slot, x, y) {
			ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
			rslt = RESULT_MOVE_UNIT_GONE
		} else if i_ut_wrecks_on(st, u2, t) != 0 && !mv_can_move_via_conn(st, mover_slot, x, y) {
			if i_u_prop_int(st, u2, "wrecked-type") < 0 {
				ph_kill_unit(st, actor_slot, PH_H_UNIT_WRECKED)
			} else {
				wrecked := int(i_u_prop_int(st, u2, "wrecked-type"))
				if i_ut_vanishes_on(st, wrecked, t) == 0 {
					speed = mv_unit_speed(st, mover_slot, x, y)
					mpcost = mv_move_unit(st, mover_slot, x, y)
				}
				ph_wreck_unit(st, mover_slot, PH_H_UNIT_WRECKED, PH_WRECK_TERRAIN, t, -1)
				if i_ut_vanishes_on(st, u2, t) != 0 {
					ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
				}
			}
			rslt = RESULT_MOVE_UNIT_GONE
		} else {
			speed = mv_unit_speed(st, mover_slot, x, y)
			mpcost = mv_move_unit(st, mover_slot, x, y)
			mpcost += mv_zoc_move_cost(st, mover_slot, ox, oy, oz)
			rslt = RESULT_DONE
		}
		if st.units[actor_slot].alive {
			if speed > 0 {
				acpcost = (mpcost * 100) / speed
			} else {
				acpcost = 1
			}
		}
		nummoves = 1
	} else {
		mpcost = 0
		acpcost = 0
		nummoves = 0
		for dist > 0 && st.units[mover_slot].alive {
			dirs: [NUMDIRS]i32
			numdirs := mv_choose_move_dirs(st, mover_slot, x, y, true, true, true, dirs[:])
			if numdirs == 0 { break }
			for i := 0; i < numdirs; i += 1 {
				ix, iy, _ := i_interior_point_in_dir(st, st.units[actor_slot].x, st.units[actor_slot].y, dirs[i])
				if i_type_can_occupy_cell(st, int(st.units[mover_slot].utype), ix, iy) {
					ox = st.units[mover_slot].x
					oy = st.units[mover_slot].y
					oz = st.units[mover_slot].z
					speed = mv_unit_speed(st, mover_slot, ix, iy)
					mpcost += mv_move_unit(st, mover_slot, ix, iy)
					mpcost += mv_zoc_move_cost(st, mover_slot, ox, oy, oz)
					if st.units[actor_slot].alive {
						if speed > 0 {
							acpcost += (mpcost * 100 * 100) / speed
						} else {
							acpcost += 1
						}
					}
					break
				}
			}
			ndist := i_distance(st, st.units[mover_slot].x, st.units[mover_slot].y, x, y)
			if ndist >= dist { break }
			dist = ndist
			nummoves += 1
		}
		acpcost /= 100
		rslt = RESULT_DONE if st.units[mover_slot].alive else RESULT_MOVE_UNIT_GONE
	}
	if st.units[actor_slot].alive {
		acpcost = max(acpcost, i32(i_u_prop_int(st, u2, "acp-to-move")))
		if acpcost < 1 { acpcost = 1 }
		action_use_up_acp(st, actor_slot, acpcost)
	}
	if st.units[mover_slot].alive && st.units[mover_slot].act_present {
		st.units[mover_slot].actualmoves += nummoves
	}
	_ = u
	return rslt
}

mv_sides_allow_entry :: proc(st: ^Init_State, unit_slot, transport_slot: int) -> bool {
	unit := &st.units[unit_slot]
	transport := &st.units[transport_slot]
	unit_indep := int(unit.side) >= 0 && int(unit.side) < len(st.sides) && st.sides[int(unit.side)].id == 0
	tr_indep := int(transport.side) >= 0 && int(transport.side) < len(st.sides) && st.sides[int(transport.side)].id == 0
	if unit_indep {
		if tr_indep { return true }
		return itable_get(st, "can-enter-independent", int(unit.utype), int(transport.utype)) != 0
	}
	if tr_indep {
		return itable_get(st, "can-enter-independent", int(unit.utype), int(transport.utype)) != 0
	}
	return mv_unit_trusts_unit(st, transport_slot, unit_slot)
}

mv_check_enter :: proc(st: ^Init_State, actor_slot, mover_slot, newtransport_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) { return RESULT_ERROR }
	if !i_hu_in_play(st, mover_slot) { return RESULT_ERROR }
	if newtransport_slot < 0 || newtransport_slot >= len(st.units) || !i_hu_in_play(st, newtransport_slot) {
		return RESULT_ERROR
	}
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	newtr := &st.units[newtransport_slot]
	u := int(actor.utype)
	u2 := int(mover.utype)
	unew := int(newtr.utype)
	acp_enter := itable_get(st, "acp-to-enter-unit", u2, unew)
	if acp_enter < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp_enter) { return RESULT_CANNOT_DO }
	if mover_slot == newtransport_slot { return RESULT_ERROR }
	ox := mover.x
	oy := mover.y
	oz := mover.z
	nx := newtr.x
	ny := newtr.y
	nz := newtr.z
	if !i_between(0, i_distance(st, ox, oy, nx, ny), 1) { return RESULT_ERROR }
	if !mv_sides_allow_entry(st, mover_slot, newtransport_slot) { return RESULT_ERROR }
	if !mv_can_occupy_transport(st, u2, newtransport_slot) { return RESULT_ERROR }
	if !action_has_enough_acp(st, actor_slot, acp_enter) { return RESULT_NO_ACP }
	u4 := -1
	if int(mover.transport_id) >= 0 && int(mover.transport_id) < len(st.units) {
		u4 = int(st.units[mover.transport_id].utype)
	}
	totcost := mv_total_entry_cost(st, u2, u4, ox, oy, oz, unew, nx, ny, nz)
	speed := mv_unit_speed(st, mover_slot, nx, ny)
	mpavail: i32 = 0
	if speed > 0 && actor.act_present {
		mpavail = (actor.acp * speed) / 100
	}
	if itable_get(st, "ferry-on-entry", unew, u2) < MV_OVER_ALL {
		if mpavail <= 0 { return RESULT_MOVE_NO_MP }
		if mpavail + i32(i_u_prop_int(st, u2, "free-mp")) < totcost { return RESULT_MOVE_NO_MP }
	}
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if mover.supply[m] < i64(itable_get(st, "material-to-move", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	_ = u
	return RESULT_OK
}

mv_do_enter :: proc(st: ^Init_State, actor_slot, mover_slot, newtransport_slot: int) -> i32 {
	if newtransport_slot < 0 || newtransport_slot >= len(st.units) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	mover := &st.units[mover_slot]
	newtr := &st.units[newtransport_slot]
	u2 := int(mover.utype)
	ox := mover.x
	oy := mover.y
	oz := mover.z
	ot := int(i_terrain_at(st, ox, oy))
	u3 := int(newtr.utype)
	nx := newtr.x
	ny := newtr.y
	nz := newtr.z
	mpcost: i32 = 1
	rslt: i32 = RESULT_OK
	actor_tr := int(actor.transport_id)
	actor_tr_type := int(st.units[actor_tr].utype) if actor_tr >= 0 && actor_tr < len(st.units) else -1
	if i_ut_vanishes_on(st, u2, ot) != 0 &&
		itable_get(st, "ferry-on-entry", u3, u2) < MV_OVER_ALL &&
		(actor_tr < 0 || itable_get(st, "ferry-on-departure", actor_tr_type, u2) < MV_OVER_OWN) &&
		!mv_can_move_via_conn(st, mover_slot, nx, ny) {
		ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
		rslt = RESULT_MOVE_UNIT_GONE
	} else if i_ut_wrecks_on(st, u2, ot) != 0 &&
		itable_get(st, "ferry-on-entry", u3, u2) < MV_OVER_ALL &&
		(actor_tr < 0 || itable_get(st, "ferry-on-departure", actor_tr_type, u2) < MV_OVER_OWN) &&
		!mv_can_move_via_conn(st, mover_slot, nx, ny) {
		if i_u_prop_int(st, u2, "wrecked-type") < 0 {
			ph_kill_unit(st, actor_slot, PH_H_UNIT_WRECKED)
		} else {
			ph_wreck_unit(st, actor_slot, PH_H_UNIT_WRECKED, PH_WRECK_TERRAIN, ot, -1)
			if i_ut_vanishes_on(st, u2, ot) != 0 {
				ph_kill_unit(st, mover_slot, PH_H_UNIT_VANISHED)
			}
		}
		rslt = RESULT_MOVE_UNIT_GONE
	} else {
		i_leave_cell(st, mover_slot)
		_ = i_enter_transport(st, mover_slot, newtransport_slot)
		u4 := -1
		if int(st.units[mover_slot].transport_id) >= 0 {
			u4 = int(st.units[int(st.units[mover_slot].transport_id)].utype)
		}
		mpcost = mv_total_entry_cost(st, u2, u4, ox, oy, oz, u3, nx, ny, nz)
		rslt = RESULT_DONE
	}
	if st.units[actor_slot].alive {
		speed := mv_unit_speed(st, mover_slot, nx, ny)
		acpcost: i32 = 1
		if speed > 0 { acpcost = (mpcost * 100) / speed }
		action_use_up_acp(st, actor_slot, acpcost + itable_get(st, "acp-to-enter-unit", u2, u3))
	}
	_ = nz
	return rslt
}

// ---- Movement task handlers ----

mv_action_prep_move :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Move)}
	a.args[0] = x; a.args[1] = y; a.args[2] = z
	a.actee = st.units[mover_slot].id
	return ph_action_prep(st, actor_slot, a)
}

mv_action_prep_enter :: proc(st: ^Init_State, actor_slot, mover_slot, newtransport_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	if newtransport_slot < 0 || newtransport_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Enter)}
	a.args[0] = st.units[newtransport_slot].id
	a.actee = st.units[mover_slot].id
	return ph_action_prep(st, actor_slot, a)
}

mv_do_move_dir_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if !unit.used || !unit.alive { return .Failed }
	if int(unit.side) < 0 || int(unit.side) >= len(st.sides) { return .Failed }
	side_slot := int(unit.side)
	u := int(unit.utype)
	if task.args[0] < 0 || task.args[0] >= NUMDIRS { return .Failed }
	if task.args[1] <= 0 { return .Complete }
	task.args[1] -= 1
	dir := task.args[0]
	tx, ty, ok := i_point_in_dir(st, unit.x, unit.y, dir)
	if !ok { return .Failed }
	if !mv_side_thinks_it_can_put_type_at(st, side_slot, u, tx, ty) {
		return .Failed
	}
	if action_check_valid(mv_check_move(st, slot, slot, tx, ty, 0)) {
		_ = mv_action_prep_move(st, slot, slot, tx, ty, 0)
		return .Prepped_Action
	}
	if i_uv_first_at(st, side_slot, tx, ty) >= 0 {
		uv := i_uv_first_at(st, side_slot, tx, ty)
		for uv >= 0 {
			next := i_uv_next_top(st, side_slot, uv, tx, ty)
			v := &st.sides[side_slot].unit_views[uv]
			other := init_side_index_by_id(st, v.siden)
			if other >= 0 && i_trusted_side(st, side_slot, other) {
				unit2_slot := i_uv_view_unit_slot(st, side_slot, uv)
				if unit2_slot < 0 { uv = next; continue }
				rslt := mv_check_enter(st, slot, slot, unit2_slot)
				if rslt == RESULT_NO_ACP &&
					action_can_have_enough_acp(st, slot, itable_get(st, "acp-to-enter-unit", u, int(v.utype))) {
					ph_set_unit_reserve(st, slot, true, false)
					return .Incomplete
				} else if rslt == RESULT_MOVE_NO_MP {
					curmp: i32 = 0
					fullmp: i32 = 0
					if i_can_be_actor(st, slot) {
						speed := mv_unit_speed(st, slot, tx, ty)
						curmp = (st.units[slot].acp * speed) / 100 + i32(i_u_prop_int(st, u, "free-mp"))
						fullmp = ((i_total_acp_for_turn(st, slot) - i32(i_u_prop_int(st, u, "acp-min"))) * speed) / 100 +
							i32(i_u_prop_int(st, u, "free-mp"))
					}
					if fullmp > curmp {
						ph_set_unit_reserve(st, slot, true, false)
						return .Incomplete
					}
				} else if action_check_valid(rslt) {
					_ = mv_action_prep_enter(st, slot, slot, unit2_slot)
					return .Prepped_Action
				}
			}
			uv = next
		}
		return .Failed
	}
	return .Failed
}

mv_has_full_amount_of_material :: proc(st: ^Init_State, slot: int, m: int) -> bool {
	if m < 0 { return true }
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if len(u.supply) == 0 { return true }
	if m >= len(st.materials.rows) { return false }
	return u.supply[m] == i64(itable_get(st, "unit-storage-x", int(u.utype), m))
}

mv_has_full_amount_of_all_materials :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if len(u.supply) == 0 { return true }
	for m := 0; m < len(st.materials.rows); m += 1 {
		if !mv_has_full_amount_of_material(st, slot, m) { return false }
	}
	return true
}

mv_do_move_to_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	tx := task.args[0]
	ty := task.args[1]
	if task.args[4] < MV_EITHERWAY || task.args[4] > MV_RIGHTONLY {
		task.args[4] = MV_EITHERWAY
	}
	if !i_in_area(st, tx, ty) || task.args[3] < 0 { return .Failed }
	dist := i_distance(st, tx, ty, unit.x, unit.y)
	if dist <= task.args[3] { return .Complete }
	// Abort move-to when an associated resupply task is no longer needed.
	u_now := &st.units[slot]
	if len(u_now.tasks) > 1 && u_now.tasks[1].kind == i32(Task_Index.Resupply) {
		m := u_now.tasks[1].args[0]
		if m == -1 { // NONMTYPE
			if mv_has_full_amount_of_all_materials(st, slot) {
				ph_tasks_remove(&st.units[slot].tasks, 1)
				ph_sync_plan_tasks_ival(st, slot)
				return .Complete
			}
		} else if mv_has_full_amount_of_material(st, slot, int(m)) {
			ph_tasks_remove(&st.units[slot].tasks, 1)
			ph_sync_plan_tasks_ival(st, slot)
			return .Complete
		}
	}
	switch dist {
	case 0:
		return .Complete
	case 1:
		cur := i_stack_at(st, tx, ty)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			unit2 := cur
			if mv_can_occupy_transport(st, int(unit.utype), unit2) &&
				action_check_valid(mv_check_enter(st, slot, slot, unit2)) {
				_ = mv_action_prep_enter(st, slot, slot, unit2)
				return .Prepped_Action
			}
			occ := int(st.units[unit2].occupant)
			for occ >= 0 && occ < len(st.units) {
				onext := int(st.units[occ].nexthere)
				if mv_can_occupy_transport(st, int(unit.utype), occ) &&
					action_check_valid(mv_check_enter(st, slot, slot, occ)) {
					_ = mv_action_prep_enter(st, slot, slot, occ)
					return .Prepped_Action
				}
				occ = onext
			}
			cur = next
		}
		check := mv_check_move(st, slot, slot, tx, ty, unit.z)
		if action_check_valid(check) {
			_ = mv_action_prep_move(st, slot, slot, tx, ty, unit.z)
			return .Prepped_Action
		} else if check == RESULT_MOVE_NO_MP {
			ph_set_unit_reserve(st, slot, true, false)
			return .Incomplete
		}
		return .Failed
	case:
		mr := i32(i_u_prop_int(st, int(unit.utype), "move-range"))
		if dist <= mr && action_check_valid(mv_check_move(st, slot, slot, tx, ty, unit.z)) {
			_ = mv_action_prep_move(st, slot, slot, tx, ty, unit.z)
			return .Prepped_Action
		} else if dist == 2 && action_check_valid(mv_check_move(st, slot, slot, tx, ty, unit.z)) {
			_ = mv_action_prep_move(st, slot, slot, tx, ty, unit.z)
			return .Prepped_Action
		}
		return mv_do_approach_subtask(st, slot, task, tx, ty, &task.args[4])
	}
}

mv_do_approach_subtask :: proc(st: ^Init_State, slot: int, task: ^Task_State, tx, ty: i32, statep: ^i32) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil || statep == nil { return .Failed }
	unit := &st.units[slot]
	if statep^ < MV_EITHERWAY || statep^ > MV_RIGHTONLY { statep^ = MV_EITHERWAY }
	dirs: [8]i32
	numdirs := mv_choose_move_dirs(st, slot, tx, ty, true, true, true, dirs[:])
	if numdirs == 0 {
		numdirs = mv_choose_move_dirs(st, slot, tx, ty, false, true, true, dirs[:])
	}
	for i := 0; i < numdirs; i += 1 {
		nx, ny, _ := i_point_in_dir(st, unit.x, unit.y, dirs[i])
		cur := i_stack_at(st, nx, ny)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			unit2 := cur
			if mv_can_occupy_transport(st, int(unit.utype), unit2) {
				if action_check_valid(mv_check_enter(st, slot, slot, unit2)) {
					_ = mv_action_prep_enter(st, slot, slot, unit2)
					statep^ = MV_EITHERWAY
					return .Prepped_Action
				}
			} else if !i_trusted_side(st, int(unit.side), int(st.units[unit2].side)) {
				if unit.occupant >= 0 {
					cur = next
					continue
				}
				return .Failed
			}
			cur = next
		}
		if action_check_valid(mv_check_move(st, slot, slot, nx, ny, unit.z)) {
			_ = mv_action_prep_move(st, slot, slot, nx, ny, unit.z)
			statep^ = MV_EITHERWAY
			return .Prepped_Action
		}
	}
	numdirs_true := mv_choose_move_dirs(st, slot, tx, ty, true, false, false, dirs[:])
	numdirs2 := mv_choose_move_dirs(st, slot, tx, ty, false, false, false, dirs[:])
	for i := numdirs_true; i < numdirs2; i += 1 {
		plausible := mv_plausible_move_dir(st, slot, dirs[i])
		if plausible {
			switch statep^ {
			case MV_EITHERWAY:
				if i == numdirs_true { statep^ = MV_LEFTONLY }
				if i == numdirs_true + 1 { statep^ = MV_RIGHTONLY }
			case MV_LEFTONLY:
				if i == numdirs_true + 1 { continue }
			case MV_RIGHTONLY:
				if i == numdirs_true { continue }
			case:
				statep^ = MV_LEFTONLY
			}
		} else {
			switch statep^ {
			case MV_EITHERWAY:
				if i == numdirs_true { statep^ = MV_RIGHTONLY }
				if i == numdirs_true + 1 { statep^ = MV_LEFTONLY }
				continue
			case MV_LEFTONLY:
				if i == numdirs_true { return .Failed }
				if i == numdirs_true + 1 { continue }
			case MV_RIGHTONLY:
				if i == numdirs_true { continue }
				if i == numdirs_true + 1 { return .Failed }
			case:
				statep^ = MV_LEFTONLY
			}
		}
		nx, ny, _ := i_point_in_dir(st, unit.x, unit.y, dirs[i])
		cur := i_stack_at(st, nx, ny)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			unit2 := cur
			if mv_can_occupy_transport(st, int(unit.utype), unit2) {
				if action_check_valid(mv_check_enter(st, slot, slot, unit2)) {
					_ = mv_action_prep_enter(st, slot, slot, unit2)
					return .Prepped_Action
				}
			} else if !i_trusted_side(st, int(unit.side), int(st.units[unit2].side)) {
				if unit.occupant >= 0 {
					cur = next
					continue
				}
				return .Failed
			}
			cur = next
		}
		check := mv_check_move(st, slot, slot, nx, ny, unit.z)
		if action_check_valid(check) {
			_ = mv_action_prep_move(st, slot, slot, nx, ny, unit.z)
			return .Prepped_Action
		}
		if check == RESULT_MOVE_NO_MP {
			ph_set_unit_reserve(st, slot, true, false)
			return .Incomplete
		}
	}
	return .Failed
}

mv_do_occupy_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if task.args[1] < MV_EITHERWAY || task.args[1] > MV_RIGHTONLY {
		task.args[1] = MV_EITHERWAY
	}
	transport := mv_find_unit_dead_or_alive(st, task.args[0])
	if transport < 0 || !i_hu_in_play(st, transport) { return .Failed }
	tx := st.units[transport].x
	ty := st.units[transport].y
	if int(unit.transport_id) == transport { return .Complete }
	dist := i_distance(st, unit.x, unit.y, tx, ty)
	if dist <= 1 {
		if action_check_valid(mv_check_enter(st, slot, slot, transport)) {
			_ = mv_action_prep_enter(st, slot, slot, transport)
			return .Prepped_Action
		}
		return .Incomplete if task.execnum < 3 else .Failed
	}
	return mv_do_approach_subtask(st, slot, task, tx, ty, &task.args[1])
}

mv_find_occupy_or_pickup_transport :: proc(st: ^Init_State, unit_slot: int, occupant_slot: int) -> int {
	if !action_check_valid(mv_check_enter(st, occupant_slot, occupant_slot, unit_slot)) { return -1 }
	return unit_slot
}

mv_do_pickup_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if task.args[1] < MV_EITHERWAY || task.args[1] > MV_RIGHTONLY {
		task.args[1] = MV_EITHERWAY
	}
	occupant := mv_find_unit_dead_or_alive(st, task.args[0])
	if occupant < 0 || !i_hu_in_play(st, occupant) { return .Failed }
	ph_wake_unit(st, occupant, false)
	unit = &st.units[slot]
	if int(st.units[occupant].transport_id) == slot { return .Complete }
	if i_distance(st, unit.x, unit.y, st.units[occupant].x, st.units[occupant].y) > 1 {
		return mv_do_approach_subtask(st, slot, task, st.units[occupant].x, st.units[occupant].y, &task.args[1])
	}
	if task.execnum > 10 { return .Failed }
	if action_check_valid(mv_check_enter(st, occupant, occupant, slot)) {
		_ = mv_action_prep_enter(st, occupant, occupant, slot)
		return .Prepped_Action
	} else if action_check_valid(mv_check_enter(st, slot, occupant, slot)) {
		_ = mv_action_prep_enter(st, slot, occupant, slot)
		return .Prepped_Action
	}
	return .Incomplete if task.execnum < 5 else .Failed
}

mv_check_move_query :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> i32 {
	return mv_check_move(st, actor_slot, mover_slot, x, y, z)
}

