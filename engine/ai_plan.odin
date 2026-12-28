package engine



// M11 AI plan handlers and task constructors ported from kernel/plan.c and
// kernel/task.c.  These routines are used only for AI-controlled units and
// preserve the historical task agenda semantics, RNG ordering, and goal
// checks.

// ---- Task constructors ----

ai_make_move_to_task :: proc(st: ^Init_State, x_in, y_in, dist: i32) -> Task_State {
	x := x_in
	y := y_in
	if !i_in_area(st, x, y) {
		x = st.area.width / 2
		y = st.area.height / 2
	}
	t := Task_State{kind = i32(Task_Index.Move_To)}
	t.args[0] = x
	t.args[1] = y
	t.args[2] = 0
	t.args[3] = dist
	t.args[4] = MV_EITHERWAY
	return t
}

ai_set_move_to_task :: proc(st: ^Init_State, slot: int, x, y, dist: i32) {
	ph_add_task(st, slot, CLEAR_AGENDA, ai_make_move_to_task(st, x, y, dist))
}

ai_push_move_to_task :: proc(st: ^Init_State, slot: int, x, y, dist: i32) {
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, ai_make_move_to_task(st, x, y, dist))
}

ai_set_hit_unit_task :: proc(st: ^Init_State, slot: int, id, method, n: i32) {
	t := Task_State{kind = i32(Task_Index.Hit_Unit)}
	t.args[0] = id
	t.args[1] = method
	t.args[2] = n
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_hit_unit_task :: proc(st: ^Init_State, slot: int, id, method, n: i32) {
	t := Task_State{kind = i32(Task_Index.Hit_Unit)}
	t.args[0] = id
	t.args[1] = method
	t.args[2] = n
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_capture_task :: proc(st: ^Init_State, slot: int, id, method, n: i32) {
	t := Task_State{kind = i32(Task_Index.Capture)}
	t.args[0] = id
	t.args[1] = method
	t.args[2] = n
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_capture_task :: proc(st: ^Init_State, slot: int, id, method, n: i32) {
	t := Task_State{kind = i32(Task_Index.Capture)}
	t.args[0] = id
	t.args[1] = method
	t.args[2] = n
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_move_dir_task :: proc(st: ^Init_State, slot: int, dir, n: i32) {
	t := Task_State{kind = i32(Task_Index.Move_Dir)}
	t.args[0] = dir
	t.args[1] = n
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_move_dir_task :: proc(st: ^Init_State, slot: int, dir, n: i32) {
	t := Task_State{kind = i32(Task_Index.Move_Dir)}
	t.args[0] = dir
	t.args[1] = n
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_occupy_task :: proc(st: ^Init_State, slot, transport_slot: int) {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return }
	t := Task_State{kind = i32(Task_Index.Occupy)}
	t.args[0] = st.units[transport_slot].id
	t.args[1] = MV_EITHERWAY
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_occupy_task :: proc(st: ^Init_State, slot, transport_slot: int) {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return }
	t := Task_State{kind = i32(Task_Index.Occupy)}
	t.args[0] = st.units[transport_slot].id
	t.args[1] = MV_EITHERWAY
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_push_pickup_task :: proc(st: ^Init_State, slot, occ_slot: int) {
	if slot < 0 || slot >= len(st.units) || occ_slot < 0 || occ_slot >= len(st.units) { return }
	t := Task_State{kind = i32(Task_Index.Pickup)}
	t.args[0] = st.units[occ_slot].id
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_push_build_task :: proc(st: ^Init_State, slot: int, id, cp: i32) {
	t := Task_State{kind = i32(Task_Index.Build)}
	t.args[0] = id
	t.args[1] = cp
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_build_task :: proc(st: ^Init_State, slot: int, id, cp: i32) {
	t := Task_State{kind = i32(Task_Index.Build)}
	t.args[0] = id
	t.args[1] = cp
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_set_construct_task :: proc(st: ^Init_State, slot: int, u: int, run, transid, x, y: i32) {
	t := Task_State{kind = i32(Task_Index.Construct)}
	t.args[0] = i32(u)
	t.args[1] = run
	t.args[2] = transid
	t.args[3] = x
	t.args[4] = y
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_construct_task :: proc(st: ^Init_State, slot: int, u: int, run, transid, x, y: i32) {
	t := Task_State{kind = i32(Task_Index.Construct)}
	t.args[0] = i32(u)
	t.args[1] = run
	t.args[2] = transid
	t.args[3] = x
	t.args[4] = y
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_repair_task :: proc(st: ^Init_State, slot: int, id, hp: i32) {
	t := Task_State{kind = i32(Task_Index.Repair)}
	t.args[0] = id
	t.args[1] = hp
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_repair_task :: proc(st: ^Init_State, slot: int, id, hp: i32) {
	t := Task_State{kind = i32(Task_Index.Repair)}
	t.args[0] = id
	t.args[1] = hp
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_resupply_task :: proc(st: ^Init_State, slot: int, m: i32) {
	t := Task_State{kind = i32(Task_Index.Resupply)}
	t.args[0] = m
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_resupply_task :: proc(st: ^Init_State, slot: int, m: i32) {
	t := Task_State{kind = i32(Task_Index.Resupply)}
	t.args[0] = m
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_collect_task :: proc(st: ^Init_State, slot: int, m, x, y: i32) {
	t := Task_State{kind = i32(Task_Index.Collect)}
	t.args[0] = m
	t.args[1] = x
	t.args[2] = y
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_develop_task :: proc(st: ^Init_State, slot: int, u2, goal: i32) {
	t := Task_State{kind = i32(Task_Index.Develop)}
	t.args[0] = u2
	t.args[1] = goal
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_develop_task :: proc(st: ^Init_State, slot: int, u2, goal: i32) {
	t := Task_State{kind = i32(Task_Index.Develop)}
	t.args[0] = u2
	t.args[1] = goal
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_set_sentry_task :: proc(st: ^Init_State, slot: int, n: i32) {
	t := Task_State{kind = i32(Task_Index.Sentry)}
	t.args[0] = n
	ph_add_task(st, slot, CLEAR_AGENDA, t)
}

ai_push_sentry_task :: proc(st: ^Init_State, slot: int, n: i32) {
	t := Task_State{kind = i32(Task_Index.Sentry)}
	t.args[0] = n
	ph_add_task(st, slot, ADD_TO_AGENDA_AS_LIFO, t)
}

ai_clear_task_agenda :: proc(st: ^Init_State, slot: int) -> int {
	return ph_plan_clear_tasks(st, slot)
}

ai_clear_task_outcome :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	if st.units[slot].plan_present {
		st.units[slot].plan_last_task_outcome = i32(Task_Outcome.Unknown)
	}
}

ai_prep_change_type_action :: proc(st: ^Init_State, actor_slot, morpher_slot, u3: int) -> bool {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		morpher_slot < 0 || morpher_slot >= len(st.units) { return false }
	u := &st.units[actor_slot]
	if !u.act_present { return false }
	a := Action_State{kind = i32(Action_Index.Change_Type)}
	a.args[0] = i32(u3)
	a.actee = st.units[morpher_slot].id
	u.nextaction = a
	return true
}

// ---- Random helpers ----

ai_random_walk :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	dir := init_rng_random_dir(st)
	x1: i32 = 0
	y1: i32 = 0
	tries := 0
	for {
		ok := false
		x1, y1, ok = i_interior_point_in_dir(st, u.x, u.y, dir)
		if ok { break }
		tries += 1
		if tries > 500 { break }
		dir = init_rng_random_dir(st)
	}
	ai_set_move_to_task(st, slot, x1, y1, 0)
}

ai_random_point_near :: proc(st: ^Init_State, cx, cy, radius: i32) -> (i32, i32, bool) {
	return i_random_point_near_xy(st, cx, cy, radius)
}

// ---- Occupant task delegation ----

ai_do_for_occupants :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !ai_controlled(st, slot) { return false }
	if !i_u_mobile(st, int(u.utype)) { return false }
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		oc := &st.units[occ]
		if oc.plan_present {
			goal := oc.plan_maingoal
			if !ival_is_nil(goal) && ai_goal_type_index(goal) == int(AI_GOAL_VICINITY_HELD) &&
				i_distance(st, ai_goal_arg_i32(goal, 0), ai_goal_arg_i32(goal, 1), u.x, u.y) >
					ai_goal_arg_i32(goal, 2) {
				u = &st.units[slot]
				u.plan_type = PLAN_PASSIVE_INDEX
				ival_destroy(&u.plan_maingoal)
				u.plan_maingoal = ival_nil()
				ival_destroy(&u.plan_formation)
				u.plan_formation = ival_nil()
				w := ai_goal_arg_i32(goal, 2)
				ai_set_move_to_task(st, slot, ai_goal_arg_i32(goal, 0), ai_goal_arg_i32(goal, 1),
					max(w / 2, 1))
				return true
			}
			for t in oc.tasks {
				if t.kind == i32(Task_Index.Move_To) { continue }
				if t.kind == i32(Task_Index.Hit_Unit) {
					target := i_find_unit_by_id(st, t.args[0])
					if !i_hu_in_play(st, target) { continue }
					tr := &st.units[target]
					if (tr.x != u.x || tr.y != u.y) &&
						i_distance(st, tr.x, tr.y, u.x, u.y) > 1 {
						u = &st.units[slot]
						u.plan_type = PLAN_PASSIVE_INDEX
						ival_destroy(&u.plan_maingoal)
						u.plan_maingoal = ival_nil()
						ival_destroy(&u.plan_formation)
						u.plan_formation = ival_nil()
						ai_set_move_to_task(st, slot, tr.x, tr.y, 1)
						return true
					}
				}
			}
		}
		occ = next
	}
	return false
}

// ---- Resupply / rearm / repair ----

ai_low_on_supplies_one :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	ut := int(u.utype)
	doc := ai_unit_doctrine(st, slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if (itable_get(st, "base-consumption", ut, m) > 0 ||
			itable_get(st, "consumption-per-move", ut, m) > 0) &&
			itable_get(st, "unit-storage-x", ut, m) > 0 {
			lim := i64((doc.resupply_percent * itable_get(st, "unit-storage-x", ut, m)) / 100)
			if m < len(u.supply) && u.supply[m] <= lim { return m }
		}
	}
	return -1
}

ai_low_on_ammo_one :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	ut := int(u.utype)
	doc := ai_unit_doctrine(st, slot)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		stor := itable_get(st, "unit-storage-x", ut, m)
		if stor <= 0 { continue }
		trigger := (doc.rearm_percent * stor) / 100
		if ai_could_fire_at_any(st, ut) {
			cpf := itable_get(st, "consumption-per-fire", ut, m)
			cpa := itable_get(st, "consumption-per-attack", ut, m)
			if cpf > 0 || cpa > 0 {
				needed := cpf if cpf > 0 else cpa
				supp: i64 = 0
				if m < len(u.supply) { supp = u.supply[m] }
				if supp <= i64(max(needed, trigger)) { return m }
			}
			tf := itable_get(st, "material-to-fire", ut, m)
			if tf > 0 {
				supp: i64 = 0
				if m < len(u.supply) { supp = u.supply[m] }
				if supp <= i64(max(tf, trigger)) { return m }
			}
		}
		if ai_could_attack_any(st, ut) {
			cpa := itable_get(st, "consumption-per-attack", ut, m)
			if cpa > 0 {
				supp: i64 = 0
				if m < len(u.supply) { supp = u.supply[m] }
				if supp <= i64(max(cpa, trigger)) { return m }
			}
			ta := itable_get(st, "material-to-attack", ut, m)
			if ta > 0 {
				supp: i64 = 0
				if m < len(u.supply) { supp = u.supply[m] }
				if supp <= i64(max(ta, trigger)) { return m }
			}
		}
	}
	return -1
}

ai_resupply_ctx_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^Econ_Resupply_Ctx)(data)
	return econ_can_resupply_from_here(st, x, y, ctx)
}

ai_plan_resupply :: proc(st: ^Init_State, slot: int, m: int) -> bool {
	if slot < 0 || slot >= len(st.units) || m < 0 { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	x := u.x; y := u.y
	if action_check_valid(econ_check_extract_action(st, slot, slot, x, y, i32(m), 1)) {
		ai_set_resupply_task(st, slot, i32(m))
		outcome := ph_execute_task(st, slot)
		if outcome == .Failed {
			ai_clear_task_agenda(st, slot)
			ai_clear_task_outcome(st, slot)
			return false
		}
		return true
	}
	if !i_u_mobile(st, ut) { return false }
	range := econ_real_operating_range_best(st, slot)
	curtask := Task_State{}
	has_curtask := false
	if len(st.units[slot].tasks) > 0 {
		curtask = st.units[slot].tasks[0]
		has_curtask = true
	}
	ctx := Econ_Resupply_Ctx{
		unit_slot = slot,
		tmpm = m,
		lowm = make([dynamic]int, 1),
	}
	defer delete(ctx.lowm)
	ctx.lowm[0] = m
	outcome: Task_Outcome = .Unknown
	did := false
	// Historical plan.c tests can_survive_on_known(...) as a raw truthy
	// integer (not valid()), so non-OK result codes count as success here.
	survive_ok := econ_can_survive_on_known_ai(st, ut, int(u.side), x, y, nil) != 0
	if econ_can_resupply_from_here(st, x, y, &ctx) ||
		(survive_ok && econ_can_auto_resupply_self(st, slot, ctx.lowm[:])) {
		ai_set_resupply_task(st, slot, i32(m))
		outcome = ph_execute_task(st, slot)
		did = true
	} else if has_curtask && curtask.kind == i32(Task_Index.Move_To) &&
		econ_can_resupply_from_here(st, curtask.args[0], curtask.args[1], &ctx) {
		outcome = ph_execute_task(st, slot)
		did = true
	} else if has_curtask && curtask.kind == i32(Task_Index.Resupply) &&
		curtask.args[0] == i32(m) {
		outcome = ph_execute_task(st, slot)
		did = true
	} else {
		x1, y1, ok := econ_search_around(st, x, y, range, 1, ai_resupply_ctx_pred, &ctx)
		if ok {
			_ = x1; _ = y1
			ai_set_resupply_task(st, slot, i32(m))
			outcome = ph_execute_task(st, slot)
			did = true
		}
	}
	if !did { return false }
	if outcome == .Failed {
		ai_clear_task_agenda(st, slot)
		ai_clear_task_outcome(st, slot)
		return false
	}
	return true
}

ai_resupply_if_low :: proc(st: ^Init_State, slot: int) -> bool {
	m := ai_low_on_supplies_one(st, slot)
	if m >= 0 { return ai_plan_resupply(st, slot, m) }
	return false
}

ai_rearm_if_low :: proc(st: ^Init_State, slot: int) -> bool {
	m := ai_low_on_ammo_one(st, slot)
	if m >= 0 { return ai_plan_resupply(st, slot, m) }
	return false
}

ai_repair_if_damaged :: proc(st: ^Init_State, slot: int) -> bool {
	if !i_hu_in_play(st, slot) { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	doc := ai_unit_doctrine(st, slot)
	hpmax := ai_u_hp_max(st, ut)
	hpgoal := (hpmax * 100) / 100
	hpgoal = (hpmax * doc.repair_complete) / 100
	if u.hp >= (hpmax * doc.repair_percent) / 100 { return false }
	// Inspect tasks after optional leading move/occupy.
	idx := 0
	if len(u.tasks) > 0 {
		k := u.tasks[0].kind
		if k == i32(Task_Index.Move_To) || k == i32(Task_Index.Occupy) { idx = 1 }
	}
	has_task := idx < len(u.tasks)
	if has_task {
		t := u.tasks[idx]
		if t.kind == i32(Task_Index.Resupply) { return false }
		if t.kind == i32(Task_Index.Repair) && t.args[0] != u.id { return false }
	}
	need_set := true
	if has_task && u.tasks[idx].kind == i32(Task_Index.Repair) {
		// Already repairing self.
		need_set = false
	}
	if need_set {
		ai_set_repair_task(st, slot, u.id, hpgoal)
	}
	outcome := ph_execute_task(st, slot)
	return outcome != .Failed
}

// ---- Exploration / reachable unknown helpers ----

ai_probably_explorable :: proc(st: ^Init_State, side_slot: int, x, y: i32, u: int) -> bool {
	if i_terrain_view_val(st, side_slot, x, y) != 0 { return false }
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
		if !ok { continue }
		tv := i_terrain_view_val(st, side_slot, x1, y1)
		if tv == 0 { return true }
		t := int(tv - 1)
		if cm_could_be_on(st, u, t) && i_type_survives_in_terrain(st, u, t) {
			return true
		}
	}
	return false
}

ai_assign_explorer_to_theater :: proc(st: ^Init_State, side_slot: int, slot: int, th: ^AI_Theater) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	old := ai_unit_theater(st, slot)
	if old != nil {
		if ut < len(old.numassigned) { old.numassigned[ut] -= 1 }
		ai_set_unit_theater(st, slot, nil)
	}
	if th == nil { return }
	tries := th.size * 2
	found := false
	x: i32 = th.xmin
	y: i32 = th.ymin
	for tries > 0 {
		tries -= 1
		x = th.xmin
		y = th.ymin
		x += (init_rng_xrandom(st, th.xmax - th.xmin) +
			init_rng_xrandom(st, th.xmax - th.xmin)) / 2
		y += (init_rng_xrandom(st, th.ymax - th.ymin) +
			init_rng_xrandom(st, th.ymax - th.ymin)) / 2
		if i_in_area(st, x, y) && ai_theater_at(st, side_slot, x, y) == th &&
			i_terrain_view_val(st, side_slot, x, y) == 0 &&
			ai_probably_explorable(st, side_slot, x, y, ut) {
			found = true
			break
		}
	}
	// Historical checks !inside_area(x,y); note x,y may hold the last random
	// point even when not found. Preserve that behavior exactly.
	if !i_in_area(st, x, y) {
		for xx := th.xmin; xx <= th.xmax && !found; xx += 1 {
			for yy := th.ymin; yy <= th.ymax; yy += 1 {
				if i_in_area(st, xx, yy) && ai_theater_at(st, side_slot, xx, yy) == th &&
					i_terrain_view_val(st, side_slot, xx, yy) == 0 &&
					ai_probably_explorable(st, side_slot, xx, yy, ut) {
					x = xx; y = yy
					found = true
					break
				}
			}
		}
	}
	if !found { return }
	ai_set_unit_theater(st, slot, th)
	if ut < len(th.numassigned) { th.numassigned[ut] += 1 }
	w := i_isqrt(th.size) / 2
	g := ai_goal_make(st, side_slot, AI_GOAL_VICINITY_KNOWN, true, {x, y, w, w})
	ai_store_goal_main(st, slot, g)
}

Ai_Weight :: struct {
	weight: i32,
	id:     i32,
}

// Historical kernel/ai.c sorts weightelt arrays with qsort and compare_weights
// (descending weight). The pinned glibc qsort is a stable merge sort for these
// tiny arrays, so an explicit stable insertion sort preserves equal-weight
// order deterministically on every host platform.
ai_sort_weights_desc :: proc(weights: []Ai_Weight) {
	for i := 1; i < len(weights); i += 1 {
		j := i
		for j > 0 && weights[j - 1].weight < weights[j].weight {
			tmp := weights[j - 1]
			weights[j - 1] = weights[j]
			weights[j] = tmp
			j -= 1
		}
	}
}

ai_assign_to_exploration :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Exploratory))
	ai_set_unit_theater(st, slot, nil)
	weights := make([dynamic]Ai_Weight)
	defer delete(weights)
	for th in ai.theaters {
		if th.size > 0 && th.unexplored > 0 {
			weight := (100 * th.unexplored) / th.size
			dist := i_distance(st, u.x, u.y, th.x, th.y) - i_isqrt(th.size) / 2
			if dist < 0 { dist = 0 }
			weight /= max(i32(1), (4 * dist) / st.area.maxdim)
			if th == ai.homefront { weight *= 4 }
			weight = 10 * (weight / 10)
			append(&weights, Ai_Weight{weight = weight, id = th.id})
		}
	}
	th: ^AI_Theater = nil
	if len(weights) > 0 {
		ai_sort_weights_desc(weights[:])
		n := 0
		for n < len(weights) && weights[n].weight == weights[0].weight { n += 1 }
		pick := init_rng_xrandom(st, i32(n))
		if pick < 0 { pick = 0 }
		if int(pick) >= len(weights) { pick = i32(len(weights) - 1) }
		id := weights[pick].id
		if id >= 0 && int(id) < len(ai.theatertable) { th = ai.theatertable[id] }
	}
	ai_assign_explorer_to_theater(st, side_slot, slot, th)
}


ai_total_worth :: proc(st: ^Init_State, u: int) -> i32 {
	worth: i32 = 0
	for name in ([?]string{
		"zz-ow", "zz-sw", "zz-dw", "ai-explorer-worth", "ai-prod-enhancer-worth",
		"ai-base-worth", "zz-cw", "zz-csw", "zz-bcow", "zz-esw", "zz-osw", "zz-dsw",
	}) {
		worth += ai_uprop(st, u, name)
	}
	return worth
}

ai_assign_to_defense :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Defensive))
	th := ai_theater_at(st, side_slot, u.x, u.y)
	ai_set_unit_theater(st, slot, th)
	if th != nil {
		ut := int(u.utype)
		if ut < len(th.numassigned) { th.numassigned[ut] += 1 }
		g := ai_goal_make(st, side_slot, AI_GOAL_VICINITY_HELD, true, {
			th.x, th.y, (th.xmax - th.xmin) / 2, (th.ymax - th.ymin) / 2,
		})
		ai_store_goal_main(st, slot, g)
	}
}

ai_assign_to_improve :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	ut := st.units[slot].utype
	g := ai_goal_make(st, side_slot, AI_GOAL_COLONIZE, true, {ut})
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Improving))
	ai_store_goal_main(st, slot, g)
}

ai_collect_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^struct{slot: int, m: int})(data)
	_ = st; _ = x; _ = y; _ = ctx
	return false
}

ai_can_extract_or_load_at :: proc(st: ^Init_State, slot: int, x, y: i32, m_target: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	if !i_in_area(st, x, y) { return false }
	if int(u.side) >= 0 && i_terrain_view_val(st, int(u.side), x, y) == 0 { return false }
	nm := len(st.materials.rows)
	// can_extract_at
	for m := 0; m < nm; m += 1 {
		if itable_get(st, "acp-to-extract", ut, m) <= 0 { continue }
		if m == m_target {
			if i_material_cell_defined(st, m) && i_material_at(st, x, y, m) > 0 { return true }
			if init_globals_get_int(st, "no-indepside-ingame") != 0 {
				cur := i_stack_at(st, x, y)
				for cur >= 0 {
					next := int(st.units[cur].nexthere)
					uc := &st.units[cur]
					if i_hu_in_play(st, cur) && cm_is_indep_slot(st, int(uc.side)) &&
						m < len(uc.supply) && uc.supply[m] > 0 {
						return true
					}
					cur = next
				}
			}
		}
	}
	// can_load_at
	for m := 0; m < nm; m += 1 {
		if itable_get(st, "acp-to-load", ut, m) <= 0 || m != m_target { continue }
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			uc := &st.units[cur]
			if i_hu_in_play(st, cur) && uc.side == u.side &&
				econ_type_max_acp(st, int(uc.utype)) == 0 &&
				itable_get(st, "acp-to-unload", int(uc.utype), m) > 0 {
				return true
			}
			cur = next
		}
	}
	return false
}

ai_assign_to_collection :: proc(st: ^Init_State, side_slot: int, slot: int, m: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ctx := struct{slot: int, m: int}{slot, m}
	pred := proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
		c := (^struct{slot: int, m: int})(data)
		return ai_can_extract_or_load_at(st, c.slot, x, y, c.m)
	}
	x, y, _ := ai_search_around(st, u.x, u.y, 10, pred, &ctx)
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Improving))
	ai_set_collect_task(st, slot, i32(m), x, y)
}

ai_assign_to_offense :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	ut := int(u.utype)
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Offensive))
	if ai_go_after_victim(st, slot, ai_u_tactical_range(st, ut), true) { return }
	homefront := ai.homefront
	if homefront != nil && homefront.enemystrengthmin > 0 {
		ai_set_unit_theater(st, slot, homefront)
		sq := i_isqrt(homefront.size)
		g := ai_goal_make(st, side_slot, AI_GOAL_VICINITY_HELD, true, {
			homefront.x, homefront.y, sq, sq,
		})
		ai_store_goal_main(st, slot, g)
		return
	}
	th := ai_theater_at(st, side_slot, u.x, u.y)
	if th != nil && th.enemystrengthmin > 0 {
		ai_set_unit_theater(st, slot, th)
		w := (th.xmax - th.xmin) / 2
		h := (th.ymax - th.ymin) / 2
		ival_destroy(&u.plan_maingoal)
		u.plan_maingoal = ival_nil()
		ai_go_after_victim(st, slot, min(w, h), true)
		return
	}
	weights := make([dynamic]Ai_Weight)
	defer delete(weights)
	for t in ai.theaters {
		if t.enemystrengthmin > 0 || t.unexplored > 0 {
			weight := t.enemystrengthmax * 20
			if i_distance(st, u.x, u.y, t.x, t.y) > st.area.maxdim / 2 { weight /= 2 }
			weight += (10 * t.unexplored) / max(i32(1), t.size)
			append(&weights, Ai_Weight{weight = weight, id = t.id})
		}
	}
	if len(weights) > 0 {
		ai_sort_weights_desc(weights[:])
		id := weights[0].id
		if id >= 0 && int(id) < len(ai.theatertable) { th = ai.theatertable[id] } else { th = nil }
	} else {
		th = ai_theater_at(st, side_slot, u.x, u.y)
	}
	ai_set_unit_theater(st, slot, th)
	if th != nil {
		if ut < len(th.numassigned) { th.numassigned[ut] += 1 }
		w := (th.xmax - th.xmin) / 2
		h := (th.ymax - th.ymin) / 2
		ival_destroy(&u.plan_maingoal)
		u.plan_maingoal = ival_nil()
		ai_set_move_to_task(st, slot, th.x, th.y, min(w, h))
	}
}

ai_assign_to_offense_support :: proc(st: ^Init_State, slot: int) {
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Offensive))
}

ai_assign_to_defense_support :: proc(st: ^Init_State, slot: int) {
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Defensive))
}

ai_assign_to_explorer_construction :: proc(st: ^Init_State, slot: int) {
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Exploratory))
}

// ---- Operational roles (minimal historical subset) ----

ai_find_oprole :: proc(ai: ^AI_State, id: i32) -> ^AI_OpRole {
	if ai == nil { return nil }
	for &r in ai.oproles {
		if r.id == id { return &r }
	}
	return nil
}

ai_acquire_oprole :: proc(ai: ^AI_State, id: i32, typ: i32) -> ^AI_OpRole {
	if ai == nil { return nil }
	// Historical acquire_oprole always allocates a new node and inserts it
	// into the side's oprole list sorted ascending by unit id.
	idx := len(ai.oproles)
	for i := 0; i < len(ai.oproles); i += 1 {
		if ai.oproles[i].id > id { idx = i; break }
	}
	append(&ai.oproles, AI_OpRole{id = id, type = typ})
	if idx < len(ai.oproles) - 1 {
		for i := len(ai.oproles) - 1; i > idx; i -= 1 {
			ai.oproles[i] = ai.oproles[i - 1]
		}
		ai.oproles[idx] = AI_OpRole{id = id, type = typ}
	}
	return &ai.oproles[idx]
}

ai_release_oprole :: proc(ai: ^AI_State, r: ^AI_OpRole) {
	if ai == nil || r == nil { return }
	id := r.id
	for i := 0; i < len(ai.oproles); i += 1 {
		if &ai.oproles[i] == r || ai.oproles[i].id == id {
			ordered_remove(&ai.oproles, i)
			return
		}
	}
}

ai_can_attack_any :: proc(st: ^Init_State, actor_slot, attacker_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	for u3 := 0; u3 < nu; u3 += 1 {
		if ai_can_attack(st, actor_slot, attacker_slot, u3) == RESULT_OK { return RESULT_OK }
	}
	return RESULT_CANNOT_DO
}

ai_can_fire_at_any_ai :: proc(st: ^Init_State, actor_slot, firer_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	for u3 := 0; u3 < nu; u3 += 1 {
		if ai_can_fire_at(st, actor_slot, firer_slot, u3) == RESULT_OK { return RESULT_OK }
	}
	return RESULT_CANNOT_DO
}

// ---- Plan handlers ----

ai_plan_resupply_or_repair :: proc(st: ^Init_State, slot: int) -> bool {
	if ai_resupply_if_low(st, slot) { return true }
	if ai_rearm_if_low(st, slot) { return true }
	if ai_repair_if_damaged(st, slot) { return true }
	return false
}

ai_plan_passive_ai :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	if ai_plan_resupply_or_repair(st, slot) { return }
	ai_do_for_occupants(st, slot)
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	ph_force_replan(st, slot)
}

ai_plan_offense :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	if ai_plan_resupply_or_repair(st, slot) { return }
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	u = &st.units[slot]
	plan_goal := u.plan_maingoal
	if !ival_is_nil(plan_goal) && i_u_mobile(st, ut) {
		idx := ai_goal_type_index(plan_goal)
		switch idx {
		case 3: // CELL_OCCUPIED
			x := ai_goal_arg_i32(plan_goal, 0)
			y := ai_goal_arg_i32(plan_goal, 1)
			range := ai_u_tactical_range(st, ut)
			if !ai_go_after_victim(st, slot, range, false) {
				if u.x != x || u.y != y {
					ai_set_move_to_task(st, slot, x, y, 0)
				} else {
					u = &st.units[slot]
					ival_destroy(&u.plan_maingoal)
					u.plan_maingoal = ival_nil()
				}
			}
		case 4: // UNIT_OCCUPIED
			unit2_slot := i_find_unit_by_id(st, ai_goal_arg_i32(plan_goal, 0))
			range := ai_u_tactical_range(st, ut)
			if !ai_go_after_victim(st, slot, range, false) {
				if i_hu_in_play(st, unit2_slot) && int(u.transport_id) != unit2_slot {
					ai_set_occupy_task(st, slot, unit2_slot)
				} else {
					u = &st.units[slot]
					ival_destroy(&u.plan_maingoal)
					u.plan_maingoal = ival_nil()
				}
			}
		case 6: // VICINITY_HELD
			x := ai_goal_arg_i32(plan_goal, 0)
			y := ai_goal_arg_i32(plan_goal, 1)
			w := ai_goal_arg_i32(plan_goal, 2)
			h := ai_goal_arg_i32(plan_goal, 3)
			if i_distance(st, x, y, u.x, u.y) > max(w, h) {
				x1, y1, ok := ai_random_point_near(st, x, y, w / 2)
				if ok { x = x1; y = y1 }
				ai_set_move_to_task(st, slot, x, y, max(w, h) / 2)
			} else {
				range := min(ai_u_tactical_range(st, ut), max(w, h))
				if i_u_mobile(st, ut) && ai_do_for_occupants(st, slot) {
				} else if ai_go_after_victim(st, slot, range, false) {
				} else {
					ai_random_walk(st, slot)
				}
			}
		}
	} else if i_u_mobile(st, ut) {
		range := ai_u_tactical_range(st, ut)
		if ai_do_for_occupants(st, slot) {
		} else if ai_go_after_victim(st, slot, range, false) {
		} else {
			if i_u_mobile(st, ut) && init_rng_probability(st, 50) &&
				((ai_uprop(st, ut, "zz-dw") > 0) || (ai_uprop(st, ut, "ai-explorer-worth") > 0)) {
				ph_force_replan(st, slot)
			} else {
				ph_set_unit_reserve(st, slot, true, false)
			}
			return
		}
	} else if ai_go_after_victim(st, slot, ai_u_tactical_range(st, ut), false) {
	}
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
	} else {
		if init_rng_probability(st, 20) {
			ph_force_replan(st, slot)
		} else {
			ph_set_unit_reserve(st, slot, true, false)
		}
	}
}

ai_plan_defense :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	if ai_plan_resupply_or_repair(st, slot) { return }
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	u = &st.units[slot]
	if i_u_mobile(st, ut) && ai_do_for_occupants(st, slot) {
		if len(st.units[slot].tasks) > 0 {
			_ = ph_execute_task(st, slot)
			return
		}
	}
	u = &st.units[slot]
	plan_goal := u.plan_maingoal
	if !ival_is_nil(plan_goal) {
		idx := ai_goal_type_index(plan_goal)
		switch idx {
		case 4: // UNIT_OCCUPIED
			unit2_slot := i_find_unit_by_id(st, ai_goal_arg_i32(plan_goal, 0))
			if i_hu_in_play(st, unit2_slot) && int(u.transport_id) != unit2_slot {
				ai_set_occupy_task(st, slot, unit2_slot)
			} else if int(u.transport_id) == unit2_slot && ai_go_after_victim(st, slot, 1, false) {
			} else {
				u = &st.units[slot]
				ival_destroy(&u.plan_maingoal)
				u.plan_maingoal = ival_nil()
			}
		case 3: // CELL_OCCUPIED
			x := ai_goal_arg_i32(plan_goal, 0)
			y := ai_goal_arg_i32(plan_goal, 1)
			if u.x != x || u.y != y {
				ai_set_move_to_task(st, slot, x, y, 0)
			} else if u.x == x && u.y == y &&
				ai_go_after_victim(st, slot, ai_u_tactical_range(st, ut), false) {
			} else {
				u = &st.units[slot]
				ival_destroy(&u.plan_maingoal)
				u.plan_maingoal = ival_nil()
			}
		case 6: // VICINITY_HELD
			x := ai_goal_arg_i32(plan_goal, 0)
			y := ai_goal_arg_i32(plan_goal, 1)
			w := ai_goal_arg_i32(plan_goal, 2)
			h := ai_goal_arg_i32(plan_goal, 3)
			if i_distance(st, x, y, u.x, u.y) > max(w, h) {
				x1, y1, ok := ai_random_point_near(st, x, y, w / 2)
				if ok { x = x1; y = y1 }
				ai_set_move_to_task(st, slot, x, y, max(w, h) / 2)
				tr := int(u.transport_id)
				if tr >= 0 && tr < len(st.units) && i_u_mobile(st, int(st.units[tr].utype)) &&
					st.units[tr].plan_present {
					ai_set_move_to_task(st, tr, x, y, max(w, h) / 2)
				}
			} else {
				range := min(ai_u_tactical_range(st, ut), max(w, h))
				if init_rng_probability(st, 50) { range *= 2 }
				if ai_do_for_occupants(st, slot) {
				} else if ai_go_after_victim(st, slot, range, false) {
				} else {
					ph_set_unit_reserve(st, slot, true, false)
				}
			}
		}
		return
	}
	if ai_can_attack_any(st, slot, slot) == RESULT_OK ||
		ai_can_fire_at_any_ai(st, slot, slot) == RESULT_OK ||
		ai_could_capture_any(st, ut) {
		if ai_go_after_victim(st, slot, ai_u_tactical_range(st, ut), false) {
			_ = ph_execute_task(st, slot)
			return
		}
		if i_u_mobile(st, ut) && init_rng_probability(st, 10) {
			x1, y1, ok := ai_random_point_near(st, u.x, u.y, econ_type_max_acp(st, ut))
			if ok {
				ai_set_move_to_task(st, slot, x1, y1, 0)
				_ = ph_execute_task(st, slot)
				return
			}
		} else {
			if i_u_mobile(st, ut) && init_rng_probability(st, 50) &&
				((ai_uprop(st, ut, "zz-ow") > 0) || (ai_uprop(st, ut, "zz-sw") > 0) ||
				 (ai_uprop(st, ut, "ai-explorer-worth") > 0)) {
				ph_force_replan(st, slot)
			} else {
				ph_set_unit_reserve(st, slot, true, false)
			}
			return
		}
	} else {
		if i_hu_in_play(st, slot) && ai_side_has_ai(st, int(st.units[slot].side)) {
			ai_acquire_oprole(ai_side_ai(st, int(st.units[slot].side)), st.units[slot].id, AI_OR_CONSTRUCTOR)
		}
	}
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
	} else {
		if init_rng_probability(st, 20) {
			ph_force_replan(st, slot)
		} else {
			ph_set_unit_reserve(st, slot, true, false)
		}
	}
}

ai_reachable_unknown_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^struct{side_slot: int, ut: int})(data)
	if !i_in_area(st, x, y) { return false }
	if i_terrain_view_val(st, ctx.side_slot, x, y) == 0 {
		// adj_known_ok_terrain
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
			if !ok { continue }
			if i_terrain_view_val(st, ctx.side_slot, x1, y1) == 0 { continue }
			t := int(i_terrain_at(st, x1, y1))
			if !econ_terrain_always_impassable(st, ctx.ut, t) { return true }
		}
	}
	return false
}

ai_explore_reachable_cell :: proc(st: ^Init_State, slot: int, range: i32) -> bool {
	if ai_g_see_all(st) || init_globals_get_int(st, "terrain-seen") != 0 { return false }
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	ctx := struct{side_slot: int, ut: int}{int(u.side), int(u.utype)}
	x, y, ok := ai_search_around(st, u.x, u.y, range, ai_reachable_unknown_pred, &ctx)
	if ok {
		ai_set_move_to_task(st, slot, x, y, 1)
		return true
	}
	return false
}

ai_plan_exploration :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	if ai_g_see_all(st) {
		ph_force_replan(st, slot)
		return
	}
	if ai_plan_resupply_or_repair(st, slot) { return }
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	if ai_do_for_occupants(st, slot) {
		if len(st.units[slot].tasks) > 0 {
			_ = ph_execute_task(st, slot)
			return
		}
	}
	u = &st.units[slot]
	plan_goal := u.plan_maingoal
	if !ival_is_nil(plan_goal) {
		idx := ai_goal_type_index(plan_goal)
		switch idx {
		case 4:
			unit2_slot := i_find_unit_by_id(st, ai_goal_arg_i32(plan_goal, 0))
			if i_hu_in_play(st, unit2_slot) && int(u.transport_id) != unit2_slot {
				ai_set_occupy_task(st, slot, unit2_slot)
			} else {
				u = &st.units[slot]
				ival_destroy(&u.plan_maingoal)
				u.plan_maingoal = ival_nil()
			}
		case 3:
			x := ai_goal_arg_i32(plan_goal, 0)
			y := ai_goal_arg_i32(plan_goal, 1)
			if u.x != x || u.y != y {
				ai_set_move_to_task(st, slot, x, y, 0)
			} else {
				u = &st.units[slot]
				ival_destroy(&u.plan_maingoal)
				u.plan_maingoal = ival_nil()
			}
		case 1, 6:
			if i_u_mobile(st, ut) {
				x := ai_goal_arg_i32(plan_goal, 0)
				y := ai_goal_arg_i32(plan_goal, 1)
				w := ai_goal_arg_i32(plan_goal, 2)
				h := ai_goal_arg_i32(plan_goal, 3)
				if i_distance(st, x, y, u.x, u.y) > max(w, h) {
					x1, y1, ok := ai_random_point_near(st, x, y, max(w, h) / 2)
					if ok { x = x1; y = y1 }
					ai_set_move_to_task(st, slot, x, y, max(w, h) / 2)
				} else {
					if !ai_explore_reachable_cell(st, slot, max(w, h) + 2) {
						if init_rng_flip_coin(st) {
							u = &st.units[slot]
							ival_destroy(&u.plan_maingoal)
							u.plan_maingoal = ival_nil()
						}
						ai_random_walk(st, slot)
					}
				}
			} else {
				ai_random_walk(st, slot)
			}
		}
	} else {
		if i_u_mobile(st, ut) {
			range := st.area.maxdim / 2
			if !ai_explore_reachable_cell(st, slot, range) {
				ai_random_walk(st, slot)
			}
		} else {
			ai_random_walk(st, slot)
		}
	}
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
	} else {
		if init_rng_probability(st, 20) {
			ph_force_replan(st, slot)
		} else {
			ph_set_unit_reserve(st, slot, true, false)
		}
	}
}

ai_plan_improve :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	side_slot := int(u.side)
	if ai_plan_resupply_or_repair(st, slot) { return }
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
		return
	}
	nu := len(st.units_def.rows)
	p_uimprove := make([]i32, nu)
	defer delete(p_uimprove)
	if ai_could_change_type(st, ut) {
		uval := max(0, ai_total_worth(st, ut))
		for u2 := 0; u2 < nu; u2 += 1 {
			p_uimprove[u2] = 0
			if econ_can_change_type_to_type(st, ut, u2, side_slot) != RESULT_OK { continue }
			w := ai_total_worth(st, u2)
			p_uimprove[u2] = max(0, w)
		}
		for u2 := 0; u2 < nu; u2 += 1 {
			if uval >= p_uimprove[u2] { p_uimprove[u2] = 0 }
		}
		totchance: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 { totchance += p_uimprove[u2] }
		if totchance > 0 {
			luckynum := init_rng_xrandom(st, totchance)
			chosen := -1
			totchance = 0
			for u2 := 0; u2 < nu; u2 += 1 {
				totchance += p_uimprove[u2]
				if luckynum < totchance { chosen = u2; break }
			}
			if chosen >= 0 && ai_can_change_type_to(st, slot, slot, chosen) == RESULT_OK {
				if ai_prep_change_type_action(st, slot, slot, chosen) { return }
			}
		}
	} else if ai_can_construct_any(st, slot, slot) == RESULT_OK {
		totchance: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			p_uimprove[u2] = 0
			if !ai_could_be_occupant_of(st, u2, ut) { continue }
			if ai_can_construct(st, slot, slot, u2) != RESULT_OK { continue }
			if ai_uprop(st, u2, "ai-prod-enhancer-worth") > 0 {
				p_uimprove[u2] += ai_uprop(st, u2, "ai-prod-enhancer-worth")
			}
			totchance += p_uimprove[u2]
		}
		if totchance > 0 {
			luckynum := init_rng_xrandom(st, totchance)
			chosen := -1
			totchance = 0
			for u2 := 0; u2 < nu; u2 += 1 {
				totchance += p_uimprove[u2]
				if luckynum < totchance { chosen = u2; break }
			}
			if chosen >= 0 {
				transport_slot := -1
				ux := st.units[slot].x
				uy := st.units[slot].y
				vslot := ai_mu_query_at(st, ux, uy)
				for vslot >= 0 {
					transport_slot = ai_choose_transport_to_construct_in(st, side_slot, chosen, vslot, false)
					if transport_slot >= 0 { break }
					vslot = ai_mu_next_top(st, vslot)
				}
				if transport_slot >= 0 {
					ai_set_construct_task(st, slot, chosen, 1, st.units[transport_slot].id, -1, -1)
				} else {
					ux = st.units[slot].x
					uy = st.units[slot].y
					if econ_can_survive_on_known_ai(st, chosen, side_slot, ux, uy, nil) != RESULT_OK {
						if init_rng_probability(st, 20) {
							ph_force_replan(st, slot)
						} else {
							ph_set_unit_reserve(st, slot, true, false)
						}
						return
					}
					ai_set_construct_task(st, slot, chosen, 1, -1, ux, uy)
				}
			}
		}
	} else {
		if init_rng_probability(st, 20) {
			ph_force_replan(st, slot)
		} else {
			ph_set_unit_reserve(st, slot, true, false)
		}
	}
	if len(st.units[slot].tasks) > 0 {
		_ = ph_execute_task(st, slot)
	}
}

ai_can_be_in_view :: proc(st: ^Init_State, u2: int, side_slot: int, vslot: int) -> i32 {
	if vslot < 0 || vslot >= len(st.units) { return RESULT_CANNOT_DO }
	v := &st.units[vslot]
	if !v.mu_alloc { return RESULT_CANNOT_DO }
	u := int(v.mu_utype)
	vside := init_side_index_by_id(st, v.mu_siden)
	if !i_trusted_side(st, side_slot, vside) { return RESULT_CANNOT_DO }
	if !v.mu_complete {
		if itable_get(st, "can-occupy-incomplete", u2, u) == 0 {
			return RESULT_MOVE_DEST_FULL
		}
	}
	nu := len(st.units_def.rows)
	capx := make([]i32, nu); defer delete(capx)
	for u3 := 0; u3 < nu; u3 += 1 { capx[u3] = i_uu_capacity_x(st, u, u3) }
	sztot: i32 = 0
	numoccs: i32 = 0
	numsame: i32 = 0
	ucap := i_u_capacity(st, u)
	ov := int(v.mu_occupant)
	for ov >= 0 && ov < len(st.units) && st.units[ov].mu_alloc {
		u3 := int(st.units[ov].mu_utype)
		numoccs += 1
		if capx[u3] > 0 {
			capx[u3] -= 1
		} else {
			sztot += i_uu_size(st, u3, u)
			if sztot >= ucap { return RESULT_MOVE_DEST_FULL }
			if u3 == u2 { numsame += 1 }
		}
		ov = int(st.units[ov].mu_nexthere)
	}
	otmax := ai_uprop(st, u, "occupant-total-max")
	if otmax >= 0 && numoccs >= otmax { return RESULT_MOVE_DEST_FULL }
	omax := i_uu_occ_max(st, u, u2)
	if omax >= 0 && numsame >= omax { return RESULT_MOVE_DEST_FULL }
	sztot += i_uu_size(st, u2, u)
	if capx[u2] == 0 && sztot > ucap { return RESULT_MOVE_DEST_FULL }
	return RESULT_OK
}

ai_choose_transport_to_construct_in :: proc(st: ^Init_State, side_slot: int, u2, view_slot: int, upchain: bool = false) -> int {
	// Exact port of kernel/aioprt.cc choose_transport_to_construct_in using
	// the historical master uview cache.
	if view_slot < 0 || view_slot >= len(st.units) { return -1 }
	v := &st.units[view_slot]
	if !v.mu_alloc { return -1 }
	if upchain {
		upbest := -1
		tr := v.mu_transport
		for tr >= 0 && tr < len(st.units) && st.units[tr].mu_alloc {
			tv := &st.units[tr]
			oside := init_side_index_by_id(st, tv.mu_siden)
			if !ai_enemy_side(st, side_slot, oside) &&
				ai_can_be_in_view(st, u2, side_slot, tr) == RESULT_OK {
				upbest = tr
			}
			tr = tv.mu_transport
		}
		if upbest >= 0 { return upbest }
	}
	vside := init_side_index_by_id(st, v.mu_siden)
	if ai_enemy_side(st, side_slot, vside) { return -1 }
	ov := v.mu_occupant
	for ov >= 0 && ov < len(st.units) && st.units[ov].mu_alloc {
		ovu := &st.units[ov]
		ovside := init_side_index_by_id(st, ovu.mu_siden)
		if ai_enemy_side(st, side_slot, ovside) {
			ov = ovu.mu_nexthere
			continue
		}
		if i_u_mobile(st, int(ovu.mu_utype)) {
			ov = ovu.mu_nexthere
			continue
		}
		if ovu.mu_occupant >= 0 {
			// Historical recursion ignores the returned transport.
			_ = ai_choose_transport_to_construct_in(st, side_slot, u2, ov, false)
		}
		if ai_can_be_in_view(st, u2, side_slot, ov) != RESULT_OK {
			ov = ovu.mu_nexthere
			continue
		}
		return ov
	}
	if ai_can_be_in_view(st, u2, side_slot, view_slot) == RESULT_OK {
		return view_slot
	}
	return -1
}

// ---- Construction/repair operational roles (kernel/aioprt.cc, aitact.cc) ----

ai_suitable_port :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	need := i32(ai_uprop(st, ut, "minimal-sea-for-docks"))
	lc := i_landsea_regions_cached(st)
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
		if !ok { continue }
		if i_t_liquid(st, int(i_terrain_at(st, x1, y1))) == 0 { continue }
		ci := i_cell_index(st, x1, y1)
		if ci >= 0 && ci < len(lc.cells) {
			ri := lc.cells[ci]
			if ri >= 0 && int(ri) < len(lc.regions) && lc.regions[ri].size >= need {
				return true
			}
		}
	}
	return false
}

ai_cp_per_turn_est :: proc(st: ^Init_State, slot: int, u2: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	unit := &st.units[slot]
	u := int(unit.utype)
	side_slot := int(unit.side)
	cppb := itable_get(st, "cp-per-build", u, u2)
	if cppb <= 0 { return 0 }
	builds: i32 = 0x7fffffff
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		coperb := itable_get(st, "consumption-per-cp", u2, m) * cppb +
			itable_get(st, "consumption-per-built", u2, m) +
			itable_get(st, "consumption-per-build", u, m)
		if coperb == 0 { continue }
		if ph_could_take_from_treasury(st, u, side_slot, m) {
			treas: i64 = 0
			if side_slot >= 0 && side_slot < len(st.sides) && m < len(st.sides[side_slot].treasury) {
				treas = st.sides[side_slot].treasury[m]
			}
			q := i32(treas / i64(coperb))
			if q < builds { builds = q }
		} else {
			supp: i64 = 0
			if m < len(unit.supply) { supp = unit.supply[m] }
			q := i32(supp / i64(coperb))
			if q < builds { builds = q }
		}
	}
	acppb := itable_get(st, "acp-to-build", u, u2)
	if !cm_acp_indep(st, u) && acppb > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acppb
		if q < builds { builds = q }
	}
	return builds * cppb
}

ai_tp_per_turn_est :: proc(st: ^Init_State, slot: int, u2: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	unit := &st.units[slot]
	u := int(unit.utype)
	side_slot := int(unit.side)
	tpt := itable_get(st, "tp-per-toolup", u, u2)
	if tpt <= 0 { return 0 }
	toolups: i32 = 0x7fffffff
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		copert := itable_get(st, "consumption-per-tp", u2, m) * tpt +
			itable_get(st, "consumption-per-tooledup", u2, m) +
			itable_get(st, "consumption-per-toolup", u, m)
		if copert == 0 { continue }
		if ph_could_take_from_treasury(st, u, side_slot, m) {
			treas: i64 = 0
			if side_slot >= 0 && side_slot < len(st.sides) && m < len(st.sides[side_slot].treasury) {
				treas = st.sides[side_slot].treasury[m]
			}
			q := i32(treas / i64(copert))
			if q < toolups { toolups = q }
		} else {
			supp: i64 = 0
			if m < len(unit.supply) { supp = unit.supply[m] }
			q := i32(supp / i64(copert))
			if q < toolups { toolups = q }
		}
	}
	acpt := itable_get(st, "acp-to-toolup", u, u2)
	if !cm_acp_indep(st, u) && acpt > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acpt
		if q < toolups { toolups = q }
	}
	return toolups * tpt
}

ai_cp_gained_per_turn_est :: proc(st: ^Init_State, slot: int, side_slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	unit := &st.units[slot]
	side := side_slot
	if side < 0 { side = int(unit.side) }
	if ai_enemy_side(st, side, int(unit.side)) { return 0 }
	id := unit.id
	u := int(unit.utype)
	crate: i32 = 0
	if unit.cp > i32(ai_uprop(st, u, "cp-to-self-build")) {
		crate += ai_uprop(st, u, "cp-per-self-build")
	}
	if side < len(st.side_lists) {
		for s32 in st.side_lists[side] {
			slot2 := int(s32)
			if slot2 < 0 || slot2 >= len(st.units) || slot2 == slot { continue }
			u2 := &st.units[slot2]
			if !ph_is_active(st, slot2) { continue }
			if !u2.plan_present || len(u2.tasks) == 0 { continue }
			t := u2.tasks[0]
			if t.kind == i32(Task_Index.Build) &&
				(id == u2.creation_id || id == t.args[1]) {
				crate += ai_cp_per_turn_est(st, slot2, u)
			}
		}
	}
	return crate
}

ai_hp_gained_per_turn_est :: proc(st: ^Init_State, slot: int, side_slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	unit := &st.units[slot]
	side := side_slot
	if side < 0 { side = int(unit.side) }
	if ai_enemy_side(st, side, int(unit.side)) { return 0 }
	id := unit.id
	u := int(unit.utype)
	rrate: i32 = 0
	hprec := ai_uprop(st, u, "hp-recovery")
	if hprec > 0 && unit.hp >= i32(ai_uprop(st, u, "hp-to-recover")) {
		rrate += hprec / 100
		if (hprec % 100) > 49 { rrate += 1 }
	}
	if side < len(st.side_lists) {
		for s32 in st.side_lists[side] {
			slot2 := int(s32)
			if slot2 < 0 || slot2 >= len(st.units) { continue }
			u2 := &st.units[slot2]
			if !ph_is_active(st, slot2) { continue }
			if !u2.plan_present || len(u2.tasks) == 0 { continue }
			t := u2.tasks[0]
			if t.kind == i32(Task_Index.Repair) && id == t.args[0] {
				rrate += econ_hp_per_turn_est(st, slot2, u)
				continue
			}
			ut2 := int(u2.utype)
			dist := i_distance(st, u2.x, u2.y, unit.x, unit.y)
			if dist <= itable_get(st, "auto-repair-range", ut2, u) &&
				itable_get(st, "auto-repair", ut2, u) > 0 {
				rrate += itable_get(st, "auto-repair", ut2, u)
			}
		}
	}
	return rrate
}

ai_could_meet_size_goal :: proc(st: ^Init_State, u: int, x, y: i32) -> bool {
	if ai_uprop(st, u, "advanced") == 0 { return true }
	nm := len(st.materials.rows)
	mats := make([]i32, nm); defer delete(mats)
	reach := i32(ai_uprop(st, u, "reach"))
	x1 := x - reach
	for x1 <= x + reach {
		y1_start := max(y - reach, y - reach + x - x1)
		y1_end := min(y + reach, y + reach + x - x1)
		y1 := y1_start
		for y1 <= y1_end {
			if i_in_area(st, x1, y1) {
				for m := 0; m < nm; m += 1 {
					mats[m] += i32(i_production_at(st, x1, y1, m))
				}
			}
			y1 += 1
		}
		x1 += 1
	}
	szmax: i32 = 0x7fffffff
	for m := 0; m < nm; m += 1 {
		cons := itable_get(st, "unit-consumption-per-size", u, m)
		if cons > 0 {
			v := mats[m] / cons
			if v < szmax { szmax = v }
		}
	}
	if szmax < i32(ai_uprop(st, u, "ai-minimal-size-goal")) { return false }
	return true
}

ai_n_plan_to_construct_at :: proc(st: ^Init_State, side_slot: int, x, y: i32, utypes: []i32) -> i32 {
	if !i_in_area(st, x, y) { return 0 }
	n: i32 = 0
	for side2 := 0; side2 < len(st.sides); side2 += 1 {
		if side2 != side_slot && !ai_allied_side(st, side2, side_slot) { continue }
		if side2 >= len(st.side_lists) { continue }
		for s32 in st.side_lists[side2] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.plan_present || len(u.tasks) == 0 { continue }
			idx := 0
			if u.tasks[0].kind == i32(Task_Index.Move_To) || u.tasks[0].kind == i32(Task_Index.Occupy) {
				idx = 1
			}
			if idx >= len(u.tasks) { continue }
			t := u.tasks[idx]
			if t.kind != i32(Task_Index.Construct) { continue }
			if t.args[2] != -1 { continue }
			if t.args[3] == x && t.args[4] == y {
				if len(utypes) > 0 {
					u2 := int(t.args[0])
					if u2 < 0 || u2 >= len(utypes) || utypes[u2] == 0 { continue }
				}
				n += 1
			}
		}
	}
	return n
}

ai_resource_contention_with_any :: proc(st: ^Init_State, u: int, x, y: i32, side_slot: int) -> bool {
	nu := len(st.units_def.rows)
	advanced := make([]i32, nu); defer delete(advanced)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_uprop(st, u2, "advanced") != 0 { advanced[u2] = 1 }
	}
	u_is_adv := ai_uprop(st, u, "advanced") != 0
	for side2 := 0; side2 < len(st.sides); side2 += 1 {
		if side2 != side_slot && !ai_allied_side(st, side2, side_slot) { continue }
		if st.users_def && u_is_adv {
			reach := i32(ai_uprop(st, u, "reach"))
			x1 := x - reach
			for x1 <= x + reach {
				y1_start := max(y - reach, y - reach + x - x1)
				y1_end := min(y + reach, y + reach + x - x1)
				y1 := y1_start
				for y1 <= y1_end {
					if i_in_area(st, x1, y1) {
						if ai_n_plan_to_construct_at(st, side2, x1, y1, advanced) != 0 {
							return true
						}
						userid := i_user_at(st, x1, y1)
						if userid != 0 {
							uslot := i_find_unit_by_id(st, userid)
							if i_hu_in_play(st, uslot) && ai_allied_side(st, int(st.units[uslot].side), side_slot) {
								return true
							}
						}
					}
					y1 += 1
				}
				x1 += 1
			}
		}
		if side2 < len(st.side_lists) {
			for s32 in st.side_lists[side2] {
				slot2 := int(s32)
				if slot2 < 0 || slot2 >= len(st.units) { continue }
				u2 := &st.units[slot2]
				ut2 := int(u2.utype)
				dist := i_distance(st, x, y, u2.x, u2.y)
				if u_is_adv && ai_uprop(st, ut2, "advanced") != 0 {
					if dist < i32(init_globals_get_int(st, "ai-advanced-unit-separation")) {
						return true
					}
				}
			}
		}
	}
	return false
}

ai_choose_utype_to_construct :: proc(st: ^Init_State, side_slot: int, op_id: i32) -> (int, i32) {
	slot := i_find_unit_by_id(st, op_id)
	if slot < 0 || !i_hu_in_play(st, slot) { return -1, -1 }
	unit := &st.units[slot]
	u := int(unit.utype)
	nu := len(st.units_def.rows)
	uscores := make([]i32, nu); defer delete(uscores)
	for i := 0; i < nu; i += 1 { uscores[i] = -1 }
	uc := -1
	uscore: i32 = -1
	uscorestot: i32 = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		rslt := econ_can_create_common(st, slot, slot, u2, unit.x, unit.y, false, -1, nil)
		if rslt != RESULT_OK && rslt != RESULT_CONSTRUCT_NO_TOOLING { continue }
		if !i_u_mobile(st, u) &&
			ai_uprop(st, u2, "naval") != 0 && ai_uprop(st, u2, "air") == 0 &&
			!ai_suitable_port(st, slot) {
			continue
		}
		ttc: i32 = 0
		cp := i32(ai_uprop(st, u2, "cp")) - itable_get(st, "cp-on-creation", u, u2)
		if cp > 0 {
			cppt := ai_cp_per_turn_est(st, slot, u2)
			if cppt > 0 {
				ttc += cp / cppt
				if cp % cppt != 0 { ttc += 1 }
			}
		}
		tp := itable_get(st, "tp-max", u, u2)
		if u2 < len(unit.tooling) { tp -= unit.tooling[u2] }
		if tp > 0 {
			tppt := ai_tp_per_turn_est(st, slot, u2)
			if tppt > 0 {
				ttc += tp / tppt
				if tp % tppt != 0 { ttc += 1 }
			}
		}
		uscores[u2] = ai_total_worth(st, u2) / (ttc + 1)
		uscorestot += uscores[u2]
	}
	luckynum := init_rng_xrandom(st, uscorestot)
	uscorestot = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		if uscores[u2] < 0 { continue }
		uscorestot += uscores[u2]
		if luckynum < uscorestot {
			uc = u2
			uscore = uscores[u2]
			break
		}
	}
	_ = side_slot
	return uc, uscore
}

ai_choose_unit_to_build_upon :: proc(st: ^Init_State, side_slot: int, op_id: i32) -> (int, i32) {
	slot := i_find_unit_by_id(st, op_id)
	if slot < 0 || !i_hu_in_play(st, slot) { return -1, -1 }
	unit := &st.units[slot]
	u := int(unit.utype)
	unitc := -1
	scorebest: i32 = -1
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot2 := int(s32)
			if slot2 < 0 || slot2 >= len(st.units) || slot2 == slot { continue }
			u2p := &st.units[slot2]
			if !i_hu_in_play(st, slot2) { continue }
			if i_hu_completed(st, slot2) { continue }
			u2 := int(u2p.utype)
			mybrate := ai_cp_per_turn_est(st, slot, u2)
			if mybrate <= 0 { continue }
			if econ_can_build(st, slot, slot, slot2) != RESULT_OK { continue }
			dist := i_distance(st, unit.x, unit.y, u2p.x, u2p.y)
			mdist := dist - itable_get(st, "build-range", u, u2)
			if !i_u_mobile(st, u) && mdist > 0 { continue }
			cpreq := i32(ai_uprop(st, u2, "cp")) - u2p.cp
			eta: i32 = 0
			if i_u_mobile(st, u) {
				mp := ai_mp_per_turn_max(st, u)
				if mp != 0 { eta = mdist / mp }
			}
			brate := max(i32(0), ai_cp_gained_per_turn_est(st, slot2, side_slot))
			cpreq -= eta * brate
			if cpreq <= 0 { continue }
			brate += mybrate
			ttc := cpreq / brate
			if cpreq % brate != 0 { ttc += 1 }
			worth := ai_total_worth(st, u2)
			score := worth / ttc
			if score > scorebest {
				scorebest = score
				unitc = slot2
			}
		}
	}
	return unitc, scorebest
}

ai_choose_unit_to_repair :: proc(st: ^Init_State, side_slot: int, op_id: i32) -> (int, i32) {
	slot := i_find_unit_by_id(st, op_id)
	if slot < 0 || !i_hu_in_play(st, slot) { return -1, -1 }
	unit := &st.units[slot]
	u := int(unit.utype)
	unitr := -1
	scorebest: i32 = -1
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot2 := int(s32)
			if slot2 < 0 || slot2 >= len(st.units) || slot2 == slot { continue }
			u2p := &st.units[slot2]
			if !i_hu_in_play(st, slot2) { continue }
			if !i_hu_completed(st, slot2) { continue }
			u2 := int(u2p.utype)
			doc := ai_unit_doctrine(st, slot2)
			hpalarm := (i32(ai_uprop(st, u2, "hp-max")) * doc.repair_percent) / 100
			if u2p.hp > hpalarm { continue }
			myrrate := econ_hp_per_turn_est(st, slot, u2)
			if myrrate <= 0 { continue }
			if econ_can_repair(st, slot, slot, slot2) != RESULT_OK &&
				!ph_can_auto_repair(st, slot, slot2) {
				continue
			}
			dist := i_distance(st, unit.x, unit.y, u2p.x, u2p.y)
			rrange := max(itable_get(st, "repair-range", u, u2),
				itable_get(st, "auto-repair-range", u, u2))
			mdist := dist - rrange
			if !i_u_mobile(st, u) && mdist > 0 { continue }
			hpreq := (i32(ai_uprop(st, u2, "hp-max")) * doc.repair_complete) / 100 - u2p.hp
			eta: i32 = 0
			if i_u_mobile(st, u) {
				mp := ai_mp_per_turn_max(st, u)
				if mp != 0 { eta = mdist / mp }
			}
			rrate := max(i32(0), ai_hp_gained_per_turn_est(st, slot2, side_slot))
			hpreq -= eta * rrate
			if hpreq <= 0 { continue }
			rrate += myrrate
			ttc := hpreq / rrate
			if hpreq % rrate != 0 { ttc += 1 }
			worth := ai_total_worth(st, u2)
			score := worth / ttc
			if score > scorebest {
				scorebest = score
				unitr = slot2
			}
		}
	}
	return unitr, scorebest
}

ai_generate_construction_task :: proc(st: ^Init_State, slot: int, u2: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	unit := &st.units[slot]
	if !i_hu_in_play(st, slot) { return false }
	side_slot := int(unit.side)
	u := int(unit.utype)
	crange := min(itable_get(st, "create-range", u, u2), itable_get(st, "build-range", u, u2))
	range: i32 = -1
	sfx: i32 = -1
	sfy: i32 = -1
	if i_u_mobile(st, u) && crange >= 0 {
		th := ai_theater_at(st, side_slot, unit.x, unit.y)
		if th != nil {
			range = crange + (max(th.xmax - th.xmin, th.ymax - th.ymin) * 125) / 100
			sfx = th.x; sfy = th.y
		} else {
			range = crange + ai_u_tactical_range(st, int(unit.utype))
			sfx = unit.x; sfy = unit.y
		}
	} else {
		range = crange
		sfx = unit.x; sfy = unit.y
	}
	unit_view := ai_mu_query_from_unit(st, slot)
	transport_slot := ai_choose_transport_to_construct_in(st, side_slot, u2, unit_view, true)
	if transport_slot >= 0 {
		ai_set_construct_task(st, slot, u2, 1, st.units[transport_slot].id, -1, -1)
		return true
	}
	if range < 0 { return false }
	xbest: i32 = -1
	ybest: i32 = -1
	scorebest: i32 = -1
	tsptbest := -1
	dist: i32 = -1
	x1 := sfx - range
	for x1 <= sfx + range {
		y1_start := max(sfy - range, sfy - range + sfx - x1)
		y1_end := min(sfy + range, sfy + range + sfx - x1)
		y1 := y1_start
		for y1 <= y1_end {
			x := x1; y := y1
			y1 += 1
			if !i_in_area(st, x, y) { continue }
			transport_slot = -1
			vslot := ai_mu_query_at(st, x, y)
			for vslot >= 0 {
				transport_slot = ai_choose_transport_to_construct_in(st, side_slot, u2, vslot, false)
				if transport_slot >= 0 { break }
				vslot = ai_mu_next_top(st, vslot)
			}
			if transport_slot < 0 &&
				econ_can_survive_on_known_ai(st, u2, side_slot, x, y, nil) != RESULT_OK {
				continue
			}
			if ai_n_plan_to_construct_at(st, side_slot, x, y, nil) != 0 { continue }
			if ai_resource_contention_with_any(st, u2, x, y, side_slot) { continue }
			if ai_uprop(st, u2, "advanced") != 0 && !ai_could_meet_size_goal(st, u2, x, y) {
				continue
			}
			dist = i_distance(st, unit.x, unit.y, x, y)
			score := i_isqrt(range - (dist - crange))
			if score > scorebest || (score == scorebest && init_rng_flip_coin(st)) {
				scorebest = score
				tsptbest = transport_slot
				xbest = x; ybest = y
			}
		}
		x1 += 1
	}
	if tsptbest < 0 && !i_in_area(st, xbest, ybest) { return false }
	if tsptbest >= 0 {
		ai_set_construct_task(st, slot, u2, 1, st.units[tsptbest].id, -1, -1)
	} else {
		ai_set_construct_task(st, slot, u2, 1, -1, xbest, ybest)
	}
	if dist > crange {
		ai_push_move_to_task(st, slot, xbest, ybest, crange)
	}
	return true
}

ai_choose_construction_or_repair :: proc(st: ^Init_State, side_slot: int, op_id: i32) -> int {
	slot := i_find_unit_by_id(st, op_id)
	if slot < 0 || !i_hu_in_play(st, slot) { return -1 }
	unit := &st.units[slot]
	u := int(unit.utype)
	uc, uscore := ai_choose_utype_to_construct(st, side_slot, op_id)
	unitb, bscore := ai_choose_unit_to_build_upon(st, side_slot, op_id)
	if bscore < uscore { unitb = -1; bscore = -1 }
	unitr, rscore := ai_choose_unit_to_repair(st, side_slot, op_id)
	if rscore < uscore { unitr = -1; rscore = -1 }
	if uscore > bscore && uscore > rscore && uc >= 0 && ai_generate_construction_task(st, slot, uc) {
		return uc
	} else if bscore > rscore && unitb >= 0 {
		u2p := &st.units[unitb]
		uc = int(u2p.utype)
		dist := i_distance(st, unit.x, unit.y, u2p.x, u2p.y)
		ai_set_build_task(st, slot, u2p.id, i32(ai_uprop(st, uc, "cp")))
		if dist > 0 {
			br := itable_get(st, "build-range", u, uc)
			ai_push_move_to_task(st, slot, u2p.x, u2p.y, br if br > -1 else 0)
		}
		return uc
	} else if rscore >= 0 && unitr >= 0 {
		u2p := &st.units[unitr]
		uc = int(u2p.utype)
		doc := ai_unit_doctrine(st, unitr)
		dist := i_distance(st, unit.x, unit.y, u2p.x, u2p.y)
		ai_set_repair_task(st, slot, u2p.id,
			(i32(ai_uprop(st, uc, "hp-max")) * doc.repair_complete) / 100)
		rrange := max(itable_get(st, "repair-range", u, uc),
			itable_get(st, "auto-repair-range", u, uc))
		if rrange < 0 { rrange = 0 }
		if dist > 0 { ai_push_move_to_task(st, slot, u2p.x, u2p.y, rrange) }
		return uc
	}
	return -1
}

ORO_INVALID :: i32(0)
ORO_FAILED :: i32(1)
ORO_OK :: i32(2)
ORO_HANDLED_TACTICAL :: i32(3)

ai_handle_constructor_oprole :: proc(st: ^Init_State, side_slot: int, op_id: i32) -> i32 {
	slot := action_find_unit_alive(st, op_id)
	if slot < 0 || !i_hu_in_play(st, slot) { return ORO_FAILED }
	u := &st.units[slot]
	had_tasks := len(u.tasks) > 0
	if ai_handle_tactical_situation(st, slot) != 0 { return ORO_HANDLED_TACTICAL }
	if had_tasks { return ORO_OK }
	if ai_choose_construction_or_repair(st, side_slot, op_id) != -1 { return ORO_OK }
	return ORO_FAILED
}

ai_handle_oproles :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	// Snapshot order; historical for_all_oproles traverses sorted ids. A
	// release during traversal leaves the loop following the released node's
	// free-list link, so processing of remaining active oproles stops.
	ids := make([dynamic]i32); defer delete(ids)
	for r in ai.oproles { append(&ids, r.id) }
	for id in ids {
		r := ai_find_oprole(ai, id)
		if r == nil { continue }
		if r.type == AI_OR_NONE { continue }
		slot := action_find_unit_alive(st, id)
		if slot < 0 {
			ai_release_oprole(ai, r)
			break
		}
		oro: i32 = ORO_INVALID
		if r.type == AI_OR_CONSTRUCTOR {
			oro = ai_handle_constructor_oprole(st, side_slot, id)
		}
		r = ai_find_oprole(ai, id)
		if r == nil { break }
		r.execs_this_turn += 1
		if oro == ORO_FAILED || oro == ORO_INVALID {
			r.fails_this_turn += 1
			if r.fails_this_turn >= 10 &&
				r.fails_this_turn >= (r.execs_this_turn * 9) / 10 {
				if i_hu_in_play(st, slot) {
					ph_set_unit_reserve(st, slot, true, false)
				}
				ai_release_oprole(ai, r)
				break
			}
		}
	}
}

