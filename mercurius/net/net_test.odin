package mnet

import "core:testing"
import "core:strings"

import "mercurius:engine"

net_test_make_frame :: proc(op: Net_Op, seq: u32, payload: []u8, max_frame := NET_MAX_FRAME_HARD) -> (Net_Frame, string) {
	raw, err := net_encode_frame(op, seq, payload)
	if err != "" { return {}, err }
	defer delete(raw)
	return net_decode_frame(raw, max_frame)
}

net_test_dispatch :: proc(
	srv: ^Server,
	op: Net_Op,
	seq: u32,
	payload: []u8,
) -> (Net_Op, []u8, bool) {
	f, err := net_test_make_frame(op, seq, payload, srv.cfg.max_frame)
	if err != "" { return .Error, net_encode_error(Net_Error{status = .Malformed, message = strings.clone(err)}), false }
	defer net_frame_destroy(&f)
	conn := new(Server_Conn)
	defer free(conn)
	conn.srv = srv
	return server_handle_frame(srv, conn, &f)
}

@(test)
net_protocol_codec_roundtrips_and_rejects_malformed_frames :: proc(t: ^testing.T) {
	h := Net_Hello{
		auth_token = "auth",
		host_token = "host",
		display_name = "Alice",
		resume_token = "resume",
		requested_side = 2,
		flags = 7,
	}
	hp := net_encode_hello(h)
	defer delete(hp)
	raw, ferr := net_encode_frame(.Hello, 42, hp)
	testing.expect_value(t, ferr, "")
	defer delete(raw)
	f, derr := net_decode_frame(raw, 4096)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, f.seq, u32(42))
	testing.expect_value(t, f.op, Net_Op.Hello)
	hd, hderr := net_decode_hello(f.payload)
	testing.expect_value(t, hderr, "")
	testing.expect_value(t, hd.auth_token, "auth")
	testing.expect_value(t, hd.host_token, "host")
	testing.expect_value(t, hd.display_name, "Alice")
	testing.expect_value(t, hd.resume_token, "resume")
	testing.expect_value(t, hd.requested_side, i32(2))
	net_hello_destroy(&hd)
	net_frame_destroy(&f)

	// Bad magic, version, checksum, truncation, trailing bytes, unknown op,
	// and size limits are all rejected without trusting lengths.
	bad := net_clone_bytes(raw)
	defer delete(bad)
	bad[0] = 'X'
	_, e1 := net_decode_frame(bad, 4096)
	testing.expect(t, e1 != "")
	bad[0] = raw[0]
	bad[len(NET_MAGIC)] = 9
	_, e2 := net_decode_frame(bad, 4096)
	testing.expect(t, e2 != "")
	bad[len(NET_MAGIC)] = raw[len(NET_MAGIC)]
	bad[len(raw) - 1] ~= 0x5a
	_, e3 := net_decode_frame(bad, 4096)
	testing.expect(t, e3 != "")
	_, e4 := net_decode_frame(raw[:len(raw) - 1], 4096)
	testing.expect(t, e4 != "")
	_, e5 := net_decode_frame(raw, int(len(hp) - 1))
	testing.expect(t, e5 != "")

	// Trailing bytes in op payloads are rejected too.
	trail := net_clone_bytes(hp)
	// no-op allocation cleanup
	delete(trail)
	extra := make([]u8, len(hp) + 1)
	copy(extra, hp)
	defer delete(extra)
	_, hderr2 := net_decode_hello(extra)
	testing.expect(t, hderr2 != "")

	// Command request/reply payloads round-trip with bounded fields.
	cp := net_encode_command_request("tok", "(1 1 fin)")
	defer delete(cp)
	cr, crerr := net_decode_command_request(cp)
	testing.expect_value(t, crerr, "")
	testing.expect_value(t, cr.line, "(1 1 fin)")
	net_command_request_destroy(&cr)
}

@(test)
net_delta_roundtrips_and_rejects_tampering :: proc(t: ^testing.T) {
	base := make([]u8, 2048)
	defer delete(base)
	for i := 0; i < len(base); i += 1 { base[i] = u8((i * 37) & 0xff) }
	target := net_clone_bytes(base)
	defer delete(target)
	target[900] = target[900] ~ 0x55
	target[1500] = target[1500] ~ 0x11
	delta, derr := net_delta_encode(base, target)
	testing.expect_value(t, derr, "")
	defer delete(delta)
	testing.expect(t, len(delta) < len(target))
	got, aerr := net_delta_apply(base, delta)
	testing.expect_value(t, aerr, "")
	defer delete(got)
	testing.expect_value(t, len(got), len(target))
	for i := 0; i < len(got); i += 1 {
		if got[i] != target[i] { testing.expect(t, false, "delta application mismatch"); break }
	}

	// Wrong base, tampered delta, truncation, trailing byte all reject.
	_, e1 := net_delta_apply(base[:len(base) - 1], delta)
	testing.expect(t, e1 != "")
	bad := net_clone_bytes(delta)
	defer delete(bad)
	bad[len(bad) - 1] ~= 0x01
	_, e2 := net_delta_apply(base, bad)
	testing.expect(t, e2 != "")
	_, e3 := net_delta_apply(base, delta[:len(delta) - 1])
	testing.expect(t, e3 != "")
	// A delta with an unknown op tag after header must be rejected.
	badop := make([dynamic]u8, 0, len(delta))
	defer delete(badop)
	for v in delta[:len(delta) - 1] { append(&badop, v) }
	append(&badop, u8(99))
	_, e4 := net_delta_apply(base, badop[:])
	testing.expect(t, e4 != "")
}

net_test_hello_token :: proc(
	t: ^testing.T,
	srv: ^Server,
	seq: u32,
	auth, host, name, resume: string,
) -> (token: string, status: Net_Status, is_host: bool) {
	m := Net_Hello{
		auth_token = auth,
		host_token = host,
		display_name = name,
		resume_token = resume,
		requested_side = -1,
	}
	payload := net_encode_hello(m)
	defer delete(payload)
	op := Net_Op.Resume if len(resume) > 0 else Net_Op.Hello
	rop, rp, _ := net_test_dispatch(srv, op, seq, payload)
	defer delete(rp)
	testing.expect_value(t, rop, Net_Op.Welcome)
	w, err := net_decode_welcome(rp)
	testing.expect_value(t, err, "")
	status = w.status
	is_host = w.host
	if w.status == .Ok { token = strings.clone(w.session_token) }
	net_welcome_destroy(&w)
	return
}

@(test)
net_server_setup_auth_replay_delta_and_resume :: proc(t: ^testing.T) {
	rt, err := engine.runtime_init("lib", "duel", 12345, nil)
	testing.expect_value(t, err, "")
	defer engine.runtime_destroy(&rt)

	cfg := server_default_config()
	cfg.auth_token = "s3cret"
	cfg.host_token = "admin"
	cfg.max_frame = 256 * 1024
	cfg.rate_limit = 0
	srv := server_new(&rt, cfg)
	defer server_destroy(&srv)

	// Authentication and host/non-host setup controls.
	bad_tok, bad_st, _ := net_test_hello_token(t, &srv, 1, "wrong", "admin", "Bad", "")
	testing.expect_value(t, bad_st, Net_Status.Unauthenticated)
	testing.expect_value(t, bad_tok, "")
	alice, ast, ahost := net_test_hello_token(t, &srv, 1, "s3cret", "admin", "Alice", "")
	defer delete(alice)
	testing.expect_value(t, ast, Net_Status.Ok)
	testing.expect(t, ahost)
	bob, bst, bhost := net_test_hello_token(t, &srv, 1, "s3cret", "wrong", "Bob", "")
	defer delete(bob)
	testing.expect_value(t, bst, Net_Status.Ok)
	testing.expect(t, !bhost)

	// Assign sides to two clients; conflict/ownership is enforced.
	ar := Net_Assign_Request{token = alice, side_id = 1, display_name = "Alice"}
	arp := net_encode_assign_request(ar)
	defer delete(arp)
	rop, rp, _ := net_test_dispatch(&srv, .AssignSide, 2, arp)
	testing.expect_value(t, rop, Net_Op.AssignReply)
	arep, aerr := net_decode_assign_reply(rp)
	testing.expect_value(t, aerr, "")
	testing.expect_value(t, arep.status, Net_Status.Ok)
	testing.expect_value(t, arep.side_id, i32(1))
	net_assign_reply_destroy(&arep)
	delete(rp)

	br := Net_Assign_Request{token = bob, side_id = 2, display_name = "Bob"}
	brp := net_encode_assign_request(br)
	defer delete(brp)
	rop, rp, _ = net_test_dispatch(&srv, .AssignSide, 2, brp)
	arep, aerr = net_decode_assign_reply(rp)
	testing.expect_value(t, aerr, "")
	testing.expect_value(t, arep.status, Net_Status.Ok)
	net_assign_reply_destroy(&arep)
	delete(rp)

	// Bob cannot steal side 1.
	steal := Net_Assign_Request{token = bob, side_id = 1, display_name = "Bob"}
	sp := net_encode_assign_request(steal)
	defer delete(sp)
	rop, rp, _ = net_test_dispatch(&srv, .AssignSide, 3, sp)
	arep, aerr = net_decode_assign_reply(rp)
	testing.expect_value(t, aerr, "")
	testing.expect_value(t, arep.status, Net_Status.Conflict)
	net_assign_reply_destroy(&arep)
	delete(rp)

	// Forged side, foreign unit/out-of-turn, and host-only setup controls.
	cmd_payload := net_encode_command_request(bob, "(1 1 move 10 8 0)")
	defer delete(cmd_payload)
	rop, rp, _ = net_test_dispatch(&srv, .Command, 4, cmd_payload)
	crep, ce := net_decode_command_reply(rp)
	testing.expect_value(t, ce, "")
	testing.expect_value(t, crep.status, Net_Status.Ok)
	testing.expect_value(t, crep.reason, "unauthorized")
	testing.expect(t, strings.contains(crep.display_line, "reject unauthorized"))
	net_command_reply_destroy(&crep)
	delete(rp)
	// Bob is non-host for AI setup.
	ai_req := Net_SetAI_Request{token = bob, side_id = 1, ai_type = "mplayer"}
	aip := net_encode_set_ai_request(ai_req)
	defer delete(aip)
	rop, rp, _ = net_test_dispatch(&srv, .SetAI, 5, aip)
	sr, se := net_decode_status_reply(rp, "set-ai-reply")
	testing.expect_value(t, se, "")
	testing.expect_value(t, sr.status, Net_Status.NotHost)
	net_status_reply_destroy(&sr)
	delete(rp)

	// Host sets an AI side; this exercises setup AI integration.
	ai_host := Net_SetAI_Request{token = alice, side_id = 2, ai_type = "mplayer"}
	// Bob has already been assigned side 2; use side 1 AI for Alice so Bob
	// remains a human controller.
	ai_host.side_id = 1
	aiph := net_encode_set_ai_request(ai_host)
	defer delete(aiph)
	rop, rp, _ = net_test_dispatch(&srv, .SetAI, 6, aiph)
	sr, se = net_decode_status_reply(rp, "set-ai-reply")
	testing.expect_value(t, se, "")
	testing.expect_value(t, sr.status, Net_Status.Ok)
	net_status_reply_destroy(&sr)
	delete(rp)
	rows := engine.runtime_net_side_list(&rt)
	defer engine.runtime_net_side_list_destroy(rows)
	ai_found := false
	for row in rows {
		if row.id == 1 && row.ai_type == "mplayer" { ai_found = true }
	}
	testing.expect(t, ai_found)

	// Alice executes an accepted command; duplicate seq replay is idempotent
	// and does not mutate state a second time.
	alice_cmd := net_encode_command_request(alice, "(1 1 move 10 8 0)")
	defer delete(alice_cmd)
	rop, rp, _ = net_test_dispatch(&srv, .Command, 7, alice_cmd)
	crep, ce = net_decode_command_reply(rp)
	testing.expect_value(t, ce, "")
	testing.expect_value(t, crep.status, Net_Status.Ok)
	testing.expect_value(t, crep.command_status, u8(engine.Command_Status.Accepted))
	testing.expect(t, strings.contains(crep.display_line, "action-done"))
	version_after := srv.state_version
	line1 := strings.clone(crep.display_line)
	defer delete(line1)
	net_command_reply_destroy(&crep)
	delete(rp)
	rop, rp, _ = net_test_dispatch(&srv, .Command, 7, alice_cmd)
	crep, ce = net_decode_command_reply(rp)
	testing.expect_value(t, ce, "")
	testing.expect_value(t, crep.display_line, line1)
	testing.expect_value(t, srv.state_version, version_after)
	net_command_reply_destroy(&crep)
	delete(rp)

	// Snapshot then delta across a state change; delta reconstructs exact
	// current snapshot and is fog-projected through the engine.
	snap_req := Net_Snapshot_Request{token = alice, side_id = -1, since_version = 0, flags = 0}
	sreqp := net_encode_snapshot_request(snap_req)
	defer delete(sreqp)
	rop, rp, _ = net_test_dispatch(&srv, .Snapshot, 8, sreqp)
	testing.expect_value(t, rop, Net_Op.SnapshotReply)
	srep, serr := net_decode_snapshot_reply(rp)
	testing.expect_value(t, serr, "")
	testing.expect_value(t, srep.status, Net_Status.Ok)
	testing.expect(t, srep.full)
	testing.expect(t, len(srep.data) > 0)
	base := net_clone_bytes(srep.data)
	defer delete(base)
	base_version := srep.state_version
	base_hash := srep.hash
	net_snapshot_reply_destroy(&srep)
	delete(rp)

	// A delta at the same state version reconstructs the base without a
	// dangling snapshot-history pointer and is not falsely marked full.
	same_req := Net_Snapshot_Request{token = alice, side_id = 1, since_version = base_version, flags = 1}
	samep := net_encode_snapshot_request(same_req)
	defer delete(samep)
	rop, rp, _ = net_test_dispatch(&srv, .Delta, 50, samep)
	same_rep, same_err := net_decode_snapshot_reply(rp)
	testing.expect_value(t, same_err, "")
	testing.expect_value(t, same_rep.status, Net_Status.Ok)
	testing.expect(t, !same_rep.full)
	same_applied, same_aerr := net_delta_apply(base, same_rep.data)
	testing.expect_value(t, same_aerr, "")
	testing.expect_value(t, net_fnv1a(same_applied), base_hash)
	delete(same_applied)
	net_snapshot_reply_destroy(&same_rep)
	delete(rp)

	// Finish Alice's turn, then Bob's turn advances the engine to turn 2.
	fin_a := net_encode_command_request(alice, "(1 1 finall)")
	defer delete(fin_a)
	rop, rp, _ = net_test_dispatch(&srv, .Command, 51, fin_a)
	crep, _ = net_decode_command_reply(rp)
	net_command_reply_destroy(&crep)
	delete(rp)
	dreq := Net_Snapshot_Request{token = alice, side_id = 1, since_version = base_version, flags = 1}
	dreqp := net_encode_snapshot_request(dreq)
	defer delete(dreqp)
	rop, rp, _ = net_test_dispatch(&srv, .Delta, 52, dreqp)
	testing.expect_value(t, rop, Net_Op.DeltaReply)
	drep, derr := net_decode_snapshot_reply(rp)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, drep.status, Net_Status.Ok)
	testing.expect(t, !drep.full)
	testing.expect_value(t, drep.base_version, base_version)
	applied, daerr := net_delta_apply(base, drep.data)
	testing.expect_value(t, daerr, "")
	testing.expect_value(t, net_fnv1a(applied), drep.hash)
	testing.expect(t, net_fnv1a(applied) != base_hash)
	delete(applied)
	net_snapshot_reply_destroy(&drep)
	delete(rp)

	// Resume retains identity, host flag and side assignment.
	alice2, rst, rhost := net_test_hello_token(t, &srv, 1, "s3cret", "admin", "Alice", alice)
	defer delete(alice2)
	testing.expect_value(t, rst, Net_Status.Ok)
	testing.expect(t, rhost)
	_, urst, _ := net_test_hello_token(t, &srv, 1, "s3cret", "", "Alice", "no-such-token")
	testing.expect_value(t, urst, Net_Status.UnknownSession)
	// Reconnect preserves the idempotent replay cache: replaying seq 7 returns
	// the original reply without mutating state, and a newer sequence works.
	pre_replay_version := srv.state_version
	rop, rp, _ = net_test_dispatch(&srv, .Command, 7, alice_cmd)
	crep, ce = net_decode_command_reply(rp)
	testing.expect_value(t, ce, "")
	testing.expect_value(t, crep.display_line, line1)
	testing.expect_value(t, srv.state_version, pre_replay_version)
	net_command_reply_destroy(&crep)
	delete(rp)
	c2 := net_encode_command_request(alice2, "(1 1 fin)")
	defer delete(c2)
	rop, rp, _ = net_test_dispatch(&srv, .Command, 100, c2)
	crep, _ = net_decode_command_reply(rp)
	testing.expect_value(t, crep.status, Net_Status.Ok)
	net_command_reply_destroy(&crep)
	delete(rp)

	// Rate limiting and malformed payload rejection.
	rl_cfg := server_default_config()
	rl_cfg.rate_limit = 1
	rl_cfg.rate_window_ms = 60000
	rl := server_new(&rt, rl_cfg)
	defer server_destroy(&rl)
	rtok, rl_st, _ := net_test_hello_token(t, &rl, 1, "", "", "Rate", "")
	defer delete(rtok)
	testing.expect_value(t, rl_st, Net_Status.Ok)
	ar2 := net_encode_assign_request(Net_Assign_Request{token = rtok, side_id = 1, display_name = "Rate"})
	defer delete(ar2)
	_, rp, _ = net_test_dispatch(&rl, .AssignSide, 2, ar2)
	delete(rp)
	cmd2 := net_encode_command_request(rtok, "(1 1 fin)")
	defer delete(cmd2)
	rop, rp, _ = net_test_dispatch(&rl, .Command, 3, cmd2)
	testing.expect_value(t, rop, Net_Op.Error)
	em, eerr := net_decode_error(rp)
	testing.expect_value(t, eerr, "")
	testing.expect_value(t, em.status, Net_Status.RateLimited)
	net_error_destroy(&em)
	delete(rp)

	bad_payload := []u8{0xff, 0x00, 0x01}
	rop, rp, _ = net_test_dispatch(&rl, .Command, 4, bad_payload)
	_ = rop
	delete(rp)
	// rate limit may intercept before malformed decode; fresh no-rate server:
	rl.cfg.rate_limit = 0
	rop, rp, _ = net_test_dispatch(&rl, .Command, 5, bad_payload)
	testing.expect_value(t, rop, Net_Op.CommandReply)
	mrep, merr := net_decode_command_reply(rp)
	testing.expect_value(t, merr, "")
	testing.expect_value(t, mrep.status, Net_Status.Malformed)
	net_command_reply_destroy(&mrep)
	delete(rp)
}

@(test)
net_server_fog_snapshot_and_forbidden_cross_side :: proc(t: ^testing.T) {
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m10_vis_matrix.g", 12345)
	testing.expect_value(t, err, "")
	defer engine.runtime_destroy(&rt)
	cfg := server_default_config()
	cfg.rate_limit = 0
	srv := server_new(&rt, cfg)
	defer server_destroy(&srv)

	alice, ast, ahost := net_test_hello_token(t, &srv, 1, "", "", "Alice", "")
	defer delete(alice)
	testing.expect_value(t, ast, Net_Status.Ok)
	testing.expect(t, ahost)
	bob, bst, _ := net_test_hello_token(t, &srv, 1, "", "", "Bob", "")
	defer delete(bob)
	testing.expect_value(t, bst, Net_Status.Ok)

	ar := net_encode_assign_request(Net_Assign_Request{token = alice, side_id = 1, display_name = "Alice"})
	defer delete(ar)
	_, rp, _ := net_test_dispatch(&srv, .AssignSide, 2, ar)
	delete(rp)
	br := net_encode_assign_request(Net_Assign_Request{token = bob, side_id = 2, display_name = "Bob"})
	defer delete(br)
	_, rp, _ = net_test_dispatch(&srv, .AssignSide, 2, br)
	delete(rp)

	sreq := Net_Snapshot_Request{token = alice, side_id = -1, since_version = 0, flags = 0}
	sp := net_encode_snapshot_request(sreq)
	defer delete(sp)
	_, rp, _ = net_test_dispatch(&srv, .Snapshot, 3, sp)
	a_rep, ae := net_decode_snapshot_reply(rp)
	testing.expect_value(t, ae, "")
	testing.expect_value(t, a_rep.status, Net_Status.Ok)
	a_proj, ap_err := engine.projection_deserialize(a_rep.data)
	testing.expect_value(t, ap_err, "")
	a_text := engine.projection_format_text(&a_proj)
	testing.expect(t, !strings.contains(a_text, "uid=6 "))
	delete(a_text)
	engine.projection_clear(&a_proj)
	net_snapshot_reply_destroy(&a_rep)
	delete(rp)

	sreq_b := Net_Snapshot_Request{token = bob, side_id = -1, since_version = 0, flags = 0}
	sbp := net_encode_snapshot_request(sreq_b)
	defer delete(sbp)
	_, rp, _ = net_test_dispatch(&srv, .Snapshot, 3, sbp)
	b_rep, be := net_decode_snapshot_reply(rp)
	testing.expect_value(t, be, "")
	testing.expect_value(t, b_rep.status, Net_Status.Ok)
	b_proj, bp_err := engine.projection_deserialize(b_rep.data)
	testing.expect_value(t, bp_err, "")
	b_text := engine.projection_format_text(&b_proj)
	testing.expect(t, strings.contains(b_text, "uid=6 "))
	delete(b_text)
	engine.projection_clear(&b_proj)
	net_snapshot_reply_destroy(&b_rep)
	delete(rp)

	// Non-host Bob cannot request Alice's fogged side; host Alice can.
	cross := Net_Snapshot_Request{token = bob, side_id = 1, since_version = 0, flags = 0}
	cp := net_encode_snapshot_request(cross)
	defer delete(cp)
	_, rp, _ = net_test_dispatch(&srv, .Snapshot, 4, cp)
	xr, xe := net_decode_snapshot_reply(rp)
	testing.expect_value(t, xe, "")
	testing.expect_value(t, xr.status, Net_Status.Forbidden)
	net_snapshot_reply_destroy(&xr)
	delete(rp)
}
