package engine

import "mercurius:gdl"

// Historical turn-start phase implementations ported from kernel/run2.c,
// kernel/actions.c, kernel/unit.c, and kernel/combat.c. These operate on the
// same typed Init_State used by the initialization interpreter and run after
// all initialization/synthesis/view passes.

ph_is_active :: proc(st: ^Init_State, slot: int) -> bool {
	return i_hu_in_play(st, slot) && i_hu_completed(st, slot)
}

ph_enemy_side :: proc(st: ^Init_State, s1, s2: int) -> bool {
	return !i_trusted_side(st, s1, s2)
}

ph_side_lost :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	return !s.ingame && s.status < 0
}

ph_using_tech_levels :: proc(st: ^Init_State) -> bool {
	nu := len(st.units_def.rows)
	for si := 0; si < len(st.sides); si += 1 {
		for u := 0; u < nu; u += 1 {
			tmax := i32(i_u_prop_int(st, u, "tech-max"))
			tech := i32(0)
			if u < len(st.sides[si].tech) { tech = st.sides[si].tech[u] }
			if tech < tmax { return true }
		}
	}
	return false
}

ph_could_take_from_treasury_raw :: proc(st: ^Init_State, u, m: int) -> bool {
	if u < 0 || m < 0 || m >= len(st.materials.rows) { return false }
	if itable_get(st, "takes-from-treasury", u, m) == 0 { return false }
	if i_m_prop_int(st, m, "treasury") == 0 { return false }
	return init_globals_get_int(st, "treasury-size") > 0
}

ph_could_take_from_treasury :: proc(st: ^Init_State, u, side_slot, m: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if st.sides[side_slot].id == 0 && init_globals_get_int(st, "indepside-has-treasury") == 0 {
		return false
	}
	return ph_could_take_from_treasury_raw(st, u, m)
}

ph_could_take_directly_from_treasury_raw :: proc(st: ^Init_State, u, m: int) -> bool {
	if itable_get(st, "unit-storage-x", u, m) != 0 { return false }
	return ph_could_take_from_treasury_raw(st, u, m)
}

ph_could_take_directly_from_treasury :: proc(st: ^Init_State, u, side_slot, m: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if st.sides[side_slot].id == 0 && init_globals_get_int(st, "indepside-has-treasury") == 0 {
		return false
	}
	return ph_could_take_directly_from_treasury_raw(st, u, m)
}

ph_get_materials_availability :: proc(st: ^Init_State, actor_slot, agent_slot: int,
	avail, availmax: ^[dynamic]i64, use_agent_treasury: bool = false) {
	nm := len(st.materials.rows)
	clear(avail); clear(availmax)
	for _m := 0; _m < nm; _m += 1 { append(avail, 0); append(availmax, 0) }
	actor := &st.units[actor_slot]
	agent := &st.units[agent_slot]
	u2 := int(agent.utype)
	tside := int(actor.side)
	if use_agent_treasury { tside = int(agent.side) }
	tsize := init_globals_get_int(st, "treasury-size")
	for m := 0; m < nm; m += 1 {
		if ph_could_take_directly_from_treasury(st, u2, tside, m) {
			avail[m] = st.sides[tside].treasury[m] if tside >= 0 && tside < len(st.sides) && m < len(st.sides[tside].treasury) else 0
			availmax[m] = tsize
		} else if ph_could_take_from_treasury(st, u2, tside, m) {
			ts := st.sides[tside].treasury[m] if tside >= 0 && tside < len(st.sides) && m < len(st.sides[tside].treasury) else 0
			avail[m] = min(agent.supply[m] + ts, i64(itable_get(st, "unit-storage-x", u2, m)))
			availmax[m] = i64(itable_get(st, "unit-storage-x", u2, m))
		} else {
			avail[m] = agent.supply[m]
			availmax[m] = i64(itable_get(st, "unit-storage-x", u2, m))
		}
	}
}

ph_can_meet_materials_requirement :: proc(req, avail, availmax: []i64) -> bool {
	for m := 0; m < len(req); m += 1 {
		if req[m] > availmax[m] { return false }
		if req[m] > avail[m] { return false }
	}
	return true
}

ph_consume_materials_req :: proc(st: ^Init_State, actor_slot, consumer_slot: int, req: []i64) {
	if actor_slot < 0 || actor_slot >= len(st.units) || consumer_slot < 0 || consumer_slot >= len(st.units) { return }
	actor := &st.units[actor_slot]
	consumer := &st.units[consumer_slot]
	u2 := int(consumer.utype)
	nm := len(st.materials.rows)
	tsize_global := init_globals_get_int(st, "treasury-size")
	for m := 0; m < nm && m < len(req); m += 1 {
		amtreq := req[m]
		if amtreq == 0 { continue }
		camtavail := consumer.supply[m]
		cstorcap := i64(itable_get(st, "unit-storage-x", u2, m))
		side_slot := int(actor.side)
		side_ok := side_slot >= 0 && side_slot < len(st.sides) && m < len(st.sides[side_slot].treasury)
		tamtavail: i64 = 0
		tsize: i64 = 0
		if side_ok && i_side_has_treasury(st, side_slot, m) && itable_get(st, "takes-from-treasury", u2, m) != 0 {
			tamtavail = st.sides[side_slot].treasury[m]
		}
		if side_ok && i_side_has_treasury(st, side_slot, m) && itable_get(st, "gives-to-treasury", u2, m) != 0 {
			tsize = tsize_global
		}
		if amtreq > 0 {
			if amtreq <= camtavail {
				consumer.supply[m] -= amtreq
				continue
			} else {
				amtreq -= camtavail
				consumer.supply[m] = 0
			}
			if side_ok { st.sides[side_slot].treasury[m] -= amtreq }
		} else {
			if -amtreq <= (cstorcap - camtavail) {
				consumer.supply[m] -= amtreq
				continue
			} else {
				amtreq += (cstorcap - camtavail)
				consumer.supply[m] = cstorcap
			}
			if tsize > 0 && side_ok {
				st.sides[side_slot].treasury[m] = min(-amtreq + tamtavail, tsize)
				amtreq = tsize - (-amtreq + tamtavail)
			}
		}
	}
}

ph_consume_materials_table :: proc(st: ^Init_State, actor_slot, consumer_slot: int,
	table_name: string, u3_slot: int = -1, mult: i32 = 1) {
	if consumer_slot < 0 || consumer_slot >= len(st.units) { return }
	consumer := &st.units[consumer_slot]
	ut := int(consumer.utype)
	if u3_slot >= 0 && u3_slot < len(st.units) { ut = int(st.units[u3_slot].utype) }
	nm := len(st.materials.rows)
	req := make([dynamic]i64, nm)
	defer delete(req)
	for m := 0; m < nm; m += 1 { req[m] = i64(itable_get(st, table_name, ut, m)) * i64(mult) }
	ph_consume_materials_req(st, actor_slot, consumer_slot, req[:])
}

ph_has_supply_to_act :: proc(st: ^Init_State, slot: int) -> bool {
	u := &st.units[slot]
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if u.supply[m] < i64(itable_get(st, "material-to-act", int(u.utype), m)) {
			return false
		}
	}
	return true
}

ph_can_act :: proc(st: ^Init_State, actor_slot, agent_slot: int) -> bool {
	if !ph_is_active(st, actor_slot) { return false }
	if !ph_is_active(st, agent_slot) { return false }
	actor := &st.units[actor_slot]
	agent := &st.units[agent_slot]
	si := int(actor.side)
	if si < 0 || si >= len(st.sides) { return false }
	at := int(agent.utype)
	if at >= 0 && at < len(st.sides[si].could_act_with) {
		if st.sides[si].could_act_with[at] == 0 { return false }
	}
	if !ph_has_supply_to_act(st, agent_slot) { return false }
	return true
}

ph_can_any_repair_common :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> bool {
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	if ph_enemy_side(st, int(repairer.side), int(repairee.side)) { return false }
	if !ph_can_act(st, actor_slot, repairer_slot) { return false }
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	ph_get_materials_availability(st, actor_slot, repairer_slot, &avail, &availmax, false)
	req := make([dynamic]i64, nm); defer delete(req)
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	for m := 0; m < nm; m += 1 {
		r1 := i64(itable_get(st, "material-to-repair", u2, m))
		r2 := i64(itable_get(st, "consumption-per-repaired", u3, m)) +
			i64(itable_get(st, "consumption-per-repair", u2, m))
		req[m] = max(r1, r2)
	}
	return ph_can_meet_materials_requirement(req[:], avail[:], availmax[:])
}

ph_could_auto_repair :: proc(st: ^Init_State, u, u2: int) -> bool {
	return itable_get(st, "auto-repair", u, u2) > 0
}

ph_can_auto_repair :: proc(st: ^Init_State, repairer_slot, repairee_slot: int) -> bool {
	if !ph_is_active(st, repairer_slot) { return false }
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	dist := i_distance(st, repairer.x, repairer.y, repairee.x, repairee.y)
	if repairee.hp >= i32(i_u_prop_int(st, u3, "hp-max")) { return true }
	recovery := repairer_slot == repairee_slot && i_u_prop_int(st, u2, "hp-recovery") > 0
	if !ph_could_auto_repair(st, u2, u3) && !recovery { return false }
	if recovery {
		if repairee.hp < i32(i_u_prop_int(st, u2, "hp-to-recover")) { return false }
		return true
	}
	if dist > i32(itable_get(st, "auto-repair-range", u2, u3)) { return false }
	if !ph_can_any_repair_common(st, repairer_slot, repairer_slot, repairee_slot) { return false }
	return true
}

ph_check_repair_action_turnstart :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> bool {
	if !i_hu_in_play(st, repairee_slot) { return false }
	return ph_can_auto_repair(st, repairer_slot, repairee_slot)
}

ph_add_to_unit_hp :: proc(st: ^Init_State, slot: int, hp: i32) {
	u := &st.units[slot]
	u.hp += hp
	hpmax := i32(i_u_prop_int(st, int(u.utype), "hp-max"))
	if u.hp > hpmax { u.hp = hpmax }
	u.hp2 += hp
	if u.hp2 > hpmax { u.hp2 = hpmax }
}

ph_do_repair_action_turnstart :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) {
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	rec := i32(i_u_prop_int(st, u2, "hp-recovery"))
	if repairer_slot == repairee_slot && rec > 0 &&
		repairee.hp >= i32(i_u_prop_int(st, u2, "hp-to-recover")) {
		ph_add_to_unit_hp(st, repairee_slot, i_prob_fraction(st, rec))
	}
	auto := itable_get(st, "auto-repair", u2, u3)
	if auto > 0 {
		ph_add_to_unit_hp(st, repairee_slot, i_prob_fraction(st, auto))
		ph_consume_materials_table(st, actor_slot, repairer_slot, "consumption-per-repair", -1, 1)
		ph_consume_materials_table(st, actor_slot, repairer_slot, "consumption-per-repaired", repairee_slot, 1)
	}
}

ph_auto_repair_stop : bool

ph_auto_repair_from_in :: proc(st: ^Init_State, transport_slot, repairee_slot: int) {
	if transport_slot < 0 || transport_slot >= len(st.units) { return }
	if repairee_slot < 0 || repairee_slot >= len(st.units) { return }
	repairee := &st.units[repairee_slot]
	u3 := int(repairee.utype)
	if repairee.hp == i32(i_u_prop_int(st, u3, "hp-max")) {
		ph_auto_repair_stop = true
		return
	}
	occ := int(st.units[transport_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		u2 := int(st.units[occ].utype)
		if int(st.units[occ].occupant) >= 0 {
			arange := itable_get(st, "auto-repair-range", u2, u3)
			if arange < 0 {
				if occ == repairee_slot {
					ph_auto_repair_from_in(st, occ, repairee_slot)
				} else {
					found := false
					tr := int(repairee.transport_id)
					for tr >= 0 && tr < len(st.units) {
						if tr == occ {
							ph_auto_repair_from_in(st, occ, repairee_slot)
							found = true
							break
						}
						tr = int(st.units[tr].transport_id)
					}
					if !found {
						tr = transport_slot
						for tr >= 0 && tr < len(st.units) {
							if tr == repairee_slot {
								ph_auto_repair_from_in(st, occ, repairee_slot)
								break
							}
							tr = int(st.units[tr].transport_id)
						}
					}
				}
			} else {
				ph_auto_repair_from_in(st, occ, repairee_slot)
			}
		}
		if !i_trusted_side(st, int(st.units[occ].side), int(repairee.side)) {
			occ = next
			continue
		}
		if occ == repairee_slot && i_u_prop_int(st, u2, "hp-recovery") > 0 {
			occ = next
			continue
		}
		if ph_check_repair_action_turnstart(st, occ, occ, repairee_slot) {
			ph_do_repair_action_turnstart(st, occ, occ, repairee_slot)
		}
		occ = next
	}
}

ph_auto_repair_from_here :: proc(st: ^Init_State, x, y: i32, repairee_slot: int) {
	repairee := &st.units[repairee_slot]
	u3 := int(repairee.utype)
	if repairee.hp == i32(i_u_prop_int(st, u3, "hp-max")) {
		ph_auto_repair_stop = true
		return
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 && cur < len(st.units) {
		next := int(st.units[cur].nexthere)
		if int(st.units[cur].occupant) >= 0 {
			ph_auto_repair_from_in(st, cur, repairee_slot)
		}
		if !i_trusted_side(st, int(st.units[cur].side), int(repairee.side)) {
			cur = next
			continue
		}
		if cur == repairee_slot && i_u_prop_int(st, int(st.units[cur].utype), "hp-recovery") > 0 {
			cur = next
			continue
		}
		if ph_check_repair_action_turnstart(st, cur, cur, repairee_slot) {
			ph_do_repair_action_turnstart(st, cur, cur, repairee_slot)
		}
		cur = next
	}
}

ph_run_auto_repair :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any_auto := false
	any_hp := false
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if ph_could_auto_repair(st, u2, u1) { any_auto = true; break }
		}
		if i_u_prop_int(st, u1, "hp-recovery") > 0 { any_hp = true }
		if any_auto || any_hp { break }
	}
	if !any_auto && !any_hp { return }
	could := make([]bool, nu); defer delete(could)
	arange := make([]i32, nu); defer delete(arange)
	for u1 := 0; u1 < nu; u1 += 1 { could[u1] = false; arange[u1] = -1 }
	if any_auto {
		for u1 := 0; u1 < nu; u1 += 1 {
			for u2 := 0; u2 < nu; u2 += 1 {
				if itable_get(st, "auto-repair", u2, u1) > 0 {
					could[u1] = true
					r := itable_get(st, "auto-repair-range", u2, u1)
					if r > arange[u1] { arange[u1] = r }
				}
			}
		}
	}
	// Historical stop_apply is a persistent global flag; run_auto_repair does
	// not reset it (only apply_to_area does).
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !i_hu_in_play(st, slot) { continue }
		ut := int(u.utype)
		hpold := u.hp
		if u.hp >= i32(i_u_prop_int(st, ut, "hp-max")) { continue }
		if !could[ut] && i_u_prop_int(st, ut, "hp-recovery") <= 0 { continue }
		if i_u_prop_int(st, ut, "hp-recovery") > 0 {
			if ph_check_repair_action_turnstart(st, slot, slot, slot) {
				ph_do_repair_action_turnstart(st, slot, slot, slot)
			}
		}
		if arange[ut] < 0 {
			tr := int(u.transport_id)
			if tr < 0 { tr = slot }
			for tr >= 0 && tr < len(st.units) && int(st.units[tr].transport_id) >= 0 {
				tr = int(st.units[tr].transport_id)
			}
			if tr >= 0 && tr < len(st.units) {
				ph_auto_repair_from_in(st, tr, slot)
			}
		} else {
			ph_auto_repair_from_here(st, u.x, u.y, slot)
			i := i32(1)
			for i <= arange[ut] && !ph_auto_repair_stop {
				// apply_to_ring(x,y,i,i,auto_repair_from_here)
				dist := min(i, st.area.maxdim)
				y1 := u.y - dist; y2 := u.y + dist
				y := y1
				for y <= y2 {
					if i_between(1, y, st.area.height - 2) {
						x1 := u.x - (y - y1 if y < u.y else dist)
						x2 := u.x + (y2 - y if y > u.y else dist)
						x := x1
						for x <= x2 {
							if i_in_area(st, x, y) && i_distance(st, x, y, u.x, u.y) >= i {
								ph_auto_repair_from_here(st, i_wrapx(st, x), y, slot)
							}
							x += 1
						}
					}
					y += 1
				}
				i += 1
			}
		}
		_ = hpold
	}
}

ph_change_morale :: proc(st: ^Init_State, slot: int, sign, morchange: i32) {
	u := &st.units[slot]
	if morchange != 0 {
		u.morale += sign * i_prob_fraction(st, morchange)
		if u.morale < 0 { u.morale = 0 }
		mmax := i32(i_u_prop_int(st, int(u.utype), "morale-max"))
		if u.morale > mmax { u.morale = mmax }
	}
}

ph_run_morale_recovery :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "morale-recovery") > 0 { any = true; break }
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !ph_is_active(st, slot) { continue }
		ut := int(u.utype)
		rec := i32(i_u_prop_int(st, ut, "morale-recovery"))
		mmax := i32(i_u_prop_int(st, ut, "morale-max"))
		if rec > 0 && u.morale < mmax {
			ph_change_morale(st, slot, 1, i_prob_fraction(st, rec))
		}
	}
}
