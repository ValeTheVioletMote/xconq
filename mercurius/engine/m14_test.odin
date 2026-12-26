package engine

import "core:os"
import "core:strings"
import "core:testing"

// M14 verification: terrain action checks/effects, headless design/edit API,
// map GDL semantic roundtrip, world resize/synthesis controls, and safe paths.

m14_init_fixture :: proc(t: ^testing.T) -> Runtime {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m14_terrain.g", 12345)
	testing.expect_value(t, err, "")
	return rt
}

m14_query :: proc(t: ^testing.T, rt: ^Runtime, actor_id: i32, action_name: string, args: []i32 = nil) -> Action_Query {
	kind, ok := action_lookup(action_name)
	testing.expect_value(t, ok, true)
	a := Action_State{kind = kind}
	for i := 0; i < len(args) && i < MAX_ACTION_ARGS; i += 1 { a.args[i] = args[i] }
	return runtime_query_action(rt, actor_id, a)
}

@(test)
m14_terrain_actions_check_do_and_rejections :: proc(t: ^testing.T) {
	rt := m14_init_fixture(t)
	defer runtime_destroy(&rt)

	q := m14_query(t, &rt, 1, "alter-terrain", []i32{4, 5, 1})
	testing.expect_value(t, q.result, RESULT_OK)
	testing.expect_value(t, q.check_implemented, true)
	testing.expect_value(t, q.do_implemented, true)
	q = m14_query(t, &rt, 1, "add-terrain", []i32{4, 4, 0, 2})
	testing.expect_value(t, q.result, RESULT_OK)
	// Engineer has acp-to-remove river=1 and material prerequisites pass.
	q = m14_query(t, &rt, 1, "remove-terrain", []i32{4, 2, 0, 3})
	testing.expect_value(t, q.result, RESULT_OK)
	// Invalid target class, direction, and outside-interior checks.
	q = m14_query(t, &rt, 1, "alter-terrain", []i32{4, 4, 2})
	testing.expect_value(t, q.result, RESULT_ERROR)
	q = m14_query(t, &rt, 1, "add-terrain", []i32{4, 4, 0, 1})
	testing.expect_value(t, q.result, RESULT_ERROR)
	q = m14_query(t, &rt, 1, "add-terrain", []i32{4, 9, 0, 2})
	testing.expect_value(t, q.result, RESULT_ERROR)
	q = m14_query(t, &rt, 1, "add-terrain", []i32{4, 2, 6, 2})
	testing.expect_value(t, q.result, RESULT_ERROR)
	// Civilian has no terrain action ACP entries.
	q = m14_query(t, &rt, 4, "add-terrain", []i32{7, 4, 0, 2})
	testing.expect_value(t, q.result, RESULT_CANNOT_DO)
	// Material insufficient is reported distinctly.
	slot := design_unit_slot(&rt.st, 1)
	rt.st.units[slot].supply[0] = 0
	q = m14_query(t, &rt, 1, "alter-terrain", []i32{4, 5, 1})
	testing.expect_value(t, q.result, RESULT_NO_MATERIAL)
	rt.st.units[slot].supply[0] = 6
	q = m14_query(t, &rt, 1, "alter-terrain", []i32{4, 5, 1})
	testing.expect_value(t, q.result, RESULT_OK)

	// Execute and verify the material/terrain state effects.
	out, cmd, perr := runtime_execute_line(&rt, "(1 1 alter-terrain 4 5 1)")
	testing.expect_value(t, perr, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	testing.expect_value(t, i_terrain_at(&rt.st, 4, 5), i32(1))
	slot = design_unit_slot(&rt.st, 1)
	// old plains gives 5, new hills consumes 3 => +2 supplied up to storage 10.
	testing.expect_value(t, rt.st.units[slot].supply[0], i64(8))
}

@(test)
m14_design_edit_api_and_map_roundtrip :: proc(t: ^testing.T) {
	rt := m14_init_fixture(t)
	defer runtime_destroy(&rt)
	st := &rt.st

	// Terrain and layer paints.
	testing.expect_value(t, design_paint_cell(st, 4, 5, 1, 1), "")
	testing.expect_value(t, i_terrain_at(st, 4, 5), i32(1))
	testing.expect_value(t, design_paint_border(st, 4, 4, 1, 3, 1), "")
	testing.expect_value(t, i_border_at(st, 4, 4, 1, 3), true)
	testing.expect_value(t, design_paint_connection(st, 4, 4, 0, 2, 1), "")
	testing.expect_value(t, i_connection_at(st, 4, 4, 0, 2), true)
	testing.expect_value(t, design_paint_coating(st, 4, 5, 0, 4, 2), "")
	testing.expect_value(t, i_aux_at(st, 4, 5, 4), i32(2))
	testing.expect_value(t, design_paint_people(st, 4, 5, 0, 1), "")
	testing.expect_value(t, i32(i_people_side_at(st, 4, 5)), i32(1))
	testing.expect_value(t, design_paint_control(st, 4, 5, 0, 2), "")
	testing.expect_value(t, i32(i_control_side_at(st, 4, 5)), i32(2))
	testing.expect_value(t, design_paint_elevation(st, 4, 5, 0, 0, 12, 0), "")
	testing.expect_value(t, i_elev_at(st, 4, 5), i32(12))
	testing.expect_value(t, design_paint_temperature(st, 4, 5, 0, 20), "")
	testing.expect_value(t, i_temp_at(st, 4, 5), i32(0)) // clamps to terrain temperature range (0..0)
	testing.expect_value(t, design_paint_material(st, 4, 5, 0, 0, 7), "")
	testing.expect_value(t, i_material_at(st, 4, 5, 0), i64(7))
	testing.expect_value(t, design_paint_clouds(st, 4, 5, 0, 2, 1, 3), "")
	testing.expect_value(t, i_cloud_at(st, 4, 5), i32(2))
	testing.expect_value(t, i_cloud_bottom_at(st, 4, 5), i32(1))
	testing.expect_value(t, i_cloud_height_at(st, 4, 5), i32(3))
	testing.expect_value(t, design_paint_cloud_layer(st, 4, 5, 0, 1, 9), "")
	testing.expect_value(t, i_cloud_bottom_at(st, 4, 5), i32(9))
	testing.expect_value(t, design_paint_winds(st, 4, 5, 0, 2, 4), "")
	testing.expect_value(t, i_raw_wind_at(st, 4, 5), i32((4 << 3) | 2))
	testing.expect_value(t, design_paint_view(st, 1, 4, 5, 0, 77, 0), "")
	testing.expect_value(t, i_terrain_view_val(st, design_side_slot(st, 1), 4, 5), i32(77))

	// Feature lifecycle.
	fid, ferr := design_create_feature(st, "island", "Test Island")
	testing.expect_value(t, ferr, "")
	testing.expect(t, fid > 0)
	testing.expect_value(t, design_paint_feature(st, 4, 5, 0, fid), "")
	testing.expect_value(t, i_raw_feature_at(st, 4, 5), fid)
	testing.expect_value(t, design_rename_feature(st, fid, "Renamed"), "")
	fi := i_find_feature(st, fid)
	testing.expect(t, fi >= 0)
	if fi >= 0 { testing.expect_value(t, st.features[fi].name, "Renamed") }
	testing.expect_value(t, design_recompute_feature(st, fid), "")
	fi = i_find_feature(st, fid)
	if fi >= 0 {
		testing.expect_value(t, st.features[fi].size, i32(1))
		testing.expect_value(t, st.features[fi].x, i32(4))
		testing.expect_value(t, st.features[fi].y, i32(5))
	}

	// Unit create/teleport/property/name/supply/side/supply-transfer/disband.
	new_id, uerr := design_create_unit(st, "novice", 1, 4, 5)
	testing.expect_value(t, uerr, "")
	testing.expect(t, new_id > 0)
	testing.expect_value(t, design_teleport_unit(st, new_id, 4, 6), "")
	slot := design_unit_slot(st, new_id)
	testing.expect(t, slot >= 0)
	if slot >= 0 {
		testing.expect_value(t, st.units[slot].x, i32(4))
		testing.expect_value(t, st.units[slot].y, i32(6))
	}
	testing.expect_value(t, design_set_unit_name(st, new_id, "Builder"), "")
	testing.expect_value(t, design_set_unit_property(st, new_id, "hp", 7), "")
	testing.expect_value(t, design_set_unit_property(st, new_id, "cp", 5), "")
	testing.expect_value(t, design_set_unit_property(st, new_id, "morale", 50), "")
	testing.expect_value(t, design_set_unit_supply(st, new_id, "stone", 0), "")
	if slot >= 0 {
		testing.expect_value(t, st.units[slot].hp, i32(7))
		testing.expect_value(t, st.units[slot].cp, i32(5))
		testing.expect_value(t, st.units[slot].morale, i32(50))
	}
	// Engineer gives one stone to adjacent unit at (4,6)? Distance 2 is not adjacent.
	// Teleport created unit next to engineer at (4,5).
	testing.expect_value(t, design_teleport_unit(st, new_id, 4, 5), "")
	tid, results, gerr := design_give_supplies(st, 1, 1)
	testing.expect_value(t, gerr, "")
	testing.expect(t, tid > 0)
	delete(results)
	testing.expect_value(t, design_change_unit_side(st, new_id, 2), "")
	testing.expect_value(t, design_remove_unit(st, new_id), "")
	slot = design_unit_slot(st, new_id)
	if slot >= 0 { testing.expect_value(t, st.units[slot].alive, false) }

	// Resize preserves overlapping cell state and rebuilds stacks.
	testing.expect_value(t, design_resize_world(st, 12, 12, 0), "")
	testing.expect_value(t, st.area.width, i32(12))
	testing.expect_value(t, st.area.height, i32(12))
	testing.expect_value(t, i_terrain_at(st, 4, 5), i32(1))
	testing.expect_value(t, i_border_at(st, 4, 4, 1, 3), true)
	testing.expect_value(t, i_material_at(st, 4, 5, 0), i64(7))
	testing.expect_value(t, i_raw_feature_at(st, 4, 5), fid)
	testing.expect(t, i_stack_at(st, 4, 4) >= 0)

	// Synthesis controls.
	err := design_set_synthesis_methods(st, []string{"definitely-not-a-method"})
	testing.expect(t, err != "")
	delete(err)
	testing.expect_value(t, design_set_synthesis_methods(st, []string{"make-initial-materials"}), "")
	_, serr := design_run_synthesis(st)
	testing.expect_value(t, serr, "")

	// Map export -> import into a fresh state must be semantically identical.
	tmp := m12_tmp_root("m14_map")
	defer { _ = os.remove_all(tmp) }
	map_path, _ := os.join_path({tmp, "map.gdl"}, context.allocator)
	defer delete(map_path)
	werr := design_map_export_file(st, map_path, tmp)
	testing.expect_value(t, werr, "")
	delete(werr)
	text_a, _ := os.read_entire_file(map_path, context.allocator)
	defer delete(text_a)

	rt2 := m14_init_fixture(t)
	defer runtime_destroy(&rt2)
	ierr := design_map_import_file(&rt2.st, map_path, tmp)
	testing.expect_value(t, ierr, "")
	delete(ierr)
	map_path2, _ := os.join_path({tmp, "map2.gdl"}, context.allocator)
	defer delete(map_path2)
	werr = design_map_export_file(&rt2.st, map_path2, tmp)
	testing.expect_value(t, werr, "")
	delete(werr)
	text_b, _ := os.read_entire_file(map_path2, context.allocator)
	defer delete(text_b)
	testing.expect_value(t, string(text_b), string(text_a))

	// Safe path handling: traversal and malformed targets fail.
	esc := design_map_export_file(st, "../m14_escape.gdl", tmp)
	testing.expect(t, esc != "")
	delete(esc)
	bad_out, _ := os.join_path({tmp, "bad\nname.gdl"}, context.allocator)
	defer delete(bad_out)
	esc = design_map_export_file(st, bad_out, tmp)
	testing.expect(t, esc != "")
	delete(esc)

	// Malformed design requests return diagnostics.
	msgs := [?]string{
		design_paint_cell(st, 1, 1, 0, 999),
		design_paint_border(st, 1, 1, 0, 1, 1),
		design_paint_feature(st, 1, 1, 0, 9999),
		design_rename_feature(st, 9999, "x"),
		design_delete_feature(st, 9999),
		design_teleport_unit(st, 9999, 4, 4),
		design_change_unit_side(st, 9999, 1),
		design_remove_unit(st, 9999),
		design_set_unit_name(st, 9999, "x"),
		design_set_unit_supply(st, 1, "no-such-material", 1),
		design_resize_world(st, 5, 20, 0),
	}
	for m in msgs {
		testing.expect(t, len(m) > 0)
		delete(m)
	}
	_, uerr_bad := design_create_unit(st, "no-such-type", 1, 4, 4)
	testing.expect(t, uerr_bad != "")
	delete(uerr_bad)
}
