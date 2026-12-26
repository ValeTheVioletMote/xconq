package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M15 headless UI-facing queries. All map/unit/side/action data used by the
// renderer and UI controller flows through these authoritative helpers so no
// rule or visibility logic is duplicated in UI code.

UI_Cell_Info :: struct {
	in_area:      bool,
	visible:      bool,
	covered:      bool,
	terrain_type: i32,
	terrain_name: string, // borrowed
	terrain_image: string, // borrowed
	elevation:    i32,
	has_people:   bool,
	people_side:  i32,
	has_control:  bool,
	control_side: i32,
	temperature:  i32,
	clouds:       i32,
	wind:         i32,
	feature_id:   i32,
}

UI_Feature_Info :: struct {
	id:       i32,
	feattype: string, // borrowed
	name:     string, // borrowed
	x:        i32,
	y:        i32,
	size:     i32,
	xmin:     i32,
	xmax:     i32,
	ymin:     i32,
	ymax:     i32,
}

UI_Unit_Sprite :: struct {
	uid:        i32,
	utype:      i32,
	utype_name: string, // borrowed
	image_name: string, // borrowed from runtime/image prop; may be owned when explicit
	image_owned: bool,
	x:          i32,
	y:        i32,
	side_id:    i32,
	is_own:     bool,
	visible:    bool,
}

ui_unit_image_name :: proc(st: ^Init_State, utype: i32) -> string {
	if utype < 0 || int(utype) >= len(st.units_def.rows) { return "" }
	// Historical unit image-name is a lisp property (string or list of
	// alternative image names), not a plain string table entry.
	if idx, ok := st.units_def.lisp_index["image-name"]; ok &&
	   int(utype) < len(st.units_def.lisps[idx].values) {
		lv := &st.units_def.lisps[idx].values[int(utype)]
		if lv.kind == .List {
			for &it in lv.list {
				if s, sok := ival_as_text(it); sok && len(s) > 0 { return s }
			}
		} else if s, sok := ival_as_text(lv^); sok && len(s) > 0 {
			return s
		}
	}
	name := i_u_prop_str(st, int(utype), "image-name")
	if len(name) > 0 { return name }
	name = i_u_prop_str(st, int(utype), "short-name")
	if len(name) > 0 { return name }
	return st.units_def.rows[utype].name
}

runtime_ui_terrain_image :: proc(rt: ^Runtime, terrain_type: i32) -> string {
	st := &rt.st
	if terrain_type < 0 || int(terrain_type) >= len(st.terrain.rows) { return "" }
	img := i_t_prop_str(st, int(terrain_type), "image-name")
	if len(img) > 0 { return img }
	return st.terrain.rows[terrain_type].name
}

runtime_ui_cell_info :: proc(rt: ^Runtime, p: ^Side_Projection, x, y: i32) -> UI_Cell_Info {
	st := &rt.st
	info := UI_Cell_Info{terrain_type = -1, people_side = -1, control_side = -1, feature_id = 0}
	if !i_in_area(st, x, y) { return info }
	info.in_area = true
	w := int(p.geometry.width)
	idx := int(i_wrapx(st, x)) + int(y) * w
	covered := false
	if idx >= 0 && idx < len(p.coverage) { covered = p.coverage[idx] != 0 }
	info.covered = covered
	tv: i16 = 0
	if idx >= 0 && idx < len(p.terrain_view) { tv = p.terrain_view[idx] }
	if tv <= 0 { return info }
	info.visible = true
	tt := i32(tv) - 1
	info.terrain_type = tt
	if tt >= 0 && int(tt) < len(st.terrain.rows) {
		info.terrain_name = st.terrain.rows[tt].name
		info.terrain_image = runtime_ui_terrain_image(rt, tt)
	}
	// Fog-filtered side layers for elevation/people/control follow terrain visibility.
	cidx := i_cell_index(st, x, y)
	if cidx >= 0 {
		if st.elev_def && cidx < len(st.elevations) { info.elevation = i32(st.elevations[cidx]) }
		if st.people_def && cidx < len(st.people) {
			info.has_people = true; info.people_side = i32(st.people[cidx])
		}
		if st.control_def && cidx < len(st.control) {
			info.has_control = true; info.control_side = i32(st.control[cidx])
		}
	}
	if idx >= 0 && idx < len(p.temperature_view) { info.temperature = i32(p.temperature_view[idx]) }
	if idx >= 0 && idx < len(p.cloud_view) { info.clouds = i32(p.cloud_view[idx]) }
	if idx >= 0 && idx < len(p.wind_view) { info.wind = i32(p.wind_view[idx]) }
	if st.features_def && cidx >= 0 && cidx < len(st.feature_cells) {
		info.feature_id = i32(st.feature_cells[cidx])
	}
	return info
}

runtime_ui_feature_list :: proc(rt: ^Runtime) -> []UI_Feature_Info {
	out := make([]UI_Feature_Info, len(rt.st.features))
	for f, i in rt.st.features {
		out[i] = UI_Feature_Info{
			id = f.id, feattype = f.feattype, name = f.name,
			x = f.x, y = f.y, size = f.size,
			xmin = f.xmin, xmax = f.xmax, ymin = f.ymin, ymax = f.ymax,
		}
	}
	return out
}

// Collect visible unit sprites for a side projection, deduplicating view
// entries so each unit is drawn once (topmost/first entry wins).
runtime_ui_unit_sprites :: proc(rt: ^Runtime, p: ^Side_Projection) -> []UI_Unit_Sprite {
	out := make([dynamic]UI_Unit_Sprite)
	seen := make(map[i32]bool)
	defer delete(seen)
	own_ids := make(map[i32]bool)
	defer delete(own_ids)
	for &ou in p.own_units { own_ids[ou.id] = true }
	for &e in p.unit_views {
		if seen[e.uid] { continue }
		seen[e.uid] = true
		img := e.image_name
		owned := false
		if len(img) == 0 {
			img = ui_unit_image_name(&rt.st, e.utype)
		}
		append(&out, UI_Unit_Sprite{
			uid = e.uid, utype = e.utype,
			utype_name = rt.st.units_def.rows[e.utype].name if e.utype >= 0 && int(e.utype) < len(rt.st.units_def.rows) else "",
			image_name = img, image_owned = owned,
			x = e.x, y = e.y, side_id = e.siden,
			is_own = own_ids[e.uid], visible = true,
		})
	}
	// Ensure own units appear even if their view was not stored (e.g. map view
	// disabled during setup).
	for &ou in p.own_units {
		if seen[ou.id] { continue }
		seen[ou.id] = true
		img := ou.image_name
		if len(img) == 0 { img = ui_unit_image_name(&rt.st, ou.utype) }
		append(&out, UI_Unit_Sprite{
			uid = ou.id, utype = ou.utype,
			utype_name = rt.st.units_def.rows[ou.utype].name if ou.utype >= 0 && int(ou.utype) < len(rt.st.units_def.rows) else "",
			image_name = img, x = ou.x, y = ou.y, side_id = ou.side_id,
			is_own = true, visible = true,
		})
	}
	return out[:]
}

runtime_ui_active_side_id :: proc(rt: ^Runtime) -> i32 {
	st := &rt.st
	// Prefer an unfinished ingame side with a human display.
	for &s, si in st.sides {
		if s.id <= 0 || !s.ingame { continue }
		if sc_side_has_display(st, si) && !s.finished_turn && !s.finished_by_user {
			return s.id
		}
	}
	for &s, si in st.sides {
		if s.id > 0 && sc_side_has_display(st, si) { return s.id }
	}
	for &s, si in st.sides {
		if s.id > 0 && s.ingame { return s.id }
	}
	return 1
}

UI_Side_Status :: struct {
	id:           i32,
	name:         string, // owned
	human:        bool,
	ai:           bool,
	active:       bool,
	finished:     bool,
	score:        i64,
	advance_name: string, // owned
	treasury_sum: i64,
	unit_count:   int,
}

ui_side_status_destroy :: proc(row: ^UI_Side_Status) {
	delete(row.name)
	delete(row.advance_name)
	row^ = {}
}

runtime_ui_side_statuses :: proc(rt: ^Runtime) -> []UI_Side_Status {
	out := make([dynamic]UI_Side_Status)
	for &s, si in rt.st.sides {
		if s.id <= 0 { continue }
		row := UI_Side_Status{
			id = s.id, name = strings.clone(m9_side_name_str(&rt.st, si)),
			human = sc_side_has_display(&rt.st, si),
			ai = sc_side_has_ai(&rt.st, si),
			active = s.ingame, finished = s.finished_turn || s.finished_by_user,
			advance_name = strings.clone(""),
		}
		if len(s.scores) > 0 {
			for v in s.scores { row.score += v }
		}
		for v in s.treasury { row.treasury_sum += v }
		if s.current_advance >= 0 && int(s.current_advance) < len(rt.st.advances.rows) {
			row.advance_name = strings.clone(rt.st.advances.rows[s.current_advance].name)
		}
		if si < len(rt.st.side_lists) { row.unit_count = len(rt.st.side_lists[si]) }
		append(&out, row)
	}
	return out[:]
}

runtime_ui_side_statuses_destroy :: proc(rows: []UI_Side_Status) {
	for i := 0; i < len(rows); i += 1 { ui_side_status_destroy(&rows[i]) }
	delete(rows)
}

UI_Action_Candidate :: struct {
	kind:              i32,
	name:              string, // borrowed from gdl.ACTION_DEFS
	result:            i32,
	check_implemented: bool,
	do_implemented:    bool,
	legal:             bool,
}

runtime_ui_action_candidates :: proc(rt: ^Runtime, unit_id: i32) -> []UI_Action_Candidate {
	out := make([dynamic]UI_Action_Candidate)
	for def, i in gdl.ACTION_DEFS {
		if i == 0 { continue }
		kind := i32(i)
		if !action_check_implemented(kind) && !action_do_implemented(kind) { continue }
		action := Action_State{kind = kind}
		q := runtime_query_action(rt, unit_id, action)
		append(&out, UI_Action_Candidate{
			kind = kind, name = def.name, result = q.result,
			check_implemented = q.check_implemented, do_implemented = q.do_implemented,
			legal = q.result == RESULT_OK,
		})
	}
	return out[:]
}

runtime_ui_action_candidates_destroy :: proc(cands: []UI_Action_Candidate) {
	delete(cands)
}

// Find a visible unit at a map cell (own units preferred, then first view).
runtime_ui_unit_at_cell :: proc(rt: ^Runtime, p: ^Side_Projection, x, y: i32) -> i32 {
	for &ou in p.own_units {
		if ou.alive && ou.x == x && ou.y == y { return ou.id }
	}
	for &e in p.unit_views {
		if e.x == x && e.y == y { return e.uid }
	}
	_ = rt
	return -1
}


runtime_ui_side_emblem :: proc(rt: ^Runtime, side_id: i32) -> string {
	for &s in rt.st.sides {
		if s.id == side_id {
			if len(s.emblemname) > 0 { return s.emblemname }
			break
		}
	}
	return ""
}

runtime_ui_set_plan :: proc(rt: ^Runtime, unit_id, plan_kind: i32) -> string {
	if plan_kind < 0 || int(plan_kind) >= len(gdl.PLAN_DEFS) { return "invalid plan type" }
	slot := action_find_unit_alive(&rt.st, unit_id)
	if slot < 0 { return "unknown unit" }
	if !rt.st.units[slot].plan_present { return "unit has no plan" }
	ph_set_unit_plan_type(&rt.st, slot, plan_kind)
	return ""
}
