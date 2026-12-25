package engine

// Historical master unit-view cache from kernel/side.c.  AI code deliberately
// depends on lazy allocation and staleness of this cache (for example, a unit's
// cached transport pointer is NULL until the transport's master view has been
// allocated).  Keep these semantics exact rather than reading live links.

ai_mu_update :: proc(st: ^Init_State, slot: int, lookabove: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	tr := int(u.transport_id)
	if lookabove && tr >= 0 {
		ai_mu_update(st, tr, true)
		return
	}
	u.mu_alloc = true
	u.mu_id = u.id
	u.mu_utype = u.utype
	sid: i32 = -1
	if int(u.side) >= 0 && int(u.side) < len(st.sides) {
		sid = st.sides[int(u.side)].id
	}
	u.mu_siden = sid
	u.mu_x = u.x
	u.mu_y = u.y
	u.mu_complete = i_hu_completed(st, slot)
	// fill_out_uview snapshots unit->transport->uview as-is; that pointer is
	// NULL when the transport's own master view has never been allocated.
	if tr >= 0 && tr < len(st.units) && st.units[tr].mu_alloc {
		u.mu_transport = tr
	} else {
		u.mu_transport = -1
	}
	occ := int(u.occupant)
	if occ >= 0 && occ < len(st.units) {
		ai_mu_update(st, occ, false)
		st.units[slot].mu_occupant = occ
	} else {
		u.mu_occupant = -1
	}
	nxt := int(u.nexthere)
	if nxt >= 0 && nxt < len(st.units) {
		ai_mu_update(st, nxt, false)
		st.units[slot].mu_nexthere = nxt
	} else {
		u.mu_nexthere = -1
	}
}

ai_mu_query_from_unit :: proc(st: ^Init_State, slot: int) -> int {
	if slot < 0 || slot >= len(st.units) { return -1 }
	if !i_hu_in_play(st, slot) { return -1 }
	ai_mu_update(st, slot, false)
	return slot
}

ai_mu_query_at :: proc(st: ^Init_State, x, y: i32) -> int {
	if !i_inside_area(st, x, y) { return -1 }
	slot := i_stack_at(st, x, y)
	if slot < 0 { return -1 }
	return ai_mu_query_from_unit(st, slot)
}

ai_mu_next_top :: proc(st: ^Init_State, vslot: int) -> int {
	if vslot < 0 || vslot >= len(st.units) { return -1 }
	if !st.units[vslot].mu_alloc { return -1 }
	return st.units[vslot].mu_nexthere
}
