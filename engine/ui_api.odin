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
	name:       string, // owned unit proper name (fog-safe view or own live name)
	handle:     string, // owned classic faction-aware display handle
	image_name: string, // borrowed from runtime/image prop; may be owned when explicit
	image_owned: bool,
	x:             i32,
	y:             i32,
	side_id:       i32,
	is_own:        bool,
	visible:       bool,
	inside_transport: bool,
	transport_uid: i32,
	occupant_count: i32,
	hp:            i32,
	hp_max:        i32,
	complete:      bool,
	cp:            i32,
	cp_max:        i32,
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

ui_unit_handle_view :: proc(st: ^Init_State, viewer_slot: int, e: ^Unit_View_Entry) -> string {
	return m9_unit_handle_from_view(st, viewer_slot, e.utype, e.siden, e.name, e.x, e.y)
}

runtime_ui_unit_handle :: proc(rt: ^Runtime, side_id, unit_id: i32) -> string {
	st := &rt.st
	viewer_slot := m9_side_slot_by_id(st, side_id)
	if viewer_slot < 0 { return strings.clone("") }
	slot := action_find_unit_alive(st, unit_id)
	if slot >= 0 && int(st.units[slot].side) == viewer_slot {
		return m9_unit_handle_slot(st, viewer_slot, slot)
	}
	p, ok := projection_build(st, side_id)
	if !ok { return strings.clone("") }
	defer projection_clear(&p)
	for &e in p.unit_views {
		if e.uid == unit_id {
			return ui_unit_handle_view(st, viewer_slot, &e)
		}
	}
	return strings.clone("")
}

runtime_ui_unit_sprites_destroy :: proc(sprites: []UI_Unit_Sprite) {
	for &sp in sprites {
		if len(sp.name) > 0 { delete(sp.name) }
		if len(sp.handle) > 0 { delete(sp.handle) }
		if sp.image_owned && len(sp.image_name) > 0 { delete(sp.image_name) }
	}
	delete(sprites)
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
	viewer_slot := m9_side_slot_by_id(&rt.st, p.side_id)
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
			name = strings.clone(e.name),
			handle = ui_unit_handle_view(&rt.st, viewer_slot, &e),
			image_name = img, image_owned = owned,
			x = e.x, y = e.y, side_id = e.siden,
			is_own = own_ids[e.uid], visible = true,
			inside_transport = e.transport_uid > 0, transport_uid = e.transport_uid,
			occupant_count = e.occupant_count,
			hp = -1, hp_max = i32(i_u_prop_int(&rt.st, int(e.utype), "hp-max")),
			complete = e.complete != 0, cp = -1,
			cp_max = i32(i_u_prop_int(&rt.st, int(e.utype), "cp")),
		})
	}
	// Ensure own units appear even if their view was not stored (e.g. map view
	// disabled during setup). Fill authoritative own-unit detail fields.
	for &ou in p.own_units {
		found := -1
		if seen[ou.id] {
			for &sp, si in out {
				if sp.uid == ou.id { found = si; break }
			}
		}
		own_slot := action_find_unit_alive(&rt.st, ou.id)
		own_handle := ""
		if own_slot >= 0 && viewer_slot >= 0 && int(rt.st.units[own_slot].side) == viewer_slot {
			own_handle = m9_unit_handle_slot(&rt.st, viewer_slot, own_slot)
		}
		if found >= 0 {
			sp := &out[found]
			if len(sp.handle) > 0 { delete(sp.handle) }
			sp.handle = own_handle if len(own_handle) > 0 else strings.clone("")
			if len(own_handle) == 0 { delete(own_handle) }
			if len(sp.name) > 0 { delete(sp.name) }
			sp.name = strings.clone(ou.name)
			sp.is_own = true
			sp.inside_transport = ou.transport_uid > 0
			sp.transport_uid = ou.transport_uid
			sp.occupant_count = ou.occupant_count
			sp.hp = ou.hp
			sp.hp_max = ou.hp_max
			sp.complete = ou.complete
			sp.cp = ou.cp
			sp.cp_max = i32(i_u_prop_int(&rt.st, int(ou.utype), "cp"))
			continue
		}
		seen[ou.id] = true
		img := ou.image_name
		if len(img) == 0 { img = ui_unit_image_name(&rt.st, ou.utype) }
		append(&out, UI_Unit_Sprite{
			uid = ou.id, utype = ou.utype,
			utype_name = rt.st.units_def.rows[ou.utype].name if ou.utype >= 0 && int(ou.utype) < len(rt.st.units_def.rows) else "",
			name = strings.clone(ou.name),
			handle = own_handle if len(own_handle) > 0 else strings.clone(""),
			image_name = img, x = ou.x, y = ou.y, side_id = ou.side_id,
			is_own = true, visible = true,
			inside_transport = ou.transport_uid > 0, transport_uid = ou.transport_uid,
			occupant_count = ou.occupant_count, hp = ou.hp, hp_max = ou.hp_max,
			complete = ou.complete, cp = ou.cp,
			cp_max = i32(i_u_prop_int(&rt.st, int(ou.utype), "cp")),
		})
	}
	return out[:]
}

UI_Action_Target_Mode :: enum u8 {
	None,
	Cell,
	Unit,
}

UI_Action_Offer :: struct {
	kind:              i32,
	name:              string, // borrowed from gdl.ACTION_DEFS
	argtypes:          string, // borrowed from gdl.ACTION_DEFS
	target_mode:       UI_Action_Target_Mode,
	result:            i32,
	available:         bool,
	check_implemented: bool,
	do_implemented:    bool,
}

UI_Target :: struct {
	x:       i32,
	y:       i32,
	unit_id: i32, // 0 for cell targets
}

UI_Turn_State :: struct {
	turn:           i32,
	active_side_id: i32,
	game_over:      bool,
}

ui_action_target_mode :: proc(kind: i32) -> UI_Action_Target_Mode {
	#partial switch Action_Index(kind) {
	case .Move, .Overrun, .Detonate:
		return .Cell
	case .Enter, .Attack, .Capture:
		return .Unit
	}
	return .None
}

ui_make_target_action :: proc(kind: i32, target: UI_Target) -> Action_State {
	a := Action_State{kind = kind}
	#partial switch Action_Index(kind) {
	case .Move:
		a.args[0] = target.x
		a.args[1] = target.y
		a.args[2] = 0
	case .Overrun:
		a.args[0] = target.x
		a.args[1] = target.y
		a.args[2] = 0
		a.args[3] = 100
	case .Detonate:
		a.args[0] = target.x
		a.args[1] = target.y
		a.args[2] = 0
	case .Enter, .Capture:
		a.args[0] = target.unit_id
	case .Attack:
		a.args[0] = target.unit_id
		a.args[1] = 100
	}
	return a
}

runtime_ui_turn_state :: proc(rt: ^Runtime) -> UI_Turn_State {
	return UI_Turn_State{
		turn = runtime_net_turn(rt),
		active_side_id = runtime_ui_active_side_id(rt),
		game_over = runtime_net_ended(rt),
	}
}

runtime_ui_execute_action :: proc(
	rt: ^Runtime,
	acting_side_id: i32,
	unit_id: i32,
	action: Action_State,
) -> Net_Command_Result {
	if action.kind < 0 || int(action.kind) >= len(gdl.ACTION_DEFS) {
		res: Net_Command_Result
		res.side_id = acting_side_id
		res.turn = runtime_net_turn(rt)
		res.status = .Rejected
		res.reason = .UnknownAction
		res.display_line = fmt_reject_line(.UnknownAction)
		return res
	}
	def := gdl.ACTION_DEFS[action.kind]
	cmd := Command_State{
		side_id = acting_side_id,
		unit_id = unit_id,
		verb_kind = .Action,
		name = strings.clone(def.name),
		prefix = -1,
		arg_count = i32(len(def.argtypes)),
		class = .Core_Action,
		verb_index = action.kind,
	}
	for i := 0; i < MAX_ACTION_ARGS; i += 1 { cmd.args[i] = action.args[i] }
	return runtime_net_execute_command_state(rt, &cmd, acting_side_id, true, true, true)
}

runtime_ui_execute_target_action :: proc(
	rt: ^Runtime,
	acting_side_id: i32,
	unit_id: i32,
	kind: i32,
	target_uid: i32,
	x, y: i32,
) -> Net_Command_Result {
	target := UI_Target{x = x, y = y, unit_id = target_uid}
	action := ui_make_target_action(kind, target)
	return runtime_ui_execute_action(rt, acting_side_id, unit_id, action)
}

runtime_ui_end_turn :: proc(rt: ^Runtime, acting_side_id: i32) -> Net_Command_Result {
	cmd := Command_State{
		side_id = acting_side_id,
		unit_id = -1,
		verb_kind = .Builtin,
		name = strings.clone("fin"),
		prefix = -1,
		class = .System_Only,
		verb_index = -1,
	}
	return runtime_net_execute_command_state(rt, &cmd, acting_side_id, true, true, true)
}

runtime_ui_action_targets :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	kind: i32,
) -> []UI_Target {
	out := make([dynamic]UI_Target)
	st := &rt.st
	slot := action_find_unit_alive(st, unit_id)
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if slot < 0 || side_slot < 0 || !action_side_controls_unit(st, side_slot, slot) {
		return out[:]
	}
	mode := ui_action_target_mode(kind)
	if mode == .None { return out[:] }
	actor := &st.units[slot]

	if mode == .Cell {
		r := i32(i_u_prop_int(st, int(actor.utype), "move-range"))
		if r < 2 { r = 2 }
		if r > 64 { r = 64 }
		seen := make(map[u64]bool)
		defer delete(seen)
		for dy := -r; dy <= r; dy += 1 {
			for dx := -r; dx <= r; dx += 1 {
				x := i_wrapx(st, actor.x + dx)
				y := actor.y + dy
				if !i_in_area(st, x, y) { continue }
				if i_distance(st, actor.x, actor.y, x, y) > r { continue }
				key := (u64(u32(x)) << 32) | u64(u32(y))
				if seen[key] { continue }
				seen[key] = true
				target := UI_Target{x = x, y = y}
				q := action_query(st, slot, ui_make_target_action(kind, target))
				if q.result == RESULT_OK {
					append(&out, target)
				}
			}
		}
		return out[:]
	}

	// Unit targets are derived from the side's visibility projection so hidden
	// enemy units are not offered before they are visible.
	p, ok := projection_build(st, side_id)
	if !ok { return out[:] }
	defer projection_clear(&p)
	seen := make(map[i32]bool)
	defer delete(seen)
	try_unit :: proc(st: ^Init_State, slot: int, kind: i32, uid, x, y: i32,
		seen: ^map[i32]bool, out: ^[dynamic]UI_Target) {
		if uid <= 0 || seen[uid] { return }
		seen[uid] = true
		target := UI_Target{x = x, y = y, unit_id = uid}
		q := action_query(st, slot, ui_make_target_action(kind, target))
		if q.result == RESULT_OK { append(out, target) }
	}
	#partial switch Action_Index(kind) {
	case .Enter:
		for &ou in p.own_units {
			if ou.id == unit_id { continue }
			try_unit(st, slot, kind, ou.id, ou.x, ou.y, &seen, &out)
		}
	case .Attack, .Capture:
		for &e in p.unit_views {
			if e.siden == side_id { continue }
			try_unit(st, slot, kind, e.uid, e.x, e.y, &seen, &out)
		}
	}
	return out[:]
}

runtime_ui_resolve_target :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	kind: i32,
	x, y: i32,
	preferred_uid: i32,
) -> (UI_Target, bool) {
	targets := runtime_ui_action_targets(rt, side_id, unit_id, kind)
	defer delete(targets)
	if preferred_uid > 0 {
		for t in targets {
			if t.unit_id == preferred_uid { return t, true }
		}
	}
	for t in targets {
		if t.x == x && t.y == y { return t, true }
	}
	return {}, false
}

runtime_ui_action_target_result :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	kind: i32,
	target_uid: i32,
	x, y: i32,
) -> i32 {
	st := &rt.st
	slot := action_find_unit_alive(st, unit_id)
	if slot < 0 { return RESULT_ERROR }
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 || !action_side_controls_unit(st, side_slot, slot) { return RESULT_ERROR }
	target := UI_Target{x = x, y = y, unit_id = target_uid}
	return action_query(st, slot, ui_make_target_action(kind, target)).result
}

runtime_ui_set_side_autofinish :: proc(rt: ^Runtime, side_id: i32, enabled: bool) -> bool {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return false }
	rt.st.sides[si].autofinish = enabled
	return true
}

// Historical kernel/ui.c could_be_next_unit: an active owned actor with ACP
// remaining whose plan is awake and waiting for orders.
runtime_ui_could_be_next_unit :: proc(st: ^Init_State, side_slot, unit_slot: int) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	if !action_side_controls_unit(st, side_slot, unit_slot) { return false }
	if !runtime_unit_is_active(st, unit_slot) { return false }
	if !runtime_unit_has_acp_left(st, unit_slot) { return false }
	u := &st.units[unit_slot]
	if !u.plan_present || u.plan_asleep || u.plan_reserve || u.plan_delayed ||
		!u.plan_wait {
		return false
	}
	return true
}

// Authoritative autonext result used by the UI when no current unit is
// selected. Mirrors historical autonext_unit scan order over the side action
// vector (falling back to the side unit list for restored/partial states).
runtime_ui_next_own_unit :: proc(rt: ^Runtime, side_id: i32) -> i32 {
	st := &rt.st
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 || si >= len(st.sides) { return -1 }
	s := &st.sides[si]
	if !s.ingame || s.finished_turn { return -1 }
	if si < len(st.action_vectors) {
		for s32 in st.action_vectors[si] {
			slot := int(s32)
			if runtime_ui_could_be_next_unit(st, si, slot) {
				return st.units[slot].id
			}
		}
	}
	if si < len(st.side_lists) {
		for s32 in st.side_lists[si] {
			slot := int(s32)
			if runtime_ui_could_be_next_unit(st, si, slot) {
				return st.units[slot].id
			}
		}
	}
	return -1
}

// Authoritative next-unit selection mirroring historical autonext_unit:
// keep the current unit when it is ready, otherwise scan the side action
// vector from the current position/start, undeleting delayed actors if only
// delayed actors remain with ACP.
runtime_ui_unit_has_moves :: proc(rt: ^Runtime, side_id, unit_id: i32) -> bool {
	st := &rt.st
	slot := action_find_unit_alive(st, unit_id)
	if slot < 0 { return false }
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 || !action_side_controls_unit(st, si, slot) { return false }
	if !runtime_unit_is_active(st, slot) || !runtime_unit_has_acp_left(st, slot) {
		return false
	}
	// Reserve/delay/sleep explicitly take the unit out of the current round of
	// actionable actors even if it still has ACP, so UI selection advances.
	u := &st.units[slot]
	if u.plan_present && (u.plan_asleep || u.plan_reserve || u.plan_delayed) {
		return false
	}
	return true
}

runtime_ui_autonext_unit :: proc(rt: ^Runtime, side_id: i32, current_unit_id: i32) -> i32 {
	st := &rt.st
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 || si >= len(st.sides) { return -1 }
	s := &st.sides[si]
	if !s.ingame || s.finished_turn || si >= len(st.action_vectors) { return -1 }
	vec := st.action_vectors[si]
	if len(vec) == 0 { return runtime_ui_next_own_unit(rt, side_id) }
	cur_slot := -1
	if current_unit_id > 0 { cur_slot = action_find_unit_alive(st, current_unit_id) }
	if cur_slot >= 0 && runtime_ui_could_be_next_unit(st, si, cur_slot) {
		return st.units[cur_slot].id
	}
	start := -1
	for s32, i in vec {
		slot := int(s32)
		if slot == cur_slot { start = i; break }
	}
	if start < 0 {
		for s32, i in vec {
			slot := int(s32)
			if slot >= 0 && slot < len(st.units) && i_hu_in_play(st, slot) &&
				action_side_controls_unit(st, si, slot) {
				start = i
				break
			}
		}
	}
	if start < 0 { return -1 }
	for retry := 0; retry < 3; retry += 1 {
		numdelayed := 0
		n := len(vec)
		for k := 0; k < n; k += 1 {
			slot := int(vec[(start + k) % n])
			if slot < 0 || slot >= len(st.units) { continue }
			if runtime_ui_could_be_next_unit(st, si, slot) {
				return st.units[slot].id
			}
			u := &st.units[slot]
			if u.plan_present && u.plan_delayed && runtime_unit_has_acp_left(st, slot) &&
				action_side_controls_unit(st, si, slot) {
				numdelayed += 1
			}
		}
		if numdelayed > 0 {
			for s32 in vec {
				slot := int(s32)
				if slot >= 0 && slot < len(st.units) && st.units[slot].plan_present {
					ph_delay_unit(st, slot, false)
				}
			}
			start = 0
			continue
		}
		break
	}
	return -1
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
	score_text:   string, // owned classic side_score_desc summary
	advance_name: string, // owned
	treasury_sum: i64,
	unit_count:   int,
}

ui_side_status_destroy :: proc(row: ^UI_Side_Status) {
	delete(row.name)
	delete(row.score_text)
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
			score = sc_side_primary_score(&rt.st, si),
			score_text = sc_side_score_summary(&rt.st, si),
			advance_name = strings.clone(""),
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

UI_Choice :: struct {
	value: i32,
	legal: bool,
}

ui_collect_unit_ids_for_ui :: proc(rt: ^Runtime, side_id: i32) -> []i32 {
	p, ok := projection_build(&rt.st, side_id)
	if !ok { return nil }
	defer projection_clear(&p)
	out := make([dynamic]i32)
	seen := make(map[i32]bool)
	defer delete(seen)
	for &ou in p.own_units {
		if ou.id > 0 && !seen[ou.id] {
			seen[ou.id] = true
			append(&out, ou.id)
		}
	}
	for &e in p.unit_views {
		if e.uid > 0 && !seen[e.uid] {
			seen[e.uid] = true
			append(&out, e.uid)
		}
	}
	return out[:]
}

ui_collect_cells_for_ui :: proc(rt: ^Runtime, unit_id: i32) -> []UI_Target {
	st := &rt.st
	slot := action_find_unit_alive(st, unit_id)
	if slot < 0 { return nil }
	actor := &st.units[slot]
	out := make([dynamic]UI_Target)
	seen := make(map[u64]bool)
	defer delete(seen)
	r := i32(2)
	if xr := i32(i_u_prop_int(st, int(actor.utype), "move-range")); xr > r { r = xr }
	if r > 4 { r = 4 }
	for dy := -r; dy <= r; dy += 1 {
		for dx := -r; dx <= r; dx += 1 {
			x := i_wrapx(st, actor.x + dx)
			y := actor.y + dy
			if !i_in_area(st, x, y) { continue }
			key := (u64(u32(x)) << 32) | u64(u32(y))
			if seen[key] { continue }
			seen[key] = true
			append(&out, UI_Target{x = x, y = y})
		}
	}
	return out[:]
}

ui_action_search_valid :: proc(
	st: ^Init_State,
	actor_slot: int,
	argtypes: string,
	slot: int,
	action: Action_State,
	cells: []UI_Target,
	unit_ids: []i32,
) -> bool {
	if slot >= len(argtypes) {
		return action_query(st, actor_slot, action).result == RESULT_OK
	}
	ch := argtypes[slot]
	if ch == 'x' && slot + 1 < len(argtypes) && argtypes[slot + 1] == 'y' {
		for cell in cells {
			a := action
			a.args[slot] = cell.x
			a.args[slot + 1] = cell.y
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 2, a, cells, unit_ids) {
				return true
			}
		}
		return false
	}
	switch ch {
	case 'y':
		for cell in cells {
			a := action
			a.args[slot] = cell.y
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'z':
		{
			a := action
			a.args[slot] = 0
			return ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids)
		}
	case 'n':
		for v in ([2]i32{1, -1}) {
			a := action
			a.args[slot] = v
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'm':
		for m := 0; m < len(st.materials.rows); m += 1 {
			a := action
			a.args[slot] = i32(m)
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'u':
		for u := 0; u < len(st.units_def.rows); u += 1 {
			a := action
			a.args[slot] = i32(u)
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 't':
		for t := 0; t < len(st.terrain.rows); t += 1 {
			a := action
			a.args[slot] = i32(t)
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'd':
		for d := 0; d < int(NUMDIRS); d += 1 {
			a := action
			a.args[slot] = i32(d)
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'U':
		for uid in unit_ids {
			a := action
			a.args[slot] = uid
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	case 'S':
		for s in st.sides {
			if s.id <= 0 || !s.ingame { continue }
			a := action
			a.args[slot] = s.id
			if ui_action_search_valid(st, actor_slot, argtypes, slot + 1, a, cells, unit_ids) {
				return true
			}
		}
		return false
	}
	return false
}

runtime_ui_init_action_defaults :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	action: ^Action_State,
) {
	st := &rt.st
	if action.kind < 0 || int(action.kind) >= len(gdl.ACTION_DEFS) { return }
	argtypes := gdl.ACTION_DEFS[action.kind].argtypes
	slot := action_find_unit_alive(st, unit_id)
	actor_x: i32 = 0
	actor_y: i32 = 0
	if slot >= 0 {
		actor_x = st.units[slot].x
		actor_y = st.units[slot].y
	}
	action.args = {}
	action.actee = 0
	default_n: i32 = 1
	if Action_Index(action.kind) == .Attack || Action_Index(action.kind) == .Overrun {
		default_n = 100
	}
	for i := 0; i < len(argtypes); i += 1 {
		switch argtypes[i] {
		case 'x': action.args[i] = actor_x
		case 'y': action.args[i] = actor_y
		case 'z': action.args[i] = 0
		case 'n': action.args[i] = default_n
		case 'm': action.args[i] = 0
		case 'u': action.args[i] = 0
		case 't': action.args[i] = 0
		case 'd': action.args[i] = 0
		case 'U': action.args[i] = unit_id
		case 'S': action.args[i] = side_id
		}
	}
}

runtime_ui_research_choices :: proc(rt: ^Runtime, side_id: i32) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	st := &rt.st
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if side_slot < 0 || len(st.advances.rows) == 0 ||
		init_globals_get_int(st, "side-can-research") == 0 {
		return out[:]
	}
	precluded := st.sides[side_slot].research_precluded
	for &a, ai in st.advances.rows {
		legal := econ_side_can_research(st, side_slot, ai)
		if ai < len(precluded) && precluded[ai] != 0 { legal = false }
		append(&out, UI_Choice{value = i32(ai), legal = legal})
	}
	append(&out, UI_Choice{value = -1, legal = true})
	return out[:]
}

runtime_ui_doctrine_set :: proc(
	rt: ^Runtime,
	side_id: i32,
	doc_name: string,
	prop_name: string,
	value: i32,
) -> Net_Command_Result {
	raw := fmt.aprintf("set %s %s %d", doc_name, prop_name, value)
	defer delete(raw)
	idx, _ := command_lookup("doctrine")
	cmd := Command_State{
		side_id = side_id,
		unit_id = -1,
		verb_kind = .Named_Command,
		name = strings.clone("doctrine"),
		prefix = -1,
		raw_args = strings.clone(raw),
		class = .Setup,
		verb_index = i32(idx),
	}
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_agreement_draft :: proc(
	rt: ^Runtime,
	side_id: i32,
	title: string,
) -> Net_Command_Result {
	idx, _ := command_lookup("agreement-draft")
	cmd := Command_State{
		side_id = side_id,
		unit_id = -1,
		verb_kind = .Named_Command,
		name = strings.clone("agreement-draft"),
		prefix = -1,
		raw_args = strings.clone(title),
		class = .Setup,
		verb_index = i32(idx),
	}
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_set_research_topic :: proc(
	rt: ^Runtime,
	side_id: i32,
	topic_index: i32,
) -> Net_Command_Result {
	name := "nothing"
	if topic_index >= 0 && int(topic_index) < len(rt.st.advances.rows) {
		name = rt.st.advances.rows[topic_index].name
	}
	ref_idx, _ := command_lookup("research")
	cmd := Command_State{
		side_id = side_id,
		unit_id = -1,
		verb_kind = .Named_Command,
		name = strings.clone("research"),
		prefix = -1,
		raw_args = strings.clone(name),
		class = .Setup,
		verb_index = i32(ref_idx),
	}
	return runtime_net_execute_command_state(rt, &cmd, side_id, true, true, true)
}

runtime_ui_action_arg_choices :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	kind: i32,
	slot_index: int,
	base_action: Action_State,
) -> []UI_Choice {
	out := make([dynamic]UI_Choice)
	st := &rt.st
	actor_slot := action_find_unit_alive(st, unit_id)
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if actor_slot < 0 || side_slot < 0 || !action_side_controls_unit(st, side_slot, actor_slot) {
		return out[:]
	}
	if kind < 0 || int(kind) >= len(gdl.ACTION_DEFS) { return out[:] }
	argtypes := gdl.ACTION_DEFS[kind].argtypes
	if slot_index < 0 || slot_index >= len(argtypes) { return out[:] }
	ch := argtypes[slot_index]
	if ch == 'x' || ch == 'y' || ch == 'n' || ch == 'z' { return out[:] }
	append_val :: proc(st: ^Init_State, actor_slot: int, kind: i32, slot_index: int, base: Action_State,
		value: i32, out: ^[dynamic]UI_Choice) {
		a := base
		a.kind = i32(kind)
		a.args[slot_index] = value
		legal := action_query(st, actor_slot, a).result == RESULT_OK
		append(out, UI_Choice{value = value, legal = legal})
	}
	switch ch {
	case 'm':
		for m := 0; m < len(st.materials.rows); m += 1 {
			append_val(st, actor_slot, kind, slot_index, base_action, i32(m), &out)
		}
	case 'u':
		for u := 0; u < len(st.units_def.rows); u += 1 {
			append_val(st, actor_slot, kind, slot_index, base_action, i32(u), &out)
		}
	case 't':
		for t := 0; t < len(st.terrain.rows); t += 1 {
			append_val(st, actor_slot, kind, slot_index, base_action, i32(t), &out)
		}
	case 'd':
		for d := 0; d < int(NUMDIRS); d += 1 {
			append_val(st, actor_slot, kind, slot_index, base_action, i32(d), &out)
		}
	case 'S':
		for s in st.sides {
			if s.id <= 0 || !s.ingame { continue }
			append_val(st, actor_slot, kind, slot_index, base_action, s.id, &out)
		}
	case 'U':
		uids := ui_collect_unit_ids_for_ui(rt, side_id)
		defer delete(uids)
		for uid in uids {
			append_val(st, actor_slot, kind, slot_index, base_action, uid, &out)
		}
	}
	return out[:]
}

runtime_ui_action_available :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
	kind: i32,
) -> bool {
	st := &rt.st
	actor_slot := action_find_unit_alive(st, unit_id)
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if actor_slot < 0 || side_slot < 0 || !action_side_controls_unit(st, side_slot, actor_slot) {
		return false
	}
	if kind < 0 || int(kind) >= len(gdl.ACTION_DEFS) { return false }
	argtypes := gdl.ACTION_DEFS[kind].argtypes
	action := Action_State{kind = kind}
	runtime_ui_init_action_defaults(rt, side_id, unit_id, &action)
	if len(argtypes) == 0 {
		return action_query(st, actor_slot, action).result == RESULT_OK
	}
	cells := ui_collect_cells_for_ui(rt, unit_id)
	defer delete(cells)
	uids := ui_collect_unit_ids_for_ui(rt, side_id)
	defer delete(uids)
	return ui_action_search_valid(st, actor_slot, argtypes, 0, action, cells, uids)
}

UI_Action_Candidate :: struct {
	kind:              i32,
	name:              string, // borrowed from gdl.ACTION_DEFS
	result:            i32,
	check_implemented: bool,
	do_implemented:    bool,
	legal:             bool,
}

// Compatibility wrapper for older UI code/tests. New controller code uses
// runtime_ui_action_offers so argument/target requirements are explicit.
runtime_ui_action_candidates :: proc(rt: ^Runtime, unit_id: i32) -> []UI_Action_Candidate {
	out := make([dynamic]UI_Action_Candidate)
	offers := runtime_ui_action_offers(rt, runtime_ui_active_side_id(rt), unit_id)
	defer delete(offers)
	for o in offers {
		append(&out, UI_Action_Candidate{
			kind = o.kind, name = o.name, result = o.result,
			check_implemented = o.check_implemented,
			do_implemented = o.do_implemented,
			legal = o.available,
		})
	}
	return out[:]
}

runtime_ui_action_candidates_destroy :: proc(cands: []UI_Action_Candidate) {
	delete(cands)
}

runtime_ui_action_offers :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
) -> []UI_Action_Offer {
	out := make([dynamic]UI_Action_Offer)
	st := &rt.st
	slot := action_find_unit_alive(st, unit_id)
	side_slot := runtime_net_find_side_slot(rt, side_id)
	if slot < 0 || side_slot < 0 || !action_side_controls_unit(st, side_slot, slot) {
		return out[:]
	}
	for def, i in gdl.ACTION_DEFS {
		if i == 0 { continue }
		kind := i32(i)
		if !action_check_implemented(kind) && !action_do_implemented(kind) { continue }
		mode := ui_action_target_mode(kind)
		available := false
		result := RESULT_ERROR
		if mode != .None {
			targets := runtime_ui_action_targets(rt, side_id, unit_id, kind)
			available = len(targets) > 0
			result = RESULT_OK if available else RESULT_CANNOT_DO
			delete(targets)
		} else if len(def.argtypes) > 0 {
			available = runtime_ui_action_available(rt, side_id, unit_id, kind)
			result = RESULT_OK if available else RESULT_CANNOT_DO
		} else {
			action := Action_State{kind = kind}
			q := action_query(st, slot, action)
			available = q.result == RESULT_OK
			result = q.result
		}
		append(&out, UI_Action_Offer{
			kind = kind, name = def.name, argtypes = def.argtypes,
			target_mode = mode, result = result, available = available,
			check_implemented = action_check_implemented(kind),
			do_implemented = action_do_implemented(kind),
		})
	}
	return out[:]
}

runtime_ui_action_offers_destroy :: proc(offers: []UI_Action_Offer) {
	delete(offers)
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


runtime_ui_units_at_cell :: proc(
	rt: ^Runtime,
	p: ^Side_Projection,
	x, y: i32,
) -> []i32 {
	out := make([dynamic]i32)
	seen := make(map[i32]bool)
	defer delete(seen)
	for &ou in p.own_units {
		if ou.alive && ou.x == x && ou.y == y && !seen[ou.id] {
			seen[ou.id] = true
			append(&out, ou.id)
		}
	}
	for &e in p.unit_views {
		if e.x == x && e.y == y && !seen[e.uid] {
			seen[e.uid] = true
			append(&out, e.uid)
		}
	}
	_ = rt
	return out[:]
}

runtime_ui_own_unit_ids :: proc(rt: ^Runtime, p: ^Side_Projection) -> []i32 {
	out := make([dynamic]i32)
	for &ou in p.own_units {
		if ou.alive { append(&out, ou.id) }
	}
	_ = rt
	return out[:]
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

runtime_ui_unit_detail_text :: proc(
	rt: ^Runtime,
	side_id: i32,
	unit_id: i32,
) -> string {
	st := &rt.st
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	slot := action_find_unit_alive(st, unit_id)
	own := false
	if slot >= 0 && int(st.units[slot].side) >= 0 &&
		int(st.units[slot].side) < len(st.sides) && st.sides[st.units[slot].side].id == side_id {
		own = true
	}
	if own {
		u := &st.units[slot]
		strings.write_string(&b, "supply:")
		wrote := false
		for v, m in u.supply {
			if v == 0 || m >= len(st.materials.rows) { continue }
			fmt.sbprintf(&b, " %s=%d", st.materials.rows[m].name, v)
			wrote = true
		}
		if !wrote { strings.write_string(&b, " none") }
		strings.write_string(&b, " | tooling:")
		wrote = false
		for v, ut in u.tooling {
			if v == 0 || ut >= len(st.units_def.rows) { continue }
			fmt.sbprintf(&b, " %s=%d", st.units_def.rows[ut].name, v)
			wrote = true
		}
		if !wrote { strings.write_string(&b, " none") }
		if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
			tr := &st.units[int(u.transport_id)]
			if tr.used && tr.alive {
				tname := "?"
				if int(tr.utype) >= 0 && int(tr.utype) < len(st.units_def.rows) {
					tname = st.units_def.rows[tr.utype].name
				}
				fmt.sbprintf(&b, " | inside: #%d %s", tr.id, tname)
			}
		}
		strings.write_string(&b, " | cargo:")
		wrote = false
		for &other, oi in st.units {
			if !other.used || !other.alive || oi == slot { continue }
			if int(other.transport_id) == slot {
				tname := "?"
				if int(other.utype) >= 0 && int(other.utype) < len(st.units_def.rows) {
					tname = st.units_def.rows[other.utype].name
				}
				fmt.sbprintf(&b, " #%d %s", other.id, tname)
				wrote = true
			}
		}
		if !wrote { strings.write_string(&b, " none") }
		strings.write_string(&b, " | vision=")
		fmt.sbprintf(&b, "%d", i_u_prop_int(st, int(u.utype), "vision-range"))
		return strings.clone(strings.to_string(b))
	}
	q := runtime_query_unit_for_side(rt, side_id, unit_id)
	if q.found && q.from_view {
		if q.view_complete {
			strings.write_string(&b, "visible view only: complete")
		} else {
			strings.write_string(&b, "visible view only")
		}
		fmt.sbprintf(&b, " date=%d size=%d", q.view_date, q.view_size)
	} else {
		strings.write_string(&b, "no details")
	}
	return strings.clone(strings.to_string(b))
}

runtime_ui_set_plan :: proc(rt: ^Runtime, unit_id, plan_kind: i32) -> string {
	if plan_kind < 0 || int(plan_kind) >= len(gdl.PLAN_DEFS) { return "invalid plan type" }
	slot := action_find_unit_alive(&rt.st, unit_id)
	if slot < 0 { return "unknown unit" }
	if !rt.st.units[slot].plan_present { return "unit has no plan" }
	ph_set_unit_plan_type(&rt.st, slot, plan_kind)
	return ""
}

runtime_ui_blasts :: proc(rt: ^Runtime) -> []UI_Blast {
	return rt.st.ui_blasts[:]
}

runtime_ui_blast_seq :: proc(rt: ^Runtime) -> u64 {
	return rt.st.ui_blast_seq
}

runtime_ui_tick_blasts :: proc(rt: ^Runtime) -> bool {
	if len(rt.st.ui_blasts) == 0 { return false }
	// Play blasts one at a time so attack and counterattack feedback read as
	// distinct beats instead of flashing simultaneously.
	rt.st.ui_blasts[0].ttl -= 1
	if rt.st.ui_blasts[0].ttl <= 0 {
		ordered_remove(&rt.st.ui_blasts, 0)
	}
	return len(rt.st.ui_blasts) > 0
}
