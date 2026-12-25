package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Development canonical full-state dump used to compare initialized state
// against historical oracle saves. Not part of gameplay; deterministic and
// restricted to already-owned state.

dump_escape :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '\\': strings.write_string(b, "\\\\")
		case '"': strings.write_string(b, "\\\"")
		case '\n': strings.write_string(b, "\\n")
		case '\r': strings.write_string(b, "\\r")
		case '\t': strings.write_string(b, "\\t")
		case: strings.write_byte(b, c)
		}
	}
	strings.write_byte(b, '"')
}

dump_ival :: proc(st: ^Init_State, b: ^strings.Builder, v: I_Val) {
	#partial switch v.kind {
	case .Nil:
		strings.write_string(b, "nil")
	case .Int, .Fixed, .Roll:
		fmt.sbprintf(b, "%d", v.int)
	case .Text:
		dump_escape(b, v.text)
	case .Sym, .Namer:
		strings.write_string(b, v.text)
	case .Type:
		name := fmt.tprintf("t%d", v.type_id)
		if v.type_kind == .Unit && int(v.type_id) < len(st.units_def.rows) {
			name = st.units_def.rows[v.type_id].name
		} else if v.type_kind == .Terrain && int(v.type_id) < len(st.terrain.rows) {
			name = st.terrain.rows[v.type_id].name
		} else if v.type_kind == .Material && int(v.type_id) < len(st.materials.rows) {
			name = st.materials.rows[v.type_id].name
		} else if v.type_kind == .Advance && int(v.type_id) < len(st.advances.rows) {
			name = st.advances.rows[v.type_id].name
		}
		strings.write_string(b, name)
	case .List:
		strings.write_byte(b, '(')
		for it, i in v.list {
			if i > 0 { strings.write_byte(b, ' ') }
			dump_ival(st, b, it)
		}
		strings.write_byte(b, ')')
	}
}

dump_hevt_name :: proc(t: i32) -> string {
	switch t {
	case 0: return "zz-undefined"
	case 1: return "zz-log-head"
	case 2: return "log-started"
	case 3: return "log-ended"
	case 4: return "game-started"
	case 5: return "game-saved"
	case 6: return "game-restarted"
	case 7: return "game-ended"
	case 8: return "side-joined"
	case 9: return "side-lost"
	case 10: return "side-withdrew"
	case 11: return "side-won"
	case 12: return "unit-created"
	case 13: return "unit-completed"
	case 14: return "unit-moved"
	case 15: return "unit-assaulted"
	case 16: return "unit-damaged"
	case 17: return "unit-captured"
	case 18: return "unit-acquired"
	case 19: return "unit-revolted"
	case 20: return "unit-surrendered"
	case 21: return "unit-killed"
	case 22: return "unit-wrecked"
	case 23: return "unit-died-in-accident"
	case 24: return "unit-wrecked-in-accident"
	case 25: return "unit-vanished"
	case 26: return "unit-garrisoned"
	case 27: return "unit-disbanded"
	case 28: return "unit-starved"
	case 29: return "unit-died-from-temperature"
	case 30: return "unit-died-from-attrition"
	case 31: return "unit-wrecked-from-attrition"
	case 32: return "unit-merged"
	case 33: return "unit-left-world"
	case 34: return "unit-type-changed"
	case 35: return "unit-name-changed"
	}
	return "unknown"
}

dump_side_value_list :: proc(b: ^strings.Builder, name: string, vals: []i32) {
	fmt.sbprintf(b, "side-list %s %d", name, len(vals))
	for v in vals { fmt.sbprintf(b, " %d", v) }
	strings.write_byte(b, '\n')
}

dump_side_i64_list :: proc(b: ^strings.Builder, name: string, vals: []i64) {
	fmt.sbprintf(b, "side-i64-list %s %d", name, len(vals))
	for v in vals { fmt.sbprintf(b, " %d", v) }
	strings.write_byte(b, '\n')
}

dump_side_layer :: proc(b: ^strings.Builder, kind: string, sid, param: i32, vals: []i16, w, h: int) {
	if len(vals) == 0 {
		fmt.sbprintf(b, "side-layer %s %d %d %d %d\n", kind, sid, param, w, h)
		return
	}
	fmt.sbprintf(b, "side-layer %s %d %d %d %d\n", kind, sid, param, w, h)
	for y := h - 1; y >= 0; y -= 1 {
		for x := 0; x < w; x += 1 {
			if x > 0 { strings.write_byte(b, ' ') }
			v: i16 = 0
			if y * w + x < len(vals) { v = vals[y * w + x] }
			fmt.sbprintf(b, "%d", v)
		}
		strings.write_byte(b, '\n')
	}
}

dump_side_views :: proc(st: ^Init_State, b: ^strings.Builder, si: int) {
	if si < 0 || si >= len(st.sides) { return }
	s := &st.sides[si]
	if s.id == 0 { return }
	w := int(st.area.width)
	h := int(st.area.height)
	n := i_cell_count(st)
	if s.terrview_alloc {
		dump_side_layer(b, "terrain-view", s.id, 0, s.terrain_view_vals[:], w, h)
		if init_globals_get_int(st, "see-terrain-always") == 0 {
			if s.terrview_date_alloc {
				dump_side_layer(b, "terrain-view-dates", s.id, 0, s.terrain_view_dates[:], w, h)
			}
			if len(s.auxterrview) > 0 {
				for t := 0; t < len(st.terrain.rows); t += 1 {
					if i_t_is_cell(st, t) { continue }
					if t < len(s.auxterrview) && len(s.auxterrview[t]) > 0 {
						dump_side_layer(b, "aux-terrain-view", s.id, i32(t), s.auxterrview[t][:], w, h)
					}
				}
			}
		}
	}
	if len(s.materialview) > 0 {
		for m := 0; m < len(st.materials.rows); m += 1 {
			if m < len(st.view_sim.any_material_views_by_m) && st.view_sim.any_material_views_by_m[m] {
				if m < len(s.materialview) && len(s.materialview[m]) > 0 {
					dump_side_layer(b, "material-view", s.id, i32(m), s.materialview[m][:], w, h)
				}
				if m < len(s.materialview_dates) && len(s.materialview_dates[m]) > 0 {
					dump_side_layer(b, "material-view-dates", s.id, i32(m), s.materialview_dates[m][:], w, h)
				}
			}
		}
	}
	if init_globals_get_int(st, "see-all") == 0 && s.unit_views_alloc {
		fmt.sbprintf(b, "side-unit-views %d\n", s.id)
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				uv := i_uv_first_at(st, si, x, y)
				for uv >= 0 {
					v := &s.unit_views[uv]
					tname := "?"
					if int(v.utype) >= 0 && int(v.utype) < len(st.units_def.rows) {
						tname = st.units_def.rows[v.utype].name
					}
					fmt.sbprintf(b, "side-unit-view %d ", s.id)
					dump_escape(b, tname)
					fmt.sbprintf(b, " %d %d %d %d %d %d %d ",
						v.siden, v.size, v.x, v.y, v.complete, v.date, v.uid)
					dump_escape(b, v.name)
					strings.write_byte(b, ' ')
					dump_escape(b, v.image_name)
					strings.write_byte(b, '\n')
					uv = i_uv_traversal_next(st, si, uv, x, y)
				}
			}
		}
	}
	if init_globals_get_int(st, "see-weather-always") == 0 {
		if len(s.tempview) > 0 {
			dump_side_layer(b, "temperature-view", s.id, 0, s.tempview[:], w, h)
			dump_side_layer(b, "temperature-view-dates", s.id, 0, s.tempview_date[:], w, h)
		}
		if len(s.cloudview) > 0 {
			dump_side_layer(b, "cloud-view", s.id, 0, s.cloudview[:], w, h)
			dump_side_layer(b, "cloud-bottom-view", s.id, 0, s.cloudbottomview[:], w, h)
			dump_side_layer(b, "cloud-height-view", s.id, 0, s.cloudheightview[:], w, h)
			dump_side_layer(b, "cloud-view-dates", s.id, 0, s.cloudview_date[:], w, h)
		}
		if len(s.windview) > 0 {
			dump_side_layer(b, "wind-view", s.id, 0, s.windview[:], w, h)
			dump_side_layer(b, "wind-view-dates", s.id, 0, s.windview_date[:], w, h)
		}
	}
}

dump_full_state :: proc(st: ^Init_State) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	a := &st.area
	fmt.sbprintf(&b, "geometry %d %d xwrap=%v\n", a.width, a.height, a.xwrap)
	w := int(a.width)
	h := int(a.height)
	emit_layer :: proc(b: ^strings.Builder, kind: string, id: i32, vals: []i32, w, h: int) {
		fmt.sbprintf(b, "layer %s %d %d %d\n", kind, id, w, h)
		for y := h - 1; y >= 0; y -= 1 {
			for x := 0; x < w; x += 1 {
				if x > 0 { strings.write_byte(b, ' ') }
				fmt.sbprintf(b, "%d", vals[y * w + x])
			}
			strings.write_byte(b, '\n')
		}
	}
	{
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.terrain_cells { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "terrain", 0, vals, w, h)
	}
	for a_idx in 0 ..< len(st.aux) {
		if len(st.aux[a_idx]) == 0 { continue }
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.aux[a_idx] { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "aux", i32(a_idx), vals, w, h)
	}
	if len(st.elevations) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.elevations { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "elevations", 0, vals, w, h)
	}
	if len(st.people) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.people { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "people-sides", 0, vals, w, h)
	}
	if len(st.control) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.control { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "control-sides", 0, vals, w, h)
	}
	for m := 0; m < len(st.material_cells); m += 1 {
		if len(st.material_cells[m]) == 0 { continue }
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.material_cells[m] { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "material", i32(m), vals, w, h)
	}
	if len(st.temperatures) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.temperatures { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "temperatures", 0, vals, w, h)
	}
	if len(st.clouds) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.clouds { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "clouds", 0, vals, w, h)
	}
	if len(st.winds) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.winds { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "winds", 0, vals, w, h)
	}
	if len(st.users) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.users { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "user", 0, vals, w, h)
	}
	if len(st.features) > 0 {
		fmt.sbprintf(&b, "features %d\n", len(st.features))
		for f in st.features {
			fmt.sbprintf(&b, "feature %d\t%s\t%s\t%d %d %d %d %d %d %d\n",
				f.id, f.feattype, f.name, f.size, f.x, f.y, f.xmin, f.xmax, f.ymin, f.ymax)
		}
	}
	if len(st.feature_cells) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in st.feature_cells { if i < len(vals) { vals[i] = i32(c) } }
		emit_layer(&b, "features-map", 0, vals, w, h)
	}
	// Globals: compare against generated defaults like historical write_globals.
	for row in gdl.GLOBAL_INT_DEFAULTS {
		v := init_globals_get_int(st, row.name)
		if v != row.value {
			fmt.sbprintf(&b, "global int %s %d\n", row.name, v)
		}
	}
	for row in gdl.GLOBAL_STR_DEFAULTS {
		v := init_globals_get_str(st, row.name)
		if v != row.value {
			fmt.sbprintf(&b, "global str %s ", row.name)
			dump_escape(&b, v)
			strings.write_byte(&b, '\n')
		}
	}
	for name in gdl.GLOBAL_LISP_PROPS {
		if v, ok := st.globals.lisps[name]; ok {
			// Historical write_globals emits explicit nil for globals that
			// have a dynamic default function (synthesis-methods).
			if !ival_is_nil(v) || name == "synthesis-methods" {
				fmt.sbprintf(&b, "global lisp %s ", name)
				dump_ival(st, &b, v)
				strings.write_byte(&b, '\n')
			}
		}
	}
	for sk in st.scorekeepers {
		fmt.sbprintf(&b, "scorekeeper %d\n", sk.id)
		strings.write_string(&b, "scorekeeper-str title ")
		dump_escape(&b, sk.title)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp when ")
		dump_ival(st, &b, sk.when_val)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp applies-to ")
		dump_ival(st, &b, sk.who)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp known-to ")
		dump_ival(st, &b, sk.knownto)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp trigger ")
		dump_ival(st, &b, sk.trigger)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp do ")
		dump_ival(st, &b, sk.body)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "scorekeeper-lisp notes ")
		dump_ival(st, &b, sk.notes)
		strings.write_byte(&b, '\n')
		fmt.sbprintf(&b, "scorekeeper-int triggered %d\n", 1 if sk.triggered else 0)
		fmt.sbprintf(&b, "scorekeeper-int keep-score %d\n", 1 if sk.keepscore else 0)
		fmt.sbprintf(&b, "scorekeeper-int initial-score %d\n", sk.initial)
		fmt.sbprintf(&b, "scorekeeper-mask who %d\n", sk.whomask)
		fmt.sbprintf(&b, "scorekeeper-mask knownto %d\n", sk.knowntomask)
	}
	for d in st.doctrines {
		fmt.sbprintf(&b, "doctrine %d ", d.id)
		dump_escape(&b, d.name)
		fmt.sbprintf(&b, " %d %d %d %d\n", d.resupply_percent, d.rearm_percent, d.repair_percent, d.locked)
		strings.write_string(&b, "doctrine-construction-run")
		fmt.sbprintf(&b, " %d", d.id)
		for _i := 0; _i < len(st.units_def.rows); _i += 1 {
			v: i32 = 0
			if _i < len(d.construction_run) { v = d.construction_run[_i] }
			fmt.sbprintf(&b, " %d", v)
		}
		strings.write_byte(&b, '\n')
	}
	for pl in st.players {
		assigned := false
		for s in st.sides {
			if s.has_player && s.player_id == pl.id { assigned = true; break }
		}
		if !assigned { continue }
		fmt.sbprintf(&b, "player %d ", pl.id)
		dump_escape(&b, pl.name)
		strings.write_byte(&b, ' ')
		dump_escape(&b, pl.configname)
		strings.write_byte(&b, ' ')
		dump_escape(&b, pl.displayname)
		strings.write_byte(&b, ' ')
		dump_escape(&b, pl.aitypename)
		fmt.sbprintf(&b, " %d %d\n", pl.advantage, pl.side_id)
	}
	// Sides (real + independent sorted by id).
	side_indices := make([dynamic]int)
	defer delete(side_indices)
	for si := 0; si < len(st.sides); si += 1 { append(&side_indices, si) }
	for i := 1; i < len(side_indices); i += 1 {
		j := i
		for j > 0 && st.sides[side_indices[j - 1]].id > st.sides[side_indices[j]].id {
			tmp := side_indices[j - 1]; side_indices[j - 1] = side_indices[j]; side_indices[j] = tmp
			j -= 1
		}
	}
	for si in side_indices {
		s := &st.sides[si]
		fmt.sbprintf(&b, "side %d\n", s.id)
		dump_side_str :: proc(b: ^strings.Builder, key, val: string) {
			if len(val) > 0 {
				fmt.sbprintf(b, "side-str %s ", key)
				dump_escape(b, val)
				strings.write_byte(b, '\n')
			}
		}
		dump_side_str(&b, "name", s.name)
		dump_side_str(&b, "long-name", s.longname)
		dump_side_str(&b, "short-name", s.shortname)
		dump_side_str(&b, "noun", s.noun)
		dump_side_str(&b, "plural-noun", s.pluralnoun)
		dump_side_str(&b, "adjective", s.adjective)
		dump_side_str(&b, "color", s.colorscheme)
		dump_side_str(&b, "emblem-name", s.emblemname)
		dump_side_str(&b, "class", s.sideclass)
		fmt.sbprintf(&b, "side-int active %d\n", 1 if s.ingame else 0)
		fmt.sbprintf(&b, "side-int advantage %d\n", s.advantage)
		fmt.sbprintf(&b, "side-int advantage-min %d\n", s.minadvantage)
		fmt.sbprintf(&b, "side-int advantage-max %d\n", s.maxadvantage)
		fmt.sbprintf(&b, "side-int player %d\n", s.player_id)
		fmt.sbprintf(&b, "side-int controlled-by %d\n", s.controlled_by)
		suid: i32 = 0
		if s.self_unit >= 0 && int(s.self_unit) < len(st.units) && st.units[s.self_unit].used {
			suid = st.units[s.self_unit].id
		}
		fmt.sbprintf(&b, "side-int self-unit %d\n", suid)
		fmt.sbprintf(&b, "side-int finished-turn %d\n", 1 if s.finished_turn else 0)
		fmt.sbprintf(&b, "side-int willing-to-draw %d\n", 1 if s.willingtodraw else 0)
		fmt.sbprintf(&b, "side-int priority %d\n", s.priority)
		fmt.sbprintf(&b, "side-int status %d\n", s.status)
		fmt.sbprintf(&b, "side-int default-doctrine %d\n", s.default_doctrine)
		fmt.sbprintf(&b, "side-int current-advance %d\n", s.current_advance)
		fmt.sbprintf(&b, "side-int advance-goal %d\n", s.advance_goal)
		dump_side_value_list(&b, "next-numbers", s.counts[:])
		dump_side_value_list(&b, "advances-done", s.advances[:])
		dump_side_i64_list(&b, "treasury", s.treasury[:])
		dump_side_i64_list(&b, "scores", s.scores[:])
		dump_side_value_list(&b, "gain-counts", s.gaincounts[:])
		dump_side_value_list(&b, "loss-counts", s.losscounts[:])
		dump_side_value_list(&b, "could-act-with", s.could_act_with[:])
		dump_side_value_list(&b, "could-construct", s.could_construct[:])
		dump_side_value_list(&b, "could-develop", s.could_develop[:])
		dump_side_value_list(&b, "could-research", s.could_research[:])
		dump_side_value_list(&b, "start-with", s.startwith[:])
		dump_side_value_list(&b, "tech", s.tech[:])
		dump_side_value_list(&b, "init-tech", s.inittech[:])
		dump_side_value_list(&b, "already-seen", s.already_seen[:])
		dump_side_value_list(&b, "already-seen-independent", s.already_seen_indep[:])
		{
			ns:= len(st.sides)
			tr := make([]i32, ns)
			defer delete(tr)
			te := make([]i32, ns)
			defer delete(te)
			for i := 0; i < ns; i += 1 {
				if i < len(s.trusts) { tr[i] = s.trusts[i] }
				if i < len(s.trades) { te[i] = s.trades[i] }
			}
			dump_side_value_list(&b, "trusts", tr)
			dump_side_value_list(&b, "trades", te)
		}
		if len(s.udoctrines) > 0 {
			strings.write_string(&b, "side-udoctrine")
			for did in s.udoctrines { fmt.sbprintf(&b, " %d", did) }
			strings.write_byte(&b, '\n')
		}
		if s.default_doctrine != 0 {
			fmt.sbprintf(&b, "side-default-doctrine %d\n", s.default_doctrine)
		}
		if !ival_is_nil(s.instructions) {
			// Save writes instruction list as cdr elements (flatten one list level).
			strings.write_string(&b, "side-instructions")
			if s.instructions.kind == .List {
				for it in s.instructions.list {
					strings.write_byte(&b, ' ')
					dump_escape(&b, it.text)
				}
			} else {
				strings.write_byte(&b, ' ')
				dump_escape(&b, s.instructions.text)
			}
			strings.write_byte(&b, '\n')
		}
		if !ival_is_nil(s.possible_units) {
			strings.write_string(&b, "side-lisp units ")
			dump_ival(st, &b, s.possible_units)
			strings.write_byte(&b, '\n')
		}
		if s.ai_has_state {
			strings.write_string(&b, "side-ai-data-mplayer points0")
			for v in s.ai_points0 { fmt.sbprintf(&b, " %d", v) }
			strings.write_byte(&b, '\n')
			strings.write_string(&b, "side-ai-data-mplayer alpoints0")
			for v in s.ai_alpoints0 { fmt.sbprintf(&b, " %d", v) }
			strings.write_byte(&b, '\n')
			for sid in 0 ..< len(s.ai_strengths0) {
				strings.write_string(&b, "side-ai-data-mplayer strengths0")
				fmt.sbprintf(&b, " %d", sid)
				for v in s.ai_strengths0[sid] { fmt.sbprintf(&b, " %d", v) }
				strings.write_byte(&b, '\n')
			}
			for sid in 0 ..< len(s.ai_alstrengths0) {
				strings.write_string(&b, "side-ai-data-mplayer alstrengths0")
				fmt.sbprintf(&b, " %d", sid)
				for v in s.ai_alstrengths0[sid] { fmt.sbprintf(&b, " %d", v) }
				strings.write_byte(&b, '\n')
			}
		}
		for order in s.orders {
			// Canonical historical write_standing_orders shape.
			out := ival_list()
			selected := 0
			one := -1
			for flag, u in order.types {
				if flag { selected += 1; one = u }
			}
			typespec: I_Val
			if order.types == nil || len(order.types) == 0 {
				typespec = ival_list()
			} else if selected == 1 {
				name := "?"
				if one >= 0 && one < len(st.units_def.rows) { name = st.units_def.rows[one].name }
				typespec = ival_sym(name)
			} else if selected == len(order.types) {
				typespec = ival_sym("u*")
			} else {
				typespec = ival_list()
				for flag in order.types { append(&typespec.list, ival_int(1 if flag else 0)) }
			}
			append(&out.list, typespec)
			cond := ival_list()
			switch order.condtype {
			case .Always:
				append(&cond.list, ival_sym("always"))
			case .At:
				append(&cond.list, ival_sym("@"))
				append(&cond.list, ival_int(i64(order.a1)))
				append(&cond.list, ival_int(i64(order.a2)))
			case .In:
				append(&cond.list, ival_sym("in"))
				append(&cond.list, ival_int(i64(order.a1)))
			case .Near:
				append(&cond.list, ival_sym("near"))
				append(&cond.list, ival_int(i64(order.a1)))
				append(&cond.list, ival_int(i64(order.a2)))
				append(&cond.list, ival_int(i64(order.a3)))
			}
			append(&out.list, cond)
			tform := ival_list()
			tname := "?"
			tk := int(order.task.kind)
			if tk >= 0 && tk < len(gdl.TASK_DEFS) { tname = gdl.TASK_DEFS[tk].name }
			append(&tform.list, ival_sym(tname))
			append(&tform.list, ival_int(i64(order.task.execnum)))
			append(&tform.list, ival_int(i64(order.task.retrynum)))
			argc := 0
			if tk >= 0 && tk < len(gdl.TASK_DEFS) { argc = len(gdl.TASK_DEFS[tk].argtypes) }
			for ai := 0; ai < argc && ai < MAX_TASK_ARGS; ai += 1 {
				append(&tform.list, ival_int(i64(order.task.args[ai])))
			}
			append(&out.list, tform)
			strings.write_string(&b, "side-standing-order ")
			dump_ival(st, &b, out)
			strings.write_byte(&b, '\n')
			ival_destroy(&out)
		}
		if len(s.unitnamers) > 0 {
			strings.write_string(&b, "side-namers")
			for nm in s.unitnamers {
				strings.write_byte(&b, ' ')
				dump_escape(&b, nm)
			}
			strings.write_byte(&b, '\n')
		}
		dump_side_views(st, &b, si)
	}
	// Units sorted by id.
	uord := make([dynamic]int)
	defer delete(uord)
	for u, ui in st.units {
		if u.used && u.alive { append(&uord, ui) }
	}
	for i := 1; i < len(uord); i += 1 {
		j := i
		for j > 0 && st.units[uord[j - 1]].id > st.units[uord[j]].id {
			tmp := uord[j - 1]; uord[j - 1] = uord[j]; uord[j] = tmp
			j -= 1
		}
	}
	for ui in uord {
		u := &st.units[ui]
		tname := "?"
		if int(u.utype) >= 0 && int(u.utype) < len(st.units_def.rows) {
			tname = st.units_def.rows[u.utype].name
		}
		fmt.sbprintf(&b, "unit %d type %s\n", u.id, tname)
		dumpx := u.x; dumpy := u.y
		if u.cp < 0 && u.appear >= 0 { dumpx = u.prevx; dumpy = u.prevy }
		fmt.sbprintf(&b, "unit-int x %d\n", dumpx)
		fmt.sbprintf(&b, "unit-int y %d\n", dumpy)
		fmt.sbprintf(&b, "unit-int z %d\n", u.z)
		fmt.sbprintf(&b, "unit-int side %d\n", st.sides[u.side].id if int(u.side) >= 0 && int(u.side) < len(st.sides) else 0)
		fmt.sbprintf(&b, "unit-int origside %d\n", st.sides[u.origside].id if int(u.origside) >= 0 && int(u.origside) < len(st.sides) else 0)
		fmt.sbprintf(&b, "unit-int hp %d\n", u.hp)
		fmt.sbprintf(&b, "unit-int cp %d\n", u.cp)
		fmt.sbprintf(&b, "unit-int cxp %d\n", u.cxp)
		fmt.sbprintf(&b, "unit-int morale %d\n", u.morale)
		fmt.sbprintf(&b, "unit-int number %d\n", u.number)
		fmt.sbprintf(&b, "unit-int tracking %d\n", u.tracking)
		fmt.sbprintf(&b, "unit-int point-value %d\n", u.point_value)
		fmt.sbprintf(&b, "unit-int appear %d\n", u.appear)
		fmt.sbprintf(&b, "unit-int disappear %d\n", u.disappear)
		fmt.sbprintf(&b, "unit-int size %d\n", u.size)
		fmt.sbprintf(&b, "unit-int reach %d\n", u.reach)
		fmt.sbprintf(&b, "unit-int usedcells %d\n", u.usedcells)
		fmt.sbprintf(&b, "unit-int maxcells %d\n", u.maxcells)
		fmt.sbprintf(&b, "unit-int acp %d\n", u.acp)
		fmt.sbprintf(&b, "unit-int acp0 %d\n", u.initacp)
		fmt.sbprintf(&b, "unit-int curadvance %d\n", u.curadvance)
		fmt.sbprintf(&b, "unit-int population %d\n", u.population)
		fmt.sbprintf(&b, "unit-int cp-stash %d\n", u.cp_stash)
		fmt.sbprintf(&b, "unit-int creation-id %d\n", u.creation_id)
		fmt.sbprintf(&b, "unit-int transport %d\n", st.units[u.transport_id].id if u.transport_id >= 0 && int(u.transport_id) < len(st.units) else 0)
		fmt.sbprintf(&b, "unit-int act-present %d\n", 1 if u.act_present else 0)
		fmt.sbprintf(&b, "unit-int plan-present %d\n", 1 if u.plan_present else 0)
		fmt.sbprintf(&b, "unit-int plan-type %d\n", u.plan_type)
		fmt.sbprintf(&b, "unit-int plan-creation-turn %d\n", u.plan_creation_turn)
		fmt.sbprintf(&b, "unit-int plan-initial-turn %d\n", u.plan_initial_turn)
		fmt.sbprintf(&b, "unit-int plan-final-turn %d\n", u.plan_final_turn)
		fmt.sbprintf(&b, "unit-int plan-asleep %d\n", 1 if u.plan_asleep else 0)
		fmt.sbprintf(&b, "unit-int plan-reserve %d\n", 1 if u.plan_reserve else 0)
		fmt.sbprintf(&b, "unit-int plan-delayed %d\n", 1 if u.plan_delayed else 0)
		fmt.sbprintf(&b, "unit-int plan-wait %d\n", 1 if u.plan_wait else 0)
		fmt.sbprintf(&b, "unit-int plan-aicontrol %d\n", 1 if u.plan_aicontrol else 0)
		fmt.sbprintf(&b, "unit-int plan-supply-alarm %d\n", 1 if u.plan_supply_alarm else 0)
		fmt.sbprintf(&b, "unit-int plan-supply-is-low %d\n", 1 if u.plan_supply_is_low else 0)
		fmt.sbprintf(&b, "unit-int plan-wait-transport %d\n", 1 if u.plan_wait_transport else 0)
		if !ival_is_nil(u.plan_maingoal) {
			strings.write_string(&b, "unit-plan-goal ")
			dump_ival(st, &b, u.plan_maingoal)
			strings.write_byte(&b, '\n')
		}
		if !ival_is_nil(u.plan_formation) {
			strings.write_string(&b, "unit-plan-formation ")
			dump_ival(st, &b, u.plan_formation)
			strings.write_byte(&b, '\n')
		}
		if !ival_is_nil(u.plan_tasks) {
			strings.write_string(&b, "unit-plan-tasks ")
			dump_ival(st, &b, u.plan_tasks)
			strings.write_byte(&b, '\n')
		}
		fmt.sbprintf(&b, "unit-str name ")
		dump_escape(&b, u.name)
		strings.write_byte(&b, '\n')
		fmt.sbprintf(&b, "unit-str image-name ")
		dump_escape(&b, u.image_name)
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "unit-list supply")
		for v in u.supply { fmt.sbprintf(&b, " %d", v) }
		strings.write_byte(&b, '\n')
		strings.write_string(&b, "unit-list prod")
		for v in u.production { fmt.sbprintf(&b, " %d", v) }
		strings.write_byte(&b, '\n')
		if len(u.tooling) > 0 {
			strings.write_string(&b, "unit-list tooling")
			for v in u.tooling { fmt.sbprintf(&b, " %d", v) }
			strings.write_byte(&b, '\n')
		}
		if len(u.opinions) > 0 {
			nsides := len(st.sides)
			writeany := false
			for i := 0; i < nsides; i += 1 {
				val := u.opinions[i] if i < len(u.opinions) else 0
				if val != 0 { writeany = true; break }
			}
			if writeany {
				strings.write_string(&b, "unit-list opinions")
				for i := 0; i < nsides; i += 1 {
					val := u.opinions[i] if i < len(u.opinions) else 0
					fmt.sbprintf(&b, " %d", val)
				}
				strings.write_byte(&b, '\n')
			}
		}
		if !ival_is_nil(u.sym) {
			strings.write_string(&b, "unit-lisp sym ")
			dump_ival(st, &b, u.sym)
			strings.write_byte(&b, '\n')
		}
	}
	for pu in st.past_units {
		tname := "?"
		if int(pu.utype) >= 0 && int(pu.utype) < len(st.units_def.rows) {
			tname = st.units_def.rows[pu.utype].name
		}
		fmt.sbprintf(&b, "past-unit\t%d\t%s\t%d\t%d\t%d\t%d\t", pu.id, tname, pu.x, pu.y, pu.z, pu.side_id)
		dump_escape(&b, pu.name)
		fmt.sbprintf(&b, "\t%d\n", pu.number)
	}
	for ev in st.hist_events {
		fmt.sbprintf(&b, "hist-event %d %s ", ev.startdate, dump_hevt_name(ev.type))
		if ev.observers == -1 {
			strings.write_string(&b, "all")
		} else {
			fmt.sbprintf(&b, "%d", ev.observers)
		}
		ndata := 4
		if ev.type >= 0 && int(ev.type) < len(gdl.HEVT_DEFS) {
			ndata = len(gdl.HEVT_DEFS[ev.type].datadescs)
			if ndata > 4 { ndata = 4 }
		}
		for i := 0; i < ndata; i += 1 {
			fmt.sbprintf(&b, " %d", ev.data[i])
		}
		strings.write_byte(&b, '\n')
	}
	return strings.clone(strings.to_string(b))
}

init_state_full_dump :: proc(lib_root, module: string, seed: u64, variants: []string) -> (string, string) {
	st := init_state_new(seed)
	defer init_state_destroy(&st)
	err := init_run(&st, lib_root, module, seed, variants)
	if err != "" { return "", err }
	return dump_full_state(&st), ""
}
