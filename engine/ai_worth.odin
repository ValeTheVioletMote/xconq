package engine

import "core:strings"

import "mercurius:gdl"

// M11 shared AI state, unit/type worth caches, and deterministic assessment
// predicates ported from kernel/ai.c, kernel/aiunit.cc, kernel/aiunit2.cc,
// kernel/aiutil.c, kernel/combat.c, kernel/actions.c, and kernel/move.c.

AI_STATE_CANNOT_HAVE_OCCS :: i32(0)
AI_STATE_MAYBE_HAS_OCCS :: i32(1)
AI_STATE_DEFINITELY_HAS_OCCS :: i32(2)
AI_STATE_DEFINITELY_HAS_NO_OCCS :: i32(3)

AI_VICTIM_NOTHING_SPECIAL :: i32(0)
AI_VICTIM_CAPTURABLE :: i32(1)
AI_VICTIM_SHAKEABLE :: i32(2)
AI_VICTIM_ENCOUNTERABLE :: i32(4)

AI_DAMAGE_TYPE_NONE :: i32(0)
AI_DAMAGE_TYPE_ATTACK :: i32(1)
AI_DAMAGE_TYPE_FIRE :: i32(2)
AI_DAMAGE_TYPE_HIT :: i32(3)

AI_GAMECLASS_NONE :: i32(0)
AI_GAMECLASS_STANDARD :: i32(1)
AI_GAMECLASS_TIME :: i32(2)
AI_GAMECLASS_ADVANCED :: i32(3)

AI_GOAL_NO :: i32(0)
AI_GOAL_VICINITY_KNOWN :: i32(1)
AI_GOAL_POSITIONS_KNOWN :: i32(2)
AI_GOAL_CELL_OCCUPIED :: i32(3)
AI_GOAL_UNIT_OCCUPIED :: i32(4)
AI_GOAL_COLONIZE :: i32(5)
AI_GOAL_VICINITY_HELD :: i32(6)
AI_GOAL_HAS_UNIT_TYPE :: i32(7)
AI_GOAL_HAS_UNIT_TYPE_NEAR :: i32(8)
AI_GOAL_HAS_MATERIAL_TYPE :: i32(9)
AI_GOAL_KEEP_FORMATION :: i32(10)

AI_MAX_GOALS :: 30
AI_MAX_THEATERS :: 98
AI_RS_DEVELOP_NEEDED :: i32(4)
AI_RS_DEVELOP_ASSIGNED :: i32(3)
AI_RS_UPGRADE_NEEDED :: i32(1)

AI_HIT_METHOD_ANY :: i32(1 | 2 | 4 | 8 | 16)
AI_HIT_TRIES_DFLT :: i32(3)
AI_CAPTURE_METHOD_ANY :: i32(1 | 2 | 4 | 8 | 22 | 50)
AI_CAPTURE_TRIES_DFLT :: i32(3)

AI_Theater :: struct {
	id:                i32,
	name:              string,
	x, y:              i32,
	xmin, ymin:        i32,
	xmax, ymax:        i32,
	size:              i32,
	importance:        i32,
	allied_units:      i32,
	makers:            i32,
	unexplored:        i32,
	allied_bases:      i32,
	border:            i32,
	reinforce:         i32,
	numassigned:       [dynamic]i32,
	numneeded:         [dynamic]i32,
	numtotransport:    [dynamic]i32,
	numenemies:        [dynamic]i32,
	numsuspected:      [dynamic]i32,
	numsuspectedmax:   [dynamic]i32,
	people:            [dynamic]i32,
	enemystrengthmin:  i32,
	enemystrengthmax:  i32,
	units_lost:        i32,
}

AI_OpRole :: struct {
	id:    i32,
	type:  i32,
	execs_this_turn: i32,
	fails_this_turn: i32,
}

// Historical mplayer Strategy fields are C short arrays. Arithmetic promotes
// to int, then assignment back to short truncates/sign-extends.
ai_short :: proc(v: i32) -> i32 {
	x := v & 0xffff
	if x >= 0x8000 { x -= 0x10000 }
	return x
}

AI_State :: struct {
	// mplayer Strategy
	trytowin:                         bool,
	report_not_understood:            bool,
	creationdate:                     i32,
	strengths:                        [dynamic][dynamic]i32,
	alstrengths:                      [dynamic][dynamic]i32,
	points:                           [dynamic]i32,
	alpoints:                         [dynamic]i32,
	initial_strengths_computed:       bool,
	strengths0:                       [dynamic][dynamic]i32,
	alstrengths0:                     [dynamic][dynamic]i32,
	points0:                          [dynamic]i32,
	alpoints0:                        [dynamic]i32,
	contacted:                        [dynamic]i32,
	homefound:                        [dynamic]i32,
	analyzegame:                      bool,
	theaters:                         [dynamic]^AI_Theater, // head-first list order
	theatertable:                     [dynamic]^AI_Theater,
	numtheaters:                      i32,
	areatheaters:                     [dynamic]i32,
	homefront:                        ^AI_Theater,
	perimeters:                       [6]^AI_Theater,
	midranges:                        [6]^AI_Theater,
	remotes:                          [6]^AI_Theater,
	numgoals:                         i32,
	goals:                            [dynamic]I_Val,
	explorersneeded:                  i32,
	terrainguess:                     [dynamic]i32,
	actualmix:                        [dynamic]i32,
	expectedmix:                      [dynamic]i32,
	idealmix:                         [dynamic]i32,
	develop_status:                   [dynamic]i32,
	develop_on:                       [dynamic]i32,
	oproles:                          [dynamic]AI_OpRole,
	saved_state_valid:                bool,
}

AI_Tmp :: struct {
	unit_slot:     int,
	unit_type:     int,
	side_slot:     int,
	mtype:         int,
	utype:         int,
	sidenum:       i32,
	victim_id:     i32,
	victim_x:      i32,
	victim_y:      i32,
	victim_rating: i32,
	victim_utype:  int,
	victim_sidenum:i32,
	victim_flags:  i32,
	victim_dmgtypes:i32,
	victim_occstatus:i32,
}

ai_state_destroy :: proc(ai: ^AI_State) {
	if ai == nil { return }
	for t in ai.theaters { ai_theater_destroy(t) }
	delete(ai.theaters)
	delete(ai.theatertable)
	delete(ai.areatheaters)
	delete(ai.contacted)
	delete(ai.homefound)
	for &g in ai.goals { ival_destroy(&g) }
	delete(ai.goals)
	delete(ai.oproles)
	delete(ai.points)
	delete(ai.alpoints)
	delete(ai.points0)
	delete(ai.alpoints0)
	for a in ai.strengths { delete(a) }
	delete(ai.strengths)
	for a in ai.alstrengths { delete(a) }
	delete(ai.alstrengths)
	for a in ai.strengths0 { delete(a) }
	delete(ai.strengths0)
	for a in ai.alstrengths0 { delete(a) }
	delete(ai.alstrengths0)
	delete(ai.terrainguess)
	delete(ai.actualmix)
	delete(ai.expectedmix)
	delete(ai.idealmix)
	delete(ai.develop_status)
	delete(ai.develop_on)
	free(ai)
}

ai_theater_destroy :: proc(t: ^AI_Theater) {
	if t == nil { return }
	if len(t.name) > 0 { delete(t.name) }
	delete(t.numassigned)
	delete(t.numneeded)
	delete(t.numtotransport)
	delete(t.numenemies)
	delete(t.numsuspected)
	delete(t.numsuspectedmax)
	delete(t.people)
	free(t)
}

ai_theater_create :: proc(ai: ^AI_State, nu: int) -> ^AI_Theater {
	if ai.numtheaters > AI_MAX_THEATERS { return nil }
	t := new(AI_Theater)
	t.id = ai.numtheaters
	ai.numtheaters += 1
	t.name = strings.clone("?")
	t.numassigned = make([dynamic]i32, nu)
	t.numneeded = make([dynamic]i32, nu)
	t.numtotransport = make([dynamic]i32, nu)
	t.numenemies = make([dynamic]i32, nu)
	t.numsuspected = make([dynamic]i32, nu)
	t.numsuspectedmax = make([dynamic]i32, nu)
	// Prepend to head-first list matching historical linked-list order.
	append(&ai.theaters, t)
	for i := len(ai.theaters) - 1; i > 0; i -= 1 {
		ai.theaters[i] = ai.theaters[i - 1]
	}
	ai.theaters[0] = t
	for i32(len(ai.theatertable)) <= t.id { append(&ai.theatertable, nil) }
	ai.theatertable[t.id] = t
	return t
}

// ---- Property helpers and RNG aliases ----

ai_uprop_default :: proc(name: string) -> i32 {
	v, _ := gdl.type_int_default(.Unit, name)
	return i32(v)
}

ai_uprop :: proc(st: ^Init_State, u: int, name: string) -> i32 {
	return i32(i_u_prop_int(st, u, name))
}

ai_uprop_set :: proc(st: ^Init_State, u: int, name: string, v: i32) {
	// Historical Utype integer properties are C shorts; AI worth calculations
	// deliberately overflow before normalization, so preserve short wraparound.
	itypes_set_int(&st.units_def, i32(u), name, i64(i16(v)))
}

ai_tprop :: proc(st: ^Init_State, t: int, name: string) -> i32 {
	return i32(i_t_prop_int(st, t, name))
}

ai_mprop :: proc(st: ^Init_State, m: int, name: string) -> i32 {
	return i32(i_m_prop_int(st, m, name))
}

ai_tab :: proc(st: ^Init_State, name: string, a, b: int) -> i32 {
	return itable_get(st, name, a, b)
}

ai_g_see_all :: proc(st: ^Init_State) -> bool {
	return init_globals_get_int(st, "see-all") != 0 || st.view_sim.see_all
}

ai_g_turn :: proc(st: ^Init_State) -> i32 {
	return i32(init_globals_get_int(st, "turn"))
}

ai_g_combat_model :: proc(st: ^Init_State) -> i32 {
	return i32(init_globals_get_int(st, "combat-model"))
}

ai_g_backdrop_model :: proc(st: ^Init_State) -> i32 {
	return i32(init_globals_get_int(st, "backdrop-model"))
}

ai_norm_pm :: proc(n, maxv, range: i32) -> i32 {
	if maxv == 0 { return 0 }
	return (n * range) / maxv
}

ai_radius_covers_n_cells :: proc(dist: i32) -> i32 {
	return 1 + (((dist + 1) * dist * 3))
}

ai_dice1_roll_min :: proc(raw: i32) -> i32 {
	nd, _, off, _ := cm_dice1_parts(raw)
	return (off if off > 0 else 0) + nd
}

ai_dice1_roll_mean :: proc(raw: i32) -> i32 {
	nd, die, off, _ := cm_dice1_parts(raw)
	return (off if off > 0 else 0) + nd + ((die - 1) / 2) * nd
}

ai_dice1_roll_max :: proc(raw: i32) -> i32 {
	nd, die, off, _ := cm_dice1_parts(raw)
	return (off if off > 0 else 0) + nd * die
}

ai_average_damage :: proc(st: ^Init_State, damage: i32, defender: int) -> i32 {
	avg := ai_dice1_roll_mean(damage)
	hp := ai_uprop(st, defender, "hp-max")
	if avg > hp { avg = hp }
	return avg
}

// ---- Combat/unit capability predicates ----

ai_could_see :: proc(st: ^Init_State, u: int) -> bool {
	return ai_uprop(st, u, "vision-range") >= 0
}

ai_type_can_have_occs :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if econ_u_can_carry(st, u, u2) { return true }
	}
	return false
}

ai_could_be_occupant_of :: proc(st: ^Init_State, u, u2: int) -> bool {
	if ai_uprop(st, u2, "occupant-total-max") == 0 { return false }
	om := i_uu_occ_max(st, u2, u)
	if om == 0 { return false }
	vol := i_uu_size(st, u, u2)
	if vol < i_u_capacity(st, u2) { return true }
	if vol < i_uu_capacity_x(st, u2, u) { return true }
	return false
}

ai_could_be_occupant :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_be_occupant_of(st, u, u2) { return true }
	}
	return false
}

ai_could_attack :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_attack(st, u, u2)
}

// Preserve the historical cache bug in kernel/combat.c: could_attack_any
// fills a process-global p_could table once, using the first u passed and
// writing p_could[u2] = could_attack(first_u, u2).  Later calls return
// p_could[u] = could_attack(first_u, u).  could_fire_at_any's inner loop
// leaves p_could[u2] = could_fire_at(u2, numutypes-1).
ai_could_attack_any :: proc(st: ^Init_State, u: int) -> bool {
	if u < 0 || u >= len(st.units_def.rows) { return false }
	if !st.ai_could_attack_any_init {
		st.ai_could_attack_any_init = true
		st.ai_could_attack_any_first_u = u
	}
	return cm_could_attack(st, st.ai_could_attack_any_first_u, u)
}

ai_could_fire_at_any :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	if nu <= 0 || u < 0 || u >= nu { return false }
	return cm_could_fire_at(st, u, nu - 1)
}

ai_could_hit :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_attack(st, u, u2) || cm_could_fire_at(st, u, u2) ||
		cm_could_damage_by_detonation(st, u, u2)
}

ai_could_fire_at :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_fire_at(st, u, u2)
}

ai_could_capture :: proc(st: ^Init_State, u, u2, oside: int) -> bool {
	return cm_could_capture(st, u, u2, oside)
}

ai_could_capture_any :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	model := ai_g_combat_model(st)
	for u2 := 0; u2 < nu; u2 += 1 {
		cap := itable_get(st, "capture-chance", u, u2)
		indep := itable_get(st, "independent-capture-chance", u, u2)
		if indep == -1 { indep = cap }
		if model == 0 {
			if (cm_acp_to_attack(st, u, u2) > 0 || cm_acp_to_capture(st, u, u2) > 0) &&
				(cap > 0 || indep > 0) { return true }
		} else if model == 1 {
			if cm_acp_to_attack(st, u, u2) > 0 && (cap > 0 || indep > 0) { return true }
		}
	}
	return false
}

ai_could_damage_by_fire :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_fire_at(st, u, u2) && cm_fire_damage(st, u, u2) > 0
}

ai_could_damage_by_attacks :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_attack(st, u, u2) && itable_get(st, "damage", u, u2) > 0
}

ai_could_damage_by_combat :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage_by_fire(st, u, u2) || ai_could_damage_by_attacks(st, u, u2)
}

ai_could_damage_by_detonations :: proc(st: ^Init_State, u, u2: int) -> bool {
	return itable_get(st, "detonation-damage-at", u, u2) != 0 ||
		itable_get(st, "detonation-damage-adjacent", u, u2) != 0
}

ai_could_damage :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage_by_combat(st, u, u2) || ai_could_damage_by_detonations(st, u, u2)
}

ai_could_damage_any :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_damage(st, u, u2) { return true }
	}
	return false
}

ai_could_destroy_by_fire :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage_by_fire(st, u, u2) && itable_get(st, "hp-min", u, u2) == 0
}

ai_could_destroy_by_attacks :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage_by_attacks(st, u, u2) && itable_get(st, "hp-min", u, u2) == 0
}

ai_could_destroy_by_detonations :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage_by_detonations(st, u, u2) && itable_get(st, "hp-min", u, u2) == 0
}

ai_could_destroy :: proc(st: ^Init_State, u, u2: int) -> bool {
	return ai_could_damage(st, u, u2) && itable_get(st, "hp-min", u, u2) == 0
}

ai_could_counterattack :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_attack(st, u, u2) && itable_get(st, "counterattack", u2, u) > 0
}

ai_could_countercapture :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	return cm_could_capture(st, u, u2, side_slot) && itable_get(st, "countercapture", u2, u) > 0
}

ai_could_capture_by_fire :: proc(st: ^Init_State, u, u2, oside: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_fire(st, u) == 0 { return false }
	if ai_g_combat_model(st) == 1 { return false }
	if cm_fire_hit_chance(st, u, u2) != 0 {
		return cm_capture_chance(st, u, u2, oside) > 0
	}
	return false
}

ai_could_capture_by_attacks :: proc(st: ^Init_State, u, u2, oside: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_attack(st, u, u2) == 0 { return false }
	model := ai_g_combat_model(st)
	if model == 1 && ai_uprop(st, u, "attack") == 0 { return false }
	if (model == 0 && itable_get(st, "hit-chance", u, u2) == 0) && model != 1 { return false }
	if model == 0 || model == 1 {
		return cm_capture_chance(st, u, u2, oside) > 0
	}
	return false
}

ai_could_capture_by_capture :: proc(st: ^Init_State, u, u2, oside: int) -> bool {
	if !cm_acp_indep(st, u) && cm_acp_to_capture(st, u, u2) == 0 { return false }
	if ai_g_combat_model(st) == 1 { return false }
	return cm_capture_chance(st, u, u2, oside) > 0
}

ai_could_overwatch_against :: proc(st: ^Init_State, u, u2: int) -> bool {
	return cm_could_fire_at(st, u, u2) && itable_get(st, "zoo-range", u, u2) > 0
}

ai_could_overwatch_against_and_defeat :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	return ai_could_overwatch_against(st, u, u2) &&
		(ai_could_destroy_by_fire(st, u, u2) || ai_could_capture_by_fire(st, u, u2, side_slot))
}

ai_could_defeat_by_fire :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	return ai_could_destroy_by_fire(st, u, u2) || ai_could_capture_by_fire(st, u, u2, side_slot)
}

ai_could_defeat_by_attacks :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	return ai_could_destroy_by_attacks(st, u, u2) || ai_could_capture_by_attacks(st, u, u2, side_slot)
}

ai_could_defeat_by_counterattacks :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	return ai_could_counterattack(st, u, u2) && ai_could_defeat_by_attacks(st, u, u2, side_slot)
}

ai_could_prevent_capture_of :: proc(st: ^Init_State, u, u2: int) -> bool {
	if ai_could_be_occupant_of(st, u, u2) {
		if init_globals_get_int(st, "protection-resists-capture") != 0 {
			if itable_get(st, "protection", u, u2) == 0 { return true }
		}
		if itable_get(st, "occupant-allows-capture-of", u, u2) == 0 { return true }
	}
	if init_globals_get_int(st, "protection-resists-capture") != 0 {
		if itable_get(st, "stack-protection", u, u2) == 0 { return true }
		if itable_get(st, "cellwide-protection-for", u, u2) == 0 { return true }
	}
	if itable_get(st, "stack-neighbor-allows-capture-of", u, u2) == 0 { return true }
	if itable_get(st, "any-neighbor-allows-capture-of", u, u2) == 0 { return true }
	return false
}

ai_could_prevent_capture_by :: proc(st: ^Init_State, u, u2: int) -> bool {
	if itable_get(st, "occupant-allows-capture-by", u, u2) == 0 { return true }
	if itable_get(st, "stack-neighbor-allows-capture-by", u, u2) == 0 { return true }
	if init_globals_get_int(st, "protection-resists-capture") != 0 {
		if itable_get(st, "cellwide-protection-against", u, u2) == 0 { return true }
	}
	if itable_get(st, "any-neighbor-allows-capture-by", u, u2) == 0 { return true }
	return false
}

ai_could_defend_against :: proc(st: ^Init_State, u, u2, side_slot: int) -> bool {
	if ai_could_overwatch_against_and_defeat(st, u, u2, side_slot) { return true }
	if ai_could_defeat_by_counterattacks(st, u, u2, side_slot) { return true }
	if ai_could_countercapture(st, u, u2, side_slot) { return true }
	if ai_could_prevent_capture_by(st, u, u2) { return true }
	return false
}

ai_could_defend_against_any :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_could_defend_against(st, u, u2, si) { return true }
		}
	}
	return false
}

ai_could_explore :: proc(st: ^Init_State, u: int) -> bool {
	return ai_uprop(st, u, "vision-range") > -1 && i_u_mobile(st, u)
}

ai_could_colonize :: proc(st: ^Init_State, u: int) -> bool {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if !econ_could_create(st, u, u2) { continue }
		for u3 := 0; u3 < nu; u3 += 1 {
			if econ_could_create(st, u2, u3) { return true }
		}
	}
	return false
}

ai_could_change_type_to :: proc(st: ^Init_State, u, u2: int) -> bool {
	return econ_could_change_type_to(st, u, u2)
}

ai_could_change_type :: proc(st: ^Init_State, u: int) -> bool {
	if ai_uprop(st, u, "auto-upgrade-to") >= 0 { return true }
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_change_type_to(st, u, u2) { return true }
	}
	return false
}

ai_could_repair :: proc(st: ^Init_State, u, u2: int) -> bool {
	return econ_could_repair_type(st, u, u2)
}

// ---- Timing/range helpers from aiutil.c ----

ai_type_attack_damage_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !ai_could_damage_by_attacks(st, u, u2) { return 0 }
	return ai_dice1_roll_max(itable_get(st, "damage", u, u2))
}

ai_type_attack_damage_min :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !ai_could_damage_by_attacks(st, u, u2) { return 0 }
	return ai_dice1_roll_min(itable_get(st, "damage", u, u2))
}

ai_type_fire_damage_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !ai_could_damage_by_fire(st, u, u2) { return 0 }
	return ai_dice1_roll_max(cm_fire_damage(st, u, u2))
}

ai_type_fire_damage_min :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !ai_could_damage_by_fire(st, u, u2) { return 0 }
	return ai_dice1_roll_min(cm_fire_damage(st, u, u2))
}

ai_type_damage_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	a := ai_type_attack_damage_max(st, u, u2)
	b := ai_type_fire_damage_max(st, u, u2)
	return a if a > b else b
}

ai_type_hit_range_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	a := cm_attack_range(st, u, u2)
	b := cm_fire_range(st, u, u2)
	return a if a > b else b
}

ai_type_ideal_attack_range_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return cm_attack_range(st, u, u2)
}

ai_type_ideal_fire_range_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if ai_g_combat_model(st) == 0 {
		falloff := ai_uprop(st, u, "hit-falloff-range")
		rng := ai_uprop(st, u, "range")
		rmin := ai_uprop(st, u, "range-min")
		if falloff < rng {
			if falloff >= rmin { return falloff }
			return rmin
		}
		return rng
	}
	return 0
}

ai_type_ideal_hit_range_max :: proc(st: ^Init_State, u, u2: int) -> i32 {
	a := ai_type_ideal_attack_range_max(st, u, u2)
	b := ai_type_ideal_fire_range_max(st, u, u2)
	return a if a > b else b
}

ai_type_possible_damage_methods :: proc(st: ^Init_State, u, u2: int) -> i32 {
	d := AI_DAMAGE_TYPE_NONE
	if ai_could_damage_by_attacks(st, u, u2) { d |= AI_DAMAGE_TYPE_ATTACK }
	if ai_could_damage_by_fire(st, u, u2) { d |= AI_DAMAGE_TYPE_FIRE }
	return d
}

ai_occ_status :: proc(st: ^Init_State, side_slot, uv_idx: int) -> i32 {
	if uv_idx < 0 || side_slot < 0 || side_slot >= len(st.sides) { return AI_STATE_CANNOT_HAVE_OCCS }
	v := &st.sides[side_slot].unit_views[uv_idx]
	u2 := int(v.utype)
	if !ai_type_can_have_occs(st, u2) { return AI_STATE_CANNOT_HAVE_OCCS }
	if ai_g_see_all(st) || ai_uprop(st, u2, "see-occupants") != 0 {
		if v.occupant >= 0 { return AI_STATE_DEFINITELY_HAS_OCCS }
		if ai_g_see_all(st) { return AI_STATE_DEFINITELY_HAS_NO_OCCS }
		return AI_STATE_MAYBE_HAS_OCCS
	}
	return AI_STATE_MAYBE_HAS_OCCS
}

// ---- Unit type worth calculations (aiunit2.cc / ai.c) ----

ai_seer_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	worth: i32 = 0
	if ai_could_see(st, u) {
		vr := ai_uprop(st, u, "vision-range")
		for u2 := 0; u2 < nu; u2 += 1 {
			w := min(i32(100), itable_get(st, "see-chance-at", u, u2))
			worth += w
			if vr > 0 {
				worth += 6 * min(i32(100), itable_get(st, "see-chance-adjacent", u, u2))
			}
			if vr > 1 {
				worth += (ai_radius_covers_n_cells(vr) - 7) *
					min(i32(100), itable_get(st, "see-chance", u, u2))
			}
			if itable_get(st, "see-mistake-chance", u, u2) > 0 &&
				itable_get(st, "see-mistake-range-min", u, u2) <= vr {
				worth -= (ai_radius_covers_n_cells(vr) -
					ai_radius_covers_n_cells(itable_get(st, "see-mistake-range-min", u, u2))) *
					(itable_get(st, "see-mistake-chance", u, u2) / 200)
			}
		}
		worth = max(0, worth / 100)
		nighteffect: i32 = 0
		for t := 0; t < nt; t += 1 {
			nighteffect += min(i32(100), itable_get(st, "vision-night-effect", u, t))
		}
		if nt > 0 { nighteffect /= i32(nt) }
		worth -= ((worth / 2) * (100 - nighteffect)) / 100
		worth = max(0, worth)
	} else {
		worth = 0
	}
	return max(0, worth)
}

ai_acp_max_wo_effects :: proc(st: ^Init_State, u: int) -> i32 {
	return econ_acp_max_wo_effects(st, u)
}

ai_acp_per_turn_max_wo_effects :: proc(st: ^Init_State, u: int) -> i32 {
	return econ_acp_per_turn_max_wo_effects(st, u)
}

ai_speed_max_wo_effects :: proc(st: ^Init_State, u: int) -> i32 {
	if !i_u_mobile(st, u) { return 0 }
	speed := ai_uprop(st, u, "speed")
	speed = min(speed, ai_uprop(st, u, "speed-max"))
	speed = max(speed, ai_uprop(st, u, "speed-min"))
	return speed
}

ai_mp_per_turn_max :: proc(st: ^Init_State, u: int) -> i32 {
	if !i_u_mobile(st, u) { return 0 }
	acpmax := ai_acp_per_turn_max_wo_effects(st, u)
	if cm_acp_indep(st, u) || acpmax <= 0 { return 0 }
	speedmax := ai_speed_max_wo_effects(st, u)
	return ((acpmax * speedmax) / 100) + ai_uprop(st, u, "free-mp")
}

ai_moves_per_turn_max :: proc(st: ^Init_State, u, t: int) -> i32 {
	if !i_u_mobile(st, u) { return 0 }
	mpmax := ai_mp_per_turn_max(st, u)
	cost := itable_get(st, "mp-to-enter-terrain", u, t) +
		itable_get(st, "mp-to-leave-terrain", u, t)
	if cost <= 0 { return mpmax }
	return mpmax / cost
}

ai_move_range_max_on :: proc(st: ^Init_State, u, t, m: int, amt: i32) -> i32 {
	if !i_u_mobile(st, u) { return -1 }
	bc := itable_get(st, "base-consumption", u, m)
	cpm := itable_get(st, "consumption-per-move", u, m)
	if bc <= 0 || cpm <= 0 { return 0x7fffffff }
	if !cm_could_be_on(st, u, t) { return -1 }
	ptivity := itable_get(st, "productivity", u, t)
	ptivity = max(ptivity, itable_get(st, "productivity-min", u, m))
	ptivity = min(ptivity, itable_get(st, "productivity-max", u, m))
	netprod := (itable_get(st, "base-production", u, m) * ptivity * 2) / 100
	netprod -= bc
	moves := ai_moves_per_turn_max(st, u, t)
	consump := netprod + moves * cpm
	if consump == 0 { return 0x7fffffff }
	rng := (amt / consump) * moves * ai_uprop(st, u, "move-range")
	rem := amt % consump
	if rem != 0 {
		rng += (rem / cpm) * ai_uprop(st, u, "move-range")
	}
	return rng
}

ai_move_range_max :: proc(st: ^Init_State, u, t: int, amts: []i32) -> i32 {
	if !i_u_mobile(st, u) { return -1 }
	if !cm_could_be_on(st, u, t) { return -1 }
	rng: i32 = 0x7fffffff
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		amt: i32 = -1
		if len(amts) > m { amt = amts[m] }
		if amt < 0 {
			if itable_get(st, "takes-from-treasury", u, m) != 0 {
				amt = i32(init_globals_get_int(st, "treasury-size"))
			} else {
				amt = itable_get(st, "unit-storage-x", u, m)
			}
		}
		r := ai_move_range_max_on(st, u, t, m, amt)
		if r < rng { rng = r }
	}
	return rng
}

ai_mover_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	worth: i32 = 0
	if mv_could_move(st, u, u) {
		mp: i32 = 0
		if !cm_acp_indep(st, u) {
			speed := ai_uprop(st, u, "speed")
			if speed > 0 {
				mp = (ai_uprop(st, u, "acp-per-turn") * speed) / 100
			}
			mp += ai_uprop(st, u, "free-mp")
		}
		movesmax: i32 = 0x7fffffff
		for m := 0; m < nm; m += 1 {
			cpm := itable_get(st, "consumption-per-move", u, m)
			if cpm > 0 {
				stor := itable_get(st, "unit-storage-x", u, m)
				if stor > 0 && itable_get(st, "takes-from-treasury", u, m) == 0 {
					q := stor / cpm
					if q < movesmax { movesmax = q }
				}
			}
		}
		movesmean: i32 = 0
		if !cm_acp_indep(st, u) {
			arr := make([]i32, nt)
			defer delete(arr)
			movesmean = 0
			availtcount: i32 = 0
			for t := 0; t < nt; t += 1 {
				if i_t_is_cell(st, t) || i_t_is_coating(st, t) {
					leav := itable_get(st, "mp-to-leave-terrain", u, t)
					ent := itable_get(st, "mp-to-enter-terrain", u, t)
					if leav < 0 { arr[t] = 0 }
					else if ent < 0 { arr[t] = 0 }
					else if ent > 0 || leav > 0 { arr[t] = mp / (ent + leav) }
					else { arr[t] = mp }
				} else if i_t_is_connection(st, t) || i_t_is_border(st, t) {
					trav := itable_get(st, "mp-to-traverse", u, t)
					if trav > 0 { arr[t] = mp / trav }
					else if trav < 0 { arr[t] = 0 }
					else { arr[t] = mp }
				}
			}
			for t := 0; t < nt; t += 1 {
				movesmean += arr[t]
				if arr[t] > 0 { availtcount += 1 }
			}
			if availtcount > 0 { movesmean /= availtcount } else { movesmean = 0 }
			if movesmean > movesmax { movesmean = movesmax }
		} else {
			movesmean = movesmax
		}
		worth = movesmean * 1000
		safetcount: i32 = 0
		for t := 0; t < nt; t += 1 {
			unsafe := itable_get(st, "accident-vanish-chance", u, t) > 0 ||
				(itable_get(st, "accident-hit-chance", u, t) > 0 &&
					itable_get(st, "accident-damage", u, t) > 0) ||
				itable_get(st, "vanishes-on", u, t) != 0 ||
				itable_get(st, "wrecks-on", u, t) != 0
			if !unsafe { safetcount += 1 }
		}
		worth = (worth * safetcount) / i32(nt)
	} else {
		worth = 0
	}
	_ = nu
	return max(0, worth)
}

ai_depot_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nm := len(st.materials.rows)
	worth: i32 = 0
	for m := 0; m < nm; m += 1 {
		stor := itable_get(st, "unit-storage-x", u, m)
		if stor > 0 {
			penalties: i32 = 0
			val := stor
			inl := itable_get(st, "in-length", u, m)
			if inl == -1 { penalties += 2 }
			else if inl == 0 { penalties += 1 }
			else if inl > 1 { val *= inl }
			if ai_g_backdrop_model(st) == 1 {
				tu := itable_get(st, "terrain-to-unit-in-length", u, m)
				if tu == -1 { penalties += 2 }
				else if tu == 0 { penalties += 1 }
				else if tu > 1 { val *= tu }
			}
			if penalties != 0 { val /= penalties + 1 }
			worth += val
		}
	}
	return max(0, worth)
}

ai_distributor_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nm := len(st.materials.rows)
	worth: i32 = 0
	for m := 0; m < nm; m += 1 {
		stor := itable_get(st, "unit-storage-x", u, m)
		if stor > 0 {
			penalties: i32 = 0
			val := stor
			outl := itable_get(st, "out-length", u, m)
			if outl == -1 { penalties += 2 }
			else if outl == 0 { penalties += 1 }
			else if outl > 1 { val *= outl }
			if ai_g_backdrop_model(st) == 1 {
				tu := itable_get(st, "unit-to-terrain-out-length", u, m)
				if tu == -1 { penalties += 2 }
				else if tu == 0 { penalties += 1 }
				else if tu > 1 { val *= tu }
			}
			if penalties != 0 { val /= penalties + 1 }
			worth += val
		}
	}
	return max(0, worth)
}

ai_producer_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	ptivityavg: i32 = 0
	for t := 0; t < nt; t += 1 {
		ptivityavg += itable_get(st, "productivity", u, t) +
			itable_get(st, "productivity-adjacent", u, t)
	}
	if nt > 0 { ptivityavg /= i32(nt) }
	vals := make([]i32, nm)
	defer delete(vals)
	for m := 0; m < nm; m += 1 {
		pt := max(ptivityavg, itable_get(st, "productivity-min", u, m))
		pt = min(pt, itable_get(st, "productivity-max", u, m))
		v := (itable_get(st, "base-production", u, m) * pt) / 100
		v = max(0, v - itable_get(st, "base-consumption", u, m))
		ap := itable_get(st, "acp-to-produce", u, m)
		if ap > 0 { v += itable_get(st, "material-per-production", u, m) / ap }
		vals[m] = v
	}
	if ai_could_be_occupant(st, u) {
		for m := 0; m < nm; m += 1 {
			vals[m] += itable_get(st, "occupant-base-production", u, m)
			vals[m] = max(0, vals[m] - ((itable_get(st, "base-consumption", u, m) *
				itable_get(st, "consumption-as-occupant", u, m)) / 100))
		}
	}
	if ai_uprop(st, u, "advanced") != 0 {
		for m := 0; m < nm; m += 1 {
			for t := 0; t < nt; t += 1 {
				vals[m] += itable_get(st, "production-from-terrain", t, m)
			}
		}
	}
	worth: i32 = 0
	for m := 0; m < nm; m += 1 { worth += vals[m] }
	return max(0, worth)
}

ai_prod_enhancer_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nm := len(st.materials.rows)
	nu := len(st.units_def.rows)
	worth: i32 = 0
	for m := 0; m < nm; m += 1 {
		add := itable_get(st, "occupant-add-production", u, m)
		mult := itable_get(st, "occupant-multiply-production", u, m)
		if add == 0 && mult == 100 { continue }
		v := 100 + 100 * add
		v = (v * mult) / 100
		worth += v
	}
	ucount: i32 = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_be_occupant_of(st, u, u2) { ucount += 1 }
	}
	worth *= ucount
	return max(0, worth)
}

ai_base_worth_for :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if ai_uprop(st, u, "ai-depot-worth") <= 0 && ai_uprop(st, u, "ai-producer-worth") <= 0 {
		return 0
	}
	if !ai_could_be_occupant_of(st, u2, u) { return 0 }
	nm := len(st.materials.rows)
	worth: i32 = 0
	for m := 0; m < nm; m += 1 {
		if itable_get(st, "unit-storage-x", u, m) != 0 &&
			itable_get(st, "unit-storage-x", u2, m) != 0 {
			worth += itable_get(st, "unit-storage-x", u, m)
		}
	}
	worth = (worth * (ai_uprop(st, u, "ai-depot-worth") + ai_uprop(st, u, "ai-producer-worth"))) / 10000
	return max(0, worth)
}

ai_base_worth :: proc(st: ^Init_State, u: int) -> i32 {
	nu := len(st.units_def.rows)
	worth: i32 = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		worth += itable_get(st, "ai-base-worth-for", u, u2)
	}
	return max(0, worth)
}

ai_explorer_worth :: proc(st: ^Init_State, u: int) -> i32 {
	return max(0, (ai_uprop(st, u, "ai-seer-worth") * ai_uprop(st, u, "ai-mover-worth")) / 10000)
}

ai_basic_worth :: proc(st: ^Init_State, u: int, speed: i32) -> i32 {
	nu := len(st.units_def.rows)
	nm := len(st.materials.rows)
	worth: i32 = ai_uprop(st, u, "hp-max") * 10
	for u2 := 0; u2 < nu; u2 += 1 {
		if econ_could_create(st, u, u2) {
			worth += (ai_uprop(st, u2, "zz-bw") * 50)
		}
		if econ_u_can_carry(st, u, u2) {
			basefac: i32 = 10 if ai_uprop(st, u, "zz-b") != 0 else 1
			worth += (1 + speed) * i_uu_capacity_x(st, u, u2) *
				basefac * ai_uprop(st, u2, "zz-bw") / 30
		}
	}
	rng: i32 = 12345
	for r := 0; r < nm; r += 1 {
		bp := itable_get(st, "base-production", u, r)
		basefac: i32 = 4 if ai_uprop(st, u, "zz-b") != 0 else 1
		worth += bp * basefac
		cpm := itable_get(st, "consumption-per-move", u, r)
		if cpm > 0 {
			stor := itable_get(st, "unit-storage-x", u, r)
			q := stor / max(i32(1), cpm)
			if q < rng { rng = q }
		}
		bc := itable_get(st, "base-consumption", u, r)
		if bc > 0 {
			stor := itable_get(st, "unit-storage-x", u, r)
			q := speed * stor / max(i32(1), bc)
			if q < rng { rng = q }
		}
	}
	hp := ai_uprop(st, u, "hp-max")
	worth += speed * hp
	denom := max(i32(1), 10 - speed)
	if rng == 12345 { rng = st.area.maxdim }
	worth += rng * hp / denom
	for u2 := 0; u2 < nu; u2 += 1 {
		cap := itable_get(st, "capture-chance", u, u2)
		worth += (worth * cap) / 150
	}
	worth = i_isqrt(worth)
	if worth < 0 { worth = 0 }
	return worth
}

ai_offensive_worth :: proc(st: ^Init_State, u: int, speed, max_acp: i32) -> i32 {
	nu := len(st.units_def.rows)
	nm := len(st.materials.rows)
	model := ai_g_combat_model(st)
	if model == 0 {
		totoffvalue: i32 = 0
		defenders: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if cm_acp_to_attack(st, u, u2) > 0 {
				hit := itable_get(st, "hit-chance", u, u2)
				if hit != 0 {
					offvalue := hit * ai_average_damage(st, itable_get(st, "damage", u, u2), u2)
					if offvalue != 0 { defenders += 1 }
					totoffvalue += offvalue
				}
			}
			if cm_acp_to_fire(st, u) > 0 {
				hit := cm_fire_hit_chance(st, u, u2)
				if hit != 0 {
					offvalue := hit * ai_average_damage(st, cm_fire_damage(st, u, u2), u2)
					if offvalue != 0 { defenders += 1 }
					totoffvalue += offvalue
				}
			}
			if cm_acp_to_detonate(st, u) > 0 || ai_uprop(st, u, "detonate-with-attack") != 0 {
				offvalue := ai_dice1_roll_mean(itable_get(st, "detonation-damage-at", u, u2))
				dr := itable_get(st, "detonation-unit-range", u, u2)
				if dr > 0 {
					offvalue += ai_radius_covers_n_cells(dr - 1) *
						(ai_dice1_roll_mean(itable_get(st, "detonation-damage-adjacent", u, u2)) / 2)
				}
				hit: i32 = 0
				if cm_acp_to_detonate(st, u) > 0 { hit = 100 }
				dwa := ai_uprop(st, u, "detonate-with-attack")
				hit += min(i32(100), dwa)
				offvalue = (offvalue * hit) / 100
				if offvalue != 0 { defenders += 1 }
				totoffvalue += offvalue
			}
		}
		if defenders > 0 { totoffvalue /= defenders }
		return max_acp * totoffvalue * ai_uprop(st, u, "range") *
			speed / 100
	} else if model == 1 {
		worth := max_acp * ai_uprop(st, u, "attack") *
			ai_uprop(st, u, "range") * speed / 100
		if worth < 0 { worth = 0 }
		return worth
	}
	_ = nm
	return 1
}

ai_defensive_worth :: proc(st: ^Init_State, u: int, max_acp: i32) -> i32 {
	nu := len(st.units_def.rows)
	model := ai_g_combat_model(st)
	if model == 0 {
		defvalue: i32 = 0
		attackers: i32 = 0
		hpmax := ai_uprop(st, u, "hp-max")
		for u2 := 0; u2 < nu; u2 += 1 {
			if cm_acp_to_attack(st, u2, u) > 0 {
				attackers += 1
				defvalue += 100 * hpmax
				defvalue -= itable_get(st, "hit-chance", u2, u) *
					ai_average_damage(st, itable_get(st, "damage", u2, u), u)
			}
			if cm_acp_to_fire(st, u2) > 0 {
				attackers += 1
				hit := cm_fire_hit_chance(st, u2, u)
				dmg := ai_average_damage(st, cm_fire_damage(st, u2, u), u)
				defvalue += 100 * hpmax - hit * dmg
			}
		}
		if attackers > 0 { defvalue /= attackers }
		return max_acp * defvalue / 10
	} else if model == 1 {
		worth := max_acp * ai_uprop(st, u, "defend")
		if worth < 0 { worth = 0 }
		return worth
	}
	return 1
}

ai_colonizing_worth :: proc(st: ^Init_State, u: int, speed, max_acp: i32) -> i32 {
	if !i_u_mobile(st, u) { return 0 }
	nu := len(st.units_def.rows)
	colvalue: i32 = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		if econ_could_create(st, u, u2) &&
			(ai_uprop(st, u2, "advanced") != 0 || econ_could_create(st, u2, u)) {
			colvalue += ai_uprop(st, u2, "reach") + 1
		}
	}
	worth := max_acp * speed * colvalue / 10
	if worth < 0 { worth = 0 }
	return worth
}

ai_facility_worth :: proc(st: ^Init_State, u: int) -> i32 {
	if !i_u_mobile(st, u) { return 1 }
	return 0
}

ai_siege_worth :: proc(st: ^Init_State, u: int, max_acp: i32) -> i32 {
	nu := len(st.units_def.rows)
	siegevalue: i32 = 0
	for u2 := 0; u2 < nu; u2 += 1 {
		siegevalue += itable_get(st, "capture-chance", u, u2)
	}
	if nu > 0 { siegevalue /= i32(nu) }
	worth := max_acp * ai_uprop(st, u, "range") * siegevalue
	if worth < 0 { worth = 0 }
	return worth
}

ai_random_worth :: proc(st: ^Init_State, u: int) -> i32 {
	_ = st; _ = u
	return 1
}

ai_basic_hit_worth :: proc(st: ^Init_State, u, e: int) -> i32 {
	worth: i32 = 0
	anti: i32 = 0
	if cm_could_attack(st, u, e) {
		attacks: i32 = 0
		if !cm_acp_indep(st, u) {
			attacks = (ai_uprop(st, u, "acp-per-turn") + ai_uprop(st, u, "free-acp")) /
				max(i32(1), itable_get(st, "acp-to-attack", u, e))
		} else { attacks = 1 }
		avg := ai_average_damage(st, itable_get(st, "damage", u, e), e)
		worth = (itable_get(st, "hit-chance", u, e) * avg * attacks) / max(i32(1), ai_uprop(st, e, "hp-max"))
	}
	if ai_could_counterattack(st, e, u) {
		attacks: i32 = 0
		if !cm_acp_indep(st, e) {
			attacks = (ai_uprop(st, e, "acp-per-turn") + ai_uprop(st, e, "free-acp")) /
				max(i32(1), itable_get(st, "acp-to-attack", e, u))
		} else { attacks = 1 }
		avg := ai_average_damage(st, itable_get(st, "damage", e, u), u)
		anti = (itable_get(st, "hit-chance", e, u) * itable_get(st, "counterattack", u, e)) / 100
		anti = (anti * avg * attacks) / max(i32(1), ai_uprop(st, u, "hp-max"))
	}
	worth -= anti
	return worth
}

ai_basic_fire_worth :: proc(st: ^Init_State, u, e: int) -> i32 {
	if cm_could_fire_at(st, u, e) {
		firings: i32 = 0
		if !cm_acp_indep(st, u) {
			firings = (ai_uprop(st, u, "acp-per-turn") + ai_uprop(st, u, "free-acp")) /
				max(i32(1), cm_acp_to_fire(st, u))
		} else { firings = 1 }
		avg := ai_average_damage(st, cm_fire_damage(st, u, e), e)
		return (cm_fire_hit_chance(st, u, e) * avg * firings) / max(i32(1), ai_uprop(st, e, "hp-max"))
	}
	return 0
}

ai_basic_capture_worth :: proc(st: ^Init_State, u, e: int, max_acp: i32) -> i32 {
	acp := max(itable_get(st, "acp-to-capture", u, e), itable_get(st, "acp-to-attack", u, e))
	if acp < 1 { return -9999 }
	worth1: i32 = 0
	worth2: i32 = 0
	cap := itable_get(st, "capture-chance", u, e)
	if cap > 0 {
		worth1 = (cap * max_acp) / acp
	}
	indep := itable_get(st, "independent-capture-chance", u, e)
	if indep > 0 {
		worth2 = (indep * max_acp) / acp
	}
	return worth1 if worth1 > worth2 else worth2
}

ai_basic_transport_worth :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if econ_u_can_carry(st, u, u2) { return 1 }
	return 0
}

// ---- ai_init_shared ----

ai_init_shared :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	nuoff := itable_find(st, "ai-base-worth-for") >= 0

	speed := make([]i32, nu); defer delete(speed)
	max_acp := make([]i32, nu); defer delete(max_acp)
	mobile := make([]bool, nu); defer delete(mobile)
	advanced := make([]bool, nu); defer delete(advanced)
	for u := 0; u < nu; u += 1 {
		speed[u] = i_type_max_speed(st, u)
		max_acp[u] = econ_type_max_acp(st, u)
		mobile[u] = i_u_mobile(st, u)
		advanced[u] = ai_uprop(st, u, "advanced") != 0
	}

	can_create := make([]u8, nu * nu); defer delete(can_create)
	can_carry := make([]u8, nu * nu); defer delete(can_carry)
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			idx := u1 * nu + u2
			if econ_could_create(st, u1, u2) { can_create[idx] = 1 }
			if econ_u_can_carry(st, u1, u2) { can_carry[idx] = 1 }
		}
	}

	// Recognize base types: base production > 0 and can carry another type.
	is_base := make([]bool, nu); defer delete(is_base)
	for u1 := 0; u1 < nu; u1 += 1 {
		tmp := false
		for m1 := 0; m1 < nm; m1 += 1 {
			if itable_get(st, "base-production", u1, m1) > 0 {
				tmp = true
				break
			}
		}
		if tmp {
			for u2 := 0; u2 < nu; u2 += 1 {
				if u1 != u2 && can_carry[u1 * nu + u2] != 0 {
					is_base[u1] = true
					break
				}
			}
		}
		ai_uprop_set(st, u1, "zz-b", 1 if is_base[u1] else 0)
	}

	is_transport := make([]bool, nu); defer delete(is_transport)
	is_carrier := make([]bool, nu); defer delete(is_carrier)
	is_base_builder := make([]bool, nu); defer delete(is_base_builder)
	can_make := make([]bool, nu); defer delete(can_make)
	can_capture := make([]bool, nu); defer delete(can_capture)
	is_ground := make([]bool, nu); defer delete(is_ground)
	is_naval := make([]bool, nu); defer delete(is_naval)
	is_air := make([]bool, nu); defer delete(is_air)
	is_colonizer := make([]bool, nu); defer delete(is_colonizer)
	is_facility := make([]bool, nu); defer delete(is_facility)

	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			idx := u1 * nu + u2
			if is_base[u2] && can_create[idx] != 0 { is_base_builder[u1] = true }
			if speed[u1] > 0 && can_carry[idx] != 0 { is_transport[u1] = true }
			if can_create[idx] != 0 {
				can_make[u1] = true
				if advanced[u2] && mobile[u1] { is_colonizer[u1] = true }
			}
			if itable_get(st, "capture-chance", u1, u2) > 0 ||
				itable_get(st, "independent-capture-chance", u1, u2) > 0 {
				can_capture[u1] = true
			}
		}
	}

	for u1 := 0; u1 < nu; u1 += 1 {
		ai_uprop_set(st, u1, "zz-transport", 1 if is_transport[u1] else 0)
		ai_uprop_set(st, u1, "zz-c", 1 if is_carrier[u1] else 0)
		ai_uprop_set(st, u1, "zz-bb", 1 if is_base_builder[u1] else 0)
		ai_uprop_set(st, u1, "zz-cm", 1 if can_make[u1] else 0)
		ai_uprop_set(st, u1, "zz-cc", 1 if can_capture[u1] else 0)
		ai_uprop_set(st, u1, "colonizer", 1 if is_colonizer[u1] else 0)
		ai_uprop_set(st, u1, "ground", 1 if is_ground[u1] else 0)
		ai_uprop_set(st, u1, "naval", 1 if is_naval[u1] else 0)
		ai_uprop_set(st, u1, "air", 1 if is_air[u1] else 0)
		ai_uprop_set(st, u1, "facility", 1 if is_facility[u1] else 0)
	}

	// Precompute terrain compatibility for the carrier scan.
	be_on := make([]u8, nu * nt); defer delete(be_on)
	for u := 0; u < nu; u += 1 {
		for t := 0; t < nt; t += 1 {
			if cm_could_be_on(st, u, t) { be_on[u * nt + t] = 1 }
		}
	}
	for u1 := 0; u1 < nu; u1 += 1 {
		if is_transport[u1] {
			is_carrier[u1] = true
			for u2 := 0; u2 < nu; u2 += 1 {
				if can_carry[u1 * nu + u2] != 0 {
					for t := 0; t < nt; t += 1 {
						if be_on[u1 * nt + t] != 0 && be_on[u2 * nt + t] == 0 {
							is_carrier[u1] = false
						}
					}
				}
			}
		}
	}

	// maybe_set_mover_worths
	mustcalc := false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-mover-worth") == ai_uprop_default("ai-mover-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_mover_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-mover-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_seer_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-seer-worth") == ai_uprop_default("ai-seer-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_seer_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-seer-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_depot_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-depot-worth") == ai_uprop_default("ai-depot-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_depot_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-depot-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_distributor_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-distributor-worth") == ai_uprop_default("ai-distributor-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_distributor_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-distributor-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_producer_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-producer-worth") == ai_uprop_default("ai-producer-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_producer_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-producer-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_prod_enhancer_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-prod-enhancer-worth") == ai_uprop_default("ai-prod-enhancer-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_prod_enhancer_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-prod-enhancer-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_base_worths_for (table absent only)
	if !nuoff {
		itable_ensure_from_defs(st, "ai-base-worth-for")
		tmp := make([dynamic][dynamic]i32); defer { for a in tmp { delete(a) }; delete(tmp) }
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 {
			row := make([dynamic]i32, nu)
			for u2 := 0; u2 < nu; u2 += 1 {
				row[u2] = ai_base_worth_for(st, u, u2)
				if row[u2] > worthmax { worthmax = row[u2] }
			}
			append(&tmp, row)
		}
		for u := 0; u < nu; u += 1 {
			for u2 := 0; u2 < nu; u2 += 1 {
				itable_set(st, "ai-base-worth-for", u, u2, i64(ai_norm_pm(tmp[u][u2], worthmax, 10000)), ival_nil())
			}
		}
	}

	// maybe_set_base_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-base-worth") == ai_uprop_default("ai-base-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_base_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-base-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// maybe_set_explorer_worths
	mustcalc = false
	for u := 0; u < nu; u += 1 {
		if ai_uprop(st, u, "ai-explorer-worth") == ai_uprop_default("ai-explorer-worth") { mustcalc = true; break }
	}
	if mustcalc {
		tmp := make([]i32, nu); defer delete(tmp)
		worthmax: i32 = 0
		for u := 0; u < nu; u += 1 { tmp[u] = ai_explorer_worth(st, u); if tmp[u] > worthmax { worthmax = tmp[u] } }
		for u := 0; u < nu; u += 1 { ai_uprop_set(st, u, "ai-explorer-worth", ai_norm_pm(tmp[u], worthmax, 10000)) }
	}

	// Basic, offensive, defensive, colonizer, facility, random, siege worths.
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-bw", ai_basic_worth(st, u, speed[u]))
		ai_uprop_set(st, u, "zz-ow", ai_offensive_worth(st, u, speed[u], max_acp[u]))
		ai_uprop_set(st, u, "zz-dw", ai_defensive_worth(st, u, max_acp[u]))
		ai_uprop_set(st, u, "zz-cw", ai_colonizing_worth(st, u, speed[u], max_acp[u]))
		ai_uprop_set(st, u, "zz-fw", ai_facility_worth(st, u))
		ai_uprop_set(st, u, "zz-rw", ai_random_worth(st, u))
		ai_uprop_set(st, u, "zz-sw", ai_siege_worth(st, u, max_acp[u]))
		if mobile[u] {
			is_air[u] = true
			for t := 0; t < nt; t += 1 {
				if i_t_is_connection(st, t) || i_t_is_border(st, t) || i_t_is_coating(st, t) {
					continue
				}
				if econ_type_can_move_in_terrain_speed(st, u, t, speed[u]) &&
					econ_type_can_occupy_terrain(st, u, t) &&
					i_type_survives_in_terrain(st, u, t) {
					if i_t_liquid(st, t) != 0 {
						is_naval[u] = true
					} else {
						is_ground[u] = true
					}
				} else {
					is_air[u] = false
				}
			}
		} else {
			is_facility[u] = true
		}
		ai_uprop_set(st, u, "air", 1 if is_air[u] else 0)
		ai_uprop_set(st, u, "naval", 1 if is_naval[u] else 0)
		ai_uprop_set(st, u, "ground", 1 if is_ground[u] else 0)
		ai_uprop_set(st, u, "facility", 1 if is_facility[u] else 0)
	}

	// Normalize worths.
	norm_max :: proc(st: ^Init_State, field: string, nu: int) {
		m: i32 = 0
		for u := 0; u < nu; u += 1 {
			v := ai_uprop(st, u, field)
			if v > m { m = v }
		}
		for u := 0; u < nu; u += 1 {
			ai_uprop_set(st, u, field, ai_norm_pm(ai_uprop(st, u, field), m, 10000))
		}
	}
	norm_max(st, "zz-bw", nu)
	norm_max(st, "zz-ow", nu)
	norm_max(st, "zz-dw", nu)
	norm_max(st, "zz-cw", nu)
	norm_max(st, "zz-fw", nu)
	norm_max(st, "zz-rw", nu)
	norm_max(st, "zz-sw", nu)

	// Precompute type-level support predicates and completion multiplicity.
	nz := make([]u8, nu * nu); defer delete(nz)
	for u2 := 0; u2 < nu; u2 += 1 {
		for u3 := 0; u3 < nu; u3 += 1 {
			n := itable_get(st, "complete-occs-on-completion", u2, u3) / 100
			n += ai_dice1_roll_min(itable_get(st, "alt-complete-occs-on-completion", u2, u3))
			if n != 0 { nz[u2 * nu + u3] = 1 }
		}
	}
	row_has_create := make([]bool, nu); defer delete(row_has_create)
	for u2 := 0; u2 < nu; u2 += 1 {
		for u3 := 0; u3 < nu; u3 += 1 {
			if can_create[u2 * nu + u3] != 0 { row_has_create[u2] = true; break }
		}
	}
	could_colonize := make([]bool, nu); defer delete(could_colonize)
	for u := 0; u < nu; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] != 0 && row_has_create[u2] {
				could_colonize[u] = true
				break
			}
		}
	}
	could_explore := make([]bool, nu); defer delete(could_explore)
	could_damage_any := make([]bool, nu); defer delete(could_damage_any)
	could_capture_any := make([]bool, nu); defer delete(could_capture_any)
	could_defend_any := make([]bool, nu); defer delete(could_defend_any)
	for u := 0; u < nu; u += 1 {
		could_explore[u] = ai_could_explore(st, u)
		could_damage_any[u] = ai_could_damage_any(st, u)
		could_capture_any[u] = ai_could_capture_any(st, u)
		could_defend_any[u] = ai_could_defend_against_any(st, u)
	}
	ow_arr := make([]i32, nu); defer delete(ow_arr)
	sw_arr := make([]i32, nu); defer delete(sw_arr)
	dw_arr := make([]i32, nu); defer delete(dw_arr)
	cw_arr := make([]i32, nu); defer delete(cw_arr)
	base_arr := make([]i32, nu); defer delete(base_arr)
	explorer_arr := make([]i32, nu); defer delete(explorer_arr)
	for u := 0; u < nu; u += 1 {
		ow_arr[u] = ai_uprop(st, u, "zz-ow")
		sw_arr[u] = ai_uprop(st, u, "zz-sw")
		dw_arr[u] = ai_uprop(st, u, "zz-dw")
		cw_arr[u] = ai_uprop(st, u, "zz-cw")
		base_arr[u] = ai_uprop(st, u, "ai-base-worth")
		explorer_arr[u] = ai_uprop(st, u, "ai-explorer-worth")
	}

	// Colonization support worth.
	cswmax: i32 = 0
	csw := make([]i32, nu); defer delete(csw)
	for u := 0; u < nu; u += 1 {
		tmp: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] == 0 { continue }
			if could_colonize[u2] && cw_arr[u2] > 0 { tmp += cw_arr[u2] }
			for u3 := 0; u3 < nu; u3 += 1 {
				if nz[u2 * nu + u3] == 0 { continue }
				if could_colonize[u3] && cw_arr[u3] > 0 { tmp += cw_arr[u3] }
			}
		}
		if tmp > cswmax { cswmax = tmp }
		csw[u] = tmp
	}
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-csw", ai_norm_pm(csw[u], cswmax, 10000))
	}

	// Base construction worth.
	cswmax = 0
	for u := 0; u < nu; u += 1 {
		tmp: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] == 0 { continue }
			if base_arr[u2] > 0 { tmp += base_arr[u2] }
		}
		if tmp > cswmax { cswmax = tmp }
		csw[u] = tmp
	}
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-bcow", ai_norm_pm(csw[u], cswmax, 10000))
	}

	// Exploration support worth.
	eswmax: i32 = 0
	esw := make([]i32, nu); defer delete(esw)
	for u := 0; u < nu; u += 1 {
		tmp: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] == 0 { continue }
			if could_explore[u2] && explorer_arr[u2] > 0 { tmp += explorer_arr[u2] }
			for u3 := 0; u3 < nu; u3 += 1 {
				if nz[u2 * nu + u3] == 0 { continue }
				if could_explore[u3] && explorer_arr[u3] > 0 { tmp += explorer_arr[u3] }
			}
		}
		if tmp > eswmax { eswmax = tmp }
		esw[u] = tmp
	}
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-esw", ai_norm_pm(esw[u], eswmax, 10000))
	}

	// Offensive support worth.
	oswmax: i32 = 0
	osw := make([]i32, nu); defer delete(osw)
	for u := 0; u < nu; u += 1 {
		tmp: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] == 0 { continue }
			if could_damage_any[u2] && ow_arr[u2] > 0 { tmp += ow_arr[u2] }
			if could_capture_any[u2] && sw_arr[u2] > 0 { tmp += sw_arr[u2] }
			for u3 := 0; u3 < nu; u3 += 1 {
				if nz[u2 * nu + u3] == 0 { continue }
				if could_damage_any[u3] && ow_arr[u3] > 0 { tmp += ow_arr[u3] }
				if could_capture_any[u3] && sw_arr[u3] > 0 { tmp += sw_arr[u3] }
			}
		}
		if tmp > oswmax { oswmax = tmp }
		osw[u] = tmp
	}
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-osw", ai_norm_pm(osw[u], oswmax, 10000))
	}

	// Defensive support worth.
	dswmax: i32 = 0
	dsw := make([]i32, nu); defer delete(dsw)
	for u := 0; u < nu; u += 1 {
		tmp: i32 = 0
		for u2 := 0; u2 < nu; u2 += 1 {
			if can_create[u * nu + u2] == 0 { continue }
			if could_defend_any[u2] && dw_arr[u2] > 0 { tmp += dw_arr[u2] }
			for u3 := 0; u3 < nu; u3 += 1 {
				if nz[u2 * nu + u3] == 0 { continue }
				if could_defend_any[u3] && dw_arr[u3] > 0 { tmp += dw_arr[u3] }
			}
		}
		if tmp > dswmax { dswmax = tmp }
		dsw[u] = tmp
	}
	for u := 0; u < nu; u += 1 {
		ai_uprop_set(st, u, "zz-dsw", ai_norm_pm(dsw[u], dswmax, 10000))
	}

	// UU worths and normalize.
	ai_uu_cache_clear(st)
	uu_tidx := [4]int{itable_find(st, "zz-ai-bhw"), itable_find(st, "zz-ai-bfw"),
		itable_find(st, "zz-ai-bcw"), itable_find(st, "zz-ai-btw")}
	uu := make([][4]i32, nu * nu); defer delete(uu)
	for u := 0; u < nu; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			idx := u * nu + u2
			uu[idx][0] = ai_basic_hit_worth(st, u, u2)
			uu[idx][1] = ai_basic_fire_worth(st, u, u2)
			uu[idx][2] = ai_basic_capture_worth(st, u, u2, max_acp[u])
			uu[idx][3] = ai_basic_transport_worth(st, u, u2)
		}
	}
	for kind := 0; kind < 4; kind += 1 {
		worthmax: i32 = 0
		for idx := 0; idx < nu * nu; idx += 1 {
			if uu[idx][kind] > worthmax { worthmax = uu[idx][kind] }
		}
		for idx := 0; idx < nu * nu; idx += 1 {
			uu[idx][kind] = ai_norm_pm(uu[idx][kind], worthmax, 10000)
		}
	}
	for kind := 0; kind < 4; kind += 1 {
		t := &st.tables[uu_tidx[kind]]
		reserve(&t.values, nu * nu)
		reserve(&t.vals, nu * nu)
		for u := 0; u < nu; u += 1 {
			for u2 := 0; u2 < nu; u2 += 1 {
				key := itable_key(u, u2)
				t.values[key] = i64(uu[u * nu + u2][kind])
				t.vals[key] = I_Val{}
			}
		}
	}
	// Capture bhw_max for preferred_build_type.
	st.ai_bhw_max = 0
	for idx := 0; idx < nu * nu; idx += 1 {
		v := uu[idx][0]
		if v > st.ai_bhw_max { st.ai_bhw_max = v }
	}
}
// ---- Per-game caches for zz-* UU worth tables ----
// These are stored in dedicated tables to survive dumps/state naturally and
// avoid adding fields to every call site.

ai_uu_cache_clear :: proc(st: ^Init_State) {
	for name in ([]string{"zz-ai-bhw", "zz-ai-bfw", "zz-ai-bcw", "zz-ai-btw"}) {
		if itable_find(st, name) < 0 {
			owned_name := strings.clone(name)
			append(&st.tables, I_Table{
				name = owned_name, c1 = 'U', c2 = 'U',
				valtype = 0, dflt = 0, lo = 0, hi = 32767,
				has_def = true, values = make(map[u64]i64), vals = make(map[u64]I_Val),
			})
			if _, exists := st.table_index[owned_name]; !exists {
				st.table_index[owned_name] = len(st.tables) - 1
			}
		}
	}
}

ai_uu_cache_set :: proc(st: ^Init_State, u, u2, kind: int, v: i32) {
	name := "zz-ai-bhw"
	if kind == 1 { name = "zz-ai-bfw" }
	if kind == 2 { name = "zz-ai-bcw" }
	if kind == 3 { name = "zz-ai-btw" }
	itable_set(st, name, u, u2, i64(v), ival_nil())
}

ai_uu_cache_get :: proc(st: ^Init_State, u, u2, kind: int) -> i32 {
	name := "zz-ai-bhw"
	if kind == 1 { name = "zz-ai-bfw" }
	if kind == 2 { name = "zz-ai-bcw" }
	if kind == 3 { name = "zz-ai-btw" }
	return itable_get(st, name, u, u2)
}

ai_uu_zz_bhw :: proc(st: ^Init_State, u, u2: int) -> i32 { return ai_uu_cache_get(st, u, u2, 0) }
ai_uu_zz_bfw :: proc(st: ^Init_State, u, u2: int) -> i32 { return ai_uu_cache_get(st, u, u2, 1) }
ai_uu_zz_bcw :: proc(st: ^Init_State, u, u2: int) -> i32 { return ai_uu_cache_get(st, u, u2, 2) }
ai_uu_zz_btw :: proc(st: ^Init_State, u, u2: int) -> i32 { return ai_uu_cache_get(st, u, u2, 3) }

// ---- Unit action feasibility predicates (aiunit.cc/actions.c/combat.c) ----

ai_result_ok :: proc(r: i32) -> bool { return r == RESULT_OK }
ai_result_noacp :: proc(r: i32) -> bool { return r == RESULT_NO_ACP }
ai_result_nomat :: proc(r: i32) -> bool { return r == RESULT_NO_MATERIAL }
ai_result_notool :: proc(r: i32) -> bool { return r == RESULT_CONSTRUCT_NO_TOOLING }

ai_can_construct_completed_unit :: proc(st: ^Init_State, actor_slot, creator_slot, u3: int) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		creator_slot < 0 || creator_slot >= len(st.units) { return RESULT_ERROR }
	c := &st.units[creator_slot]
	rslt := econ_can_create_common(st, actor_slot, creator_slot, u3, c.x, c.y, false, -1, nil)
	if ai_result_ok(rslt) || ai_result_notool(rslt) {
		if itable_get(st, "cp-on-creation", int(c.utype), u3) >= ai_uprop(st, u3, "cp") {
			return RESULT_OK
		}
	}
	return rslt
}

// Type-level can_build(actor, builder, u3) from kernel/actions.c. Note this
// historical predicate intentionally omits distance/ACP/material checks.
ai_can_build_type :: proc(st: ^Init_State, actor_slot, builder_slot, u3: int) -> i32 {
	rslt := econ_can_act(st, actor_slot, builder_slot)
	if rslt != RESULT_OK { return rslt }
	builder := &st.units[builder_slot]
	actor := &st.units[actor_slot]
	u2 := int(builder.utype)
	if !econ_could_build(st, u2, u3) { return RESULT_CANNOT_DO }
	si := int(actor.side)
	if si < 0 || si >= len(st.sides) || u3 >= len(st.sides[si].could_construct) ||
		st.sides[si].could_construct[u3] == 0 {
		return RESULT_CANNOT_DO
	}
	if econ_can_toolup_for(st, actor_slot, builder_slot, u3) != RESULT_OK {
		return RESULT_CANNOT_DO
	}
	if !econ_has_enough_tooling(st, builder_slot, u3) { return RESULT_CONSTRUCT_NO_TOOLING }
	return RESULT_OK
}

ai_can_construct :: proc(st: ^Init_State, actor_slot, constructor_slot, u3: int) -> i32 {
	if actor_slot < 0 || actor_slot >= len(st.units) ||
		constructor_slot < 0 || constructor_slot >= len(st.units) { return RESULT_ERROR }
	if !ph_is_active(st, actor_slot) || !ph_is_active(st, constructor_slot) {
		return RESULT_CANNOT_DO
	}
	c := &st.units[constructor_slot]
	rslt := econ_can_create_common(st, actor_slot, constructor_slot, u3, c.x, c.y, false, -1, nil)
	if ai_result_ok(rslt) || ai_result_notool(rslt) {
		rslt = ai_can_construct_completed_unit(st, actor_slot, constructor_slot, u3)
		if ai_result_ok(rslt) || ai_result_notool(rslt) { return RESULT_OK }
		rslt = ai_can_build_type(st, actor_slot, constructor_slot, u3)
		if ai_result_ok(rslt) || ai_result_notool(rslt) { return RESULT_OK }
	}
	return rslt
}

ai_can_construct_any_type_side :: proc(st: ^Init_State, u: int, side_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if econ_side_can_build(st, side_slot, u2) &&
			(econ_could_create(st, u, u2) || econ_could_build(st, u, u2)) {
			return RESULT_OK
		}
	}
	return RESULT_CANNOT_DO
}

ai_can_construct_any :: proc(st: ^Init_State, actor_slot, constructor_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, constructor_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	rslt: i32 = RESULT_CANNOT_DO
	noacp := false
	nomat := false
	for u3 := 0; u3 < nu; u3 += 1 {
		r := ai_can_construct(st, actor_slot, constructor_slot, u3)
		rslt = r
		if ai_result_ok(r) { return r }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return rslt
}

ai_can_repair_type :: proc(st: ^Init_State, actor_slot, repairer_slot, u3: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, repairer_slot) { return RESULT_ERROR }
	rslt := econ_can_act(st, actor_slot, repairer_slot)
	if rslt != RESULT_OK { return rslt }
	if !econ_could_repair_type(st, int(st.units[repairer_slot].utype), u3) { return RESULT_CANNOT_DO }
	return rslt
}

ai_can_repair_any :: proc(st: ^Init_State, actor_slot, repairer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, repairer_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	rslt: i32 = RESULT_CANNOT_DO
	noacp := false
	nomat := false
	for u3 := 0; u3 < nu; u3 += 1 {
		r := ai_can_repair_type(st, actor_slot, repairer_slot, u3)
		rslt = r
		if ai_result_ok(r) { return r }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return rslt
}

ai_can_fire_at :: proc(st: ^Init_State, actor_slot, firer_slot, u3: int) -> i32 {
	if u3 < 0 { return RESULT_CANNOT_DO }
	u2 := int(st.units[firer_slot].utype)
	if !cm_could_fire_at(st, u2, u3) { return RESULT_CANNOT_DO }
	return cm_can_fire(st, actor_slot, firer_slot)
}

ai_can_attack :: proc(st: ^Init_State, actor_slot, attacker_slot, u3: int) -> i32 {
	return cm_can_attack(st, actor_slot, attacker_slot, u3)
}

ai_can_capture :: proc(st: ^Init_State, actor_slot, captor_slot, u3, eside_slot: int) -> i32 {
	return cm_can_capture(st, actor_slot, captor_slot, u3, eside_slot)
}

ai_can_detonate :: proc(st: ^Init_State, actor_slot, detonator_slot: int) -> i32 {
	return cm_can_detonate(st, actor_slot, detonator_slot)
}

ai_can_move :: proc(st: ^Init_State, actor_slot, mover_slot: int) -> i32 {
	return mv_can_move(st, actor_slot, mover_slot)
}

ai_can_destroy_by_fire :: proc(st: ^Init_State, actor_slot, destroyer_slot, u: int) -> i32 {
	// Historical kernel/aiunit.cc tests `&& can_fire_at(...)` for truthiness
	// rather than valid(); all action result codes are nonzero, so this
	// effectively only checks could_destroy_by_fire on the destroyer type.
	_ = actor_slot
	if ai_could_destroy_by_fire(st, int(st.units[destroyer_slot].utype), u) {
		return RESULT_OK
	}
	return RESULT_CANNOT_DO
}

ai_can_destroy_by_attacks :: proc(st: ^Init_State, actor_slot, destroyer_slot, u: int) -> i32 {
	// Same historical truthiness quirk as can_destroy_by_fire.
	_ = actor_slot
	if ai_could_destroy_by_attacks(st, int(st.units[destroyer_slot].utype), u) {
		return RESULT_OK
	}
	return RESULT_CANNOT_DO
}

ai_can_destroy_any_by_fire :: proc(st: ^Init_State, actor_slot, destroyer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, destroyer_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	rslt: i32 = RESULT_CANNOT_DO
	noacp := false
	nomat := false
	for u := 0; u < nu; u += 1 {
		r := ai_can_destroy_by_fire(st, actor_slot, destroyer_slot, u)
		rslt = r
		if ai_result_ok(r) { return r }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return rslt
}

ai_can_destroy_any_by_attacks :: proc(st: ^Init_State, actor_slot, destroyer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, destroyer_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	rslt: i32 = RESULT_CANNOT_DO
	noacp := false
	nomat := false
	for u := 0; u < nu; u += 1 {
		r := ai_can_destroy_by_attacks(st, actor_slot, destroyer_slot, u)
		rslt = r
		if ai_result_ok(r) { return r }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return rslt
}

ai_can_destroy_any_by_combat :: proc(st: ^Init_State, actor_slot, destroyer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, destroyer_slot) {
		return RESULT_CANNOT_DO
	}
	noacp := false
	nomat := false
	r := ai_can_destroy_any_by_fire(st, actor_slot, destroyer_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_destroy_any_by_attacks(st, actor_slot, destroyer_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return r
}

ai_can_destroy_any_by_detonations_type :: proc(st: ^Init_State, u: int, side_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_destroy_by_detonations(st, u, u2) { return RESULT_OK }
	}
	_ = side_slot
	return RESULT_CANNOT_DO
}

ai_can_destroy_any_by_detonations :: proc(st: ^Init_State, actor_slot, exploder_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, exploder_slot) {
		return RESULT_CANNOT_DO
	}
	r := ai_can_detonate(st, actor_slot, exploder_slot)
	if r != RESULT_OK { return r }
	return ai_can_destroy_any_by_detonations_type(st, int(st.units[exploder_slot].utype),
		int(st.units[exploder_slot].side))
}

ai_can_destroy_any :: proc(st: ^Init_State, actor_slot, destroyer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, destroyer_slot) {
		return RESULT_CANNOT_DO
	}
	noacp := false
	nomat := false
	r := ai_can_destroy_any_by_combat(st, actor_slot, destroyer_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_destroy_any_by_detonations(st, actor_slot, destroyer_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return r
}

ai_can_capture_by_fire :: proc(st: ^Init_State, actor_slot, captor_slot, u: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, captor_slot) { return RESULT_CANNOT_DO }
	if !cm_could_fire_at(st, int(st.units[captor_slot].utype), u) { return RESULT_CANNOT_DO }
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for si := 0; si < len(st.sides); si += 1 {
		r = ai_can_capture(st, actor_slot, captor_slot, u, si)
		if ai_result_ok(r) { return RESULT_OK }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_capture_by_attacks :: proc(st: ^Init_State, actor_slot, captor_slot, u: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, captor_slot) { return RESULT_CANNOT_DO }
	if !cm_could_attack(st, int(st.units[captor_slot].utype), u) { return RESULT_CANNOT_DO }
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for si := 0; si < len(st.sides); si += 1 {
		r = ai_can_capture(st, actor_slot, captor_slot, u, si)
		if ai_result_ok(r) { return RESULT_OK }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_capture_any :: proc(st: ^Init_State, actor_slot, captor_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, captor_slot) { return RESULT_CANNOT_DO }
	nu := len(st.units_def.rows)
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for u := 0; u < nu; u += 1 {
		for si := 0; si < len(st.sides); si += 1 {
			r = ai_can_capture(st, actor_slot, captor_slot, u, si)
			if ai_result_ok(r) { return RESULT_OK }
			if ai_result_noacp(r) { noacp = true }
			if ai_result_nomat(r) { nomat = true }
		}
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_countercapture_any :: proc(st: ^Init_State, actor_slot, captor_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, captor_slot) { return RESULT_CANNOT_DO }
	nu := len(st.units_def.rows)
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for u := 0; u < nu; u += 1 {
		for si := 0; si < len(st.sides); si += 1 {
			if ai_could_countercapture(st, int(st.units[captor_slot].utype), u, si) {
				r = ai_can_capture(st, actor_slot, captor_slot, u, si)
				if ai_result_ok(r) { return RESULT_OK }
				if ai_result_noacp(r) { noacp = true }
				if ai_result_nomat(r) { nomat = true }
			}
		}
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_prevent_capture_of_any :: proc(st: ^Init_State, actor_slot, anticaptor_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, anticaptor_slot) { return RESULT_CANNOT_DO }
	nu := len(st.units_def.rows)
	u := int(st.units[anticaptor_slot].utype)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_prevent_capture_of(st, u, u2) { return RESULT_OK }
	}
	return RESULT_CANNOT_DO
}

ai_can_prevent_capture_by_any :: proc(st: ^Init_State, actor_slot, anticaptor_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, anticaptor_slot) { return RESULT_CANNOT_DO }
	nu := len(st.units_def.rows)
	u := int(st.units[anticaptor_slot].utype)
	for u2 := 0; u2 < nu; u2 += 1 {
		if ai_could_prevent_capture_by(st, u2, u) { return RESULT_OK }
	}
	return RESULT_CANNOT_DO
}

ai_can_defeat_by_fire :: proc(st: ^Init_State, actor_slot, firer_slot, u: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, firer_slot) { return RESULT_CANNOT_DO }
	noacp := false
	nomat := false
	r := ai_can_destroy_by_fire(st, actor_slot, firer_slot, u)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_capture_by_fire(st, actor_slot, firer_slot, u)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_defeat_by_attacks :: proc(st: ^Init_State, actor_slot, attacker_slot, u: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, attacker_slot) { return RESULT_CANNOT_DO }
	noacp := false
	nomat := false
	r := ai_can_destroy_by_attacks(st, actor_slot, attacker_slot, u)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_capture_by_attacks(st, actor_slot, attacker_slot, u)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_defeat_by_counterattacks :: proc(st: ^Init_State, actor_slot, counterattacker_slot, u: int) -> i32 {
	if !ai_could_counterattack(st, int(st.units[counterattacker_slot].utype), u) {
		return RESULT_CANNOT_DO
	}
	if ai_result_ok(ai_can_defeat_by_attacks(st, actor_slot, counterattacker_slot, u)) {
		return RESULT_OK
	}
	return RESULT_CANNOT_DO
}

ai_can_defeat_any_by_counterattacks :: proc(st: ^Init_State, actor_slot, counterattacker_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, counterattacker_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for u := 0; u < nu; u += 1 {
		r = ai_can_defeat_by_counterattacks(st, actor_slot, counterattacker_slot, u)
		if ai_result_ok(r) { return RESULT_OK }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_overwatch_against_and_defeat :: proc(st: ^Init_State, actor_slot, overwatcher_slot, u: int) -> i32 {
	if ai_could_overwatch_against(st, int(st.units[overwatcher_slot].utype), u) {
		if ai_result_ok(ai_can_defeat_by_fire(st, actor_slot, overwatcher_slot, u)) {
			return RESULT_OK
		}
	}
	return RESULT_CANNOT_DO
}

ai_can_overwatch_against_and_defeat_any :: proc(st: ^Init_State, actor_slot, overwatcher_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, overwatcher_slot) {
		return RESULT_CANNOT_DO
	}
	nu := len(st.units_def.rows)
	noacp := false
	nomat := false
	r: i32 = RESULT_CANNOT_DO
	for u := 0; u < nu; u += 1 {
		r = ai_can_overwatch_against_and_defeat(st, actor_slot, overwatcher_slot, u)
		if ai_result_ok(r) { return RESULT_OK }
		if ai_result_noacp(r) { noacp = true }
		if ai_result_nomat(r) { nomat = true }
	}
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_defend_against_any :: proc(st: ^Init_State, actor_slot, defender_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, defender_slot) {
		return RESULT_CANNOT_DO
	}
	noacp := false
	nomat := false
	r := ai_can_overwatch_against_and_defeat_any(st, actor_slot, defender_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_defeat_any_by_counterattacks(st, actor_slot, defender_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_countercapture_any(st, actor_slot, defender_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	r = ai_can_prevent_capture_of_any(st, actor_slot, defender_slot)
	if ai_result_ok(r) { return RESULT_OK }
	if ai_result_noacp(r) { noacp = true }
	if ai_result_nomat(r) { nomat = true }
	if noacp { return RESULT_NO_ACP }
	if nomat { return RESULT_NO_MATERIAL }
	return RESULT_CANNOT_DO
}

ai_can_explore :: proc(st: ^Init_State, actor_slot, explorer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, explorer_slot) {
		return RESULT_CANNOT_DO
	}
	if ai_uprop(st, int(st.units[explorer_slot].utype), "vision-range") > -1 {
		r := ai_can_move(st, actor_slot, explorer_slot)
		if ai_result_ok(r) { return RESULT_OK }
		return r
	}
	return RESULT_CANNOT_DO
}

ai_can_change_type_to_type_side :: proc(st: ^Init_State, u, u2, side_slot: int) -> i32 {
	if !ai_could_change_type_to(st, u, u2) &&
		i32(u2) != ai_uprop(st, u, "auto-upgrade-to") {
		return RESULT_CANNOT_DO
	}
	if ai_g_turn(st) < itable_get(st, "turn-to-change-type", u, u2) { return RESULT_NO_MATERIAL }
	if !i_type_allowed_on_side(st, u2, side_slot) { return RESULT_CANNOT_DO }
	if ai_uprop(st, u, "cxp-max") < itable_get(st, "cxp-to-change-type", u, u2) {
		return RESULT_CANNOT_DO
	}
	if ai_uprop(st, u2, "tech-max") < ai_uprop(st, u2, "tech-to-change-type-to") {
		return RESULT_CANNOT_DO
	}
	tech: i32 = 0
	if side_slot >= 0 && side_slot < len(st.sides) && u2 < len(st.sides[side_slot].tech) {
		tech = st.sides[side_slot].tech[u2]
	}
	if tech < ai_uprop(st, u2, "tech-to-change-type-to") { return RESULT_NO_MATERIAL }
	na := len(st.advances.rows)
	for a := 0; a < na; a += 1 {
		if itable_get(st, "advance-to-change-type", u, a) == 0 { continue }
		if !i_side_advance_done(st, side_slot, a) { return RESULT_NO_MATERIAL }
	}
	return RESULT_OK
}

ai_can_change_type_to :: proc(st: ^Init_State, actor_slot, morpher_slot, u3: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, morpher_slot) { return RESULT_ERROR }
	rslt := econ_can_act(st, actor_slot, morpher_slot)
	if rslt != RESULT_OK { return rslt }
	u := int(st.units[actor_slot].utype)
	u2 := int(st.units[morpher_slot].utype)
	// AI planning runs at turn start flag FALSE.
	if !ai_could_change_type_to(st, u2, u3) { return RESULT_CANNOT_DO }
	rslt = ai_can_change_type_to_type_side(st, u2, u3, int(st.units[actor_slot].side))
	if rslt != RESULT_OK { return rslt }
	acp := itable_get(st, "acp-to-change-type", u2, u3)
	if !cm_acp_indep(st, u) && !action_has_enough_acp(st, actor_slot, acp) {
		return RESULT_NO_ACP
	}
	morpher := &st.units[morpher_slot]
	if morpher.size < itable_get(st, "size-to-change-type", u2, u3) { return RESULT_NO_MATERIAL }
	if morpher.cxp < itable_get(st, "cxp-to-change-type", u2, u3) { return RESULT_NO_MATERIAL }
	nm := len(st.materials.rows)
	avail := make([dynamic]i64); defer delete(avail)
	availmax := make([dynamic]i64); defer delete(availmax)
	econ_get_materials_availability(st, actor_slot, morpher_slot, &avail, &availmax)
	req := make([dynamic]i64, nm); defer delete(req)
	for m := 0; m < nm; m += 1 {
		req[m] = i64(max(itable_get(st, "material-to-change-type", u2, m),
			itable_get(st, "consumption-per-change-type", u2, m)))
	}
	rslt = econ_can_meet_materials(req[:], avail[:], availmax[:])
	if rslt != RESULT_OK { return rslt }
	nu := len(st.units_def.rows)
	tmp := make([]i32, nu); defer delete(tmp)
	for u4 := 0; u4 < nu; u4 += 1 {
		tmp[u4] = itable_get(st, "occupants-to-change-type", u2, u4)
	}
	occ := int(morpher.occupant)
	for occ >= 0 && occ < len(st.units) {
		u4 := int(st.units[occ].utype)
		if itable_get(st, "occupants-to-change-type", u2, u4) != 0 { tmp[u4] -= 1 }
		occ = int(st.units[occ].nexthere)
	}
	for v in tmp { if v != 0 { return RESULT_NO_MATERIAL } }
	return rslt
}

ai_can_change_type :: proc(st: ^Init_State, actor_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	rslt: i32 = RESULT_CANNOT_DO
	for u2 := 0; u2 < nu; u2 += 1 {
		r := ai_can_change_type_to(st, actor_slot, actor_slot, u2)
		rslt = r
		if ai_result_ok(r) { return r }
	}
	return RESULT_CANNOT_DO
}

ai_can_colonize_type_side :: proc(st: ^Init_State, u, side_slot: int) -> i32 {
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		if !econ_side_can_build(st, side_slot, u2) { continue }
		if !econ_could_create(st, u, u2) { continue }
		for u3 := 0; u3 < nu; u3 += 1 {
			if econ_could_create(st, u2, u3) { return RESULT_OK }
		}
	}
	return RESULT_CANNOT_DO
}

ai_can_colonize :: proc(st: ^Init_State, actor_slot, colonizer_slot: int) -> i32 {
	if !i_hu_in_play(st, actor_slot) || !i_hu_in_play(st, colonizer_slot) {
		return RESULT_CANNOT_DO
	}
	return ai_can_colonize_type_side(st, int(st.units[colonizer_slot].utype), int(st.units[actor_slot].side))
}
