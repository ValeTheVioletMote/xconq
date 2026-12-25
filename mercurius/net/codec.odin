package mnet

import "core:strings"

// M13 versioned server-authoritative protocol codec. Frames are deterministic,
// length-bounded and checksummed; every op has a strict payload schema with no
// trailing bytes accepted. The transport framing is independent of the
// historical tp.c protocol.

NET_MAGIC :: "MRCNET13"
NET_VERSION :: u16(1)
NET_HEADER_SIZE :: 32
NET_MAX_FRAME_HARD :: 16 * 1024 * 1024
NET_MAX_FIELD :: 8 * 1024 * 1024

Net_Op :: enum u16 {
	Unknown = 0,
	Hello = 1,
	Welcome = 2,
	Error = 3,
	List = 4,
	ListReply = 5,
	AssignSide = 6,
	AssignReply = 7,
	SetAI = 8,
	SetAIReply = 9,
	Start = 10,
	StartReply = 11,
	Command = 12,
	CommandReply = 13,
	Snapshot = 14,
	SnapshotReply = 15,
	Delta = 16,
	DeltaReply = 17,
	Resume = 18,
	ResumeReply = 19,
	Ping = 20,
	Pong = 21,
	Shutdown = 22,
	ShutdownReply = 23,
	Bye = 24,
}

Net_Status :: enum i32 {
	Ok = 0,
	BadRequest,
	Malformed,
	UnsupportedVersion,
	Unauthenticated,
	Unauthorized,
	Forbidden,
	NotHost,
	Conflict,
	RateLimited,
	TooLarge,
	BadChecksum,
	StaleSequence,
	UnknownSession,
	UnknownSide,
	InvalidArgs,
	NotStarted,
	SetupClosed,
	GameOver,
	Timeout,
	Internal,
	UnsupportedOp,
}

net_status_name :: proc(s: Net_Status) -> string {
	switch s {
	case .Ok: return "ok"
	case .BadRequest: return "bad-request"
	case .Malformed: return "malformed"
	case .UnsupportedVersion: return "unsupported-version"
	case .Unauthenticated: return "unauthenticated"
	case .Unauthorized: return "unauthorized"
	case .Forbidden: return "forbidden"
	case .NotHost: return "not-host"
	case .Conflict: return "conflict"
	case .RateLimited: return "rate-limited"
	case .TooLarge: return "too-large"
	case .BadChecksum: return "bad-checksum"
	case .StaleSequence: return "stale-sequence"
	case .UnknownSession: return "unknown-session"
	case .UnknownSide: return "unknown-side"
	case .InvalidArgs: return "invalid-args"
	case .NotStarted: return "not-started"
	case .SetupClosed: return "setup-closed"
	case .GameOver: return "game-over"
	case .Timeout: return "timeout"
	case .Internal: return "internal"
	case .UnsupportedOp: return "unsupported-op"
	}
	return "unknown"
}

net_op_name :: proc(op: Net_Op) -> string {
	switch op {
	case .Hello: return "hello"
	case .Welcome: return "welcome"
	case .Error: return "error"
	case .List: return "list"
	case .ListReply: return "list-reply"
	case .AssignSide: return "assign-side"
	case .AssignReply: return "assign-reply"
	case .SetAI: return "set-ai"
	case .SetAIReply: return "set-ai-reply"
	case .Start: return "start"
	case .StartReply: return "start-reply"
	case .Command: return "command"
	case .CommandReply: return "command-reply"
	case .Snapshot: return "snapshot"
	case .SnapshotReply: return "snapshot-reply"
	case .Delta: return "delta"
	case .DeltaReply: return "delta-reply"
	case .Resume: return "resume"
	case .ResumeReply: return "resume-reply"
	case .Ping: return "ping"
	case .Pong: return "pong"
	case .Shutdown: return "shutdown"
	case .ShutdownReply: return "shutdown-reply"
	case .Bye: return "bye"
	case .Unknown: return "unknown"
	}
	return "unknown"
}

Net_Writer :: struct {
	buf: [dynamic]u8,
}

nw_u8 :: proc(w: ^Net_Writer, v: u8) {
	append(&w.buf, v)
}
nw_u16 :: proc(w: ^Net_Writer, v: u16) {
	append(&w.buf, u8(v & 0xff))
	append(&w.buf, u8((v >> 8) & 0xff))
}
nw_u32 :: proc(w: ^Net_Writer, v: u32) {
	append(&w.buf, u8(v & 0xff))
	append(&w.buf, u8((v >> 8) & 0xff))
	append(&w.buf, u8((v >> 16) & 0xff))
	append(&w.buf, u8((v >> 24) & 0xff))
}
nw_u64 :: proc(w: ^Net_Writer, v: u64) {
	for i := 0; i < 8; i += 1 { append(&w.buf, u8((v >> u32(i * 8)) & 0xff)) }
}
nw_i32 :: proc(w: ^Net_Writer, v: i32) { nw_u32(w, transmute(u32)v) }
nw_bool :: proc(w: ^Net_Writer, v: bool) { nw_u8(w, 1 if v else 0) }
nw_str :: proc(w: ^Net_Writer, s: string) {
	if len(s) > NET_MAX_FIELD {
		nw_u32(w, u32(NET_MAX_FIELD))
		return
	}
	nw_u32(w, u32(len(s)))
	for i := 0; i < len(s); i += 1 { append(&w.buf, s[i]) }
}
nw_blob :: proc(w: ^Net_Writer, b: []u8) {
	nw_u32(w, u32(len(b)))
	for v in b { append(&w.buf, v) }
}

Net_Reader :: struct {
	data: []u8,
	pos:  int,
	ok:   bool,
}

nr_u8 :: proc(r: ^Net_Reader) -> u8 {
	if !r.ok || r.pos >= len(r.data) { r.ok = false; return 0 }
	v := r.data[r.pos]
	r.pos += 1
	return v
}
nr_u16 :: proc(r: ^Net_Reader) -> u16 {
	if !r.ok || r.pos + 2 > len(r.data) { r.ok = false; return 0 }
	v := u16(r.data[r.pos]) | (u16(r.data[r.pos + 1]) << 8)
	r.pos += 2
	return v
}
nr_u32 :: proc(r: ^Net_Reader) -> u32 {
	if !r.ok || r.pos + 4 > len(r.data) { r.ok = false; return 0 }
	v := u32(r.data[r.pos]) | (u32(r.data[r.pos + 1]) << 8) |
		(u32(r.data[r.pos + 2]) << 16) | (u32(r.data[r.pos + 3]) << 24)
	r.pos += 4
	return v
}
nr_u64 :: proc(r: ^Net_Reader) -> u64 {
	if !r.ok || r.pos + 8 > len(r.data) { r.ok = false; return 0 }
	v: u64 = 0
	for i := 0; i < 8; i += 1 {
		v |= u64(r.data[r.pos + i]) << u32(i * 8)
	}
	r.pos += 8
	return v
}
nr_i32 :: proc(r: ^Net_Reader) -> i32 { return transmute(i32)nr_u32(r) }
nr_bool :: proc(r: ^Net_Reader) -> bool {
	v := nr_u8(r)
	if v > 1 { r.ok = false; return false }
	return v == 1
}
nr_str :: proc(r: ^Net_Reader) -> string {
	n := nr_u32(r)
	if !r.ok || int(n) > NET_MAX_FIELD || int(n) > len(r.data) - r.pos {
		r.ok = false
		return ""
	}
	s := strings.clone(string(r.data[r.pos:r.pos + int(n)]))
	r.pos += int(n)
	return s
}
nr_blob :: proc(r: ^Net_Reader) -> []u8 {
	n := nr_u32(r)
	if !r.ok || int(n) > NET_MAX_FIELD || int(n) > len(r.data) - r.pos {
		r.ok = false
		return nil
	}
	out := make([]u8, int(n))
	copy(out, r.data[r.pos:r.pos + int(n)])
	r.pos += int(n)
	return out
}

net_fnv1a :: proc(data: []u8) -> u64 {
	h: u64 = 14695981039346656037
	for b in data {
		h = (h ~ u64(b)) * 1099511628211
	}
	return h
}

@(private)
net_mix_u16 :: proc(h_in: u64, v: u16) -> u64 {
	h := h_in
	h = (h ~ u64(v & 0xff)) * 1099511628211
	h = (h ~ u64((v >> 8) & 0xff)) * 1099511628211
	return h
}
@(private)
net_mix_u32 :: proc(h_in: u64, v: u32) -> u64 {
	h := h_in
	for i := 0; i < 4; i += 1 {
		h = (h ~ u64((v >> u32(i * 8)) & 0xff)) * 1099511628211
	}
	return h
}
@(private)
net_mix_u64 :: proc(h_in: u64, v: u64) -> u64 {
	h := h_in
	for i := 0; i < 8; i += 1 {
		h = (h ~ u64((v >> u32(i * 8)) & 0xff)) * 1099511628211
	}
	return h
}

net_frame_checksum :: proc(version: u16, op: u16, flags: u32, seq: u32, payload: []u8) -> u64 {
	h: u64 = 14695981039346656037
	h = net_mix_u16(h, version)
	h = net_mix_u16(h, op)
	h = net_mix_u32(h, flags)
	h = net_mix_u32(h, seq)
	h = net_mix_u32(h, u32(len(payload)))
	for b in payload { h = (h ~ u64(b)) * 1099511628211 }
	return h
}

Net_Frame :: struct {
	version: u16,
	op:      Net_Op,
	flags:   u32,
	seq:     u32,
	payload: []u8,
}

net_frame_destroy :: proc(f: ^Net_Frame) {
	if len(f.payload) > 0 { delete(f.payload) }
	f^ = {}
}

net_encode_frame :: proc(op: Net_Op, seq: u32, payload: []u8, flags: u32 = 0) -> ([]u8, string) {
	if op == .Unknown || op > .Bye { return nil, "protocol: unsupported op" }
	if flags != 0 { return nil, "protocol: unsupported flags" }
	if len(payload) > NET_MAX_FRAME_HARD { return nil, "protocol: payload too large" }
	w := Net_Writer{}
	magic := NET_MAGIC
	for i := 0; i < len(magic); i += 1 { nw_u8(&w, magic[i]) }
	nw_u16(&w, NET_VERSION)
	nw_u16(&w, u16(op))
	nw_u32(&w, flags)
	nw_u32(&w, seq)
	nw_u32(&w, u32(len(payload)))
	sum := net_frame_checksum(NET_VERSION, u16(op), flags, seq, payload)
	nw_u64(&w, sum)
	for b in payload { append(&w.buf, b) }
	return w.buf[:], ""
}

// Decodes a complete frame buffer and enforces magic/version/flags/op, frame
// and field sizes, exact payload length, and checksum. Payload is cloned.
net_decode_frame :: proc(data: []u8, max_frame := NET_MAX_FRAME_HARD) -> (f: Net_Frame, err: string) {
	if len(data) < NET_HEADER_SIZE { return f, "protocol: truncated frame header" }
	magic := NET_MAGIC
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] { return f, "protocol: bad magic" }
	}
	pos := len(magic)
	ver := u16(data[pos]) | (u16(data[pos + 1]) << 8); pos += 2
	if ver != NET_VERSION { return f, "protocol: unsupported version" }
	opv := u16(data[pos]) | (u16(data[pos + 1]) << 8); pos += 2
	if opv == 0 || opv > u16(Net_Op.Bye) { return f, "protocol: unknown op" }
	flags := u32(data[pos]) | (u32(data[pos + 1]) << 8) |
		(u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24); pos += 4
	if flags != 0 { return f, "protocol: unsupported flags" }
	seq := u32(data[pos]) | (u32(data[pos + 1]) << 8) |
		(u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24); pos += 4
	plen := u32(data[pos]) | (u32(data[pos + 1]) << 8) |
		(u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24); pos += 4
	sum_stored: u64 = 0
	for i := 0; i < 8; i += 1 { sum_stored |= u64(data[pos + i]) << u32(i * 8) }
	pos += 8
	if int(plen) > max_frame || int(plen) > NET_MAX_FRAME_HARD {
		return f, "protocol: frame exceeds size limit"
	}
	if int(plen) != len(data) - NET_HEADER_SIZE {
		return f, "protocol: length mismatch"
	}
	payload := data[NET_HEADER_SIZE:]
	sum := net_frame_checksum(ver, opv, flags, seq, payload)
	if sum != sum_stored { return f, "protocol: checksum mismatch" }
	f.version = ver
	f.op = Net_Op(opv)
	f.flags = flags
	f.seq = seq
	f.payload = make([]u8, int(plen))
	copy(f.payload, payload)
	return f, ""
}

net_payload_finish :: proc(r: ^Net_Reader, tag: string) -> string {
	_ = tag
	if !r.ok { return "malformed payload" }
	if r.pos != len(r.data) { return "trailing payload bytes" }
	return ""
}

// ---- Payload messages ----

Net_Hello :: struct {
	auth_token:     string,
	host_token:     string,
	display_name:   string,
	resume_token:   string,
	requested_side: i32,
	flags:          u32,
}
net_hello_destroy :: proc(m: ^Net_Hello) {
	if len(m.auth_token) > 0 { delete(m.auth_token) }
	if len(m.host_token) > 0 { delete(m.host_token) }
	if len(m.display_name) > 0 { delete(m.display_name) }
	if len(m.resume_token) > 0 { delete(m.resume_token) }
	m^ = {}
}
net_encode_hello :: proc(m: Net_Hello) -> []u8 {
	w := Net_Writer{}
	nw_str(&w, m.auth_token); nw_str(&w, m.host_token)
	nw_str(&w, m.display_name); nw_str(&w, m.resume_token)
	nw_i32(&w, m.requested_side); nw_u32(&w, m.flags)
	return w.buf[:]
}
net_decode_hello :: proc(data: []u8) -> (m: Net_Hello, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.auth_token = nr_str(&r); m.host_token = nr_str(&r)
	m.display_name = nr_str(&r); m.resume_token = nr_str(&r)
	m.requested_side = nr_i32(&r); m.flags = nr_u32(&r)
	err = net_payload_finish(&r, "hello")
	if err != "" { net_hello_destroy(&m) }
	return
}

Net_Welcome :: struct {
	status:        Net_Status,
	message:       string,
	session_token: string,
	display_name:  string,
	side_id:       i32,
	player_id:     i32,
	host:          bool,
	resumed:       bool,
	started:       bool,
	turn:          i32,
	state_version: u32,
	server_seq:    u32,
}
net_welcome_destroy :: proc(m: ^Net_Welcome) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.session_token) > 0 { delete(m.session_token) }
	if len(m.display_name) > 0 { delete(m.display_name) }
	m^ = {}
}
net_encode_welcome :: proc(m: Net_Welcome) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message)
	nw_str(&w, m.session_token); nw_str(&w, m.display_name)
	nw_i32(&w, m.side_id); nw_i32(&w, m.player_id)
	nw_bool(&w, m.host); nw_bool(&w, m.resumed); nw_bool(&w, m.started)
	nw_i32(&w, m.turn); nw_u32(&w, m.state_version); nw_u32(&w, m.server_seq)
	return w.buf[:]
}
net_decode_welcome :: proc(data: []u8) -> (m: Net_Welcome, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r)
	if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st)
	m.message = nr_str(&r); m.session_token = nr_str(&r); m.display_name = nr_str(&r)
	m.side_id = nr_i32(&r); m.player_id = nr_i32(&r)
	m.host = nr_bool(&r); m.resumed = nr_bool(&r); m.started = nr_bool(&r)
	m.turn = nr_i32(&r); m.state_version = nr_u32(&r); m.server_seq = nr_u32(&r)
	err = net_payload_finish(&r, "welcome")
	if err != "" { net_welcome_destroy(&m) }
	return
}

Net_Error :: struct { status: Net_Status, message: string }
net_error_destroy :: proc(m: ^Net_Error) { if len(m.message) > 0 { delete(m.message) }; m^ = {} }
net_encode_error :: proc(m: Net_Error) -> []u8 {
	w := Net_Writer{}; nw_i32(&w, i32(m.status)); nw_str(&w, m.message)
	return w.buf[:]
}
net_decode_error :: proc(data: []u8) -> (m: Net_Error, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r)
	err = net_payload_finish(&r, "error")
	if err != "" { net_error_destroy(&m) }
	return
}

Net_Token_Request :: struct { token: string }
net_token_request_destroy :: proc(m: ^Net_Token_Request) { if len(m.token) > 0 { delete(m.token) }; m^ = {} }
net_encode_token_request :: proc(token: string) -> []u8 {
	w := Net_Writer{}; nw_str(&w, token); return w.buf[:]
}
net_decode_token_request :: proc(data: []u8) -> (m: Net_Token_Request, err: string) {
	r := Net_Reader{data = data, ok = true}; m.token = nr_str(&r)
	err = net_payload_finish(&r, "token-request")
	if err != "" { net_token_request_destroy(&m) }
	return
}

Net_Status_Reply :: struct { status: Net_Status, message: string }
net_status_reply_destroy :: proc(m: ^Net_Status_Reply) { if len(m.message) > 0 { delete(m.message) }; m^ = {} }
net_encode_status_reply :: proc(status: Net_Status, message: string) -> []u8 {
	w := Net_Writer{}; nw_i32(&w, i32(status)); nw_str(&w, message); return w.buf[:]
}
net_decode_status_reply :: proc(data: []u8, tag: string) -> (m: Net_Status_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r)
	err = net_payload_finish(&r, tag)
	if err != "" { net_status_reply_destroy(&m) }
	return
}

Net_Text_Reply :: struct { status: Net_Status, message: string, text: string }
net_text_reply_destroy :: proc(m: ^Net_Text_Reply) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.text) > 0 { delete(m.text) }
	m^ = {}
}
net_encode_text_reply :: proc(st: Net_Status, message, text: string) -> []u8 {
	w := Net_Writer{}; nw_i32(&w, i32(st)); nw_str(&w, message); nw_str(&w, text); return w.buf[:]
}
net_decode_text_reply :: proc(data: []u8, tag: string) -> (m: Net_Text_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r); m.text = nr_str(&r)
	err = net_payload_finish(&r, tag)
	if err != "" { net_text_reply_destroy(&m) }
	return
}

Net_Assign_Request :: struct { token: string, side_id: i32, display_name: string }
net_assign_request_destroy :: proc(m: ^Net_Assign_Request) {
	if len(m.token) > 0 { delete(m.token) }
	if len(m.display_name) > 0 { delete(m.display_name) }
	m^ = {}
}
net_encode_assign_request :: proc(m: Net_Assign_Request) -> []u8 {
	w := Net_Writer{}; nw_str(&w, m.token); nw_i32(&w, m.side_id); nw_str(&w, m.display_name); return w.buf[:]
}
net_decode_assign_request :: proc(data: []u8) -> (m: Net_Assign_Request, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.token = nr_str(&r); m.side_id = nr_i32(&r); m.display_name = nr_str(&r)
	err = net_payload_finish(&r, "assign-request")
	if err != "" { net_assign_request_destroy(&m) }
	return
}

Net_Assign_Reply :: struct { status: Net_Status, message: string, side_id: i32, player_id: i32, display_name: string }
net_assign_reply_destroy :: proc(m: ^Net_Assign_Reply) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.display_name) > 0 { delete(m.display_name) }
	m^ = {}
}
net_encode_assign_reply :: proc(m: Net_Assign_Reply) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message); nw_i32(&w, m.side_id)
	nw_i32(&w, m.player_id); nw_str(&w, m.display_name)
	return w.buf[:]
}
net_decode_assign_reply :: proc(data: []u8) -> (m: Net_Assign_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r); m.side_id = nr_i32(&r)
	m.player_id = nr_i32(&r); m.display_name = nr_str(&r)
	err = net_payload_finish(&r, "assign-reply")
	if err != "" { net_assign_reply_destroy(&m) }
	return
}

Net_SetAI_Request :: struct { token: string, side_id: i32, ai_type: string }
net_set_ai_request_destroy :: proc(m: ^Net_SetAI_Request) {
	if len(m.token) > 0 { delete(m.token) }
	if len(m.ai_type) > 0 { delete(m.ai_type) }
	m^ = {}
}
net_encode_set_ai_request :: proc(m: Net_SetAI_Request) -> []u8 {
	w := Net_Writer{}; nw_str(&w, m.token); nw_i32(&w, m.side_id); nw_str(&w, m.ai_type); return w.buf[:]
}
net_decode_set_ai_request :: proc(data: []u8) -> (m: Net_SetAI_Request, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.token = nr_str(&r); m.side_id = nr_i32(&r); m.ai_type = nr_str(&r)
	err = net_payload_finish(&r, "set-ai-request")
	if err != "" { net_set_ai_request_destroy(&m) }
	return
}

Net_Start_Reply :: struct { status: Net_Status, message: string, started: bool, turn: i32, state_version: u32 }
net_start_reply_destroy :: proc(m: ^Net_Start_Reply) { if len(m.message) > 0 { delete(m.message) }; m^ = {} }
net_encode_start_reply :: proc(m: Net_Start_Reply) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message); nw_bool(&w, m.started)
	nw_i32(&w, m.turn); nw_u32(&w, m.state_version)
	return w.buf[:]
}
net_decode_start_reply :: proc(data: []u8) -> (m: Net_Start_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r); m.started = nr_bool(&r)
	m.turn = nr_i32(&r); m.state_version = nr_u32(&r)
	err = net_payload_finish(&r, "start-reply")
	if err != "" { net_start_reply_destroy(&m) }
	return
}

Net_Command_Request :: struct { token: string, line: string }
net_command_request_destroy :: proc(m: ^Net_Command_Request) {
	if len(m.token) > 0 { delete(m.token) }
	if len(m.line) > 0 { delete(m.line) }
	m^ = {}
}
net_encode_command_request :: proc(token, line: string) -> []u8 {
	w := Net_Writer{}; nw_str(&w, token); nw_str(&w, line); return w.buf[:]
}
net_decode_command_request :: proc(data: []u8) -> (m: Net_Command_Request, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.token = nr_str(&r); m.line = nr_str(&r)
	err = net_payload_finish(&r, "command-request")
	if err != "" { net_command_request_destroy(&m) }
	return
}

Net_Command_Reply :: struct {
	status:         Net_Status,
	message:        string,
	command_status: u8,
	reason:         string,
	result_code:    i32,
	display_line:   string,
	side_id:        i32,
	turn:           i32,
	state_version:  u32,
	snapshot_hash:  u64,
}
net_command_reply_destroy :: proc(m: ^Net_Command_Reply) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.reason) > 0 { delete(m.reason) }
	if len(m.display_line) > 0 { delete(m.display_line) }
	m^ = {}
}
net_encode_command_reply :: proc(m: Net_Command_Reply) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message)
	nw_u8(&w, m.command_status); nw_str(&w, m.reason); nw_i32(&w, m.result_code)
	nw_str(&w, m.display_line); nw_i32(&w, m.side_id); nw_i32(&w, m.turn)
	nw_u32(&w, m.state_version); nw_u64(&w, m.snapshot_hash)
	return w.buf[:]
}
net_decode_command_reply :: proc(data: []u8) -> (m: Net_Command_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r)
	m.command_status = nr_u8(&r); m.reason = nr_str(&r); m.result_code = nr_i32(&r)
	m.display_line = nr_str(&r); m.side_id = nr_i32(&r); m.turn = nr_i32(&r)
	m.state_version = nr_u32(&r); m.snapshot_hash = nr_u64(&r)
	err = net_payload_finish(&r, "command-reply")
	if err != "" { net_command_reply_destroy(&m) }
	return
}

Net_Snapshot_Request :: struct { token: string, side_id: i32, since_version: u32, flags: u32 }
net_snapshot_request_destroy :: proc(m: ^Net_Snapshot_Request) { if len(m.token) > 0 { delete(m.token) }; m^ = {} }
net_encode_snapshot_request :: proc(m: Net_Snapshot_Request) -> []u8 {
	w := Net_Writer{}
	nw_str(&w, m.token); nw_i32(&w, m.side_id); nw_u32(&w, m.since_version); nw_u32(&w, m.flags)
	return w.buf[:]
}
net_decode_snapshot_request :: proc(data: []u8) -> (m: Net_Snapshot_Request, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.token = nr_str(&r); m.side_id = nr_i32(&r); m.since_version = nr_u32(&r); m.flags = nr_u32(&r)
	err = net_payload_finish(&r, "snapshot-request")
	if err != "" { net_snapshot_request_destroy(&m) }
	return
}

Net_Snapshot_Reply :: struct {
	status:        Net_Status,
	message:       string,
	side_id:       i32,
	state_version: u32,
	turn:          i32,
	hash:          u64,
	base_version:  u32,
	full:          bool,
	data:          []u8,
}
net_snapshot_reply_destroy :: proc(m: ^Net_Snapshot_Reply) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.data) > 0 { delete(m.data) }
	m^ = {}
}
net_encode_snapshot_reply :: proc(m: Net_Snapshot_Reply) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message); nw_i32(&w, m.side_id)
	nw_u32(&w, m.state_version); nw_i32(&w, m.turn); nw_u64(&w, m.hash)
	nw_u32(&w, m.base_version); nw_bool(&w, m.full); nw_blob(&w, m.data)
	return w.buf[:]
}
net_decode_snapshot_reply :: proc(data: []u8) -> (m: Net_Snapshot_Reply, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r); m.side_id = nr_i32(&r)
	m.state_version = nr_u32(&r); m.turn = nr_i32(&r); m.hash = nr_u64(&r)
	m.base_version = nr_u32(&r); m.full = nr_bool(&r); m.data = nr_blob(&r)
	err = net_payload_finish(&r, "snapshot-reply")
	if err != "" { net_snapshot_reply_destroy(&m) }
	return
}

Net_Ping :: struct { token: string, nonce: u64, text: string }
net_ping_destroy :: proc(m: ^Net_Ping) {
	if len(m.token) > 0 { delete(m.token) }
	if len(m.text) > 0 { delete(m.text) }
	m^ = {}
}
net_encode_ping :: proc(m: Net_Ping) -> []u8 {
	w := Net_Writer{}; nw_str(&w, m.token); nw_u64(&w, m.nonce); nw_str(&w, m.text); return w.buf[:]
}
net_decode_ping :: proc(data: []u8) -> (m: Net_Ping, err: string) {
	r := Net_Reader{data = data, ok = true}
	m.token = nr_str(&r); m.nonce = nr_u64(&r); m.text = nr_str(&r)
	err = net_payload_finish(&r, "ping")
	if err != "" { net_ping_destroy(&m) }
	return
}

Net_Pong :: struct {
	status:        Net_Status,
	message:       string,
	nonce:         u64,
	text:          string,
	state_version: u32,
}
net_pong_destroy :: proc(m: ^Net_Pong) {
	if len(m.message) > 0 { delete(m.message) }
	if len(m.text) > 0 { delete(m.text) }
	m^ = {}
}
net_encode_pong :: proc(m: Net_Pong) -> []u8 {
	w := Net_Writer{}
	nw_i32(&w, i32(m.status)); nw_str(&w, m.message); nw_u64(&w, m.nonce)
	nw_str(&w, m.text); nw_u32(&w, m.state_version)
	return w.buf[:]
}
net_decode_pong :: proc(data: []u8) -> (m: Net_Pong, err: string) {
	r := Net_Reader{data = data, ok = true}
	st := nr_i32(&r); if st < 0 || st > i32(Net_Status.UnsupportedOp) { r.ok = false }
	m.status = Net_Status(st); m.message = nr_str(&r); m.nonce = nr_u64(&r)
	m.text = nr_str(&r); m.state_version = nr_u32(&r)
	err = net_payload_finish(&r, "pong")
	if err != "" { net_pong_destroy(&m) }
	return
}
