package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Historical .xcq GDL exporter. It emits an uncompressed, space-separated
// snapshot with the same forms accepted by kernel/read.c and test-save.sh,
// avoiding the historical writer's concatenated-digit compression ambiguity
// while preserving every state field the importer consumes. The only
// intentional normalizations are omission of transient run/elapsed fields,
// omission of the synthetic game-saved event, and omission of design-time
// metadata that the historical writer itself does not save.

xcq_type_name :: proc(st: ^Init_State, kind: gdl.Type_Kind, id: int) -> string {
	rows: ^I_Type_Set
	switch kind {
	case .Unit: rows = &st.units_def
	case .Material: rows = &st.materials
	case .Terrain: rows = &st.terrain
	case .Advance: rows = &st.advances
	}
	if id < 0 || id >= len(rows.rows) { return "?" }
	return rows.rows[id].name
}

xcq_type_name_char :: proc(st: ^Init_State, c: u8, id: int) -> string {
	switch c {
	case 'U': return xcq_type_name(st, .Unit, id)
	case 'M': return xcq_type_name(st, .Material, id)
	case 'T': return xcq_type_name(st, .Terrain, id)
	case 'A': return xcq_type_name(st, .Advance, id)
	}
	return "?"
}

xcq_w_ival :: proc(b: ^strings.Builder, st: ^Init_State, v: I_Val) {
	switch v.kind {
	case .Nil:
		strings.write_string(b, "nil")
	case .Int:
		fmt.sbprintf(b, "%d", v.int)
	case .Fixed:
		n := v.int
		if n < 0 {
			strings.write_byte(b, '-')
			n = -n
		}
		strings.write_i64(b, n / 100)
		strings.write_byte(b, '.')
		frac := n % 100
		if frac < 10 { strings.write_byte(b, '0') }
		strings.write_i64(b, frac)
	case .Roll:
		d := v.roll
		if d.negative { strings.write_byte(b, '-') }
		fmt.sbprintf(b, "%dd%d", d.count, d.sides)
		if d.offset > 0 { fmt.sbprintf(b, "+%d", d.offset) }
		else if d.offset < 0 { fmt.sbprintf(b, "%d", d.offset) }
	case .Text:
		gdl.write_escaped_string(b, v.text)
	case .Sym, .Namer:
		gdl.write_symbol(b, v.text)
	case .Type:
		name := xcq_type_name(st, v.type_kind, int(v.type_id))
		if name == "?" {
			prefix := "u"
			switch v.type_kind {
			case .Material: prefix = "m"
			case .Terrain: prefix = "t"
			case .Advance: prefix = "a"
			case .Unit:
			}
			fmt.sbprintf(b, "%s#%d", prefix, v.type_id)
		} else {
			gdl.write_symbol(b, name)
		}
	case .List:
		strings.write_byte(b, '(')
		for it, i in v.list {
			if i > 0 { strings.write_byte(b, ' ') }
			xcq_w_ival(b, st, it)
		}
		strings.write_byte(b, ')')
	}
}

xcq_w_rows_i64 :: proc(b: ^strings.Builder, vals: []i64, w, h: int) {
	// Historical layers are written top row down. Numeric comma-separated
	// cells are accepted by both the kernel reader and the native parser.
	for y := h - 1; y >= 0; y -= 1 {
		strings.write_string(b, "    \"")
		for x := 0; x < w; x += 1 {
			idx := y * w + x
			v: i64 = 0
			if idx >= 0 && idx < len(vals) { v = vals[idx] }
			fmt.sbprintf(b, "%d,", v)
		}
		strings.write_string(b, "\"\n")
	}
}

xcq_w_rows_i16 :: proc(b: ^strings.Builder, vals: []i16, w, h: int) {
	tmp := make([]i64, w * h)
	defer delete(tmp)
	for i := 0; i < len(tmp) && i < len(vals); i += 1 { tmp[i] = i64(vals[i]) }
	xcq_w_rows_i64(b, tmp, w, h)
}

xcq_w_rows_i8 :: proc(b: ^strings.Builder, vals: []i8, w, h: int) {
	tmp := make([]i64, w * h)
	defer delete(tmp)
	for i := 0; i < len(tmp) && i < len(vals); i += 1 { tmp[i] = i64(vals[i]) }
	xcq_w_rows_i64(b, tmp, w, h)
}

xcq_export_one_type_set :: proc(
	b: ^strings.Builder,
	st: ^Init_State,
	ts: ^I_Type_Set,
	form: string,
) {
	nrows := len(ts.rows)
	for ri := 0; ri < nrows; ri += 1 {
		strings.write_byte(b, '(')
		strings.write_string(b, form)
		strings.write_byte(b, ' ')
		gdl.write_symbol(b, ts.rows[ri].name)
		strings.write_string(b, "\n")
		for &p in ts.ints {
			if len(p.name) >= 3 && strings.has_prefix(p.name, "zz-") { continue }
			if ri >= len(p.values) { continue }
			v := p.values[ri]
			if v == p.dflt { continue }
			fmt.sbprintf(b, "  (%s %d)\n", p.name, v)
		}
		for &p in ts.strs {
			if len(p.name) >= 3 && strings.has_prefix(p.name, "zz-") { continue }
			if ri >= len(p.values) { continue }
			v := p.values[ri]
			if v == p.dflt { continue }
			strings.write_string(b, "  (")
			strings.write_string(b, p.name)
			strings.write_byte(b, ' ')
			gdl.write_escaped_string(b, v)
			strings.write_string(b, ")\n")
		}
		for &p in ts.lisps {
			if len(p.name) >= 3 && strings.has_prefix(p.name, "zz-") { continue }
			if ri >= len(p.values) { continue }
			if ival_is_nil(p.values[ri]) { continue }
			strings.write_string(b, "  (")
			strings.write_string(b, p.name)
			strings.write_byte(b, ' ')
			xcq_w_ival(b, st, p.values[ri])
			strings.write_string(b, ")\n")
		}
		strings.write_string(b, " )\n")
	}
	strings.write_byte(b, '\n')
}

xcq_export_types :: proc(b: ^strings.Builder, st: ^Init_State) {
	xcq_export_one_type_set(b, st, &st.units_def, "unit-type")
	xcq_export_one_type_set(b, st, &st.materials, "material-type")
	xcq_export_one_type_set(b, st, &st.terrain, "terrain-type")
	xcq_export_one_type_set(b, st, &st.advances, "advance-type")
}

xcq_export_tables :: proc(b: ^strings.Builder, st: ^Init_State) {
	for &t in st.tables {
		if strings.has_prefix(t.name, "zz-") { continue }
		keys := make([dynamic]u64)
		defer delete(keys)
		seen := make(map[u64]bool)
		defer delete(seen)
		for k in t.vals {
			if !seen[k] {
				seen[k] = true
				append(&keys, k)
			}
		}
		for k in t.values {
			if !seen[k] {
				seen[k] = true
				append(&keys, k)
			}
		}
		save_u64_list(keys)
		clauses := 0
		for k in keys {
			num := t.dflt
			if v, ok := t.values[k]; ok { num = v }
			raw, has_raw := t.vals[k]
			interesting := num != t.dflt
			if has_raw {
				if raw.kind == .Roll || (raw.kind != .Int && raw.kind != .Fixed &&
					raw.kind != .Nil) {
					interesting = true
				}
			}
			if interesting { clauses += 1 }
		}
		if clauses == 0 { continue }
		fmt.sbprintf(b, "(table %s ;%d\n", t.name, t.dflt)
		for k in keys {
			num := t.dflt
			if v, ok := t.values[k]; ok { num = v }
			raw, has_raw := t.vals[k]
			interesting := num != t.dflt
			if has_raw {
				if raw.kind == .Roll || (raw.kind != .Int && raw.kind != .Fixed &&
					raw.kind != .Nil) {
					interesting = true
				}
			}
			if !interesting { continue }
			a := int(u32(k >> 32))
			bb := int(u32(k & 0xffffffff))
			strings.write_string(b, "  (")
			gdl.write_symbol(b, xcq_type_name_char(st, t.c1, a))
			strings.write_byte(b, ' ')
			gdl.write_symbol(b, xcq_type_name_char(st, t.c2, bb))
			strings.write_byte(b, ' ')
			if has_raw && raw.kind == .Roll {
				xcq_w_ival(b, st, raw)
			} else {
				fmt.sbprintf(b, "%d", num)
			}
			strings.write_string(b, ")\n")
		}
		strings.write_string(b, "  )\n")
	}
}

xcq_export_globals :: proc(b: ^strings.Builder, st: ^Init_State) {
	for row in gdl.GLOBAL_INT_DEFAULTS {
		if v, ok := st.globals.ints[row.name]; ok {
			fmt.sbprintf(b, "(set %s %d)\n", row.name, v)
		}
	}
	for row in gdl.GLOBAL_STR_DEFAULTS {
		if v, ok := st.globals.strs[row.name]; ok {
			strings.write_string(b, "(set ")
			strings.write_string(b, row.name)
			strings.write_byte(b, ' ')
			gdl.write_escaped_string(b, v)
			strings.write_string(b, ")\n")
		}
	}
	for name in gdl.GLOBAL_LISP_PROPS {
		if v, ok := st.globals.lisps[name]; ok {
			strings.write_string(b, "(set ")
			strings.write_string(b, name)
			strings.write_string(b, " '")
			xcq_w_ival(b, st, v)
			strings.write_string(b, ")\n")
		}
	}
}

xcq_export_scorekeepers :: proc(b: ^strings.Builder, st: ^Init_State) {
	for sk in st.scorekeepers {
		fmt.sbprintf(b, "(scorekeeper %d\n", sk.id)
		strings.write_string(b, "  (title ")
		gdl.write_escaped_string(b, sk.title)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (when ")
		xcq_w_ival(b, st, sk.when_val)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (applies-to ")
		xcq_w_ival(b, st, sk.who)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (known-to ")
		xcq_w_ival(b, st, sk.knownto)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (trigger ")
		xcq_w_ival(b, st, sk.trigger)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (do ")
		xcq_w_ival(b, st, sk.body)
		strings.write_string(b, ")\n")
		strings.write_string(b, "  (notes ")
		xcq_w_ival(b, st, sk.notes)
		strings.write_string(b, ")\n")
		fmt.sbprintf(b, "  (triggered %d)\n", 1 if sk.triggered else 0)
		fmt.sbprintf(b, "  (keep-score %d)\n", 1 if sk.keepscore else 0)
		fmt.sbprintf(b, "  (initial-score %d)\n", sk.initial)
		strings.write_string(b, "  )\n")
	}
}

xcq_export_world_area :: proc(b: ^strings.Builder, st: ^Init_State) {
	a := &st.area
	fmt.sbprintf(b, "(world %d (day-length %d) (year-length %d) (axial-tilt %d) (daylight-fraction %d) (twilight-fraction %d))\n",
		a.world_circumference, a.daylength, a.yearlength, a.axial_tilt,
		a.daylight_fraction, a.twilight_fraction)
	fmt.sbprintf(b, "(area %d %d", a.width, a.height)
	if a.latitude != 0 { fmt.sbprintf(b, " (latitude %d)", a.latitude) }
	if a.longitude != 0 { fmt.sbprintf(b, " (longitude %d)", a.longitude) }
	if a.projection != 0 { fmt.sbprintf(b, " (projection %d)", a.projection) }
	if a.cellwidth != 0 { fmt.sbprintf(b, " (cell-width %d)", a.cellwidth) }
	if a.sunx != a.width / 2 || a.suny != a.halfheight {
		fmt.sbprintf(b, " (sun %d %d)", a.sunx, a.suny)
	}
	if len(a.image_name) > 0 {
		strings.write_string(b, " (image-name ")
		gdl.write_escaped_string(b, a.image_name)
		strings.write_string(b, ")")
	}
	if !ival_is_nil(st.temp_year) {
		strings.write_string(b, " (temperature-year-cycle ")
		xcq_w_ival(b, st, st.temp_year)
		strings.write_string(b, ")")
	}
	strings.write_string(b, ")\n")
	w := int(a.width)
	h := int(a.height)
	if len(st.terrain_cells) > 0 {
		strings.write_string(b, "(area (terrain\n")
		xcq_w_rows_i8(b, st.terrain_cells[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	for ti := 0; ti < len(st.aux); ti += 1 {
		if len(st.aux[ti]) == 0 { continue }
		strings.write_string(b, "(area (aux-terrain ")
		gdl.write_symbol(b, xcq_type_name(st, .Terrain, ti))
		strings.write_byte(b, '\n')
		xcq_w_rows_i8(b, st.aux[ti][:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.features_def || len(st.features) > 0 {
		strings.write_string(b, "(area (features (")
		for f, fi in st.features {
			if fi > 0 { strings.write_byte(b, ' ') }
			fmt.sbprintf(b, "(%d ", f.id)
			gdl.write_escaped_string(b, f.feattype)
			strings.write_byte(b, ' ')
			gdl.write_escaped_string(b, f.name)
			strings.write_byte(b, ')')
		}
		strings.write_string(b, ")\n")
		xcq_w_rows_i16(b, st.feature_cells[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.elev_def || len(st.elevations) > 0 {
		strings.write_string(b, "(area (elevations")
		if st.minelev != 0 {
			fmt.sbprintf(b, " (xform 1 %d)", st.minelev)
		}
		strings.write_string(b, "\n")
		tmp := make([]i16, len(st.elevations))
		defer delete(tmp)
		for i := 0; i < len(tmp) && i < len(st.elevations); i += 1 {
			tmp[i] = st.elevations[i] - i16(st.minelev)
		}
		xcq_w_rows_i16(b, tmp, w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.people_def || len(st.people) > 0 {
		strings.write_string(b, "(area (people-sides\n")
		xcq_w_rows_i8(b, st.people[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.control_def || len(st.control) > 0 {
		strings.write_string(b, "(area (control-sides\n")
		xcq_w_rows_i8(b, st.control[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	for m := 0; m < len(st.material_cells); m += 1 {
		if len(st.material_cells[m]) == 0 { continue }
		strings.write_string(b, "(area (material ")
		gdl.write_symbol(b, xcq_type_name(st, .Material, m))
		strings.write_byte(b, '\n')
		xcq_w_rows_i64(b, st.material_cells[m][:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.temps_def || len(st.temperatures) > 0 {
		strings.write_string(b, "(area (temperatures\n")
		xcq_w_rows_i16(b, st.temperatures[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.clouds_def || len(st.clouds) > 0 {
		strings.write_string(b, "(area (clouds\n")
		xcq_w_rows_i16(b, st.clouds[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.cloud_bottoms_def || len(st.cloud_bottoms) > 0 {
		strings.write_string(b, "(area (cloud-bottoms\n")
		xcq_w_rows_i16(b, st.cloud_bottoms[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.cloud_heights_def || len(st.cloud_heights) > 0 {
		strings.write_string(b, "(area (cloud-heights\n")
		xcq_w_rows_i16(b, st.cloud_heights[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.winds_def || len(st.winds) > 0 {
		strings.write_string(b, "(area (winds\n")
		xcq_w_rows_i16(b, st.winds[:], w, h)
		strings.write_string(b, "  ))\n")
	}
	if st.users_def || len(st.users) > 0 {
		strings.write_string(b, "(area (user\n")
		xcq_w_rows_i16(b, st.users[:], w, h)
		strings.write_string(b, "  ))\n")
	}
}

xcq_export_doctrines :: proc(b: ^strings.Builder, st: ^Init_State) {
	for d in st.doctrines {
		strings.write_string(b, "(doctrine ")
		if len(d.name) > 0 { gdl.write_symbol(b, d.name) }
		else { fmt.sbprintf(b, "%d", d.id) }
		strings.write_byte(b, '\n')
		fmt.sbprintf(b, "  (resupply-percent %d)\n", d.resupply_percent)
		fmt.sbprintf(b, "  (rearm-percent %d)\n", d.rearm_percent)
		fmt.sbprintf(b, "  (repair-percent %d)\n", d.repair_percent)
		fmt.sbprintf(b, "  (locked %d)\n", d.locked)
		if len(d.construction_run) > 0 {
			strings.write_string(b, "  (construction-run")
			for v in d.construction_run { fmt.sbprintf(b, " %d", v) }
			strings.write_string(b, ")\n")
		}
		strings.write_string(b, "  )\n")
	}
}

xcq_export_players :: proc(b: ^strings.Builder, st: ^Init_State) {
	emitted := make(map[i32]bool)
	defer delete(emitted)
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if !s.has_player || s.player_id < 0 { continue }
		if emitted[s.player_id] { continue }
		pi := i_find_player_index(st, s.player_id)
		if pi < 0 { continue }
		emitted[s.player_id] = true
		pl := st.players[pi]
		fmt.sbprintf(b, "(player %d\n", pl.id)
		if len(pl.name) > 0 {
			strings.write_string(b, "  (name ")
			gdl.write_escaped_string(b, pl.name)
			strings.write_string(b, ")\n")
		}
		if len(pl.configname) > 0 {
			strings.write_string(b, "  (config-name ")
			gdl.write_escaped_string(b, pl.configname)
			strings.write_string(b, ")\n")
		}
		if len(pl.displayname) > 0 {
			strings.write_string(b, "  (display-name ")
			gdl.write_escaped_string(b, pl.displayname)
			strings.write_string(b, ")\n")
		}
		if len(pl.aitypename) > 0 {
			strings.write_string(b, "  (ai-type-name ")
			gdl.write_escaped_string(b, pl.aitypename)
			strings.write_string(b, ")\n")
		}
		if pl.advantage != 0 {
			fmt.sbprintf(b, "  (initial-advantage %d)\n", pl.advantage)
		}
		strings.write_string(b, "  )\n")
	}
}
