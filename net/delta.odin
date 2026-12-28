package mnet

import "core:strings"

// Deterministic byte-delta codec for fog-filtered snapshots. Deltas carry
// base/target hashes and lengths and are applied only when the base matches.

DELTA_MAGIC :: "MRCDELTA"
DELTA_VERSION :: u16(1)
DELTA_BLOCK :: 8

net_delta_encode :: proc(base, target: []u8) -> ([]u8, string) {
	bh := net_fnv1a(base)
	th := net_fnv1a(target)
	blocks := make(map[u64]int)
	defer delete(blocks)
	if len(base) >= DELTA_BLOCK {
		for j := 0; j + DELTA_BLOCK <= len(base); j += 1 {
			key := net_fnv1a(base[j:j + DELTA_BLOCK])
			if _, exists := blocks[key]; !exists {
				blocks[key] = j
			}
		}
	}
	ops := make([dynamic]u8)
	defer delete(ops)
	i := 0
	for i < len(target) {
		matched := false
		if i + DELTA_BLOCK <= len(target) {
			key := net_fnv1a(target[i:i + DELTA_BLOCK])
			if j, exists := blocks[key]; exists {
				n := 0
				for i + n < len(target) && j + n < len(base) &&
					target[i + n] == base[j + n] {
					n += 1
				}
				if n >= DELTA_BLOCK {
					// copy op
					append(&ops, u8(1))
					append_u32_dyn(&ops, u32(j))
					append_u32_dyn(&ops, u32(n))
					i += n
					matched = true
				}
			}
		}
		if matched { continue }
		// Find the next run of at least one matching block, else insert bytes
		// until a match is found. Deterministic literal chunks bounded to 16 MiB.
		start := i
		i += 1
		for i < len(target) {
			if i + DELTA_BLOCK <= len(target) {
				key := net_fnv1a(target[i:i + DELTA_BLOCK])
				if j, exists := blocks[key]; exists {
					ok := true
					for k := 0; k < DELTA_BLOCK; k += 1 {
						if base[j + k] != target[i + k] { ok = false; break }
					}
					if ok { break }
				}
			}
			i += 1
		}
		n := i - start
		if n > 0 {
			append(&ops, u8(2))
			append_u32_dyn(&ops, u32(n))
			for k := 0; k < n; k += 1 { append(&ops, target[start + k]) }
		}
	}
	w := Net_Writer{}
	magic := DELTA_MAGIC
	for c in magic { nw_u8(&w, u8(c)) }
	nw_u16(&w, DELTA_VERSION)
	nw_u64(&w, bh)
	nw_u64(&w, th)
	nw_u32(&w, u32(len(base)))
	nw_u32(&w, u32(len(target)))
	for b in ops { append(&w.buf, b) }
	return w.buf[:], ""
}

@(private)
append_u32_dyn :: proc(dst: ^[dynamic]u8, v: u32) {
	append(dst, u8(v & 0xff))
	append(dst, u8((v >> 8) & 0xff))
	append(dst, u8((v >> 16) & 0xff))
	append(dst, u8((v >> 24) & 0xff))
}

net_delta_apply :: proc(base, delta: []u8) -> ([]u8, string) {
	fixed := len(DELTA_MAGIC) + 2 + 8 + 8 + 4 + 4
	if len(delta) < fixed { return nil, "delta: truncated header" }
	pos := 0
	magic := DELTA_MAGIC
	for i := 0; i < len(magic); i += 1 {
		if delta[pos] != u8(magic[i]) { return nil, "delta: bad magic" }
		pos += 1
	}
	ver := u16(delta[pos]) | (u16(delta[pos + 1]) << 8); pos += 2
	if ver != DELTA_VERSION { return nil, "delta: unsupported version" }
	rd_u64 := proc(data: []u8, p: ^int) -> u64 {
		v: u64 = 0
		for i := 0; i < 8; i += 1 { v |= u64(data[p^ + i]) << u32(i * 8) }
		p^ += 8
		return v
	}
	rd_u32 := proc(data: []u8, p: ^int) -> u32 {
		v := u32(data[p^]) | (u32(data[p^ + 1]) << 8) |
			(u32(data[p^ + 2]) << 16) | (u32(data[p^ + 3]) << 24)
		p^ += 4
		return v
	}
	bh := rd_u64(delta, &pos)
	th := rd_u64(delta, &pos)
	blen := rd_u32(delta, &pos)
	tlen := rd_u32(delta, &pos)
	if len(base) != int(blen) || net_fnv1a(base) != bh {
		return nil, "delta: base mismatch"
	}
	if int(tlen) > NET_MAX_FRAME_HARD || int(tlen) > NET_MAX_FIELD {
		return nil, "delta: target too large"
	}
	out := make([dynamic]u8, 0, int(tlen))
	for pos < len(delta) {
		tag := delta[pos]; pos += 1
		switch tag {
		case 1:
			if pos + 8 > len(delta) { delete(out); return nil, "delta: truncated copy" }
			off := int(rd_u32(delta, &pos))
			n := int(rd_u32(delta, &pos))
			if off < 0 || n < 0 || off > len(base) || n > len(base) - off {
				delete(out); return nil, "delta: copy out of range"
			}
			if len(out) + n > int(tlen) {
				delete(out); return nil, "delta: output exceeds declared length"
			}
			for k := 0; k < n; k += 1 { append(&out, base[off + k]) }
		case 2:
			if pos + 4 > len(delta) { delete(out); return nil, "delta: truncated insert" }
			n := int(rd_u32(delta, &pos))
			if n < 0 || n > len(delta) - pos || len(out) + n > int(tlen) {
				delete(out); return nil, "delta: insert out of range"
			}
			for k := 0; k < n; k += 1 { append(&out, delta[pos + k]) }
			pos += n
		case:
			delete(out)
			return nil, "delta: unknown op"
		}
	}
	if len(out) != int(tlen) {
		delete(out)
		return nil, "delta: output length mismatch"
	}
	res := out[:]
	if net_fnv1a(res) != th {
		delete(res)
		return nil, "delta: target checksum mismatch"
	}
	return res, ""
}
