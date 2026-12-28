package ui

import "core:fmt"
import "core:os"
import "core:strconv"
import "base:runtime"
import "core:strings"

import "mercurius:engine"
import mnet "mercurius:net"
import "mercurius:gdl"

// Network UI controller: host/join/lobby, server-authoritative command
// submission, fog-filtered snapshot/delta rendering, network chat transcript,
// and reconnect-token persistence. Gameplay rules stay in the server runtime.

UI_NET_PATH :: "out/mercurius/ui_net.cfg"

app_net_set_owned :: proc(dst: ^string, val: string) {
	// Clone first so callers may pass a slice of dst^ itself safely.
	cloned := strings.clone(val)
	if len(dst^) > 0 { delete(dst^) }
	dst^ = cloned
}

app_net_load_prefs :: proc(app: ^UI_App) {
	app_net_set_owned(&app.net.host, "127.0.0.1")
	app.net.port = 7777
	app_net_set_owned(&app.net.auth_token, "")
	app_net_set_owned(&app.net.host_token, "")
	app_net_set_owned(&app.net.display_name, "player")
	app_net_set_owned(&app.net.resume_token, "")
	app.net.assigned_side = -1
	app.net.selected_side = -1
	data, rerr := os.read_entire_file(UI_NET_PATH, context.allocator)
	if rerr != nil { return }
	defer delete(data)
	it := string(data)
	for line in strings.split_lines_iterator(&it) {
		eq := strings.index_byte(line, '=')
		if eq <= 0 { continue }
		k := strings.trim_space(line[:eq])
		v := strings.trim_space(line[eq + 1:])
		switch k {
		case "host": app_net_set_owned(&app.net.host, v)
		case "port":
			if n, ok := strconv.parse_int(v); ok && n > 0 && n <= 65535 { app.net.port = n }
		case "auth_token": app_net_set_owned(&app.net.auth_token, v)
		case "host_token": app_net_set_owned(&app.net.host_token, v)
		case "display_name": app_net_set_owned(&app.net.display_name, v)
		case "resume_token": app_net_set_owned(&app.net.resume_token, v)
		}
	}
}

app_net_save_prefs :: proc(app: ^UI_App) {
	_ = os.make_directory_all("out/mercurius")
	text := fmt.tprintf("host=%s\nport=%d\nauth_token=%s\nhost_token=%s\ndisplay_name=%s\nresume_token=%s\n",
		app.net.host, app.net.port, app.net.auth_token, app.net.host_token,
		app.net.display_name, app.net.resume_token)
	_ = os.write_entire_file(UI_NET_PATH, text)
}

app_net_clear_error :: proc(app: ^UI_App) {
	if len(app.net.error) > 0 { delete(app.net.error); app.net.error = "" }
}

app_net_set_error :: proc(app: ^UI_App, msg: string) {
	app_net_set_owned(&app.net.error, msg)
	app_net_set_owned(&app.net.status, msg)
	app_set_status(app, msg)
}

app_net_set_status :: proc(app: ^UI_App, msg: string) {
	app_net_set_owned(&app.net.status, msg)
	app_set_status(app, msg)
}

app_net_close_client :: proc(app: ^UI_App) {
	if app.net.client.open { mnet.client_close(&app.net.client) }
	app.net.client = {}
	if len(app.net.snapshot_bytes) > 0 {
		delete(app.net.snapshot_bytes)
		app.net.snapshot_bytes = nil
	}
	app.net.connected = false
	app.net.started = false
	app.net.assigned_side = -1
	app.net.selected_side = -1
	app.net.player_id = -1
	app.net.is_host = false
	app.net.turn = 0
	app.net.state_version = 0
	app.net.snapshot_version = 0
	app.net.snapshot_hash = 0
}

app_net_destroy :: proc(app: ^UI_App) {
	if app.net.client.open { mnet.client_close(&app.net.client) }
	app.net.client = {}
	if app.net.host_handle != nil {
		mnet.server_stop_async(app.net.host_handle)
		app.net.host_handle = nil
	}
	if app.net.host_rt_live {
		old5 := context.allocator
		context.allocator = runtime.heap_allocator()
		engine.runtime_destroy(&app.net.host_rt)
		context.allocator = old5
		app.net.host_rt_live = false
	}
	if len(app.net.snapshot_bytes) > 0 { delete(app.net.snapshot_bytes) }
	delete(app.net.host)
	delete(app.net.auth_token)
	delete(app.net.host_token)
	delete(app.net.display_name)
	delete(app.net.resume_token)
	delete(app.net.lobby_text)
	delete(app.net.chat_log)
	delete(app.net.error)
	delete(app.net.status)
	app.net = {}
}

app_net_build_metadata :: proc(app: ^UI_App) -> string {
	if app.game.has_rt { app_free_game(app) }
	rt, err := setup_configured_runtime(&app.setup, 12345)
	if err != "" { return err }
	rt.defer_turn_loop = true
	app.game.rt = rt
	app.game.has_rt = true
	app.game.selected_unit = -1
	app.game.target_kind = -1
	app.game.design_mode = false
	app.game.offers_valid = false
	app.game.proj_valid = false
	app.game.viewer_side = app.net.assigned_side if app.net.assigned_side > 0 else 1
	return ""
}

app_net_refresh_lobby :: proc(app: ^UI_App) -> bool {
	if !app.net.connected { return false }
	lr, lerr := mnet.client_list(&app.net.client)
	if lerr != "" {
		app_net_set_error(app, fmt.tprintf("list failed: %s", lerr))
		return false
	}
	if lr.status != .Ok {
		msg := lr.message if len(lr.message) > 0 else mnet.net_status_name(lr.status)
		app_net_set_error(app, fmt.tprintf("list rejected: %s %s", mnet.net_status_name(lr.status), msg))
		mnet.net_text_reply_destroy(&lr)
		return false
	}
	app_net_set_owned(&app.net.lobby_text, lr.text)
	started := false
	it := lr.text
	for line in strings.split_lines_iterator(&it) {
		if strings.has_prefix(line, "started=") {
			started = strings.has_prefix(line, "started=true")
			break
		}
	}
	mnet.net_text_reply_destroy(&lr)
	if started && app.net.connected {
		if !app.net.started {
			app.net.started = true
			if app.net.assigned_side > 0 { app_net_enter_game(app) }
		}
	}
	return true
}

app_projection_has_unit :: proc(app: ^UI_App, uid: i32) -> bool {
	if !app.game.proj_valid || uid <= 0 { return false }
	for &ou in app.game.proj.own_units {
		if ou.id == uid && ou.alive { return true }
	}
	for &e in app.game.proj.unit_views {
		if e.uid == uid { return true }
	}
	return false
}

app_projection_query_unit :: proc(app: ^UI_App, uid: i32) -> engine.Query_Unit_Result {
	q: engine.Query_Unit_Result
	if !app.game.proj_valid || uid <= 0 { return q }
	g := &app.game
	for &ou in g.proj.own_units {
		if ou.id != uid { continue }
		q.found = true
		q.id = ou.id
		q.utype = ou.utype
		if ou.utype >= 0 && int(ou.utype) < len(g.rt.st.units_def.rows) {
			q.utype_name = g.rt.st.units_def.rows[ou.utype].name
		}
		q.side_id = ou.side_id
		q.x = ou.x; q.y = ou.y; q.z = ou.z
		q.hp = ou.hp; q.acp = ou.acp; q.init_acp = ou.init_acp
		q.hp_max = ou.hp_max
		q.transport_uid = ou.transport_uid
		q.occupant_count = ou.occupant_count
		q.alive = ou.alive
		q.actor_present = ou.actor_present
		q.has_plan = ou.plan_type > 0 || ou.task_count > 0
		q.plan_type = ou.plan_type
		if ou.plan_type >= 0 && int(ou.plan_type) < len(gdl.PLAN_DEFS) {
			q.plan_type_name = gdl.PLAN_DEFS[ou.plan_type]
		}
		q.asleep = ou.plan_asleep
		q.reserve = ou.plan_reserve
		q.delayed = ou.plan_delayed
		q.waiting_for_tasks = ou.plan_wait
		q.ai_control = ou.plan_ai_control
		q.task_count = ou.task_count
		return q
	}
	for &e in g.proj.unit_views {
		if e.uid != uid { continue }
		q.found = true
		q.id = e.uid
		q.utype = e.utype
		if e.utype >= 0 && int(e.utype) < len(g.rt.st.units_def.rows) {
			q.utype_name = g.rt.st.units_def.rows[e.utype].name
		}
		q.side_id = e.siden
		q.x = e.x; q.y = e.y
		q.alive = true
		q.from_view = true
		q.view_date = e.date
		q.view_complete = e.complete != 0
		q.view_size = e.size
		if e.utype >= 0 && int(e.utype) < len(g.rt.st.units_def.rows) {
			q.hp_max = i32(engine.i_u_prop_int(&g.rt.st, int(e.utype), "hp-max"))
		}
		q.transport_uid = e.transport_uid
		q.occupant_count = e.occupant_count
		return q
	}
	return q
}

app_projection_find_units :: proc(app: ^UI_App, query: string) -> []i32 {
	out := make([dynamic]i32)
	if !app.game.proj_valid { return out[:] }
	qstr := strings.trim_space(query)
	if len(qstr) == 0 { return out[:] }
	g := &app.game
	seen := make(map[i32]bool)
	defer delete(seen)
	try_add :: proc(st: ^engine.Init_State, uid: i32, utype: i32, name: string, q: string,
		seen: ^map[i32]bool, out: ^[dynamic]i32) {
		if uid <= 0 || seen[uid] { return }
		tname := ""
		if utype >= 0 && int(utype) < len(st.units_def.rows) {
			tname = st.units_def.rows[utype].name
		}
		match := engine.ui_ascii_contains_ci(name, q) || engine.ui_ascii_contains_ci(tname, q)
		if n, nok := strconv.parse_int(q); nok && i32(n) == uid { match = true }
		if match { seen[uid] = true; append(out, uid) }
	}
	for &ou in g.proj.own_units {
		if ou.alive { try_add(&g.rt.st, ou.id, ou.utype, ou.name, qstr, &seen, &out) }
	}
	for &e in g.proj.unit_views {
		try_add(&g.rt.st, e.uid, e.utype, e.name, qstr, &seen, &out)
	}
	return out[:]
}

app_net_apply_snapshot_bytes :: proc(app: ^UI_App, data: []u8) -> bool {
	p, derr := engine.projection_deserialize(data)
	if derr != "" {
		app_net_set_error(app, fmt.tprintf("snapshot decode failed: %s", derr))
		return false
	}
	g := &app.game
	app_anim_projection_clear(app)
	g.anim_blast_seq = 0
	if g.proj_valid { engine.projection_clear(&g.proj) }
	g.proj = p
	g.proj_valid = true
	if app.net.assigned_side > 0 {
		g.viewer_side = app.net.assigned_side
	} else if g.proj.side_id > 0 {
		g.viewer_side = g.proj.side_id
		app.net.assigned_side = g.proj.side_id
	}
	if g.selected_unit > 0 && !app_projection_has_unit(app, g.selected_unit) {
		g.selected_unit = -1
	}
	g.target_kind = -1
	g.attack_mode = false
	if len(g.targets) > 0 { delete(g.targets); g.targets = nil }
	if len(g.action_offers) > 0 { delete(g.action_offers); g.action_offers = nil }
	g.offers_valid = false
	app_catalog_invalidate(app)
	return true
}

app_net_refresh_snapshot :: proc(app: ^UI_App, force_full: bool) -> bool {
	if !app.net.connected || app.net.assigned_side <= 0 { return false }
	full := force_full || len(app.net.snapshot_bytes) == 0 || app.net.snapshot_version == 0
	since: u32 = 0 if full else app.net.snapshot_version
	rep, err := mnet.client_snapshot(&app.net.client, app.net.assigned_side, since, !full)
	if err != "" {
		app_net_set_error(app, fmt.tprintf("snapshot failed: %s", err))
		return false
	}
	if rep.status != .Ok {
		msg := rep.message if len(rep.message) > 0 else mnet.net_status_name(rep.status)
		app_net_set_error(app, fmt.tprintf("snapshot rejected: %s %s", mnet.net_status_name(rep.status), msg))
		mnet.net_snapshot_reply_destroy(&rep)
		return false
	}
	data: []u8
	if rep.full || full || len(app.net.snapshot_bytes) == 0 {
		data = make([]u8, len(rep.data))
		copy(data, rep.data)
	} else {
		applied, aerr := mnet.net_delta_apply(app.net.snapshot_bytes, rep.data)
		if aerr != "" {
			mnet.net_snapshot_reply_destroy(&rep)
			return app_net_refresh_snapshot(app, true)
		}
		data = applied
	}
	new_version := rep.state_version
	new_turn := rep.turn
	new_hash := rep.hash
	new_side := rep.side_id
	mnet.net_snapshot_reply_destroy(&rep)
	if len(app.net.snapshot_bytes) > 0 { delete(app.net.snapshot_bytes) }
	app.net.snapshot_bytes = data
	app.net.snapshot_version = new_version
	app.net.state_version = new_version
	app.net.snapshot_hash = new_hash
	app.net.turn = new_turn
	if new_side > 0 { app.net.assigned_side = new_side }
	app_net_clear_error(app)
	if !app_net_apply_snapshot_bytes(app, data) { return false }
	app.dirty = true
	return true
}

app_net_enter_game :: proc(app: ^UI_App) {
	g := &app.game
	if !app.net.connected { return }
	if app.net.assigned_side <= 0 {
		if app.net.selected_side > 0 { app.net.assigned_side = app.net.selected_side }
		else {
			app_net_set_error(app, "Assign a side before starting/entering game")
			return
		}
	}
	app.net.started = true
	if !app_net_refresh_snapshot(app, true) { return }
	app.screen = .Game
	if app.dialog == .NetLobby { app_close_dialog(app) }
	g.viewer_side = app.net.assigned_side
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	app_game_reset_view(app, lr)
	app_net_set_status(app, fmt.tprintf("Network game side %d turn %d (v%d)",
		app.net.assigned_side, app.net.turn, app.net.state_version))
	app_check_game_over(app)
	app.dirty = true
}

app_net_refresh_chat :: proc(app: ^UI_App) -> bool {
	if !app.net.connected { return false }
	p, err := mnet.client_ping(&app.net.client, u64(app.net.net_frames + 1), "__chatlog__")
	if err != "" { return false }
	if p.status != .Ok { mnet.net_pong_destroy(&p); return false }
	app_net_set_owned(&app.net.chat_log, p.text)
	mnet.net_pong_destroy(&p)
	return true
}

app_net_chat :: proc(app: ^UI_App, text: string) -> bool {
	if !app.net.connected { app_net_set_error(app, "Not connected"); return false }
	msg := strings.trim_space(text)
	if len(msg) == 0 { app_net_set_error(app, "Empty chat message"); return false }
	raw := fmt.tprintf("__chat__:%s", msg)
	p, err := mnet.client_ping(&app.net.client, u64(app.net.net_frames + 1), raw)
	if err != "" { app_net_set_error(app, fmt.tprintf("chat failed: %s", err)); return false }
	if p.status != .Ok {
		app_net_set_error(app, fmt.tprintf("chat rejected: %s", mnet.net_status_name(p.status)))
		mnet.net_pong_destroy(&p)
		return false
	}
	mnet.net_pong_destroy(&p)
	_ = app_net_refresh_chat(app)
	app_net_set_status(app, "Chat sent")
	return true
}

app_net_command :: proc(app: ^UI_App, line: string) -> bool {
	if !app.net.connected { app_net_set_error(app, "Not connected"); return false }
	reply, err := mnet.client_command(&app.net.client, line)
	if err != "" {
		app_net_set_error(app, fmt.tprintf("command failed: %s", err))
		return false
	}
	if reply.status != .Ok {
		msg := reply.message if len(reply.message) > 0 else mnet.net_status_name(reply.status)
		line_out := fmt.tprintf("network %s: %s", mnet.net_status_name(reply.status), msg)
		mnet.net_command_reply_destroy(&reply)
		app_net_set_error(app, line_out)
		return false
	}
	ok := reply.command_status == u8(engine.Command_Status.Accepted)
	if len(reply.display_line) > 0 {
		app_net_set_status(app, reply.display_line)
	} else {
		app_net_set_status(app, fmt.tprintf("%s %s", ok ? "ok" : "reject", line))
	}
	app.net.turn = reply.turn
	app.net.state_version = reply.state_version
	mnet.net_command_reply_destroy(&reply)
	_ = app_net_refresh_snapshot(app, false)
	app.dirty = true
	return ok
}

app_net_poll :: proc(app: ^UI_App) -> bool {
	if !app.net.connected { return false }
	app.net.net_frames += 1
	if !app.net.started {
		_ = app_net_refresh_lobby(app)
		return true
	}
	ok := false
	if app.net.assigned_side > 0 {
		ok = app_net_refresh_snapshot(app, false)
	}
	if app.dialog == .Chat { _ = app_net_refresh_chat(app) }
	return ok
}

app_net_lobby_ai_type :: proc(app: ^UI_App, side_id: i32) -> string {
	prefix := fmt.tprintf("side %d ", side_id)
	it := app.net.lobby_text
	for line in strings.split_lines_iterator(&it) {
		if !strings.has_prefix(line, prefix) { continue }
		pos := strings.index(line, "ai=")
		if pos < 0 { return "" }
		rest := line[pos + 3:]
		sp := strings.index_byte(rest, ' ')
		if sp >= 0 { rest = rest[:sp] }
		return rest
	}
	return ""
}

app_net_assign_side :: proc(app: ^UI_App, side_id: i32) -> bool {
	if !app.net.connected { return false }
	rep, err := mnet.client_assign_side(&app.net.client, side_id, app.net.display_name)
	if err != "" { app_net_set_error(app, fmt.tprintf("assign failed: %s", err)); return false }
	if rep.status != .Ok {
		msg := rep.message if len(rep.message) > 0 else mnet.net_status_name(rep.status)
		app_net_set_error(app, fmt.tprintf("assign rejected: %s %s", mnet.net_status_name(rep.status), msg))
		mnet.net_assign_reply_destroy(&rep)
		return false
	}
	app.net.assigned_side = rep.side_id
	app.net.selected_side = rep.side_id
	app.net.player_id = rep.player_id
	mnet.net_assign_reply_destroy(&rep)
	_ = app_net_refresh_lobby(app)
	app_net_set_status(app, fmt.tprintf("Assigned side %d", side_id))
	if app.net.connected && !app.net.started && app.dialog == .None {
		app_open_dialog(app, .NetLobby, "Network Lobby",
			"Select side/role, refresh lobby, then host starts the game.", "", "")
	}
	return true
}

app_net_set_display_name :: proc(app: ^UI_App, name: string) -> bool {
	if !app.net.connected { return false }
	if app.net.assigned_side <= 0 {
		app_net_set_error(app, "Assign a side before changing display name")
		return false
	}
	rep, err := mnet.client_assign_side(&app.net.client, app.net.assigned_side, name)
	if err != "" { app_net_set_error(app, fmt.tprintf("name failed: %s", err)); return false }
	if rep.status != .Ok {
		msg := rep.message if len(rep.message) > 0 else mnet.net_status_name(rep.status)
		app_net_set_error(app, fmt.tprintf("name rejected: %s %s", mnet.net_status_name(rep.status), msg))
		mnet.net_assign_reply_destroy(&rep)
		return false
	}
	app_net_set_owned(&app.net.display_name, name)
	app_net_save_prefs(app)
	mnet.net_assign_reply_destroy(&rep)
	_ = app_net_refresh_lobby(app)
	app_net_set_status(app, fmt.tprintf("Display name set to %s", name))
	if app.net.connected && !app.net.started && app.dialog == .None {
		app_open_dialog(app, .NetLobby, "Network Lobby",
			"Select side/role, refresh lobby, then host starts the game.", "", "")
	}
	return true
}

app_net_cycle_ai :: proc(app: ^UI_App) -> bool {
	if !app.net.connected { return false }
	side_id := app.net.selected_side
	if side_id <= 0 { side_id = app.net.assigned_side }
	if side_id <= 0 { app_net_set_error(app, "Select/assign a side first"); return false }
	cur := app_net_lobby_ai_type(app, side_id)
	next := "mplayer"
	if cur == "mplayer" { next = "ai" } else if cur == "ai" { next = "none" }
	rep, err := mnet.client_set_ai(&app.net.client, side_id, next)
	if err != "" { app_net_set_error(app, fmt.tprintf("set-ai failed: %s", err)); return false }
	if rep.status != .Ok {
		msg := rep.message if len(rep.message) > 0 else mnet.net_status_name(rep.status)
		app_net_set_error(app, fmt.tprintf("set-ai rejected: %s %s", mnet.net_status_name(rep.status), msg))
		mnet.net_status_reply_destroy(&rep)
		return false
	}
	mnet.net_status_reply_destroy(&rep)
	_ = app_net_refresh_lobby(app)
	app_net_set_status(app, fmt.tprintf("Side %d AI -> %s", side_id, next))
	return true
}

app_net_connect_raw :: proc(
	app: ^UI_App,
	host: string,
	port: int,
	auth_token, host_token, display_name, resume_token: string,
	use_resume: bool,
	requested_side: i32,
) -> bool {
	if app.net.client.open {
		mnet.client_close(&app.net.client)
		app.net.client = {}
	}
	err := mnet.client_connect(&app.net.client, host, port, 1200, 256 * 1024)
	if err != "" {
		app_net_set_error(app, fmt.tprintf("connect %s:%d failed: %s", host, port, err))
		return false
	}
	w, herr := mnet.client_hello(&app.net.client, auth_token, host_token, display_name,
		resume_token, requested_side, use_resume)
	if herr != "" {
		mnet.client_close(&app.net.client)
		app.net.client = {}
		app_net_set_error(app, fmt.tprintf("connect failed: %s", herr))
		return false
	}
	if w.status != .Ok {
		msg := w.message if len(w.message) > 0 else mnet.net_status_name(w.status)
		status_line := fmt.tprintf("network %s: %s", mnet.net_status_name(w.status), msg)
		mnet.net_welcome_destroy(&w)
		mnet.client_close(&app.net.client)
		app.net.client = {}
		app_net_set_error(app, status_line)
		return false
	}
	app_net_set_owned(&app.net.host, host)
	app.net.port = port
	app_net_set_owned(&app.net.auth_token, auth_token)
	app_net_set_owned(&app.net.host_token, host_token)
	app_net_set_owned(&app.net.display_name, display_name)
	app_net_set_owned(&app.net.resume_token, w.session_token)
	app.net.assigned_side = w.side_id
	app.net.selected_side = w.side_id
	app.net.player_id = w.player_id
	app.net.is_host = w.host
	app.net.started = w.started
	app.net.turn = w.turn
	app.net.state_version = w.state_version
	app.net.snapshot_version = 0
	app.net.server_seq = w.server_seq
	mnet.net_welcome_destroy(&w)
	app.net.connected = true
	app_net_clear_error(app)
	app_net_save_prefs(app)
	md_err := app_net_build_metadata(app)
	if md_err != "" {
		app_net_set_error(app, fmt.tprintf("metadata runtime failed: %s", md_err))
		app_net_close_client(app)
		return false
	}
	if app.net.started && app.net.assigned_side > 0 {
		app_net_enter_game(app)
	} else {
		_ = app_net_refresh_lobby(app)
		app_open_dialog(app, .NetLobby, "Network Lobby",
			"Select side/role, refresh lobby, then host starts the game.", "", "")
	}
	return true
}

app_net_connect :: proc(app: ^UI_App) -> bool {
	return app_net_connect_raw(app, app.net.host, app.net.port,
		app.net.auth_token, app.net.host_token, app.net.display_name, "", false, -1)
}

app_net_reconnect :: proc(app: ^UI_App) -> bool {
	if len(app.net.resume_token) == 0 {
		app_net_set_error(app, "No saved reconnect token")
		return false
	}
	ok := app_net_connect_raw(app, app.net.host, app.net.port,
		app.net.auth_token, app.net.host_token, app.net.display_name,
		app.net.resume_token, true, -1)
	if ok { app_net_set_status(app, "Reconnected") }
	return ok
}

app_net_start_host :: proc(app: ^UI_App) -> bool {
	old_alloc := context.allocator
	context.allocator = runtime.heap_allocator()
	rt, rerr := setup_configured_runtime(&app.setup, 12345)
	context.allocator = old_alloc
	if rerr != "" {
		app_net_set_error(app, fmt.tprintf("host setup invalid: %s", rerr))
		return false
	}
	if app.net.host_rt_live {
		old2 := context.allocator
		context.allocator = runtime.heap_allocator()
		engine.runtime_destroy(&app.net.host_rt)
		context.allocator = old2
	}
	app.net.host_rt = rt
	app.net.host_rt_live = true
	cfg := mnet.server_default_config()
	cfg.bind_host = "127.0.0.1"
	cfg.port = app.net.port
	cfg.auth_token = app.net.auth_token
	cfg.host_token = app.net.host_token
	cfg.rate_limit = 1000
	cfg.rate_window_ms = 1000
	h, serr := mnet.server_start_async(&app.net.host_rt, cfg)
	if serr != "" {
		old3 := context.allocator
		context.allocator = runtime.heap_allocator()
		engine.runtime_destroy(&app.net.host_rt)
		context.allocator = old3
		app.net.host_rt_live = false
		app_net_set_error(app, fmt.tprintf("host bind failed: %s", serr))
		return false
	}
	app.net.host_handle = h
	app.net.host_port = h.bound_port
	app.net.port = h.bound_port
	ok := app_net_connect_raw(app, "127.0.0.1", h.bound_port,
		app.net.auth_token, app.net.host_token, app.net.display_name, "", false, -1)
	if !ok {
		mnet.server_stop_async(app.net.host_handle)
		app.net.host_handle = nil
		if app.net.host_rt_live {
			old4 := context.allocator
			context.allocator = runtime.heap_allocator()
			engine.runtime_destroy(&app.net.host_rt)
			context.allocator = old4
			app.net.host_rt_live = false
		}
		return false
	}
	app_net_set_status(app, fmt.tprintf("Hosting on 127.0.0.1:%d", h.bound_port))
	return true
}

app_net_start_game :: proc(app: ^UI_App) -> bool {
	if !app.net.connected { app_net_set_error(app, "Not connected"); return false }
	rep, err := mnet.client_start(&app.net.client)
	if err != "" { app_net_set_error(app, fmt.tprintf("start failed: %s", err)); return false }
	if rep.status != .Ok {
		msg := rep.message if len(rep.message) > 0 else mnet.net_status_name(rep.status)
		app_net_set_error(app, fmt.tprintf("start rejected: %s %s", mnet.net_status_name(rep.status), msg))
		mnet.net_start_reply_destroy(&rep)
		return false
	}
	app.net.started = rep.started
	app.net.turn = rep.turn
	app.net.state_version = rep.state_version
	mnet.net_start_reply_destroy(&rep)
	app_net_enter_game(app)
	return true
}

app_net_shutdown_server :: proc(app: ^UI_App) {
	if app.net.host_handle == nil && !app.net.connected {
		app_net_set_status(app, "No hosted server")
		return
	}
	if app.net.connected && app.net.client.open {
		rep, err := mnet.client_shutdown(&app.net.client)
		if err == "" {
			if rep.status == .Ok { app_net_set_status(app, "Server shutdown requested") }
			mnet.net_status_reply_destroy(&rep)
		}
	}
	app_net_close_client(app)
	if app.net.host_handle != nil {
		mnet.server_stop_async(app.net.host_handle)
		app.net.host_handle = nil
	}
	if app.net.host_rt_live {
		old6 := context.allocator
		context.allocator = runtime.heap_allocator()
		engine.runtime_destroy(&app.net.host_rt)
		context.allocator = old6
		app.net.host_rt_live = false
	}
	app.net.started = false
	app.screen = .Setup
	app_net_set_status(app, "Network server shut down")
	app.dirty = true
}

app_net_disconnect :: proc(app: ^UI_App) {
	if app.net.host_handle != nil { app_net_shutdown_server(app); return }
	if app.net.client.open { mnet.client_close(&app.net.client) }
	app.net.client = {}
	if len(app.net.snapshot_bytes) > 0 { delete(app.net.snapshot_bytes); app.net.snapshot_bytes = nil }
	app.net.connected = false
	app.net.started = false
	app.net.assigned_side = -1
	app.net.selected_side = -1
	app.net.player_id = -1
	app.net.is_host = false
	app.net.snapshot_version = 0
	app.net.turn = 0
	app.net.state_version = 0
	app.screen = .Setup
	app_net_set_status(app, "Disconnected")
	app.dirty = true
}

app_net_game_click :: proc(app: ^UI_App, tx, ty: i32, button: u8 = 1) -> bool {
	g := &app.game
	if !app.net.connected || !app.net.started || !g.proj_valid { return false }
	info := engine.runtime_ui_cell_info(&g.rt, &g.proj, tx, ty)
	if !info.in_area {
		app_net_set_status(app, fmt.tprintf("%d,%d is outside the area", tx, ty))
		return true
	}
	if !info.visible {
		app_net_set_status(app, "Cell is not visible in your fog view")
		return true
	}
	stack := engine.runtime_ui_units_at_cell(&g.rt, &g.proj, tx, ty)
	defer delete(stack)
	own_ids := make([dynamic]i32)
	defer delete(own_ids)
	for uid in stack {
		q := app_projection_query_unit(app, uid)
		if q.found && q.side_id == app.net.assigned_side { append(&own_ids, uid) }
	}
	if button != 3 && len(own_ids) > 0 {
		chosen := own_ids[0]
		if len(own_ids) > 1 {
			for id, i in own_ids {
				if id == g.selected_unit {
					chosen = own_ids[(i + 1) % len(own_ids)]
					break
				}
			}
		}
		g.selected_unit = chosen
		q := app_projection_query_unit(app, chosen)
		display := q.utype_name
		handle := ""
		if g.has_rt {
			viewer := app.net.assigned_side if app.net.assigned_side > 0 else g.viewer_side
			handle = engine.runtime_ui_unit_handle(&g.rt, viewer, chosen)
			if len(handle) > 0 { display = handle }
		}
		app_net_set_status(app, fmt.tprintf("Selected %s at %d,%d", display, q.x, q.y))
		if len(handle) > 0 { delete(handle) }
		return true
	}
	if g.input_mode == .Survey && button == 1 && len(own_ids) == 0 {
		g.selected_unit = -1
		app_net_set_status(app, fmt.tprintf("Selected cell %d,%d: %s", tx, ty, info.terrain_name))
		return true
	}
	if g.selected_unit <= 0 {
		if len(stack) > 0 && len(own_ids) == 0 {
			q := app_projection_query_unit(app, stack[0])
			app_net_set_status(app, fmt.tprintf("Cell %d,%d: %s #%d (%s)", tx, ty,
				info.terrain_name, q.id, q.utype_name))
		} else {
			app_net_set_status(app, fmt.tprintf("Selected cell %d,%d: %s", tx, ty, info.terrain_name))
		}
		return true
	}
	if g.input_mode == .Survey && button == 1 {
		g.selected_unit = -1
		app_net_set_status(app, fmt.tprintf("Selected cell %d,%d: %s", tx, ty, info.terrain_name))
		return true
	}
	// Send an authoritative move or attack command for the selected unit.
	enemy_uid: i32 = -1
	for uid in stack {
		q := app_projection_query_unit(app, uid)
		if q.found && q.side_id != app.net.assigned_side {
			enemy_uid = uid
			break
		}
	}
	line: string
	if enemy_uid > 0 {
		line = fmt.tprintf("(%d %d attack %d 100)", app.net.assigned_side, g.selected_unit, enemy_uid)
	} else {
		line = fmt.tprintf("(%d %d move %d %d 0)", app.net.assigned_side, g.selected_unit, tx, ty)
	}
	_ = app_net_command(app, line)
	return true
}

app_net_make_move_line :: proc(app: ^UI_App, tx, ty: i32) -> string {
	return fmt.tprintf("(%d %d move %d %d 0)", app.net.assigned_side, app.game.selected_unit, tx, ty)
}

app_net_action :: proc(app: ^UI_App, action: Net_Action) {
	switch action {
	case .Refresh:
		if app.net.connected { _ = app_net_refresh_lobby(app); app_net_set_status(app, "Lobby refreshed") }
	case .AssignSide:
		app_open_dialog(app, .SidePrompt, "Assign Side",
			"Enter side id to assign to this client; Enter commits.", "", "net-assign-side")
	case .DisplayName:
		app_open_dialog(app, .SidePrompt, "Display Name",
			"Enter display name; Enter commits.", app.net.display_name, "net-display")
	case .CycleAI:
		_ = app_net_cycle_ai(app)
	case .Start:
		_ = app_net_start_game(app)
	case .Shutdown:
		app_net_shutdown_server(app)
	case .Disconnect:
		app_net_disconnect(app)
	case .Reconnect:
		_ = app_net_reconnect(app)
	case .Host:
		app_open_dialog(app, .SidePrompt, "Host Game",
			fmt.tprintf("Enter listen port (default %d); Enter continues.", app.net.port),
			fmt.tprintf("%d", app.net.port), "net-host-port")
	case .Join:
		app_open_dialog(app, .SidePrompt, "Join Game",
			"Enter server host[:port]; Enter continues.",
			fmt.tprintf("%s:%d", app.net.host, app.net.port), "net-join-address")
	}
}

app_net_prompt_confirm :: proc(app: ^UI_App, cmd, spec: string) -> bool {
	switch cmd {
	case "net-host-port":
		port, ok := strconv.parse_int(strings.trim_space(spec))
		if !ok || port < 0 || port > 65535 {
			app_net_set_error(app, "Invalid port")
			return true
		}
		app.net.port = port
		app_open_dialog(app, .SidePrompt, "Host Auth Token",
			"Enter auth token (blank allowed); Enter continues.", app.net.auth_token, "net-host-auth")
		return true
	case "net-host-auth":
		app_net_set_owned(&app.net.auth_token, strings.trim_space(spec))
		app_open_dialog(app, .SidePrompt, "Host Token",
			"Enter host token (blank allowed); Enter continues.", app.net.host_token, "net-host-hosttoken")
		return true
	case "net-host-hosttoken":
		app_net_set_owned(&app.net.host_token, strings.trim_space(spec))
		app_open_dialog(app, .SidePrompt, "Display Name",
			"Enter display name; Enter starts hosting.", app.net.display_name, "net-host-name")
		return true
	case "net-host-name":
		app_net_set_owned(&app.net.display_name, strings.trim_space(spec))
		_ = app_net_start_host(app)
		return true
	case "net-join-address":
		addr := strings.trim_space(spec)
		if len(addr) == 0 { app_net_set_error(app, "Host is required"); return true }
		host := addr
		port := app.net.port
		if colon := strings.last_index_byte(addr, ':'); colon > 0 {
			host = addr[:colon]
			if p, ok := strconv.parse_int(addr[colon + 1:]); ok && p > 0 && p <= 65535 {
				port = p
			} else {
				app_net_set_error(app, "Invalid port")
				return true
			}
		}
		app_net_set_owned(&app.net.host, host)
		app.net.port = port
		app_open_dialog(app, .SidePrompt, "Join Auth Token",
			"Enter auth token (blank allowed); Enter continues.", app.net.auth_token, "net-join-auth")
		return true
	case "net-join-auth":
		app_net_set_owned(&app.net.auth_token, strings.trim_space(spec))
		app_open_dialog(app, .SidePrompt, "Join Display Name",
			"Enter display name; Enter connects.", app.net.display_name, "net-join-name")
		return true
	case "net-join-name":
		app_net_set_owned(&app.net.display_name, strings.trim_space(spec))
		_ = app_net_connect(app)
		return true
	case "net-assign-side":
		side_id, ok := strconv.parse_int(strings.trim_space(spec))
		if !ok || side_id <= 0 {
			app_net_set_error(app, "Invalid side id")
			return true
		}
		_ = app_net_assign_side(app, i32(side_id))
		return true
	case "net-display":
		_ = app_net_set_display_name(app, strings.trim_space(spec))
		return true
	case "net-assign-ai-side":
		side_id, ok := strconv.parse_int(strings.trim_space(spec))
		if !ok || side_id <= 0 { app_net_set_error(app, "Invalid side id"); return true }
		app.net.selected_side = i32(side_id)
		_ = app_net_cycle_ai(app)
		return true
	}
	return false
}
