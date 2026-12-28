package engine

// M7 economy, construction, supply, and research actions. Ported from the
// historical kernel/actions.c, kernel/unit.c, kernel/economy.c, kernel/run.c,
// and kernel/side.c semantics.

ECON_DONE :: i32(-2)
ECON_NONUTYPE :: -1
ECON_NONMTYPE :: -1
ECON_NONTTYPE :: -1
ECON_NONATYPE :: -1
ECON_NOADVANCE :: -3
ECON_MAX_FLOW :: i32(16384)
ECON_MAX_CONN :: i32(25600)

econ_side_can_build :: proc(st: ^Init_State, side_slot: int, u: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if len(s.canbuild) == 0 { return true }
	if u < 0 || u >= len(s.canbuild) { return true }
	return s.canbuild[u] != 0
}

econ_side_can_develop :: proc(st: ^Init_State, side_slot: int, u: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if len(s.candevelop) == 0 { return true }
	if u < 0 || u >= len(s.candevelop) { return true }
	return s.candevelop[u] != 0
}

econ_side_can_carry :: proc(st: ^Init_State, side_slot: int, u: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if len(s.cancarry) == 0 { return true }
	if u < 0 || u >= len(s.cancarry) { return true }
	return s.cancarry[u] != 0
}

econ_side_can_research :: proc(st: ^Init_State, side_slot: int, a: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if len(s.canresearch) == 0 { return true }
	if a < 0 || a >= len(s.canresearch) { return true }
	return s.canresearch[a] != 0
}

econ_update_side_research_goal_availability :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	na := len(st.advances.rows)
	for len(s.research_precluded) < na { append(&s.research_precluded, 0) }
	if len(s.research_precluded) > na { resize(&s.research_precluded, na) }
	updated := true
	for updated {
		updated = false
		for a := 0; a < na; a += 1 {
			if s.research_precluded[a] != 0 { continue }
			for a2 := 0; a2 < na; a2 += 1 {
				cond := false
				if itable_get(st, "advance-precludes-advance", a2, a) != 0 &&
					i_side_advance_done(st, side_slot, a2) {
					cond = true
				} else if s.research_precluded[a2] != 0 &&
					itable_get(st, "advance-needed-to-research", a, a2) != 0 {
					cond = true
				}
				if cond {
					s.research_precluded[a] = 1
					updated = true
					break
				}
			}
			if updated { break }
		}
	}
}

econ_update_canresearch_vector :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	na := len(st.advances.rows)
	econ_update_side_research_goal_availability(st, side_slot)
	for len(s.canresearch) < na { append(&s.canresearch, 0) }
	if len(s.canresearch) > na { resize(&s.canresearch, na) }
	for a := 0; a < na; a += 1 {
		if i_side_advance_done(st, side_slot, a) {
			s.canresearch[a] = 0
			continue
		}
		s.canresearch[a] = 1
		for a2 := 0; a2 < na; a2 += 1 {
			if itable_get(st, "advance-needed-to-research", a, a2) != 0 &&
				!i_side_advance_done(st, side_slot, a2) {
				s.canresearch[a] = 0
				break
			}
			if itable_get(st, "advance-precludes-advance", a2, a) != 0 &&
				i_side_advance_done(st, side_slot, a2) {
				s.canresearch[a] = 0
				break
			}
		}
	}
}

econ_update_canbuild_vector :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	nu := len(st.units_def.rows)
	na := len(st.advances.rows)
	for len(s.canbuild) < nu { append(&s.canbuild, 0) }
	if len(s.canbuild) > nu { resize(&s.canbuild, nu) }
	for len(s.candevelop) < nu { append(&s.candevelop, 0) }
	if len(s.candevelop) > nu { resize(&s.candevelop, nu) }
	for u := 0; u < nu; u += 1 {
		s.canbuild[u] = 1
		s.candevelop[u] = 1
		if i_u_prop_int(st, u, "cp") == 0 {
			s.canbuild[u] = 0
			s.candevelop[u] = 0
			continue
		}
		if !i_type_allowed_on_side(st, u, side_slot) {
			s.canbuild[u] = 0
			s.candevelop[u] = 0
			continue
		}
		tech := i32(0)
		if u < len(s.tech) { tech = s.tech[u] }
		if i_u_prop_int(st, u, "tech-to-build") > 0 {
			if tech < i32(i_u_prop_int(st, u, "tech-to-own")) ||
				tech < i32(i_u_prop_int(st, u, "tech-to-build")) {
				s.canbuild[u] = 0
			}
			if tech >= i32(i_u_prop_int(st, u, "tech-max")) {
				s.candevelop[u] = 0
			}
		}
		if na > 0 {
			ob := i_u_prop_int(st, u, "obsolete")
			if ob != ECON_NONATYPE && i_side_advance_done(st, side_slot, int(ob)) {
				s.canbuild[u] = 0
				s.candevelop[u] = 0
				continue
			}
			for a := 0; a < na; a += 1 {
				if itable_get(st, "advance-needed-to-build", u, a) != 0 &&
					!i_side_advance_done(st, side_slot, a) {
					s.canbuild[u] = 0
					s.candevelop[u] = 0
					break
				}
			}
		}
	}
}

econ_update_cancarry_vector :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	nu := len(st.units_def.rows)
	for len(s.cancarry) < nu { append(&s.cancarry, 0) }
	if len(s.cancarry) > nu { resize(&s.cancarry, nu) }
	for u := 0; u < nu; u += 1 {
		s.cancarry[u] = 0
		if side_slot < len(st.side_lists) {
			for s32 in st.side_lists[side_slot] {
				slot := int(s32)
				if slot < 0 || slot >= len(st.units) { continue }
				unit := &st.units[slot]
				if !unit.used { continue }
				ut := int(unit.utype)
				if i_u_prop_int(st, ut, "speed") <= 0 { continue }
				if i_uu_capacity_x(st, ut, u) > 0 ||
					i_uu_size(st, u, ut) <= i_u_capacity(st, ut) {
					s.cancarry[u] = 1
					break
				}
			}
		}
	}
}

econ_new_unit_allowed_on_side :: proc(st: ^Init_State, u: int, side_slot: int) -> bool {
	if !i_type_allowed_on_side(st, u, side_slot) { return false }
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	tps := i_u_prop_int(st, u, "type-per-side-max")
	if tps >= 0 {
		n: i64 = 0
		if u >= 0 && u < len(s.numunits) { n = i64(s.numunits[u]) }
		if n >= tps { return false }
	}
	ups := init_globals_get_int(st, "units-per-side-max")
	if ups >= 0 {
		sum: i64 = 0
		for v in s.numunits { sum += i64(v) }
		if sum >= ups { return false }
	}
	return true
}

econ_unit_acp_indep :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	return i_u_prop_int(st, int(st.units[slot].utype), "acp-independent") != 0
}

econ_type_acp_indep :: proc(st: ^Init_State, ut: int) -> bool {
	return i_u_prop_int(st, ut, "acp-independent") != 0
}

econ_type_acp_max :: proc(st: ^Init_State, ut: int) -> i32 {
	am := i32(i_u_prop_int(st, ut, "acp-max"))
	if am >= 0 { return am }
	return i32(i_u_prop_int(st, ut, "acp-per-turn"))
}

econ_can_act :: proc(st: ^Init_State, actor_slot, agent_slot: int) -> i32 {
	if !ph_is_active(st, actor_slot) || !ph_is_active(st, agent_slot) {
		return RESULT_ERROR
	}
	actor := &st.units[actor_slot]
	agent := &st.units[agent_slot]
	si := int(actor.side)
	ut := int(agent.utype)
	if si < 0 || si >= len(st.sides) { return RESULT_ERROR }
	if ut < 0 || ut >= len(st.sides[si].could_act_with) ||
		st.sides[si].could_act_with[ut] == 0 {
		return RESULT_CANNOT_DO
	}
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		need := i64(itable_get(st, "material-to-act", ut, m))
		have: i64 = 0
		if m < len(agent.supply) { have = agent.supply[m] }
		if have < need { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

econ_has_enough_tooling :: proc(st: ^Init_State, constructor_slot: int, u2: int) -> bool {
	if constructor_slot < 0 || constructor_slot >= len(st.units) { return false }
	u := &st.units[constructor_slot]
	have: i32 = 0
	if u2 >= 0 && u2 < len(u.tooling) { have = u.tooling[u2] }
	need := itable_get(st, "tp-to-build", int(u.utype), u2)
	return have >= need
}

econ_could_toolup_for :: proc(st: ^Init_State, u, u2: int) -> bool {
	if itable_get(st, "can-toolup-for", u, u2) == 0 { return false }
	if itable_get(st, "tp-per-toolup", u, u2) <= 0 { return false }
	return itable_get(st, "tp-max", u, u2) >= itable_get(st, "tp-to-build", u, u2)
}

econ_init_unit_tooling :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	nu := len(st.units_def.rows)
	u := &st.units[slot]
	if len(u.tooling) == 0 {
		resize(&u.tooling, nu)
		for i := 0; i < nu; i += 1 { u.tooling[i] = 0 }
	} else if len(u.tooling) < nu {
		old := len(u.tooling)
		resize(&u.tooling, nu)
		for i := old; i < nu; i += 1 { u.tooling[i] = 0 }
	} else if len(u.tooling) > nu {
		resize(&u.tooling, nu)
	}
}

econ_adjust_tooling_crossover :: proc(st: ^Init_State, constructor_slot: int, u2: int) {
	if constructor_slot < 0 || constructor_slot >= len(st.units) { return }
	c := &st.units[constructor_slot]
	if len(c.tooling) == 0 { return }
	u := int(c.utype)
	nu := len(st.units_def.rows)
	for u3 := 0; u3 < nu; u3 += 1 {
		if u3 == u2 { continue }
		uucross := itable_get(st, "tp-crossover", u2, u3)
		if uucross <= 0 {
			if u3 < len(c.tooling) { c.tooling[u3] = 0 }
			continue
		}
		oldtp: i32 = 0
		if u3 < len(c.tooling) { oldtp = c.tooling[u3] }
		val: i32 = 0
		if u3 < len(c.tooling) && u2 < len(c.tooling) {
			max2 := itable_get(st, "tp-max", u, u2)
			if max2 != 0 {
				val = (c.tooling[u2] * uucross * itable_get(st, "tp-max", u, u3)) /
					(max2 * 100)
			}
			c.tooling[u3] = val
		}
		_ = oldtp
	}
}

econ_consume_materials_req :: proc(st: ^Init_State, actor_slot, consumer_slot: int, req: []i64) {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		consumer_slot < 0 || consumer_slot >= len(st.units) { return }
	actor := &st.units[actor_slot]
	consumer := &st.units[consumer_slot]
	u2 := int(consumer.utype)
	nm := len(st.materials.rows)
	tsize_global := init_globals_get_int(st, "treasury-size")
	side_slot := int(actor.side)
	for m := 0; m < nm; m += 1 {
		if m >= len(req) { break }
		amtreq := req[m]
		if amtreq == 0 { continue }
		camtavail: i64 = 0
		if m < len(consumer.supply) { camtavail = consumer.supply[m] }
		cstorcap := i64(itable_get(st, "unit-storage-x", u2, m))
		tamtavail: i64 = 0
		if side_slot >= 0 && side_slot < len(st.sides) && m < len(st.sides[side_slot].treasury) {
			if i_side_has_treasury(st, side_slot, m) &&
				itable_get(st, "takes-from-treasury", u2, m) != 0 {
				tamtavail = st.sides[side_slot].treasury[m]
			}
		}
		tsize: i64 = 0
		if side_slot >= 0 && side_slot < len(st.sides) &&
			i_side_has_treasury(st, side_slot, m) &&
			itable_get(st, "gives-to-treasury", u2, m) != 0 {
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
			if side_slot >= 0 && side_slot < len(st.sides) &&
				m < len(st.sides[side_slot].treasury) {
				st.sides[side_slot].treasury[m] -= amtreq
			}
		} else {
			if -amtreq <= (cstorcap - camtavail) {
				consumer.supply[m] -= amtreq
				continue
			} else {
				amtreq += (cstorcap - camtavail)
				consumer.supply[m] = cstorcap
			}
			if tsize > 0 && side_slot >= 0 && side_slot < len(st.sides) &&
				m < len(st.sides[side_slot].treasury) {
				nv := -amtreq + tamtavail
				if nv > tsize { nv = tsize }
				st.sides[side_slot].treasury[m] = nv
				amtreq = tsize - (-amtreq + tamtavail)
			}
		}
		_ = tsize_global
	}
}

econ_consume_materials_table :: proc(st: ^Init_State, actor_slot, consumer_slot: int,
	table_name: string, key_u: int, mult: i32 = 1) {
	nm := len(st.materials.rows)
	req := make([dynamic]i64, nm)
	defer delete(req)
	for m := 0; m < nm; m += 1 {
		req[m] = i64(itable_get(st, table_name, key_u, m)) * i64(mult)
	}
	econ_consume_materials_req(st, actor_slot, consumer_slot, req[:])
}

econ_get_materials_availability :: proc(st: ^Init_State, actor_slot, agent_slot: int,
	avail, availmax: ^[dynamic]i64, agent_treasury: bool = false) {
	nm := len(st.materials.rows)
	clear(avail); clear(availmax)
	for m := 0; m < nm; m += 1 { append(avail, 0); append(availmax, 0) }
	actor := &st.units[actor_slot]
	agent := &st.units[agent_slot]
	u2 := int(agent.utype)
	tside := int(actor.side)
	if agent_treasury { tside = int(agent.side) }
	tsize := init_globals_get_int(st, "treasury-size")
	for m := 0; m < nm; m += 1 {
		if ph_could_take_directly_from_treasury(st, u2, tside, m) {
			avail[m] = st.sides[tside].treasury[m] if tside >= 0 && tside < len(st.sides) && m < len(st.sides[tside].treasury) else 0
			availmax[m] = tsize
		} else if ph_could_take_from_treasury(st, u2, tside, m) {
			ts: i64 = 0
			if tside >= 0 && tside < len(st.sides) && m < len(st.sides[tside].treasury) {
				ts = st.sides[tside].treasury[m]
			}
			ss: i64 = 0
			if m < len(agent.supply) { ss = agent.supply[m] }
			val := ss + ts
			cap := i64(itable_get(st, "unit-storage-x", u2, m))
			if val > cap { val = cap }
			avail[m] = val
			availmax[m] = cap
		} else {
			ss: i64 = 0
			if m < len(agent.supply) { ss = agent.supply[m] }
			avail[m] = ss
			availmax[m] = i64(itable_get(st, "unit-storage-x", u2, m))
		}
	}
}

econ_can_meet_materials :: proc(req, avail, availmax: []i64) -> i32 {
	for m := 0; m < len(req); m += 1 {
		if req[m] > availmax[m] { return RESULT_CANNOT_DO }
		if req[m] > avail[m] { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

econ_materials_req_for_build :: proc(st: ^Init_State, u2, u3, m, cp: int) -> i32 {
	a := itable_get(st, "material-to-build", u2, m)
	b := itable_get(st, "consumption-per-cp", u3, m) * i32(cp) +
		itable_get(st, "consumption-per-built", u3, m) +
		itable_get(st, "consumption-per-build", u2, m)
	return max(a, b)
}

econ_could_create :: proc(st: ^Init_State, u, u2: int) -> bool {
	if itable_get(st, "create-as-build", u, u2) != 0 {
		if itable_get(st, "can-build", u, u2) == 0 ||
			itable_get(st, "cp-per-build", u, u2) < 0 {
			return false
		}
	} else {
		if itable_get(st, "can-create", u, u2) == 0 ||
			itable_get(st, "cp-on-creation", u, u2) < 0 {
			return false
		}
	}
	if itable_get(st, "tp-to-build", u, u2) > 0 && !econ_could_toolup_for(st, u, u2) {
		return false
	}
	return true
}

econ_could_build :: proc(st: ^Init_State, u, u2: int) -> bool {
	if itable_get(st, "can-build", u, u2) == 0 { return false }
	if itable_get(st, "cp-per-build", u, u2) <= 0 { return false }
	if itable_get(st, "tp-to-build", u, u2) != 0 && !econ_could_toolup_for(st, u, u2) {
		return false
	}
	return true
}

econ_could_repair_type :: proc(st: ^Init_State, u, u2: int) -> bool {
	return itable_get(st, "can-repair", u, u2) != 0 &&
		itable_get(st, "hp-per-repair", u, u2) > 0
}

econ_can_toolup_for :: proc(st: ^Init_State, actor_slot, constructor_slot, u3: int) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		constructor_slot < 0 || constructor_slot >= len(st.units) { return RESULT_ERROR }
	if u3 < 0 || u3 >= len(st.units_def.rows) { return RESULT_ERROR }
	rslt := econ_can_act(st, actor_slot, constructor_slot)
	if rslt != RESULT_OK { return rslt }
	c := &st.units[constructor_slot]
	u := int(st.units[actor_slot].utype)
	u2 := int(c.utype)
	tpt := itable_get(st, "tp-per-toolup", u2, u3)
	if econ_has_enough_tooling(st, constructor_slot, u3) { return RESULT_OK }
	if !econ_could_toolup_for(st, u2, u3) { return RESULT_CANNOT_DO }
	acpcost := itable_get(st, "acp-to-toolup", u2, u3)
	if !econ_type_acp_indep(st, u2) && acpcost > 0 {
		if !action_can_have_enough_acp(st, actor_slot, acpcost) { return RESULT_CANNOT_DO }
		if !action_has_enough_acp(st, actor_slot, acpcost) { return RESULT_NO_ACP }
	}
	si := int(st.units[actor_slot].side)
	if !econ_side_can_build(st, si, u3) { return RESULT_CANNOT_DO }
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, constructor_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	for m := 0; m < nm; m += 1 {
		r := itable_get(st, "consumption-per-tooledup", u3, m) +
			itable_get(st, "consumption-per-toolup", u2, m) +
			tpt * itable_get(st, "consumption-per-tp", u2, m)
		req[m] = i64(max(itable_get(st, "material-to-toolup", u2, m), r))
	}
	return econ_can_meet_materials(req[:], avail[:], availmax[:])
}

econ_creator_always_dies_on_creation :: proc(st: ^Init_State, u, new_u: int) -> bool {
	if itable_get(st, "hp-to-garrison", u, new_u) >= i32(i_u_prop_int(st, u, "hp-max")) &&
		itable_get(st, "cp-on-creation", u, new_u) >= i32(i_u_prop_int(st, new_u, "cp")) {
		return true
	}
	return false
}

econ_can_create_common :: proc(st: ^Init_State, actor_slot, creator_slot, u3: int,
	x, y: i32, could: bool, acpcost_spcl: i32, mreq_spcl: []i64) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		creator_slot < 0 || creator_slot >= len(st.units) { return RESULT_ERROR }
	if u3 < 0 || u3 >= len(st.units_def.rows) { return RESULT_ERROR }
	if !i_inside_area(st, x, y) { return RESULT_MOVE_CANNOT_LEAVE_WORLD }
	rslt := econ_can_act(st, actor_slot, creator_slot)
	if rslt != RESULT_OK { return rslt }
	actor := &st.units[actor_slot]
	creator := &st.units[creator_slot]
	u := int(actor.utype)
	u2 := int(creator.utype)
	side_slot := int(actor.side)
	cab := itable_get(st, "create-as-build", u2, u3) != 0
	if !could && !econ_could_create(st, u2, u3) { return RESULT_CANNOT_DO }
	if side_slot < 0 || side_slot >= len(st.sides) ||
		u3 >= len(st.sides[side_slot].could_construct) ||
		st.sides[side_slot].could_construct[u3] == 0 {
		return RESULT_CANNOT_DO
	}
	rng := itable_get(st, "build-range", u2, u3) if cab else itable_get(st, "create-range", u2, u3)
	if i_distance(st, creator.x, creator.y, x, y) > rng { return RESULT_TOO_FAR }
	acpcost := i32(0)
	if acpcost_spcl < 0 {
		acpcost = i32(itable_get(st, "acp-to-build", u2, u3) if cab else itable_get(st, "acp-to-create", u2, u3))
	} else {
		acpcost = acpcost_spcl
	}
	if !econ_type_acp_indep(st, u2) && acpcost > 0 {
		if !action_can_have_enough_acp(st, actor_slot, acpcost) { return RESULT_CANNOT_DO }
		if !action_has_enough_acp(st, actor_slot, acpcost) { return RESULT_NO_ACP }
	}
	if !econ_side_can_build(st, side_slot, u3) { return RESULT_CANNOT_DO }
	if !econ_new_unit_allowed_on_side(st, u3, side_slot) { return RESULT_CANNOT_DO }
	if econ_can_toolup_for(st, actor_slot, creator_slot, u3) != RESULT_OK {
		return RESULT_CANNOT_DO
	}
	if !econ_has_enough_tooling(st, creator_slot, u3) { return RESULT_CONSTRUCT_NO_TOOLING }
	if int(creator.transport_id) >= 0 {
		tr := &st.units[int(creator.transport_id)]
		if itable_get(st, "occupant-can-construct", int(tr.utype), u2) == 0 {
			return RESULT_CANNOT_DO
		}
	}
	cp := itable_get(st, "cp-per-build", u2, u3) if cab else itable_get(st, "cp-on-creation", u2, u3)
	ucp := i32(i_u_prop_int(st, u3, "cp"))
	if cp > ucp { cp = ucp }
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, creator_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	if len(mreq_spcl) < nm {
		for m := 0; m < nm; m += 1 {
			if cab {
				req[m] = i64(econ_materials_req_for_build(st, u2, u3, m, int(cp)))
			} else {
				r := itable_get(st, "consumption-per-cp", u3, m) * i32(cp) +
					itable_get(st, "consumption-on-creation", u3, m) +
					itable_get(st, "consumption-per-create", u2, m)
				req[m] = i64(max(itable_get(st, "material-to-create", u2, m), r))
			}
		}
	} else {
		for m := 0; m < nm; m += 1 { req[m] = mreq_spcl[m] }
	}
	rslt = econ_can_meet_materials(req[:], avail[:], availmax[:])
	if rslt != RESULT_OK { return rslt }
	_ = u
	_ = creator
	return RESULT_OK
}

econ_can_build :: proc(st: ^Init_State, actor_slot, builder_slot, buildee_slot: int) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		builder_slot < 0 || builder_slot >= len(st.units) ||
		buildee_slot < 0 || buildee_slot >= len(st.units) { return RESULT_ERROR }
	if !i_hu_in_play(st, buildee_slot) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	builder := &st.units[builder_slot]
	buildee := &st.units[buildee_slot]
	u2 := int(builder.utype)
	u3 := int(buildee.utype)
	rslt := econ_can_act(st, actor_slot, builder_slot)
	if rslt != RESULT_OK { return rslt }
	if !econ_could_build(st, u2, u3) { return RESULT_CANNOT_DO }
	si := int(actor.side)
	if si < 0 || si >= len(st.sides) || u3 >= len(st.sides[si].could_construct) ||
		st.sides[si].could_construct[u3] == 0 {
		return RESULT_CANNOT_DO
	}
	if econ_can_toolup_for(st, actor_slot, builder_slot, u3) != RESULT_OK {
		return RESULT_CANNOT_DO
	}
	if !econ_has_enough_tooling(st, builder_slot, u3) { return RESULT_CONSTRUCT_NO_TOOLING }
	tr := int(builder.transport_id)
	if tr >= 0 && tr != buildee_slot {
		if itable_get(st, "occupant-can-construct", int(st.units[tr].utype), u2) == 0 {
			return RESULT_CANNOT_DO
		}
	}
	if i_distance(st, builder.x, builder.y, buildee.x, buildee.y) >
		itable_get(st, "build-range", u2, u3) {
		return RESULT_TOO_FAR
	}
	acp := itable_get(st, "acp-to-build", u2, u3)
	if !econ_type_acp_indep(st, u2) && acp > 0 {
		if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
		if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	}
	cp := itable_get(st, "cp-per-build", u2, u3)
	rem := i32(i_u_prop_int(st, u3, "cp")) - buildee.cp
	if cp > rem { cp = rem }
	return econ_can_build_materials(st, actor_slot, builder_slot, u2, u3, cp)
}

econ_can_build_materials :: proc(st: ^Init_State, actor_slot, builder_slot: int,
	u2, u3: int, cp: i32) -> i32 {
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, builder_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	for m := 0; m < nm; m += 1 {
		req[m] = i64(econ_materials_req_for_build(st, u2, u3, m, int(cp)))
	}
	return econ_can_meet_materials(req[:], avail[:], availmax[:])
}

econ_can_any_repair_common :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		repairer_slot < 0 || repairer_slot >= len(st.units) ||
		repairee_slot < 0 || repairee_slot >= len(st.units) { return RESULT_ERROR }
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	if ph_enemy_side(st, int(repairer.side), int(repairee.side)) { return RESULT_CANNOT_DO }
	rslt := econ_can_act(st, actor_slot, repairer_slot)
	if rslt != RESULT_OK { return rslt }
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, repairer_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	for m := 0; m < nm; m += 1 {
		r2 := itable_get(st, "consumption-per-repaired", u3, m) +
			itable_get(st, "consumption-per-repair", u2, m)
		req[m] = i64(max(itable_get(st, "material-to-repair", u2, m), r2))
	}
	return econ_can_meet_materials(req[:], avail[:], availmax[:])
}

econ_can_change_type_to_type :: proc(st: ^Init_State, u, u2, side_slot: int) -> i32 {
	if !econ_could_change_type_to(st, u, u2) && u2 != int(i_u_prop_int(st, u, "auto-upgrade-to")) {
		return RESULT_CANNOT_DO
	}
	turn := i32(init_globals_get_int(st, "turn"))
	if turn < itable_get(st, "turn-to-change-type", u, u2) { return RESULT_NO_MATERIAL }
	if !i_type_allowed_on_side(st, u2, side_slot) { return RESULT_CANNOT_DO }
	if i_u_prop_int(st, u, "cxp-max") < i64(itable_get(st, "cxp-to-change-type", u, u2)) {
		return RESULT_CANNOT_DO
	}
	if i_u_prop_int(st, u2, "tech-max") < i_u_prop_int(st, u2, "tech-to-change-type-to") {
		return RESULT_CANNOT_DO
	}
	tech: i64 = 0
	if side_slot >= 0 && side_slot < len(st.sides) && u2 < len(st.sides[side_slot].tech) {
		tech = i64(st.sides[side_slot].tech[u2])
	}
	if tech < i_u_prop_int(st, u2, "tech-to-change-type-to") { return RESULT_NO_MATERIAL }
	na := len(st.advances.rows)
	for a := 0; a < na; a += 1 {
		if itable_get(st, "advance-to-change-type", u, a) == 0 { continue }
		if !i_side_advance_done(st, side_slot, a) { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

econ_could_change_type_to :: proc(st: ^Init_State, u, u2: int) -> bool {
	return itable_get(st, "can-change-type-to", u, u2) != 0
}

econ_can_change_type :: proc(st: ^Init_State, actor_slot, morpher_slot, u3: int, at_turn_start: bool) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, morpher_slot) { return RESULT_ERROR }
	if u3 < 0 || u3 >= len(st.units_def.rows) { return RESULT_ERROR }
	rslt := econ_can_act(st, actor_slot, morpher_slot)
	if rslt != RESULT_OK { return rslt }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[morpher_slot].utype)
	if !at_turn_start && itable_get(st, "can-change-type-to", u2, u3) == 0 {
		return RESULT_CANNOT_DO
	}
	if at_turn_start && u3 != int(i_u_prop_int(st, u2, "auto-upgrade-to")) {
		return RESULT_CANNOT_DO
	}
	si := int(st.units[actor_slot].side)
	rslt = econ_can_change_type_to_type(st, u2, u3, si)
	if rslt != RESULT_OK { return rslt }
	acp := itable_get(st, "acp-to-change-type", u2, u3)
	if !at_turn_start && !econ_type_acp_indep(st, u) &&
		!action_has_enough_acp(st, actor_slot, acp) {
		return RESULT_NO_ACP
	}
	morpher := &st.units[morpher_slot]
	if morpher.size < itable_get(st, "size-to-change-type", u2, u3) { return RESULT_NO_MATERIAL }
	if morpher.cxp < itable_get(st, "cxp-to-change-type", u2, u3) { return RESULT_NO_MATERIAL }
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, morpher_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	for m := 0; m < nm; m += 1 {
		req[m] = i64(max(itable_get(st, "material-to-change-type", u2, m),
			itable_get(st, "consumption-per-change-type", u2, m)))
	}
	rslt = econ_can_meet_materials(req[:], avail[:], availmax[:])
	if rslt != RESULT_OK { return rslt }
	nu := len(st.units_def.rows)
	tmp := make([]i32, nu); defer delete(tmp)
	for u4 := 0; u4 < nu; u4 += 1 {
		tmp[u4] = itable_get(st, "occupants-to-change-type", u2, u4)
	}
	occ := int(morpher.occupant)
	for occ >= 0 && occ < len(st.units) {
		u4 := int(st.units[occ].utype)
		if itable_get(st, "occupants-to-change-type", u2, u4) != 0 {
			tmp[u4] -= 1
		}
		occ = int(st.units[occ].nexthere)
	}
	for v in tmp {
		if v != 0 { return RESULT_NO_MATERIAL }
	}
	return rslt
}

// ---- Runtime unit creation and completion ----

econ_create_runtime_unit :: proc(st: ^Init_State, ut: int) -> int {
	slot := init_unit_alloc(st, ut, false)
	if slot < 0 { return -1 }
	nm := len(st.materials.rows)
	u := &st.units[slot]
	resize(&u.supply, nm)
	for i := 0; i < nm; i += 1 { u.supply[i] = 0 }
	resize(&u.production, nm)
	for i := 0; i < nm; i += 1 { u.production[i] = 0 }
	// create_unit(type, FALSE) leaves the unit without actorstate/plan.
	u.act_present = false
	u.plan_present = false
	return slot
}

econ_set_created_unit_props :: proc(st: ^Init_State, new_slot, creator_slot, side_slot: int) {
	if new_slot < 0 || new_slot >= len(st.units) ||
		creator_slot < 0 || creator_slot >= len(st.units) { return }
	nu := &st.units[new_slot]
	creator := &st.units[creator_slot]
	u2 := int(creator.utype)
	u3 := int(nu.utype)
	nm := len(st.materials.rows)
	if len(nu.supply) < nm { resize(&nu.supply, nm) }
	for m := 0; m < nm; m += 1 { nu.supply[m] = 0 }
	nu.hp = 1
	nu.hp2 = 1
	nu.alive = true
	if itable_get(st, "create-as-build", u2, u3) != 0 {
		nu.cp = itable_get(st, "cp-per-build", u2, u3)
	} else {
		nu.cp = itable_get(st, "cp-on-creation", u2, u3)
	}
	init_unit_set_side(st, new_slot, side_slot)
	if side_slot >= 0 && side_slot < len(st.sides) {
		nu.origside = st.sides[side_slot].id
	}
	i_assign_unit_number(st, new_slot)
	for m := 0; m < nm; m += 1 {
		amt := nu.supply[m]
		cs := i64(itable_get(st, "supply-on-creation", u3, m))
		if amt < cs { amt = cs }
		cap := i64(itable_get(st, "unit-storage-x", u3, m))
		if amt > cap { amt = cap }
		nu.supply[m] = amt
	}
	morale_max_new := i_u_prop_int(st, u3, "morale-max")
	if morale_max_new > 0 {
		morale_max_creator := i_u_prop_int(st, u2, "morale-max")
		if morale_max_creator > 0 {
			mfrac := i32((i64(creator.morale) * 100) / morale_max_creator)
			mor := i32((i64(itable_get(st, "morale-on-creation", u2, u3)) * i64(mfrac)) / 100)
			nu.morale = i32((i64(mor) * morale_max_new) / 100)
		} else {
			nu.morale = i32(morale_max_new)
		}
	}
}

econ_do_create_common_1 :: proc(st: ^Init_State, actor_slot, creator_slot, creation_slot: int,
	cp_spcl: i32 = -1, acpcost_spcl: i32 = -1, mreq_spcl: []i64 = nil) {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		creator_slot < 0 || creator_slot >= len(st.units) ||
		creation_slot < 0 || creation_slot >= len(st.units) { return }
	creator := &st.units[creator_slot]
	creation := &st.units[creation_slot]
	u2 := int(creator.utype)
	u3 := int(creation.utype)
	cab := itable_get(st, "create-as-build", u2, u3) != 0
	cp := itable_get(st, "cp-per-build", u2, u3) if cab else itable_get(st, "cp-on-creation", u2, u3)
	ucp := i32(i_u_prop_int(st, u3, "cp"))
	if cp > ucp { cp = ucp }
	acp: i32 = 0
	if acpcost_spcl < 0 {
		acp = i32(itable_get(st, "acp-to-build", u2, u3) if cab else itable_get(st, "acp-to-create", u2, u3))
	} else {
		acp = acpcost_spcl
	}
	action_use_up_acp(st, actor_slot, acp)
	if len(mreq_spcl) == 0 {
		if cab {
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-per-cp", u3, cp)
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-per-built", u3, 1)
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-per-build", u2, 1)
		} else {
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-per-cp", u3, cp)
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-on-creation", u3, 1)
			econ_consume_materials_table(st, actor_slot, creator_slot, "consumption-per-create", u2, 1)
		}
	} else {
		econ_consume_materials_req(st, actor_slot, creator_slot, mreq_spcl)
	}
	side_slot := int(st.units[actor_slot].side)
	econ_set_created_unit_props(st, creation_slot, creator_slot, side_slot)
	creator = &st.units[creator_slot]
	creation = &st.units[creation_slot]
	creator.creation_id = creation.id
	if cp_spcl < 0 {
		if itable_get(st, "builder-can-reuse-cp", u2, u3) != 0 {
			cap := i64(i_u_prop_int(st, u3, "cp")) - i64(creation.cp)
			add := creator.cp_stash
			if add > cap { add = cap }
			creation.cp += i32(add)
			creator.cp_stash -= add
		}
	} else {
		creation.cp = cp_spcl
	}
}

econ_do_create_common_2 :: proc(st: ^Init_State, actor_slot, creator_slot, creation_slot: int) {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		creator_slot < 0 || creator_slot >= len(st.units) ||
		creation_slot < 0 || creation_slot >= len(st.units) { return }
	creator := &st.units[creator_slot]
	creation := &st.units[creation_slot]
	u3 := int(creation.utype)
	if i_hu_completed(st, creation_slot) {
		if itable_get(st, "constructor-absorbed-by", int(creator.utype), u3) != 0 {
			cm_garrison_unit(st, creator_slot, creation_slot)
		}
		econ_make_unit_complete(st, creation_slot)
	} else {
		si := int(st.units[actor_slot].side)
		sid: i32 = 0
		if si >= 0 && si < len(st.sides) { sid = st.sides[si].id }
		obs: i32 = 0
		if sid >= 0 && sid < 32 { obs = i32(1) << u32(sid) }
		ph_record_event_n(st, 12, obs, []i32{ sid, st.units[creation_slot].id })
	}
	a := &st.units[actor_slot]
	if a.used && a.alive && a.hp > 0 {
		i_count_gain(st, int(a.side), u3, 1)
	}
}

econ_do_grant_occs_on_completion :: proc(st: ^Init_State, unit_slot: int) {
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	if !i_hu_in_play(st, unit_slot) { return }
	u := int(st.units[unit_slot].utype)
	nu := len(st.units_def.rows)
	nm := len(st.materials.rows)
	zero_req := make([dynamic]i64, nm)
	defer delete(zero_req)
	for m := 0; m < nm; m += 1 { zero_req[m] = 0 }
	for u2 := 0; u2 < nu; u2 += 1 {
		c1 := itable_get(st, "complete-occs-on-completion", u, u2)
		c2 := itable_get(st, "alt-complete-occs-on-completion", u, u2)
		i1 := itable_get(st, "incomplete-occs-on-completion", u, u2)
		i2 := itable_get(st, "alt-incomplete-occs-on-completion", u, u2)
		if c1 == 0 && c2 == 0 && i1 == 0 && i2 == 0 { continue }
		if !i_can_occupy_transport(st, u2, unit_slot) { continue }
		imax := i_prob_fraction(st, c1)
		rd := i_roll_dice1(st, i16(c2))
		if rd > 0 { imax += rd }
		for _i := 0; _i < int(imax); _i += 1 {
			if !i_can_occupy_transport(st, u2, unit_slot) { break }
			if econ_can_create_common(st, unit_slot, unit_slot, u2,
				st.units[unit_slot].x, st.units[unit_slot].y, true, 0, zero_req[:]) != RESULT_OK {
				break
			}
			cs := econ_create_runtime_unit(st, u2)
			if cs < 0 { break }
			econ_do_create_common_1(st, unit_slot, unit_slot, cs,
				i32(i_u_prop_int(st, u2, "cp")), 0, zero_req[:])
			_ = i_enter_transport(st, cs, unit_slot)
			econ_do_create_common_2(st, unit_slot, unit_slot, cs)
		}
		imax = i_prob_fraction(st, i1)
		rd = i_roll_dice1(st, i16(i2))
		if rd > 0 { imax += rd }
		for _i := 0; _i < int(imax); _i += 1 {
			if !i_can_occupy_transport(st, u2, unit_slot) { break }
			if econ_can_create_common(st, unit_slot, unit_slot, u2,
				st.units[unit_slot].x, st.units[unit_slot].y, true, 0, zero_req[:]) != RESULT_OK {
				break
			}
			cs := econ_create_runtime_unit(st, u2)
			if cs < 0 { break }
			econ_do_create_common_1(st, unit_slot, unit_slot, cs, 0, 0, zero_req[:])
			_ = i_enter_transport(st, cs, unit_slot)
			econ_do_create_common_2(st, unit_slot, unit_slot, cs)
		}
	}
}

econ_make_unit_complete :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	if !i_hu_in_play(st, slot) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	u.cp = i32(i_u_prop_int(st, ut, "cp"))
	hpmax := i32(i_u_prop_int(st, ut, "hp-max"))
	u.hp = hpmax
	u.hp2 = hpmax
	u.alive = hpmax > 0
	i_make_up_unit_name(st, slot)
	if st.view_sim.active {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), -1, -1, u.x, u.y)
	}
	i_kick_out_enemy_users(st, int(u.side), u.x, u.y)
	if econ_u_is_transport(st, ut) {
		econ_update_cancarry_vector(st, int(u.side))
	}
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		cs := i64(itable_get(st, "supply-on-completion", ut, m))
		if u.supply[m] < cs { u.supply[m] = cs }
		cap := i64(itable_get(st, "unit-storage-x", ut, m))
		if u.supply[m] > cap { u.supply[m] = cap }
	}
	econ_do_grant_occs_on_completion(st, slot)
	u = &st.units[slot]
	if int(u.transport_id) >= 0 {
		for m := 0; m < nm; m += 1 {
			i_try_transfer_aux(st, int(u.transport_id), slot, m)
		}
	}
	i_init_unit_actorstate_reset(st, slot)
	i_init_unit_plan(st, slot)
	u = &st.units[slot]
	if u.act_present {
		i_set_unit_acp_for_turn(st, slot)
	}
	u = &st.units[slot]
	si := int(u.side)
	// Historical make_unit_complete puts this unit into the side action
	// vector immediately when it has positive init ACP.
	if u.act_present && u.initacp > 0 && si >= 0 && si < len(st.sides) {
		for len(st.action_vectors) <= si { append(&st.action_vectors, make([dynamic]i32)) }
		append(&st.action_vectors[si], i32(slot))
	}
	sid: i32 = 0
	if si >= 0 && si < len(st.sides) { sid = st.sides[si].id }
	obs: i32 = 0
	// Historical loop adds the unit's own side bit whenever own side or a
	// trusted side matches; own side always matches.
	if si >= 0 && si < len(st.sides) {
		if sid >= 0 && sid < 32 { obs = i32(1) << u32(sid) }
	}
	ph_record_event_n(st, 13, obs, []i32{ sid, u.id })
	if i_inside_area(st, u.x, u.y) {
		i_sim_all_see_cell(st, &st.view_sim, u.x, u.y)
	}
}

// ---- Material distribution ----

econ_stack_next :: proc(st: ^Init_State, cur: int) -> int {
	if cur < 0 || cur >= len(st.units) { return -1 }
	u := &st.units[cur]
	if int(u.occupant) >= 0 { return int(u.occupant) }
	if int(u.nexthere) >= 0 { return int(u.nexthere) }
	t := int(u.transport_id)
	if t >= 0 {
		if int(st.units[t].nexthere) >= 0 { return int(st.units[t].nexthere) }
		t2 := int(st.units[t].transport_id)
		if t2 >= 0 {
			if int(st.units[t2].nexthere) >= 0 { return int(st.units[t2].nexthere) }
			t3 := int(st.units[t2].transport_id)
			if t3 >= 0 && int(st.units[t3].nexthere) >= 0 {
				return int(st.units[t3].nexthere)
			}
		}
	}
	return -1
}

econ_collect_stack_with_occs :: proc(st: ^Init_State, x, y: i32, out: ^[dynamic]int) {
	clear(out)
	cur := i_stack_at(st, x, y)
	guard := 0
	for cur >= 0 && guard < 100000 {
		append(out, cur)
		nxt := econ_stack_next(st, cur)
		if nxt < 0 || nxt == cur { break }
		cur = nxt
		guard += 1
	}
}

econ_collect_occs_with_occs :: proc(st: ^Init_State, root_slot: int, out: ^[dynamic]int) {
	clear(out)
	if root_slot < 0 || root_slot >= len(st.units) { return }
	cur := int(st.units[root_slot].occupant)
	limit := int(st.units[root_slot].nexthere)
	guard := 0
	for cur >= 0 && cur != limit && guard < 100000 {
		append(out, cur)
		nxt := econ_stack_next(st, cur)
		if nxt < 0 || nxt == cur { break }
		cur = nxt
		guard += 1
	}
}

econ_give_away :: proc(st: ^Init_State, slot: int, m: int, amt_in: i32) -> i32 {
	if amt_in <= 0 { return amt_in }
	u := &st.units[slot]
	space := itable_get(st, "unit-storage-x", int(u.utype), m) - i32(u.supply[m])
	add := amt_in if amt_in < space else space
	u.supply[m] += i64(add)
	return amt_in - add
}

econ_distribute_material :: proc(st: ^Init_State, slot: int, m: int, amt_in: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	amt := amt_in
	tr := int(u.transport_id)
	if tr >= 0 {
		amt = econ_give_away(st, tr, m, amt)
		tr2 := int(st.units[tr].transport_id)
		if tr2 >= 0 { amt = econ_give_away(st, tr2, m, amt) }
	}
	slots := make([dynamic]int)
	defer delete(slots)
	if i_in_area(st, u.x, u.y) {
		econ_collect_stack_with_occs(st, u.x, u.y, &slots)
		for u2 in slots {
			if amt <= 0 { break }
			if u2 != slot && i_unit_trusts_unit(st, slot, u2) {
				amt = econ_give_away(st, u2, m, amt)
			}
		}
		// Then any unit in an adjacent cell (top-level stack only).
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			if amt <= 0 { break }
			x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
			if !ok { continue }
			cur := i_stack_at(st, x1, y1)
			for cur >= 0 {
				if amt <= 0 { break }
				next := int(st.units[cur].nexthere)
				if i_unit_trusts_unit(st, slot, cur) {
					amt = econ_give_away(st, cur, m, amt)
				}
				cur = next
			}
		}
		// Then any unit within out-length range, including occupants.
		outlen := itable_get(st, "out-length", int(u.utype), m)
		done := false
		x1 := u.x - outlen
		for x1 <= u.x + outlen && !done {
			y1 := max(u.y - outlen, u.y - outlen + u.x - x1)
			yend := min(u.y + outlen, u.y + outlen + u.x - x1)
			for y1 <= yend {
				if amt <= 0 { done = true; break }
				if i_inside_area(st, x1, y1) {
					if init_globals_get_int(st, "see-all") != 0 ||
						i_terrain_view_val(st, int(u.side), x1, y1) != 0 {
						dist := i_distance(st, u.x, u.y, x1, y1)
						econ_collect_stack_with_occs(st, x1, y1, &slots)
						for u2 in slots {
							if amt <= 0 { break }
							uu := &st.units[u2]
							if ph_is_active(st, u2) &&
								i_unit_trusts_unit(st, slot, u2) &&
								itable_get(st, "in-length", int(uu.utype), m) >= dist {
								amt = econ_give_away(st, u2, m, amt)
							}
						}
					}
				}
				y1 += 1
			}
			x1 += 1
		}
	}
}

// ---- Economy action checks/effects ----

econ_check_produce_action :: proc(st: ^Init_State, actor_slot, producer_slot: int, m, amount: i32) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, producer_slot) { return RESULT_ERROR }
	if m < 0 || int(m) >= len(st.materials.rows) { return RESULT_ERROR }
	producer := &st.units[producer_slot]
	ut := int(producer.utype)
	acp := itable_get(st, "acp-to-produce", ut, int(m))
	if acp < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	if itable_get(st, "material-per-production", ut, int(m)) < 1 { return RESULT_CANNOT_DO }
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	nm := len(st.materials.rows)
	for s := 0; s < nm; s += 1 {
		need := i64(itable_get(st, "material-to-produce", ut, s))
		have: i64 = 0
		if s < len(producer.supply) { have = producer.supply[s] }
		if have < need { return RESULT_NO_MATERIAL }
	}
	_ = amount
	return RESULT_OK
}

econ_do_produce_action :: proc(st: ^Init_State, actor_slot, producer_slot: int, m, amount: i32) -> i32 {
	producer := &st.units[producer_slot]
	ut := int(producer.utype)
	amt := min(amount, i32(itable_get(st, "material-per-production", ut, int(m))))
	space := i32(i64(itable_get(st, "unit-storage-x", ut, int(m))) - producer.supply[m])
	add := min(amt, space)
	producer.supply[m] += i64(add)
	excess := amt - space
	if excess > 0 {
		if i64(excess) > producer.supply[m] { excess = i32(producer.supply[m]) }
		producer.supply[m] -= i64(excess)
		econ_distribute_material(st, producer_slot, int(m), excess)
	}
	space = i32(i64(itable_get(st, "unit-storage-x", ut, int(m))) - producer.supply[m])
	producer.supply[m] += i64(min(excess, space))
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-produce", ut, int(m)))
	return RESULT_DONE
}

econ_extract_one_round :: proc(st: ^Init_State, extractor_slot: int, x, y, m, amount: i32) -> i32 {
	ext := &st.units[extractor_slot]
	ut := int(ext.utype)
	space := i32(i64(itable_get(st, "unit-storage-x", ut, int(m))) - ext.supply[m])
	found: i32 = 0
	if i_material_cell_defined(st, int(m)) && i_material_at(st, x, y, int(m)) > 0 {
		oldamt := i32(i_material_at(st, x, y, int(m)))
		amt := min(amount, oldamt)
		add := min(amt, space)
		ext.supply[m] += i64(add)
		newamt := oldamt - add
		found += add
		space -= add
		i_set_material_at(st, x, y, int(m), i64(newamt))
		t := int(i_terrain_at(st, x, y))
		if newamt == 0 &&
			init_rng_probability(st, itable_get(st, "change-on-exhaustion-chance", t, int(m))) {
			newt := itable_get(st, "terrain-exhaustion-type", t, int(m))
			if newt != ECON_NONTTYPE {
				cm_change_terrain_type(st, x, y, newt)
			}
		}
	}
	if amount - found > 0 && space > 0 &&
		init_globals_get_int(st, "no-indepside-ingame") != 0 {
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			if amount - found == 0 || space == 0 { break }
			next := int(st.units[cur].nexthere)
			uu := &st.units[cur]
			if i_hu_in_play(st, cur) && i_side_slot_is_indep(st, int(uu.side)) &&
				uu.supply[m] >= 0 {
				oldamt := i32(uu.supply[m])
				amt := min(amount - found, oldamt)
				add := min(amt, space)
				extractor := &st.units[extractor_slot]
				extractor.supply[m] += i64(add)
				found += add
				uu.supply[m] = i64(oldamt - add)
				space -= add
			}
			cur = next
		}
	}
	return found
}

econ_check_extract_action :: proc(st: ^Init_State, actor_slot, extractor_slot: int, x, y, m, amount: i32) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, extractor_slot) { return RESULT_ERROR }
	if m < 0 || int(m) >= len(st.materials.rows) { return RESULT_ERROR }
	ext := &st.units[extractor_slot]
	ut := int(ext.utype)
	acp := itable_get(st, "acp-to-extract", ut, int(m))
	if acp < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	nm := len(st.materials.rows)
	for s := 0; s < nm; s += 1 {
		need := i64(itable_get(st, "material-to-extract", ut, s))
		have: i64 = 0
		if s < len(ext.supply) { have = ext.supply[s] }
		if have < need { return RESULT_NO_MATERIAL }
	}
	found: i64 = 0
	if i_material_cell_defined(st, int(m)) && i_material_at(st, x, y, int(m)) > 0 {
		found += i_material_at(st, x, y, int(m))
	}
	if init_globals_get_int(st, "no-indepside-ingame") != 0 {
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			uu := &st.units[cur]
			if i_hu_in_play(st, cur) && i_side_slot_is_indep(st, int(uu.side)) &&
				uu.supply[m] > 0 {
				found += uu.supply[m]
			}
			cur = next
		}
	}
	if found >= i64(amount) { return RESULT_OK }
	return RESULT_EXTRACT_NO_SOURCE
}

econ_do_extract_action :: proc(st: ^Init_State, actor_slot, extractor_slot: int, x, y, m, amount: i32) -> i32 {
	ext := &st.units[extractor_slot]
	ut := int(ext.utype)
	found := econ_extract_one_round(st, extractor_slot, x, y, m, amount)
	excess := amount - found
	space := i32(i64(itable_get(st, "unit-storage-x", ut, int(m))) - ext.supply[m])
	if space == 0 && excess > 0 {
		if i64(excess) > ext.supply[m] { excess = i32(ext.supply[m]) }
		ext.supply[m] -= i64(excess)
		econ_distribute_material(st, extractor_slot, int(m), excess)
	}
	found += econ_extract_one_round(st, extractor_slot, x, y, m, excess)
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-extract", ut, int(m)))
	if found < amount {
		return RESULT_ERROR
	}
	return RESULT_DONE
}

econ_transfer_supply :: proc(st: ^Init_State, from_slot, to_slot, m: int, amount_in: i32) -> i32 {
	from := &st.units[from_slot]
	to := &st.units[to_slot]
	origfrom := i32(from.supply[m])
	origto := i32(to.supply[m])
	amount := min(amount_in, origfrom)
	um := itable_get(st, "unload-max", int(from.utype), m)
	if um >= 0 { amount = min(amount, um) }
	lm := itable_get(st, "load-max", int(to.utype), m)
	if lm >= 0 { amount = min(amount, lm) }
	cap := itable_get(st, "unit-storage-x", int(to.utype), m)
	amt2 := min(amount, cap - origto)
	from.supply[m] -= i64(amt2)
	to.supply[m] += i64(amt2)
	return amt2
}

econ_check_transfer_action :: proc(st: ^Init_State, actor_slot, from_slot, to_slot: int, m, amount: i32) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, from_slot) { return RESULT_ERROR }
	if m < 0 || int(m) >= len(st.materials.rows) { return RESULT_ERROR }
	if amount == 0 { return RESULT_ERROR }
	if !i_hu_in_play(st, to_slot) { return RESULT_ERROR }
	from := &st.units[from_slot]
	to := &st.units[to_slot]
	if amount > 0 {
		if itable_get(st, "acp-to-unload", int(from.utype), int(m)) < 1 { return RESULT_CANNOT_DO }
		if to.act_present && itable_get(st, "acp-to-load", int(to.utype), int(m)) < 1 {
			return RESULT_CANNOT_DO
		}
		if !action_can_have_enough_acp(st, actor_slot,
			itable_get(st, "acp-to-unload", int(from.utype), int(m))) {
			return RESULT_CANNOT_DO
		}
		if from.supply[m] <= 0 { return RESULT_ERROR }
		if itable_get(st, "unit-storage-x", int(to.utype), int(m)) == 0 { return RESULT_ERROR }
	} else {
		if itable_get(st, "acp-to-load", int(from.utype), int(m)) < 1 { return RESULT_CANNOT_DO }
		if to.act_present && itable_get(st, "acp-to-unload", int(to.utype), int(m)) < 1 {
			return RESULT_CANNOT_DO
		}
		if !action_can_have_enough_acp(st, actor_slot,
			itable_get(st, "acp-to-unload", int(to.utype), int(m))) {
			return RESULT_CANNOT_DO
		}
		if to.supply[m] <= 0 { return RESULT_ERROR }
		if itable_get(st, "unit-storage-x", int(from.utype), int(m)) == 0 { return RESULT_ERROR }
	}
	if !action_has_enough_acp(st, actor_slot, 1) { return RESULT_NO_ACP }
	return RESULT_OK
}

econ_do_transfer_action :: proc(st: ^Init_State, actor_slot, from_slot, to_slot: int, m, amount: i32) -> i32 {
	actual: i32 = 0
	if amount > 0 {
		actual = econ_transfer_supply(st, from_slot, to_slot, int(m), amount)
		action_use_up_acp(st, actor_slot,
			itable_get(st, "acp-to-unload", int(st.units[from_slot].utype), int(m)))
	} else {
		actual = econ_transfer_supply(st, to_slot, from_slot, int(m), -amount)
		action_use_up_acp(st, actor_slot,
			itable_get(st, "acp-to-unload", int(st.units[to_slot].utype), int(m)))
	}
	if actual == 0 { return RESULT_ERROR }
	return RESULT_DONE
}

econ_check_develop_action :: proc(st: ^Init_State, actor_slot, developer_slot: int, new_u: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, developer_slot) { return RESULT_ERROR }
	if new_u < 0 || new_u >= len(st.units_def.rows) { return RESULT_ERROR }
	dev := &st.units[developer_slot]
	side_slot := int(dev.side)
	if side_slot < 0 || side_slot >= len(st.sides) { return RESULT_ERROR }
	if st.sides[side_slot].id == 0 && init_globals_get_int(st, "indepside-can-develop") == 0 {
		return RESULT_ERROR
	}
	ut := int(dev.utype)
	acp := itable_get(st, "acp-to-develop", ut, new_u)
	if acp <= 0 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	tech: i64 = 0
	if new_u < len(st.sides[side_slot].tech) { tech = i64(st.sides[side_slot].tech[new_u]) }
	if tech >= i_u_prop_int(st, new_u, "tech-max") { return RESULT_ERROR }
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		need := i64(itable_get(st, "material-to-develop", ut, m))
		have: i64 = 0
		if m < len(dev.supply) { have = dev.supply[m] }
		if have < need { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

econ_do_develop_action :: proc(st: ^Init_State, actor_slot, developer_slot: int, new_u: int) -> i32 {
	dev := &st.units[developer_slot]
	side_slot := int(dev.side)
	if side_slot < 0 || side_slot >= len(st.sides) { return RESULT_DONE }
	s := &st.sides[side_slot]
	ut := int(dev.utype)
	if new_u < 0 || new_u >= len(s.tech) { return RESULT_DONE }
	oldtech := s.tech[new_u]
	s.tech[new_u] += i_prob_fraction(st, itable_get(st, "tech-per-develop", ut, new_u))
	lim := s.inittech[new_u] + i32(i_u_prop_int(st, new_u, "tech-per-turn-max"))
	if s.tech[new_u] > lim { s.tech[new_u] = lim }
	if s.tech[new_u] != oldtech {
		econ_update_canbuild_vector(st, side_slot)
	}
	nu := len(st.units_def.rows)
	for other_u := 0; other_u < nu; other_u += 1 {
		if other_u == new_u { continue }
		old := s.tech[other_u]
		tmax_new := i32(i_u_prop_int(st, new_u, "tech-max"))
		tmax_other := i32(i_u_prop_int(st, other_u, "tech-max"))
		cross := i32(0)
		if tmax_new != 0 {
			cross = (s.tech[new_u] * itable_get(st, "tech-crossover", new_u, other_u) * tmax_other) /
				(tmax_new * 100)
		}
		if cross > s.tech[other_u] { s.tech[other_u] = cross }
		if s.tech[other_u] != old {
			econ_update_canbuild_vector(st, side_slot)
		}
	}
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-develop", ut, new_u))
	return RESULT_DONE
}

econ_check_toolup_action :: proc(st: ^Init_State, actor_slot, constructor_slot: int, u3: int) -> i32 {
	rslt := econ_can_toolup_for(st, actor_slot, constructor_slot, u3)
	if rslt != RESULT_OK { return rslt }
	return RESULT_OK
}

econ_do_toolup_action :: proc(st: ^Init_State, actor_slot, constructor_slot: int, u3: int) -> i32 {
	econ_init_unit_tooling(st, constructor_slot)
	c := &st.units[constructor_slot]
	u2 := int(c.utype)
	oldtp := c.tooling[u3]
	tp := oldtp + itable_get(st, "tp-per-toolup", u2, u3)
	tmax := itable_get(st, "tp-max", u2, u3)
	if tp > tmax { tp = tmax }
	c.tooling[u3] = tp
	_ = oldtp
	econ_adjust_tooling_crossover(st, constructor_slot, u3)
	econ_consume_materials_table(st, actor_slot, constructor_slot, "consumption-per-tooledup", u3, 1)
	econ_consume_materials_table(st, actor_slot, constructor_slot, "consumption-per-toolup", u2, 1)
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-toolup", u2, u3))
	return RESULT_DONE
}

econ_check_create_in_action :: proc(st: ^Init_State, actor_slot, creator_slot: int, uc, transport_slot: int) -> i32 {
	if transport_slot < 0 || transport_slot >= len(st.units) { return RESULT_ERROR }
	if !i_hu_in_play(st, transport_slot) { return RESULT_ERROR }
	tr := &st.units[transport_slot]
	rslt := econ_can_create_common(st, actor_slot, creator_slot, uc, tr.x, tr.y, false, -1, nil)
	if rslt != RESULT_OK { return rslt }
	creator := &st.units[creator_slot]
	if i_u_prop_int(st, uc, "advanced") != 0 &&
		int(creator.transport_id) == transport_slot &&
		int(tr.utype) == uc {
		return RESULT_OK
	}
	if !i_can_occupy_transport(st, uc, transport_slot) { return RESULT_ERROR }
	return RESULT_OK
}

econ_do_create_in_action :: proc(st: ^Init_State, actor_slot, creator_slot: int, u3, transport_slot: int) -> i32 {
	creator := &st.units[creator_slot]
	tr := &st.units[transport_slot]
	u2 := int(creator.utype)
	if i_u_prop_int(st, u3, "advanced") != 0 &&
		int(creator.transport_id) == transport_slot &&
		int(tr.utype) == u3 {
		tr.size += 1
		cm_garrison_unit(st, creator_slot, transport_slot)
		action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-create", u2, u3))
		return RESULT_DONE
	}
	creation_slot := econ_create_runtime_unit(st, u3)
	if creation_slot < 0 { return RESULT_ERROR }
	econ_do_create_common_1(st, actor_slot, creator_slot, creation_slot)
	_ = i_enter_transport(st, creation_slot, transport_slot)
	econ_do_create_common_2(st, actor_slot, creator_slot, creation_slot)
	return RESULT_DONE
}

econ_check_create_at_action :: proc(st: ^Init_State, actor_slot, creator_slot: int, u3: int, x, y, z: i32) -> i32 {
	if !i_inside_area(st, x, y) { return RESULT_ERROR }
	rslt := econ_can_create_common(st, actor_slot, creator_slot, u3, x, y, false, -1, nil)
	if rslt != RESULT_OK { return rslt }
	creator := &st.units[creator_slot]
	if i_type_can_occupy_cell(st, u3, x, y) && i_type_survives_in_cell(st, u3, x, y) {
		return RESULT_OK
	}
	if x == creator.x && y == creator.y &&
		i_type_can_occupy_cell_without(st, u3, x, y, creator_slot) &&
		i_type_survives_in_cell(st, u3, x, y) &&
		(i_type_can_occupy_empty_type(st, int(creator.utype), u3) ||
			econ_creator_always_dies_on_creation(st, int(creator.utype), u3)) {
		return RESULT_OK
	}
	_ = z
	return RESULT_ERROR
}

econ_do_create_at_action :: proc(st: ^Init_State, actor_slot, creator_slot: int, u3: int, x, y, z: i32) -> i32 {
	creation_slot := econ_create_runtime_unit(st, u3)
	if creation_slot < 0 { return RESULT_ERROR }
	econ_do_create_common_1(st, actor_slot, creator_slot, creation_slot)
	creator := &st.units[creator_slot]
	if i_type_can_occupy_cell(st, u3, x, y) && i_type_survives_in_cell(st, u3, x, y) {
		_ = i_enter_cell(st, creation_slot, x, y)
	} else if i_type_can_occupy_cell_without(st, u3, x, y, creator_slot) &&
		i_type_survives_in_cell(st, u3, x, y) &&
		i_can_occupy_transport(st, int(creator.utype), creation_slot) {
		i_leave_cell(st, creator_slot)
		_ = i_enter_cell(st, creation_slot, x, y)
		_ = i_enter_transport(st, creator_slot, creation_slot)
	} else if i_type_can_occupy_cell_without(st, u3, x, y, creator_slot) &&
		i_type_survives_in_cell(st, u3, x, y) &&
		econ_creator_always_dies_on_creation(st, int(creator.utype), u3) {
		i_leave_cell(st, creator_slot)
		_ = i_enter_cell(st, creation_slot, x, y)
	}
	_ = z
	econ_do_create_common_2(st, actor_slot, creator_slot, creation_slot)
	return RESULT_DONE
}

econ_check_build_action :: proc(st: ^Init_State, actor_slot, builder_slot, newunit_slot: int) -> i32 {
	if newunit_slot < 0 || newunit_slot >= len(st.units) { return RESULT_ERROR }
	if !i_hu_in_play(st, newunit_slot) { return RESULT_ERROR }
	rslt := econ_can_build(st, actor_slot, builder_slot, newunit_slot)
	if rslt != RESULT_OK { return rslt }
	if i_hu_completed(st, newunit_slot) { return RESULT_ERROR }
	return RESULT_OK
}

econ_do_build_action :: proc(st: ^Init_State, actor_slot, builder_slot, newunit_slot: int) -> i32 {
	builder := &st.units[builder_slot]
	newunit := &st.units[newunit_slot]
	u2 := int(builder.utype)
	u3 := int(newunit.utype)
	cp := itable_get(st, "cp-per-build", u2, u3)
	rem := i32(i_u_prop_int(st, u3, "cp")) - newunit.cp
	if cp > rem { cp = rem }
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-build", u2, u3))
	econ_consume_materials_table(st, actor_slot, builder_slot, "consumption-per-cp", u3, cp)
	econ_consume_materials_table(st, actor_slot, builder_slot, "consumption-per-built", u3, 1)
	econ_consume_materials_table(st, actor_slot, builder_slot, "consumption-per-build", u2, 1)
	newunit = &st.units[newunit_slot]
	newunit.cp += cp
	rslt := RESULT_DONE
	if i_hu_completed(st, newunit_slot) {
		if itable_get(st, "constructor-absorbed-by", u2, u3) != 0 {
			cm_garrison_unit(st, builder_slot, newunit_slot)
		}
		econ_make_unit_complete(st, newunit_slot)
		rslt = RESULT_BUILD_COMPLETED
	}
	return rslt
}

econ_can_repair :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> i32 {
	if repairee_slot < 0 || repairee_slot >= len(st.units) { return RESULT_ERROR }
	if !i_hu_in_play(st, repairee_slot) { return RESULT_ERROR }
	rslt := econ_can_any_repair_common(st, repairer_slot, repairer_slot, repairee_slot)
	if rslt != RESULT_OK { return rslt }
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	dist := i_distance(st, repairer.x, repairer.y, repairee.x, repairee.y)
	if repairee.hp >= i32(i_u_prop_int(st, u3, "hp-max")) { return RESULT_OK }
	rslt = econ_can_act(st, actor_slot, repairer_slot)
	if rslt != RESULT_OK { return rslt }
	if !econ_could_repair_type(st, u2, u3) { return RESULT_CANNOT_DO }
	if dist > itable_get(st, "repair-range", u2, u3) { return RESULT_TOO_FAR }
	acp := itable_get(st, "acp-to-repair", u2, u3)
	if !econ_type_acp_indep(st, u2) && acp > 0 {
		if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
		if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	}
	return rslt
}

econ_check_repair_action :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> i32 {
	if repairee_slot < 0 || repairee_slot >= len(st.units) { return RESULT_ERROR }
	if !i_hu_in_play(st, repairee_slot) { return RESULT_ERROR }
	rslt := econ_can_repair(st, actor_slot, repairer_slot, repairee_slot)
	if rslt != RESULT_OK { return rslt }
	return RESULT_OK
}

econ_do_repair_action :: proc(st: ^Init_State, actor_slot, repairer_slot, repairee_slot: int) -> i32 {
	repairer := &st.units[repairer_slot]
	repairee := &st.units[repairee_slot]
	u2 := int(repairer.utype)
	u3 := int(repairee.utype)
	ph_add_to_unit_hp(st, repairee_slot, i_prob_fraction(st, itable_get(st, "hp-per-repair", u2, u3)))
	econ_consume_materials_table(st, actor_slot, repairer_slot, "consumption-per-repair", u2, 1)
	econ_consume_materials_table(st, actor_slot, repairer_slot, "consumption-per-repaired", u3, 1)
	action_use_up_acp(st, actor_slot, itable_get(st, "acp-to-repair", u2, u3))
	return RESULT_DONE
}

econ_do_disband_action :: proc(st: ^Init_State, actor_slot, disbanded_slot: int) -> i32 {
	dis := &st.units[disbanded_slot]
	ut := int(dis.utype)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		spd := itable_get(st, "supply-per-disband", ut, m)
		if spd > 0 && m < len(dis.supply) && dis.supply[m] > 0 {
			amt := i32((dis.supply[m] * i64(spd)) / 100)
			dis.supply[m] -= i64(amt)
			econ_distribute_material(st, disbanded_slot, m, amt)
		}
	}
	dis = &st.units[disbanded_slot]
	disb := i32(i_u_prop_int(st, ut, "hp-per-disband"))
	if disb < dis.hp {
		dis.hp -= disb
		dis.hp2 = dis.hp
	} else {
		for m := 0; m < nm; m += 1 {
			rec := itable_get(st, "recycleable-material", ut, m)
			if rec > 0 {
				econ_distribute_material(st, disbanded_slot, m, rec)
			}
		}
		ph_kill_unit(st, disbanded_slot, 27)
	}
	action_use_up_acp(st, actor_slot, i32(i_u_prop_int(st, ut, "acp-to-disband")))
	return RESULT_DONE
}

econ_check_change_type_action :: proc(st: ^Init_State, actor_slot, morpher_slot: int, u3: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, morpher_slot) { return RESULT_ERROR }
	if u3 < 0 || u3 >= len(st.units_def.rows) { return RESULT_ERROR }
	return econ_can_change_type(st, actor_slot, morpher_slot, u3, false)
}

econ_do_change_type_action :: proc(st: ^Init_State, actor_slot, morpher_slot: int, u3: int) -> i32 {
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[morpher_slot].utype)
	acpdebt := itable_get(st, "acp-to-change-type", u2, u3)
	_ = ph_change_unit_type(st, morpher_slot, u3, 34, -1)
	if !econ_unit_acp_indep(st, actor_slot) && st.units[actor_slot].act_present {
		max_old := econ_type_acp_max(st, u)
		if max_old > 0 {
			acpdebt = (acpdebt * econ_type_acp_max(st, u3)) / max_old
		} else {
			acpdebt = 0
		}
		cur := st.units[actor_slot]
		acpmin_new := i32(i_u_prop_int(st, u3, "acp-min"))
		debt := min(acpdebt, cur.acp - acpmin_new)
		action_use_up_acp(st, actor_slot, debt)
	}
	return RESULT_DONE
}

econ_do_change_side_action :: proc(st: ^Init_State, actor_slot, target_slot, side_slot: int) -> i32 {
	rslt := RESULT_ERROR
	if action_side_controls_unit(st, int(st.units[actor_slot].side), target_slot) {
		ph_change_unit_side(st, target_slot, side_slot, 18, -1)
		rslt = RESULT_DONE
	}
	action_use_up_acp(st, actor_slot,
		i32(i_u_prop_int(st, int(st.units[target_slot].utype), "acp-to-change-side")))
	return rslt
}
