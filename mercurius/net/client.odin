package mnet

import "core:fmt"
import "core:net"
import "core:strings"

// Client-side protocol helper. It maintains only local session metadata; all
// world state and legality come from server responses/snapshots.

Net_Client :: struct {
	sock:            net.TCP_Socket,
	open:            bool,
	next_seq:        u32,
	session_token:   string, // owned
	display_name:    string, // owned
	side_id:         i32,
	player_id:       i32,
	is_host:         bool,
	started:         bool,
	turn:            i32,
	state_version:   u32,
	last_server_seq: u32,
	max_frame:       int,
	timeout_ms:      int,
}

client_connect :: proc(c: ^Net_Client, host: string, port: int, timeout_ms: int, max_frame: int) -> string {
	c^ = Net_Client{}
	if port <= 0 || port > 65535 { return "invalid port" }
	c.max_frame = max_frame
	if c.max_frame <= 0 || c.max_frame > NET_MAX_FRAME_HARD { c.max_frame = 256 * 1024 }
	c.timeout_ms = timeout_ms
	if c.timeout_ms <= 0 { c.timeout_ms = 5000 }
	sock, err := net.dial_tcp_from_hostname_with_port_override(host, port)
	if err != nil { return fmt.tprintf("connect %s:%d failed: %v", host, port, err) }
	c.sock = sock
	c.open = true
	c.next_seq = 1
	c.side_id = -1
	c.player_id = -1
	net_set_socket_timeouts(c.sock, c.timeout_ms, max(c.timeout_ms, 5000))
	return ""
}

client_close :: proc(c: ^Net_Client) {
	if c.open {
		net.close(c.sock)
		c.open = false
	}
	if len(c.session_token) > 0 { delete(c.session_token) }
	if len(c.display_name) > 0 { delete(c.display_name) }
	c.session_token = ""
	c.display_name = ""
}

// Sends one request using the next sequence number and returns the owned
// response payload. Transport/protocol failures are returned as an error
// string; application-level errors remain Error/response frames for callers.
client_request_raw :: proc(c: ^Net_Client, op: Net_Op, payload: []u8) -> (resp_op: Net_Op, resp_payload: []u8, err: string) {
	if !c.open { return .Unknown, nil, "not connected" }
	seq := c.next_seq
	if c.next_seq == 0xffffffff { c.next_seq = 1 } else { c.next_seq += 1 }
	if serr := net_send_frame(c.sock, op, seq, payload); serr != "" {
		return .Unknown, nil, serr
	}
	f, _st, _fatal, rerr := net_recv_frame(c.sock, c.max_frame, nil, c.timeout_ms)
	if rerr != "" { return .Unknown, nil, rerr }
	resp_op = f.op
	resp_payload = f.payload
	f.payload = nil
	net_frame_destroy(&f)
	return resp_op, resp_payload, ""
}

client_error_to_status_reply :: proc(payload: []u8) -> (Net_Status_Reply, string) {
	em, derr := net_decode_error(payload)
	if derr != "" { return Net_Status_Reply{status = .Malformed}, derr }
	rep := Net_Status_Reply{status = em.status, message = strings.clone(em.message)}
	net_error_destroy(&em)
	return rep, ""
}

client_hello :: proc(
	c: ^Net_Client,
	auth_token, host_token, display_name, resume_token: string,
	requested_side: i32,
	use_resume_op := false,
) -> (Net_Welcome, string) {
	m := Net_Hello{
		auth_token = auth_token,
		host_token = host_token,
		display_name = display_name,
		resume_token = resume_token,
		requested_side = requested_side,
		flags = 0,
	}
	payload := net_encode_hello(m)
	defer delete(payload)
	op := Net_Op.Resume if use_resume_op || len(resume_token) > 0 else .Hello
	rop, rpayload, err := client_request_raw(c, op, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		em, derr := net_decode_error(rpayload)
		if derr != "" { return {}, derr }
		w := Net_Welcome{status = em.status, message = strings.clone(em.message)}
		net_error_destroy(&em)
		return w, ""
	}
	if rop != .Welcome { return {}, "protocol: expected welcome" }
	w, derr := net_decode_welcome(rpayload)
	if derr != "" { return {}, derr }
	if w.status == .Ok {
		if len(w.session_token) == 0 { net_welcome_destroy(&w); return {}, "protocol: empty session token" }
		if len(c.session_token) > 0 { delete(c.session_token) }
		c.session_token = strings.clone(w.session_token)
		if len(c.display_name) > 0 { delete(c.display_name) }
		c.display_name = strings.clone(w.display_name)
		c.side_id = w.side_id
		c.player_id = w.player_id
		c.is_host = w.host
		c.started = w.started
		c.turn = w.turn
		c.state_version = w.state_version
		c.last_server_seq = w.server_seq
		if w.server_seq >= c.next_seq - 1 {
			c.next_seq = w.server_seq + 1
		}
	}
	return w, ""
}

client_assign_side :: proc(c: ^Net_Client, side_id: i32, display_name: string) -> (Net_Assign_Reply, string) {
	m := Net_Assign_Request{}
	defer net_assign_request_destroy(&m)
	m.token = strings.clone(c.session_token)
	m.side_id = side_id
	m.display_name = strings.clone(display_name)
	payload := net_encode_assign_request(m)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .AssignSide, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Assign_Reply{status = sr.status, message = strings.clone(sr.message)}
		net_status_reply_destroy(&sr)
		return rep, ""
	}
	if rop != .AssignReply { return {}, "protocol: expected assign reply" }
	rep, derr := net_decode_assign_reply(rpayload)
	if derr != "" { return rep, derr }
	if rep.status == .Ok {
		c.side_id = rep.side_id
		c.player_id = rep.player_id
		if len(c.display_name) > 0 { delete(c.display_name) }
		c.display_name = strings.clone(rep.display_name)
	}
	return rep, ""
}

client_set_ai :: proc(c: ^Net_Client, side_id: i32, ai_type: string) -> (Net_Status_Reply, string) {
	m := Net_SetAI_Request{}
	defer net_set_ai_request_destroy(&m)
	m.token = strings.clone(c.session_token)
	m.side_id = side_id
	m.ai_type = strings.clone(ai_type)
	payload := net_encode_set_ai_request(m)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .SetAI, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error { return client_error_to_status_reply(rpayload) }
	if rop != .SetAIReply { return {}, "protocol: expected set-ai reply" }
	rep, derr := net_decode_status_reply(rpayload, "set-ai-reply")
	if derr != "" { return rep, derr }
	return rep, ""
}

client_start :: proc(c: ^Net_Client) -> (Net_Start_Reply, string) {
	payload := net_encode_token_request(c.session_token)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .Start, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Start_Reply{status = sr.status, message = strings.clone(sr.message)}
		net_status_reply_destroy(&sr)
		return rep, ""
	}
	if rop != .StartReply { return {}, "protocol: expected start reply" }
	rep, derr := net_decode_start_reply(rpayload)
	if derr != "" { return rep, derr }
	if rep.status == .Ok {
		c.started = rep.started
		c.turn = rep.turn
		c.state_version = rep.state_version
	}
	return rep, ""
}

client_command :: proc(c: ^Net_Client, line: string) -> (Net_Command_Reply, string) {
	payload := net_encode_command_request(c.session_token, line)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .Command, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Command_Reply{
			status = sr.status,
			message = strings.clone(sr.message),
			reason = strings.clone(net_status_name(sr.status)),
			display_line = strings.join([]string{"reject ", net_status_name(sr.status)}, ""),
			command_status = u8(1),
		}
		net_status_reply_destroy(&sr)
		c.state_version = 0
		return rep, ""
	}
	if rop != .CommandReply { return {}, "protocol: expected command reply" }
	rep, derr := net_decode_command_reply(rpayload)
	if derr != "" { return rep, derr }
	if rep.status == .Ok {
		c.side_id = rep.side_id
		c.turn = rep.turn
		c.state_version = rep.state_version
	}
	return rep, ""
}

client_snapshot :: proc(
	c: ^Net_Client,
	side_id: i32,
	since_version: u32,
	want_delta: bool,
) -> (Net_Snapshot_Reply, string) {
	m := Net_Snapshot_Request{
		token = c.session_token,
		side_id = side_id,
		since_version = since_version,
		flags = 1 if want_delta else 0,
	}
	payload := net_encode_snapshot_request(m)
	defer delete(payload)
	op := Net_Op.Delta if want_delta && since_version > 0 else Net_Op.Snapshot
	reply_op := Net_Op.DeltaReply if op == .Delta else Net_Op.SnapshotReply
	rop, rpayload, err := client_request_raw(c, op, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Snapshot_Reply{status = sr.status, message = strings.clone(sr.message)}
		net_status_reply_destroy(&sr)
		return rep, ""
	}
	if rop != reply_op { return {}, "protocol: expected snapshot reply" }
	rep, derr := net_decode_snapshot_reply(rpayload)
	if derr != "" { return rep, derr }
	if rep.status == .Ok { c.state_version = rep.state_version }
	return rep, ""
}

client_ping :: proc(c: ^Net_Client, nonce: u64, text: string) -> (Net_Pong, string) {
	m := Net_Ping{token = c.session_token, nonce = nonce, text = text}
	payload := net_encode_ping(m)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .Ping, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Pong{status = sr.status, message = strings.clone(sr.message)}
		net_status_reply_destroy(&sr)
		return rep, ""
	}
	if rop != .Pong { return {}, "protocol: expected pong" }
	rep, derr := net_decode_pong(rpayload)
	return rep, derr
}

client_list :: proc(c: ^Net_Client) -> (Net_Text_Reply, string) {
	payload := net_encode_token_request(c.session_token)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .List, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error {
		sr, serr := client_error_to_status_reply(rpayload)
		if serr != "" { return {}, serr }
		rep := Net_Text_Reply{status = sr.status, message = strings.clone(sr.message)}
		net_status_reply_destroy(&sr)
		return rep, ""
	}
	if rop != .ListReply { return {}, "protocol: expected list reply" }
	rep, derr := net_decode_text_reply(rpayload, "list-reply")
	return rep, derr
}

client_shutdown :: proc(c: ^Net_Client) -> (Net_Status_Reply, string) {
	payload := net_encode_token_request(c.session_token)
	defer delete(payload)
	rop, rpayload, err := client_request_raw(c, .Shutdown, payload)
	if err != "" { return {}, err }
	defer delete(rpayload)
	if rop == .Error { return client_error_to_status_reply(rpayload) }
	if rop != .ShutdownReply { return {}, "protocol: expected shutdown reply" }
	rep, derr := net_decode_status_reply(rpayload, "shutdown-reply")
	return rep, derr
}
