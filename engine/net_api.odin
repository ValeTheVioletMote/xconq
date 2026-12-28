package engine

import "core:strings"

// M13: exported server-facing engine helpers. Network code must go through
// these helpers so setup/player assignment, authorization and snapshots all
// use the same authoritative state and side projection as single-player.

Net_Side_Summary :: struct {
	id:              i32,
	slot:            i32,
	name:            string, // owned
	display_name:    string, // owned
	ai_type:         string, // owned
	player_id:       i32,
	ingame:          bool,
	active:          bool,
	has_player:      bool,
	has_display:     bool,
	has_ai:          bool,
	autofinish:      bool,
	finished_turn:   bool,
	finished_by_user: bool,
	priority:        i32,
}

Net_Command_Result :: struct {
	status:        Command_Status,
	reason:        Reject_Reason,
	result_code:   i32,
	display_line:  string, // owned; same canonical line as run-script
	command_name:  string, // owned
	command_class: Command_Class,
	side_id:       i32,
	turn:          i32,
	executed:      bool, // true when the command reached the engine/run loop
}

net_summary_destroy :: proc(s: ^Net_Side_Summary) {
	if len(s.name) > 0 { delete(s.name) }
	if len(s.display_name) > 0 { delete(s.display_name) }
	if len(s.ai_type) > 0 { delete(s.ai_type) }
	s^ = {}
}

runtime_net_side_list :: proc(rt: ^Runtime) -> []Net_Side_Summary {
	out := make([]Net_Side_Summary, len(rt.st.sides))
	for s, i in rt.st.sides {
		row := Net_Side_Summary{
			id = s.id,
			slot = i32(i),
			name = strings.clone(m9_side_name_str(&rt.st, i)),
			player_id = s.player_id,
			ingame = s.ingame,
			active = s.active,
			has_player = s.has_player,
			has_display = sc_side_has_display(&rt.st, i),
			has_ai = sc_side_has_ai(&rt.st, i),
			autofinish = s.autofinish,
			finished_turn = s.finished_turn,
			finished_by_user = s.finished_by_user,
			priority = s.priority,
			display_name = strings.clone(""),
			ai_type = strings.clone(""),
		}
		if s.has_player && s.player_id >= 0 {
			pi := i_find_player_index(&rt.st, s.player_id)
			if pi >= 0 {
				pl := &rt.st.players[pi]
				delete(row.display_name)
				row.display_name = strings.clone(pl.displayname)
				delete(row.ai_type)
				row.ai_type = strings.clone(pl.aitypename)
			}
		}
		out[i] = row
	}
	return out
}

runtime_net_side_list_destroy :: proc(rows: []Net_Side_Summary) {
	for i := 0; i < len(rows); i += 1 {
		net_summary_destroy(&rows[i])
	}
	delete(rows)
}

runtime_net_find_side_slot :: proc(rt: ^Runtime, side_id: i32) -> int {
	return init_side_index_by_id(&rt.st, side_id)
}

net_valid_label :: proc(s: string) -> bool {
	if len(s) > 64 { return false }
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c < 0x20 || c == 0x7f { return false }
	}
	return true
}

runtime_net_assign_side :: proc(rt: ^Runtime, side_id: i32, display_name: string) -> (player_id: i32, err: string) {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return -1, "unknown side" }
	s := &rt.st.sides[si]
	if !s.has_player || s.player_id < 0 { return -1, "side has no player" }
	pi := i_find_player_index(&rt.st, s.player_id)
	if pi < 0 { return -1, "side player is missing" }
	name := strings.trim_space(display_name)
	if len(name) == 0 { return -1, "display name must not be empty" }
	if !net_valid_label(name) { return -1, "invalid display name" }
	pl := &rt.st.players[pi]
	if len(pl.displayname) > 0 { delete(pl.displayname) }
	pl.displayname = strings.clone(name)
	// A side with a human display is driven by that client; auto-finish only
	// applies to sides without a human display (AI or empty controlled sides).
	s.autofinish = false
	return pl.id, ""
}

runtime_net_set_side_ai :: proc(rt: ^Runtime, side_id: i32, ai_type: string) -> string {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return "unknown side" }
	s := &rt.st.sides[si]
	pl := ai_side_player(&rt.st, si)
	if pl == nil { return "side has no player" }
	typ := strings.trim_space(ai_type)
	if len(typ) == 0 { typ = "none" }
	if !net_valid_label(typ) { return "invalid AI type" }
	if typ != "none" && typ != "ai" && typ != "mplayer" {
		return "unknown AI type"
	}
	ai_set_side_ai(&rt.st, si, typ)
	// Keep AI-only sides eligible for automatic headless progression.
	s.autofinish = !sc_side_has_display(&rt.st, si)
	return ""
}

runtime_net_prepare_start :: proc(rt: ^Runtime) -> (changed: bool, err: string) {
	if rt.st.endofgame { return false, "game over" }
	for si := 0; si < len(rt.st.sides); si += 1 {
		want := !sc_side_has_display(&rt.st, si)
		if rt.st.sides[si].autofinish != want {
			rt.st.sides[si].autofinish = want
			changed = true
		}
	}
	return changed, ""
}

runtime_net_turn :: proc(rt: ^Runtime) -> i32 {
	return i32(init_globals_get_int(&rt.st, "turn"))
}

runtime_net_ended :: proc(rt: ^Runtime) -> bool {
	return rt.st.endofgame
}

runtime_net_snapshot_bytes :: proc(rt: ^Runtime, side_id: i32) -> (data: []u8, hash: u64, turn: i32, err: string) {
	p, ok := runtime_side_projection(rt, side_id)
	if !ok { return nil, 0, 0, "unknown side" }
	defer projection_clear(&p)
	data = projection_serialize(&p)
	hash = save_checksum(data)
	turn = p.turn
	return data, hash, turn, ""
}

runtime_net_command_class :: proc(c: Command_Class) -> string {
	return command_class_name(c)
}

runtime_net_execute_command_state :: proc(
	rt: ^Runtime,
	cmd: ^Command_State,
	acting_side_id: i32,
	is_host: bool,
	require_started: bool,
	server_started: bool,
) -> Net_Command_Result {
	res: Net_Command_Result
	res.side_id = acting_side_id
	res.turn = runtime_net_turn(rt)
	res.command_name = strings.clone(cmd.name)
	res.command_class = cmd.class

	reject_cmd :: proc(cmd: ^Command_State, res: ^Net_Command_Result, reason: Reject_Reason) -> Net_Command_Result {
		command_destroy(cmd)
		res.status = .Rejected
		res.reason = reason
		if len(res.display_line) > 0 { delete(res.display_line) }
		res.display_line = fmt_reject_line(reason)
		return res^
	}

	host_only := false
	if cmd.verb_kind == .Named_Command || cmd.verb_kind == .Builtin {
		switch cmd.name {
		case "add-player", "eval", "finall", "save", "quit":
			host_only = true
		}
	}
	if host_only && !is_host {
		return reject_cmd(cmd, &res, .NotHost)
	}

	if acting_side_id >= 0 {
		side_slot := runtime_net_find_side_slot(rt, acting_side_id)
		if side_slot < 0 {
			return reject_cmd(cmd, &res, .Unauthorized)
		}
		if cmd.side_id >= 0 && cmd.side_id != acting_side_id {
			return reject_cmd(cmd, &res, .Unauthorized)
		}
		if !host_only {
			s := &rt.st.sides[side_slot]
			if rt.st.endofgame {
				return reject_cmd(cmd, &res, .GameOver)
			}
			if !s.ingame || s.finished_turn || s.finished_by_user {
				return reject_cmd(cmd, &res, .OutOfTurn)
			}
			if init_globals_get_int(&rt.st, "use-side-priority") != 0 &&
				s.priority != rt.st.curpriority {
				return reject_cmd(cmd, &res, .OutOfTurn)
			}
			if require_started && !server_started {
				return reject_cmd(cmd, &res, .SetupClosed)
			}
		}
		cmd.side_id = acting_side_id
	} else if !is_host {
		return reject_cmd(cmd, &res, .Unauthorized)
	}

	if rt.st.endofgame && cmd.verb_kind != .Builtin {
		return reject_cmd(cmd, &res, .GameOver)
	}

	out := runtime_execute_parsed(rt, cmd)
	res.status = out.status
	res.reason = out.reason
	res.result_code = out.result_code
	res.executed = true
	if out.has_action_line {
		res.display_line = runtime_action_line_outcome(rt, &out)
	} else if out.status == .Rejected {
		res.display_line = fmt_reject_line(out.reason)
	} else if out.status == .ClassifiedOnly {
		res.display_line = fmt_classified_line(cmd.name, cmd.class)
	} else if out.status == .Unsupported {
		res.display_line = strings.join([]string{"unsupported ", cmd.name}, "")
	} else if cmd.verb_kind == .Task {
		res.display_line = strings.join([]string{"task-queued ", cmd.name}, "")
	} else {
		res.display_line = strings.join([]string{"ok ", cmd.name}, "")
	}
	// Mirror the historical post-input run_game loop for pending work, AI and
	// turn progression exactly like the single-player script path. Interactive
	// UI sessions defer this loop so the window can step it incrementally.
	if rt.defer_turn_loop {
		_ = runtime_run_turn_begin(rt)
	} else {
		_ = runtime_run_turn(rt)
	}
	command_destroy(cmd)
	res.turn = runtime_net_turn(rt)
	return res
}

runtime_net_execute_command :: proc(
	rt: ^Runtime,
	line: string,
	acting_side_id: i32,
	is_host: bool,
	require_started: bool,
	server_started: bool,
) -> Net_Command_Result {
	res: Net_Command_Result
	res.side_id = acting_side_id
	res.turn = runtime_net_turn(rt)
	cmd, perr := parse_command_text(&rt.st, line)
	if perr != "" {
		res.status = .Rejected
		res.reason = .Malformed
		res.display_line = fmt_alloc_error_line(perr)
		return res
	}
	return runtime_net_execute_command_state(rt, &cmd, acting_side_id, is_host,
		require_started, server_started)
}
fmt_alloc_error_line :: proc(perr: string) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "error ")
	strings.write_string(&b, perr)
	return strings.clone(strings.to_string(b))
}

fmt_reject_line :: proc(reason: Reject_Reason) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "reject ")
	strings.write_string(&b, reject_reason_name(reason))
	return strings.clone(strings.to_string(b))
}

fmt_classified_line :: proc(name: string, class: Command_Class) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "classified ")
	strings.write_string(&b, name)
	strings.write_byte(&b, ' ')
	strings.write_string(&b, command_class_name(class))
	return strings.clone(strings.to_string(b))
}

net_command_result_destroy :: proc(r: ^Net_Command_Result) {
	if len(r.display_line) > 0 { delete(r.display_line) }
	if len(r.command_name) > 0 { delete(r.command_name) }
	r^ = {}
}
