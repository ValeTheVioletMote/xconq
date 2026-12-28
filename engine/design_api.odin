package engine

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "mercurius:gdl"

// M14 headless design/authoring API. All edits are deterministic, validate
// inputs, and operate only on owned Init_State storage. Path handling for map
// and save files is delegated to save_resolve_path/save_write_atomic.

Design_Edit_Error :: string // empty means success; owned when non-empty

design_err_lit :: proc(msg: string) -> string {
	return strings.clone(msg)
}

design_errf :: proc(format: string, args: ..any) -> string {
	return fmt.aprintf(format, ..args)
}

design_lookup_type_index :: proc(name: string, count: int) -> (int, bool) {
	if len(name) == 0 { return -1, false }
	if n, ok := strconv.parse_i64(name); ok {
		if n >= 0 && int(n) < count { return int(n), true }
		return -1, false
	}
	return -1, false
}

design_terrain_index :: proc(st: ^Init_State, name: string) -> (int, bool) {
	if n, ok := design_lookup_type_index(name, len(st.terrain.rows)); ok { return n, true }
	for row, i in st.terrain.rows {
		if row.name == name { return i, true }
	}
	return -1, false
}

design_material_index :: proc(st: ^Init_State, name: string) -> (int, bool) {
	if n, ok := design_lookup_type_index(name, len(st.materials.rows)); ok { return n, true }
	for row, i in st.materials.rows {
		if row.name == name { return i, true }
	}
	return -1, false
}

design_unit_type_index :: proc(st: ^Init_State, name: string) -> (int, bool) {
	if n, ok := design_lookup_type_index(name, len(st.units_def.rows)); ok { return n, true }
	for row, i in st.units_def.rows {
		if row.name == name { return i, true }
	}
	return -1, false
}

design_side_slot :: proc(st: ^Init_State, side_num: i32) -> int {
	return init_side_index_by_id(st, side_num)
}

design_unit_slot :: proc(st: ^Init_State, unit_id: i32) -> int {
	return i_find_unit_by_id(st, unit_id)
}

// ---- Area painting (historical kernel/world.c paint_* semantics) ----

design_for_area :: proc(
	st: ^Init_State,
	x0, y0, radius: i32,
	include_edge: bool,
	user_data: rawptr,
	body: proc(st: ^Init_State, x, y: i32, data: rawptr),
) {
	dist := min(radius, st.area.maxdim)
	if dist < 0 { return }
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		ok_y := i_between(1, y, st.area.height - 2) if !include_edge else
			i_between(0, y, st.area.height - 1)
		if !ok_y { continue }
		x1 := x0 - (y - y1 if y < y0 else dist)
		x2 := x0 + (y2 - y if y > y0 else dist)
		for x := x1; x <= x2; x += 1 {
			if i_in_area(st, x, y) {
				body(st, i_wrapx(st, x), y, user_data)
			}
		}
	}
}

design_paint_cell_data :: struct { t: i32 }
design_paint_cell_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_cell_data)(data)
	if i_terrain_at(st, x, y) != d.t {
		i_set_terrain_at(st, x, y, d.t)
	}
}

design_paint_cell :: proc(st: ^Init_State, x, y, radius: i32, t: int) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if t < 0 || t >= len(st.terrain.rows) { return design_errf("unknown terrain type %d", t) }
	if len(st.terrain_cells) == 0 { i_ensure_terrain(st) }
	d := design_paint_cell_data{t = i32(t)}
	design_for_area(st, x, y, radius, true, &d, design_paint_cell_1)
	return ""
}

design_paint_border :: proc(st: ^Init_State, x, y, dir: i32, t: int, mode: i32) -> string {
	if t < 0 || t >= len(st.terrain.rows) { return design_errf("unknown terrain type %d", t) }
	if !i_t_is_border(st, t) { return design_err_lit("terrain is not a border type") }
	if dir < 0 || dir >= NUMDIRS { return design_err_lit("direction out of range") }
	if mode < -1 || mode > 1 { return design_err_lit("mode must be -1, 0, or 1") }
	if !i_inside_area(st, x, y) { return design_err_lit("cell is outside interior area") }
	i_ensure_aux(st, t)
	old := i_border_at(st, x, y, dir, t)
	on := !old if mode < 0 else mode != 0
	i_set_border_at(st, x, y, dir, t, on)
	return ""
}

design_paint_connection :: proc(st: ^Init_State, x, y, dir: i32, t: int, mode: i32) -> string {
	if t < 0 || t >= len(st.terrain.rows) { return design_errf("unknown terrain type %d", t) }
	if !i_t_is_connection(st, t) { return design_err_lit("terrain is not a connection type") }
	if dir < 0 || dir >= NUMDIRS { return design_err_lit("direction out of range") }
	if mode < -1 || mode > 1 { return design_err_lit("mode must be -1, 0, or 1") }
	if !i_inside_area(st, x, y) { return design_err_lit("cell is outside interior area") }
	i_ensure_aux(st, t)
	old := i_connection_at(st, x, y, dir, t)
	on := !old if mode < 0 else mode != 0
	i_set_connection_at(st, x, y, dir, t, on)
	return ""
}

design_paint_coating_data :: struct { t: int, depth: i32 }
design_paint_coating_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_coating_data)(data)
	if i_aux_at(st, x, y, d.t) != d.depth {
		i_set_aux_at(st, x, y, d.t, d.depth)
	}
}

design_paint_coating :: proc(st: ^Init_State, x, y, radius: i32, t: int, depth: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if t < 0 || t >= len(st.terrain.rows) { return design_errf("unknown terrain type %d", t) }
	if !i_t_is_coating(st, t) { return design_err_lit("terrain is not a coating type") }
	i_ensure_aux(st, t)
	d := design_paint_coating_data{t = t, depth = depth}
	design_for_area(st, x, y, radius, true, &d, design_paint_coating_1)
	return ""
}

design_paint_people_data :: struct { side_id: i8 }
design_paint_people_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_people_data)(data)
	if i_people_side_at(st, x, y) != d.side_id {
		i_set_people_side_at(st, x, y, d.side_id)
	}
}

design_paint_people :: proc(st: ^Init_State, x, y, radius: i32, side_num: i32, allow_nobody: bool = false) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if allow_nobody && side_num < 0 {
		// NOBODY sentinel.
	} else if design_side_slot(st, side_num) < 0 {
		return design_errf("unknown side number %d", side_num)
	}
	i_ensure_people(st)
	d := design_paint_people_data{side_id = i8(NOBODY) if side_num < 0 else i8(side_num)}
	design_for_area(st, x, y, radius, false, &d, design_paint_people_1)
	return ""
}

design_paint_control_data :: struct { side_id: i8 }
design_paint_control_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_control_data)(data)
	if i_control_side_at(st, x, y) != d.side_id {
		i_set_control_side_at(st, x, y, d.side_id)
	}
}

design_paint_control :: proc(st: ^Init_State, x, y, radius: i32, side_num: i32, allow_nobody: bool = false) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if allow_nobody && side_num < 0 {
	} else if design_side_slot(st, side_num) < 0 {
		return design_errf("unknown side number %d", side_num)
	}
	i_ensure_control(st)
	d := design_paint_control_data{side_id = i8(NOBODY) if side_num < 0 else i8(side_num)}
	design_for_area(st, x, y, radius, false, &d, design_paint_control_1)
	return ""
}

design_paint_feature_data :: struct { fid: i32 }
design_paint_feature_cell :: proc(st: ^Init_State, x, y: i32, data: rawptr, x_min, y_min, x_max, y_max: ^i32) {
	d := (^design_paint_feature_data)(data)
	old := i_raw_feature_at(st, x, y)
	if old == d.fid { return }
	i_set_raw_feature_at(st, x, y, d.fid)
	if d.fid != 0 {
		if fi := i_find_feature(st, d.fid); fi >= 0 {
			st.features[fi].size += 1
			if x < x_min^ { x_min^ = x }
			if y < y_min^ { y_min^ = y }
			if x > x_max^ { x_max^ = x }
			if y > y_max^ { y_max^ = y }
		}
	}
	if old != 0 {
		if fi := i_find_feature(st, old); fi >= 0 {
			if st.features[fi].size > 0 { st.features[fi].size -= 1 }
		}
	}
}

design_paint_feature_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_feature_data)(data)
	old := i_raw_feature_at(st, x, y)
	if old == d.fid { return }
	i_set_raw_feature_at(st, x, y, d.fid)
	if d.fid != 0 {
		if fi := i_find_feature(st, d.fid); fi >= 0 {
			st.features[fi].size += 1
		}
	}
	if old != 0 {
		if fi := i_find_feature(st, old); fi >= 0 {
			if st.features[fi].size > 0 { st.features[fi].size -= 1 }
		}
	}
}

design_paint_feature :: proc(st: ^Init_State, x, y, radius: i32, fid: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if fid != 0 && i_find_feature(st, fid) < 0 {
		return design_errf("unknown feature id %d", fid)
	}
	i_init_features(st)
	d := design_paint_feature_data{fid = fid}
	design_for_area(st, x, y, radius, false, &d, design_paint_feature_1)
	return ""
}

design_create_feature :: proc(st: ^Init_State, feattype, name: string) -> (i32, string) {
	if len(feattype) == 0 { return 0, design_err_lit("feature type may not be empty") }
	if len(name) > 1024 { return 0, design_err_lit("feature name too long") }
	fi := i_create_feature(st, feattype, name)
	if fi < 0 { return 0, design_err_lit("cannot create feature") }
	return st.features[fi].id, ""
}

design_rename_feature :: proc(st: ^Init_State, fid: i32, name: string) -> string {
	if len(name) > 1024 { return design_err_lit("feature name too long") }
	fi := i_find_feature(st, fid)
	if fi < 0 { return design_errf("unknown feature id %d", fid) }
	if len(st.features[fi].name) > 0 { delete(st.features[fi].name) }
	st.features[fi].name = strings.clone(name)
	return ""
}

design_delete_feature :: proc(st: ^Init_State, fid: i32) -> string {
	fi := i_find_feature(st, fid)
	if fi < 0 { return design_errf("unknown feature id %d", fid) }
	if st.features_def {
		for &c in st.feature_cells {
			if i32(c) == fid { c = 0 }
		}
	}
	f := st.features[fi]
	if len(f.feattype) > 0 { delete(f.feattype) }
	if len(f.name) > 0 { delete(f.name) }
	ordered_remove(&st.features, fi)
	return ""
}

design_paint_elevation_data :: struct { code, elev, vary: i32 }
design_paint_elevation_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_elevation_data)(data)
	old := i_elev_at(st, x, y)
	nv: i32 = 0
	switch d.code {
	case 0: nv = d.elev
	case 1: nv = old + d.elev
	case: nv = 0
	}
	if d.vary > 0 {
		nv += init_rng_xrandom(st, d.vary * 2 + 1) - d.vary
	}
	if nv != old {
		i_set_elev_at(st, x, y, nv)
		if nv < st.minelev { st.minelev = nv }
		if nv > st.maxelev { st.maxelev = nv }
	}
}

design_paint_elevation :: proc(st: ^Init_State, x, y, radius, code, elev, vary: i32) -> string {
	if radius < 0 || vary < 0 { return design_err_lit("radius and vary must be non-negative") }
	if code != 0 && code != 1 { return design_err_lit("elevation code must be 0 or 1") }
	if !st.elev_def { i_ensure_elev(st) }
	d := design_paint_elevation_data{code = code, elev = elev, vary = vary}
	design_for_area(st, x, y, radius, true, &d, design_paint_elevation_1)
	return ""
}

design_paint_temperature_data :: struct { temp: i32 }
design_paint_temperature_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_temperature_data)(data)
	t := int(i_terrain_at(st, x, y))
	lo := i32(i_t_prop_int(st, t, "temperature-min"))
	hi := i32(i_t_prop_int(st, t, "temperature-max"))
	n := max(lo, min(d.temp, hi))
	if n != i_temp_at(st, x, y) { i_set_temp_at(st, x, y, n) }
}

design_paint_temperature :: proc(st: ^Init_State, x, y, radius, temp: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	i_ensure_temps(st)
	d := design_paint_temperature_data{temp = temp}
	design_for_area(st, x, y, radius, true, &d, design_paint_temperature_1)
	return ""
}

design_paint_material_data :: struct { m: int, amount: i64 }
design_paint_material_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_material_data)(data)
	if i_material_at(st, x, y, d.m) != d.amount {
		i_set_material_at(st, x, y, d.m, d.amount)
	}
}

design_paint_material :: proc(st: ^Init_State, x, y, radius: i32, m: int, amount: i64) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if m < 0 || m >= len(st.materials.rows) { return design_errf("unknown material type %d", m) }
	if amount < 0 { return design_err_lit("material amount must be non-negative") }
	i_ensure_material_layer(st, m)
	d := design_paint_material_data{m = m, amount = amount}
	design_for_area(st, x, y, radius, true, &d, design_paint_material_1)
	return ""
}

design_paint_clouds_data :: struct { cl, bot, hgt: i32 }
design_paint_clouds_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_clouds_data)(data)
	if i_cloud_at(st, x, y) != d.cl { i_set_cloud_at(st, x, y, d.cl) }
	if i_cloud_bottom_at(st, x, y) != d.bot { i_set_cloud_bottom_at(st, x, y, d.bot) }
	if i_cloud_height_at(st, x, y) != d.hgt { i_set_cloud_height_at(st, x, y, d.hgt) }
}

design_paint_clouds :: proc(st: ^Init_State, x, y, radius, cl, bot, hgt: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	i_ensure_clouds(st)
	i_ensure_cloud_bottoms(st)
	i_ensure_cloud_heights(st)
	d := design_paint_clouds_data{cl = cl, bot = bot, hgt = hgt}
	design_for_area(st, x, y, radius, true, &d, design_paint_clouds_1)
	return ""
}

design_paint_cloud_layer_data :: struct { layer: i32, value: i32 }
design_paint_cloud_layer_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_cloud_layer_data)(data)
	switch d.layer {
	case 0: if i_cloud_at(st, x, y) != d.value { i_set_cloud_at(st, x, y, d.value) }
	case 1: if i_cloud_bottom_at(st, x, y) != d.value { i_set_cloud_bottom_at(st, x, y, d.value) }
	case 2: if i_cloud_height_at(st, x, y) != d.value { i_set_cloud_height_at(st, x, y, d.value) }
	}
}

design_paint_cloud_layer :: proc(st: ^Init_State, x, y, radius, layer, value: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if layer < 0 || layer > 2 { return design_err_lit("cloud layer must be 0, 1, or 2") }
	i_ensure_clouds(st)
	i_ensure_cloud_bottoms(st)
	i_ensure_cloud_heights(st)
	d := design_paint_cloud_layer_data{layer = layer, value = value}
	design_for_area(st, x, y, radius, true, &d, design_paint_cloud_layer_1)
	return ""
}

design_paint_winds_data :: struct { dir, force: i32 }
design_paint_winds_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_winds_data)(data)
	raw := (d.force << 3) | d.dir
	if i_raw_wind_at(st, x, y) != raw { i_set_raw_wind_at(st, x, y, raw) }
}

design_paint_winds :: proc(st: ^Init_State, x, y, radius, dir, force: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	if dir < 0 || dir >= 8 { return design_err_lit("wind direction out of range") }
	i_ensure_winds(st)
	d := design_paint_winds_data{dir = dir, force = force}
	design_for_area(st, x, y, radius, true, &d, design_paint_winds_1)
	return ""
}

design_paint_view_data :: struct { tview, uview: i32, side_slot: int }
design_paint_view_1 :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	d := (^design_paint_view_data)(data)
	old := i_terrain_view_val(st, d.side_slot, x, y)
	if old == d.tview { return }
	tv := d.tview
	if tv == 1234567 { tv = i_terrain_at(st, x, y) + 1 }
	i_set_tview_val(st, &st.view_sim, d.side_slot, x, y, tv)
	if d.uview != 0 && tv != 0 {
		i_sim_see_exact(st, &st.view_sim, d.side_slot, x, y)
	}
}

design_paint_view :: proc(st: ^Init_State, side_num: i32, x, y, radius, tview, uview: i32) -> string {
	if radius < 0 { return design_err_lit("radius must be non-negative") }
	si := design_side_slot(st, side_num)
	if si < 0 { return design_errf("unknown side number %d", side_num) }
	if tview < -32768 || tview > 32767 { return design_err_lit("terrain view value out of range") }
	_ = i_init_view(st, si)
	if !st.sides[si].terrview_alloc {
		// If terrain views are implicitly always visible, allocate a concrete
		// layer for designer overrides.
		st.sides[si].terrview_alloc = true
		if len(st.sides[si].terrain_view_vals) > 0 { delete(st.sides[si].terrain_view_vals) }
		st.sides[si].terrain_view_vals = make([dynamic]i16, i_cell_count(st))
	}
	d := design_paint_view_data{tview = tview, uview = uview, side_slot = si}
	design_for_area(st, x, y, radius, true, &d, design_paint_view_1)
	return ""
}

// ---- Feature centroid/bounds maintenance ----

design_recompute_feature :: proc(st: ^Init_State, fid: i32) -> string {
	fi := i_find_feature(st, fid)
	if fi < 0 { return design_errf("unknown feature id %d", fid) }
	f := &st.features[fi]
	f.size = 0; f.x = 0; f.y = 0
	f.xmin = st.area.maxdim + 1; f.ymin = st.area.maxdim + 1
	f.xmax = -1; f.ymax = -1
	if st.features_def {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				if i_raw_feature_at(st, x, y) != fid { continue }
				f = &st.features[fi]
				f.size += 1; f.x += x; f.y += y
				if x < f.xmin { f.xmin = x }
				if y < f.ymin { f.ymin = y }
				if x > f.xmax { f.xmax = x }
				if y > f.ymax { f.ymax = y }
			}
		}
	}
	f = &st.features[fi]
	if f.size > 0 { f.x /= f.size; f.y /= f.size }
	return ""
}

// ---- Unit designer operations ----

design_new_unit_allowed_on_side :: proc(st: ^Init_State, ut, side_slot: int) -> bool {
	if !i_type_allowed_on_side(st, ut, side_slot) { return false }
	tpsmax := i_u_prop_int(st, ut, "type-per-side-max")
	if tpsmax >= 0 && side_slot >= 0 && side_slot < len(st.sides) &&
		ut < len(st.sides[side_slot].numunits) &&
		st.sides[side_slot].numunits[ut] >= i32(tpsmax) {
		return false
	}
	upsmax := i32(init_globals_get_int(st, "units-per-side-max"))
	if upsmax >= 0 && side_slot >= 0 && side_slot < len(st.sides) {
		sum: i32 = 0
		for v in st.sides[side_slot].numunits { sum += v }
		if sum >= upsmax { return false }
	}
	return true
}

design_create_unit :: proc(st: ^Init_State, type_name: string, side_num: i32, x, y: i32) -> (i32, string) {
	ut, tok := design_unit_type_index(st, type_name)
	if !tok { return 0, design_errf("unknown unit type %q", type_name) }
	side_slot := design_side_slot(st, side_num)
	if side_slot < 0 { return 0, design_errf("unknown side number %d", side_num) }
	if !i_in_area(st, x, y) { return 0, design_err_lit("cell is outside world") }
	if !i_type_can_occupy_cell(st, ut, x, y) || !i_type_survives_in_cell(st, ut, x, y) ||
		!design_new_unit_allowed_on_side(st, ut, side_slot) {
		return 0, design_err_lit("unit cannot be created at this location/side")
	}
	slot := init_unit_alloc(st, ut, true)
	if slot < 0 { return 0, design_err_lit("unit creation limits exceeded") }
	if side_num != 0 {
		init_unit_set_side(st, slot, side_slot)
		st.units[slot].origside = st.sides[side_slot].id
	}
	i_init_supply(st, slot)
	if !i_enter_cell(st, slot, x, y) {
		ph_kill_unit(st, slot, -1)
		return 0, design_err_lit("unit could not enter cell")
	}
	return st.units[slot].id, ""
}

design_change_cell_aux_rec :: proc(st: ^Init_State, slot: int, oldx, oldy, x, y: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	u.prevx = oldx; u.prevy = oldy
	i_set_unit_position_simple(st, slot, x, y)
	if st.view_sim.active {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), oldx, oldy, x, y)
	}
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		design_change_cell_aux_rec(st, occ, oldx, oldy, x, y)
		occ = next
	}
}

design_change_cell :: proc(st: ^Init_State, slot: int, x, y: i32) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.used || !u.alive { return false }
	if !i_inside_area(st, x, y) { return false }
	if !i_type_can_occupy_cell(st, int(u.utype), x, y) { return false }
	oldx := u.x; oldy := u.y
	tr := int(u.transport_id)
	if tr >= 0 {
		i_unlink_occupant(st, slot)
	} else {
		i_remove_from_cell_stack(st, slot, oldx, oldy)
	}
	i_add_unit_to_cell_stack(st, slot, x, y)
	design_change_cell_aux_rec(st, slot, oldx, oldy, x, y)
	if st.view_sim.active {
		i_sim_all_see_leave(st, &st.view_sim, slot, oldx, oldy, tr < 0)
		i_sim_all_see_occupy(st, &st.view_sim, slot, x, y, true)
	}
	return true
}

design_teleport_unit :: proc(st: ^Init_State, unit_id: i32, x, y: i32, transport_id: i32 = 0) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	u := &st.units[slot]
	if !u.used || !u.alive { return design_err_lit("unit is not alive") }
	oldx := u.x; oldy := u.y
	if transport_id > 0 {
		tslot := i_find_unit_by_id(st, transport_id)
		if tslot < 0 { return design_errf("unknown transport unit id %d", transport_id) }
		if !i_can_occupy_transport(st, int(u.utype), tslot) {
			return design_err_lit("unit cannot occupy transport")
		}
		i_leave_cell(st, slot)
		if !i_enter_transport(st, slot, tslot) {
			return design_err_lit("teleport to transport failed")
		}
		if st.view_sim.active { i_sim_all_see_cell(st, &st.view_sim, x, y) }
		_ = oldx; _ = oldy
		return ""
	}
	if !design_change_cell(st, slot, x, y) {
		return design_err_lit("unit cannot be placed at destination")
	}
	return ""
}

design_change_unit_side :: proc(st: ^Init_State, unit_id: i32, side_num: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	side_slot := design_side_slot(st, side_num)
	if side_slot < 0 { return design_errf("unknown side number %d", side_num) }
	if !i_unit_allowed_on_side(st, slot, side_slot) {
		return design_err_lit("unit is not allowed on that side")
	}
	ph_change_unit_side(st, slot, side_slot, -1, -1)
	return ""
}

design_disband_unit :: proc(st: ^Init_State, unit_id: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if !st.units[slot].used || !st.units[slot].alive {
		return design_err_lit("unit is not alive")
	}
	ph_kill_unit(st, slot, -1)
	return ""
}

design_remove_unit :: proc(st: ^Init_State, unit_id: i32) -> string {
	return design_disband_unit(st, unit_id)
}

// ---- Unit property edits ----

design_set_unit_name :: proc(st: ^Init_State, unit_id: i32, newname: string) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if len(newname) > 1024 { return design_err_lit("unit name too long") }
	if !m9_set_unit_name(st, slot, newname) {
		return design_err_lit("cannot set unit name")
	}
	return ""
}

design_set_unit_hp :: proc(st: ^Init_State, unit_id: i32, hp: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if i32(init_globals_get_int(st, "turn")) < 0 { return design_err_lit("invalid turn") }
	u := &st.units[slot]
	ut := int(u.utype)
	hpmax := i32(i_u_prop_int(st, ut, "hp-max"))
	nv := hp
	if nv < 0 { nv = 0 }
	if hpmax > 0 && nv > hpmax { nv = hpmax }
	u.hp = nv
	u.hp2 = nv
	u.alive = nv > 0
	return ""
}

design_set_unit_cp :: proc(st: ^Init_State, unit_id: i32, cp: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	st.units[slot].cp = cp
	return ""
}

design_set_unit_acp :: proc(st: ^Init_State, unit_id: i32, acp: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	u := &st.units[slot]
	if !u.act_present {
		return design_err_lit("unit has no actor state")
	}
	u.acp = acp
	u.initacp = acp
	return ""
}

design_set_unit_cxp :: proc(st: ^Init_State, unit_id: i32, cxp: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	st.units[slot].cxp = max(cxp, 0)
	return ""
}

design_set_unit_morale :: proc(st: ^Init_State, unit_id: i32, morale: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	u := &st.units[slot]
	mv := morale
	mmax := i32(i_u_prop_int(st, int(u.utype), "morale-max"))
	if mv < 0 { mv = 0 }
	if mmax > 0 && mv > mmax { mv = mmax }
	u.morale = mv
	return ""
}

design_set_unit_size :: proc(st: ^Init_State, unit_id: i32, size: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if size < 0 { return design_err_lit("unit size must be non-negative") }
	st.units[slot].size = size
	return ""
}

design_set_unit_number :: proc(st: ^Init_State, unit_id: i32, number: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if number < 0 { return design_err_lit("unit number must be non-negative") }
	st.units[slot].number = number
	return ""
}

design_set_unit_priority :: proc(st: ^Init_State, unit_id: i32, priority: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	st.units[slot].priority = priority
	return ""
}

design_set_unit_image_name :: proc(st: ^Init_State, unit_id: i32, name: string) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	if len(name) > 1024 { return design_err_lit("image name too long") }
	u := &st.units[slot]
	if len(u.image_name) > 0 { delete(u.image_name) }
	u.image_name = strings.clone(name)
	return ""
}

design_set_unit_side_property :: proc(st: ^Init_State, unit_id: i32, side_num: i32) -> string {
	return design_change_unit_side(st, unit_id, side_num)
}

design_set_unit_origside :: proc(st: ^Init_State, unit_id: i32, side_num: i32) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	side_slot := design_side_slot(st, side_num)
	if side_slot < 0 { return design_errf("unknown side number %d", side_num) }
	st.units[slot].origside = st.sides[side_slot].id
	return ""
}

design_set_unit_supply :: proc(st: ^Init_State, unit_id: i32, material: string, amount: i64) -> string {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return design_errf("unknown unit id %d", unit_id) }
	m, mok := design_material_index(st, material)
	if !mok { return design_errf("unknown material type %q", material) }
	if amount < 0 { return design_err_lit("supply amount must be non-negative") }
	u := &st.units[slot]
	nm := len(st.materials.rows)
	if len(u.supply) < nm { resize(&u.supply, nm) }
	u.supply[m] = amount
	return ""
}

design_set_unit_property :: proc(st: ^Init_State, unit_id: i32, prop: string, value: i64) -> string {
	switch prop {
	case "hp":       return design_set_unit_hp(st, unit_id, i32(value))
	case "cp":       return design_set_unit_cp(st, unit_id, i32(value))
	case "acp":      return design_set_unit_acp(st, unit_id, i32(value))
	case "cxp":      return design_set_unit_cxp(st, unit_id, i32(value))
	case "morale":   return design_set_unit_morale(st, unit_id, i32(value))
	case "size":     return design_set_unit_size(st, unit_id, i32(value))
	case "number":   return design_set_unit_number(st, unit_id, i32(value))
	case "priority": return design_set_unit_priority(st, unit_id, i32(value))
	case "side":     return design_set_unit_side_property(st, unit_id, i32(value))
	case "origside": return design_set_unit_origside(st, unit_id, i32(value))
	case:
		return design_errf("unknown or non-numeric unit property %q", prop)
	}
}

// ---- Supply give/take (policy/command helpers) ----

design_find_give_target :: proc(
	st: ^Init_State,
	slot: int,
	amount: i32,
	to_slot: ^int,
	results: ^[dynamic]i32,
) -> bool {
	clear(results)
	nm := len(st.materials.rows)
	for len(results^) < nm { append(&results^, 0) }
	to_slot^ = -1
	// Candidate order mirrors kernel/ui.c give_supplies:
	// transport, occupants-with-occs, same cell top-level stack,
	// adjacent top-level stacks, adjacent stacks with occs.
	candidates := make([dynamic]int)
	defer delete(candidates)
	append(&candidates, int(st.units[slot].transport_id))
	occs := make([dynamic]int)
	defer delete(occs)
	econ_collect_occs_with_occs(st, slot, &occs)
	for c in occs { append(&candidates, c) }
	u := &st.units[slot]
	cur := i_stack_at(st, u.x, u.y)
	for cur >= 0 {
		if cur != slot { append(&candidates, cur) }
		cur = int(st.units[cur].nexthere)
	}
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
		if !ok { continue }
		cur = i_stack_at(st, x1, y1)
		for cur >= 0 {
			append(&candidates, cur)
			cur = int(st.units[cur].nexthere)
		}
	}
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
		if !ok { continue }
		cur = i_stack_at(st, x1, y1)
		guard := 0
		for cur >= 0 && guard < 10000 {
			append(&candidates, cur)
			nxt := econ_stack_next(st, cur)
			if nxt < 0 || nxt == cur { break }
			cur = nxt
			guard += 1
		}
	}
	seen := make(map[int]bool)
	defer delete(seen)
	for cand in candidates {
		if cand < 0 || cand >= len(st.units) { continue }
		if cand == slot { continue }
		if seen[cand] { continue }
		seen[cand] = true
		if int(st.units[slot].transport_id) == cand {
			// Transport is always tried first, regardless of trust.
		} else if !i_unit_trusts_unit(st, slot, cand) {
			continue
		}
		if !i_hu_in_play(st, cand) || !i_hu_completed(st, cand) { continue }
		didsome := false
		for m := 0; m < nm; m += 1 {
			results^[m] = 0
			giver := &st.units[slot]
			receiver := &st.units[cand]
			if m >= len(giver.supply) || m >= len(receiver.supply) { continue }
			maxgift := min(i32(giver.supply[m]),
				i32(itable_get(st, "unit-storage-x", int(receiver.utype), m)) -
				i32(receiver.supply[m]))
			gift := amount
			if amount == -1 { gift = maxgift / 2 }
			if gift <= 0 { continue }
			if 2 * i32(giver.supply[m]) < i32(itable_get(st, "unit-storage-x", int(giver.utype), m)) {
				gift = max(i32(1), gift / 2)
			}
			actual := econ_transfer_supply(st, slot, cand, m, gift)
			results^[m] = actual
			if actual > 0 { didsome = true }
		}
		if didsome {
			to_slot^ = cand
			giver := &st.units[slot]
			receiver := &st.units[cand]
			if giver.plan_present && !giver.plan_supply_is_low && i_past_halfway_point(st, slot) {
				giver.plan_supply_is_low = true
			}
			if receiver.plan_present && receiver.plan_supply_is_low &&
				!i_past_halfway_point(st, cand) {
				receiver.plan_supply_is_low = false
			}
			return true
		}
	}
	return false
}

design_give_supplies :: proc(st: ^Init_State, unit_id: i32, amount: i32) -> (target_id: i32, results: []i32, err: string) {
	slot := design_unit_slot(st, unit_id)
	if slot < 0 { return 0, nil, design_errf("unknown unit id %d", unit_id) }
	if len(st.materials.rows) == 0 { return 0, nil, design_err_lit("no materials in this game") }
	to_slot := -1
	r := make([dynamic]i32)
	defer delete(r)
	_ = design_find_give_target(st, slot, amount, &to_slot, &r)
	out := make([]i32, len(r))
	copy(out, r[:])
	if to_slot >= 0 { target_id = st.units[to_slot].id }
	return target_id, out, ""
}

design_give_unit :: proc(st: ^Init_State, unit_id: i32, side_num: i32) -> string {
	return design_change_unit_side(st, unit_id, side_num)
}

design_give_side :: proc(st: ^Init_State, from_side_num, to_side_num: i32) -> (moved: int, err: string) {
	from_slot := design_side_slot(st, from_side_num)
	to_slot := design_side_slot(st, to_side_num)
	if from_slot < 0 { return 0, design_errf("unknown side number %d", from_side_num) }
	if to_slot < 0 { return 0, design_errf("unknown side number %d", to_side_num) }
	ids := make([dynamic]i32)
	defer delete(ids)
	for u in st.units {
		if u.used && u.alive && int(u.side) == from_slot { append(&ids, u.id) }
	}
	for id in ids {
		slot := design_unit_slot(st, id)
		if slot < 0 { continue }
		if i_unit_allowed_on_side(st, slot, to_slot) {
			ph_change_unit_side(st, slot, to_slot, -1, -1)
			moved += 1
		}
	}
	return moved, ""
}

// ---- World size / synthesis controls ----

design_resize_layer_i16 :: proc(old: []i16, oldw, oldh, neww, newh: int) -> [dynamic]i16 {
	out := make([dynamic]i16, neww * newh)
	for y := 0; y < min(oldh, newh); y += 1 {
		for x := 0; x < min(oldw, neww); x += 1 {
			out[y * neww + x] = old[y * oldw + x]
		}
	}
	return out
}
design_resize_layer_i8 :: proc(old: []i8, oldw, oldh, neww, newh: int, fill: i8) -> [dynamic]i8 {
	out := make([dynamic]i8, neww * newh)
	for i := 0; i < len(out); i += 1 { out[i] = fill }
	for y := 0; y < min(oldh, newh); y += 1 {
		for x := 0; x < min(oldw, neww); x += 1 {
			out[y * neww + x] = old[y * oldw + x]
		}
	}
	return out
}
design_resize_layer_i64 :: proc(old: []i64, oldw, oldh, neww, newh: int) -> [dynamic]i64 {
	out := make([dynamic]i64, neww * newh)
	for y := 0; y < min(oldh, newh); y += 1 {
		for x := 0; x < min(oldw, neww); x += 1 {
			out[y * neww + x] = old[y * oldw + x]
		}
	}
	return out
}

design_resize_i16_rowset :: proc(rows: ^[dynamic][dynamic]i16, oldw, oldh, neww, newh: int) {
	for i := 0; i < len(rows^); i += 1 {
		if len(rows^[i]) == 0 { continue }
		old := rows^[i]
		rows^[i] = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
}

design_resize_world :: proc(st: ^Init_State, width, height, circumference: i32) -> string {
	if width < 3 || height < 3 { return design_err_lit("world dimensions must be at least 3x3") }
	if width > 4096 || height > 4096 { return design_err_lit("world dimensions too large") }
	circ := circumference if circumference > 0 else st.area.world_circumference
	if width != circ && width * 2 < height {
		return design_err_lit("hexagonal area has impossible dimensions")
	}
	oldw := int(st.area.width); oldh := int(st.area.height)
	if oldw <= 0 || oldh <= 0 { return design_err_lit("current world has no area") }
	neww := int(width); newh := int(height)
	if oldw == neww && oldh == newh {
		if circumference > 0 { init_set_world_circumference(st, circumference) }
		return ""
	}
	if len(st.terrain_cells) > 0 {
		old := st.terrain_cells
		st.terrain_cells = design_resize_layer_i8(old[:], oldw, oldh, neww, newh, 0)
		delete(old)
	}
	for i := 0; i < len(st.aux); i += 1 {
		if len(st.aux[i]) == 0 { continue }
		old := st.aux[i]
		st.aux[i] = design_resize_layer_i8(old[:], oldw, oldh, neww, newh, 0)
		delete(old)
	}
	if st.features_def || len(st.feature_cells) > 0 {
		old := st.feature_cells
		st.feature_cells = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.elev_def || len(st.elevations) > 0 {
		old := st.elevations
		st.elevations = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
		st.elev_def = true
	}
	if st.people_def || len(st.people) > 0 {
		old := st.people
		st.people = design_resize_layer_i8(old[:], oldw, oldh, neww, newh, NOBODY)
		delete(old)
		st.people_def = true
	}
	if st.control_def || len(st.control) > 0 {
		old := st.control
		st.control = design_resize_layer_i8(old[:], oldw, oldh, neww, newh, NOBODY)
		delete(old)
		st.control_def = true
	}
	for m := 0; m < len(st.material_cells); m += 1 {
		if len(st.material_cells[m]) == 0 { continue }
		old := st.material_cells[m]
		st.material_cells[m] = design_resize_layer_i64(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.temps_def || len(st.temperatures) > 0 {
		old := st.temperatures
		st.temperatures = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.clouds_def || len(st.clouds) > 0 {
		old := st.clouds
		st.clouds = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.cloud_bottoms_def || len(st.cloud_bottoms) > 0 {
		old := st.cloud_bottoms
		st.cloud_bottoms = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.cloud_heights_def || len(st.cloud_heights) > 0 {
		old := st.cloud_heights
		st.cloud_heights = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.winds_def || len(st.winds) > 0 {
		old := st.winds
		st.winds = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	if st.users_def || len(st.users) > 0 {
		old := st.users
		st.users = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
		delete(old)
	}
	// Update geometry first so layer setters and stack rebuilding see the new bounds.
	st.area.width = width
	st.area.height = height
	st.area.halfwidth = width / 2
	st.area.halfheight = height / 2
	st.area.maxdim = max(width, height)
	if circumference > 0 { init_set_world_circumference(st, circumference) }
	else { st.area.xwrap = st.area.world_circumference == width }
	st.area.numcells = width * height
	if !st.area.xwrap { st.area.numcells = (st.area.numcells * 3) / 4 }
	// Resize per-side layers.
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.terrview_alloc && len(s.terrain_view_vals) > 0 {
			old := s.terrain_view_vals
			s.terrain_view_vals = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
			delete(old)
		}
		if s.terrview_date_alloc && len(s.terrain_view_dates) > 0 {
			old := s.terrain_view_dates
			s.terrain_view_dates = design_resize_layer_i16(old[:], oldw, oldh, neww, newh)
			delete(old)
		}
		design_resize_i16_rowset(&s.auxterrview, oldw, oldh, neww, newh)
		design_resize_i16_rowset(&s.materialview, oldw, oldh, neww, newh)
		design_resize_i16_rowset(&s.materialview_dates, oldw, oldh, neww, newh)
		if len(s.tempview) > 0 { old := s.tempview; s.tempview = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.tempview_date) > 0 { old := s.tempview_date; s.tempview_date = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.cloudview) > 0 { old := s.cloudview; s.cloudview = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.cloudbottomview) > 0 { old := s.cloudbottomview; s.cloudbottomview = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.cloudheightview) > 0 { old := s.cloudheightview; s.cloudheightview = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.cloudview_date) > 0 { old := s.cloudview_date; s.cloudview_date = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.windview) > 0 { old := s.windview; s.windview = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
		if len(s.windview_date) > 0 { old := s.windview_date; s.windview_date = design_resize_layer_i16(old[:], oldw, oldh, neww, newh); delete(old) }
	}
	// Resize visibility simulation layers and rebuild cell stacks.
	n := neww * newh
	if len(st.view_sim.cover) == len(st.sides) {
		for si := 0; si < len(st.view_sim.cover); si += 1 {
			oldcov := st.view_sim.cover[si][:]
			oldkn := st.view_sim.terrain_known[si][:]
			nc := make([dynamic]i16, n)
			nk := make([dynamic]bool, n)
			for y := 0; y < min(oldh, newh); y += 1 {
				for x := 0; x < min(oldw, neww); x += 1 {
					nc[y * neww + x] = oldcov[y * oldw + x]
					nk[y * neww + x] = oldkn[y * oldw + x]
				}
			}
			oldc := st.view_sim.cover[si]
			oldk := st.view_sim.terrain_known[si]
			st.view_sim.cover[si] = nc
			st.view_sim.terrain_known[si] = nk
			delete(oldc)
			delete(oldk)
		}
	}
	resize(&st.cell_top, n)
	for i := 0; i < n; i += 1 { st.cell_top[i] = 0 }
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used || !u.alive || int(u.transport_id) >= 0 { continue }
		if i_inside_area(st, u.x, u.y) {
			st.units[i].nexthere = -1
			i_add_unit_to_cell_stack(st, i, u.x, u.y)
		}
	}
	return ""
}

design_set_synthesis_methods :: proc(st: ^Init_State, methods: []string) -> string {
	known := [?]string{
		"make-fractal-percentile-terrain", "make-random-terrain", "make-maze-terrain",
		"make-rivers", "make-countries", "make-independent-units",
		"make-initial-materials", "name-units-randomly", "make-roads",
		"make-weather", "make-random-date", "name-geographical-features",
	}
	for m in methods {
		ok := false
		for k in known { if k == m { ok = true; break } }
		if !ok { return design_errf("unknown synthesis method %q", m) }
	}
	if len(methods) == 0 {
		init_globals_set_lisp(st, "synthesis-methods", ival_nil())
		return ""
	}
	lis := ival_list()
	for m in methods {
		append(&lis.list, ival_sym(m))
	}
	init_globals_set_lisp(st, "synthesis-methods", lis)
	return ""
}

design_run_synthesis :: proc(st: ^Init_State) -> (ran: int, err: string) {
	init_run_synth_methods(st)
	done := init_globals_get_lisp(st, "synthesis-done")
	defer ival_destroy(&done)
	if done.kind == .List {
		for entry in done.list {
			if entry.kind != .List || len(entry.list) < 3 { continue }
			if n, ok := ival_as_num(entry.list[2]); ok && n != 0 { ran += 1 }
		}
	}
	return ran, ""
}

design_fix_elevations :: proc(st: ^Init_State) -> (fixed: int, err: string) {
	if !st.elev_def && len(st.elevations) == 0 { return 0, "" }
	cx := st.area.width / 2
	cy := st.area.height / 2
	center := i_elev_at(st, cx, cy)
	st.minelev = center
	st.maxelev = center
	for x := i32(1); x < st.area.width - 1; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			t := int(i_terrain_at(st, x, y))
			lo := i32(i_t_prop_int(st, t, "elevation-min"))
			hi := i32(i_t_prop_int(st, t, "elevation-max"))
			old := i_elev_at(st, x, y)
			nv := max(lo, min(old, hi))
			i_set_elev_at(st, x, y, nv)
			if nv < st.minelev { st.minelev = nv }
			if nv > st.maxelev { st.maxelev = nv }
			if nv != old { fixed += 1 }
		}
	}
	// set_edge_terrain(FALSE): update edge elevations only.
	if !st.area.xwrap {
		hh := st.area.halfheight
		for y := i32(0); y < hh; y += 1 {
			i_set_edge_elevation(st, hh - y, y)
			i_set_edge_elevation(st, 0, hh + y)
			i_set_edge_elevation(st, st.area.width - 1, y)
			i_set_edge_elevation(st, st.area.width - 1 - y, hh + y)
		}
	}
	for x := i32(0); x < st.area.width; x += 1 {
		i_set_edge_elevation(st, x, 0)
		i_set_edge_elevation(st, x, st.area.height - 1)
	}
	return fixed, ""
}

// ---- Map-only GDL export/import ----

design_map_export_text :: proc(st: ^Init_State) -> string {
	b := strings.builder_make()
	xcq_export_world_area(&b, st)
	return strings.to_string(b)
}

design_map_allowed_form :: proc(v: I_Val) -> bool {
	if v.kind != .List || len(v.list) < 1 { return false }
	if v.list[0].kind != .Sym { return false }
	switch v.list[0].text {
	case "world", "area": return true
	}
	return false
}

design_apply_area_fval :: proc(st: ^Init_State, v: I_Val) -> bool {
	// init_process_form already validates and applies area/world forms.
	init_process_form(st, v)
	return true
}

design_map_import_text :: proc(st: ^Init_State, text: string) -> string {
	if len(text) > SAVE_MAX_FILE_BYTES { return design_err_lit("map GDL exceeds size limit") }
	parsed := gdl.parse_source("map", text)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		return design_errf("map parse error at line %d: %s", d.span.line, d.message)
	}
	forms := make([dynamic]I_Val, 0, len(parsed.exprs))
	defer {
		for &f in forms { ival_destroy(&f) }
		delete(forms)
	}
	for e in parsed.exprs {
		v := ival_from_expr(e)
		if !design_map_allowed_form(v) {
			ival_destroy(&v)
			return design_err_lit("map GDL may contain only (world ...) and (area ...) forms")
		}
		append(&forms, v)
	}
	// Discover whether a new area shape is specified before applying layers.
	for v in forms {
		if v.list[0].text != "area" { continue }
		if len(v.list) >= 2 && (v.list[1].kind == .Int || v.list[1].kind == .Fixed) {
			if n, ok := ival_as_num(v.list[1]); ok {
				w := i32(n)
				h := w
				if len(v.list) >= 3 {
					if n2, ok2 := ival_as_num(v.list[2]); ok2 { h = i32(n2) }
				}
				if int(w) != int(st.area.width) || int(h) != int(st.area.height) {
					cerr := design_resize_world(st, w, h, 0)
					if cerr != "" { return cerr }
				}
			}
		}
	}
	// A map import replaces the complete map/world-layer state.
	st.area.fullwidth = 0
	st.area.fullheight = 0
	st.area.fullx = 0
	st.area.fully = 0
	for i := 0; i < len(st.aux); i += 1 { delete(st.aux[i]); st.aux[i] = make([dynamic]i8) }
	for i := 0; i < len(st.material_cells); i += 1 { delete(st.material_cells[i]); st.material_cells[i] = make([dynamic]i64) }
	for &f in st.features {
		if len(f.feattype) > 0 { delete(f.feattype) }
		if len(f.name) > 0 { delete(f.name) }
	}
	clear(&st.features)
	st.features_def = false
	delete(st.feature_cells); st.feature_cells = make([dynamic]i16)
	st.elev_def = false
	delete(st.elevations); st.elevations = make([dynamic]i16)
	st.people_def = false
	delete(st.people); st.people = make([dynamic]i8)
	st.control_def = false
	delete(st.control); st.control = make([dynamic]i8)
	st.temps_def = false
	delete(st.temperatures); st.temperatures = make([dynamic]i16)
	st.clouds_def = false
	delete(st.clouds); st.clouds = make([dynamic]i16)
	st.cloud_bottoms_def = false
	delete(st.cloud_bottoms); st.cloud_bottoms = make([dynamic]i16)
	st.cloud_heights_def = false
	delete(st.cloud_heights); st.cloud_heights = make([dynamic]i16)
	st.winds_def = false
	delete(st.winds); st.winds = make([dynamic]i16)
	st.users_def = false
	delete(st.users); st.users = make([dynamic]i16)
	for v in forms {
		init_process_form(st, v)
	}
	// Restore derived caches and physical cell stacks.
	if len(st.features) > 0 { i_compute_all_feature_centroids(st) }
	n := int(st.area.width) * int(st.area.height)
	resize(&st.cell_top, n)
	for i := 0; i < n; i += 1 { st.cell_top[i] = 0 }
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used || !u.alive || int(u.transport_id) >= 0 { continue }
		st.units[i].nexthere = -1
		if i_inside_area(st, u.x, u.y) {
			i_add_unit_to_cell_stack(st, i, u.x, u.y)
		}
	}
	return ""
}

design_map_export_file :: proc(st: ^Init_State, path, root: string) -> string {
	resolved, perr := save_resolve_path(path, root)
	if perr != "" { return design_err_lit(perr) }
	defer delete(resolved)
	text := design_map_export_text(st)
	defer delete(text)
	return design_err_lit(save_write_atomic(resolved, transmute([]u8)text))
}

design_map_import_file :: proc(st: ^Init_State, path, root: string) -> string {
	resolved, perr := save_resolve_path(path, root)
	if perr != "" { return design_err_lit(perr) }
	defer delete(resolved)
	data, rerr := os.read_entire_file(resolved, context.allocator)
	if rerr != nil { return design_errf("cannot read map file: %s", os.error_string(rerr)) }
	defer delete(data)
	return design_map_import_text(st, string(data))
}
