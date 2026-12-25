package engine

// Serialization for side/unit/action/task/history entities.

save_uview_w :: proc(w: ^State_Writer, v: I_UView) {
	w_bool(w, v.alive)
	w_i32(w, v.utype); w_i32(w, v.siden)
	w_bytes(w, v.name); w_bytes(w, v.image_name)
	w_i32(w, v.size); w_i32(w, v.x); w_i32(w, v.y)
	w_i32(w, v.complete); w_i32(w, v.date); w_i32(w, v.uid)
	w_i32(w, i32(v.transport)); w_i32(w, i32(v.nextinhash))
	w_i32(w, i32(v.nexthere)); w_i32(w, i32(v.occupant))
}

save_uview_r :: proc(sd: ^Save_Decoder) -> I_UView {
	v := I_UView{}
	v.alive = save_bool_r(sd)
	v.utype = d_i32(&sd.d); v.siden = d_i32(&sd.d)
	v.name = save_str_r(sd); v.image_name = save_str_r(sd)
	v.size = d_i32(&sd.d); v.x = d_i32(&sd.d); v.y = d_i32(&sd.d)
	v.complete = d_i32(&sd.d); v.date = d_i32(&sd.d); v.uid = d_i32(&sd.d)
	v.transport = int(d_i32(&sd.d)); v.nextinhash = int(d_i32(&sd.d))
	v.nexthere = int(d_i32(&sd.d)); v.occupant = int(d_i32(&sd.d))
	return v
}

save_order_w :: proc(w: ^State_Writer, o: I_Standing_Order) {
	save_bool_slice_w(w, o.types[:])
	w_i32(w, i32(o.condtype))
	w_i32(w, o.a1); w_i32(w, o.a2); w_i32(w, o.a3)
	w_task_state(w, o.task)
	w_bool(w, o.has_task)
}

save_order_r :: proc(sd: ^Save_Decoder) -> I_Standing_Order {
	o := I_Standing_Order{}
	o.types = save_bool_slice_r(sd)
	o.condtype = SOrder_Cond(d_i32(&sd.d))
	if int(o.condtype) < 0 || int(o.condtype) > 3 { sd.d.ok = false }
	o.a1 = d_i32(&sd.d); o.a2 = d_i32(&sd.d); o.a3 = d_i32(&sd.d)
	o.task = d_task_state(&sd.d)
	o.has_task = save_bool_r(sd)
	return o
}

save_side_w :: proc(w: ^State_Writer, s: ^I_Side) {
	w_i32(w, s.id)
	w_bytes(w, s.name); w_bytes(w, s.longname); w_bytes(w, s.shortname)
	w_bytes(w, s.noun); w_bytes(w, s.pluralnoun); w_bytes(w, s.adjective)
	w_bytes(w, s.emblemname); w_bytes(w, s.colorscheme); w_bytes(w, s.sideclass)
	w_bool(w, s.ingame); w_bool(w, s.active); w_bool(w, s.everingame)
	w_i32(w, s.advantage); w_i32(w, s.minadvantage); w_i32(w, s.maxadvantage)
	w_bool(w, s.has_player); w_i32(w, s.player_id)
	w_i32(w, s.startx); w_i32(w, s.starty)
	w_i32(w, s.self_unit_id); w_i32(w, s.self_unit)
	w_bool(w, s.names_locked)
	save_string_slice_w(w, s.names[:])
	save_string_slice_w(w, s.unitnamers[:])
	save_ival_w(w, s.possible_units)
	save_ival_w(w, s.feature_namers)
	w_i32(w, s.controlled_by); w_i32(w, s.controlled_by_id)
	save_ival_w(w, s.instructions)
	w_bool(w, s.finished_turn); w_bool(w, s.finished_by_user)
	w_i32(w, s.turntimeused); w_i32(w, s.totaltimeused)
	w_i32(w, s.timeouts); w_i32(w, s.timeoutsused)
	w_bool(w, s.autofinish); w_bool(w, s.ai_may_resign)
	w_bool(w, s.doctrines_locked)
	save_i64_slice_w(w, s.raw_scores[:])
	w_bool(w, s.willingtodraw)
	w_i32(w, s.last_notice_date)
	w_i32(w, s.priority); w_i32(w, s.status)
	w_i32(w, s.default_doctrine); w_i32(w, s.current_advance)
	w_i32(w, s.advance_goal)
	w_bool(w, s.autoresearch)
	save_i32_slice_w(w, s.advances[:])
	save_i64_slice_w(w, s.treasury[:])
	save_i32_slice_w(w, s.c_rates[:])
	save_i32_slice_w(w, s.trusts[:])
	save_i32_slice_w(w, s.trades[:])
	save_i32_slice_w(w, s.udoctrines[:])
	save_i32_slice_w(w, s.startwith[:])
	save_i32_slice_w(w, s.tech[:])
	save_i32_slice_w(w, s.inittech[:])
	save_i32_slice_w(w, s.already_seen[:])
	save_i32_slice_w(w, s.already_seen_indep[:])
	save_i32_slice_w(w, s.gaincounts[:])
	save_i32_slice_w(w, s.losscounts[:])
	save_i32_rows_w(w, s.atkstats[:])
	save_i32_rows_w(w, s.hitstats[:])
	save_i64_slice_w(w, s.scores[:])
	save_i32_slice_w(w, s.could_act_with[:])
	save_i32_slice_w(w, s.could_construct[:])
	save_i32_slice_w(w, s.could_develop[:])
	save_i32_slice_w(w, s.could_research[:])
	save_i32_slice_w(w, s.canbuild[:])
	save_i32_slice_w(w, s.cancarry[:])
	save_i32_slice_w(w, s.candevelop[:])
	save_i32_slice_w(w, s.canresearch[:])
	save_i32_slice_w(w, s.research_precluded[:])
	save_bool_slice_w(w, s.uavail[:])
	save_i32_slice_w(w, s.numunits[:])
	save_i32_slice_w(w, s.counts[:])
	w_i32(w, s.finalradius)
	w_bool(w, s.view_initialized); w_bool(w, s.unit_view_restored)
	w_bool(w, s.terrview_alloc)
	save_i16_slice_w(w, s.terrain_view_vals[:])
	w_bool(w, s.terrview_date_alloc)
	save_i16_slice_w(w, s.terrain_view_dates[:])
	save_i16_rows_w(w, s.auxterrview[:])
	save_i16_rows_w(w, s.materialview[:])
	save_i16_rows_w(w, s.materialview_dates[:])
	save_i16_slice_w(w, s.tempview[:])
	save_i16_slice_w(w, s.tempview_date[:])
	save_i16_slice_w(w, s.cloudview[:])
	save_i16_slice_w(w, s.cloudbottomview[:])
	save_i16_slice_w(w, s.cloudheightview[:])
	save_i16_slice_w(w, s.cloudview_date[:])
	save_i16_slice_w(w, s.windview[:])
	save_i16_slice_w(w, s.windview_date[:])
	w_bool(w, s.unit_views_alloc)
	w_u32(w, u32(len(s.unit_views)))
	for v in s.unit_views { save_uview_w(w, v) }
	w_u32(w, u32(len(s.uv_hash)))
	for v in s.uv_hash { w_i64(w, i64(v)) }
	w_bool(w, s.ai_has_state)
	save_i32_slice_w(w, s.ai_points0[:])
	save_i32_slice_w(w, s.ai_alpoints0[:])
	save_i32_rows_w(w, s.ai_strengths0[:])
	save_i32_rows_w(w, s.ai_alstrengths0[:])
	if s.ai != nil {
		w_bool(w, true)
		save_ai_state_w(w, s.ai)
	} else {
		w_bool(w, false)
	}
	w_u32(w, u32(len(s.orders)))
	for o in s.orders { save_order_w(w, o) }
}

save_side_r :: proc(sd: ^Save_Decoder) -> I_Side {
	s := I_Side{}
	s.id = d_i32(&sd.d)
	s.name = save_str_r(sd); s.longname = save_str_r(sd); s.shortname = save_str_r(sd)
	s.noun = save_str_r(sd); s.pluralnoun = save_str_r(sd); s.adjective = save_str_r(sd)
	s.emblemname = save_str_r(sd); s.colorscheme = save_str_r(sd); s.sideclass = save_str_r(sd)
	s.ingame = save_bool_r(sd); s.active = save_bool_r(sd); s.everingame = save_bool_r(sd)
	s.advantage = d_i32(&sd.d); s.minadvantage = d_i32(&sd.d); s.maxadvantage = d_i32(&sd.d)
	s.has_player = save_bool_r(sd); s.player_id = d_i32(&sd.d)
	s.startx = d_i32(&sd.d); s.starty = d_i32(&sd.d)
	s.self_unit_id = d_i32(&sd.d); s.self_unit = d_i32(&sd.d)
	s.names_locked = save_bool_r(sd)
	s.names = save_string_slice_r(sd)
	s.unitnamers = save_string_slice_r(sd)
	s.possible_units = save_ival_r(sd)
	s.feature_namers = save_ival_r(sd)
	s.controlled_by = d_i32(&sd.d); s.controlled_by_id = d_i32(&sd.d)
	s.instructions = save_ival_r(sd)
	s.finished_turn = save_bool_r(sd); s.finished_by_user = save_bool_r(sd)
	s.turntimeused = d_i32(&sd.d); s.totaltimeused = d_i32(&sd.d)
	s.timeouts = d_i32(&sd.d); s.timeoutsused = d_i32(&sd.d)
	s.autofinish = save_bool_r(sd); s.ai_may_resign = save_bool_r(sd)
	s.doctrines_locked = save_bool_r(sd)
	s.raw_scores = save_i64_slice_r(sd)
	s.willingtodraw = save_bool_r(sd)
	s.last_notice_date = d_i32(&sd.d)
	s.priority = d_i32(&sd.d); s.status = d_i32(&sd.d)
	s.default_doctrine = d_i32(&sd.d); s.current_advance = d_i32(&sd.d)
	s.advance_goal = d_i32(&sd.d)
	s.autoresearch = save_bool_r(sd)
	s.advances = save_i32_slice_r(sd)
	s.treasury = save_i64_slice_r(sd)
	s.c_rates = save_i32_slice_r(sd)
	s.trusts = save_i32_slice_r(sd)
	s.trades = save_i32_slice_r(sd)
	s.udoctrines = save_i32_slice_r(sd)
	s.startwith = save_i32_slice_r(sd)
	s.tech = save_i32_slice_r(sd)
	s.inittech = save_i32_slice_r(sd)
	s.already_seen = save_i32_slice_r(sd)
	s.already_seen_indep = save_i32_slice_r(sd)
	s.gaincounts = save_i32_slice_r(sd)
	s.losscounts = save_i32_slice_r(sd)
	s.atkstats = save_i32_rows_r(sd)
	s.hitstats = save_i32_rows_r(sd)
	s.scores = save_i64_slice_r(sd)
	s.could_act_with = save_i32_slice_r(sd)
	s.could_construct = save_i32_slice_r(sd)
	s.could_develop = save_i32_slice_r(sd)
	s.could_research = save_i32_slice_r(sd)
	s.canbuild = save_i32_slice_r(sd)
	s.cancarry = save_i32_slice_r(sd)
	s.candevelop = save_i32_slice_r(sd)
	s.canresearch = save_i32_slice_r(sd)
	s.research_precluded = save_i32_slice_r(sd)
	s.uavail = save_bool_slice_r(sd)
	s.numunits = save_i32_slice_r(sd)
	s.counts = save_i32_slice_r(sd)
	s.finalradius = d_i32(&sd.d)
	s.view_initialized = save_bool_r(sd); s.unit_view_restored = save_bool_r(sd)
	s.terrview_alloc = save_bool_r(sd)
	s.terrain_view_vals = save_i16_slice_r(sd)
	s.terrview_date_alloc = save_bool_r(sd)
	s.terrain_view_dates = save_i16_slice_r(sd)
	s.auxterrview = save_i16_rows_r(sd)
	s.materialview = save_i16_rows_r(sd)
	s.materialview_dates = save_i16_rows_r(sd)
	s.tempview = save_i16_slice_r(sd)
	s.tempview_date = save_i16_slice_r(sd)
	s.cloudview = save_i16_slice_r(sd)
	s.cloudbottomview = save_i16_slice_r(sd)
	s.cloudheightview = save_i16_slice_r(sd)
	s.cloudview_date = save_i16_slice_r(sd)
	s.windview = save_i16_slice_r(sd)
	s.windview_date = save_i16_slice_r(sd)
	s.unit_views_alloc = save_bool_r(sd)
	nuv := save_count(sd, 1)
	s.unit_views = make([dynamic]I_UView, 0, nuv)
	for i := 0; i < nuv && sd.d.ok; i += 1 {
		append(&s.unit_views, save_uview_r(sd))
	}
	nh := save_count(sd, 8)
	s.uv_hash = make([dynamic]int, 0, nh)
	for i := 0; i < nh && sd.d.ok; i += 1 {
		append(&s.uv_hash, int(d_i64(&sd.d)))
	}
	s.ai_has_state = save_bool_r(sd)
	s.ai_points0 = save_i32_slice_r(sd)
	s.ai_alpoints0 = save_i32_slice_r(sd)
	s.ai_strengths0 = save_i32_rows_r(sd)
	s.ai_alstrengths0 = save_i32_rows_r(sd)
	has_ai := save_bool_r(sd)
	if has_ai && sd.d.ok { s.ai = save_ai_state_r(sd) }
	no := save_count(sd, 1)
	s.orders = make([dynamic]I_Standing_Order, 0, no)
	for i := 0; i < no && sd.d.ok; i += 1 {
		append(&s.orders, save_order_r(sd))
	}
	return s
}

save_unit_w :: proc(w: ^State_Writer, u: ^I_Unit) {
	w_bool(w, u.used); w_i32(w, u.id); w_i32(w, u.utype)
	w_i32(w, u.side); w_i32(w, u.origside)
	w_i32(w, u.x); w_i32(w, u.y); w_i32(w, u.prevx); w_i32(w, u.prevy)
	w_i32(w, u.z); w_i32(w, u.hp); w_i32(w, u.hp2); w_i32(w, u.cp); w_i32(w, u.cxp)
	w_bytes(w, u.name); w_bytes(w, u.image_name)
	w_i32(w, u.number); w_bool(w, u.alive)
	w_bool(w, u.was_detonated); w_bool(w, u.from_synth); w_bool(w, u.complete_default)
	w_i32(w, u.transport_id)
	save_ival_w(w, u.transport_ref)
	save_ival_w(w, u.sides_lisp)
	save_ival_w(w, u.sym)
	w_i32(w, u.nexthere); w_i32(w, u.occupant)
	w_i32(w, u.disappear); w_i32(w, u.appear)
	w_i32(w, u.appear_var_x); w_i32(w, u.appear_var_y)
	w_bool(w, u.researchdone)
	w_i32(w, u.size); w_i32(w, u.reach); w_i32(w, u.usedcells); w_i32(w, u.maxcells)
	w_i32(w, u.acp); w_i32(w, u.initacp); w_i32(w, u.actualmoves)
	w_bool(w, u.act_present)
	w_i32(w, u.tracking); w_i32(w, u.morale); w_i32(w, u.point_value); w_i32(w, u.priority)
	w_bool(w, u.extras_alloc)
	save_i64_slice_w(w, u.supply[:])
	save_i64_slice_w(w, u.production[:])
	save_i32_slice_w(w, u.tooling[:])
	save_i32_slice_w(w, u.opinions[:])
	w_i32(w, u.curadvance); w_i64(w, u.population); w_i64(w, u.cp_stash)
	w_i32(w, u.creation_id)
	w_bool(w, u.plan_present); w_i32(w, u.plan_type)
	w_i32(w, u.plan_creation_turn); w_i32(w, u.plan_initial_turn); w_i32(w, u.plan_final_turn)
	w_bool(w, u.plan_asleep); w_bool(w, u.plan_reserve); w_bool(w, u.plan_delayed)
	w_bool(w, u.plan_wait); w_bool(w, u.plan_aicontrol)
	w_bool(w, u.plan_supply_alarm); w_bool(w, u.plan_supply_is_low)
	w_bool(w, u.plan_wait_transport)
	save_ival_w(w, u.plan_maingoal)
	save_ival_w(w, u.plan_formation)
	save_ival_w(w, u.plan_tasks)
	w_action_state(w, u.nextaction)
	w_u32(w, u32(len(u.tasks)))
	for t in u.tasks { w_task_state(w, t) }
	w_action_state(w, u.plan_lastaction)
	w_i32(w, u.plan_lastresult)
	w_task_state(w, u.plan_last_task)
	w_i32(w, u.plan_last_task_outcome)
	w_i32(w, u.plan_execs_this_turn); w_i32(w, u.plan_funit_id)
	w_i32(w, u.ai_theater_id)
	w_bool(w, u.mu_alloc)
	w_i32(w, u.mu_id); w_i32(w, u.mu_utype); w_i32(w, u.mu_siden)
	w_i32(w, u.mu_x); w_i32(w, u.mu_y); w_bool(w, u.mu_complete)
	w_i32(w, i32(u.mu_transport)); w_i32(w, i32(u.mu_occupant)); w_i32(w, i32(u.mu_nexthere))
	w_i32(w, u.s_flow); w_i32(w, u.s_conn)
}

save_unit_r :: proc(sd: ^Save_Decoder) -> I_Unit {
	u := I_Unit{}
	u.used = save_bool_r(sd); u.id = d_i32(&sd.d); u.utype = d_i32(&sd.d)
	u.side = d_i32(&sd.d); u.origside = d_i32(&sd.d)
	u.x = d_i32(&sd.d); u.y = d_i32(&sd.d); u.prevx = d_i32(&sd.d); u.prevy = d_i32(&sd.d)
	u.z = d_i32(&sd.d); u.hp = d_i32(&sd.d); u.hp2 = d_i32(&sd.d)
	u.cp = d_i32(&sd.d); u.cxp = d_i32(&sd.d)
	u.name = save_str_r(sd); u.image_name = save_str_r(sd)
	u.number = d_i32(&sd.d); u.alive = save_bool_r(sd)
	u.was_detonated = save_bool_r(sd); u.from_synth = save_bool_r(sd)
	u.complete_default = save_bool_r(sd)
	u.transport_id = d_i32(&sd.d)
	u.transport_ref = save_ival_r(sd)
	u.sides_lisp = save_ival_r(sd)
	u.sym = save_ival_r(sd)
	u.nexthere = d_i32(&sd.d); u.occupant = d_i32(&sd.d)
	u.disappear = d_i32(&sd.d); u.appear = d_i32(&sd.d)
	u.appear_var_x = d_i32(&sd.d); u.appear_var_y = d_i32(&sd.d)
	u.researchdone = save_bool_r(sd)
	u.size = d_i32(&sd.d); u.reach = d_i32(&sd.d)
	u.usedcells = d_i32(&sd.d); u.maxcells = d_i32(&sd.d)
	u.acp = d_i32(&sd.d); u.initacp = d_i32(&sd.d); u.actualmoves = d_i32(&sd.d)
	u.act_present = save_bool_r(sd)
	u.tracking = d_i32(&sd.d); u.morale = d_i32(&sd.d)
	u.point_value = d_i32(&sd.d); u.priority = d_i32(&sd.d)
	u.extras_alloc = save_bool_r(sd)
	u.supply = save_i64_slice_r(sd)
	u.production = save_i64_slice_r(sd)
	u.tooling = save_i32_slice_r(sd)
	u.opinions = save_i32_slice_r(sd)
	u.curadvance = d_i32(&sd.d); u.population = d_i64(&sd.d); u.cp_stash = d_i64(&sd.d)
	u.creation_id = d_i32(&sd.d)
	u.plan_present = save_bool_r(sd); u.plan_type = d_i32(&sd.d)
	u.plan_creation_turn = d_i32(&sd.d); u.plan_initial_turn = d_i32(&sd.d)
	u.plan_final_turn = d_i32(&sd.d)
	u.plan_asleep = save_bool_r(sd); u.plan_reserve = save_bool_r(sd)
	u.plan_delayed = save_bool_r(sd); u.plan_wait = save_bool_r(sd)
	u.plan_aicontrol = save_bool_r(sd); u.plan_supply_alarm = save_bool_r(sd)
	u.plan_supply_is_low = save_bool_r(sd); u.plan_wait_transport = save_bool_r(sd)
	u.plan_maingoal = save_ival_r(sd)
	u.plan_formation = save_ival_r(sd)
	u.plan_tasks = save_ival_r(sd)
	u.nextaction = d_action_state(&sd.d)
	nt := save_count(sd, 1)
	u.tasks = make([dynamic]Task_State, 0, nt)
	for i := 0; i < nt && sd.d.ok; i += 1 {
		append(&u.tasks, d_task_state(&sd.d))
	}
	u.plan_lastaction = d_action_state(&sd.d)
	u.plan_lastresult = d_i32(&sd.d)
	u.plan_last_task = d_task_state(&sd.d)
	u.plan_last_task_outcome = d_i32(&sd.d)
	u.plan_execs_this_turn = d_i32(&sd.d); u.plan_funit_id = d_i32(&sd.d)
	u.ai_theater_id = d_i32(&sd.d)
	u.mu_alloc = save_bool_r(sd)
	u.mu_id = d_i32(&sd.d); u.mu_utype = d_i32(&sd.d); u.mu_siden = d_i32(&sd.d)
	u.mu_x = d_i32(&sd.d); u.mu_y = d_i32(&sd.d); u.mu_complete = save_bool_r(sd)
	u.mu_transport = int(d_i32(&sd.d)); u.mu_occupant = int(d_i32(&sd.d))
	u.mu_nexthere = int(d_i32(&sd.d))
	u.s_flow = d_i32(&sd.d); u.s_conn = d_i32(&sd.d)
	return u
}

save_doctrine_w :: proc(w: ^State_Writer, d: I_Doctrine) {
	w_i32(w, d.id); w_bytes(w, d.name)
	w_i32(w, d.resupply_percent); w_i32(w, d.rearm_percent)
	w_i32(w, d.repair_percent); w_i32(w, d.resupply_complete)
	w_i32(w, d.rearm_complete); w_i32(w, d.repair_complete)
	w_i32(w, d.min_turns_food); w_i32(w, d.min_distance_fuel)
	w_i32(w, d.locked)
	save_i32_slice_w(w, d.construction_run[:])
}

save_doctrine_r :: proc(sd: ^Save_Decoder) -> I_Doctrine {
	d := I_Doctrine{}
	d.id = d_i32(&sd.d); d.name = save_str_r(sd)
	d.resupply_percent = d_i32(&sd.d); d.rearm_percent = d_i32(&sd.d)
	d.repair_percent = d_i32(&sd.d); d.resupply_complete = d_i32(&sd.d)
	d.rearm_complete = d_i32(&sd.d); d.repair_complete = d_i32(&sd.d)
	d.min_turns_food = d_i32(&sd.d); d.min_distance_fuel = d_i32(&sd.d)
	d.locked = d_i32(&sd.d)
	d.construction_run = save_i32_slice_r(sd)
	return d
}

save_player_w :: proc(w: ^State_Writer, p: I_Player) {
	w_i32(w, p.id)
	w_bytes(w, p.name); w_bytes(w, p.configname)
	w_bytes(w, p.displayname); w_bytes(w, p.aitypename)
	w_i32(w, p.advantage); w_i32(w, p.side_id)
}

save_player_r :: proc(sd: ^Save_Decoder) -> I_Player {
	p := I_Player{}
	p.id = d_i32(&sd.d)
	p.name = save_str_r(sd); p.configname = save_str_r(sd)
	p.displayname = save_str_r(sd); p.aitypename = save_str_r(sd)
	p.advantage = d_i32(&sd.d); p.side_id = d_i32(&sd.d)
	return p
}

save_scorekeeper_w :: proc(w: ^State_Writer, sk: I_Scorekeeper) {
	w_i32(w, sk.id); w_bytes(w, sk.title)
	save_ival_w(w, sk.when_val); save_ival_w(w, sk.who)
	save_ival_w(w, sk.knownto); save_ival_w(w, sk.trigger)
	save_ival_w(w, sk.body); save_ival_w(w, sk.notes)
	w_bool(w, sk.triggered); w_bool(w, sk.keepscore)
	w_i64(w, sk.initial); w_i32(w, sk.scorenum)
	w_i64(w, sk.whomask); w_i64(w, sk.knowntomask)
}

save_scorekeeper_r :: proc(sd: ^Save_Decoder) -> I_Scorekeeper {
	sk := I_Scorekeeper{}
	sk.id = d_i32(&sd.d); sk.title = save_str_r(sd)
	sk.when_val = save_ival_r(sd); sk.who = save_ival_r(sd)
	sk.knownto = save_ival_r(sd); sk.trigger = save_ival_r(sd)
	sk.body = save_ival_r(sd); sk.notes = save_ival_r(sd)
	sk.triggered = save_bool_r(sd); sk.keepscore = save_bool_r(sd)
	sk.initial = d_i64(&sd.d); sk.scorenum = d_i32(&sd.d)
	sk.whomask = d_i64(&sd.d); sk.knowntomask = d_i64(&sd.d)
	return sk
}

save_agreement_w :: proc(w: ^State_Writer, a: I_Agreement) {
	w_i32(w, a.id); w_bytes(w, a.agtype); w_bytes(w, a.name)
	w_i32(w, a.state); save_ival_w(w, a.terms)
	w_i64(w, a.drafters); w_i64(w, a.proposers); w_i64(w, a.signers)
	w_i64(w, a.willing); w_i64(w, a.knownto); w_i32(w, a.enforcement)
}

save_agreement_r :: proc(sd: ^Save_Decoder) -> I_Agreement {
	a := I_Agreement{}
	a.id = d_i32(&sd.d); a.agtype = save_str_r(sd); a.name = save_str_r(sd)
	a.state = d_i32(&sd.d); a.terms = save_ival_r(sd)
	a.drafters = d_i64(&sd.d); a.proposers = d_i64(&sd.d); a.signers = d_i64(&sd.d)
	a.willing = d_i64(&sd.d); a.knownto = d_i64(&sd.d); a.enforcement = d_i32(&sd.d)
	return a
}

save_feature_w :: proc(w: ^State_Writer, f: Feature_State) {
	w_i32(w, f.id); w_bytes(w, f.feattype); w_bytes(w, f.name)
	w_i32(w, f.size); w_i32(w, f.x); w_i32(w, f.y)
	w_i32(w, f.xmin); w_i32(w, f.xmax); w_i32(w, f.ymin); w_i32(w, f.ymax)
}

save_feature_r :: proc(sd: ^Save_Decoder) -> Feature_State {
	f := Feature_State{}
	f.id = d_i32(&sd.d); f.feattype = save_str_r(sd); f.name = save_str_r(sd)
	f.size = d_i32(&sd.d); f.x = d_i32(&sd.d); f.y = d_i32(&sd.d)
	f.xmin = d_i32(&sd.d); f.xmax = d_i32(&sd.d)
	f.ymin = d_i32(&sd.d); f.ymax = d_i32(&sd.d)
	return f
}
