package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M9 plan/goal/standing-order/doctrine/agreement model helpers. Goals are
// stored in canonical historical layout (side-id tf type arg...) matching
// write_goal after the keyword; standing orders keep parsed task state and
// condition fields matching StandingOrder in kernel/side.h.

SOrder_Cond :: enum i32 {
	Always = 0,
	At     = 1,
	In     = 2,
	Near   = 3,
}

I_Standing_Order :: struct {
	types:    [dynamic]bool,
	condtype: SOrder_Cond,
	a1:       i32,
	a2:       i32,
	a3:       i32,
	task:     Task_State,
	has_task: bool,
}

I_Agreement :: struct {
	id:          i32,
	agtype:      string, // owned
	name:        string, // owned
	state:       i32,
	terms:       I_Val,
	drafters:    i64,
	proposers:   i64,
	signers:     i64,
	willing:     i64,
	knownto:     i64,
	enforcement: i32,
}

m9_ival_short :: proc(v: I_Val, out: ^i64) -> bool {
	if v.kind != .Int && v.kind != .Fixed { return false }
	n, ok := ival_as_num(v)
	if !ok { return false }
	if n < -32768 || n > 32767 { return false }
	out^ = n
	return true
}

m9_goal_type_name :: proc(goal: I_Val) -> string {
	if goal.kind == .List && len(goal.list) >= 3 && goal.list[2].kind == .Sym {
		return goal.list[2].text
	}
	return ""
}

m9_goal_arg :: proc(goal: I_Val, idx: int) -> i64 {
	if goal.kind == .List && idx + 3 < len(goal.list) {
		if n, ok := ival_as_num(goal.list[idx + 3]); ok { return n }
	}
	return 0
}

m9_parse_goal :: proc(st: ^Init_State, items: []I_Val) -> (goal: I_Val, ok: bool) {
	if len(items) < 3 { return ival_nil(), false }
	side_id: i64 = 0
	if !m9_ival_short(items[0], &side_id) { return ival_nil(), false }
	if init_side_index_by_id(st, i32(side_id)) < 0 { return ival_nil(), false }
	tf: i64 = 0
	if !m9_ival_short(items[1], &tf) { return ival_nil(), false }
	if items[2].kind != .Sym { return ival_nil(), false }
	type_name := items[2].text
	def, gidx, found := gdl.goal_def_lookup(type_name)
	if !found { return ival_nil(), false }
	numargs := len(def.argtypes)
	if numargs > 8 { return ival_nil(), false }
	args: [8]i64
	for i := 0; i < numargs; i += 1 {
		idx := i + 3
		if idx >= len(items) { break }
		if def.argtypes[i] == 'U' && items[idx].kind == .Text {
			args[i] = 0
			continue
		}
		n: i64 = 0
		if !m9_ival_short(items[idx], &n) { return ival_nil(), false }
		args[i] = n
	}
	// Excess arguments are rejected by historical interp_goal.
	if len(items) > numargs + 3 { return ival_nil(), false }
	for i := 0; i < numargs; i += 1 {
		c := def.argtypes[i]
		switch c {
		case 'x', 'y', 'w', 'h', 'r', 'f', 'u', 'S', 'U', 'm', 'd', 'n':
		case:
			return ival_nil(), false
		}
	}
	switch gidx {
	case 1, 6: // GOAL_VICINITY_KNOWN, GOAL_VICINITY_HELD
		if numargs > 2 && args[2] < 0 { return ival_nil(), false }
	case 2: // GOAL_POSITIONS_KNOWN
		if numargs > 0 && init_side_index_by_id(st, i32(args[0])) < 0 { return ival_nil(), false }
	case 5: // GOAL_COLONIZE
		if numargs > 0 && !(args[0] >= 0 && int(args[0]) < len(st.units_def.rows)) { return ival_nil(), false }
	case 7, 8: // HAS_UNIT_TYPE, HAS_UNIT_TYPE_NEAR
		if numargs > 0 && !(args[0] >= 0 && int(args[0]) < len(st.units_def.rows)) { return ival_nil(), false }
		if numargs > 1 && args[1] < 0 { return ival_nil(), false }
		if gidx == 8 && numargs > 4 && args[4] < 0 { return ival_nil(), false }
	case 9: // HAS_MATERIAL_TYPE
		if numargs > 0 && !(args[0] >= 0 && int(args[0]) < len(st.materials.rows)) { return ival_nil(), false }
		if numargs > 1 && args[1] < 0 { return ival_nil(), false }
	}
	goal = ival_list()
	append(&goal.list, ival_int(side_id))
	append(&goal.list, ival_int(tf))
	append(&goal.list, ival_sym(type_name))
	for i := 0; i < numargs; i += 1 {
		append(&goal.list, ival_int(args[i]))
	}
	return goal, true
}

// Parse historical interp_task form (task name, optional execnum, optional
// retrynum, then argtypes-length arguments).
m9_parse_task_form :: proc(st: ^Init_State, form: I_Val) -> (task: Task_State, ok: bool) {
	if form.kind != .List || len(form.list) < 1 || form.list[0].kind != .Sym {
		return task, false
	}
	kind, found := task_lookup(form.list[0].text)
	if !found { return task, false }
	task = Task_State{kind = kind}
	pos := 1
	if pos < len(form.list) && (form.list[pos].kind == .Int || form.list[pos].kind == .Fixed) {
		n: i64 = 0
		if !m9_ival_short(form.list[pos], &n) { return Task_State{}, false }
		task.execnum = i32(n)
		pos += 1
	}
	if pos < len(form.list) && (form.list[pos].kind == .Int || form.list[pos].kind == .Fixed) {
		n: i64 = 0
		if !m9_ival_short(form.list[pos], &n) { return Task_State{}, false }
		task.retrynum = i32(n)
		pos += 1
	}
	argtypes := gdl.TASK_DEFS[kind].argtypes
	if len(argtypes) > MAX_TASK_ARGS { return Task_State{}, false }
	for i := 0; i < len(argtypes); i += 1 {
		if pos >= len(form.list) { break }
		arg := form.list[pos]
		if arg.kind != .Int && arg.kind != .Fixed { return Task_State{}, false }
		n: i64 = 0
		if !m9_ival_short(arg, &n) { return Task_State{}, false }
		switch argtypes[i] {
		case 'u':
			if !(n >= 0 && int(n) < len(st.units_def.rows)) { return Task_State{}, false }
		case 'm':
			if !(n == -1 || (n >= 0 && int(n) < len(st.materials.rows))) { return Task_State{}, false }
		case 'd':
			if !(n >= 0 && n < i64(NUMDIRS)) { return Task_State{}, false }
		case 'c':
			if !(n >= 0 && n <= 4) { return Task_State{}, false }
		case 'x', 'y', 'z', 'n', 'U':
		case:
			return Task_State{}, false
		}
		task.args[i] = i32(n)
		pos += 1
	}
	if pos < len(form.list) { return Task_State{}, false }
	return task, true
}

m9_parse_utype_mask :: proc(st: ^Init_State, raw: I_Val) -> ([dynamic]bool, bool) {
	nu := len(st.units_def.rows)
	mask := make([dynamic]bool, nu)
	defer delete(mask)
	ev := init_eval_val(st, raw)
	defer ival_destroy(&ev)
	owned_items: [dynamic]I_Val
	defer delete(owned_items)
	items: [dynamic]I_Val
	if ev.kind == .List {
		items = ev.list
	} else {
		owned_items = make([dynamic]I_Val)
		append(&owned_items, ev)
		items = owned_items
	}
	// direct numeric array of length numutypes
	if len(items) == nu && nu > 0 && (items[0].kind == .Int || items[0].kind == .Fixed) {
		for i := 0; i < nu; i += 1 {
			if n, ok := ival_as_num(items[i]); ok && n != 0 { mask[i] = true }
		}
	} else {
		for it in items {
			if it.kind == .Type && it.type_kind == .Unit {
				id := int(it.type_id)
				if id >= 0 && id < nu { mask[id] = true }
			}
		}
	}
	out := make([dynamic]bool, len(mask))
	copy(out[:], mask[:])
	return out, true
}

m9_parse_standing_order :: proc(st: ^Init_State, items: []I_Val) -> (order: I_Standing_Order, ok: bool) {
	if len(items) < 3 { return order, false }
	mask, _ := m9_parse_utype_mask(st, items[0])
	order.types = mask
	cond := items[1]
	if cond.kind != .List || len(cond.list) < 1 || cond.list[0].kind != .Sym {
		delete(order.types); order.types = nil
		return I_Standing_Order{}, false
	}
	switch cond.list[0].text {
	case "always": order.condtype = .Always
	case "@": order.condtype = .At
	case "in": order.condtype = .In
	case "near": order.condtype = .Near
	case:
		delete(order.types); order.types = nil
		return I_Standing_Order{}, false
	}
	param: i32 = 0
	for i := 1; i < len(cond.list); i += 1 {
		n: i64 = 0
		if x, xok := ival_as_num(cond.list[i]); xok { n = x } else { n = 0 }
		if i == 1 { order.a1 = i32(n) }
		else if i == 2 { order.a2 = i32(n) }
		else if i == 3 { order.a3 = i32(n) }
		param += 1
	}
	_ = param
	task, tok := m9_parse_task_form(st, items[2])
	if !tok {
		delete(order.types); order.types = nil
		return I_Standing_Order{}, false
	}
	order.task = task
	order.has_task = true
	return order, true
}

m9_task_is_in_agenda :: proc(st: ^Init_State, slot: int, task: Task_State) -> bool {
	u := &st.units[slot]
	for t in u.tasks {
		if t.kind != task.kind { continue }
		same := true
		for i := 0; i < MAX_TASK_ARGS; i += 1 {
			if t.args[i] != task.args[i] { same = false; break }
		}
		if same { return true }
	}
	return false
}

m9_execute_standing_order :: proc(st: ^Init_State, slot: int, addtask: bool) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	if !u.plan_present { return false }
	ut := int(u.utype)
	side := &st.sides[u.side]
	for &order in side.orders {
		if ut < 0 || ut >= len(order.types) || !order.types[ut] { continue }
		matched := false
		switch order.condtype {
		case .At:
			matched = u.x == order.a1 && u.y == order.a2
		case .In:
			tr := int(u.transport_id)
			matched = tr >= 0 && tr < len(st.units) && st.units[tr].id == order.a1
		case .Near:
			matched = i_distance(st, u.x, u.y, order.a1, order.a2) <= order.a3
		case .Always:
			// Historical execute_standing_order omits the always branch.
			matched = false
		}
		if !matched { continue }
		if m9_task_is_in_agenda(st, slot, order.task) { return false }
		if addtask {
			ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, ph_task_clone(order.task))
		}
		return true
	}
	return false
}

m9_set_move_to_task :: proc(st: ^Init_State, slot: int, x_in, y_in, dist: i32) {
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
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

m9_set_occupy_task :: proc(st: ^Init_State, slot: int, transport_slot: int) {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return }
	t := Task_State{kind = i32(Task_Index.Occupy)}
	t.args[0] = st.units[transport_slot].id
	t.args[1] = MV_EITHERWAY
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

m9_goal_leader_slot :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	if !u.plan_present || ival_is_nil(u.plan_formation) { return -1 }
	if u.plan_funit_id <= 0 { return -1 }
	return i_find_unit_by_id(st, u.plan_funit_id)
}

m9_is_in_formation :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.plan_present || ival_is_nil(u.plan_formation) { return false }
	leader := m9_goal_leader_slot(st, slot)
	if leader < 0 || !i_hu_in_play(st, leader) { return false }
	goal := u.plan_formation
	if m9_goal_type_name(goal) != "keep-formation" { return false }
	if !i_unit_trusts_unit(st, slot, leader) { return false }
	if m9_goal_arg(goal, 0) != i64(st.units[leader].id) { return false }
	nx := st.units[leader].x + i32(m9_goal_arg(goal, 1))
	ny := st.units[leader].y + i32(m9_goal_arg(goal, 2))
	dist := i32(m9_goal_arg(goal, 3))
	return i_distance(st, u.x, u.y, nx, ny) <= dist
}

m9_move_into_formation :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.plan_present { return false }
	if u.plan_funit_id <= 0 { return false }
	goal := u.plan_formation
	if ival_is_nil(goal) {
		u.plan_funit_id = -1
		return false
	}
	leader := i_find_unit_by_id(st, u.plan_funit_id)
	ok := leader >= 0 && i_hu_in_play(st, leader) &&
		m9_goal_type_name(goal) == "keep-formation" &&
		i_unit_trusts_unit(st, slot, leader) &&
		m9_goal_arg(goal, 0) == i64(st.units[leader].id)
	if !ok {
		ival_destroy(&u.plan_formation)
		u.plan_formation = ival_nil()
		u.plan_funit_id = -1
		return false
	}
	nx := st.units[leader].x + i32(m9_goal_arg(goal, 1))
	ny := st.units[leader].y + i32(m9_goal_arg(goal, 2))
	dist := i32(m9_goal_arg(goal, 3))
	if i_distance(st, u.x, u.y, nx, ny) > dist {
		m9_set_move_to_task(st, slot, nx, ny, dist)
		return true
	}
	return false
}

m9_set_formation :: proc(st: ^Init_State, slot: int, leader_slot: int, x, y, dist, flex: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.plan_present || !i_hu_in_play(st, slot) { return }
	if leader_slot >= 0 {
		if !i_hu_in_play(st, leader_slot) { return }
		goal := ival_list()
		append(&goal.list, ival_int(i64(st.sides[u.side].id)))
		append(&goal.list, ival_int(1))
		append(&goal.list, ival_sym("keep-formation"))
		append(&goal.list, ival_int(i64(st.units[leader_slot].id)))
		append(&goal.list, ival_int(i64(x)))
		append(&goal.list, ival_int(i64(y)))
		append(&goal.list, ival_int(i64(dist)))
		append(&goal.list, ival_int(i64(flex)))
		ival_destroy(&u.plan_formation)
		u.plan_formation = goal
		u.plan_funit_id = st.units[leader_slot].id
	} else {
		ival_destroy(&u.plan_formation)
		u.plan_formation = ival_nil()
		u.plan_funit_id = -1
	}
}

// Historical set_doctrine command semantics. Returns accepted status.
m9_set_doctrine_spec :: proc(st: ^Init_State, side_slot: int, spec: string) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	fields := strings.fields(spec)
	defer delete(fields)
	if len(fields) == 0 { return false }
	doc_idx := i_find_doctrine_by_name(st, fields[0])
	if doc_idx < 0 {
		ut := init_utype_from_name(st, fields[0])
		if ut >= 0 && ut < len(st.sides[side_slot].udoctrines) {
			doc_idx = i_find_doctrine_by_id(st, st.sides[side_slot].udoctrines[ut])
		} else if fields[0] == "default" {
			doc_idx = i_find_doctrine_by_id(st, st.sides[side_slot].default_doctrine)
		}
	}
	if doc_idx < 0 { return false }
	d := &st.doctrines[doc_idx]
	if d.locked != 0 { return false }
	if len(fields) < 2 { return false }
	if fields[1] == "resupply" || fields[1] == "rearm" || fields[1] == "repair" {
		if len(fields) != 3 { return false }
		v, ok := parse_i32_token(fields[2])
		if !ok || v < 0 || v > 100 { return false }
		if fields[1] == "resupply" { d.resupply_percent = v }
		else if fields[1] == "rearm" { d.rearm_percent = v }
		else { d.repair_percent = v }
		return true
	}
	if fields[1] == "run" { return true }
	return false
}

// ---- M9 setup/diplomacy/command helpers ----

m9_side_slot_for_command :: proc(st: ^Init_State, side_id, unit_id: i32) -> int {
	if side_id >= 0 {
		return init_side_index_by_id(st, side_id)
	}
	if unit_id >= 0 {
		slot := action_find_unit_alive(st, unit_id)
		if slot >= 0 && st.units[slot].used {
			return int(st.units[slot].side)
		}
	}
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].id > 0 && st.sides[si].ingame { return si }
	}
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].id > 0 { return si }
	}
	return -1
}

m9_trim_quotes :: proc(s: string) -> string {
	t := strings.trim_space(s)
	if len(t) >= 2 && t[0] == '"' && t[len(t) - 1] == '"' {
		return t[1:len(t) - 1]
	}
	return t
}

m9_find_side_spec :: proc(st: ^Init_State, spec_in: string) -> int {
	spec := m9_trim_quotes(spec_in)
	if len(spec) == 0 { return -1 }
	c := spec[0]
	if c >= '0' && c <= '9' {
		n, ok := parse_i32_token(spec)
		if !ok || n < 1 { return -1 }
		return init_side_index_by_id(st, n)
	}
	return i_side_find_by_name(st, spec)
}

m9_side_mask_bit :: proc(st: ^Init_State, side_slot: int) -> i64 {
	if side_slot < 0 || side_slot >= len(st.sides) { return 0 }
	return sc_add_side_to_set(st.sides[side_slot].id, 0)
}

m9_set_trust :: proc(st: ^Init_State, side_slot, side2_slot: int, val: i32) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) ||
		side2_slot < 0 || side2_slot >= len(st.sides) || side_slot == side2_slot {
		return false
	}
	sid := int(st.sides[side2_slot].id)
	if sid < 0 || sid >= len(st.sides[side_slot].trusts) { return false }
	if st.sides[side_slot].trusts[sid] == val { return true }
	st.sides[side_slot].trusts[sid] = val
	// Historical side.c set_trust notification to active displays.
	msg := fmt.aprintf("%s %s %s", m9_side_name_str(st, side_slot),
		"now trusts" if val != 0 else "no longer trusts",
		m9_side_name_str(st, side2_slot))
	for si := 0; si < len(st.sides); si += 1 {
		if sc_active_display(st, si) {
			m9_notify_side(st, si, msg)
		}
	}
	delete(msg)
	return true
}

// Historical side.c set_willing_to_draw.
m9_set_willing_to_draw :: proc(st: ^Init_State, side_slot: int, flag: bool) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if st.sides[side_slot].willingtodraw == flag { return true }
	st.sides[side_slot].willingtodraw = flag
	msg := fmt.aprintf("%s is%s willing to declare the game a draw.",
		m9_side_name_str(st, side_slot), "" if flag else " not")
	for si := 0; si < len(st.sides); si += 1 {
		if sc_active_display(st, si) {
			m9_notify_side(st, si, msg)
		}
	}
	delete(msg)
	return true
}

m9_set_controlled_by :: proc(st: ^Init_State, side_slot, side2_slot: int, val: bool) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) ||
		side2_slot < 0 || side2_slot >= len(st.sides) || side_slot == side2_slot {
		return false
	}
	s := &st.sides[side_slot]
	sid := st.sides[side2_slot].id
	if val {
		if s.controlled_by >= 0 { return false }
		s.controlled_by = sid
		s.controlled_by_id = sid
		return true
	}
	if s.controlled_by_id != sid && s.controlled_by != sid { return false }
	s.controlled_by = -1
	s.controlled_by_id = -1
	return true
}

m9_set_research_topic :: proc(st: ^Init_State, side_slot: int, topic: i32) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	st.sides[side_slot].current_advance = topic
	return true
}

m9_set_unit_name :: proc(st: ^Init_State, slot: int, newname_in: string) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	newname := newname_in
	if len(newname) > 0 && u.name == newname { return true }
	if len(newname) == 0 && len(u.name) == 0 { return true }
	pastid := ph_unit_to_past(st, slot)
	ph_record_event_n(st, 35, -1, []i32{pastid, u.id}) // H_UNIT_NAME_CHANGED
	u = &st.units[slot]
	if len(u.name) > 0 { delete(u.name) }
	u.name = strings.clone(newname)
	return true
}

m9_next_arg :: proc(s: string, pos: ^int) -> (tok: string, ok: bool) {
	i := pos^
	for i < len(s) && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r') { i += 1 }
	if i >= len(s) { pos^ = i; return "", false }
	if s[i] == '"' {
		i += 1
		start := i
		for i < len(s) && s[i] != '"' { i += 1 }
		tok = s[start:i]
		if i < len(s) && s[i] == '"' { i += 1 }
		pos^ = i
		return tok, true
	}
	start := i
	for i < len(s) && !(s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r') { i += 1 }
	pos^ = i
	return s[start:i], true
}

m9_split_args :: proc(spec: string) -> [dynamic]string {
	out := make([dynamic]string)
	pos := 0
	for {
		tok, ok := m9_next_arg(spec, &pos)
		if !ok { break }
		append(&out, tok)
	}
	return out
}

m9_strtol_prefix :: proc(s: string) -> (val: i64, consumed: int) {
	i := 0
	neg := false
	for i < len(s) && (s[i] == ' ' || s[i] == '\t') { i += 1 }
	if i < len(s) && (s[i] == '+' || s[i] == '-') {
		neg = s[i] == '-'
		i += 1
	}
	start := i
	for i < len(s) && s[i] >= '0' && s[i] <= '9' { i += 1 }
	if i == start { return 0, 0 }
	n: i64 = 0
	for j := start; j < i; j += 1 { n = n * 10 + i64(s[j] - '0') }
	if neg { n = -n }
	return n, i - start
}

m9_find_unit_by_name_any :: proc(st: ^Init_State, name: string) -> int {
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.name == name { return i }
	}
	return -1
}

m9_text_parse_location :: proc(st: ^Init_State, side_slot: int, tok_in: string) -> (x, y: i32, ok: bool) {
	tok := m9_trim_quotes(tok_in)
	if len(tok) == 0 { return 0, 0, false }
	if comma := strings.index_byte(tok, ','); comma > 0 {
		xs := tok[:comma]
		ys := tok[comma + 1:]
		xv, xok := parse_i32_token(xs)
		yv, yok := parse_i32_token(ys)
		if xok && yok && i_in_area(st, xv, yv) { return xv, yv, true }
		return 0, 0, false
	}
	// Unit name lookup (prefer the acting side, then any live named unit).
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.alive && u.name == tok && int(u.side) == side_slot {
			return u.x, u.y, true
		}
	}
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.alive && u.name == tok {
			return u.x, u.y, true
		}
	}
	return 0, 0, false
}

m9_text_parse_unit_ref :: proc(st: ^Init_State, side_slot: int, tok_in: string) -> int {
	tok := m9_trim_quotes(tok_in)
	if len(tok) == 0 { return -1 }
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.alive && u.name == tok && int(u.side) == side_slot { return i }
	}
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.alive && u.name == tok { return i }
	}
	return -1
}

m9_text_parse_task :: proc(st: ^Init_State, side_slot: int, toks: []string, pos_in: int) -> (task: Task_State, has: bool, next: int, ok: bool) {
	pos := pos_in
	if pos >= len(toks) { return task, false, pos, false }
	tname := m9_trim_quotes(toks[pos])
	pos += 1
	if tname == "nil" || tname == "nothing" {
		return task, false, pos, true
	}
	if tname == "move-near" {
		if pos + 1 >= len(toks) { return task, false, pos, false }
		x, y, lok := m9_text_parse_location(st, side_slot, toks[pos])
		if !lok { return task, false, pos, false }
		pos += 1
		n, nok := parse_i32_token(m9_trim_quotes(toks[pos]))
		if !nok || n < 0 { return task, false, pos, false }
		pos += 1
		task = Task_State{kind = i32(Task_Index.Move_To)}
		task.args[0] = x; task.args[1] = y; task.args[2] = 0
		task.args[3] = n; task.args[4] = MV_EITHERWAY
		return task, true, pos, true
	}
	kind, found := task_lookup(tname)
	if !found { return task, false, pos, false }
	task = Task_State{kind = kind}
	argtypes := gdl.TASK_DEFS[kind].argtypes
	if tname == "move-to" {
		if pos >= len(toks) { return task, false, pos, false }
		x, y, lok := m9_text_parse_location(st, side_slot, toks[pos])
		if !lok { return task, false, pos, false }
		pos += 1
		task.args[0] = x; task.args[1] = y; task.args[2] = 0
		task.args[3] = 0; task.args[4] = MV_EITHERWAY
		return task, true, pos, true
	}
	u := 0
	i := 0
	for i < len(argtypes) {
		if pos + u >= len(toks) { return task, false, pos, false }
		tok := m9_trim_quotes(toks[pos + u])
		u += 1
		ch := argtypes[i]
		if ch == 'x' && i + 1 < len(argtypes) && argtypes[i + 1] == 'y' {
			x, y, lok := m9_text_parse_location(st, side_slot, tok)
			if !lok { return task, false, pos, false }
			task.args[i] = x; task.args[i + 1] = y
			i += 2
			continue
		}
		switch ch {
		case 'd':
			dir: i32 = -1
			switch tok {
			case "NE": dir = 0
			case "E": dir = 1
			case "SE": dir = 2
			case "SW": dir = 3
			case "W": dir = 4
			case "NW": dir = 5
			case:
				if len(tok) == 1 {
					switch tok[0] {
					case 'u': dir = 0
					case 'l': dir = 1
					case 'n': dir = 2
					case 'b': dir = 3
					case 'h': dir = 4
					case 'y': dir = 5
					}
				}
			}
			if dir < 0 { return task, false, pos, false }
			task.args[i] = dir
		case 'u':
			uid := init_utype_from_name(st, tok)
			if uid < 0 { return task, false, pos, false }
			task.args[i] = i32(uid)
		case 'U':
			us := m9_text_parse_unit_ref(st, side_slot, tok)
			if us < 0 { return task, false, pos, false }
			task.args[i] = st.units[us].id
		case:
			n, nok := parse_i32_token(tok)
			if !nok { return task, false, pos, false }
			task.args[i] = n
		}
		i += 1
	}
	return task, true, pos + u, true
}

m9_parse_text_standing_order :: proc(st: ^Init_State, side_slot: int, spec: string) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	fields := m9_split_args(spec)
	defer delete(fields)
	if len(fields) == 0 { return true }
	if strings.has_prefix(fields[0], "?") { return true }
	nu := len(st.units_def.rows)
	order := I_Standing_Order{types = make([dynamic]bool, nu)}
	idx := 0
	tok := fields[idx]; idx += 1
	if tok == "all" {
		for i := 0; i < nu; i += 1 { order.types[i] = true }
	} else {
		uid := init_utype_from_name(st, tok)
		if uid < 0 || uid >= nu {
			delete(order.types)
			return false
		}
		order.types[uid] = true
	}
	if idx >= len(fields) { delete(order.types); return false }
	ctok := fields[idx]; idx += 1
	switch ctok {
	case "at", "@": order.condtype = .At
	case "in": order.condtype = .In
	case "within", "near": order.condtype = .Near
	case:
		delete(order.types)
		return false
	}
	if order.condtype == .Near {
		if idx >= len(fields) { delete(order.types); return false }
		v, _ := m9_strtol_prefix(fields[idx]); idx += 1
		order.a3 = i32(v)
	}
	if idx >= len(fields) { delete(order.types); return false }
	loctok := fields[idx]; idx += 1
	// Historical parse_order_cond first tries numeric "x,y" for every
	// condition type (including "in").
	xv, xcons := m9_strtol_prefix(loctok)
	if xcons > 0 && xcons < len(loctok) && loctok[xcons] == ',' {
		yv, _ := m9_strtol_prefix(loctok[xcons+1:])
		order.a1 = i32(xv); order.a2 = i32(yv)
	} else {
		us := m9_find_unit_by_name_any(st, loctok)
		if us < 0 { delete(order.types); return false }
		if order.condtype == .In {
			order.a1 = st.units[us].id
		} else if order.condtype == .At || order.condtype == .Near {
			// Historical parse_order_cond leaves x=y=0 for named-unit
			// references under at/near conditions.
			order.a1 = 0; order.a2 = 0
		} else {
			delete(order.types)
			return false
		}
	}
	task, has, _, tok_ok := m9_text_parse_task(st, side_slot, fields[:], idx)
	if !tok_ok {
		delete(order.types)
		return false
	}
	if !has {
		orders := &st.sides[side_slot].orders
		for i := 0; i < len(orders); i += 1 {
			o := orders[i]
			if o.condtype == order.condtype && o.a1 == order.a1 &&
				o.a2 == order.a2 && o.a3 == order.a3 {
				delete(o.types)
				ordered_remove(orders, i)
				break
			}
		}
		delete(order.types)
		return true
	}
	order.task = task
	order.has_task = true
	return m9_add_standing_order(st, side_slot, order)
}

m9_add_standing_order :: proc(st: ^Init_State, side_slot: int, order: I_Standing_Order) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	append(&st.sides[side_slot].orders, order)
	if len(st.sides[side_slot].orders) > 1 {
		new_order := st.sides[side_slot].orders[len(st.sides[side_slot].orders) - 1]
		for i := len(st.sides[side_slot].orders) - 1; i > 0; i -= 1 {
			st.sides[side_slot].orders[i] = st.sides[side_slot].orders[i - 1]
		}
		st.sides[side_slot].orders[0] = new_order
	}
	return true
}

// ---- Agreement lifecycle (historical code was dormant under #if 0) ----

AG_DRAFT :: i32(0)
AG_PROPOSED :: i32(1)
AG_IN_FORCE :: i32(2)
AG_MORIBUND :: i32(3)

m9_agreement_find :: proc(st: ^Init_State, id: i32) -> int {
	for ag, i in st.agreements {
		if ag.id == id { return i }
	}
	return -1
}

m9_agreement_create :: proc(st: ^Init_State, side_slot: int, title: string) -> int {
	ag := I_Agreement{
		id = st.next_agreement_id,
		agtype = strings.clone(""),
		name = strings.clone(""),
		state = AG_DRAFT,
		terms = ival_nil(),
		drafters = 0, proposers = 0, signers = 0, willing = 0, knownto = 0,
		enforcement = 0,
	}
	st.next_agreement_id += 1
	if len(title) > 0 {
		delete(ag.name)
		ag.name = strings.clone(title)
	} else {
		delete(ag.name)
		ag.name = fmt.aprintf("#%d", ag.id)
	}
	ag.drafters = m9_side_mask_bit(st, side_slot)
	append(&st.agreements, ag)
	return len(st.agreements) - 1
}

m9_agreement_add_mask :: proc(st: ^Init_State, ai: int, side_slot: int, which: int) -> bool {
	if ai < 0 || ai >= len(st.agreements) || side_slot < 0 || side_slot >= len(st.sides) { return false }
	bit := m9_side_mask_bit(st, side_slot)
	ag := &st.agreements[ai]
	switch which {
	case 0: ag.drafters |= bit
	case 1: ag.proposers |= bit
	case 2: ag.signers |= bit
	case 3: ag.willing |= bit
	case 4: ag.knownto |= bit
	}
	return true
}

m9_agreement_propose :: proc(st: ^Init_State, ai: int, side_slot: int) -> bool {
	if ai < 0 || ai >= len(st.agreements) { return false }
	ag := &st.agreements[ai]
	if ag.state != AG_DRAFT { return false }
	bit := m9_side_mask_bit(st, side_slot)
	if (ag.drafters & bit) == 0 { return false }
	ag.state = AG_PROPOSED
	ag.proposers |= bit
	// Default prospective signers are all participating real sides.
	if ag.signers == 0 {
		for si := 0; si < len(st.sides); si += 1 {
			if st.sides[si].id > 0 && st.sides[si].ingame {
				ag.signers |= m9_side_mask_bit(st, si)
			}
		}
	}
	return true
}

m9_agreement_sign :: proc(st: ^Init_State, ai: int, side_slot: int) -> bool {
	if ai < 0 || ai >= len(st.agreements) { return false }
	ag := &st.agreements[ai]
	if ag.state != AG_PROPOSED && ag.state != AG_IN_FORCE { return false }
	bit := m9_side_mask_bit(st, side_slot)
	if bit == 0 { return false }
	ag.willing |= bit
	ag.signers |= bit
	if ag.signers != 0 && (ag.willing & ag.signers) == ag.signers {
		ag.state = AG_IN_FORCE
	}
	return true
}

m9_agreement_term :: proc(st: ^Init_State, ai: int, term: string) -> bool {
	if ai < 0 || ai >= len(st.agreements) { return false }
	ag := &st.agreements[ai]
	if ival_is_nil(ag.terms) {
		ag.terms = ival_list()
	}
	// Historical code prepended new terms.
	newl := ival_list()
	append(&newl.list, ival_text(term))
	if ag.terms.kind == .List {
		for it in ag.terms.list { append(&newl.list, ival_clone(it)) }
	}
	ival_destroy(&ag.terms)
	ag.terms = newl
	return true
}
