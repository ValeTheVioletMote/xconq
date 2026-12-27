package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Exported headless runtime wrapper around the authoritative initialized
// historical state. M4 exposes command execution, plan/task stepping, and
// legality/unit/plan/cell queries without any window or UI dependency.

Runtime :: struct {
	st: Init_State,
	// Persistent per-side action vectors matching historical compose_actionvectors.
	cur_unit_priority: i64,
	highest_unit_priority: i64,
	lowest_unit_priority: i64,
	at_turn_start: bool,
	side_cursor_pos: [dynamic]int,
	side_cursor_id: [dynamic]i32,
	turn_loop_active: bool,
	turn_loop_passes: int,
	turn_loop_total: int,
	defer_turn_loop: bool,
}

runtime_init :: proc(lib_root, module: string, seed: u64, variants: []string) -> (rt: Runtime, err: string) {
	return runtime_init_ai(lib_root, module, seed, variants, false)
}

runtime_init_ai :: proc(lib_root, module: string, seed: u64, variants: []string, allow_default_ai: bool) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	rt.st.allow_default_ai = allow_default_ai
	err = init_run(&rt.st, lib_root, module, seed, variants)
	if err == "" {
		runtime_init_unit_priorities(&rt)
		runtime_compose_actionvectors(&rt, true)
	}
	return rt, err
}

runtime_init_game :: proc(lib_root, game_path: string, seed: u64) -> (rt: Runtime, err: string) {
	return runtime_init_game_ai(lib_root, game_path, seed, false)
}

runtime_init_game_ai :: proc(lib_root, game_path: string, seed: u64, allow_default_ai: bool) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	rt.st.allow_default_ai = allow_default_ai
	err = init_run_game_file(&rt.st, lib_root, game_path, seed)
	if err == "" {
		runtime_init_unit_priorities(&rt)
		runtime_compose_actionvectors(&rt, true)
	}
	return rt, err
}

runtime_destroy :: proc(rt: ^Runtime) {
	delete(rt.side_cursor_pos)
	delete(rt.side_cursor_id)
	init_state_destroy(&rt.st)
}

runtime_unit_priority :: proc(st: ^Init_State, slot: int) -> i64 {
	u := &st.units[slot]
	if u.priority >= 0 { return i64(u.priority) }
	return i_u_prop_int(st, int(u.utype), "action-priority")
}

runtime_init_unit_priorities :: proc(rt: ^Runtime) {
	st := &rt.st
	hi: i64 = 9999
	lo: i64 = -1
	for ui := 0; ui < len(st.units_def.rows); ui += 1 {
		p := i_u_prop_int(st, ui, "action-priority")
		if p < hi { hi = p }
		if p > lo { lo = p }
	}
	for ui := 0; ui < len(st.units); ui += 1 {
		u := &st.units[ui]
		if !u.used || !u.extras_alloc { continue }
		p := i64(u.priority)
		if p < hi { hi = p }
		if p > lo { lo = p }
	}
	rt.highest_unit_priority = hi
	rt.lowest_unit_priority = lo
	rt.cur_unit_priority = hi
}

runtime_compose_actionvectors :: proc(rt: ^Runtime, turn_start: bool) {
	st := &rt.st
	if turn_start {
		rt.cur_unit_priority = rt.highest_unit_priority
	}
	for len(st.action_vectors) < len(st.sides) { append(&st.action_vectors, make([dynamic]i32)) }
	for si := 0; si < len(st.sides); si += 1 {
		vec := &st.action_vectors[si]
		clear(vec)
		if si >= len(st.side_lists) { continue }
		for s32 in st.side_lists[si] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.used { continue }
			if u.act_present && (u.initacp > 0 || i_u_prop_int(st, int(u.utype), "acp-independent") != 0) &&
				runtime_unit_priority(st, slot) == rt.cur_unit_priority {
				append(vec, i32(slot))
				if u.plan_present { u.plan_delayed = false }
			}
			if u.plan_present { u.plan_execs_this_turn = 0 }
		}
	}
}

runtime_to_state :: proc(rt: ^Runtime) -> Game_State {
	return init_state_to_game_state(&rt.st)
}

runtime_execute_parsed :: proc(rt: ^Runtime, cmd: ^Command_State) -> Command_Outcome {
	append(&rt.st.command_log, command_clone(cmd^))
	return command_execute(&rt.st, cmd)
}

runtime_execute_line :: proc(rt: ^Runtime, line: string) -> (outcome: Command_Outcome, cmd: Command_State, err: string) {
	cmd, err = parse_command_text(&rt.st, line)
	if err != "" { return outcome, cmd, err }
	outcome = runtime_execute_parsed(rt, &cmd)
	return outcome, cmd, ""
}

runtime_step_unit_plan :: proc(rt: ^Runtime, unit_id: i32) -> int {
	slot := action_find_unit_alive(&rt.st, unit_id)
	if slot < 0 { return 0 }
	return ph_execute_plan(&rt.st, slot)
}

runtime_unit_has_pending_action :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	return u.act_present && u.nextaction.kind != 0
}

runtime_unit_has_acp_left :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.act_present { return false }
	return u.acp > 0 || i_u_prop_int(st, int(u.utype), "acp-independent") != 0
}

runtime_unit_is_active :: proc(st: ^Init_State, slot: int) -> bool {
	return i_hu_in_play(st, slot) && i_hu_completed(st, slot)
}

// Historical kernel/run.c action_reaction_needed.
runtime_action_reaction_needed :: proc(st: ^Init_State, typ: i32, rslt: i32) -> bool {
	if rslt == RESULT_CAPTURE_SUCCEEDED || rslt == RESULT_OVERRUN_SUCCEEDED ||
		rslt == RESULT_BUILD_COMPLETED {
		return true
	}
	if rslt == RESULT_DONE {
		#partial switch Action_Index(typ) {
		case .Move, .Enter, .Disband, .Change_Type, .Change_Side:
			return true
		case .Attack, .Fire_At, .Fire_Into, .Detonate:
			if len(st.hist_events) > 0 {
				et := st.hist_events[len(st.hist_events) - 1].type
				if et == CM_H_UNIT_KILLED || et == CM_H_UNIT_CAPTURED { return true }
			}
		}
	}
	return false
}

// Mirrors kernel/run.c move_one_unit_multiple for the headless command lane.
// This is deterministic and bounded; turn-end/phase progression is owned by
// M8 and is not advanced here.
runtime_move_unit_multiple :: proc(rt: ^Runtime, slot: int, lim: int, plan_execs: ^int) -> int {
	st := &rt.st
	if slot < 0 || slot >= len(st.units) { return 0 }
	u := &st.units[slot]
	if !u.used || !u.alive { return 0 }
	if !u.act_present || (u.initacp < 1 && i_u_prop_int(st, int(u.utype), "acp-independent") == 0) {
		return 0
	}
	acp1 := u.acp
	num := 0
	buzz := 0
	for runtime_unit_is_active(st, slot) && runtime_unit_has_acp_left(st, slot) &&
		num < lim && buzz < lim {
		u = &st.units[slot]
		plan_ok := u.plan_present && !u.plan_asleep && !u.plan_reserve && !u.plan_delayed
		pending := runtime_unit_has_pending_action(st, slot)
		if !plan_ok && !pending { break }
		u = &st.units[slot]
		if !u.alive { break }
		if pending {
			action := u.nextaction
			u = &st.units[slot]
			st.ai_latest_action_x = u.x
			st.ai_latest_action_y = u.y
			rslt := action_execute(st, slot, action)
			st.ai_need_action_reaction = runtime_action_reaction_needed(st, action.kind, rslt)
			u = &st.units[slot]
			if u.act_present { u.nextaction = Action_State{} }
			num += 1
		} else if u.plan_present {
			// Standing orders get a chance even when the plan is asleep,
			// in reserve, or delayed (historical move_one_unit_multiple).
			if int(u.side) >= 0 && int(u.side) < len(st.sides) &&
				len(st.sides[int(u.side)].orders) > 0 &&
				len(st.units[slot].tasks) == 0 &&
				m9_execute_standing_order(st, slot, true) {
				rslt := ph_execute_plan(st, slot)
				if rslt > 0 && plan_execs != nil { plan_execs^ += rslt }
				buzz += 1
			}
			u = &st.units[slot]
			if u.plan_present && !ival_is_nil(u.plan_formation) &&
				m9_move_into_formation(st, slot) {
				rslt := ph_execute_plan(st, slot)
				if rslt > 0 && plan_execs != nil { plan_execs^ += rslt }
				buzz += 1
			}
			u = &st.units[slot]
			if !u.plan_present { break }
			if u.plan_wait || u.plan_asleep || u.plan_reserve || u.plan_delayed { break }
			rslt := ph_execute_plan(st, slot)
			if rslt > 0 && plan_execs != nil { plan_execs^ += rslt }
			buzz += 1
		} else {
			break
		}
		u = &st.units[slot]
		if u.act_present && u.acp == acp1 && num > 1 {
			u.nextaction = Action_State{}
			if u.plan_present { u.plan_type = PLAN_PASSIVE_INDEX }
		}
	}
	return num
}

runtime_all_sides_finished :: proc(st: ^Init_State) -> bool {
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.ingame && !s.finished_turn { return false }
	}
	return true
}

runtime_unit_still_acting :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !runtime_unit_is_active(st, slot) { return false }
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	s := &st.sides[int(u.side)]
	if !s.ingame || s.finished_turn { return false }
	if !runtime_unit_has_acp_left(st, slot) { return false }
	ut := int(u.utype)
	if ut >= 0 && ut < len(s.could_act_with) && s.could_act_with[ut] == 0 { return false }
	if u.plan_present && (u.plan_asleep || u.plan_reserve) { return false }
	if i_u_prop_int(st, ut, "acp-independent") != 0 { return true }
	if runtime_unit_has_pending_action(st, slot) { return true }
	if u.plan_present { return true }
	return false
}

runtime_unit_still_acting_no_plan :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !runtime_unit_is_active(st, slot) { return false }
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	s := &st.sides[int(u.side)]
	if !s.ingame || s.finished_turn { return false }
	if !runtime_unit_has_acp_left(st, slot) { return false }
	ut := int(u.utype)
	if ut >= 0 && ut < len(s.could_act_with) && s.could_act_with[ut] == 0 { return false }
	if i_u_prop_int(st, ut, "acp-independent") != 0 { return true }
	if runtime_unit_has_pending_action(st, slot) { return true }
	return false
}

runtime_side_units_still_acting :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if !s.ingame { return false }
	if side_slot < len(st.action_vectors) {
		for s32 in st.action_vectors[side_slot] {
			slot := int(s32)
			if runtime_unit_still_acting(st, slot) &&
				action_side_controls_unit(st, side_slot, slot) {
				return true
			}
		}
	}
	if len(st.advances.rows) > 0 && init_globals_get_int(st, "side-can-research") != 0 &&
		s.current_advance == -3 {
		for a := 0; a < len(st.advances.rows); a += 1 {
			if econ_side_can_research(st, side_slot, a) { return true }
		}
	}
	return false
}

runtime_run_turn_begin :: proc(rt: ^Runtime) -> bool {
	st := &rt.st
	if rt.turn_loop_active { return true }
	if st.beforestart {
		if !i_side_display_has_units(st) { return false }
		st.beforestart = false
		ph_record_event_n(st, 4, -1, nil)
		rt.at_turn_start = true
	}
	rt.turn_loop_total = 0
	rt.turn_loop_passes = 0
	ai_run_local_ai(st, 1, 20)
	rt.turn_loop_active = true
	return true
}

runtime_turn_loop_step_once :: proc(rt: ^Runtime) -> (progress_out: int, done: bool) {
	st := &rt.st
	if !rt.turn_loop_active { return 0, true }
	if st.endofgame {
		rt.turn_loop_active = false
		return 0, true
	}

		// Historical run_game() clears need_ai_planning at entry, before
		// turn-start may set it again; AI-phase force_replan requests do
		// not survive into the next pass's planning block.
		st.ai_need_planning = false
		last_taskexecs := st.ai_taskexecs
		// Historical run_game() resets taskexecs at entry of every call;
		// last_taskexecs observes the preceding call's count.
		st.ai_taskexecs = 0
		progress := 0
		numacted := 0
		planexecs := 0
		numother := 0
		if rt.at_turn_start {
			i_run_turn_start(st)
			runtime_compose_actionvectors(rt, true)
			rt.at_turn_start = false
			numother += 1
			progress += 1
			sc_test_for_game_end(st)
			if !st.endofgame {
				st.ai_need_init_turn = true
				st.ai_need_planning = true
			}
		} else if runtime_all_sides_finished(st) {
			i_run_turn_end(st)
			rt.at_turn_start = true
			st.ai_need_finish_movement = true
			numother += 1
			progress += 1
			sc_test_for_game_end(st)
		} else {
			econ_run_side_research(st)
			if last_taskexecs > 0 {
				for ui := 0; ui < len(st.units); ui += 1 {
					if !st.units[ui].plan_present { continue }
					if ai_controlled(st, ui) {
						st.units[ui].plan_last_task_outcome = i32(Task_Outcome.Unknown)
					}
				}
			}
			use_pri := init_globals_get_int(st, "use-side-priority") != 0
			for si := 0; si < len(st.sides); si += 1 {
				s := &st.sides[si]
				if use_pri && s.priority != st.curpriority { continue }
				if si >= len(st.action_vectors) { continue }
				// Historical side_move_some_units iterates the live action
				// vector; units completed mid-scan are appended and processed
				// in the same scan. The action limit (99) applies per side
				// and counts acted/pending actions, not plan executions.
				for len(rt.side_cursor_pos) <= si {
					append(&rt.side_cursor_pos, 0)
					append(&rt.side_cursor_id, 0)
				}
				side_num := 0
				cursor0 := 0
				if rt.side_cursor_pos[si] >= 0 && rt.side_cursor_pos[si] < len(st.action_vectors[si]) {
					cslot := int(st.action_vectors[si][rt.side_cursor_pos[si]])
					if cslot >= 0 && cslot < len(st.units) && st.units[cslot].id == rt.side_cursor_id[si] {
						cursor0 = rt.side_cursor_pos[si]
					}
				}
				found_any := false
				num_following := 0
				stopped_at_limit := false
				for retry := 0; retry < 3; retry += 1 {
					found_any = false
					num_following = 0
					// Historical goto try_again preserves num across wrap.
					num_could_act := 0
					num_delayed := 0
					idx := cursor0
					for idx < len(st.action_vectors[si]) {
						slot := int(st.action_vectors[si][idx])
						if slot < 0 || slot >= len(st.units) { idx += 1; continue }
						u := &st.units[slot]
						if !u.used || !u.alive || !u.act_present { idx += 1; continue }
						if !runtime_unit_has_acp_left(st, slot) { idx += 1; continue }
						if u.plan_present && u.plan_delayed {
							num_could_act += 1
							num_delayed += 1
							idx += 1
							continue
						}
						if u.plan_present && !ival_is_nil(u.plan_formation) && runtime_unit_still_acting(st, slot) {
							num_following += 1
						}
						// Formation adjust precheck (kernel/run.c side_move_some_units).
						if runtime_unit_is_active(st, slot) && s.ingame && !s.finished_turn &&
							runtime_unit_has_acp_left(st, slot) && u.plan_present &&
							!ival_is_nil(u.plan_formation) && !m9_is_in_formation(st, slot) {
							plans := 0
							acted := runtime_move_unit_multiple(rt, slot, 99 - side_num, &plans)
							side_num += acted
							planexecs += plans
							found_any = true
							u = &st.units[slot]
						}
						// Standing-order precheck.
						if len(s.orders) > 0 && u.plan_present && len(u.tasks) == 0 &&
							m9_execute_standing_order(st, slot, false) {
							ph_set_waiting_for_tasks(st, slot, false)
							plans := 0
							acted := runtime_move_unit_multiple(rt, slot, 99 - side_num, &plans)
							side_num += acted
							planexecs += plans
							found_any = true
							u = &st.units[slot]
						}
						if runtime_unit_still_acting(st, slot) && u.plan_present && !u.plan_wait {
							plans := 0
							acted := runtime_move_unit_multiple(rt, slot, 99 - side_num, &plans)
							side_num += acted
							planexecs += plans
							found_any = true
						} else if runtime_unit_still_acting_no_plan(st, slot) {
							if runtime_unit_has_pending_action(st, slot) ||
								(u.plan_present && len(u.tasks) > 0) {
								plans := 0
								acted := runtime_move_unit_multiple(rt, slot, 99 - side_num, &plans)
								side_num += acted
								planexecs += plans
								found_any = true
							}
						}
						if side_num >= 99 {
							rt.side_cursor_pos[si] = idx
							rt.side_cursor_id[si] = u.id if found_any else 0
							stopped_at_limit = true
							break
						}
						num_could_act += 1
						idx += 1
					}
					if stopped_at_limit { break }
					if !found_any && cursor0 > 0 && retry == 0 {
						cursor0 = 0
						continue
					}
					if num_could_act == 0 { break }
					if !found_any && num_could_act - num_delayed <= 0 {
						if retry < 2 {
							for s32 in st.action_vectors[si] {
								sslot := int(s32)
								if sslot >= 0 && sslot < len(st.units) && st.units[sslot].plan_present {
									st.units[sslot].plan_delayed = false
								}
							}
							cursor0 = 0
							continue
						}
					}
					break
				}
				if !stopped_at_limit {
					rt.side_cursor_pos[si] = 0
					rt.side_cursor_id[si] = 0
				}
				if num_following > 0 {
					for s32 in st.action_vectors[si] {
						sslot := int(s32)
						if sslot < 0 || sslot >= len(st.units) { continue }
						uu := &st.units[sslot]
						if uu.plan_present && !ival_is_nil(uu.plan_formation) &&
							runtime_unit_still_acting(st, sslot) && len(uu.tasks) == 0 {
							ph_set_waiting_for_tasks(st, sslot, true)
						}
					}
				}
				numacted += side_num
			}
			if rt.cur_unit_priority < rt.lowest_unit_priority {
				bump := true
				for si := 0; si < len(st.sides); si += 1 {
					s := &st.sides[si]
					if !s.finished_turn && runtime_side_units_still_acting(st, si) {
						bump = false
					}
				}
				if bump {
					rt.cur_unit_priority += 1
					runtime_compose_actionvectors(rt, false)
					numother += 1
				}
			} else {
				for si := 0; si < len(st.sides); si += 1 {
					s := &st.sides[si]
					if s.finished_turn { continue }
					if (!runtime_side_units_still_acting(st, si) && s.autofinish) ||
						(!sc_side_has_display(st, si) && !sc_side_has_ai(st, si)) {
						sc_finish_turn(st, si)
						numother += 1
					}
				}
			}
			progress = numacted + planexecs + int(st.ai_taskexecs) + numother
			sc_test_for_game_end(st)
		}
		if st.need_post_event_scores {
			sc_check_post_event_scores(st)
		}
		rt.turn_loop_total += progress
		if st.endofgame || progress == 0 {
			rt.turn_loop_active = false
			return progress, true
		}
		ai_run_local_ai(st, 2, 20)
		rt.turn_loop_passes += 1
		if rt.turn_loop_passes >= 4000 {
			rt.turn_loop_active = false
			return progress, true
		}
		return progress, false

}

runtime_turn_loop_active :: proc(rt: ^Runtime) -> bool {
	return rt.turn_loop_active
}

runtime_turn_loop_step :: proc(rt: ^Runtime, max_passes: int = 1) -> (done: bool, progressed: int) {
	if !rt.turn_loop_active { return true, 0 }
	passes := 0
	for passes < max_passes && rt.turn_loop_active {
		p, d := runtime_turn_loop_step_once(rt)
		progressed += p
		passes += 1
		if d { break }
	}
	return !rt.turn_loop_active, progressed
}

runtime_run_turn :: proc(rt: ^Runtime) -> int {
	if !runtime_run_turn_begin(rt) { return 0 }
	for rt.turn_loop_active {
		_, done := runtime_turn_loop_step_once(rt)
		if done { break }
	}
	return rt.turn_loop_total
}

runtime_dump_full :: proc(rt: ^Runtime) -> string {
	return dump_full_state(&rt.st)
}

runtime_action_line :: proc(rt: ^Runtime, actor_id: i32, action: Action_State, result: i32) -> string {
	slot := action_find_unit_alive(&rt.st, actor_id)
	if slot < 0 { return fmt_aprintf_noop() }
	return action_result_line(&rt.st, slot, action, result)
}

runtime_action_line_outcome :: proc(rt: ^Runtime, out: ^Command_Outcome) -> string {
	if out.pre_action_valid {
		prefix := string(out.pre_action_text[:out.pre_action_len])
		return fmt.aprintf("%s - %s", prefix, action_result_name(out.result_code))
	}
	slot := action_find_unit_alive(&rt.st, out.actor_id)
	if slot < 0 { slot = mv_find_unit_dead_or_alive(&rt.st, out.actor_id) }
	if slot < 0 { return fmt_aprintf_noop() }
	if !out.actor_pre_valid {
		return action_result_line(&rt.st, slot, out.action, out.result_code)
	}
	u := &rt.st.units[slot]
	sx := u.x; sy := u.y; sz := u.z; str := u.transport_id
	ut := u.utype; side := u.side
	u.x = out.actor_pre_x; u.y = out.actor_pre_y; u.z = out.actor_pre_z
	u.transport_id = out.actor_pre_transport_id
	u.utype = out.actor_pre_utype
	u.side = out.actor_pre_side
	line := action_result_line(&rt.st, slot, out.action, out.result_code)
	u = &rt.st.units[slot]
	u.x = sx; u.y = sy; u.z = sz; u.transport_id = str
	u.utype = ut; u.side = side
	return line
}

fmt_aprintf_noop :: proc() -> string {
	return strings.clone("no unit")
}

Query_Unit_Result :: struct {
	found:             bool,
	id:                i32,
	utype:             i32,
	utype_name:        string, // borrowed from initialized type table
	side_id:           i32,
	x:                 i32,
	y:                 i32,
	z:                 i32,
	hp:                i32,
	acp:               i32,
	init_acp:          i32,
	alive:             bool,
	actor_present:     bool,
	has_plan:          bool,
	plan_type:         i32,
	plan_type_name:    string,
	asleep:            bool,
	reserve:           bool,
	delayed:           bool,
	waiting_for_tasks: bool,
	ai_control:        bool,
	task_count:        int,
	next_action_kind:  i32,
	from_view:         bool,
	view_date:         i32,
	view_complete:     bool,
	view_size:         i32,
	hp_max:            i32,
	transport_uid:     i32,
	occupant_count:    i32,
}

runtime_query_unit :: proc(rt: ^Runtime, unit_id: i32) -> Query_Unit_Result {
	q := Query_Unit_Result{}
	slot := -1
	for i := len(rt.st.units) - 1; i >= 0; i -= 1 {
		if rt.st.units[i].used && rt.st.units[i].id == unit_id { slot = i; break }
	}
	if slot < 0 { return q }
	u := &rt.st.units[slot]
	q.found = true
	q.id = u.id
	q.utype = u.utype
	if int(u.utype) >= 0 && int(u.utype) < len(rt.st.units_def.rows) {
		q.utype_name = rt.st.units_def.rows[u.utype].name
	}
	if int(u.side) >= 0 && int(u.side) < len(rt.st.sides) {
		q.side_id = rt.st.sides[u.side].id
	}
	q.x = u.x; q.y = u.y; q.z = u.z
	q.hp = u.hp; q.acp = u.acp; q.init_acp = u.initacp
	q.hp_max = i32(i_u_prop_int(&rt.st, int(u.utype), "hp-max"))
	q.transport_uid = -1
	q.occupant_count = 0
	if int(u.transport_id) >= 0 && int(u.transport_id) < len(rt.st.units) {
		tr := &rt.st.units[int(u.transport_id)]
		if tr.used && tr.alive { q.transport_uid = tr.id }
	}
	for &other, oi in rt.st.units {
		if !other.used || !other.alive || oi == slot { continue }
		if int(other.transport_id) == slot { q.occupant_count += 1 }
	}
	q.alive = u.alive
	q.actor_present = u.act_present
	q.has_plan = u.plan_present
	q.plan_type = u.plan_type
	if u.plan_type >= 0 && int(u.plan_type) < len(gdl.PLAN_DEFS) {
		q.plan_type_name = gdl.PLAN_DEFS[u.plan_type]
	}
	q.asleep = u.plan_asleep
	q.reserve = u.plan_reserve
	q.delayed = u.plan_delayed
	q.waiting_for_tasks = u.plan_wait
	q.ai_control = u.plan_aicontrol
	q.task_count = len(u.tasks)
	q.next_action_kind = u.nextaction.kind
	return q
}

Query_Plan_Result :: struct {
	found:                 bool,
	present:               bool,
	kind:                  i32,
	kind_name:             string,
	asleep:                bool,
	reserve:               bool,
	delayed:               bool,
	waiting_for_tasks:     bool,
	ai_control:            bool,
	supply_alarm:          bool,
	supply_is_low:         bool,
	waiting_for_transport: bool,
	last_result:           i32,
	last_task_outcome:     Task_Outcome,
	execs_this_turn:       i32,
	tasks:                 [dynamic]Task_State,
}

runtime_query_plan :: proc(rt: ^Runtime, unit_id: i32) -> Query_Plan_Result {
	q := Query_Plan_Result{tasks = make([dynamic]Task_State)}
	slot := -1
	for i := len(rt.st.units) - 1; i >= 0; i -= 1 {
		if rt.st.units[i].used && rt.st.units[i].id == unit_id { slot = i; break }
	}
	if slot < 0 { return q }
	u := &rt.st.units[slot]
	q.found = true
	q.present = u.plan_present
	q.kind = u.plan_type
	if u.plan_type >= 0 && int(u.plan_type) < len(gdl.PLAN_DEFS) {
		q.kind_name = gdl.PLAN_DEFS[u.plan_type]
	}
	q.asleep = u.plan_asleep
	q.reserve = u.plan_reserve
	q.delayed = u.plan_delayed
	q.waiting_for_tasks = u.plan_wait
	q.ai_control = u.plan_aicontrol
	q.supply_alarm = u.plan_supply_alarm
	q.supply_is_low = u.plan_supply_is_low
	q.waiting_for_transport = u.plan_wait_transport
	q.last_result = u.plan_lastresult
	q.last_task_outcome = Task_Outcome(u.plan_last_task_outcome)
	q.execs_this_turn = u.plan_execs_this_turn
	for t in u.tasks { append(&q.tasks, t) }
	return q
}

query_plan_result_destroy :: proc(q: ^Query_Plan_Result) {
	delete(q.tasks)
	q^ = {}
}

Query_Cell_Result :: struct {
	in_area:      bool,
	terrain_type: i32,
	elevation:    i32,
	has_people:   bool,
	people_side:  i32,
	has_control:  bool,
	control_side: i32,
	from_view:    bool,
	visible:      bool,
}

runtime_query_cell :: proc(rt: ^Runtime, x, y: i32) -> Query_Cell_Result {
	q := Query_Cell_Result{terrain_type = -1, people_side = -1, control_side = -1}
	if !i_in_area(&rt.st, x, y) { return q }
	q.in_area = true
	q.terrain_type = i_terrain_at(&rt.st, x, y)
	if i_inside_area(&rt.st, x, y) {
		idx := int(y) * int(rt.st.area.width) + int(i_wrapx(&rt.st, x))
		if idx >= 0 && idx < len(rt.st.elevations) { q.elevation = i32(rt.st.elevations[idx]) }
		if idx >= 0 && idx < len(rt.st.people) {
			q.has_people = true
			q.people_side = i32(rt.st.people[idx])
		}
		if idx >= 0 && idx < len(rt.st.control) {
			q.has_control = true
			q.control_side = i32(rt.st.control[idx])
		}
	}
	return q
}

runtime_query_action :: proc(rt: ^Runtime, actor_id: i32, action: Action_State) -> Action_Query {
	slot := action_find_unit_alive(&rt.st, actor_id)
	if slot < 0 {
		q := Action_Query{action = action, result = RESULT_ERROR}
		q.check_implemented = action_check_implemented(action.kind)
		q.do_implemented = action_do_implemented(action.kind)
		return q
	}
	return action_query(&rt.st, slot, action)
}


runtime_format_units :: proc(rt: ^Runtime) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for i := 0; i < len(rt.st.units); i += 1 {
		u := &rt.st.units[i]
		if !u.used { continue }
		q := runtime_query_unit(rt, u.id)
		fmt.sbprintf(&b, "unit %d type=%s side=%d x=%d y=%d z=%d hp=%d acp=%d init-acp=%d alive=%v actor=%v plan=%v/%s tasks=%d asleep=%v reserve=%v delayed=%v wait=%v\n",
			q.id, q.utype_name, q.side_id, q.x, q.y, q.z, q.hp, q.acp, q.init_acp,
			q.alive, q.actor_present, q.has_plan, q.plan_type_name, q.task_count,
			q.asleep, q.reserve, q.delayed, q.waiting_for_tasks)
	}
	return strings.clone(strings.to_string(b))
}


runtime_query_unit_for_side :: proc(rt: ^Runtime, viewer_side_id: i32, unit_id: i32) -> Query_Unit_Result {
	viewer_slot := i_sim_side_slot_by_id(&rt.st, viewer_side_id)
	if viewer_slot < 0 { return Query_Unit_Result{} }
	slot := -1
	for i := len(rt.st.units) - 1; i >= 0; i -= 1 {
		if rt.st.units[i].used && rt.st.units[i].alive && rt.st.units[i].id == unit_id {
			slot = i
			break
		}
	}
	if slot >= 0 && int(rt.st.units[slot].side) == viewer_slot {
		return runtime_query_unit(rt, unit_id)
	}
	p, ok := projection_build(&rt.st, viewer_side_id)
	if !ok { return Query_Unit_Result{} }
	defer projection_clear(&p)
	for e in p.unit_views {
		if e.uid != unit_id { continue }
		q := Query_Unit_Result{}
		q.found = true
		q.id = e.uid
		q.utype = e.utype
		if e.utype >= 0 && int(e.utype) < len(rt.st.units_def.rows) {
			q.utype_name = rt.st.units_def.rows[e.utype].name
		}
		q.side_id = e.siden
		q.x = e.x; q.y = e.y; q.z = 0
		q.alive = true
		q.from_view = true
		q.view_date = e.date
		q.view_complete = e.complete != 0
		q.view_size = e.size
		q.hp_max = i32(i_u_prop_int(&rt.st, int(e.utype), "hp-max"))
		q.transport_uid = e.transport_uid
		q.occupant_count = e.occupant_count
		return q
	}
	return Query_Unit_Result{}
}

runtime_query_cell_for_side :: proc(rt: ^Runtime, viewer_side_id: i32, x, y: i32) -> Query_Cell_Result {
	q := Query_Cell_Result{terrain_type = -1, people_side = -1, control_side = -1,
		from_view = true}
	if !i_in_area(&rt.st, x, y) { return q }
	q.in_area = true
	p, ok := projection_build(&rt.st, viewer_side_id)
	if !ok { return q }
	defer projection_clear(&p)
	w := int(p.geometry.width)
	h := int(p.geometry.height)
	idx := int(i_wrapx(&rt.st, x)) + int(y) * w
	tv: i16 = 0
	if idx >= 0 && idx < len(p.terrain_view) { tv = p.terrain_view[idx] }
	if tv <= 0 { return q }
	q.visible = true
	q.terrain_type = i32(tv) - 1
	// Elevation is only revealed where terrain is known.
	if rt.st.elev_def {
		idx2 := int(y) * int(rt.st.area.height) + int(i_wrapx(&rt.st, x))
		_ = idx2
		// elevation layer uses same cell indexing convention
		eidx := i_cell_index(&rt.st, x, y)
		if eidx >= 0 && eidx < len(rt.st.elevations) { q.elevation = i32(rt.st.elevations[eidx]) }
	}
	if rt.st.people_def && i_x_inside_area(&rt.st, x, y) {
		pidx := i_cell_index(&rt.st, x, y)
		if pidx >= 0 && pidx < len(rt.st.people) {
			q.has_people = true
			q.people_side = i32(rt.st.people[pidx])
		}
	}
	if rt.st.control_def && i_x_inside_area(&rt.st, x, y) {
		cidx := i_cell_index(&rt.st, x, y)
		if cidx >= 0 && cidx < len(rt.st.control) {
			q.has_control = true
			q.control_side = i32(rt.st.control[cidx])
		}
	}
	_ = h
	return q
}

runtime_format_units_for_side :: proc(rt: ^Runtime, viewer_side_id: i32) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	p, ok := projection_build(&rt.st, viewer_side_id)
	if !ok { return strings.clone("") }
	defer projection_clear(&p)
	// Own units with full detail.
	for ou in p.own_units {
		fmt.sbprintf(&b, "unit %d type=%s side=%d x=%d y=%d z=%d hp=%d acp=%d init-acp=%d alive=%v actor=%v plan=%v/%s tasks=%d asleep=%v reserve=%v delayed=%v wait=%v\n",
			ou.id, rt.st.units_def.rows[ou.utype].name if ou.utype >= 0 && int(ou.utype) < len(rt.st.units_def.rows) else "?",
			ou.side_id, ou.x, ou.y, ou.z, ou.hp, ou.acp, ou.init_acp,
			ou.alive, ou.actor_present, ou.plan_type != 0,
			gdl.PLAN_DEFS[ou.plan_type] if ou.plan_type >= 0 && int(ou.plan_type) < len(gdl.PLAN_DEFS) else "?",
			ou.task_count, ou.plan_asleep, ou.plan_reserve, ou.plan_delayed, ou.plan_wait)
	}
	// Foreign visible units from views only (no private state).
	own_ids := make(map[i32]bool)
	defer delete(own_ids)
	for ou in p.own_units { own_ids[ou.id] = true }
	for e in p.unit_views {
		if own_ids[e.uid] { continue }
		tname := "?"
		if e.utype >= 0 && int(e.utype) < len(rt.st.units_def.rows) {
			tname = rt.st.units_def.rows[e.utype].name
		}
		fmt.sbprintf(&b, "unit %d type=%s side=%d x=%d y=%d z=0 hp=0 acp=0 init-acp=0 alive=true actor=false plan=false/? tasks=0 asleep=false reserve=false delayed=false wait=false view-date=%d\n",
			e.uid, tname, e.siden, e.x, e.y, e.date)
	}
	return strings.clone(strings.to_string(b))
}
