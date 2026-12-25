package engine

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// M11 mplayer AI ported from kernel/mplayer.c, kernel/ai.c, kernel/aiutil.c,
// kernel/aiunit.cc, kernel/aiunit2.cc and kernel/world.c.  All RNG draws and
// state transitions preserve the historical ordering so decision traces and
// saved state remain deterministic and comparable with the C oracle.

AI_OR_NONE :: i32(0)
AI_OR_SHUTTLE :: i32(1)
AI_OR_CONSTRUCTOR :: i32(2)

AI_DIRNAMES := [6]string{"NE", "E", "SE", "SW", "W", "NW"}

// ---- Side/player/AI helpers ----

ai_slot_for_side_id :: proc(st: ^Init_State, id: i32) -> int {
	for s, i in st.sides {
		if s.id == id { return i }
	}
	return -1
}

ai_side_ai :: proc(st: ^Init_State, side_slot: int) -> ^AI_State {
	if side_slot < 0 || side_slot >= len(st.sides) { return nil }
	return st.sides[side_slot].ai
}

ai_side_has_ai :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	return st.sides[side_slot].ai != nil
}

ai_side_player :: proc(st: ^Init_State, side_slot: int) -> ^I_Player {
	if side_slot < 0 || side_slot >= len(st.sides) { return nil }
	s := &st.sides[side_slot]
	if !s.has_player || s.player_id < 0 { return nil }
	for &pl in st.players {
		if pl.id == s.player_id { return &pl }
	}
	return nil
}

ai_side_wants_ai :: proc(st: ^Init_State, side_slot: int) -> bool {
	pl := ai_side_player(st, side_slot)
	if pl == nil { return false }
	return len(pl.aitypename) > 0
}

ai_side_has_local_ai :: proc(st: ^Init_State, side_slot: int) -> bool {
	return ai_side_has_ai(st, side_slot)
}

// Historical kernel/ai.c set_side_ai.
ai_set_side_ai :: proc(st: ^Init_State, side_slot: int, aitype_in: string) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	pl := ai_side_player(st, side_slot)
	if pl == nil { return }
	aitype := aitype_in
	if aitype == "ai" { aitype = "mplayer" }
	if aitype == "none" { aitype = "" }
	if len(pl.aitypename) > 0 { delete(pl.aitypename) }
	pl.aitypename = strings.clone(aitype)
	if s.ai != nil {
		ai_state_destroy(s.ai)
		s.ai = nil
	}
	if len(aitype) > 0 {
		st.need_ai_for_new_side = true
		st.ai_need_init_turn = true
	}
	if st.gameinited {
		if side_slot < len(st.side_lists) {
			for s32 in st.side_lists[side_slot] {
				slot := int(s32)
				if i_hu_in_play(st, slot) && i_hu_completed(st, slot) {
					ph_force_replan(st, slot)
				}
			}
		}
	}
	st.ai_num_local_ais = -1
	title := m9_short_side_title(st, side_slot)
	if len(pl.aitypename) > 0 {
		msg := fmt.aprintf("AI %s is running %s.", pl.aitypename, title)
		m9_notify_all_sides(st, msg)
		delete(msg)
	} else {
		msg := fmt.aprintf("No AI is running %s.", title)
		m9_notify_all_sides(st, msg)
		delete(msg)
	}
	delete(title)
}

ai_side_has_units :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.side_lists) { return false }
	return len(st.side_lists[side_slot]) > 0
}

ai_controlled :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.plan_present || !u.plan_aicontrol { return false }
	return ai_side_has_ai(st, int(u.side))
}

ai_trusted_side :: proc(st: ^Init_State, a, b: int) -> bool {
	return i_trusted_side(st, a, b)
}

ai_enemy_side :: proc(st: ^Init_State, a, b: int) -> bool {
	return !ai_trusted_side(st, a, b)
}

ai_allied_side :: proc(st: ^Init_State, a, b: int) -> bool {
	return ai_trusted_side(st, a, b)
}

ai_is_indep_slot :: proc(st: ^Init_State, slot: int) -> bool {
	return slot >= 0 && slot < len(st.sides) && st.sides[slot].id == 0
}

ai_unit_doctrine :: proc(st: ^Init_State, slot: int) -> I_Doctrine {
	d := i_unit_doctrine(st, slot)
	if d != nil { return d^ }
	// Historical defaults if a doctrine was never initialized.
	return I_Doctrine{
		resupply_percent = 50, rearm_percent = 20, repair_percent = 35,
		resupply_complete = 100, rearm_complete = 100, repair_complete = 100,
	}
}

ai_side_see_all :: proc(st: ^Init_State, side_slot: int) -> bool {
	_ = side_slot
	return init_globals_get_int(st, "see-all") != 0 || st.view_sim.see_all
}

ai_people_sides_defined :: proc(st: ^Init_State) -> bool {
	return st.people_def
}

ai_u_tactical_range :: proc(st: ^Init_State, u: int) -> i32 {
	return i32(ai_uprop(st, u, "ai-tactical-range"))
}

ai_u_hp_max :: proc(st: ^Init_State, u: int) -> i32 {
	return i32(ai_uprop(st, u, "hp-max"))
}

ai_u_cp :: proc(st: ^Init_State, u: int) -> i32 {
	return i32(ai_uprop(st, u, "cp"))
}

ai_unit_has_completed :: proc(st: ^Init_State, slot: int) -> bool {
	return i_h_u_completed(st, slot)
}

// Historical ai unit complete helper alias.
i_h_u_completed :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	return st.units[slot].cp >= i32(i_u_prop_int(st, int(st.units[slot].utype), "cp"))
}

ai_is_base :: proc(st: ^Init_State, slot: int) -> bool {
	u := &st.units[slot]
	return ai_uprop(st, int(u.utype), "zz-b") != 0
}

// ---- Goal handling ----

ai_goal_make :: proc(st: ^Init_State, side_slot: int, typ: i32, tf: bool, args: []i32) -> I_Val {
	g := ival_list()
	append(&g.list, ival_int(i64(st.sides[side_slot].id)))
	append(&g.list, ival_int(1 if tf else 0))
	name := "?"
	if typ >= 0 && int(typ) < len(gdl.GOAL_DEFS) { name = gdl.GOAL_DEFS[typ].name }
	append(&g.list, ival_sym(name))
	n := 0
	if typ >= 0 && int(typ) < len(gdl.GOAL_DEFS) {
		n = len(gdl.GOAL_DEFS[typ].argtypes)
	}
	for i := 0; i < n; i += 1 {
		v: i32 = args[i] if i < len(args) else 0
		append(&g.list, ival_int(i64(v)))
	}
	return g
}

ai_goal_type_index :: proc(goal: I_Val) -> int {
	name := m9_goal_type_name(goal)
	if name == "" { return 0 }
	_, idx, ok := gdl.goal_def_lookup(name)
	if !ok { return 0 }
	return idx
}

ai_goal_arg_i32 :: proc(goal: I_Val, idx: int) -> i32 {
	return i32(m9_goal_arg(goal, idx))
}

ai_add_goal :: proc(st: ^Init_State, side_slot: int, goal: I_Val) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { tmp := goal; ival_destroy(&tmp); return }
	if len(ai.goals) < AI_MAX_GOALS {
		append(&ai.goals, goal)
		ai.numgoals += 1
	} else {
		tmp := goal; ival_destroy(&tmp)
	}
}

ai_has_goal :: proc(ai: ^AI_State, typ: i32, unsatisfied_only: bool) -> (I_Val, bool) {
	if ai == nil { return ival_nil(), false }
	for g in ai.goals {
		// Note: truth check is done by caller needing state context; the
		// historical has_unsatisfied_goal performs goal_truth.
		if ai_goal_type_index(g) == int(typ) {
			if !unsatisfied_only { return g, true }
		}
	}
	return ival_nil(), false
}

ai_store_goal_main :: proc(st: ^Init_State, slot: int, goal: I_Val) {
	if slot < 0 || slot >= len(st.units) { tmp := goal; ival_destroy(&tmp); return }
	u := &st.units[slot]
	if !u.plan_present { tmp := goal; ival_destroy(&tmp); return }
	if !ival_is_nil(goal) && !ival_is_nil(u.plan_maingoal) &&
		m9_goal_type_name(goal) == m9_goal_type_name(u.plan_maingoal) {
		// Historical replaces whenever pointer differs; callers create new.
	}
	ival_destroy(&u.plan_maingoal)
	u.plan_maingoal = goal
}

// ---- Generalized search around (kernel/world.c) ----

ai_Search_Pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool

ai_search_around :: proc(st: ^Init_State, x0, y0, maxdist_in: i32,
	pred: ai_Search_Pred, data: rawptr) -> (i32, i32, bool) {
	area := &st.area
	maxdist := max(min(maxdist_in, area.width), min(maxdist_in, area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= maxdist {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := i_dopp(dir + clockwise)
				x := x1 + i * DIRX[dir2]
				y := y1 + i * DIRY[dir2]
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) && pred(st, xw, y, data) {
					return xw, y, true
				}
			}
		}
		dist += 1
	}
	return 0, 0, false
}

// Limited search variant used by ai_go_after_victim: predicate accumulates
// candidates and returns FALSE; loop stops once count reaches rsltlimit.
ai_Search_Count_Pred :: proc(st: ^Init_State, x, y: i32, count: ^i32, data: rawptr) -> bool

ai_limited_search_count :: proc(st: ^Init_State, x0, y0, maxdist_in: i32,
	pred: ai_Search_Count_Pred, data: rawptr, rsltlimit: i32) {
	area := &st.area
	maxdist := max(min(maxdist_in, area.width), min(maxdist_in, area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	rsltcount: i32 = 0
	dist: i32 = 1
	for dist <= maxdist {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := i_dopp(dir + clockwise)
				x := x1 + i * DIRX[dir2]
				y := y1 + i * DIRY[dir2]
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) && pred(st, xw, y, &rsltcount, data) {
					return
				}
				if rsltcount >= rsltlimit { return }
			}
		}
		dist += 1
	}
}

ai_cell_unknown_pred :: proc(st: ^Init_State, x, y: i32, side_slot: int) -> bool {
	_ = st; _ = x; _ = y; _ = side_slot
	return false
}

ai_goal_cell_unknown :: proc(st: ^Init_State, side_slot: int, x, y: i32) -> bool {
	if ai_side_see_all(st, side_slot) { return false }
	if i_terrain_view_val(st, side_slot, x, y) != 0 { return false }
	return true
}

ai_goal_enemies_present :: proc(st: ^Init_State, side_slot: int, x, y: i32) -> bool {
	uv := i_uv_first_at(st, side_slot, x, y)
	for uv >= 0 {
		v := &st.sides[side_slot].unit_views[uv]
		es := cm_side_slot_by_id(st, v.siden)
		if !ai_trusted_side(st, side_slot, es) { return true }
		uv = i_uv_traversal_next(st, side_slot, uv, x, y)
	}
	return false
}

ai_goal_truth_pred :: proc(st: ^Init_State, x, y: i32, data: rawptr) -> bool {
	ctx := (^struct{side_slot: int, kind: int})(data)
	if ctx.kind == 0 {
		return ai_goal_cell_unknown(st, ctx.side_slot, x, y)
	}
	return ai_goal_enemies_present(st, ctx.side_slot, x, y)
}

ai_goal_truth :: proc(st: ^Init_State, side_slot: int, goal: I_Val) -> i32 {
	if ival_is_nil(goal) { return 0 }
	idx := ai_goal_type_index(goal)
	switch idx {
	case 0: return 0
	case 1, 6: // VICINITY_KNOWN, VICINITY_HELD
		r := ai_goal_arg_i32(goal, 2)
		if r < 0 { return 0 }
		x0 := ai_goal_arg_i32(goal, 0)
		y0 := ai_goal_arg_i32(goal, 1)
		ctx := struct{side_slot: int, kind: int}{side_slot, 0 if idx == 1 else 1}
		_, _, found := ai_search_around(st, x0, y0, r, ai_goal_truth_pred, &ctx)
		if found { return -100 }
		return 100
	case 9: // HAS_MATERIAL_TYPE
		m := int(ai_goal_arg_i32(goal, 0))
		n := ai_goal_arg_i32(goal, 1)
		if m < 0 || m >= len(st.materials.rows) { return 0 }
		if n < 0 { return 0 }
		s := &st.sides[side_slot]
		if len(s.treasury) == 0 { return 0 }
		if m < len(s.treasury) && s.treasury[m] >= i64(n) { return 100 }
		return -100
	case:
		return 0
	}
}

ai_has_unsatisfied_goal :: proc(st: ^Init_State, side_slot: int, typ: i32) -> (I_Val, bool) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return ival_nil(), false }
	for g in ai.goals {
		if ai_goal_type_index(g) == int(typ) && ai_goal_truth(st, side_slot, g) < 100 {
			return g, true
		}
	}
	return ival_nil(), false
}

// ---- Theaters ----

ai_unit_theater :: proc(st: ^Init_State, slot: int) -> ^AI_Theater {
	if slot < 0 || slot >= len(st.units) { return nil }
	u := &st.units[slot]
	ai := ai_side_ai(st, int(u.side))
	if ai == nil { return nil }
	tid := int(u.ai_theater_id)
	if tid <= 0 || tid >= len(ai.theatertable) { return nil }
	return ai.theatertable[tid]
}

ai_set_unit_theater :: proc(st: ^Init_State, slot: int, th: ^AI_Theater) {
	if slot < 0 || slot >= len(st.units) { return }
	st.units[slot].ai_theater_id = th != nil ? th.id : 0
}

ai_theater_at :: proc(st: ^Init_State, side_slot: int, x, y: i32) -> ^AI_Theater {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return nil }
	if !i_in_area(st, x, y) { return nil }
	idx := int(i_cell_index(st, x, y))
	if idx < 0 || idx >= len(ai.areatheaters) { return nil }
	tid := int(ai.areatheaters[idx])
	if tid <= 0 || tid >= len(ai.theatertable) { return nil }
	return ai.theatertable[tid]
}

ai_set_theater_at :: proc(st: ^Init_State, side_slot: int, x, y: i32, th: ^AI_Theater) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || !i_in_area(st, x, y) { return }
	n := int(st.area.width) * int(st.area.height)
	if len(ai.areatheaters) < n { resize(&ai.areatheaters, n) }
	idx := int(i_cell_index(st, x, y))
	if idx >= 0 && idx < len(ai.areatheaters) {
		ai.areatheaters[idx] = th.id if th != nil else 0
	}
}

ai_theater_new :: proc(st: ^Init_State, side_slot: int) -> ^AI_Theater {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return nil }
	nu := len(st.units_def.rows)
	t := ai_theater_create(ai, nu)
	if t == nil { return nil }
	// Initialize people counts lazily to nids.
	nids := len(st.sides)
	for len(t.people) < nids { append(&t.people, 0) }
	return t
}

ai_theater_remove :: proc(st: ^Init_State, side_slot: int, th: ^AI_Theater) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || th == nil { return }
	if ai.homefront == th { ai.homefront = nil }
	for d := 0; d < 6; d += 1 {
		if ai.perimeters[d] == th { ai.perimeters[d] = nil }
		if ai.midranges[d] == th { ai.midranges[d] = nil }
		if ai.remotes[d] == th { ai.remotes[d] = nil }
	}
	idx := -1
	for t, i in ai.theaters {
		if t == th { idx = i; break }
	}
	if idx >= 0 {
		// Remove from list without destroying pointer yet? Historical leaves
		// allocation; destroy for memory safety.
		for i := idx; i + 1 < len(ai.theaters); i += 1 { ai.theaters[i] = ai.theaters[i + 1] }
		pop(&ai.theaters)
	}
	if th.id >= 0 && int(th.id) < len(ai.theatertable) {
		ai.theatertable[th.id] = nil
	}
	ai.numtheaters -= 1
	// Keep allocation alive because unit ai_theater_id values may reference it
	// until cleared; historical also leaks removed theaters.
	_ = th
}

ai_move_theater_cell :: proc(st: ^Init_State, side_slot: int, x, y: i32, th: ^AI_Theater) {
	if ai_theater_at(st, side_slot, x, y) != th { return }
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_interior_point_in_dir(st, x, y, dir)
		if ok {
			t2 := ai_theater_at(st, side_slot, x1, y1)
			if t2 != nil && t2 != th {
				ai_set_theater_at(st, side_slot, x, y, t2)
				t2.size += 1
				th.size -= 1
			}
		}
	}
}

ai_compute_theater_bounds :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	for th in ai.theaters {
		th.size = 0
		th.xmin = -1; th.ymin = -1; th.xmax = -1; th.ymax = -1
	}
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_inside_area(st, x, y) { continue }
			th := ai_theater_at(st, side_slot, x, y)
			if th == nil { continue }
			th.size += 1
			if th.xmin < 0 || x < th.xmin { th.xmin = x }
			if th.ymin < 0 || y < th.ymin { th.ymin = y }
			if th.xmax < 0 || x > th.xmax { th.xmax = x }
			if th.ymax < 0 || y > th.ymax { th.ymax = y }
		}
	}
}

ai_remove_small_theaters :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	ai_compute_theater_bounds(st, side_slot)
	domore := true
	for domore {
		domore = false
		// Snapshot because removing mutates list.
		n := len(ai.theaters)
		for i := 0; i < n; i += 1 {
			if i >= len(ai.theaters) { break }
			th := ai.theaters[i]
			if th == nil { continue }
			if i_between(1, th.size, 5) {
				// Historical apply_to_area(center, 6) visits square hex rows.
				dist := min(i32(6), st.area.maxdim)
				y1 := th.y - dist
				y2 := th.y + dist
				for y := y1; y <= y2; y += 1 {
					if i_between(1, y, st.area.height - 2) {
						x1: i32
						x2: i32
						if y < th.y {
							x1 = th.x - (y - y1)
						} else {
							x1 = th.x - dist
						}
						if y > th.y {
							x2 = th.x + (y2 - y)
						} else {
							x2 = th.x + dist
						}
						for x := x1; x <= x2; x += 1 {
							if i_in_area(st, x, y) {
								ai_move_theater_cell(st, side_slot, i_wrapx(st, x), y, th)
							}
						}
					}
				}
				if th.size == 0 {
					ai_theater_remove(st, side_slot, th)
					domore = true
					break
				}
			}
		}
	}
	ai_compute_theater_bounds(st, side_slot)
}

ai_calc_start_xy :: proc(st: ^Init_State, side_slot: int) {
	i_calc_start_xy(st, side_slot)
}

ai_create_initial_theaters :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	nu := len(st.units_def.rows)
	s := &st.sides[side_slot]
	// Compute bbox of initial side units (alive only).
	xmin := st.area.width; ymin := st.area.height; xmax: i32 = 0; ymax: i32 = 0
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.used || !u.alive { continue }
			if u.x < xmin { xmin = u.x }
			if u.y < ymin { ymin = u.y }
			if u.x > xmax { xmax = u.x }
			if u.y > ymax { ymax = u.y }
		}
	}
	if xmax - xmin > st.area.width / 4 && ymax - ymin > st.area.height / 4 {
		// Grid split.
		numthx: i32 = 3
		numthy: i32 = 3
		if st.area.width > 60 { numthx = 7 if st.area.width > 120 else 5 }
		if st.area.height > 60 { numthy = 7 if st.area.height > 120 else 5 }
		thwid := max(i32(8), st.area.width / numthx)
		thhgt := max(i32(8), st.area.height / numthy)
		gridtheaters: [8][8]^AI_Theater
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				i := int(x / thwid)
				j := int(y / thhgt)
				th := gridtheaters[i][j]
				if th == nil {
					th = ai_theater_new(st, side_slot)
					if th == nil { continue }
					delete(th.name)
					th.name = strings.clone(fmt.tprintf("Grid %d,%d", i, j))
					th.x = x; th.y = y
					gridtheaters[i][j] = th
				}
				ai_set_theater_at(st, side_slot, x, y, th)
			}
		}
		return
	}
	// Radial split.
	homefront := ai_theater_new(st, side_slot)
	if homefront != nil {
		delete(homefront.name)
		homefront.name = strings.clone("Home Front")
	}
	if s.startx < 0 && s.starty < 0 { ai_calc_start_xy(st, side_slot) }
	if homefront != nil {
		homefront.x = s.startx; homefront.y = s.starty
	}
	ai.homefront = homefront
	homeradius := max(i32(5), i32(init_globals_get_int(st, "country-radius-min")))
	perimradius := max(homeradius + 5, i32(init_globals_get_int(st, "country-separation-min")) - homeradius)
	midradius := max(perimradius + 10, i32(init_globals_get_int(st, "country-separation-min")) * 2)
	xxx := max(s.startx - perimradius, st.area.width - s.startx - perimradius)
	xxx /= 2
	midradius = min(midradius, perimradius + xxx)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			dist := i_distance(st, x, y, s.startx, s.starty)
			if ai_people_sides_defined(st) && i_people_side_at(st, x, y) == i8(s.id) &&
				dist < perimradius - 3 {
				ai_set_theater_at(st, side_slot, x, y, homefront)
			} else {
				if dist < homeradius {
					ai_set_theater_at(st, side_slot, x, y, homefront)
				} else {
					dir := i_vec_approx_dir(x - s.startx, y - s.starty)
					if dir < 0 { dir = 0 }
					th: ^AI_Theater = nil
					kind := ""
					if dist < perimradius {
						kind = "Perimeter"
						th = ai.perimeters[dir]
					} else if dist < midradius {
						kind = "Midrange"
						th = ai.midranges[dir]
					} else {
						kind = "Remote"
						th = ai.remotes[dir]
					}
					if th == nil {
						th = ai_theater_new(st, side_slot)
						if th != nil {
							delete(th.name)
							th.name = strings.clone(fmt.tprintf("%s %s", kind, AI_DIRNAMES[dir]))
							th.x = x; th.y = y
							if kind == "Perimeter" { ai.perimeters[dir] = th }
							else if kind == "Midrange" { ai.midranges[dir] = th }
							else { ai.remotes[dir] = th }
						}
					}
					if th != nil { ai_set_theater_at(st, side_slot, x, y, th) }
				}
			}
		}
	}
	ai_remove_small_theaters(st, side_slot)
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			if !i_hu_in_play(st, slot) { continue }
			th := ai_theater_at(st, side_slot, st.units[slot].x, st.units[slot].y)
			ai_set_unit_theater(st, slot, th)
		}
	}
	_ = nu
}

// ---- Mplayer strategy / init ----

ai_state_create :: proc(st: ^Init_State) -> ^AI_State {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	nids := len(st.sides)
	ai := new(AI_State)
	ai.strengths = make([dynamic][dynamic]i32, nids)
	ai.alstrengths = make([dynamic][dynamic]i32, nids)
	ai.strengths0 = make([dynamic][dynamic]i32, nids)
	ai.alstrengths0 = make([dynamic][dynamic]i32, nids)
	for sid in 0 ..< nids {
		ai.strengths[sid] = make([dynamic]i32, nu)
		ai.alstrengths[sid] = make([dynamic]i32, nu)
		ai.strengths0[sid] = make([dynamic]i32, nu)
		ai.alstrengths0[sid] = make([dynamic]i32, nu)
	}
	ai.points = make([dynamic]i32, nids)
	ai.alpoints = make([dynamic]i32, nids)
	ai.points0 = make([dynamic]i32, nids)
	ai.alpoints0 = make([dynamic]i32, nids)
	ai.contacted = make([dynamic]i32, nids)
	ai.homefound = make([dynamic]i32, nids)
	ai.areatheaters = make([dynamic]i32, int(st.area.width) * int(st.area.height))
	ai.terrainguess = make([dynamic]i32, nt)
	ai.actualmix = make([dynamic]i32, nu)
	ai.expectedmix = make([dynamic]i32, nu)
	ai.idealmix = make([dynamic]i32, nu)
	ai.develop_status = make([dynamic]i32, nu)
	ai.develop_on = make([dynamic]i32, nu)
	ai.numtheaters = 1
	ai.theatertable = make([dynamic]^AI_Theater)
	append(&ai.theatertable, nil)
	return ai
}

ai_state_grow_sides :: proc(st: ^Init_State, ai: ^AI_State) {
	nu := len(st.units_def.rows)
	nids := len(st.sides)
	for len(ai.strengths) < nids {
		append(&ai.strengths, make([dynamic]i32, nu))
		append(&ai.alstrengths, make([dynamic]i32, nu))
		append(&ai.strengths0, make([dynamic]i32, nu))
		append(&ai.alstrengths0, make([dynamic]i32, nu))
		append(&ai.points, 0)
		append(&ai.alpoints, 0)
		append(&ai.points0, 0)
		append(&ai.alpoints0, 0)
		append(&ai.contacted, 0)
		append(&ai.homefound, 0)
	}
}

ai_find_game_class :: proc(st: ^Init_State) -> i32 {
	for m in st.loaded_modules {
		if m == "time" { return AI_GAMECLASS_TIME }
		if m == "advanced" { return AI_GAMECLASS_ADVANCED }
	}
	return AI_GAMECLASS_STANDARD
}

// ---- Time-game development/upgrade helpers (kernel/mplayer.c, kernel/ai.c) ----

ai_needs_develop :: proc(st: ^Init_State, side_slot: int, u2: int) -> bool {
	if st.ai_game_class != AI_GAMECLASS_TIME { return false }
	if u2 < 0 || u2 >= len(st.units_def.rows) { return false }
	nu := len(st.units_def.rows)
	tech: i32 = 0
	if side_slot >= 0 && side_slot < len(st.sides) && u2 < len(st.sides[side_slot].tech) {
		tech = st.sides[side_slot].tech[u2]
	}
	tb := ai_uprop(st, u2, "tech-to-build")
	if tech >= tb || ai_uprop(st, u2, "tech-max") > tb { return false }
	n := 0
	for u := 0; u < nu; u += 1 {
		if econ_could_create(st, u2, u) { n += 1 }
	}
	return n >= 2
}

ai_can_develop_on :: proc(st: ^Init_State, u, u2: int) -> bool {
	acp := itable_get(st, "acp-to-develop", u, u2)
	if acp < 1 || acp > econ_type_max_acp(st, u) { return false }
	return true
}

ai_assign_to_develop_on :: proc(st: ^Init_State, side_slot: int, slot: int, u2: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := int(st.units[slot].utype)
	if !ai_can_develop_on(st, u, u2) { return false }
	lev := ai_uprop(st, u2, "tech-to-build")
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Improving))
	ai_push_develop_task(st, slot, i32(u2), lev)
	_ = side_slot
	return true
}

ai_time_choose_transport :: proc(st: ^Init_State, side_slot: int, u2: int, x, y: i32) -> int {
	vslot := ai_mu_query_at(st, x, y)
	for vslot >= 0 {
		ts := ai_choose_transport_to_construct_in(st, side_slot, u2, vslot, false)
		if ts >= 0 { return ts }
		vslot = ai_mu_next_top(st, vslot)
	}
	return -1
}

ai_side_analyze_the_game :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || !ai.analyzegame { return }
	ai.trytowin = true
	// determine_subgoals: only non-see-all sides add positions-known goals.
	if !ai_side_see_all(st, side_slot) {
		for si := 0; si < len(st.sides); si += 1 {
			if si == side_slot { continue }
			g := ai_goal_make(st, side_slot, AI_GOAL_POSITIONS_KNOWN, true, {st.sides[si].id})
			ai_add_goal(st, side_slot, g)
		}
		g := ai_goal_make(st, side_slot, AI_GOAL_POSITIONS_KNOWN, true, {0})
		ai_add_goal(st, side_slot, g)
	}
	// Historical analyze_scorekeepers only allocates analysis structures and
	// has no externally visible effect in this build.
	if !st.sides[side_slot].willingtodraw {
		// maybedraw is FALSE; net_set_willing_to_draw does nothing if unchanged.
	}
	ai.analyzegame = false
}

ai_mplayer_reset_strategy :: proc(st: ^Init_State, side_slot: int, ai: ^AI_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	ai.creationdate = ai_g_turn(st)
	ai.numgoals = 0
	clear(&ai.goals)
	clear(&ai.theaters)
	ai.numtheaters = 1
	if len(ai.theatertable) > 0 { clear(&ai.theatertable); append(&ai.theatertable, nil) }
	ai.homefront = nil
	for d := 0; d < 6; d += 1 {
		ai.perimeters[d] = nil
		ai.midranges[d] = nil
		ai.remotes[d] = nil
	}
	for u := 0; u < nu; u += 1 {
		ai.actualmix[u] = 0
		ai.expectedmix[u] = 0
		ai.idealmix[u] = 0
		ai.develop_status[u] = 0
		ai.develop_on[u] = 0
		if st.ai_game_class == AI_GAMECLASS_TIME {
			for u2 := 0; u2 < nu; u2 += 1 {
				if ai_needs_develop(st, side_slot, u2) && ai_can_develop_on(st, u, u2) {
					ai.develop_status[u] = AI_RS_DEVELOP_NEEDED
					ai.develop_on[u] = i32(u2)
				}
			}
		}
	}
	ai.explorersneeded = 0
	for t := 0; t < nt; t += 1 { ai.terrainguess[t] = 0 }
	ai.analyzegame = true
	ai_side_analyze_the_game(st, side_slot)
}

ai_mplayer_init_side :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	if st.sides[side_slot].ai != nil {
		ai_state_destroy(st.sides[side_slot].ai)
		st.sides[side_slot].ai = nil
	}
	ai := ai_state_create(st)
	st.sides[side_slot].ai = ai
	if st.ai_game_class == 0 { st.ai_game_class = ai_find_game_class(st) }
	ai_mplayer_reset_strategy(st, side_slot, ai)
	if !ai_side_has_units(st, side_slot) { return }
	ai_estimate_strengths(st, side_slot, false)
	ai_side_analyze_the_game(st, side_slot)
}

ai_estimate_strengths :: proc(st: ^Init_State, side_slot: int, from_new_side: bool, new_side_slot: int = -1) {
	_ = from_new_side
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	ai_state_grow_sides(st, ai)
	nu := len(st.units_def.rows)
	nids := len(st.sides)
	side := &st.sides[side_slot]
	for sid := 0; sid < nids; sid += 1 {
		for u := 0; u < nu; u += 1 { ai.strengths[sid][u] = 0 }
	}
	// Count own/allied sides' units (including off-board reinforcements).
	for tslot := 0; tslot < nids; tslot += 1 {
		if tslot == side_slot || ai_allied_side(st, side_slot, tslot) {
			if tslot < len(st.side_lists) {
				for s32 in st.side_lists[tslot] {
					slot := int(s32)
					if slot < 0 || slot >= len(st.units) { continue }
					u := &st.units[slot]
					if u.used && u.alive && i_hu_completed(st, slot) {
						ut := int(u.utype)
						if ut >= 0 && ut < nu { ai.strengths[tslot][ut] = ai_short(ai.strengths[tslot][ut] + 1) }
					}
				}
			}
		}
	}
	if ai_side_see_all(st, side_slot) ||
		(!ai.initial_strengths_computed && !ai_mplayer_read_strengths(st, side_slot)) {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				cur := i_stack_at(st, x, y)
				for cur >= 0 {
					u := &st.units[cur]
					next := int(u.nexthere)
					if !u.used { cur = next; continue }
					tslot := int(u.side)
					if tslot >= 0 && tslot < nids &&
						!(tslot == side_slot || ai_allied_side(st, side_slot, tslot)) {
						if i_hu_completed(st, cur) {
							ut := int(u.utype)
							if ut >= 0 && ut < nu { ai.strengths[tslot][ut] = ai_short(ai.strengths[tslot][ut] + 1) }
						}
					}
					cur = next
				}
			}
		}
	} else {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				uv := i_uv_first_at(st, side_slot, x, y)
				for uv >= 0 {
					v := &st.sides[side_slot].unit_views[uv]
					tslot := cm_side_slot_by_id(st, v.siden)
					if tslot >= 0 && tslot < nids &&
						!(tslot == side_slot || ai_allied_side(st, side_slot, tslot)) {
						ut := int(v.utype)
						if ut >= 0 && ut < nu { ai.strengths[tslot][ut] = ai_short(ai.strengths[tslot][ut] + 1) }
					}
					uv = i_uv_traversal_next(st, side_slot, uv, x, y)
				}
			}
		}
	}
	sn := side_slot
	for sid := 0; sid < nids; sid += 1 {
		pts: i32 = 0
		for u := 0; u < nu; u += 1 {
			pts = ai_short(pts + ai.strengths[sid][u] * i32(ai_uprop(st, u, "point-value")))
		}
		ai.points[sid] = pts
	}
	for sid := 0; sid < nids; sid += 1 {
		for u := 0; u < nu; u += 1 {
			al := ai.strengths[sid][u]
			for sid2 := 0; sid2 < nids; sid2 += 1 {
				if sid != sid2 && ai_allied_side(st, sid, sid2) {
					al = ai_short(al + ai.strengths[sid2][u])
				}
			}
			ai.alstrengths[sid][u] = al
		}
		ap := ai.points[sid]
		for sid2 := 0; sid2 < nids; sid2 += 1 {
			if sid != sid2 && ai_allied_side(st, sid, sid2) {
				ap = ai_short(ap + ai.points[sid2])
			}
		}
		ai.alpoints[sid] = ap
	}
	if !ai.initial_strengths_computed {
		if !ai_mplayer_read_strengths(st, side_slot) {
			for sid := 0; sid < nids; sid += 1 {
				ai.points0[sid] = ai.points[sid]
				ai.alpoints0[sid] = ai.alpoints[sid]
				for u := 0; u < nu; u += 1 {
					ai.strengths0[sid][u] = ai.strengths[sid][u]
					ai.alstrengths0[sid][u] = ai.alstrengths[sid][u]
				}
			}
		}
		ai_mplayer_save_state(st, side_slot)
		ai.initial_strengths_computed = true
	}
	if new_side_slot >= 0 && new_side_slot < nids {
		ai.points0[new_side_slot] = ai.points[new_side_slot]
		ai.alpoints0[new_side_slot] = ai.alpoints[new_side_slot]
		for u := 0; u < nu; u += 1 {
			ai.strengths0[new_side_slot][u] = ai.strengths[new_side_slot][u]
			ai.alstrengths0[new_side_slot][u] = ai.alstrengths[new_side_slot][u]
		}
		ai_mplayer_save_state(st, side_slot)
	}
	_ = sn
}

ai_mplayer_read_strengths :: proc(st: ^Init_State, side_slot: int) -> bool {
	// Native side snapshot arrays mirror side->aidata mplayer bindings.
	s := &st.sides[side_slot]
	if !s.ai_has_state { return false }
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return false }
	if len(s.ai_points0) == 0 && len(s.ai_alpoints0) == 0 &&
		len(s.ai_strengths0) == 0 && len(s.ai_alstrengths0) == 0 { return false }
	n := min(len(s.ai_points0), len(ai.points0))
	for i := 0; i < n; i += 1 { ai.points0[i] = ai_short(s.ai_points0[i]) }
	n = min(len(s.ai_alpoints0), len(ai.alpoints0))
	for i := 0; i < n; i += 1 { ai.alpoints0[i] = ai_short(s.ai_alpoints0[i]) }
	for sid := 0; sid < len(s.ai_strengths0) && sid < len(ai.strengths0); sid += 1 {
		row := s.ai_strengths0[sid]
		for u := 0; u < len(row) && u < len(ai.strengths0[sid]); u += 1 {
			ai.strengths0[sid][u] = ai_short(row[u])
		}
	}
	for sid := 0; sid < len(s.ai_alstrengths0) && sid < len(ai.alstrengths0); sid += 1 {
		row := s.ai_alstrengths0[sid]
		for u := 0; u < len(row) && u < len(ai.alstrengths0[sid]); u += 1 {
			ai.alstrengths0[sid][u] = ai_short(row[u])
		}
	}
	return true
}

ai_mplayer_save_state :: proc(st: ^Init_State, side_slot: int) {
	s := &st.sides[side_slot]
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	clear(&s.ai_points0); clear(&s.ai_alpoints0)
	for old in s.ai_strengths0 { delete(old) }
	clear(&s.ai_strengths0)
	for old in s.ai_alstrengths0 { delete(old) }
	clear(&s.ai_alstrengths0)
	nids := len(st.sides)
	nu := len(st.units_def.rows)
	for sid := 0; sid < nids; sid += 1 {
		append(&s.ai_points0, ai.points0[sid] if sid < len(ai.points0) else 0)
		append(&s.ai_alpoints0, ai.alpoints0[sid] if sid < len(ai.alpoints0) else 0)
		row := make([dynamic]i32, nu)
		for u := 0; u < nu; u += 1 {
			row[u] = ai.strengths0[sid][u] if sid < len(ai.strengths0) && u < len(ai.strengths0[sid]) else 0
		}
		append(&s.ai_strengths0, row)
		arow := make([dynamic]i32, nu)
		for u := 0; u < nu; u += 1 {
			arow[u] = ai.alstrengths0[sid][u] if sid < len(ai.alstrengths0) && u < len(ai.alstrengths0[sid]) else 0
		}
		append(&s.ai_alstrengths0, arow)
	}
	s.ai_has_state = true
}

ai_mplayer_review_goals :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	// Trust reciprocity: if they don't trust us, stop trusting them. Historical
	// net_set_trust(side, side2, FALSE) sets only side->side2.
	for si := 0; si < len(st.sides); si += 1 {
		if !ai_trusted_side(st, si, side_slot) && ai_trusted_side(st, side_slot, si) {
			_ = m9_set_trust(st, side_slot, si, 0)
		}
	}
	// Historical keeping_score() is numscorekeepers > 0 in this build.
	if init_globals_get_int(st, "ai-may-resign") != 0 && len(st.scorekeepers) > 0 {
		for sk in st.scorekeepers {
			if sk.body.kind == .Sym &&
				(sk.body.text == "last-side-wins" || sk.body.text == "last-alliance-wins") {
				ai_mplayer_decide_resignation(st, side_slot)
			}
		}
	}
}

ai_try_to_draw :: proc(st: ^Init_State, side_slot: int, flag: bool) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	if flag == s.willingtodraw { return }
	if sc_side_has_display(st, side_slot) && !s.ai_may_resign {
		m9_notify_side(st, side_slot,
			"Your AI mplayer recommends being willing to draw." if flag else
			"Your AI mplayer recommends not being willing to draw.")
		return
	}
	_ = m9_set_willing_to_draw(st, side_slot, flag)
}

ai_resign_game :: proc(st: ^Init_State, side_slot, side2_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	if !st.sides[side_slot].ingame { return }
	m9_notify_all_of_resignation(st, side_slot, side2_slot)
	sc_side_loses(st, side_slot, side2_slot, -1)
}

ai_give_up :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	has_display := sc_side_has_display(st, side_slot)
	// Independents cannot resign unless played by a human.
	if ai_is_indep_slot(st, side_slot) && !has_display { return }
	if has_display && !s.ai_may_resign {
		m9_notify_side(st, side_slot, "Your AI mplayer recommends resignation")
		return
	}
	// Try to give away all units to an ally.
	for si := 0; si < len(st.sides); si += 1 {
		if si != side_slot && ai_allied_side(st, side_slot, si) && st.sides[si].ingame {
			if has_display {
				title := m9_short_side_title(st, si)
				msg := fmt.aprintf("Your AI resigns, giving its assets to %s!", title)
				m9_notify_side(st, side_slot, msg)
				delete(msg)
				delete(title)
			}
			ai_resign_game(st, side_slot, si)
			return
		}
	}
	if has_display {
		m9_notify_side(st, side_slot, "Your AI resigns!")
	}
	ai_resign_game(st, side_slot, -1)
}

ai_mplayer_decide_resignation :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	// Disable resignation during the first 10 turns.
	if ai_g_turn(st) < 10 { return }
	ai_estimate_strengths(st, side_slot, false)
	if side_slot >= len(ai.alpoints) || ai.alpoints[side_slot] <= 0 { return }
	chance: i32 = 0
	for si := 0; si < len(st.sides); si += 1 {
		if si == side_slot || !st.sides[si].ingame || ai_allied_side(st, side_slot, si) { continue }
		if si >= len(ai.alpoints) || si >= len(ai.alpoints0) { continue }
		ratio := (ai.alpoints[si] * 100) / ai.alpoints[side_slot]
		if ai_side_see_all(st, side_slot) {
			ratio /= 5
		} else if st.ai_game_class == AI_GAMECLASS_TIME {
			ratio /= 3
		}
		chance1: i32 = 0
		if ai.alpoints0[side_slot] > 0 {
			ratio0 := (ai.alpoints0[si] * 100) / ai.alpoints0[side_slot]
			if ratio0 <= 0 { ratio0 = 100 }
			chance1 = (((ratio * 100) / ratio0) - 200) / 5
			if chance1 < 0 { chance1 = 0 }
		} else {
			if ratio > 400 { chance1 = ratio / 10 }
		}
		if chance1 > chance { chance = chance1 }
	}
	if chance > 90 { chance = 90 }
	ai_try_to_draw(st, side_slot, chance > 0)
	if chance > 0 {
		if init_rng_probability(st, chance) {
			ai_give_up(st, side_slot)
		}
	}
}

ai_mplayer_review_theaters :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	nu := len(st.units_def.rows)
	if len(ai.theaters) == 0 {
		ai_create_initial_theaters(st, side_slot)
		ai_compute_theater_bounds(st, side_slot)
	}
	for th in ai.theaters {
		th.allied_units = 0
		th.makers = 0
		th.unexplored = 0
		th.border = 0
		th.allied_bases = 0
		for u := 0; u < nu; u += 1 {
			th.numassigned[u] = 0
			th.numneeded[u] = 0
			th.numenemies[u] = 0
			th.numsuspected[u] = 0
			th.numsuspectedmax[u] = 0
			th.numtotransport[u] = 0
		}
		if ai_people_sides_defined(st) {
			for s := 0; s <= len(st.sides); s += 1 {
				if s < len(th.people) { th.people[s] = 0 }
			}
		}
		th.units_lost /= 2
	}
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if !i_hu_in_play(st, slot) { continue }
			u := &st.units[slot]
			th := ai_unit_theater(st, slot)
			if th != nil {
				th.allied_units += 1
				ut := int(u.utype)
				if ut >= 0 && ut < nu { th.numassigned[ut] += 1 }
				if ai_is_base(st, slot) { th.allied_bases += 1 }
				if u.plan_present && u.plan_wait_transport {
					if ut >= 0 && ut < nu { th.numtotransport[ut] += 1 }
				}
			}
		}
	}
	see_all := ai_side_see_all(st, side_slot)
	firstcontact := false
	homefound := false
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			th := ai_theater_at(st, side_slot, x, y)
			if th == nil { continue }
			if see_all {
				cur := i_stack_at(st, x, y)
				for cur >= 0 {
					u := &st.units[cur]
					next := int(u.nexthere)
					uslot := int(u.side)
					if i_hu_in_play(st, cur) && !ai_trusted_side(st, side_slot, uslot) &&
						(!ai_is_indep_slot(st, uslot) || ai_uprop(st, int(u.utype), "point-value") > 0) {
						ut := int(u.utype)
						if ai_enemy_side(st, side_slot, uslot) {
							if ut >= 0 && ut < nu { th.numenemies[ut] += 1 }
						}
						sid := st.sides[uslot].id
						if sid >= 0 && int(sid) < len(ai.contacted) {
							if ai.contacted[sid] == 0 {
								ai.contacted[sid] = 1
								if !ai_is_indep_slot(st, uslot) { firstcontact = true }
							}
							if ai.homefound[sid] == 0 && i_u_mobile(st, ut) == false {
								ai.homefound[sid] = 1
								if !ai_is_indep_slot(st, uslot) { homefound = true }
							}
						}
					}
					cur = next
				}
				if ai_people_sides_defined(st) {
					pop := int(i_people_side_at(st, x, y))
					if pop != int(NOBODY) {
						if pop >= 0 && pop < len(th.people) { th.people[pop] += 1 }
						if pop >= 0 && pop < len(ai.homefound) && ai.homefound[pop] == 0 {
							ai.homefound[pop] = 1
							if pop != 0 { homefound = true }
						}
					}
				}
			} else {
				if i_terrain_view_val(st, side_slot, x, y) == 0 {
					th.unexplored += 1
				} else {
					uv := i_uv_first_at(st, side_slot, x, y)
					for uv >= 0 {
						v := &st.sides[side_slot].unit_views[uv]
						es := cm_side_slot_by_id(st, v.siden)
						if ai_enemy_side(st, side_slot, es) {
							ut := int(v.utype)
							if ai_uprop(st, ut, "point-value") > 0 {
								if ut >= 0 && ut < nu {
									th.numsuspected[ut] += 1
									th.numsuspectedmax[ut] += 1
								}
							}
						}
						uv = i_uv_traversal_next(st, side_slot, uv, x, y)
					}
					if ai_people_sides_defined(st) {
						pop := int(i_people_side_at(st, x, y))
						if pop != int(NOBODY) && pop >= 0 && pop < len(th.people) {
							th.people[pop] += 1
						}
					}
				}
			}
		}
	}
	for th in ai.theaters {
		th.x = (th.xmin + th.xmax) / 2
		th.y = (th.ymin + th.ymax) / 2
		th.enemystrengthmin = 0
		th.enemystrengthmax = 0
		for u := 0; u < nu; u += 1 {
			th.enemystrengthmin += th.numenemies[u] + th.numsuspected[u]
		}
		th.enemystrengthmax = th.enemystrengthmin
	}
	if (firstcontact || homefound) && !see_all {
		if side_slot < len(st.side_lists) {
			for s32 in st.side_lists[side_slot] {
				slot := int(s32)
				if !i_hu_in_play(st, slot) || !ai_controlled(st, slot) { continue }
				ph_force_replan(st, slot)
				ai_set_unit_theater(st, slot, nil)
			}
		}
	}
}


// ---- Victim selection and offensive/defensive reaction ----

ai_type_can_build_type :: proc(st: ^Init_State, u: int, side_slot: int, u2: int) -> bool {
	if !econ_could_create(st, u, u2) { return false }
	if !econ_could_build(st, u, u2) { return false }
	if econ_side_can_build(st, side_slot, u2) { return true }
	if itable_get(st, "acp-to-develop", u, u2) > 0 && econ_side_can_develop(st, side_slot, u2) {
		return true
	}
	return false
}

ai_type_can_build :: proc(st: ^Init_State, u: int, side_slot: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_type_can_build_type(st, u, side_slot, u2) { return true }
	}
	return false
}

ai_worth_capturing :: proc(st: ^Init_State, side_slot: int, u2: int, oside_slot: int) -> i32 {
	_ = side_slot
	nu := len(st.units_def.rows)
	best: i32 = 0
	for u := 0; u < nu; u += 1 {
		c := cm_capture_chance(st, u, u2, oside_slot)
		if c > best { best = c }
	}
	return best
}

ai_uprop_lisp_not_nil :: proc(st: ^Init_State, u: int, name: string) -> bool {
	v := i_u_prop_lisp(st, u, name)
	ok := !ival_is_nil(v)
	ival_destroy(&v)
	return ok
}

ai_u_see_always :: proc(st: ^Init_State, u: int) -> bool {
	return ai_uprop(st, u, "see-always") != 0
}

ai_type_can_occupy_empty_type :: proc(st: ^Init_State, u, u2: int) -> bool {
	return i_type_can_occupy_empty_type(st, u, u2)
}

ai_planning_to_hit_type_at :: proc(st: ^Init_State, slot: int, u: int, x, y: i32) -> bool {
	if !i_hu_in_play(st, slot) { return false }
	u1 := &st.units[slot]
	if !u1.plan_present { return false }
	for t in u1.tasks {
		if t.kind != i32(Task_Index.Hit_Unit) { continue }
		unit2_slot := i_find_unit_by_id(st, t.args[0])
		if !i_hu_in_play(st, unit2_slot) { continue }
		u2 := &st.units[unit2_slot]
		if u2.x == x && u2.y == y && int(u2.utype) == u { return true }
	}
	return false
}

ai_planning_to_capture_type_at :: proc(st: ^Init_State, slot: int, u: int, x, y: i32) -> bool {
	if !i_hu_in_play(st, slot) { return false }
	u1 := &st.units[slot]
	if !u1.plan_present { return false }
	for t in u1.tasks {
		if t.kind == i32(Task_Index.Hit_Unit) || t.kind == i32(Task_Index.Capture) {
			unit2_slot := i_find_unit_by_id(st, t.args[0])
			if !i_hu_in_play(st, unit2_slot) { continue }
			u2 := &st.units[unit2_slot]
			if u2.x == x && u2.y == y && int(u2.utype) == u &&
				itable_get(st, "capture-chance", int(u1.utype), u) > 0 {
				return true
			}
		}
	}
	return false
}

ai_side_planning_to_hit_type_at :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> bool {
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			if ai_planning_to_hit_type_at(st, int(s32), u, x, y) { return true }
		}
	}
	return false
}

ai_n_planning_to_hit_type_at :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> int {
	c := 0
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			if ai_planning_to_hit_type_at(st, int(s32), u, x, y) { c += 1 }
		}
	}
	return c
}

ai_side_planning_to_capture_type_at :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> bool {
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			if ai_planning_to_capture_type_at(st, int(s32), u, x, y) { return true }
		}
	}
	return false
}

ai_n_planning_to_capture_type_at :: proc(st: ^Init_State, side_slot: int, u: int, x, y: i32) -> int {
	c := 0
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			if ai_planning_to_capture_type_at(st, int(s32), u, x, y) { c += 1 }
		}
	}
	return c
}

ai_type_choose_best_hit_method :: proc(st: ^Init_State, u1, u2: int) -> i32 {
	dmgtypes := ai_type_possible_damage_methods(st, u1, u2)
	if (dmgtypes & AI_DAMAGE_TYPE_ATTACK) != 0 && (dmgtypes & AI_DAMAGE_TYPE_FIRE) == 0 {
		return AI_DAMAGE_TYPE_ATTACK
	}
	if (dmgtypes & AI_DAMAGE_TYPE_ATTACK) == 0 && (dmgtypes & AI_DAMAGE_TYPE_FIRE) != 0 {
		return AI_DAMAGE_TYPE_FIRE
	}
	if (dmgtypes & AI_DAMAGE_TYPE_ATTACK) == 0 && (dmgtypes & AI_DAMAGE_TYPE_FIRE) == 0 {
		return AI_DAMAGE_TYPE_NONE
	}
	atkdmgmax1 := ai_type_attack_damage_max(st, u1, u2)
	firedmgmax1 := ai_type_fire_damage_max(st, u1, u2)
	atkrngidl1 := ai_type_ideal_attack_range_max(st, u1, u2)
	firerngidl1 := ai_type_ideal_fire_range_max(st, u1, u2)
	hitrngmax2 := ai_type_hit_range_max(st, u2, u1)
	atkrngdelta := atkrngidl1 - hitrngmax2
	firerngdelta := firerngidl1 - hitrngmax2
	dmgdelta1 := atkdmgmax1 - firedmgmax1
	if atkrngdelta == firerngdelta {
		if dmgdelta1 >= 0 { return AI_DAMAGE_TYPE_ATTACK }
		return AI_DAMAGE_TYPE_FIRE
	} else if atkrngdelta > firerngdelta {
		if dmgdelta1 >= 0 { return AI_DAMAGE_TYPE_ATTACK }
		if (dmgdelta1 / (atkrngdelta - firerngdelta)) <= -2 { return AI_DAMAGE_TYPE_FIRE }
		return AI_DAMAGE_TYPE_ATTACK
	} else {
		if dmgdelta1 <= 0 { return AI_DAMAGE_TYPE_FIRE }
		if (dmgdelta1 / (atkrngdelta - firerngdelta)) <= -2 { return AI_DAMAGE_TYPE_ATTACK }
		return AI_DAMAGE_TYPE_FIRE
	}
}

ai_consider_shaking :: proc(st: ^Init_State, tmp_slot: int, side_slot: int, uv_idx: int, occstatus: i32) -> bool {
	if tmp_slot < 0 || tmp_slot >= len(st.units) { return false }
	unit := &st.units[tmp_slot]
	u1 := int(unit.utype)
	v := &st.sides[side_slot].unit_views[uv_idx]
	u2 := int(v.utype)
	oside_slot := cm_side_slot_by_id(st, v.siden)
	dmgmax1 := ai_type_damage_max(st, u1, u2)
	if dmgmax1 != 0 {
		tsptknocks := ai_u_hp_max(st, u2) / dmgmax1
		occknocks: i32 = 0
		occknocksbest: i32 = 0
		if occstatus == AI_STATE_DEFINITELY_HAS_OCCS {
			ov := v.occupant
			for ov >= 0 {
				ovv := &st.sides[side_slot].unit_views[ov]
				u3 := int(ovv.utype)
				occside := cm_side_slot_by_id(st, ovv.siden)
				dmgmax1 = ai_type_damage_max(st, u1, u3)
				if dmgmax1 != 0 {
					if ai_enemy_side(st, side_slot, occside) {
						occknocks += ai_u_hp_max(st, u3) / dmgmax1
					} else {
						occknocks += 2 * (ai_u_hp_max(st, u3) / dmgmax1)
					}
				}
				if occknocks >= tsptknocks { break }
				ov = ovv.nexthere
			}
			occknocksbest = occknocks
		} else if occstatus == AI_STATE_MAYBE_HAS_OCCS {
			nu := len(st.units_def.rows)
			for u3 := 0; u3 < nu; u3 += 1 {
				if !ai_type_can_occupy_empty_type(st, u3, u2) { continue }
				dmgmax1 = ai_type_damage_max(st, u1, u3)
				occknocks = 0
				if dmgmax1 != 0 { occknocks = ai_u_hp_max(st, u3) / dmgmax1 }
				if occknocks > occknocksbest { occknocksbest = occknocks }
				if occknocksbest >= tsptknocks { break }
			}
		}
		doc := ai_unit_doctrine(st, tmp_slot)
		_ = oside_slot
		if oside_slot >= 0 && oside_slot < len(st.sides) {
			// Historical uses oside->udoctrine[u2]->repair_percent.
			udid := st.sides[oside_slot].default_doctrine
			if u2 < len(st.sides[oside_slot].udoctrines) && st.sides[oside_slot].udoctrines[u2] != 0 {
				udid = st.sides[oside_slot].udoctrines[u2]
			}
			for d in st.doctrines {
				if d.id == udid { doc = d; break }
			}
		}
		if ((tsptknocks * doc.repair_percent) / 100) <= occknocksbest {
			return false
		} else {
			if occstatus == AI_STATE_MAYBE_HAS_OCCS && init_rng_probability(st, 50) {
				return false
			}
		}
	}
	return true
}

ai_score_potential_victim :: proc(st: ^Init_State, tmp_slot: int, side_slot: int,
	uv_idx: int, occstatus, victimflags: i32) -> i32 {
	unit := &st.units[tmp_slot]
	u1 := int(unit.utype)
	u2 := int(st.sides[side_slot].unit_views[uv_idx].utype)
	x := st.sides[side_slot].unit_views[uv_idx].x
	y := st.sides[side_slot].unit_views[uv_idx].y
	oside_slot := cm_side_slot_by_id(st, st.sides[side_slot].unit_views[uv_idx].siden)
	dist := i_distance(st, unit.x, unit.y, x, y)
	strikedist := ai_type_hit_range_max(st, u1, u2)
	oprange := (i_new_acp_for_turn(st, tmp_slot) * i_type_max_speed(st, u1)) / 100
	dmgtypes := ai_type_possible_damage_methods(st, u1, u2)
	if (dmgtypes & AI_DAMAGE_TYPE_ATTACK) != 0 && (dmgtypes & AI_DAMAGE_TYPE_FIRE) != 0 {
		dmgtypes = ai_type_choose_best_hit_method(st, u1, u2)
	}
	rating: i32 = 0
	baserating: i32 = 0
	rating += max(0, ai_uu_zz_bhw(st, u1, u2))
	rating += max(0, ai_uu_zz_bfw(st, u1, u2))
	if (victimflags & AI_VICTIM_CAPTURABLE) != 0 {
		rating += ai_uu_zz_bcw(st, u1, u2)
	}
	rating += ai_uprop(st, u2, "zz-csw")
	rating += ai_uprop(st, u2, "zz-esw")
	rating += ai_uprop(st, u2, "zz-osw")
	rating += ai_uprop(st, u2, "zz-dsw")
	if (victimflags & AI_VICTIM_ENCOUNTERABLE) != 0 { rating += 10000 }
	if rating <= 1 { baserating = 2 } else { baserating = rating }
	if ai_uprop(st, u2, "can-be-self") != 0 {
		if rating <= 0 { rating += baserating * 3 } else { rating *= 3 }
	}
	if rating > baserating { baserating = rating }
	if occstatus != AI_STATE_CANNOT_HAVE_OCCS {
		nu := len(st.units_def.rows)
		for u3 := 0; u3 < nu; u3 += 1 {
			rating += ai_uu_zz_btw(st, u2, u3)
		}
	}
	// Urgency bonus if enemy threatens one of our builders.
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			uslot := int(s32)
			if uslot < 0 || uslot >= len(st.units) { continue }
			u3 := int(st.units[uslot].utype)
			if ai_type_can_build(st, u3, side_slot) {
				dist2 := i_distance(st, st.units[uslot].x, st.units[uslot].y, x, y)
				strikedist2: i32 = -1
				if ai_could_damage(st, u2, u3) { strikedist2 = ai_type_hit_range_max(st, u2, u3) }
				if dist2 <= strikedist2 {
					rating += (baserating * 25) / 100
					strikedist2 = -1
					if ai_could_damage(st, u2, u3) { strikedist2 = ai_type_ideal_hit_range_max(st, u2, u3) }
					if dist2 <= strikedist2 { rating += (baserating * 50) / 100 }
				}
				if dist2 <= 1 && ai_could_capture(st, u2, u3, side_slot) {
					rating *= 2
				}
			}
		}
	}
	popularity: i32 = 0
	if ai_side_planning_to_capture_type_at(st, side_slot, u2, x, y) {
		popularity = i32(ai_n_planning_to_capture_type_at(st, side_slot, u2, x, y))
	}
	if ai_side_planning_to_hit_type_at(st, side_slot, u2, x, y) {
		popularity += i32(ai_n_planning_to_hit_type_at(st, side_slot, u2, x, y))
	}
	if ai_planning_to_capture_type_at(st, tmp_slot, u2, x, y) { popularity -= 1 }
	if ai_planning_to_hit_type_at(st, tmp_slot, u2, x, y) { popularity -= 1 }
	popularity = i_isqrt(popularity)
	if popularity != 0 && rating > 0 { rating /= popularity }
	if ai_u_cp(st, u1) != 0 {
		if ai_u_cp(st, u2) != 0 {
			rating += ((baserating * (ai_u_cp(st, u2) / ai_u_cp(st, u1)) * 50) / 100)
		}
	}
	isqrating := rating / (i_isqrt(dist) + 1)
	if oprange != 0 && dist > strikedist && (dist - strikedist) > oprange {
		rating -= baserating - baserating / (((dist - strikedist) / oprange) + 1)
	}
	if dist <= strikedist { rating += (rating * 50) / 100 }
	if rating < isqrating { rating = isqrating }
	if !ai_g_see_all(st) && !ai_u_see_always(st, u2) {
		dt := ai_g_turn(st) - st.sides[side_slot].unit_views[uv_idx].date
		if 1 < dt { rating /= dt }
	}
	_ = oside_slot
	return rating
}

AI_Victim_Ctx :: struct {
	tmp_slot: int,
	count: ^i32,
	victim_id: i32,
	victim_x: i32,
	victim_y: i32,
	victim_rating: i32,
	victim_utype: int,
	victim_sidenum: i32,
	victim_occstatus: i32,
	victim_flags: i32,
	victim_dmgtypes: i32,
}

ai_victim_here_cb :: proc(st: ^Init_State, x, y: i32, count: ^i32, data: rawptr) -> bool {
	ctx := (^AI_Victim_Ctx)(data)
	tmp_slot := ctx.tmp_slot
	if tmp_slot < 0 || tmp_slot >= len(st.units) { return false }
	unit := &st.units[tmp_slot]
	u1 := int(unit.utype)
	side_slot := int(unit.side)
	uv := i_uv_first_at(st, side_slot, x, y)
	for uv >= 0 {
		v := &st.sides[side_slot].unit_views[uv]
		u2 := int(v.utype)
		oside_slot := cm_side_slot_by_id(st, v.siden)
		victimflags: i32 = AI_VICTIM_NOTHING_SPECIAL
		if !ai_enemy_side(st, side_slot, oside_slot) { uv = i_uv_next_top(st, side_slot, uv, x, y); continue }
		if ai_uprop_lisp_not_nil(st, u2, "encounter-result") {
			victimflags |= AI_VICTIM_ENCOUNTERABLE
		}
		if !ai_could_hit(st, u1, u2) && (victimflags & AI_VICTIM_ENCOUNTERABLE) == 0 {
			uv = i_uv_next_top(st, side_slot, uv, x, y)
			continue
		}
		strikedist := ai_type_hit_range_max(st, u1, u2)
		dist := i_distance(st, unit.x, unit.y, x, y)
		if !i_u_mobile(st, u1) && dist > strikedist {
			uv = i_uv_next_top(st, side_slot, uv, x, y)
			continue
		}
		if unit.act_present {
			omoves := (econ_type_max_acp(st, u2) * i_type_max_speed(st, u2)) / 100
			moves := (unit.acp * i_type_max_speed(st, u1)) / 100
			if dist > moves {
				moves = (econ_type_max_acp(st, u1) * i_type_max_speed(st, u1)) / 100
				if moves < omoves {
					uv = i_uv_next_top(st, side_slot, uv, x, y)
					continue
				}
			}
		}
		if cm_capture_chance(st, u1, u2, oside_slot) > 0 {
			victimflags |= AI_VICTIM_CAPTURABLE
		}
		occstatus := ai_occ_status(st, side_slot, uv)
		if victimflags == 0 {
			if occstatus == AI_STATE_CANNOT_HAVE_OCCS {
				if !ai_could_destroy(st, u1, u2) {
					uv = i_uv_next_top(st, side_slot, uv, x, y)
					continue
				}
			}
		}
		if victimflags == 0 {
			if unit.occupant >= 0 && ai_could_damage(st, u2, u1) {
				uv = i_uv_next_top(st, side_slot, uv, x, y)
				continue
			}
			if ai_worth_capturing(st, side_slot, u2, oside_slot) != 0 &&
				(ai_uprop(st, u2, "advanced") != 0 || ai_type_can_build(st, u2, oside_slot)) {
				if cm_is_indep_slot(st, oside_slot) &&
					init_globals_get_int(st, "indepside-has-ai") == 0 {
					uv = i_uv_next_top(st, side_slot, uv, x, y)
					continue
				}
				if !ai_consider_shaking(st, tmp_slot, side_slot, uv, occstatus) {
					uv = i_uv_next_top(st, side_slot, uv, x, y)
					continue
				} else {
					victimflags |= AI_VICTIM_SHAKEABLE
				}
			} else {
				if !ai_could_destroy(st, u1, u2) {
					uv = i_uv_next_top(st, side_slot, uv, x, y)
					continue
				}
			}
		}
		rating := ai_score_potential_victim(st, tmp_slot, side_slot, uv, occstatus, victimflags)
		if rating > ctx.victim_rating || (rating == ctx.victim_rating && init_rng_flip_coin(st)) {
			if i_u_mobile(st, u1) && dist > strikedist &&
				ai_choose_move_direction(st, tmp_slot, x, y, max(i32(1), strikedist)) < 0 {
				uv = i_uv_next_top(st, side_slot, uv, x, y)
				continue
			}
			ctx.victim_id = v.uid
			ctx.victim_x = x
			ctx.victim_y = y
			ctx.victim_rating = rating
			ctx.victim_utype = u2
			ctx.victim_sidenum = st.sides[oside_slot].id
			ctx.victim_occstatus = occstatus
			ctx.victim_flags = victimflags
			ctx.victim_dmgtypes = ai_type_possible_damage_methods(st, u1, u2)
			if count != nil { count^ += 1 }
		}
		uv = i_uv_next_top(st, side_slot, uv, x, y)
	}
	return false
}

ai_choose_move_direction :: proc(st: ^Init_State, slot: int, x, y, range: i32) -> i32 {
	_ = range
	dirs: [6]i32
	numdirs := mv_choose_move_dirs(st, slot, x, y, true, true, true, dirs[:])
	if numdirs <= 0 {
		numdirs = mv_choose_move_dirs(st, slot, x, y, false, true, true, dirs[:])
	}
	unit := &st.units[slot]
	if numdirs <= 0 { return -1 }
	for i := 0; i < numdirs; i += 1 {
		ix, iy, ok := i_interior_point_in_dir(st, unit.x, unit.y, dirs[i])
		if !ok { continue }
		if !mv_side_thinks_it_can_put_type_at(st, int(unit.side), int(unit.utype), ix, iy) {
			continue
		}
		return dirs[i]
	}
	return -1
}

ai_go_after_victim :: proc(st: ^Init_State, slot: int, range_in: i32, broadcast: bool) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	unit := &st.units[slot]
	u1 := int(unit.utype)
	if !i_u_mobile(st, u1) && !ai_could_attack_any(st, u1) && !ai_could_fire_at_any(st, u1) {
		return false
	}
	if ai_uprop(st, u1, "zz-transport") != 0 && unit.occupant < 0 &&
		ai_uprop(st, u1, "zz-ow") < ai_uprop(st, u1, "zz-dw") {
		return false
	}
	range := range_in
	range2: i32 = st.area.maxdim
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		cons := itable_get(st, "consumption-per-move", u1, m)
		if cons <= 0 { continue }
		rsplypct := i32(50)
		if unit.side >= 0 && int(unit.side) < len(st.sides) {
			doc := ai_unit_doctrine(st, slot)
			rsplypct = doc.resupply_percent
		}
		stor := itable_get(st, "unit-storage-x", u1, m)
		supp: i64 = 0
		if m < len(unit.supply) { supp = unit.supply[m] }
		amtavail64 := supp - i64((stor * rsplypct) / 100)
		if amtavail64 < 0 { return false }
		amtavail := i32(amtavail64)
		mr64 := i64((amtavail / cons) * ai_uprop(st, u1, "move-range"))
		mr := i32(mr64)
		if mr < range2 { range2 = mr }
	}
	if range > range2 { range = range2 }
	if int(unit.transport_id) >= 0 {
		range2 = max(i32(1) if ai_could_attack_any(st, u1) else i32(0),
			ai_uprop(st, u1, "range") if ai_could_fire_at_any(st, u1) else i32(0))
		if range > range2 { range = range2 }
	}
	ctx := AI_Victim_Ctx{tmp_slot = slot}
	ai_limited_search_count(st, unit.x, unit.y, range, ai_victim_here_cb, &ctx, 5)
	if ctx.victim_rating <= 0 { return false }
	u2 := ctx.victim_utype
	x := ctx.victim_x; y := ctx.victim_y
	dist := i_distance(st, unit.x, unit.y, x, y)
	fire_sd: i32 = 0
	if ai_could_damage_by_fire(st, u1, u2) {
		fire_sd = ai_type_ideal_fire_range_max(st, u1, u2)
	}
	atk_sd: i32 = 0
	if ai_could_damage_by_attacks(st, u1, u2) {
		atk_sd = ai_type_ideal_attack_range_max(st, u1, u2)
	} else {
		atk_sd = 1
	}
	strikedist: i32 = max(fire_sd, atk_sd)
	side_slot := int(unit.side)
	oside_slot := cm_side_slot_by_id(st, ctx.victim_sidenum)
	if (ctx.victim_flags & AI_VICTIM_ENCOUNTERABLE) != 0 && ai_g_combat_model(st) == 1 &&
		i_u_mobile(st, u1) {
		ai_set_hit_unit_task(st, slot, ctx.victim_id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
		ai_push_move_to_task(st, slot, x, y, 1)
	} else if (ctx.victim_flags & AI_VICTIM_CAPTURABLE) != 0 {
		if ai_g_combat_model(st) == 1 {
			ai_set_hit_unit_task(st, slot, ctx.victim_id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
			if i_u_mobile(st, u1) && dist > 1 {
				ai_push_move_to_task(st, slot, x, y, 1)
			}
		} else if ai_could_capture_by_attacks(st, u1, u2, oside_slot) ||
			ai_could_capture_by_fire(st, u1, u2, oside_slot) {
			ai_set_hit_unit_task(st, slot, ctx.victim_id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
			if i_u_mobile(st, u1) && dist > 1 {
				ai_push_move_to_task(st, slot, x, y, 1)
			}
		} else if ai_could_capture_by_capture(st, u1, u2, oside_slot) &&
			ai_g_combat_model(st) == 0 {
			ai_set_capture_task(st, slot, ctx.victim_id, AI_CAPTURE_METHOD_ANY, AI_CAPTURE_TRIES_DFLT)
			if i_u_mobile(st, u1) && dist > 1 {
				ai_push_move_to_task(st, slot, x, y, 1)
			}
		} else {
			ai_set_move_to_task(st, slot, x, y, 1)
		}
	} else {
		if (ctx.victim_dmgtypes & AI_DAMAGE_TYPE_HIT) != 0 ||
			(ctx.victim_flags & AI_VICTIM_SHAKEABLE) != 0 {
			ai_set_hit_unit_task(st, slot, ctx.victim_id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
			if dist > strikedist {
				ai_push_move_to_task(st, slot, x, y, strikedist)
			}
		} else if i_u_mobile(st, u1) {
			ai_set_move_to_task(st, slot, x, y, 0)
		} else {
			return false
		}
	}
	_ = side_slot
	_ = broadcast
	return true
}


// ---- Turn review and strategy ----

ai_need_explorers :: proc(st: ^Init_State, side_slot: int) -> bool {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return false }
	if ai_side_see_all(st, side_slot) { return false }
	if init_globals_get_int(st, "terrain-seen") != 0 { return false }
	numsides := len(st.sides) - 1
	numcontacted := 0
	numfound := 0
	side_id := st.sides[side_slot].id
	for s := i32(1); s <= i32(numsides); s += 1 {
		if s == side_id { continue }
		if int(s) < len(ai.contacted) && ai.contacted[s] != 0 { numcontacted += 1 }
		if int(s) < len(ai.homefound) && ai.homefound[s] != 0 { numfound += 1 }
	}
	if numcontacted == 0 { return true }
	if numfound == 0 { return true }
	if numfound < numsides - 1 {
		return init_rng_probability(st, i32(max(100, 20 + (numfound * 100) / numsides)))
	}
	return init_rng_probability(st, 20)
}

ai_need_this_type_to_collect :: proc(st: ^Init_State, u: int, m: int) -> bool {
	_ = st; _ = m
	return u >= 0 && u < len(st.units_def.rows) && st.units_def.rows[u].name == "villager"
}

ai_mplayer_review_units :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	nu := len(st.units_def.rows)
	mru_numoffensive := make([]i32, nu)
	mru_numdefensive := make([]i32, nu)
	defer delete(mru_numoffensive)
	defer delete(mru_numdefensive)
	if st.ai_game_class == AI_GAMECLASS_TIME {
		for u := 0; u < nu; u += 1 {
			u2 := int(ai.develop_on[u])
			if ai.develop_status[u] == AI_RS_DEVELOP_ASSIGNED {
				found := false
				if side_slot < len(st.side_lists) {
					for s32 in st.side_lists[side_slot] {
						slot := int(s32)
						if !i_hu_in_play(st, slot) { continue }
						uu := &st.units[slot]
						if int(uu.utype) == u && uu.plan_present && uu.plan_aicontrol &&
							len(uu.tasks) > 0 && uu.tasks[0].kind == i32(Task_Index.Develop) &&
							int(uu.tasks[0].args[0]) == u2 {
							found = true
						}
					}
				}
				if !found {
					ai.develop_status[u] = AI_RS_DEVELOP_NEEDED
				}
			}
			if ai.develop_status[u] == AI_RS_DEVELOP_NEEDED &&
				ai_needs_develop(st, side_slot, u2) {
				picked := -1
				cpmin: i32 = 9999
				if side_slot < len(st.side_lists) {
					for s32 in st.side_lists[side_slot] {
						slot := int(s32)
						if !i_hu_in_play(st, slot) { continue }
						uu := &st.units[slot]
						if int(uu.utype) != u || !uu.plan_present || !uu.plan_aicontrol { continue }
						cp: i32 = 0
						occ := -1
						if len(uu.tasks) > 0 && uu.tasks[0].kind == i32(Task_Index.Build) {
							occ = econ_find_unit_to_complete(st, slot, &uu.tasks[0])
						}
						if occ >= 0 {
							cp = st.units[occ].cp -
								itable_get(st, "cp-on-creation", u, int(st.units[occ].utype))
							cppb := itable_get(st, "cp-per-build", u, u2)
							if cppb > 0 { cp /= cppb }
						}
						if cp < cpmin {
							picked = slot
							cpmin = cp
						}
					}
				}
				if picked >= 0 && ai_assign_to_develop_on(st, side_slot, picked, u2) {
					ai.develop_status[u] = AI_RS_DEVELOP_ASSIGNED
				}
			}
		}
	}
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if !i_hu_in_play(st, slot) || !ai_controlled(st, slot) { continue }
			u := &st.units[slot]
			#partial switch Plan_Type(u.plan_type) {
			case .Offensive, .Exploratory:
				ut := int(u.utype)
				if ut >= 0 && ut < nu { mru_numoffensive[ut] += 1 }
			case .Defensive:
				ut := int(u.utype)
				if ut >= 0 && ut < nu { mru_numdefensive[ut] += 1 }
			}
		}
	}
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if !i_hu_in_play(st, slot) || !ai_controlled(st, slot) { continue }
			u := &st.units[slot]
			ut := int(u.utype)
			if st.ai_game_class == AI_GAMECLASS_TIME {
				u2 := int(ai.develop_on[ut])
				if ai.develop_status[ut] == AI_RS_UPGRADE_NEEDED {
					cp: i32 = 0
					occ := -1
					if len(u.tasks) > 0 && u.tasks[0].kind == i32(Task_Index.Build) {
						occ = econ_find_unit_to_complete(st, slot, &u.tasks[0])
					}
					occ_ut := -1
					if occ >= 0 {
						occ_ut = int(st.units[occ].utype)
						cp = st.units[occ].cp - itable_get(st, "cp-on-creation", ut, occ_ut)
						cppb := itable_get(st, "cp-per-build", ut, u2)
						if cppb > 0 { cp /= cppb }
					}
					if occ >= 0 && occ_ut == u2 {
						// already upgrading
					} else if cp >= ai_uprop(st, u2, "cp") / 4 {
						// finish the build in progress first
					} else {
						ph_set_unit_plan_type(st, slot, i32(Plan_Type.Improving))
						u = &st.units[slot]
						tr_slot := ai_time_choose_transport(st, side_slot, u2, u.x, u.y)
						if tr_slot >= 0 {
							ai_set_construct_task(st, slot, u2, 1,
								st.units[tr_slot].id, u.x, u.y)
						} else {
							ai_set_construct_task(st, slot, u2, 1, -1, u.x, u.y)
						}
						u = &st.units[slot]
					}
				}
			}
			oldtheater := ai_unit_theater(st, slot)
			plan_goal := u.plan_maingoal
			if !ival_is_nil(plan_goal) {
				if ai_goal_truth(st, side_slot, plan_goal) == 100 {
					ph_force_replan(st, slot)
					ai_set_unit_theater(st, slot, nil)
				}
			}
			u = &st.units[slot]
			if Plan_Type(u.plan_type) == .Exploratory {
				th := ai_unit_theater(st, slot)
				if th != nil && th.unexplored < th.size / 10 {
					ph_force_replan(st, slot)
					ai_set_unit_theater(st, slot, nil)
				}
			}
			u = &st.units[slot]
			if Plan_Type(u.plan_type) == .Defensive && i_u_mobile(st, ut) &&
				(mru_numoffensive[ut] / 3) < mru_numdefensive[ut] &&
				(ival_is_nil(u.plan_maingoal) ||
				 (ai_goal_type_index(u.plan_maingoal) != int(AI_GOAL_UNIT_OCCUPIED) &&
				  ai_goal_type_index(u.plan_maingoal) != int(AI_GOAL_CELL_OCCUPIED))) &&
				init_rng_flip_coin(st) {
				ph_force_replan(st, slot)
			}
			_ = oldtheater
		}
	}
}

ai_decide_theater_needs :: proc(st: ^Init_State, side_slot: int, th: ^AI_Theater) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || th == nil { return }
	if th.unexplored > 0 {
		if th.unexplored > th.size / 10 { ai.explorersneeded += 1 }
		th.importance = 50
	}
}

ai_update_side_strategy :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	for th in ai.theaters {
		ai_decide_theater_needs(st, side_slot, th)
	}
}

ai_mplayer_decide_plan :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	u := &st.units[slot]
	ut := int(u.utype)
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) {
		ph_set_unit_reserve(st, slot, true, false)
		return
	}
	// If the plan still has tasks, let them run out first.
	if len(u.tasks) > 0 { return }
	// Honor any active operational role.
	r := ai_find_oprole(ai, u.id)
	if r != nil && r.type != AI_OR_NONE { return }
	// Mobile transports copy move-to tasks from occupants.
	if u.occupant >= 0 && i_u_mobile(st, ut) {
		occ := int(u.occupant)
		for occ >= 0 && occ < len(st.units) {
			next := int(st.units[occ].nexthere)
			oc := &st.units[occ]
			if oc.plan_present && len(oc.tasks) > 0 && oc.tasks[0].kind == i32(Task_Index.Move_To) {
				ai_set_move_to_task(st, slot, oc.tasks[0].args[0], oc.tasks[0].args[1], oc.tasks[0].args[3])
				return
			}
			occ = next
		}
	}
	u = &st.units[slot]
	#partial switch Plan_Type(u.plan_type) {
	case .Passive, .None:
		chances: [7]i32
		totchances: i32 = 0
		// Theater stats (historical notes unused values).
		th := ai_theater_at(st, side_slot, u.x, u.y)
		enemiestot: i32 = 0
		friendliestot: i32 = 0
		unexploredpct: i32 = 0
		if th != nil {
			for u2 := 0; u2 < len(th.numenemies); u2 += 1 { enemiestot += th.numenemies[u2] }
			friendliestot = th.allied_units
			unexploredpct = (100 * th.unexplored) / th.size
		}
		_ = enemiestot; _ = friendliestot; _ = unexploredpct
		cworth: i32 = 0
		for name in ([?]string{"zz-cw", "zz-csw", "zz-esw", "zz-dsw", "zz-osw", "zz-bcow"}) {
			cworth += ai_uprop(st, ut, name)
		}
		rslt := ai_can_construct_any(st, slot, slot)
		if rslt == RESULT_OK {
			chances[1] += cworth
			totchances += chances[1]
		} else if rslt == RESULT_NO_ACP {
			chances[0] += cworth
			totchances += chances[0]
		}
		if ai_need_explorers(st, side_slot) && ai_uprop(st, ut, "ai-explorer-worth") > 0 {
			ew := ai_uprop(st, ut, "ai-explorer-worth")
			rslt = ai_can_explore(st, slot, slot)
			if rslt == RESULT_OK {
				chances[2] += ew
				totchances += chances[2]
			} else if rslt == RESULT_NO_ACP {
				chances[0] += ew
				totchances += chances[0]
			}
		}
		ow := ai_uprop(st, ut, "zz-ow")
		if ow > 0 {
			rslt = ai_can_destroy_any(st, slot, slot)
			if rslt == RESULT_OK {
				rslt = ai_can_move(st, slot, slot)
			}
			if rslt == RESULT_OK {
				chances[3] += ow
				totchances += chances[3]
			} else if rslt == RESULT_NO_ACP {
				chances[0] += ow
				totchances += chances[0]
			}
		}
		sw := ai_uprop(st, ut, "zz-sw")
		if sw > 0 {
			rslt = ai_can_capture_any(st, slot, slot)
			if rslt == RESULT_OK {
				chances[3] += sw
				totchances += chances[3]
			} else if rslt == RESULT_NO_ACP {
				chances[0] += sw
				totchances += chances[0]
			}
		}
		tr_id := int(u.transport_id)
		tr_mobile := tr_id >= 0 && tr_id < len(st.units) && i_u_mobile(st, int(st.units[tr_id].utype))
		dw := ai_uprop(st, ut, "zz-dw")
		if dw > 0 && !tr_mobile {
			rslt = ai_can_defend_against_any(st, slot, slot)
			if rslt == RESULT_OK {
				chances[4] += dw
				totchances += chances[4]
			} else if rslt == RESULT_NO_ACP {
				chances[0] += dw
				totchances += chances[0]
			}
		}
		rslt = ai_can_change_type(st, slot)
		if rslt == RESULT_OK {
			chances[5] += 5000
			totchances += chances[5]
		} else if rslt == RESULT_NO_ACP {
			chances[0] += 5000
			totchances += chances[0]
		}
		nu := len(st.units_def.rows)
		for u2 := 0; u2 < nu; u2 += 1 {
			if !ai_could_be_occupant_of(st, u2, ut) { continue }
			pew := ai_uprop(st, u2, "ai-prod-enhancer-worth")
			if pew > 0 {
				rslt = ai_can_construct(st, slot, slot, u2)
				if rslt == RESULT_OK {
					chances[5] += pew
					totchances += chances[5]
				} else if rslt == RESULT_NO_ACP {
					chances[0] += pew
					totchances += chances[0]
				}
			}
		}
		goal, has_goal := ai_has_unsatisfied_goal(st, side_slot, AI_GOAL_HAS_MATERIAL_TYPE)
		if has_goal && ai_need_this_type_to_collect(st, ut, int(ai_goal_arg_i32(goal, 0))) {
			chances[6] += 5000
			totchances += chances[6]
		}
		luckynum := init_rng_xrandom(st, totchances)
		chosen := -1
		cum: i32 = 0
		for i := 0; i < 7; i += 1 {
			cum += chances[i]
			if luckynum < cum {
				chosen = i
				break
			}
		}
		switch chosen {
		case 0:
			ph_set_unit_reserve(st, slot, true, false)
		case 1:
			_ = ai_acquire_oprole(ai, st.units[slot].id, AI_OR_CONSTRUCTOR)
		case 2:
			ai_assign_to_exploration(st, side_slot, slot)
		case 3:
			ai_assign_to_offense(st, side_slot, slot)
		case 4:
			ai_assign_to_defense(st, side_slot, slot)
		case 5:
			ai_assign_to_improve(st, side_slot, slot)
		case 6:
			g2, ok2 := ai_has_unsatisfied_goal(st, side_slot, AI_GOAL_HAS_MATERIAL_TYPE)
			if ok2 { ai_assign_to_collection(st, side_slot, slot, int(ai_goal_arg_i32(g2, 0))) }
		case:
			ph_set_unit_reserve(st, slot, true, false)
		}
	case:
		break
	}
}


// ---- Plan adjustment and blocked-task reactions ----

ai_mplayer_adjust_plan :: proc(st: ^Init_State, side_slot: int, slot: int) -> bool {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || slot < 0 || slot >= len(st.units) { return true }
	r := ai_find_oprole(ai, st.units[slot].id)
	if r != nil && r.type != AI_OR_NONE { return true }
	u := &st.units[slot]
	ut := int(u.utype)
	if Plan_Type(u.plan_type) == .Improving && i_u_mobile(st, ut) &&
		u.plan_aicontrol && !u.plan_asleep && len(u.tasks) == 0 {
		ph_force_replan(st, slot)
		return true
	}
	u = &st.units[slot]
	if u.plan_wait && u.plan_aicontrol {
		ph_force_replan(st, slot)
		return true
	}
	u = &st.units[slot]
	if !u.plan_reserve &&
		u.plan_execs_this_turn > 10 * max(i32(1), econ_type_max_acp(st, ut)) {
		ph_set_unit_reserve(st, slot, true, false)
		return true
	}
	return true
}

ai_carryable :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if cm_could_carry(st, u2, u) && i_u_mobile(st, u2) { return true }
	}
	return false
}

ai_desired_direction_impassable :: proc(st: ^Init_State, slot: int, x, y: i32) -> bool {
	dirs: [6]i32
	numdirs := mv_choose_move_dirs(st, slot, x, y, true, false, false, dirs[:])
	u := &st.units[slot]
	numbaddirs := 0
	for i := 0; i < numdirs; i += 1 {
		x1, y1, _ := i_point_in_dir(st, u.x, u.y, dirs[i])
		t := int(i_terrain_at(st, x1, y1))
		if econ_terrain_always_impassable(st, int(u.utype), t) { numbaddirs += 1 }
	}
	return numbaddirs == numdirs
}

ai_could_be_ferried :: proc(st: ^Init_State, slot: int, x, y: i32) -> bool {
	u := &st.units[slot]
	ut := int(u.utype)
	if !ai_carryable(st, ut) { return false }
	dirs: [6]i32
	numdirs := mv_choose_move_dirs(st, slot, x, y, false, false, false, dirs[:])
	nu := len(st.units_def.rows)
	for i := 0; i < numdirs; i += 1 {
		x1, y1, _ := i_point_in_dir(st, u.x, u.y, dirs[i])
		t := int(i_terrain_at(st, x1, y1))
		for u2 := 0; u2 < nu; u2 += 1 {
			if cm_could_carry(st, u2, ut) && i_u_mobile(st, u2) &&
				!econ_terrain_always_impassable(st, u2, t) {
				return true
			}
		}
	}
	return false
}

ai_blocked_by_enemy :: proc(st: ^Init_State, slot: int, x, y: i32, shortest: bool) -> bool {
	dirs: [6]i32
	numdirs := mv_choose_move_dirs(st, slot, x, y, shortest, true, false, dirs[:])
	if numdirs == 0 { return false }
	u := &st.units[slot]
	numbaddirs := 0
	for i := 0; i < numdirs; i += 1 {
		x1, y1, _ := i_point_in_dir(st, u.x, u.y, dirs[i])
		t := i_stack_at(st, x1, y1)
		if t >= 0 && i_hu_in_play(st, t) &&
			!ai_trusted_side(st, int(u.side), int(st.units[t].side)) {
			numbaddirs += 1
		}
	}
	return numbaddirs == numdirs
}

ai_attack_blockage :: proc(st: ^Init_State, side_slot: int, slot: int, x, y: i32, shortest: bool) -> bool {
	dirs: [6]i32
	numdirs := mv_choose_move_dirs(st, slot, x, y, shortest, true, false, dirs[:])
	u := &st.units[slot]
	for i := 0; i < numdirs; i += 1 {
		x1, y1, _ := i_point_in_dir(st, u.x, u.y, dirs[i])
		t := i_stack_at(st, x1, y1)
		if t >= 0 && i_hu_in_play(st, t) &&
			!ai_trusted_side(st, int(u.side), int(st.units[t].side)) &&
			ai_uu_zz_bhw(st, int(u.utype), int(st.units[t].utype)) > 0 {
			ai_push_hit_unit_task(st, slot, st.units[t].id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
			return true
		}
	}
	_ = side_slot
	return false
}

ai_change_to_adjacent_theater :: proc(st: ^Init_State, side_slot: int, slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil || slot < 0 || slot >= len(st.units) { return }
	th := ai_unit_theater(st, slot)
	if th == nil { return }
	newtheater: ^AI_Theater = nil
	for dir := 0; dir < 6; dir += 1 {
		if th == ai.perimeters[dir] {
			if init_rng_probability(st, 20) && ai.midranges[dir] != nil {
				newtheater = ai.midranges[dir]
			} else {
				nd := i_dleft(i32(dir)) if init_rng_flip_coin(st) else i_dright(i32(dir))
				newtheater = ai.perimeters[int(nd)]
			}
			break
		}
		if th == ai.midranges[dir] {
			if init_rng_probability(st, 20) && ai.perimeters[dir] != nil {
				newtheater = ai.perimeters[dir]
			} else if init_rng_probability(st, 20) && ai.remotes[dir] != nil {
				newtheater = ai.remotes[dir]
			} else {
				nd := i_dleft(i32(dir)) if init_rng_flip_coin(st) else i_dright(i32(dir))
				newtheater = ai.midranges[int(nd)]
			}
			break
		}
		if th == ai.remotes[dir] {
			if init_rng_probability(st, 20) && ai.midranges[dir] != nil {
				newtheater = ai.midranges[dir]
			} else {
				nd := i_dleft(i32(dir)) if init_rng_flip_coin(st) else i_dright(i32(dir))
				newtheater = ai.remotes[int(nd)]
			}
			break
		}
	}
	if newtheater != nil {
		ai_assign_explorer_to_theater(st, side_slot, slot, newtheater)
	}
}

ai_build_depot_for_self :: proc(st: ^Init_State, slot: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_can_construct(st, slot, slot, u2) == RESULT_OK {
			u := &st.units[slot]
			ai_set_construct_task(st, slot, u2, 1, -1, u.x, u.y)
			return true
		}
	}
	return false
}

ai_mplayer_react_to_task_result :: proc(st: ^Init_State, side_slot: int, slot: int,
	task: Task_State, rslt: Task_Outcome) {
	if rslt == .Failed && task.kind == i32(Task_Index.Move_To) && task.retrynum > 2 {
		u := &st.units[slot]
		tx := task.args[0]; ty := task.args[1]
		if ai_desired_direction_impassable(st, slot, tx, ty) {
			if ai_could_be_ferried(st, slot, tx, ty) {
				if Plan_Type(u.plan_type) == .Exploratory {
					if init_rng_flip_coin(st) {
						ai_change_to_adjacent_theater(st, side_slot, slot)
					} else if init_rng_probability(st, 75) {
						th := ai_theater_at(st, side_slot, u.x, u.y)
						if th != nil {
							ut := int(u.utype)
							if ut < len(th.numtotransport) { th.numtotransport[ut] += 1 }
						}
						ph_set_unit_reserve(st, slot, true, false)
						ph_set_unit_waiting_for_transport(st, slot, true)
					} else {
						ai_assign_explorer_to_theater(st, side_slot, slot, ai_unit_theater(st, slot))
					}
					return
				} else if init_rng_probability(st, 75) {
					th := ai_theater_at(st, side_slot, u.x, u.y)
					if th != nil {
						ut := int(u.utype)
						if ut < len(th.numtotransport) { th.numtotransport[ut] += 1 }
					}
					ph_set_unit_reserve(st, slot, true, false)
					ph_set_unit_waiting_for_transport(st, slot, true)
					return
				}
			} else {
				if u.occupant >= 0 {
					ph_set_unit_reserve(st, slot, true, false)
					occ := int(u.occupant)
					for occ >= 0 && occ < len(st.units) {
						next := int(st.units[occ].nexthere)
						ph_wake_unit(st, occ, false)
						occ = next
					}
					return
				}
				if Plan_Type(u.plan_type) == .Exploratory && init_rng_flip_coin(st) {
					ai_change_to_adjacent_theater(st, side_slot, slot)
					return
				}
			}
			if init_rng_probability(st, 80) {
				dx := tx - u.x
				dy := ty - u.y
				fact: i32 = 50 if init_rng_flip_coin(st) else -50
				x1 := u.x - ((fact * dy) / 100)
				y1 := u.y + ((fact * dx) / 100)
				if i_inside_area(st, x1, y1) {
					ai_push_move_to_task(st, slot, x1, y1, 1)
				}
			}
			return
		} else if ai_blocked_by_enemy(st, slot, tx, ty, true) {
			if !ai_attack_blockage(st, side_slot, slot, tx, ty, true) {
				if ai_blocked_by_enemy(st, slot, tx, ty, false) {
					_ = ai_attack_blockage(st, side_slot, slot, tx, ty, false)
				}
			}
		}
		return
	}
	if rslt == .Failed && task.kind == i32(Task_Index.Resupply) && task.retrynum > 2 {
		ph_set_unit_reserve(st, slot, false, false)
		_ = ai_build_depot_for_self(st, slot)
	}
}

// ---- Transport finishing and selection ----

ai_accelerator :: proc(st: ^Init_State, u1, u2: int) -> bool {
	if cm_could_carry(st, u1, u2) && i_u_mobile(st, u1) {
		if econ_type_max_acp(st, u1) * i_type_max_speed(st, u1) >
			econ_type_max_acp(st, u2) * i_type_max_speed(st, u2) {
			nt := len(st.terrain.rows)
			for t := 0; t < nt; t += 1 {
				if econ_terrain_always_impassable(st, u1, t) &&
					!econ_terrain_always_impassable(st, u2, t) {
					return false
				}
			}
		}
		return true
	}
	return false
}

ai_accelerable :: proc(st: ^Init_State, u: int) -> bool {
	// Historical kernel/ai.c breaks out of the inner u2 loop on the first
	// accelerated type for each u1, so only that one type gets flagged.
	nu := len(st.units_def.rows)
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if ai_accelerator(st, u1, u2) {
				if u2 == u { return true }
				break
			}
		}
	}
	return false
}

ai_search_for_available_transport :: proc(st: ^Init_State, slot: int, purpose: int) -> int {
	if slot < 0 || slot >= len(st.units) { return -1 }
	unit := &st.units[slot]
	ut := int(unit.utype)
	tr0 := int(unit.transport_id)
	if tr0 >= 0 && tr0 < len(st.units) && i_u_mobile(st, int(st.units[tr0].utype)) {
		return tr0
	}
	closestdist := st.area.maxdim
	closest := -1
	theater := ai_unit_theater(st, slot)
	side_slot := int(unit.side)
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			tslot := int(s32)
			if tslot < 0 || tslot >= len(st.units) { continue }
			tr := &st.units[tslot]
			tr_ut := int(tr.utype)
			if !(i_hu_in_play(st, tslot) && i_hu_completed(st, tslot)) { continue }
			if !i_u_mobile(st, tr_ut) { continue }
			if !cm_could_carry(st, tr_ut, ut) { continue }
			if tslot == slot || !i_can_occupy_transport(st, ut, tslot) { continue }
			if !tr.act_present { continue }
			if purpose == 1 && !ai_accelerator(st, tr_ut, ut) { continue }
			if !ai_controlled(st, tslot) { continue }
			if tr.plan_present && len(tr.tasks) > 0 {
				k0 := tr.tasks[0].kind
				if k0 == i32(Task_Index.Repair) || k0 == i32(Task_Index.Resupply) ||
					(k0 == i32(Task_Index.Move_To) && len(tr.tasks) > 1 &&
					 (tr.tasks[1].kind == i32(Task_Index.Repair) ||
					  tr.tasks[1].kind == i32(Task_Index.Resupply))) {
					continue
				}
			}
			if tr.plan_present && len(tr.tasks) > 0 && tr.tasks[0].kind == i32(Task_Index.Pickup) {
				if tr.tasks[0].args[0] == unit.id { return tslot }
				continue
			}
			if tr.plan_present && len(tr.tasks) > 1 &&
				tr.tasks[0].kind == i32(Task_Index.Move_To) &&
				tr.tasks[1].kind == i32(Task_Index.Pickup) {
				if tr.tasks[1].args[0] == unit.id { return tslot }
				continue
			}
			if tr.plan_present && len(tr.tasks) > 0 && tr.occupant >= 0 &&
				tr.tasks[0].kind == i32(Task_Index.Move_To) {
				tdestx := tr.tasks[0].args[0]
				tdesty := tr.tasks[0].args[1]
				if i_distance(st, tr.x, tr.y, tdestx, tdesty) <=
					i_distance(st, unit.x, unit.y, tdestx, tdesty) {
					continue
				}
			}
			if tr.occupant >= 0 && !i_can_occupy_transport(st, ut, tslot) { continue }
			dist := i_distance(st, unit.x, unit.y, tr.x, tr.y)
			if dist < closestdist || (dist == closestdist && init_rng_flip_coin(st)) {
				closest = tslot
				closestdist = dist
			}
			if closestdist <= 1 { break }
		}
	}
	if closest >= 0 && st.units[closest].plan_present {
		tr_slot := closest
		if unit.plan_present {
			ph_set_unit_plan_type(st, tr_slot, unit.plan_type)
		}
		ai_store_goal_main(st, tr_slot, ival_nil())
		ai_push_pickup_task(st, tr_slot, slot)
		ai_push_move_to_task(st, tr_slot, unit.x, unit.y, 1)
		ai_push_occupy_task(st, slot, tr_slot)
		if theater != nil {
			ut2 := int(st.units[slot].utype)
			if ut2 < len(theater.numtotransport) { theater.numtotransport[ut2] -= 1 }
			ai_set_unit_theater(st, tr_slot, theater)
		}
		return tr_slot
	}
	return -1
}

ai_mplayer_finish_movement :: proc(st: ^Init_State, side_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	nu := len(st.units_def.rows)
	scan := false
	for th in ai.theaters {
		for u := 0; u < nu; u += 1 {
			if th.numtotransport[u] > 0 { scan = true; break }
		}
		if scan { break }
	}
	if scan {
		if side_slot < len(st.side_lists) {
			for s32 in st.side_lists[side_slot] {
				slot := int(s32)
				if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) ||
					!ai_controlled(st, slot) { continue }
				u := &st.units[slot]
				if u.plan_present && u.plan_wait_transport {
					_ = ai_search_for_available_transport(st, slot, 0)
					ph_set_unit_waiting_for_transport(st, slot, false)
				}
			}
		}
	}
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) || !ai_controlled(st, slot) { continue }
			u := &st.units[slot]
			if !u.plan_present || len(u.tasks) == 0 { continue }
			toptask := u.tasks[0]
			if toptask.kind != i32(Task_Index.Hit_Unit) &&
				toptask.kind != i32(Task_Index.Move_To) { continue }
			if u.plan_reserve || u.plan_asleep || u.plan_wait_transport { continue }
			tr := int(u.transport_id)
			if tr >= 0 && tr < len(st.units) && i_u_mobile(st, int(st.units[tr].utype)) { continue }
			dist := i_distance(st, u.x, u.y, toptask.args[0], toptask.args[1])
			ut := int(u.utype)
			if dist >= 4 * econ_type_max_acp(st, ut) && ai_accelerable(st, ut) {
				tslot := ai_search_for_available_transport(st, slot, 1)
				if tslot >= 0 {
					tr_ut := int(st.units[tslot].utype)
					ai_push_sentry_task(st, slot,
						max(i32(1), dist / max(i32(1), econ_type_max_acp(st, tr_ut))))
					ph_set_unit_waiting_for_transport(st, slot, false)
				}
			}
		}
	}
}

ai_mplayer_react_to_new_side :: proc(st: ^Init_State, side_slot: int, side2_slot: int) {
	ai := ai_side_ai(st, side_slot)
	if ai == nil { return }
	for th in ai.theaters {
		for len(th.people) < len(st.sides) { append(&th.people, 0) }
	}
	ai_estimate_strengths(st, side_slot, true, side2_slot)
}


// ---- Core AI turn driver and action reactions ----

ai_update_unit_plans :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.side_lists) { return }
	// side_lists are sorted by id (sort_units(TRUE)).
	for s32 in st.side_lists[side_slot] {
		slot := int(s32)
		if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot) && ai_controlled(st, slot)) { continue }
		if !st.units[slot].plan_present { continue }
		ai_decide_plan(st, side_slot, slot)
	}
}

ai_decide_plan :: proc(st: ^Init_State, side_slot: int, slot: int) {
	ai_mplayer_decide_plan(st, side_slot, slot)
	ai_react_to_action(st, side_slot, slot)
}

ai_mplayer_init_turn :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	s := &st.sides[side_slot]
	if !s.ingame { return }
	if !ai_side_has_units(st, side_slot) { return }
	ai := ai_side_ai(st, side_slot)
	if ai == nil {
		ai_mplayer_init_side(st, side_slot)
		ai = ai_side_ai(st, side_slot)
	}
	if ai == nil { return }
	for &r in ai.oproles { r.execs_this_turn = 0; r.fails_this_turn = 0 }
	ai_side_analyze_the_game(st, side_slot)
	if st.ai_game_class == AI_GAMECLASS_TIME {
		nu := len(st.units_def.rows)
		for u := 0; u < nu && u < len(ai.develop_status); u += 1 {
			if ai.develop_status[u] == AI_RS_DEVELOP_ASSIGNED {
				u2 := int(ai.develop_on[u])
				if !ai_needs_develop(st, side_slot, u2) {
					ai.develop_status[u] = AI_RS_UPGRADE_NEEDED
				}
			}
		}
	}
	ai_mplayer_review_goals(st, side_slot)
	if !st.sides[side_slot].ingame { return }
	ai_mplayer_review_theaters(st, side_slot)
	ai_mplayer_review_units(st, side_slot)
	ai_update_side_strategy(st, side_slot)
	ai_update_unit_plans(st, side_slot)
}

Ai_Check_Target_Ctx :: struct { side_slot: int, target_u: int, valid: bool }

ai_check_target_unit_cb :: proc(st: ^Init_State, slot: int, data: rawptr) {
	ctx := (^Ai_Check_Target_Ctx)(data)
	uu := &st.units[slot]
	if !ai_trusted_side(st, ctx.side_slot, int(uu.side)) && int(uu.utype) == ctx.target_u {
		ctx.valid = true
	}
	_ = st
}

ai_check_current_target :: proc(st: ^Init_State, side_slot: int, slot: int) {
	u := &st.units[slot]
	if !u.plan_present { return }
	agenda_idx := 0
	if len(u.tasks) > 0 && u.tasks[0].kind == i32(Task_Index.Move_To) { agenda_idx = 1 }
	if agenda_idx >= len(u.tasks) { return }
	t := u.tasks[agenda_idx]
	if t.kind != i32(Task_Index.Hit_Unit) && t.kind != i32(Task_Index.Capture) { return }
	unit3_slot := i_find_unit_by_id(st, t.args[0])
	if !i_hu_in_play(st, unit3_slot) { return }
	target_x := st.units[unit3_slot].x
	target_y := st.units[unit3_slot].y
	target_u := int(st.units[unit3_slot].utype)
	valid := false
	if ai_side_see_all(st, side_slot) {
		ctx := Ai_Check_Target_Ctx{side_slot = side_slot, target_u = target_u}
		i_stack_with_occs_iter(st, target_x, target_y, ai_check_target_unit_cb, &ctx)
		valid = ctx.valid
	} else {
		uv := i_uv_first_at(st, side_slot, target_x, target_y)
		for uv >= 0 {
			v := &st.sides[side_slot].unit_views[uv]
			es := cm_side_slot_by_id(st, v.siden)
			if !ai_trusted_side(st, side_slot, es) && int(v.utype) == target_u {
				valid = true; break
			}
			uv = i_uv_traversal_next(st, side_slot, uv, target_x, target_y)
		}
	}
	if !valid {
		ph_force_replan(st, slot)
	}
}

ai_keep_defensive_goal :: proc(st: ^Init_State, slot, unit2_slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	if !u.plan_present { return false }
	if !i_hu_in_play(st, unit2_slot) { return false }
	u2 := &st.units[unit2_slot]
	if !cm_occ_can_defend_transport(st, int(u.utype), int(u2.utype)) { return false }
	agenda_idx := 0
	if len(u.tasks) > 0 && u.tasks[0].kind == i32(Task_Index.Move_To) { agenda_idx = 1 }
	if ai_enemy_side(st, int(u.side), int(u2.side)) && agenda_idx < len(u.tasks) {
		t := u.tasks[agenda_idx]
		if t.kind == i32(Task_Index.Hit_Unit) || t.kind == i32(Task_Index.Capture) {
			unit3_slot := i_find_unit_by_id(st, t.args[0])
			if !i_hu_in_play(st, unit3_slot) { return false }
			if unit3_slot == unit2_slot { return true }
		}
		// Real capture chance with visible protection.
		chance := cm_real_capture_chance(st, slot, unit2_slot)
		if chance > 20 {
			ai_set_capture_task(st, slot, u2.id, AI_CAPTURE_METHOD_ANY, AI_CAPTURE_TRIES_DFLT)
			return true
		}
		if cm_attack_can_damage_or_capture(st, slot, unit2_slot) ||
			cm_fire_can_damage_or_capture(st, slot, unit2_slot) {
			ai_set_hit_unit_task(st, slot, u2.id, AI_HIT_METHOD_ANY, AI_HIT_TRIES_DFLT)
			return true
		}
		return false
	}
	// Own/allied transport defense garrison check.
	garrison := 0
	occ := int(u2.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		ou := &st.units[occ]
		if cm_active(st, occ) && occ != slot && ou.plan_present &&
			!ival_is_nil(ou.plan_maingoal) &&
			m9_goal_type_name(ou.plan_maingoal) == "occupy" &&
			m9_goal_arg(ou.plan_maingoal, 0) == i64(u2.id) &&
			cm_occ_can_defend_transport(st, int(ou.utype), int(u2.utype)) {
			garrison += 1
		}
		occ = next
	}
	if cm_enough_to_garrison(st, unit2_slot, garrison) { return false }
	if int(u.transport_id) != unit2_slot &&
		len(u.tasks) > 0 && u.tasks[0].kind != i32(Task_Index.Occupy) {
		ai_set_occupy_task(st, slot, unit2_slot)
		return true
	}
	return true
}

ai_assign_to_defend_unit :: proc(st: ^Init_State, slot, unit2_slot: int) {
	if slot < 0 || slot >= len(st.units) || unit2_slot < 0 || unit2_slot >= len(st.units) { return }
	ph_set_unit_plan_type(st, slot, i32(Plan_Type.Defensive))
	g := ai_goal_make(st, int(st.units[slot].side), AI_GOAL_UNIT_OCCUPIED, true, {st.units[unit2_slot].id})
	ai_store_goal_main(st, slot, g)
}

ai_u_can_make_type :: proc(st: ^Init_State, u: int) -> bool {
	return ai_uprop(st, u, "zz-cm") != 0
}

ai_maybe_defend_own_transport :: proc(st: ^Init_State, slot: int) -> bool {
	u := &st.units[slot]
	tr := int(u.transport_id)
	if tr < 0 || tr >= len(st.units) { return false }
	tu := &st.units[tr]
	if ai_u_can_make_type(st, int(tu.utype)) &&
		cm_occ_can_defend_transport(st, int(u.utype), int(tu.utype)) &&
		!cm_defended_by_occupants(st, tr) {
		ai_assign_to_defend_unit(st, slot, tr)
		return true
	}
	return false
}

ai_undefended_neighbour :: proc(st: ^Init_State, slot: int) -> int {
	u := &st.units[slot]
	side_slot := int(u.side)
	alert := i32(ai_uprop(st, int(u.utype), "ai-enemy-alert-range"))
	// for_all_cells_within_range on hex grid
	ux := u.x; uy := u.y
	x1 := ux - alert
	for x1 <= ux + alert {
		y1_start := max(uy - alert, uy - alert + ux - x1)
		y1_end := min(uy + alert, uy + alert + ux - x1)
		y1 := y1_start
		for y1 <= y1_end {
			if i_inside_area(st, x1, y1) {
				if i_terrain_view_val(st, side_slot, x1, y1) != 0 || ai_side_see_all(st, side_slot) {
					cur := i_stack_at(st, x1, y1)
					for cur >= 0 {
						next := int(st.units[cur].nexthere)
						c := &st.units[cur]
						if cm_active(st, cur) && int(c.side) == side_slot &&
							ai_u_can_make_type(st, int(c.utype)) &&
							cm_occ_can_defend_transport(st, int(u.utype), int(c.utype)) &&
							!cm_defended_by_occupants(st, cur) {
							return cur
						}
						cur = next
					}
				}
			}
			y1 += 1
		}
		x1 += 1
	}
	return -1
}

ai_maybe_defend_other_transport :: proc(st: ^Init_State, slot, unit2_slot: int) -> bool {
	u := &st.units[slot]
	u2 := &st.units[unit2_slot]
	side_slot := int(u.side)
	garrison := 0
	if side_slot >= 0 && side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			u3slot := int(s32)
			if u3slot < 0 || u3slot >= len(st.units) { continue }
			u3 := &st.units[u3slot]
			if cm_active(st, u3slot) && u3slot != slot && u3.plan_present &&
				!ival_is_nil(u3.plan_maingoal) &&
				m9_goal_type_name(u3.plan_maingoal) == "occupy" &&
				m9_goal_arg(u3.plan_maingoal, 0) == i64(u2.id) &&
				cm_occ_can_defend_transport(st, int(u3.utype), int(u2.utype)) &&
				i_distance(st, u2.x, u2.y, u3.x, u3.y) <= i_distance(st, u2.x, u2.y, u.x, u.y) {
				garrison += 1
			}
		}
	}
	if !cm_enough_to_garrison(st, unit2_slot, garrison) {
		ai_assign_to_defend_unit(st, slot, unit2_slot)
		return true
	}
	return false
}

ai_defensive_reaction :: proc(st: ^Init_State, side_slot: int, slot: int) {
	u := &st.units[slot]
	if !u.plan_present { return }
	plan_goal := u.plan_maingoal
	if !ival_is_nil(plan_goal) && ai_goal_type_index(plan_goal) == int(AI_GOAL_UNIT_OCCUPIED) {
		unit2_slot := i_find_unit_by_id(st, ai_goal_arg_i32(plan_goal, 0))
		if ai_keep_defensive_goal(st, slot, unit2_slot) { return }
		ph_force_replan(st, slot)
	}
	if ai_maybe_defend_own_transport(st, slot) { return }
	n := ai_undefended_neighbour(st, slot)
	if n >= 0 { _ = ai_maybe_defend_other_transport(st, slot, n) }
	_ = side_slot
}

ai_offensive_reaction :: proc(st: ^Init_State, side_slot: int, slot: int) {
	u := &st.units[slot]
	if !u.plan_present { return }
	ut := int(u.utype)
	plan_goal := u.plan_maingoal
	range: i32 = ai_u_tactical_range(st, ut)
	if !ival_is_nil(plan_goal) && ai_goal_type_index(plan_goal) == int(AI_GOAL_UNIT_OCCUPIED) {
		unit2_slot := i_find_unit_by_id(st, ai_goal_arg_i32(plan_goal, 0))
		if int(u.transport_id) == unit2_slot && int(u.transport_id) >= 0 { range = 1 }
		if i_hu_in_play(st, unit2_slot) && len(u.tasks) > 0 &&
			u.tasks[0].kind == i32(Task_Index.Occupy) && u.tasks[0].args[0] == st.units[unit2_slot].id {
			return
		}
	} else if !ival_is_nil(plan_goal) && ai_goal_type_index(plan_goal) == int(AI_GOAL_CELL_OCCUPIED) {
		x := ai_goal_arg_i32(plan_goal, 0); y := ai_goal_arg_i32(plan_goal, 1)
		if u.x == x && u.y == y { range = 1 }
		if i_in_area(st, x, y) && len(u.tasks) > 0 && u.tasks[0].kind == i32(Task_Index.Move_To) &&
			u.tasks[0].args[0] == x && u.tasks[0].args[1] == y { return }
	}
	if len(u.tasks) > 0 {
		k := u.tasks[0].kind
		if k == i32(Task_Index.Hit_Unit) || k == i32(Task_Index.Hit_Pos) ||
			k == i32(Task_Index.Capture) || k == i32(Task_Index.Repair) ||
			k == i32(Task_Index.Resupply) { return }
		if k == i32(Task_Index.Move_To) && len(u.tasks) > 1 {
			k2 := u.tasks[1].kind
			if k2 == i32(Task_Index.Hit_Unit) || k2 == i32(Task_Index.Hit_Pos) ||
				k2 == i32(Task_Index.Capture) || k2 == i32(Task_Index.Repair) ||
				k2 == i32(Task_Index.Resupply) { return }
		}
	}
	_ = ai_go_after_victim(st, slot, range, true)
	_ = side_slot
}

ai_react_to_action :: proc(st: ^Init_State, side_slot: int, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.plan_present { return }
	if len(u.tasks) > 0 {
		k := u.tasks[0].kind
		if k == i32(Task_Index.Repair) || k == i32(Task_Index.Resupply) { return }
		if k == i32(Task_Index.Move_To) && len(u.tasks) > 1 &&
			(u.tasks[1].kind == i32(Task_Index.Repair) || u.tasks[1].kind == i32(Task_Index.Resupply)) {
			return
		}
	}
	if !i_u_mobile(st, int(u.utype)) && len(u.tasks) > 0 && u.tasks[0].kind == i32(Task_Index.Build) {
		return
	}
	ai_check_current_target(st, side_slot, slot)
	ai_defensive_reaction(st, side_slot, slot)
	ai_offensive_reaction(st, side_slot, slot)
}

ai_run_local_ai :: proc(st: ^Init_State, when_arg: int = 1, maxplanning: int = 20) {
	_ = when_arg; _ = maxplanning
	if st.ai_num_local_ais < 0 {
		n: i32 = 0
		for si := 0; si < len(st.sides); si += 1 {
			if ai_side_has_local_ai(st, si) { n += 1 }
		}
		st.ai_num_local_ais = n
	}
	if st.ai_num_local_ais == 0 && !st.need_ai_for_new_side { return }
	if st.need_ai_for_new_side {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_side_wants_ai(st, si) && !ai_side_has_ai(st, si) {
				pl := ai_side_player(st, si)
				if pl != nil && pl.aitypename == "ai" {
					delete(pl.aitypename); pl.aitypename = strings.clone("mplayer")
				}
				if pl != nil && pl.aitypename == "mplayer" { ai_mplayer_init_side(st, si) }
			}
		}
		st.need_ai_for_new_side = false
	}
	if st.ai_need_init_turn {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_side_has_local_ai(st, si) { ai_mplayer_init_turn(st, si) }
		}
		st.ai_need_init_turn = false
	}
	if st.ai_need_planning {
		for si := 0; si < len(st.sides); si += 1 {
			if !ai_side_has_local_ai(st, si) { continue }
			if si < len(st.side_lists) {
				for s32 in st.side_lists[si] {
					slot := int(s32)
					if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot) && ai_controlled(st, slot)) { continue }
					if !st.units[slot].plan_present || st.units[slot].plan_asleep { continue }
					if i_u_prop_int(st, int(st.units[slot].utype), "acp-independent") != 0 { continue }
					ai_decide_plan(st, si, slot)
				}
			}
		}
		st.ai_need_planning = false
	}
	if len(st.advances.rows) > 0 {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_side_has_local_ai(st, si) && st.sides[si].current_advance == -3 {
				econ_ai_pick_side_research(st, si)
			}
		}
	}
	for si := 0; si < len(st.sides); si += 1 {
		if ai_side_has_local_ai(st, si) && ai_side_ai(st, si) != nil {
			ai_handle_oproles(st, si)
		}
	}
	if st.ai_taskexecs > 0 {
		for si := 0; si < len(st.sides); si += 1 {
			if !ai_side_has_local_ai(st, si) { continue }
			if si >= len(st.side_lists) { continue }
			for s32 in st.side_lists[si] {
				slot := int(s32)
				if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot) && ai_controlled(st, slot)) { continue }
				u := &st.units[slot]
				if !u.plan_present { continue }
				if u.plan_last_task.kind != i32(Task_Index.Move_To) &&
					u.plan_last_task.kind != i32(Task_Index.Resupply) { continue }
				if Task_Outcome(u.plan_last_task_outcome) != .Failed { continue }
				ai_mplayer_react_to_task_result(st, si, slot, u.plan_last_task,
					Task_Outcome(u.plan_last_task_outcome))
				ai_clear_task_outcome(st, slot)
			}
		}
	}
	if st.ai_need_action_reaction {
		for si := 0; si < len(st.sides); si += 1 {
			if !ai_side_has_local_ai(st, si) { continue }
			if si >= len(st.side_lists) { continue }
			for s32 in st.side_lists[si] {
				slot := int(s32)
				if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot) && ai_controlled(st, slot)) { continue }
				u := &st.units[slot]
				if i_distance(st, u.x, u.y, st.ai_latest_action_x, st.ai_latest_action_y) <=
					ai_u_tactical_range(st, int(u.utype)) {
					ai_react_to_action(st, si, slot)
				}
			}
		}
		st.ai_need_action_reaction = false
	}
	for si := 0; si < len(st.sides); si += 1 {
		if !ai_side_has_local_ai(st, si) || st.sides[si].finished_turn { continue }
		// run_ai_plan_adjust iterates side action vector.
		if si >= len(st.action_vectors) { continue }
		for s32 in st.action_vectors[si] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			if !ai_controlled(st, slot) { continue }
			if i_u_prop_int(st, int(st.units[slot].utype), "acp-independent") != 0 { continue }
			if !ai_mplayer_adjust_plan(st, si, slot) { break }
		}
	}
	if st.ai_need_finish_movement {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_side_has_local_ai(st, si) { ai_mplayer_finish_movement(st, si) }
		}
		st.ai_need_finish_movement = false
	}
}
