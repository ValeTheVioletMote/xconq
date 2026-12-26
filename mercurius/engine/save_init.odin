package engine

import "core:fmt"
import "core:strings"

save_area_w :: proc(w: ^State_Writer, a: ^I_Area) {
	w_i32(w, a.width); w_i32(w, a.height)
	w_i32(w, a.halfwidth); w_i32(w, a.halfheight)
	w_i32(w, a.maxdim); w_i32(w, a.numcells); w_bool(w, a.xwrap)
	w_i32(w, a.fullwidth); w_i32(w, a.fullheight)
	w_i32(w, a.fullx); w_i32(w, a.fully)
	w_i32(w, a.latitude); w_i32(w, a.longitude)
	w_i32(w, a.cellwidth); w_i32(w, a.projection)
	w_i32(w, a.sunx); w_i32(w, a.suny)
	w_i32(w, a.world_circumference)
	w_i32(w, a.daylight_fraction); w_i32(w, a.twilight_fraction)
	w_i32(w, a.daylight_width); w_i32(w, a.twilight_width)
	w_i32(w, a.daylength); w_i32(w, a.yearlength)
	w_i32(w, a.axial_tilt)
	w_bytes(w, a.image_name)
}

save_area_r :: proc(sd: ^Save_Decoder) -> I_Area {
	a := I_Area{}
	a.width = d_i32(&sd.d); a.height = d_i32(&sd.d)
	a.halfwidth = d_i32(&sd.d); a.halfheight = d_i32(&sd.d)
	a.maxdim = d_i32(&sd.d); a.numcells = d_i32(&sd.d); a.xwrap = save_bool_r(sd)
	a.fullwidth = d_i32(&sd.d); a.fullheight = d_i32(&sd.d)
	a.fullx = d_i32(&sd.d); a.fully = d_i32(&sd.d)
	a.latitude = d_i32(&sd.d); a.longitude = d_i32(&sd.d)
	a.cellwidth = d_i32(&sd.d); a.projection = d_i32(&sd.d)
	a.sunx = d_i32(&sd.d); a.suny = d_i32(&sd.d)
	a.world_circumference = d_i32(&sd.d)
	a.daylight_fraction = d_i32(&sd.d); a.twilight_fraction = d_i32(&sd.d)
	a.daylight_width = d_i32(&sd.d); a.twilight_width = d_i32(&sd.d)
	a.daylength = d_i32(&sd.d); a.yearlength = d_i32(&sd.d)
	a.axial_tilt = d_i32(&sd.d)
	a.image_name = save_str_r(sd)
	return a
}

save_globals_w :: proc(w: ^State_Writer, g: ^I_Globals) {
	keys := make([dynamic]string)
	defer delete(keys)
	for k in g.ints { append(&keys, k) }
	save_key_list(keys)
	w_u32(w, u32(len(keys)))
	for k in keys { w_bytes(w, k); w_i64(w, g.ints[k]) }
	clear(&keys)
	for k in g.strs { append(&keys, k) }
	save_key_list(keys)
	w_u32(w, u32(len(keys)))
	for k in keys { w_bytes(w, k); w_bytes(w, g.strs[k]) }
	clear(&keys)
	for k in g.lisps { append(&keys, k) }
	save_key_list(keys)
	w_u32(w, u32(len(keys)))
	for k in keys { w_bytes(w, k); save_ival_w(w, g.lisps[k]) }
}

save_globals_r :: proc(sd: ^Save_Decoder, g: ^I_Globals) {
	g.ints = make(map[string]i64)
	g.strs = make(map[string]string)
	g.lisps = make(map[string]I_Val)
	n := save_count(sd, 5)
	for i := 0; i < n && sd.d.ok; i += 1 {
		key := save_str_r(sd)
		val := d_i64(&sd.d)
		static, ok := save_static_global_name(key, 0)
		delete(key)
		if !ok { sd.d.ok = false; break }
		g.ints[static] = val
	}
	n = save_count(sd, 4)
	for i := 0; i < n && sd.d.ok; i += 1 {
		key := save_str_r(sd)
		val := save_str_r(sd)
		static, ok := save_static_global_name(key, 1)
		delete(key)
		if !ok {
			if len(val) > 0 { delete(val) }
			sd.d.ok = false
			break
		}
		g.strs[static] = val
	}
	n = save_count(sd, 5)
	for i := 0; i < n && sd.d.ok; i += 1 {
		key := save_str_r(sd)
		val := save_ival_r(sd)
		static, ok := save_static_global_name(key, 2)
		delete(key)
		if !ok {
			ival_destroy(&val)
			sd.d.ok = false
			break
		}
		old, exists := g.lisps[static]
		if exists { ival_destroy(&old) }
		g.lisps[static] = val
	}
}

save_table_w :: proc(w: ^State_Writer, t: ^I_Table) {
	w_bytes(w, t.name)
	w_u8(w, t.c1); w_u8(w, t.c2); w_u8(w, t.valtype)
	w_i64(w, t.dflt); w_i64(w, t.lo); w_i64(w, t.hi)
	w_bool(w, t.has_def)
	vkeys := make([dynamic]u64)
	defer delete(vkeys)
	for k in t.values { append(&vkeys, k) }
	save_u64_list(vkeys)
	w_u32(w, u32(len(vkeys)))
	for k in vkeys { w_i64(w, i64(k)); w_i64(w, t.values[k]) }
	clear(&vkeys)
	for k in t.vals { append(&vkeys, k) }
	save_u64_list(vkeys)
	w_u32(w, u32(len(vkeys)))
	for k in vkeys {
		w_i64(w, i64(k))
		save_ival_w(w, t.vals[k])
	}
}

save_table_r :: proc(sd: ^Save_Decoder) -> I_Table {
	t := I_Table{}
	t.name = save_str_r(sd)
	t.c1 = d_u8(&sd.d); t.c2 = d_u8(&sd.d); t.valtype = d_u8(&sd.d)
	t.dflt = d_i64(&sd.d); t.lo = d_i64(&sd.d); t.hi = d_i64(&sd.d)
	t.has_def = save_bool_r(sd)
	t.values = make(map[u64]i64)
	t.vals = make(map[u64]I_Val)
	n := save_count(sd, 12)
	for i := 0; i < n && sd.d.ok; i += 1 {
		k := u64(d_i64(&sd.d))
		v := d_i64(&sd.d)
		t.values[k] = v
	}
	n = save_count(sd, 9)
	for i := 0; i < n && sd.d.ok; i += 1 {
		k := u64(d_i64(&sd.d))
		v := save_ival_r(sd)
		if sd.d.ok { t.vals[k] = v } else { ival_destroy(&v) }
	}
	return t
}

save_region_cache_w :: proc(w: ^State_Writer, c: ^I_Region_Cache) {
	save_i32_slice_w(w, c.cells[:])
	w_u32(w, u32(len(c.regions)))
	for r in c.regions {
		w_i32(w, r.ttype); w_i32(w, r.size)
		w_i32(w, r.xmin); w_i32(w, r.ymin)
		w_i32(w, r.xmax); w_i32(w, r.ymax)
		w_i32(w, r.merge)
	}
}

save_region_cache_r :: proc(sd: ^Save_Decoder) -> I_Region_Cache {
	c := I_Region_Cache{cells = save_i32_slice_r(sd)}
	n := save_count(sd, 28)
	c.regions = make([dynamic]I_Region, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&c.regions, I_Region{
			ttype = d_i32(&sd.d), size = d_i32(&sd.d),
			xmin = d_i32(&sd.d), ymin = d_i32(&sd.d),
			xmax = d_i32(&sd.d), ymax = d_i32(&sd.d),
			merge = d_i32(&sd.d),
		})
	}
	return c
}

save_view_sim_w :: proc(w: ^State_Writer, v: ^View_Sim) {
	w_bool(w, v.active)
	save_i16_rows_w(w, v.cover[:])
	save_bool_rows_w(w, v.terrain_known[:])
	save_bool_slice_w(w, v.terrview_null[:])
	save_bool_slice_w(w, v.side_has_view[:])
	w_bool(w, v.see_all); w_bool(w, v.show_all); w_bool(w, v.terrain_seen)
	w_bool(w, v.see_terrain_always); w_bool(w, v.see_weather_always)
	w_bool(w, v.any_material_views)
	save_bool_slice_w(w, v.any_material_views_by_m[:])
	w_bool(w, v.any_los); w_i32(w, v.max_see_range)
	w_bool(w, v.people_always_see); w_bool(w, v.any_people_see_chances)
	w_bool(w, v.suppress_see_wakeup); w_bool(w, v.suppress_see_cell)
	w_bool(w, v.overwatch_ready); w_bool(w, v.any_overwatch_cache)
	save_bool_slice_w(w, v.any_overwatch_by_u[:])
	save_i32_slice_w(w, v.overwatch_range_max[:])
	save_i32_slice_w(w, v.overwatch_range_min[:])
	save_i32_slice_w(w, v.tmp1[:])
	save_i32_slice_w(w, v.tmp2[:])
	save_i32_slice_w(w, v.tmp3[:])
}

save_view_sim_r :: proc(sd: ^Save_Decoder) -> View_Sim {
	v := View_Sim{}
	v.active = save_bool_r(sd)
	v.cover = save_i16_rows_r(sd)
	v.terrain_known = save_bool_rows_r(sd)
	v.terrview_null = save_bool_slice_r(sd)
	v.side_has_view = save_bool_slice_r(sd)
	v.see_all = save_bool_r(sd); v.show_all = save_bool_r(sd)
	v.terrain_seen = save_bool_r(sd)
	v.see_terrain_always = save_bool_r(sd); v.see_weather_always = save_bool_r(sd)
	v.any_material_views = save_bool_r(sd)
	v.any_material_views_by_m = save_bool_slice_r(sd)
	v.any_los = save_bool_r(sd); v.max_see_range = d_i32(&sd.d)
	v.people_always_see = save_bool_r(sd); v.any_people_see_chances = save_bool_r(sd)
	v.suppress_see_wakeup = save_bool_r(sd); v.suppress_see_cell = save_bool_r(sd)
	v.overwatch_ready = save_bool_r(sd); v.any_overwatch_cache = save_bool_r(sd)
	v.any_overwatch_by_u = save_bool_slice_r(sd)
	v.overwatch_range_max = save_i32_slice_r(sd)
	v.overwatch_range_min = save_i32_slice_r(sd)
	v.tmp1 = save_i32_slice_r(sd)
	v.tmp2 = save_i32_slice_r(sd)
	v.tmp3 = save_i32_slice_r(sd)
	return v
}

save_past_unit_w :: proc(w: ^State_Writer, p: ^I_Past_Unit) {
	w_i32(w, p.id); w_i32(w, p.utype)
	w_i32(w, p.x); w_i32(w, p.y); w_i32(w, p.z)
	w_i32(w, p.side_id); w_bytes(w, p.name); w_i32(w, p.number)
}

save_past_unit_r :: proc(sd: ^Save_Decoder) -> I_Past_Unit {
	return I_Past_Unit{
		id = d_i32(&sd.d), utype = d_i32(&sd.d),
		x = d_i32(&sd.d), y = d_i32(&sd.d), z = d_i32(&sd.d),
		side_id = d_i32(&sd.d), name = save_str_r(sd), number = d_i32(&sd.d),
	}
}

save_hevt_w :: proc(w: ^State_Writer, e: ^I_Hist_Event) {
	w_i32(w, e.type); w_i32(w, e.startdate); w_i32(w, e.enddate)
	w_i32(w, e.observers)
	for i := 0; i < 4; i += 1 { w_i32(w, e.data[i]) }
}

save_hevt_r :: proc(sd: ^Save_Decoder) -> I_Hist_Event {
	e := I_Hist_Event{}
	e.type = d_i32(&sd.d); e.startdate = d_i32(&sd.d); e.enddate = d_i32(&sd.d)
	e.observers = d_i32(&sd.d)
	for i := 0; i < 4; i += 1 { e.data[i] = d_i32(&sd.d) }
	return e
}

save_ival_list_w :: proc(w: ^State_Writer, arr: []I_Val) {
	w_u32(w, u32(len(arr)))
	for v in arr { save_ival_w(w, v) }
}

save_ival_list_r :: proc(sd: ^Save_Decoder) -> [dynamic]I_Val {
	n := save_count(sd, 1)
	out := make([dynamic]I_Val, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&out, save_ival_r(sd)) }
	return out
}

save_init_state_w :: proc(st: ^Init_State) -> []u8 {
	w := State_Writer{}
	w_i64(&w, st.rng_state)
	w_u32(&w, u32(len(st.env)))
	for e in st.env { w_bytes(&w, e.name); save_ival_w(&w, e.val) }
	save_type_set_w(&w, &st.terrain)
	save_type_set_w(&w, &st.units_def)
	save_type_set_w(&w, &st.materials)
	save_type_set_w(&w, &st.advances)
	save_globals_w(&w, &st.globals)
	w_u32(&w, u32(len(st.tables)))
	for &t in st.tables { save_table_w(&w, &t) }
	save_area_w(&w, &st.area)
	save_i8_slice_w(&w, st.terrain_cells[:])
	w_bool(&w, st.elev_def)
	save_i16_slice_w(&w, st.elevations[:])
	w_bool(&w, st.people_def)
	save_i8_slice_w(&w, st.people[:])
	save_i8_rows_w(&w, st.aux[:])
	save_i32_slice_w(&w, st.cell_top[:])
	w_u32(&w, u32(len(st.sides)))
	for &s in st.sides { save_side_w(&w, &s) }
	w_u32(&w, u32(len(st.doctrines)))
	for d in st.doctrines { save_doctrine_w(&w, d) }
	w_i32(&w, st.next_doctrine_id)
	w_u32(&w, u32(len(st.players)))
	for p in st.players { save_player_w(&w, p) }
	save_string_slice_w(&w, st.pending_side_specs[:])
	w_bool(&w, st.need_ai_for_new_side)
	w_bool(&w, st.ai_need_init_turn)
	w_bool(&w, st.ai_need_planning)
	w_bool(&w, st.ai_need_action_reaction)
	w_bool(&w, st.ai_need_finish_movement)
	w_i32(&w, st.ai_taskexecs)
	w_i32(&w, st.ai_latest_action_x)
	w_i32(&w, st.ai_latest_action_y)
	w_i32(&w, st.ai_num_local_ais)
	w_bool(&w, st.ai_could_attack_any_init)
	w_i64(&w, i64(st.ai_could_attack_any_first_u))
	w_i32(&w, st.ai_game_class)
	w_bool(&w, st.allow_default_ai)
	w_i32(&w, st.ai_bhw_max)
	save_region_cache_w(&w, &st.landsea_regions)
	w_bool(&w, st.landsea_regions_valid)
	w_i32(&w, st.curpriority)
	w_i32(&w, st.next_player_id)
	w_bool(&w, st.indep_created)
	w_i32(&w, st.nextsideid)
	save_ival_w(&w, st.side_defaults)
	ud := &st.unit_defaults
	w_i32(&w, ud.uxoffset); w_i32(&w, ud.uyoffset)
	w_i32(&w, ud.side); w_i32(&w, ud.origside)
	w_i32(&w, ud.cp); w_i32(&w, ud.hp); w_i32(&w, ud.cxp); w_i32(&w, ud.z)
	w_i32(&w, ud.transport_id); save_ival_w(&w, ud.raw)
	save_ival_list_w(&w, st.unit_specs[:])
	w_u32(&w, u32(len(st.units)))
	for &u in st.units { save_unit_w(&w, &u) }
	save_i32_slice_w(&w, st.unit_order[:])
	save_i32_rows_w(&w, st.side_lists[:])
	save_i32_rows_w(&w, st.action_vectors[:])
	w_i32(&w, st.nextunitid)
	w_i64(&w, st.total_created)
	w_u32(&w, u32(len(st.namer_defs)))
	for ne in st.namer_defs { w_bytes(&w, ne.name); save_ival_w(&w, ne.val) }
	w_bytes(&w, st.module); w_bytes(&w, st.title); w_bytes(&w, st.blurb)
	w_bytes(&w, st.version); w_bytes(&w, st.genre)
	w_u32(&w, u32(len(st.scorekeepers)))
	for sk in st.scorekeepers { save_scorekeeper_w(&w, sk) }
	w_i32(&w, st.next_scorekeeper_id)
	w_u32(&w, u32(len(st.agreements)))
	for a in st.agreements { save_agreement_w(&w, a) }
	w_i32(&w, st.next_agreement_id)
	save_string_slice_w(&w, st.notices[:])
	save_string_slice_w(&w, st.diag[:])
	save_i16_slice_w(&w, st.feature_cells[:])
	w_u32(&w, u32(len(st.features)))
	for f in st.features { save_feature_w(&w, f) }
	w_bool(&w, st.features_def)
	w_i32(&w, st.next_feature_id)
	save_i64_rows_w(&w, st.material_cells[:])
	save_i16_slice_w(&w, st.temperatures[:]); w_bool(&w, st.temps_def)
	save_i16_slice_w(&w, st.clouds[:]); w_bool(&w, st.clouds_def)
	save_i16_slice_w(&w, st.cloud_bottoms[:]); w_bool(&w, st.cloud_bottoms_def)
	save_i16_slice_w(&w, st.cloud_heights[:]); w_bool(&w, st.cloud_heights_def)
	save_i16_slice_w(&w, st.winds[:]); w_bool(&w, st.winds_def)
	save_i8_slice_w(&w, st.control[:]); w_bool(&w, st.control_def)
	save_i16_slice_w(&w, st.users[:]); w_bool(&w, st.users_def)
	save_i16_slice_w(&w, st.tmp1[:]); save_i16_slice_w(&w, st.tmp2[:]); save_i16_slice_w(&w, st.tmp3[:])
	w_bool(&w, st.any_elev_variation)
	w_i32(&w, st.minelev); w_i32(&w, st.maxelev)
	w_i32(&w, st.mintemp); w_i32(&w, st.maxtemp); w_bool(&w, st.any_temp_variation)
	w_i32(&w, st.minwindforce); w_i32(&w, st.maxwindforce)
	w_bool(&w, st.any_wind_variation); w_bool(&w, st.any_wind_variation_in_layer)
	w_i32(&w, st.minclouds); w_i32(&w, st.maxclouds); w_bool(&w, st.any_clouds)
	save_ival_w(&w, st.temp_year)
	save_i32_slice_w(&w, st.country_favorite[:])
	save_i32_slice_w(&w, st.country_numcells[:])
	w_i32(&w, st.country_tmpside); w_i32(&w, st.baseradius)
	w_i32(&w, st.tmpradius); w_i32(&w, st.curmindistance)
	w_i32(&w, st.curmaxdistance); w_i32(&w, st.badcountryplaces)
	w_bool(&w, st.mungterrain); w_i32(&w, st.tmp_utype)
	w_i32(&w, st.sideprogress); w_i32(&w, st.sidedeltahalf)
	w_i64(&w, st.total_side_weights); w_i64(&w, st.total_color_weights)
	w_i64(&w, i64(st.grammar_maxdepth))
	w_i32(&w, st.maze_numsolidtypes); w_i32(&w, st.maze_numroomtypes)
	w_i32(&w, st.maze_numpassagetypes); w_i32(&w, st.maze_sumsolidoccur)
	w_i32(&w, st.maze_sumroomoccur); w_i32(&w, st.maze_sumpassageoccur)
	w_i32(&w, st.maze_solidtype); w_i32(&w, st.maze_roomtype)
	w_i32(&w, st.maze_passagetype); w_i32(&w, st.maze_numpassagecells)
	w_i64(&w, i64(st.orig_side_count))
	w_i32(&w, st.growth); w_i32(&w, st.totnumtodo); w_i32(&w, st.totnumdone)
	w_bytes(&w, st.root_dir)
	save_string_slice_w(&w, st.loaded_modules[:])
	w_bool(&w, st.touchedwater)
	save_view_sim_w(&w, &st.view_sim)
	w_bool(&w, st.daynight)
	w_i32(&w, st.sunx); w_i32(&w, st.suny)
	w_i32(&w, st.lastsunx); w_i32(&w, st.lastsuny)
	w_i32(&w, st.area_lighting); w_i32(&w, st.curyearpart)
	w_u32(&w, u32(len(st.past_units)))
	for &p in st.past_units { save_past_unit_w(&w, &p) }
	w_u32(&w, u32(len(st.hist_events)))
	for &e in st.hist_events { save_hevt_w(&w, &e) }
	w_i32(&w, st.cm_max_t_detonate_effect_range)
	w_u32(&w, u32(len(st.command_log)))
	for c in st.command_log { w_command_state(&w, c) }
	w_i32(&w, st.next_past_unit_id)
	w_bool(&w, st.history_started); w_bool(&w, st.history_ended)
	w_bool(&w, st.need_post_event_scores)
	w_bool(&w, st.score_only_checking); w_bool(&w, st.score_we_have_a_winner)
	w_i64(&w, i64(st.num_sides_originally))
	w_bool(&w, st.endofgame); w_bool(&w, st.gameinited)
	w_bool(&w, st.suppress_reactions)
	return w.buf[:]
}

save_init_state_r :: proc(sd: ^Save_Decoder) -> Init_State {
	st := Init_State{}
	st.rng_state = d_i64(&sd.d)
	n := save_count(sd, 5)
	st.env = make([dynamic]I_Env_Binding, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&st.env, I_Env_Binding{name = save_str_r(sd), val = save_ival_r(sd)})
	}
	save_type_set_r(sd, &st.terrain)
	save_type_set_r(sd, &st.units_def)
	save_type_set_r(sd, &st.materials)
	save_type_set_r(sd, &st.advances)
	save_globals_r(sd, &st.globals)
	n = save_count(sd, 1)
	st.tables = make([dynamic]I_Table, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.tables, save_table_r(sd)) }
	st.table_index = make(map[string]int)
	for t, i in st.tables {
		if _, exists := st.table_index[t.name]; !exists { st.table_index[t.name] = i }
	}
	st.area = save_area_r(sd)
	st.terrain_cells = save_i8_slice_r(sd)
	st.elev_def = save_bool_r(sd)
	st.elevations = save_i16_slice_r(sd)
	st.people_def = save_bool_r(sd)
	st.people = save_i8_slice_r(sd)
	st.aux = save_i8_rows_r(sd)
	st.cell_top = save_i32_slice_r(sd)
	n = save_count(sd, 1)
	st.sides = make([dynamic]I_Side, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.sides, save_side_r(sd)) }
	n = save_count(sd, 1)
	st.doctrines = make([dynamic]I_Doctrine, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.doctrines, save_doctrine_r(sd)) }
	st.next_doctrine_id = d_i32(&sd.d)
	n = save_count(sd, 1)
	st.players = make([dynamic]I_Player, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.players, save_player_r(sd)) }
	st.pending_side_specs = save_string_slice_r(sd)
	st.need_ai_for_new_side = save_bool_r(sd)
	st.ai_need_init_turn = save_bool_r(sd)
	st.ai_need_planning = save_bool_r(sd)
	st.ai_need_action_reaction = save_bool_r(sd)
	st.ai_need_finish_movement = save_bool_r(sd)
	st.ai_taskexecs = d_i32(&sd.d)
	st.ai_latest_action_x = d_i32(&sd.d)
	st.ai_latest_action_y = d_i32(&sd.d)
	st.ai_num_local_ais = d_i32(&sd.d)
	st.ai_could_attack_any_init = save_bool_r(sd)
	st.ai_could_attack_any_first_u = int(d_i64(&sd.d))
	st.ai_game_class = d_i32(&sd.d)
	st.allow_default_ai = save_bool_r(sd)
	st.ai_bhw_max = d_i32(&sd.d)
	st.landsea_regions = save_region_cache_r(sd)
	st.landsea_regions_valid = save_bool_r(sd)
	st.curpriority = d_i32(&sd.d)
	st.next_player_id = d_i32(&sd.d)
	st.indep_created = save_bool_r(sd)
	st.nextsideid = d_i32(&sd.d)
	st.side_defaults = save_ival_r(sd)
	ud := &st.unit_defaults
	ud.uxoffset = d_i32(&sd.d); ud.uyoffset = d_i32(&sd.d)
	ud.side = d_i32(&sd.d); ud.origside = d_i32(&sd.d)
	ud.cp = d_i32(&sd.d); ud.hp = d_i32(&sd.d)
	ud.cxp = d_i32(&sd.d); ud.z = d_i32(&sd.d)
	ud.transport_id = d_i32(&sd.d); ud.raw = save_ival_r(sd)
	st.unit_specs = save_ival_list_r(sd)
	n = save_count(sd, 1)
	st.units = make([dynamic]I_Unit, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.units, save_unit_r(sd)) }
	st.unit_order = save_i32_slice_r(sd)
	st.side_lists = save_i32_rows_r(sd)
	st.action_vectors = save_i32_rows_r(sd)
	st.nextunitid = d_i32(&sd.d)
	st.total_created = d_i64(&sd.d)
	n = save_count(sd, 1)
	st.namer_defs = make([dynamic]I_Globals_Entry, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&st.namer_defs, I_Globals_Entry{name = save_str_r(sd), val = save_ival_r(sd)})
	}
	st.module = save_str_r(sd); st.title = save_str_r(sd)
	st.blurb = save_str_r(sd); st.version = save_str_r(sd); st.genre = save_str_r(sd)
	n = save_count(sd, 1)
	st.scorekeepers = make([dynamic]I_Scorekeeper, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&st.scorekeepers, save_scorekeeper_r(sd))
	}
	st.next_scorekeeper_id = d_i32(&sd.d)
	n = save_count(sd, 1)
	st.agreements = make([dynamic]I_Agreement, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.agreements, save_agreement_r(sd)) }
	st.next_agreement_id = d_i32(&sd.d)
	st.notices = save_string_slice_r(sd)
	st.diag = save_string_slice_r(sd)
	st.feature_cells = save_i16_slice_r(sd)
	n = save_count(sd, 1)
	st.features = make([dynamic]Feature_State, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 { append(&st.features, save_feature_r(sd)) }
	st.features_def = save_bool_r(sd)
	st.next_feature_id = d_i32(&sd.d)
	st.material_cells = save_i64_rows_r(sd)
	st.temperatures = save_i16_slice_r(sd); st.temps_def = save_bool_r(sd)
	st.clouds = save_i16_slice_r(sd); st.clouds_def = save_bool_r(sd)
	st.cloud_bottoms = save_i16_slice_r(sd); st.cloud_bottoms_def = save_bool_r(sd)
	st.cloud_heights = save_i16_slice_r(sd); st.cloud_heights_def = save_bool_r(sd)
	st.winds = save_i16_slice_r(sd); st.winds_def = save_bool_r(sd)
	st.control = save_i8_slice_r(sd); st.control_def = save_bool_r(sd)
	st.users = save_i16_slice_r(sd); st.users_def = save_bool_r(sd)
	st.tmp1 = save_i16_slice_r(sd)
	st.tmp2 = save_i16_slice_r(sd)
	st.tmp3 = save_i16_slice_r(sd)
	st.any_elev_variation = save_bool_r(sd)
	st.minelev = d_i32(&sd.d); st.maxelev = d_i32(&sd.d)
	st.mintemp = d_i32(&sd.d); st.maxtemp = d_i32(&sd.d)
	st.any_temp_variation = save_bool_r(sd)
	st.minwindforce = d_i32(&sd.d); st.maxwindforce = d_i32(&sd.d)
	st.any_wind_variation = save_bool_r(sd)
	st.any_wind_variation_in_layer = save_bool_r(sd)
	st.minclouds = d_i32(&sd.d); st.maxclouds = d_i32(&sd.d)
	st.any_clouds = save_bool_r(sd)
	st.temp_year = save_ival_r(sd)
	st.country_favorite = save_i32_slice_r(sd)
	st.country_numcells = save_i32_slice_r(sd)
	st.country_tmpside = d_i32(&sd.d); st.baseradius = d_i32(&sd.d)
	st.tmpradius = d_i32(&sd.d); st.curmindistance = d_i32(&sd.d)
	st.curmaxdistance = d_i32(&sd.d); st.badcountryplaces = d_i32(&sd.d)
	st.mungterrain = save_bool_r(sd); st.tmp_utype = d_i32(&sd.d)
	st.sideprogress = d_i32(&sd.d); st.sidedeltahalf = d_i32(&sd.d)
	st.total_side_weights = d_i64(&sd.d); st.total_color_weights = d_i64(&sd.d)
	st.grammar_maxdepth = int(d_i64(&sd.d))
	st.maze_numsolidtypes = d_i32(&sd.d); st.maze_numroomtypes = d_i32(&sd.d)
	st.maze_numpassagetypes = d_i32(&sd.d); st.maze_sumsolidoccur = d_i32(&sd.d)
	st.maze_sumroomoccur = d_i32(&sd.d); st.maze_sumpassageoccur = d_i32(&sd.d)
	st.maze_solidtype = d_i32(&sd.d); st.maze_roomtype = d_i32(&sd.d)
	st.maze_passagetype = d_i32(&sd.d); st.maze_numpassagecells = d_i32(&sd.d)
	st.orig_side_count = int(d_i64(&sd.d))
	st.growth = d_i32(&sd.d); st.totnumtodo = d_i32(&sd.d); st.totnumdone = d_i32(&sd.d)
	st.root_dir = save_str_r(sd)
	st.loaded_modules = save_string_slice_r(sd)
	st.touchedwater = save_bool_r(sd)
	st.view_sim = save_view_sim_r(sd)
	st.daynight = save_bool_r(sd)
	st.sunx = d_i32(&sd.d); st.suny = d_i32(&sd.d)
	st.lastsunx = d_i32(&sd.d); st.lastsuny = d_i32(&sd.d)
	st.area_lighting = d_i32(&sd.d); st.curyearpart = d_i32(&sd.d)
	n = save_count(sd, 1)
	st.past_units = make([dynamic]I_Past_Unit, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&st.past_units, save_past_unit_r(sd))
	}
	n = save_count(sd, 1)
	st.hist_events = make([dynamic]I_Hist_Event, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		append(&st.hist_events, save_hevt_r(sd))
	}
	st.cm_max_t_detonate_effect_range = d_i32(&sd.d)
	n = save_count(sd, 1)
	st.command_log = make([dynamic]Command_State, 0, n)
	for i := 0; i < n && sd.d.ok; i += 1 {
		c := d_command_state(&sd.d)
		if sd.d.ok { append(&st.command_log, c) } else { command_destroy(&c) }
	}
	st.next_past_unit_id = d_i32(&sd.d)
	st.history_started = save_bool_r(sd); st.history_ended = save_bool_r(sd)
	st.need_post_event_scores = save_bool_r(sd)
	st.score_only_checking = save_bool_r(sd)
	st.score_we_have_a_winner = save_bool_r(sd)
	st.num_sides_originally = int(d_i64(&sd.d))
	st.endofgame = save_bool_r(sd); st.gameinited = save_bool_r(sd)
	st.beforestart = !st.gameinited
	st.suppress_reactions = save_bool_r(sd)
	if !sd.d.ok {
		init_state_destroy(&st)
		return {}
	}
	return st
}
