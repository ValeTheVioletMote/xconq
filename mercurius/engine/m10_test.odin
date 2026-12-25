package engine

import "core:strings"
import "core:testing"

// M10 verification: per-side fog projection, hidden-state canaries, query
// isolation, projection codec determinism, overwatch and wake behavior.

m10_find_unit_slot :: proc(st: ^Init_State, id: i32) -> int {
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		if st.units[i].used && st.units[i].id == id { return i }
	}
	return -1
}

@(test)
m10_projection_hides_enemy_private_state_and_is_deterministic :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m10_vis_matrix.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	p1, ok1 := runtime_side_projection(&rt, 1)
	testing.expect(t, ok1)
	defer projection_clear(&p1)
	txt1 := projection_format_text(&p1)
	defer delete(txt1)
	p1b, ok1b := runtime_side_projection(&rt, 1)
	testing.expect(t, ok1b)
	defer projection_clear(&p1b)
	txt1b := projection_format_text(&p1b)
	defer delete(txt1b)
	testing.expect_value(t, txt1, txt1b)

	// Hidden enemy uid 6 at (8,8) is absent; own units and visible enemy
	// views are present.
	testing.expect(t, !strings.contains(txt1, "uid=6 "))
	testing.expect(t, strings.contains(txt1, "own-unit id=1 "))
	testing.expect(t, strings.contains(txt1, "uid=2 "))

	// Mutating an invisible enemy's private fields must not affect side 1.
	slot6 := m10_find_unit_slot(&rt.st, 6)
	testing.expect(t, slot6 >= 0)
	u6 := &rt.st.units[slot6]
	u6.hp = 99
	u6.acp = 77
	u6.cp = 33
	u6.morale = -9
	u6.plan_asleep = true
	u6.tracking = 3
	if len(u6.name) > 0 { delete(u6.name) }
	u6.name = strings.clone("SECRET_HIDDEN")
	if len(u6.image_name) > 0 { delete(u6.image_name) }
	u6.image_name = strings.clone("secret-image")

	p1c, ok1c := runtime_side_projection(&rt, 1)
	testing.expect(t, ok1c)
	defer projection_clear(&p1c)
	txt1c := projection_format_text(&p1c)
	defer delete(txt1c)
	testing.expect_value(t, txt1c, txt1)

	// Side 2 owns uid 6, so its projection sees the private changes.
	p2, ok2 := runtime_side_projection(&rt, 2)
	testing.expect(t, ok2)
	defer projection_clear(&p2)
	txt2 := projection_format_text(&p2)
	defer delete(txt2)
	testing.expect(t, strings.contains(txt2, "SECRET_HIDDEN"))
	testing.expect(t, strings.contains(txt2, "hp=99"))
	testing.expect(t, !strings.contains(txt1, "SECRET_HIDDEN"))

	// Binary projection codec round-trip and determinism.
	blob := projection_serialize(&p1c)
	defer delete(blob)
	decoded, derr := projection_deserialize(blob)
	testing.expect_value(t, derr, "")
	defer projection_clear(&decoded)
	decode_txt := projection_format_text(&decoded)
	defer delete(decode_txt)
	testing.expect_value(t, decode_txt, txt1c)
	blob2 := projection_serialize(&decoded)
	defer delete(blob2)
	testing.expect_value(t, len(blob), len(blob2))
	for i in 0 ..< len(blob) {
		testing.expect_value(t, blob[i], blob2[i])
	}

	// Snapshot path uses the same filtered projection.
	snap1, serr := side_projection_game_snapshot("lib", "mercurius/tests/fixtures/m10_vis_matrix.g", 1, 12345)
	defer delete(snap1)
	testing.expect_value(t, serr, "")
	testing.expect(t, !strings.contains(snap1, "unit 6 "))
	testing.expect(t, strings.contains(snap1, "unit 1 scout "))
}

@(test)
m10_projection_hides_unseen_world_weather_material_and_events :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m10_weather_fog.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	p, ok := runtime_side_projection(&rt, 1)
	testing.expect(t, ok)
	defer projection_clear(&p)
	before := projection_format_text(&p)
	defer delete(before)
	testing.expect(t, len(p.material_views) > 0)
	testing.expect(t, len(p.temperature_view) > 0)
	testing.expect(t, len(p.cloud_view) > 0)
	testing.expect(t, len(p.wind_view) > 0)

	// Mutate actual unseen world/material/weather and an invisible enemy.
	sx: i32 = 0; sy: i32 = 0
	idx := i_cell_index(&rt.st, sx, sy)
	rt.st.terrain_cells[idx] = 1
	if idx < len(rt.st.temperatures) { rt.st.temperatures[idx] = 99 }
	if idx < len(rt.st.clouds) { rt.st.clouds[idx] = 3 }
	if idx < len(rt.st.cloud_bottoms) { rt.st.cloud_bottoms[idx] = 7 }
	if idx < len(rt.st.cloud_heights) { rt.st.cloud_heights[idx] = 8 }
	if idx < len(rt.st.winds) { rt.st.winds[idx] = 11 }
	if 0 < len(rt.st.material_cells) {
		rt.st.material_cells[0][idx] = 42
	}
	slot := m10_find_unit_slot(&rt.st, 2)
	testing.expect(t, slot >= 0)
	rt.st.units[slot].hp = 1
	rt.st.units[slot].plan_asleep = true
	if len(rt.st.units[slot].name) > 0 { delete(rt.st.units[slot].name) }
	rt.st.units[slot].name = strings.clone("UNSEEN_ENEMY")

	p2, ok2 := runtime_side_projection(&rt, 1)
	testing.expect(t, ok2)
	defer projection_clear(&p2)
	after := projection_format_text(&p2)
	defer delete(after)
	testing.expect_value(t, after, before)
	testing.expect(t, !strings.contains(after, "UNSEEN_ENEMY"))

	// Event/notice/past-unit filtering by observer.
	append(&rt.st.hist_events, I_Hist_Event{type = 21, startdate = 1, enddate = 1,
		observers = 2, data = [4]i32{0, 0, 0, 0}}) // side 1 only
	append(&rt.st.hist_events, I_Hist_Event{type = 21, startdate = 1, enddate = 1,
		observers = 4, data = [4]i32{0, 0, 0, 0}}) // side 2 only
	append(&rt.st.notices, strings.clone("To s1 One: side-one-notice"))
	append(&rt.st.notices, strings.clone("To s2 Two: side-two-notice"))
	append(&rt.st.past_units, I_Past_Unit{id = -90, utype = 0, x = 9, y = 9,
		side_id = 2, name = strings.clone("ENEMY_CORPSE"), number = 1})

	p3, ok3 := runtime_side_projection(&rt, 1)
	testing.expect(t, ok3)
	defer projection_clear(&p3)
	txt1 := projection_format_text(&p3)
	defer delete(txt1)
	testing.expect(t, strings.contains(txt1, "observers=2"))
	testing.expect(t, !strings.contains(txt1, "observers=4"))
	testing.expect(t, strings.contains(txt1, "side-one-notice"))
	testing.expect(t, !strings.contains(txt1, "side-two-notice"))
	testing.expect(t, !strings.contains(txt1, "ENEMY_CORPSE"))

	p4, ok4 := runtime_side_projection(&rt, 2)
	testing.expect(t, ok4)
	defer projection_clear(&p4)
	txt2 := projection_format_text(&p4)
	defer delete(txt2)
	testing.expect(t, strings.contains(txt2, "observers=4"))
	testing.expect(t, !strings.contains(txt2, "observers=2"))
	testing.expect(t, strings.contains(txt2, "side-two-notice"))
	testing.expect(t, !strings.contains(txt2, "side-one-notice"))
	testing.expect(t, strings.contains(txt2, "ENEMY_CORPSE"))
}

@(test)
m10_side_queries_never_leak_hidden_units_or_cells :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m10_vis_matrix.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	// Own unit: full private details.
	qo := runtime_query_unit_for_side(&rt, 1, 1)
	testing.expect(t, qo.found)
	testing.expect(t, !qo.from_view)
	testing.expect_value(t, qo.hp, i32(10))
	testing.expect_value(t, qo.acp, i32(5))

	// Visible foreign unit: only view fields.
	qv := runtime_query_unit_for_side(&rt, 1, 2)
	testing.expect(t, qv.found)
	testing.expect(t, qv.from_view)
	testing.expect_value(t, qv.hp, i32(0))
	testing.expect_value(t, qv.side_id, i32(2))
	testing.expect_value(t, qv.x, i32(2))
	testing.expect_value(t, qv.y, i32(3))

	// Hidden foreign unit: not found for side 1, found for side 2.
	qh := runtime_query_unit_for_side(&rt, 1, 6)
	testing.expect(t, !qh.found)
	qh2 := runtime_query_unit_for_side(&rt, 2, 6)
	testing.expect(t, qh2.found)
	testing.expect(t, !qh2.from_view)
	testing.expect_value(t, qh2.hp, i32(10))

	// Unseen cell terrain hidden from side 1.
	ch := runtime_query_cell_for_side(&rt, 1, 8, 8)
	testing.expect(t, ch.in_area)
	testing.expect(t, !ch.visible)
	testing.expect_value(t, ch.terrain_type, i32(-1))
	// Own cell visible with terrain type.
	co := runtime_query_cell_for_side(&rt, 1, 2, 2)
	testing.expect(t, co.in_area)
	testing.expect(t, co.visible)
	testing.expect_value(t, co.terrain_type, i32(0))
}

@(test)
m10_overwatch_and_wake_semantics :: proc(t: ^testing.T) {
	// Overwatch fires on occupation and wounds the entering unit.
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m10_overwatch.g", 12345)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	rslot := m10_find_unit_slot(&rt.st, 2)
	testing.expect(t, rslot >= 0)
	hp0 := rt.st.units[rslot].hp
	out, cmd, cerr := runtime_execute_line(&rt, "(2 2 move 5 5 0)")
	defer command_destroy(&cmd)
	testing.expect_value(t, cerr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	testing.expect(t, rt.st.units[rslot].hp < hp0)

	// Occupying an adjacent cell wakes a sleeping enemy scout.
	rw, werr := runtime_init_game("lib", "mercurius/tests/fixtures/m10_wake.g", 12345)
	defer runtime_destroy(&rw)
	testing.expect_value(t, werr, "")
	out2, cmd2, e2 := runtime_execute_line(&rw, "(2 2 sleep)")
	defer command_destroy(&cmd2)
	testing.expect_value(t, e2, "")
	testing.expect_value(t, out2.status, Command_Status.Accepted)
	wslot := m10_find_unit_slot(&rw.st, 2)
	testing.expect(t, wslot >= 0)
	testing.expect(t, rw.st.units[wslot].plan_asleep)
	out3, cmd3, e3 := runtime_execute_line(&rw, "(1 1 move 5 6 0)")
	defer command_destroy(&cmd3)
	testing.expect_value(t, e3, "")
	testing.expect_value(t, out3.status, Command_Status.Accepted)
	testing.expect(t, !rw.st.units[wslot].plan_asleep)
}
