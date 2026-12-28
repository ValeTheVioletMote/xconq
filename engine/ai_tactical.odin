package engine


// M11 tactical assessment ported from kernel/aitact.cc and the combat estimate
// helpers in kernel/aiunit.cc / kernel/aiunit2.cc.  The historical routines
// consume the shared RNG in a very specific order and use C integer truncation;
// these implementations preserve both.

AI_TC_NONE :: i32(0)
AI_TC_DANGER_IMMEDIATE :: i32(1)

TAC_INT_MAX :: i32(0x7fffffff)

TAC_HIT_NONE :: i32(0x0)
TAC_HIT_ATTACK :: i32(0x1)
TAC_HIT_FIRE :: i32(0x2)
TAC_HIT_DETONATE :: i32(0x4)

TAC_CAPTURE_NONE :: i32(0x0)
TAC_CAPTURE_CAPTURE :: i32(0x1)
TAC_CAPTURE_ATTACK :: i32(0x2)
TAC_CAPTURE_FIRE :: i32(0x4)
TAC_CAPTURE_DETONATE :: i32(0x8)

Tac_View :: struct {
	valid:      bool,
	master:     bool,
	side_slot:  int,
	uv_idx:     int,
	unit_slot:  int, // master path: actual slot; side path may be computed
	utype:      int,
	x:          i32,
	y:          i32,
	siden:      i32,
	uid:        i32,
	occ_uv:     int, // side path occupant view head
	occ_slot:   int, // master path actual occupant slot head
}

ai_tac_side_view :: proc(st: ^Init_State, side_slot: int, uv_idx: int) -> Tac_View {
	if side_slot < 0 || side_slot >= len(st.sides) { return Tac_View{} }
	s := &st.sides[side_slot]
	if uv_idx < 0 || uv_idx >= len(s.unit_views) { return Tac_View{} }
	v := s.unit_views[uv_idx]
	if !v.alive { return Tac_View{} }
	return Tac_View{
		valid = true,
		master = false,
		side_slot = side_slot,
		uv_idx = uv_idx,
		unit_slot = -1,
		utype = int(v.utype),
		x = v.x,
		y = v.y,
		siden = v.siden,
		uid = v.uid,
		occ_uv = v.occupant,
		occ_slot = -1,
	}
}

ai_tac_master_view :: proc(st: ^Init_State, slot: int) -> Tac_View {
	if slot < 0 || slot >= len(st.units) { return Tac_View{} }
	u := &st.units[slot]
	if !u.mu_alloc { return Tac_View{} }
	return Tac_View{
		valid = true,
		master = true,
		side_slot = -1,
		uv_idx = -1,
		unit_slot = slot,
		utype = int(u.mu_utype),
		x = u.mu_x,
		y = u.mu_y,
		siden = u.mu_siden,
		uid = u.mu_id,
		occ_uv = -1,
		occ_slot = u.mu_occupant,
	}
}

ai_tac_first_occ :: proc(st: ^Init_State, tv: Tac_View) -> Tac_View {
	if !tv.valid { return Tac_View{} }
	if tv.master {
		return ai_tac_master_view(st, tv.occ_slot)
	}
	if tv.occ_uv >= 0 { return ai_tac_side_view(st, tv.side_slot, tv.occ_uv) }
	return Tac_View{}
}

ai_tac_next_occ :: proc(st: ^Init_State, tv: Tac_View) -> Tac_View {
	if !tv.valid { return Tac_View{} }
	if tv.master {
		if tv.unit_slot < 0 || tv.unit_slot >= len(st.units) { return Tac_View{} }
		return ai_tac_master_view(st, st.units[tv.unit_slot].mu_nexthere)
	}
	if tv.side_slot < 0 || tv.side_slot >= len(st.sides) { return Tac_View{} }
	if tv.uv_idx < 0 || tv.uv_idx >= len(st.sides[tv.side_slot].unit_views) { return Tac_View{} }
	n := st.sides[tv.side_slot].unit_views[tv.uv_idx].nexthere
	if n >= 0 { return ai_tac_side_view(st, tv.side_slot, n) }
	return Tac_View{}
}

ai_tac_query_unit_slot :: proc(st: ^Init_State, tv: Tac_View) -> int {
	if !tv.valid { return -1 }
	if tv.master {
		if tv.unit_slot < 0 || tv.unit_slot >= len(st.units) { return -1 }
		u := &st.units[tv.unit_slot]
		if u.mu_id == u.id { return tv.unit_slot }
		return -1
	}
	return i_uv_view_unit_slot(st, tv.side_slot, tv.uv_idx)
}

ai_tac_side_view_at :: proc(st: ^Init_State, side_slot: int, x, y: i32) -> Tac_View {
	uv := i_uv_first_at(st, side_slot, x, y)
	return ai_tac_side_view(st, side_slot, uv)
}

ai_tac_side_view_next_top :: proc(st: ^Init_State, tv: Tac_View, x, y: i32) -> Tac_View {
	if !tv.valid || tv.master { return Tac_View{} }
	n := i_uv_next_top(st, tv.side_slot, tv.uv_idx, x, y)
	return ai_tac_side_view(st, tv.side_slot, n)
}

ai_tac_master_stack_first :: proc(st: ^Init_State, x, y: i32) -> Tac_View {
	slot := ai_mu_query_at(st, x, y)
	if slot < 0 { return Tac_View{} }
	return ai_tac_master_view(st, slot)
}

ai_tac_master_view_next_top :: proc(st: ^Init_State, tv: Tac_View, x, y: i32) -> Tac_View {
	_ = x; _ = y
	if !tv.valid || !tv.master { return Tac_View{} }
	if tv.unit_slot < 0 || tv.unit_slot >= len(st.units) { return Tac_View{} }
	return ai_tac_master_view(st, st.units[tv.unit_slot].mu_nexthere)
}

// ---- Combat estimate helpers (aiunit.cc / aiunit2.cc) ----

ai_tac_fire_damage_mean :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_fire_at(st, u, u2) { return 0 }
	return ai_dice1_roll_mean(cm_fire_damage(st, u, u2))
}

ai_tac_attack_damage_mean :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_attack(st, u, u2) { return 0 }
	return ai_dice1_roll_mean(itable_get(st, "damage", u, u2))
}

ai_tac_detonate_0dist_damage_mean :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_damage_by_0dist_detonation(st, u, u2) { return 0 }
	return ai_dice1_roll_mean(itable_get(st, "detonation-damage-at", u, u2))
}

ai_tac_detonate_ranged_damage_mean :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_damage_by_ranged_detonation(st, u, u2) { return 0 }
	return ai_dice1_roll_mean(itable_get(st, "detonation-damage-adjacent", u, u2))
}

ai_tac_detonate_damage_mean :: proc(st: ^Init_State, u, u2: int) -> i32 {
	return (ai_tac_detonate_0dist_damage_mean(st, u, u2) +
		ai_tac_detonate_ranged_damage_mean(st, u, u2)) / 2
}

ai_tac_n_detonations_available :: proc(st: ^Init_State, u: int) -> i32 {
	hppd := ai_uprop(st, u, "hp-per-detonation")
	if hppd == 0 { return TAC_INT_MAX }
	hp := ai_u_hp_max(st, u)
	dets := hp / hppd
	if hp % hppd != 0 { dets += 1 }
	return dets
}

ai_tac_firings_per_turn_est :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_fire_at(st, u, u2) { return 0 }
	hits: i32 = TAC_INT_MAX
	acpcost: i32 = 0
	if !cm_acp_indep(st, u) { acpcost = cm_acp_to_fire(st, u) }
	if acpcost > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acpcost
		if q < hits { hits = q }
	}
	return hits
}

ai_tac_attacks_per_turn_est :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_attack(st, u, u2) { return 0 }
	hits: i32 = TAC_INT_MAX
	acpcost: i32 = 0
	if !cm_acp_indep(st, u) { acpcost = cm_acp_to_attack(st, u, u2) }
	if acpcost > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acpcost
		if q < hits { hits = q }
	}
	return hits
}

ai_tac_detonations_per_turn_est :: proc(st: ^Init_State, u, u2: int) -> i32 {
	if !cm_could_damage_by_detonation(st, u, u2) { return 0 }
	hits: i32 = TAC_INT_MAX
	acpcost: i32 = 0
	if !cm_acp_indep(st, u) { acpcost = cm_acp_to_detonate(st, u) }
	if acpcost > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acpcost
		if q < hits { hits = q }
	}
	return hits
}

ai_tac_capture_attempts_per_turn_est :: proc(st: ^Init_State, u, u2, oside_slot: int) -> i32 {
	if !ai_could_capture_by_capture(st, u, u2, oside_slot) { return 0 }
	attempts: i32 = TAC_INT_MAX
	acpcost: i32 = 0
	if !cm_acp_indep(st, u) { acpcost = cm_acp_to_capture(st, u, u2) }
	if acpcost > 0 {
		q := ai_acp_per_turn_max_wo_effects(st, u) / acpcost
		if q < attempts { attempts = q }
	}
	return attempts
}

ai_tac_firings_mean_to_destroy_raw :: proc(st: ^Init_State, u, u2: int, hp2, dm, hcm: i32) -> i32 {
	if !cm_could_fire_at(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_fire(st, u, u2) { return TAC_INT_MAX }
	dmgmean := (ai_tac_fire_damage_mean(st, u, u2) * dm) / 100
	if dmgmean <= 0 { return TAC_INT_MAX }
	hit := (cm_fire_hit_chance(st, u, u2) * hcm) / 100
	if hit > 100 { hit = 100 }
	dmgmean = (dmgmean * 100) / hit
	hitsmean := hp2 / dmgmean
	if hp2 % dmgmean != 0 { hitsmean += 1 }
	return hitsmean
}

ai_tac_firings_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	return ai_tac_firings_mean_to_destroy_raw(st, u, tv.utype, ai_u_hp_max(st, tv.utype), 100, 100)
}

ai_tac_firings_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	return ai_tac_firings_mean_to_destroy_raw(st, u2,
		int(st.units[def_slot].utype), st.units[def_slot].hp, 100, 100)
}

ai_tac_fire_turns_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	if !cm_could_fire_at(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_fire(st, u, u2) { return TAC_INT_MAX }
	hm := ai_tac_firings_mean_to_destroy_view(st, u, tv)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	hpt := ai_tac_firings_per_turn_est(st, u, u2)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_fire_turns_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	if !cm_could_fire_at(st, u2, u) { return TAC_INT_MAX }
	if !ai_could_destroy_by_fire(st, u2, u) { return TAC_INT_MAX }
	hm := ai_tac_firings_mean_to_destroy_unit(st, u2, def_slot)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	hpt := ai_tac_firings_per_turn_est(st, u2, u)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_attacks_mean_to_destroy_raw :: proc(st: ^Init_State, u, u2: int, hp2, dm, hcm: i32) -> i32 {
	if !cm_could_attack(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_attacks(st, u, u2) { return TAC_INT_MAX }
	admgmean := (ai_tac_attack_damage_mean(st, u, u2) * dm) / 100
	ahit := (itable_get(st, "hit-chance", u, u2) * hcm) / 100
	if ahit > 100 { ahit = 100 }
	admgmean = (admgmean * 100) / ahit
	ddmgmean: i32 = 0
	if ai_uprop(st, u, "detonate-with-attack") != 0 &&
		cm_could_damage_by_detonation(st, u, u2) {
		ddmgmean = (ai_tac_detonate_damage_mean(st, u, u2) * dm) / 100
	}
	dmgmean := admgmean + ddmgmean
	if dmgmean <= 0 { return TAC_INT_MAX }
	hitsmean := hp2 / dmgmean
	if hp2 % dmgmean != 0 { hitsmean += 1 }
	return hitsmean
}

ai_tac_attacks_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	return ai_tac_attacks_mean_to_destroy_raw(st, u, tv.utype, ai_u_hp_max(st, tv.utype), 100, 100)
}

ai_tac_attacks_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	return ai_tac_attacks_mean_to_destroy_raw(st, u2,
		int(st.units[def_slot].utype), st.units[def_slot].hp, 100, 100)
}

ai_tac_attack_turns_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	if !cm_could_attack(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_attacks(st, u, u2) { return TAC_INT_MAX }
	hm := ai_tac_attacks_mean_to_destroy_view(st, u, tv)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	hpt := ai_tac_attacks_per_turn_est(st, u, u2)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_attack_turns_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	if !cm_could_attack(st, u2, u) { return TAC_INT_MAX }
	if !ai_could_destroy_by_attacks(st, u2, u) { return TAC_INT_MAX }
	hm := ai_tac_attacks_mean_to_destroy_unit(st, u2, def_slot)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	hpt := ai_tac_attacks_per_turn_est(st, u2, u)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_detonations_mean_to_destroy_raw :: proc(st: ^Init_State, u, u2: int, hp2, dm: i32) -> i32 {
	if !ai_could_damage_by_detonations(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_detonations(st, u, u2) { return TAC_INT_MAX }
	dmgmean := (ai_tac_detonate_damage_mean(st, u, u2) * dm) / 100
	if dmgmean <= 0 { return TAC_INT_MAX }
	hitsmean := hp2 / dmgmean
	if hp2 % dmgmean != 0 { hitsmean += 1 }
	return hitsmean
}

ai_tac_detonations_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	return ai_tac_detonations_mean_to_destroy_raw(st, u, tv.utype, ai_u_hp_max(st, tv.utype), 100)
}

ai_tac_detonations_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	return ai_tac_detonations_mean_to_destroy_raw(st, u2,
		int(st.units[def_slot].utype), st.units[def_slot].hp, 100)
}

ai_tac_detonate_turns_mean_to_destroy_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	if !cm_could_damage_by_detonation(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_destroy_by_detonations(st, u, u2) { return TAC_INT_MAX }
	hm := ai_tac_detonations_mean_to_destroy_view(st, u, tv)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	dets := ai_tac_n_detonations_available(st, u)
	if dets < hm { return TAC_INT_MAX }
	hpt := ai_tac_detonations_per_turn_est(st, u, u2)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_detonate_turns_mean_to_destroy_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	if !cm_could_damage_by_detonation(st, u2, u) { return TAC_INT_MAX }
	if !ai_could_destroy_by_detonations(st, u2, u) { return TAC_INT_MAX }
	hm := ai_tac_detonations_mean_to_destroy_unit(st, u2, def_slot)
	if hm == TAC_INT_MAX { return TAC_INT_MAX }
	dets := ai_tac_n_detonations_available(st, u2)
	if dets < hm { return TAC_INT_MAX }
	hpt := ai_tac_detonations_per_turn_est(st, u2, u)
	if hpt <= 0 { return TAC_INT_MAX }
	tm := hm / hpt
	if hm % hpt != 0 { tm += 1 }
	return tm
}

ai_tac_firings_mean_to_capture_raw :: proc(st: ^Init_State, u, u2: int, oside_slot: int, ccm: i32) -> i32 {
	if !cm_could_fire_at(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_capture_by_fire(st, u, u2, oside_slot) { return TAC_INT_MAX }
	cc := (cm_fire_hit_chance(st, u, u2) * cm_capture_chance(st, u, u2, oside_slot)) / 100
	cc = (cc * ccm) / 100
	attempts := 100 / cc
	if 100 % cc != 0 { attempts += 1 }
	return attempts
}

ai_tac_firings_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	oside := cm_side_slot_by_id(st, tv.siden)
	attempts := ai_tac_firings_mean_to_capture_raw(st, u, tv.utype, oside, 100)
	if attempts >= ai_tac_firings_mean_to_destroy_view(st, u, tv) { return TAC_INT_MAX }
	return attempts
}

ai_tac_firings_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	oside := int(st.units[def_slot].side)
	attempts := ai_tac_firings_mean_to_capture_raw(st, u2, u, oside, 100)
	if attempts >= ai_tac_firings_mean_to_destroy_unit(st, u2, def_slot) { return TAC_INT_MAX }
	return attempts
}

ai_tac_fire_turns_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	if !cm_could_fire_at(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_capture_by_fire(st, u, u2, -1) { return TAC_INT_MAX }
	cm := ai_tac_firings_mean_to_capture_view(st, u, tv)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_firings_per_turn_est(st, u, u2)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

ai_tac_fire_turns_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	if !cm_could_fire_at(st, u2, u) { return TAC_INT_MAX }
	if !ai_could_capture_by_fire(st, u2, u, -1) { return TAC_INT_MAX }
	cm := ai_tac_firings_mean_to_capture_unit(st, u2, def_slot)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_firings_per_turn_est(st, u2, u)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

ai_tac_attacks_mean_to_capture_raw :: proc(st: ^Init_State, u, u2: int, oside_slot: int, ccm: i32) -> i32 {
	if !cm_could_attack(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_capture_by_attacks(st, u, u2, oside_slot) { return TAC_INT_MAX }
	cc := (itable_get(st, "hit-chance", u, u2) * cm_capture_chance(st, u, u2, oside_slot)) / 100
	cc = (cc * ccm) / 100
	attempts := 100 / cc
	if 100 % cc != 0 { attempts += 1 }
	return attempts
}

ai_tac_attacks_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	oside := cm_side_slot_by_id(st, tv.siden)
	attempts := ai_tac_attacks_mean_to_capture_raw(st, u, tv.utype, oside, 100)
	if attempts >= ai_tac_attacks_mean_to_destroy_view(st, u, tv) { return TAC_INT_MAX }
	return attempts
}

ai_tac_attacks_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	oside := int(st.units[def_slot].side)
	attempts := ai_tac_attacks_mean_to_capture_raw(st, u2, u, oside, 100)
	if attempts >= ai_tac_attacks_mean_to_destroy_unit(st, u2, def_slot) { return TAC_INT_MAX }
	return attempts
}

ai_tac_attack_turns_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	if !cm_could_attack(st, u, u2) { return TAC_INT_MAX }
	if !ai_could_capture_by_attacks(st, u, u2, -1) { return TAC_INT_MAX }
	cm := ai_tac_attacks_mean_to_capture_view(st, u, tv)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_attacks_per_turn_est(st, u, u2)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

ai_tac_attack_turns_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	oside := int(st.units[def_slot].side)
	if !cm_could_attack(st, u2, u) { return TAC_INT_MAX }
	if !ai_could_capture_by_attacks(st, u2, u, oside) { return TAC_INT_MAX }
	cm := ai_tac_attacks_mean_to_capture_unit(st, u2, def_slot)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_attacks_per_turn_est(st, u2, u)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

ai_tac_attempts_mean_to_capture_raw :: proc(st: ^Init_State, u, u2: int, oside_slot: int, ccm: i32) -> i32 {
	if !cm_could_capture(st, u, u2, int(oside_slot)) { return TAC_INT_MAX }
	if !ai_could_capture_by_capture(st, u, u2, oside_slot) { return TAC_INT_MAX }
	cc := (cm_capture_chance(st, u, u2, oside_slot) * ccm) / 100
	attempts := 100 / cc
	if 100 % cc != 0 { attempts += 1 }
	return attempts
}

ai_tac_attempts_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	oside := cm_side_slot_by_id(st, tv.siden)
	return ai_tac_attempts_mean_to_capture_raw(st, u, tv.utype, oside, 100)
}

ai_tac_attempts_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	oside := int(st.units[def_slot].side)
	return ai_tac_attempts_mean_to_capture_raw(st, u2, u, oside, 100)
}

ai_tac_capture_turns_mean_to_capture_view :: proc(st: ^Init_State, u: int, tv: Tac_View) -> i32 {
	u2 := tv.utype
	oside := cm_side_slot_by_id(st, tv.siden)
	if !cm_could_capture(st, u, u2, oside) { return TAC_INT_MAX }
	if !ai_could_capture_by_capture(st, u, u2, oside) { return TAC_INT_MAX }
	cm := ai_tac_attempts_mean_to_capture_view(st, u, tv)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_capture_attempts_per_turn_est(st, u, u2, oside)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

ai_tac_capture_turns_mean_to_capture_unit :: proc(st: ^Init_State, u2, def_slot: int) -> i32 {
	if def_slot < 0 || def_slot >= len(st.units) { return TAC_INT_MAX }
	u := int(st.units[def_slot].utype)
	oside := int(st.units[def_slot].side)
	if !cm_could_capture(st, u2, u, oside) { return TAC_INT_MAX }
	if !ai_could_capture_by_capture(st, u2, u, oside) { return TAC_INT_MAX }
	cm := ai_tac_attempts_mean_to_capture_unit(st, u2, def_slot)
	if cm == TAC_INT_MAX { return TAC_INT_MAX }
	cpt := ai_tac_capture_attempts_per_turn_est(st, u2, u, oside)
	if cpt <= 0 { return TAC_INT_MAX }
	tm := cm / cpt
	if cm % cpt != 0 { tm += 1 }
	return tm
}

// ---- Hit/capture method selection ----

ai_tac_choose_best_hit_method_raw :: proc(st: ^Init_State, hitmethod, fhm, ahm, dhm, ftm, atm, dtm: i32) -> i32 {
	hm := hitmethod
	if hm == TAC_HIT_NONE { return hm }
	if ftm == TAC_INT_MAX { hm &= ~TAC_HIT_FIRE }
	if atm == TAC_INT_MAX { hm &= ~TAC_HIT_ATTACK }
	if dtm == TAC_INT_MAX { hm &= ~TAC_HIT_DETONATE }
	if (hm & TAC_HIT_FIRE) != 0 {
		if (ftm > atm) || (ftm == atm && fhm > ahm) { hm &= ~TAC_HIT_FIRE }
		if (ftm > dtm) || (ftm == dtm && fhm > dhm) { hm &= ~TAC_HIT_FIRE }
	}
	if (hm & TAC_HIT_ATTACK) != 0 {
		if (atm > ftm) || (atm == ftm && ahm > fhm) { hm &= ~TAC_HIT_ATTACK }
		if (atm > dtm) || (atm == dtm && ahm > dhm) { hm &= ~TAC_HIT_ATTACK }
	}
	if (hm & TAC_HIT_DETONATE) != 0 {
		if (dtm > ftm) || (dtm == ftm && dhm > fhm) { hm &= ~TAC_HIT_DETONATE }
		if (dtm > atm) || (dtm == atm && dhm > ahm) { hm &= ~TAC_HIT_DETONATE }
	}
	if (hm & TAC_HIT_FIRE) != 0 && (hm & TAC_HIT_ATTACK) != 0 {
		if init_rng_flip_coin(st) { hm = TAC_HIT_FIRE } else { hm = TAC_HIT_ATTACK }
	}
	if (hm & TAC_HIT_FIRE) != 0 { hm = TAC_HIT_FIRE }
	if (hm & TAC_HIT_ATTACK) != 0 { hm = TAC_HIT_ATTACK }
	if (hm & TAC_HIT_DETONATE) != 0 { hm = TAC_HIT_DETONATE }
	return hm
}

ai_tac_choose_best_hit_method :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return TAC_HIT_NONE }
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { return TAC_HIT_NONE }
	u := int(st.units[slot].utype)
	u2 := tv.utype
	dist := i_distance(st, st.units[slot].x, st.units[slot].y, tv.x, tv.y)
	hitmethod: i32 = TAC_HIT_NONE
	if dist <= cm_fire_range(st, u, u2) { hitmethod |= TAC_HIT_FIRE }
	if dist <= cm_attack_range(st, u, u2) { hitmethod |= TAC_HIT_ATTACK }
	if dist <= cm_detonate_urange(st, u, u2) { hitmethod |= TAC_HIT_DETONATE }
	fhm: i32 = TAC_INT_MAX; ahm: i32 = TAC_INT_MAX; dhm: i32 = TAC_INT_MAX
	ftm: i32 = TAC_INT_MAX; atm: i32 = TAC_INT_MAX; dtm: i32 = TAC_INT_MAX
	if (hitmethod & TAC_HIT_FIRE) != 0 {
		fhm = ai_tac_firings_mean_to_destroy_view(st, u, tv)
		ftm = ai_tac_fire_turns_mean_to_destroy_view(st, u, tv)
	}
	if (hitmethod & TAC_HIT_ATTACK) != 0 {
		ahm = ai_tac_attacks_mean_to_destroy_view(st, u, tv)
		atm = ai_tac_attack_turns_mean_to_destroy_view(st, u, tv)
	}
	if (hitmethod & TAC_HIT_DETONATE) != 0 {
		dhm = ai_tac_detonations_mean_to_destroy_view(st, u, tv)
		dtm = ai_tac_detonate_turns_mean_to_destroy_view(st, u, tv)
	}
	return ai_tac_choose_best_hit_method_raw(st, hitmethod, fhm, ahm, dhm, ftm, atm, dtm)
}

ai_tac_guess_best_hit_method_used_by :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return TAC_HIT_NONE }
	u := int(st.units[slot].utype)
	u2 := tv.utype
	dist := i_distance(st, st.units[slot].x, st.units[slot].y, tv.x, tv.y)
	hitmethod: i32 = TAC_HIT_NONE
	if dist <= cm_fire_range(st, u2, u) { hitmethod |= TAC_HIT_FIRE }
	if dist <= cm_attack_range(st, u2, u) { hitmethod |= TAC_HIT_ATTACK }
	if dist <= cm_detonate_urange(st, u2, u) { hitmethod |= TAC_HIT_DETONATE }
	fhm: i32 = TAC_INT_MAX; ahm: i32 = TAC_INT_MAX; dhm: i32 = TAC_INT_MAX
	ftm: i32 = TAC_INT_MAX; atm: i32 = TAC_INT_MAX; dtm: i32 = TAC_INT_MAX
	if (hitmethod & TAC_HIT_FIRE) != 0 {
		fhm = ai_tac_firings_mean_to_destroy_unit(st, u2, slot)
		ftm = ai_tac_fire_turns_mean_to_destroy_unit(st, u2, slot)
	}
	if (hitmethod & TAC_HIT_ATTACK) != 0 {
		ahm = ai_tac_attacks_mean_to_destroy_unit(st, u2, slot)
		atm = ai_tac_attack_turns_mean_to_destroy_unit(st, u2, slot)
	}
	if (hitmethod & TAC_HIT_DETONATE) != 0 {
		dhm = ai_tac_detonations_mean_to_destroy_unit(st, u2, slot)
		dtm = ai_tac_detonate_turns_mean_to_destroy_unit(st, u2, slot)
	}
	return ai_tac_choose_best_hit_method_raw(st, hitmethod, fhm, ahm, dhm, ftm, atm, dtm)
}

ai_tac_choose_best_capture_method_raw :: proc(st: ^Init_State, capmethod, fcm, acm, dccm, ftm, atm, dctm: i32) -> i32 {
	cm := capmethod
	if cm == TAC_CAPTURE_NONE { return cm }
	if fcm == TAC_INT_MAX { cm &= ~TAC_CAPTURE_FIRE }
	if acm == TAC_INT_MAX { cm &= ~TAC_CAPTURE_ATTACK }
	if dccm == TAC_INT_MAX { cm &= ~TAC_CAPTURE_CAPTURE }
	if (cm & TAC_CAPTURE_FIRE) != 0 {
		if (ftm > atm) || (ftm == atm && fcm > acm) { cm &= ~TAC_CAPTURE_FIRE }
		if (ftm > dctm) || (ftm == dctm && fcm > dccm) { cm &= ~TAC_CAPTURE_FIRE }
	}
	if (cm & TAC_CAPTURE_ATTACK) != 0 {
		if (atm > ftm) || (atm == ftm && acm > fcm) { cm &= ~TAC_CAPTURE_ATTACK }
		if (atm > dctm) || (atm == dctm && acm > dccm) { cm &= ~TAC_CAPTURE_ATTACK }
	}
	if (cm & TAC_CAPTURE_DETONATE) != 0 {
		if (dctm > ftm) || (dctm == ftm && dccm > fcm) { cm &= ~TAC_CAPTURE_DETONATE }
		if (dctm > atm) || (dctm == atm && dccm > acm) { cm &= ~TAC_CAPTURE_DETONATE }
	}
	if (cm & TAC_CAPTURE_CAPTURE) != 0 { cm = TAC_CAPTURE_CAPTURE }
	if (cm & TAC_CAPTURE_FIRE) != 0 && (cm & TAC_CAPTURE_ATTACK) != 0 {
		if init_rng_flip_coin(st) { cm = TAC_CAPTURE_FIRE } else { cm = TAC_CAPTURE_ATTACK }
	}
	if (cm & TAC_CAPTURE_FIRE) != 0 { cm = TAC_CAPTURE_FIRE }
	if (cm & TAC_CAPTURE_ATTACK) != 0 { cm = TAC_CAPTURE_ATTACK }
	return cm
}

ai_tac_choose_best_capture_method :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return TAC_CAPTURE_NONE }
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { return TAC_HIT_NONE }
	u := int(st.units[slot].utype)
	u2 := tv.utype
	dist := i_distance(st, st.units[slot].x, st.units[slot].y, tv.x, tv.y)
	capmethod: i32 = TAC_CAPTURE_NONE
	if dist <= cm_fire_range(st, u, u2) { capmethod |= TAC_CAPTURE_FIRE }
	if dist <= cm_attack_range(st, u, u2) { capmethod |= TAC_CAPTURE_ATTACK }
	if dist <= 1 { capmethod |= TAC_CAPTURE_CAPTURE }
	fcm: i32 = TAC_INT_MAX; acm: i32 = TAC_INT_MAX; dccm: i32 = TAC_INT_MAX
	ftm: i32 = TAC_INT_MAX; atm: i32 = TAC_INT_MAX; dctm: i32 = TAC_INT_MAX
	if (capmethod & TAC_CAPTURE_FIRE) != 0 {
		fcm = ai_tac_firings_mean_to_capture_view(st, u, tv)
		ftm = ai_tac_fire_turns_mean_to_capture_view(st, u, tv)
	}
	if (capmethod & TAC_CAPTURE_ATTACK) != 0 {
		acm = ai_tac_attacks_mean_to_capture_view(st, u, tv)
		atm = ai_tac_attack_turns_mean_to_capture_view(st, u, tv)
	}
	if (capmethod & TAC_CAPTURE_CAPTURE) != 0 {
		dccm = ai_tac_attempts_mean_to_capture_view(st, u, tv)
		dctm = ai_tac_capture_turns_mean_to_capture_view(st, u, tv)
	}
	return ai_tac_choose_best_capture_method_raw(st, capmethod, fcm, acm, dccm, ftm, atm, dctm)
}

ai_tac_guess_best_capture_method_used_by :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return TAC_CAPTURE_NONE }
	u := int(st.units[slot].utype)
	u2 := tv.utype
	dist := i_distance(st, st.units[slot].x, st.units[slot].y, tv.x, tv.y)
	capmethod: i32 = TAC_CAPTURE_NONE
	if dist <= cm_fire_range(st, u2, u) { capmethod |= TAC_CAPTURE_FIRE }
	if dist <= cm_attack_range(st, u2, u) { capmethod |= TAC_CAPTURE_ATTACK }
	if dist <= 1 { capmethod |= TAC_CAPTURE_CAPTURE }
	fcm: i32 = TAC_INT_MAX; acm: i32 = TAC_INT_MAX; dccm: i32 = TAC_INT_MAX
	ftm: i32 = TAC_INT_MAX; atm: i32 = TAC_INT_MAX; dctm: i32 = TAC_INT_MAX
	if (capmethod & TAC_CAPTURE_FIRE) != 0 {
		fcm = ai_tac_firings_mean_to_capture_unit(st, u2, slot)
		ftm = ai_tac_fire_turns_mean_to_capture_unit(st, u2, slot)
	}
	if (capmethod & TAC_CAPTURE_ATTACK) != 0 {
		acm = ai_tac_attacks_mean_to_capture_unit(st, u2, slot)
		atm = ai_tac_attack_turns_mean_to_capture_unit(st, u2, slot)
	}
	if (capmethod & TAC_CAPTURE_CAPTURE) != 0 {
		dccm = ai_tac_attempts_mean_to_capture_unit(st, u2, slot)
		dctm = ai_tac_capture_turns_mean_to_capture_unit(st, u2, slot)
	}
	return ai_tac_choose_best_capture_method_raw(st, capmethod, fcm, acm, dccm, ftm, atm, dctm)
}

ai_tac_turns_to_defeat_best_ratio :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	u := int(st.units[slot].utype)
	u2 := tv.utype
	hm := ai_tac_choose_best_hit_method(st, slot, tv)
	hm2 := ai_tac_guess_best_hit_method_used_by(st, slot, tv)
	cm := ai_tac_choose_best_capture_method(st, slot, tv)
	cm2 := ai_tac_guess_best_capture_method_used_by(st, slot, tv)
	ht: i32 = TAC_INT_MAX; ht2: i32 = TAC_INT_MAX
	ct: i32 = TAC_INT_MAX; ct2: i32 = TAC_INT_MAX
	switch hm {
	case TAC_HIT_FIRE: ht = ai_tac_fire_turns_mean_to_destroy_view(st, u, tv)
	case TAC_HIT_ATTACK: ht = ai_tac_attack_turns_mean_to_destroy_view(st, u, tv)
	case TAC_HIT_DETONATE: ht = ai_tac_detonate_turns_mean_to_destroy_view(st, u, tv)
	}
	switch hm2 {
	case TAC_HIT_FIRE: ht2 = ai_tac_fire_turns_mean_to_destroy_unit(st, u2, slot)
	case TAC_HIT_ATTACK: ht2 = ai_tac_attack_turns_mean_to_destroy_unit(st, u2, slot)
	case TAC_HIT_DETONATE: ht2 = ai_tac_detonate_turns_mean_to_destroy_unit(st, u2, slot)
	}
	switch cm {
	case TAC_CAPTURE_FIRE: ct = ai_tac_fire_turns_mean_to_capture_view(st, u, tv)
	case TAC_CAPTURE_ATTACK: ct = ai_tac_attack_turns_mean_to_capture_view(st, u, tv)
	case TAC_CAPTURE_CAPTURE: ct = ai_tac_capture_turns_mean_to_capture_view(st, u, tv)
	}
	switch cm2 {
	case TAC_CAPTURE_FIRE: ct2 = ai_tac_fire_turns_mean_to_capture_unit(st, u2, slot)
	case TAC_CAPTURE_ATTACK: ct2 = ai_tac_attack_turns_mean_to_capture_unit(st, u2, slot)
	case TAC_CAPTURE_CAPTURE: ct2 = ai_tac_capture_turns_mean_to_capture_unit(st, u2, slot)
	}
	dt := min(ht, ct)
	dt2 := min(ht2, ct2)
	return dt / dt2
}

// ---- Threat assessment ----

ai_tac_hit_range :: proc(st: ^Init_State, u, u2: int) -> i32 {
	r := cm_fire_range(st, u, u2)
	a := cm_attack_range(st, u, u2)
	if a > r { r = a }
	d := cm_detonate_urange(st, u, u2)
	if d > r { r = d }
	return r
}

ai_tac_hit_range_max :: proc(st: ^Init_State) -> i32 {
	nu := len(st.units_def.rows)
	best: i32 = -2
	for u := 0; u < nu; u += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			r := ai_tac_hit_range(st, u, u2)
			if r > best { best = r }
		}
	}
	return best
}

ai_tac_seems_safe_against :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> bool {
	if slot < 0 || slot >= len(st.units) { return true }
	unit := &st.units[slot]
	side_slot := int(unit.side)
	u := int(unit.utype)
	u2 := tv.utype
	oside_slot := cm_side_slot_by_id(st, tv.siden)
	if side_slot == oside_slot {
		vslot := ai_tac_query_unit_slot(st, tv)
		if vslot == slot { return true }
	}
	dist := i_distance(st, unit.x, unit.y, tv.x, tv.y)
	if ai_trusted_side(st, side_slot, oside_slot) &&
		dist > cm_detonate_urange(st, u2, u) {
		return true
	}
	if dist > ai_tac_hit_range(st, u2, u) { return true }
	if !ai_could_hit(st, u2, u) { return true }
	if !ai_could_damage(st, u2, u) { return true }
	return false
}

ai_tac_is_frightened_by :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	u := int(st.units[slot].utype)
	u2 := tv.utype
	numfears: i32 = 0
	{
		occ := ai_tac_first_occ(st, tv)
		for occ.valid {
			numfears += ai_tac_is_frightened_by(st, slot, occ)
			occ = ai_tac_next_occ(st, occ)
		}
	}
	{
		occ_slot := int(st.units[slot].occupant)
		for occ_slot >= 0 && occ_slot < len(st.units) {
			next := int(st.units[occ_slot].nexthere)
			numfears += ai_tac_is_frightened_by(st, occ_slot, tv)
			occ_slot = next
		}
	}
	if ai_tac_seems_safe_against(st, slot, tv) { return numfears }
	twu := ai_total_worth(st, u)
	wr: i32
	if twu > 0 {
		wr = (2 * ai_total_worth(st, u2)) / twu
	} else {
		wr = TAC_INT_MAX
	}
	if ai_tac_turns_to_defeat_best_ratio(st, slot, tv) >= wr { numfears += 1 }
	return numfears
}

ai_tac_is_harassed_by :: proc(st: ^Init_State, slot: int, tv: Tac_View) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	numhars: i32 = 0
	{
		occ := ai_tac_first_occ(st, tv)
		for occ.valid {
			numhars += ai_tac_is_harassed_by(st, slot, occ)
			occ = ai_tac_next_occ(st, occ)
		}
	}
	{
		occ_slot := int(st.units[slot].occupant)
		for occ_slot >= 0 && occ_slot < len(st.units) {
			next := int(st.units[occ_slot].nexthere)
			numhars += ai_tac_is_harassed_by(st, occ_slot, tv)
			occ_slot = next
		}
	}
	if ai_tac_seems_safe_against(st, slot, tv) { return numhars }
	numhars += 1
	return numhars
}

ai_tac_choose_flee_direction :: proc(st: ^Init_State, slot: int, feardirs: []i32, hardirs: []i32) -> i32 {
	if slot < 0 || slot >= len(st.units) { return -1 }
	unit := &st.units[slot]
	u := int(unit.utype)
	side_slot := int(unit.side)
	fleedirs: [6]i32
	fleedirsgood: [6]i32
	fleedirsbest: [6]i32
	canflee := true
	canfleewell := true
	runlen: i32 = 0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, _ := i_point_in_dir(st, unit.x, unit.y, dir)
		if econ_can_survive_on_known_ai(st, u, side_slot, x1, y1, nil) != RESULT_OK {
			continue
		}
		if feardirs[dir] == 0 {
			if feardirs[i_dopp(dir)] != 0 { fleedirs[dir] = 2 } else { fleedirs[dir] = 1 }
			canflee = true
		}
		if fleedirs[dir] != 0 && hardirs[dir] == 0 {
			fleedirsgood[dir] = fleedirs[dir]
			canfleewell = true
		}
	}
	if !canflee { return -1 }
	dirbest: i32 = -1
	dirscorebest: i32 = 0
	if canfleewell {
		runlen = 0
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			if fleedirsgood[dir] != 0 { runlen += 1 }
			if fleedirsgood[dir] == 0 && runlen != 0 {
				dirbest = dir - runlen / 2 - 1
				if dirbest >= 0 && dirbest < NUMDIRS {
					fleedirsbest[int(dirbest)] = fleedirs[int(dirbest)] * runlen
				}
				runlen = 0
			}
		}
		if runlen == NUMDIRS { return init_rng_xrandom(st, NUMDIRS) }
		if runlen != 0 {
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				fleedirsbest[int(dir)] = 0
				if fleedirsgood[dir] != 0 { runlen += 1 }
				if fleedirsgood[dir] == 0 {
					dirbest = dir - runlen / 2 - 1
					if dirbest < 0 { dirbest = NUMDIRS + dirbest }
					if dirbest >= 0 && dirbest < NUMDIRS {
						fleedirsbest[int(dirbest)] = fleedirs[int(dirbest)] * runlen
					}
					break
				}
			}
		}
		dirbest = -1
		dirscorebest = 0
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			if (fleedirsbest[int(dir)] > dirscorebest) ||
				(fleedirsbest[int(dir)] == dirscorebest && init_rng_flip_coin(st)) {
				dirbest = dir
				dirscorebest = fleedirsbest[int(dir)]
			}
		}
		return dirbest
	}
	runlen = 0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		if fleedirs[dir] != 0 { runlen += 1 }
		if fleedirs[dir] == 0 && runlen != 0 {
			dirbest = dir - runlen / 2 - 1
			if dirbest >= 0 && dirbest < NUMDIRS {
				fleedirsbest[int(dirbest)] = fleedirs[int(dirbest)] * runlen
			}
			runlen = 0
		}
	}
	if runlen == NUMDIRS { return init_rng_xrandom(st, NUMDIRS) }
	if runlen != 0 {
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			fleedirsbest[int(dir)] = 0
			if fleedirs[dir] != 0 { runlen += 1 }
			if fleedirs[dir] == 0 {
				dirbest = dir - runlen / 2 - 1
				if dirbest < 0 { dirbest = NUMDIRS + dirbest }
				if dirbest >= 0 && dirbest < NUMDIRS {
					fleedirsbest[int(dirbest)] = fleedirs[int(dirbest)] * runlen
				}
				break
			}
		}
	}
	dirbest = -1
	dirscorebest = 0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		if (fleedirsbest[int(dir)] > dirscorebest) ||
			(fleedirsbest[int(dir)] == dirscorebest && init_rng_flip_coin(st)) {
			dirbest = dir
			dirscorebest = fleedirsbest[int(dir)]
		}
	}
	return dirbest
}

ai_tac_handle_immediate_danger :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return AI_TC_NONE }
	unit := &st.units[slot]
	u := int(unit.utype)
	side_slot := int(unit.side)
	feardirs: [7]i32
	hardirs: [7]i32
	numfearstot: i32 = 0
	numharstot: i32 = 0
	taccon: i32 = AI_TC_NONE
	range := ai_tac_hit_range_max(st)
	if i_u_mobile(st, u) { range += ai_uprop(st, u, "move-range") }
	ux := unit.x; uy := unit.y
	see_all := ai_side_see_all(st, side_slot)
	for x1 := ux - range; x1 <= ux + range; x1 += 1 {
		y1_start := max(uy - range, uy - range + ux - x1)
		y1_end := min(uy + range, uy + range + ux - x1)
		for y1 := y1_start; y1 <= y1_end; y1 += 1 {
			if !i_inside_area(st, x1, y1) { continue }
			if i_terrain_view_val(st, side_slot, x1, y1) == 0 { continue }
			if see_all {
				tv := ai_tac_master_stack_first(st, x1, y1)
				for tv.valid {
					nf := ai_tac_is_frightened_by(st, slot, tv)
					if nf != 0 {
						numfearstot += nf
						taccon = AI_TC_DANGER_IMMEDIATE
						if x1 == ux && y1 == uy {
							feardirs[NUMDIRS] += nf
						} else {
							feardirs[i_vec_approx_dir(x1 - ux, y1 - uy)] += nf
						}
					} else {
						nh := ai_tac_is_harassed_by(st, slot, tv)
						if nh != 0 {
							numharstot += nh
							taccon = AI_TC_DANGER_IMMEDIATE
							if x1 == ux && y1 == uy {
								hardirs[NUMDIRS] += nh
							} else {
								hardirs[i_vec_approx_dir(x1 - ux, y1 - uy)] += nh
							}
						}
					}
					tv = ai_tac_master_view_next_top(st, tv, x1, y1)
				}
			} else {
				tv := ai_tac_side_view_at(st, side_slot, x1, y1)
				for tv.valid {
					nf := ai_tac_is_frightened_by(st, slot, tv)
					if nf != 0 {
						numfearstot += nf
						taccon = AI_TC_DANGER_IMMEDIATE
						if x1 == ux && y1 == uy {
							feardirs[NUMDIRS] += nf
						} else {
							feardirs[i_vec_approx_dir(x1 - ux, y1 - uy)] += nf
						}
					} else {
						nh := ai_tac_is_harassed_by(st, slot, tv)
						if nh != 0 {
							numharstot += nh
							taccon = AI_TC_DANGER_IMMEDIATE
							if x1 == ux && y1 == uy {
								hardirs[NUMDIRS] += nh
							} else {
								hardirs[i_vec_approx_dir(x1 - ux, y1 - uy)] += nh
							}
						}
					}
					tv = ai_tac_side_view_next_top(st, tv, x1, y1)
				}
			}
		}
	}
	if numfearstot == 0 && numharstot == 0 { return AI_TC_NONE }
	if i_u_mobile(st, u) && numfearstot != 0 {
		fleedir := ai_tac_choose_flee_direction(st, slot, feardirs[:], hardirs[:])
		if fleedir != -1 {
			ai_push_move_dir_task(st, slot, fleedir, 1)
		} else {
			ai_push_sentry_task(st, slot, 1)
		}
		return taccon
	}
	return taccon
}

ai_handle_tactical_situation :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return AI_TC_NONE }
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { return AI_TC_NONE }
	return ai_tac_handle_immediate_danger(st, slot)
}
