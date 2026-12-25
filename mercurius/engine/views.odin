package engine

import "core:strings"

// Exact historical side view layers (terrain/material/weather) and unit view
// stacks. These routines mirror kernel/side.c's view storage and update
// semantics so hidden turn-start state can be compared and simulated without
// approximating visibility or mistaken identifications.

VIEW_HASH_SIZE :: 257

i_view_turn :: proc(st: ^Init_State) -> i32 {
	return i32(init_globals_get_int(st, "turn"))
}

i_side_has_terrview :: proc(st: ^Init_State, side_idx: int) -> bool {
	return side_idx >= 0 && side_idx < len(st.sides) && st.sides[side_idx].terrview_alloc
}

i_terrain_view_val :: proc(st: ^Init_State, side_idx: int, x, y: i32) -> i32 {
	if side_idx < 0 || side_idx >= len(st.sides) { return 0 }
	if !i_in_area(st, x, y) { return 0 }
	s := &st.sides[side_idx]
	if s.terrview_alloc {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.terrain_view_vals) { return i32(s.terrain_view_vals[idx]) }
		return 0
	}
	return i_terrain_at(st, x, y) + 1
}

i_terrain_view_date_val :: proc(st: ^Init_State, side_idx: int, x, y: i32) -> i32 {
	if side_idx < 0 || side_idx >= len(st.sides) { return 0 }
	if !i_in_area(st, x, y) { return 0 }
	s := &st.sides[side_idx]
	if s.terrview_date_alloc {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.terrain_view_dates) { return i32(s.terrain_view_dates[idx]) }
	}
	return 0
}

i_set_tview_val :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, x, y: i32, v: i32) {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return }
	idx := i_cell_index(st, x, y)
	s := &st.sides[side_idx]
	if s.terrview_alloc && idx >= 0 && idx < len(s.terrain_view_vals) {
		s.terrain_view_vals[idx] = i16(v)
	}
	if sim != nil && side_idx < len(sim.terrain_known) && idx >= 0 && idx < len(sim.terrain_known[side_idx]) {
		if s.terrview_alloc { sim.terrain_known[side_idx][idx] = v != 0 }
		else { sim.terrain_known[side_idx][idx] = true }
	}
}

i_set_tview_date :: proc(st: ^Init_State, side_idx: int, x, y: i32, v: i32) {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return }
	s := &st.sides[side_idx]
	if s.terrview_date_alloc {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.terrain_view_dates) { s.terrain_view_dates[idx] = i16(v) }
	}
}

i_material_view_val :: proc(st: ^Init_State, side_idx: int, x, y: i32, m: int) -> i32 {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return 0 }
	s := &st.sides[side_idx]
	if m >= 0 && m < len(s.materialview) && len(s.materialview[m]) > 0 {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.materialview[m]) { return i32(s.materialview[m][idx]) }
	}
	if i_material_cell_defined(st, m) {
		return i32(i_material_at(st, x, y, m))
	}
	return 0
}

i_set_material_view_val :: proc(st: ^Init_State, side_idx: int, x, y: i32, m: int, v: i32) {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return }
	s := &st.sides[side_idx]
	if m >= 0 && m < len(s.materialview) && len(s.materialview[m]) > 0 {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.materialview[m]) { s.materialview[m][idx] = i16(v) }
	}
}

i_set_material_view_date :: proc(st: ^Init_State, side_idx: int, x, y: i32, m: int, v: i32) {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return }
	s := &st.sides[side_idx]
	if m >= 0 && m < len(s.materialview_dates) && len(s.materialview_dates[m]) > 0 {
		idx := i_cell_index(st, x, y)
		if idx >= 0 && idx < len(s.materialview_dates[m]) { s.materialview_dates[m][idx] = i16(v) }
	}
}

i_sim_see_materials :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, x, y: i32) -> bool {
	if !sim.any_material_views { return false }
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return false }
	update := false
	nm := len(st.materials.rows)
	turn := i_view_turn(st)
	s := &st.sides[side_idx]
	for m := 0; m < nm; m += 1 {
		if m >= len(sim.any_material_views_by_m) || !sim.any_material_views_by_m[m] { continue }
		cur := i_material_view_val(st, side_idx, x, y, m)
		actual := i64(0)
		if i_material_cell_defined(st, m) { actual = i_material_at(st, x, y, m) }
		if i64(cur) != actual {
			i_set_material_view_val(st, side_idx, x, y, m, i32(actual))
			update = true
		}
		if m < len(s.materialview_dates) && len(s.materialview_dates[m]) > 0 {
			i_set_material_view_date(st, side_idx, x, y, m, turn)
		}
	}
	return update
}

i_sim_see_weather :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, x, y: i32) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) || !i_in_area(st, x, y) { return false }
	s := &st.sides[side_idx]
	idx := i_cell_index(st, x, y)
	update := false
	turn := i_view_turn(st)
	if st.temps_def {
		if len(s.tempview) > 0 && idx >= 0 && idx < len(s.tempview) {
			actual := i32(st.temperatures[idx])
			if i32(s.tempview[idx]) != actual {
				s.tempview[idx] = i16(actual)
				update = true
			}
		}
		if !sim.see_weather_always && len(s.tempview_date) > 0 && idx >= 0 && idx < len(s.tempview_date) {
			s.tempview_date[idx] = i16(turn)
		}
	}
	if st.clouds_def {
		if len(s.cloudview) > 0 && idx >= 0 && idx < len(s.cloudview) {
			actual := i32(st.clouds[idx])
			if i32(s.cloudview[idx]) != actual {
				s.cloudview[idx] = i16(actual)
				update = true
			}
		}
		if st.cloud_bottoms_def && len(s.cloudbottomview) > 0 && idx >= 0 && idx < len(s.cloudbottomview) {
			actual := i32(st.cloud_bottoms[idx])
			if i32(s.cloudbottomview[idx]) != actual {
				s.cloudbottomview[idx] = i16(actual)
				update = true
			}
		}
		if st.cloud_heights_def && len(s.cloudheightview) > 0 && idx >= 0 && idx < len(s.cloudheightview) {
			actual := i32(st.cloud_heights[idx])
			if i32(s.cloudheightview[idx]) != actual {
				s.cloudheightview[idx] = i16(actual)
				update = true
			}
		}
		if !sim.see_weather_always && len(s.cloudview_date) > 0 && idx >= 0 && idx < len(s.cloudview_date) {
			s.cloudview_date[idx] = i16(turn)
		}
	}
	if st.winds_def {
		if len(s.windview) > 0 && idx >= 0 && idx < len(s.windview) {
			actual := i_raw_wind_at(st, x, y)
			if i32(s.windview[idx]) != actual {
				s.windview[idx] = i16(actual)
				update = true
			}
		}
		if !sim.see_weather_always && len(s.windview_date) > 0 && idx >= 0 && idx < len(s.windview_date) {
			s.windview_date[idx] = i16(turn)
		}
	}
	return update
}

i_init_view :: proc(st: ^Init_State, side_idx: int) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) { return true }
	s := &st.sides[side_idx]
	n := i_cell_count(st)
	terrain_seen := init_globals_get_int(st, "terrain-seen") != 0
	see_terrain_always := init_globals_get_int(st, "see-terrain-always") != 0
	see_weather_always := init_globals_get_int(st, "see-weather-always") != 0
	terrainset := false
	if (!terrain_seen || !see_terrain_always) && !s.terrview_alloc {
		s.terrview_alloc = true
		delete(s.terrain_view_vals)
		s.terrain_view_vals = make([dynamic]i16, n)
		if !see_terrain_always {
			s.terrview_date_alloc = true
			delete(s.terrain_view_dates)
			s.terrain_view_dates = make([dynamic]i16, n)
			nt := len(st.terrain.rows)
			numcell := 0
			for t := 0; t < nt; t += 1 { if i_t_is_cell(st, t) { numcell += 1 } }
			if numcell < nt {
				delete(s.auxterrview)
				s.auxterrview = make([dynamic][dynamic]i16, nt)
				for t := 0; t < nt; t += 1 {
					if !i_t_is_cell(st, t) {
						s.auxterrview[t] = make([dynamic]i16, n)
					}
				}
			}
		}
	} else {
		terrainset = true
	}
	// Material views.
	if st.view_sim.any_material_views {
		nm := len(st.materials.rows)
		if len(s.materialview) != nm {
			delete(s.materialview)
			delete(s.materialview_dates)
			s.materialview = make([dynamic][dynamic]i16, nm)
			s.materialview_dates = make([dynamic][dynamic]i16, nm)
		}
		for m := 0; m < nm; m += 1 {
			if m < len(st.view_sim.any_material_views_by_m) && st.view_sim.any_material_views_by_m[m] {
				if len(s.materialview[m]) == 0 { s.materialview[m] = make([dynamic]i16, n) }
				if len(s.materialview_dates[m]) == 0 { s.materialview_dates[m] = make([dynamic]i16, n) }
			}
		}
	}
	// Weather views.
	if st.any_temp_variation && !see_weather_always {
		if len(s.tempview) == 0 { s.tempview = make([dynamic]i16, n) }
		if len(s.tempview_date) == 0 { s.tempview_date = make([dynamic]i16, n) }
	}
	if st.any_clouds && !see_weather_always {
		if len(s.cloudview) == 0 { s.cloudview = make([dynamic]i16, n) }
		if len(s.cloudbottomview) == 0 { s.cloudbottomview = make([dynamic]i16, n) }
		if len(s.cloudheightview) == 0 { s.cloudheightview = make([dynamic]i16, n) }
		if len(s.cloudview_date) == 0 { s.cloudview_date = make([dynamic]i16, n) }
	}
	if st.any_wind_variation && !see_weather_always {
		if len(s.windview) == 0 { s.windview = make([dynamic]i16, n) }
		if len(s.windview_date) == 0 { s.windview_date = make([dynamic]i16, n) }
	}
	return terrainset
}

i_uv_replace_owned :: proc(dst: ^string, src: string) {
	// Compare with NULL semantics: empty string represents NULL.
	if len(dst^) > 0 { delete(dst^) }
	dst^ = strings.clone(src)
}

i_uv_before :: proc(st: ^Init_State, a_idx, b_idx: int, side_idx: int) -> bool {
	a := &st.sides[side_idx].unit_views[a_idx]
	b := &st.sides[side_idx].unit_views[b_idx]
	if a.siden > b.siden { return false }
	if a.siden < b.siden { return true }
	aso := i_u_prop_int(st, int(a.utype), "stack-order")
	bso := i_u_prop_int(st, int(b.utype), "stack-order")
	if aso < bso { return false }
	if aso > bso { return true }
	if a.utype > b.utype { return false }
	if a.utype < b.utype { return true }
	if a.uid < b.uid { return true }
	return false
}

i_uv_ensure_hash :: proc(s: ^I_Side) {
	if !s.unit_views_alloc {
		s.unit_views_alloc = true
		delete(s.uv_hash)
		s.uv_hash = make([dynamic]int, VIEW_HASH_SIZE)
		for i := 0; i < VIEW_HASH_SIZE; i += 1 { s.uv_hash[i] = -1 }
	}
}

i_uv_hash_of :: proc(st: ^Init_State, x, y: i32) -> int {
	h := (int(i_wrapx(st, x)) ~ int(y)) % VIEW_HASH_SIZE
	if h < 0 { h += VIEW_HASH_SIZE }
	return h
}

i_uv_add_top_raw :: proc(st: ^Init_State, side_idx: int, view_idx: int, x, y: i32) {
	s := &st.sides[side_idx]
	i_uv_ensure_hash(s)
	h := i_uv_hash_of(st, x, y)
	prev := -1
	cur := s.uv_hash[h]
	for cur >= 0 {
		if i_uv_before(st, view_idx, cur, side_idx) { break }
		prev = cur
		cur = s.unit_views[cur].nextinhash
	}
	s.unit_views[view_idx].nextinhash = cur
	if prev < 0 { s.uv_hash[h] = view_idx }
	else { s.unit_views[prev].nextinhash = view_idx }
	s.unit_views[view_idx].x = x
	s.unit_views[view_idx].y = y
}

i_uv_add_occupant_raw :: proc(st: ^Init_State, side_idx: int, child_idx: int, transport_idx: int) {
	s := &st.sides[side_idx]
	top := s.unit_views[transport_idx].occupant
	next := -1
	prev := -1
	if top >= 0 {
		cur := top
		for cur >= 0 {
			if i_uv_before(st, child_idx, cur, side_idx) {
				next = cur
				if cur == top { top = child_idx }
				break
			}
			prev = cur
			cur = s.unit_views[cur].nexthere
		}
		if prev >= 0 { s.unit_views[prev].nexthere = child_idx }
	} else {
		top = child_idx
	}
	s.unit_views[child_idx].nexthere = next
	s.unit_views[transport_idx].occupant = top
}

i_uv_find_in_children :: proc(s: ^I_Side, head: int, uid: i32) -> int {
	cur := head
	for cur >= 0 {
		v := &s.unit_views[cur]
		if v.alive && v.uid == uid { return cur }
		if v.occupant >= 0 {
			r := i_uv_find_in_children(s, v.occupant, uid)
			if r >= 0 { return r }
		}
		cur = v.nexthere
	}
	return -1
}

i_uv_find :: proc(st: ^Init_State, side_idx: int, unit_slot: int) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	s := &st.sides[side_idx]
	if !s.unit_views_alloc || len(s.unit_views) == 0 { return -1 }
	if unit_slot < 0 || unit_slot >= len(st.units) { return -1 }
	uid := st.units[unit_slot].id
	for h := 0; h < VIEW_HASH_SIZE; h += 1 {
		cur := s.uv_hash[h]
		for cur >= 0 {
			v := &s.unit_views[cur]
			if v.alive && v.uid == uid { return cur }
			if v.occupant >= 0 {
				r := i_uv_find_in_children(s, v.occupant, uid)
				if r >= 0 { return r }
			}
			cur = v.nextinhash
		}
	}
	return -1
}

i_uv_remove :: proc(st: ^Init_State, side_idx: int, view_idx: int) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) { return false }
	s := &st.sides[side_idx]
	if view_idx < 0 || view_idx >= len(s.unit_views) { return false }
	if !s.unit_views[view_idx].alive { return false }
	tr := s.unit_views[view_idx].transport
	if tr >= 0 {
		// Remove from transport occupant list.
		if tr < len(s.unit_views) {
			head := s.unit_views[tr].occupant
			prev := -1
			cur := head
			for cur >= 0 {
				if cur == view_idx {
					if prev < 0 {
						s.unit_views[tr].occupant = s.unit_views[cur].nexthere
					} else {
						s.unit_views[prev].nexthere = s.unit_views[cur].nexthere
					}
					break
				}
				prev = cur
				cur = s.unit_views[cur].nexthere
			}
		}
	} else {
		// Remove from cell hash bucket.
		h := i_uv_hash_of(st, s.unit_views[view_idx].x, s.unit_views[view_idx].y)
		if len(s.uv_hash) == VIEW_HASH_SIZE {
			prev := -1
			cur := s.uv_hash[h]
			for cur >= 0 {
				if cur == view_idx {
					if prev < 0 { s.uv_hash[h] = s.unit_views[cur].nextinhash }
					else { s.unit_views[prev].nextinhash = s.unit_views[cur].nextinhash }
					break
				}
				prev = cur
				cur = s.unit_views[cur].nextinhash
			}
		}
	}
	// Recursively remove occupant views (upstream list updates parent).
	for s.unit_views[view_idx].occupant >= 0 {
		oc := s.unit_views[view_idx].occupant
		if !i_uv_remove(st, side_idx, oc) { break }
	}
	s.unit_views[view_idx].alive = false
	s.unit_views[view_idx].uid = -1
	return true
}

i_side_owns_viewer_in_unit :: proc(st: ^Init_State, side_idx: int, unit_slot: int) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := &st.units[unit_slot]
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		ou := &st.units[occ]
		if int(ou.side) == side_idx && i_u_prop_int(st, int(u.utype), "vision-range") >= 0 {
			return true
		}
		if ou.occupant >= 0 {
			if i_side_owns_viewer_in_unit(st, side_idx, occ) { return true }
		}
		occ = int(ou.nexthere)
	}
	return false
}

i_occupants_visible :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, unit_slot: int) -> bool {
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := &st.units[unit_slot]
	if u.occupant < 0 { return false }
	if sim.see_all { return true }
	if i_sim_side_sees_unit(st, sim, side_idx, unit_slot) &&
		i_u_prop_int(st, int(u.utype), "see-occupants") != 0 {
		return true
	}
	if i_side_owns_viewer_in_unit(st, side_idx, unit_slot) { return true }
	return false
}

i_uv_mistaken_type :: proc(st: ^Init_State, u2: int) -> i32 {
	total: i32 = 0
	nu := len(st.units_def.rows)
	for u3 := 0; u3 < nu; u3 += 1 {
		total += i32(itable_get(st, "looks-like", u2, u3))
	}
	if total == 0 { return i32(u2) }
	randval := init_rng_xrandom(st, total)
	tot: i32 = 0
	for u3 := 0; u3 < nu; u3 += 1 {
		tot += i32(itable_get(st, "looks-like", u2, u3))
		if randval < tot { return i32(u3) }
	}
	return i32(u2)
}

i_uv_mistake :: proc(st: ^Init_State, side_idx: int, view_idx: int) {
	if side_idx < 0 || side_idx >= len(st.sides) { return }
	s := &st.sides[side_idx]
	if view_idx < 0 || view_idx >= len(s.unit_views) { return }
	v := &s.unit_views[view_idx]
	v.utype = i_uv_mistaken_type(st, int(v.utype))
	if len(v.image_name) > 0 { delete(v.image_name) }
	v.image_name = ""
}

// Adds/updates a side's unit view through the historical path.
// Returns (view_index, pointer_nonnull). C's add_unit_view returns non-NULL
// whenever it reports a change, and also returns find_unit_view(...) (whether
// changed or not) in the transport-recursion branch.
i_uv_add :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, unit_slot: int) -> (int, bool) {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1, false }
	if unit_slot < 0 || unit_slot >= len(st.units) { return -1, false }
	u := &st.units[unit_slot]
	if !u.used { return -1, false }
	s := &st.sides[side_idx]
	tr_slot := int(u.transport_id)
	tranview := -1
	if tr_slot >= 0 {
		tranview = i_uv_find(st, side_idx, tr_slot)
		if tranview < 0 {
			_, _ = i_uv_add(st, sim, side_idx, tr_slot)
			fi := i_uv_find(st, side_idx, unit_slot)
			return fi, fi >= 0
		}
	}
	uview := i_uv_find(st, side_idx, unit_slot)
	if uview >= 0 {
		v := &s.unit_views[uview]
		bad := false
		if v.x != u.x || v.y != u.y { bad = true }
		if tr_slot >= 0 {
			if v.transport < 0 { bad = true }
			else if v.transport >= len(s.unit_views) { bad = true }
			else if s.unit_views[v.transport].uid != st.units[tr_slot].id { bad = true }
		} else {
			if v.transport >= 0 { bad = true }
		}
		if bad {
			i_uv_remove(st, side_idx, uview)
			uview = -1
		}
	}
	changed := false
	if uview < 0 {
		nv := I_UView{
			alive = true,
			utype = u.utype,
			siden = st.sides[int(u.side)].id if int(u.side) >= 0 && int(u.side) < len(st.sides) else 0,
			name = strings.clone(u.name),
			image_name = strings.clone(u.image_name),
			size = u.size,
			x = u.x, y = u.y,
			complete = 1 if i_hu_completed(st, unit_slot) else 0,
			date = i_view_turn(st),
			uid = u.id,
			transport = tranview,
			nextinhash = -1,
			nexthere = -1,
			occupant = -1,
		}
		uview = len(s.unit_views)
		append(&s.unit_views, nv)
		if tr_slot < 0 {
			i_uv_add_top_raw(st, side_idx, uview, u.x, u.y)
		} else {
			i_uv_add_occupant_raw(st, side_idx, uview, tranview)
		}
		changed = true
	} else {
		v := &s.unit_views[uview]
		if v.utype != u.utype { v.utype = u.utype; changed = true }
		siden := st.sides[int(u.side)].id if int(u.side) >= 0 && int(u.side) < len(st.sides) else 0
		if v.siden != siden { v.siden = siden; changed = true }
		if v.name != u.name { i_uv_replace_owned(&v.name, u.name); changed = true }
		if v.image_name != u.image_name { i_uv_replace_owned(&v.image_name, u.image_name); changed = true }
		if v.size != u.size { v.size = u.size; changed = true }
		comp := i32(1 if i_hu_completed(st, unit_slot) else 0)
		if v.complete != comp { v.complete = comp; changed = true }
	}
	// Clean out stale occupant views.
	if s.unit_views[uview].occupant >= 0 {
		changed = true
		for s.unit_views[uview].occupant >= 0 {
			oc := s.unit_views[uview].occupant
			if !i_uv_remove(st, side_idx, oc) { break }
		}
	}
	// Add currently visible occupants.
	if u.occupant >= 0 && i_occupants_visible(st, sim, side_idx, unit_slot) {
		n := len(s.unit_views)
		s.unit_views[uview].occupant = -1
		oc := int(u.occupant)
		for oc >= 0 && oc < len(st.units) {
			next := int(st.units[oc].nexthere)
			_, _ = i_uv_add(st, sim, side_idx, oc)
			if len(s.unit_views) != n { n = len(s.unit_views) }
			oc = next
		}
		if s.unit_views[uview].occupant >= 0 { changed = true }
	}
	s.unit_views[uview].date = i_view_turn(st)
	return uview, changed
}

i_uv_first_at :: proc(st: ^Init_State, side_idx: int, x, y: i32) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	s := &st.sides[side_idx]
	if !s.unit_views_alloc || len(s.uv_hash) != VIEW_HASH_SIZE { return -1 }
	h := i_uv_hash_of(st, x, y)
	cur := s.uv_hash[h]
	wx := i_wrapx(st, x)
	for cur >= 0 {
		v := &s.unit_views[cur]
		if v.alive && v.transport < 0 && v.x == wx && v.y == y { return cur }
		cur = v.nextinhash
	}
	return -1
}

i_uv_next_top :: proc(st: ^Init_State, side_idx: int, uview_idx: int, x, y: i32) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	s := &st.sides[side_idx]
	if uview_idx < 0 || uview_idx >= len(s.unit_views) { return -1 }
	cur := s.unit_views[uview_idx].nextinhash
	wx := i_wrapx(st, x)
	for cur >= 0 {
		v := &s.unit_views[cur]
		if v.alive && v.transport < 0 && v.x == wx && v.y == y { return cur }
		cur = v.nextinhash
	}
	return -1
}

i_uv_nextview :: proc(st: ^Init_State, side_idx: int, uview_idx: int, x, y: i32) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	v := &st.sides[side_idx].unit_views[uview_idx]
	if v.transport < 0 { return i_uv_next_top(st, side_idx, uview_idx, x, y) }
	return v.nexthere
}

i_uv_view_unit_slot :: proc(st: ^Init_State, side_idx: int, view_idx: int) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	s := &st.sides[side_idx]
	if view_idx < 0 || view_idx >= len(s.unit_views) { return -1 }
	v := &s.unit_views[view_idx]
	if !v.alive { return -1 }
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.id == v.uid { return i }
	}
	return -1
}

i_sim_see_exact :: proc(st: ^Init_State, sim: ^View_Sim, side_idx: int, x, y: i32) {
	if !i_in_area(st, x, y) { return }
	if side_idx < 0 || side_idx >= len(st.sides) { return }
	if sim.see_all { return }
	s := &st.sides[side_idx]
	oldtv := i_terrain_view_val(st, side_idx, x, y)
	newtv := i_terrain_at(st, x, y) + 1
	i_set_tview_val(st, sim, side_idx, x, y, newtv)
	if s.terrview_date_alloc { i_set_tview_date(st, side_idx, x, y, i_view_turn(st)) }
	_ = oldtv
	_ = i_sim_see_materials(st, sim, side_idx, x, y)
	_ = i_sim_see_weather(st, sim, side_idx, x, y)
	// Flush all top-level views at this cell (removal recursively clears occs).
	for {
		uv := i_uv_first_at(st, side_idx, x, y)
		if uv < 0 { break }
		if !i_uv_remove(st, side_idx, uv) { break }
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		_, _ = i_uv_add(st, sim, side_idx, cur)
		cur = next
	}
}

i_sim_all_see_occupy_exact :: proc(st: ^Init_State, sim: ^View_Sim, unit_slot: int, x, y: i32, inopen: bool) {
	if !sim.active || unit_slot < 0 || unit_slot >= len(st.units) { return }
	u := &st.units[unit_slot]
	if !u.used || !u.alive { return }
	always := i_u_prop_int(st, int(u.utype), "see-always") != 0
	ut := int(u.utype)
	for side_idx := 0; side_idx < len(st.sides); side_idx += 1 {
		if side_idx >= len(sim.side_has_view) || !sim.side_has_view[side_idx] { continue }
		if i_sim_side_sees_unit(st, sim, side_idx, unit_slot) {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else if i_sim_side_tracking_unit(st, side_idx, unit_slot) {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else if i_sim_cover_at(sim, st, side_idx, x, y) > 0 {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else {
			if always && i_terrain_view_val(st, side_idx, x, y) != 0 {
				i_sim_add_cover(sim, st, side_idx, x, y, 1)
			}
			if inopen || always {
				_ = i_sim_see_cell(st, sim, side_idx, x, y)
			}
		}
	}
	if st.gameinited {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
			if !ok { continue }
			cur := i_stack_at(st, x1, y1)
			for cur >= 0 {
				next := int(st.units[cur].nexthere)
				u2 := &st.units[cur]
				s2 := int(u2.side)
				if s2 >= 0 && s2 < len(st.sides) && s2 != int(u.side) &&
					(sim.see_all || i_sim_cover_at(sim, st, s2, x, y) >= 1) &&
					!i_unit_trusts_unit(st, cur, unit_slot) {
					ph_wake_unit(st, cur, false)
				}
				occ := int(u2.occupant)
				for occ >= 0 && occ < len(st.units) {
					nextocc := int(st.units[occ].nexthere)
					u3 := &st.units[occ]
					s3 := int(u3.side)
					if s3 >= 0 && s3 < len(st.sides) && s3 != int(u.side) &&
						(sim.see_all || i_sim_cover_at(sim, st, s3, x, y) >= 1) &&
						!i_unit_trusts_unit(st, occ, unit_slot) {
						ph_wake_unit(st, occ, false)
					}
					occ = nextocc
				}
				cur = next
			}
		}
		if !sim.overwatch_ready { i_sim_compute_overwatch_cache(st, sim) }
		if sim.any_overwatch_cache && ut >= 0 && ut < len(sim.any_overwatch_by_u) &&
			sim.any_overwatch_by_u[ut] && !st.suppress_reactions &&
			i_hu_in_play(st, unit_slot) {
			i_sim_try_overwatch_against(st, sim, unit_slot)
		}
	}
}

i_sim_compute_overwatch_cache :: proc(st: ^Init_State, sim: ^View_Sim) {
	sim.overwatch_ready = true
	sim.any_overwatch_cache = false
	nu := len(st.units_def.rows)
	delete(sim.any_overwatch_by_u)
	delete(sim.overwatch_range_max)
	delete(sim.overwatch_range_min)
	sim.any_overwatch_by_u = make([dynamic]bool, nu)
	sim.overwatch_range_max = make([dynamic]i32, nu)
	sim.overwatch_range_min = make([dynamic]i32, nu)
	for u := 0; u < nu; u += 1 {
		sim.any_overwatch_by_u[u] = false
		sim.overwatch_range_max[u] = -1
		sim.overwatch_range_min[u] = 0x7fffffff
	}
	for u1 := 0; u1 < nu; u1 += 1 {
		urange := i32(i_u_prop_int(st, u1, "range"))
		if urange <= 0 { continue }
		urange_min := i32(i_u_prop_int(st, u1, "range-min"))
		for u2 := 0; u2 < nu; u2 += 1 {
			zrange := itable_get(st, "zoo-range", u1, u2)
			if zrange > -1 && cm_fire_hit_chance(st, u1, u2) > 0 {
				sim.any_overwatch_cache = true
				sim.any_overwatch_by_u[u2] = true
				r := min(i32(zrange), urange)
				if r > sim.overwatch_range_max[u2] { sim.overwatch_range_max[u2] = r }
				zmin := itable_get(st, "zoo-range-min", u1, u2)
				rmin := max(i32(zmin), urange_min)
				if rmin < sim.overwatch_range_min[u2] { sim.overwatch_range_min[u2] = rmin }
			}
		}
	}
}

i_sim_can_overwatch :: proc(st: ^Init_State, ounit_slot, target_slot: int) -> bool {
	if ounit_slot < 0 || ounit_slot >= len(st.units) ||
		target_slot < 0 || target_slot >= len(st.units) { return false }
	ou := int(st.units[ounit_slot].utype)
	u := int(st.units[target_slot].utype)
	range := i_distance(st, st.units[ounit_slot].x, st.units[ounit_slot].y,
		st.units[target_slot].x, st.units[target_slot].y)
	if !i_between(i32(i_u_prop_int(st, ou, "range-min")), range,
		i32(i_u_prop_int(st, ou, "range"))) { return false }
	if !i_between(itable_get(st, "zoo-range-min", ou, u), range,
		itable_get(st, "zoo-range", ou, u)) { return false }
	if cm_fire_hit_chance(st, ou, u) <= 0 { return false }
	rslt := cm_check_fire_at_action(st, ounit_slot, ounit_slot, target_slot, -1)
	if rslt == RESULT_OK { return true }
	if rslt == RESULT_NO_ACP && st.units[target_slot].act_present {
		if cm_acp_to_fire(st, ou) <=
			st.units[target_slot].acp + itable_get(st, "acp-for-overwatch", ou, u) {
			return true
		}
	}
	return false
}

i_sim_overwatch_stack_preorder :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	slot: int,
	target_slot: int,
	oside: int,
	counter: ^i32,
	depth: int,
) {
	if depth > 3 || slot < 0 || slot >= len(st.units) { return }
	u2 := &st.units[slot]
	if int(u2.side) == oside && i_sim_can_overwatch(st, slot, target_slot) {
		if u2.act_present {
			u2.acp += itable_get(st, "acp-for-overwatch", int(u2.utype),
				int(st.units[target_slot].utype))
		}
		_ = cm_do_fire_at_action(st, slot, slot, target_slot, -1)
		counter^ += 1
	}
	occ := int(u2.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		i_sim_overwatch_stack_preorder(st, sim, occ, target_slot, oside, counter, depth + 1)
		occ = next
	}
}

i_sim_try_overwatch_from_cell :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	x, y: i32,
	target_slot: int,
	oside: int,
	counter: ^i32,
) {
	if !i_inside_area(st, x, y) { return }
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		i_sim_overwatch_stack_preorder(st, sim, cur, target_slot, oside, counter, 0)
		cur = next
	}
}

i_sim_overwatch_search :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	x0, y0, range_in: i32,
	target_slot: int,
	oside: int,
	counter: ^i32,
	rsltlimit: i32,
) {
	range := max(min(range_in, st.area.width), min(range_in, st.area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= range {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := ((dir + clockwise + 3) % NUMDIRS + NUMDIRS) % NUMDIRS
				x := x1 + i * DIRX[dir2]
				y := y1 + i * DIRY[dir2]
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) {
					i_sim_try_overwatch_from_cell(st, sim, xw, y, target_slot, oside, counter)
				}
				if counter^ >= rsltlimit { return }
			}
		}
		dist += 1
	}
}

i_sim_try_overwatch_against :: proc(st: ^Init_State, sim: ^View_Sim, target_slot: int) {
	if target_slot < 0 || target_slot >= len(st.units) { return }
	unit := &st.units[target_slot]
	ut := int(unit.utype)
	if !sim.overwatch_ready { i_sim_compute_overwatch_cache(st, sim) }
	counter: i32 = 0
	for oside := 0; oside < len(st.sides); oside += 1 {
		if int(unit.side) == oside { continue }
		if !i_sim_enemy_side(st, int(unit.side), oside) { continue }
		if i_uv_find(st, oside, target_slot) < 0 { continue }
		if ut < 0 || ut >= len(sim.overwatch_range_min) { continue }
		if sim.overwatch_range_min[ut] <= 0 {
			i_sim_try_overwatch_from_cell(st, sim, unit.x, unit.y, target_slot, oside, &counter)
		}
		limit := i_sim_cover_at(sim, st, oside, unit.x, unit.y)
		i_sim_overwatch_search(st, sim, unit.x, unit.y,
			sim.overwatch_range_max[ut], target_slot, oside, &counter, limit)
	}
}

i_sim_all_see_leave_exact :: proc(st: ^Init_State, sim: ^View_Sim, unit_slot: int, x, y: i32, inopen: bool) {
	if !sim.active || unit_slot < 0 || unit_slot >= len(st.units) { return }
	u := &st.units[unit_slot]
	always := i_u_prop_int(st, int(u.utype), "see-always") != 0
	for side_idx := 0; side_idx < len(st.sides); side_idx += 1 {
		if side_idx >= len(sim.side_has_view) || !sim.side_has_view[side_idx] { continue }
		if i_hu_in_play(st, unit_slot) && i_sim_side_sees_unit(st, sim, side_idx, unit_slot) {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else if i_sim_side_tracking_unit(st, side_idx, unit_slot) {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else if i_sim_cover_at(sim, st, side_idx, x, y) > 0 {
			_ = i_sim_see_cell(st, sim, side_idx, x, y)
		} else {
			if always && i_terrain_view_val(st, side_idx, x, y) != 0 {
				_ = i_sim_see_cell(st, sim, side_idx, x, y)
				if i_sim_cover_at(sim, st, side_idx, x, y) > 0 {
					i_sim_add_cover(sim, st, side_idx, x, y, -1)
				}
			}
			if inopen {
				_ = i_sim_see_cell(st, sim, side_idx, x, y)
			}
			if i_sim_cover_at(sim, st, side_idx, x, y) < 1 {
				// Flush own-side views at now-uncovered cell.
				if side_idx < len(st.sides) {
					for {
						own := -1
						cur := i_uv_first_at(st, side_idx, x, y)
						for cur >= 0 {
							if st.sides[side_idx].unit_views[cur].siden == st.sides[side_idx].id {
								own = cur
								break
							}
							// Advance via C traversal including occs.
							cur = i_uv_traversal_next(st, side_idx, cur, x, y)
						}
						if own < 0 { break }
						if !i_uv_remove(st, side_idx, own) { break }
					}
				}
			}
		}
	}
}

i_uv_traversal_next :: proc(st: ^Init_State, side_idx: int, uv_idx: int, x, y: i32) -> int {
	if side_idx < 0 || side_idx >= len(st.sides) { return -1 }
	s := &st.sides[side_idx]
	if uv_idx < 0 || uv_idx >= len(s.unit_views) { return -1 }
	v := &s.unit_views[uv_idx]
	if v.occupant >= 0 { return v.occupant }
	nxt := i_uv_nextview(st, side_idx, uv_idx, x, y)
	if nxt >= 0 { return nxt }
	if v.transport >= 0 {
		tr := v.transport
		if tr >= 0 && tr < len(s.unit_views) {
			nxt = i_uv_nextview(st, side_idx, tr, x, y)
			if nxt >= 0 { return nxt }
			tr2 := s.unit_views[tr].transport
			if tr2 >= 0 && tr2 < len(s.unit_views) {
				nxt = i_uv_nextview(st, side_idx, tr2, x, y)
				if nxt >= 0 { return nxt }
				tr3 := s.unit_views[tr2].transport
				if tr3 >= 0 && tr3 < len(s.unit_views) {
					nxt = i_uv_nextview(st, side_idx, tr3, x, y)
					if nxt >= 0 { return nxt }
				}
			}
		}
	}
	return -1
}

i_sim_all_see_cell :: proc(st: ^Init_State, sim: ^View_Sim, x, y: i32) {
	if !i_in_area(st, x, y) { return }
	for side := 0; side < len(st.sides); side += 1 {
		_ = i_sim_see_cell(st, sim, side, x, y)
	}
}

i_stack_with_occs_iter :: proc(st: ^Init_State, x, y: i32, body: proc(st: ^Init_State, slot: int, data: rawptr), data: rawptr) {
	// Mirrors for_all_stack_with_occs up to the macro's depth limit by using
	// recursive preorder, which matches for the unit depths that occur here.
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next_top := int(st.units[cur].nexthere)
		stack_occ_preorder(st, cur, body, data, 0)
		cur = next_top
	}
}

stack_occ_preorder :: proc(st: ^Init_State, slot: int, body: proc(st: ^Init_State, slot: int, data: rawptr), data: rawptr, depth: int) {
	if depth > 3 { return }
	body(st, slot, data)
	occ := int(st.units[slot].occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		stack_occ_preorder(st, occ, body, data, depth + 1)
		occ = next
	}
}
