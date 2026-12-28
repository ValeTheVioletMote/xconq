package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Structured UI wrappers for non-core command surfaces: unit orders, plans,
// tasks, standing orders, side controls, doctrines, and agreements. Every
// mutation still flows through the authoritative engine structures/command
// dispatcher; UI code never duplicates rule validation.

UI_Order_Info :: struct {
	name:      string, // borrowed static command name
	label:     string, // borrowed static label
	available: bool,
}

UI_Agreement_Info :: struct {
	id:         i32,
	name:       string, // owned
	state:      i32,
	state_name: string, // borrowed static
	term_count: int,
}

UI_Standing_Order_Info :: struct {
	summary: string, // owned human-readable summary
}

ui_cmd_result_reject :: proc(rt: ^Runtime, side_id: i32, reason: Reject_Reason) -> Net_Command_Result {
	res: Net_Command_Result
	res.side_id = side_id
	res.turn = runtime_net_turn(rt)
	res.status = .Rejected
	res.reason = reason
	res.display_line = fmt_reject_line(reason)
	return res
}

ui_cmd_result_line :: proc(
	rt: ^Runtime,
	side_id: i32,
	name: string,
	status: Command_Status,
	line: string,
) -> Net_Command_Result {
	res: Net_Command_Result
	res.side_id = side_id
	res.turn = runtime_net_turn(rt)
	res.status = status
	res.command_name = strings.clone(name)
	res.display_line = strings.clone(line)
	res.executed = true
	return res
}

ui_side_slot_valid :: proc(st: ^Init_State, side_slot: int) -> bool {
	return side_slot >= 0 && side_slot < len(st.sides)
}

ui_unit_controlled :: proc(rt: ^Runtime, side_id, unit_id: i32) -> (side_slot, slot: int, ok: bool) {
	st := &rt.st
	slot = action_find_unit_alive(st, unit_id)
	side_slot = runtime_net_find_side_slot(rt, side_id)
	if slot < 0 || side_slot < 0 { return side_slot, slot, false }
	if !ui_side_slot_valid(st, side_slot) { return side_slot, slot, false }
	if !action_side_controls_unit(st, side_slot, slot) { return side_slot, slot, false }
	return side_slot, slot, true
}

ui_unit_order_available :: proc(rt: ^Runtime, side_slot, slot: int, name: string) -> bool {
	st := &rt.st
	if slot < 0 || slot >= len(st.units) || !st.units[slot].used || !st.units[slot].alive { return false }
	if st.endofgame { return false }
	u := &st.units[slot]
	switch name {
	case "return", "sleep", "reserve", "idle", "delay", "auto", "clear-plan":
		return u.plan_present
	case "wake":
		return true
	case "embark":
		return mv_embarkation_unit_for(st, slot) >= 0
	case "disembark":
		if u.transport_id >= 0 { return true }
		return i_type_can_occupy_cell(st, int(u.utype), u.x, u.y)
	case "replan":
		for &v in st.units {
			if v.used && v.plan_present && i_hu_in_play(st, action_find_unit_alive(st, v.id)) && int(v.side) == side_slot {
				return true
			}
		}
		return false
	}
	return false
}

UI_ORDER_TABLE := [?]struct{ name, label: string }{
	{"return", "Return"},
	{"wake", "Wake"},
	{"sleep", "Sleep"},
	{"reserve", "Reserve (skip turn)"},
	{"idle", "Idle"},
	{"delay", "Delay (skip for now)"},
	{"auto", "Auto"},
	{"clear-plan", "Clear Plan"},
	{"embark", "Embark"},
	{"disembark", "Disembark"},
	{"replan", "Replan Side"},
}

runtime_ui_order_choices :: proc(rt: ^Runtime, side_id, unit_id: i32) -> []UI_Order_Info {
	out := make([dynamic]UI_Order_Info)
	side_slot, slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return out[:] }
	for row in UI_ORDER_TABLE {
		append(&out, UI_Order_Info{
			name = row.name,
			label = row.label,
			available = ui_unit_order_available(rt, side_slot, slot, row.name),
		})
	}
	return out[:]
}

runtime_ui_output_loop :: proc(rt: ^Runtime) {
	if rt.defer_turn_loop {
		_ = runtime_run_turn_begin(rt)
	} else {
		_ = runtime_run_turn(rt)
	}
}

runtime_ui_execute_unit_order :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	name: string,
) -> Net_Command_Result {
	side_slot, slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit) }
	if !ui_unit_order_available(rt, side_slot, slot, name) {
		return ui_cmd_result_reject(rt, side_id, .ActionResultRejected)
	}
	cmd := Command_State{
		side_id = side_id,
		unit_id = unit_id,
		verb_kind = .Named_Command,
		name = strings.clone(name),
		prefix = -1,
		raw_args = strings.clone(""),
		class = .Plan_Control,
		verb_index = -1,
	}
	if cidx, found := command_lookup(name); found { cmd.verb_index = cidx }
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_execute_side_command :: proc(
	rt: ^Runtime,
	side_id: i32,
	name: string,
	raw_args := "",
) -> Net_Command_Result {
	cmd := Command_State{
		side_id = side_id,
		unit_id = -1,
		verb_kind = .Named_Command,
		name = strings.clone(name),
		prefix = -1,
		raw_args = strings.clone(raw_args),
		class = command_classify_name(name),
		verb_index = -1,
	}
	if cidx, found := command_lookup(name); found { cmd.verb_index = cidx }
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_plan_choices :: proc(rt: ^Runtime, side_id, unit_id: i32) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	_, slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return out[:] }
	if !rt.st.units[slot].plan_present { return out[:] }
	for p, pi in gdl.PLAN_DEFS {
		if pi == 0 { continue }
		append(&out, UI_Choice{value = i32(pi), legal = true})
	}
	return out[:]
}

runtime_ui_set_unit_plan :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	plan_kind: i32,
) -> Net_Command_Result {
	if plan_kind < 0 || int(plan_kind) >= len(gdl.PLAN_DEFS) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	_, slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit) }
	if !rt.st.units[slot].plan_present {
		return ui_cmd_result_reject(rt, side_id, .NoPlan)
	}
	ph_set_unit_plan_type(&rt.st, slot, plan_kind)
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "plan", .Accepted,
		fmt.tprintf("ok plan %s", gdl.PLAN_DEFS[plan_kind]))
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_task_choices :: proc(rt: ^Runtime, side_id, unit_id: i32) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	_, _, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return out[:] }
	for def, i in gdl.TASK_DEFS {
		if i == 0 { continue }
		append(&out, UI_Choice{value = i32(i), legal = true})
		_ = def.name
	}
	return out[:]
}

runtime_ui_init_task_defaults :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	task_kind: i32,
	args: ^[MAX_TASK_ARGS]i32,
) {
	_ = rt
	_ = side_id
	args^ = {}
	if task_kind < 0 || int(task_kind) >= len(gdl.TASK_DEFS) { return }
	argtypes := gdl.TASK_DEFS[task_kind].argtypes
	for i := 0; i < len(argtypes) && i < MAX_TASK_ARGS; i += 1 {
		switch argtypes[i] {
		case 'U': args[i] = unit_id
		case 'c': args[i] = MV_EITHERWAY
		case 'n': args[i] = 1
		}
	}
}

runtime_ui_task_arg_choices :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	task_kind: i32,
	slot_index: int,
) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	_, actor_slot, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return out[:] }
	_ = actor_slot
	if task_kind < 0 || int(task_kind) >= len(gdl.TASK_DEFS) { return out[:] }
	argtypes := gdl.TASK_DEFS[task_kind].argtypes
	if slot_index < 0 || slot_index >= len(argtypes) { return out[:] }
	st := &rt.st
	switch argtypes[slot_index] {
	case 'm':
		for m := 0; m < len(st.materials.rows); m += 1 {
			append(&out, UI_Choice{value = i32(m), legal = true})
		}
		append(&out, UI_Choice{value = -1, legal = true})
	case 'u':
		for u := 0; u < len(st.units_def.rows); u += 1 {
			append(&out, UI_Choice{value = i32(u), legal = true})
		}
	case 't':
		for t := 0; t < len(st.terrain.rows); t += 1 {
			append(&out, UI_Choice{value = i32(t), legal = true})
		}
	case 'd':
		for d := 0; d < int(NUMDIRS); d += 1 {
			append(&out, UI_Choice{value = i32(d), legal = true})
		}
	case 'c':
		for c := i32(0); c <= 4; c += 1 {
			append(&out, UI_Choice{value = c, legal = true})
		}
	case 'S':
		for s in st.sides {
			if s.id > 0 && s.ingame { append(&out, UI_Choice{value = s.id, legal = true}) }
		}
	case 'U':
		uids := ui_collect_unit_ids_for_ui(rt, side_id)
		defer delete(uids)
		for uid in uids { append(&out, UI_Choice{value = uid, legal = true}) }
	}
	return out[:]
}

runtime_ui_execute_task :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	task_kind: i32,
	args: []i32,
) -> Net_Command_Result {
	if task_kind <= 0 || int(task_kind) >= len(gdl.TASK_DEFS) {
		return ui_cmd_result_reject(rt, side_id, .UnknownTask)
	}
	def := gdl.TASK_DEFS[task_kind]
	cmd := Command_State{
		side_id = side_id,
		unit_id = unit_id,
		verb_kind = .Task,
		name = strings.clone(def.name),
		prefix = -1,
		class = .Core_Task,
		verb_index = task_kind,
		arg_count = i32(len(def.argtypes)),
	}
	for i := 0; i < len(def.argtypes) && i < MAX_TASK_ARGS; i += 1 {
		if i < len(args) { cmd.args[i] = args[i] }
	}
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_side_choices :: proc(rt: ^Runtime, ingame_only := true) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	for &s, si in rt.st.sides {
		if s.id <= 0 { continue }
		if ingame_only && !s.ingame { continue }
		append(&out, UI_Choice{value = s.id, legal = s.ingame})
		_ = si
	}
	return out[:]
}

runtime_ui_set_side_ai :: proc(rt: ^Runtime, side_id: i32, ai_type: string) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	typ := strings.trim_space(ai_type)
	if len(typ) == 0 { typ = "none" }
	if typ != "none" && typ != "ai" && typ != "mplayer" {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	if ai_side_player(st, side_slot) == nil { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	ai_set_side_ai(st, side_slot, typ)
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "ai", .Accepted, fmt.tprintf("ok ai %s", typ))
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_side_draw :: proc(rt: ^Runtime, side_id: i32, willing: bool) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	_ = m9_set_willing_to_draw(st, side_slot, willing)
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "draw", .Accepted,
		"ok draw" if willing else "ok draw off")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_side_trusted :: proc(rt: ^Runtime, side_id, target_side_id: i32) -> bool {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return false }
	target := runtime_net_find_side_slot(rt, target_side_id)
	if target < 0 { return false }
	trusts := st.sides[side_slot].trusts
	if target >= len(trusts) { return false }
	return trusts[target] != 0
}

runtime_ui_side_trust :: proc(rt: ^Runtime, side_id, target_side_id: i32, trust: bool) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	target_slot := runtime_net_find_side_slot(rt, target_side_id)
	if side_slot < 0 || target_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	if side_slot == target_slot { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	val: i32 = 1 if trust else 0
	if !m9_set_trust(st, side_slot, target_slot, val) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	runtime_ui_output_loop(rt)
	name := "trust" if trust else "distrust"
	res := ui_cmd_result_line(rt, side_id, name, .Accepted, fmt.tprintf("ok %s", name))
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_side_submit :: proc(rt: ^Runtime, side_id, target_side_id: i32, release: bool) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	target_slot := runtime_net_find_side_slot(rt, target_side_id)
	if side_slot < 0 || target_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	if side_slot == target_slot { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	if !release {
		if !m9_set_controlled_by(st, side_slot, target_slot, true) {
			return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
		}
		runtime_ui_output_loop(rt)
		res := ui_cmd_result_line(rt, side_id, "submit", .Accepted, "ok submit")
		res.turn = runtime_net_turn(rt)
		return res
	}
	// Release target side from this side when possible; otherwise release this
	// side from the target controller (both directions allowed in UI control).
	ok := false
	if st.sides[target_slot].controlled_by_id == side_id ||
		st.sides[target_slot].controlled_by == side_id {
		ok = m9_set_controlled_by(st, target_slot, side_slot, false)
	} else if st.sides[side_slot].controlled_by_id == target_side_id ||
		st.sides[side_slot].controlled_by == target_side_id {
		ok = m9_set_controlled_by(st, side_slot, target_slot, false)
	}
	if !ok { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "release", .Accepted, "ok release")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_side_resign :: proc(rt: ^Runtime, side_id: i32) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	if st.endofgame { return ui_cmd_result_reject(rt, side_id, .GameOver) }
	if !st.sides[side_slot].ingame { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	m9_notify_all_of_resignation(st, side_slot, -1)
	sc_side_loses(st, side_slot, -1, -1)
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "resign", .Accepted, "ok resign")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_standing_order_add :: proc(
	rt: ^Runtime,
	side_id: i32,
	utype_index: i32,
	condtype: i32,
	a1, a2, a3: i32,
	task_kind: i32,
	task_args: []i32,
) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	if st.endofgame { return ui_cmd_result_reject(rt, side_id, .GameOver) }
	nu := len(st.units_def.rows)
	if utype_index < -1 || utype_index >= i32(nu) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	if condtype < i32(SOrder_Cond.At) || condtype > i32(SOrder_Cond.Near) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	if task_kind <= 0 || int(task_kind) >= len(gdl.TASK_DEFS) {
		return ui_cmd_result_reject(rt, side_id, .UnknownTask)
	}
	order := I_Standing_Order{types = make([dynamic]bool, nu)}
	if utype_index < 0 {
		for i := 0; i < nu; i += 1 { order.types[i] = true }
	} else {
		order.types[int(utype_index)] = true
	}
	order.condtype = SOrder_Cond(condtype)
	order.a1 = a1
	order.a2 = a2
	order.a3 = a3
	order.task = Task_State{kind = task_kind}
	for i := 0; i < len(task_args) && i < MAX_TASK_ARGS; i += 1 {
		order.task.args[i] = task_args[i]
	}
	order.has_task = true
	if !m9_add_standing_order(st, side_slot, order) {
		return ui_cmd_result_reject(rt, side_id, .Internal)
	}
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "if", .Accepted, "ok if")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_clear_standing_orders :: proc(rt: ^Runtime, side_id: i32) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	orders := &st.sides[side_slot].orders
	for &o in orders { delete(o.types) }
	clear(orders)
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "standing-orders", .Accepted, "ok standing-orders clear")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_standing_orders_summary :: proc(rt: ^Runtime, side_id: i32) -> string {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if side_slot < 0 {
		strings.write_string(&b, "Unknown side")
		return strings.clone(strings.to_string(b))
	}
	orders := &st.sides[side_slot].orders
	if len(orders) == 0 {
		strings.write_string(&b, "No standing orders.")
		return strings.clone(strings.to_string(b))
	}
	for &o, i in orders {
		if i > 0 { strings.write_byte(&b, '\n') }
		strings.write_string(&b, "if ")
		first := true
		for t, ti in o.types {
			if !t { continue }
			if !first { strings.write_byte(&b, ',') }
			first = false
			if ti < len(st.units_def.rows) { strings.write_string(&b, st.units_def.rows[ti].name) }
		}
		if first { strings.write_string(&b, "all") }
		switch o.condtype {
		case .At: fmt.sbprintf(&b, " at %d,%d", o.a1, o.a2)
		case .In: fmt.sbprintf(&b, " in #%d", o.a1)
		case .Near: fmt.sbprintf(&b, " within %d %d,%d", o.a3, o.a1, o.a2)
		case .Always: strings.write_string(&b, " at")
		}
		if o.has_task && o.task.kind >= 0 && int(o.task.kind) < len(gdl.TASK_DEFS) {
			fmt.sbprintf(&b, " %s", gdl.TASK_DEFS[o.task.kind].name)
		} else {
			strings.write_string(&b, " nothing")
		}
	}
	return strings.clone(strings.to_string(b))
}

runtime_ui_agreement_state_name :: proc(state: i32) -> string {
	switch state {
	case AG_DRAFT: return "draft"
	case AG_PROPOSED: return "proposed"
	case AG_IN_FORCE: return "in-force"
	case AG_MORIBUND: return "moribund"
	}
	return "unknown"
}

runtime_ui_agreement_list :: proc(rt: ^Runtime) -> []UI_Agreement_Info {
	out := make([dynamic]UI_Agreement_Info)
	for &ag in rt.st.agreements {
		terms := 0
		if ag.terms.kind == .List { terms = len(ag.terms.list) }
		append(&out, UI_Agreement_Info{
			id = ag.id,
			name = strings.clone(ag.name),
			state = ag.state,
			state_name = runtime_ui_agreement_state_name(ag.state),
			term_count = terms,
		})
	}
	return out[:]
}

runtime_ui_agreement_list_destroy :: proc(rows: []UI_Agreement_Info) {
	for &r in rows { if len(r.name) > 0 { delete(r.name) } }
	delete(rows)
}

runtime_ui_agreement_term :: proc(rt: ^Runtime, side_id: i32, id: i32, term: string) -> Net_Command_Result {
	st := &rt.st
	ai := m9_agreement_find(st, id)
	if ai < 0 { return ui_cmd_result_reject(rt, side_id, .ActionResultRejected) }
	if len(strings.trim_space(term)) == 0 { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	if !m9_agreement_term(st, ai, term) { return ui_cmd_result_reject(rt, side_id, .InvalidArgs) }
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "agreement-term", .Accepted, "ok agreement-term")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_agreement_propose :: proc(rt: ^Runtime, side_id: i32, id: i32) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	ai := m9_agreement_find(st, id)
	if ai < 0 { return ui_cmd_result_reject(rt, side_id, .ActionResultRejected) }
	if !m9_agreement_propose(st, ai, side_slot) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, "agreement-propose", .Accepted, "ok agreement-propose")
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_agreement_sign :: proc(rt: ^Runtime, side_id: i32, id: i32) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	ai := m9_agreement_find(st, id)
	if ai < 0 { return ui_cmd_result_reject(rt, side_id, .ActionResultRejected) }
	before := st.agreements[ai].state
	if !m9_agreement_sign(st, ai, side_slot) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	runtime_ui_output_loop(rt)
	now := st.agreements[ai].state
	name := "agreement-in-force" if now == AG_IN_FORCE && before != AG_IN_FORCE else "agreement-sign"
	res := ui_cmd_result_line(rt, side_id, "agreement-sign", .Accepted, fmt.tprintf("ok %s", name))
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_ui_agreement_role :: proc(
	rt: ^Runtime,
	side_id: i32,
	id: i32,
	target_side_id: i32,
	role: string,
) -> Net_Command_Result {
	st := &rt.st
	ai := m9_agreement_find(st, id)
	if ai < 0 { return ui_cmd_result_reject(rt, side_id, .ActionResultRejected) }
	target := runtime_net_find_side_slot(rt, target_side_id)
	if target < 0 { return ui_cmd_result_reject(rt, side_id, .UnknownSide) }
	which := 0
	switch role {
	case "drafter": which = 0
	case "proposer": which = 1
	case "signer": which = 2
	case: return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	if !m9_agreement_add_mask(st, ai, target, which) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	runtime_ui_output_loop(rt)
	res := ui_cmd_result_line(rt, side_id, fmt.tprintf("agreement-%s", role), .Accepted,
		fmt.tprintf("ok agreement-%s", role))
	res.turn = runtime_net_turn(rt)
	return res
}

ui_ascii_contains_ci :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 { return true }
	if len(needle) > len(haystack) { return false }
	for i := 0; i + len(needle) <= len(haystack); i += 1 {
		ok := true
		for j := 0; j < len(needle); j += 1 {
			a := haystack[i + j]
			b := needle[j]
			if a >= 'A' && a <= 'Z' { a += 32 }
			if b >= 'A' && b <= 'Z' { b += 32 }
			if a != b { ok = false; break }
		}
		if ok { return true }
	}
	return false
}

runtime_ui_find_units :: proc(rt: ^Runtime, side_id: i32, query: string) -> []i32 {
	out := make([dynamic]i32)
	q := strings.trim_space(query)
	if len(q) == 0 { return out[:] }
	p, ok := projection_build(&rt.st, side_id)
	if !ok { return out[:] }
	defer projection_clear(&p)
	st := &rt.st
	seen := make(map[i32]bool)
	defer delete(seen)
	try_match :: proc(st: ^Init_State, uid: i32, utype: i32, name: string, q: string,
		seen: ^map[i32]bool, out: ^[dynamic]i32) {
		if uid <= 0 || seen[uid] { return }
		tname := ""
		if utype >= 0 && int(utype) < len(st.units_def.rows) {
			tname = st.units_def.rows[utype].name
		}
		match := ui_ascii_contains_ci(name, q) || ui_ascii_contains_ci(tname, q)
		if n, nok := parse_i32_token(q); nok && n == uid { match = true }
		if match {
			seen[uid] = true
			append(out, uid)
		}
	}
	for &ou in p.own_units {
		if !ou.alive { continue }
		try_match(st, ou.id, ou.utype, ou.name, q, &seen, &out)
	}
	for &e in p.unit_views {
		try_match(st, e.uid, e.utype, e.name, q, &seen, &out)
	}
	return out[:]
}

runtime_ui_cell_tooltip :: proc(rt: ^Runtime, p: ^Side_Projection, x, y: i32) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	info := runtime_ui_cell_info(rt, p, x, y)
	if !info.in_area {
		strings.write_string(&b, "Outside map")
		return strings.clone(strings.to_string(b))
	}
	if !info.visible {
		fmt.sbprintf(&b, "(%d,%d) fogged", x, y)
		return strings.clone(strings.to_string(b))
	}
	fmt.sbprintf(&b, "(%d,%d) %s elev=%d temp=%d", x, y, info.terrain_name,
		info.elevation, info.temperature)
	if info.has_people {
		fmt.sbprintf(&b, " people=s%d", info.people_side)
	}
	if info.has_control {
		fmt.sbprintf(&b, " control=s%d", info.control_side)
	}
	if info.feature_id > 0 {
		fmt.sbprintf(&b, " feature=#%d", info.feature_id)
	}
	units := runtime_ui_units_at_cell(rt, p, x, y)
	defer delete(units)
	if len(units) > 0 {
		strings.write_string(&b, " | units:")
		for uid in units {
			q := runtime_query_unit_for_side(rt, p.side_id, uid)
			if q.found {
				handle := runtime_ui_unit_handle(rt, p.side_id, uid)
				if len(handle) > 0 {
					fmt.sbprintf(&b, " %s", handle)
					delete(handle)
				} else {
					fmt.sbprintf(&b, " %s", q.utype_name)
				}
			}
		}
	}
	return strings.clone(strings.to_string(b))
}


UI_Unit_Type_Info :: struct {
	utype:      i32,
	name:       string, // borrowed from unit definitions
	count:      int,
	incomplete: int,
}

UI_Material_Status :: struct {
	material:   i32,
	name:       string, // borrowed from material definitions
	supply:     i64,
	production: i64,
	storage:    i64,
}

// Authoritative side unit-type list for the classic clickable unit list pane.
runtime_ui_unit_types :: proc(rt: ^Runtime, side_id: i32) -> []UI_Unit_Type_Info {
	out := make([dynamic]UI_Unit_Type_Info)
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 || side_slot >= len(st.sides) { return out[:] }
	nu := len(st.units_def.rows)
	if nu == 0 { return out[:] }
	allowed := make([]bool, nu)
	defer delete(allowed)
	for u in 0 ..< nu {
		allowed[u] = i_type_allowed_on_side(st, u, side_slot)
	}
	counts := make([]int, nu)
	incomplete := make([]int, nu)
	defer delete(counts)
	defer delete(incomplete)
	for &u, slot in st.units {
		if !u.used || !u.alive || int(u.side) != side_slot { continue }
		if !i_hu_in_play(st, slot) { continue }
		ut := int(u.utype)
		if ut < 0 || ut >= nu { continue }
		if i_hu_completed(st, slot) { counts[ut] += 1 } else { incomplete[ut] += 1 }
	}
	for u in 0 ..< nu {
		if !allowed[u] { continue }
		append(&out, UI_Unit_Type_Info{
			utype = i32(u), name = st.units_def.rows[u].name,
			count = counts[u], incomplete = incomplete[u],
		})
	}
	return out[:]
}

// Authoritative side material supply/production/storage summaries matching the
// historical side_material_* display queries.
runtime_ui_material_statuses :: proc(rt: ^Runtime, side_id: i32) -> []UI_Material_Status {
	out := make([dynamic]UI_Material_Status)
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 || side_slot >= len(st.sides) { return out[:] }
	nm := len(st.materials.rows)
	if nm == 0 { return out[:] }
	tsize := i64(max(init_globals_get_int(st, "treasury-size"), 0))
	for m in 0 ..< nm {
		status := UI_Material_Status{material = i32(m), name = st.materials.rows[m].name}
		has_treasury := i_side_has_treasury(st, side_slot, m)
		if has_treasury {
			if m < len(st.sides[side_slot].treasury) {
				status.supply += st.sides[side_slot].treasury[m]
			}
			status.storage += tsize
		}
		for &u, slot in st.units {
			if !u.used || !u.alive || int(u.side) != side_slot { continue }
			if !i_hu_in_play(st, slot) { continue }
			if m < len(u.supply) { status.supply += u.supply[m] }
			store := i_material_storage_x(st, int(u.utype), m)
			if store > 0 { status.storage += store }
			if !i_hu_completed(st, slot) { continue }
			status.production += i64(i_base_production_unit(st, slot, m))
			if i_u_prop_int(st, int(u.utype), "advanced") != 0 {
				reach := int(u.reach)
				if reach <= 0 { reach = 1 }
				for dy := -reach; dy <= reach; dy += 1 {
					for dx := -reach; dx <= reach; dx += 1 {
						if dx * dx + dy * dy > reach * reach { continue }
						x := i_wrapx(st, u.x + i32(dx))
						y := u.y + i32(dy)
						if !i_inside_area(st, x, y) { continue }
						if i_user_at(st, x, y) == u.id {
							status.production += i_production_at(st, x, y, m)
						}
					}
				}
			}
		}
		append(&out, status)
	}
	return out[:]
}

runtime_ui_toggle_auto_research :: proc(rt: ^Runtime, side_id: i32) -> Net_Command_Result {
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 || side_slot >= len(st.sides) {
		return ui_cmd_result_reject(rt, side_id, .InvalidArgs)
	}
	st.sides[side_slot].autoresearch = !st.sides[side_slot].autoresearch
	state := "on" if st.sides[side_slot].autoresearch else "off"
	return ui_cmd_result_line(rt, side_id, "research", .Accepted,
		fmt.tprintf("Auto research %s", state))
}


runtime_ui_give_unit_to_side :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	target_side_id: i32,
) -> Net_Command_Result {
	_, _, ok := ui_unit_controlled(rt, side_id, unit_id)
	if !ok { return ui_cmd_result_reject(rt, side_id, .ForeignUnit) }
	derr := design_give_unit(&rt.st, unit_id, target_side_id)
	if derr != "" { return ui_cmd_result_reject(rt, side_id, .ActionResultRejected) }
	runtime_ui_output_loop(rt)
	return ui_cmd_result_line(rt, side_id, "give-unit", .Accepted,
		fmt.tprintf("ok give-unit %d", target_side_id))
}
