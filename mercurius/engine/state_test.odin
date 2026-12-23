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
