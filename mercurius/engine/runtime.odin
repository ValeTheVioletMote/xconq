package engine

import "core:strings"

import "mercurius:gdl"

// Exported headless runtime wrapper around the authoritative initialized
// historical state. M4 exposes command execution, plan/task stepping, and
// legality/unit/plan/cell queries without any window or UI dependency.

Runtime :: struct {
	st: Init_State,
}

runtime_init :: proc(lib_root, module: string, seed: u64, variants: []string) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	err = init_run(&rt.st, lib_root, module, seed, variants)
	return rt, err
}

runtime_init_game :: proc(lib_root, game_path: string, seed: u64) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	err = init_run_game_file(&rt.st, lib_root, game_path, seed)
	return rt, err
}

runtime_destroy :: proc(rt: ^Runtime) {
	init_state_destroy(&rt.st)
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

runtime_action_line :: proc(rt: ^Runtime, actor_id: i32, action: Action_State, result: i32) -> string {
	slot := action_find_unit_alive(&rt.st, actor_id)
	if slot < 0 { return fmt_aprintf_noop() }
	return action_result_line(&rt.st, slot, action, result)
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
