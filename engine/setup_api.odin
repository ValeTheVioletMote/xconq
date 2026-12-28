package engine

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// M15 headless setup/authoring support shared by the native UI and CLI tests.
// Variant/world overrides flow through the historical loader; side
// configuration mutates only authoritative state through validated helpers.

Runtime_Options :: struct {
	variants:        []string,
	variant_overrides: []Variant_Override,
	has_world_override: bool,
	world_override:  [3]i64,
}

runtime_init_with_options :: proc(
	lib_root, module: string,
	seed: u64,
	opts: Runtime_Options,
	allow_default_ai: bool,
) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	rt.st.allow_default_ai = allow_default_ai
	if len(rt.st.root_dir) > 0 { delete(rt.st.root_dir) }
	rt.st.root_dir = strings.clone(lib_root)
	path, _ := os.join_path({lib_root, fmt.tprintf("%s.g", module)}, context.allocator)
	if !os.exists(path) {
		delete(path)
		alt, _ := os.join_path({lib_root, "bitrot", fmt.tprintf("%s.g", module)}, context.allocator)
		path = alt
	}
	res := load_historical_forms(
		lib_root, path, opts.variants, opts.variant_overrides,
		opts.has_world_override, opts.world_override,
	)
	defer init_load_result_destroy(&res)
	delete(path)
	err = init_run_loaded(&rt.st, &res, seed)
	if err == "" {
		runtime_init_unit_priorities(&rt)
		runtime_compose_actionvectors(&rt, true)
	}
	return rt, err
}

runtime_init_game_file_with_options :: proc(
	lib_root, game_path: string,
	seed: u64,
	opts: Runtime_Options,
	allow_default_ai: bool,
) -> (rt: Runtime, err: string) {
	rt.st = init_state_new(seed)
	rt.st.allow_default_ai = allow_default_ai
	if len(rt.st.root_dir) > 0 { delete(rt.st.root_dir) }
	rt.st.root_dir = strings.clone(lib_root)
	res := load_historical_forms(
		lib_root, game_path, opts.variants, opts.variant_overrides,
		opts.has_world_override, opts.world_override,
	)
	defer init_load_result_destroy(&res)
	err = init_run_loaded(&rt.st, &res, seed)
	if err == "" {
		runtime_init_unit_priorities(&rt)
		runtime_compose_actionvectors(&rt, true)
	}
	return rt, err
}

// ---- Setup UI metadata extracted from resolved GDL forms ----

Setup_Side_Visual :: struct {
	id:      i32,
	emblem:  string, // owned
	color:   string, // owned
	active:  bool,
	Name:    string, // owned populated by caller/state normally
}

setup_side_visual_destroy :: proc(v: ^Setup_Side_Visual) {
	delete(v.emblem)
	delete(v.color)
	v^ = {}
}

Setup_Side_Library_Entry :: struct {
	name:        string, // owned
	emblem:      string, // owned
	color:       string, // owned
	adjective:   string, // owned
	noun:        string, // owned
	plural_noun: string, // owned
}

setup_side_library_entry_destroy :: proc(e: ^Setup_Side_Library_Entry) {
	delete(e.name); delete(e.emblem); delete(e.color)
	delete(e.adjective); delete(e.noun); delete(e.plural_noun)
	e^ = {}
}

Module_Ui_Meta :: struct {
	sides:               [dynamic]Setup_Side_Visual,
	side_library:        [dynamic]Setup_Side_Library_Entry,
	world_size:          [3]i32,
	has_world_size:      bool,
	supports_world_size: bool,
	fixed_map:           bool,
}

module_ui_meta_destroy :: proc(m: ^Module_Ui_Meta) {
	for i := 0; i < len(m.sides); i += 1 { setup_side_visual_destroy(&m.sides[i]) }
	delete(m.sides)
	for i := 0; i < len(m.side_library); i += 1 { setup_side_library_entry_destroy(&m.side_library[i]) }
	delete(m.side_library)
	m^ = {}
}

setup_unwrap_quote :: proc(e: gdl.Expr) -> gdl.Expr {
	items, ok := gdl.expr_list(e)
	if ok && len(items) > 0 {
		if h, hok := gdl.expr_symbol(items[0]); hok && h == "quote" && len(items) > 1 {
			return items[1]
		}
	}
	return e
}

setup_parse_side_library :: proc(e: gdl.Expr, out: ^[dynamic]Setup_Side_Library_Entry) {
	e2 := setup_unwrap_quote(e)
	items, ok := gdl.expr_list(e2)
	if !ok { return }
	for item in items {
		spec, sok := gdl.expr_list(setup_unwrap_quote(item))
		if !sok { continue }
		entry := Setup_Side_Library_Entry{
			name = strings.clone(""), emblem = strings.clone(""), color = strings.clone(""),
			adjective = strings.clone(""), noun = strings.clone(""), plural_noun = strings.clone(""),
		}
		fallback := ""
		fallback_owned := false
		for prop in spec {
			pl, pok := gdl.expr_list(prop)
			if !pok || len(pl) < 2 { continue }
			key, kok := gdl.expr_symbol(pl[0])
			if !kok { continue }
			val, vok := gdl.expr_symbol_or_string(pl[1])
			if !vok { continue }
			if !fallback_owned {
				delete(fallback); fallback = strings.clone(val); fallback_owned = true
			}
			switch key {
			case "name":
				delete(entry.name); entry.name = strings.clone(val)
			case "adjective":
				delete(entry.adjective); entry.adjective = strings.clone(val)
			case "noun":
				delete(entry.noun); entry.noun = strings.clone(val)
			case "plural-noun":
				delete(entry.plural_noun); entry.plural_noun = strings.clone(val)
			case "emblem-name":
				delete(entry.emblem); entry.emblem = strings.clone(val)
			case "color":
				delete(entry.color); entry.color = strings.clone(val)
			}
		}
		if len(entry.name) == 0 {
			if len(entry.noun) > 0 { delete(entry.name); entry.name = strings.clone(entry.noun) }
			else if len(entry.plural_noun) > 0 { delete(entry.name); entry.name = strings.clone(entry.plural_noun) }
			else if len(entry.adjective) > 0 { delete(entry.name); entry.name = strings.clone(entry.adjective) }
			else if fallback_owned { delete(entry.name); entry.name = strings.clone(fallback) }
		}
		if fallback_owned { delete(fallback) }
		if len(entry.name) > 0 { append(out, entry) } else {
			setup_side_library_entry_destroy(&entry)
		}
	}
}

setup_parse_variant_world_size :: proc(e: gdl.Expr) -> ([3]i32, bool) {
	items, ok := gdl.expr_list(e)
	if !ok || len(items) < 1 { return {}, false }
	h, hok := gdl.expr_symbol(items[0])
	if !hok || h != "game-module" { return {}, false }
	for pi := 2; pi < len(items); pi += 1 {
		props, pok := gdl.expr_list(items[pi])
		if !pok || len(props) < 1 { continue }
		k, kok := gdl.expr_symbol(props[0])
		if !kok || k != "variants" { continue }
		for vi := 1; vi < len(props); vi += 1 {
			vl, vok := gdl.expr_list(props[vi])
			if !vok || len(vl) < 2 { continue }
			vh, vhok := gdl.expr_symbol(vl[0])
			if !vhok || vh != "world-size" { continue }
			vals, valsok := gdl.expr_list(setup_unwrap_quote(vl[1]))
			if !valsok { continue }
			w: i32 = 60; hh: i32 = 30; c: i32 = 360
			if len(vals) > 0 { if n, ok := gdl.expr_number(vals[0]); ok { w = i32(n) } }
			if len(vals) > 1 { if n, ok := gdl.expr_number(vals[1]); ok { hh = i32(n) } }
			if len(vals) > 2 { if n, ok := gdl.expr_number(vals[2]); ok { c = i32(n) } }
			return [3]i32{w, hh, c}, true
		}
	}
	return {}, false
}

// Extract side emblems/activity, side-library entries and world-size defaults
// from resolved GDL forms without mutating state.
setup_module_ui_meta :: proc(lib_root, module: string, selected_variants: []string) -> (meta: Module_Ui_Meta, err: string) {
	res := gdl.resolve_library_module(lib_root, module)
	defer gdl.resolution_destroy(&res)
	if len(res.modules) == 0 {
		return meta, "module resolution failed"
	}
	map_sides := make(map[i32]int)
	defer delete(map_sides)
	aliases := make(map[string]i32)
	symbols := make(map[string]i32)
	next_id: i32 = 1
	// Iterate in resolution order, applying root variants like the loader.
	for mi := 0; mi < len(res.modules); mi += 1 {
		expanded := make([dynamic]gdl.Expr)
		diags := make([dynamic]gdl.Diagnostic)
		gdl.expand_module(&res.modules[mi], selected_variants, &expanded, &diags)
		for &d in diags { gdl.diagnostic_destroy(&d) }
		delete(diags)
		for ei := 0; ei < len(expanded); ei += 1 {
			e := expanded[ei]
			items, ok := gdl.expr_list(e)
			if !ok || len(items) < 1 { continue }
			head, hok := gdl.expr_symbol(items[0])
			if !hok { continue }
			switch head {
			case "define":
				if len(items) >= 3 {
					if name, nok := gdl.expr_symbol_or_string(items[1]); nok {
						if n, numok := gdl.expr_number(items[2]); numok {
							if _, has := symbols[name]; has {
								symbols[name] = i32(n)
							} else {
								symbols[strings.clone(name)] = i32(n)
							}
						}
					}
				}
			case "game-module":
				if ws, wok := setup_parse_variant_world_size(e); wok {
					meta.world_size = ws
					meta.has_world_size = true
				}
			case "set":
				if len(items) >= 3 {
					if k, kok := gdl.expr_symbol(items[1]); kok && k == "side-library" {
						for i := 0; i < len(meta.side_library); i += 1 { setup_side_library_entry_destroy(&meta.side_library[i]) }
						clear(&meta.side_library)
						setup_parse_side_library(items[2], &meta.side_library)
					}
				}
			case "area":
				rest := items[1:]
				if len(rest) > 0 {
					if first, fok := gdl.expr_symbol(rest[0]); fok && first == "add" {
						continue
					}
				}
				if len(rest) > 0 {
					if _, numok := gdl.expr_number(rest[0]); numok {
						meta.fixed_map = true
					} else if first_list, flok := gdl.expr_list(rest[0]); flok && len(first_list) > 0 {
						if fh, fhok := gdl.expr_symbol(first_list[0]); fhok && fh == "terrain" {
							meta.fixed_map = true
						}
					}
				}
			case "side":
				if len(items) < 2 { continue }
				prop_start := 2
				id: i32 = 0
				have_id := false
				alias := ""
				had_number := false
				first := items[1]
				if n, nok := gdl.expr_number(first); nok {
					id = i32(n); have_id = true; had_number = true
					if len(items) > 2 {
						if _, is_list := gdl.expr_list(items[2]); !is_list {
							if a, aok := gdl.expr_symbol_or_string(items[2]); aok {
								alias = a; prop_start = 3
							}
						}
					}
				} else if sym, sok := gdl.expr_symbol_or_string(first); sok {
					if found, has := symbols[sym]; has { id = found } else if found2, has2 := aliases[sym]; has2 { id = found2 } else { id = next_id }
					have_id = true
					alias = strings.clone(sym)
					prop_start = 2
				} else {
					id = next_id; have_id = true; prop_start = 1
				}
				if !have_id { continue }
				if len(alias) > 0 {
					aliases[strings.clone(alias)] = id
					delete(alias)
					alias = ""
					prop_start = 3 if had_number && len(items) > 2 else 2
				}
				if id + 1 > next_id { next_id = id + 1 }
				slot := -1
				if existing, has := map_sides[id]; has { slot = existing } else {
					append(&meta.sides, Setup_Side_Visual{
						id = id, emblem = strings.clone(""), color = strings.clone(""), active = true,
					})
					slot = len(meta.sides) - 1
					map_sides[id] = slot
				}
				sv := &meta.sides[slot]
				for pj := prop_start; pj < len(items); pj += 1 {
					pl, pok := gdl.expr_list(items[pj])
					if !pok || len(pl) < 1 { continue }
					key, kok := gdl.expr_symbol(pl[0])
					if !kok { continue }
					val := ""
					if len(pl) > 1 {
						if s, sok := gdl.expr_symbol_or_string(pl[1]); sok { val = s }
					}
					switch key {
					case "emblem-name":
						delete(sv.emblem); sv.emblem = strings.clone(val)
					case "color":
						delete(sv.color); sv.color = strings.clone(val)
					case "active":
						if len(pl) > 1 {
							if n, nok := gdl.expr_number(pl[1]); nok { sv.active = n != 0 }
							else if s, sok := gdl.expr_symbol(pl[1]); sok { sv.active = s != "false" && s != "nil" }
						} else { sv.active = true }
					}
				}
			}
		}
		for ei := 0; ei < len(expanded); ei += 1 { gdl.expr_destroy(&expanded[ei]) }
		delete(expanded)
	}
	for k in symbols { _ = k }
	// Note: map string keys allocated via strings.clone; delete keys safely.
	for k, _ in aliases { delete(k) }
	delete(aliases)
	for k, _ in symbols { delete(k) }
	delete(symbols)
	meta.supports_world_size = meta.has_world_size && !meta.fixed_map
	if !meta.has_world_size { meta.world_size = [3]i32{60, 30, 360} }
	return meta, ""
}

// ---- Runtime side configuration helpers for setup ----

runtime_setup_configure_side :: proc(rt: ^Runtime, side_id: i32, name, ai_type: string) -> string {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return "unknown side" }
	s := &rt.st.sides[si]
	if len(name) > 0 {
		if !net_valid_label(name) { return "invalid side name" }
		if len(s.name) > 0 { delete(s.name) }
		s.name = strings.clone(name)
	}
	if len(s.longname) > 0 { delete(s.longname) }
	s.longname = strings.clone("")
	pl := ai_side_player(&rt.st, si)
	if pl != nil {
		typ := strings.trim_space(ai_type)
		if typ == "human" || typ == "none" || len(typ) == 0 {
			// Human display name enables interactive/non-autofinish behavior.
			if len(name) > 0 {
				if len(pl.displayname) > 0 { delete(pl.displayname) }
				pl.displayname = strings.clone(name)
			}
			if len(pl.aitypename) > 0 { delete(pl.aitypename) }
			pl.aitypename = strings.clone("")
			s.autofinish = false
			if s.ai != nil {
				ai_state_destroy(s.ai)
				s.ai = nil
			}
			rt.st.ai_num_local_ais = -1
		} else {
			if len(pl.displayname) > 0 { delete(pl.displayname) }
			pl.displayname = strings.clone("")
			if typ != "mplayer" && typ != "ai" { return "unknown AI type" }
			if len(pl.aitypename) > 0 { delete(pl.aitypename) }
			pl.aitypename = strings.clone("mplayer")
			s.autofinish = true
			// ai_set_side_ai equivalent without user-visible notice spam:
			// schedule authoritative mplayer state creation on the next turn
			// loop/AI pass.
			rt.st.need_ai_for_new_side = true
			rt.st.ai_need_init_turn = true
			rt.st.ai_num_local_ais = -1
		}
	}
	return ""
}

runtime_setup_set_side_active :: proc(rt: ^Runtime, side_id: i32, active: bool) -> string {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return "unknown side" }
	rt.st.sides[si].active = active
	rt.st.sides[si].ingame = active
	return ""
}

runtime_setup_add_side :: proc(rt: ^Runtime, name, emblem, ai_type: string) -> (side_id: i32, err: string) {
	if !net_valid_label(name) { return -1, "invalid side name" }
	before := len(rt.st.sides)
	// Request a side with historical pending-spec path, then materialize it.
	append(&rt.st.pending_side_specs, strings.clone(",ai"))
	i_add_new_sides_to_game(&rt.st)
	if len(rt.st.sides) <= before {
		return -1, "cannot add side"
	}
	new_id: i32 = 0
	for s in rt.st.sides {
		if s.id > new_id && s.id != 0 { new_id = s.id }
	}
	si := runtime_net_find_side_slot(rt, new_id)
	if si < 0 { return -1, "new side missing" }
	if len(rt.st.sides[si].name) > 0 { delete(rt.st.sides[si].name) }
	rt.st.sides[si].name = strings.clone(name)
	if len(emblem) > 0 {
		if len(rt.st.sides[si].emblemname) > 0 { delete(rt.st.sides[si].emblemname) }
		rt.st.sides[si].emblemname = strings.clone(emblem)
	}
	cfg_err := runtime_setup_configure_side(rt, new_id, name, ai_type)
	if cfg_err != "" { return new_id, cfg_err }
	runtime_compose_actionvectors(rt, false)
	return new_id, ""
}

runtime_setup_side_identity :: proc(rt: ^Runtime, side_id: i32, name, emblem: string) -> string {
	si := runtime_net_find_side_slot(rt, side_id)
	if si < 0 { return "unknown side" }
	if len(name) > 0 {
		if !net_valid_label(name) { return "invalid side name" }
		if len(rt.st.sides[si].name) > 0 { delete(rt.st.sides[si].name) }
		rt.st.sides[si].name = strings.clone(name)
	}
	if len(emblem) > 0 {
		if len(rt.st.sides[si].emblemname) > 0 { delete(rt.st.sides[si].emblemname) }
		rt.st.sides[si].emblemname = strings.clone(emblem)
	}
	return ""
}
