package engine

import "core:fmt"
import "core:strings"

// Additional historical turn-start phase ports. The routines here mirror the
// control flow and RNG usage of kernel/run2.c, kernel/unit.c, kernel/combat.c,
// and kernel/actions.c for the initialization snapshot.

PH_DMG_COMBAT :: i32(0)
PH_DMG_ACCIDENT :: i32(1)
PH_DMG_ATTRITION :: i32(2)
PH_DMG_STARVATION :: i32(3)

PH_H_UNIT_DAMAGED :: i32(16)
PH_H_UNIT_KILLED :: i32(21)
PH_H_UNIT_WRECKED :: i32(22)
PH_H_UNIT_DIED_IN_ACCIDENT :: i32(23)
PH_H_UNIT_WRECKED_IN_ACCIDENT :: i32(24)
PH_H_UNIT_VANISHED :: i32(25)
PH_H_UNIT_DISBANDED :: i32(27)
PH_H_UNIT_STARVED :: i32(28)
PH_H_UNIT_DIED_FROM_ATTRITION :: i32(30)
PH_H_UNIT_WRECKED_FROM_ATTRITION :: i32(31)
PH_H_UNIT_LEFT_WORLD :: i32(33)
PH_H_UNIT_TYPE_CHANGED :: i32(34)
PH_H_UNIT_REVOLTED :: i32(19)
PH_H_UNIT_SURRENDERED :: i32(20)
PH_H_UNIT_ACQUIRED :: i32(18)

PH_WRECK_UNSPECIFIED :: i32(0)
PH_WRECK_KILLED :: i32(1)
PH_WRECK_STARVED :: i32(2)
PH_WRECK_ACCIDENT :: i32(3)
PH_WRECK_ATTRITED :: i32(4)
PH_WRECK_TERRAIN :: i32(5)
PH_WRECK_SIDE_LOST :: i32(6)

ph_loss_reason_for_hevt :: proc(hevt: i32) -> i32 {
	switch hevt {
	case PH_H_UNIT_KILLED, PH_H_UNIT_WRECKED: return 0
	case PH_H_UNIT_STARVED: return 2
	case PH_H_UNIT_DIED_IN_ACCIDENT, PH_H_UNIT_WRECKED_IN_ACCIDENT, PH_H_UNIT_VANISHED: return 3
	case PH_H_UNIT_DIED_FROM_ATTRITION, PH_H_UNIT_WRECKED_FROM_ATTRITION: return 4
	case PH_H_UNIT_DISBANDED: return 5
	}
	return 6
}

// type_can_occupy(u, transport) excluding one occupant (skip slot).
ph_type_can_occupy_transport_skip :: proc(st: ^Init_State, u: int, transport_slot: int, skip: int) -> bool {
	if transport_slot < 0 || transport_slot >= len(st.units) { return false }
	tr := &st.units[transport_slot]
	utrans := int(tr.utype)
	if !i_hu_completed(st, transport_slot) &&
		itable_get(st, "acp-to-build", u, utrans) < 1 &&
		i_u_prop_int(st, utrans, "cp-per-self-build") < 1 {
		return false
	}
	ucap := i_u_capacity(st, utrans)
	uucap := i_uu_capacity_x(st, utrans, u)
	if ucap <= 0 && uucap <= 0 { return false }
	numalltypes: i32 = 0
	numthistype: i32 = 0
	occvolume: i32 = 0
	numfacilities: i32 = 0
	nummobiles: i32 = 0
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	for i := 0; i < len(st.units); i += 1 {
		if i == skip { continue }
		ui := &st.units[i]
		if !ui.used || !ui.alive { continue }
		if int(ui.transport_id) != transport_slot { continue }
		ot := int(ui.utype)
		numalltypes += 1
		if ot >= 0 && ot < nu { counts[ot] += 1 }
		if ot == u { numthistype += 1 }
		if i_u_facility(st, ot) { numfacilities += 1 }
		if i_u_mobile(st, ot) { nummobiles += 1 }
		if ot >= 0 && ot < nu && counts[ot] > i_uu_capacity_x(st, utrans, ot) {
			occvolume += i_uu_size(st, ot, utrans)
		}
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

ph_eject_excess_occupants :: proc(st: ^Init_State, slot: int) {
	// Walk direct occupants; if any no longer fit, eject || kill.
	occs := make([dynamic]int)
	defer delete(occs)
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		append(&occs, occ)
		occ = int(st.units[occ].nexthere)
	}
	for oi in occs {
		if !st.units[oi].alive || !st.units[oi].used { continue }
		if ph_type_can_occupy_transport_skip(st, int(st.units[oi].utype), slot, oi) { continue }
		u := &st.units[oi]
		if i_u_mobile(st, int(u.utype)) &&
			i_type_survives_in_cell(st, int(u.utype), u.x, u.y) &&
			i_type_can_occupy_cell(st, int(u.utype), u.x, u.y) {
			x := u.x; y := u.y
			i_leave_cell(st, oi)
			_ = i_enter_cell(st, oi, x, y)
		} else {
			ph_kill_unit(st, oi, PH_H_UNIT_KILLED)
		}
	}
}

ph_rescue_one_occupant :: proc(st: ^Init_State, occ_slot: int) {
	occ := &st.units[occ_slot]
	// Try another transport/unit in the cell.
	cur := i_stack_at(st, occ.x, occ.y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if cur != int(occ.transport_id) {
			if ph_can_enter_action(st, occ_slot, occ_slot, cur) {
				ph_do_enter_action(st, occ_slot, cur)
				return
			}
		}
		cur = next
	}
	// Try random adjacent directions (historical retreat).
	for _i := i32(0); _i < NUMDIRS; _i += 1 {
		dir := init_rng_random_dir(st)
		nx, ny, ok := i_interior_point_in_dir(st, occ.x, occ.y, dir)
		if !ok { continue }
		if i_type_survives_in_cell(st, int(occ.utype), nx, ny) &&
			i_type_can_occupy_cell(st, int(occ.utype), nx, ny) {
			i_leave_cell(st, occ_slot)
			if i_enter_cell(st, occ_slot, nx, ny) { return }
		}
	}
}

ph_rescue_occupants :: proc(st: ^Init_State, slot: int) {
	// Collect snapshot; recursion can mutate occupant list.
	occs := make([dynamic]int)
	defer delete(occs)
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		append(&occs, occ)
		occ = int(st.units[occ].nexthere)
	}
	u := &st.units[slot]
	for oi in occs {
		if !st.units[oi].alive || !st.units[oi].used { continue }
		chance := itable_get(st, "occupant-escape-chance", int(u.utype), int(st.units[oi].utype))
		if init_rng_probability(st, chance) {
			ph_rescue_one_occupant(st, oi)
		}
	}
}

ph_kill_unit :: proc(st: ^Init_State, slot: int, hevt: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.used || !u.alive { return }
	ux := u.x; uy := u.y
	side_idx := int(u.side)
	i_leave_cell(st, slot)
	if st.view_sim.active && i_in_area(st, ux, uy) {
		i_sim_see_exact(st, &st.view_sim, side_idx, ux, uy)
	}
	if hevt >= 0 {
		ph_record_unit_death(st, slot, hevt)
	}
	u = &st.units[slot]
	u.hp = 0
	u.hp2 = 0
	u.alive = false
	u.plan_present = false
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if st.units[occ].alive {
			ph_kill_unit(st, occ, hevt)
		}
		occ = next
	}
}

ph_wreck_unit :: proc(st: ^Init_State, slot: int, hevt: i32, wrecktype: i32, wreckarg: int, agent_slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	old := int(u.utype)
	wrecked := int(i_u_prop_int(st, old, "wrecked-type"))
	if wrecked < 0 { wrecked = old }
	if wreckarg > -1 {
		switch wrecktype {
		case PH_WRECK_KILLED:
			if wreckarg >= 0 && wreckarg < len(st.units_def.rows) {
				r := itable_get(st, "wrecked-type-if-killed", old, wreckarg)
				if r >= 0 { wrecked = int(r) }
			}
		case PH_WRECK_STARVED:
			if wreckarg >= 0 && wreckarg < len(st.materials.rows) {
				r := itable_get(st, "wrecked-type-if-starved", old, wreckarg)
				if r >= 0 { wrecked = int(r) }
			}
		case PH_WRECK_ATTRITED:
			if wreckarg >= 0 && wreckarg < len(st.terrain.rows) {
				r := itable_get(st, "wrecked-type-if-attrited", old, wreckarg)
				if r >= 0 { wrecked = int(r) }
			}
		}
	}
	_ = ph_change_unit_type(st, slot, wrecked, hevt, agent_slot)
	if st.units[slot].alive {
		u = &st.units[slot]
		maxhp := i32(i_u_prop_int(st, int(u.utype), "hp-max"))
		u.hp = maxhp
		u.hp2 = maxhp
		ph_eject_excess_occupants(st, slot)
	}
}

ph_change_unit_type :: proc(st: ^Init_State, slot: int, newtype: int, hevt: i32, newside_slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	oldtype := int(u.utype)
	if oldtype == newtype { return true }
	if newtype < 0 || newtype >= len(st.units_def.rows) { return false }
	// budget_space_for_changed_type
	if int(u.transport_id) >= 0 {
		tr := int(u.transport_id)
		if !ph_type_can_occupy_transport_skip(st, newtype, tr, slot) {
			x := u.x; y := u.y
			if !i_type_can_occupy_cell(st, newtype, x, y) ||
				!i_type_survives_in_cell(st, newtype, x, y) {
				ph_rescue_occupants(st, slot)
				ph_kill_unit(st, slot, PH_H_UNIT_VANISHED)
				return false
			}
			i_leave_cell(st, slot)
			_ = i_enter_cell(st, slot, x, y)
			u = &st.units[slot]
		}
	} else {
		if !i_type_can_occupy_cell_without(st, newtype, u.x, u.y, slot) ||
			!i_type_survives_in_cell(st, newtype, u.x, u.y) {
			ph_rescue_occupants(st, slot)
			ph_kill_unit(st, slot, PH_H_UNIT_VANISHED)
			return false
		}
	}
	// Consume materials if in play.
	if i_hu_in_play(st, slot) {
		nm := len(st.materials.rows)
		req := make([dynamic]i64, nm)
		defer delete(req)
		for m := 0; m < nm; m += 1 {
			req[m] = i64(itable_get(st, "consumption-per-change-type", oldtype, m))
		}
		ph_consume_materials_req(st, slot, slot, req[:])
	}
	oldside := int(u.side)
	oldhp := u.hp
	oldacp := u.acp
	oldacpuser := u.act_present
	// Historical past unit and type-change event.
	pastid := ph_unit_to_past(st, slot)
	if hevt >= 0 {
		ph_record_event_n(st, hevt, -1, []i32{ pastid, u.id, i32(newtype) })
	}
	// viewing coverage removal
	if st.view_sim.active && i_hu_in_play(st, slot) {
		ux := u.x; uy := u.y
		i_sim_cover_area(st, &st.view_sim, oldside, slot, int(u.transport_id), u.x, u.y, -1, -1)
		i_sim_all_see_leave(st, &st.view_sim, slot, ux, uy, int(u.transport_id) < 0)
	}
	u.utype = i32(newtype)
	u.cp = i32(i_u_prop_int(st, newtype, "cp"))
	oldmax := i32(i_u_prop_int(st, oldtype, "hp-max"))
	newmax := i32(i_u_prop_int(st, newtype, "hp-max"))
	if oldmax > 0 {
		u.hp = (oldhp * newmax) / oldmax
	} else {
		u.hp = oldhp
	}
	if u.hp < 1 { u.hp = 1 }
	u.hp2 = u.hp
	// actorstate/acp adjustments
	if !oldacpuser || i_u_prop_int(st, newtype, "acp-per-turn") <= 0 {
		i_init_unit_actorstate_turnstart(st, slot)
		if u.act_present {
			u.acp = i_total_acp_for_turn(st, slot)
			u.initacp = u.acp
		}
	} else {
		if oldacp > 0 {
			oldmaxacp := i32(i_u_prop_int(st, oldtype, "acp-per-turn"))
			newmaxacp := i32(i_u_prop_int(st, newtype, "acp-per-turn"))
			if newmaxacp <= 0 { newmaxacp = 1 }
			if oldmaxacp <= 0 { oldmaxacp = 1 }
			u.acp = (oldacp * newmaxacp) / oldmaxacp
			u.initacp = i_total_acp_for_turn(st, slot)
		} else {
			u.initacp = i_new_acp_for_turn(st, slot)
			u.acp = u.initacp
		}
	}
	u.actualmoves = 0
	// side validity and possible side change
	if !i_unit_allowed_on_side(st, slot, int(u.side)) {
		nside := newside_slot
		changed := false
		if nside >= 0 && i_type_allowed_on_side(st, newtype, nside) {
			if int(u.transport_id) < 0 || i_trusted_side(st, int(st.units[u.transport_id].side), nside) {
				ph_change_unit_side(st, slot, nside, hevt, -1)
				changed = true
			}
		}
		if !changed {
			// try independent side 0
			ind := init_side_index_by_id(st, 0)
			if ind >= 0 && i_type_allowed_on_side(st, newtype, ind) {
				ph_change_unit_side(st, slot, ind, hevt, -1)
				changed = true
			}
		}
		if !i_unit_allowed_on_side(st, slot, int(u.side)) {
			ph_rescue_occupants(st, slot)
			ph_kill_unit(st, slot, PH_H_UNIT_VANISHED)
			return false
		}
	}
	// number/name
	u.number = 0
	i_assign_unit_number(st, slot)
	i_make_up_unit_name(st, slot)
	// supply clamp
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		cap := i64(itable_get(st, "unit-storage-x", newtype, m))
		if u.supply[m] > cap { u.supply[m] = cap }
	}
	i_init_unit_plan(st, slot)
	// advanced fields
	if i_u_prop_int(st, newtype, "advanced") != 0 {
		if i_u_prop_int(st, oldtype, "advanced") == 0 {
			u.size = 1
			u.reach = i32(i_u_prop_int(st, newtype, "reach"))
			u.usedcells = 0
			u.maxcells = 1
			u.population = 1
			u.curadvance = -1
			u.cp_stash = 0
		} else {
			r := i32(i_u_prop_int(st, newtype, "reach"))
			if u.reach < r { u.reach = r }
			if u.reach > r { u.reach = r }
		}
	}
	// coverage add
	if st.view_sim.active && i_hu_in_play(st, slot) {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), -1, -1, u.x, u.y)
		i_sim_all_see_occupy(st, &st.view_sim, slot, u.x, u.y, int(u.transport_id) < 0)
	}
	if hevt == PH_H_UNIT_WRECKED {
		i_count_loss(st, oldside, oldtype, 0)
	} else {
		i_count_loss(st, oldside, oldtype, 6)
	}
	i_count_gain(st, int(u.side), newtype, 3)
	return true
}

ph_damage_unit :: proc(st: ^Init_State, slot: int, dmgreason: i32, agent_slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.used || !u.alive { return }
	ut := int(u.utype)
	terr := int(i_terrain_at(st, u.x, u.y))
	starve_m: int = -1
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if u.supply[m] <= 0 && itable_get(st, "hp-per-starve", ut, m) > 0 {
			starve_m = m
			break
		}
	}
	// Occupants first (snapshot to avoid mutation problems).
	occs := make([dynamic]int)
	defer delete(occs)
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		append(&occs, occ)
		occ = int(st.units[occ].nexthere)
	}
	for oi in occs { ph_damage_unit(st, oi, dmgreason, agent_slot) }
	u = &st.units[slot]
	if !u.used || !u.alive { return }
	if u.hp2 == u.hp { return }
	if u.hp2 <= 0 {
		// determine destruction result: only explicit VANISH option is rare.
		fkill := i_u_prop_int(st, int(u.utype), "wrecked-type") < 0
		if dmgreason == PH_DMG_STARVATION && starve_m >= 0 {
			if itable_get(st, "wrecked-type-if-starved", int(u.utype), starve_m) >= 0 {
				fkill = false
			}
		} else if dmgreason == PH_DMG_COMBAT && agent_slot >= 0 && agent_slot < len(st.units) {
			if itable_get(st, "wrecked-type-if-killed", int(u.utype), int(st.units[agent_slot].utype)) >= 0 {
				fkill = false
			}
		} else if dmgreason == PH_DMG_ATTRITION {
			if itable_get(st, "wrecked-type-if-attrited", int(u.utype), terr) >= 0 {
				fkill = false
			}
		}
		if fkill {
			ph_rescue_occupants(st, slot)
			hevt: i32 = 21
			switch dmgreason {
			case PH_DMG_COMBAT: hevt = PH_H_UNIT_KILLED
			case PH_DMG_ACCIDENT: hevt = PH_H_UNIT_DIED_IN_ACCIDENT
			case PH_DMG_ATTRITION: hevt = PH_H_UNIT_DIED_FROM_ATTRITION
			case PH_DMG_STARVATION: hevt = PH_H_UNIT_STARVED
			}
			ph_kill_unit(st, slot, hevt)
		} else {
			agent_type := int(st.units[agent_slot].utype) if agent_slot >= 0 && agent_slot < len(st.units) else -1
			switch dmgreason {
			case PH_DMG_COMBAT:
				ph_wreck_unit(st, slot, PH_H_UNIT_WRECKED, PH_WRECK_KILLED, agent_type, agent_slot)
			case PH_DMG_ACCIDENT:
				ph_wreck_unit(st, slot, PH_H_UNIT_WRECKED_IN_ACCIDENT, PH_WRECK_UNSPECIFIED, -1, -1)
			case PH_DMG_ATTRITION:
				ph_wreck_unit(st, slot, PH_H_UNIT_WRECKED_FROM_ATTRITION, PH_WRECK_ATTRITED, terr, -1)
			case PH_DMG_STARVATION:
				ph_wreck_unit(st, slot, PH_H_UNIT_STARVED, PH_WRECK_STARVED, starve_m, -1)
			}
		}
	} else {
		// Record damage event.
		ph_record_event4(st, PH_H_UNIT_DAMAGED, 1 << uint(st.units[slot].side), int(st.units[slot].id), int(st.units[slot].hp), int(st.units[slot].hp2), 0)
		u.hp = u.hp2
		// ACP damage effect
		eff := i_u_prop_lisp(st, int(u.utype), "acp-damage-effect")
		if u.act_present && u.acp > 0 && eff.kind != .Nil {
			newacp := i_damaged_acp(st, slot, eff)
			if u.acp > newacp { u.acp = newacp }
		}
	}
}

ph_run_attrition :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	any := false
	for u := 0; u < nu && !any; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "attrition", u, t) > 0 { any = true; break }
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_is_active(st, slot) { continue }
		u := &st.units[slot]
		t := int(i_terrain_at(st, u.x, u.y))
		att := itable_get(st, "attrition", int(u.utype), t)
		if att <= 0 { continue }
		dmg := i_prob_fraction(st, att)
		u.hp2 -= dmg
		ph_damage_unit(st, slot, PH_DMG_ATTRITION, -1)
	}
}

ph_run_accidents :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	any := false
	for u := 0; u < nu && !any; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "accident-vanish-chance", u, t) > 0 ||
				itable_get(st, "accident-hit-chance", u, t) > 0 { any = true; break }
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !i_hu_in_play(st, slot) { continue }
		u := &st.units[slot]
		if int(u.transport_id) >= 0 { continue }
		ut := int(u.utype)
		t := int(i_terrain_at(st, u.x, u.y))
		chance := itable_get(st, "accident-vanish-chance", ut, t)
		if chance > 0 && init_rng_xrandom(st, 10000) < chance {
			ph_kill_unit(st, slot, PH_H_UNIT_VANISHED)
			continue
		}
		chance = itable_get(st, "accident-hit-chance", ut, t)
		if chance > 0 && init_rng_xrandom(st, 10000) < chance {
			hit := i_roll_dice1(st, i16(itable_get(st, "accident-damage", ut, t)))
			if hit < 0 { hit = 0 }
			if hit > 0 {
				u = &st.units[slot]
				u.hp2 -= hit
				ph_damage_unit(st, slot, PH_DMG_ACCIDENT, -1)
			}
		}
	}
}

ph_run_cp_attrition :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "cp-attrition") > 0 { any = true; break }
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !st.units[slot].used || !st.units[slot].alive { continue }
		if i_hu_completed(st, slot) { continue }
		att := i_u_prop_int(st, int(st.units[slot].utype), "cp-attrition")
		if att > 0 && init_rng_xrandom(st, 10000) < i32(att) {
			st.units[slot].cp -= 1
			if st.units[slot].cp <= 0 {
				ph_kill_unit(st, slot, -1)
			}
		}
	}
}

ph_run_tooling_attrition :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu && !any; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "tp-attrition", u, u2) > 0 { any = true; break }
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_is_active(st, slot) { continue }
		u := &st.units[slot]
		if len(u.tooling) == 0 { continue }
		for u2 := 0; u2 < nu; u2 += 1 {
			att := itable_get(st, "tp-attrition", int(u.utype), u2)
			if att > 0 {
				u.tooling[u2] -= i_prob_fraction(st, att)
			}
			if u.tooling[u2] < 0 { u.tooling[u2] = 0 }
		}
	}
}

ph_run_tech_leakage :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "tech-leakage") > 0 { any = true; break }
	}
	if !any { return }
	for si := 0; si < len(st.sides); si += 1 {
		for sj := 0; sj < len(st.sides); sj += 1 {
			if si == sj { continue }
			for u := 0; u < nu; u += 1 {
				if si < len(st.sides) && sj < len(st.sides) &&
					u < len(st.sides[si].tech) && u < len(st.sides[sj].tech) &&
					st.sides[si].tech[u] < st.sides[sj].tech[u] &&
					i_u_prop_int(st, u, "tech-leakage") > 0 {
					st.sides[si].tech[u] += i_prob_fraction(st, i32(i_u_prop_int(st, u, "tech-leakage")))
				}
			}
		}
	}
}

ph_run_spies :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "spy-chance") > 0 { any = true; break }
	}
	if init_globals_get_int(st, "see-all") != 0 { any = false }
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_is_active(st, slot) { continue }
		u := &st.units[slot]
		chance := i_u_prop_int(st, int(u.utype), "spy-chance")
		if chance > 0 && init_rng_xrandom(st, 10000) < i32(chance) {
			range := i32(i_u_prop_int(st, int(u.utype), "spy-range"))
			// apply_to_area resets stop_apply
			ph_auto_repair_stop = false
			dist := min(range, st.area.maxdim)
			y1 := u.y - dist; y2 := u.y + dist
			y := y1
			for y <= y2 {
				if i_between(1, y, st.area.height - 2) {
					x1 := u.x - (y - u.y < 0 ? (y - y1) : dist)
					x2 := u.x + (y > u.y ? (y2 - y) : dist)
					x := x1
					for x <= x2 {
						if i_in_area(st, x, y) {
							ph_spy_on_location(st, i_wrapx(st, x), y, slot)
						}
						x += 1
					}
				}
				y += 1
			}
		}
	}
}

ph_spy_on_location :: proc(st: ^Init_State, x, y: i32, spy_slot: int) {
	spy := &st.units[spy_slot]
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := &st.units[cur]
		if int(u2.side) != int(spy.side) {
			qual := itable_get(st, "spy-quality", int(spy.utype), int(u2.utype))
			if init_rng_probability(st, qual) {
				// see exact would affect views; approximated via sim cover refresh later.
				if init_rng_xrandom(st, 10000) < itable_get(st, "spy-track-chance", int(spy.utype), int(u2.utype)) {
					u2.tracking |= i32(1) << uint(spy.side)
				}
			}
		}
		cur = next
	}
}

ph_make_unit_complete :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !i_hu_in_play(st, slot) { return }
	ut := int(u.utype)
	u.cp = i32(i_u_prop_int(st, ut, "cp"))
	maxhp := i32(i_u_prop_int(st, ut, "hp-max"))
	u.hp = maxhp
	u.hp2 = maxhp
	i_make_up_unit_name(st, slot)
	if st.view_sim.active && i_inside_area(st, u.x, u.y) {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), -1, -1, u.x, u.y)
	}
	i_kick_out_enemy_users(st, int(u.side), u.x, u.y)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		cs := i64(itable_get(st, "supply-on-completion", ut, m))
		if u.supply[m] < cs { u.supply[m] = cs }
		cap := i64(itable_get(st, "unit-storage-x", ut, m))
		if u.supply[m] > cap { u.supply[m] = cap }
	}
	i_grant_initial_occs(st, slot)
	i_init_unit_actorstate_turnstart(st, slot)
	i_init_unit_plan(st, slot)
	if u.act_present {
		i_set_unit_acp_for_turn(st, slot)
	}
}

ph_run_self_builds :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "cp-per-self-build") > 0 { any = true; break }
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !i_hu_in_play(st, slot) { continue }
		if i_hu_completed(st, slot) { continue }
		u := &st.units[slot]
		ut := int(u.utype)
		cpper := i32(i_u_prop_int(st, ut, "cp-per-self-build"))
		if cpper <= 0 { continue }
		if u.cp >= i32(i_u_prop_int(st, ut, "cp-to-self-build")) {
			u.cp += cpper
			cpmax := i32(i_u_prop_int(st, ut, "cp"))
			if u.cp > cpmax { u.cp = cpmax }
			if i_hu_completed(st, slot) {
				ph_make_unit_complete(st, slot)
			}
		}
	}
}

ph_run_auto_change_types :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "auto-upgrade-to") >= 0 { any = true; break }
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_is_active(st, slot) { continue }
		u := &st.units[slot]
		ut := int(u.utype)
		u2_auto := i_u_prop_int(st, ut, "auto-upgrade-to")
		if u2_auto < 0 || int(u2_auto) >= nu { continue }
		u2 := int(u2_auto)
		if !ph_check_change_type_action(st, slot, slot, u2, true) { continue }
		if int(u.transport_id) >= 0 {
			if ph_type_can_occupy_transport_skip(st, u2, int(u.transport_id), slot) {
				_ = ph_change_unit_type(st, slot, u2, PH_H_UNIT_TYPE_CHANGED, -1)
			}
		} else {
			if i_type_can_occupy_cell_without(st, u2, u.x, u.y, slot) {
				_ = ph_change_unit_type(st, slot, u2, PH_H_UNIT_TYPE_CHANGED, -1)
			}
		}
	}
}

ph_check_change_type_action :: proc(st: ^Init_State, actor_slot, morpher_slot, u3: int, at_turn_start: bool) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	if morpher_slot < 0 || morpher_slot >= len(st.units) { return false }
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, morpher_slot) { return false }
	if u3 < 0 || u3 >= len(st.units_def.rows) { return false }
	if !ph_can_act(st, actor_slot, morpher_slot) { return false }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[morpher_slot].utype)
	if !at_turn_start && itable_get(st, "can-change-type-to", u2, u3) == 0 { return false }
	if at_turn_start && u3 != int(i_u_prop_int(st, u2, "auto-upgrade-to")) { return false }
	// can_change_type_to(u2,u3,side)
	side_i := int(st.units[actor_slot].side)
	if i_u_prop_int(st, u3, "tech-to-change-type-to") > 0 {
		tech := st.sides[side_i].tech[u3] if side_i >= 0 && side_i < len(st.sides) && u3 < len(st.sides[side_i].tech) else 0
		if tech < i32(i_u_prop_int(st, u3, "tech-to-change-type-to")) { return false }
	}
	if !i_type_allowed_on_side(st, u3, side_i) { return false }
	if i_hu_in_play(st, actor_slot) && i_hu_in_play(st, morpher_slot) {
		// materials
		nm := len(st.materials.rows)
		avail := make([dynamic]i64); defer delete(avail)
		availmax := make([dynamic]i64); defer delete(availmax)
		ph_get_materials_availability(st, actor_slot, morpher_slot, &avail, &availmax, false)
		req := make([dynamic]i64, nm); defer delete(req)
		for m := 0; m < nm; m += 1 {
			req[m] = max(i64(itable_get(st, "material-to-change-type", u2, m)),
				i64(itable_get(st, "consumption-per-change-type", u2, m)))
		}
		if !ph_can_meet_materials_requirement(req[:], avail[:], availmax[:]) { return false }
	}
	if st.units[morpher_slot].size < i32(itable_get(st, "size-to-change-type", u2, u3)) { return false }
	if st.units[morpher_slot].cxp < i32(itable_get(st, "cxp-to-change-type", u2, u3)) { return false }
	// occupants requirement
	nu := len(st.units_def.rows)
	needed := make([]i32, nu); defer delete(needed)
	for u4 := 0; u4 < nu; u4 += 1 {
		needed[u4] = itable_get(st, "occupants-to-change-type", u2, u4)
	}
	occ := int(st.units[morpher_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		u4 := int(st.units[occ].utype)
		if needed[u4] > 0 { needed[u4] -= 1 }
		occ = int(st.units[occ].nexthere)
	}
	for b in needed { if b > 0 { return false } }
	_ = u
	return true
}

ph_run_unit_fates :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any_wreck := false; any_vanish := false; any_surrender := false; any_revolt := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "lost-wreck") > 0 { any_wreck = true }
		if i_u_prop_int(st, u, "lost-vanish") > 0 { any_vanish = true }
		if i_u_prop_int(st, u, "lost-revolt") > 0 { any_revolt = true }
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "lost-surrender", u, u2) > 0 { any_surrender = true }
		}
	}
	if !(any_wreck || any_vanish || any_surrender || any_revolt) { return }
	anylost := false
	for si := 0; si < len(st.sides); si += 1 {
		if ph_side_lost(st, si) { anylost = true; break }
	}
	if !anylost { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !ph_side_lost(st, int(st.units[slot].side)) { continue }
		if i_hu_in_play(st, slot) && any_wreck {
			chance := i_u_prop_int(st, int(st.units[slot].utype), "lost-wreck")
			if chance > 0 && init_rng_xrandom(st, 10000) < i32(chance) {
				ph_wreck_unit(st, slot, PH_H_UNIT_WRECKED, PH_WRECK_SIDE_LOST, -1, -1)
			}
		}
		if i_hu_in_play(st, slot) && any_vanish {
			chance := i_u_prop_int(st, int(st.units[slot].utype), "lost-vanish")
			if chance > 0 && init_rng_xrandom(st, 10000) < i32(chance) {
				ph_kill_unit(st, slot, PH_H_UNIT_VANISHED)
			}
		}
		if i_hu_in_play(st, slot) {
			if any_surrender {
				// lost_unit_surrender checks stack and adjacent cells
				cur := i_stack_at(st, st.units[slot].x, st.units[slot].y)
				for cur >= 0 {
					next := int(st.units[cur].nexthere)
					if i_hu_in_play(st, cur) && int(st.units[cur].side) != int(st.units[slot].side) {
						ch := itable_get(st, "lost-surrender", int(st.units[slot].utype), int(st.units[cur].utype))
						if ch > 0 && i_visible_to(st, slot, cur) && init_rng_xrandom(st, 10000) < ch {
							i_capture_unit_turnstart(st, cur, slot)
						}
					}
					cur = next
				}
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					if !i_hu_in_play(st, slot) { break }
					x1, y1, ok := i_interior_point_in_dir(st, st.units[slot].x, st.units[slot].y, dir)
					if !ok { continue }
					cur = i_stack_at(st, x1, y1)
					for cur >= 0 {
						next := int(st.units[cur].nexthere)
						if i_hu_in_play(st, cur) && int(st.units[cur].side) != int(st.units[slot].side) {
							ch := itable_get(st, "lost-surrender", int(st.units[slot].utype), int(st.units[cur].utype))
							if ch > 0 && i_visible_to(st, slot, cur) && init_rng_xrandom(st, 10000) < ch {
								i_capture_unit_turnstart(st, cur, slot)
							}
						}
						cur = next
					}
				}
			}
			if any_revolt && i_hu_in_play(st, slot) {
				chance := i_u_prop_int(st, int(st.units[slot].utype), "lost-revolt")
				if chance > 0 && init_rng_xrandom(st, 10000) < i32(chance) {
					i_unit_revolt_one(st, slot, true)
				}
			}
		}
	}
}

ph_run_detonation_accidents :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	any := false
	for u := 0; u < nu && !any; u += 1 {
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "detonation-accident-chance", u, t) > 0 { any = true; break }
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:]); defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { continue }
		t := int(i_terrain_at(st, u.x, u.y))
		chance := itable_get(st, "detonation-accident-chance", int(u.utype), t)
		if chance > 0 && init_rng_xrandom(st, 10000) < chance {
			ph_detonate_unit(st, slot)
			ph_reckon_damage_around(st, u.x, u.y, ph_detonate_urange_max(st), slot)
		}
	}
}

ph_detonate_urange_max :: proc(st: ^Init_State) -> i32 {
	nu := len(st.units_def.rows)
	best: i32 = -1
	for u := 0; u < nu; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			r := itable_get(st, "detonation-unit-range", u, u2)
			if r > best { best = r }
		}
	}
	return best
}

ph_detonate_unit :: proc(st: ^Init_State, slot: int) {
	// Minimal detonation core; terrain damage is not modeled in this snapshot.
	u := &st.units[slot]
	ut := int(u.utype)
	hit := i_roll_dice1(st, i16(itable_get(st, "detonation-damage-at", ut, ut)))
	u.hp2 -= hit
	ph_damage_unit(st, slot, PH_DMG_COMBAT, -1)
	_ = u
}

ph_reckon_damage_around :: proc(st: ^Init_State, cx, cy, r: i32, detonator_slot: int) {
	// Simplified area walk: damage all units in same cell (r<=0) || within r.
	dist := min(r, st.area.maxdim)
	y1 := cy - dist; y2 := cy + dist
	y := y1
	for y <= y2 {
		if i_between(1, y, st.area.height - 2) {
			x1 := cx - (y < cy ? (y - y1) : dist)
			x2 := cx + (y > cy ? (y2 - y) : dist)
			x := x1
			for x <= x2 {
				if i_in_area(st, x, y) {
					xx := i_wrapx(st, x)
					if ph_detonate_urange_max(st) <= 0 || i_distance(st, cx, cy, xx, y) <= r {
						cur := i_stack_at(st, xx, y)
						for cur >= 0 {
							next := int(st.units[cur].nexthere)
							ph_damage_unit(st, cur, PH_DMG_COMBAT, detonator_slot)
							cur = next
						}
					}
				}
				x += 1
			}
		}
		y += 1
	}
}

ph_can_enter_action :: proc(st: ^Init_State, actor_slot, agent_slot, dest_slot: int) -> bool {
	if !ph_is_active(st, actor_slot) || !ph_is_active(st, agent_slot) { return false }
	if dest_slot < 0 || dest_slot >= len(st.units) { return false }
	if !st.units[dest_slot].used || !st.units[dest_slot].alive { return false }
	if !i_trusted_side(st, int(st.units[actor_slot].side), int(st.units[dest_slot].side)) { return false }
	if !i_can_occupy_transport(st, int(st.units[agent_slot].utype), dest_slot) { return false }
	return true
}

ph_do_enter_action :: proc(st: ^Init_State, actor_slot: int, dest_slot: int) {
	if actor_slot < 0 || actor_slot >= len(st.units) { return }
	if dest_slot < 0 || dest_slot >= len(st.units) { return }
	i_leave_cell(st, actor_slot)
	_ = i_enter_transport(st, actor_slot, dest_slot)
}

ph_hevt_u_mask :: proc(hevt: i32) -> u32 {
	switch hevt {
	case 12, 13: return 1 << 1 // unit-created/completed: SU
	case 14: return 1 << 0 // moved: Uxy
	case 15: return (1 << 0) | (1 << 1) // assaulted: UUxy
	case 16: return 1 << 0 // damaged: Unn
	case 17: return (1 << 0) | (1 << 1) // captured: UUS
	case 18, 19: return 1 << 0 // acquired/revolted: US
	case 20: return (1 << 0) | (1 << 1) // surrendered: UUS
	case 21, 22: return 1 << 0 // killed/wrecked: Uu
	case 23, 24, 25: return 1 << 0
	case 26: return (1 << 0) | (1 << 1) // garrisoned: UU
	case 27, 28, 29, 30, 31, 32, 33: return 1 << 0
	case 34, 35: return (1 << 0) | (1 << 1) // type/name changed: UUu/UU
	}
	return 0
}

ph_record_event4 :: proc(st: ^Init_State, hevt: i32, observers: i32, d0, d1, d2, d3: int) {
	if !st.history_started { return }
	date := i32(init_globals_get_int(st, "turn"))
	append(&st.hist_events, I_Hist_Event{
		type = hevt, startdate = date, enddate = date, observers = observers,
		data = [4]i32{i32(d0), i32(d1), i32(d2), i32(d3)},
	})
}

ph_record_event_n :: proc(st: ^Init_State, hevt: i32, observers: i32, data: []i32) {
	if !st.history_started { return }
	date := i32(init_globals_get_int(st, "turn"))
	ev := I_Hist_Event{type = hevt, startdate = date, enddate = date, observers = observers}
	for i := 0; i < len(data) && i < 4; i += 1 { ev.data[i] = data[i] }
	append(&st.hist_events, ev)
}

ph_history_start :: proc(st: ^Init_State) {
	if st.history_started { return }
	st.history_started = true
	ph_record_event_n(st, 2, -1, nil) // log-started, ALLSIDES
}

ph_rewrite_unit_refs :: proc(st: ^Init_State, oldid, newid: i32) {
	for &ev in st.hist_events {
		mask := ph_hevt_u_mask(ev.type)
		for i := 0; i < 4; i += 1 {
			if (mask & (u32(1) << u32(i))) != 0 && ev.data[i] == oldid {
				ev.data[i] = newid
			}
		}
	}
}

ph_create_past_unit :: proc(st: ^Init_State, utype: i32, id_in: i32, name: string, number, x, y, z, side_id: i32) -> i32 {
	id := id_in
	if id == 0 {
		id = st.next_past_unit_id
		st.next_past_unit_id -= 1
	} else {
		if id - 1 < st.next_past_unit_id { st.next_past_unit_id = id - 1 }
	}
	nm := ""
	if len(name) > 0 { nm = strings.clone(name) }
	append(&st.past_units, I_Past_Unit{
		id = id, utype = utype, x = x, y = y, z = z, side_id = side_id,
		name = nm, number = number,
	})
	return id
}

ph_unit_to_past :: proc(st: ^Init_State, slot: int) -> i32 {
	u := &st.units[slot]
	side_id: i32 = 0
	if int(u.side) >= 0 && int(u.side) < len(st.sides) { side_id = st.sides[u.side].id }
	pastid := ph_create_past_unit(st, u.utype, 0, u.name, u.number, u.x, u.y, u.z, side_id)
	ph_rewrite_unit_refs(st, u.id, pastid)
	return pastid
}

ph_record_unit_death :: proc(st: ^Init_State, slot: int, hevt: i32) {
	u := &st.units[slot]
	side_id: i32 = 0
	if int(u.side) >= 0 && int(u.side) < len(st.sides) { side_id = st.sides[u.side].id }
	obs: i32 = 0
	if side_id >= 0 && side_id < 32 { obs = i32(1) << u32(side_id) }
	// C's record_unit_death always creates a past unit, even before history starts.
	pastid := ph_unit_to_past(st, slot)
	if hevt >= 0 {
		ph_record_event_n(st, hevt, obs, []i32{ pastid, -1 })
	}
	// loss count uses mapped reason; before history recording count_loss still runs.
	if int(u.side) >= 0 && int(u.side) < len(st.sides) {
		i_count_loss(st, int(u.side), int(u.utype), int(ph_loss_reason_for_hevt(hevt)))
	}
}

ph_record_unit_side_change :: proc(st: ^Init_State, slot: int, new_side_slot: int, hevt: i32, agent_slot: int) {
	u := &st.units[slot]
	old_side := int(u.side)
	if old_side < 0 || old_side >= len(st.sides) { return }
	ut := int(u.utype)
	reason := hevt
	if reason == 9 { reason = PH_H_UNIT_ACQUIRED } // side-lost -> unit-acquired
	pastid := ph_unit_to_past(st, slot)
	old_sid := st.sides[old_side].id
	new_sid := st.sides[new_side_slot].id
	obs: i32 = 0
	if old_sid >= 0 && old_sid < 32 { obs |= i32(1) << u32(old_sid) }
	if new_sid >= 0 && new_sid < 32 { obs |= i32(1) << u32(new_sid) }
	if agent_slot >= 0 && agent_slot < len(st.units) {
		as := st.units[agent_slot].side
		if int(as) >= 0 && int(as) < len(st.sides) {
			asid := st.sides[as].id
			if asid >= 0 && asid < 32 { obs |= i32(1) << u32(asid) }
		}
	}
	capture := reason == PH_H_UNIT_CAPTURED_CONST || reason == PH_H_UNIT_SURRENDERED
	if capture {
		agent_id: i32 = 0
		if agent_slot >= 0 && agent_slot < len(st.units) { agent_id = st.units[agent_slot].id }
		ph_record_event_n(st, reason, obs, []i32{ pastid, agent_id, new_sid })
	} else {
		ph_record_event_n(st, reason, obs, []i32{ pastid, new_sid })
	}
	i_count_loss(st, old_side, ut, 1 if capture else 6)
	i_count_gain(st, new_side_slot, ut, 2 if capture else 3)
}

// change_unit_side exact-ish used by change_unit_type / revolts / surrenders.
ph_change_unit_side :: proc(st: ^Init_State, slot: int, new_side_slot: int, hevt: i32, agent_slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	if new_side_slot < 0 || new_side_slot >= len(st.sides) { return }
	u := &st.units[slot]
	old_side := int(u.side)
	if old_side == new_side_slot { return }
	if !i_unit_allowed_on_side(st, slot, new_side_slot) { return }
	ut := int(u.utype)
	if hevt >= 0 {
		ph_record_unit_side_change(st, slot, new_side_slot, hevt, agent_slot)
	}
	// occupants first (unless wreck)
	if hevt != PH_H_UNIT_WRECKED && hevt != PH_H_UNIT_WRECKED_IN_ACCIDENT {
		occs := make([dynamic]int)
		defer delete(occs)
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			append(&occs, occ)
			occ = int(st.units[occ].nexthere)
		}
		for oi in occs { ph_change_unit_side(st, oi, new_side_slot, hevt, agent_slot) }
	}
	u = &st.units[slot]
	if u.alive && i_inside_area(st, u.x, u.y) {
		if st.view_sim.active {
			i_sim_cover_area(st, &st.view_sim, old_side, slot, int(u.transport_id), u.x, u.y, -1, -1)
		}
		init_unit_set_side(st, slot, new_side_slot)
		u.number = 0
		i_assign_unit_number(st, slot)
		if i_u_prop_int(st, ut, "tech-from-ownership") > 0 {
			if u.side >= 0 && int(u.side) < len(st.sides) && ut < len(st.sides[int(u.side)].tech) {
				tfo := i32(i_u_prop_int(st, ut, "tech-from-ownership"))
				if st.sides[int(u.side)].tech[ut] < tfo { st.sides[int(u.side)].tech[ut] = tfo }
			}
		}
		if st.view_sim.active {
			i_sim_cover_area(st, &st.view_sim, new_side_slot, slot, int(u.transport_id), -1, -1, u.x, u.y)
			i_sim_see_exact(st, &st.view_sim, old_side, u.x, u.y)
		}
	}
	i_init_unit_plan(st, slot)
	_ = ut
}

i_cell_see_always_count :: proc(st: ^Init_State, slot: int, count: ^int, depth: int) {
	if slot < 0 || slot >= len(st.units) || depth > 3 { return }
	if i_u_prop_int(st, int(st.units[slot].utype), "see-always") != 0 { count^ += 1 }
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		i_cell_see_always_count(st, occ, count, depth + 1)
		occ = next
	}
}

i_cell_see_always_n :: proc(st: ^Init_State, x, y: i32) -> int {
	count := 0
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		i_cell_see_always_count(st, cur, &count, 0)
		cur = next
	}
	return count
}

i_capture_unit_2 :: proc(st: ^Init_State, initiator_slot, pris_slot: int, prev_side_idx: int) {
	if pris_slot < 0 || pris_slot >= len(st.units) { return }
	u := &st.units[pris_slot]
	if !u.used || !u.alive { return }
	// cxp/morale on capture (kernel/combat.c capture_unit_2).
	ut := int(u.utype)
	cxp_eff := i32(i_u_prop_int(st, ut, "cxp-on-capture-effect"))
	u.cxp = (u.cxp * cxp_eff) / 100
	cxp_max := i32(i_u_prop_int(st, ut, "cxp-max"))
	if initiator_slot >= 0 && initiator_slot < len(st.units) {
		u.cxp = min(st.units[initiator_slot].cxp, cxp_max)
	} else {
		u.cxp = min(u.cxp, cxp_max)
	}
	if int(u.side) >= 0 && int(u.side) < len(st.sides) &&
		st.sides[int(u.side)].id == u.origside {
		oldmor := u.morale
		ph_change_morale(st, pris_slot, 1, ((oldmor + 1) * 50) + 50)
	} else {
		u.morale = u.morale / 2
	}
	i_init_unit_plan(st, pris_slot)
	// Potential transfer of enemy knowledge to capturing side.
	if st.view_sim.active && initiator_slot >= 0 && initiator_slot < len(st.units) &&
		prev_side_idx >= 0 && prev_side_idx < len(st.sides) {
		newside := int(st.units[initiator_slot].side)
		if newside >= 0 && newside < len(st.sides) &&
			init_globals_get_int(st, "see-all") == 0 &&
			st.sides[prev_side_idx].id != 0 {
			chance := i32(i_u_prop_int(st, ut, "see-terrain-if-captured"))
			if init_globals_get_int(st, "terrain-seen") == 0 &&
				init_rng_probability(st, chance) {
				for x := i32(0); x < st.area.width; x += 1 {
					for y := i32(0); y < st.area.height; y += 1 {
						if !i_x_in_area(st, x, y) { continue }
						pv := i_terrain_view_val(st, prev_side_idx, x, y)
						if pv != 0 && i_terrain_view_val(st, newside, x, y) == 0 {
							i_set_tview_val(st, &st.view_sim, newside, x, y, pv)
							n := i_cell_see_always_n(st, x, y)
							for _i := 0; _i < n; _i += 1 {
								i_sim_see_exact(st, &st.view_sim, newside, x, y)
								i_sim_add_cover(&st.view_sim, st, newside, x, y, 1)
							}
						}
					}
				}
			}
			// see-others-if-captured loop over previous side's units.
			if prev_side_idx < len(st.side_lists) {
				list := make([dynamic]i32, len(st.side_lists[prev_side_idx]))
				copy(list[:], st.side_lists[prev_side_idx][:])
				defer delete(list)
				for s32 in list {
					uslot := int(s32)
					if uslot < 0 || uslot >= len(st.units) { continue }
					if !i_hu_in_play(st, uslot) { continue }
					ch := i32(itable_get(st, "see-others-if-captured", ut, int(st.units[uslot].utype)))
					if init_rng_probability(st, ch) {
						x := st.units[uslot].x; y := st.units[uslot].y
						i_sim_see_exact(st, &st.view_sim, newside, x, y)
						n := i_cell_see_always_n(st, x, y)
						for _i := 0; _i < n; _i += 1 {
							i_sim_add_cover(&st.view_sim, st, newside, x, y, 1)
						}
					}
				}
			}
		}
	}
	// Recurse into occupants.
	occs := make([dynamic]int)
	defer delete(occs)
	occ := int(st.units[pris_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		append(&occs, occ)
		occ = int(st.units[occ].nexthere)
	}
	for oi in occs { i_capture_unit_2(st, initiator_slot, oi, prev_side_idx) }
}

PH_H_UNIT_CAPTURED_CONST :: i32(17)


ph_cache_init_tech_levels :: proc(st: ^Init_State) {
	if !ph_using_tech_levels(st) { return }
	for si := 0; si < len(st.sides); si += 1 {
		for u := 0; u < len(st.units_def.rows); u += 1 {
			for len(st.sides[si].inittech) <= u { append(&st.sides[si].inittech, 0) }
			if u < len(st.sides[si].tech) {
				st.sides[si].inittech[u] = st.sides[si].tech[u]
			}
		}
	}
}

ph_reset_all_reserves :: proc(st: ^Init_State) {
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used { continue }
		u.plan_reserve = false
		u.plan_delayed = false
		u.researchdone = false
	}
}

// Capture mplayer AI's initial strategy strength snapshot at player-assignment
// time (after final_init, before run_game's turn start).
ph_compute_ai_snapshots :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	// Side ids in increasing order, matching historical for_all_sides order.
	n_all := 0
	max_id := 0
	for s in st.sides {
		if int(s.id) > max_id { max_id = int(s.id) }
	}
	nids := max_id + 1
	id_to_slot := make([]int, nids); defer delete(id_to_slot)
	for i in 0 ..< nids { id_to_slot[i] = -1 }
	for si := 0; si < len(st.sides); si += 1 { id_to_slot[int(st.sides[si].id)] = si }
	// Determine whether each side has a local mplayer AI.
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		has_ai := false
		if s.player_id >= 0 {
			pidx := i_find_player_index(st, s.player_id)
			if pidx >= 0 && st.players[pidx].aitypename == "mplayer" {
				has_ai = true
			}
		}
		if !has_ai { continue }
		// strengths0 [side id] x [utype]
		str := make([dynamic][dynamic]i32, nids)
		for sid in 0 ..< nids {
			arr := make([dynamic]i32, nu)
			for u in 0 ..< nu { arr[u] = 0 }
			str[sid] = arr
		}
		for sid in 0 ..< nids {
			tslot := id_to_slot[sid]
			if tslot < 0 { continue }
			ai_side := si
			trusted_target := (tslot == ai_side) || i_trusted_side(st, ai_side, tslot)
			if trusted_target {
				if tslot < len(st.side_lists) {
					for s32 in st.side_lists[tslot] {
						slot := int(s32)
						if slot < 0 || slot >= len(st.units) { continue }
						u := &st.units[slot]
						if !u.used || !u.alive { continue }
						if !(u.cp >= i32(i_u_prop_int(st, int(u.utype), "cp"))) { continue }
						ut := int(u.utype)
						if ut >= 0 && ut < nu { str[sid][ut] += 1 }
					}
				}
			} else {
				// Enemy sides: count top-level on-board completed units.
				for x := i32(0); x < st.area.width; x += 1 {
					for y := i32(0); y < st.area.height; y += 1 {
						if !i_in_area(st, x, y) { continue }
						cur := i_stack_at(st, x, y)
						for cur >= 0 {
							next := int(st.units[cur].nexthere)
							u := &st.units[cur]
							if u.used && u.alive && int(u.side) == tslot &&
								u.cp >= i32(i_u_prop_int(st, int(u.utype), "cp")) {
								ut := int(u.utype)
								if ut >= 0 && ut < nu { str[sid][ut] += 1 }
							}
							cur = next
						}
					}
				}
			}
		}
		// alstrengths0 per side1 trusts relation
		alstr := make([dynamic][dynamic]i32, nids)
		for sid in 0 ..< nids {
			arr := make([dynamic]i32, nu)
			for u in 0 ..< nu { arr[u] = 0 }
			alstr[sid] = arr
		}
		for sid in 0 ..< nids {
			tslot := id_to_slot[sid]
			if tslot < 0 { continue }
			for sid2 in 0 ..< nids {
				t2 := id_to_slot[sid2]
				if t2 < 0 { continue }
				trust := (tslot == t2) || i_trusted_side(st, tslot, t2)
				if !trust { continue }
				for u in 0 ..< nu { alstr[sid][u] += str[sid2][u] }
			}
		}
		clear(&s.ai_points0); clear(&s.ai_alpoints0)
		for old in s.ai_strengths0 { delete(old) }
		clear(&s.ai_strengths0)
		for old in s.ai_alstrengths0 { delete(old) }
		clear(&s.ai_alstrengths0)
		for sid in 0 ..< nids {
			pts: i64 = 0
			apts: i64 = 0
			for u in 0 ..< nu {
				pv := i_u_prop_int(st, u, "point-value")
				pts += i64(str[sid][u]) * pv
				apts += i64(alstr[sid][u]) * pv
			}
			append(&s.ai_points0, i32(pts))
			append(&s.ai_alpoints0, i32(apts))
			// move ownership of arrays
			append(&s.ai_strengths0, str[sid])
			append(&s.ai_alstrengths0, alstr[sid])
		}
		// Prevent double free: clear dynamic slots we moved.
		clear(&str); clear(&alstr)
		s.ai_has_state = true
	}
}
