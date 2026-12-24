package engine

// Port of kernel/supply.c (new supply system) with historical heap, zone,
// interdiction, deterioration, and random remainder ordering.

Supply_Mat_Stats :: struct {
	mtype: int,
	supply: i64,
	demand: i64,
	weight: i64,
	wdemand: i64,
}

Supply_Mat_Class :: struct {
	members: [dynamic]int, // in historical class processing order
}

Supply_Heap_Node :: struct {
	pot: i32,
	x: i16,
	y: i16,
}

Supply_Zone_Node :: struct {
	re: i16,
	uw: i16,
	unit: int,
}

Supply_Ctx :: struct {
	st: ^Init_State,
	side_slot: int,
	snum: i32,
	m: int,
	tmp1: []i16,
	tmp2: []i16,
	nonet: []i32, // neti per unit type
	clip_in: []i32, // index ut*num_materials + m
	classes: [dynamic]Supply_Mat_Class,
	heap: [dynamic]Supply_Heap_Node, // 1-based heap, index 0 unused
	zones: [dynamic]Supply_Zone_Node,
	// current material statistics per class member (parallel to class.members)
	stats: [dynamic]Supply_Mat_Stats,
}

supply_init_ctx :: proc(st: ^Init_State, side_slot: int) -> (ctx: Supply_Ctx, active: bool) {
	ctx.st = st
	ctx.side_slot = side_slot
	ctx.snum = st.sides[side_slot].id if side_slot >= 0 && side_slot < len(st.sides) else 0
	nm := len(st.materials.rows)
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	n := i_cell_count(st)
	ctx.tmp1 = make([]i16, n)
	ctx.tmp2 = make([]i16, n)
	ctx.nonet = make([]i32, nu)
	ctx.clip_in = make([]i32, max(nm * nu, 0))
	ctx.classes = make([dynamic]Supply_Mat_Class)
	ctx.heap = make([dynamic]Supply_Heap_Node)
	ctx.zones = make([dynamic]Supply_Zone_Node)
	ctx.stats = make([dynamic]Supply_Mat_Stats)
	if nm == 0 { return ctx, false }
	for u := 0; u < nu; u += 1 {
		total: i32 = 0
		for m := 0; m < nm; m += 1 {
			total += i32(itable_get(st, "supply-importance", u, m))
			clip := i32(itable_get(st, "supply-in-threshold", u, m))
			stor := i32(itable_get(st, "unit-storage-x", u, m))
			if clip > stor { clip = stor }
			ctx.clip_in[u * nm + m] = clip
		}
		ctx.nonet[u] = total
	}
	mad := make([]bool, nm)
	defer delete(mad)
	for m := 0; m < nm; m += 1 {
		if mad[m] { continue }
		used := false
		for u := 0; u < nu; u += 1 {
			if itable_get(st, "supply-potential", u, m) > 0 { used = true; break }
		}
		if !used { continue }
		mad[m] = true
		// Historical class construction prepends later materials to the class;
		// processing iterates that prepended list.
		cl := Supply_Mat_Class{members = make([dynamic]int)}
		append(&cl.members, m)
		for m2 := 0; m2 < nm; m2 += 1 {
			if mad[m2] { continue }
			match := true
			for u := 0; u < nu; u += 1 {
				if itable_get(st, "supply-potential", u, m) != itable_get(st, "supply-potential", u, m2) ||
					itable_get(st, "supply-interdiction-at-for-material", u, m) != itable_get(st, "supply-interdiction-at-for-material", u, m2) ||
					itable_get(st, "supply-interdiction-adjacent-for-material", u, m) != itable_get(st, "supply-interdiction-adjacent-for-material", u, m2) {
					match = false
					break
				}
			}
			if match {
				for t := 0; t < nt; t += 1 {
					if itable_get(st, "supply-deterioration", t, m) != itable_get(st, "supply-deterioration", t, m2) ||
						itable_get(st, "supply-enemy-interdiction", t, m) != itable_get(st, "supply-enemy-interdiction", t, m2) ||
						itable_get(st, "supply-neutral-interdiction", t, m) != itable_get(st, "supply-neutral-interdiction", t, m2) {
						match = false
						break
					}
				}
			}
			if match {
				mad[m2] = true
				// prepend
				append(&cl.members, 0)
				for i := len(cl.members) - 1; i > 0; i -= 1 { cl.members[i] = cl.members[i-1] }
				cl.members[0] = m2
			}
		}
		append(&ctx.classes, cl)
	}
	// Classes are processed from the last created class backwards (next_class).
	return ctx, len(ctx.classes) > 0
}

supply_destroy_ctx :: proc(ctx: ^Supply_Ctx) {
	for &cl in ctx.classes { delete(cl.members) }
	delete(ctx.classes)
	delete(ctx.tmp1)
	delete(ctx.tmp2)
	delete(ctx.nonet)
	delete(ctx.clip_in)
	delete(ctx.heap)
	delete(ctx.zones)
	delete(ctx.stats)
}

supply_tmp1_get :: proc(ctx: ^Supply_Ctx, x, y: i32) -> i32 {
	idx := i_cell_index(ctx.st, x, y)
	if idx < 0 || idx >= len(ctx.tmp1) { return 0 }
	return i32(ctx.tmp1[idx])
}

supply_tmp1_set :: proc(ctx: ^Supply_Ctx, x, y: i32, v: i32) {
	idx := i_cell_index(ctx.st, x, y)
	if idx < 0 || idx >= len(ctx.tmp1) { return }
	ctx.tmp1[idx] = i16(v)
}

supply_tmp2_get :: proc(ctx: ^Supply_Ctx, x, y: i32) -> i32 {
	idx := i_cell_index(ctx.st, x, y)
	if idx < 0 || idx >= len(ctx.tmp2) { return 0 }
	return i32(ctx.tmp2[idx])
}

supply_tmp2_set :: proc(ctx: ^Supply_Ctx, x, y: i32, v: i32) {
	idx := i_cell_index(ctx.st, x, y)
	if idx < 0 || idx >= len(ctx.tmp2) { return }
	ctx.tmp2[idx] = i16(v)
}

supply_heap_insert :: proc(ctx: ^Supply_Ctx, pot: i32, x, y: i16) {
	// Ensure 1-based with a dummy slot 0.
	if len(ctx.heap) == 0 {
		append(&ctx.heap, Supply_Heap_Node{})
	}
	append(&ctx.heap, Supply_Heap_Node{})
	entries := len(ctx.heap) - 1
	i := entries
	f := i >> 1
	for f != 0 && pot > ctx.heap[f].pot {
		ctx.heap[i] = ctx.heap[f]
		i = f
		f >>= 1
	}
	ctx.heap[i] = Supply_Heap_Node{pot = pot, x = x, y = y}
}

supply_heap_deque :: proc(ctx: ^Supply_Ctx, hn: ^Supply_Heap_Node) -> bool {
	entries := len(ctx.heap) - 1
	if entries <= 0 { return false }
	i := 2
	f := 1
	enode := ctx.heap[entries]
	epot := enode.pot
	hn^ = ctx.heap[1]
	for i < entries {
		if ctx.heap[i].pot > ctx.heap[i+1].pot {
			if epot > ctx.heap[i].pot {
				ctx.heap[f] = enode
				pop(&ctx.heap)
				return true
			}
			ctx.heap[f] = ctx.heap[i]
			f = i
			i += i
		} else {
			if epot > ctx.heap[i+1].pot {
				ctx.heap[f] = enode
				pop(&ctx.heap)
				return true
			}
			ctx.heap[f] = ctx.heap[i+1]
			f = i + 1
			i = f + f
		}
	}
	if i == entries && ctx.heap[i].pot > epot {
		ctx.heap[f] = ctx.heap[i]
		ctx.heap[i] = enode
	} else {
		ctx.heap[f] = enode
	}
	pop(&ctx.heap)
	return true
}

supply_side_trusts :: proc(st: ^Init_State, side_slot: int, other_sid: i32) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	tr := st.sides[side_slot].trusts
	if len(tr) == 0 { return false }
	if other_sid < 0 || int(other_sid) >= len(tr) { return false }
	return tr[other_sid] != 0
}

supply_add_unit_heap :: proc(ctx: ^Supply_Ctx, slot: int) {
	st := ctx.st
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.used || !u.alive { return }
	ut := int(u.utype)
	if ut < 0 || ut >= len(st.units_def.rows) { return }
	ss := itable_get(st, "supply-potential", ut, ctx.m)
	if ss == 0 { return }
	t := int(i_terrain_at(st, u.x, u.y))
	ss *= itable_get(st, "supply-potential-terrain-effect", ut, t)
	if int(u.transport_id) >= 0 && int(u.transport_id) < len(st.units) {
		trut := int(st.units[u.transport_id].utype)
		ss *= itable_get(st, "occupant-supply-potential", ut, trut)
		ss /= 10000
	} else {
		ss /= 100
	}
	if ss > supply_tmp1_get(ctx, u.x, u.y) {
		supply_tmp1_set(ctx, u.x, u.y, ss)
		supply_heap_insert(ctx, ss, i16(u.x), i16(u.y))
	}
}

supply_run_lines :: proc(ctx: ^Supply_Ctx) {
	st := ctx.st
	hn: Supply_Heap_Node
	for supply_heap_deque(ctx, &hn) {
		hx := i32(hn.x)
		hy := i32(hn.y)
		if supply_tmp1_get(ctx, hx, hy) > hn.pot { continue }
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			x, y, ok := i_point_in_dir(st, hx, hy, dir)
			if !ok { continue }
			tt := int(i_terrain_at(st, x, y))
			ss := supply_tmp1_get(ctx, x, y)
			if supply_tmp2_get(ctx, x, y) < 0 {
				t2: i32 = 0
				if st.control_def && i32(i_control_side_at(st, x, y)) != ctx.snum {
					cnum := i32(i_control_side_at(st, x, y))
					if cnum == i32(NOBODY) {
						t2 = i32(itable_get(st, "supply-neutral-interdiction", tt, ctx.m))
					} else if !supply_side_trusts(st, ctx.side_slot, cnum) {
						t2 = i32(itable_get(st, "supply-enemy-interdiction", tt, ctx.m))
					} else {
						t2 = 0
					}
				} else {
					t2 = 0
				}
				// Enemy interdiction in cell.
				cur := i_stack_at(st, x, y)
				for cur >= 0 {
					uu := &st.units[cur]
					if int(uu.side) != ctx.side_slot &&
						!supply_side_trusts(st, ctx.side_slot, ctx.snum) {
						t2 += (itable_get(st, "supply-interdiction-at", int(uu.utype), tt) *
							itable_get(st, "supply-interdiction-at-for-material", int(uu.utype), ctx.m)) / 100
					}
					cur = int(uu.nexthere)
				}
				// Adjacent interdiction.
				for dir2 := i32(0); dir2 < NUMDIRS; dir2 += 1 {
					nx, ny, ok2 := i_point_in_dir(st, x, y, dir2)
					if !ok2 { continue }
					cur2 := i_stack_at(st, nx, ny)
					for cur2 >= 0 {
						uu := &st.units[cur2]
						if int(uu.side) != ctx.side_slot &&
							!supply_side_trusts(st, ctx.side_slot, ctx.snum) {
							t2 += (itable_get(st, "supply-interdiction-adjacent", int(uu.utype), tt) *
								itable_get(st, "supply-interdiction-adjacent-for-material", int(uu.utype), ctx.m)) / 100
						}
						cur2 = int(uu.nexthere)
					}
				}
				supply_tmp2_set(ctx, x, y, t2)
			}
			pot := hn.pot - supply_tmp2_get(ctx, x, y)
			if pot <= ss { continue }
			td := i32(itable_get(st, "supply-deterioration", tt, ctx.m))
			nt := len(st.terrain.rows)
			for b := 0; b < nt; b += 1 {
				if i_t_is_border(st, b) && i_border_at(st, hx, hy, dir, b) {
					td += i32(itable_get(st, "supply-deterioration", b, ctx.m))
				}
			}
			cc := td
			for c := 0; c < nt; c += 1 {
				if i_t_is_connection(st, c) && i_connection_at(st, hx, hy, dir, c) {
					d := i32(itable_get(st, "supply-deterioration", c, ctx.m))
					if d < cc { cc = d }
				}
			}
			pot -= min(cc, td)
			if pot <= ss { continue }
			supply_tmp1_set(ctx, x, y, pot)
			supply_heap_insert(ctx, pot, i16(x), i16(y))
		}
	}
}

Supply_Demand :: struct {
	supply: i64,
	demand: i64,
	weight: i64,
	wdemand: i64,
}

supply_calc_demand :: proc(ctx: ^Supply_Ctx, slot: int, m: int, pot: i32, rec_stats: bool) -> (res: Supply_Demand, sd: bool) {
	st := ctx.st
	u := &st.units[slot]
	ut := int(u.utype)
	s := i32(u.supply[m])
	capm: i32 = 100
	t := i32(itable_get(st, "supply-capacity-threshold", ut, m))
	if pot < t && t != 0 {
		capm = (pot * 100 + (t - pot) * i32(itable_get(st, "supply-capacity-deterioration", ut, m))) / t
	}
	if rec_stats && ctx.nonet[ut] != 0 {
		u.s_conn += ((capm << 8) * i32(itable_get(st, "supply-importance", ut, m))) / ctx.nonet[ut]
	}
	// supply out
	t = i32(itable_get(st, "supply-out-threshold", ut, m))
	if t >= 0 && s > t {
		om := i32(itable_get(st, "supply-out-max", ut, m))
		if om == -1 {
			res.supply = i64(s - t)
		} else {
			res.supply = i64(min((om * capm) / 100, s - t))
		}
		if res.supply != 0 { sd = true }
	} else {
		res.supply = 0
	}
	// demand
	t = ctx.clip_in[ut * len(st.materials.rows) + m]
	if t > 0 && s < t {
		im := i32(itable_get(st, "supply-in-max", ut, m))
		if im == -1 {
			res.demand = i64(t - s)
		} else {
			res.demand = i64(min((im * capm) / 100, t - s))
		}
		if res.demand != 0 {
			sd = true
		} else {
			res.wdemand = 0
			res.weight = 0
			if rec_stats && ctx.nonet[ut] != 0 {
				u.s_flow += ((i32(itable_get(st, "supply-importance", ut, m)) << 14)) / ctx.nonet[ut]
			}
			return res, sd
		}
		w1 := i32(itable_get(st, "supply-starve-weight", ut, m))
		w0 := i32(itable_get(st, "supply-in-weight", ut, m))
		if w1 != w0 {
			res.weight = i64((s * w0 + (t - s) * w1) / t)
		} else {
			res.weight = i64(w0)
		}
		res.wdemand = res.demand * res.weight
	} else {
		res.demand = 0
		res.weight = 0
		res.wdemand = 0
		if t > 0 && rec_stats && ctx.nonet[ut] != 0 {
			u.s_flow += ((i32(itable_get(st, "supply-importance", ut, m)) << 14)) / ctx.nonet[ut]
		}
	}
	return res, sd
}

supply_process_unit :: proc(ctx: ^Supply_Ctx, slot: int, pot: i32) {
	st := ctx.st
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	// occupants first (recursive, nexthere chain)
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		supply_process_unit(ctx, occ, pot)
		occ = next
	}
	u = &st.units[slot]
	sd := false
	for ci := 0; ci < len(ctx.stats); ci += 1 {
		m := ctx.stats[ci].mtype
		res, has := supply_calc_demand(ctx, slot, m, pot, true)
		if has {
			sd = true
			ctx.stats[ci].supply += res.supply
			ctx.stats[ci].demand += res.demand
			ctx.stats[ci].wdemand += res.wdemand
		}
	}
	if sd {
		append(&ctx.zones, Supply_Zone_Node{re = i16(pot), unit = slot})
	}
}

supply_establish_zone :: proc(ctx: ^Supply_Ctx, x, y: i32) {
	st := ctx.st
	pot := supply_tmp1_get(ctx, x, y)
	supply_tmp1_set(ctx, x, y, 0)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		u := &st.units[cur]
		if int(u.side) == ctx.side_slot {
			supply_process_unit(ctx, cur, pot)
		}
		cur = int(u.nexthere)
	}
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		x1, y1, ok := i_point_in_dir(st, x, y, dir)
		if ok && supply_tmp1_get(ctx, x1, y1) != 0 {
			supply_establish_zone(ctx, x1, y1)
		}
	}
}

supply_zone_shuffle :: proc(ctx: ^Supply_Ctx) {
	st := ctx.st
	n := len(ctx.zones)
	for i := 0; i < n; i += 1 {
		j := i + int(init_rng_xrandom(st, i32(n - i)))
		if j != i {
			tmp := ctx.zones[i]
			ctx.zones[i] = ctx.zones[j]
			ctx.zones[j] = tmp
		}
	}
}

supply_zone_sort :: proc(ctx: ^Supply_Ctx) {
	// qsort comparator returns b.re - a.re (descending). C's glibc qsort is
	// not stable; preserve input order for ties by using a stable insertion
	// sort. Ties are subsequently resolved by shuffled positions.
	arr := ctx.zones[:]
	for i := 1; i < len(arr); i += 1 {
		key := arr[i]
		j := i - 1
		for j >= 0 && arr[j].re < key.re {
			arr[j+1] = arr[j]
			j -= 1
		}
		arr[j+1] = key
	}
}

supply_process_class :: proc(ctx: ^Supply_Ctx, class_idx: int, start: int) {
	st := ctx.st
	cl := &ctx.classes[class_idx]
	// C's outer loop walks mclass->next (material member chain), not the
	// equivalence class list, so only suffixes of the final class run.
	// Initial material for heap/lines is first class member? C m = mclass->mtype
	// which is the original material (tail of prepended list) or head? When class
	// was built, ps pointed at original material at start, then prepends made ps
	// point at last matched member. At end pc=ps; mclass->mtype is ps->mtype which
	// is the head (last prepended) member. Wait in C the loop over m2 repurposes ps
	// and mclass pointer is outer ms = ps before adding matching? Let's trace:
	//   ++mclass_count; ms->mtype=m; ... ps=ms++; for matching: ms->next=ps; ms->mtype=m2; ps=ms++;
	//   after inner loop, pc=ps; outer next class sets ms->next_class=pc.
	// At end first_mstat=ps. So class head ps is last prepended material m2 (if any).
	// Therefore mclass->mtype = last matched material, and class list follows prepends.
	// Our cl.members[0] is last prepended (head), matching C class head. Good.
	ctx.m = cl.members[start]
	clear(&ctx.heap)
	clear(&ctx.zones)
	for i := 0; i < i_cell_count(st); i += 1 {
		ctx.tmp1[i] = 0
		ctx.tmp2[i] = -1
	}
	if ctx.side_slot < len(st.side_lists) {
		list := make([dynamic]i32, len(st.side_lists[ctx.side_slot]))
		copy(list[:], st.side_lists[ctx.side_slot][:])
		defer delete(list)
		for s32 in list { supply_add_unit_heap(ctx, int(s32)) }
	}
	supply_run_lines(ctx)
	// Establish zones in for_all_cells order x outer, y inner.
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			if supply_tmp1_get(ctx, x, y) != 0 {
				clear(&ctx.stats)
				for mi := start; mi < len(cl.members); mi += 1 {
					append(&ctx.stats, Supply_Mat_Stats{mtype = cl.members[mi]})
				}
				clear(&ctx.zones)
				supply_establish_zone(ctx, x, y)
				for si := 0; si < len(ctx.stats); si += 1 {
					m := ctx.stats[si].mtype
					supply_zone_shuffle(ctx)
					ms_supply := ctx.stats[si].supply
					ms_demand := ctx.stats[si].demand
					ms_wdemand := ctx.stats[si].wdemand
					if ms_supply == 0 || ms_demand == 0 { k := 0; _ = k; continue }
					if ms_supply >= ms_demand {
						nrem := ms_demand
						for zi := 0; zi < len(ctx.zones); zi += 1 {
							slot := ctx.zones[zi].unit
							us, _ := supply_calc_demand(ctx, slot, m, i32(ctx.zones[zi].re), false)
							u := &st.units[slot]
							u.supply[m] += us.demand
							if ctx.nonet[int(u.utype)] != 0 {
								u.s_flow += ((i32(itable_get(st, "supply-importance", int(u.utype), m)) << 14)) / ctx.nonet[int(u.utype)]
							}
							if us.supply != 0 {
								t := (us.supply * ms_demand) / ms_supply
								ctx.zones[zi].re = i16((us.supply * ms_demand) % ms_supply)
								u.supply[m] -= t
								nrem -= t
							} else {
								ctx.zones[zi].re = 0
							}
						}
						if nrem != 0 {
							supply_zone_sort(ctx)
							for zi := 0; nrem != 0 && zi < len(ctx.zones); zi += 1 {
								slot := ctx.zones[zi].unit
								st.units[slot].supply[m] -= 1
								nrem -= 1
							}
						}
					} else {
						nrem := ms_supply
						for zi := 0; zi < len(ctx.zones); zi += 1 {
							slot := ctx.zones[zi].unit
							us, _ := supply_calc_demand(ctx, slot, m, i32(ctx.zones[zi].re), false)
							old_re := ctx.zones[zi].re
							ctx.zones[zi].uw = old_re
							ctx.zones[zi].re = i16(us.weight)
							_ = us
						}
						supply_zone_sort(ctx)
						for zi := 0; zi < len(ctx.zones); zi += 1 {
							slot := ctx.zones[zi].unit
							us, _ := supply_calc_demand(ctx, slot, m, i32(ctx.zones[zi].uw), false)
							u := &st.units[slot]
							u.supply[m] -= us.supply
							if us.wdemand != 0 {
								t := (us.wdemand * ms_supply) / ms_wdemand
								if t >= us.demand {
									if ctx.nonet[int(u.utype)] != 0 {
										u.s_flow += ((i32(itable_get(st, "supply-importance", int(u.utype), m)) << 14)) / ctx.nonet[int(u.utype)]
									}
									u.supply[m] += us.demand
									ctx.zones[zi].re = 0
									ctx.zones[zi].uw = 0
									nrem -= t
									ms_wdemand -= (t - us.demand) * us.weight
								} else {
									if ctx.nonet[int(u.utype)] != 0 {
										ui := i32(itable_get(st, "supply-importance", int(u.utype), m))
										uw := (ui << 14) / ctx.nonet[int(u.utype)]
										ctx.zones[zi].uw = i16(uw)
										u.s_flow += (i32(uw) * i32(t)) / i32(us.demand)
										ctx.zones[zi].uw = i16(i32(uw) / i32(us.demand))
									} else {
										ctx.zones[zi].uw = 0
									}
									u.supply[m] += t
									ctx.zones[zi].re = i16((us.wdemand * ms_supply) % ms_wdemand)
									nrem -= t
								}
							} else {
								ctx.zones[zi].re = 0
							}
						}
						if nrem != 0 {
							supply_zone_sort(ctx)
							for zi := 0; nrem != 0 && zi < len(ctx.zones); zi += 1 {
								slot := ctx.zones[zi].unit
								st.units[slot].supply[m] += 1
								if ctx.nonet[int(st.units[slot].utype)] != 0 {
									st.units[slot].s_flow += i32(ctx.zones[zi].uw)
								}
								nrem -= 1
							}
						}
					}
				}
			}
		}
	}
}

supply_run_side :: proc(st: ^Init_State, side_slot: int) {
	ctx, active := supply_init_ctx(st, side_slot)
	defer supply_destroy_ctx(&ctx)
	if !active { return }
	nm := len(st.materials.rows)
	// Initialize s_flow/s_conn for all side units (including those not in play? C all side units).
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			ut := int(u.utype)
			if ut >= 0 && ut < len(ctx.nonet) && ctx.nonet[ut] != 0 {
				u.s_flow = 0
				u.s_conn = 0
			} else {
				u.s_flow = 16384
				u.s_conn = 25600
			}
		}
	}
	_ = nm
	// Historical list iteration bug: first_mstat is the head of the last
	// created class, and the outer loop follows ->next (the member chain)
	// rather than next_class. Earlier classes are never processed and each
	// member suffix of the final class is processed again.
	if len(ctx.classes) > 0 {
		last := len(ctx.classes) - 1
		members := len(ctx.classes[last].members)
		for start := 0; start < members; start += 1 {
			supply_process_class(&ctx, last, start)
		}
	}
}

supply_run_all :: proc(st: ^Init_State) {
	if init_globals_get_int(st, "supply") == 0 { return }
	if len(st.materials.rows) == 0 { return }
	for si := 0; si < len(st.sides); si += 1 {
		supply_run_side(st, si)
	}
}
