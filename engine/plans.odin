package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M4 plan/task lifecycle and queue execution ported from kernel/plan.c and
// kernel/task.c. Domain-specific task handlers are added by M5-M9; M4 provides
// the deterministic queue/outcome machinery plus the M4-owned handlers.

CLEAR_AGENDA :: 99
ADD_TO_AGENDA_AS_LIFO :: 0
ADD_TO_AGENDA_AS_FIFO :: 1

ph_plan_zero :: proc() -> Plan_State {
	return Plan_State{
		kind = 0,
		main_goal = State_Value{kind = .Nil},
		formation = State_Value{kind = .Nil},
		tasks = make([dynamic]Task_State),
		last_task_outcome = .Unknown,
	}
}

ph_plan_destroy :: proc(p: ^Plan_State) {
	state_value_destroy(&p.main_goal)
	state_value_destroy(&p.formation)
	delete(p.tasks)
	p^ = {}
}

ph_plan_clear_tasks :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	n := len(u.tasks)
	if n > 0 {
		clear(&u.tasks)
		ph_sync_plan_tasks_ival(st, slot)
	}
	return n
}

ph_sync_plan_tasks_ival :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	ival_destroy(&u.plan_tasks)
	if len(u.tasks) == 0 {
		u.plan_tasks = ival_nil()
		return
	}
	list := ival_list()
	for t in u.tasks {
		form := ival_list()
		name := "?"
		if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) {
			name = gdl.TASK_DEFS[t.kind].name
		}
		append(&form.list, ival_sym(name))
		append(&form.list, ival_int(i64(t.execnum)))
		append(&form.list, ival_int(i64(t.retrynum)))
		argc := 0
		if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) {
			argc = len(gdl.TASK_DEFS[t.kind].argtypes)
		}
		for i := 0; i < argc && i < MAX_TASK_ARGS; i += 1 {
			append(&form.list, ival_int(i64(t.args[i])))
		}
		append(&list.list, form)
	}
	u.plan_tasks = list
}

ph_parse_plan_tasks_ival :: proc(st: ^Init_State, slot: int, val: I_Val) {
	u := &st.units[slot]
	clear(&u.tasks)
	if val.kind != .List { return }
	for form in val.list {
		if form.kind != .List || len(form.list) < 3 { continue }
		if form.list[0].kind != .Sym { continue }
		kind, found := task_lookup(form.list[0].text)
		if !found { continue }
		t := Task_State{kind = kind}
		if n, ok := ival_as_num(form.list[1]); ok { t.execnum = i32(n) }
		if n, ok := ival_as_num(form.list[2]); ok { t.retrynum = i32(n) }
		argc := len(gdl.TASK_DEFS[kind].argtypes)
		for i := 0; i < argc && i + 3 < len(form.list) && i < MAX_TASK_ARGS; i += 1 {
			if n, ok := ival_as_num(form.list[i + 3]); ok { t.args[i] = i32(n) }
		}
		append(&u.tasks, t)
	}
}

ph_set_unit_plan_type :: proc(st: ^Init_State, slot: int, typ: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if typ < 0 || int(typ) >= len(gdl.PLAN_DEFS) { return }
	if !u.plan_present { return }
	oldtype := u.plan_type
	if typ != oldtype {
		req := typ
		if req == PLAN_NONE_INDEX {
			req = PLAN_PASSIVE_INDEX
			ph_force_replan(st, slot)
		}
		u = &st.units[slot]
		u.plan_type = req
		ph_plan_clear_tasks(st, slot)
	}
}

ph_force_replan :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.plan_present { return }
	u.plan_type = PLAN_PASSIVE_INDEX
	ph_plan_clear_tasks(st, slot)
	ival_destroy(&u.plan_maingoal)
	u.plan_maingoal = ival_nil()
	ival_destroy(&u.plan_formation)
	u.plan_formation = ival_nil()
	u.plan_asleep = false
	u.plan_reserve = false
	u.plan_wait = false
	u.plan_delayed = false
	u.plan_last_task_outcome = i32(Task_Outcome.Unknown)
	st.ai_need_planning = true
}

ph_set_waiting_for_tasks :: proc(st: ^Init_State, slot: int, flag: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	st.units[slot].plan_wait = flag
}

ph_set_unit_asleep :: proc(st: ^Init_State, slot: int, flag: bool, recurse: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if u.plan_present { u.plan_asleep = flag }
	if recurse {
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			ph_set_unit_asleep(st, occ, flag, true)
			occ = next
		}
	}
}

ph_set_unit_reserve :: proc(st: ^Init_State, slot: int, flag: bool, recurse: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if u.plan_present { u.plan_reserve = flag }
	if recurse {
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			ph_set_unit_reserve(st, occ, flag, true)
			occ = next
		}
	}
}

ph_set_unit_ai_control :: proc(st: ^Init_State, slot: int, flag: bool, recurse: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if u.plan_present { u.plan_aicontrol = flag }
	if recurse {
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			ph_set_unit_ai_control(st, occ, flag, true)
			occ = next
		}
	}
}

ph_set_unit_waiting_for_transport :: proc(st: ^Init_State, slot: int, flag: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	if st.units[slot].plan_present { st.units[slot].plan_wait_transport = flag }
}

ph_wake_unit :: proc(st: ^Init_State, slot: int, force_occs: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	if !i_hu_in_play(st, slot) { return }
	u := &st.units[slot]
	if u.plan_present {
		u.plan_asleep = false
		u.plan_reserve = false
	}
	if force_occs {
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			ph_wake_unit(st, occ, true)
			occ = next
		}
	}
}

ph_selectively_wake_unit :: proc(st: ^Init_State, slot: int, wake_occs: bool, force_occs: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	if !i_hu_in_play(st, slot) { return }
	_ = wake_occs
	u := &st.units[slot]
	tr := int(u.transport_id)
	if tr >= 0 {
		if tr < len(st.units) &&
			itable_get(st, "can-recursively-wake", int(st.units[tr].utype), int(u.utype)) != 0 {
			ph_wake_unit(st, slot, force_occs)
		}
	} else {
		ph_wake_unit(st, slot, force_occs)
	}
}

ph_wake_area :: proc(st: ^Init_State, side_slot: int, cx, cy: i32, n: i32, occs: bool) {
	if side_slot < 0 || side_slot >= len(st.sides) || n < 0 { return }
	// Historical apply_to_area visits a clipped square around the center; each
	// cell wakes controlled units in its stack.
	for y := cy - n; y <= cy + n; y += 1 {
		for x := cx - n; x <= cx + n; x += 1 {
			if !i_x_in_area(st, x, y) { continue }
			if i_distance(st, cx, cy, x, y) > n { continue }
			cur := i_stack_at(st, x, y)
			for cur >= 0 {
				next := int(st.units[cur].nexthere)
				if action_side_controls_unit(st, side_slot, cur) {
					ph_wake_unit(st, cur, occs)
				}
				cur = next
			}
		}
	}
}

ph_delay_unit :: proc(st: ^Init_State, slot: int, flag: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if i_hu_in_play(st, slot) && u.plan_present { u.plan_delayed = flag }
}

ph_tasks_prepend :: proc(arr: ^[dynamic]Task_State, task: Task_State) {
	append(arr, task)
	n := len(arr^)
	for i := n - 1; i > 0; i -= 1 {
		arr[i] = arr[i - 1]
	}
	arr[0] = task
}

ph_tasks_remove :: proc(arr: ^[dynamic]Task_State, idx: int) {
	if idx < 0 || idx >= len(arr^) { return }
	for i := idx; i + 1 < len(arr^); i += 1 {
		arr[i] = arr[i + 1]
	}
	pop(arr)
}

ph_task_make :: proc(kind: i32) -> Task_State {
	return Task_State{kind = kind}
}

ph_task_clone :: proc(t: Task_State) -> Task_State {
	out := t
	out.execnum = 0
	out.retrynum = 0
	return out
}

ph_add_task :: proc(st: ^Init_State, slot: int, pos: int, task: Task_State) {
	if slot < 0 || slot >= len(st.units) { return }
	kind := task.kind
	if kind < 0 || int(kind) >= len(gdl.TASK_DEFS) { return }
	u := &st.units[slot]
	if !u.plan_present && !i_hu_completed(st, slot) {
		i_init_unit_plan(st, slot)
		u = &st.units[slot]
	}
	if !i_hu_in_play(st, slot) || !u.plan_present { return }
	if pos == CLEAR_AGENDA {
		ph_plan_clear_tasks(st, slot)
	}
	if pos == CLEAR_AGENDA || pos == ADD_TO_AGENDA_AS_LIFO {
		ph_tasks_prepend(&u.tasks, task)
	} else if pos == ADD_TO_AGENDA_AS_FIFO {
		append(&u.tasks, task)
	} else {
		return
	}
	u.plan_asleep = false
	u.plan_reserve = false
	ph_set_waiting_for_tasks(st, slot, false)
	ph_sync_plan_tasks_ival(st, slot)
}

ph_pop_task :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if len(u.tasks) > 0 {
		ph_tasks_remove(&u.tasks, 0)
		ph_sync_plan_tasks_ival(st, slot)
	}
}

ph_side_has_ai :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	sid := st.sides[side_slot].id
	for pl in st.players {
		if pl.side_id == sid && len(pl.aitypename) > 0 { return true }
	}
	return false
}

ph_task_handler_implemented :: proc(kind: i32) -> bool {
	#partial switch Task_Index(kind) {
	case .None, .Build, .Capture, .Collect, .Construct, .Develop, .Disband,
		.Hit_Pos, .Hit_Unit, .Move_Dir, .Move_To, .Occupy, .Pickup,
		.Produce, .Repair, .Resupply, .Sentry:
		return true
	case:
		return false
	}
}

ph_task_execute_dispatch :: proc(st: ^Init_State, slot: int, task: ^Task_State) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) || task == nil { return .Unknown }
	if !st.units[slot].alive { return .Unknown }
	if task.kind < 0 || int(task.kind) >= len(gdl.TASK_DEFS) { return .Failed }
	task.execnum += 1
	#partial switch Task_Index(task.kind) {
	case .None:
		return .Complete
	case .Build:
		return econ_do_build_task(st, slot, task)
	case .Collect:
		return econ_do_collect_task(st, slot, task)
	case .Construct:
		return econ_do_construct_task(st, slot, task)
	case .Develop:
		return econ_do_develop_task(st, slot, task)
	case .Disband:
		return econ_do_disband_task(st, slot, task)
	case .Produce:
		return econ_do_produce_task(st, slot, task)
	case .Repair:
		return econ_do_repair_task(st, slot, task)
	case .Resupply:
		return econ_do_resupply_task(st, slot, task)
	case .Capture:
		return cm_do_capture_task(st, slot, task)
	case .Hit_Pos:
		return cm_do_hit_position_task(st, slot, task)
	case .Hit_Unit:
		return cm_do_hit_unit_task(st, slot, task)
	case .Move_Dir:
		return mv_do_move_dir_task(st, slot, task)
	case .Move_To:
		return mv_do_move_to_task(st, slot, task)
	case .Occupy:
		return mv_do_occupy_task(st, slot, task)
	case .Pickup:
		return mv_do_pickup_task(st, slot, task)
	case .Sentry:
		u := &st.units[slot]
		// Historical do_sentry_task handles a following occupy task.
		if len(u.tasks) > 1 && u.tasks[1].kind == i32(Task_Index.Occupy) {
			tr_pos := i_find_unit_by_id(st, u.tasks[1].args[0])
			if tr_pos >= 0 && i_hu_in_play(st, tr_pos) &&
				int(u.transport_id) == tr_pos {
				ph_tasks_remove(&u.tasks, 1)
				ph_sync_plan_tasks_ival(st, slot)
			}
			return .Complete
		}
		if task.args[0] > 0 {
			ph_set_unit_reserve(st, slot, true, false)
			task.args[0] -= 1
			return .Incomplete
		}
		return .Complete
	case:
		// Domain handlers arrive with their owning milestones; fail explicitly
		// so the queue never silently accepts an unimplemented task.
		return .Failed
	}
}

ph_execute_task :: proc(st: ^Init_State, slot: int) -> Task_Outcome {
	if slot < 0 || slot >= len(st.units) { return .Unknown }
	u := &st.units[slot]
	if !u.plan_present { return .Unknown }
	u = &st.units[slot]
	// AI-controlled plans execute at most one task per run step.
	if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) &&
		u.plan_last_task_outcome != i32(Task_Outcome.Unknown) &&
		u.plan_last_task_outcome != i32(Task_Outcome.Prepped_Action) &&
		i_u_prop_int(st, int(u.utype), "acp-independent") == 0 {
		return Task_Outcome(u.plan_last_task_outcome)
	}
	if len(u.tasks) == 0 { return .Unknown }
	st.ai_taskexecs += 1
	rslt := ph_task_execute_dispatch(st, slot, &u.tasks[0])
	u = &st.units[slot]
	u.plan_last_task = u.tasks[0]
	u.plan_last_task_outcome = i32(rslt)
	switch rslt {
	case .Unknown:
		break
	case .Failed:
		u.tasks[0].retrynum += 1
		remove_chance := i32(init_globals_get_int(st, "ai-badtask-remove-chance"))
		max_retries := i32(init_globals_get_int(st, "ai-badtask-max-retries"))
		if init_rng_probability(st, remove_chance) || u.tasks[0].retrynum >= max_retries {
			ph_pop_task(st, slot)
			reserve_chance := i32(init_globals_get_int(st, "ai-badtask-reserve-chance"))
			if init_rng_probability(st, reserve_chance) {
				u = &st.units[slot]
				if u.plan_present { u.plan_reserve = true }
			}
		}
	case .Incomplete:
		break
	case .Prepped_Action:
		break
	case .Complete:
		ph_pop_task(st, slot)
	}
	// Keep the serialized plan-task image synchronized with live task
	// execution counters/arguments (historical write.c derives it from Plan).
	ph_sync_plan_tasks_ival(st, slot)
	return rslt
}

ph_plan_passive :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	if !u.plan_present { return }
	// AI-controlled passive plans replan when they have no task; M11 fills in
	// the AI resupply/repair/occupant logic.
	if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
		if len(u.tasks) > 0 {
			_ = ph_execute_task(st, slot)
			return
		}
		ph_force_replan(st, slot)
		return
	}
	// Special-case human cities/towns in the intro game to automatically
	// start producing infantry initially (kernel/plan.c plan_passive).
	if init_globals_get_int(st, "turn") <= 1 && st.module == "intro" {
		ut := int(u.utype)
		if ut >= 0 && ut < len(st.units_def.rows) {
			tname := st.units_def.rows[ut].name
			if tname == "city" || tname == "town" {
				econ_push_construct_task(st, slot, 0, 99, st.units[slot].id, -1, -1)
			}
		}
		u = &st.units[slot]
	}
	// Historical low-supply alarm handling.
	if u.plan_supply_is_low && u.plan_supply_alarm {
		u.plan_supply_alarm = false
		if len(u.tasks) > 0 && (u.tasks[0].kind == i32(Task_Index.Resupply) ||
			(u.tasks[0].kind == i32(Task_Index.Move_To) && len(u.tasks) > 1 &&
			 u.tasks[1].kind == i32(Task_Index.Resupply))) {
			// Kept agenda; proceed to task execution below.
		} else {
			ph_set_waiting_for_tasks(st, slot, false)
			ph_plan_clear_tasks(st, slot)
			ph_set_waiting_for_tasks(st, slot, true)
		}
		u = &st.units[slot]
	}
	if len(u.tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	if int(u.side) >= 0 && int(u.side) < len(st.sides) &&
		len(st.sides[int(u.side)].orders) > 0 &&
		m9_execute_standing_order(st, slot, true) {
		_ = ph_execute_task(st, slot)
		return
	}
	u = &st.units[slot]
	if u.plan_present && !ival_is_nil(u.plan_formation) && m9_move_into_formation(st, slot) {
		_ = ph_execute_task(st, slot)
		return
	}
	ph_set_waiting_for_tasks(st, slot, true)
}

ph_execute_plan :: proc(st: ^Init_State, slot: int) -> int {
	if slot < 0 || slot >= len(st.units) { return 0 }
	if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { return 0 }
	u := &st.units[slot]
	if !u.plan_present { return 0 }
	if u.plan_asleep || u.plan_reserve { return 0 }
	if u.plan_execs_this_turn > 100 {
		u.plan_reserve = true
		return 1
	}
	#partial switch Plan_Type(u.plan_type) {
	case .None:
		break
	case .Passive:
		if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
			ai_plan_passive_ai(st, slot)
		} else {
			ph_plan_passive(st, slot)
		}
	case .Defensive:
		if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
			ai_plan_defense(st, slot)
		} else { ph_plan_passive(st, slot) }
	case .Exploratory:
		if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
			ai_plan_exploration(st, slot)
		} else { ph_plan_passive(st, slot) }
	case .Offensive:
		if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
			ai_plan_offense(st, slot)
		} else { ph_plan_passive(st, slot) }
	case .Improving:
		if u.plan_aicontrol && ph_side_has_ai(st, int(u.side)) {
			ai_plan_improve(st, slot)
		} else { ph_plan_passive(st, slot) }
	}
	u = &st.units[slot]
	if u.plan_present { u.plan_execs_this_turn += 1 }
	return 1
}

// ---- Action preparation/execution queue ----

ph_action_prep :: proc(st: ^Init_State, slot: int, action: Action_State) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.act_present { return false }
	u.nextaction = action
	return true
}

ph_action_execute_pending :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return RESULT_ERROR }
	u := &st.units[slot]
	if u.nextaction.kind == ACTION_NONE_INDEX && u.nextaction.actee == 0 {
		return RESULT_ERROR
	}
	action := u.nextaction
	rslt := action_execute(st, slot, action)
	u = &st.units[slot]
	if u.act_present {
		u.nextaction = Action_State{}
	}
	return rslt
}

// Utility used by tests and queries to compare task queue state without
// exposing internal pointers.
ph_plan_task_count :: proc(st: ^Init_State, slot: int) -> int {
	if slot < 0 || slot >= len(st.units) { return 0 }
	return len(st.units[slot].tasks)
}

_ :: fmt
_ :: strings
