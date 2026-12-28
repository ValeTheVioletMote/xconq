package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M9 event notification / narrative subset ported from kernel/history.c and
// kernel/nlang.c. Notices are captured for headless/API consumers and mirrored
// to stdout when an active display exists, matching skelconq's notify path.

m9_side_name_str :: proc(st: ^Init_State, side_slot: int) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return "" }
	s := &st.sides[side_slot]
	if len(s.name) > 0 { return s.name }
	if len(s.adjective) > 0 { return s.adjective }
	if len(s.pluralnoun) > 0 { return s.pluralnoun }
	if len(s.noun) > 0 { return s.noun }
	return ""
}

m9_side_adjective_str :: proc(st: ^Init_State, side_slot: int) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return "" }
	s := &st.sides[side_slot]
	if len(s.adjective) > 0 { return s.adjective }
	if len(s.noun) > 0 { return s.noun }
	if len(s.pluralnoun) > 0 { return s.pluralnoun }
	if len(s.name) > 0 { return s.name }
	return ""
}

m9_side_desig_str :: proc(st: ^Init_State, side_slot: int) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return "nullside" }
	return fmt.aprintf("s%d %s", st.sides[side_slot].id, m9_side_name_str(st, side_slot))
}

m9_side_slot_by_id :: proc(st: ^Init_State, id: i32) -> int {
	for s, i in st.sides {
		if s.id == id { return i }
	}
	return -1
}

m9_capitalize :: proc(s: string) -> string {
	if len(s) == 0 { return s }
	c := s[0]
	if c >= 'a' && c <= 'z' {
		return fmt.aprintf("%c%s", c - 32, s[1:])
	}
	return strings.clone(s)
}

m9_print_notice_line :: proc(st: ^Init_State, side_slot: int, msg: string) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	line := fmt.aprintf("To s%d %s: %s", st.sides[side_slot].id,
		m9_side_name_str(st, side_slot), msg)
	if !st.quiet_notices { fmt.println(line) }
	append(&st.notices, line)
}

m9_maybe_mention_date :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	turn := i32(init_globals_get_int(st, "turn"))
	s := &st.sides[side_slot]
	if s.last_notice_date == turn { return false }
	s.last_notice_date = turn
	date := fmt.aprintf("Turn%4d:", turn)
	m9_print_notice_line(st, side_slot, date)
	delete(date)
	return true
}

m9_notify_side :: proc(st: ^Init_State, side_slot: int, msg: string) {
	if !sc_side_has_display(st, side_slot) { return }
	_ = m9_maybe_mention_date(st, side_slot)
	cap := m9_capitalize(msg)
	m9_print_notice_line(st, side_slot, cap)
	delete(cap)
}

m9_notify_all_sides :: proc(st: ^Init_State, msg: string) {
	for si := 0; si < len(st.sides); si += 1 {
		if sc_side_has_display(st, si) {
			m9_notify_side(st, si, msg)
		}
	}
}

m9_hevt_name_index :: proc(name: string) -> i32 {
	for def, i in gdl.HEVT_DEFS {
		if def.name == name { return i32(i) }
	}
	return -1
}

m9_find_past_unit_index :: proc(st: ^Init_State, pid: i32) -> int {
	for pu, i in st.past_units {
		if pu.id == pid { return i }
	}
	return -1
}

m9_past_unit_handle_slot :: proc(st: ^Init_State, side_slot: int, pu: ^I_Past_Unit) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	side2 := m9_side_slot_by_id(st, pu.side_id)
	if side2 < 0 {
		strings.write_string(&b, "the ")
	} else if side2 == side_slot {
		strings.write_string(&b, "your ")
	} else {
		strings.write_string(&b, m9_side_adjective_str(st, side2))
		strings.write_byte(&b, ' ')
	}
	ut := int(pu.utype)
	un := ""
	if ut >= 0 && ut < len(st.units_def.rows) {
		un = i_u_prop_str(st, ut, "name")
		if len(un) == 0 { un = itypes_type_name(&st.units_def, i32(ut)) }
	}
	if len(pu.name) > 0 {
		fmt.sbprintf(&b, "%s %s", un, pu.name)
	} else if pu.number > 0 {
		fmt.sbprintf(&b, "%d%s %s", pu.number, ordinal_suffix_simple(pu.number), un)
	} else {
		strings.write_string(&b, un)
	}
	return strings.clone(strings.to_string(b))
}

m9_past_unit_handle :: proc(st: ^Init_State, side_slot: int, pid: i32) -> string {
	i := m9_find_past_unit_index(st, pid)
	if i >= 0 { return m9_past_unit_handle_slot(st, side_slot, &st.past_units[i]) }
	return fmt.aprintf("%d??", pid)
}

m9_hevt_sprite_desc_from_list :: proc(st: ^Init_State, side_slot: int, lis: I_Val, ev: I_Hist_Event) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if lis.kind == .List {
		for item in lis.list {
			if item.kind == .Text {
				strings.write_string(&b, item.text)
			} else if item.kind == .Int || item.kind == .Fixed {
				n, _ := ival_as_num(item)
				if n >= 0 && n <= 3 {
					if ev.type == 28 || ev.type == 25 {
						pi := m9_find_past_unit_index(st, ev.data[0])
						if pi >= 0 {
							ph := m9_past_unit_handle_slot(st, side_slot, &st.past_units[pi])
							strings.write_string(&b, ph)
							delete(ph)
						} else {
							fmt.sbprintf(&b, "%d?", ev.data[0])
						}
					}
				} else {
					fmt.sbprintf(&b, " ??%d?? ", n)
				}
			} else {
				strings.write_string(&b, " ????? ")
			}
		}
	}
	return strings.clone(strings.to_string(b))
}

ordinal_suffix_simple :: proc(n: i32) -> string {
	m := n % 100
	if m == 11 || m == 12 || m == 13 { return "th" }
	switch n % 10 {
	case 1: return "st"
	case 2: return "nd"
	case 3: return "rd"
	}
	return "th"
}

m9_pattern_matches_event :: proc(st: ^Init_State, pat: I_Val, ev: I_Hist_Event) -> bool {
	if pat.kind != .List || len(pat.list) == 0 || pat.list[0].kind != .Sym { return false }
	if m9_hevt_name_index(pat.list[0].text) != ev.type { return false }
	for i := 1; i < len(pat.list); i += 1 {
		sub := pat.list[i]
		if sub.kind != .Sym { return false }
		switch ev.type {
		case 28, 25:
			u := init_utype_from_name(st, sub.text)
			pi := m9_find_past_unit_index(st, ev.data[0])
			return pi >= 0 && int(st.past_units[pi].utype) == u
		case:
			return false
		}
	}
	return true
}

m9_sprint_lisp_short :: proc(st: ^Init_State, v: I_Val, maxlen: int) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	m9_sprint_ival(st, &b, v, true)
	s := strings.to_string(b)
	if maxlen > 0 && len(s) > maxlen { return strings.clone(s[:maxlen]) }
	return strings.clone(s)
}

m9_sprint_ival :: proc(st: ^Init_State, b: ^strings.Builder, v: I_Val, quoted_strings: bool) {
	#partial switch v.kind {
	case .Nil:
		strings.write_string(b, "nil")
	case .Int, .Fixed, .Roll:
		fmt.sbprintf(b, "%d", v.int)
	case .Text:
		if quoted_strings { strings.write_byte(b, '"') }
		strings.write_string(b, v.text)
		if quoted_strings { strings.write_byte(b, '"') }
	case .Sym, .Namer:
		strings.write_string(b, v.text)
	case .Type:
		strings.write_string(b, "t")
		fmt.sbprintf(b, "%d", v.type_id)
	case .List:
		strings.write_byte(b, '(')
		for it, i in v.list {
			if i > 0 { strings.write_byte(b, ' ') }
			m9_sprint_ival(st, b, it, quoted_strings)
		}
		strings.write_byte(b, ')')
	}
}

m9_event_desc_from_list :: proc(st: ^Init_State, side_slot: int, lis: I_Val, ev: I_Hist_Event) -> string {
	return m9_hevt_sprite_desc_from_list(st, side_slot, lis, ev)
}

m9_historical_event_desc :: proc(st: ^Init_State, side_slot: int, ev: I_Hist_Event) -> string {
	// Event narratives first.
	narr := init_globals_get_lisp(st, "event-narratives")
	defer ival_destroy(&narr)
	if narr.kind == .List {
		for head in narr.list {
			if head.kind != .List || len(head.list) == 0 { continue }
			pattern := head.list[0]
			text: I_Val = head.list[1] if len(head.list) > 1 else ival_nil()
			matched := false
			if pattern.kind == .Sym && m9_hevt_name_index(pattern.text) == ev.type {
				matched = true
			} else if pattern.kind == .List && m9_pattern_matches_event(st, pattern, ev) {
				matched = true
			}
			if matched {
				if text.kind == .Text { return strings.clone(text.text) }
				if pattern.kind == .List {
					return m9_event_desc_from_list(st, side_slot, text, ev)
				}
				return m9_sprint_lisp_short(st, text, 50)
			}
		}
	}
	data0 := ev.data[0]; data1 := ev.data[1]; data2 := ev.data[2]
	other := m9_side_slot_by_id(st, data0)
	switch ev.type {
	case 2: return strings.clone("we started recording events")
	case 3: return strings.clone("we stopped recording events")
	case 4: return strings.clone("we started the game")
	case 5: return strings.clone("we saved the game")
	case 6: return strings.clone("we restarted the game")
	case 7: return strings.clone("we ended the game")
	case 8:
		who := "you" if other == side_slot else m9_side_name_str(st, other)
		return fmt.aprintf("%s joined the game", who)
	case 9:
		who := "you" if other == side_slot else m9_side_name_str(st, other)
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		fmt.sbprintf(&b, "%s lost!", who)
		if data1 == -1 { strings.write_string(&b, " (resigned)") }
		else if data1 == -2 { strings.write_string(&b, " (self-unit died)") }
		else if data1 > 0 { fmt.sbprintf(&b, " (scorekeeper %d)", data1) }
		else { strings.write_string(&b, " (don't know why)") }
		return strings.clone(strings.to_string(b))
	case 10:
		who := "you" if other == side_slot else m9_side_name_str(st, other)
		return fmt.aprintf("%s withdrew!", who)
	case 11:
		who := "you" if other == side_slot else m9_side_name_str(st, other)
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		fmt.sbprintf(&b, "%s won!", who)
		if data1 > 0 { fmt.sbprintf(&b, " (scorekeeper %d)", data1) }
		else { strings.write_string(&b, " (don't know why)") }
		return strings.clone(strings.to_string(b))
	case 12, 13:
		who := "you" if other == side_slot else m9_side_name_str(st, other)
		verb := "created" if ev.type == 12 else "completed"
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		fmt.sbprintf(&b, "%s %s ", who, verb)
		slot := action_find_unit_alive(st, data1)
		if slot >= 0 {
			uh := m9_unit_handle_slot(st, side_slot, slot)
			strings.write_string(&b, uh)
			delete(uh)
		} else {
			ph := m9_past_unit_handle(st, side_slot, data1)
			strings.write_string(&b, ph)
			delete(ph)
		}
		return strings.clone(strings.to_string(b))
	case 16:
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		slot := i_find_unit_by_id(st, data0)
		if slot >= 0 {
			uh := m9_unit_handle_slot(st, side_slot, slot)
			strings.write_string(&b, uh)
			delete(uh)
		} else {
			ph := m9_past_unit_handle(st, side_slot, data0)
			strings.write_string(&b, ph)
			delete(ph)
		}
		fmt.sbprintf(&b, " damaged (%d -> %d hp)", data1, data2)
		return strings.clone(strings.to_string(b))
	case 17: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		s1 := i_find_unit_by_id(st, data1)
		if s1 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s1)
			strings.write_string(&b, h); delete(h)
		} else if data1 == 0 {
			strings.write_string(&b, "somebody")
		} else {
			h := m9_past_unit_handle(st, side_slot, data1)
			strings.write_string(&b, h); delete(h)
		}
		strings.write_string(&b, " captured ")
		s0 := i_find_unit_by_id(st, data0)
		if s0 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s0)
			strings.write_string(&b, h); delete(h)
		} else {
			h := m9_past_unit_handle(st, side_slot, data0)
			strings.write_string(&b, h); delete(h)
		}
		return strings.clone(strings.to_string(b))
	}
	case 20: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		s0 := i_find_unit_by_id(st, data0)
		if s0 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s0)
			strings.write_string(&b, h); delete(h)
		} else {
			h := m9_past_unit_handle(st, side_slot, data0)
			strings.write_string(&b, h); delete(h)
		}
		strings.write_string(&b, " surrendered to ")
		s1 := i_find_unit_by_id(st, data1)
		if s1 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s1)
			strings.write_string(&b, h); delete(h)
		} else if data1 == 0 {
			strings.write_string(&b, "somebody")
		} else {
			h := m9_past_unit_handle(st, side_slot, data1)
			strings.write_string(&b, h); delete(h)
		}
		return strings.clone(strings.to_string(b))
	}
	case 18: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		if data1 >= 0 {
			side2 := m9_side_slot_by_id(st, data1)
			who := "you" if side2 == side_slot else m9_side_name_str(st, side2)
			strings.write_string(&b, who)
		} else {
			strings.write_string(&b, "somebody")
		}
		strings.write_string(&b, " acquired ")
		s0 := i_find_unit_by_id(st, data0)
		if s0 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s0)
			strings.write_string(&b, h); delete(h)
		} else {
			h := m9_past_unit_handle(st, side_slot, data0)
			strings.write_string(&b, h); delete(h)
		}
		return strings.clone(strings.to_string(b))
	}
	case 19: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		s0 := i_find_unit_by_id(st, data0)
		if s0 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s0)
			strings.write_string(&b, h); delete(h)
		} else {
			h := m9_past_unit_handle(st, side_slot, data0)
			strings.write_string(&b, h); delete(h)
		}
		strings.write_string(&b, " revolted")
		if data1 >= 0 {
			side2 := m9_side_slot_by_id(st, data1)
			who := "you" if side2 == side_slot else m9_side_name_str(st, side2)
			fmt.sbprintf(&b, ", went over to %s", who)
		}
		return strings.clone(strings.to_string(b))
	}
	case 21, 22, 23, 24, 25, 27, 28, 29, 30, 31, 32, 33:
		ph := m9_past_unit_handle(st, side_slot, data0)
		suffix := ""
		switch ev.type {
		case 21: suffix = " was destroyed"
		case 22: suffix = " was wrecked"
		case 23: suffix = " died in an accident"
		case 24: suffix = " was wrecked in an accident"
		case 25: suffix = " vanished"
		case 27: suffix = " was disbanded"
		case 28: suffix = " starved to death"
		case 29: suffix = " died from excessive temperature"
		case 30: suffix = " died in damaging terrain"
		case 31: suffix = " was wrecked in damaging terrain"
		case 32: suffix = " merged into another"
		case 33: suffix = " left the world"
		}
		out := fmt.aprintf("%s%s", ph, suffix)
		delete(ph)
		return out
	case 26: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		ph := m9_past_unit_handle(st, side_slot, data0)
		strings.write_string(&b, ph); delete(ph)
		strings.write_string(&b, " was used to garrison ")
		s1 := i_find_unit_by_id(st, data1)
		if s1 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s1)
			strings.write_string(&b, h); delete(h)
		} else {
			pi := m9_find_past_unit_index(st, data1)
			if pi >= 0 {
				h := m9_past_unit_handle_slot(st, side_slot, &st.past_units[pi])
				strings.write_string(&b, h); delete(h)
			} else {
				strings.write_string(&b, "?????")
			}
		}
		return strings.clone(strings.to_string(b))
	}
	case 34: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		pi := m9_find_past_unit_index(st, data0)
		s1 := action_find_unit_alive(st, data1)
		if pi >= 0 {
			h := m9_past_unit_handle_slot(st, side_slot, &st.past_units[pi])
			strings.write_string(&b, h); delete(h)
		} else if s1 >= 0 {
			h := m9_unit_handle_slot(st, side_slot, s1)
			strings.write_string(&b, h); delete(h)
		}
		fmt.sbprintf(&b, " changed into a %s", m9_unit_type_name(st, int(data2)))
		return strings.clone(strings.to_string(b))
	}
	case 35: {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		ph := m9_past_unit_handle(st, side_slot, data0)
		strings.write_string(&b, ph); delete(ph)
		s1 := action_find_unit_alive(st, data1)
		if s1 >= 0 {
			if len(st.units[s1].name) > 0 {
				fmt.sbprintf(&b, " changed name to %s", st.units[s1].name)
			} else {
				strings.write_string(&b, " became anonymous")
			}
		} else {
			pi := m9_find_past_unit_index(st, data1)
			if pi >= 0 {
				if len(st.past_units[pi].name) > 0 {
					fmt.sbprintf(&b, " changed name to %s", st.past_units[pi].name)
				} else {
					strings.write_string(&b, " became anonymous")
				}
			} else {
				strings.write_string(&b, " no name change???")
			}
		}
		return strings.clone(strings.to_string(b))
	}
	}
	name := "unknown"
	if ev.type >= 0 && int(ev.type) < len(gdl.HEVT_DEFS) {
		name = gdl.HEVT_DEFS[ev.type].name
	}
	return fmt.aprintf("?????????? \"%s\" ??????????", name)
}


m9_unit_type_name :: proc(st: ^Init_State, ut: int) -> string {
	if ut >= 0 && ut < len(st.units_def.rows) {
		n := i_u_prop_str(st, ut, "name")
		if len(n) > 0 { return n }
		return itypes_type_name(&st.units_def, i32(ut))
	}
	return "?"
}

m9_side_adj_is_genitive :: proc(adj: string) -> bool {
	if len(adj) < 2 { return false }
	tail := adj[len(adj)-2:]
	return tail == "'s" || tail == "s'" || tail == "z'"
}

m9_unit_handle_fields :: proc(
	st: ^Init_State,
	side_slot: int,
	utype: int,
	side2: int,
	unit_name: string,
	x, y: i32,
	number: i32,
	is_self: bool,
) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	sidebuf := strings.builder_make()
	defer strings.builder_destroy(&sidebuf)
	if side2 == side_slot {
		strings.write_string(&sidebuf, "your")
	} else if side2 >= 0 && side2 < len(st.sides) {
		adj := m9_side_adjective_str(st, side2)
		if !m9_side_adj_is_genitive(adj) { strings.write_string(&sidebuf, "the ") }
		strings.write_string(&sidebuf, adj)
	}
	fmtv := i_u_prop_lisp(st, utype, "description-format")
	defer ival_destroy(&fmtv)
	if !ival_is_nil(fmtv) {
		if fmtv.kind == .List {
			for it in fmtv.list {
				if it.kind == .Text {
					strings.write_string(&b, it.text)
				} else if it.kind == .Sym {
					switch it.text {
					case "name":
						if len(unit_name) > 0 { strings.write_string(&b, unit_name) }
						else { strings.write_string(&b, "anon") }
					case "position":
						fmt.sbprintf(&b, "%d,%d", x, y)
					case "side":
						strings.write_string(&b, strings.to_string(sidebuf))
					case "type":
						strings.write_string(&b, m9_unit_type_name(st, utype))
					case "side-name":
						strings.write_string(&b, m9_side_name_str(st, side2))
					case "side-adjective":
						strings.write_string(&b, m9_side_adjective_str(st, side2))
					case:
						strings.write_string(&b, "??description-format??")
					}
				} else {
					strings.write_string(&b, "??description-format??")
				}
			}
		}
		return strings.clone(strings.to_string(b))
	}
	strings.write_string(&b, strings.to_string(sidebuf))
	strings.write_byte(&b, ' ')
	utname := m9_unit_type_name(st, utype)
	if is_self {
		mobile := i_u_prop_int(st, utype, "speed") > 0
		advanced := i_u_prop_int(st, utype, "advanced") != 0
		if mobile && !advanced { strings.write_string(&b, "leader ") }
		else { strings.write_string(&b, "capital ") }
		if len(unit_name) > 0 {
			strings.write_string(&b, unit_name)
		} else if number > 0 {
			fmt.sbprintf(&b, "%d%s %s", number, ordinal_suffix_simple(number), utname)
		} else {
			strings.write_string(&b, utname)
		}
	} else {
		if len(unit_name) > 0 {
			fmt.sbprintf(&b, "%s %s", utname, unit_name)
		} else if number > 0 {
			fmt.sbprintf(&b, "%d%s %s", number, ordinal_suffix_simple(number), utname)
		} else {
			strings.write_string(&b, utname)
		}
	}
	return strings.clone(strings.to_string(b))
}

m9_unit_handle_slot :: proc(st: ^Init_State, side_slot: int, slot: int) -> string {
	u := &st.units[slot]
	if !u.used || !u.alive { return fmt.aprintf("dead #%d", u.id) }
	side2 := int(u.side)
	is_self := side2 >= 0 && side2 < len(st.sides) && int(st.sides[side2].self_unit) == slot
	return m9_unit_handle_fields(st, side_slot, int(u.utype), side2, u.name,
		u.x, u.y, u.number, is_self)
}

// Build a fog-safe handle for a stored unit view using only view-visible
// fields (type/side/name/position), never live hidden unit details.
m9_unit_handle_from_view :: proc(
	st: ^Init_State,
	viewer_side_slot: int,
	utype: i32,
	side_id: i32,
	unit_name: string,
	x, y: i32,
) -> string {
	side2 := m9_side_slot_by_id(st, side_id)
	return m9_unit_handle_fields(st, viewer_side_slot, int(utype), side2,
		unit_name, x, y, 0, false)
}

m9_unit_handle_dead_or_alive :: proc(st: ^Init_State, side_slot: int, uid: i32) -> string {
	slot := i_find_unit_by_id(st, uid)
	if slot >= 0 { return m9_unit_handle_slot(st, side_slot, slot) }
	return m9_past_unit_handle(st, side_slot, uid)
}

m9_unit_handle_live :: proc(st: ^Init_State, side_slot: int, uid: i32) -> string {
	slot := action_find_unit_alive(st, uid)
	if slot >= 0 { return m9_unit_handle_slot(st, side_slot, slot) }
	return m9_past_unit_handle(st, side_slot, uid)
}

m9_unit_handle_basic :: proc(st: ^Init_State, side_slot: int, uid: i32) -> string {
	return m9_unit_handle_live(st, side_slot, uid)
}

m9_past_handle_basic :: proc(st: ^Init_State, side_slot: int, pid: i32) -> string {
	return m9_past_unit_handle(st, side_slot, pid)
}

m9_plural_form :: proc(word: string) -> string {
	if len(word) == 0 { return strings.clone("") }
	endch := word[len(word)-1]
	nextend := word[len(word)-2] if len(word) > 1 else byte(0)
	if endch == 'h' || endch == 's' || (endch == 'e' && nextend == 's') {
		return strings.clone(word)
	}
	return fmt.aprintf("%ss", word)
}

m9_short_side_title :: proc(st: ^Init_State, side_slot: int) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return strings.clone(" - ") }
	s := &st.sides[side_slot]
	if len(s.name) > 0 { return strings.clone(s.name) }
	if len(s.pluralnoun) > 0 { return fmt.aprintf("the %s", s.pluralnoun) }
	if len(s.noun) > 0 {
		pl := m9_plural_form(s.noun)
		defer delete(pl)
		return fmt.aprintf("the %s", pl)
	}
	if len(s.adjective) > 0 { return fmt.aprintf("the %s side", s.adjective) }
	return strings.clone(" - ")
}

// Historical nlang.c short_side_title_with_adjective(side, NULL).
m9_short_side_title_with_adjective :: proc(st: ^Init_State, side_slot: int, adjective: string) -> string {
	if side_slot < 0 || side_slot >= len(st.sides) { return strings.clone(" - ") }
	s := &st.sides[side_slot]
	if len(s.name) > 0 {
		if len(adjective) == 0 { return strings.clone(s.name) }
		return fmt.aprintf("%s %s", adjective, s.name)
	}
	body := ""
	has_body := false
	if len(s.pluralnoun) > 0 { body = s.pluralnoun; has_body = true }
	else if len(s.noun) > 0 { body = s.noun; has_body = true }
	else if len(s.adjective) > 0 { body = s.adjective; has_body = true }
	if !has_body { return strings.clone(" - ") }
	if len(adjective) > 0 {
		if len(s.adjective) > 0 && len(s.pluralnoun) == 0 && len(s.noun) == 0 {
			return fmt.aprintf("the %s %s side", adjective, s.adjective)
		}
		return fmt.aprintf("the %s %s", adjective, body)
	}
	if len(s.adjective) > 0 && len(s.pluralnoun) == 0 && len(s.noun) == 0 {
		return fmt.aprintf("the %s side", s.adjective)
	}
	return fmt.aprintf("the %s", body)
}

m9_short_side_title_plural_p :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	s := &st.sides[side_slot]
	if len(s.name) > 0 { return false }
	if len(s.pluralnoun) > 0 { return true }
	if len(s.noun) > 0 { return true }
	return false
}

// Historical nlang.c notify_all_of_resignation(side, side2).
m9_notify_all_of_resignation :: proc(st: ^Init_State, side_slot, side2_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	title := m9_short_side_title_with_adjective(st, side_slot, "")
	defer delete(title)
	verb := "are" if m9_short_side_title_plural_p(st, side_slot) else "is"
	msg1 := fmt.aprintf("%s %s giving up!", title, verb)
	defer delete(msg1)
	msg2 := ""
	if side2_slot >= 0 && side2_slot < len(st.sides) {
		t2 := m9_short_side_title(st, side2_slot)
		msg2 = fmt.aprintf("... and donating everything to %s!", t2)
		delete(t2)
	}
	defer if len(msg2) > 0 { delete(msg2) }
	for si := 0; si < len(st.sides); si += 1 {
		if si == side_slot { continue }
		m9_notify_side(st, si, msg1)
		if len(msg2) > 0 { m9_notify_side(st, si, msg2) }
	}
}

m9_type_matches_symbol :: proc(st: ^Init_State, sym: I_Val, utype: int) -> bool {
	if sym.kind != .Sym { return false }
	if sym.text == "u*" { return true }
	uname := m9_unit_type_name(st, utype)
	if sym.text == uname { return true }
	ev, ok := init_env_get(st, sym.text)
	if !ok { return false }
	defer ival_destroy(&ev)
	if ev.kind == .Sym && ev.text == uname { return true }
	if ev.kind == .Type && ev.type_kind == .Unit && int(ev.type_id) == utype { return true }
	if ev.kind == .List {
		for it in ev.list {
			if it.kind == .Sym && it.text == uname { return true }
			if it.kind == .Type && it.type_kind == .Unit && int(it.type_id) == utype { return true }
		}
	}
	return false
}

m9_combat_desc_from_list :: proc(st: ^Init_State, side_slot: int, lis: I_Val, unit1, unit2: int) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if lis.kind == .List {
		for item in lis.list {
			if item.kind == .Text {
				strings.write_string(&b, item.text)
			} else if item.kind == .Sym {
				switch item.text {
				case "actor":
					if unit1 >= 0 && unit1 < len(st.units) {
						h := m9_unit_handle_slot(st, side_slot, unit1)
						strings.write_string(&b, h); delete(h)
					} else {
						strings.write_string(&b, "???")
					}
				case "actee":
					if unit2 >= 0 && unit2 < len(st.units) {
						h := m9_unit_handle_slot(st, side_slot, unit2)
						strings.write_string(&b, h); delete(h)
					} else {
						strings.write_string(&b, "???")
					}
				case:
					fmt.sbprintf(&b, " ??%s?? ", item.text)
				}
			} else if item.kind == .Int || item.kind == .Fixed {
				n, _ := ival_as_num(item)
				fmt.sbprintf(&b, "%d", n)
			} else {
				strings.write_string(&b, " ????? ")
			}
		}
	}
	return strings.clone(strings.to_string(b))
}

// Port of kernel/nlang.c report_combat/notify_combat including action-notices.
m9_report_combat :: proc(st: ^Init_State, atker_slot, other_slot: int, kind: string) {
	notices := init_globals_get_lisp(st, "action-notices")
	defer ival_destroy(&notices)
	found := false
	msgdesc := ival_nil()
	if notices.kind == .List {
		for head in notices.list {
			if head.kind != .List || len(head.list) == 0 { continue }
			pat := head.list[0]
			if pat.kind == .Sym && pat.text == kind {
				found = true
				msgdesc = head.list[1] if len(head.list) > 1 else ival_nil()
				break
			}
			if pat.kind == .List && len(pat.list) >= 3 && pat.list[0].kind == .Sym &&
				pat.list[0].text == kind {
				u1 := int(st.units[atker_slot].utype) if atker_slot >= 0 && atker_slot < len(st.units) else -1
				u2 := int(st.units[other_slot].utype) if other_slot >= 0 && other_slot < len(st.units) else -1
				if u1 >= 0 && u2 >= 0 &&
					m9_type_matches_symbol(st, pat.list[1], u1) &&
					m9_type_matches_symbol(st, pat.list[2], u2) {
					found = true
					msgdesc = head.list[1] if len(head.list) > 1 else ival_nil()
					break
				}
			}
		}
	}
	if found {
		for si := 0; si < len(st.sides); si += 1 {
			if !sc_side_has_display(st, si) { continue }
			vis := st.view_sim.see_all
			if !vis && atker_slot >= 0 && atker_slot < len(st.units) && int(st.units[atker_slot].side) == si { vis = true }
			if !vis && other_slot >= 0 && other_slot < len(st.units) && int(st.units[other_slot].side) == si { vis = true }
			if !vis { continue }
			msg := ""
			if msgdesc.kind == .Text {
				msg = strings.clone(msgdesc.text)
			} else if msgdesc.kind == .List {
				msg = m9_combat_desc_from_list(st, si, msgdesc, atker_slot, other_slot)
			} else {
				msg = m9_sprint_lisp_short(st, msgdesc, 50)
			}
			m9_notify_side(st, si, msg)
			delete(msg)
		}
		return
	}
	swap := false
	fmtstr := kind
	switch kind {
	case "destroy": fmtstr = "%s destroys %s!"
	case "destroy-occupant": fmtstr = " - and destroys occupant %s!"; swap = true
	case "hit": fmtstr = "%s hits %s!"
	case "hit-occupant": fmtstr = " - and hits occupant %s!"; swap = true
	case "miss-fire": fmtstr = "%s fires at %s."
	case "miss-attack": fmtstr = "%s attacks %s."
	case "miss-occupant": return
	case "resist": fmtstr = "%s resists capture by %s!"; swap = true
	case "resist/slaughter": fmtstr = "%s resists capture; %s slaughtered!"; swap = true
	case "capture": fmtstr = "%s captures %s!"
	case "liberate": fmtstr = "%s liberates %s!"
	case "escape": fmtstr = "%s escapes!"; swap = true
	case "retreat": fmtstr = "%s retreats!"; swap = true
	case "detonate": fmtstr = "%s detonates!"
	}
	u1, u2 := atker_slot, other_slot
	if swap { u1, u2 = other_slot, atker_slot }
	for si := 0; si < len(st.sides); si += 1 {
		if !sc_side_has_display(st, si) { continue }
		vis := st.view_sim.see_all
		if !vis && atker_slot >= 0 && atker_slot < len(st.units) && int(st.units[atker_slot].side) == si { vis = true }
		if !vis && other_slot >= 0 && other_slot < len(st.units) && int(st.units[other_slot].side) == si { vis = true }
		if !vis { continue }
		h1 := "???"
		h2 := ""
		owned1 := false
		owned2 := false
		if u1 >= 0 && u1 < len(st.units) {
			h1 = m9_unit_handle_slot(st, si, u1)
			owned1 = true
		}
		if u2 >= 0 && u2 < len(st.units) {
			h2 = m9_unit_handle_slot(st, si, u2)
			owned2 = true
		}
		nargs := 0
		for j := 0; j + 1 < len(fmtstr); j += 1 {
			if fmtstr[j] == '%' && fmtstr[j+1] == 's' { nargs += 1; j += 1 }
		}
		msg := fmt.aprintf(fmtstr, h1, h2) if nargs >= 2 else fmt.aprintf(fmtstr, h1)
		if owned1 { delete(h1) }
		if owned2 { delete(h2) }
		m9_notify_side(st, si, msg)
		delete(msg)
	}
}

m9_notify_event :: proc(st: ^Init_State, ev: I_Hist_Event) {
	if ev.observers == 0 { return }
	// Event notices table first.
	notices := init_globals_get_lisp(st, "event-notices")
	defer ival_destroy(&notices)
	for side_slot := 0; side_slot < len(st.sides); side_slot += 1 {
		if !sc_side_has_display(st, side_slot) { continue }
		if ev.observers != -1 {
			if side_slot >= 64 || (i64(ev.observers) & (i64(1) << u32(st.sides[side_slot].id))) == 0 { continue }
		}
		// update_event_display in skelconq prints these plain lines.
		if ev.type == 9 {
			data_slot := m9_side_slot_by_id(st, ev.data[0])
			ds := m9_side_desig_str(st, data_slot)
			if !st.quiet_notices { fmt.printf("%s lost!\n", ds) }
			delete(ds)
		} else if ev.type == 11 {
			data_slot := m9_side_slot_by_id(st, ev.data[0])
			ds := m9_side_desig_str(st, data_slot)
			if !st.quiet_notices { fmt.printf("%s won!\n", ds) }
			delete(ds)
		}
		matched := false
		if notices.kind == .List {
			for head in notices.list {
				if head.kind != .List || len(head.list) == 0 { continue }
				pattern := head.list[0]
				text: I_Val = head.list[1] if len(head.list) > 1 else ival_nil()
				direct := false
				listpat := false
				if pattern.kind == .Sym && m9_hevt_name_index(pattern.text) == ev.type {
					direct = true
				} else if pattern.kind == .List && m9_pattern_matches_event(st, pattern, ev) {
					listpat = true
				}
				if direct || listpat {
					msg := ""
					if text.kind == .Text {
						msg = strings.clone(text.text)
					} else if listpat {
						msg = m9_event_desc_from_list(st, side_slot, text, ev)
					} else {
						msg = m9_sprint_lisp_short(st, text, 50)
					}
					m9_notify_side(st, side_slot, msg)
					delete(msg)
					matched = true
					break
				}
			}
		}
		if matched { continue }
		switch ev.type {
		case 9:
			other := m9_side_slot_by_id(st, ev.data[0])
			if other == side_slot {
				m9_notify_side(st, side_slot, "You lost!")
			} else {
				// Reproduce notify()/side_desig static-buffer aliasing: the
				// argument string is formatted from the shared buffer after
				// maybe_mention_date() may have overwritten it with the
				// receiving side's designator.
				desig := m9_side_desig_str(st, other)
				had_date := st.sides[side_slot].last_notice_date != i32(init_globals_get_int(st, "turn"))
				if had_date {
					delete(desig)
					desig = m9_side_desig_str(st, side_slot)
				}
				msg := fmt.aprintf("%s lost!", desig)
				m9_notify_side(st, side_slot, msg)
				delete(desig)
				delete(msg)
			}
		case 11:
			other := m9_side_slot_by_id(st, ev.data[0])
			if other == side_slot {
				m9_notify_side(st, side_slot, "You won!")
			} else {
				desig := m9_side_desig_str(st, other)
				had_date := st.sides[side_slot].last_notice_date != i32(init_globals_get_int(st, "turn"))
				if had_date {
					delete(desig)
					desig = m9_side_desig_str(st, side_slot)
				}
				msg := fmt.aprintf("%s won!", desig)
				m9_notify_side(st, side_slot, msg)
				delete(desig)
				delete(msg)
			}
		case 12, 13:
			other := m9_side_slot_by_id(st, ev.data[0])
			slot := action_find_unit_alive(st, ev.data[1])
			if slot < 0 { break }
			verb := "created" if ev.type == 12 else "completed"
			if other == side_slot {
				uh := m9_unit_handle_slot(st, side_slot, slot)
				msg := fmt.aprintf("You %s %s.", verb, uh)
				delete(uh)
				m9_notify_side(st, side_slot, msg)
				delete(msg)
			} else {
				ds := m9_side_desig_str(st, other)
				uh := m9_unit_handle_slot(st, other, slot)
				msg := fmt.aprintf("%s %s %s.", ds, verb, uh)
				delete(ds); delete(uh)
				m9_notify_side(st, side_slot, msg)
				delete(msg)
			}
		}
	}
}
