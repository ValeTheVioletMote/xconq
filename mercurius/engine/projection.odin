package engine

import "core:fmt"
import "core:strings"

// M10: one side-filtered projection of authoritative state. UI, AI queries,
// snapshots and saves consume this view rather than reading hidden world,
// unit, material, weather, event or notice state directly.

PROJECTION_MAGIC :: "MRCP1"

Projected_Own_Unit :: struct {
	id:              i32,
	utype:           i32,
	side_id:         i32,
	orig_side_id:    i32,
	x:               i32,
	y:               i32,
	z:               i32,
	hp:              i32,
	acp:             i32,
	init_acp:        i32,
	cp:              i32,
	cxp:             i32,
	morale:          i32,
	number:          i32,
	tracking:        i32,
	point_value:     i32,
	appear:          i32,
	disappear:       i32,
	alive:           bool,
	complete:        bool,
	actor_present:   bool,
	init_acp_present: bool,
	actual_moves:    i32,
	plan_type:       i32,
	plan_asleep:     bool,
	plan_reserve:    bool,
	plan_delayed:    bool,
	plan_wait:       bool,
	plan_ai_control: bool,
	task_count:      int,
	hp_max:          i32,
	transport_uid:   i32, // -1 if top-level
	occupant_count:  i32,
	name:            string,
	image_name:      string,
	supply:          [dynamic]i64,
}

Side_Projection :: struct {
	side_id:                i32,
	side_name:              string,
	turn:                   i32,
	geometry:               World_Geometry,
	coverage:               [dynamic]i16,
	terrain_view:           [dynamic]i16,
	terrain_view_dates:     [dynamic]i16,
	aux_terrain_views:      [dynamic]Side_Layer,
	material_views:         [dynamic]Side_Layer,
	material_view_dates:    [dynamic]Side_Layer,
	temperature_view:       [dynamic]i16,
	temperature_view_dates: [dynamic]i16,
	cloud_view:             [dynamic]i16,
	cloud_bottom_view:      [dynamic]i16,
	cloud_height_view:      [dynamic]i16,
	cloud_view_dates:       [dynamic]i16,
	wind_view:              [dynamic]i16,
	wind_view_dates:        [dynamic]i16,
	unit_views:             [dynamic]Unit_View_Entry,
	own_units:              [dynamic]Projected_Own_Unit,
	history:                [dynamic]History_Event_State,
	past_units:             [dynamic]Past_Unit_State,
	notices:                [dynamic]string,
}

projection_own_unit_destroy :: proc(u: ^Projected_Own_Unit) {
	if len(u.name) > 0 { delete(u.name) }
	if len(u.image_name) > 0 { delete(u.image_name) }
	delete(u.supply)
	u^ = {}
}

projection_clear :: proc(p: ^Side_Projection) {
	if len(p.side_name) > 0 { delete(p.side_name) }
	if len(p.geometry.image_name) > 0 { delete(p.geometry.image_name) }
	delete(p.coverage)
	delete(p.terrain_view)
	delete(p.terrain_view_dates)
	for i := 0; i < len(p.aux_terrain_views); i += 1 { delete(p.aux_terrain_views[i].cells) }
	delete(p.aux_terrain_views)
	for i := 0; i < len(p.material_views); i += 1 { delete(p.material_views[i].cells) }
	delete(p.material_views)
	for i := 0; i < len(p.material_view_dates); i += 1 { delete(p.material_view_dates[i].cells) }
	delete(p.material_view_dates)
	delete(p.temperature_view)
	delete(p.temperature_view_dates)
	delete(p.cloud_view)
	delete(p.cloud_bottom_view)
	delete(p.cloud_height_view)
	delete(p.cloud_view_dates)
	delete(p.wind_view)
	delete(p.wind_view_dates)
	for i := 0; i < len(p.unit_views); i += 1 {
		e := &p.unit_views[i]
		if len(e.name) > 0 { delete(e.name) }
		if len(e.image_name) > 0 { delete(e.image_name) }
	}
	delete(p.unit_views)
	for i := 0; i < len(p.own_units); i += 1 { projection_own_unit_destroy(&p.own_units[i]) }
	delete(p.own_units)
	for i := 0; i < len(p.history); i += 1 { history_event_destroy(&p.history[i]) }
	delete(p.history)
	for i := 0; i < len(p.past_units); i += 1 { past_unit_destroy(&p.past_units[i]) }
	delete(p.past_units)
	for i := 0; i < len(p.notices); i += 1 { delete(p.notices[i]) }
	delete(p.notices)
	p^ = {}
}

projection_copy_i16 :: proc(dst: ^[dynamic]i16, src: []i16) {
	clear(dst)
	for v in src { append(dst, v) }
}

projection_copy_i16_fill :: proc(dst: ^[dynamic]i16, n: int, fill: i16 = 0) {
	delete(dst^)
	dst^ = make([dynamic]i16, n)
	for i := 0; i < n; i += 1 { dst[i] = fill }
}

projection_build :: proc(st: ^Init_State, side_id: i32) -> (p: Side_Projection, ok: bool) {
	slot := i_sim_side_slot_by_id(st, side_id)
	if slot < 0 { return p, false }
	side := &st.sides[slot]
	p.side_id = side_id
	p.side_name = strings.clone(m9_side_name_str(st, slot))
	p.turn = i32(init_globals_get_int(st, "turn"))
	p.geometry = World_Geometry{
		width = st.area.width, height = st.area.height,
		halfwidth = st.area.halfwidth, halfheight = st.area.halfheight,
		maxdim = st.area.maxdim, numcells = st.area.numcells,
		xwrap = st.area.xwrap,
		fullwidth = st.area.fullwidth, fullheight = st.area.fullheight,
		fullx = st.area.fullx, fully = st.area.fully,
		latitude = st.area.latitude, longitude = st.area.longitude,
		cellwidth = st.area.cellwidth, projection = st.area.projection,
		sunx = st.area.sunx, suny = st.area.suny,
		circumference = st.area.world_circumference,
		daylight_fraction = st.area.daylight_fraction,
		twilight_fraction = st.area.twilight_fraction,
		daylength = st.area.daylength, yearlength = st.area.yearlength,
		axial_tilt = st.area.axial_tilt,
		image_name = strings.clone(st.area.image_name),
	}
	n := i_cell_count(st)
	show_all := st.view_sim.show_all || st.endofgame
	// Coverage.
	if slot < len(st.view_sim.cover) && len(st.view_sim.cover[slot]) == n {
		projection_copy_i16(&p.coverage, st.view_sim.cover[slot][:])
	} else {
		projection_copy_i16_fill(&p.coverage, n)
	}
	// Terrain view effective values. Game-over/show-all reveals the whole
	// world (classic side->show_all) so the completed map can be inspected.
	projection_copy_i16_fill(&p.terrain_view, n)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_in_area(st, x, y) { continue }
			idx := i_cell_index(st, x, y)
			if idx < 0 || idx >= n { continue }
			if show_all {
				p.terrain_view[idx] = i16(i_terrain_at(st, x, y) + 1)
			} else if side.terrview_alloc && idx < len(side.terrain_view_vals) {
				p.terrain_view[idx] = side.terrain_view_vals[idx]
			} else {
				p.terrain_view[idx] = i16(i_terrain_at(st, x, y) + 1)
			}
		}
	}
	// Terrain view dates (only meaningful with a stored terrain view layer).
	if side.terrview_date_alloc && len(side.terrain_view_dates) > 0 {
		projection_copy_i16(&p.terrain_view_dates, side.terrain_view_dates[:])
	}
	// Auxiliary terrain views for non-cell terrain types.
	for t := 0; t < len(st.terrain.rows); t += 1 {
		if i_t_is_cell(st, t) { continue }
		if !i_aux_defined(st, t) && !(t < len(side.auxterrview) && len(side.auxterrview[t]) > 0) {
			continue
		}
		sl := Side_Layer{side_id = side_id, param = i32(t), cells = make([dynamic]i16)}
		for c, i in p.aux_terrain_views {
			_ = c
			_ = i
			break
		}
		for i := 0; i < n; i += 1 {
			v: i16 = 0
			if t < len(side.auxterrview) && len(side.auxterrview[t]) >= n {
				v = side.auxterrview[t][i]
			} else if i_aux_defined(st, t) {
				x := i32(i % int(max(st.area.width, 1)))
				y := i32(i / int(max(st.area.width, 1)))
				v = i16(i_aux_at(st, x, y, t))
			}
			append(&sl.cells, v)
		}
		append(&p.aux_terrain_views, sl)
	}
	// Material views effective values and dates.
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if !i_material_cell_defined(st, m) { continue }
		has_stored := m < len(side.materialview) && len(side.materialview[m]) > 0
		if has_stored {
			sl := Side_Layer{side_id = side_id, param = i32(m), cells = make([dynamic]i16)}
			for i := 0; i < n; i += 1 {
				v: i16 = 0
				if i < len(side.materialview[m]) { v = side.materialview[m][i] }
				append(&sl.cells, v)
			}
			append(&p.material_views, sl)
		} else {
			sl := Side_Layer{side_id = side_id, param = i32(m), cells = make([dynamic]i16)}
			for i := 0; i < n; i += 1 {
				x := i32(i % int(max(st.area.width, 1)))
				y := i32(i / int(max(st.area.width, 1)))
				v: i16 = 0
				if i_in_area(st, x, y) {
					v = i16(i_material_at(st, x, y, m))
				}
				append(&sl.cells, v)
			}
			append(&p.material_views, sl)
		}
		if m < len(side.materialview_dates) && len(side.materialview_dates[m]) > 0 {
			sl := Side_Layer{side_id = side_id, param = i32(m), cells = make([dynamic]i16)}
			for i := 0; i < n; i += 1 {
				v: i16 = 0
				if i < len(side.materialview_dates[m]) { v = side.materialview_dates[m][i] }
				append(&sl.cells, v)
			}
			append(&p.material_view_dates, sl)
		}
	}
	// Weather views effective values.
	projection_copy_i16_fill(&p.temperature_view, n)
	if len(side.tempview) > 0 {
		projection_copy_i16(&p.temperature_view, side.tempview[:])
	} else if st.temps_def {
		projection_copy_i16(&p.temperature_view, st.temperatures[:])
	}
	if len(side.tempview_date) > 0 {
		projection_copy_i16(&p.temperature_view_dates, side.tempview_date[:])
	}
	projection_copy_i16_fill(&p.cloud_view, n)
	projection_copy_i16_fill(&p.cloud_bottom_view, n)
	projection_copy_i16_fill(&p.cloud_height_view, n)
	if len(side.cloudview) > 0 {
		projection_copy_i16(&p.cloud_view, side.cloudview[:])
	} else if st.clouds_def {
		projection_copy_i16(&p.cloud_view, st.clouds[:])
	}
	if len(side.cloudbottomview) > 0 {
		projection_copy_i16(&p.cloud_bottom_view, side.cloudbottomview[:])
	} else if st.cloud_bottoms_def {
		projection_copy_i16(&p.cloud_bottom_view, st.cloud_bottoms[:])
	}
	if len(side.cloudheightview) > 0 {
		projection_copy_i16(&p.cloud_height_view, side.cloudheightview[:])
	} else if st.cloud_heights_def {
		projection_copy_i16(&p.cloud_height_view, st.cloud_heights[:])
	}
	if len(side.cloudview_date) > 0 {
		projection_copy_i16(&p.cloud_view_dates, side.cloudview_date[:])
	}
	projection_copy_i16_fill(&p.wind_view, n)
	if len(side.windview) > 0 {
		projection_copy_i16(&p.wind_view, side.windview[:])
	} else if st.winds_def {
		projection_copy_i16(&p.wind_view, st.winds[:])
	}
	if len(side.windview_date) > 0 {
		projection_copy_i16(&p.wind_view_dates, side.windview_date[:])
	}
	// Unit views: game-over/show-all synthesizes a complete authoritative view
	// of every live unit; otherwise use exactly the stored side views.
	if show_all {
		for ui := 0; ui < len(st.units); ui += 1 {
			u := &st.units[ui]
			if !u.used || !u.alive || !i_in_area(st, u.x, u.y) { continue }
			transport_uid: i32 = -1
			if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
				tr := &st.units[int(u.transport_id)]
				if tr.used && tr.alive { transport_uid = tr.id }
			}
			occ_count: i32 = 0
			for &other in st.units {
				if !other.used || !other.alive { continue }
				if int(other.transport_id) == ui { occ_count += 1 }
			}
			siden: i32 = 0
			if int(u.side) >= 0 && int(u.side) < len(st.sides) {
				siden = st.sides[int(u.side)].id
			}
			append(&p.unit_views, Unit_View_Entry{
				utype = u.utype, siden = siden, size = 0,
				x = u.x, y = u.y,
				complete = 1 if i_hu_completed(st, ui) else 0,
				date = p.turn, uid = u.id,
				transport_uid = transport_uid, occupant_count = occ_count,
				name = strings.clone(u.name),
				image_name = strings.clone(u.image_name),
			})
		}
	} else if side.unit_views_alloc {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				uv := i_uv_first_at(st, slot, x, y)
				for uv >= 0 {
					v := &side.unit_views[uv]
					transport_uid: i32 = -1
					if v.transport >= 0 && v.transport < len(side.unit_views) && side.unit_views[v.transport].alive {
						transport_uid = side.unit_views[v.transport].uid
					}
					occ_count: i32 = 0
					oc := v.occupant
					for guard := 0; oc >= 0 && oc < len(side.unit_views) && guard < 64; guard += 1 {
						if side.unit_views[oc].alive { occ_count += 1 }
						oc = side.unit_views[oc].nexthere
					}
					append(&p.unit_views, Unit_View_Entry{
						utype = v.utype, siden = v.siden, size = v.size,
						x = v.x, y = v.y, complete = v.complete,
						date = v.date, uid = v.uid,
						transport_uid = transport_uid, occupant_count = occ_count,
						name = strings.clone(v.name),
						image_name = strings.clone(v.image_name),
					})
					uv = i_uv_traversal_next(st, slot, uv, x, y)
				}
			}
		}
	}
	// Detailed state only for the projector's own units.
	for ui := 0; ui < len(st.units); ui += 1 {
		u := &st.units[ui]
		if !u.used || !u.alive || int(u.side) != slot { continue }
		transport_uid: i32 = -1
		if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
			tr := &st.units[int(u.transport_id)]
			if tr.used && tr.alive { transport_uid = tr.id }
		}
		occ_count: i32 = 0
		for &other in st.units {
			if !other.used || !other.alive { continue }
			if int(other.transport_id) == ui { occ_count += 1 }
		}
		hp_max := i32(i_u_prop_int(st, int(u.utype), "hp-max"))
		ou := Projected_Own_Unit{
			id = u.id, utype = u.utype, side_id = side_id,
			orig_side_id = st.sides[int(u.origside)].id if int(u.origside) >= 0 && int(u.origside) < len(st.sides) else 0,
			x = u.x, y = u.y, z = u.z,
			hp = u.hp, acp = u.acp, init_acp = u.initacp,
			cp = u.cp, cxp = u.cxp, morale = u.morale,
			number = u.number, tracking = u.tracking, point_value = u.point_value,
			appear = u.appear, disappear = u.disappear,
			alive = u.alive, complete = i_hu_completed(st, ui),
			actor_present = u.act_present, init_acp_present = u.act_present,
			actual_moves = u.actualmoves,
			plan_type = u.plan_type, plan_asleep = u.plan_asleep,
			plan_reserve = u.plan_reserve, plan_delayed = u.plan_delayed,
			plan_wait = u.plan_wait, plan_ai_control = u.plan_aicontrol,
			task_count = len(u.tasks), hp_max = hp_max,
			transport_uid = transport_uid, occupant_count = occ_count,
			name = strings.clone(u.name), image_name = strings.clone(u.image_name),
			supply = make([dynamic]i64),
		}
		for v in u.supply { append(&ou.supply, v) }
		append(&p.own_units, ou)
	}
	// History events visible to this side.
	sid := int(side_id)
	for ev in st.hist_events {
		visible := ev.observers == -1 ||
			(ev.observers != 0 && sid >= 0 && sid < 32 &&
				(i32(1) << u32(sid) & ev.observers) != 0)
		if !visible { continue }
		append(&p.history, History_Event_State{
			startdate = ev.startdate, enddate = ev.enddate,
			typ = strings.clone(dump_hevt_name(ev.type)),
			observers_all = ev.observers == -1,
			observers_mask = 0 if ev.observers == -1 else i64(ev.observers),
			data = ev.data,
		})
	}
	// Past units: own side or referenced by a visible event.
	for pu in st.past_units {
		include := pu.side_id == side_id
		if !include {
			for ev in p.history {
				for i := 0; i < 4; i += 1 {
					if ev.data[i] == pu.id { include = true; break }
				}
				if include { break }
			}
		}
		if !include { continue }
		append(&p.past_units, Past_Unit_State{
			id = pu.id, utype = pu.utype,
			x = pu.x, y = pu.y, z = pu.z,
			side_id = pu.side_id,
			name = strings.clone(pu.name), number = pu.number,
		})
	}
	// Per-side notices.
	prefix := fmt.aprintf("To s%d ", side_id)
	defer delete(prefix)
	for line in st.notices {
		if strings.has_prefix(line, prefix) {
			append(&p.notices, strings.clone(line))
		}
	}
	return p, true
}

// Deep-copy a side projection for transient presentation snapshots (combat
// timing freezes the pre-action map view while authoritative state has already
// advanced). Caller owns the clone and releases it with projection_clear.
projection_clone :: proc(src: ^Side_Projection) -> (dst: Side_Projection) {
	dst.side_id = src.side_id
	dst.side_name = strings.clone(src.side_name)
	dst.turn = src.turn
	dst.geometry = src.geometry
	dst.geometry.image_name = strings.clone(src.geometry.image_name)
	clone_i16 :: proc(out: ^[dynamic]i16, vals: []i16) {
		out^ = make([dynamic]i16)
		append(out, ..vals)
	}
	clone_i16(&dst.coverage, src.coverage[:])
	clone_i16(&dst.terrain_view, src.terrain_view[:])
	clone_i16(&dst.terrain_view_dates, src.terrain_view_dates[:])
	for sl in src.aux_terrain_views {
		ns := Side_Layer{side_id = sl.side_id, param = sl.param}
		append(&ns.cells, ..sl.cells[:])
		append(&dst.aux_terrain_views, ns)
	}
	for sl in src.material_views {
		ns := Side_Layer{side_id = sl.side_id, param = sl.param}
		append(&ns.cells, ..sl.cells[:])
		append(&dst.material_views, ns)
	}
	for sl in src.material_view_dates {
		ns := Side_Layer{side_id = sl.side_id, param = sl.param}
		append(&ns.cells, ..sl.cells[:])
		append(&dst.material_view_dates, ns)
	}
	clone_i16(&dst.temperature_view, src.temperature_view[:])
	clone_i16(&dst.temperature_view_dates, src.temperature_view_dates[:])
	clone_i16(&dst.cloud_view, src.cloud_view[:])
	clone_i16(&dst.cloud_bottom_view, src.cloud_bottom_view[:])
	clone_i16(&dst.cloud_height_view, src.cloud_height_view[:])
	clone_i16(&dst.cloud_view_dates, src.cloud_view_dates[:])
	clone_i16(&dst.wind_view, src.wind_view[:])
	clone_i16(&dst.wind_view_dates, src.wind_view_dates[:])
	for &e in src.unit_views {
		ne := e
		ne.name = strings.clone(e.name)
		ne.image_name = strings.clone(e.image_name)
		append(&dst.unit_views, ne)
	}
	for &ou in src.own_units {
		no := ou
		no.name = strings.clone(ou.name)
		no.image_name = strings.clone(ou.image_name)
		no.supply = make([dynamic]i64)
		append(&no.supply, ..ou.supply[:])
		append(&dst.own_units, no)
	}
	for &ev in src.history {
		ne := ev
		ne.typ = strings.clone(ev.typ)
		append(&dst.history, ne)
	}
	for &pu in src.past_units {
		np := pu
		np.name = strings.clone(pu.name)
		append(&dst.past_units, np)
	}
	for line in src.notices {
		append(&dst.notices, strings.clone(line))
	}
	return dst
}

runtime_side_projection :: proc(rt: ^Runtime, side_id: i32) -> (Side_Projection, bool) {
	return projection_build(&rt.st, side_id)
}

projection_format_rows :: proc(b: ^strings.Builder, title: string, vals: []i16, w, h: int) {
	fmt.sbprintf(b, "%s %d %d\n", title, w, h)
	for y := h - 1; y >= 0; y -= 1 {
		for x := 0; x < w; x += 1 {
			if x > 0 { strings.write_byte(b, ' ') }
			v: i16 = 0
			idx := y * w + x
			if idx >= 0 && idx < len(vals) { v = vals[idx] }
			fmt.sbprintf(b, "%d", v)
		}
		strings.write_byte(b, '\n')
	}
}

projection_format_text :: proc(p: ^Side_Projection) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	w := int(p.geometry.width)
	h := int(p.geometry.height)
	fmt.sbprintf(&b, "projection side %d ", p.side_id)
	dump_escape(&b, p.side_name)
	fmt.sbprintf(&b, " turn %d geometry %d %d xwrap=%v\n", p.turn, w, h, p.geometry.xwrap)
	projection_format_rows(&b, "coverage", p.coverage[:], w, h)
	projection_format_rows(&b, "terrain-view", p.terrain_view[:], w, h)
	if len(p.terrain_view_dates) > 0 {
		projection_format_rows(&b, "terrain-view-dates", p.terrain_view_dates[:], w, h)
	}
	for sl in p.aux_terrain_views {
		projection_format_rows(&b, fmt.tprintf("aux-terrain-view %d", sl.param), sl.cells[:], w, h)
	}
	for sl in p.material_views {
		projection_format_rows(&b, fmt.tprintf("material-view %d", sl.param), sl.cells[:], w, h)
	}
	for sl in p.material_view_dates {
		projection_format_rows(&b, fmt.tprintf("material-view-dates %d", sl.param), sl.cells[:], w, h)
	}
	projection_format_rows(&b, "temperature-view", p.temperature_view[:], w, h)
	if len(p.temperature_view_dates) > 0 {
		projection_format_rows(&b, "temperature-view-dates", p.temperature_view_dates[:], w, h)
	}
	projection_format_rows(&b, "cloud-view", p.cloud_view[:], w, h)
	projection_format_rows(&b, "cloud-bottom-view", p.cloud_bottom_view[:], w, h)
	projection_format_rows(&b, "cloud-height-view", p.cloud_height_view[:], w, h)
	if len(p.cloud_view_dates) > 0 {
		projection_format_rows(&b, "cloud-view-dates", p.cloud_view_dates[:], w, h)
	}
	projection_format_rows(&b, "wind-view", p.wind_view[:], w, h)
	if len(p.wind_view_dates) > 0 {
		projection_format_rows(&b, "wind-view-dates", p.wind_view_dates[:], w, h)
	}
	for e in p.unit_views {
		fmt.sbprintf(&b, "unit-view utype=%d siden=%d size=%d x=%d y=%d complete=%d date=%d uid=%d transport=%d occupants=%d name=",
			e.utype, e.siden, e.size, e.x, e.y, e.complete, e.date, e.uid, e.transport_uid, e.occupant_count)
		dump_escape(&b, e.name)
		strings.write_string(&b, " image=")
		dump_escape(&b, e.image_name)
		strings.write_byte(&b, '\n')
	}
	for u in p.own_units {
		fmt.sbprintf(&b, "own-unit id=%d utype=%d x=%d y=%d z=%d hp=%d hp-max=%d acp=%d init-acp=%d cp=%d cxp=%d morale=%d complete=%v actor=%v plan=%d tasks=%d asleep=%v reserve=%v delayed=%v wait=%v transport=%d occupants=%d name=",
			u.id, u.utype, u.x, u.y, u.z, u.hp, u.hp_max, u.acp, u.init_acp,
			u.cp, u.cxp, u.morale, u.complete, u.actor_present, u.plan_type,
			u.task_count, u.plan_asleep, u.plan_reserve, u.plan_delayed, u.plan_wait,
			u.transport_uid, u.occupant_count)
		dump_escape(&b, u.name)
		strings.write_byte(&b, '\n')
	}
	for ev in p.history {
		fmt.sbprintf(&b, "history start=%d end=%d typ=%s observers=", ev.startdate, ev.enddate, ev.typ)
		if ev.observers_all {
			strings.write_string(&b, "all")
		} else {
			fmt.sbprintf(&b, "%d", ev.observers_mask)
		}
		for d in ev.data { fmt.sbprintf(&b, " %d", d) }
		strings.write_byte(&b, '\n')
	}
	for pu in p.past_units {
		fmt.sbprintf(&b, "past-unit id=%d utype=%d x=%d y=%d z=%d side=%d name=",
			pu.id, pu.utype, pu.x, pu.y, pu.z, pu.side_id)
		dump_escape(&b, pu.name)
		strings.write_byte(&b, '\n')
	}
	for n in p.notices {
		strings.write_string(&b, "notice ")
		dump_escape(&b, n)
		strings.write_byte(&b, '\n')
	}
	return strings.clone(strings.to_string(b))
}

runtime_side_projection_text :: proc(rt: ^Runtime, side_id: i32) -> (string, bool) {
	p, ok := projection_build(&rt.st, side_id)
	if !ok { return "", false }
	defer projection_clear(&p)
	return projection_format_text(&p), true
}

// Initial-state side snapshot consistent with the fog projection (hidden
// enemy units and private fields never appear).
side_projection_snapshot_from_state :: proc(st: ^Init_State, side_id: i32) -> (string, bool) {
	p, ok := projection_build(st, side_id)
	if !ok { return "", false }
	defer projection_clear(&p)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "side %d ", p.side_id)
	dump_escape(&b, p.side_name)
	strings.write_byte(&b, '\n')
	for e in p.unit_views {
		tname := fmt.tprintf("u%d", e.utype)
		if e.utype >= 0 && int(e.utype) < len(st.units_def.rows) {
			tname = st.units_def.rows[e.utype].name
		}
		fmt.sbprintf(&b, "unit %d %s %d %d %d\n", e.uid, tname, e.x, e.y, e.siden)
	}
	return strings.clone(strings.to_string(b)), true
}

side_projection_init_snapshot :: proc(lib_root, module: string, side_id: i32, seed: u64) -> (string, string) {
	st := init_state_new(seed)
	st.quiet_notices = true
	defer init_state_destroy(&st)
	err := init_run(&st, lib_root, module, seed, nil)
	if err != "" { return "", err }
	text, ok := side_projection_snapshot_from_state(&st, side_id)
	if !ok { return "", "unknown side" }
	return text, ""
}

side_projection_game_snapshot :: proc(lib_root, game_path: string, side_id: i32, seed: u64) -> (string, string) {
	st := init_state_new(seed)
	st.quiet_notices = true
	defer init_state_destroy(&st)
	err := init_run_game_file(&st, lib_root, game_path, seed)
	if err != "" { return "", err }
	text, ok := side_projection_snapshot_from_state(&st, side_id)
	if !ok { return "", "unknown side" }
	return text, ""
}

// Deterministic binary encoding for snapshots/network clients.
projection_serialize :: proc(p: ^Side_Projection) -> []u8 {
	w := State_Writer{}
	magic := PROJECTION_MAGIC
	for i := 0; i < len(magic); i += 1 { w_u8(&w, magic[i]) }
	w_i32(&w, p.side_id)
	w_bytes(&w, p.side_name)
	w_i32(&w, p.turn)
	g := p.geometry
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
	w_i16_slice(&w, p.coverage[:])
	w_i16_slice(&w, p.terrain_view[:])
	w_i16_slice(&w, p.terrain_view_dates[:])
	w_side_layers(&w, p.aux_terrain_views[:])
	w_side_layers(&w, p.material_views[:])
	w_side_layers(&w, p.material_view_dates[:])
	w_i16_slice(&w, p.temperature_view[:])
	w_i16_slice(&w, p.temperature_view_dates[:])
	w_i16_slice(&w, p.cloud_view[:])
	w_i16_slice(&w, p.cloud_bottom_view[:])
	w_i16_slice(&w, p.cloud_height_view[:])
	w_i16_slice(&w, p.cloud_view_dates[:])
	w_i16_slice(&w, p.wind_view[:])
	w_i16_slice(&w, p.wind_view_dates[:])
	w_u32(&w, u32(len(p.unit_views)))
	for e in p.unit_views {
		w_i32(&w, e.utype); w_i32(&w, e.siden); w_i32(&w, e.size)
		w_i32(&w, e.x); w_i32(&w, e.y); w_i32(&w, e.complete)
		w_i32(&w, e.date); w_i32(&w, e.uid)
		w_bytes(&w, e.name); w_bytes(&w, e.image_name)
		w_i32(&w, e.transport_uid); w_i32(&w, e.occupant_count)
	}
	w_u32(&w, u32(len(p.own_units)))
	for u in p.own_units {
		w_i32(&w, u.id); w_i32(&w, u.utype); w_i32(&w, u.side_id)
		w_i32(&w, u.orig_side_id)
		w_i32(&w, u.x); w_i32(&w, u.y); w_i32(&w, u.z)
		w_i32(&w, u.hp); w_i32(&w, u.acp); w_i32(&w, u.init_acp)
		w_i32(&w, u.cp); w_i32(&w, u.cxp); w_i32(&w, u.morale)
		w_i32(&w, u.number); w_i32(&w, u.tracking)
		w_i32(&w, u.point_value); w_i32(&w, u.appear); w_i32(&w, u.disappear)
		w_bool(&w, u.alive); w_bool(&w, u.complete)
		w_bool(&w, u.actor_present); w_bool(&w, u.init_acp_present)
		w_i32(&w, u.actual_moves)
		w_i32(&w, u.plan_type); w_bool(&w, u.plan_asleep)
		w_bool(&w, u.plan_reserve); w_bool(&w, u.plan_delayed)
		w_bool(&w, u.plan_wait); w_bool(&w, u.plan_ai_control)
		w_i32(&w, i32(u.task_count))
		w_bytes(&w, u.name); w_bytes(&w, u.image_name)
		w_i64_slice(&w, u.supply[:])
		w_i32(&w, u.hp_max); w_i32(&w, u.transport_uid); w_i32(&w, u.occupant_count)
	}
	w_u32(&w, u32(len(p.history)))
	for h in p.history {
		w_i32(&w, h.startdate); w_i32(&w, h.enddate); w_bytes(&w, h.typ)
		w_bool(&w, h.observers_all); w_i64(&w, h.observers_mask)
		for d in h.data { w_i32(&w, d) }
	}
	w_u32(&w, u32(len(p.past_units)))
	for pu in p.past_units {
		w_i32(&w, pu.id); w_i32(&w, pu.utype)
		w_i32(&w, pu.x); w_i32(&w, pu.y); w_i32(&w, pu.z)
		w_i32(&w, pu.side_id); w_bytes(&w, pu.name); w_i32(&w, pu.number)
	}
	w_u32(&w, u32(len(p.notices)))
	for n in p.notices { w_bytes(&w, n) }
	return w.buf[:]
}

projection_deserialize :: proc(data: []u8) -> (p: Side_Projection, err: string) {
	magic := PROJECTION_MAGIC
	if len(data) < len(magic) {
		return p, codec_error("truncated projection header")
	}
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] { return p, codec_error("invalid projection magic") }
	}
	d := Decoder{r = State_Reader{data = data, pos = len(PROJECTION_MAGIC)}, ok = true}
	p.side_id = d_i32(&d)
	p.side_name = d_string(&d)
	p.turn = d_i32(&d)
	g := &p.geometry
	g.width = d_i32(&d); g.height = d_i32(&d)
	g.halfwidth = d_i32(&d); g.halfheight = d_i32(&d)
	g.maxdim = d_i32(&d); g.numcells = d_i32(&d)
	g.xwrap = d_bool(&d)
	g.fullwidth = d_i32(&d); g.fullheight = d_i32(&d)
	g.fullx = d_i32(&d); g.fully = d_i32(&d)
	g.latitude = d_i32(&d); g.longitude = d_i32(&d)
	g.cellwidth = d_i32(&d); g.projection = d_i32(&d)
	g.sunx = d_i32(&d); g.suny = d_i32(&d)
	g.circumference = d_i32(&d)
	g.daylight_fraction = d_i32(&d); g.twilight_fraction = d_i32(&d)
	g.daylength = d_i32(&d); g.yearlength = d_i32(&d)
	g.axial_tilt = d_i32(&d)
	g.image_name = d_string(&d)
	i16_to_dyn :: proc(dst: ^[dynamic]i16, src: []i16) {
		delete(dst^)
		dst^ = make([dynamic]i16, len(src))
		for v, i in src { dst[i] = v }
	}
	if d.ok { s := d_i16_slice(&d); if d.ok { i16_to_dyn(&p.coverage, s); delete(s) } }
	if d.ok { s := d_i16_slice(&d); if d.ok { i16_to_dyn(&p.terrain_view, s); delete(s) } }
	if d.ok { s := d_i16_slice(&d); if d.ok { i16_to_dyn(&p.terrain_view_dates, s); delete(s) } }
	if d.ok { d_side_layers(&d, &p.aux_terrain_views) }
	if d.ok { d_side_layers(&d, &p.material_views) }
	if d.ok { d_side_layers(&d, &p.material_view_dates) }
	for dst in ([?]^[dynamic]i16{
		&p.temperature_view, &p.temperature_view_dates, &p.cloud_view,
		&p.cloud_bottom_view, &p.cloud_height_view, &p.cloud_view_dates,
		&p.wind_view, &p.wind_view_dates,
	}) {
		if !d.ok { break }
		s := d_i16_slice(&d)
		if d.ok { i16_to_dyn(dst, s); delete(s) }
	}
	n := d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		e := Unit_View_Entry{}
		e.utype = d_i32(&d); e.siden = d_i32(&d); e.size = d_i32(&d)
		e.x = d_i32(&d); e.y = d_i32(&d); e.complete = d_i32(&d)
		e.date = d_i32(&d); e.uid = d_i32(&d)
		e.name = d_string(&d); e.image_name = d_string(&d)
		e.transport_uid = d_i32(&d); e.occupant_count = d_i32(&d)
		if d.ok { append(&p.unit_views, e) }
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		u := Projected_Own_Unit{}
		u.id = d_i32(&d); u.utype = d_i32(&d); u.side_id = d_i32(&d)
		u.orig_side_id = d_i32(&d)
		u.x = d_i32(&d); u.y = d_i32(&d); u.z = d_i32(&d)
		u.hp = d_i32(&d); u.acp = d_i32(&d); u.init_acp = d_i32(&d)
		u.cp = d_i32(&d); u.cxp = d_i32(&d); u.morale = d_i32(&d)
		u.number = d_i32(&d); u.tracking = d_i32(&d)
		u.point_value = d_i32(&d); u.appear = d_i32(&d); u.disappear = d_i32(&d)
		u.alive = d_bool(&d); u.complete = d_bool(&d)
		u.actor_present = d_bool(&d); u.init_acp_present = d_bool(&d)
		u.actual_moves = d_i32(&d)
		u.plan_type = d_i32(&d); u.plan_asleep = d_bool(&d)
		u.plan_reserve = d_bool(&d); u.plan_delayed = d_bool(&d)
		u.plan_wait = d_bool(&d); u.plan_ai_control = d_bool(&d)
		u.task_count = int(d_i32(&d))
		u.name = d_string(&d); u.image_name = d_string(&d)
		if d.ok {
			ss := d_i64_slice(&d)
			if d.ok {
				u.supply = make([dynamic]i64, len(ss))
				for v, j in ss { u.supply[j] = v }
				delete(ss)
			}
		}
		u.hp_max = d_i32(&d); u.transport_uid = d_i32(&d); u.occupant_count = d_i32(&d)
		if d.ok { append(&p.own_units, u) }
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		h := History_Event_State{}
		h.startdate = d_i32(&d); h.enddate = d_i32(&d); h.typ = d_string(&d)
		h.observers_all = d_bool(&d); h.observers_mask = d_i64(&d)
		for j in 0 ..< 4 { h.data[j] = d_i32(&d) }
		if d.ok { append(&p.history, h) }
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		pu := Past_Unit_State{}
		pu.id = d_i32(&d); pu.utype = d_i32(&d)
		pu.x = d_i32(&d); pu.y = d_i32(&d); pu.z = d_i32(&d)
		pu.side_id = d_i32(&d); pu.name = d_string(&d); pu.number = d_i32(&d)
		if d.ok { append(&p.past_units, pu) }
	}
	n = d_u32(&d)
	if int(n) > MAX_CODEC_ELEMS { d.ok = false }
	for i := 0; i < int(n) && d.ok; i += 1 {
		s := d_string(&d)
		if d.ok { append(&p.notices, s) }
	}
	if !d.ok || d.r.pos != len(d.r.data) {
		projection_clear(&p)
		return p, codec_error("malformed or trailing projection payload at byte %d", d.r.pos)
	}
	return p, ""
}

projection_roundtrip_equal :: proc(a, b: ^Side_Projection) -> bool {
	return projection_format_text(a) == projection_format_text(b)
}
