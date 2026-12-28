package engine

import "core:fmt"
import "core:strings"

// Full-state serialization for AI runtime state and per-entity structures.

save_ope_role_w :: proc(w: ^State_Writer, v: AI_OpRole) {
	w_i32(w, v.id); w_i32(w, v.type)
	w_i32(w, v.execs_this_turn); w_i32(w, v.fails_this_turn)
}

save_ope_role_r :: proc(sd: ^Save_Decoder) -> AI_OpRole {
	return AI_OpRole{
		id = d_i32(&sd.d), type = d_i32(&sd.d),
		execs_this_turn = d_i32(&sd.d), fails_this_turn = d_i32(&sd.d),
	}
}

save_theater_w :: proc(w: ^State_Writer, t: ^AI_Theater) {
	w_i32(w, t.id)
	w_bytes(w, t.name)
	w_i32(w, t.x); w_i32(w, t.y)
	w_i32(w, t.xmin); w_i32(w, t.ymin)
	w_i32(w, t.xmax); w_i32(w, t.ymax)
	w_i32(w, t.size); w_i32(w, t.importance)
	w_i32(w, t.allied_units); w_i32(w, t.makers)
	w_i32(w, t.unexplored); w_i32(w, t.allied_bases)
	w_i32(w, t.border); w_i32(w, t.reinforce)
	save_i32_slice_w(w, t.numassigned[:])
	save_i32_slice_w(w, t.numneeded[:])
	save_i32_slice_w(w, t.numtotransport[:])
	save_i32_slice_w(w, t.numenemies[:])
	save_i32_slice_w(w, t.numsuspected[:])
	save_i32_slice_w(w, t.numsuspectedmax[:])
	save_i32_slice_w(w, t.people[:])
	w_i32(w, t.enemystrengthmin); w_i32(w, t.enemystrengthmax)
	w_i32(w, t.units_lost)
}

save_theater_r :: proc(sd: ^Save_Decoder) -> ^AI_Theater {
	t := new(AI_Theater)
	t.id = d_i32(&sd.d)
	t.name = save_str_r(sd)
	t.x = d_i32(&sd.d); t.y = d_i32(&sd.d)
	t.xmin = d_i32(&sd.d); t.ymin = d_i32(&sd.d)
	t.xmax = d_i32(&sd.d); t.ymax = d_i32(&sd.d)
	t.size = d_i32(&sd.d); t.importance = d_i32(&sd.d)
	t.allied_units = d_i32(&sd.d); t.makers = d_i32(&sd.d)
	t.unexplored = d_i32(&sd.d); t.allied_bases = d_i32(&sd.d)
	t.border = d_i32(&sd.d); t.reinforce = d_i32(&sd.d)
	t.numassigned = save_i32_slice_r(sd)
	t.numneeded = save_i32_slice_r(sd)
	t.numtotransport = save_i32_slice_r(sd)
	t.numenemies = save_i32_slice_r(sd)
	t.numsuspected = save_i32_slice_r(sd)
	t.numsuspectedmax = save_i32_slice_r(sd)
	t.people = save_i32_slice_r(sd)
	t.enemystrengthmin = d_i32(&sd.d); t.enemystrengthmax = d_i32(&sd.d)
	t.units_lost = d_i32(&sd.d)
	if !sd.d.ok {
		ai_theater_destroy(t)
		return nil
	}
	return t
}

save_theater_ref_w :: proc(w: ^State_Writer, list: []^AI_Theater, t: ^AI_Theater) {
	idx: i32 = -1
	if t != nil {
		for v, i in list {
			if v == t { idx = i32(i); break }
		}
		if idx < 0 { idx = -2 }
	}
	w_i32(w, idx)
}

save_ai_state_w :: proc(w: ^State_Writer, ai: ^AI_State) {
	w_bool(w, ai.trytowin)
	w_bool(w, ai.report_not_understood)
	w_i32(w, ai.creationdate)
	save_i32_rows_w(w, ai.strengths[:])
	save_i32_rows_w(w, ai.alstrengths[:])
	save_i32_slice_w(w, ai.points[:])
	save_i32_slice_w(w, ai.alpoints[:])
	w_bool(w, ai.initial_strengths_computed)
	save_i32_rows_w(w, ai.strengths0[:])
	save_i32_rows_w(w, ai.alstrengths0[:])
	save_i32_slice_w(w, ai.points0[:])
	save_i32_slice_w(w, ai.alpoints0[:])
	save_i32_slice_w(w, ai.contacted[:])
	save_i32_slice_w(w, ai.homefound[:])
	w_bool(w, ai.analyzegame)
	w_u32(w, u32(len(ai.theaters)))
	for t in ai.theaters { save_theater_w(w, t) }
	w_i32(w, ai.numtheaters)
	save_i32_slice_w(w, ai.areatheaters[:])
	save_theater_ref_w(w, ai.theaters[:], ai.homefront)
	for i := 0; i < 6; i += 1 { save_theater_ref_w(w, ai.theaters[:], ai.perimeters[i]) }
	for i := 0; i < 6; i += 1 { save_theater_ref_w(w, ai.theaters[:], ai.midranges[i]) }
	for i := 0; i < 6; i += 1 { save_theater_ref_w(w, ai.theaters[:], ai.remotes[i]) }
	// theatertable is indexed by theater id; preserve pointers as references.
	w_u32(w, u32(len(ai.theatertable)))
	for t in ai.theatertable { save_theater_ref_w(w, ai.theaters[:], t) }
	w_i32(w, ai.numgoals)
	w_u32(w, u32(len(ai.goals)))
	for g in ai.goals { save_ival_w(w, g) }
	w_i32(w, ai.explorersneeded)
	save_i32_slice_w(w, ai.terrainguess[:])
	save_i32_slice_w(w, ai.actualmix[:])
	save_i32_slice_w(w, ai.expectedmix[:])
	save_i32_slice_w(w, ai.idealmix[:])
	save_i32_slice_w(w, ai.develop_status[:])
	save_i32_slice_w(w, ai.develop_on[:])
	w_u32(w, u32(len(ai.oproles)))
	for r in ai.oproles { save_ope_role_w(w, r) }
	w_bool(w, ai.saved_state_valid)
}

save_ai_state_r :: proc(sd: ^Save_Decoder) -> ^AI_State {
	ai := new(AI_State)
	ai.trytowin = save_bool_r(sd)
	ai.report_not_understood = save_bool_r(sd)
	ai.creationdate = d_i32(&sd.d)
	ai.strengths = save_i32_rows_r(sd)
	ai.alstrengths = save_i32_rows_r(sd)
	ai.points = save_i32_slice_r(sd)
	ai.alpoints = save_i32_slice_r(sd)
	ai.initial_strengths_computed = save_bool_r(sd)
	ai.strengths0 = save_i32_rows_r(sd)
	ai.alstrengths0 = save_i32_rows_r(sd)
	ai.points0 = save_i32_slice_r(sd)
	ai.alpoints0 = save_i32_slice_r(sd)
	ai.contacted = save_i32_slice_r(sd)
	ai.homefound = save_i32_slice_r(sd)
	ai.analyzegame = save_bool_r(sd)
	nt := save_count(sd, 1)
	ai.theaters = make([dynamic]^AI_Theater, 0, nt)
	for i := 0; i < nt && sd.d.ok; i += 1 {
		append(&ai.theaters, save_theater_r(sd))
	}
	ai.numtheaters = d_i32(&sd.d)
	ai.areatheaters = save_i32_slice_r(sd)
	read_ref :: proc(sd: ^Save_Decoder, theaters: []^AI_Theater) -> ^AI_Theater {
		idx := d_i32(&sd.d)
		if idx == -1 { return nil }
		if idx == -2 || idx < 0 || int(idx) >= len(theaters) {
			sd.d.ok = false
			return nil
		}
		return theaters[idx]
	}
	ai.homefront = read_ref(sd, ai.theaters[:])
	for i := 0; i < 6; i += 1 { ai.perimeters[i] = read_ref(sd, ai.theaters[:]) }
	for i := 0; i < 6; i += 1 { ai.midranges[i] = read_ref(sd, ai.theaters[:]) }
	for i := 0; i < 6; i += 1 { ai.remotes[i] = read_ref(sd, ai.theaters[:]) }
	ntt := save_count(sd, 4)
	ai.theatertable = make([dynamic]^AI_Theater, 0, ntt)
	for i := 0; i < ntt && sd.d.ok; i += 1 {
		append(&ai.theatertable, read_ref(sd, ai.theaters[:]))
	}
	ai.numgoals = d_i32(&sd.d)
	ng := save_count(sd, 1)
	ai.goals = make([dynamic]I_Val, 0, ng)
	for i := 0; i < ng && sd.d.ok; i += 1 {
		append(&ai.goals, save_ival_r(sd, 1))
	}
	ai.explorersneeded = d_i32(&sd.d)
	ai.terrainguess = save_i32_slice_r(sd)
	ai.actualmix = save_i32_slice_r(sd)
	ai.expectedmix = save_i32_slice_r(sd)
	ai.idealmix = save_i32_slice_r(sd)
	ai.develop_status = save_i32_slice_r(sd)
	ai.develop_on = save_i32_slice_r(sd)
	nr := save_count(sd, 1)
	ai.oproles = make([dynamic]AI_OpRole, 0, nr)
	for i := 0; i < nr && sd.d.ok; i += 1 {
		append(&ai.oproles, save_ope_role_r(sd))
	}
	ai.saved_state_valid = save_bool_r(sd)
	if !sd.d.ok {
		ai_state_destroy(ai)
		return nil
	}
	return ai
}
