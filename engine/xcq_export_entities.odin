package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

xcq_plan_type_name :: proc(kind: i32) -> string {
	if kind >= 0 && int(kind) < len(gdl.PLAN_DEFS) { return gdl.PLAN_DEFS[kind] }
	return "None"
}

xcq_w_task :: proc(b: ^strings.Builder, t: Task_State) {
	strings.write_byte(b, '(')
	name := "?"
	if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) { name = gdl.TASK_DEFS[t.kind].name }
	gdl.write_symbol(b, name)
	fmt.sbprintf(b, " %d %d", t.execnum, t.retrynum)
	argc := 0
	if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) {
		argc = len(gdl.TASK_DEFS[t.kind].argtypes)
	}
	for i := 0; i < argc && i < MAX_TASK_ARGS; i += 1 {
		fmt.sbprintf(b, " %d", t.args[i])
	}
	strings.write_byte(b, ')')
}

xcq_w_goal_into :: proc(b: ^strings.Builder, st: ^Init_State, keyword: string, g: I_Val) {
	strings.write_byte(b, '(')
	strings.write_string(b, keyword)
	if g.kind == .List {
		for it in g.list {
			strings.write_byte(b, ' ')
			xcq_w_ival(b, st, it)
		}
	} else if g.kind != .Nil {
		strings.write_byte(b, ' ')
		xcq_w_ival(b, st, g)
	}
	strings.write_byte(b, ')')
}

xcq_w_action :: proc(b: ^strings.Builder, st: ^Init_State, a: Action_State) {
	_ = st
	strings.write_byte(b, '(')
	name := "none"
	if a.kind >= 0 && int(a.kind) < len(gdl.ACTION_DEFS) { name = gdl.ACTION_DEFS[a.kind].name }
	gdl.write_symbol(b, name)
	argc := 0
	if a.kind >= 0 && int(a.kind) < len(gdl.ACTION_DEFS) {
		argc = len(gdl.ACTION_DEFS[a.kind].argtypes)
	}
	for i := 0; i < argc && i < MAX_ACTION_ARGS; i += 1 {
		fmt.sbprintf(b, " %d", a.args[i])
	}
	if a.actee != 0 {
		fmt.sbprintf(b, " %d", a.actee)
	}
	strings.write_byte(b, ')')
}

xcq_w_standing_order :: proc(b: ^strings.Builder, st: ^Init_State, o: I_Standing_Order) {
	strings.write_string(b, "(standing-order ")
	selected := 0
	one := -1
	for flag, u in o.types {
		if flag { selected += 1; one = u }
	}
	if len(o.types) == 0 {
		strings.write_string(b, "()")
	} else if selected == 1 {
		gdl.write_symbol(b, xcq_type_name(st, .Unit, one))
	} else if selected == len(o.types) {
		strings.write_string(b, "u*")
	} else {
		strings.write_byte(b, '(')
		for flag, i in o.types {
			if i > 0 { strings.write_byte(b, ' ') }
			strings.write_string(b, "1" if flag else "0")
		}
		strings.write_byte(b, ')')
	}
	strings.write_byte(b, ' ')
	switch o.condtype {
	case .Always:
		strings.write_string(b, "(always)")
	case .At:
		fmt.sbprintf(b, "(@ %d %d)", o.a1, o.a2)
	case .In:
		fmt.sbprintf(b, "(in %d)", o.a1)
	case .Near:
		fmt.sbprintf(b, "(near %d %d %d)", o.a1, o.a2, o.a3)
	}
	strings.write_byte(b, ' ')
	xcq_w_task(b, o.task)
	strings.write_byte(b, ')')
}

xcq_export_side_layers :: proc(b: ^strings.Builder, st: ^Init_State, si: int) {
	s := &st.sides[si]
	w := int(st.area.width)
	h := int(st.area.height)
	if s.terrview_alloc {
		fmt.sbprintf(b, "(side %d (terrain-view\n", s.id)
		xcq_w_rows_i16(b, s.terrain_view_vals[:], w, h)
		strings.write_string(b, "  ))\n")
		if init_globals_get_int(st, "see-terrain-always") == 0 {
			if s.terrview_date_alloc {
				fmt.sbprintf(b, "(side %d (terrain-view-dates\n", s.id)
				xcq_w_rows_i16(b, s.terrain_view_dates[:], w, h)
				strings.write_string(b, "  ))\n")
			}
			for t := 0; t < len(st.terrain.rows); t += 1 {
				if i_t_is_cell(st, t) { continue }
				if t < len(s.auxterrview) && len(s.auxterrview[t]) > 0 {
					fmt.sbprintf(b, "(side %d (aux-terrain-view ", s.id)
					gdl.write_symbol(b, xcq_type_name(st, .Terrain, t))
					strings.write_byte(b, '\n')
					xcq_w_rows_i16(b, s.auxterrview[t][:], w, h)
					strings.write_string(b, "  ))\n")
				}
			}
		}
	}
	for m := 0; m < len(st.materials.rows); m += 1 {
		if !(m < len(st.view_sim.any_material_views_by_m) &&
			st.view_sim.any_material_views_by_m[m]) { continue }
		if m < len(s.materialview) && len(s.materialview[m]) > 0 {
			fmt.sbprintf(b, "(side %d (material-view ", s.id)
			gdl.write_symbol(b, xcq_type_name(st, .Material, m))
			strings.write_byte(b, '\n')
			xcq_w_rows_i16(b, s.materialview[m][:], w, h)
			strings.write_string(b, "  ))\n")
		}
		if m < len(s.materialview_dates) && len(s.materialview_dates[m]) > 0 {
			fmt.sbprintf(b, "(side %d (material-view-dates ", s.id)
			gdl.write_symbol(b, xcq_type_name(st, .Material, m))
			strings.write_byte(b, '\n')
			xcq_w_rows_i16(b, s.materialview_dates[m][:], w, h)
			strings.write_string(b, "  ))\n")
		}
	}
	if init_globals_get_int(st, "see-all") == 0 && s.unit_views_alloc {
		fmt.sbprintf(b, "(side %d (unit-views\n", s.id)
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				uv := i_uv_first_at(st, si, x, y)
				for uv >= 0 {
					v := &s.unit_views[uv]
					strings.write_string(b, "  (")
					gdl.write_symbol(b, xcq_type_name(st, .Unit, int(v.utype)))
					fmt.sbprintf(b, " %d", v.siden)
					if len(v.name) > 0 {
						strings.write_byte(b, ' ')
						gdl.write_symbol(b, v.name)
					}
					fmt.sbprintf(b, " %d %d %d %d %d %d", v.size, v.x, v.y, v.complete, v.date, v.uid)
					if len(v.image_name) > 0 {
						strings.write_byte(b, ' ')
						gdl.write_symbol(b, v.image_name)
					}
					strings.write_string(b, ")\n")
					uv = i_uv_traversal_next(st, si, uv, x, y)
				}
			}
		}
		strings.write_string(b, "  ))\n")
	}
	if init_globals_get_int(st, "see-weather-always") == 0 {
		if len(s.tempview) > 0 {
			fmt.sbprintf(b, "(side %d (temperature-view\n", s.id)
			xcq_w_rows_i16(b, s.tempview[:], w, h)
			strings.write_string(b, "  ))\n")
			fmt.sbprintf(b, "(side %d (temperature-view-dates\n", s.id)
			xcq_w_rows_i16(b, s.tempview_date[:], w, h)
			strings.write_string(b, "  ))\n")
		}
		if len(s.cloudview) > 0 {
			fmt.sbprintf(b, "(side %d (cloud-view\n", s.id)
			xcq_w_rows_i16(b, s.cloudview[:], w, h)
			strings.write_string(b, "  ))\n")
			fmt.sbprintf(b, "(side %d (cloud-bottom-view\n", s.id)
			xcq_w_rows_i16(b, s.cloudbottomview[:], w, h)
			strings.write_string(b, "  ))\n")
			fmt.sbprintf(b, "(side %d (cloud-height-view\n", s.id)
			xcq_w_rows_i16(b, s.cloudheightview[:], w, h)
			strings.write_string(b, "  ))\n")
			fmt.sbprintf(b, "(side %d (cloud-view-dates\n", s.id)
			xcq_w_rows_i16(b, s.cloudview_date[:], w, h)
			strings.write_string(b, "  ))\n")
		}
		if len(s.windview) > 0 {
			fmt.sbprintf(b, "(side %d (wind-view\n", s.id)
			xcq_w_rows_i16(b, s.windview[:], w, h)
			strings.write_string(b, "  ))\n")
			fmt.sbprintf(b, "(side %d (wind-view-dates\n", s.id)
			xcq_w_rows_i16(b, s.windview_date[:], w, h)
			strings.write_string(b, "  ))\n")
		}
	}
}

xcq_w_side_str :: proc(b: ^strings.Builder, key, val: string) {
	if len(val) == 0 { return }
	strings.write_string(b, "  (")
	strings.write_string(b, key)
	strings.write_byte(b, ' ')
	gdl.write_escaped_string(b, val)
	strings.write_string(b, ")\n")
}

xcq_w_side_list_i32 :: proc(b: ^strings.Builder, name: string, a: []i32) {
	strings.write_string(b, "  (")
	strings.write_string(b, name)
	for v in a { fmt.sbprintf(b, " %d", v) }
	strings.write_string(b, ")\n")
}

xcq_w_side_list_i64 :: proc(b: ^strings.Builder, name: string, a: []i64) {
	strings.write_string(b, "  (")
	strings.write_string(b, name)
	for v in a { fmt.sbprintf(b, " %d", v) }
	strings.write_string(b, ")\n")
}

xcq_export_side_props :: proc(b: ^strings.Builder, st: ^Init_State, si: int) {
	s := &st.sides[si]
	strings.write_string(b, "  (name ")
	gdl.write_escaped_string(b, s.name)
	strings.write_string(b, ")\n")
	xcq_w_side_str(b, "long-name", s.longname)
	xcq_w_side_str(b, "short-name", s.shortname)
	xcq_w_side_str(b, "noun", s.noun)
	xcq_w_side_str(b, "plural-noun", s.pluralnoun)
	xcq_w_side_str(b, "adjective", s.adjective)
	xcq_w_side_str(b, "color", s.colorscheme)
	xcq_w_side_str(b, "emblem-name", s.emblemname)
	xcq_w_side_str(b, "class", s.sideclass)
	if len(s.unitnamers) > 0 {
		any := false
		for n in s.unitnamers { if len(n) > 0 { any = true; break } }
		if any {
			strings.write_string(b, "  (unit-namers")
			for n in s.unitnamers {
				strings.write_byte(b, ' ')
				gdl.write_escaped_string(b, n)
			}
			strings.write_string(b, ")\n")
		}
	}
	if !ival_is_nil(s.possible_units) {
		strings.write_string(b, "  (units ")
		xcq_w_ival(b, st, s.possible_units)
		strings.write_string(b, ")\n")
	}
	if !ival_is_nil(s.feature_namers) {
		strings.write_string(b, "  (feature-namers ")
		if s.feature_namers.kind == .List {
			for it in s.feature_namers.list {
				xcq_w_ival(b, st, it)
				strings.write_byte(b, ' ')
			}
		} else {
			xcq_w_ival(b, st, s.feature_namers)
		}
		strings.write_string(b, ")\n")
	}
	fmt.sbprintf(b, "  (active %d)\n", 1 if s.ingame else 0)
	fmt.sbprintf(b, "  (ever-active %d)\n", 1 if s.everingame else 0)
	fmt.sbprintf(b, "  (priority %d)\n", s.priority)
	fmt.sbprintf(b, "  (status %d)\n", s.status)
	if s.turntimeused != 0 { fmt.sbprintf(b, "  (turn-time-used %d)\n", s.turntimeused) }
	if s.totaltimeused != 0 { fmt.sbprintf(b, "  (total-time-used %d)\n", s.totaltimeused) }
	if s.timeouts != 0 { fmt.sbprintf(b, "  (timeouts %d)\n", s.timeouts) }
	if s.timeoutsused != 0 { fmt.sbprintf(b, "  (timeouts-used %d)\n", s.timeoutsused) }
	if s.finished_turn { strings.write_string(b, "  (finished-turn 1)\n") }
	if s.willingtodraw { strings.write_string(b, "  (willing-to-draw 1)\n") }
	fmt.sbprintf(b, "  (advantage %d)\n", s.advantage)
	fmt.sbprintf(b, "  (advantage-min %d)\n", s.minadvantage)
	fmt.sbprintf(b, "  (advantage-max %d)\n", s.maxadvantage)
	ctrl := s.controlled_by
	if s.controlled_by_id >= 0 { ctrl = s.controlled_by_id }
	if ctrl >= 0 { fmt.sbprintf(b, "  (controlled-by %d)\n", ctrl) }
	suid: i32 = 0
	if s.self_unit >= 0 && int(s.self_unit) < len(st.units) &&
		st.units[s.self_unit].used {
		suid = st.units[s.self_unit].id
	} else if s.self_unit_id > 0 {
		suid = s.self_unit_id
	}
	if suid != 0 { fmt.sbprintf(b, "  (self-unit %d)\n", suid) }
	if s.has_player || s.player_id >= 0 {
		fmt.sbprintf(b, "  (player %d)\n", s.player_id)
	}
	if s.default_doctrine != 0 {
		fmt.sbprintf(b, "  (default-doctrine %d)\n", s.default_doctrine)
	}
	adv_default: i32 = 0
	goal_default: i32 = 0
	if len(st.advances.rows) > 0 {
		adv_default = -3
		goal_default = -1
	}
	if s.current_advance != adv_default {
		fmt.sbprintf(b, "  (current-advance %d)\n", s.current_advance)
	}
	if s.advance_goal != goal_default {
		fmt.sbprintf(b, "  (advance-goal %d)\n", s.advance_goal)
	}
	if s.autoresearch { strings.write_string(b, "  (autoresearch 1)\n") }
	if !s.autofinish { strings.write_string(b, "  (autofinish 0)\n") }
	if s.ai_may_resign { strings.write_string(b, "  (ai-may-resign 1)\n") }
	if s.doctrines_locked { strings.write_string(b, "  (doctrines-locked 1)\n") }
	if len(s.advances) > 0 { xcq_w_side_list_i32(b, "advances-done", s.advances[:]) }
	if len(s.treasury) > 0 { xcq_w_side_list_i64(b, "treasury", s.treasury[:]) }
	anydoc := false
	for u := 0; u < len(s.udoctrines) && u < len(st.units_def.rows); u += 1 {
		if s.udoctrines[u] != s.default_doctrine && s.udoctrines[u] != 0 {
			anydoc = true
			break
		}
	}
	if anydoc {
		strings.write_string(b, "  (doctrines")
		for u := 0; u < len(s.udoctrines) && u < len(st.units_def.rows); u += 1 {
			if s.udoctrines[u] == s.default_doctrine || s.udoctrines[u] == 0 { continue }
			strings.write_string(b, " (")
			gdl.write_symbol(b, xcq_type_name(st, .Unit, u))
			fmt.sbprintf(b, " %d)", s.udoctrines[u])
		}
		strings.write_string(b, ")\n")
	}
	if len(s.counts) > 0 { xcq_w_side_list_i32(b, "next-numbers", s.counts[:]) }
	if len(s.startwith) > 0 { xcq_w_side_list_i32(b, "start-with", s.startwith[:]) }
	if len(s.tech) > 0 { xcq_w_side_list_i32(b, "tech", s.tech[:]) }
	if len(s.inittech) > 0 { xcq_w_side_list_i32(b, "init-tech", s.inittech[:]) }
	if len(s.already_seen) > 0 {
		xcq_w_side_list_i32(b, "already-seen", s.already_seen[:])
	}
	if len(s.already_seen_indep) > 0 {
		xcq_w_side_list_i32(b, "already-seen-independent", s.already_seen_indep[:])
	}
	for o in s.orders {
		strings.write_byte(b, ' ')
		xcq_w_standing_order(b, st, o)
		strings.write_byte(b, '\n')
	}
	if len(s.scores) > 0 { xcq_w_side_list_i64(b, "scores", s.scores[:]) }
	if !ival_is_nil(s.instructions) {
		strings.write_string(b, "  (instructions ")
		if s.instructions.kind == .List {
			strings.write_byte(b, '(')
			for it, i in s.instructions.list {
				if i > 0 { strings.write_byte(b, ' ') }
				xcq_w_ival(b, st, it)
			}
			strings.write_byte(b, ')')
		} else {
			xcq_w_ival(b, st, s.instructions)
		}
		strings.write_string(b, ")\n")
	}
	if len(s.gaincounts) > 0 {
		xcq_w_side_list_i32(b, "gain-counts", s.gaincounts[:])
	}
	if len(s.losscounts) > 0 {
		xcq_w_side_list_i32(b, "loss-counts", s.losscounts[:])
	}
	has_atk := false
	for row in s.atkstats {
		for v in row { if v != 0 { has_atk = true; break } }
		if has_atk { break }
	}
	strings.write_string(b, "  (attack-stats")
	if has_atk {
		for row, u in s.atkstats {
			nonzero := false
			for v in row { if v != 0 { nonzero = true; break } }
			if !nonzero { continue }
			strings.write_string(b, " (")
			gdl.write_symbol(b, xcq_type_name(st, .Unit, u))
			for v in row { fmt.sbprintf(b, " %d", v) }
			strings.write_byte(b, ')')
		}
	}
	strings.write_string(b, ")\n")
	has_hit := false
	for row in s.hitstats {
		for v in row { if v != 0 { has_hit = true; break } }
		if has_hit { break }
	}
	strings.write_string(b, "  (hit-stats")
	if has_hit {
		for row, u in s.hitstats {
			nonzero := false
			for v in row { if v != 0 { nonzero = true; break } }
			if !nonzero { continue }
			strings.write_string(b, " (")
			gdl.write_symbol(b, xcq_type_name(st, .Unit, u))
			for v in row { fmt.sbprintf(b, " %d", v) }
			strings.write_byte(b, ')')
		}
	}
	strings.write_string(b, ")\n")
	if len(s.could_act_with) > 0 {
		xcq_w_side_list_i32(b, "could-act-with", s.could_act_with[:])
	}
	if len(s.could_construct) > 0 {
		xcq_w_side_list_i32(b, "could-construct", s.could_construct[:])
	}
	if len(s.could_develop) > 0 {
		xcq_w_side_list_i32(b, "could-develop", s.could_develop[:])
	}
	if len(s.could_research) > 0 {
		xcq_w_side_list_i32(b, "could-research", s.could_research[:])
	}
	if len(s.trusts) > 0 {
		n := min(len(s.trusts), len(st.sides))
		xcq_w_side_list_i32(b, "trusts", s.trusts[:n])
	}
	if len(s.trades) > 0 {
		n := min(len(s.trades), len(st.sides))
		xcq_w_side_list_i32(b, "trades", s.trades[:n])
	}
	if s.ai_has_state {
		strings.write_string(b, "  (ai-data (\"mplayer\"")
		strings.write_string(b, " (points0")
		for v in s.ai_points0 { fmt.sbprintf(b, " %d", v) }
		strings.write_string(b, ") (alpoints0")
		for v in s.ai_alpoints0 { fmt.sbprintf(b, " %d", v) }
		strings.write_string(b, ") (strengths0")
		for row, sid in s.ai_strengths0 {
			fmt.sbprintf(b, " (%d (", sid)
			for v, i in row {
				if i > 0 { strings.write_byte(b, ' ') }
				fmt.sbprintf(b, "%d", v)
			}
			strings.write_string(b, "))")
		}
		strings.write_string(b, ") (alstrengths0")
		for row, sid in s.ai_alstrengths0 {
			fmt.sbprintf(b, " (%d (", sid)
			for v, i in row {
				if i > 0 { strings.write_byte(b, ' ') }
				fmt.sbprintf(b, "%d", v)
			}
			strings.write_string(b, "))")
		}
		strings.write_string(b, ")))\n")
	}
}

xcq_export_sides :: proc(b: ^strings.Builder, st: ^Init_State) {
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.id <= 0 { continue }
		fmt.sbprintf(b, "(side %d\n", s.id)
		xcq_export_side_props(b, st, si)
		strings.write_string(b, "  )\n")
	}
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.id != 0 { continue }
		strings.write_string(b, "(independent-units\n")
		xcq_export_side_props(b, st, si)
		strings.write_string(b, "  )\n")
	}
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].id == 0 { continue }
		xcq_export_side_layers(b, st, si)
	}
}

xcq_export_units :: proc(b: ^strings.Builder, st: ^Init_State) {
	strings.write_string(b, "(unit-defaults)\n")
	uord := make([dynamic]int)
	defer delete(uord)
	for u, ui in st.units { if u.used && u.alive { append(&uord, ui) } }
	for i := 1; i < len(uord); i += 1 {
		j := i
		for j > 0 && st.units[uord[j - 1]].id > st.units[uord[j]].id {
			tmp := uord[j - 1]
			uord[j - 1] = uord[j]
			uord[j] = tmp
			j -= 1
		}
	}
	for ui in uord {
		u := &st.units[ui]
		ut := int(u.utype)
		x, y := u.x, u.y
		if u.cp < 0 && u.appear >= 0 {
			x = u.prevx
			y = u.prevy
		}
		side_num: i32 = 0
		if int(u.side) >= 0 && int(u.side) < len(st.sides) {
			side_num = st.sides[u.side].id
		}
		strings.write_byte(b, '(')
		gdl.write_symbol(b, xcq_type_name(st, .Unit, ut))
		fmt.sbprintf(b, " %d %d %d", x, y, side_num)
		if u.z != 0 { fmt.sbprintf(b, " (z %d)", u.z) }
		if len(u.name) > 0 {
			strings.write_string(b, " (n ")
			gdl.write_escaped_string(b, u.name)
			strings.write_byte(b, ')')
		}
		orig_num := side_num
		if int(u.origside) >= 0 && int(u.origside) < len(st.sides) {
			orig_num = st.sides[u.origside].id
		}
		if orig_num != side_num { fmt.sbprintf(b, " (os %d)", orig_num) }
		fmt.sbprintf(b, " (# %d)", u.id)
		if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
			fmt.sbprintf(b, " (in %d)", st.units[u.transport_id].id)
		}
		if !ival_is_nil(u.sym) {
			strings.write_string(b, " (sym ")
			xcq_w_ival(b, st, u.sym)
			strings.write_byte(b, ')')
		}
		if len(u.image_name) > 0 {
			strings.write_string(b, " (image-name ")
			gdl.write_escaped_string(b, u.image_name)
			strings.write_byte(b, ')')
		}
		if u.number != 0 { fmt.sbprintf(b, " (nb %d)", u.number) }
		hp_max := i32(i_u_prop_int(st, ut, "hp-max"))
		if u.hp != hp_max { fmt.sbprintf(b, " (hp %d)", u.hp) }
		cp_def := i32(i_u_prop_int(st, ut, "cp"))
		if u.cp != cp_def { fmt.sbprintf(b, " (cp %d)", u.cp) }
		if u.cxp != 0 { fmt.sbprintf(b, " (cxp %d)", u.cxp) }
		if u.morale != 0 { fmt.sbprintf(b, " (mo %d)", u.morale) }
		if u.tracking != 0 { fmt.sbprintf(b, " (trk %d)", u.tracking) }
		if len(u.tooling) > 0 {
			strings.write_string(b, " (tp")
			for v in u.tooling { fmt.sbprintf(b, " %d", v) }
			strings.write_byte(b, ')')
		}
		if len(u.opinions) > 0 {
			strings.write_string(b, " (opinions")
			for v in u.opinions { fmt.sbprintf(b, " %d", v) }
			strings.write_byte(b, ')')
		}
		strings.write_string(b, " (m")
		for mi := 0; mi < len(st.materials.rows); mi += 1 {
			v: i64 = 0
			if mi < len(u.supply) { v = u.supply[mi] }
			fmt.sbprintf(b, " %d", v)
		}
		strings.write_byte(b, ')')
		if u.point_value != -1 { fmt.sbprintf(b, " (point-value %d)", u.point_value) }
		if u.appear != -1 { fmt.sbprintf(b, " (appear %d)", u.appear) }
		if u.disappear != -1 { fmt.sbprintf(b, " (disappear %d)", u.disappear) }
		if !ival_is_nil(u.sides_lisp) {
			strings.write_string(b, " (sides")
			if u.sides_lisp.kind == .List {
				for it in u.sides_lisp.list {
					strings.write_byte(b, ' ')
					xcq_w_ival(b, st, it)
				}
			} else {
				strings.write_byte(b, ' ')
				xcq_w_ival(b, st, u.sides_lisp)
			}
			strings.write_byte(b, ')')
		}
		reach_def := i32(i_u_prop_int(st, ut, "reach"))
		if u.size != 1 { fmt.sbprintf(b, " (size %d)", u.size) }
		if u.reach != reach_def { fmt.sbprintf(b, " (reach %d)", u.reach) }
		if u.usedcells != 0 { fmt.sbprintf(b, " (usedcells %d)", u.usedcells) }
		if u.maxcells != 1 { fmt.sbprintf(b, " (maxcells %d)", u.maxcells) }
		if u.curadvance != -1 { fmt.sbprintf(b, " (curadvance %d)", u.curadvance) }
		if u.population != 1 { fmt.sbprintf(b, " (population %d)", u.population) }
		if len(u.production) > 0 {
			strings.write_string(b, " (production")
			for v in u.production { fmt.sbprintf(b, " %d", v) }
			strings.write_byte(b, ')')
		}
		if u.cp_stash != 0 { fmt.sbprintf(b, " (cp-stash %d)", u.cp_stash) }
		if u.creation_id != 0 { fmt.sbprintf(b, " (creation-id %d)", u.creation_id) }
		if u.act_present {
			fmt.sbprintf(b, " (acp %d) (acp0 %d) (am %d)", u.acp, u.initacp, u.actualmoves)
			if u.nextaction.kind != 0 {
				strings.write_string(b, " (a ")
				xcq_w_action(b, st, u.nextaction)
				strings.write_byte(b, ')')
			}
		}
		if u.plan_present {
			strings.write_string(b, " (plan ")
			strings.write_string(b, xcq_plan_type_name(u.plan_type))
			fmt.sbprintf(b, " %d", u.plan_creation_turn)
			if u.plan_initial_turn != 0 { fmt.sbprintf(b, " (initial-turn %d)", u.plan_initial_turn) }
			if u.plan_final_turn != 0 { fmt.sbprintf(b, " (final-turn %d)", u.plan_final_turn) }
			if u.plan_asleep { strings.write_string(b, " (asleep true)") }
			if u.plan_reserve { strings.write_string(b, " (reserve true)") }
			if u.plan_delayed { strings.write_string(b, " (delayed true)") }
			if u.plan_wait { strings.write_string(b, " (wait true)") }
			if !u.plan_aicontrol { strings.write_string(b, " (ai-control false)") }
			if !u.plan_supply_alarm { strings.write_string(b, " (supply-alarm false)") }
			if u.plan_supply_is_low { strings.write_string(b, " (supply-is-low true)") }
			if u.plan_wait_transport { strings.write_string(b, " (wait-transport true)") }
			if !ival_is_nil(u.plan_maingoal) {
				strings.write_byte(b, ' ')
				xcq_w_goal_into(b, st, "goal", u.plan_maingoal)
			}
			if !ival_is_nil(u.plan_formation) {
				strings.write_byte(b, ' ')
				xcq_w_goal_into(b, st, "formation", u.plan_formation)
			}
			if len(u.tasks) > 0 {
				strings.write_string(b, " (tasks")
				for t in u.tasks {
					strings.write_byte(b, ' ')
					xcq_w_task(b, t)
				}
				strings.write_byte(b, ')')
			}
			strings.write_byte(b, ')')
		}
		strings.write_string(b, ")\n")
	}
}

xcq_export_history_real :: proc(b: ^strings.Builder, st: ^Init_State) {
	for pu in st.past_units {
		fmt.sbprintf(b, "(exu %d ", pu.id)
		gdl.write_symbol(b, xcq_type_name(st, .Unit, int(pu.utype)))
		fmt.sbprintf(b, " %d %d %d", pu.x, pu.y, pu.side_id)
		if pu.z != 0 { fmt.sbprintf(b, " (z %d)", pu.z) }
		if len(pu.name) > 0 {
			strings.write_string(b, " (n ")
			gdl.write_escaped_string(b, pu.name)
			strings.write_byte(b, ')')
		}
		if pu.number != 0 { fmt.sbprintf(b, " (nb %d)", pu.number) }
		strings.write_string(b, ")\n")
	}
	for ev in st.hist_events {
		name := dump_hevt_name(ev.type)
		if name == "unknown" { name = "zz-undefined" }
		fmt.sbprintf(b, "(evt %d %s ", ev.startdate, name)
		if ev.observers == -1 { strings.write_string(b, "all") }
		else { fmt.sbprintf(b, "%d", ev.observers) }
		ndata := 4
		if ev.type >= 0 && int(ev.type) < len(gdl.HEVT_DEFS) {
			ndata = len(gdl.HEVT_DEFS[ev.type].datadescs)
			if ndata > 4 { ndata = 4 }
		}
		for i := 0; i < ndata; i += 1 { fmt.sbprintf(b, " %d", ev.data[i]) }
		strings.write_string(b, ")\n")
	}
}

xcq_export_namers :: proc(b: ^strings.Builder, st: ^Init_State) {
	for ne in st.namer_defs {
		if len(ne.name) == 0 || ival_is_nil(ne.val) { continue }
		strings.write_string(b, "(namer ")
		gdl.write_symbol(b, ne.name)
		strings.write_byte(b, ' ')
		xcq_w_ival(b, st, ne.val)
		strings.write_string(b, ")\n")
	}
}

xcq_export_text :: proc(st: ^Init_State) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "(game-module ")
	gdl.write_escaped_string(&b, st.module)
	strings.write_byte(&b, '\n')
	if len(st.title) > 0 {
		strings.write_string(&b, "  (title ")
		gdl.write_escaped_string(&b, st.title)
		strings.write_string(&b, ")\n")
	}
	if len(st.blurb) > 0 {
		strings.write_string(&b, "  (blurb ")
		gdl.write_escaped_string(&b, st.blurb)
		strings.write_string(&b, ")\n")
	}
	if len(st.version) > 0 {
		strings.write_string(&b, "  (version ")
		gdl.write_escaped_string(&b, st.version)
		strings.write_string(&b, ")\n")
	}
	if len(st.genre) > 0 {
		strings.write_string(&b, "  (genre ")
		gdl.write_escaped_string(&b, st.genre)
		strings.write_string(&b, ")\n")
	}
	strings.write_string(&b, ")\n\n")
	xcq_export_types(&b, st)
	xcq_export_tables(&b, st)
	xcq_export_globals(&b, st)
	xcq_export_scorekeepers(&b, st)
	xcq_export_world_area(&b, st)
	xcq_export_doctrines(&b, st)
	xcq_export_sides(&b, st)
	xcq_export_players(&b, st)
	xcq_export_units(&b, st)
	xcq_export_history_real(&b, st)
	xcq_export_namers(&b, st)
	return strings.clone(strings.to_string(b))
}

xcq_export_file :: proc(st: ^Init_State, path, root: string) -> string {
	resolved, err := save_resolve_path(path, root)
	if err != "" { return err }
	text := xcq_export_text(st)
	data := transmute([]u8)text
	defer delete(text)
	err2 := save_write_atomic(resolved, data)
	delete(resolved)
	return err2
}
