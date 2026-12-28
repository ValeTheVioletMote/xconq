package engine

import "core:fmt"
import "core:strings"

// M6 combat and combat actions ported from kernel/combat.c, kernel/task.c
// combat task handlers, and the supporting unit/view rules. All tables and
// properties come from the parsed historical model; RNG draw order mirrors
// the kernel routines exactly.

CM_H_UNIT_ASSAULTED :: i32(15)
CM_H_UNIT_DAMAGED :: i32(16)
CM_H_UNIT_CAPTURED :: i32(17)
CM_H_UNIT_ACQUIRED :: i32(18)
CM_H_UNIT_REVOLTED :: i32(19)
CM_H_UNIT_SURRENDERED :: i32(20)
CM_H_UNIT_KILLED :: i32(21)
CM_H_UNIT_WRECKED :: i32(22)
CM_H_UNIT_DIED_IN_ACCIDENT :: i32(23)
CM_H_UNIT_WRECKED_IN_ACCIDENT :: i32(24)
CM_H_UNIT_VANISHED :: i32(25)
CM_H_UNIT_GARRISONED :: i32(26)
CM_H_UNIT_DISBANDED :: i32(27)
CM_H_UNIT_STARVED :: i32(28)
CM_H_UNIT_DIED_FROM_ATTRITION :: i32(30)
CM_H_UNIT_WRECKED_FROM_ATTRITION :: i32(31)
CM_H_UNIT_LEFT_WORLD :: i32(33)
CM_H_UNIT_TYPE_CHANGED :: i32(34)

CM_WRECK_UNSPECIFIED :: i32(0)
CM_WRECK_KILLED :: i32(1)
CM_WRECK_STARVED :: i32(2)
CM_WRECK_ACCIDENT :: i32(3)
CM_WRECK_ATTRITED :: i32(4)
CM_WRECK_TERRAIN :: i32(5)
CM_WRECK_SIDE_LOST :: i32(6)

CM_HIT_METHOD_NONE :: i32(0x0)
CM_HIT_METHOD_ATTACK :: i32(0x1)
CM_HIT_METHOD_FIRE :: i32(0x2)
CM_HIT_METHOD_DETONATE :: i32(0x4)
CM_HIT_METHOD_TRANSPORT :: i32(0x8)
CM_HIT_METHOD_OCCUPANT :: i32(0x10)
CM_HIT_METHOD_ANY :: i32(0x1 | 0x2 | 0x4 | 0x8 | 0x10)

CM_CAPTURE_METHOD_NONE :: i32(0x0)
CM_CAPTURE_METHOD_CAPTURE :: i32(0x1)
CM_CAPTURE_METHOD_ATTACK :: i32(0x2)
CM_CAPTURE_METHOD_FIRE :: i32(0x4)
CM_CAPTURE_METHOD_DETONATE :: i32(0x8)
CM_CAPTURE_METHOD_TRANSPORT :: i32(0x16)
CM_CAPTURE_METHOD_OCCUPANT :: i32(0x32)
CM_CAPTURE_METHOD_ANY :: i32(0x1 | 0x2 | 0x4 | 0x8 | 0x16 | 0x32)

CM_DESTRUCT_ORDINARY :: i32(0)
CM_DESTRUCT_VANISH :: i32(1)

// ---- Small numeric/dice/RNG helpers ----

cm_alive :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	return u.used && u.hp > 0
}

cm_in_play :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	return u.used && u.hp > 0 && i_inside_area(st, u.x, u.y)
}

cm_completed :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	return u.cp >= i32(i_u_prop_int(st, int(u.utype), "cp"))
}

cm_active :: proc(st: ^Init_State, slot: int) -> bool {
	return cm_in_play(st, slot) && cm_completed(st, slot)
}

cm_trunc :: proc(a, b: i32) -> i32 {
	if b == 0 { return 0 }
	return a / b
}

cm_side_id :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.sides) { return 0 }
	return st.sides[slot].id
}

cm_side_mask_of_slot :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.sides) { return 0 }
	sid := st.sides[slot].id
	if sid < 0 || sid >= 31 { return 0 }
	return i32(1) << u32(sid)
}

cm_side_slot_by_id :: proc(st: ^Init_State, sid: i32) -> int {
	return init_side_index_by_id(st, sid)
}

cm_indep_side_slot :: proc(st: ^Init_State) -> int {
	return init_side_index_by_id(st, 0)
}

cm_is_indep_slot :: proc(st: ^Init_State, slot: int) -> bool {
	return slot >= 0 && slot < len(st.sides) && st.sides[slot].id == 0
}

cm_unit_trusts_unit :: proc(st: ^Init_State, u1, u2: int) -> bool {
	return i_unit_trusts_unit(st, u1, u2)
}

cm_trusted_side :: proc(st: ^Init_State, a, b: int) -> bool {
	return i_trusted_side(st, a, b)
}

cm_enemy_side :: proc(st: ^Init_State, a, b: int) -> bool {
	if a < 0 || b < 0 || a >= len(st.sides) || b >= len(st.sides) { return true }
	if i_trusted_side(st, a, b) { return false }
	return a != b
}

cm_completed_type_ok :: proc(st: ^Init_State, ut: int) -> bool {
	_ = st
	_ = ut
	return true
}

cm_could_carry :: proc(st: ^Init_State, u1, u2: int) -> bool {
	return i_uu_capacity_x(st, u1, u2) > 0 || i_uu_size(st, u2, u1) <= i_u_capacity(st, u1)
}

cm_could_be_on :: proc(st: ^Init_State, u, t: int) -> bool {
	if i_t_capacity(st, t) < itable_get(st, "unit-size-in-terrain", u, t) &&
		itable_get(st, "terrain-capacity-x", u, t) <= 0 {
		return false
	}
	return true
}

cm_impassable :: proc(st: ^Init_State, slot: int, x, y: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return true }
	u := &st.units[slot]
	t := int(i_terrain_at(st, x, y))
	return !cm_could_be_on(st, int(u.utype), t)
}

cm_fire_hit_chance :: proc(st: ^Init_State, u, u2: int) -> i32 {
	v := itable_get(st, "fire-hit-chance", u, u2)
	if v != -1 { return v }
	return itable_get(st, "hit-chance", u, u2)
}

cm_fire_damage :: proc(st: ^Init_State, u, u2: int) -> i32 {
	v := itable_get(st, "fire-damage", u, u2)
	if v != -1 { return v }
	return itable_get(st, "damage", u, u2)
}

cm_indep_capture_chance :: proc(st: ^Init_State, u, u2: int) -> i32 {
	v := itable_get(st, "independent-capture-chance", u, u2)
	if v != -1 { return v }
	return itable_get(st, "capture-chance", u, u2)
}

cm_capture_chance :: proc(st: ^Init_State, u, u2: int, side_slot: int) -> i32 {
	if cm_is_indep_slot(st, side_slot) {
		return cm_indep_capture_chance(st, u, u2)
	}
	return itable_get(st, "capture-chance", u, u2)
}

cm_dice1_parts :: proc(raw: i32) -> (numdice, die, offset: i32, is_dice: bool) {
	hi := raw >> 14
	if hi == 0 || hi == 3 {
		return 0, 0, raw, false
	}
	numdice = ((raw >> 11) & 0x07) + 1
	die = ((raw >> 7) & 0x0f) + 2
	if (raw & 0x8000) != 0 {
		offset = -(raw & 0x7f) - 1
	} else {
		offset = raw & 0x7f
	}
	return numdice, die, offset, true
}

cm_dice1_roll_min :: proc(raw: i32) -> i32 {
	nd, _, off, is_dice := cm_dice1_parts(raw)
	if !is_dice {
		return off if off > 0 else 0
	}
	return (off if off > 0 else 0) + nd
}

cm_roll_dice1 :: proc(st: ^Init_State, raw: i32) -> i32 {
	return i_roll_dice1(st, i16(raw))
}

cm_multiply_dice1 :: proc(raw: i32, mult: i32) -> i32 {
	nd, die, off, is_dice := cm_dice1_parts(raw)
	if !is_dice {
		off = cm_trunc(off * mult, 100)
		off = max(-16384, min(off, 16383))
		return off
	}
	die = cm_trunc(die * mult, 100)
	die = max(2, min(die, 17))
	off = cm_trunc(off * mult, 100)
	off = max(-128, min(off, 127))
	enc: i32 = 0
	enc = (1 << 14) | ((nd - 1) << 11) | ((die - 2) << 7)
	if off > 0 {
		enc |= off & 0x7f
	} else {
		enc |= (1 << 15) | ((-off - 1) & 0x7f)
	}
	return i32(i16(enc))
}

// ---- Table wrappers ----

cm_acp_to_attack :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return itable_get(st, "acp-to-attack", u, u2)
}
cm_acp_to_defend :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return itable_get(st, "acp-to-defend", u, u2)
}
cm_acp_to_capture :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return itable_get(st, "acp-to-capture", u, u2)
}
cm_acp_to_be_fired_on :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return itable_get(st, "acp-to-be-fired-on", u, u2)
}
cm_acp_to_fire :: proc(st: ^Init_State, u: int) -> i32 {
	return i32(i_u_prop_int(st, u, "acp-to-fire"))
}
cm_acp_to_detonate :: proc(st: ^Init_State, u: int) -> i32 {
	return i32(i_u_prop_int(st, u, "acp-to-detonate"))
}
cm_acp_retreat :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if u2 < 0 || u2 >= len(st.units_def.rows) {
		// Historical table getter warns and returns the compiled default.
		return i32(itable_get(st, "acp-for-retreat", u, u2))
	}
	return itable_get(st, "acp-for-retreat", u, u2)
}
cm_acp_indep :: proc(st: ^Init_State, u: int) -> bool {
	return i_u_prop_int(st, u, "acp-independent") != 0
}
cm_could_detonate :: proc(st: ^Init_State, u: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_detonate(st, u) == 0 { return false }
	return true
}
cm_could_fire_at :: proc(st: ^Init_State, u, u2: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_fire(st, u) == 0 { return false }
	return init_globals_get_int(st, "combat-model") == 0 && cm_fire_hit_chance(st, u, u2) > 0
}
cm_fire_range :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_fire_at(st, u, u2) { return -1 }
	if init_globals_get_int(st, "combat-model") == 0 {
		if i_u_prop_int(st, u, "range") < i_u_prop_int(st, u, "range-min") { return -1 }
		return i32(i_u_prop_int(st, u, "range"))
	}
	return -1
}
cm_could_attack :: proc(st: ^Init_State, u, u2: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_attack(st, u, u2) == 0 { return false }
	model := init_globals_get_int(st, "combat-model")
	if model == 0 && itable_get(st, "hit-chance", u, u2) != 0 { return true }
	if model == 1 && i_u_prop_int(st, u, "attack") != 0 { return true }
	return false
}
cm_attack_range :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_attack(st, u, u2) { return -1 }
	model := init_globals_get_int(st, "combat-model")
	if model == 0 {
		if itable_get(st, "attack-range", u, u2) < itable_get(st, "attack-range-min", u, u2) { return -1 }
		return itable_get(st, "attack-range", u, u2)
	}
	if model == 1 { return 1 }
	return -1
}
cm_could_damage_by_0dist_detonation :: proc(st: ^Init_State, u, u2: int) -> bool {
	if !cm_could_detonate(st, u) { return false }
	if cm_dice1_roll_min(itable_get(st, "detonation-damage-at", u, u2)) <= 0 { return false }
	return true
}
cm_could_damage_by_ranged_detonation :: proc(st: ^Init_State, u, u2: int) -> bool {
	if !cm_could_detonate(st, u) { return false }
	if cm_dice1_roll_min(itable_get(st, "detonation-damage-adjacent", u, u2)) <= 0 { return false }
	if itable_get(st, "detonation-unit-range", u, u2) == 0 { return false }
	return true
}
cm_could_damage_by_detonation :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_damage_by_0dist_detonation(st, u, u2) ||
		cm_could_damage_by_ranged_detonation(st, u, u2)
}
cm_detonate_urange :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_damage_by_0dist_detonation(st, u, u2) &&
		!cm_could_damage_by_ranged_detonation(st, u, u2) {
		return -1
	}
	return itable_get(st, "detonation-unit-range", u, u2)
}
cm_detonate_urange_max_type :: proc(st: ^Init_State, u: int) -> i32 {
	nu := len(st.units_def.rows)
	best: i32 = -1
	for u2 := 0; u2 < nu; u2 += 1 {
		r := cm_detonate_urange(st, u, u2)
		if r > best { best = r }
	}
	return best
}
cm_detonate_urange_max :: proc(st: ^Init_State) -> i32 {
	nu := len(st.units_def.rows)
	best: i32 = -1
	for u := 0; u < nu; u += 1 {
		r := cm_detonate_urange_max_type(st, u)
		if r > best { best = r }
	}
	return best
}
cm_could_hit :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_attack(st, u, u2) || cm_could_fire_at(st, u, u2) ||
		cm_could_damage_by_detonation(st, u, u2)
}
cm_could_capture_by_fire :: proc(st: ^Init_State, u, u2: int, oside_slot: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_fire(st, u) == 0 { return false }
	if init_globals_get_int(st, "combat-model") == 1 { return false }
	if cm_fire_hit_chance(st, u, u2) != 0 {
		return cm_capture_chance(st, u, u2, oside_slot) > 0
	}
	return false
}
cm_could_capture_by_attacks :: proc(st: ^Init_State, u, u2: int, oside_slot: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_attack(st, u, u2) == 0 { return false }
	model := init_globals_get_int(st, "combat-model")
	if model == 1 && i_u_prop_int(st, u, "attack") == 0 { return false }
	if (model == 0 && itable_get(st, "hit-chance", u, u2) == 0) && model != 1 { return false }
	if (model == 0 || model == 1) {
		return cm_capture_chance(st, u, u2, oside_slot) > 0
	}
	return false
}
cm_could_capture_by_capture :: proc(st: ^Init_State, u, u2: int, oside_slot: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_capture(st, u, u2) == 0 { return false }
	if init_globals_get_int(st, "combat-model") == 1 { return false }
	return cm_capture_chance(st, u, u2, oside_slot) > 0
}
cm_could_capture :: proc(st: ^Init_State, u, u2: int, oside_slot: int) -> bool {
	return cm_could_capture_by_attacks(st, u, u2, oside_slot) ||
		cm_could_capture_by_fire(st, u, u2, oside_slot) ||
		cm_could_capture_by_capture(st, u, u2, oside_slot)
}

// ---- Unit stack/occupant traversal helpers ----

cm_collect_occ_preorder :: proc(st: ^Init_State, slot: int, out: ^[dynamic]int, depth: int) {
	if slot < 0 || slot >= len(st.units) || depth > 3 { return }
	append(out, slot)
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		cm_collect_occ_preorder(st, occ, out, depth + 1)
		occ = next
	}
}

cm_collect_stack_with_occs :: proc(st: ^Init_State, x, y: i32, out: ^[dynamic]int) {
	clear(out)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next_top := int(st.units[cur].nexthere)
		cm_collect_occ_preorder(st, cur, out, 0)
		cur = next_top
	}
}

cm_direct_occupants :: proc(st: ^Init_State, slot: int, out: ^[dynamic]int) {
	clear(out)
	if slot < 0 || slot >= len(st.units) { return }
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		append(out, occ)
		occ = int(st.units[occ].nexthere)
	}
}

cm_apply_to_area :: proc(
	st: ^Init_State,
	x0, y0, dist: i32,
	fn: proc(st: ^Init_State, x, y: i32, data: rawptr),
	data: rawptr,
) {
	d := min(dist, st.area.maxdim)
	y1 := y0 - d
	y2 := y0 + d
	y := y1
	for y <= y2 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y - y1 if y < y0 else d)
			x2 := x0 + (y2 - y if y > y0 else d)
			x := x1
			for x <= x2 {
				if i_in_area(st, x, y) {
					fn(st, i_wrapx(st, x), y, data)
				}
				x += 1
			}
		}
		y += 1
	}
}

// ---- Set/membership helpers ----

cm_set_population_counts :: proc(st: ^Init_State, slot: int) {
	_ = st
	_ = slot
}

// ---- Combat feasibility checks (kernel/combat.c) ----

cm_has_supply_to_act :: proc(st: ^Init_State, slot: int) -> bool {
	return ph_has_supply_to_act(st, slot)
}

cm_can_act :: proc(st: ^Init_State, actor_slot, agent_slot: int) -> i32 {
	if !cm_active(st, actor_slot) { return RESULT_ERROR }
	if !cm_active(st, agent_slot) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	agent := &st.units[agent_slot]
	at := int(actor.utype)
	agt := int(agent.utype)
	si := int(actor.side)
	if si >= 0 && si < len(st.sides) {
		if agt >= 0 && agt < len(st.sides[si].could_act_with) &&
			st.sides[si].could_act_with[agt] == 0 {
			return RESULT_CANNOT_DO
		}
	}
	if !cm_has_supply_to_act(st, agent_slot) { return RESULT_NO_MATERIAL }
	_ = at
	return RESULT_OK
}

cm_has_enough_acp :: proc(st: ^Init_State, slot: int, acp: i32) -> bool {
	return action_has_enough_acp(st, slot, acp)
}

cm_can_fire :: proc(st: ^Init_State, actor_slot, firer_slot: int) -> i32 {
	if init_globals_get_int(st, "combat-model") == 1 { return RESULT_ERROR }
	rslt := cm_can_act(st, actor_slot, firer_slot)
	if rslt != RESULT_OK { return rslt }
	firer := &st.units[firer_slot]
	u2 := int(firer.utype)
	acp := cm_acp_to_fire(st, u2)
	if acp < 1 { return RESULT_CANNOT_DO }
	if !cm_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	tr := int(firer.transport_id)
	if tr >= 0 && tr < len(st.units) {
		if itable_get(st, "occupant-combat", u2, int(st.units[tr].utype)) == 0 {
			return RESULT_OCC_CANNOT_DO
		}
	}
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if firer.supply[m] < i64(itable_get(st, "material-to-fire", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

cm_can_attack :: proc(st: ^Init_State, actor_slot, attacker_slot: int, u3: int) -> i32 {
	rslt := cm_can_act(st, actor_slot, attacker_slot)
	if rslt != RESULT_OK { return rslt }
	attacker := &st.units[attacker_slot]
	u2 := int(attacker.utype)
	acp := cm_acp_to_attack(st, u2, u3)
	if acp < 1 { return RESULT_CANNOT_DO }
	if !cm_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	tr := int(attacker.transport_id)
	if tr >= 0 && tr < len(st.units) {
		if itable_get(st, "occupant-combat", u2, int(st.units[tr].utype)) == 0 {
			return RESULT_OCC_CANNOT_DO
		}
	}
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if attacker.supply[m] < i64(itable_get(st, "material-to-attack", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

cm_can_capture :: proc(st: ^Init_State, actor_slot, captor_slot: int, u3: int, eside_slot: int) -> i32 {
	rslt := cm_can_act(st, actor_slot, captor_slot)
	if rslt != RESULT_OK { return rslt }
	captor := &st.units[captor_slot]
	actor := &st.units[actor_slot]
	u2 := int(captor.utype)
	if int(actor.side) == eside_slot { return RESULT_ERROR }
	acp := cm_acp_to_capture(st, u2, u3)
	if acp < 1 { return RESULT_CANNOT_DO }
	if !cm_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	if cm_capture_chance(st, u2, u3, eside_slot) == 0 { return RESULT_CANNOT_DO }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if captor.supply[m] < i64(itable_get(st, "material-to-attack", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

cm_can_detonate :: proc(st: ^Init_State, actor_slot, detonator_slot: int) -> i32 {
	rslt := cm_can_act(st, actor_slot, detonator_slot)
	if rslt != RESULT_OK { return rslt }
	det := &st.units[detonator_slot]
	u2 := int(det.utype)
	if !cm_could_detonate(st, u2) { return RESULT_CANNOT_DO }
	acp := cm_acp_to_detonate(st, u2)
	if !cm_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	return RESULT_OK
}

// ---- Hit chance, LOS, ammo ----

cm_aux_defined :: proc(st: ^Init_State, t: int) -> bool {
	return i_aux_defined(st, t)
}

cm_enough_ammo_to_attack_unit :: proc(st: ^Init_State, unit_slot, other_slot: int) -> bool {
	unit := &st.units[unit_slot]
	other := &st.units[other_slot]
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		hitby := itable_get(st, "hit-by", int(other.utype), m)
		if hitby > 0 {
			if unit.supply[m] < i64(hitby) * i64(itable_get(st, "consumption-per-attack", int(unit.utype), m)) {
				return false
			}
		}
	}
	return true
}

cm_enough_ammo_to_fire_at_unit :: proc(st: ^Init_State, unit_slot, other_slot: int) -> bool {
	unit := &st.units[unit_slot]
	other := &st.units[other_slot]
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		hitby := itable_get(st, "hit-by", int(other.utype), m)
		if hitby > 0 {
			consump := hitby * itable_get(st, "consumption-per-fire", int(unit.utype), m)
			if consump < 0 {
				consump = hitby * itable_get(st, "consumption-per-attack", int(unit.utype), m)
			}
			if unit.supply[m] < i64(consump) { return false }
		}
	}
	return true
}

cm_enough_ammo_to_fire_one_round :: proc(st: ^Init_State, unit_slot: int) -> bool {
	unit := &st.units[unit_slot]
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if unit.supply[m] < i64(itable_get(st, "consumption-per-fire", int(unit.utype), m)) {
			return false
		}
	}
	return true
}

cm_elevation_blocks :: proc(st: ^Init_State, x, y: i32, ctx: ^CM_Elev_Ctx) -> bool {
	celldist0 := i_distance(st, ctx.tmpx0, ctx.tmpy0, x, y)
	dist0 := celldist0 * ctx.cellwid
	interpol := (ctx.tmpe1 - ctx.tmpe0) - cm_trunc(ctx.fangle * ctx.tmpdist01, 100)
	interpol = cm_trunc(interpol * dist0, ctx.tmpdist01)
	interpol = cm_trunc(interpol * dist0, ctx.tmpdist01)
	interpol += cm_trunc(ctx.fangle * dist0, 100)
	interpol += ctx.tmpe0
	el: i32 = 0
	if st.elev_def && len(st.elevations) > 0 && i_in_area(st, x, y) {
		el = i32(st.elevations[i_cell_index(st, x, y)])
	}
	t := int(i_terrain_at(st, x, y))
	el += i32(i_t_prop_int(st, t, "thickness"))
	return el > interpol
}

CM_Elev_Ctx :: struct {
	tmpx0, tmpy0, tmpe0, tmpe1, tmpdist01, cellwid, fangle: i32,
}

cm_found_blocking_elevation :: proc(
	st: ^Init_State,
	u: int,
	ux, uy, uz: i32,
	u2: int,
	u2x, u2y, u2z: i32,
) -> bool {
	_ = uz
	_ = u2
	_ = u2z
	if i_distance(st, ux, uy, u2x, u2y) <= 1 { return false }
	ctx := CM_Elev_Ctx{
		tmpx0 = ux, tmpy0 = uy,
	}
	t := int(i_terrain_at(st, ux, uy))
	ctx.tmpe0 = 0
	if st.elev_def && len(st.elevations) > 0 && i_in_area(st, ux, uy) {
		ctx.tmpe0 = i32(st.elevations[i_cell_index(st, ux, uy)])
	}
	ctx.tmpe0 += i32(itable_get(st, "weapon-height", u, t))
	ctx.tmpe1 = 0
	if st.elev_def && len(st.elevations) > 0 && i_in_area(st, u2x, u2y) {
		ctx.tmpe1 = i32(st.elevations[i_cell_index(st, u2x, u2y)])
	}
	ctx.tmpe1 += i32(itable_get(st, "body-height", u, t))
	ctx.cellwid = st.area.cellwidth
	if ctx.cellwid <= 0 { ctx.cellwid = 1 }
	ctx.fangle = i32(i_u_prop_int(st, u, "fire-angle-max"))
	ctx.tmpdist01 = i_distance(st, ux, uy, u2x, u2y) * ctx.cellwid
	// search_straight_line with elevation_blocks predicate.
	dist := i_distance(st, ux, uy, u2x, u2y)
	if dist <= 1 { return false }
	i := i32(1)
	for i < dist {
		x: i32 = ux
		y: i32 = uy
		if ux != u2x {
			x = ux + cm_trunc(i * (u2x - ux), dist)
		}
		if uy != u2y {
			y = uy + cm_trunc(i * (u2y - uy), dist)
		}
		if i_inside_area(st, x, y) {
			wx := i_wrapx(st, x)
			if cm_elevation_blocks(st, wx, y, &ctx) {
				return true
			}
		}
		i += 1
	}
	return false
}

// ---- Damage reporting helpers ----

cm_report_combat :: proc(st: ^Init_State, atker_slot, other_slot: int, kind: string) {
	m9_report_combat(st, atker_slot, other_slot, kind)
}

cm_will_report_damage :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if u.hp2 < u.hp { return true }
	occs := make([dynamic]int)
	defer delete(occs)
	cm_direct_occupants(st, slot, &occs)
	for oi in occs {
		if cm_will_report_damage(st, oi) { return true }
	}
	return false
}

cm_report_damage :: proc(
	st: ^Init_State,
	unit_slot, atker_slot, mainunit_slot: int,
	fire: bool,
) {
	if !cm_alive(st, atker_slot) { return }
	unit := &st.units[unit_slot]
	kind := ""
	if unit.hp2 <= 0 {
		if unit_slot == mainunit_slot { kind = "destroy" } else { kind = "destroy-occupant" }
	} else if unit.hp2 < unit.hp {
		if unit_slot == mainunit_slot { kind = "hit" } else { kind = "hit-occupant" }
	} else {
		if unit_slot == mainunit_slot {
			kind = "miss-fire" if fire else "miss-attack"
		} else {
			kind = "miss-occupant"
		}
	}
	cm_report_combat(st, atker_slot, unit_slot, kind)
	occs := make([dynamic]int)
	defer delete(occs)
	cm_direct_occupants(st, unit_slot, &occs)
	for oi in occs {
		cm_report_damage(st, oi, atker_slot, mainunit_slot, fire)
	}
}

// ---- Damage application, destruction, wrecking, killing ----

cm_is_number_val :: proc(v: I_Val) -> (i32, bool) {
	if n, ok := ival_as_num(v); ok {
		// Type/roll values are numeric too in the historical reader.
		#partial switch v.kind {
		case .Int, .Fixed, .Roll, .Type:
			return i32(n), true
		}
	}
	return 0, false
}

cm_match_keyword_val :: proc(v: I_Val, kw: string) -> bool {
	return v.kind == .Sym && v.text == kw
}

cm_is_nil_val :: proc(v: I_Val) -> bool {
	return v.kind == .Nil || (v.kind == .List && len(v.list) == 0)
}

cm_is_quoted_lisp :: proc(st: ^Init_State, v: I_Val) -> bool {
	if v.kind != .List || len(v.list) == 0 { return false }
	head := v.list[0]
	if head.kind != .Sym { return false }
	bound_ev, bound := init_env_get(st, head.text)
	if bound { ival_destroy(&bound_ev) }
	if bound { return false }
	return head.text == "quote"
}

cm_choose_from_weighted_list :: proc(st: ^Init_State, lis: I_Val, totalweightp: ^i32, flat: bool) -> I_Val {
	if lis.kind != .List || len(lis.list) == 0 { return ival_nil() }
	if totalweightp^ <= 0 {
		i := 0
		for i < len(lis.list) {
			if flat {
				head := lis.list[i]
				weight: i32 = 1
				if n, ok := cm_is_number_val(head); ok {
					weight = n
					i += 1
				}
				totalweightp^ += weight
			} else {
				head := lis.list[i]
				weight: i32 = 1
				if head.kind == .List && len(head.list) > 0 {
					if n, ok := cm_is_number_val(head.list[0]); ok { weight = n }
				}
				totalweightp^ += weight
			}
			i += 1
		}
	}
	n := init_rng_xrandom(st, totalweightp^)
	sofar: i32 = 0
	if flat {
		i := 0
		for i < len(lis.list) {
			weight: i32 = 1
			if nv, ok := cm_is_number_val(lis.list[i]); ok {
				weight = nv
				i += 1
			}
			sofar += weight
			if i >= len(lis.list) { break }
			tail := lis.list[i]
			if sofar > n {
				return ival_clone(tail)
			}
			i += 1
		}
		return ival_nil()
	}
	for el in lis.list {
		weight: i32 = 1
		tail: I_Val
		weighted := false
		if el.kind == .List && len(el.list) > 0 {
			if nv, ok := cm_is_number_val(el.list[0]); ok {
				weight = nv
				weighted = true
			}
		}
		if weighted {
			if len(el.list) <= 1 {
				tail = ival_nil()
			} else {
				tail = ival_list()
				for j := 1; j < len(el.list); j += 1 {
					append(&tail.list, ival_clone(el.list[j]))
				}
			}
		} else {
			tail = ival_clone(el)
		}
		sofar += weight
		if sofar > n {
			return tail
		}
		ival_destroy(&tail)
	}
	return ival_nil()
}

cm_utype_from_name :: proc(st: ^Init_State, name: string) -> int {
	nu := len(st.units_def.rows)
	for u := 0; u < nu; u += 1 {
		if st.units_def.rows[u].name == name { return u }
		disp := itypes_get_str(&st.units_def, i32(u), "name")
		if len(disp) > 0 && disp == name { return u }
	}
	return -1
}

cm_determine_destruction_result :: proc(st: ^Init_State, slot: int) -> i32 {
	u := &st.units[slot]
	if !i_hu_completed(st, slot) { return CM_DESTRUCT_VANISH }
	dres := i_u_prop_lisp(st, int(u.utype), "destruction-result")
	defer ival_destroy(&dres)
	if !cm_is_nil_val(dres) {
		total: i32 = 0
		choice := cm_choose_from_weighted_list(st, dres, &total, false)
		defer ival_destroy(&choice)
		chtype: I_Val
		owned_ch := false
		if choice.kind == .List && len(choice.list) > 0 {
			chtype = ival_clone(choice.list[0])
			owned_ch = true
		} else {
			chtype = ival_clone(choice)
			owned_ch = true
		}
		defer if owned_ch { ival_destroy(&chtype) }
		if cm_match_keyword_val(chtype, "vanish") { return CM_DESTRUCT_VANISH }
		if cm_is_nil_val(chtype) || cm_match_keyword_val(chtype, "table") {
			return CM_DESTRUCT_ORDINARY
		}
	}
	return CM_DESTRUCT_ORDINARY
}

cm_damage_unit :: proc(st: ^Init_State, slot: int, dmgreason: i32, agent_slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.used { return }
	ut := int(u.utype)
	agent_type: int = -1
	if agent_slot >= 0 && agent_slot < len(st.units) {
		agent_type = int(st.units[agent_slot].utype)
	}
	terr := int(i_terrain_at(st, u.x, u.y))
	starve_m: int = -1
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if u.supply[m] <= 0 && itable_get(st, "hp-per-starve", ut, m) > 0 {
			starve_m = m
			break
		}
	}
	// Process occupants first, following live occupant links as in C.
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		cm_damage_unit(st, occ, dmgreason, agent_slot)
		occ = next
	}
	u = &st.units[slot]
	if !u.used { return }
	if u.hp2 == u.hp {
		u.was_detonated = false
		return
	}
	if u.hp2 <= 0 {
		drslt := cm_determine_destruction_result(st, slot)
		fkillunit := false
		switch drslt {
		case CM_DESTRUCT_VANISH:
			fkillunit = true
		case CM_DESTRUCT_ORDINARY:
			fkillunit = i_u_prop_int(st, int(u.utype), "wrecked-type") < 0
			if dmgreason == PH_DMG_STARVATION && starve_m >= 0 {
				fkillunit = fkillunit &&
					itable_get(st, "wrecked-type-if-starved", int(u.utype), starve_m) < 0
			} else if dmgreason == PH_DMG_COMBAT && agent_type >= 0 {
				fkillunit = fkillunit &&
					itable_get(st, "wrecked-type-if-killed", int(u.utype), agent_type) < 0
			} else if dmgreason == PH_DMG_ATTRITION {
				fkillunit = fkillunit &&
					itable_get(st, "wrecked-type-if-attrited", int(u.utype), terr) < 0
			}
		case:
			fkillunit = true
		}
		if fkillunit {
			cm_rescue_occupants(st, slot)
			hevttype: i32 = 0
			switch dmgreason {
			case PH_DMG_COMBAT: hevttype = CM_H_UNIT_KILLED
			case PH_DMG_ACCIDENT: hevttype = CM_H_UNIT_DIED_IN_ACCIDENT
			case PH_DMG_ATTRITION: hevttype = CM_H_UNIT_DIED_FROM_ATTRITION
			case PH_DMG_STARVATION: hevttype = CM_H_UNIT_STARVED
			}
			ph_kill_unit(st, slot, hevttype)
		} else {
			switch dmgreason {
			case PH_DMG_COMBAT:
				ph_wreck_unit(st, slot, CM_H_UNIT_WRECKED, CM_WRECK_KILLED, agent_type, agent_slot)
			case PH_DMG_ACCIDENT:
				ph_wreck_unit(st, slot, CM_H_UNIT_WRECKED_IN_ACCIDENT, CM_WRECK_UNSPECIFIED, -1, -1)
			case PH_DMG_ATTRITION:
				ph_wreck_unit(st, slot, CM_H_UNIT_WRECKED_FROM_ATTRITION, CM_WRECK_ATTRITED, terr, -1)
			case PH_DMG_STARVATION:
				ph_wreck_unit(st, slot, CM_H_UNIT_STARVED, CM_WRECK_STARVED, starve_m, -1)
			case:
				ph_wreck_unit(st, slot, 0, CM_WRECK_UNSPECIFIED, -1, -1)
			}
		}
	} else {
		obs := cm_side_mask_of_slot(st, int(st.units[slot].side))
		ph_record_event_n(st, CM_H_UNIT_DAMAGED, obs, []i32{
			st.units[slot].id, st.units[slot].hp, st.units[slot].hp2,
		})
		u = &st.units[slot]
		u.hp = u.hp2
		eff := i_u_prop_lisp(st, int(u.utype), "acp-damage-effect")
		defer ival_destroy(&eff)
		if u.act_present && u.acp > 0 && !cm_is_nil_val(eff) {
			newacp := i_damaged_acp(st, slot, eff)
			if u.acp > newacp { u.acp = newacp }
		}
	}
	u = &st.units[slot]
	if u.hp > 0 {
		u.was_detonated = false
	}
}

// ---- Rescue and retreat ----

cm_retreating := false
cm_retreating_from := i32(-1)

cm_check_move_action :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> i32 {
	return mv_check_move(st, actor_slot, mover_slot, x, y, z)
}

cm_check_enter_action :: proc(st: ^Init_State, actor_slot, mover_slot, dest_slot: int) -> i32 {
	return mv_check_enter(st, actor_slot, mover_slot, dest_slot)
}

cm_do_move_action :: proc(st: ^Init_State, actor_slot, mover_slot: int, x, y, z: i32) -> i32 {
	return mv_do_move(st, actor_slot, mover_slot, x, y, z)
}

cm_do_enter_action :: proc(st: ^Init_State, actor_slot, mover_slot, dest_slot: int) -> i32 {
	return mv_do_enter(st, actor_slot, mover_slot, dest_slot)
}

cm_retreat_in_dir :: proc(st: ^Init_State, slot: int, dir: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	unit := &st.units[slot]
	nx, ny, ok := i_interior_point_in_dir(st, unit.x, unit.y, dir)
	if !ok { return false }
	cm_retreating = true
	rslt := cm_check_move_action(st, slot, slot, nx, ny, unit.z)
	if action_check_valid(rslt) {
		ut := int(st.units[slot].utype)
		st.units[slot].acp += cm_acp_retreat(st, ut, int(cm_retreating_from))
		_ = cm_do_move_action(st, slot, slot, nx, ny, st.units[slot].z)
		cm_retreating = false
		cm_retreating_from = -1
		return true
	}
	// Try friendly/stack units in the destination cell.
	other := i_stack_at(st, nx, ny)
	for other >= 0 {
		next := int(st.units[other].nexthere)
		rslt2 := cm_check_enter_action(st, slot, slot, other)
		if action_check_valid(rslt2) {
			ut := int(st.units[slot].utype)
			st.units[slot].acp += cm_acp_retreat(st, ut, int(cm_retreating_from))
			_ = cm_do_enter_action(st, slot, slot, other)
			cm_retreating = false
			cm_retreating_from = -1
			return true
		}
		other = next
	}
	return false
}

cm_retreat_unit :: proc(st: ^Init_State, slot: int, atker_slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) || atker_slot < 0 || atker_slot >= len(st.units) {
		return false
	}
	unit := &st.units[slot]
	if !unit.act_present || i_u_prop_int(st, int(unit.utype), "speed") <= 0 { return false }
	cm_retreating_from = st.units[atker_slot].utype
	dir: i32 = -1
	if unit.x == st.units[atker_slot].x && unit.y == st.units[atker_slot].y {
		dir = init_rng_random_dir(st)
	} else {
		dx := unit.x - st.units[atker_slot].x
		dy := unit.y - st.units[atker_slot].y
		dir = i_vec_approx_dir(dx, dy)
	}
	if dir >= 0 {
		if cm_retreat_in_dir(st, slot, dir) { return true }
	}
	if init_rng_flip_coin(st) {
		if dir >= 0 && cm_retreat_in_dir(st, slot, i_dleft(dir)) { return true }
		if dir >= 0 && cm_retreat_in_dir(st, slot, i_dright(dir)) { return true }
	} else {
		if dir >= 0 && cm_retreat_in_dir(st, slot, i_dright(dir)) { return true }
		if dir >= 0 && cm_retreat_in_dir(st, slot, i_dleft(dir)) { return true }
	}
	cm_retreating_from = -1
	return false
}

cm_rescue_one_occupant :: proc(st: ^Init_State, occ_slot: int) {
	if occ_slot < 0 || occ_slot >= len(st.units) { return }
	occ := &st.units[occ_slot]
	// Try another unit in this cell.
	cur := i_stack_at(st, occ.x, occ.y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if cur != int(occ.transport_id) {
			rslt := cm_check_enter_action(st, occ_slot, occ_slot, cur)
			if action_check_valid(rslt) {
				_ = cm_do_enter_action(st, occ_slot, occ_slot, cur)
				return
			}
		}
		cur = next
	}
	// Try adjacent cells in random rotational order.
	start := init_rng_random_dir(st)
	for step := i32(0); step < NUMDIRS; step += 1 {
		dir := (start + step) % NUMDIRS
		nx, ny, ok := i_interior_point_in_dir(st, st.units[occ_slot].x, st.units[occ_slot].y, dir)
		_ = nx
		_ = ny
		if !ok { continue }
		if cm_retreat_in_dir(st, occ_slot, dir) { return }
	}
}

cm_rescue_occupants :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	ut := int(st.units[slot].utype)
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		chance := itable_get(st, "occupant-escape-chance", ut, int(st.units[occ].utype))
		if init_rng_probability(st, chance) {
			cm_rescue_one_occupant(st, occ)
		}
		occ = next
	}
}

// ---- Terrain damage ----

cm_damaged_terrain_type :: proc(st: ^Init_State, t, u: int) -> int {
	nt := len(st.terrain.rows)
	tot: i32 = 0
	othertot: i32 = 0
	tsub := i32(i_t_prop_int(st, t, "subtype"))
	for t2 := 0; t2 < nt; t2 += 1 {
		if itable_get(st, "blasts-into-ttype", u, t2) == 0 { continue }
		t2sub := i32(i_t_prop_int(st, t2, "subtype"))
		if t2sub == tsub {
			tot += itable_get(st, "terrain-damaged-type", t, t2)
		} else if tsub != 0 {
			othertot += itable_get(st, "terrain-damaged-type", t, t2)
		}
	}
	rslt := -1
	if tot + othertot > 0 {
		test := init_rng_xrandom(st, tot + othertot)
		sum: i32 = 0
		for t2 := 0; t2 < nt; t2 += 1 {
			if itable_get(st, "blasts-into-ttype", u, t2) == 0 { continue }
			t2sub := i32(i_t_prop_int(st, t2, "subtype"))
			if t2sub == tsub {
				sum += itable_get(st, "terrain-damaged-type", t, t2)
				if test < sum {
					rslt = t2
					break
				}
			}
		}
	}
	return rslt
}

cm_change_terrain_type :: proc(st: ^Init_State, x, y: i32, t2: i32) {
	t := i_terrain_at(st, x, y)
	i_set_terrain_at(st, x, y, t2)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		initv := itable_get(st, "terrain-initial-supply", int(t), m)
		if initv > 0 {
			_ = i_material_cell_defined(st, m) // allocation is lazy via setter
			i_set_material_at(st, x, y, m,
				i64(min(itable_get(st, "terrain-storage-x", int(t), m), initv)))
		} else {
			if i_material_cell_defined(st, m) {
				i_set_material_at(st, x, y, m, 0)
			}
		}
	}
	// View updates for sides that can see the cell.
	for si := 0; si < len(st.sides); si += 1 {
		if init_globals_get_int(st, "see-all") != 0 {
			// see_all side: display update only
		} else if st.view_sim.active && i_sim_cover_at(&st.view_sim, st, si, x, y) > 0 {
			newview := t2 + 1
			i_set_tview_val(st, &st.view_sim, si, x, y, newview)
			if init_globals_get_int(st, "see-terrain-always") == 0 {
				i_set_tview_date(st, si, x, y, i_view_turn(st))
			}
		}
	}
	// Catastrophic consequences for units in this cell.
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		u2 := int(st.units[cur].utype)
		if i_ut_vanishes_on(st, u2, int(t2)) != 0 && !i_type_survives_in_cell(st, u2, st.units[cur].x, st.units[cur].y) {
			ph_kill_unit(st, cur, CM_H_UNIT_VANISHED)
		} else if i_ut_wrecks_on(st, u2, int(t2)) != 0 && !i_type_survives_in_cell(st, u2, st.units[cur].x, st.units[cur].y) {
			if i_u_prop_int(st, u2, "wrecked-type") < 0 {
				ph_kill_unit(st, cur, CM_H_UNIT_WRECKED)
			} else {
				ph_wreck_unit(st, cur, CM_H_UNIT_WRECKED, CM_WRECK_TERRAIN, int(t2), -1)
				if i_ut_vanishes_on(st, int(st.units[cur].utype), int(t2)) != 0 {
					ph_kill_unit(st, cur, CM_H_UNIT_VANISHED)
				}
			}
		}
		cur = int(st.units[cur].nexthere)
	}
}

cm_damage_terrain :: proc(st: ^Init_State, u: int, x, y: i32) {
	t := int(i_terrain_at(st, x, y))
	if init_rng_probability(st, itable_get(st, "detonation-terrain-damage-chance", u, t)) {
		t2 := cm_damaged_terrain_type(st, t, u)
		if t2 == -1 {
			return
		} else if t2 != t {
			cm_change_terrain_type(st, x, y, i32(t2))
		}
	}
	nt := len(st.terrain.rows)
	for t2 := 0; t2 < nt; t2 += 1 {
		sub := i32(i_t_prop_int(st, t2, "subtype"))
		switch sub {
		case 0:
			// already did cell terrain
		case 1:
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				if i_border_at(st, x, y, dir, t2) &&
					init_rng_probability(st, itable_get(st, "detonation-terrain-damage-chance", u, t2)) {
					nt2 := cm_damaged_terrain_type(st, t2, u)
					if nt2 == -1 {
						i_set_border_at(st, x, y, dir, t2, false)
					} else if nt2 != t2 {
						i_set_border_at(st, x, y, dir, t2, false)
						i_set_border_at(st, x, y, dir, nt2, true)
					}
				}
			}
		case 2:
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				if i_connection_at(st, x, y, dir, t2) &&
					init_rng_probability(st, itable_get(st, "detonation-terrain-damage-chance", u, t2)) {
					nt2 := cm_damaged_terrain_type(st, t2, u)
					if nt2 == -1 {
						i_set_connection_at(st, x, y, dir, t2, false)
					} else if nt2 != t2 {
						i_set_connection_at(st, x, y, dir, t2, false)
						i_set_connection_at(st, x, y, dir, nt2, true)
					}
				}
			}
		case 3:
			// coatings not damaged
		}
	}
}

// ---- Hit and damage resolution ----

cm_change_morale :: proc(st: ^Init_State, slot: int, sign, morchange: i32) {
	ph_change_morale(st, slot, sign, morchange)
}

cm_record_ui_blast :: proc(st: ^Init_State, x, y: i32, kind: UI_Blast_Kind, hit: i32, ttl: i32 = 26) {
	if len(st.ui_blasts) >= 64 { ordered_remove(&st.ui_blasts, 0) }
	st.ui_blast_seq += 1
	append(&st.ui_blasts, UI_Blast{
		x = x, y = y, kind = kind, ttl = ttl, max_ttl = ttl, hit = hit,
		serial = st.ui_blast_seq,
	})
}

cm_record_ui_hit_outcome :: proc(st: ^Init_State, unit_slot: int, hit: i32) {
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	u := &st.units[unit_slot]
	x := u.x
	y := u.y
	hp := u.hp
	if hp <= 0 { hp = u.hp2 }
	if hp <= 0 { hp = 1 }
	kind := UI_Blast_Kind.Miss
	ttl := i32(14)
	if hit > 0 {
		if hit >= hp {
			kind = .Kill
			ttl = 28
		} else {
			kind = .Hit
			ttl = 26
		}
	}
	cm_record_ui_blast(st, x, y, kind, hit, ttl)
}

cm_hit_unit :: proc(st: ^Init_State, unit_slot: int, hit_in: i32, atker_slot: int) {
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	unit := &st.units[unit_slot]
	u := int(unit.utype)
	hit := hit_in
	// Automatic detonation upon being hit (probability is drawn before the
	// was_detonated guard, matching the kernel).
	if hit > 0 && atker_slot >= 0 && atker_slot < len(st.units) {
		atker_type := int(st.units[atker_slot].utype)
		if init_rng_probability(st, itable_get(st, "detonate-on-hit", u, atker_type)) &&
			!st.units[unit_slot].was_detonated {
			cm_detonate_unit(st, unit_slot, st.units[unit_slot].x, st.units[unit_slot].y, st.units[unit_slot].z)
		}
	}
	unit = &st.units[unit_slot]
	if hit > 0 {
		unit.hp2 -= hit
		if atker_slot >= 0 && atker_slot < len(st.units) {
			atker_type := int(st.units[atker_slot].utype)
			hpmin := itable_get(st, "hp-min", atker_type, u)
			if hpmin > 0 && hpmin > unit.hp2 { unit.hp2 = hpmin }
			cm_change_morale(st, unit_slot, -1, itable_get(st, "morale-hit-by", atker_type, u))
		}
		unit = &st.units[unit_slot]
		if len(unit.tooling) > 0 {
			nu := len(st.units_def.rows)
			for u2 := 0; u2 < nu; u2 += 1 {
				dmgspec := itable_get(st, "tp-damage", u, u2)
				tpdmg := max(0, cm_roll_dice1(st, dmgspec))
				if tpdmg != 0 {
					tp := i32(0)
					if u2 < len(st.units[unit_slot].tooling) { tp = st.units[unit_slot].tooling[u2] }
					tp = tp - tpdmg
					tp = max(0, min(tp, itable_get(st, "tp-max", u, u2)))
					if u2 < len(st.units[unit_slot].tooling) { st.units[unit_slot].tooling[u2] = tp }
				}
			}
		}
	}
	unit = &st.units[unit_slot]
	atker_type_cache := -1
	if atker_slot >= 0 && atker_slot < len(st.units) {
		atker := &st.units[atker_slot]
		atker_type_cache = int(atker.utype)
		si := int(atker.side)
		if si >= 0 && si < len(st.sides) {
			nu := len(st.units_def.rows)
			for len(st.sides[si].atkstats) < nu { append(&st.sides[si].atkstats, make([dynamic]i32)) }
			for len(st.sides[si].hitstats) < nu { append(&st.sides[si].hitstats, make([dynamic]i32)) }
			at := atker_type_cache
			if at >= 0 && at < nu {
				if len(st.sides[si].atkstats[at]) < nu { resize(&st.sides[si].atkstats[at], nu) }
				if len(st.sides[si].hitstats[at]) < nu { resize(&st.sides[si].hitstats[at], nu) }
				st.sides[si].atkstats[at][u] += 1
				st.sides[si].hitstats[at][u] += hit
			}
		}
	}
	// Detonate automatically just before dying.
	if hit > 0 && st.units[unit_slot].hp2 <= 0 {
		if init_rng_probability(st, i32(i_u_prop_int(st, u, "detonate-on-death"))) &&
			!st.units[unit_slot].was_detonated {
			cm_detonate_unit(st, unit_slot, st.units[unit_slot].x, st.units[unit_slot].y, st.units[unit_slot].z)
		}
	}
	// Treasury bonus and penalty due to unit destruction.
	if hit > 0 && st.units[unit_slot].hp2 <= 0 {
		nm := len(st.materials.rows)
		uslot := int(st.units[unit_slot].side)
		for m := 0; m < nm; m += 1 {
			if atker_slot >= 0 && atker_slot < len(st.units) {
				aslot := int(st.units[atker_slot].side)
				if i_side_has_treasury(st, aslot, m) {
					gain := i64(itable_get(st, "treasury-gain-per-destroy",
						int(st.units[atker_slot].utype), m))
					st.sides[aslot].treasury[m] += gain
					tsize := init_globals_get_int(st, "treasury-size")
					if st.sides[aslot].treasury[m] > tsize { st.sides[aslot].treasury[m] = tsize }
					if st.sides[aslot].treasury[m] < 0 { st.sides[aslot].treasury[m] = 0 }
				}
			}
			if i_side_has_treasury(st, uslot, m) {
				loss := i64(itable_get(st, "treasury-loss-per-destroyed", u, m))
				st.sides[uslot].treasury[m] -= loss
				tsize := init_globals_get_int(st, "treasury-size")
				if st.sides[uslot].treasury[m] > tsize { st.sides[uslot].treasury[m] = tsize }
				if st.sides[uslot].treasury[m] < 0 { st.sides[uslot].treasury[m] = 0 }
			}
		}
	}
	// CxP reward based on unit destruction.
	if atker_slot >= 0 && atker_slot < len(st.units) && hit > 0 &&
		st.units[unit_slot].hp2 <= 0 &&
		st.units[atker_slot].cxp < i32(i_u_prop_int(st, u, "cxp-max")) {
		st.units[atker_slot].cxp += itable_get(st, "cxp-per-destroy", u, atker_type_cache)
	}
	// Wake active units receiving a hit.
	if hit > 0 && cm_active(st, unit_slot) {
		ph_wake_unit(st, unit_slot, false)
	}
}

cm_hit_unit_with_detonation :: proc(st: ^Init_State, unit_slot: int, hit: i32, atker_slot: int) {
	cm_record_ui_hit_outcome(st, unit_slot, hit)
	cm_hit_unit(st, unit_slot, hit, atker_slot)
}

CM_Det_Cell_Ctx :: struct {
	tmpunit: int,
	tmpdetx: i32,
	tmpdety: i32,
}

cm_detonate_on_cell_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^CM_Det_Cell_Ctx)(data)
	dist := i_distance(st, ctx.tmpdetx, ctx.tmpdety, x, y)
	urmax := cm_detonate_urange_max(st)
	if dist > 1 && dist <= urmax {
		units := make([dynamic]int)
		defer delete(units)
		cm_collect_stack_with_occs(st, x, y, &units)
		ut := int(st.units[ctx.tmpunit].utype)
		for uslot in units {
			if uslot < 0 || uslot >= len(st.units) { continue }
			u2 := &st.units[uslot]
			if !u2.used { continue }
			if dist <= itable_get(st, "detonation-unit-range", ut, int(u2.utype)) {
				dmg := max(0, cm_roll_dice1(st, itable_get(st, "detonation-damage-adjacent", ut, int(u2.utype))))
				sdmg := cm_trunc(dmg * 100, dist * dist)
				dmg = i_prob_fraction(st, sdmg)
				cm_hit_unit_with_detonation(st, uslot, dmg, ctx.tmpunit)
			}
		}
	}
	ut := int(st.units[ctx.tmpunit].utype)
	if dist > 1 && dist <= itable_get(st, "detonation-terrain-range", ut, int(i_terrain_at(st, x, y))) {
		cm_damage_terrain(st, ut, x, y)
	}
}

cm_detonate_unit :: proc(st: ^Init_State, slot: int, x, y, z: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := int(st.units[slot].utype)
	if st.cm_max_t_detonate_effect_range < 0 {
		nu := len(st.units_def.rows)
		nt := len(st.terrain.rows)
		best: i32 = -1
		for u2 := 0; u2 < nu; u2 += 1 {
			for t := 0; t < nt; t += 1 {
				r := itable_get(st, "detonation-terrain-range", u2, t)
				if r > best { best = r }
			}
		}
		st.cm_max_t_detonate_effect_range = best
	}
	cm_report_combat(st, slot, -1, "detonate")
	cm_record_ui_blast(st, x, y, .Nuke, 0, 50)
	st.units[slot].was_detonated = true
	// Hit the detonating unit first.
	cm_hit_unit_with_detonation(st, slot, i32(i_u_prop_int(st, u, "hp-per-detonation")), -1)
	// Hit units at ground zero.
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		if cur != slot {
			dmg := max(0, cm_roll_dice1(st, itable_get(st, "detonation-damage-at", u, int(st.units[cur].utype))))
			cm_hit_unit_with_detonation(st, cur, dmg, slot)
		}
		cur = int(st.units[cur].nexthere)
	}
	cm_damage_terrain(st, u, x, y)
	// Adjacent units.
	if cm_detonate_urange_max(st) >= 1 {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
			if !ok { continue }
			o := i_stack_at(st, x1, y1)
			for o >= 0 {
				if itable_get(st, "detonation-unit-range", u, int(st.units[o].utype)) > 0 {
					dmg := max(0, cm_roll_dice1(st,
						itable_get(st, "detonation-damage-adjacent", u, int(st.units[o].utype))))
					cm_hit_unit_with_detonation(st, o, dmg, slot)
				}
				o = int(st.units[o].nexthere)
			}
		}
	}
	// Adjacent terrain.
	if st.cm_max_t_detonate_effect_range >= 1 {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_point_in_dir(st, x, y, dir)
			if !ok { continue }
			if itable_get(st, "detonation-terrain-range", u, int(i_terrain_at(st, x1, y1))) <= 0 { continue }
			cm_damage_terrain(st, u, x1, y1)
		}
	}
	// Far units and terrain.
	maxrange := max(cm_detonate_urange_max(st), st.cm_max_t_detonate_effect_range)
	if maxrange >= 2 {
		ctx := CM_Det_Cell_Ctx{tmpunit = slot, tmpdetx = x, tmpdety = y}
		cm_apply_to_area(st, x, y, maxrange, cm_detonate_on_cell_cb, &ctx)
	}
	_ = z
}

CM_Reckon_Ctx :: struct {
	detonator: int,
}

cm_reckon_damage_here_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^CM_Reckon_Ctx)(data)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		cm_damage_unit(st, cur, PH_DMG_COMBAT, ctx.detonator)
		cur = next
	}
}

cm_reckon_damage_around :: proc(st: ^Init_State, x, y, r: i32, detonator_slot: int) {
	ctx := CM_Reckon_Ctx{detonator = detonator_slot}
	if r > 0 {
		cm_apply_to_area(st, x, y, r, cm_reckon_damage_here_cb, &ctx)
	} else {
		cm_reckon_damage_here_cb(st, x, y, &ctx)
	}
}

cm_reckon_damage_here :: proc(st: ^Init_State, x, y: i32) {
	ctx := CM_Reckon_Ctx{detonator = -1}
	cm_reckon_damage_here_cb(st, x, y, &ctx)
}

cm_reckon_damage :: proc(st: ^Init_State, amain_slot, omain_slot: int, fire: bool) {
	am := &st.units[amain_slot]
	om := &st.units[omain_slot]
	if !(om.hp2 <= 0 && am.hp2 > 0) {
		cm_report_damage(st, omain_slot, amain_slot, omain_slot, fire)
		if !fire && cm_will_report_damage(st, amain_slot) {
			cm_report_damage(st, amain_slot, omain_slot, amain_slot, fire)
		}
	} else {
		if !fire {
			cm_report_damage(st, amain_slot, omain_slot, amain_slot, fire)
		}
		cm_report_damage(st, omain_slot, amain_slot, omain_slot, fire)
	}
	a := int(st.units[amain_slot].utype)
	o := int(st.units[omain_slot].utype)
	ax := st.units[amain_slot].x
	ay := st.units[amain_slot].y
	ox := st.units[omain_slot].x
	oy := st.units[omain_slot].y
	cm_damage_unit(st, omain_slot, PH_DMG_COMBAT, amain_slot)
	cm_damage_unit(st, amain_slot, PH_DMG_COMBAT, omain_slot)
	range: i32 = -1
	r2 := cm_detonate_urange_max(st)
	if r2 > range { range = r2 }
	if st.cm_max_t_detonate_effect_range > range { range = st.cm_max_t_detonate_effect_range }
	if range > -1 {
		if i_u_prop_int(st, int(st.units[amain_slot].utype), "detonate-with-attack") != 0 {
			cm_reckon_damage_around(st, ax, ay, range, amain_slot)
		}
	}
	if range > -1 {
		if (itable_get(st, "detonate-on-capture", o, a) != 0 ||
			itable_get(st, "detonate-on-hit", o, a) != 0 ||
			i_u_prop_int(st, o, "detonate-on-death") != 0) {
			cm_reckon_damage_around(st, ox, oy, range, omain_slot)
		}
	}
}

cm_maybe_hit_unit :: proc(st: ^Init_State, atker_slot, other_slot: int, fire, fallsoff: bool) {
	if atker_slot < 0 || atker_slot >= len(st.units) { return }
	if other_slot < 0 || other_slot >= len(st.units) { return }
	atker := &st.units[atker_slot]
	other := &st.units[other_slot]
	a := int(atker.utype)
	o := int(other.utype)
	chance: i32 = 0
	if fire {
		chance = cm_fire_hit_chance(st, a, o)
	} else {
		chance = itable_get(st, "hit-chance", a, o)
	}
	cxpmax := i32(i_u_prop_int(st, a, "cxp-max"))
	if cxpmax > 0 && atker.cxp > 0 {
		cxpeffect := itable_get(st, "hit-cxp-effect", a, o)
		if cxpeffect != 100 {
			effect := 100 + cm_trunc(atker.cxp * (cxpeffect - 100), cxpmax)
			chance = cm_trunc(chance * effect, 100)
		}
	}
	t := int(i_terrain_at(st, atker.x, atker.y))
	teffect: i32 = 0
	if fire {
		fe := itable_get(st, "fire-attack-terrain-effect", a, t)
		if fe != -1 { teffect = fe } else { teffect = itable_get(st, "attack-terrain-effect", a, t) }
	} else {
		teffect = itable_get(st, "attack-terrain-effect", a, t)
	}
	chance = cm_trunc(chance * teffect, 100)
	t = int(i_terrain_at(st, other.x, other.y))
	if fire {
		fe := itable_get(st, "fire-defend-terrain-effect", o, t)
		if fe != -1 { teffect = fe } else { teffect = itable_get(st, "defend-terrain-effect", o, t) }
	} else {
		teffect = itable_get(st, "defend-terrain-effect", o, t)
	}
	chance = cm_trunc(chance * teffect, 100)
	// Auxiliary terrain effects.
	nt := len(st.terrain.rows)
	for ta := 0; ta < nt; ta += 1 {
		if !cm_aux_defined(st, ta) { continue }
		if i_aux_at(st, atker.x, atker.y, ta) != 0 {
			if fire {
				fe := itable_get(st, "fire-attack-terrain-effect", a, ta)
				if fe != -1 { teffect = fe } else { teffect = itable_get(st, "attack-terrain-effect", a, ta) }
			} else {
				teffect = itable_get(st, "attack-terrain-effect", a, ta)
			}
			chance = cm_trunc(chance * teffect, 100)
		}
		if i_aux_at(st, other.x, other.y, ta) != 0 {
			if fire {
				fe := itable_get(st, "fire-defend-terrain-effect", o, ta)
				if fe != -1 { teffect = fe } else { teffect = itable_get(st, "defend-terrain-effect", o, ta) }
			} else {
				teffect = itable_get(st, "defend-terrain-effect", o, ta)
			}
			chance = cm_trunc(chance * teffect, 100)
		}
	}
	// Occupant protection.
	occ := int(st.units[other_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if cm_in_play(st, occ) && cm_completed(st, occ) {
			prot := itable_get(st, "protection", int(st.units[occ].utype), o)
			if prot != 100 { chance = cm_trunc(chance * prot, 100) }
		}
		occ = next
	}
	// Neighbour protection (same-side stack members).
	other_slot_u := other_slot
	cur := i_stack_at(st, st.units[other_slot].x, st.units[other_slot].y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if cur != other_slot_u && cm_in_play(st, cur) && cm_completed(st, cur) &&
			int(st.units[cur].side) == int(st.units[other_slot_u].side) {
			prot := itable_get(st, "stack-protection", int(st.units[cur].utype), o)
			if prot != 100 { chance = cm_trunc(chance * prot, 100) }
		}
		cur = next
	}
	// Cell-wide protection (including occupants).
	units := make([dynamic]int)
	defer delete(units)
	cm_collect_stack_with_occs(st, st.units[other_slot].x, st.units[other_slot].y, &units)
	for uslot in units {
		if !cm_active(st, uslot) { continue }
		if !cm_trusted_side(st, int(st.units[uslot].side), int(st.units[other_slot].side)) { continue }
		prot := itable_get(st, "cellwide-protection-against", int(st.units[uslot].utype), a)
		if prot != 100 { chance = cm_trunc(chance * prot, 100) }
		prot = itable_get(st, "cellwide-protection-for", int(st.units[uslot].utype), o)
		if prot != 100 { chance = cm_trunc(chance * prot, 100) }
	}
	if fire && fallsoff {
		dist := i_distance(st, st.units[atker_slot].x, st.units[atker_slot].y,
			st.units[other_slot].x, st.units[other_slot].y)
		rangefoff := i32(i_u_prop_int(st, a, "hit-falloff-range"))
		distdiff := dist - rangefoff
		if distdiff > 0 {
			rangemax := i32(i_u_prop_int(st, a, "range"))
			hitrfoff := cm_fire_hit_chance(st, a, o)
			hitrmax := cm_trunc(itable_get(st, "hit-at-max-range-effect", a, o) * hitrfoff, 100)
			hitrdist := hitrfoff + cm_trunc(distdiff * (hitrmax - hitrfoff), rangemax - rangefoff)
			chance = cm_trunc(chance * hitrdist, 100)
		}
	}
	hit: i32 = 0
	if init_rng_probability(st, chance) {
		dmgspec: i32 = 0
		if fire {
			dmgspec = cm_fire_damage(st, a, o)
		} else {
			dmgspec = itable_get(st, "damage", a, o)
		}
		if cxpmax > 0 && st.units[atker_slot].cxp > 0 {
			cxpeffect := itable_get(st, "damage-cxp-effect", a, o)
			if cxpeffect != 100 {
				effect := 100 + cm_trunc(st.units[atker_slot].cxp * (cxpeffect - 100), cxpmax)
				dmgspec = cm_multiply_dice1(dmgspec, effect)
			}
		}
		hit = max(0, cm_roll_dice1(st, dmgspec))
	}
	if hit > 0 {
		cm_change_morale(st, atker_slot, 1, itable_get(st, "morale-hit", a, o))
	}
	if hit > 0 {
		retrchance := itable_get(st, "retreat-chance", a, o)
		omax := i32(i_u_prop_int(st, o, "morale-max"))
		if omax > 0 && retrchance < 100 {
			retrchance = 100 - cm_trunc((100 - retrchance) * st.units[other_slot].morale, omax)
		}
		if init_rng_probability(st, retrchance) {
			if cm_retreat_unit(st, other_slot, atker_slot) {
				if !cm_alive(st, other_slot) { return }
				cm_report_combat(st, atker_slot, other_slot, "retreat")
				hit = 0
			}
		}
	}
	cm_record_ui_hit_outcome(st, other_slot, hit)
	cm_hit_unit(st, other_slot, hit, atker_slot)
	// Recurse into occupants.
	occ = int(st.units[other_slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if cm_active(st, other_slot) {
			if init_rng_probability(st, itable_get(st, "protection", o, int(st.units[occ].utype))) {
				cm_maybe_hit_unit(st, atker_slot, occ, fire, fallsoff)
			}
		} else {
			cm_maybe_hit_unit(st, atker_slot, occ, fire, fallsoff)
		}
		occ = next
	}
	if !fire && hit > 0 && cm_in_play(st, atker_slot) &&
		init_rng_probability(st, i32(i_u_prop_int(st, int(st.units[atker_slot].utype), "detonate-with-attack"))) &&
		!st.units[atker_slot].was_detonated {
		cm_detonate_unit(st, atker_slot, st.units[atker_slot].x, st.units[atker_slot].y, st.units[atker_slot].z)
	}
	if chance > 0 {
		if cm_in_play(st, atker_slot) && st.units[atker_slot].cxp < i32(i_u_prop_int(st, a, "cxp-max")) {
			st.units[atker_slot].cxp += itable_get(st, "cxp-per-combat", a, o)
		}
		if cm_in_play(st, other_slot) && st.units[other_slot].cxp < i32(i_u_prop_int(st, o, "cxp-max")) {
			st.units[other_slot].cxp += itable_get(st, "cxp-per-combat", o, a)
		}
	}
}

cm_attack_unit :: proc(st: ^Init_State, atker_slot, other_slot: int) {
	if cm_alive(st, atker_slot) && cm_alive(st, other_slot) {
		atker := &st.units[atker_slot]
		other := &st.units[other_slot]
		a := int(atker.utype)
		o := int(other.utype)
		if cm_enough_ammo_to_attack_unit(st, atker_slot, other_slot) {
			cm_maybe_hit_unit(st, atker_slot, other_slot, false, false)
			if cm_alive(st, atker_slot) {
				atker = &st.units[atker_slot]
				nm := len(st.materials.rows)
				for m := 0; m < nm; m += 1 {
					hitby := itable_get(st, "hit-by", o, m)
					if hitby > 0 {
						atker.supply[m] -= i64(itable_get(st, "consumption-per-attack", a, m)) * i64(hitby)
					}
				}
			}
		}
	}
}

cm_fire_on_unit :: proc(st: ^Init_State, atker_slot, other_slot: int) {
	if cm_alive(st, atker_slot) && cm_alive(st, other_slot) {
		atker := &st.units[atker_slot]
		other := &st.units[other_slot]
		a := int(atker.utype)
		o := int(other.utype)
		dist := i_distance(st, atker.x, atker.y, other.x, other.y)
		if cm_enough_ammo_to_fire_at_unit(st, atker_slot, other_slot) {
			fallsoff := dist > i32(i_u_prop_int(st, a, "hit-falloff-range"))
			cm_maybe_hit_unit(st, atker_slot, other_slot, true, fallsoff)
			if cm_alive(st, atker_slot) {
				atker = &st.units[atker_slot]
				nm := len(st.materials.rows)
				for m := 0; m < nm; m += 1 {
					consump := itable_get(st, "hit-by", o, m)
					if consump > 0 {
						consump *= itable_get(st, "consumption-per-fire", a, m)
						if consump < 0 {
							consump = itable_get(st, "hit-by", o, m) *
								itable_get(st, "consumption-per-attack", a, m)
						}
						atker.supply[m] -= i64(consump)
					}
				}
			}
			if cm_alive(st, other_slot) {
				action_use_up_acp(st, other_slot, itable_get(st, "acp-to-be-fired-on", o, a))
			}
		}
	}
}

cm_all_see_cell :: proc(st: ^Init_State, x, y: i32) {
	i_sim_all_see_cell(st, &st.view_sim, x, y)
}

cm_real_attack_value :: proc(st: ^Init_State, slot: int) -> i32 {
	unit := &st.units[slot]
	u := int(unit.utype)
	att := i32(i_u_prop_int(st, u, "attack"))
	if i_u_prop_int(st, u, "cxp-max") > 0 && unit.cxp > 0 {
		effect := i32(i_u_prop_int(st, u, "full-cxp-affects-attack"))
		if effect != 100 {
			att = cm_trunc(att * (100 + cm_trunc((effect - 100) * unit.cxp, i32(i_u_prop_int(st, u, "cxp-max")))), 100)
		}
	}
	t := int(i_terrain_at(st, unit.x, unit.y))
	effect := itable_get(st, "terrain-affects-attack", u, t)
	if effect != 100 { att = cm_trunc(att * effect, 100) }
	tr := int(unit.transport_id)
	if tr >= 0 && tr < len(st.units) && cm_active(st, tr) {
		effect = itable_get(st, "transport-affects-attack", int(st.units[tr].utype), u)
		if effect != 100 { att = cm_trunc(att * effect, 100) }
	}
	occs := make([dynamic]int)
	defer delete(occs)
	cm_direct_occupants(st, slot, &occs)
	for oi in occs {
		if cm_active(st, oi) {
			effect = itable_get(st, "occupant-affects-attack", int(st.units[oi].utype), u)
			if effect != 100 { att = cm_trunc(att * effect, 100) }
		}
	}
	units := make([dynamic]int)
	defer delete(units)
	cm_collect_stack_with_occs(st, unit.x, unit.y, &units)
	for uslot in units {
		if cm_active(st, uslot) &&
			cm_trusted_side(st, int(st.units[uslot].side), int(st.units[slot].side)) {
			effect = itable_get(st, "neighbour-affects-attack", int(st.units[uslot].utype), u)
			if effect != 100 { att = cm_trunc(att * effect, 100) }
		}
	}
	return att
}

cm_real_defense_value :: proc(st: ^Init_State, slot: int) -> i32 {
	unit := &st.units[slot]
	u := int(unit.utype)
	def := i32(i_u_prop_int(st, u, "defend"))
	if i_u_prop_int(st, u, "cxp-max") > 0 && unit.cxp > 0 {
		effect := i32(i_u_prop_int(st, u, "full-cxp-affects-defense"))
		if effect != 100 {
			def = cm_trunc(def * (100 + cm_trunc((effect - 100) * unit.cxp, i32(i_u_prop_int(st, u, "cxp-max")))), 100)
		}
	}
	t := int(i_terrain_at(st, unit.x, unit.y))
	effect := itable_get(st, "terrain-affects-defense", u, t)
	if effect != 100 { def = cm_trunc(def * effect, 100) }
	tr := int(unit.transport_id)
	if tr >= 0 && tr < len(st.units) && cm_active(st, tr) {
		effect = itable_get(st, "transport-affects-defense", int(st.units[tr].utype), u)
		if effect != 100 { def = cm_trunc(def * effect, 100) }
	}
	occs := make([dynamic]int)
	defer delete(occs)
	cm_direct_occupants(st, slot, &occs)
	for oi in occs {
		if cm_active(st, oi) {
			effect = itable_get(st, "occupant-affects-defense", int(st.units[oi].utype), u)
			if effect != 100 { def = cm_trunc(def * effect, 100) }
		}
	}
	units := make([dynamic]int)
	defer delete(units)
	cm_collect_stack_with_occs(st, unit.x, unit.y, &units)
	for uslot in units {
		if cm_active(st, uslot) &&
			cm_trusted_side(st, int(st.units[uslot].side), int(st.units[slot].side)) {
			effect = itable_get(st, "neighbour-affects-defense", int(st.units[uslot].utype), u)
			if effect != 100 { def = cm_trunc(def * effect, 100) }
		}
	}
	return def
}

cm_one_attack :: proc(st: ^Init_State, atker_slot, defender_slot: int) -> bool {
	ua := int(st.units[atker_slot].utype)
	ud := int(st.units[defender_slot].utype)
	ax := st.units[atker_slot].x
	ay := st.units[atker_slot].y
	ox := st.units[defender_slot].x
	oy := st.units[defender_slot].y
	as := int(st.units[atker_slot].side)
	os := int(st.units[defender_slot].side)
	cm_attack_unit(st, atker_slot, defender_slot)
	counter := itable_get(st, "counterattack", ua, ud)
	if counter > 0 && cm_has_enough_acp(st, defender_slot, cm_acp_to_defend(st, ua, ud)) &&
		cm_alive(st, atker_slot) {
		cm_attack_unit(st, defender_slot, atker_slot)
	}
	cm_reckon_damage(st, atker_slot, defender_slot, false)
	if cm_alive(st, as) { _ = as }
	// Visibility updates from one_attack.
	if as >= 0 && as < len(st.sides) {
		_ = i_sim_see_cell(st, &st.view_sim, as, ax, ay)
		_ = i_sim_see_cell(st, &st.view_sim, as, ox, oy)
	}
	if os >= 0 && os < len(st.sides) {
		_ = i_sim_see_cell(st, &st.view_sim, os, ax, ay)
		_ = i_sim_see_cell(st, &st.view_sim, os, ox, oy)
	}
	cm_all_see_cell(st, ax, ay)
	cm_all_see_cell(st, ox, oy)
	if !cm_alive(st, atker_slot) { return false }
	cm_attempt_to_capture_unit(st, atker_slot, defender_slot)
	if cm_alive(st, defender_slot) && cm_alive(st, atker_slot) &&
		int(st.units[defender_slot].side) == os &&
		itable_get(st, "countercapture", int(st.units[atker_slot].utype), int(st.units[defender_slot].utype)) > 0 {
		cm_attempt_to_capture_unit(st, defender_slot, atker_slot)
	}
	return cm_alive(st, atker_slot) && i_stack_at(st, ox, oy) < 0
}

cm_model_1_attack :: proc(st: ^Init_State, slot: int, x, y: i32) {
	u := int(st.units[slot].utype)
	// Encounter results override other outcomes.
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := int(st.units[cur].utype)
		er := i_u_prop_lisp(st, u2, "encounter-result")
		if !cm_is_nil_val(er) {
			total: i32 = 0
			choice := cm_choose_from_weighted_list(st, er, &total, false)
			chosen := choice
			if cm_is_quoted_lisp(st, chosen) {
				ev := init_eval_val(st, chosen)
				ival_destroy(&chosen)
				chosen = ev
			}
			chtype: I_Val
			if chosen.kind == .List && len(chosen.list) > 0 {
				chtype = chosen.list[0]
			} else {
				chtype = chosen
			}
			if cm_match_keyword_val(chtype, "unit") {
				chutype: I_Val = ival_nil()
				chside: I_Val = ival_nil()
				if chosen.kind == .List && len(chosen.list) > 1 {
					chutype = chosen.list[1]
					if chutype.kind == .List {
						if len(chutype.list) > 1 { chside = chutype.list[1] }
						if len(chutype.list) > 0 { chutype = chutype.list[0] }
					}
				}
				u3 := -1
				if chutype.kind == .Type { u3 = int(chutype.type_id) } else if chutype.kind == .Sym {
					u3 = cm_utype_from_name(st, chutype.text)
				}
				side3 := int(st.units[slot].side)
				if n, ok := cm_is_number_val(chside); ok {
					ss := cm_side_slot_by_id(st, n)
					if ss >= 0 { side3 = ss }
				}
				if u3 >= 0 {
					_ = ph_change_unit_type(st, cur, u3, CM_H_UNIT_TYPE_CHANGED, side3)
					if cm_alive(st, cur) {
						maxhp := i32(i_u_prop_int(st, u3, "hp-max"))
						st.units[cur].hp = maxhp
						st.units[cur].hp2 = maxhp
						ph_change_unit_side(st, cur, side3, -1, slot)
						if int(st.units[cur].side) >= 0 && int(st.units[cur].side) < len(st.sides) {
							st.units[cur].origside = st.sides[int(st.units[cur].side)].id
						}
					}
				}
			} else if cm_match_keyword_val(chtype, "vanish") {
				ph_kill_unit(st, cur, CM_H_UNIT_VANISHED)
			}
			ival_destroy(&chosen)
			ival_destroy(&er)
			return
		}
		ival_destroy(&er)
		cur = next
	}
	if i_u_prop_int(st, u, "attack") == 0 { return }
	// Choose the best defender.
	maxdef: i32 = -1
	defender := -1
	cur = i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if !cm_unit_trusts_unit(st, slot, cur) {
			def := cm_real_defense_value(st, cur)
			if def > maxdef {
				maxdef = def
				defender = cur
			}
		}
		cur = next
	}
	if defender < 0 { return }
	if i_u_prop_int(st, int(st.units[defender].utype), "advanced") != 0 {
		maxdef = 0
		defocc := -1
		occ := int(st.units[defender].occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			def := i32(i_u_prop_int(st, int(st.units[occ].utype), "defend"))
			if def > maxdef {
				maxdef = def
				defocc = occ
			}
			occ = next
		}
		if defocc < 0 {
			cm_attempt_to_capture_unit(st, slot, defender)
			return
		}
		defender = defocc
	}
	limit := 100
	d := int(st.units[defender].utype)
	for cm_alive(st, slot) && cm_alive(st, defender) && limit > 0 {
		limit -= 1
		att := cm_real_attack_value(st, slot)
		def := cm_real_defense_value(st, defender)
		denom := att + def
		winround := init_rng_probability(st, cm_trunc(att * 100, denom))
		victim := -1
		if winround {
			dmg := max(0, cm_roll_dice1(st, itable_get(st, "damage", u, d)))
			victim = defender
			st.units[defender].hp2 -= dmg
		} else {
			dmg := max(0, cm_roll_dice1(st, itable_get(st, "damage", d, u)))
			victim = slot
			st.units[slot].hp2 -= dmg
		}
		if st.units[defender].hp2 <= 0 {
			cm_report_combat(st, slot, defender, "destroy")
		} else if st.units[slot].hp2 <= 0 {
			cm_report_combat(st, defender, slot, "destroy")
		}
		_ = victim
		cm_damage_unit(st, slot, PH_DMG_COMBAT, defender)
		cm_damage_unit(st, defender, PH_DMG_COMBAT, slot)
	}
	if !cm_alive(st, defender) {
		tr := int(st.units[defender].transport_id)
		if tr < 0 {
			cur = i_stack_at(st, x, y)
			for cur >= 0 {
				next := int(st.units[cur].nexthere)
				if i_u_prop_int(st, int(st.units[cur].utype), "advanced") == 0 {
					st.units[cur].hp2 = 0
					cm_report_combat(st, slot, cur, "destroy")
				}
				cur = next
			}
			cm_reckon_damage_here(st, x, y)
			cur = i_stack_at(st, x, y)
			for cur >= 0 {
				if i_u_prop_int(st, int(st.units[cur].utype), "advanced") != 0 {
					cm_attempt_to_capture_unit(st, slot, cur)
				}
				cur = int(st.units[cur].nexthere)
			}
			cm_reckon_damage_here(st, x, y)
		}
	}
}

cm_check_attack_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int, n: i32) -> i32 {
	_ = n
	if init_globals_get_int(st, "combat-model") == 1 { return RESULT_ERROR }
	if !cm_in_play(st, defender_slot) { return RESULT_ERROR }
	if agent_slot == defender_slot { return RESULT_ERROR }
	if !cm_in_play(st, agent_slot) { return RESULT_ERROR }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[agent_slot].utype)
	u3 := int(st.units[defender_slot].utype)
	rslt := cm_can_attack(st, actor_slot, agent_slot, u3)
	if rslt != RESULT_OK { return rslt }
	if !cm_is_indep_slot(st, int(st.units[agent_slot].side)) &&
		int(st.units[agent_slot].side) == int(st.units[defender_slot].side) {
		return RESULT_ERROR
	}
	dist := i_distance(st, st.units[agent_slot].x, st.units[agent_slot].y,
		st.units[defender_slot].x, st.units[defender_slot].y)
	if dist < itable_get(st, "attack-range-min", u2, u3) { return RESULT_TOO_NEAR }
	if dist > itable_get(st, "attack-range", u2, u3) { return RESULT_TOO_FAR }
	if itable_get(st, "hit-chance", u2, u3) <= 0 { return RESULT_ATTACK_CANNOT_HIT }
	if !cm_enough_ammo_to_attack_unit(st, agent_slot, defender_slot) { return RESULT_NO_AMMO }
	_ = u
	return RESULT_OK
}

cm_do_attack_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int, n: i32) -> i32 {
	_ = n
	u2 := int(st.units[agent_slot].utype)
	u3 := int(st.units[defender_slot].utype)
	withdrawchance := itable_get(st, "withdraw-chance-per-attack", u2, u3)
	if withdrawchance > 0 && init_rng_probability(st, withdrawchance) {
		if cm_retreat_unit(st, defender_slot, agent_slot) {
			if cm_alive(st, actor_slot) {
				action_use_up_acp(st, actor_slot, cm_acp_to_attack(st, u2, u3))
			}
			return RESULT_DONE
		}
	}
	surrenderchance := itable_get(st, "surrender-chance-per-attack", u2, u3)
	aslot := int(st.units[agent_slot].side)
	if surrenderchance > 0 && aslot >= 0 && aslot < len(st.sides) &&
		int(st.sides[aslot].tech[u3]) >= int(i_u_prop_int(st, u3, "tech-to-own")) {
		if init_rng_probability(st, surrenderchance) {
			cm_capture_unit(st, agent_slot, defender_slot, CM_H_UNIT_CAPTURED)
			if cm_alive(st, actor_slot) {
				action_use_up_acp(st, actor_slot, cm_acp_to_attack(st, u2, u3))
			}
			return RESULT_DONE
		}
	}
	_ = cm_one_attack(st, actor_slot, defender_slot)
	if cm_alive(st, actor_slot) {
		action_use_up_acp(st, actor_slot, cm_acp_to_attack(st, u2, u3))
	}
	if cm_alive(st, defender_slot) {
		action_use_up_acp(st, defender_slot, cm_acp_to_defend(st, u2, u3))
	}
	return RESULT_DONE
}

cm_check_overrun_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32, n: i32) -> i32 {
	if !cm_in_play(st, actor_slot) { return RESULT_ERROR }
	if !cm_in_play(st, agent_slot) { return RESULT_ERROR }
	if !i_inside_area(st, x, y) { return RESULT_ERROR }
	if n == 0 { return RESULT_ERROR }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[agent_slot].utype)
	if !cm_has_enough_acp(st, actor_slot, 1) { return RESULT_NO_ACP }
	tr := int(st.units[agent_slot].transport_id)
	if tr >= 0 && tr < len(st.units) {
		if itable_get(st, "occupant-combat", u2, int(st.units[tr].utype)) == 0 {
			return RESULT_OCC_CANNOT_DO
		}
	}
	u2x := st.units[agent_slot].x
	u2y := st.units[agent_slot].y
	u2z := st.units[agent_slot].z
	dist := i_distance(st, u2x, u2y, x, y)
	if !i_between(0, dist, 1) { return RESULT_TOO_FAR }
	u3 := -1
	if tr >= 0 && tr < len(st.units) { u3 = int(st.units[tr].utype) }
	totcost := mv_total_move_cost(st, u2, u3, u2x, u2y, u2z, x, y, u2z)
	speed := mv_unit_speed(st, agent_slot, x, y)
	mpavail := cm_trunc(st.units[actor_slot].acp * speed, 100)
	if mpavail <= 0 && !(u2x == x && u2y == y) { return RESULT_MOVE_NO_MP }
	if mpavail + i32(i_u_prop_int(st, u2, "free-mp")) < totcost { return RESULT_MOVE_NO_MP }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if st.units[agent_slot].supply[m] < i64(itable_get(st, "material-to-attack", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	model := init_globals_get_int(st, "combat-model")
	if model == 0 {
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			def_type := int(st.units[cur].utype)
			if cm_acp_to_attack(st, u2, def_type) == 0 { return RESULT_OVERRUN_CANNOT_HIT }
			if !cm_enough_ammo_to_attack_unit(st, agent_slot, cur) { return RESULT_NO_AMMO }
			cur = next
		}
	} else if model != 1 {
		return RESULT_ERROR
	}
	_ = u
	_ = z
	return RESULT_OK
}

cm_do_overrun_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32, n: i32) -> i32 {
	_ = n
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[agent_slot].utype)
	ox := st.units[agent_slot].x
	oy := st.units[agent_slot].y
	oz := st.units[agent_slot].z
	acpused: i32 = 0
	model := init_globals_get_int(st, "combat-model")
	switch model {
	case 0:
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			defender := cur
			u3 := int(st.units[defender].utype)
			if cm_unit_trusts_unit(st, agent_slot, defender) {
				cur = int(st.units[cur].nexthere)
				continue
			}
			gotonext := false
			withdrawchance := itable_get(st, "withdraw-chance-per-attack", u2, u3)
			if withdrawchance > 0 && init_rng_probability(st, withdrawchance) {
				if cm_retreat_unit(st, defender, agent_slot) { gotonext = true }
			}
			surrenderchance := itable_get(st, "surrender-chance-per-attack", u2, u3)
			aslot := int(st.units[agent_slot].side)
			if surrenderchance > 0 && aslot >= 0 && aslot < len(st.sides) &&
				int(st.sides[aslot].tech[u3]) >= int(i_u_prop_int(st, u3, "tech-to-own")) {
				if init_rng_probability(st, surrenderchance) {
					cm_capture_unit(st, agent_slot, defender, CM_H_UNIT_CAPTURED)
					gotonext = true
				}
			}
			if !cm_alive(st, agent_slot) { return RESULT_OVERRUN_FAILED }
			if cm_check_fire_at_action(st, actor_slot, actor_slot, defender, -1) == RESULT_OK {
				_ = cm_do_fire_at_action(st, actor_slot, actor_slot, defender, -1)
				acpused += cm_acp_to_fire(st, u2)
			} else if cm_check_attack_action(st, actor_slot, actor_slot, defender, 100) == RESULT_OK {
				if !gotonext {
					_ = cm_one_attack(st, agent_slot, defender)
				}
				if cm_alive(st, actor_slot) {
					action_use_up_acp(st, actor_slot, cm_acp_to_attack(st, u2, u3))
				}
				acpused += cm_acp_to_attack(st, u2, u3)
				if !gotonext && cm_alive(st, defender) {
					action_use_up_acp(st, defender, cm_acp_to_defend(st, u, u3))
				}
			}
			cur = int(st.units[cur].nexthere)
		}
		if !cm_alive(st, agent_slot) { return RESULT_OVERRUN_FAILED }
		if mv_in_blocking_zoc(st, agent_slot, x, y, z) { return RESULT_OVERRUN_FAILED }
		if i_type_can_occupy_cell(st, int(st.units[agent_slot].utype), x, y) {
			mpcost := mv_move_unit(st, agent_slot, x, y)
			mpcost += mv_zoc_move_cost(st, agent_slot, ox, oy, oz)
			acpcost: i32 = 0
			speed := mv_unit_speed(st, agent_slot, x, y)
			if speed > 0 { acpcost = cm_trunc(mpcost * 100, speed) }
			acpcost -= acpused
			if acpcost > 0 { action_use_up_acp(st, agent_slot, acpcost) }
			if st.units[agent_slot].act_present {
				st.units[agent_slot].actualmoves += 1
			}
		}
	case 1:
		cm_model_1_attack(st, agent_slot, x, y)
	}
	return RESULT_OVERRUN_SUCCEEDED
}

cm_check_fire_at_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int, m: i32) -> i32 {
	rslt := cm_can_fire(st, actor_slot, agent_slot)
	if rslt != RESULT_OK { return rslt }
	if !cm_in_play(st, defender_slot) { return RESULT_ERROR }
	if agent_slot == defender_slot { return RESULT_ERROR }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[agent_slot].utype)
	u3 := int(st.units[defender_slot].utype)
	ux := st.units[actor_slot].x
	uy := st.units[actor_slot].y
	uz := st.units[actor_slot].z
	dist := i_distance(st, ux, uy, st.units[defender_slot].x, st.units[defender_slot].y)
	if dist > i32(i_u_prop_int(st, u2, "range")) { return RESULT_TOO_FAR }
	if dist < i32(i_u_prop_int(st, u2, "range-min")) { return RESULT_TOO_NEAR }
	if !cm_is_indep_slot(st, int(st.units[agent_slot].side)) &&
		int(st.units[agent_slot].side) == int(st.units[defender_slot].side) {
		return RESULT_ERROR
	}
	if cm_fire_hit_chance(st, u2, u3) <= 0 { return RESULT_FIRE_CANNOT_HIT }
	if cm_found_blocking_elevation(st, u2, ux, uy, uz, u3,
		st.units[defender_slot].x, st.units[defender_slot].y, st.units[defender_slot].z) {
		return RESULT_FIRE_BLOCKED
	}
	if m >= 0 && int(m) < len(st.materials.rows) {
		if st.units[actor_slot].supply[m] == 0 { return RESULT_NO_AMMO }
	} else {
		if !cm_enough_ammo_to_fire_at_unit(st, agent_slot, defender_slot) { return RESULT_NO_AMMO }
	}
	_ = u
	return RESULT_OK
}

cm_do_fire_at_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int, m: i32) -> i32 {
	_ = m
	ux := st.units[actor_slot].x
	uy := st.units[actor_slot].y
	ox := st.units[defender_slot].x
	oy := st.units[defender_slot].y
	cm_fire_on_unit(st, actor_slot, defender_slot)
	cm_reckon_damage(st, actor_slot, defender_slot, true)
	if cm_alive(st, actor_slot) {
		action_use_up_acp(st, actor_slot, cm_acp_to_fire(st, int(st.units[agent_slot].utype)))
	}
	cm_all_see_cell(st, ux, uy)
	cm_all_see_cell(st, ox, oy)
	u2 := int(st.units[agent_slot].utype)
	u3 := int(st.units[defender_slot].utype)
	zdist := i_distance(st, st.units[agent_slot].x, st.units[agent_slot].y,
		st.units[defender_slot].x, st.units[defender_slot].y)
	if zdist <= itable_get(st, "zoc-range", u2, u3) + 1 {
		os := int(st.units[defender_slot].side)
		cm_attempt_to_capture_unit(st, agent_slot, defender_slot)
		if cm_alive(st, defender_slot) && cm_alive(st, agent_slot) &&
			int(st.units[defender_slot].side) == os &&
			itable_get(st, "countercapture", int(st.units[agent_slot].utype), int(st.units[defender_slot].utype)) > 0 {
			cm_attempt_to_capture_unit(st, defender_slot, agent_slot)
		}
	}
	return RESULT_DONE
}

cm_check_fire_into_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32, m: i32) -> i32 {
	rslt := cm_can_fire(st, actor_slot, agent_slot)
	if rslt != RESULT_OK { return rslt }
	u2x := st.units[agent_slot].x
	u2y := st.units[agent_slot].y
	u2z := st.units[agent_slot].z
	if !i_inside_area(st, x, y) { return RESULT_FIRE_INTO_OUTSIDE_WORLD }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[agent_slot].utype)
	dist := i_distance(st, u2x, u2y, x, y)
	if dist > i32(i_u_prop_int(st, u2, "range")) { return RESULT_TOO_FAR }
	if dist < i32(i_u_prop_int(st, u2, "range-min")) { return RESULT_TOO_NEAR }
	if cm_found_blocking_elevation(st, u2, u2x, u2y, u2z, -1, x, y, z) {
		return RESULT_FIRE_BLOCKED
	}
	if m >= 0 && int(m) < len(st.materials.rows) {
		if st.units[actor_slot].supply[m] == 0 { return RESULT_NO_AMMO }
	} else {
		if !cm_enough_ammo_to_fire_one_round(st, agent_slot) { return RESULT_NO_AMMO }
	}
	_ = u
	return RESULT_OK
}

cm_do_fire_into_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32, m: i32) -> i32 {
	_ = z
	_ = m
	ux := st.units[actor_slot].x
	uy := st.units[actor_slot].y
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		other := cur
		ox := st.units[other].x
		oy := st.units[other].y
		cm_fire_on_unit(st, agent_slot, other)
		cm_reckon_damage(st, actor_slot, other, true)
		cm_all_see_cell(st, ux, uy)
		cm_all_see_cell(st, ox, oy)
		cur = int(st.units[cur].nexthere)
	}
	if cm_alive(st, actor_slot) {
		action_use_up_acp(st, actor_slot, cm_acp_to_fire(st, int(st.units[agent_slot].utype)))
	}
	return RESULT_DONE
}

cm_check_capture_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int) -> i32 {
	if init_globals_get_int(st, "combat-model") == 1 { return RESULT_ERROR }
	if !cm_in_play(st, defender_slot) { return RESULT_ERROR }
	u3 := int(st.units[defender_slot].utype)
	eside := int(st.units[defender_slot].side)
	rslt := cm_can_capture(st, actor_slot, agent_slot, u3, eside)
	if rslt != RESULT_OK { return rslt }
	if agent_slot == defender_slot { return RESULT_ERROR }
	if i_distance(st, st.units[agent_slot].x, st.units[agent_slot].y,
		st.units[defender_slot].x, st.units[defender_slot].y) > 1 {
		return RESULT_TOO_FAR
	}
	return RESULT_OK
}

cm_do_capture_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int) -> i32 {
	cm_attempt_to_capture_unit(st, agent_slot, defender_slot)
	u2 := int(st.units[agent_slot].utype)
	u3 := int(st.units[defender_slot].utype)
	action_use_up_acp(st, actor_slot, cm_acp_to_capture(st, u2, u3))
	if int(st.units[defender_slot].side) == int(st.units[agent_slot].side) {
		return RESULT_CAPTURE_SUCCEEDED
	}
	return RESULT_CAPTURE_FAILED
}

cm_check_detonate_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32) -> i32 {
	_ = z
	rslt := cm_can_detonate(st, actor_slot, agent_slot)
	if rslt != RESULT_OK { return rslt }
	if !i_inside_area(st, x, y) { return RESULT_ERROR }
	if i_distance(st, st.units[agent_slot].x, st.units[agent_slot].y, x, y) > 1 {
		return RESULT_TOO_FAR
	}
	return RESULT_OK
}

cm_do_detonate_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32) -> i32 {
	cm_detonate_unit(st, agent_slot, x, y, z)
	cm_reckon_damage_around(st, x, y, cm_detonate_urange_max(st), agent_slot)
	if cm_alive(st, agent_slot) {
		cm_reckon_damage_around(st, st.units[agent_slot].x, st.units[agent_slot].y, 0, agent_slot)
	}
	action_use_up_acp(st, actor_slot, cm_acp_to_detonate(st, int(st.units[agent_slot].utype)))
	return RESULT_DONE
}

// ---- Capture and garrison ----

cm_garrison_target_id: i32 = -1

cm_can_occupy_unit :: proc(st: ^Init_State, cargo_slot, transport_slot: int) -> bool {
	if transport_slot == cargo_slot { return false }
	if transport_slot < 0 || transport_slot >= len(st.units) { return false }
	return i_can_occupy_transport(st, int(st.units[cargo_slot].utype), transport_slot)
}

cm_garrison_unit :: proc(st: ^Init_State, builder_slot, newunit_slot: int) {
	if builder_slot < 0 || builder_slot >= len(st.units) { return }
	if newunit_slot < 0 || newunit_slot >= len(st.units) { return }
	builder := &st.units[builder_slot]
	x := builder.x
	y := builder.y
	hp_to := itable_get(st, "hp-to-garrison", int(builder.utype), int(st.units[newunit_slot].utype))
	if hp_to >= builder.hp {
		i_leave_cell(st, builder_slot)
		if int(st.units[newunit_slot].transport_id) == builder_slot {
			i_unlink_occupant(st, newunit_slot)
			_ = i_enter_cell(st, newunit_slot, x, y)
		}
		transport := -1
		if int(st.units[newunit_slot].transport_id) >= 0 &&
			int(st.units[newunit_slot].transport_id) != builder_slot {
			transport = int(st.units[newunit_slot].transport_id)
		}
		// Relocate builder occupants.
		occ := int(st.units[builder_slot].occupant)
		for occ >= 0 && occ < len(st.units) {
			nextocc := int(st.units[occ].nexthere)
			if cm_can_occupy_unit(st, occ, newunit_slot) {
				i_unlink_occupant(st, occ)
				_ = i_enter_transport(st, occ, newunit_slot)
			} else if transport >= 0 && cm_can_occupy_unit(st, occ, transport) {
				i_unlink_occupant(st, occ)
				_ = i_enter_transport(st, occ, transport)
			} else if i_type_can_occupy_cell(st, int(st.units[occ].utype), x, y) &&
				i_type_survives_in_cell(st, int(st.units[occ].utype), x, y) {
				i_unlink_occupant(st, occ)
				_ = i_enter_cell(st, occ, x, y)
			}
			occ = nextocc
		}
		cm_garrison_target_id = st.units[newunit_slot].id
		ph_kill_unit(st, builder_slot, CM_H_UNIT_GARRISONED)
		cm_garrison_target_id = -1
	} else {
		builder = &st.units[builder_slot]
		builder.hp -= hp_to
		builder.hp2 -= hp_to
	}
}

cm_capture_occupant :: proc(st: ^Init_State, unit_slot, pris_slot, occ_slot: int, newside_slot: int) {
	if occ_slot < 0 || occ_slot >= len(st.units) { return }
	u := int(st.units[unit_slot].utype)
	occ_type := int(st.units[occ_slot].utype)
	if init_rng_probability(st, itable_get(st, "occupant-escape-chance", u, occ_type)) {
		if cm_retreat_unit(st, occ_slot, unit_slot) {
			cm_report_combat(st, unit_slot, occ_slot, "escape")
		}
	} else if init_rng_probability(st, itable_get(st, "scuttle-chance", occ_type, u)) {
		ph_kill_unit(st, occ_slot, CM_H_UNIT_DISBANDED)
	} else if i_u_prop_int(st, occ_type, "match-transport-side") != 0 {
		newtype := itable_get(st, "changed-type-if-captured", occ_type, u)
		if newtype >= 0 && int(newtype) < len(st.units_def.rows) {
			if i_type_allowed_on_side(st, int(newtype), newside_slot) {
				_ = ph_change_unit_type(st, occ_slot, int(newtype), CM_H_UNIT_TYPE_CHANGED, newside_slot)
			}
		}
		// Recurse into suboccupants using live links.
		sub := int(st.units[occ_slot].occupant)
		for sub >= 0 && sub < len(st.units) {
			next := int(st.units[sub].nexthere)
			cm_capture_occupant(st, unit_slot, occ_slot, sub, newside_slot)
			sub = next
		}
		if newtype >= 0 && !i_type_allowed_on_side(st, int(newtype), newside_slot) {
			ph_kill_unit(st, pris_slot, CM_H_UNIT_KILLED)
		}
	} else if cm_capture_chance(st, u, occ_type, int(st.units[occ_slot].side)) > 0 {
		sub := int(st.units[occ_slot].occupant)
		for sub >= 0 && sub < len(st.units) {
			next := int(st.units[sub].nexthere)
			cm_capture_occupant(st, unit_slot, occ_slot, sub, newside_slot)
			sub = next
		}
	} else {
		sub := int(st.units[occ_slot].occupant)
		for sub >= 0 && sub < len(st.units) {
			next := int(st.units[sub].nexthere)
			cm_capture_occupant(st, unit_slot, occ_slot, sub, newside_slot)
			sub = next
		}
		ph_kill_unit(st, occ_slot, CM_H_UNIT_KILLED)
	}
}

cm_capture_unit :: proc(st: ^Init_State, unit_slot: int, pris_slot: int, captype: i32) {
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	if pris_slot < 0 || pris_slot >= len(st.units) { return }
	u := int(st.units[unit_slot].utype)
	px := st.units[pris_slot].x
	py := st.units[pris_slot].y
	ps := int(st.units[pris_slot].side)
	us := int(st.units[unit_slot].side)
	newside := us
	if st.units[pris_slot].origside != cm_side_id(st, newside) {
		oss := cm_side_slot_by_id(st, st.units[pris_slot].origside)
		if oss >= 0 && cm_trusted_side(st, us, oss) {
			newside = oss
		}
	}
	if init_rng_probability(st, itable_get(st, "scuttle-chance", int(st.units[pris_slot].utype), u)) {
		ph_kill_unit(st, pris_slot, CM_H_UNIT_DISBANDED)
	}
	newtype := itable_get(st, "changed-type-if-captured", int(st.units[pris_slot].utype), u)
	if newtype >= 0 && int(newtype) < len(st.units_def.rows) {
		if !i_type_allowed_on_side(st, int(newtype), newside) {
			ph_kill_unit(st, pris_slot, CM_H_UNIT_KILLED)
		} else {
			_ = ph_change_unit_type(st, pris_slot, int(newtype), CM_H_UNIT_TYPE_CHANGED, newside)
		}
	}
	if !i_unit_allowed_on_side(st, pris_slot, newside) {
		ph_kill_unit(st, pris_slot, CM_H_UNIT_KILLED)
	}
	if cm_alive(st, pris_slot) {
		// Successful capture produces the same transient blood-spray beat as a
		// combat hit; the UI holds the pre-capture map state until it finishes.
		cm_record_ui_blast(st, px, py, .Hit, 0, 26)
		if newside == cm_side_slot_by_id(st, st.units[pris_slot].origside) {
			cm_report_combat(st, unit_slot, pris_slot, "liberate")
		} else {
			cm_report_combat(st, unit_slot, pris_slot, "capture")
		}
		// Decide fate of occupants.
		occ := int(st.units[pris_slot].occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			if !cm_trusted_side(st, us, int(st.units[occ].side)) {
				cm_capture_occupant(st, unit_slot, pris_slot, occ, newside)
			}
			occ = next
		}
		nm := len(st.materials.rows)
		cur_ps := int(st.units[pris_slot].side)
		for m := 0; m < nm; m += 1 {
			if i_side_has_treasury(st, us, m) {
				gain := i64(itable_get(st, "treasury-gain-per-capture", u, m))
				st.sides[us].treasury[m] += gain
				tsize := init_globals_get_int(st, "treasury-size")
				if st.sides[us].treasury[m] > tsize { st.sides[us].treasury[m] = tsize }
				if st.sides[us].treasury[m] < 0 { st.sides[us].treasury[m] = 0 }
			}
			if i_side_has_treasury(st, cur_ps, m) {
				loss := i64(itable_get(st, "treasury-loss-per-captured", int(st.units[pris_slot].utype), m))
				st.sides[cur_ps].treasury[m] -= loss
				tsize := init_globals_get_int(st, "treasury-size")
				if st.sides[cur_ps].treasury[m] > tsize { st.sides[cur_ps].treasury[m] = tsize }
				if st.sides[cur_ps].treasury[m] < 0 { st.sides[cur_ps].treasury[m] = 0 }
			}
		}
		ph_change_unit_side(st, pris_slot, newside, captype, unit_slot)
		cm_garrison_unit(st, unit_slot, pris_slot)
		i_capture_unit_2(st, unit_slot, pris_slot, ps)
		cur_us := int(st.units[unit_slot].side)
		if st.people_def && mv_any_people_side_changes(st) &&
			init_rng_probability(st, mv_people_surrender_chance(st, int(st.units[pris_slot].utype), px, py)) {
			mv_change_people_side_around(st, px, py, int(st.units[pris_slot].utype), cur_us)
		}
		if st.control_def {
			t := int(i_terrain_at(st, px, py))
			if itable_get(st, "control-range", int(st.units[pris_slot].utype), t) >= 0 {
				mv_change_control_side_around(st, px, py, int(st.units[pris_slot].utype), cur_us)
			}
		}
		i_kick_out_enemy_users(st, cur_us, px, py)
		if cm_check_enter_action(st, unit_slot, unit_slot, pris_slot) == RESULT_OK {
			_ = cm_do_enter_action(st, unit_slot, unit_slot, pris_slot)
		} else if cm_check_move_action(st, unit_slot, unit_slot, px, py, 0) == RESULT_OK {
			_ = cm_do_move_action(st, unit_slot, unit_slot, px, py, 0)
		}
	}
	if ps >= 0 && ps < len(st.sides) {
		i_sim_see_exact(st, &st.view_sim, ps, px, py)
	}
	cm_all_see_cell(st, px, py)
}

cm_attempt_to_capture_unit :: proc(st: ^Init_State, atker_slot: int, other_slot: int) {
	if atker_slot < 0 || atker_slot >= len(st.units) { return }
	if other_slot < 0 || other_slot >= len(st.units) { return }
	a := int(st.units[atker_slot].utype)
	o := int(st.units[other_slot].utype)
	ox := st.units[other_slot].x
	oy := st.units[other_slot].y
	as := int(st.units[atker_slot].side)
	os := int(st.units[other_slot].side)
	if as >= 0 && as < len(st.sides) && o < len(st.sides[as].tech) &&
		st.sides[as].tech[o] < i32(i_u_prop_int(st, o, "tech-to-own")) {
		return
	}
	chance := cm_capture_chance(st, a, o, int(st.units[other_slot].side))
	if cm_alive(st, atker_slot) && cm_alive(st, other_slot) && chance > 0 {
		if cm_impassable(st, atker_slot, ox, oy) && itable_get(st, "bridge", o, a) == 0 {
			return
		}
		if init_rng_probability(st, itable_get(st, "detonate-on-capture", o, a)) &&
			!st.units[other_slot].was_detonated {
			cm_detonate_unit(st, other_slot, st.units[other_slot].x, st.units[other_slot].y, st.units[other_slot].z)
			if !cm_alive(st, atker_slot) || !cm_alive(st, other_slot) { return }
			a = int(st.units[atker_slot].utype)
			o = int(st.units[other_slot].utype)
			as = int(st.units[atker_slot].side)
			os = int(st.units[other_slot].side)
			chance = cm_capture_chance(st, a, o, int(st.units[other_slot].side))
		}
		prot_resists := init_globals_get_int(st, "protection-resists-capture") != 0
		// Occupant protection.
		occ := int(st.units[other_slot].occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			if cm_active(st, occ) {
				ot := int(st.units[occ].utype)
				if prot_resists {
					prot := itable_get(st, "protection", ot, o)
					if prot != 100 { chance = cm_trunc(chance * prot, 100) }
				}
				prot := itable_get(st, "occupant-allows-capture-by", ot, a)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
				prot = itable_get(st, "occupant-allows-capture-of", ot, o)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
			}
			occ = next
		}
		// Neighbor protection.
		cur := i_stack_at(st, st.units[other_slot].x, st.units[other_slot].y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			if cur != other_slot && cm_in_play(st, cur) && cm_completed(st, cur) &&
				int(st.units[cur].side) == int(st.units[other_slot].side) {
				nt := int(st.units[cur].utype)
				if prot_resists {
					prot := itable_get(st, "stack-protection", nt, o)
					if prot != 100 { chance = cm_trunc(chance * prot, 100) }
				}
				prot := itable_get(st, "stack-neighbor-allows-capture-by", nt, a)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
				prot = itable_get(st, "stack-neighbor-allows-capture-of", nt, o)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
			}
			cur = next
		}
		// Cell-wide protection.
		units := make([dynamic]int)
		defer delete(units)
		cm_collect_stack_with_occs(st, st.units[other_slot].x, st.units[other_slot].y, &units)
		for uslot in units {
			if !cm_active(st, uslot) { continue }
			if !cm_trusted_side(st, int(st.units[uslot].side), int(st.units[other_slot].side)) { continue }
			nt := int(st.units[uslot].utype)
			if prot_resists {
				prot := itable_get(st, "cellwide-protection-against", nt, a)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
			}
			prot := itable_get(st, "any-neighbor-allows-capture-by", nt, a)
			if prot != 100 { chance = cm_trunc(chance * prot, 100) }
			if prot_resists {
				prot = itable_get(st, "cellwide-protection-for", nt, o)
				if prot != 100 { chance = cm_trunc(chance * prot, 100) }
			}
			prot = itable_get(st, "any-neighbor-allows-capture-of", nt, o)
			if prot != 100 { chance = cm_trunc(chance * prot, 100) }
		}
		if init_rng_probability(st, chance) {
			cm_capture_unit(st, atker_slot, other_slot, CM_H_UNIT_CAPTURED)
		} else if int(st.units[atker_slot].transport_id) >= 0 &&
			(cm_impassable(st, atker_slot, ox, oy) ||
				cm_impassable(st, atker_slot, st.units[atker_slot].x, st.units[atker_slot].y)) {
			cm_report_combat(st, atker_slot, other_slot, "resist/slaughter")
			ph_kill_unit(st, atker_slot, CM_H_UNIT_KILLED)
		} else {
			cm_report_combat(st, atker_slot, other_slot, "resist")
		}
		if chance > 0 {
			if st.units[atker_slot].cxp < i32(i_u_prop_int(st, a, "cxp-max")) {
				st.units[atker_slot].cxp += itable_get(st, "cxp-per-capture", a, o)
			}
			if st.units[other_slot].cxp < i32(i_u_prop_int(st, o, "cxp-max")) {
				st.units[other_slot].cxp += itable_get(st, "cxp-per-capture", o, a)
			}
		}
	}
}

// ---- Action preparation helpers for tasks ----

cm_prep_attack_action :: proc(st: ^Init_State, actor_slot, agent_slot, defender_slot: int, n: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	if agent_slot < 0 || agent_slot >= len(st.units) { return false }
	if defender_slot < 0 || defender_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Attack)}
	a.args[0] = st.units[defender_slot].id
	a.args[1] = n
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

cm_prep_overrun_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z, n: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Overrun)}
	a.args[0] = x; a.args[1] = y; a.args[2] = z; a.args[3] = n
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

cm_prep_fire_at_action :: proc(st: ^Init_State, actor_slot, agent_slot, target_slot: int, m: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	if target_slot < 0 || target_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Fire_At)}
	a.args[0] = st.units[target_slot].id
	a.args[1] = m
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

cm_prep_fire_into_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z, m: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Fire_Into)}
	a.args[0] = x; a.args[1] = y; a.args[2] = z; a.args[3] = m
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

cm_prep_capture_action :: proc(st: ^Init_State, actor_slot, agent_slot, target_slot: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	if target_slot < 0 || target_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Capture)}
	a.args[0] = st.units[target_slot].id
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

cm_prep_detonate_action :: proc(st: ^Init_State, actor_slot, agent_slot: int, x, y, z: i32) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) { return false }
	a := Action_State{kind = i32(Action_Index.Detonate)}
	a.args[0] = x; a.args[1] = y; a.args[2] = z
	a.actee = st.units[agent_slot].id
	return ph_action_prep(st, actor_slot, a)
}

// ---- Combat task handlers (kernel/task.c) ----

cm_push_move_to_task :: proc(st: ^Init_State, slot: int, x_in, y_in, dist: i32) {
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

cm_do_capture_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if !unit.used || !cm_alive(st, slot) { return .Failed }
	if int(unit.side) < 0 || int(unit.side) >= len(st.sides) { return .Failed }
	n := task.args[2]
	if n < 0 { return .Failed }
	if task.execnum > n { return .Complete }
	u := int(st.units[slot].utype)
	side_slot := int(st.units[slot].side)
	target_slot := action_find_unit_alive(st, task.args[0])
	if target_slot < 0 || !cm_in_play(st, target_slot) { return .Failed }
	uv := i_uv_find(st, side_slot, target_slot)
	if uv < 0 { return .Failed }
	capmethod := task.args[1]
	v := &st.sides[side_slot].unit_views[uv]
	tx := v.x
	ty := v.y
	tu := int(v.utype)
	dist := i_distance(st, tx, ty, st.units[slot].x, st.units[slot].y)
	canattack := (capmethod & CM_CAPTURE_METHOD_ATTACK) != 0 &&
		cm_check_attack_action(st, slot, slot, target_slot, 100) == RESULT_OK
	canfire := (capmethod & CM_HIT_METHOD_FIRE) != 0 &&
		dist <= itable_get(st, "zoc-range", u, tu) + 1 &&
		cm_check_fire_at_action(st, slot, slot, target_slot, -1) == RESULT_OK
	cancapture := (capmethod & CM_CAPTURE_METHOD_CAPTURE) != 0 &&
		cm_check_capture_action(st, slot, slot, target_slot) == RESULT_OK
	if cancapture {
		_ = cm_prep_capture_action(st, slot, slot, target_slot)
		return .Prepped_Action
	} else if canattack {
		_ = cm_prep_attack_action(st, slot, slot, target_slot, 100)
		return .Prepped_Action
	} else if canfire {
		_ = cm_prep_fire_at_action(st, slot, slot, target_slot, -1)
		return .Prepped_Action
	}
	return .Failed
}

cm_do_hit_position_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if !unit.used || !cm_alive(st, slot) { return .Failed }
	if int(unit.side) < 0 || int(unit.side) >= len(st.sides) { return .Failed }
	u := int(st.units[slot].utype)
	if task.execnum > 3 { return .Complete }
	tx := task.args[0]
	ty := task.args[1]
	if !i_in_area(st, tx, ty) || task.args[2] < 0 { return .Failed }
	side_slot := int(st.units[slot].side)
	uv := i_uv_first_at(st, side_slot, tx, ty)
	for uv >= 0 {
		v := &st.sides[side_slot].unit_views[uv]
		other_side := init_side_index_by_id(st, v.siden)
		if other_side < 0 { other_side = 0 }
		if !cm_enemy_side(st, int(st.units[slot].side), other_side) {
			return .Failed
		}
		uv = i_uv_traversal_next(st, side_slot, uv, tx, ty)
	}
	if cm_check_fire_into_action(st, slot, slot, tx, ty, 0, -1) == RESULT_OK {
		_ = cm_prep_fire_into_action(st, slot, slot, tx, ty, 0, -1)
		return .Prepped_Action
	} else if i_u_prop_int(st, u, "speed") > 0 && init_rng_flip_coin(st) {
		cm_push_move_to_task(st, slot, tx, ty, max(i32(1), i32(i_u_prop_int(st, u, "range"))))
		return .Incomplete
	}
	return .Failed
}

cm_do_hit_unit_task :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Failed }
	unit := &st.units[slot]
	if !unit.used || !cm_alive(st, slot) { return .Failed }
	if int(unit.side) < 0 || int(unit.side) >= len(st.sides) { return .Failed }
	n := task.args[2]
	if n < 0 { return .Failed }
	if task.execnum > n { return .Complete }
	u := int(st.units[slot].utype)
	side_slot := int(st.units[slot].side)
	target_slot := action_find_unit_alive(st, task.args[0])
	if target_slot < 0 || !cm_in_play(st, target_slot) { return .Failed }
	uv := i_uv_find(st, side_slot, target_slot)
	if uv < 0 { return .Failed }
	hitmethod := task.args[1]
	v := &st.sides[side_slot].unit_views[uv]
	tx := v.x
	ty := v.y
	tu := int(v.utype)
	dist := i_distance(st, tx, ty, st.units[slot].x, st.units[slot].y)
	canattack := (hitmethod & CM_HIT_METHOD_ATTACK) != 0 &&
		cm_check_attack_action(st, slot, slot, target_slot, 100) == RESULT_OK
	canfire := (hitmethod & CM_HIT_METHOD_FIRE) != 0 &&
		cm_check_fire_at_action(st, slot, slot, target_slot, -1) == RESULT_OK
	candet := (hitmethod & CM_HIT_METHOD_DETONATE) != 0 &&
		cm_can_detonate(st, slot, slot) == RESULT_OK &&
		dist >= itable_get(st, "detonation-unit-range", u, tu)
	if canattack {
		_ = cm_prep_attack_action(st, slot, slot, target_slot, 100)
		return .Prepped_Action
	} else if canfire {
		_ = cm_prep_fire_at_action(st, slot, slot, target_slot, -1)
		return .Prepped_Action
	} else if candet {
		_ = cm_prep_detonate_action(st, slot, slot, tx, ty, st.units[slot].z)
		return .Prepped_Action
	}
	return .Failed
}

// ---- Occupant defense / threat assessment helpers ----

cm_side_sees_image :: proc(st: ^Init_State, side_slot, unit_slot: int) -> bool {
	return i_side_sees_image(st, side_slot, unit_slot)
}

cm_occ_can_defend_transport :: proc(st: ^Init_State, o, t: int) -> bool {
	if !cm_could_carry(st, t, o) { return false }
	model := init_globals_get_int(st, "combat-model")
	if model == 0 {
		if itable_get(st, "protection", o, t) < 100 { return true }
		if itable_get(st, "cellwide-protection-for", o, t) < 100 { return true }
	} else if model == 1 {
		if i_u_prop_int(st, t, "advanced") != 0 && i_u_prop_int(st, o, "defend") > 0 {
			return true
		} else if i_u_prop_int(st, t, "advanced") == 0 &&
			itable_get(st, "occupant-affects-defense", o, t) > 100 {
			return true
		}
	}
	return false
}

// Historical kernel/ai.c real_capture_chance: capture probability after
// visible occupant, same-side stack, and trusted cell-wide protection.
cm_real_capture_chance :: proc(st: ^Init_State, slot, target_slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) || target_slot < 0 || target_slot >= len(st.units) {
		return 0
	}
	u := &st.units[slot]
	u2 := &st.units[target_slot]
	ut := int(u.utype)
	u2t := int(u2.utype)
	chance := cm_capture_chance(st, ut, u2t, int(u2.side))
	if chance == 0 { return 0 }
	// Direct occupants can protect the unit.
	occ := int(u2.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if cm_active(st, occ) && cm_side_sees_image(st, int(u.side), occ) {
			prot := itable_get(st, "protection", int(st.units[occ].utype), u2t)
			if prot != 100 { chance = (chance * prot) / 100 }
		}
		occ = next
	}
	// Same-side top-level stack neighbours.
	cur := i_stack_at(st, u2.x, u2.y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if cur != target_slot && cm_active(st, cur) &&
			cm_side_sees_image(st, int(u.side), cur) &&
			int(st.units[cur].side) == int(u2.side) {
			prot := itable_get(st, "stack-protection", int(st.units[cur].utype), u2t)
			if prot != 100 { chance = (chance * prot) / 100 }
		}
		cur = next
	}
	// Cell-wide protection including occupants, extended to trusted sides.
	units := make([dynamic]int)
	defer delete(units)
	cm_collect_stack_with_occs(st, u2.x, u2.y, &units)
	for uslot in units {
		if !cm_active(st, uslot) || !cm_side_sees_image(st, int(u.side), uslot) { continue }
		if !cm_trusted_side(st, int(st.units[uslot].side), int(u2.side)) { continue }
		us_t := int(st.units[uslot].utype)
		prot := itable_get(st, "cellwide-protection-against", us_t, ut)
		if prot != 100 { chance = (chance * prot) / 100 }
		prot = itable_get(st, "cellwide-protection-for", us_t, u2t)
		if prot != 100 { chance = (chance * prot) / 100 }
	}
	return chance
}

// Historical kernel/ai.c attack_can_damage_or_capture.  Preserve the C
// precedence quirk in `uu_hit(unit->type, occ->type <= 0)` (argument becomes
// 1/0) because it affects observable AI decisions.
cm_attack_can_damage_or_capture :: proc(st: ^Init_State, slot, target_slot: int) -> bool {
	if !cm_alive(st, slot) || !cm_alive(st, target_slot) { return false }
	u := &st.units[slot]
	u2 := &st.units[target_slot]
	ut := int(u.utype)
	u2t := int(u2.utype)
	if cm_capture_chance(st, ut, u2t, int(u2.side)) > 0 { return true }
	if itable_get(st, "hit-chance", ut, u2t) <= 0 { return false }
	if itable_get(st, "damage", ut, u2t) > 0 { return true }
	unit_u := int(u.utype)
	src_slot := slot
	occ_list := make([dynamic]int)
	defer delete(occ_list)
	cm_collect_occ_preorder(st, target_slot, &occ_list, 0)
	for occ in occ_list[1:] {
		// Kernel typo preserved: occ->type <= 0 is passed as the second arg.
		bad_arg := 1 if int(st.units[occ].utype) <= 0 else 0
		if itable_get(st, "hit-chance", unit_u, bad_arg) <= 0 ||
			itable_get(st, "damage", unit_u, bad_arg) <= 0 { continue }
		if !cm_side_sees_image(st, int(st.units[src_slot].side), occ) { continue }
		immune := false
		tr := int(st.units[occ].transport_id)
		for tr >= 0 && tr < len(st.units) {
			if itable_get(st, "hit-chance", unit_u, int(st.units[tr].utype)) <= 0 {
				immune = true
				break
			}
			tr = int(st.units[tr].transport_id)
		}
		if !immune { return true }
	}
	return false
}

// Historical kernel/ai.c fire_can_damage.
cm_fire_can_damage :: proc(st: ^Init_State, slot, target_slot: int) -> bool {
	if !cm_alive(st, slot) || !cm_alive(st, target_slot) { return false }
	u := &st.units[slot]
	u2 := &st.units[target_slot]
	ut := int(u.utype)
	u2t := int(u2.utype)
	if cm_fire_hit_chance(st, ut, u2t) <= 0 { return false }
	if cm_fire_damage(st, ut, u2t) > 0 { return true }
	src_slot := slot
	occ_list := make([dynamic]int)
	defer delete(occ_list)
	cm_collect_occ_preorder(st, target_slot, &occ_list, 0)
	for occ in occ_list[1:] {
		occ_t := int(st.units[occ].utype)
		if cm_fire_hit_chance(st, ut, occ_t) <= 0 || cm_fire_damage(st, ut, occ_t) <= 0 { continue }
		if !cm_side_sees_image(st, int(st.units[src_slot].side), occ) { continue }
		immune := false
		tr := int(st.units[occ].transport_id)
		for tr >= 0 && tr < len(st.units) {
			if cm_fire_hit_chance(st, ut, int(st.units[tr].utype)) <= 0 {
				immune = true
				break
			}
			tr = int(st.units[tr].transport_id)
		}
		if !immune { return true }
	}
	return false
}

cm_fire_can_damage_or_capture :: proc(st: ^Init_State, slot, target_slot: int) -> bool {
	if !cm_alive(st, slot) || !cm_alive(st, target_slot) { return false }
	u := &st.units[slot]
	u2 := &st.units[target_slot]
	if cm_capture_chance(st, int(u.utype), int(u2.utype), int(u2.side)) > 0 { return true }
	return cm_fire_can_damage(st, slot, target_slot)
}

cm_mobile_enemy_threat :: proc(st: ^Init_State, slot: int, range: i32) -> int {
	ux := st.units[slot].x
	uy := st.units[slot].y
	side_slot := int(st.units[slot].side)
	u := int(st.units[slot].utype)
	x1 := ux - range
	for x1 <= ux + range {
		y1_start := max(uy - range, uy - range + ux - x1)
		y1_end := min(uy + range, uy + range + ux - x1)
		y1 := y1_start
		for y1 <= y1_end {
			if i_inside_area(st, x1, y1) && i_terrain_visible_for_side(st, side_slot, x1, y1) {
				units := make([dynamic]int)
				defer delete(units)
				cm_collect_stack_with_occs(st, x1, y1, &units)
				for uslot in units {
					if !cm_active(st, uslot) { continue }
					us := &st.units[uslot]
					if int(us.side) < 0 || int(us.side) >= len(st.sides) { continue }
					if i_u_prop_int(st, int(us.utype), "speed") <= 0 { continue }
					if !cm_side_sees_image(st, side_slot, uslot) { continue }
					if cm_trusted_side(st, side_slot, int(us.side)) { continue }
					if cm_could_hit(st, int(us.utype), u) ||
						cm_capture_chance(st, int(us.utype), u, int(st.units[slot].side)) > 0 {
						return uslot
					}
				}
			}
			y1 += 1
		}
		x1 += 1
	}
	return -1
}

cm_enough_to_garrison :: proc(st: ^Init_State, slot: int, defenders: int) -> bool {
	u := int(st.units[slot].utype)
	threat := cm_mobile_enemy_threat(st, slot, i32(i_u_prop_int(st, u, "ai-enemy-alert-range")))
	if threat >= 0 && defenders < int(i_u_prop_int(st, u, "ai-war-garrison")) {
		return false
	} else if defenders < int(i_u_prop_int(st, u, "ai-peace-garrison")) {
		return false
	}
	return true
}

cm_defended_by_occupants :: proc(st: ^Init_State, slot: int) -> bool {
	defenders := 0
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if cm_active(st, occ) && st.units[occ].plan_present &&
			!cm_is_nil_val(st.units[occ].plan_maingoal) {
			mg := st.units[occ].plan_maingoal
			is_occ_goal := m9_goal_type_name(mg) == "occupy"
			target_id: i64 = m9_goal_arg(mg, 0)
			if is_occ_goal && target_id == i64(st.units[slot].id) &&
				cm_occ_can_defend_transport(st, int(st.units[occ].utype), int(st.units[slot].utype)) {
				defenders += 1
			}
		}
		occ = next
	}
	return cm_enough_to_garrison(st, slot, defenders)
}

// ---- Approach detonation hook (kernel/move.c) ----

CM_Approach_Ctx :: struct {
	moved_slot: int,
}

cm_try_detonate_on_approach_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^CM_Approach_Ctx)(data)
	moved := ctx.moved_slot
	if moved < 0 || moved >= len(st.units) { return }
	dist := i_distance(st, st.units[moved].x, st.units[moved].y, x, y)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		if int(st.units[cur].side) != int(st.units[moved].side) &&
			dist <= itable_get(st, "detonate-on-approach-range", int(st.units[cur].utype), int(st.units[moved].utype)) &&
			!st.units[cur].was_detonated {
			cm_detonate_unit(st, cur, st.units[cur].x, st.units[cur].y, st.units[cur].z)
		}
		cur = int(st.units[cur].nexthere)
	}
}

cm_detonate_on_approach_around :: proc(st: ^Init_State, moved_slot: int) {
	maxrange_approach := mv_max_detonate_approach_range(st)
	if maxrange_approach < 0 { return }
	ctx := CM_Approach_Ctx{moved_slot = moved_slot}
	cm_apply_to_area(st, st.units[moved_slot].x, st.units[moved_slot].y,
		maxrange_approach, cm_try_detonate_on_approach_cb, &ctx)
	maxrange := max(cm_detonate_urange_max(st), st.cm_max_t_detonate_effect_range) +
		maxrange_approach
	cm_reckon_damage_around(st, st.units[moved_slot].x, st.units[moved_slot].y,
		maxrange, moved_slot)
}
