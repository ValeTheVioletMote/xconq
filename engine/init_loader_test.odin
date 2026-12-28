package engine

import "core:testing"

import "mercurius:gdl"

@(test)
historical_loader_reads_base_module_and_applies_root_variants :: proc(t: ^testing.T) {
	res := load_historical_forms("lib", "lib/duel.g", nil, nil, false, {})
	defer init_load_result_destroy(&res)
	testing.expect_value(t, len(res.diagnostics), 0)
	testing.expect(t, len(res.forms) > 10)
	found_tank := false
	found_terrain_seen := false
	found_unit_type := false
	for e in res.forms {
		if h, ok := gdl.expr_head_symbol(e); ok {
			if h == "terrain-type" { found_tank = true }
			if h == "unit-type" { found_unit_type = true }
			if h == "set" {
				items, _ := gdl.expr_list(e)
				if len(items) > 1 {
					if k, kok := gdl.expr_symbol(items[1]); kok && k == "terrain-seen" {
						found_terrain_seen = true
					}
				}
			}
		}
	}
	testing.expect(t, found_tank)
	testing.expect(t, found_unit_type)
	testing.expect(t, found_terrain_seen, "world-seen variant should emit terrain-seen")
}

@(test)
historical_loader_selected_named_variant_emits_actions :: proc(t: ^testing.T) {
	selected := []string{"more"}
	res := load_historical_forms("lib", "lib/duel.g", selected, nil, false, {})
	defer init_load_result_destroy(&res)
	testing.expect_value(t, len(res.diagnostics), 0)
	found_add := false
	for e in res.forms {
		if h, ok := gdl.expr_head_symbol(e); ok && h == "add" {
			items, _ := gdl.expr_list(e)
			if len(items) >= 4 {
				if p, pok := gdl.expr_symbol(items[2]); pok && p == "start-with" {
					found_add = true
				}
			}
		}
	}
	testing.expect(t, found_add, "selected More Tanks variant should emit its add action")
}
