package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M4 action pipeline: historical execute_action validation, result taxonomy,
// plan bookkeeping, action descriptions, and the headless command dispatcher.
// Check/do dispatch entries exist for all 24 actions; M4 owns none/disband and
// leaves the other action semantics to the milestones assigned in the kernel
// inventory while returning explicit results rather than silently succeeding.

action_find_unit_alive :: proc(st: ^Init_State, id: i32) -> int {
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.alive && u.id == id { return i }
	}
	return -1
}

action_side_controls_unit :: proc(st: ^Init_State, side_slot: int, unit_slot: int) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	u := &st.units[unit_slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	control := st.sides[side_slot].id
	uside := int(u.side)
	controls_side := side_slot == uside ||
		st.sides[uside].controlled_by_id == control
	if !controls_side { return false }
	// Historical check: the unit side must have the technology to use it.
	ut := int(u.utype)
	tech_to_use := i32(i_u_prop_int(st, ut, "tech-to-use"))
	if ut < len(st.sides[uside].tech) && st.sides[uside].tech[ut] < tech_to_use {
		return false
	}
	if i_u_prop_int(st, ut, "direct-control") != 0 ||
		int(st.sides[side_slot].self_unit) == unit_slot {
		return true
	}
	// Indirect-control ranges are probabilistic and belong with the full
	// side/control parity work; direct-control covers the common command path.
	return false
}

action_acp_indep :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	return i_u_prop_int(st, int(st.units[slot].utype), "acp-independent") != 0
}

action_type_can_have_enough_acp :: proc(st: ^Init_State, ut: int, acp: i32) -> bool {
	if i_u_prop_int(st, ut, "acp-independent") != 0 { return true }
	maxacp := i32(i_u_prop_int(st, ut, "acp-per-turn"))
	tmax := i32(i_u_prop_int(st, ut, "acp-per-turn-max"))
	if tmax >= 0 && tmax < maxacp { maxacp = tmax }
	umax := i32(i_u_prop_int(st, ut, "acp-max"))
	if umax >= 0 { maxacp = umax }
	minacp := i32(i_u_prop_int(st, ut, "acp-min"))
	freeacp := i32(i_u_prop_int(st, ut, "free-acp"))
	return maxacp + freeacp - acp >= minacp
}

action_can_have_enough_acp :: proc(st: ^Init_State, slot: int, acp: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	ut := int(st.units[slot].utype)
	if !action_type_can_have_enough_acp(st, ut, acp) {
		if acp < i_new_acp_for_turn(st, slot) { return true }
		return false
	}
	return true
}

action_has_enough_acp :: proc(st: ^Init_State, slot: int, acp: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	if action_acp_indep(st, slot) { return true }
	if acp == 0 { return true }
	u := &st.units[slot]
	if !u.act_present { return false }
	ut := int(u.utype)
	freeacp := i32(i_u_prop_int(st, ut, "free-acp"))
	acpmin := i32(i_u_prop_int(st, ut, "acp-min"))
	return (u.acp + freeacp - acp) >= acpmin
}

action_use_up_acp :: proc(st: ^Init_State, slot: int, acp: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	if !u.used || !u.alive || action_acp_indep(st, slot) || !u.act_present || acp <= 0 {
		return
	}
	newacp := u.acp - acp
	acpmin := i32(i_u_prop_int(st, ut, "acp-min"))
	if newacp < acpmin { newacp = acpmin }
	u.acp = newacp
}

Action_Arg_Data :: struct {
	args:  [MAX_ACTION_ARGS]i32,
	units: [MAX_ACTION_ARGS]int,
	aside: int,
}

action_validate_args :: proc(st: ^Init_State, action: Action_State) -> (data: Action_Arg_Data, ok: bool) {
	if action.kind < 0 || int(action.kind) >= len(gdl.ACTION_DEFS) { return data, false }
	argtypes := gdl.ACTION_DEFS[action.kind].argtypes
	n := len(argtypes)
	if n > MAX_ACTION_ARGS { return data, false }
	data.aside = -1
	for i := 0; i < MAX_ACTION_ARGS; i += 1 { data.units[i] = -1 }
	for i := 0; i < n; i += 1 {
		arg := action.args[i]
		switch argtypes[i] {
		case 'x', 'y':
			if argtypes[i] == 'x' && i + 1 < n && argtypes[i + 1] == 'y' {
				if !i_in_area(st, arg, action.args[i + 1]) { return data, false }
			}
			data.args[i] = arg
		case 'm':
			if arg != -1 && (arg < 0 || int(arg) >= len(st.materials.rows)) {
				return data, false
			}
			data.args[i] = arg
		case 'u':
			if arg < 0 || int(arg) >= len(st.units_def.rows) { return data, false }
			data.args[i] = arg
		case 't':
			if arg < 0 || int(arg) >= len(st.terrain.rows) { return data, false }
			data.args[i] = arg
		case 'd':
			if arg < 0 || int(arg) >= int(NUMDIRS) { return data, false }
			data.args[i] = arg
		case 'n', 'z':
			data.args[i] = arg
		case 'U':
			data.units[i] = action_find_unit_alive(st, arg)
			data.args[i] = arg
		case 'S':
			sidx := init_side_index_by_id(st, arg)
			if sidx < 0 { return data, false }
			data.aside = sidx
			data.args[i] = arg
		case:
			return data, false
		}
	}
	return data, true
}

action_check_disband :: proc(st: ^Init_State, actor_slot, actee_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) { return RESULT_ERROR }
	if !i_hu_in_play(st, actee_slot) { return RESULT_ERROR }
	ut := int(st.units[actee_slot].utype)
	acp := i32(i_u_prop_int(st, ut, "acp-to-disband"))
	if acp < 1 { return RESULT_CANNOT_DO }
	if i_u_prop_int(st, ut, "hp-per-disband") <= 0 { return RESULT_CANNOT_DO }
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	return RESULT_OK
}

action_check_change_side :: proc(st: ^Init_State, actor_slot, actee_slot, side_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) { return RESULT_ERROR }
	if !i_hu_in_play(st, actee_slot) { return RESULT_ERROR }
	if side_slot < 0 || side_slot >= len(st.sides) || !st.sides[side_slot].ingame {
		return RESULT_ERROR
	}
	if int(st.units[actee_slot].side) == side_slot { return RESULT_ERROR }
	if !i_unit_allowed_on_side(st, actee_slot, side_slot) { return RESULT_ERROR }
	ut := int(st.units[actee_slot].utype)
	acp := i32(i_u_prop_int(st, ut, "acp-to-change-side"))
	if acp < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	return RESULT_OK
}

// ---- Terrain editing actions (M14) ----

action_supply_len :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	nm := len(st.materials.rows)
	if len(st.units[slot].supply) < nm { resize(&st.units[slot].supply, nm) }
}

action_check_alter_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, t: i32,
) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, actee_slot) { return RESULT_ERROR }
	if !i_in_area(st, x, y) { return RESULT_ERROR }
	if t < 0 || int(t) >= len(st.terrain.rows) { return RESULT_ERROR }
	if !i_t_is_cell(st, int(t)) { return RESULT_ERROR }
	actee := &st.units[actee_slot]
	u2 := int(actee.utype)
	oldt := int(i_terrain_at(st, x, y))
	acpr := i32(itable_get(st, "acp-to-remove-terrain", u2, oldt))
	acpa := i32(itable_get(st, "acp-to-add-terrain", u2, int(t)))
	if acpr < 1 || acpa < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acpr + acpa) { return RESULT_CANNOT_DO }
	if i_distance(st, actee.x, actee.y, x, y) > i32(itable_get(st, "alter-terrain-range", u2, int(t))) {
		return RESULT_ERROR
	}
	if !action_has_enough_acp(st, actor_slot, acpr + acpa) { return RESULT_NO_ACP }
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		have := actee.supply[m]
		if have < i64(itable_get(st, "material-to-remove-terrain", u2, m)) {
			return RESULT_NO_MATERIAL
		}
		if have < i64(itable_get(st, "material-to-add-terrain", u2, m)) {
			return RESULT_NO_MATERIAL
		}
		need := i64(itable_get(st, "consumption-per-add-terrain", int(t), m)) -
			i64(itable_get(st, "material-per-remove-terrain", oldt, m))
		if have < need { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

action_do_alter_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, t: i32,
) -> i32 {
	actee := &st.units[actee_slot]
	u2 := int(actee.utype)
	oldt := int(i_terrain_at(st, x, y))
	cm_change_terrain_type(st, x, y, t)
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		amt := i32(itable_get(st, "material-per-remove-terrain", oldt, m)) -
			i32(itable_get(st, "consumption-per-add-terrain", int(t), m))
		space := i32(itable_get(st, "unit-storage-x", u2, m)) - i32(actee.supply[m])
		actee.supply[m] += i64(min(amt, space))
		excess := amt - space
		if excess > 0 {
			excess = min(excess, i32(actee.supply[m]))
			actee.supply[m] -= i64(excess)
			econ_distribute_material(st, actee_slot, m, excess)
		}
	}
	// Kernel do_alter_cell_action charges the actee's type values.
	acpr := i32(itable_get(st, "acp-to-remove-terrain", u2, oldt))
	acpa := i32(itable_get(st, "acp-to-add-terrain", u2, int(t)))
	action_use_up_acp(st, actor_slot, acpr + acpa)
	return RESULT_DONE
}

action_check_add_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, dir, t: i32,
) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, actee_slot) { return RESULT_ERROR }
	if !i_inside_area(st, x, y) { return RESULT_ERROR }
	if !i_between(0, dir, NUMDIRS - 1) { return RESULT_ERROR }
	if t < 0 || int(t) >= len(st.terrain.rows) { return RESULT_ERROR }
	if i_t_is_cell(st, int(t)) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	actee := &st.units[actee_slot]
	u2 := int(actee.utype)
	acp := i32(itable_get(st, "acp-to-add-terrain", u2, int(t)))
	if acp < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	if i_distance(st, actor.x, actor.y, x, y) > i32(itable_get(st, "alter-terrain-range", u2, int(t))) {
		return RESULT_TOO_FAR
	}
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	side_idx := int(actee.side)
	for m := 0; m < nm; m += 1 {
		have := actee.supply[m]
		if have < i64(itable_get(st, "material-to-add-terrain", u2, m)) {
			return RESULT_NO_MATERIAL
		}
		treas: i64 = 0
		if i_side_has_treasury(st, side_idx, m) &&
			itable_get(st, "takes-from-treasury", u2, m) != 0 {
			if side_idx >= 0 && side_idx < len(st.sides) && m < len(st.sides[side_idx].treasury) {
				treas = st.sides[side_idx].treasury[m]
			}
		}
		if have + treas < i64(itable_get(st, "consumption-per-add-terrain", int(t), m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

action_do_add_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, dir, t: i32,
) -> i32 {
	actor := &st.units[actor_slot]
	actee := &st.units[actee_slot]
	u := int(actor.utype)
	u2 := int(actee.utype)
	oldval: i32 = 0
	newval: i32 = 0
	sub := int(i_t_prop_int(st, int(t), "subtype"))
	switch sub {
	case 0:
	case 1:
		oldval = 1 if i_border_at(st, x, y, dir, int(t)) else 0
		newval = 1
		i_set_border_at(st, x, y, dir, int(t), true)
	case 2:
		oldval = 1 if i_connection_at(st, x, y, dir, int(t)) else 0
		newval = 1
		i_set_connection_at(st, x, y, dir, int(t), true)
	case 3:
		oldval = i_aux_at(st, x, y, int(t))
		// Historical argument order for the coating table lookup.
		cmax := i32(itable_get(st, "coating-depth-max", int(i_terrain_at(st, x, y)), int(t)))
		newval = min(oldval + dir, cmax)
		i_set_aux_at(st, x, y, int(t), newval)
	}
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	side_idx := int(actee.side)
	for m := 0; m < nm; m += 1 {
		amt := i64(itable_get(st, "consumption-per-add-terrain", int(t), m))
		have := actee.supply[m]
		if i_side_has_treasury(st, side_idx, m) &&
			itable_get(st, "takes-from-treasury", u2, m) != 0 &&
			amt > have {
			rem := amt - have
			actee.supply[m] = 0
			if side_idx >= 0 && side_idx < len(st.sides) && m < len(st.sides[side_idx].treasury) {
				st.sides[side_idx].treasury[m] -= rem
			}
		} else {
			actee.supply[m] -= amt
		}
	}
	acp := i32(itable_get(st, "acp-to-add-terrain", u, int(t)))
	if newval == oldval { acp = 1 }
	action_use_up_acp(st, actor_slot, acp)
	return RESULT_DONE
}

action_check_remove_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, dir, t: i32,
) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, actee_slot) { return RESULT_ERROR }
	if !i_inside_area(st, x, y) { return RESULT_ERROR }
	if !i_between(0, dir, NUMDIRS - 1) { return RESULT_ERROR }
	if t < 0 || int(t) >= len(st.terrain.rows) { return RESULT_ERROR }
	if i_t_is_cell(st, int(t)) { return RESULT_ERROR }
	actor := &st.units[actor_slot]
	actee := &st.units[actee_slot]
	u2 := int(actee.utype)
	acp := i32(itable_get(st, "acp-to-remove-terrain", u2, int(t)))
	if acp < 1 { return RESULT_CANNOT_DO }
	if !action_can_have_enough_acp(st, actor_slot, acp) { return RESULT_CANNOT_DO }
	if i_distance(st, actor.x, actor.y, x, y) > i32(itable_get(st, "alter-terrain-range", u2, int(t))) {
		return RESULT_TOO_FAR
	}
	if !action_has_enough_acp(st, actor_slot, acp) { return RESULT_NO_ACP }
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if actee.supply[m] < i64(itable_get(st, "material-to-remove-terrain", u2, m)) {
			return RESULT_NO_MATERIAL
		}
	}
	return RESULT_OK
}

action_do_remove_terrain :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	x, y, dir, t: i32,
) -> i32 {
	actor := &st.units[actor_slot]
	actee := &st.units[actee_slot]
	u := int(actor.utype)
	u2 := int(actee.utype)
	oldval: i32 = 0
	newval: i32 = 0
	sub := int(i_t_prop_int(st, int(t), "subtype"))
	switch sub {
	case 0:
	case 1:
		oldval = 1 if i_border_at(st, x, y, dir, int(t)) else 0
		newval = 0
		i_set_border_at(st, x, y, dir, int(t), false)
	case 2:
		oldval = 1 if i_connection_at(st, x, y, dir, int(t)) else 0
		newval = 0
		i_set_connection_at(st, x, y, dir, int(t), false)
	case 3:
		oldval = i_aux_at(st, x, y, int(t))
		newval = max(oldval - dir, 0)
		cmin := i32(itable_get(st, "coating-depth-min", int(i_terrain_at(st, x, y)), int(t)))
		if newval < cmin { newval = 0 }
		i_set_aux_at(st, x, y, int(t), newval)
	}
	action_supply_len(st, actee_slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		amt := i32(itable_get(st, "material-per-remove-terrain", int(t), m))
		space := i32(itable_get(st, "unit-storage-x", u2, m)) - i32(actee.supply[m])
		actee.supply[m] += i64(min(amt, space))
		excess := amt - space
		if excess > 0 {
			excess = min(excess, i32(actee.supply[m]))
			actee.supply[m] -= i64(excess)
			econ_distribute_material(st, actee_slot, m, excess)
		}
	}
	acp := i32(itable_get(st, "acp-to-remove-terrain", u, int(t)))
	if newval == oldval { acp = 1 }
	action_use_up_acp(st, actor_slot, acp)
	return RESULT_DONE
}

action_check_implemented :: proc(kind: i32) -> bool {
	#partial switch Action_Index(kind) {
	case .None, .Move, .Enter, .Attack, .Overrun, .Fire_At, .Fire_Into,
		.Capture, .Detonate, .Produce, .Extract, .Transfer, .Develop,
		.Tool_Up, .Create_In, .Create_At, .Build, .Repair, .Disband,
		.Change_Type, .Change_Side, .Alter_Terrain, .Add_Terrain,
		.Remove_Terrain:
		return true
	case:
		return false
	}
}

action_do_implemented :: proc(kind: i32) -> bool {
	#partial switch Action_Index(kind) {
	case .None, .Move, .Enter, .Attack, .Overrun, .Fire_At, .Fire_Into,
		.Capture, .Detonate, .Produce, .Extract, .Transfer, .Develop,
		.Tool_Up, .Create_In, .Create_At, .Build, .Repair, .Disband,
		.Change_Type, .Change_Side, .Alter_Terrain, .Add_Terrain,
		.Remove_Terrain:
		return true
	case:
		return false
	}
}

action_check_dispatch :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	action: Action_State,
	data: Action_Arg_Data,
) -> i32 {
	#partial switch Action_Index(action.kind) {
	case .None:
		return RESULT_DONE
	case .Move:
		return mv_check_move(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2])
	case .Enter:
		return mv_check_enter(st, actor_slot, actee_slot, data.units[0])
	case .Attack:
		return cm_check_attack_action(st, actor_slot, actee_slot, data.units[0], data.args[1])
	case .Overrun:
		return cm_check_overrun_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2], data.args[3])
	case .Fire_At:
		return cm_check_fire_at_action(st, actor_slot, actee_slot, data.units[0], data.args[1])
	case .Fire_Into:
		return cm_check_fire_into_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2], data.args[3])
	case .Capture:
		return cm_check_capture_action(st, actor_slot, actee_slot, data.units[0])
	case .Detonate:
		return cm_check_detonate_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2])
	case .Produce:
		return econ_check_produce_action(st, actor_slot, actee_slot, data.args[0], data.args[1])
	case .Extract:
		return econ_check_extract_action(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case .Transfer:
		return econ_check_transfer_action(st, actor_slot, actee_slot, data.units[2], data.args[0], data.args[1])
	case .Develop:
		return econ_check_develop_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Tool_Up:
		return econ_check_toolup_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Create_In:
		return econ_check_create_in_action(st, actor_slot, actee_slot, int(data.args[0]), data.units[1])
	case .Create_At:
		return econ_check_create_at_action(st, actor_slot, actee_slot, int(data.args[0]), data.args[1], data.args[2], data.args[3])
	case .Build:
		return econ_check_build_action(st, actor_slot, actee_slot, data.units[0])
	case .Repair:
		return econ_check_repair_action(st, actor_slot, actee_slot, data.units[0])
	case .Disband:
		return action_check_disband(st, actor_slot, actee_slot)
	case .Change_Type:
		return econ_check_change_type_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Change_Side:
		return action_check_change_side(st, actor_slot, actee_slot, data.aside)
	case .Alter_Terrain:
		return action_check_alter_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2])
	case .Add_Terrain:
		return action_check_add_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case .Remove_Terrain:
		return action_check_remove_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case:
		// Explicitly unimplemented until the owning milestone installs the
		// check/do treatment; never report success without executing effects.
		return RESULT_ERROR
	}
}

action_do_dispatch :: proc(
	st: ^Init_State,
	actor_slot, actee_slot: int,
	action: Action_State,
	data: Action_Arg_Data,
) -> i32 {
	#partial switch Action_Index(action.kind) {
	case .None:
		return RESULT_DONE
	case .Move:
		return mv_do_move(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2])
	case .Enter:
		return mv_do_enter(st, actor_slot, actee_slot, data.units[0])
	case .Attack:
		return cm_do_attack_action(st, actor_slot, actee_slot, data.units[0], data.args[1])
	case .Overrun:
		return cm_do_overrun_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2], data.args[3])
	case .Fire_At:
		return cm_do_fire_at_action(st, actor_slot, actee_slot, data.units[0], data.args[1])
	case .Fire_Into:
		return cm_do_fire_into_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2], data.args[3])
	case .Capture:
		return cm_do_capture_action(st, actor_slot, actee_slot, data.units[0])
	case .Detonate:
		return cm_do_detonate_action(st, actor_slot, actee_slot,
			data.args[0], data.args[1], data.args[2])
	case .Produce:
		return econ_do_produce_action(st, actor_slot, actee_slot, data.args[0], data.args[1])
	case .Extract:
		return econ_do_extract_action(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case .Transfer:
		return econ_do_transfer_action(st, actor_slot, actee_slot, data.units[2], data.args[0], data.args[1])
	case .Develop:
		return econ_do_develop_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Tool_Up:
		return econ_do_toolup_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Create_In:
		return econ_do_create_in_action(st, actor_slot, actee_slot, int(data.args[0]), data.units[1])
	case .Create_At:
		return econ_do_create_at_action(st, actor_slot, actee_slot, int(data.args[0]), data.args[1], data.args[2], data.args[3])
	case .Build:
		return econ_do_build_action(st, actor_slot, actee_slot, data.units[0])
	case .Repair:
		return econ_do_repair_action(st, actor_slot, actee_slot, data.units[0])
	case .Disband:
		return econ_do_disband_action(st, actor_slot, actee_slot)
	case .Change_Type:
		return econ_do_change_type_action(st, actor_slot, actee_slot, int(data.args[0]))
	case .Change_Side:
		return econ_do_change_side_action(st, actor_slot, actee_slot, data.aside)
	case .Alter_Terrain:
		return action_do_alter_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2])
	case .Add_Terrain:
		return action_do_add_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case .Remove_Terrain:
		return action_do_remove_terrain(st, actor_slot, actee_slot, data.args[0], data.args[1], data.args[2], data.args[3])
	case:
		return RESULT_ERROR
	}
}

action_framework_check :: proc(
	st: ^Init_State,
	actor_slot: int,
	action: Action_State,
) -> (rslt: i32, actee_slot: int, data: Action_Arg_Data, ok: bool) {
	actee_slot = -1
	if actor_slot < 0 || actor_slot >= len(st.units) { return RESULT_ERROR, -1, data, false }
	if action.kind < 0 || int(action.kind) >= len(gdl.ACTION_DEFS) {
		return RESULT_ERROR, -1, data, false
	}
	u := &st.units[actor_slot]
	ut := int(u.utype)
	if !u.used || !u.alive || !u.act_present { return RESULT_ERROR, -1, data, false }
	acpmin := i32(i_u_prop_int(st, ut, "acp-min"))
	if u.acp < acpmin { return RESULT_ERROR, -1, data, false }
	si := int(u.side)
	if si < 0 || si >= len(st.sides) { return RESULT_ERROR, -1, data, false }
	if ut >= len(st.sides[si].could_act_with) || st.sides[si].could_act_with[ut] == 0 {
		return RESULT_CANNOT_DO, -1, data, false
	}
	data, ok = action_validate_args(st, action)
	if !ok { return RESULT_ERROR, -1, data, false }
	if action.actee == 0 {
		actee_slot = actor_slot
	} else {
		actee_slot = action_find_unit_alive(st, action.actee)
	}
	if actee_slot < 0 { return RESULT_ERROR, -1, data, false }
	rslt = action_check_dispatch(st, actor_slot, actee_slot, action, data)
	return rslt, actee_slot, data, true
}

action_check_raw :: proc(st: ^Init_State, actor_slot: int, action: Action_State) -> i32 {
	rslt, _, _, _ := action_framework_check(st, actor_slot, action)
	return rslt
}

action_execute :: proc(st: ^Init_State, actor_slot: int, action: Action_State) -> i32 {
	rslt, actee_slot, data, ok := action_framework_check(st, actor_slot, action)
	if !ok { return rslt }
	u := &st.units[actor_slot]
	if rslt != RESULT_OK {
		if u.plan_present {
			u.plan_lastaction = action
			u.plan_lastresult = rslt
		}
		return rslt
	}
	rslt = action_do_dispatch(st, actor_slot, actee_slot, action, data)
	u = &st.units[actor_slot]
	if u.plan_present && u.act_present {
		u.plan_lastaction = action
		u.plan_lastresult = rslt
	}
	sc_check_post_action_scores(st)
	return rslt
}

action_query :: proc(st: ^Init_State, actor_slot: int, action: Action_State) -> Action_Query {
	q := Action_Query{action = action}
	q.check_implemented = action_check_implemented(action.kind)
	q.do_implemented = action_do_implemented(action.kind)
	q.result = action_check_raw(st, actor_slot, action)
	return q
}

// ---- Historical descriptions for canonical action result lines ----

action_shortest_type_name :: proc(st: ^Init_State, ut: int) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if ut >= 0 && int(ut) < len(st.units_def.rows) {
		ch := i_u_prop_str(st, ut, "char")
		if len(ch) > 0 {
			strings.write_byte(&b, ch[0])
			return strings.clone(strings.to_string(b))
		}
		name := st.units_def.rows[ut].name
		// Historical shortest_unique_name effectively truncates to the
		// first byte of the type name when no explicit char is set.
		if len(name) > 0 {
			strings.write_byte(&b, name[0])
		}
	}
	return strings.clone(strings.to_string(b))
}

action_unit_desig :: proc(st: ^Init_State, slot: int) -> string {
	if slot < 0 || slot >= len(st.units) { return strings.clone("no unit") }
	u := &st.units[slot]
	if u.id == -1 {
		sid := i32(0)
		if int(u.side) >= 0 && int(u.side) < len(st.sides) {
			sid = st.sides[u.side].id
		}
		return fmt.aprintf("s%d head", sid)
	}
	ut := int(u.utype)
	if ut < 0 || int(ut) >= len(st.units_def.rows) { return strings.clone("!garbage unit!") }
	short := action_shortest_type_name(st, ut)
	defer delete(short)
	sid := i32(0)
	if int(u.side) >= 0 && int(u.side) < len(st.sides) { sid = st.sides[u.side].id }
	if u.z != 0 {
		if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
			return fmt.aprintf("s%d %s %d (%d,%d,%d,in%d)", sid, short, u.id,
				u.x, u.y, u.z, st.units[u.transport_id].id)
		}
		return fmt.aprintf("s%d %s %d (%d,%d,%d)", sid, short, u.id, u.x, u.y, u.z)
	}
	if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
		return fmt.aprintf("s%d %s %d (%d,%d,in%d)", sid, short, u.id,
			u.x, u.y, st.units[u.transport_id].id)
	}
	return fmt.aprintf("s%d %s %d (%d,%d)", sid, short, u.id, u.x, u.y)
}

action_desig :: proc(st: ^Init_State, action: Action_State) -> string {
	if action.kind < 0 || int(action.kind) >= len(gdl.ACTION_DEFS) {
		return strings.clone("?null action?")
	}
	if Action_Index(action.kind) == .None { return strings.clone("[]") }
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_byte(&b, '[')
	strings.write_string(&b, gdl.ACTION_DEFS[action.kind].name)
	argtypes := gdl.ACTION_DEFS[action.kind].argtypes
	for i := 0; i < len(argtypes); i += 1 {
		if argtypes[i] == 'U' {
			strings.write_string(&b, " \"")
			slot := action_find_unit_alive(st, action.args[i])
			ud := action_unit_desig(st, slot)
			strings.write_string(&b, ud)
			delete(ud)
			strings.write_byte(&b, '"')
		} else {
			fmt.sbprintf(&b, " %d", action.args[i])
		}
	}
	if action.actee != 0 { fmt.sbprintf(&b, " (#%d)", action.actee) }
	strings.write_byte(&b, ']')
	return strings.clone(strings.to_string(b))
}

action_result_prefix_pre :: proc(st: ^Init_State, actor_slot: int, action: Action_State) -> string {
	ud := action_unit_desig(st, actor_slot)
	defer delete(ud)
	ad := action_desig(st, action)
	defer delete(ad)
	return fmt.aprintf("%s tries %s", ud, ad)
}

action_result_line :: proc(st: ^Init_State, actor_slot: int, action: Action_State, result: i32) -> string {
	prefix := action_result_prefix_pre(st, actor_slot, action)
	defer delete(prefix)
	return fmt.aprintf("%s - %s", prefix, action_result_name(result))
}

// ---- Headless command dispatcher ----

command_reject :: proc(reason: Reject_Reason, out: ^Command_Outcome) -> Command_Outcome {
	out.status = .Rejected
	out.reason = reason
	return out^
}

command_validate_actor_side :: proc(
	st: ^Init_State,
	cmd: ^Command_State,
	out: ^Command_Outcome,
) -> (actor_slot: int, ok: bool) {
	actor_slot = -1
	if cmd.unit_id < 0 {
		out^ = command_reject(.NoActor, out)
		return -1, false
	}
	actor_slot = action_find_unit_alive(st, cmd.unit_id)
	if actor_slot < 0 {
		out^ = command_reject(.UnknownUnit, out)
		return -1, false
	}
	if cmd.side_id >= 0 {
		sidx := init_side_index_by_id(st, cmd.side_id)
		if sidx < 0 {
			out^ = command_reject(.UnknownSide, out)
			return -1, false
		}
		if st.sides[sidx].finished_turn && st.sides[sidx].finished_by_user {
			out^ = command_reject(.OutOfTurn, out)
			return -1, false
		}
		if !action_side_controls_unit(st, sidx, actor_slot) {
			out^ = command_reject(.ForeignUnit, out)
			return -1, false
		}
	} else {
		si := int(st.units[actor_slot].side)
		if si < 0 || si >= len(st.sides) {
			out^ = command_reject(.OutOfTurn, out)
			return -1, false
		}
		if st.sides[si].finished_turn && st.sides[si].finished_by_user {
			out^ = command_reject(.OutOfTurn, out)
			return -1, false
		}
	}
	return actor_slot, true
}

mv_command_dir_index :: proc(name: string) -> i32 {
	switch name {
	case "northeast": return 0
	case "east":      return 1
	case "southeast": return 2
	case "southwest": return 3
	case "west":      return 4
	case "northwest": return 5
	case "north":     return 0
	case "south":     return 3
	}
	return -1
}

mv_embarkation_unit_for :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	cur := i_stack_at(st, u.x, u.y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		t := cur
		if t != int(u.transport_id) && action_check_valid(mv_check_enter(st, slot, slot, t)) {
			return t
		}
		occ := int(st.units[t].occupant)
		for occ >= 0 && occ < len(st.units) {
			onext := int(st.units[occ].nexthere)
			if occ != int(u.transport_id) && action_check_valid(mv_check_enter(st, slot, slot, occ)) {
				return occ
			}
			occ = onext
		}
		cur = next
	}
	return -1
}

command_execute :: proc(st: ^Init_State, cmd: ^Command_State) -> Command_Outcome {
	out := Command_Outcome{status = .Rejected, reason = .None}
	// Validate that only known envelope kinds reach dispatch.
	if cmd.verb_kind == .Action {
		actor_slot, ok := command_validate_actor_side(st, cmd, &out)
		if !ok { return out }
		kind := cmd.verb_index
		if kind < 0 || int(kind) >= len(gdl.ACTION_DEFS) {
			return command_reject(.UnknownAction, &out)
		}
		required := len(gdl.ACTION_DEFS[kind].argtypes)
		if int(cmd.arg_count) < required {
			return command_reject(.InvalidArgs, &out)
		}
		action := Action_State{kind = kind}
		for i := 0; i < required && i < MAX_ACTION_ARGS; i += 1 {
			action.args[i] = cmd.args[i]
		}
		au := &st.units[actor_slot]
		out.actor_pre_valid = true
		out.actor_pre_x = au.x
		out.actor_pre_y = au.y
		out.actor_pre_z = au.z
		out.actor_pre_transport_id = au.transport_id
		out.actor_pre_utype = au.utype
		out.actor_pre_side = au.side
		// Historical skelconq formats both actor and action descriptions
		// before execute_action mutates/deletes any referenced units.
		prefix := action_result_prefix_pre(st, actor_slot, action)
		n := min(len(prefix), len(out.pre_action_text))
		copy(out.pre_action_text[:], prefix[:n])
		out.pre_action_len = n
		out.pre_action_valid = true
		delete(prefix)
		rslt := action_execute(st, actor_slot, action)
		out.action = action
		out.result_code = rslt
		out.has_action_line = true
		out.actor_id = st.units[actor_slot].id
		if action_result_success(rslt) {
			out.status = .Accepted
		} else {
			out.status = .Rejected
			out.reason = .ActionResultRejected
		}
		return out
	}
	if cmd.verb_kind == .Task {
		actor_slot, ok := command_validate_actor_side(st, cmd, &out)
		if !ok { return out }
		kind := cmd.verb_index
		if kind < 0 || int(kind) >= len(gdl.TASK_DEFS) {
			return command_reject(.UnknownTask, &out)
		}
		if !st.units[actor_slot].plan_present {
			return command_reject(.NoPlan, &out)
		}
		t := Task_State{kind = kind}
		argc := len(gdl.TASK_DEFS[kind].argtypes)
		for i := 0; i < argc && i < MAX_TASK_ARGS; i += 1 {
			t.args[i] = cmd.args[i]
		}
		ph_add_task(st, actor_slot, ADD_TO_AGENDA_AS_LIFO, t)
		out.status = .Accepted
		return out
	}
	if cmd.verb_kind == .Builtin {
		switch cmd.name {
		case "fin":
			sidx := -1
			if cmd.side_id >= 0 {
				sidx = init_side_index_by_id(st, cmd.side_id)
			} else if cmd.unit_id >= 0 {
				us := action_find_unit_alive(st, cmd.unit_id)
				if us >= 0 { sidx = int(st.units[us].side) }
			} else {
				for si := 0; si < len(st.sides); si += 1 {
					if st.sides[si].id > 0 && st.sides[si].ingame {
						sidx = si
						break
					}
				}
			}
			if sidx < 0 || sidx >= len(st.sides) {
				return command_reject(.UnknownSide, &out)
			}
			if st.sides[sidx].finished_turn {
				return command_reject(.OutOfTurn, &out)
			}
			// Historical skelconq `fin` ignores any unit argument; dead or
			// missing units must not prevent finishing a live side.
			sc_finish_turn(st, sidx)
			st.sides[sidx].finished_by_user = true
			out.status = .Accepted
			return out
		case "finall":
			for si := 0; si < len(st.sides); si += 1 {
				sc_finish_turn(st, si)
				if st.sides[si].id > 0 {
					st.sides[si].finished_by_user = true
				}
			}
			out.status = .Accepted
			return out
		case "save", "quit":
			out.status = .Accepted
			return out
		case "units", "sides", "actors", "cells":
			out.status = .Accepted
			return out
		case "eval":
			// Minimal historical `eval` form support for `(set NAME VALUE)`
			// scalar global changes used by headless scripted setups.
			parsed := gdl.parse_source("eval", cmd.raw_args)
			defer gdl.parsed_source_destroy(&parsed)
			if len(parsed.diagnostics) == 0 && len(parsed.exprs) == 1 &&
				parsed.exprs[0].kind == .List {
				items := parsed.exprs[0].items
				if len(items) >= 3 && items[0].kind == .Atom &&
					items[0].atom.kind == .Symbol && items[0].atom.text == "set" &&
					items[1].kind == .Atom && items[1].atom.kind == .Symbol {
					name := items[1].atom.text
					val := items[2]
					if val.kind == .Atom {
						#partial switch val.atom.kind {
						case .Number:
							st.globals.ints[strings.clone(name)] = val.atom.number
							out.status = .Accepted
							return out
						case .String:
							st.globals.strs[strings.clone(name)] = strings.clone(val.atom.text)
							out.status = .Accepted
							return out
						case .Symbol:
							if val.atom.text == "true" {
								st.globals.ints[strings.clone(name)] = 1
							} else if val.atom.text == "false" || val.atom.text == "nil" {
								st.globals.ints[strings.clone(name)] = 0
							} else {
								ev := init_eval_symbol(st, val.atom.text)
								init_globals_set_lisp(st, strings.clone(name), ev)
							}
							out.status = .Accepted
							return out
						case:
						}
					}
				}
			}
			out.status = .Accepted
			return out
		}
		out.status = .Unsupported
		out.reason = .Unsupported
		return out
	}
	// Named commands.
	if cmd.name == "if" {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		if st.endofgame { return command_reject(.GameOver, &out) }
		if !m9_parse_text_standing_order(st, side_slot, cmd.raw_args) {
			return command_reject(.InvalidArgs, &out)
		}
		out.status = .Accepted
		return out
	}
	if cmd.class == .UI_Only || cmd.class == .System_Only ||
		cmd.class == .Debug_Only || cmd.class == .Design_Only {
		out.status = .ClassifiedOnly
		out.reason = .ClassifiedOnly
		return out
	}
	if cmd.name == "run" {
		if st.endofgame { return command_reject(.GameOver, &out) }
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		turns: i64 = 0
		if len(spec) > 0 {
			if n, ok := parse_i32_token(spec); ok { turns = i64(n) }
		} else if cmd.prefix > 0 {
			turns = i64(cmd.prefix)
		}
		if turns < 0 { turns = 0 }
		if turns > 0 { st.sides[side_slot].autofinish = true }
		out.status = .Accepted
		return out
	}
	if cmd.name == "rate" {
		out.status = .Accepted
		return out
	}
	if cmd.name == "c-rate" {
		if st.endofgame { return command_reject(.GameOver, &out) }
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		m1 := -1
		for a := 0; a < len(st.materials.rows) && m1 < 0; a += 1 {
			for b := 0; b < len(st.materials.rows); b += 1 {
				if itable_get(st, "conversion", a, b) > 0 { m1 = a; break }
			}
		}
		if m1 >= 0 && len(st.sides[side_slot].c_rates) > 0 {
			pos := 0
			spec := strings.trim_space(cmd.raw_args)
			for b := 0; b < len(st.materials.rows); b += 1 {
				if itable_get(st, "conversion", m1, b) <= 0 { continue }
				for pos < len(spec) && (spec[pos] == ' ' || spec[pos] == '\t') { pos += 1 }
				start := pos
				if pos < len(spec) && (spec[pos] == '-' || spec[pos] == '+') { pos += 1 }
				digits := pos
				for pos < len(spec) && spec[pos] >= '0' && spec[pos] <= '9' { pos += 1 }
				if pos == digits { break }
				if n, ok := parse_i32_token(spec[start:pos]); ok && b < len(st.sides[side_slot].c_rates) {
					st.sides[side_slot].c_rates[b] = n
				}
			}
		}
		out.status = .Accepted
		return out
	}
	if cmd.name == "replan" {
		if st.endofgame { return command_reject(.GameOver, &out) }
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		for ui := 0; ui < len(st.units); ui += 1 {
			u := &st.units[ui]
			if !u.used || !u.plan_present || !i_hu_in_play(st, ui) { continue }
			if int(u.side) != side_slot { continue }
			ph_force_replan(st, ui)
		}
		out.status = .Accepted
		return out
	}
	switch cmd.name {
	case "reserve", "sleep", "wake", "wakeall", "auto", "clear-plan",
		"delay", "idle", "return", "collect", "formation", "name",
		"northeast", "east", "southeast", "southwest", "west", "northwest",
		"north", "south", "northeast-multiple", "east-multiple", "southeast-multiple",
		"southwest-multiple", "west-multiple", "northwest-multiple",
		"move-to", "embark", "disembark":
		actor_slot, ok := command_validate_actor_side(st, cmd, &out)
		if !ok { return out }
		u := &st.units[actor_slot]
		switch cmd.name {
		case "reserve":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			ph_set_unit_reserve(st, actor_slot, true, false)
		case "sleep":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			ph_set_unit_asleep(st, actor_slot, true, false)
		case "wake":
			ph_wake_unit(st, actor_slot, false)
			if cmd.prefix >= 0 {
				if int(u.side) >= 0 && int(u.side) < len(st.sides) {
					ph_wake_area(st, int(u.side), u.x, u.y, cmd.prefix, false)
				}
			}
		case "wakeall":
			ph_wake_unit(st, actor_slot, true)
			if cmd.prefix >= 0 {
				if int(u.side) >= 0 && int(u.side) < len(st.sides) {
					ph_wake_area(st, int(u.side), u.x, u.y, cmd.prefix, true)
				}
			}
		case "auto":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			newval := !u.plan_aicontrol
			if cmd.prefix == 0 { newval = false }
			if cmd.prefix > 0 { newval = true }
			ph_set_unit_ai_control(st, actor_slot, newval, false)
			ph_force_replan(st, actor_slot)
		case "clear-plan":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			ph_set_unit_plan_type(st, actor_slot, PLAN_NONE_INDEX)
		case "delay":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			ph_delay_unit(st, actor_slot, true)
		case "idle":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			n := cmd.prefix
			if n < 0 { n = 9999 }
			t := Task_State{kind = i32(Task_Index.Sentry)}
			t.args[0] = n
			ph_add_task(st, actor_slot, CLEAR_AGENDA, t)
		case "return":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			t := Task_State{kind = i32(Task_Index.Resupply)}
			t.args[0] = -1
			ph_add_task(st, actor_slot, CLEAR_AGENDA, t)
		case "collect":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			fields := strings.fields(cmd.raw_args)
			defer delete(fields)
			if len(fields) != 3 {
				out.status = .Unsupported
				out.reason = .Unsupported
				return out
			}
			m, mok := parse_i32_token(fields[0])
			x, xok := parse_i32_token(fields[1])
			y, yok := parse_i32_token(fields[2])
			if !mok || !xok || !yok || m < 0 || int(m) >= len(st.materials.rows) {
				return command_reject(.InvalidArgs, &out)
			}
			t := Task_State{kind = i32(Task_Index.Collect)}
			t.args[0] = m; t.args[1] = x; t.args[2] = y
			ph_add_task(st, actor_slot, CLEAR_AGENDA, t)
		case "formation":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			fields := strings.fields(cmd.raw_args)
			defer delete(fields)
			if len(fields) == 0 {
				m9_set_formation(st, actor_slot, -1, 0, 0, 0, 0)
				out.status = .Accepted
				return out
			}
			tok0 := m9_trim_quotes(fields[0])
			if tok0 == "none" || tok0 == "clear" || tok0 == "nil" {
				m9_set_formation(st, actor_slot, -1, 0, 0, 0, 0)
				out.status = .Accepted
				return out
			}
			leader_id, lok := parse_i32_token(tok0)
			if !lok { return command_reject(.InvalidArgs, &out) }
			ls := action_find_unit_alive(st, leader_id)
			if ls < 0 { return command_reject(.ActionResultRejected, &out) }
			dx: i32 = 0; dy: i32 = 0; dist: i32 = 1; flex: i32 = 1
			if len(fields) >= 5 {
				xv, xok := parse_i32_token(m9_trim_quotes(fields[1]))
				yv, yok := parse_i32_token(m9_trim_quotes(fields[2]))
				dv, dok := parse_i32_token(m9_trim_quotes(fields[3]))
				fv, fok := parse_i32_token(m9_trim_quotes(fields[4]))
				if !xok || !yok || !dok || !fok { return command_reject(.InvalidArgs, &out) }
				dx = xv; dy = yv; dist = dv; flex = fv
			} else if len(fields) == 2 {
				dv, dok := parse_i32_token(m9_trim_quotes(fields[1]))
				if !dok { return command_reject(.InvalidArgs, &out) }
				dx = st.units[actor_slot].x - st.units[ls].x
				dy = st.units[actor_slot].y - st.units[ls].y
				dist = dv
			} else {
				dx = st.units[actor_slot].x - st.units[ls].x
				dy = st.units[actor_slot].y - st.units[ls].y
			}
			m9_set_formation(st, actor_slot, ls, dx, dy, dist, flex)
			out.status = .Accepted
			return out
		case "name":
			nm := strings.trim_space(cmd.raw_args)
			nm = m9_trim_quotes(nm)
			if !m9_set_unit_name(st, actor_slot, nm) {
				return command_reject(.ActionResultRejected, &out)
			}
			out.status = .Accepted
			return out
		case "northeast", "east", "southeast", "southwest", "west", "northwest",
			"north", "south", "northeast-multiple", "east-multiple", "southeast-multiple",
			"southwest-multiple", "west-multiple", "northwest-multiple":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			dir := mv_command_dir_index(cmd.name)
			if dir < 0 { return command_reject(.Unsupported, &out) }
			count := cmd.prefix
			if count < 0 {
				if strings.has_suffix(cmd.name, "-multiple") { count = 9999 } else { count = 1 }
			}
			t := Task_State{kind = i32(Task_Index.Move_Dir)}
			t.args[0] = dir; t.args[1] = count
			ph_add_task(st, actor_slot, CLEAR_AGENDA, t)
		case "move-to":
			if !u.plan_present { return command_reject(.NoPlan, &out) }
			fields := strings.fields(cmd.raw_args)
			defer delete(fields)
			if len(fields) < 2 { return command_reject(.InvalidArgs, &out) }
			x, xok := parse_i32_token(fields[0])
			y, yok := parse_i32_token(fields[1])
			if !xok || !yok || !i_in_area(st, x, y) { return command_reject(.InvalidArgs, &out) }
			dist: i32 = 0
			if len(fields) >= 3 {
				d, dok := parse_i32_token(fields[2])
				if !dok { return command_reject(.InvalidArgs, &out) }
				dist = d
			}
			t := Task_State{kind = i32(Task_Index.Move_To)}
			t.args[0] = x; t.args[1] = y; t.args[2] = 0; t.args[3] = dist; t.args[4] = MV_EITHERWAY
			ph_add_task(st, actor_slot, CLEAR_AGENDA, t)
		case "embark":
			transport := mv_embarkation_unit_for(st, actor_slot)
			if transport < 0 { return command_reject(.ActionResultRejected, &out) }
			if !mv_action_prep_enter(st, actor_slot, actor_slot, transport) {
				return command_reject(.NoActor, &out)
			}
		case "disembark":
			tr := int(u.transport_id)
			if tr < 0 { return command_reject(.ActionResultRejected, &out) }
			parent := int(st.units[tr].transport_id)
			if parent >= 0 && mv_can_occupy_transport(st, int(u.utype), parent) {
				if !mv_action_prep_enter(st, actor_slot, actor_slot, parent) {
					return command_reject(.NoActor, &out)
				}
			} else if i_type_can_occupy_cell(st, int(u.utype), u.x, u.y) {
				if !mv_action_prep_move(st, actor_slot, actor_slot, u.x, u.y, u.z) {
					return command_reject(.NoActor, &out)
				}
			} else {
				return command_reject(.ActionResultRejected, &out)
			}
		}
		out.status = .Accepted
		return out
	case "doctrine": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		if strings.has_prefix(spec, "set ") {
			if !m9_set_doctrine_spec(st, side_slot, strings.trim_space(spec[4:])) {
				return command_reject(.InvalidArgs, &out)
			}
		}
		out.status = .Accepted
		return out
	}
	case "trust", "distrust": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		if len(spec) == 0 { out.status = .Accepted; return out }
		side2 := m9_find_side_spec(st, spec)
		if side2 < 0 { return command_reject(.UnknownSide, &out) }
		if side2 == side_slot { return command_reject(.InvalidArgs, &out) }
		val: i32 = 1 if cmd.name == "trust" else 0
		if !m9_set_trust(st, side_slot, side2, val) {
			return command_reject(.InvalidArgs, &out)
		}
		out.status = .Accepted
		return out
	}
	case "submit": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		if st.sides[side_slot].controlled_by >= 0 {
			return command_reject(.InvalidArgs, &out)
		}
		spec := strings.trim_space(cmd.raw_args)
		if len(spec) == 0 { return command_reject(.InvalidArgs, &out) }
		side2 := m9_find_side_spec(st, spec)
		if side2 < 0 { return command_reject(.UnknownSide, &out) }
		if side2 == side_slot { return command_reject(.InvalidArgs, &out) }
		if !m9_set_controlled_by(st, side_slot, side2, true) {
			return command_reject(.InvalidArgs, &out)
		}
		out.status = .Accepted
		return out
	}
	case "release": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		if len(spec) == 0 { return command_reject(.InvalidArgs, &out) }
		side2 := m9_find_side_spec(st, spec)
		if side2 < 0 { return command_reject(.UnknownSide, &out) }
		if side2 == side_slot { return command_reject(.InvalidArgs, &out) }
		ctrl_id := st.sides[side_slot].id
		if st.sides[side2].controlled_by != ctrl_id && st.sides[side2].controlled_by_id != ctrl_id {
			return command_reject(.InvalidArgs, &out)
		}
		if !m9_set_controlled_by(st, side2, side_slot, false) {
			return command_reject(.InvalidArgs, &out)
		}
		out.status = .Accepted
		return out
	}
	case "draw": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		val := cmd.prefix != 0
		if cmd.prefix < 0 { val = true }
		_ = m9_set_willing_to_draw(st, side_slot, val)
		out.status = .Accepted
		return out
	}
	case "resign": {
		if st.endofgame { return command_reject(.GameOver, &out) }
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		if !st.sides[side_slot].ingame { return command_reject(.InvalidArgs, &out) }
		// Historical resign_game: notify observers then side_loses.
		m9_notify_all_of_resignation(st, side_slot, -1)
		sc_side_loses(st, side_slot, -1, -1)
		out.status = .Accepted
		return out
	}
	case "ai": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		token := spec
		for i := 0; i < len(spec); i += 1 {
			if spec[i] == ' ' || spec[i] == '\t' {
				token = spec[:i]
				break
			}
		}
		if token == "help" || token == "?" { out.status = .Accepted; return out }
		if token == "+" {
			st.sides[side_slot].ai_may_resign = true
			m9_notify_side(st, side_slot, "AI may decide to draw or resign.")
			out.status = .Accepted
			return out
		}
		if token == "-" {
			st.sides[side_slot].ai_may_resign = false
			m9_notify_side(st, side_slot, "AI may only recommend whether to draw or resign.")
			out.status = .Accepted
			return out
		}
		pid := st.sides[side_slot].player_id
		pidx := i_find_player_index(st, pid)
		if pidx < 0 { return command_reject(.InvalidArgs, &out) }
		pl := &st.players[pidx]
		ai_name := token
		if len(ai_name) == 0 {
			if len(pl.aitypename) > 0 { ai_name = "" } else { ai_name = "mplayer" }
		} else if ai_name == "none" {
			ai_name = ""
		}
		if len(ai_name) > 0 {
			msg := fmt.aprintf("Want to have AI %s running this side.", ai_name)
			m9_notify_side(st, side_slot, msg)
			delete(msg)
		} else {
			m9_notify_side(st, side_slot, "Want to have no AI running this side.")
		}
		ai_set_side_ai(st, side_slot, ai_name)
		out.status = .Accepted
		return out
	}
	case "research": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		if len(spec) == 0 { out.status = .Accepted; return out }
		if len(st.advances.rows) == 0 { return command_reject(.InvalidArgs, &out) }
		if init_globals_get_int(st, "side-can-research") == 0 {
			return command_reject(.InvalidArgs, &out)
		}
		if spec == "nothing" {
			m9_set_research_topic(st, side_slot, -1)
			out.status = .Accepted
			return out
		}
		found := -1
		ambiguous := false
		for r, ai in st.advances.rows {
			if strings.contains(r.name, spec) {
				if found >= 0 { ambiguous = true; break }
				found = ai
			}
		}
		if found < 0 || ambiguous { return command_reject(.InvalidArgs, &out) }
		m9_set_research_topic(st, side_slot, i32(found))
		out.status = .Accepted
		return out
	}
	case "agreement-draft": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		title := m9_trim_quotes(strings.trim_space(cmd.raw_args))
		_ = m9_agreement_create(st, side_slot, title)
		out.status = .Accepted
		return out
	}
	case "agreement-drafter", "agreement-proposer", "agreement-signer": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		fields := strings.fields(cmd.raw_args)
		defer delete(fields)
		if len(fields) == 0 { return command_reject(.InvalidArgs, &out) }
		aid, aok := parse_i32_token(m9_trim_quotes(fields[0]))
		if !aok { return command_reject(.InvalidArgs, &out) }
		ai := m9_agreement_find(st, aid)
		if ai < 0 { return command_reject(.ActionResultRejected, &out) }
		target := side_slot
		if len(fields) > 1 {
			target = m9_find_side_spec(st, strings.join(fields[1:], " "))
			if target < 0 { return command_reject(.UnknownSide, &out) }
		}
		which := 0
		if cmd.name == "agreement-proposer" { which = 1 }
		if cmd.name == "agreement-signer" { which = 2 }
		if !m9_agreement_add_mask(st, ai, target, which) {
			return command_reject(.InvalidArgs, &out)
		}
		out.status = .Accepted
		return out
	}
	case "agreement-propose", "agreement-sign": {
		side_slot := m9_side_slot_for_command(st, cmd.side_id, cmd.unit_id)
		if side_slot < 0 { return command_reject(.UnknownSide, &out) }
		spec := strings.trim_space(cmd.raw_args)
		aid, aok := parse_i32_token(m9_trim_quotes(spec))
		if !aok { return command_reject(.InvalidArgs, &out) }
		ai := m9_agreement_find(st, aid)
		if ai < 0 { return command_reject(.ActionResultRejected, &out) }
		ok := (m9_agreement_propose(st, ai, side_slot) if cmd.name == "agreement-propose" else m9_agreement_sign(st, ai, side_slot))
		if !ok { return command_reject(.InvalidArgs, &out) }
		out.status = .Accepted
		return out
	}
	case "agreement-term": {
		spec := strings.trim_space(cmd.raw_args)
		sp := strings.index_byte(spec, ' ')
		if sp <= 0 { return command_reject(.InvalidArgs, &out) }
		aid, aok := parse_i32_token(m9_trim_quotes(spec[:sp]))
		if !aok { return command_reject(.InvalidArgs, &out) }
		ai := m9_agreement_find(st, aid)
		if ai < 0 { return command_reject(.ActionResultRejected, &out) }
		term := strings.trim_space(spec[sp + 1:])
		if !m9_agreement_term(st, ai, term) { return command_reject(.InvalidArgs, &out) }
		out.status = .Accepted
		return out
	}
	case "add-player":
		if st.endofgame {
			return command_reject(.GameOver, &out)
		}
		spec := strings.trim_space(cmd.raw_args)
		if len(spec) >= 2 && spec[0] == '"' && spec[len(spec) - 1] == '"' {
			spec = spec[1:len(spec) - 1]
		}
		i_request_additional_side(st, spec)
		out.status = .Accepted
		return out
	case "end-turn":
		return command_execute_named_finish(st, cmd, &out)
	}
	out.status = .Unsupported
	out.reason = .Unsupported
	return out
}

command_execute_named_finish :: proc(st: ^Init_State, cmd: ^Command_State, out: ^Command_Outcome) -> Command_Outcome {
	sidx := -1
	if cmd.side_id >= 0 {
		sidx = init_side_index_by_id(st, cmd.side_id)
	} else if cmd.unit_id >= 0 {
		us := action_find_unit_alive(st, cmd.unit_id)
		if us >= 0 { sidx = int(st.units[us].side) }
	}
	if sidx < 0 {
		for si := 0; si < len(st.sides); si += 1 {
			if st.sides[si].id > 0 && st.sides[si].ingame { sidx = si; break }
		}
	}
	if sidx < 0 || sidx >= len(st.sides) { return command_reject(.UnknownSide, out) }
	if st.sides[sidx].finished_turn && st.sides[sidx].finished_by_user {
		return command_reject(.OutOfTurn, out)
	}
	sc_finish_turn(st, sidx)
	st.sides[sidx].finished_by_user = true
	out.status = .Accepted
	return out^
}
