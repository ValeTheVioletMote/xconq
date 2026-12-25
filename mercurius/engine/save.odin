package engine

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// Versioned, deterministic full-state persistence for the native engine.
// The format is self-contained (definitions, world layers, sides, units,
// actions/tasks/plans, scorekeepers, history, RNG, AI caches and Runtime
// cursors) and deliberately has no pointer-derived values. Files are written
// atomically and validated with a trailing checksum before decoding.

SAVE_MAGIC :: "MRCSAVE"
SAVE_FORMAT_VERSION :: u32(1)
SAVE_MAX_FILE_BYTES :: 64 * 1024 * 1024
SAVE_MAX_ELEMS :: 2 * 1024 * 1024
SAVE_MAX_STRING :: 16 * 1024 * 1024
SAVE_MAX_DEPTH :: 128

Save_Decoder :: struct {
	d:     Decoder,
	depth: int,
}

save_fail :: proc(sd: ^Save_Decoder, message: string) -> string {
	sd.d.ok = false
	return message
}

save_count :: proc(sd: ^Save_Decoder, min_bytes: int) -> int {
	n := d_u32(&sd.d)
	if !sd.d.ok || int(n) > SAVE_MAX_ELEMS ||
		int(n) * min_bytes > len(sd.d.r.data) - sd.d.r.pos {
		sd.d.ok = false
		return 0
	}
	return int(n)
}

save_string_r :: proc(sd: ^Save_Decoder) -> string {
	n := d_u32(&sd.d)
	if !sd.d.ok || int(n) > SAVE_MAX_STRING || int(n) > len(sd.d.r.data) - sd.d.r.pos {
		sd.d.ok = false
		return ""
	}
	if int(n) == 0 { return "" }
	bytes := make([]u8, int(n))
	defer delete(bytes)
	copy(bytes, sd.d.r.data[sd.d.r.pos : sd.d.r.pos + int(n)])
	sd.d.r.pos += int(n)
	return strings.clone(string(bytes[:]))
}

save_bool_r :: proc(sd: ^Save_Decoder) -> bool {
	v := d_u8(&sd.d)
	if v > 1 { sd.d.ok = false }
	return v != 0
}

save_bytes_w :: proc(w: ^State_Writer, s: string) {
	w_bytes(w, s)
}

save_str_r :: proc(sd: ^Save_Decoder) -> string {
	// All strings in save files are cloned once and owned by the state.
	return save_string_r(sd)
}

save_i32_slice_w :: proc(w: ^State_Writer, arr: []i32) {
	w_u32(w, u32(len(arr)))
	for v in arr { w_i32(w, v) }
}

save_i32_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]i32 {
	n := save_count(sd, 4)
	out := make([dynamic]i32, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&out, d_i32(&sd.d)) }
	return out
}

save_i64_slice_w :: proc(w: ^State_Writer, arr: []i64) {
	w_u32(w, u32(len(arr)))
	for v in arr { w_i64(w, v) }
}

save_i64_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]i64 {
	n := save_count(sd, 8)
	out := make([dynamic]i64, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&out, d_i64(&sd.d)) }
	return out
}

save_i16_slice_w :: proc(w: ^State_Writer, arr: []i16) {
	w_u32(w, u32(len(arr)))
	for v in arr { w_u16_save(w, transmute(u16)v) }
}

w_u16_save :: proc(w: ^State_Writer, v: u16) {
	w_u8(w, u8(v & 0xff))
	w_u8(w, u8((v >> 8) & 0xff))
}

save_i16_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]i16 {
	n := save_count(sd, 2)
	out := make([dynamic]i16, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		lo := u8(d_u8(&sd.d))
		hi := u8(d_u8(&sd.d))
		append(&out, transmute(i16)u16(lo) | (transmute(i16)u16(hi) << 8))
	}
	return out
}

save_i8_slice_w :: proc(w: ^State_Writer, arr: []i8) {
	w_u32(w, u32(len(arr)))
	for v in arr { w_u8(w, transmute(u8)v) }
}

save_i8_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]i8 {
	n := save_count(sd, 1)
	out := make([dynamic]i8, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&out, transmute(i8)d_u8(&sd.d))
	}
	return out
}

save_bool_slice_w :: proc(w: ^State_Writer, arr: []bool) {
	w_u32(w, u32(len(arr)))
	for v in arr { w_u8(w, 1 if v else 0) }
}

save_bool_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]bool {
	n := save_count(sd, 1)
	out := make([dynamic]bool, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&out, save_bool_r(sd)) }
	return out
}

save_string_slice_w :: proc(w: ^State_Writer, arr: []string) {
	w_u32(w, u32(len(arr)))
	for s in arr { w_bytes(w, s) }
}

save_string_slice_r :: proc(sd: ^Save_Decoder) -> [dynamic]string {
	n := save_count(sd, 1)
	out := make([dynamic]string, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&out, save_str_r(sd)) }
	return out
}

save_i8_rows_w :: proc(w: ^State_Writer, rows: [][dynamic]i8) {
	w_u32(w, u32(len(rows)))
	for row in rows { save_i8_slice_w(w, row[:]) }
}

save_i8_rows_r :: proc(sd: ^Save_Decoder) -> [dynamic][dynamic]i8 {
	n := save_count(sd, 1)
	out := make([dynamic][dynamic]i8, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		row := save_i8_slice_r(sd)
		append(&out, row)
	}
	return out
}

save_bool_rows_w :: proc(w: ^State_Writer, rows: [][dynamic]bool) {
	w_u32(w, u32(len(rows)))
	for row in rows { save_bool_slice_w(w, row[:]) }
}

save_bool_rows_r :: proc(sd: ^Save_Decoder) -> [dynamic][dynamic]bool {
	n := save_count(sd, 1)
	out := make([dynamic][dynamic]bool, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		row := save_bool_slice_r(sd)
		append(&out, row)
	}
	return out
}

save_i32_rows_w :: proc(w: ^State_Writer, rows: [][dynamic]i32) {
	w_u32(w, u32(len(rows)))
	for row in rows {
		save_i32_slice_w(w, row[:])
	}
}

save_i32_rows_r :: proc(sd: ^Save_Decoder) -> [dynamic][dynamic]i32 {
	n := save_count(sd, 1)
	out := make([dynamic][dynamic]i32, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		row := save_i32_slice_r(sd)
		append(&out, row)
	}
	return out
}

save_i16_rows_w :: proc(w: ^State_Writer, rows: [][dynamic]i16) {
	w_u32(w, u32(len(rows)))
	for row in rows { save_i16_slice_w(w, row[:]) }
}

save_i16_rows_r :: proc(sd: ^Save_Decoder) -> [dynamic][dynamic]i16 {
	n := save_count(sd, 1)
	out := make([dynamic][dynamic]i16, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		row := save_i16_slice_r(sd)
		append(&out, row)
	}
	return out
}

save_i64_rows_w :: proc(w: ^State_Writer, rows: [][dynamic]i64) {
	w_u32(w, u32(len(rows)))
	for row in rows { save_i64_slice_w(w, row[:]) }
}

save_i64_rows_r :: proc(sd: ^Save_Decoder) -> [dynamic][dynamic]i64 {
	n := save_count(sd, 1)
	out := make([dynamic][dynamic]i64, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		row := save_i64_slice_r(sd)
		append(&out, row)
	}
	return out
}

save_ival_w :: proc(w: ^State_Writer, v: I_Val) {
	w_u8(w, u8(v.kind))
	w_i64(w, v.int)
	w_i64(w, v.roll.count)
	w_i64(w, v.roll.sides)
	w_i64(w, v.roll.offset)
	w_bool(w, v.roll.negative)
	w_u8(w, u8(v.type_kind))
	w_i32(w, v.type_id)
	w_bytes(w, v.text)
	w_u32(w, u32(len(v.list)))
	for it in v.list { save_ival_w(w, it) }
}

save_ival_r :: proc(sd: ^Save_Decoder, depth := 0) -> I_Val {
	v := I_Val{}
	if depth > SAVE_MAX_DEPTH || !sd.d.ok { sd.d.ok = false; return v }
	v.kind = I_Kind(d_u8(&sd.d))
	if int(v.kind) > int(I_Kind.List) { sd.d.ok = false; return v }
	v.int = d_i64(&sd.d)
	v.roll.count = d_i64(&sd.d)
	v.roll.sides = d_i64(&sd.d)
	v.roll.offset = d_i64(&sd.d)
	v.roll.negative = d_bool(&sd.d)
	v.type_kind = gdl.Type_Kind(d_u8(&sd.d))
	if int(v.type_kind) > int(gdl.Type_Kind.Advance) { sd.d.ok = false; return v }
	v.type_id = d_i32(&sd.d)
	text := save_str_r(sd)
	if v.kind == .Text || v.kind == .Sym || v.kind == .Namer {
		v.text = text
	} else if len(text) > 0 {
		delete(text)
	}
	n := save_count(sd, 1)
	if v.kind == .List && n > 0 {
		v.list = make([dynamic]I_Val, 0, n)
		for i := 0; i < n && sd.d.ok; i += 1 {
			append(&v.list, save_ival_r(sd, depth + 1))
		}
	}
	if !sd.d.ok {
		ival_destroy(&v)
		return {}
	}
	return v
}

save_ival_opt_w :: proc(w: ^State_Writer, v: I_Val) {
	save_ival_w(w, v)
}

save_key_list :: proc(keys: [dynamic]string) {
	for i := 1; i < len(keys); i += 1 {
		k := keys[i]
		j := i
		for j > 0 && keys[j - 1] > k {
			keys[j] = keys[j - 1]
			j -= 1
		}
		keys[j] = k
	}
}

save_u64_list :: proc(keys: [dynamic]u64) {
	for i := 1; i < len(keys); i += 1 {
		k := keys[i]
		j := i
		for j > 0 && keys[j - 1] > k {
			keys[j] = keys[j - 1]
			j -= 1
		}
		keys[j] = k
	}
}

save_static_global_name :: proc(name: string, kind: int) -> (string, bool) {
	if kind == 0 {
		for row in gdl.GLOBAL_INT_DEFAULTS {
			if row.name == name { return row.name, true }
		}
	} else if kind == 1 {
		for row in gdl.GLOBAL_STR_DEFAULTS {
			if row.name == name { return row.name, true }
		}
	} else {
		for n in gdl.GLOBAL_LISP_PROPS {
			if n == name { return n, true }
		}
	}
	return "", false
}

save_type_set_w :: proc(w: ^State_Writer, ts: ^I_Type_Set) {
	w_u8(w, u8(ts.kind))
	w_u32(w, u32(len(ts.rows)))
	for r in ts.rows {
		w_bytes(w, r.name)
		w_bytes(w, r.display_name)
	}
	w_u32(w, u32(len(ts.ints)))
	for p in ts.ints {
		w_bytes(w, p.name)
		w_i64(w, p.dflt)
		save_i64_slice_w(w, p.values[:])
	}
	w_u32(w, u32(len(ts.strs)))
	for p in ts.strs {
		w_bytes(w, p.name)
		w_bytes(w, p.dflt)
		save_string_slice_w(w, p.values[:])
	}
	w_u32(w, u32(len(ts.lisps)))
	for p in ts.lisps {
		w_bytes(w, p.name)
		w_u32(w, u32(len(p.values)))
		for v in p.values { save_ival_w(w, v) }
	}
}

save_type_set_r :: proc(sd: ^Save_Decoder, ts: ^I_Type_Set) {
	ts.kind = gdl.Type_Kind(d_u8(&sd.d))
	if int(ts.kind) > int(gdl.Type_Kind.Advance) { sd.d.ok = false; return }
	ts.int_index = make(map[string]int)
	ts.str_index = make(map[string]int)
	ts.lisp_index = make(map[string]int)
	n := save_count(sd, 8)
	ts.rows = make([dynamic]I_Type_Row, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&ts.rows, I_Type_Row{
			name = save_str_r(sd),
			display_name = save_str_r(sd),
		})
	}
	n = save_count(sd, 8)
	ts.ints = make([dynamic]I_Prop_Int, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		p := I_Prop_Int{
			name = save_str_r(sd),
			dflt = d_i64(&sd.d),
			values = save_i64_slice_r(sd),
		}
		idx := len(ts.ints)
		append(&ts.ints, p)
		ts.int_index[p.name] = idx
	}
	n = save_count(sd, 6)
	ts.strs = make([dynamic]I_Prop_Str, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		p := I_Prop_Str{
			name = save_str_r(sd),
			dflt = save_str_r(sd),
			values = save_string_slice_r(sd),
		}
		idx := len(ts.strs)
		append(&ts.strs, p)
		ts.str_index[p.name] = idx
	}
	n = save_count(sd, 5)
	ts.lisps = make([dynamic]I_Prop_Lisp, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		p := I_Prop_Lisp{name = save_str_r(sd)}
		vc := save_count(sd, 1)
		p.values = make([dynamic]I_Val, 0, vc)
		for j := 0; j < vc && sd.d.ok; j += 1 { append(&p.values, save_ival_r(sd, 1)) }
		idx := len(ts.lisps)
		append(&ts.lisps, p)
		ts.lisp_index[p.name] = idx
	}
}
