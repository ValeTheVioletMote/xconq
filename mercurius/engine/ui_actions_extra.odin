package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Authoritative UI build-order and click-resolution entry points.
// These wrap historical kernel/ui.c impl_build/advance_into_cell semantics so
// the canvas controller contains no duplicated game rules.

ui_build_type_can_build_type :: proc(
	st: ^Init_State,
	builder_slot: int,
	side_slot: int,
	u2: int,
) -> bool {
	if builder_slot < 0 || builder_slot >= len(st.units) { return false }
	if u2 < 0 || u2 >= len(st.units_def.rows) { return false }
	u := int(st.units[builder_slot].utype)
	if !econ_could_create(st, u, u2) { return false }
	if !econ_could_build(st, u, u2) { return false }
	if econ_side_can_build(st, side_slot, u2) { return true }
	if itable_get(st, "acp-to-develop", u, u2) > 0 &&
		econ_side_can_develop(st, side_slot, u2) {
		return true
	}
	return false
}

runtime_ui_build_choices :: proc(rt: ^Runtime, side_id, unit_id: i32) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	side_slot, builder_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return out[:] }
	st := &rt.st
	nu := len(st.units_def.rows)
	base := make([]bool, nu)
	defer delete(base)
	count := 0
	for u2 := 0; u2 < nu; u2 += 1 {
		if ui_build_type_can_build_type(st, builder_slot, side_slot, u2) {
			base[u2] = true
			count += 1
		}
	}
	builder := &st.units[builder_slot]
	restricted := false
	if int(builder.transport_id) >= 0 && int(builder.transport_id) < len(st.units) {
		tr := &st.units[int(builder.transport_id)]
		if tr.used && tr.alive {
			b_ut := int(builder.utype)
			tr_ut := int(tr.utype)
			occ_ok := itable_get(st, "occupant-can-construct", tr_ut, b_ut) != 0
			single_ok := count == 1 && !i_hu_completed(st, int(builder.transport_id)) &&
				itable_get(st, "acp-to-build", b_ut, tr_ut) > 0
			if !occ_ok && !single_ok { restricted = true }
		}
	}
	for u2 := 0; u2 < nu; u2 += 1 {
		legal := base[u2] && !restricted
		append(&out, UI_Choice{value = i32(u2), legal = legal})
	}
	return out[:]
}

// Authoritative construction cost summary for the build palette (total CP,
// per-action ACP, and nonzero material requirements). Mirrors the material
// formulas in econ_can_create_common without duplicating simulation rules in
// the UI.
runtime_ui_build_cost_text :: proc(
	rt: ^Runtime,
	side_id, unit_id, utype: i32,
) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	side_slot, builder_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok || utype < 0 || int(utype) >= len(rt.st.units_def.rows) {
		return strings.clone("")
	}
	st := &rt.st
	u2 := int(st.units[builder_slot].utype)
	u3 := int(utype)
	cab := itable_get(st, "create-as-build", u2, u3) != 0
	cp := itable_get(st, "cp-per-build", u2, u3) if cab else itable_get(st, "cp-on-creation", u2, u3)
	ucp := i32(i_u_prop_int(st, u3, "cp"))
	if cp > ucp { cp = ucp }
	if cp < 0 { cp = 0 }
	total_cp := ucp if ucp > 0 else cp
	acp := itable_get(st, "acp-to-build", u2, u3) if cab else itable_get(st, "acp-to-create", u2, u3)
	fmt.sbprintf(&b, "CP %d", total_cp)
	if acp > 0 { fmt.sbprintf(&b, "  ACP %d", acp) }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		req: i32
		if cab {
			r := itable_get(st, "consumption-per-cp", u3, m) * i32(cp) +
				itable_get(st, "consumption-per-built", u3, m) +
				itable_get(st, "consumption-per-build", u2, m)
			req = max(itable_get(st, "material-to-build", u2, m), r)
		} else {
			r := itable_get(st, "consumption-per-cp", u3, m) * i32(cp) +
				itable_get(st, "consumption-on-creation", u3, m) +
				itable_get(st, "consumption-per-create", u2, m)
			req = max(itable_get(st, "material-to-create", u2, m), r)
		}
		if req > 0 {
			fmt.sbprintf(&b, "  %s %d", st.materials.rows[m].name, req)
		}
	}
	_ = side_slot
	return strings.clone(strings.to_string(b))
}

runtime_ui_build_choice_legal :: proc(
	rt: ^Runtime,
	side_id, unit_id: i32,
	utype: i32,
) -> bool {
	if utype < 0 || int(utype) >= len(rt.st.units_def.rows) { return false }
	choices := runtime_ui_build_choices(rt, side_id, unit_id)
	defer delete(choices)
	for c in choices {
		if c.value == utype { return c.legal }
	}
	return false
}

ui_build_has_incomplete_in_cell :: proc(
	st: ^Init_State,
	side_slot: int,
	builder_slot: int,
	x, y: i32,
	u2: int,
) -> int {
	slots := make([dynamic]int)
	defer delete(slots)
	econ_collect_stack_with_occs(st, x, y, &slots)
	for slot in slots {
		if !i_hu_in_play(st, slot) || i_hu_completed(st, slot) { continue }
		u := &st.units[slot]
		if int(u.utype) != u2 { continue }
		if int(u.side) != side_slot { continue }
		return slot
	}
	return -1
}

ui_build_has_incomplete_in_transport :: proc(
	st: ^Init_State,
	side_slot: int,
	transport_slot: int,
	u2: int,
) -> int {
	if transport_slot < 0 || transport_slot >= len(st.units) { return -1 }
	occs := econ_direct_occupants_list(st, transport_slot)
	defer delete(occs)
	for occ in occs {
		if !i_hu_in_play(st, occ) || i_hu_completed(st, occ) { continue }
		u := &st.units[occ]
		if int(u.utype) != u2 { continue }
		if int(u.side) != side_slot { continue }
		return occ
	}
	return -1
}

ui_build_type_can_build_at :: proc(
	st: ^Init_State,
	builder_slot: int,
	side_slot: int,
	u2: int,
	x, y: i32,
) -> bool {
	if builder_slot < 0 || builder_slot >= len(st.units) { return false }
	if !i_in_area(st, x, y) || !i_inside_area(st, x, y) { return false }
	if !ui_build_type_can_build_type(st, builder_slot, side_slot, u2) { return false }
	builder := &st.units[builder_slot]
	u := int(builder.utype)
	// Merger into transport.
	if int(builder.transport_id) >= 0 && int(builder.transport_id) < len(st.units) {
		tr := &st.units[int(builder.transport_id)]
		if tr.used && tr.alive && int(tr.utype) == u2 && i_u_prop_int(st, u2, "advanced") != 0 &&
			x == tr.x && y == tr.y {
			return true
		}
	}
	resume := ui_build_has_incomplete_in_cell(st, side_slot, builder_slot, x, y, u2) >= 0
	range := min(itable_get(st, "create-range", u, u2), itable_get(st, "build-range", u, u2))
	dist := i_distance(st, builder.x, builder.y, x, y)
	if dist == 0 {
		if resume { return true }
		if mv_side_thinks_it_can_put_type_at(st, side_slot, u2, x, y) { return true }
		// Room may remain if the creator leaves/dies or fits inside the new unit.
		if i_type_can_occupy_cell_without(st, u2, x, y, builder_slot) &&
			i_type_survives_in_cell(st, u2, x, y) {
			if itable_get(st, "hp-to-garrison", u, u2) >= builder.hp ||
				i_type_can_occupy_empty_type(st, u, u2) {
				return true
			}
		}
		return false
	}
	if !resume && !mv_side_thinks_it_can_put_type_at(st, side_slot, u2, x, y) {
		return false
	}
	if dist <= range { return true }
	if i_u_mobile(st, u) { return true }
	return false
}

ui_cmd_result_reject_line :: proc(rt: ^Runtime, side_id: i32, name, line: string) -> Net_Command_Result {
	res := ui_cmd_result_line(rt, side_id, name, .Rejected, line)
	res.executed = false
	return res
}

// Classic place-doctrine run length used by the UI's explicit right-click
// continuous-production gesture. Kept in the authoritative construct task so
// no production sequencing rules live in UI code.
UI_BUILD_CONTINUOUS_RUN :: 99

ui_queue_construct_continuation :: proc(
	st: ^Init_State,
	builder_slot, utype, tr_slot: int,
	run: i32, x, y: i32,
) {
	t := Task_State{kind = i32(Task_Index.Construct)}
	t.args[0] = i32(utype)
	t.args[1] = run
	t.args[2] = i32(st.units[tr_slot].id) if tr_slot >= 0 else -1
	t.args[3] = -1 if tr_slot >= 0 else x
	t.args[4] = -1 if tr_slot >= 0 else y
	// Append behind the active Build task for a resumed incomplete unit; once
	// that build completes the Construct task restarts continuous production.
	ph_add_task(st, builder_slot, ADD_TO_AGENDA_AS_FIFO, t)
}

// Authoritative impl_build equivalent. `transport_id` > 0 means build inside
// that transport; <= 0 means build at cell x,y. ACP is not required to queue.
runtime_ui_build_order :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	utype: i32,
	transport_id: i32,
	x_in, y_in: i32,
	n_in: i32,
) -> Net_Command_Result {
	st := &rt.st
	x := x_in
	y := y_in
	side_slot, builder_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit) }
	if utype < 0 || int(utype) >= len(st.units_def.rows) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	if x == -1 && y == -1 {
		x = st.units[builder_slot].x
		y = st.units[builder_slot].y
	}
	if !ui_build_type_can_build_at(st, builder_slot, side_slot, int(utype), x, y) {
		name := st.units_def.rows[utype].name
		line := fmt.aprintf("cannot build %s at (%d,%d)", name, x, y)
		defer delete(line)
		return ui_cmd_result_reject_line(rt, side_id, "build", line)
	}
	builder := &st.units[builder_slot]
	u := int(builder.utype)
	tr_slot := -1
	if transport_id > 0 {
		tr_slot = action_find_unit_alive(st, transport_id)
		if tr_slot >= 0 {
			if !i_trusted_side(st, int(builder.side), int(st.units[tr_slot].side)) {
				return ui_cmd_result_reject_line(rt, side_id, "build",
					"cannot build inside an enemy unit")
			}
		}
	}
	run := n_in
	continuous := n_in == UI_BUILD_CONTINUOUS_RUN
	if i_u_mobile(st, u) && run <= 0 { run = 1 }
	if run < 0 {
		doc := i_unit_doctrine(st, builder_slot)
		run = 1
		if doc != nil && int(utype) < len(doc.construction_run) &&
			doc.construction_run[utype] > 0 {
			run = doc.construction_run[utype]
		}
	}
	if run <= 0 { run = 1 }
	handle := m9_unit_handle_slot(st, side_slot, builder_slot)
	msg := fmt.aprintf("%s will keep building %s at (%d,%d).", handle,
		st.units_def.rows[utype].name, x, y) if continuous else
		fmt.aprintf("%s will build %d %s at (%d,%d).", handle, run,
			st.units_def.rows[utype].name, x, y)
	defer delete(handle)
	u2 := int(utype)
	cp_total := i32(i_u_prop_int(st, u2, "cp"))
	if tr_slot >= 0 {
		resume := ui_build_has_incomplete_in_transport(st, side_slot, tr_slot, u2)
		if resume >= 0 {
			econ_set_build_task(st, builder_slot, st.units[resume].id, cp_total - st.units[resume].cp)
			if continuous {
				ui_queue_construct_continuation(st, builder_slot, u2, tr_slot, run, x, y)
			}
		} else if action_check_valid(econ_can_create_in_ai(st, builder_slot, builder_slot, u2, tr_slot)) {
			econ_push_construct_task(st, builder_slot, u2, run, st.units[tr_slot].id, -1, -1)
		} else {
			econ_push_construct_task(st, builder_slot, u2, run, -1, x, y)
		}
	} else {
		resume := ui_build_has_incomplete_in_cell(st, side_slot, builder_slot, x, y, u2)
		if resume >= 0 {
			econ_set_build_task(st, builder_slot, st.units[resume].id, cp_total - st.units[resume].cp)
			if continuous {
				ui_queue_construct_continuation(st, builder_slot, u2, -1, run, x, y)
			}
		} else {
			econ_push_construct_task(st, builder_slot, u2, run, -1, x, y)
		}
	}
	range := min(itable_get(st, "create-range", u, u2), itable_get(st, "build-range", u, u2))
	builder = &st.units[builder_slot]
	if i_distance(st, builder.x, builder.y, x, y) > range {
		econ_push_move_to_task(st, builder_slot, x, y, range)
	}
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "build", .Accepted, msg)
	delete(msg)
	return res
}

// UI helper mirroring do_build/aux_build's same-cell transport vs cell choice,
// but without rejecting queueing merely because ACP/materials are pending.
runtime_ui_build_same_cell :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	utype: i32,
	n: i32 = -1,
) -> Net_Command_Result {
	st := &rt.st
	side_slot, builder_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit) }
	if utype < 0 || int(utype) >= len(st.units_def.rows) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	bx := st.units[builder_slot].x
	by := st.units[builder_slot].y
	transport_id: i32 = 0
	r_in := econ_can_create_in_ai(st, builder_slot, builder_slot, int(utype), builder_slot)
	r_at := econ_can_create_at_ai(st, builder_slot, builder_slot, int(utype), bx, by)
	if action_check_valid(r_in) {
		transport_id = st.units[builder_slot].id
	} else if action_check_valid(r_at) {
		transport_id = 0
	} else if r_in == RESULT_NO_ACP || r_in == RESULT_NO_MATERIAL ||
		r_in == RESULT_CONSTRUCT_NO_TOOLING {
		transport_id = st.units[builder_slot].id
	} else {
		transport_id = 0
	}
	return runtime_ui_build_order(rt, side_id, unit_id, utype, transport_id, bx, by, n)
}

// ---- advance_into_cell equivalent ----

ui_collect_material_at :: proc(st: ^Init_State, slot: int, x, y: i32) -> int {
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if ai_can_extract_or_load_at(st, slot, x, y, m) { return m }
	}
	return -1
}

ui_queue_collect_task :: proc(rt: ^Runtime, slot: int, m: int, x, y: i32) {
	st := &rt.st
	t := Task_State{kind = i32(Task_Index.Collect)}
	t.args[0] = i32(m)
	t.args[1] = x
	t.args[2] = y
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ui_toggle_user_at :: proc(st: ^Init_State, slot: int, x, y: i32) -> (bool, string) {
	if slot < 0 || slot >= len(st.units) { return false, "unknown unit" }
	u := &st.units[slot]
	if !i_in_area(st, x, y) { return false, "outside world" }
	side_slot := int(u.side)
	if side_slot < 0 || side_slot >= len(st.sides) { return false, "unknown side" }
	if i_terrain_view_val(st, side_slot, x, y) == 0 { return false, "cell not visible" }
	uid := i_user_at(st, x, y)
	if uid != 0 && uid != u.id {
		return false, fmt.aprintf("Cell at %d,%d is already in use", x, y)
	}
	if u.usedcells >= u.maxcells && uid != u.id {
		return false, "Cannot use any more cells"
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if !i_trusted_side(st, int(u.side), int(st.units[cur].side)) {
			return false, "cell occupied by untrusted side"
		}
		cur = next
	}
	if uid == 0 {
		i_set_user_at(st, x, y, u.id)
		u = &st.units[slot]
		u.usedcells += 1
	} else if uid == u.id {
		i_set_user_at(st, x, y, 0)
		u = &st.units[slot]
		u.usedcells -= 1
	}
	return true, "ok toggle-user"
}

ui_click_action_ready :: proc(st: ^Init_State, actor_slot: int, action: Action_State) -> bool {
	q := action_query(st, actor_slot, action)
	return q.result == RESULT_OK
}

ui_click_run_action :: proc(
	rt: ^Runtime,
	side_id: i32,
	actor_id: i32,
	action: Action_State,
) -> Net_Command_Result {
	return runtime_ui_execute_action(rt, side_id, actor_id, action)
}

ui_click_finish_task :: proc(
	rt: ^Runtime,
	side_id: i32,
	line: string,
) -> Net_Command_Result {
	return ui_cmd_result_line(rt, side_id, "task", .Accepted, line)
}

ui_click_move_to :: proc(
	rt: ^Runtime,
	side_id: i32,
	slot: int,
	x, y: i32,
	dist: i32,
) -> Net_Command_Result {
	st := &rt.st
	si := int(st.units[slot].side)
	u := &st.units[slot]
	ut := int(u.utype)
	if !mv_side_thinks_it_can_put_type_at(st, si, ut, x, y) {
		handle := m9_unit_handle_slot(st, si, slot)
		line := fmt.aprintf("%s cannot move to (%d,%d). No room.", handle, x, y)
		delete(handle)
		defer delete(line)
		return ui_cmd_result_reject_line(rt, side_id, "move-to", line)
	}
	handle := m9_unit_handle_slot(st, si, slot)
	msg := fmt.aprintf("%s will move to (%d,%d).", handle, x, y)
	delete(handle)
	defer delete(msg)
	m9_set_move_to_task(st, slot, x, y, dist)
	runtime_ui_output_loop(rt)
	return ui_cmd_result_line(rt, side_id, "move-to", .Accepted, msg)
}

ui_click_try_action :: proc(
	rt: ^Runtime,
	side_id: i32,
	actor_id: i32,
	slot: int,
	action: Action_State,
) -> (Net_Command_Result, bool) {
	if !ui_click_action_ready(&rt.st, slot, action) { return {}, false }
	res := ui_click_run_action(rt, side_id, actor_id, action)
	return res, true
}

ui_click_try_collect_or_load :: proc(
	rt: ^Runtime,
	side_id: i32,
	slot: int,
	x, y: i32,
) -> (Net_Command_Result, bool) {
	m := ui_collect_material_at(&rt.st, slot, x, y)
	if m < 0 { return {}, false }
	ui_queue_collect_task(rt, slot, m, x, y)
	runtime_ui_output_loop(rt)
	return ui_click_finish_task(rt, side_id, fmt.tprintf("task-queued collect %s", rt.st.materials.rows[m].name)), true
}

// Resolve a map click against authoritative rules in the exact historical
// advance_into_cell order. Returns (result, handled); handled is false only
// when no action/task/coexistence rule matched.
runtime_ui_click_cell :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	x, y: i32,
	target_uid: i32,
) -> (Net_Command_Result, bool) {
	st := &rt.st
	side_slot, actor_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit), true }
	actor := &st.units[actor_slot]
	z := actor.z
	u := int(actor.utype)
	other_slot := -1
	if target_uid > 0 {
		os := action_find_unit_alive(st, target_uid)
		if os >= 0 && os != actor_slot {
			du := &st.units[os]
			if du.x == x && du.y == y { other_slot = os }
		}
	}
	if x != actor.x || y != actor.y {
		if !actor.act_present || !actor.plan_present {
			handle := m9_unit_handle_slot(st, side_slot, actor_slot)
			line := fmt.aprintf("%s cannot act right now.", handle)
			delete(handle)
			defer delete(line)
			return ui_cmd_result_reject_line(rt, side_id, "click", line), true
		}
		if !i_u_mobile(st, u) && i_u_prop_int(st, u, "advanced") != 0 {
			reach := actor.reach
			if reach < 0 { reach = 0 }
			if i_distance(st, actor.x, actor.y, x, y) <= reach {
				ok_tog, msg := ui_toggle_user_at(st, actor_slot, x, y)
				if !ok_tog {
					line := fmt.aprintf("%s", msg)
					defer delete(line)
					return ui_cmd_result_reject_line(rt, side_id, "toggle-user", line), true
				}
				tmsg := strings.clone(msg)
				defer delete(tmsg)
				return ui_cmd_result_line(rt, side_id, "toggle-user", .Accepted, tmsg), true
			}
		}
		dist := i_distance(st, actor.x, actor.y, x, y)
		if dist == 1 {
			if other_slot < 0 {
				res, hit := ui_click_try_collect_or_load(rt, side_id, actor_slot, x, y)
				if hit { return res, true }
				if i_u_mobile(st, u) {
					action := Action_State{kind = i32(Action_Index.Move)}
					action.args[0] = x; action.args[1] = y; action.args[2] = z
					res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, action)
					if hit { return res, true }
				}
				return {}, true
			}
			other := &st.units[other_slot]
			other_side_id: i32 = 0
			if int(other.side) >= 0 && int(other.side) < len(st.sides) {
				other_side_id = st.sides[int(other.side)].id
			}
			friendly := mv_unit_trusts_unit(st, actor_slot, other_slot) ||
				(other_side_id == 0 && mv_sides_allow_entry(st, actor_slot, other_slot))
			if friendly {
				if i_can_occupy_transport(st, u, other_slot) {
					action := Action_State{kind = i32(Action_Index.Enter)}
					action.args[0] = other.id
					if ui_click_action_ready(st, actor_slot, action) {
						return ui_click_run_action(rt, side_id, unit_id, action), true
					}
					return {}, false
				}
				if i_can_occupy_transport(st, int(other.utype), actor_slot) {
					action := Action_State{kind = i32(Action_Index.Enter)}
					action.args[0] = actor.id
					// Have the other unit enter this transport, then move.
					if ui_click_action_ready(st, other_slot, action) {
						_ = ui_click_run_action(rt, side_id, other.id, action)
					} else if i_can_occupy_transport(st, int(other.utype), actor_slot) {
						_ = mv_action_prep_enter(st, actor_slot, other_slot, actor_slot)
						runtime_ui_output_loop(rt)
					}
					_ = ui_click_move_to(rt, side_id, actor_slot, x, y, 0)
					return ui_click_finish_task(rt, side_id, "ok enter"), true
				}
				tr_slot := int(other.transport_id)
				if tr_slot >= 0 && tr_slot < len(st.units) &&
					i_can_occupy_transport(st, u, tr_slot) {
					action := Action_State{kind = i32(Action_Index.Enter)}
					action.args[0] = st.units[tr_slot].id
					if ui_click_action_ready(st, actor_slot, action) {
						return ui_click_run_action(rt, side_id, unit_id, action), true
					}
					return ui_click_finish_task(rt, side_id, "ok enter"), true
				}
				if tr_slot >= 0 && tr_slot < len(st.units) {
					parent := int(st.units[tr_slot].transport_id)
					if parent >= 0 && parent < len(st.units) && i_can_occupy_transport(st, u, parent) {
						action := Action_State{kind = i32(Action_Index.Enter)}
						action.args[0] = st.units[parent].id
						if ui_click_action_ready(st, actor_slot, action) {
							return ui_click_run_action(rt, side_id, unit_id, action), true
						}
						return ui_click_finish_task(rt, side_id, "ok enter"), true
					}
				}
				res, hit := ui_click_try_collect_or_load(rt, side_id, actor_slot, x, y)
				if hit { return res, true }
				action := Action_State{kind = i32(Action_Index.Move)}
				action.args[0] = x; action.args[1] = y; action.args[2] = z
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, action)
				if hit { return res, true }
				return {}, false
			}
			// Enemy: capture, single attack, overrun, fire_at, detonate, collect,
			// move. A direct click makes one attack and leaves the unit in place
			// with remaining ACP so it can disengage/move; overrun remains
			// available as an explicit action offer.
			{
				capture := Action_State{kind = i32(Action_Index.Capture)}
				capture.args[0] = other.id
				res, hit := ui_click_try_action(rt, side_id, unit_id, actor_slot, capture)
				if hit { return res, true }
				attack := Action_State{kind = i32(Action_Index.Attack)}
				attack.args[0] = other.id; attack.args[1] = 100
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, attack)
				if hit { return res, true }
				overrun := Action_State{kind = i32(Action_Index.Overrun)}
				overrun.args[0] = x; overrun.args[1] = y; overrun.args[2] = z; overrun.args[3] = 100
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, overrun)
				if hit { return res, true }
				fireat := Action_State{kind = i32(Action_Index.Fire_At)}
				fireat.args[0] = other.id; fireat.args[1] = -1
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, fireat)
				if hit { return res, true }
				det := Action_State{kind = i32(Action_Index.Detonate)}
				det.args[0] = x; det.args[1] = y; det.args[2] = z
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, det)
				if hit { return res, true }
				res, hit = ui_click_try_collect_or_load(rt, side_id, actor_slot, x, y)
				if hit { return res, true }
				move := Action_State{kind = i32(Action_Index.Move)}
				move.args[0] = x; move.args[1] = y; move.args[2] = z
				res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, move)
				if hit { return res, true }
				return {}, false
			}
		}
		// Distant destination.
		res, hit := ui_click_try_collect_or_load(rt, side_id, actor_slot, x, y)
		if hit { return res, true }
		if i_u_mobile(st, u) {
			return ui_click_move_to(rt, side_id, actor_slot, x, y, 0), true
		}
		return {}, false
	}
	// Destination is in the unit's own cell.
	if !i_u_mobile(st, u) && i_u_prop_int(st, u, "advanced") != 0 {
		ok_tog, msg := ui_toggle_user_at(st, actor_slot, x, y)
		if !ok_tog {
			line := fmt.aprintf("%s", msg)
			defer delete(line)
			return ui_cmd_result_reject_line(rt, side_id, "toggle-user", line), true
		}
		tmsg := strings.clone(msg)
		defer delete(tmsg)
		return ui_cmd_result_line(rt, side_id, "toggle-user", .Accepted, tmsg), true
	}
	if other_slot >= 0 {
		other := &st.units[other_slot]
		if mv_unit_trusts_unit(st, actor_slot, other_slot) {
			action := Action_State{kind = i32(Action_Index.Enter)}
			action.args[0] = other.id
			if ui_click_action_ready(st, actor_slot, action) {
				return ui_click_run_action(rt, side_id, unit_id, action), true
			}
			return {}, false
		}
		capture := Action_State{kind = i32(Action_Index.Capture)}
		capture.args[0] = other.id
		res, hit := ui_click_try_action(rt, side_id, unit_id, actor_slot, capture)
		if hit { return res, true }
		attack := Action_State{kind = i32(Action_Index.Attack)}
		attack.args[0] = other.id; attack.args[1] = 100
		res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, attack)
		if hit { return res, true }
		fireat := Action_State{kind = i32(Action_Index.Fire_At)}
		fireat.args[0] = other.id; fireat.args[1] = -1
		res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, fireat)
		if hit { return res, true }
		det := Action_State{kind = i32(Action_Index.Detonate)}
		det.args[0] = x; det.args[1] = y; det.args[2] = z
		res, hit = ui_click_try_action(rt, side_id, unit_id, actor_slot, det)
		if hit { return res, true }
		return {}, false
	}
	if int(actor.transport_id) >= 0 {
		action := Action_State{kind = i32(Action_Index.Move)}
		action.args[0] = x; action.args[1] = y; action.args[2] = z
		res, hit := ui_click_try_action(rt, side_id, unit_id, actor_slot, action)
		if hit { return res, true }
		return {}, false
	}
	res, hit := ui_click_try_collect_or_load(rt, side_id, actor_slot, x, y)
	if hit { return res, true }
	return ui_cmd_result_line(rt, side_id, "click", .Accepted, "ok"), true
}
