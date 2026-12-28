package engine

import "core:testing"

import "mercurius:gdl"

@(test)
typed_state_builds_declarations_sides_units_and_properties :: proc(t: ^testing.T) {
	res := gdl.resolve_library_module("lib", "duel")
	defer gdl.resolution_destroy(&res)
	testing.expect_value(t, len(res.diagnostics), 0)
	model := gdl.model_from_resolution(&res, nil)
	defer gdl.model_destroy(&model)

	state, err := state_from_model(&model)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")
	testing.expect_value(t, state.module, "duel")
	testing.expect_value(t, state.title, "The Duel")
	testing.expect_value(t, len(state.sides), 2)
	testing.expect_value(t, len(state.units), 2)
	testing.expect_value(t, state.sides[0].id, i32(1))
	testing.expect_value(t, state.sides[0].name, "One")
	testing.expect_value(t, state.sides[1].id, i32(2))

	testing.expect(t, state_find_type_index(&state, "tank") >= 0)
	testing.expect(t, state_find_type_index(&state, "plains") >= 0)
	testing.expect(t, state_find_table(&state, "hit-chance") != nil)
	if len(state.units) == 2 {
		u := state.units[0]
		testing.expect_value(t, u.id, i32(1))
		testing.expect_value(t, u.utype, state_find_type_index(&state, "tank"))
		testing.expect_value(t, u.side_id, i32(1))
		testing.expect_value(t, u.x, i32(10))
		testing.expect_value(t, u.y, i32(7))
		testing.expect_value(t, state.units[1].side_id, i32(2))
		testing.expect_value(t, state.units[1].y, i32(13))
	}

	vis := state_type_property(&state, "tank", "vision-range")
	testing.expect(t, vis != nil && len(vis.values) == 1)
	if vis != nil && len(vis.values) == 1 {
		testing.expect_value(t, vis.values[0].kind, State_Value_Kind.Int)
		testing.expect_value(t, vis.values[0].int, i64(6))
	}
	hit := state_find_table(&state, "hit-chance")
	if hit != nil {
		testing.expect_value(t, hit.has_def, true)
		testing.expect_value(t, hit.c1, u8('U'))
		testing.expect_value(t, hit.c2, u8('U'))
		testing.expect_value(t, hit.hi, i64(100))
	}
}

@(test)
typed_state_codec_roundtrips_deterministically :: proc(t: ^testing.T) {
	res := gdl.resolve_library_module("lib", "duel")
	defer gdl.resolution_destroy(&res)
	model := gdl.model_from_resolution(&res, nil)
	defer gdl.model_destroy(&model)
	state, err := state_from_model(&model)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")

	bytes := state_serialize(&state)
	bytes2 := state_serialize(&state)
	testing.expect(t, len(bytes) > 16)
	testing.expect(t, len(bytes) == len(bytes2))
	if len(bytes) == len(bytes2) {
		for i := 0; i < len(bytes); i += 1 {
			if bytes[i] != bytes2[i] {
				testing.expect(t, false, "serialization must be deterministic")
				break
			}
		}
	}

	decoded, derr := state_deserialize(bytes)
	defer state_destroy(&decoded)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, decoded.module, "duel")
	testing.expect_value(t, len(decoded.units), 2)
	testing.expect_value(t, len(decoded.sides), 2)
	testing.expect(t, state_type_property(&decoded, "tank", "vision-range") != nil)
	testing.expect(t, state_find_table(&decoded, "hit-chance") != nil)

	bytes3 := state_serialize(&decoded)
	testing.expect_value(t, len(bytes3), len(bytes))
	if len(bytes3) == len(bytes) {
		for i := 0; i < len(bytes); i += 1 {
			if bytes[i] != bytes3[i] {
				testing.expect(t, false, "roundtrip changed canonical state bytes")
				break
			}
		}
	}
	delete(bytes)
	delete(bytes2)
	delete(bytes3)
}

@(test)
typed_state_codec_rejects_malformed_payloads :: proc(t: ^testing.T) {
	bad := []u8{'M', 'R', 'C', 'S', '1', 0xff}
	decoded, err := state_deserialize(bad)
	defer state_destroy(&decoded)
	testing.expect(t, err != "", "malformed payload must fail")
	delete(err)
}

@(test)
typed_property_access_uses_declared_overrides_and_kernel_defaults :: proc(t: ^testing.T) {
	res := gdl.resolve_library_module("lib", "duel")
	defer gdl.resolution_destroy(&res)
	model := gdl.model_from_resolution(&res, nil)
	defer gdl.model_destroy(&model)
	state, err := state_from_model(&model)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")

	hp, hp_ok := state_type_int(&state, "tank", "hp-max")
	testing.expect(t, hp_ok)
	testing.expect_value(t, hp, i64(10))
	acp, acp_ok := state_type_int(&state, "tank", "acp-per-turn")
	testing.expect(t, acp_ok)
	testing.expect_value(t, acp, i64(2))
	vision, vis_ok := state_type_int(&state, "tank", "vision-range")
	testing.expect(t, vis_ok)
	testing.expect_value(t, vision, i64(6))
	// Not overridden in duel: comes from generated kernel default (0).
	acp_max, def_ok := state_type_int(&state, "tank", "acp-max")
	testing.expect(t, def_ok)
	_ = acp_max
	image, img_ok := state_type_str(&state, "tank", "image-name")
	testing.expect(t, img_ok)
	testing.expect_value(t, image, "tank")
	plain_char, char_ok := state_type_str(&state, "plains", "char")
	testing.expect(t, char_ok)
	testing.expect_value(t, plain_char, "+")

	td, td_ok := gdl.table_def_lookup("hit-chance")
	testing.expect(t, td_ok)
	testing.expect_value(t, td.c1, u8('U'))
	testing.expect_value(t, td.hi, i64(100))
}

@(test)
typed_state_initialization_populates_views_history_and_past_units :: proc(t: ^testing.T) {
	state, err := initialize_module_state("lib", "beirut", 12345, nil)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")
	testing.expect(t, len(state.sides) > 1)
	testing.expect(t, len(state.units) > 0)
	testing.expect(t, len(state.layers.unit_views) > 0)
	found_view := false
	for uv in state.layers.unit_views {
		if len(uv.entries) > 0 {
			found_view = true
			testing.expect(t, uv.entries[0].utype >= 0)
			testing.expect(t, uv.entries[0].uid != 0)
			break
		}
	}
	testing.expect(t, found_view)
	testing.expect(t, len(state.history) >= 2)
	if len(state.history) >= 2 {
		testing.expect_value(t, state.history[0].typ, "log-started")
		testing.expect_value(t, state.history[0].observers_all, true)
		testing.expect_value(t, state.history[1].typ, "game-started")
		testing.expect_value(t, state.history[1].observers_all, true)
	}
	testing.expect(t, len(state.past_units) > 0)
	if len(state.past_units) > 0 {
		p := state.past_units[0]
		testing.expect(t, p.id < 0)
		testing.expect(t, p.utype >= 0)
	}
}

@(test)
typed_state_initialization_populates_weather_view_layers :: proc(t: ^testing.T) {
	state, err := initialize_module_state("lib", "voyages", 12345, nil)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")
	testing.expect(t, len(state.layers.terrain_views) > 0)
	testing.expect(t, len(state.layers.wind_views) > 0)
	testing.expect(t, len(state.layers.wind_view_dates) > 0)
	if len(state.layers.wind_views) > 0 && len(state.layers.wind_view_dates) > 0 {
		testing.expect_value(t, len(state.layers.wind_views[0].cells), len(state.layers.wind_view_dates[0].cells))
	}
}

@(test)
typed_state_codec_roundtrips_view_layers_views_history_and_past_units :: proc(t: ^testing.T) {
	state, err := initialize_module_state("lib", "beirut", 12345, nil)
	defer state_destroy(&state)
	testing.expect_value(t, err, "")

	// Exercise every side view layer kind and owned record field through codec.
	view_cell :: proc(side_id, param: i32, vals: []i16) -> Side_Layer {
		sl := Side_Layer{side_id = side_id, param = param, cells = make([dynamic]i16)}
		for v in vals { append(&sl.cells, v) }
		return sl
	}
	append(&state.layers.terrain_view_dates, view_cell(1, 0, []i16{1, 2, 3}))
	append(&state.layers.aux_terrain_views, view_cell(1, 3, []i16{4, 5}))
	append(&state.layers.material_views, view_cell(1, 2, []i16{6, 7}))
	append(&state.layers.material_view_dates, view_cell(1, 2, []i16{8, 9}))
	append(&state.layers.temperature_views, view_cell(1, 0, []i16{10, 11}))
	append(&state.layers.temperature_view_dates, view_cell(1, 0, []i16{12, 13}))
	append(&state.layers.cloud_views, view_cell(1, 0, []i16{14, 15}))
	append(&state.layers.cloud_bottom_views, view_cell(1, 0, []i16{16, 17}))
	append(&state.layers.cloud_height_views, view_cell(1, 0, []i16{18, 19}))
	append(&state.layers.cloud_view_dates, view_cell(1, 0, []i16{20, 21}))
	append(&state.layers.wind_views, view_cell(1, 0, []i16{22, 23}))
	append(&state.layers.wind_view_dates, view_cell(1, 0, []i16{24, 25}))

	bytes := state_serialize(&state)
	decoded, derr := state_deserialize(bytes)
	defer state_destroy(&decoded)
	defer delete(bytes)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, len(decoded.layers.terrain_views), len(state.layers.terrain_views))
	testing.expect_value(t, len(decoded.layers.wind_view_dates), len(state.layers.wind_view_dates))
	testing.expect_value(t, len(decoded.layers.unit_views), len(state.layers.unit_views))
	testing.expect_value(t, len(decoded.history), len(state.history))
	testing.expect_value(t, len(decoded.past_units), len(state.past_units))
	if len(decoded.layers.unit_views) > 0 {
		testing.expect_value(t, len(decoded.layers.unit_views[0].entries), len(state.layers.unit_views[0].entries))
		if len(decoded.layers.unit_views[0].entries) > 0 {
			de := decoded.layers.unit_views[0].entries[0]
			se := state.layers.unit_views[0].entries[0]
			testing.expect_value(t, de.utype, se.utype)
			testing.expect_value(t, de.uid, se.uid)
			testing.expect_value(t, de.x, se.x)
			testing.expect_value(t, de.y, se.y)
			testing.expect_value(t, de.name, se.name)
			testing.expect_value(t, de.image_name, se.image_name)
		}
	}
	if len(decoded.past_units) > 0 {
		testing.expect_value(t, decoded.past_units[0].id, state.past_units[0].id)
		testing.expect_value(t, decoded.past_units[0].name, state.past_units[0].name)
		testing.expect_value(t, decoded.past_units[0].number, state.past_units[0].number)
	}
	if len(decoded.history) > 0 {
		testing.expect_value(t, decoded.history[0].startdate, state.history[0].startdate)
		testing.expect_value(t, decoded.history[0].enddate, state.history[0].enddate)
		testing.expect_value(t, decoded.history[0].typ, state.history[0].typ)
	}
	bytes2 := state_serialize(&decoded)
	defer delete(bytes2)
	testing.expect_value(t, len(bytes2), len(bytes))
	if len(bytes2) == len(bytes) {
		for i := 0; i < len(bytes); i += 1 {
			if bytes[i] != bytes2[i] {
				testing.expect(t, false, "typed state codec roundtrip differs")
				break
			}
		}
	}
}
