package engine

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// Historical .xcq save importer. It accepts the full GDL state emitted by
// kernel/write.c (including generated definitions, tables, layers, sides,
// AI snapshots, views, units, history and names) and reconstructs the native
// initialized state without re-running synthesis or turn-start logic.

xcq_is_view_prop :: proc(name: string) -> bool {
	switch name {
	case "terrain-view", "terrain-view-dates", "aux-terrain-view",
		"material-view", "material-view-dates", "temperature-view",
		"temperature-view-dates", "cloud-view", "cloud-bottom-view",
		"cloud-height-view", "cloud-view-dates", "wind-view",
		"wind-view-dates", "unit-views":
		return true
	}
	return false
}

xcq_form_side_id :: proc(v: I_Val) -> (i32, bool) {
	if v.kind != .List || len(v.list) < 2 { return 0, false }
	if v.list[0].kind != .Sym || v.list[0].text != "side" { return 0, false }
	if n, ok := ival_as_num(v.list[1]); ok { return i32(n), true }
	return 0, false
}

xcq_is_view_form :: proc(v: I_Val) -> bool {
	if v.kind != .List || len(v.list) < 2 { return false }
	if v.list[0].kind != .Sym || v.list[0].text != "side" { return false }
	if _, ok := ival_as_num(v.list[1]); !ok { return false }
	if len(v.list) < 3 { return false }
	for j := 2; j < len(v.list); j += 1 {
		p := v.list[j]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { return false }
		if !xcq_is_view_prop(p.list[0].text) { return false }
	}
	return true
}

xcq_side_slot_by_id :: proc(st: ^Init_State, sid: i32) -> int {
	for s, i in st.sides {
		if s.id == sid { return i }
	}
	return -1
}

xcq_parse_ai_data :: proc(st: ^Init_State, si: int, raw: I_Val) {
	if si < 0 || si >= len(st.sides) || raw.kind != .List { return }
	s := &st.sides[si]
	clear(&s.ai_points0)
	clear(&s.ai_alpoints0)
	for old in s.ai_strengths0 { delete(old) }
	clear(&s.ai_strengths0)
	for old in s.ai_alstrengths0 { delete(old) }
	clear(&s.ai_alstrengths0)
	s.ai_has_state = false
	// ai-data carries one binding list named "mplayer", emitted historically as
	// (ai-data ("mplayer" (points0 ...) ...)). Accept one extra wrapper and the
	// direct binding-list shape for robustness.
	found := false
	if len(raw.list) > 0 {
		first := raw.list[0]
		if (first.kind == .Text || first.kind == .Sym) && first.text == "mplayer" {
			xcq_parse_ai_bindings(s, raw.list[1:])
			found = true
		}
	}
	if !found {
		for outer in raw.list {
			if outer.kind != .List || len(outer.list) == 0 { continue }
			first := outer.list[0]
			if first.kind == .List {
				xcq_parse_ai_bindings(s, outer.list[:])
				found = true
				break
			}
			if (first.kind == .Text || first.kind == .Sym) && first.text == "mplayer" {
				xcq_parse_ai_bindings(s, outer.list[1:])
				found = true
				break
			}
			if (first.kind == .Text || first.kind == .Sym) &&
				(first.text == "points0" || first.text == "alpoints0" ||
				 first.text == "strengths0" || first.text == "alstrengths0") {
				xcq_parse_ai_bindings(s, outer.list[:])
				found = true
				break
			}
		}
	}
	if found { s.ai_has_state = true }
}

xcq_parse_ai_bindings :: proc(s: ^I_Side, binds: []I_Val) {
	for b in binds {
		if b.kind != .List || len(b.list) < 1 || b.list[0].kind != .Sym { continue }
		key := b.list[0].text
		if key == "points0" {
			clear(&s.ai_points0)
			for it in b.list[1:] {
				if n, ok := ival_as_num(it); ok { append(&s.ai_points0, i32(n)) }
			}
		} else if key == "alpoints0" {
			clear(&s.ai_alpoints0)
			for it in b.list[1:] {
				if n, ok := ival_as_num(it); ok { append(&s.ai_alpoints0, i32(n)) }
			}
		} else if key == "strengths0" || key == "alstrengths0" {
			maxsid := -1
			for pair in b.list[1:] {
				if pair.kind != .List || len(pair.list) < 2 { continue }
				if n, ok := ival_as_num(pair.list[0]); ok && int(n) > maxsid { maxsid = int(n) }
			}
			if maxsid < 0 { continue }
			if key == "strengths0" {
				for old in s.ai_strengths0 { delete(old) }
				clear(&s.ai_strengths0)
				for _i := 0; _i <= maxsid; _i += 1 { append(&s.ai_strengths0, make([dynamic]i32)) }
			} else {
				for old in s.ai_alstrengths0 { delete(old) }
				clear(&s.ai_alstrengths0)
				for _i := 0; _i <= maxsid; _i += 1 { append(&s.ai_alstrengths0, make([dynamic]i32)) }
			}
			for pair in b.list[1:] {
				if pair.kind != .List || len(pair.list) < 2 { continue }
				sid, ok := ival_as_num(pair.list[0])
				if !ok { continue }
				if int(sid) < 0 { continue }
				vals := pair.list[1]
				if vals.kind != .List {
					// Allow one level cdr.
					if n, nok := ival_as_num(vals); nok {
						if key == "strengths0" {
							row := &s.ai_strengths0[int(sid)]
							clear(row)
							append(row, i32(n))
						} else {
							row := &s.ai_alstrengths0[int(sid)]
							clear(row)
							append(row, i32(n))
						}
					}
					continue
				}
				if key == "strengths0" {
					row := &s.ai_strengths0[int(sid)]
					clear(row)
					for it in vals.list {
						if n, nok := ival_as_num(it); nok { append(row, i32(n)) }
					}
				} else {
					row := &s.ai_alstrengths0[int(sid)]
					clear(row)
					for it in vals.list {
						if n, nok := ival_as_num(it); nok { append(row, i32(n)) }
					}
				}
			}
		}
	}
}

xcq_apply_side_stats :: proc(st: ^Init_State, si: int, prop: string, p: I_Val) {
	if si < 0 || si >= len(st.sides) || len(p.list) < 2 { return }
	nu := len(st.units_def.rows)
	if prop == "attack-stats" || prop == "hit-stats" {
		rows: ^[dynamic][dynamic]i32
		if prop == "attack-stats" { rows = &st.sides[si].atkstats }
		else { rows = &st.sides[si].hitstats }
		clear(rows)
		for old in rows^ { delete(old) }
		clear(rows)
		for _i := 0; _i < nu; _i += 1 { append(rows, make([dynamic]i32)) }
		for item in p.list[1:] {
			if item.kind != .List || len(item.list) < 2 { continue }
			ut, uok := ival_as_num(item.list[0])
			if !uok || int(ut) < 0 || int(ut) >= nu { continue }
			row := &rows^[int(ut)]
			clear(row)
			for it in item.list[1:] {
				if n, ok := ival_as_num(it); ok { append(row, i32(n)) }
			}
		}
	}
}

xcq_apply_side_extras :: proc(st: ^Init_State, si: int, form: I_Val) {
	if si < 0 || si >= len(st.sides) || form.kind != .List { return }
	start := 2
	if form.list[0].kind == .Sym && form.list[0].text == "independent-units" { start = 1 }
	for j := start; j < len(form.list); j += 1 {
		p := form.list[j]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		key := p.list[0].text
		if key == "ai-data" && len(p.list) > 1 {
			xcq_parse_ai_data(st, si, p.list[1])
		} else if key == "attack-stats" || key == "hit-stats" {
			xcq_apply_side_stats(st, si, key, p)
		}
	}
}

xcq_eval_type_id :: proc(st: ^Init_State, v: I_Val, kind: gdl.Type_Kind) -> int {
	ev := init_eval_val(st, v)
	defer ival_destroy(&ev)
	if ev.kind == .Type && ev.type_kind == kind { return int(ev.type_id) }
	if n, ok := ival_as_num(ev); ok { return int(n) }
	return -1
}

xcq_read_rle_into :: proc(
	st: ^Init_State,
	si: int,
	prop: string,
	args: []I_Val,
	implicit_aux: int,
	implicit_mat: int,
) {
	n := i_cell_count(st)
	if n <= 0 || si < 0 || si >= len(st.sides) { return }
	s := &st.sides[si]
	switch prop {
	case "terrain-view":
		s.terrview_alloc = true
		delete(s.terrain_view_vals)
		s.terrain_view_vals = make([dynamic]i16, n)
		i_read_rle(st, args, 4, 0, si)
	case "terrain-view-dates":
		s.terrview_date_alloc = true
		delete(s.terrain_view_dates)
		s.terrain_view_dates = make([dynamic]i16, n)
		i_read_rle(st, args, 14, 0, si)
	case "aux-terrain-view":
		if len(args) == 0 { return }
		t := -1
		explicit := false
		if args[0].kind != .Text {
			t = xcq_eval_type_id(st, args[0], .Terrain)
			if t >= 0 && t < len(st.terrain.rows) { explicit = true }
		}
		if !explicit {
			t = implicit_aux
			if t < 0 || t >= len(st.terrain.rows) { return }
		}
		if len(s.auxterrview) < len(st.terrain.rows) {
			delete(s.auxterrview)
			s.auxterrview = make([dynamic][dynamic]i16, len(st.terrain.rows))
		}
		if len(s.auxterrview[t]) == 0 { s.auxterrview[t] = make([dynamic]i16, n) }
		i_read_rle(st, args[1:] if explicit else args, 15, i32(t), si)
	case "material-view", "material-view-dates":
		if len(args) == 0 { return }
		m := -1
		explicit := false
		if args[0].kind != .Text {
			m = xcq_eval_type_id(st, args[0], .Material)
			if m >= 0 && m < len(st.materials.rows) { explicit = true }
		}
		if !explicit {
			m = implicit_mat
			if m < 0 || m >= len(st.materials.rows) { return }
		}
		nm := len(st.materials.rows)
		if len(s.materialview) != nm { delete(s.materialview); s.materialview = make([dynamic][dynamic]i16, nm) }
		if len(s.materialview_dates) != nm { delete(s.materialview_dates); s.materialview_dates = make([dynamic][dynamic]i16, nm) }
		if prop == "material-view" {
			if len(s.materialview[m]) == 0 { s.materialview[m] = make([dynamic]i16, n) }
			i_read_rle(st, args[1:] if explicit else args, 16, 0, si, m)
		} else {
			if len(s.materialview_dates[m]) == 0 { s.materialview_dates[m] = make([dynamic]i16, n) }
			i_read_rle(st, args[1:] if explicit else args, 17, 0, si, m)
		}
	case "temperature-view":
		if len(s.tempview) == 0 { s.tempview = make([dynamic]i16, n) }
		i_read_rle(st, args, 18, 0, si)
	case "temperature-view-dates":
		if len(s.tempview_date) == 0 { s.tempview_date = make([dynamic]i16, n) }
		i_read_rle(st, args, 19, 0, si)
	case "cloud-view":
		if len(s.cloudview) == 0 { s.cloudview = make([dynamic]i16, n) }
		i_read_rle(st, args, 20, 0, si)
	case "cloud-bottom-view":
		if len(s.cloudbottomview) == 0 { s.cloudbottomview = make([dynamic]i16, n) }
		i_read_rle(st, args, 21, 0, si)
	case "cloud-height-view":
		if len(s.cloudheightview) == 0 { s.cloudheightview = make([dynamic]i16, n) }
		i_read_rle(st, args, 22, 0, si)
	case "cloud-view-dates":
		if len(s.cloudview_date) == 0 { s.cloudview_date = make([dynamic]i16, n) }
		i_read_rle(st, args, 23, 0, si)
	case "wind-view":
		if len(s.windview) == 0 { s.windview = make([dynamic]i16, n) }
		i_read_rle(st, args, 24, 0, si)
	case "wind-view-dates":
		if len(s.windview_date) == 0 { s.windview_date = make([dynamic]i16, n) }
		i_read_rle(st, args, 25, 0, si)
	}
	s.view_initialized = true
}

xcq_decode_uview_token_null :: proc(v: I_Val) -> bool {
	if v.kind == .List && len(v.list) == 1 {
		if v.list[0].kind == .Sym && v.list[0].text == "null" { return true }
		if v.list[0].kind == .Text && v.list[0].text == "null" { return true }
	}
	if v.kind == .Sym && v.text == "null" { return true }
	return false
}

xcq_apply_unit_views :: proc(st: ^Init_State, si: int, p: I_Val) {
	if si < 0 || si >= len(st.sides) || len(p.list) < 2 { return }
	s := &st.sides[si]
	for &old in s.unit_views {
		if len(old.name) > 0 { delete(old.name) }
		if len(old.image_name) > 0 { delete(old.image_name) }
	}
	clear(&s.unit_views)
	for entry in p.list[1:] {
		if entry.kind != .List || len(entry.list) < 8 { continue }
		tname := ""
		if entry.list[0].kind == .Sym || entry.list[0].kind == .Text { tname = entry.list[0].text }
		ut := init_utype_from_name(st, tname)
		if ut < 0 {
			if entry.list[0].kind == .Sym { ut = init_utype_from_symbol(st, entry.list[0].text) }
		}
		if ut < 0 { continue }
		n := len(entry.list)
		if n < 8 { continue }
		siden: i32 = 0
		if nv, ok := ival_as_num(entry.list[1]); ok { siden = i32(nv) }
		// Optional trailing image token if the last element is non-numeric.
		has_image := false
		image := ""
		if n > 2 && entry.list[n - 1].kind != .Int && entry.list[n - 1].kind != .Fixed {
			last := entry.list[n - 1]
			has_image = true
			if xcq_decode_uview_token_null(last) {
				image = ""
			} else if last.kind == .Text || last.kind == .Sym {
				image = last.text
			}
			n -= 1
		}
		// Locate the six trailing numeric view fields.
		num_start := n
		count := 0
		for num_start > 2 && count < 6 {
			k := entry.list[num_start - 1]
			if k.kind == .Int || k.kind == .Fixed {
				num_start -= 1
				count += 1
			} else {
				break
			}
		}
		if count != 6 { continue }
		parts := make([dynamic]string)
		defer delete(parts)
		for k := 2; k < num_start; k += 1 {
			if xcq_decode_uview_token_null(entry.list[k]) {
				continue
			}
			if entry.list[k].kind == .Text || entry.list[k].kind == .Sym {
				append(&parts, entry.list[k].text)
			}
		}
		name := strings.join(parts[:], " ")
		nums: [6]i32
		for k := 0; k < 6; k += 1 {
			v: i64 = 0
			if nv, ok := ival_as_num(entry.list[num_start + k]); ok { v = nv }
			nums[k] = i32(v)
		}
		_ = has_image
		append(&s.unit_views, I_UView{
			alive = true,
			utype = i32(ut),
			siden = siden,
			name = name,
			image_name = strings.clone(image),
			size = nums[0], x = nums[1], y = nums[2],
			complete = nums[3], date = nums[4], uid = nums[5],
			transport = -1, nextinhash = -1, nexthere = -1, occupant = -1,
		})
	}
	s.unit_views_alloc = true
	s.unit_view_restored = true
}

xcq_rebuild_unit_view_links :: proc(st: ^Init_State, si: int) {
	if si < 0 || si >= len(st.sides) { return }
	s := &st.sides[si]
	if !s.unit_views_alloc { return }
	// Find transport view by matching unit ids within the same side view.
	for &v in s.unit_views {
		v.transport = -1
		v.nextinhash = -1
		v.nexthere = -1
		v.occupant = -1
	}
	side_id := s.id
	for &v, vi in s.unit_views {
		// Find the actual unit with this view id (prefer same-side live unit)
		uslot := -1
		for u, ui in st.units {
			if !u.used || !u.alive { continue }
			if u.id != v.uid { continue }
			suid := st.sides[int(u.side)].id if int(u.side) >= 0 && int(u.side) < len(st.sides) else 0
			if suid == side_id { uslot = ui; break }
			if uslot < 0 { uslot = ui }
		}
		if uslot < 0 { continue }
		u := &st.units[uslot]
		if int(u.transport_id) < 0 { continue }
		tr_slot := int(u.transport_id)
		if tr_slot < 0 || tr_slot >= len(st.units) { continue }
		tr_id := st.units[tr_slot].id
		for v2, v2i in s.unit_views {
			if v2.uid == tr_id && v2.utype == st.units[tr_slot].utype {
				v.transport = v2i
				break
			}
		}
	}
	delete(s.uv_hash)
	s.uv_hash = make([dynamic]int, VIEW_HASH_SIZE)
	for i := 0; i < VIEW_HASH_SIZE; i += 1 { s.uv_hash[i] = -1 }
	for v, vi in s.unit_views {
		if v.transport < 0 {
			i_uv_add_top_raw(st, si, vi, v.x, v.y)
		}
	}
	for v, vi in s.unit_views {
		if v.transport >= 0 && v.transport < len(s.unit_views) {
			i_uv_add_occupant_raw(st, si, vi, v.transport)
		}
	}
}

xcq_parse_value_token :: proc(text: string) -> (I_Val, bool) {
	if len(text) == 0 { return ival_nil(), false }
	parsed := gdl.parse_source("xcq-token", text)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 || len(parsed.exprs) != 1 { return ival_nil(), false }
	v := ival_from_expr(parsed.exprs[0])
	if v.kind == .List || v.kind == .Nil {
		ival_destroy(&v)
		return ival_nil(), false
	}
	return v, true
}

xcq_type_char_for_kind_char :: proc(c: u8) -> gdl.Type_Kind {
	switch c {
	case 'U': return .Unit
	case 'M': return .Material
	case 'T': return .Terrain
	case 'A': return .Advance
	}
	return .Unit
}

xcq_star_for_kind_char :: proc(c: u8) -> string {
	switch c {
	case 'U': return "u*"
	case 'M': return "m*"
	case 'T': return "t*"
	case 'A': return "a*"
	}
	return "u*"
}

xcq_split_type_value :: proc(st: ^Init_State, tok: string, c: u8) -> (I_Val, I_Val, bool) {
	// Wildcard prefix such as u*100 or m*-1.
	star := xcq_star_for_kind_char(c)
	if len(tok) > len(star) && strings.has_prefix(tok, star) {
		v, ok := xcq_parse_value_token(tok[len(star):])
		if ok {
			idx, _ := init_lazy_bind(st, star)
			return idx, v, true
		}
	}
	kind := xcq_type_char_for_kind_char(c)
	rows: ^I_Type_Set
	switch kind {
	case .Unit: rows = &st.units_def
	case .Material: rows = &st.materials
	case .Terrain: rows = &st.terrain
	case .Advance: rows = &st.advances
	}
	best_len := 0
	best_id := -1
	best_val := I_Val{}
	for r, i in rows.rows {
		if len(r.name) == 0 || len(tok) <= len(r.name) { continue }
		if !strings.has_prefix(tok, r.name) { continue }
		if len(r.name) < best_len { continue }
		v, ok := xcq_parse_value_token(tok[len(r.name):])
		if !ok { continue }
		if len(r.name) > best_len {
			if best_id >= 0 { ival_destroy(&best_val) }
			best_len = len(r.name)
			best_id = i
			best_val = v
		} else {
			ival_destroy(&v)
		}
	}
	if best_id >= 0 {
		return ival_type(kind, i32(best_id)), best_val, true
	}
	return ival_nil(), ival_nil(), false
}

xcq_split_concatenated_values :: proc(token: I_Val, expected: int) -> (I_Val, bool) {
	if expected <= 1 { return ival_nil(), false }
	raw := ""
	if token.kind == .Int { raw = fmt.tprintf("%d", token.int) }
	else if token.kind == .Sym || token.kind == .Text { raw = token.text }
	else { return ival_nil(), false }
	if len(raw) == 0 { return ival_nil(), false }
	out := ival_list()
	if len(raw) == expected {
		for i := 0; i < expected; i += 1 {
			if raw[i] < '0' || raw[i] > '9' {
				ival_destroy(&out)
				return ival_nil(), false
			}
			append(&out.list, ival_int(i64(raw[i] - '0')))
		}
		return out, true
	}
	// Best-effort split for historical compressed column lists: split from the
	// left into non-negative integers, preferring the largest chunk that keeps
	// enough digits for the remaining values.
	pos := 0
	for i := 0; i < expected; i += 1 {
		remaining := expected - i - 1
		if pos >= len(raw) {
			append(&out.list, ival_int(0))
			continue
		}
		// Leave at least one digit for each remaining value.
		max_len := len(raw) - pos - remaining
		if max_len < 1 { max_len = 1 }
		// For the last value consume the remainder; otherwise consume zeros one
		// at a time and non-zero runs up to two digits.
		take := 1
		if remaining == 0 {
			take = len(raw) - pos
		} else if raw[pos] == '0' {
			take = 1
		} else if max_len >= 2 && pos + 1 < len(raw) && raw[pos + 1] == '0' {
			take = 2
		} else {
			take = 1
		}
		if pos + take > len(raw) { take = len(raw) - pos }
		chunk := raw[pos:pos + take]
		pos += take
		v, ok := xcq_parse_value_token(chunk)
		if !ok {
			ival_destroy(&out)
			return ival_nil(), false
		}
		append(&out.list, v)
	}
	return out, true
}

xcq_import_table_form :: proc(st: ^Init_State, form: I_Val) {
	if form.kind != .List || len(form.list) < 2 { return }
	name, ok := ival_as_text(form.list[1])
	if !ok { return }
	if strings.has_prefix(name, "zz-") { return }
	itable_ensure_from_defs(st, name)
	ti := itable_find(st, name)
	if ti < 0 { return }
	reset := true
	body_start := 2
	if len(form.list) > 2 && form.list[2].kind == .Sym && form.list[2].text == "add" {
		reset = false
		body_start = 3
	}
	if reset { itable_reset(st, name) }
	ti = itable_find(st, name)
	if ti < 0 { return }
	t := &st.tables[ti]
	c1 := t.c1; c2 := t.c2; lo := t.lo; hi := t.hi
	for ci := body_start; ci < len(form.list); ci += 1 {
		clause := form.list[ci]
		if clause.kind != .List { continue }
		if len(clause.list) < 2 { continue }
		i1_raw := clause.list[0]
		i2_raw: I_Val
		val_raw: I_Val
		if len(clause.list) == 2 {
			tok := clause.list[1]
			if tok.kind == .Sym || tok.kind == .Text {
				idx2, val2, ok2 := xcq_split_type_value(st, tok.text, c2)
				if !ok2 { continue }
				i2_raw = idx2
				val_raw = val2
			} else { continue }
		} else {
			i2_raw = clause.list[1]
			val_raw = clause.list[2]
		}
		i1 := init_eval_val(st, i1_raw)
		i2 := init_eval_val(st, i2_raw)
		// Normalize concatenated numeric lists from compressed column output.
		expected := 1
		if i1.kind == .List { expected = len(i1.list) }
		else if i2.kind == .List { expected = len(i2.list) }
		vals: I_Val
		if val_raw.kind == .List && expected > 1 &&
			!(len(val_raw.list) == expected) {
			if len(val_raw.list) == 1 {
				if split, sok := xcq_split_concatenated_values(val_raw.list[0], expected); sok {
					vals = split
				} else {
					vals = init_eval_val(st, val_raw)
				}
			} else {
				vals = init_eval_val(st, val_raw)
			}
		} else {
			vals = init_eval_val(st, val_raw)
		}
		init_table_clause(st, name, c1, c2, lo, hi, i1, i2, vals)
		ival_destroy(&i1)
		ival_destroy(&i2)
		ival_destroy(&vals)
	}
}

xcq_import_forms :: proc(forms: []I_Val) -> (Init_State, string) {
	st := init_state_new(0)
	view_forms := make([dynamic]I_Val)
	defer delete(view_forms)
	main_side_patch := make([dynamic]int) // side slots needing extras
	defer delete(main_side_patch)
	// First pass: all non-view forms in historical order.
	for fi in 0 ..< len(forms) {
		v := &forms[fi]
		if v.kind != .List || len(v.list) == 0 { continue }
		if xcq_is_view_form(v^) {
			append(&view_forms, ival_clone(v^))
			continue
		}
		head := ""
		if v.list[0].kind == .Sym { head = v.list[0].text }
		if head == "side" {
			sid, sok := xcq_form_side_id(v^)
			init_process_form(&st, v^)
			if sok {
				si := xcq_side_slot_by_id(&st, sid)
				if si >= 0 { xcq_apply_side_extras(&st, si, v^) }
			}
			continue
		}
		if head == "independent-units" {
			init_process_form(&st, v^)
			si := xcq_side_slot_by_id(&st, 0)
			if si >= 0 { xcq_apply_side_extras(&st, si, v^) }
			continue
		}
		if head == "evt" && len(v.list) > 2 &&
			(v.list[2].kind == .Sym || v.list[2].kind == .Text) &&
			v.list[2].text == "game-saved" {
			// Normalized historical save event; native saves do not retain it.
			continue
		}
		if head == "table" {
			xcq_import_table_form(&st, v^)
			continue
		}
		init_process_form(&st, v^)
	}
	// Ensure all side dynamic arrays exist and player links are consistent.
	init_side_ensure_lists_for_types(&st)
	for &pl in st.players { pl.side_id = -1 }
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.has_player && s.player_id >= 0 {
			pi := i_find_player_index(&st, s.player_id)
			if pi >= 0 { st.players[pi].side_id = s.id }
		}
	}
	// Object references, cell stacks, transport links and default actor/plan
	// state (same patch path used by initialization).
	i_patch_object_references(&st)
	// Feature centroids and world cache.
	i_compute_all_feature_centroids(&st)
	_ = i_landsea_regions_cached(&st)
	// Global scorekeeper/mask finalization, side advantage/doctrine defaults,
	// and numeric scores.
	i_calculate_globals(&st)
	for si := 0; si < len(st.sides); si += 1 {
		init_side_advantage(&st, si)
		i_init_doctrine(&st, si)
	}
	i_init_scores(&st)
	// Configure visibility simulation storage and read saved view layers.
	i_sim_compute_config(&st, &st.view_sim)
	i_sim_alloc_layers(&st, &st.view_sim, false)
	st.view_sim.active = true
	st.view_sim.suppress_see_cell = true
	for si := 0; si < len(st.sides); si += 1 {
		st.view_sim.side_has_view[si] = true
	}
	aux_next := make([]int, len(st.sides))
	mat_next := make([]int, len(st.sides))
	mat_last := make([]int, len(st.sides))
	defer delete(aux_next); defer delete(mat_next); defer delete(mat_last)
	for i := 0; i < len(st.sides); i += 1 { aux_next[i] = -1; mat_next[i] = -1; mat_last[i] = 0 }
	for vf in view_forms {
		sid, sok := xcq_form_side_id(vf)
		if !sok { continue }
		si := xcq_side_slot_by_id(&st, sid)
		if si < 0 { continue }
		for j := 2; j < len(vf.list); j += 1 {
			p := vf.list[j]
			if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
			key := p.list[0].text
			if key == "unit-views" {
				xcq_apply_unit_views(&st, si, p)
			} else if xcq_is_view_prop(key) {
				if key == "aux-terrain-view" {
					if aux_next[si] < 0 {
						for t := 0; t < len(st.terrain.rows); t += 1 {
							if !i_t_is_cell(&st, t) { aux_next[si] = t; break }
						}
					}
					xcq_read_rle_into(&st, si, key, p.list[1:], aux_next[si], mat_last[si])
					// Advance to next non-cell terrain for following implicit form.
					nt := len(st.terrain.rows)
					nxt := -1
					start := aux_next[si] + 1
					if start < 1 { start = 0 }
					for t := start; t < nt; t += 1 {
						if !i_t_is_cell(&st, t) { nxt = t; break }
					}
					aux_next[si] = nxt
				} else if key == "material-view" || key == "material-view-dates" {
					if mat_next[si] < 0 {
						for m := 0; m < len(st.materials.rows); m += 1 {
							if m < len(st.view_sim.any_material_views_by_m) &&
								st.view_sim.any_material_views_by_m[m] {
								mat_next[si] = m; break
							}
						}
					}
					mit := mat_next[si]
					if key == "material-view" {
						mat_last[si] = mit
						// Advance.
						nm := len(st.materials.rows)
						nxt := -1
						for m := mit + 1; m < nm; m += 1 {
							if m < len(st.view_sim.any_material_views_by_m) &&
								st.view_sim.any_material_views_by_m[m] { nxt = m; break }
						}
						mat_next[si] = nxt
						xcq_read_rle_into(&st, si, key, p.list[1:], aux_next[si], mit)
					} else {
						xcq_read_rle_into(&st, si, key, p.list[1:], aux_next[si], mat_last[si])
					}
				} else {
					xcq_read_rle_into(&st, si, key, p.list[1:], aux_next[si], mat_last[si])
				}
			}
		}
	}
	// Rebuild unit-view hash/occupant links after all units and views exist.
	for si := 0; si < len(st.sides); si += 1 {
		xcq_rebuild_unit_view_links(&st, si)
	}
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if side_idx := si; side_idx < len(st.view_sim.terrain_known) {
			for i := 0; i < len(st.view_sim.terrain_known[side_idx]); i += 1 {
				if i < len(s.terrain_view_vals) {
					st.view_sim.terrain_known[side_idx][i] = s.terrain_view_vals[i] != 0
				}
			}
		}
		st.view_sim.terrview_null[si] = !s.terrview_alloc
	}
	// Compute coverage without mutating saved views.
	for si := 0; si < len(st.sides); si += 1 {
		i_sim_calc_coverage(&st, &st.view_sim, si)
	}
	st.view_sim.suppress_see_cell = false
	st.view_sim.suppress_see_wakeup = false
	st.gameinited = true
	st.beforestart = false
	st.history_started = len(st.hist_events) > 0
	// Recreate local AI runtime state for AI-controlled sides if the save
	// carries an mplayer snapshot or AI player type.
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].ai != nil { continue }
		pl := ai_side_player(&st, si)
		if pl != nil && (pl.aitypename == "mplayer" || pl.aitypename == "ai") {
			if pl.aitypename == "ai" {
				delete(pl.aitypename)
				pl.aitypename = strings.clone("mplayer")
			}
			ai_mplayer_init_side(&st, si)
		}
	}
	for &vf in view_forms { ival_destroy(&vf) }
	return st, ""
}

xcq_import_text :: proc(text: string) -> (Init_State, string) {
	parsed := gdl.parse_source("xcq-save", text)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		return {}, fmt.tprintf("xcq parse error at line %d: %s", d.span.line, d.message)
	}
	forms := make([dynamic]I_Val, 0, len(parsed.exprs))
	defer {
		for &f in forms { ival_destroy(&f) }
		delete(forms)
	}
	for e in parsed.exprs {
		append(&forms, ival_from_expr(e))
	}
	return xcq_import_forms(forms[:])
}

xcq_import_file :: proc(path, root: string) -> (Init_State, string) {
	resolved, err := save_resolve_path(path, root)
	if err != "" { return {}, err }
	data, rerr := os.read_entire_file(resolved, context.allocator)
	delete(resolved)
	if rerr != nil { return {}, fmt.tprintf("cannot read xcq save: %s", os.error_string(rerr)) }
	defer delete(data)
	if len(data) > SAVE_MAX_FILE_BYTES { return {}, "xcq save exceeds size limit" }
	return xcq_import_text(string(data))
}

runtime_import_xcq_file :: proc(path, root: string) -> (Runtime, string) {
	rt := Runtime{}
	st, err := xcq_import_file(path, root)
	if err != "" { return rt, err }
	rt.st = st
	runtime_init_unit_priorities(&rt)
	runtime_compose_actionvectors(&rt, true)
	return rt, ""
}
