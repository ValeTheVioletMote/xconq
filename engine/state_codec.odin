package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Deterministic binary codec for the M2 typed state schema. This is an
// internal roundtrip/exchange codec used to prove the state model contains no
// pointer-derived or order-unstable data; the versioned historical save format
// and replay checkpoints are completed in M12.

STATE_CODEC_MAGIC :: "MRCS1"
MAX_CODEC_STRING :: 64 * 1024 * 1024
MAX_CODEC_ELEMS  :: 64 * 1024 * 1024

State_Writer :: struct {
	buf: [dynamic]u8,
}

State_Reader :: struct {
	data: []u8,
	pos:  int,
}

w_u8 :: proc(w: ^State_Writer, v: u8) {
	append(&w.buf, v)
}

w_bool :: proc(w: ^State_Writer, v: bool) {
	w_u8(w, 1 if v else 0)
}

w_u32 :: proc(w: ^State_Writer, v: u32) {
	w_u8(w, u8(v & 0xff))
	w_u8(w, u8((v >> 8) & 0xff))
	w_u8(w, u8((v >> 16) & 0xff))
	w_u8(w, u8((v >> 24) & 0xff))
}

w_i32 :: proc(w: ^State_Writer, v: i32) {
	w_u32(w, transmute(u32)v)
}

w_i64 :: proc(w: ^State_Writer, v: i64) {
	u := transmute(u64)v
	for i := 0; i < 8; i += 1 {
		w_u8(w, u8((u >> uint(i * 8)) & 0xff))
	}
}

w_bytes :: proc(w: ^State_Writer, b: string) {
	w_u32(w, u32(len(b)))
	for i := 0; i < len(b); i += 1 {
		w_u8(w, b[i])
	}
}

w_i8_slice :: proc(w: ^State_Writer, s: []i8) {
	w_u32(w, u32(len(s)))
	for v in s { w_u8(w, transmute(u8)v) }
}

w_i16_slice :: proc(w: ^State_Writer, s: []i16) {
	w_u32(w, u32(len(s)))
	for v in s {
		u := transmute(u16)v
		w_u8(w, u8(u & 0xff))
		w_u8(w, u8((u >> 8) & 0xff))
	}
}

w_i64_slice :: proc(w: ^State_Writer, s: []i64) {
	w_u32(w, u32(len(s)))
	for v in s { w_i64(w, v) }
}

w_i32_slice :: proc(w: ^State_Writer, s: []i32) {
	w_u32(w, u32(len(s)))
	for v in s { w_i32(w, v) }
}

w_side_layers :: proc(w: ^State_Writer, arr: []Side_Layer) {
	w_u32(w, u32(len(arr)))
	for v in arr {
		w_i32(w, v.side_id)
		w_i32(w, v.param)
		w_i16_slice(w, v.cells[:])
	}
}

w_value :: proc(w: ^State_Writer, v: State_Value) {
	w_u8(w, u8(v.kind))
	w_i64(w, v.int)
	w_i64(w, v.dice.count)
	w_i64(w, v.dice.sides)
	w_i64(w, v.dice.offset)
	w_bool(w, v.dice.negative)
	w_bytes(w, v.text)
	w_u32(w, u32(len(v.list)))
	for it in v.list {
		w_value(w, it)
	}
}

r_u8 :: proc(r: ^State_Reader) -> (u8, bool) {
	if r.pos >= len(r.data) {
		return 0, false
	}
	v := r.data[r.pos]
	r.pos += 1
	return v, true
}

r_bool :: proc(r: ^State_Reader) -> (bool, bool) {
	v, ok := r_u8(r)
	if !ok { return false, false }
	return v != 0, true
}

r_u32 :: proc(r: ^State_Reader) -> (u32, bool) {
	v: u32 = 0
	for i := 0; i < 4; i += 1 {
		b, ok := r_u8(r)
		if !ok { return 0, false }
		v |= u32(b) << uint(i * 8)
	}
	return v, true
}

r_i32 :: proc(r: ^State_Reader) -> (i32, bool) {
	v, ok := r_u32(r)
	if !ok { return 0, false }
	return transmute(i32)v, true
}

r_i64 :: proc(r: ^State_Reader) -> (i64, bool) {
	u: u64 = 0
	for i := 0; i < 8; i += 1 {
		b, ok := r_u8(r)
		if !ok { return 0, false }
		u |= u64(b) << uint(i * 8)
	}
	return transmute(i64)u, true
}

r_string :: proc(r: ^State_Reader) -> (string, bool) {
	n, ok := r_u32(r)
	if !ok || int(n) > MAX_CODEC_STRING || int(n) > len(r.data) - r.pos {
		return "", false
	}
	bytes := make([]u8, int(n))
	copy(bytes, r.data[r.pos : r.pos + int(n)])
	r.pos += int(n)
	return string(bytes), true
}

r_i8_slice :: proc(r: ^State_Reader) -> ([]i8, bool) {
	n, ok := r_u32(r)
	if !ok || int(n) > MAX_CODEC_ELEMS || int(n) > len(r.data) - r.pos {
		return nil, false
	}
	out := make([]i8, int(n))
	for i := 0; i < int(n); i += 1 {
		b, bok := r_u8(r)
		if !bok {
			delete(out)
			return nil, false
		}
		out[i] = transmute(i8)b
	}
	return out, true
}

r_i16_slice :: proc(r: ^State_Reader) -> ([]i16, bool) {
	n, ok := r_u32(r)
	if !ok || int(n) > MAX_CODEC_ELEMS || int(n) * 2 > len(r.data) - r.pos {
		return nil, false
	}
	out := make([]i16, int(n))
	for i := 0; i < int(n); i += 1 {
		lo, lok := r_u8(r)
		hi, hik := r_u8(r)
		if !lok || !hik {
			delete(out)
			return nil, false
		}
		out[i] = transmute(i16)u16(lo) | (transmute(i16)u16(hi) << 8)
	}
	return out, true
}

r_i64_slice :: proc(r: ^State_Reader) -> ([]i64, bool) {
	n, ok := r_u32(r)
	if !ok || int(n) > MAX_CODEC_ELEMS || int(n) * 8 > len(r.data) - r.pos {
		return nil, false
	}
	out := make([]i64, int(n))
	for i := 0; i < int(n); i += 1 {
		v, vok := r_i64(r)
		if !vok {
			delete(out)
			return nil, false
		}
		out[i] = v
	}
	return out, true
}

r_i32_slice :: proc(r: ^State_Reader) -> ([]i32, bool) {
	n, ok := r_u32(r)
	if !ok || int(n) > MAX_CODEC_ELEMS || int(n) * 4 > len(r.data) - r.pos {
		return nil, false
	}
	out := make([]i32, int(n))
	for i := 0; i < int(n); i += 1 {
		v, vok := r_i32(r)
		if !vok {
			delete(out)
			return nil, false
		}
		out[i] = v
	}
	return out, true
}

r_value :: proc(r: ^State_Reader, depth := 0) -> (State_Value, bool) {
	if depth > 256 {
		return {}, false
	}
	kind_b, ok := r_u8(r)
	if !ok {
		return {}, false
	}
	v := State_Value{}
	kind := State_Value_Kind(kind_b)
	v.kind = kind
	if kind > .List {
		return {}, false
	}
	v.int, ok = r_i64(r)
	if !ok { return {}, false }
	v.dice.count, ok = r_i64(r)
	if !ok { return {}, false }
	v.dice.sides, ok = r_i64(r)
	if !ok { return {}, false }
	v.dice.offset, ok = r_i64(r)
	if !ok { return {}, false }
	v.dice.negative, ok = r_bool(r)
	if !ok { return {}, false }
	v.text, ok = r_string(r)
	if !ok { return {}, false }
	n, nok := r_u32(r)
	if !nok || int(n) > MAX_CODEC_ELEMS {
		if len(v.text) > 0 { delete(v.text) }
		return {}, false
	}
	if kind == .List {
		v.list = make([dynamic]State_Value, 0, int(n))
		for i := 0; i < int(n); i += 1 {
			it, iok := r_value(r, depth + 1)
			if !iok {
				state_value_destroy(&v)
				return {}, false
			}
			append(&v.list, it)
		}
	} else if n != 0 {
		if len(v.text) > 0 { delete(v.text) }
		return {}, false
	}
	return v, true
}

state_serialize :: proc(s: ^Game_State) -> []u8 {
	w := State_Writer{}
	magic := STATE_CODEC_MAGIC
	for i := 0; i < len(magic); i += 1 {
		w_u8(&w, magic[i])
	}
	w_bytes(&w, s.module)
	w_bytes(&w, s.title)
	w_bytes(&w, s.blurb)
	w_bytes(&w, s.version)
	w_bytes(&w, s.genre)
	w_u32(&w, s.rng.seed)
	w_i32(&w, s.turn)
	w_i32(&w, s.active_side)
	w_bool(&w, s.ended)
	w_i32(&w, s.winner)

	g := s.geometry
	w_i32(&w, g.width); w_i32(&w, g.height)
	w_i32(&w, g.halfwidth); w_i32(&w, g.halfheight)
	w_i32(&w, g.maxdim); w_i32(&w, g.numcells)
	w_bool(&w, g.xwrap)
	w_i32(&w, g.fullwidth); w_i32(&w, g.fullheight)
	w_i32(&w, g.fullx); w_i32(&w, g.fully)
	w_i32(&w, g.latitude); w_i32(&w, g.longitude)
	w_i32(&w, g.cellwidth); w_i32(&w, g.projection)
	w_i32(&w, g.sunx); w_i32(&w, g.suny)
	w_i32(&w, g.circumference)
	w_i32(&w, g.daylight_fraction); w_i32(&w, g.twilight_fraction)
	w_i32(&w, g.daylength); w_i32(&w, g.yearlength)
	w_i32(&w, g.axial_tilt)
	w_bytes(&w, g.image_name)

	l := &s.layers
	w_i8_slice(&w, l.terrain[:])
	w_u32(&w, u32(len(l.aux)))
	for a in l.aux {
		w_i32(&w, a.terrain_type)
		w_i8_slice(&w, a.cells[:])
	}
	w_i16_slice(&w, l.elevations[:])
	w_i8_slice(&w, l.people[:])
	w_i8_slice(&w, l.control[:])
	w_u32(&w, u32(len(l.materials)))
	for m in l.materials {
		w_i32(&w, m.material_id)
		w_i64_slice(&w, m.cells[:])
	}
	w_i16_slice(&w, l.temperatures[:])
	w_i16_slice(&w, l.clouds[:])
	w_i16_slice(&w, l.cloud_bottoms[:])
	w_i16_slice(&w, l.cloud_heights[:])
	w_i16_slice(&w, l.winds[:])
	w_side_layers(&w, l.terrain_views[:])
	w_side_layers(&w, l.terrain_view_dates[:])
	w_side_layers(&w, l.aux_terrain_views[:])
	w_side_layers(&w, l.material_views[:])
	w_side_layers(&w, l.material_view_dates[:])
	w_side_layers(&w, l.temperature_views[:])
	w_side_layers(&w, l.temperature_view_dates[:])
	w_side_layers(&w, l.cloud_views[:])
	w_side_layers(&w, l.cloud_bottom_views[:])
	w_side_layers(&w, l.cloud_height_views[:])
	w_side_layers(&w, l.cloud_view_dates[:])
	w_side_layers(&w, l.wind_views[:])
	w_side_layers(&w, l.wind_view_dates[:])
	w_side_layers(&w, l.coverage[:])
	w_u32(&w, u32(len(l.unit_views)))
	for v in l.unit_views {
		w_i32(&w, v.side_id)
		w_u32(&w, u32(len(v.entries)))
		for e in v.entries {
			w_i32(&w, e.utype)
			w_i32(&w, e.siden)
			w_i32(&w, e.size)
			w_i32(&w, e.x)
			w_i32(&w, e.y)
			w_i32(&w, e.complete)
			w_i32(&w, e.date)
			w_i32(&w, e.uid)
			w_bytes(&w, e.name)
			w_bytes(&w, e.image_name)
		}
	}
	w_u32(&w, u32(len(l.features)))
	for f in l.features {
		w_i32(&w, f.id)
		w_bytes(&w, f.feattype)
		w_bytes(&w, f.name)
		w_i32(&w, f.size)
		w_i32(&w, f.x); w_i32(&w, f.y)
		w_i32(&w, f.xmin); w_i32(&w, f.xmax)
		w_i32(&w, f.ymin); w_i32(&w, f.ymax)
	}

	w_u32(&w, u32(len(s.types)))
	for t in s.types {
		w_u8(&w, u8(t.kind))
		w_bytes(&w, t.name)
		w_bytes(&w, t.subtype)
		w_bytes(&w, t.subtype_x)
		w_bool(&w, t.has_subtype)
		w_bool(&w, t.has_subtype_x)
		w_u32(&w, u32(len(t.properties)))
		for p in t.properties {
			w_bytes(&w, p.name)
			w_u32(&w, u32(len(p.values)))
			for v in p.values { w_value(&w, v) }
		}
	}

	w_u32(&w, u32(len(s.tables)))
	for t in s.tables {
		w_bytes(&w, t.name)
		w_u8(&w, t.c1); w_u8(&w, t.c2); w_u8(&w, t.valtype)
		w_i64(&w, t.dflt); w_i64(&w, t.lo); w_i64(&w, t.hi)
		w_bool(&w, t.has_def)
		w_value(&w, t.expr)
	}

	w_u32(&w, u32(len(s.globals)))
	for g in s.globals {
		w_bytes(&w, g.key)
		w_u32(&w, u32(len(g.values)))
		for v in g.values { w_value(&w, v) }
	}

	w_u32(&w, u32(len(s.materials)))
	for m in s.materials { w_bytes(&w, m.name) }
	w_u32(&w, u32(len(s.advances)))
	for a in s.advances { w_bytes(&w, a.name) }

	w_u32(&w, u32(len(s.sides)))
	for side in s.sides {
		w_i32(&w, side.id); w_bytes(&w, side.name); w_bytes(&w, side.leader); w_bool(&w, side.finished)
	}
	w_u32(&w, u32(len(s.players)))
	for p in s.players {
		w_i32(&w, p.id); w_i32(&w, p.side_id); w_bytes(&w, p.name)
	}
	w_u32(&w, u32(len(s.units)))
	for u in s.units {
		w_i32(&w, u.id); w_i32(&w, u.utype); w_i32(&w, u.side_id)
		w_i32(&w, u.x); w_i32(&w, u.y); w_i32(&w, u.z)
		w_i32(&w, u.hp); w_i32(&w, u.acp); w_i32(&w, u.transport_id)
		w_bool(&w, u.alive)
		w_bytes(&w, u.name); w_bytes(&w, u.image_name)
		w_i32(&w, u.number); w_i32(&w, u.cp); w_i32(&w, u.cxp)
		w_i32(&w, u.morale); w_i32(&w, u.tracking); w_i32(&w, u.point_value)
		w_i32(&w, u.appear); w_i32(&w, u.disappear)
		w_i64_slice(&w, u.supply[:])
		w_i32(&w, u.orig_side_id)
		w_bool(&w, u.actor_present); w_i32(&w, u.init_acp); w_i32(&w, u.actual_moves)
		w_action_state(&w, u.next_action)
		w_bool(&w, u.has_plan)
		w_plan_state(&w, u.plan)
	}
	w_u32(&w, u32(len(s.doctrines)))
	for d in s.doctrines {
		w_i32(&w, d.id); w_bytes(&w, d.name)
		w_i32(&w, d.resupply_percent); w_i32(&w, d.rearm_percent)
		w_i32(&w, d.repair_percent); w_bool(&w, d.locked)
	}
	w_u32(&w, u32(len(s.agreements)))
	for a in s.agreements {
		w_i32(&w, a.id); w_bytes(&w, a.name); w_bool(&w, a.active)
	}
	w_u32(&w, u32(len(s.scorekeepers)))
	for sk in s.scorekeepers {
		w_i32(&w, sk.id); w_bytes(&w, sk.title)
		w_bool(&w, sk.keep_score); w_i64(&w, sk.initial); w_bool(&w, sk.triggered)
		w_value(&w, sk.body)
	}
	w_u32(&w, u32(len(s.history)))
	for h in s.history {
		w_i32(&w, h.startdate); w_i32(&w, h.enddate); w_bytes(&w, h.typ)
		w_bool(&w, h.observers_all); w_i64(&w, h.observers_mask)
		for d in h.data { w_i32(&w, d) }
	}
	w_u32(&w, u32(len(s.past_units)))
	for p in s.past_units {
		w_i32(&w, p.id); w_i32(&w, p.utype)
		w_i32(&w, p.x); w_i32(&w, p.y); w_i32(&w, p.z)
		w_i32(&w, p.side_id); w_bytes(&w, p.name); w_i32(&w, p.number)
	}
	w_u32(&w, u32(len(s.commands)))
	for c in s.commands {
		w_command_state(&w, c)
	}
	return w.buf[:]
}

Decoder :: struct {
	r:  State_Reader,
	ok: bool,
}

d_u8 :: proc(d: ^Decoder) -> u8 {
	v, ok := r_u8(&d.r)
	if !ok { d.ok = false }
	return v
}

d_bool :: proc(d: ^Decoder) -> bool {
	v, ok := r_bool(&d.r)
	if !ok { d.ok = false }
	return v
}

d_u32 :: proc(d: ^Decoder) -> u32 {
	v, ok := r_u32(&d.r)
	if !ok { d.ok = false }
	return v
}

d_i32 :: proc(d: ^Decoder) -> i32 {
	v, ok := r_i32(&d.r)
	if !ok { d.ok = false }
	return v
}

d_i64 :: proc(d: ^Decoder) -> i64 {
	v, ok := r_i64(&d.r)
	if !ok { d.ok = false }
	return v
}

d_string :: proc(d: ^Decoder) -> string {
	v, ok := r_string(&d.r)
	if !ok {
		d.ok = false
		return ""
	}
	return v
}

d_i8_slice :: proc(d: ^Decoder) -> []i8 {
	v, ok := r_i8_slice(&d.r)
	if !ok {
		d.ok = false
		return nil
	}
	return v
}

d_i16_slice :: proc(d: ^Decoder) -> []i16 {
	v, ok := r_i16_slice(&d.r)
	if !ok {
		d.ok = false
		return nil
	}
	return v
}

d_i64_slice :: proc(d: ^Decoder) -> []i64 {
	v, ok := r_i64_slice(&d.r)
	if !ok {
		d.ok = false
		return nil
	}
	return v
}

d_i32_slice :: proc(d: ^Decoder) -> []i32 {
	v, ok := r_i32_slice(&d.r)
	if !ok {
		d.ok = false
		return nil
	}
	return v
}

d_side_layers :: proc(d: ^Decoder, dst: ^[dynamic]Side_Layer) {
	n := d_u32(d)
	if int(n) > MAX_CODEC_ELEMS {
		d.ok = false
		return
	}
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(dst, Side_Layer{side_id = d_i32(d), param = d_i32(d)})
		if !d.ok { break }
		cells := d_i16_slice(d)
		if !d.ok { break }
		sl := &dst[len(dst) - 1]
		sl.cells = make([dynamic]i16, 0, len(cells))
		for v in cells { append(&sl.cells, v) }
		delete(cells)
	}
}

d_value :: proc(d: ^Decoder, depth := 0) -> State_Value {
	if depth > 256 || !d.ok {
		d.ok = false
		return {}
	}
	kind_b := d_u8(d)
	if !d.ok || kind_b > u8(State_Value_Kind.List) {
		d.ok = false
		return {}
	}
	v := State_Value{kind = State_Value_Kind(kind_b)}
	v.int = d_i64(d)
	v.dice.count = d_i64(d)
	v.dice.sides = d_i64(d)
	v.dice.offset = d_i64(d)
	v.dice.negative = d_bool(d)
	v.text = d_string(d)
	n := d_u32(d)
	if !d.ok || int(n) > MAX_CODEC_ELEMS {
		d.ok = false
		state_value_destroy(&v)
		return {}
	}
	if v.kind == .List {
		v.list = make([dynamic]State_Value, 0, int(n))
		for i := 0; i < int(n) && d.ok; i += 1 {
			it := d_value(d, depth + 1)
			if d.ok {
				append(&v.list, it)
			}
		}
	} else if n != 0 {
		d.ok = false
		state_value_destroy(&v)
		return {}
	}
	if !d.ok {
		state_value_destroy(&v)
		return {}
	}
	return v
}

codec_error :: proc(format: string, args: ..any) -> string {
	return strings.clone(fmt.tprintf(format, ..args))
}

state_deserialize :: proc(data: []u8) -> (s: Game_State, err: string) {
	magic := STATE_CODEC_MAGIC
	if len(data) < len(magic) {
		return s, codec_error("truncated state codec header")
	}
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] {
			return s, codec_error("invalid state codec magic")
		}
	}
	d := Decoder{r = State_Reader{data = data, pos = len(magic)}, ok = true}

	s.module = d_string(&d)
	s.title = d_string(&d)
	s.blurb = d_string(&d)
	s.version = d_string(&d)
	s.genre = d_string(&d)
	s.rng.seed = d_u32(&d)
	s.turn = d_i32(&d)
	s.active_side = d_i32(&d)
	s.ended = d_bool(&d)
	s.winner = d_i32(&d)

	g := &s.geometry
	g.width = d_i32(&d)
	g.height = d_i32(&d)
	g.halfwidth = d_i32(&d)
	g.halfheight = d_i32(&d)
	g.maxdim = d_i32(&d)
	g.numcells = d_i32(&d)
	g.xwrap = d_bool(&d)
	g.fullwidth = d_i32(&d)
	g.fullheight = d_i32(&d)
	g.fullx = d_i32(&d)
	g.fully = d_i32(&d)
	g.latitude = d_i32(&d)
	g.longitude = d_i32(&d)
	g.cellwidth = d_i32(&d)
	g.projection = d_i32(&d)
	g.sunx = d_i32(&d)
	g.suny = d_i32(&d)
	g.circumference = d_i32(&d)
	g.daylight_fraction = d_i32(&d)
	g.twilight_fraction = d_i32(&d)
	g.daylength = d_i32(&d)
	g.yearlength = d_i32(&d)
	g.axial_tilt = d_i32(&d)
	g.image_name = d_string(&d)

	l := &s.layers
	{
		tcells := d_i8_slice(&d)
		if d.ok {
			l.terrain = make([dynamic]i8, 0, len(tcells))
			for v in tcells { append(&l.terrain, v) }
			delete(tcells)
		}
	}
	n := d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&l.aux, Aux_Layer{terrain_type = d_i32(&d)})
		if d.ok {
			l.aux[len(l.aux) - 1].cells = make([dynamic]i8)
			cells := d_i8_slice(&d)
			if d.ok {
				delete(l.aux[len(l.aux) - 1].cells)
				l.aux[len(l.aux) - 1].cells = make([dynamic]i8, 0, len(cells))
				for c in cells { append(&l.aux[len(l.aux) - 1].cells, c) }
				delete(cells)
			}
		}
	}
	if d.ok {
		e := d_i16_slice(&d)
		if d.ok {
			l.elevations = make([dynamic]i16, 0, len(e))
			for v in e { append(&l.elevations, v) }
			delete(e)
		}
	}
	if d.ok {
		p := d_i8_slice(&d)
		if d.ok {
			l.people = make([dynamic]i8, 0, len(p))
			for v in p { append(&l.people, v) }
			delete(p)
		}
	}
	if d.ok {
		p := d_i8_slice(&d)
		if d.ok {
			l.control = make([dynamic]i8, 0, len(p))
			for v in p { append(&l.control, v) }
			delete(p)
		}
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&l.materials, Material_Layer{material_id = d_i32(&d)})
		if d.ok {
			cells := d_i64_slice(&d)
			if d.ok {
				mm := &l.materials[len(l.materials) - 1]
				mm.cells = make([dynamic]i64, 0, len(cells))
				for v in cells { append(&mm.cells, v) }
				delete(cells)
			}
		}
	}
	for pass in 0 ..< 4 {
		if !d.ok { break }
		cells := d_i16_slice(&d)
		if !d.ok { break }
		arr: ^[dynamic]i16
		switch pass {
		case 0: arr = &l.temperatures
		case 1: arr = &l.clouds
		case 2: arr = &l.cloud_bottoms
		case 3: arr = &l.cloud_heights
		}
		arr^ = make([dynamic]i16, 0, len(cells))
		for v in cells { append(arr, v) }
		delete(cells)
	}
	if d.ok {
		cells := d_i16_slice(&d)
		if d.ok {
			l.winds = make([dynamic]i16, 0, len(cells))
			for v in cells { append(&l.winds, v) }
			delete(cells)
		}
	}
	d_side_layers(&d, &l.terrain_views)
	d_side_layers(&d, &l.terrain_view_dates)
	d_side_layers(&d, &l.aux_terrain_views)
	d_side_layers(&d, &l.material_views)
	d_side_layers(&d, &l.material_view_dates)
	d_side_layers(&d, &l.temperature_views)
	d_side_layers(&d, &l.temperature_view_dates)
	d_side_layers(&d, &l.cloud_views)
	d_side_layers(&d, &l.cloud_bottom_views)
	d_side_layers(&d, &l.cloud_height_views)
	d_side_layers(&d, &l.cloud_view_dates)
	d_side_layers(&d, &l.wind_views)
	d_side_layers(&d, &l.wind_view_dates)
	d_side_layers(&d, &l.coverage)
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&l.unit_views, Unit_View{side_id = d_i32(&d)})
		if d.ok {
			ec := d_u32(&d)
			if int(ec) > MAX_CODEC_ELEMS { d.ok = false }
			uv := &l.unit_views[len(l.unit_views) - 1]
			uv.entries = make([dynamic]Unit_View_Entry, 0, int(ec))
			for j := 0; j < int(ec) && d.ok; j += 1 {
				e := Unit_View_Entry{}
				e.utype = d_i32(&d)
				e.siden = d_i32(&d)
				e.size = d_i32(&d)
				e.x = d_i32(&d)
				e.y = d_i32(&d)
				e.complete = d_i32(&d)
				e.date = d_i32(&d)
				e.uid = d_i32(&d)
				e.name = d_string(&d)
				e.image_name = d_string(&d)
				if d.ok { append(&uv.entries, e) }
			}
		}
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&l.features, Feature_State{})
		f := &l.features[len(l.features) - 1]
		f.id = d_i32(&d)
		f.feattype = d_string(&d)
		f.name = d_string(&d)
		f.size = d_i32(&d)
		f.x = d_i32(&d)
		f.y = d_i32(&d)
		f.xmin = d_i32(&d)
		f.xmax = d_i32(&d)
		f.ymin = d_i32(&d)
		f.ymax = d_i32(&d)
	}

	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.types, Type_Def_State{})
		td := &s.types[len(s.types) - 1]
		kb := d_u8(&d)
		if !d.ok || kb > u8(gdl.Type_Kind.Advance) {
			d.ok = false
			break
		}
		td.kind = gdl.Type_Kind(kb)
		td.name = d_string(&d)
		td.subtype = d_string(&d)
		td.subtype_x = d_string(&d)
		td.has_subtype = d_bool(&d)
		td.has_subtype_x = d_bool(&d)
		pc := d_u32(&d)
		if int(pc) > MAX_CODEC_ELEMS { d.ok = false }
		for j := 0; j < int(pc) && d.ok; j += 1 {
			append(&td.properties, State_Value_Property{})
			p := &td.properties[len(td.properties) - 1]
			p.name = d_string(&d)
			vc := d_u32(&d)
			if int(vc) > MAX_CODEC_ELEMS { d.ok = false }
			for k := 0; k < int(vc) && d.ok; k += 1 {
				val := d_value(&d)
				if d.ok { append(&p.values, val) }
			}
		}
	}

	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.tables, Table_State{})
		t := &s.tables[len(s.tables) - 1]
		t.name = d_string(&d)
		t.c1 = d_u8(&d)
		t.c2 = d_u8(&d)
		t.valtype = d_u8(&d)
		t.dflt = d_i64(&d)
		t.lo = d_i64(&d)
		t.hi = d_i64(&d)
		t.has_def = d_bool(&d)
		t.expr = d_value(&d)
	}

	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.globals, Global_State{})
		gg := &s.globals[len(s.globals) - 1]
		gg.key = d_string(&d)
		vc := d_u32(&d)
		if int(vc) > MAX_CODEC_ELEMS { d.ok = false }
		for k := 0; k < int(vc) && d.ok; k += 1 {
			val := d_value(&d)
			if d.ok { append(&gg.values, val) }
		}
	}

	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.materials, Material_Def_State{name = d_string(&d)})
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.advances, Advance_Def_State{name = d_string(&d)})
	}

	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.sides, Side_State{})
		side := &s.sides[len(s.sides) - 1]
		side.id = d_i32(&d)
		side.name = d_string(&d)
		side.leader = d_string(&d)
		side.finished = d_bool(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.players, Player_State{})
		p := &s.players[len(s.players) - 1]
		p.id = d_i32(&d)
		p.side_id = d_i32(&d)
		p.name = d_string(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.units, Unit_State{})
		u := &s.units[len(s.units) - 1]
		u.id = d_i32(&d)
		u.utype = d_i32(&d)
		u.side_id = d_i32(&d)
		u.x = d_i32(&d)
		u.y = d_i32(&d)
		u.z = d_i32(&d)
		u.hp = d_i32(&d)
		u.acp = d_i32(&d)
		u.transport_id = d_i32(&d)
		u.alive = d_bool(&d)
		u.name = d_string(&d)
		u.image_name = d_string(&d)
		u.number = d_i32(&d)
		u.cp = d_i32(&d)
		u.cxp = d_i32(&d)
		u.morale = d_i32(&d)
		u.tracking = d_i32(&d)
		u.point_value = d_i32(&d)
		u.appear = d_i32(&d)
		u.disappear = d_i32(&d)
		if d.ok {
			supply := d_i64_slice(&d)
			if d.ok {
				u.supply = make([dynamic]i64, 0, len(supply))
				for v in supply { append(&u.supply, v) }
				delete(supply)
			}
		}
		u.orig_side_id = d_i32(&d)
		u.actor_present = d_bool(&d)
		u.init_acp = d_i32(&d)
		u.actual_moves = d_i32(&d)
		u.next_action = d_action_state(&d)
		u.has_plan = d_bool(&d)
		u.plan = d_plan_state(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.doctrines, Doctrine_State{})
		doc := &s.doctrines[len(s.doctrines) - 1]
		doc.id = d_i32(&d)
		doc.name = d_string(&d)
		doc.resupply_percent = d_i32(&d)
		doc.rearm_percent = d_i32(&d)
		doc.repair_percent = d_i32(&d)
		doc.locked = d_bool(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.agreements, Agreement_State{})
		a := &s.agreements[len(s.agreements) - 1]
		a.id = d_i32(&d)
		a.name = d_string(&d)
		a.active = d_bool(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.scorekeepers, Scorekeeper_State{})
		sk := &s.scorekeepers[len(s.scorekeepers) - 1]
		sk.id = d_i32(&d)
		sk.title = d_string(&d)
		sk.keep_score = d_bool(&d)
		sk.initial = d_i64(&d)
		sk.triggered = d_bool(&d)
		sk.body = d_value(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.history, History_Event_State{})
		h := &s.history[len(s.history) - 1]
		h.startdate = d_i32(&d)
		h.enddate = d_i32(&d)
		h.typ = d_string(&d)
		h.observers_all = d_bool(&d)
		h.observers_mask = d_i64(&d)
		for j := 0; j < 4; j += 1 {
			h.data[j] = d_i32(&d)
		}
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		append(&s.past_units, Past_Unit_State{})
		p := &s.past_units[len(s.past_units) - 1]
		p.id = d_i32(&d)
		p.utype = d_i32(&d)
		p.x = d_i32(&d)
		p.y = d_i32(&d)
		p.z = d_i32(&d)
		p.side_id = d_i32(&d)
		p.name = d_string(&d)
		p.number = d_i32(&d)
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		c := d_command_state(&d)
		if d.ok { append(&s.commands, c) }
	}

	if !d.ok {
		state_destroy(&s)
		return s, codec_error("malformed state codec payload at byte %d", d.r.pos)
	}
	if d.r.pos != len(d.r.data) {
		state_destroy(&s)
		return s, codec_error("trailing bytes in state codec payload")
	}
	return s, ""
}
