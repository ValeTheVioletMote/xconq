package engine

import "core:fmt"

// Deterministic codecs for typed command envelopes: canonical script text,
// internal binary/save payloads, and a versioned protocol frame. All three are
// lossless for the typed Command_State fields and reject malformed input.

COMMAND_BINARY_MAGIC :: "MRC4CMD1"
COMMAND_PROTOCOL_MAGIC :: "MRC4NET1"
COMMAND_PROTOCOL_VERSION :: u8(1)

w_command_state :: proc(w: ^State_Writer, c: Command_State) {
	w_i32(w, c.side_id)
	w_i32(w, c.unit_id)
	w_u8(w, u8(c.verb_kind))
	w_bytes(w, c.name)
	w_i32(w, c.prefix)
	w_bytes(w, c.raw_args)
	w_i32(w, c.arg_count)
	for i := 0; i < MAX_COMMAND_ARGS; i += 1 {
		w_i32(w, c.args[i])
	}
	w_u8(w, u8(c.class))
	w_i32(w, c.verb_index)
}

d_command_state :: proc(d: ^Decoder) -> Command_State {
	out := Command_State{}
	out.side_id = d_i32(d)
	out.unit_id = d_i32(d)
	vk := d_u8(d)
	if !d.ok || vk > u8(Verb_Kind.Builtin) {
		d.ok = false
		return out
	}
	out.verb_kind = Verb_Kind(vk)
	out.name = d_string(d)
	out.prefix = d_i32(d)
	out.raw_args = d_string(d)
	out.arg_count = d_i32(d)
	if out.arg_count < 0 || out.arg_count > MAX_COMMAND_ARGS {
		d.ok = false
		return out
	}
	for i := 0; i < MAX_COMMAND_ARGS; i += 1 {
		out.args[i] = d_i32(d)
	}
	cl := d_u8(d)
	if !d.ok || cl > u8(Command_Class.Design_Only) {
		d.ok = false
		return out
	}
	out.class = Command_Class(cl)
	out.verb_index = d_i32(d)
	if !d.ok {
		command_destroy(&out)
		return {}
	}
	return out
}

command_encode_script :: proc(c: Command_State) -> string {
	return command_format_script(c)
}

command_encode_binary :: proc(c: Command_State) -> []u8 {
	w := State_Writer{}
	magic := COMMAND_BINARY_MAGIC
	for i := 0; i < len(magic); i += 1 { w_u8(&w, magic[i]) }
	w_command_state(&w, c)
	return w.buf[:]
}

command_decode_binary :: proc(data: []u8) -> (Command_State, string) {
	magic := COMMAND_BINARY_MAGIC
	if len(data) < len(magic) { return {}, "command codec: truncated magic" }
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] { return {}, "command codec: bad magic" }
	}
	d := Decoder{r = State_Reader{data = data, pos = len(magic)}, ok = true}
	out := d_command_state(&d)
	if !d.ok {
		return {}, codec_error("malformed command codec payload at byte %d", d.r.pos)
	}
	if d.r.pos != len(data) {
		command_destroy(&out)
		return {}, "command codec: trailing bytes"
	}
	return out, ""
}

command_encode_protocol :: proc(seq: u32, c: Command_State) -> []u8 {
	payload := command_encode_binary(c)
	defer delete(payload)
	w := State_Writer{}
	magic := COMMAND_PROTOCOL_MAGIC
	for i := 0; i < len(magic); i += 1 { w_u8(&w, magic[i]) }
	w_u8(&w, COMMAND_PROTOCOL_VERSION)
	w_u32(&w, seq)
	w_u32(&w, u32(len(payload)))
	for b in payload { w_u8(&w, b) }
	return w.buf[:]
}

command_decode_protocol :: proc(data: []u8) -> (seq: u32, out: Command_State, err: string) {
	magic := COMMAND_PROTOCOL_MAGIC
	header_len := len(magic) + 1 + 4 + 4
	if len(data) < header_len { return 0, {}, "command protocol: truncated header" }
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] { return 0, {}, "command protocol: bad magic" }
	}
	pos := len(magic)
	version := data[pos]; pos += 1
	if version != COMMAND_PROTOCOL_VERSION {
		return 0, {}, "command protocol: unsupported version"
	}
	seq = u32(data[pos]) | (u32(data[pos + 1]) << 8) |
		(u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24)
	pos += 4
	plen := u32(data[pos]) | (u32(data[pos + 1]) << 8) |
		(u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24)
	pos += 4
	if u64(plen) + u64(pos) != u64(len(data)) {
		return 0, {}, fmt.tprintf("command protocol: length mismatch (%d payload, %d frame)", plen, len(data))
	}
	cmd, derr := command_decode_binary(data[pos:])
	if derr != "" {
		return 0, {}, derr
	}
	return seq, cmd, ""
}


w_action_state :: proc(w: ^State_Writer, a: Action_State) {
	w_i32(w, a.kind)
	for i := 0; i < MAX_ACTION_ARGS; i += 1 { w_i32(w, a.args[i]) }
	w_i32(w, a.actee)
}

d_action_state :: proc(d: ^Decoder) -> Action_State {
	out := Action_State{}
	out.kind = d_i32(d)
	for i := 0; i < MAX_ACTION_ARGS; i += 1 { out.args[i] = d_i32(d) }
	out.actee = d_i32(d)
	return out
}

w_task_state :: proc(w: ^State_Writer, t: Task_State) {
	w_i32(w, t.kind)
	for i := 0; i < MAX_TASK_ARGS; i += 1 { w_i32(w, t.args[i]) }
	w_i32(w, t.execnum)
	w_i32(w, t.retrynum)
}

d_task_state :: proc(d: ^Decoder) -> Task_State {
	out := Task_State{}
	out.kind = d_i32(d)
	for i := 0; i < MAX_TASK_ARGS; i += 1 { out.args[i] = d_i32(d) }
	out.execnum = d_i32(d)
	out.retrynum = d_i32(d)
	return out
}

w_plan_state :: proc(w: ^State_Writer, p: Plan_State) {
	w_i32(w, p.kind)
	w_i32(w, p.creation_turn)
	w_i32(w, p.initial_turn)
	w_i32(w, p.final_turn)
	w_bool(w, p.asleep)
	w_bool(w, p.reserve)
	w_bool(w, p.delayed)
	w_bool(w, p.waiting_for_tasks)
	w_bool(w, p.ai_control)
	w_bool(w, p.supply_alarm)
	w_bool(w, p.supply_is_low)
	w_bool(w, p.waiting_for_transport)
	w_value(w, p.main_goal)
	w_value(w, p.formation)
	w_u32(w, u32(len(p.tasks)))
	for t in p.tasks { w_task_state(w, t) }
	w_action_state(w, p.last_action)
	w_i32(w, p.last_result)
	w_task_state(w, p.last_task)
	w_i32(w, i32(p.last_task_outcome))
	w_i32(w, p.execs_this_turn)
	w_i32(w, p.funit_id)
}

d_plan_state :: proc(d: ^Decoder) -> Plan_State {
	out := ph_plan_zero()
	out.kind = d_i32(d)
	out.creation_turn = d_i32(d)
	out.initial_turn = d_i32(d)
	out.final_turn = d_i32(d)
	out.asleep = d_bool(d)
	out.reserve = d_bool(d)
	out.delayed = d_bool(d)
	out.waiting_for_tasks = d_bool(d)
	out.ai_control = d_bool(d)
	out.supply_alarm = d_bool(d)
	out.supply_is_low = d_bool(d)
	out.waiting_for_transport = d_bool(d)
	state_value_destroy(&out.main_goal)
	out.main_goal = d_value(d)
	state_value_destroy(&out.formation)
	out.formation = d_value(d)
	n := d_u32(d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&out.tasks, d_task_state(d))
	}
	out.last_action = d_action_state(d)
	out.last_result = d_i32(d)
	out.last_task = d_task_state(d)
	to := d_i32(d)
	if to < 0 || to > i32(Task_Outcome.Complete) { d.ok = false }
	out.last_task_outcome = Task_Outcome(to)
	out.execs_this_turn = d_i32(d)
	out.funit_id = d_i32(d)
	if !d.ok {
		ph_plan_destroy(&out)
		return {}
	}
	return out
}
