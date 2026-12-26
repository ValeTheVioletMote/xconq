package mnet

import "core:fmt"
import "core:net"
import "base:runtime"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import crypto_hash "core:crypto/hash"

import "mercurius:engine"

// M13 authoritative headless server. All gameplay mutations flow through
// engine.runtime_net_execute_command and the same engine/rule/fog pipeline as
// scripted single-player. Clients never supply trusted world state; sessions
// authenticate, own at most one side, receive sequence-idempotent replies,
// fog-filtered snapshots/deltas, and host-only setup controls.

Server_Config :: struct {
	bind_host:      string,
	port:           int,
	auth_token:     string,
	host_token:     string,
	max_frame:      int,
	max_clients:    int,
	max_sessions:   int,
	rate_limit:     int,
	rate_window_ms: int,
	duration_ms:    int,
	max_requests:   int,
	once:           bool,
	require_start:  bool,
	verbose:        bool,
}

server_default_config :: proc() -> Server_Config {
	return Server_Config{
		bind_host = "127.0.0.1",
		port = 7777,
		max_frame = 256 * 1024,
		max_clients = 16,
		max_sessions = 128,
		rate_limit = 1000,
		rate_window_ms = 1000,
	}
}

Net_Cached_Reply :: struct {
	seq:     u32,
	op:      Net_Op,
	payload: []u8,
}

Net_Session :: struct {
	id:            u32,
	token:         string,
	display_name:  string,
	side_id:       i32,
	player_id:     i32,
	is_host:       bool,
	last_seq:      u32,
	rate_count:    int,
	rate_tick:     time.Tick,
	replies:       [dynamic]Net_Cached_Reply,
}

Net_Snapshot_Record :: struct {
	version: u32,
	hash:    u64,
	turn:    i32,
	data:    []u8,
}

Net_Side_Snapshots :: struct {
	side_id: i32,
	records: [dynamic]Net_Snapshot_Record,
}

Server_Conn :: struct {
	srv:      ^Server,
	sock:     net.TCP_Socket,
	thread:   ^thread.Thread,
	requests: int,
}

Server :: struct {
	rt:                   ^engine.Runtime,
	cfg:                  Server_Config,
	mutex:                sync.Mutex,
	listener:             net.TCP_Socket,
	stop:                 u32,
	active_clients:       u32,
	connections_completed: u32,
	sessions:             [dynamic]Net_Session,
	snapshots:            [dynamic]Net_Side_Snapshots,
	conns:                [dynamic]^Server_Conn,
	next_session_id:      u32,
	token_counter:        u32,
	state_version:        u32,
	started:              bool,
	host_claimed:         bool,
	requests_handled:     int,
	secret:               string,
	chat_log:             [dynamic]string,
}

net_clone_bytes :: proc(src: []u8) -> []u8 {
	out := make([]u8, len(src))
	copy(out, src)
	return out
}

net_valid_name :: proc(s: string) -> bool {
	if len(s) > 64 { return false }
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c < 0x20 || c == 0x7f { return false }
	}
	return true
}

net_token_equal :: proc(a, b: string) -> bool {
	if len(a) != len(b) { return false }
	d: u8 = 0
	for i := 0; i < len(a); i += 1 { d |= a[i] ~ b[i] }
	return d == 0
}

@(private)
net_hex_nibble :: proc(v: u8) -> u8 {
	if v < 10 { return u8('0') + v }
	return u8('a') + (v - 10)
}

server_make_token :: proc(srv: ^Server, display: string) -> string {
	srv.token_counter += 1
	input_a := fmt.aprintf("%s|%d|%s", srv.secret, srv.token_counter, display)
	defer delete(input_a)
	digest := crypto_hash.hash_string(.SHA256, input_a)
	defer delete(digest)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "mrcs-")
	n := min(len(digest), 16)
	for i := 0; i < n; i += 1 {
		strings.write_byte(&b, net_hex_nibble(digest[i] >> 4))
		strings.write_byte(&b, net_hex_nibble(digest[i] & 0x0f))
	}
	return strings.clone(strings.to_string(b))
}

server_new :: proc(rt: ^engine.Runtime, cfg: Server_Config) -> Server {
	s := Server{
		rt = rt,
		cfg = cfg,
		stop = 0,
		active_clients = 0,
		connections_completed = 0,
		next_session_id = 0,
		token_counter = 0,
		state_version = 1,
		started = false,
		host_claimed = false,
		requests_handled = 0,
	}
	if s.cfg.max_frame <= 0 || s.cfg.max_frame > NET_MAX_FRAME_HARD {
		s.cfg.max_frame = 256 * 1024
	}
	if s.cfg.max_clients <= 0 { s.cfg.max_clients = 16 }
	if s.cfg.max_sessions <= 0 { s.cfg.max_sessions = 128 }
	if s.cfg.rate_window_ms <= 0 { s.cfg.rate_window_ms = 1000 }
	s.cfg.auth_token = strings.clone(cfg.auth_token)
	s.cfg.host_token = strings.clone(cfg.host_token)
	secret_src := fmt.aprintf("%s|%s|mercurius-m13", cfg.auth_token, cfg.host_token)
	s.secret = secret_src
	return s
}

server_clear_replies :: proc(sess: ^Net_Session) {
	for i := 0; i < len(sess.replies); i += 1 {
		if len(sess.replies[i].payload) > 0 { delete(sess.replies[i].payload) }
	}
	delete(sess.replies)
	sess.replies = nil
}

server_destroy :: proc(srv: ^Server) {
	for i := 0; i < len(srv.sessions); i += 1 {
		sess := &srv.sessions[i]
		if len(sess.token) > 0 { delete(sess.token) }
		if len(sess.display_name) > 0 { delete(sess.display_name) }
		server_clear_replies(sess)
	}
	delete(srv.sessions)
	for i := 0; i < len(srv.snapshots); i += 1 {
		h := &srv.snapshots[i]
		for j := 0; j < len(h.records); j += 1 {
			if len(h.records[j].data) > 0 { delete(h.records[j].data) }
		}
		delete(h.records)
	}
	delete(srv.snapshots)
	delete(srv.conns)
	for &line in srv.chat_log { if len(line) > 0 { delete(line) } }
	delete(srv.chat_log)
	if len(srv.cfg.auth_token) > 0 { delete(srv.cfg.auth_token) }
	if len(srv.cfg.host_token) > 0 { delete(srv.cfg.host_token) }
	if len(srv.secret) > 0 { delete(srv.secret) }
	srv^ = {}
}

server_find_session :: proc(srv: ^Server, token: string) -> int {
	if len(token) == 0 { return -1 }
	for i := 0; i < len(srv.sessions); i += 1 {
		if srv.sessions[i].token == token { return i }
	}
	return -1
}

server_side_owned_by_other :: proc(srv: ^Server, side_id: i32, except_token: string) -> bool {
	for &s in srv.sessions {
		if s.token != except_token && s.side_id == side_id { return true }
	}
	return false
}

server_check_rate :: proc(srv: ^Server, sess: ^Net_Session) -> bool {
	if srv.cfg.rate_limit <= 0 { return true }
	now := time.tick_now()
	elapsed := time.duration_milliseconds(time.tick_diff(sess.rate_tick, now))
	if elapsed >= f64(srv.cfg.rate_window_ms) {
		sess.rate_count = 0
		sess.rate_tick = now
	}
	if sess.rate_count >= srv.cfg.rate_limit { return false }
	sess.rate_count += 1
	return true
}

server_find_cached :: proc(sess: ^Net_Session, seq: u32) -> (op: Net_Op, payload: []u8, ok: bool) {
	for i := 0; i < len(sess.replies); i += 1 {
		if sess.replies[i].seq == seq {
			return sess.replies[i].op, net_clone_bytes(sess.replies[i].payload), true
		}
	}
	return .Unknown, nil, false
}

server_cache_reply :: proc(sess: ^Net_Session, seq: u32, op: Net_Op, payload: []u8) {
	if seq == 0 { return }
	if len(sess.replies) >= 64 {
		old := sess.replies[0]
		if len(old.payload) > 0 { delete(old.payload) }
		ordered_remove(&sess.replies, 0)
	}
	append(&sess.replies, Net_Cached_Reply{
		seq = seq,
		op = op,
		payload = net_clone_bytes(payload),
	})
}

server_store_snapshot :: proc(srv: ^Server, side_id: i32, version: u32, hash: u64, turn: i32, data: []u8) {
	h: ^Net_Side_Snapshots = nil
	for i := 0; i < len(srv.snapshots); i += 1 {
		if srv.snapshots[i].side_id == side_id {
			h = &srv.snapshots[i]
			break
		}
	}
	if h == nil {
		append(&srv.snapshots, Net_Side_Snapshots{side_id = side_id})
		h = &srv.snapshots[len(srv.snapshots) - 1]
	}
	for i := 0; i < len(h.records); i += 1 {
		if h.records[i].version == version {
			if len(h.records[i].data) > 0 { delete(h.records[i].data) }
			h.records[i].hash = hash
			h.records[i].turn = turn
			h.records[i].data = net_clone_bytes(data)
			return
		}
	}
	if len(h.records) >= 16 {
		if len(h.records[0].data) > 0 { delete(h.records[0].data) }
		ordered_remove(&h.records, 0)
	}
	append(&h.records, Net_Snapshot_Record{
		version = version,
		hash = hash,
		turn = turn,
		data = net_clone_bytes(data),
	})
}

server_find_snapshot :: proc(srv: ^Server, side_id: i32, version: u32) -> ([]u8, bool) {
	for i := 0; i < len(srv.snapshots); i += 1 {
		h := &srv.snapshots[i]
		if h.side_id != side_id { continue }
		for j := 0; j < len(h.records); j += 1 {
			if h.records[j].version == version && len(h.records[j].data) > 0 {
				return h.records[j].data, true
			}
		}
	}
	return nil, false
}

server_side_list_text :: proc(srv: ^Server) -> string {
	rows := engine.runtime_net_side_list(srv.rt)
	defer engine.runtime_net_side_list_destroy(rows)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "started=%v turn=%d version=%d\n", srv.started, engine.runtime_net_turn(srv.rt), srv.state_version)
	for row in rows {
		fmt.sbprintf(&b, "side %d name=%s player=%d display=%s ai=%s ingame=%v active=%v autofinish=%v finished=%v priority=%d\n",
			row.id, row.name, row.player_id, row.display_name, row.ai_type,
			row.ingame, row.active, row.autofinish, row.finished_turn, row.priority)
	}
	return strings.clone(strings.to_string(b))
}

// ---- Per-op handlers. Each returns the reply op and an owned payload. ----

server_reply_status :: proc(op: Net_Op, st: Net_Status, msg: string) -> (Net_Op, []u8, bool) {
	return op, net_encode_status_reply(st, msg), false
}

server_handle_hello :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	m, err := net_decode_hello(frame.payload)
	defer net_hello_destroy(&m)
	w := Net_Welcome{status = .Ok}
	if err != "" {
		w.status = .Malformed
		w.message = strings.clone("malformed hello")
		w.state_version = srv.state_version
		payload := net_encode_welcome(w)
		net_welcome_destroy(&w)
		return .Welcome, payload, false
	}
	if len(srv.cfg.auth_token) > 0 && !net_token_equal(m.auth_token, srv.cfg.auth_token) {
		w.status = .Unauthenticated
		w.message = strings.clone("invalid auth token")
		w.state_version = srv.state_version
		payload := net_encode_welcome(w)
		net_welcome_destroy(&w)
		return .Welcome, payload, false
	}
	is_resume := frame.op == .Resume || len(m.resume_token) > 0
	sidx := -1
	if is_resume {
		if len(m.resume_token) == 0 {
			w.status = .UnknownSession
			w.message = strings.clone("missing resume token")
			w.state_version = srv.state_version
			payload := net_encode_welcome(w)
			net_welcome_destroy(&w)
			return .Welcome, payload, false
		}
		sidx = server_find_session(srv, m.resume_token)
		if sidx < 0 {
			w.status = .UnknownSession
			w.message = strings.clone("unknown session token")
			w.state_version = srv.state_version
			payload := net_encode_welcome(w)
			net_welcome_destroy(&w)
			return .Welcome, payload, false
		}
		sess := &srv.sessions[sidx]
		if len(srv.cfg.host_token) > 0 && net_token_equal(m.host_token, srv.cfg.host_token) {
			sess.is_host = true
		}
		if frame.seq != 0 && frame.seq > sess.last_seq { sess.last_seq = frame.seq }
		if len(m.display_name) > 0 && net_valid_name(m.display_name) {
			delete(sess.display_name)
			sess.display_name = strings.clone(m.display_name)
		}
		w.status = .Ok
		w.message = strings.clone("resumed")
		w.session_token = strings.clone(sess.token)
		w.display_name = strings.clone(sess.display_name)
		w.side_id = sess.side_id
		w.player_id = sess.player_id
		w.host = sess.is_host
		w.resumed = true
		w.started = srv.started
		w.turn = engine.runtime_net_turn(srv.rt)
		w.state_version = srv.state_version
		w.server_seq = sess.last_seq
		payload := net_encode_welcome(w)
		net_welcome_destroy(&w)
		return .Welcome, payload, false
	}

	if len(srv.sessions) >= srv.cfg.max_sessions {
		w.status = .Conflict
		w.message = strings.clone("session limit reached")
		w.state_version = srv.state_version
		payload := net_encode_welcome(w)
		net_welcome_destroy(&w)
		return .Welcome, payload, false
	}
	display := m.display_name
	if len(display) == 0 {
		display = fmt.tprintf("player-%d", srv.next_session_id + 1)
	}
	if !net_valid_name(display) {
		w.status = .InvalidArgs
		w.message = strings.clone("invalid display name")
		w.state_version = srv.state_version
		payload := net_encode_welcome(w)
		net_welcome_destroy(&w)
		return .Welcome, payload, false
	}
	srv.next_session_id += 1
	sid := srv.next_session_id
	token := server_make_token(srv, display)
	host := false
	if len(srv.cfg.host_token) > 0 {
		host = net_token_equal(m.host_token, srv.cfg.host_token) && len(m.host_token) > 0
	} else if !srv.host_claimed {
		host = true
		srv.host_claimed = true
	}
	sess := Net_Session{
		id = sid,
		token = token,
		display_name = strings.clone(display),
		side_id = -1,
		player_id = -1,
		is_host = host,
		last_seq = frame.seq,
		rate_tick = time.tick_now(),
	}
	append(&srv.sessions, sess)
	sidx = len(srv.sessions) - 1
	if m.requested_side >= 0 {
		pid, aerr := server_assign_side_internal(srv, sidx, m.requested_side, display, true)
		if aerr != "" {
			// Roll back the just-created session on an explicit bad side.
			last := &srv.sessions[sidx]
			if len(last.token) > 0 { delete(last.token) }
			if len(last.display_name) > 0 { delete(last.display_name) }
			server_clear_replies(last)
			ordered_remove(&srv.sessions, sidx)
			w.status = .UnknownSide if aerr == "unknown side" else .Conflict
			w.message = strings.clone(aerr)
			w.state_version = srv.state_version
			payload := net_encode_welcome(w)
			net_welcome_destroy(&w)
			return .Welcome, payload, false
		}
		_ = pid
	}
	sess = srv.sessions[sidx]
	w.status = .Ok
	w.message = strings.clone("welcome")
	w.session_token = strings.clone(sess.token)
	w.display_name = strings.clone(sess.display_name)
	w.side_id = sess.side_id
	w.player_id = sess.player_id
	w.host = sess.is_host
	w.resumed = false
	w.started = srv.started
	w.turn = engine.runtime_net_turn(srv.rt)
	w.state_version = srv.state_version
	w.server_seq = sess.last_seq
	payload := net_encode_welcome(w)
	net_welcome_destroy(&w)
	return .Welcome, payload, false
}

server_assign_side_internal :: proc(srv: ^Server, sidx: int, side_id: i32, display: string, allow_rebind: bool) -> (i32, string) {
	if sidx < 0 || sidx >= len(srv.sessions) { return -1, "unknown session" }
	sess := &srv.sessions[sidx]
	if server_side_owned_by_other(srv, side_id, sess.token) {
		return -1, "side already assigned"
	}
	if sess.side_id >= 0 && sess.side_id != side_id && !allow_rebind && !sess.is_host {
		return -1, "session already assigned"
	}
	name := strings.trim_space(display)
	if len(name) == 0 { name = sess.display_name }
	pid, aerr := engine.runtime_net_assign_side(srv.rt, side_id, name)
	if aerr != "" { return -1, aerr }
	sess.side_id = side_id
	sess.player_id = pid
	if net_valid_name(name) {
		delete(sess.display_name)
		sess.display_name = strings.clone(name)
	}
	srv.state_version += 1
	return pid, ""
}

server_handle_list :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_token_request(frame.payload)
	defer net_token_request_destroy(&req)
	if err != "" {
		return .ListReply, net_encode_text_reply(.Malformed, "malformed list request", ""), false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		return .ListReply, net_encode_text_reply(.Unauthorized, "invalid session", ""), false
	}
	text := server_side_list_text(srv)
	defer delete(text)
	return .ListReply, net_encode_text_reply(.Ok, "", text), false
}

server_handle_assign :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_assign_request(frame.payload)
	defer net_assign_request_destroy(&req)
	rep := Net_Assign_Reply{status = .Ok, side_id = -1, player_id = -1}
	if err != "" {
		rep.status = .Malformed
		rep.message = strings.clone("malformed assign request")
		payload := net_encode_assign_reply(rep)
		net_assign_reply_destroy(&rep)
		return .AssignReply, payload, false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		rep.status = .Unauthorized
		rep.message = strings.clone("invalid session")
		payload := net_encode_assign_reply(rep)
		net_assign_reply_destroy(&rep)
		return .AssignReply, payload, false
	}
	sess := &srv.sessions[sidx]
	allow_rebind := sess.is_host
	name := req.display_name
	if len(name) == 0 { name = sess.display_name }
	_ = allow_rebind
	if server_side_owned_by_other(srv, req.side_id, sess.token) {
		rep.status = .Conflict
		rep.message = strings.clone("side already assigned")
	} else if sess.side_id >= 0 && sess.side_id != req.side_id && !sess.is_host {
		rep.status = .Conflict
		rep.message = strings.clone("session already assigned")
	} else {
		pid, aerr := engine.runtime_net_assign_side(srv.rt, req.side_id, name)
		if aerr != "" {
			rep.status = .UnknownSide if aerr == "unknown side" else .InvalidArgs
			rep.message = strings.clone(aerr)
		} else {
			sess.side_id = req.side_id
			sess.player_id = pid
			if net_valid_name(name) {
				delete(sess.display_name)
				sess.display_name = strings.clone(name)
			}
			srv.state_version += 1
			rep.status = .Ok
			rep.message = ""
			rep.side_id = req.side_id
			rep.player_id = pid
			rep.display_name = strings.clone(name)
		}
	}
	payload := net_encode_assign_reply(rep)
	net_assign_reply_destroy(&rep)
	return .AssignReply, payload, false
}

server_handle_set_ai :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_set_ai_request(frame.payload)
	defer net_set_ai_request_destroy(&req)
	if err != "" {
		return server_reply_status(.SetAIReply, .Malformed, "malformed set-ai request")
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		return server_reply_status(.SetAIReply, .Unauthorized, "invalid session")
	}
	sess := &srv.sessions[sidx]
	if !sess.is_host {
		return server_reply_status(.SetAIReply, .NotHost, "host privileges required")
	}
	aerr := engine.runtime_net_set_side_ai(srv.rt, req.side_id, req.ai_type)
	if aerr != "" {
		st: Net_Status = .InvalidArgs
		if aerr == "unknown side" { st = .UnknownSide }
		return server_reply_status(.SetAIReply, st, aerr)
	}
	srv.state_version += 1
	return server_reply_status(.SetAIReply, .Ok, "")
}

server_handle_start :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_token_request(frame.payload)
	defer net_token_request_destroy(&req)
	rep := Net_Start_Reply{status = .Ok, turn = 0, state_version = srv.state_version}
	if err != "" {
		rep.status = .Malformed
		rep.message = strings.clone("malformed start request")
		payload := net_encode_start_reply(rep)
		net_start_reply_destroy(&rep)
		return .StartReply, payload, false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		rep.status = .Unauthorized
		rep.message = strings.clone("invalid session")
		payload := net_encode_start_reply(rep)
		net_start_reply_destroy(&rep)
		return .StartReply, payload, false
	}
	if !srv.sessions[sidx].is_host {
		rep.status = .NotHost
		rep.message = strings.clone("host privileges required")
		payload := net_encode_start_reply(rep)
		net_start_reply_destroy(&rep)
		return .StartReply, payload, false
	}
	changed, serr := engine.runtime_net_prepare_start(srv.rt)
	if serr != "" {
		rep.status = .GameOver
		rep.message = strings.clone(serr)
	} else {
		if changed { srv.state_version += 1 }
		srv.started = true
		rep.status = .Ok
		rep.message = strings.clone("")
		rep.started = true
	}
	rep.turn = engine.runtime_net_turn(srv.rt)
	rep.state_version = srv.state_version
	payload := net_encode_start_reply(rep)
	net_start_reply_destroy(&rep)
	return .StartReply, payload, false
}

server_snapshot_hash_for_side :: proc(srv: ^Server, side_id: i32) -> u64 {
	data, h, _turn, err := engine.runtime_net_snapshot_bytes(srv.rt, side_id)
	if err != "" { return 0 }
	defer delete(data)
	return h
}

server_handle_command :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_command_request(frame.payload)
	defer net_command_request_destroy(&req)
	rep := Net_Command_Reply{status = .Ok, side_id = -1, state_version = srv.state_version}
	if err != "" {
		rep.status = .Malformed
		rep.message = strings.clone("malformed command request")
		rep.reason = strings.clone("malformed")
		rep.display_line = strings.clone("error malformed command request")
		rep.turn = engine.runtime_net_turn(srv.rt)
		payload := net_encode_command_reply(rep)
		net_command_reply_destroy(&rep)
		return .CommandReply, payload, false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		rep.status = .Unauthorized
		rep.message = strings.clone("invalid session")
		rep.reason = strings.clone("unauthorized")
		rep.display_line = strings.clone("reject unauthorized")
		rep.turn = engine.runtime_net_turn(srv.rt)
		payload := net_encode_command_reply(rep)
		net_command_reply_destroy(&rep)
		return .CommandReply, payload, false
	}
	sess := &srv.sessions[sidx]
	if !srv.started {
		if srv.cfg.require_start {
			// Let the engine wrapper return setup-closed for side commands;
			// host-only setup commands remain available pre-start.
		} else {
			changed, serr := engine.runtime_net_prepare_start(srv.rt)
			if serr == "" {
				if changed { srv.state_version += 1 }
				srv.started = true
			}
		}
	}
	res := engine.runtime_net_execute_command(
		srv.rt, req.line, sess.side_id, sess.is_host,
		srv.cfg.require_start, srv.started,
	)
	if res.executed { srv.state_version += 1 }
	rep.status = .Ok
	rep.message = strings.clone("")
	rep.command_status = u8(res.status)
	rep.reason = strings.clone(reject_reason_string(res.reason))
	rep.result_code = res.result_code
	rep.display_line = strings.clone(res.display_line)
	rep.side_id = sess.side_id
	rep.turn = res.turn
	rep.state_version = srv.state_version
	if sess.side_id >= 0 {
		rep.snapshot_hash = server_snapshot_hash_for_side(srv, sess.side_id)
	}
	engine.net_command_result_destroy(&res)
	payload := net_encode_command_reply(rep)
	net_command_reply_destroy(&rep)
	return .CommandReply, payload, false
}

// Helper wrapper avoids reaching into unexported engine internals; rejected
// names are stable protocol strings via engine's exported names.
reject_reason_string :: proc(r: engine.Reject_Reason) -> string {
	switch r {
	case .None: return "none"
	case .Malformed: return "malformed"
	case .UnknownCommand: return "unknown-command"
	case .UnknownAction: return "unknown-action"
	case .UnknownTask: return "unknown-task"
	case .UnknownVerb: return "unknown-verb"
	case .InvalidArgs: return "invalid-args"
	case .UnknownSide: return "unknown-side"
	case .UnknownUnit: return "unknown-unit"
	case .OutOfTurn: return "out-of-turn"
	case .ForeignUnit: return "foreign-unit"
	case .GameOver: return "game-over"
	case .ClassifiedOnly: return "classified-only"
	case .Unsupported: return "unsupported"
	case .NoActor: return "no-actor"
	case .NoPlan: return "no-plan"
	case .ActionResultRejected: return "action-result-rejected"
	case .Unauthorized: return "unauthorized"
	case .NotHost: return "not-host"
	case .SetupClosed: return "setup-closed"
	case .Internal: return "internal"
	}
	return "unknown"
}

server_handle_snapshot :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	reply_op := Net_Op.SnapshotReply
	if frame.op == .Delta { reply_op = .DeltaReply }
	req, err := net_decode_snapshot_request(frame.payload)
	defer net_snapshot_request_destroy(&req)
	rep := Net_Snapshot_Reply{status = .Ok}
	if err != "" {
		rep.status = .Malformed
		rep.message = strings.clone("malformed snapshot request")
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		rep.status = .Unauthorized
		rep.message = strings.clone("invalid session")
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	sess := &srv.sessions[sidx]
	if req.flags & ~u32(1) != 0 {
		rep.status = .BadRequest
		rep.message = strings.clone("unsupported snapshot flags")
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	target := req.side_id
	if target < 0 { target = sess.side_id }
	if target < 0 {
		rep.status = .UnknownSide
		rep.message = strings.clone("no side assigned")
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	if !sess.is_host && target != sess.side_id {
		rep.status = .Forbidden
		rep.message = strings.clone("cannot view another side")
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	want_delta := frame.op == .Delta || (req.flags & 1) != 0 || req.since_version > 0
	if want_delta && req.since_version > 0 {
		if base, ok := server_find_snapshot(srv, target, req.since_version); ok {
			curdata, curhash, curturn, serr := engine.runtime_net_snapshot_bytes(srv.rt, target)
			if serr != "" {
				rep.status = .UnknownSide
				rep.message = strings.clone(serr)
				payload := net_encode_snapshot_reply(rep)
				net_snapshot_reply_destroy(&rep)
				return reply_op, payload, false
			}
			delta, derr := net_delta_encode(base, curdata)
			server_store_snapshot(srv, target, srv.state_version, curhash, curturn, curdata)
			delete(curdata)
			if derr != "" {
				rep.status = .Internal
				rep.message = strings.clone(derr)
				payload := net_encode_snapshot_reply(rep)
				net_snapshot_reply_destroy(&rep)
				return reply_op, payload, false
			}
			rep.status = .Ok
			rep.message = strings.clone("")
			rep.side_id = target
			rep.state_version = srv.state_version
			rep.turn = curturn
			rep.hash = curhash
			rep.base_version = req.since_version
			rep.full = false
			rep.data = delta
			payload := net_encode_snapshot_reply(rep)
			net_snapshot_reply_destroy(&rep)
			return reply_op, payload, false
		}
	}
	curdata, curhash, curturn, serr := engine.runtime_net_snapshot_bytes(srv.rt, target)
	if serr != "" {
		rep.status = .UnknownSide
		rep.message = strings.clone(serr)
		payload := net_encode_snapshot_reply(rep)
		net_snapshot_reply_destroy(&rep)
		return reply_op, payload, false
	}
	server_store_snapshot(srv, target, srv.state_version, curhash, curturn, curdata)
	rep.status = .Ok
	rep.message = strings.clone("")
	rep.side_id = target
	rep.state_version = srv.state_version
	rep.turn = curturn
	rep.hash = curhash
	rep.base_version = 0
	rep.full = true
	rep.data = curdata
	payload := net_encode_snapshot_reply(rep)
	net_snapshot_reply_destroy(&rep)
	return reply_op, payload, false
}

server_handle_ping :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_ping(frame.payload)
	defer net_ping_destroy(&req)
	rep := Net_Pong{status = .Ok, state_version = srv.state_version}
	if err != "" {
		rep.status = .Malformed
		rep.message = strings.clone("malformed ping")
		payload := net_encode_pong(rep)
		net_pong_destroy(&rep)
		return .Pong, payload, false
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		rep.status = .Unauthorized
		rep.message = strings.clone("invalid session")
		payload := net_encode_pong(rep)
		net_pong_destroy(&rep)
		return .Pong, payload, false
	}
	rep.status = .Ok
	rep.message = strings.clone("")
	rep.nonce = req.nonce
	if strings.has_prefix(req.text, "__chat__:") {
		msg := strings.trim_space(req.text[len("__chat__:"):])
		if len(msg) > 512 { msg = msg[:512] }
		if len(msg) > 0 {
			line := fmt.aprintf("%s: %s", srv.sessions[sidx].display_name, msg)
			if len(srv.chat_log) >= 64 {
				delete(srv.chat_log[0])
				ordered_remove(&srv.chat_log, 0)
			}
			append(&srv.chat_log, line)
			rep.text = strings.clone(line)
		} else {
			rep.text = strings.clone("")
		}
	} else if req.text == "__chatlog__" {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		for line, i in srv.chat_log {
			if i > 0 { strings.write_byte(&b, '\n') }
			strings.write_string(&b, line)
		}
		rep.text = strings.clone(strings.to_string(b))
	} else {
		rep.text = strings.clone(req.text)
	}
	rep.state_version = srv.state_version
	payload := net_encode_pong(rep)
	net_pong_destroy(&rep)
	return .Pong, payload, false
}

server_handle_shutdown :: proc(srv: ^Server, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	req, err := net_decode_token_request(frame.payload)
	defer net_token_request_destroy(&req)
	if err != "" {
		return server_reply_status(.ShutdownReply, .Malformed, "malformed shutdown request")
	}
	sidx := server_find_session(srv, req.token)
	if sidx < 0 {
		return server_reply_status(.ShutdownReply, .Unauthorized, "invalid session")
	}
	if !srv.sessions[sidx].is_host && len(srv.cfg.host_token) > 0 {
		return server_reply_status(.ShutdownReply, .NotHost, "host privileges required")
	}
	op, pl, _ := server_reply_status(.ShutdownReply, .Ok, "shutdown")
	return op, pl, true
}

server_op_has_token :: proc(op: Net_Op) -> bool {
	#partial switch op {
	case .List, .AssignSide, .SetAI, .Start, .Command, .Snapshot, .Delta, .Ping, .Shutdown:
		return true
	case:
		return false
	}
}

// Dispatches one decoded frame while srv.mutex is held.
server_handle_frame :: proc(srv: ^Server, conn: ^Server_Conn, frame: ^Net_Frame) -> (Net_Op, []u8, bool) {
	srv.requests_handled += 1
	conn.requests += 1

	// Peek the session token for generic duplicate/stale sequence handling and
	// rate limiting. Handlers still fully validate their own payload schema.
	token := ""
	sidx := -1
	if server_op_has_token(frame.op) {
		r := Net_Reader{data = frame.payload, ok = true}
		token = nr_str(&r)
		if r.ok {
			sidx = server_find_session(srv, token)
		}
	}
	if sidx >= 0 && frame.seq != 0 {
		sess := &srv.sessions[sidx]
		if op, payload, ok := server_find_cached(sess, frame.seq); ok {
			if len(token) > 0 { delete(token) }
			return op, payload, false
		}
		if frame.seq <= sess.last_seq {
			msg := strings.clone("stale sequence")
			pl := net_encode_error(Net_Error{status = .StaleSequence, message = msg})
			delete(msg)
			if len(token) > 0 { delete(token) }
			// Keep expected op reply for command replays not in cache.
			if frame.op == .Command {
				rep := Net_Command_Reply{
					status = .StaleSequence,
					message = strings.clone("stale sequence"),
					reason = strings.clone("stale-sequence"),
					display_line = strings.clone("reject stale-sequence"),
				}
				delete(pl)
				payload := net_encode_command_reply(rep)
				net_command_reply_destroy(&rep)
				return .CommandReply, payload, false
			}
			return .Error, pl, false
		}
	}
	if sidx >= 0 {
		if !server_check_rate(srv, &srv.sessions[sidx]) {
			msg := strings.clone("rate limit exceeded")
			pl := net_encode_error(Net_Error{status = .RateLimited, message = msg})
			delete(msg)
			if len(token) > 0 { delete(token) }
			return .Error, pl, false
		}
	}
	if len(token) > 0 { delete(token) }

	resp_op: Net_Op
	resp_payload: []u8
	shutdown_after := false
	#partial switch frame.op {
	case .Hello, .Resume:
		resp_op, resp_payload, shutdown_after = server_handle_hello(srv, frame)
	case .List:
		resp_op, resp_payload, shutdown_after = server_handle_list(srv, frame)
	case .AssignSide:
		resp_op, resp_payload, shutdown_after = server_handle_assign(srv, frame)
	case .SetAI:
		resp_op, resp_payload, shutdown_after = server_handle_set_ai(srv, frame)
	case .Start:
		resp_op, resp_payload, shutdown_after = server_handle_start(srv, frame)
	case .Command:
		resp_op, resp_payload, shutdown_after = server_handle_command(srv, frame)
	case .Snapshot, .Delta:
		resp_op, resp_payload, shutdown_after = server_handle_snapshot(srv, frame)
	case .Ping:
		resp_op, resp_payload, shutdown_after = server_handle_ping(srv, frame)
	case .Shutdown:
		resp_op, resp_payload, shutdown_after = server_handle_shutdown(srv, frame)
	case .Bye:
		resp_op = .Bye
		resp_payload = make([]u8, 0)
	case:
		resp_op = .Error
		resp_payload = net_encode_error(Net_Error{status = .UnsupportedOp, message = "unsupported op"})
	}

	if sidx >= 0 && frame.seq != 0 && resp_op != .Welcome {
		sess := &srv.sessions[sidx]
		server_cache_reply(sess, frame.seq, resp_op, resp_payload)
		if frame.seq > sess.last_seq { sess.last_seq = frame.seq }
	}
	if srv.requests_handled >= srv.cfg.max_requests && srv.cfg.max_requests > 0 {
		shutdown_after = true
	}
	return resp_op, resp_payload, shutdown_after
}

server_worker_proc :: proc(data: rawptr) {
	job := (^Server_Conn)(data)
	srv := job.srv
	defer {
		net.close(job.sock)
		sync.atomic_sub(&srv.active_clients, u32(1))
		sync.atomic_add(&srv.connections_completed, u32(1))
		if srv.cfg.once {
			sync.atomic_store(&srv.stop, u32(1))
		}
	}
	net_set_socket_timeouts(job.sock, 100, 5000)
	for sync.atomic_load(&srv.stop) == 0 {
		frame, status, fatal, err := net_recv_frame(job.sock, srv.cfg.max_frame, &srv.stop)
		if err != "" {
			if fatal {
				if err != "connection closed" && err != "stopped" {
					msg := strings.clone(err)
					pl := net_encode_error(Net_Error{status = status, message = msg})
					delete(msg)
					_ = net_send_frame(job.sock, .Error, frame.seq, pl)
					delete(pl)
				}
				break
			}
			msg := strings.clone(err)
			pl := net_encode_error(Net_Error{status = status, message = msg})
			delete(msg)
			_ = net_send_frame(job.sock, .Error, frame.seq, pl)
			delete(pl)
			continue
		}
		seq := frame.seq
		sync.mutex_lock(&srv.mutex)
		resp_op, resp_payload, shutdown_after := server_handle_frame(srv, job, &frame)
		sync.mutex_unlock(&srv.mutex)
		net_frame_destroy(&frame)
		if len(resp_payload) > 0 || resp_op != .Unknown {
			if serr := net_send_frame(job.sock, resp_op, seq, resp_payload); serr != "" {
				if len(resp_payload) > 0 { delete(resp_payload) }
				break
			}
		}
		if len(resp_payload) > 0 { delete(resp_payload) }
		if shutdown_after {
			sync.atomic_store(&srv.stop, u32(1))
			break
		}
	}
}

@(private)
server_parse_bind :: proc(host: string) -> (net.Address, string) {
	h := host
	if len(h) == 0 || h == "localhost" {
		return net.IP4_Address{127, 0, 0, 1}, ""
	}
	if a := net.parse_address(h); a != nil { return a, "" }
	return nil, "invalid bind address"
}

server_run :: proc(rt: ^engine.Runtime, cfg_in: Server_Config) -> (int, string) {
	cfg := cfg_in
	if len(cfg.bind_host) == 0 { cfg.bind_host = "127.0.0.1" }
	if cfg.max_frame <= 0 || cfg.max_frame > NET_MAX_FRAME_HARD {
		cfg.max_frame = 256 * 1024
	}
	addr, aerr := server_parse_bind(cfg.bind_host)
	if aerr != "" { return 2, aerr }
	ep := net.Endpoint{address = addr, port = cfg.port}
	listener, lerr := net.listen_tcp(ep, 64)
	if lerr != nil {
		return 1, fmt.tprintf("listen %s:%d failed: %v", cfg.bind_host, cfg.port, lerr)
	}
	srv := server_new(rt, cfg)
	defer server_destroy(&srv)
	srv.listener = listener
	if berr := net.set_blocking(listener, false); berr != nil {
		net.close(listener)
		return 1, fmt.tprintf("nonblocking listen socket failed: %v", berr)
	}
	bound, berr2 := net.bound_endpoint(listener)
	bound_port := cfg.port
	if berr2 == nil { bound_port = bound.port }
	fmt.printf("MRCNET server listening host=%s port=%d version=%d\n",
		cfg.bind_host, bound_port, NET_VERSION)

	start_tick := time.tick_now()
	for sync.atomic_load(&srv.stop) == 0 {
		if cfg.duration_ms > 0 {
			elapsed := time.duration_milliseconds(time.tick_since(start_tick))
			if elapsed >= f64(cfg.duration_ms) { break }
		}
		if cfg.once && sync.atomic_load(&srv.connections_completed) > 0 { break }
		client, _remote, err := net.accept_tcp(listener)
		if err != nil {
			if err == .Would_Block || err == .Interrupted {
				time.sleep(5 * time.Millisecond)
				continue
			}
			if sync.atomic_load(&srv.stop) != 0 { break }
			// Keep serving after transient accepts unless shutting down.
			time.sleep(5 * time.Millisecond)
			continue
		}
		net_set_socket_timeouts(client, 100, 5000)
		active := sync.atomic_load(&srv.active_clients)
		if active >= u32(cfg.max_clients) {
			msg := strings.clone("server client limit reached")
			pl := net_encode_error(Net_Error{status = .Conflict, message = msg})
			delete(msg)
			_ = net_send_frame(client, .Error, 0, pl)
			delete(pl)
			net.close(client)
			continue
		}
		job := new(Server_Conn)
		job.srv = &srv
		job.sock = client
		job.requests = 0
		sync.atomic_add(&srv.active_clients, u32(1))
		t := thread.create_and_start_with_data(job, server_worker_proc, nil, .Normal, false, "mercurius-net")
		if t == nil {
			sync.atomic_sub(&srv.active_clients, u32(1))
			net.close(client)
			free(job)
			continue
		}
		job.thread = t
		sync.mutex_lock(&srv.mutex)
		append(&srv.conns, job)
		sync.mutex_unlock(&srv.mutex)
		if cfg.verbose {
			fmt.printf("MRCNET connection accepted\n")
		}
	}

	sync.atomic_store(&srv.stop, u32(1))
	net.close(listener)
	// Workers observe stop via 100ms receive timeouts / atomic checks; join
	// them without aborting in-flight replies.
	for i := 0; i < len(srv.conns); i += 1 {
		if srv.conns[i].thread != nil {
			thread.destroy(srv.conns[i].thread)
		}
		free(srv.conns[i])
	}
	clear(&srv.conns)
	fmt.printf("MRCNET server shutdown requests=%d sessions=%d\n",
		srv.requests_handled, len(srv.sessions))
	return 0, ""
}


// ---- In-process async host API for native UI/lobby and loopback tests ----

Server_Handle :: struct {
	srv:        ^Server,
	listener:   net.TCP_Socket,
	thread:     ^thread.Thread,
	bound_port: int,
}

server_async_accept_proc :: proc(data: rawptr) {
	h := (^Server_Handle)(data)
	if h == nil || h.srv == nil { return }
	srv := h.srv
	for sync.atomic_load(&srv.stop) == 0 {
		client, _remote, err := net.accept_tcp(h.listener)
		if err != nil {
			if err == .Would_Block || err == .Interrupted {
				time.sleep(5 * time.Millisecond)
				continue
			}
			if sync.atomic_load(&srv.stop) != 0 { break }
			time.sleep(5 * time.Millisecond)
			continue
		}
		net_set_socket_timeouts(client, 100, 5000)
		active := sync.atomic_load(&srv.active_clients)
		if active >= u32(srv.cfg.max_clients) {
			msg := strings.clone("server client limit reached")
			pl := net_encode_error(Net_Error{status = .Conflict, message = msg})
			delete(msg)
			_ = net_send_frame(client, .Error, 0, pl)
			delete(pl)
			net.close(client)
			continue
		}
		job := new(Server_Conn)
		job.srv = srv
		job.sock = client
		sync.atomic_add(&srv.active_clients, u32(1))
		t := thread.create_and_start_with_data(job, server_worker_proc, nil, .Normal, false, "mercurius-net")
		if t == nil {
			sync.atomic_sub(&srv.active_clients, u32(1))
			net.close(client)
			free(job)
			continue
		}
		job.thread = t
		sync.mutex_lock(&srv.mutex)
		append(&srv.conns, job)
		sync.mutex_unlock(&srv.mutex)
	}
	sync.atomic_store(&srv.stop, u32(1))
	net.close(h.listener)
	for i := 0; i < len(srv.conns); i += 1 {
		if srv.conns[i].thread != nil {
			thread.destroy(srv.conns[i].thread)
		}
		free(srv.conns[i])
	}
	clear(&srv.conns)
}

server_start_async :: proc(rt: ^engine.Runtime, cfg_in: Server_Config) -> (h: ^Server_Handle, err: string) {
	old_alloc := context.allocator
	context.allocator = runtime.heap_allocator()
	defer context.allocator = old_alloc
	cfg := cfg_in
	if len(cfg.bind_host) == 0 { cfg.bind_host = "127.0.0.1" }
	if cfg.max_frame <= 0 || cfg.max_frame > NET_MAX_FRAME_HARD { cfg.max_frame = 256 * 1024 }
	if cfg.max_clients <= 0 { cfg.max_clients = 16 }
	if cfg.max_sessions <= 0 { cfg.max_sessions = 128 }
	if cfg.rate_window_ms <= 0 { cfg.rate_window_ms = 1000 }
	addr, aerr := server_parse_bind(cfg.bind_host)
	if aerr != "" { return nil, aerr }
	ep := net.Endpoint{address = addr, port = cfg.port}
	listener, lerr := net.listen_tcp(ep, 64)
	if lerr != nil { return nil, fmt.tprintf("listen %s:%d failed: %v", cfg.bind_host, cfg.port, lerr) }
	if berr := net.set_blocking(listener, false); berr != nil {
		net.close(listener)
		return nil, fmt.tprintf("nonblocking listen socket failed: %v", berr)
	}
	bound, berr2 := net.bound_endpoint(listener)
	bound_port := cfg.port
	if berr2 == nil { bound_port = bound.port }
	srv := new(Server)
	srv^ = server_new(rt, cfg)
	srv.listener = listener
	h = new(Server_Handle)
	h.srv = srv
	h.listener = listener
	h.bound_port = bound_port
	th := thread.create_and_start_with_data(h, server_async_accept_proc, nil, .Normal, false, "mercurius-net-host")
	if th == nil {
		net.close(listener)
		server_destroy(srv)
		free(srv)
		free(h)
		return nil, "cannot start host accept thread"
	}
	h.thread = th
	return h, ""
}

server_stop_async :: proc(h: ^Server_Handle) {
	if h == nil { return }
	old_alloc := context.allocator
	context.allocator = runtime.heap_allocator()
	defer context.allocator = old_alloc
	if h.srv != nil {
		sync.atomic_store(&h.srv.stop, u32(1))
	}
	if h.thread != nil {
		thread.destroy(h.thread)
		h.thread = nil
	}
	if h.srv != nil {
		server_destroy(h.srv)
		free(h.srv)
		h.srv = nil
	}
	free(h)
}
