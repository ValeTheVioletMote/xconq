package gdl

import "core:os"
import "core:strings"
import "core:testing"

@(test)
generated_definitions_match_kernel_inventory :: proc(t: ^testing.T) {
	testing.expect_value(t, len(GLOBAL_INT_DEFAULTS), 76)
	testing.expect_value(t, len(GLOBAL_STR_DEFAULTS), 25)
	testing.expect_value(t, len(GLOBAL_LISP_PROPS), 14)
	testing.expect_value(t, len(TERRAIN_INT_DEFAULTS), 34)
	testing.expect_value(t, len(TERRAIN_STR_DEFAULTS), 4)
	testing.expect_value(t, len(TERRAIN_LISP_PROPS), 1)
	testing.expect_value(t, len(UNIT_INT_DEFAULTS), 142)
	testing.expect_value(t, len(UNIT_STR_DEFAULTS), 11)
	testing.expect_value(t, len(UNIT_LISP_PROPS), 14)
	testing.expect_value(t, len(MATERIAL_INT_DEFAULTS), 4)
	testing.expect_value(t, len(MATERIAL_STR_DEFAULTS), 4)
	testing.expect_value(t, len(MATERIAL_LISP_PROPS), 1)
	testing.expect_value(t, len(ADVANCE_INT_DEFAULTS), 1)
	testing.expect_value(t, len(ADVANCE_STR_DEFAULTS), 3)
	testing.expect_value(t, len(ADVANCE_LISP_PROPS), 2)
	testing.expect_value(t, len(TABLE_DEFS), 321)
	testing.expect_value(t, len(ACTION_DEFS), 24)
	testing.expect_value(t, len(TASK_DEFS), 17)
	testing.expect_value(t, len(PLAN_DEFS), 6)
	testing.expect_value(t, len(COMMAND_DEFS), 104)

	found_hit := false
	for td in TABLE_DEFS {
		if td.name == "hit-chance" {
			found_hit = td.c1 == 'U' && td.c2 == 'U' && td.dflt == 0 && td.lo == 0 && td.hi == 100
		}
	}
	testing.expect(t, found_hit, "hit-chance table definition must match kernel/table.def")
	found_action := false
	for ad in ACTION_DEFS {
		if ad.name == "attack" && ad.argtypes == "Un" {
			found_action = true
		}
	}
	testing.expect(t, found_action, "attack action definition must match kernel/action.def")
}

@(test)
resolves_duel_and_builds_structural_model :: proc(t: ^testing.T) {
	res := resolve_library_module("lib", "duel")
	defer resolution_destroy(&res)
	testing.expect_value(t, len(res.diagnostics), 0)
	testing.expect_value(t, len(res.modules), 2)
	if len(res.modules) != 2 {
		return
	}
	testing.expect_value(t, res.modules[0].meta.name, "tank")
	testing.expect_value(t, res.modules[1].meta.name, "duel")

	m := model_from_resolution(&res, nil)
	defer model_destroy(&m)
	testing.expect_value(t, model_diagnostic_count(&m), 0)
	testing.expect_value(t, m.module, "duel")
	testing.expect_value(t, m.title, "The Duel")
	testing.expect(t, len(m.blurb) > 0)
	testing.expect(t, model_get_type(&m, "plains") != nil)
	testing.expect(t, model_get_type(&m, "tank") != nil)
	testing.expect(t, model_get_table(&m, "hit-chance") != nil)
	testing.expect(t, model_get_table(&m, "damage") != nil)

	tank := model_get_type(&m, "tank")
	vision := type_get_property(tank, "vision-range")
	testing.expect(t, vision != nil, "add override must populate tank vision-range")
	if vision != nil {
		testing.expect_value(t, len(vision.values), 1)
		if len(vision.values) == 1 {
			n, ok := expr_number(vision.values[0])
			testing.expect(t, ok)
			testing.expect_value(t, n, i64(6))
		}
	}
	plains := model_get_type(&m, "plains")
	occ := type_get_property(plains, "occurrence")
	testing.expect(t, occ != nil, "wildcard add must populate terrain occurrence")
	if occ != nil && len(occ.values) > 0 {
		args, is_list := expr_list(occ.values[0])
		testing.expect(t, is_list && len(args) == 2)
	}
}

@(test)
resolver_rejects_traversal_and_missing_modules :: proc(t: ^testing.T) {
	ok, err := validate_module_name("../duel")
	testing.expect(t, !ok)
	delete(err)
	res := resolve_library_module("lib", "does-not-exist")
	defer resolution_destroy(&res)
	testing.expect(t, len(res.diagnostics) > 0)
	res2 := resolve_library_module("lib", "../duel")
	defer resolution_destroy(&res2)
	testing.expect(t, len(res2.diagnostics) > 0)
}

@(test)
resolves_optional_variant_include :: proc(t: ^testing.T) {
	res := resolve_library_module("lib", "lhs")
	defer resolution_destroy(&res)
	testing.expect_value(t, len(res.diagnostics), 0)
	testing.expect(t, len(res.modules) > 0)
}

@(test)
aliases_wildcards_conditionals_and_variants_expand :: proc(t: ^testing.T) {
	src := `
(game-module "x")
(terrain-type a)
(terrain-type b)
(unit-type u (start-with 1))
(define tg (a b))
(add tg capacity 7)
(add u* vision-range 3)
(if true x)
(set turn 2)
(end-if x)
(if false x)
(set turn 3)
(else x)
(set turn 4)
(end-if x)
(variants
  ("More" more (true (set sides-min 2)) (false (set sides-min 1))))
`
	parsed := parse_source("x.g", src)
	defer parsed_source_destroy(&parsed)
	testing.expect_value(t, len(parsed.diagnostics), 0)
	meta := module_meta_from_parsed("x.g", parsed.raw_text, parsed.exprs[:])
	module := Resolved_Module{
		meta = meta,
		exprs = parsed.exprs,
	}
	parsed.exprs = nil
	res := Resolution{modules = make([dynamic]Resolved_Module), diagnostics = make([dynamic]Diagnostic)}
	append(&res.modules, module)
	defer resolution_destroy(&res)

	selected := []string{"more"}
	m := model_from_resolution(&res, selected)
	defer model_destroy(&m)
	testing.expect_value(t, model_diagnostic_count(&m), 0)

	a := model_get_type(&m, "a")
	b := model_get_type(&m, "b")
	testing.expect(t, a != nil && b != nil)
	if a != nil {
		cap := type_get_property(a, "capacity")
		testing.expect(t, cap != nil && len(cap.values) == 1)
	}
	if b != nil {
		cap2 := type_get_property(b, "capacity")
		testing.expect(t, cap2 != nil && len(cap2.values) == 1)
	}
	u := model_get_type(&m, "u")
	testing.expect(t, u != nil)
	if u != nil {
		vis := type_get_property(u, "vision-range")
		testing.expect(t, vis != nil && len(vis.values) == 1)
	}
	testing.expect(t, model_find_global_index(&m, "set:turn") >= 0)
	testing.expect(t, model_find_global_index(&m, "set:sides-min") >= 0)
}

@(test)
all_top_level_library_modules_resolve_and_model_cleanly :: proc(t: ^testing.T) {
	infos, err := os.read_all_directory_by_path("lib", context.allocator)
	testing.expect(t, err == nil, "cannot read lib directory")
	if err != nil {
		return
	}
	defer os.file_info_slice_delete(infos, context.allocator)
	count := 0
	for fi in infos {
		if fi.type != .Regular {
			continue
		}
		_, ext := os.split_filename(fi.name)
		if ext != "g" {
			continue
		}
		count += 1
		res := resolve_library_module("lib", strings.trim_suffix(fi.name, ".g"))
		model := model_from_resolution(&res, nil)
		testing.expectf(
			t, len(res.diagnostics) == 0 && len(model.diagnostics) == 0,
			"resolution/model diagnostics for %s: res=%d model=%d",
			fi.name, len(res.diagnostics), len(model.diagnostics),
		)
		model_destroy(&model)
		resolution_destroy(&res)
	}
	testing.expect(t, count > 150, "expected historical library corpus")
}
