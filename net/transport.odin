package mnet

import "core:fmt"
import "core:net"
import "core:sync"
import "core:time"

// TCP stream transport for protocol frames. Reads are bounded before
// allocation, checksum/field validation never trusts peer bytes, and an atomic
// stop flag interrupts idle reads during server shutdown.

net_set_socket_timeouts :: proc(sock: net.TCP_Socket, recv_ms, send_ms: int) {
	if recv_ms > 0 {
		_ = net.set_option(sock, .Receive_Timeout, time.Duration(recv_ms) * time.Millisecond)
	}
	if send_ms > 0 {
		_ = net.set_option(sock, .Send_Timeout, time.Duration(send_ms) * time.Millisecond)
	}
}

net_send_all :: proc(sock: net.TCP_Socket, data: []u8) -> string {
	off := 0
	for off < len(data) {
		n, err := net.send_tcp(sock, data[off:])
		if n > 0 { off += n }
		if err != nil {
			if err == .Interrupted { continue }
			if err == .Would_Block { time.sleep(1 * time.Millisecond); continue }
			return fmt.tprintf("send failed: %v", err)
		}
		if n == 0 { return "send failed: no progress" }
	}
	return ""
}

net_recv_exact :: proc(sock: net.TCP_Socket, buf: []u8, stop: ^u32, timeout_ms := 0) -> (ok: bool, err: string) {
	got := 0
	start := time.tick_now()
	for got < len(buf) {
		if stop != nil && sync.atomic_load(stop) != 0 {
			return false, "stopped"
		}
		if timeout_ms > 0 {
			elapsed := time.duration_milliseconds(time.tick_since(start))
			if elapsed >= f64(timeout_ms) { return false, "timeout" }
		}
		n, e := net.recv_tcp(sock, buf[got:])
		if n > 0 { got += n }
		if e != nil {
			if e == .Timeout {
				if timeout_ms > 0 && f64(time.duration_milliseconds(time.tick_since(start))) >= f64(timeout_ms) {
					return false, "timeout"
				}
				continue
			}
			if e == .Interrupted { continue }
			if e == .Would_Block { time.sleep(1 * time.Millisecond); continue }
			if e == .Connection_Closed { return false, "connection closed" }
			return false, fmt.tprintf("recv failed: %v", e)
		}
		if n == 0 { return false, "connection closed" }
	}
	return true, ""
}

net_recv_frame :: proc(
	sock: net.TCP_Socket,
	max_frame: int,
	stop: ^u32,
	timeout_ms := 0,
) -> (f: Net_Frame, status: Net_Status, fatal: bool, err: string) {
	header: [NET_HEADER_SIZE]u8
	ok, rerr := net_recv_exact(sock, header[:], stop, timeout_ms)
	if !ok { return f, .Malformed, true, rerr }
	limit := max_frame
	if limit <= 0 || limit > NET_MAX_FRAME_HARD { limit = NET_MAX_FRAME_HARD }
	magic := NET_MAGIC
	for i := 0; i < len(magic); i += 1 {
		if header[i] != u8(magic[i]) {
			return f, .BadRequest, true, "protocol: bad magic"
		}
	}
	pos := len(magic)
	ver := u16(header[pos]) | (u16(header[pos + 1]) << 8); pos += 2
	opv := u16(header[pos]) | (u16(header[pos + 1]) << 8); pos += 2
	flags := u32(header[pos]) | (u32(header[pos + 1]) << 8) |
		(u32(header[pos + 2]) << 16) | (u32(header[pos + 3]) << 24); pos += 4
	seq := u32(header[pos]) | (u32(header[pos + 1]) << 8) |
		(u32(header[pos + 2]) << 16) | (u32(header[pos + 3]) << 24); pos += 4
	plen := u32(header[pos]) | (u32(header[pos + 1]) << 8) |
		(u32(header[pos + 2]) << 16) | (u32(header[pos + 3]) << 24); pos += 4
	sum_stored: u64 = 0
	for i := 0; i < 8; i += 1 { sum_stored |= u64(header[pos + i]) << u32(i * 8) }

	if int(plen) > limit || int(plen) > NET_MAX_FRAME_HARD {
		return f, .TooLarge, true, "protocol: frame exceeds size limit"
	}
	payload := make([]u8, int(plen))
	if int(plen) > 0 {
		ok2, rerr2 := net_recv_exact(sock, payload, stop, timeout_ms)
		if !ok2 {
			delete(payload)
			return f, .Malformed, true, rerr2
		}
	}
	f.seq = seq
	if ver != NET_VERSION {
		delete(payload)
		return f, .UnsupportedVersion, false, "protocol: unsupported version"
	}
	if opv == 0 || opv > u16(Net_Op.Bye) {
		delete(payload)
		return f, .UnsupportedOp, false, "protocol: unknown op"
	}
	if flags != 0 {
		delete(payload)
		return f, .BadRequest, false, "protocol: unsupported flags"
	}
	if net_frame_checksum(ver, opv, flags, seq, payload) != sum_stored {
		delete(payload)
		return f, .BadChecksum, false, "protocol: checksum mismatch"
	}
	f.version = ver
	f.op = Net_Op(opv)
	f.flags = flags
	f.seq = seq
	f.payload = payload
	return f, .Ok, false, ""
}

net_send_frame :: proc(sock: net.TCP_Socket, op: Net_Op, seq: u32, payload: []u8) -> string {
	raw, err := net_encode_frame(op, seq, payload)
	if err != "" { return err }
	defer delete(raw)
	return net_send_all(sock, raw)
}
