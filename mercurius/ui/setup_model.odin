package ui

import "core:fmt"
import "core:strconv"
import "core:strings"

import "mercurius:engine"
import "mercurius:gdl"

// M15 setup/new-game model. Search, genre categories, GDL genre tags,
// unfinished toggle, variants, world size, complete side lists with flags,
// random Add Side, and configured game start all go through headless GDL/engine
// APIs; the UI contains no duplicated game rules.

Setup_Variant_Toggle :: struct {
	key:      string, // owned
	label:    string, // owned display label
	value:    bool,
	is_named: bool,
}

Setup_Player :: struct {
	side_id:   i32,
	name:      string, // owned
	emblem:    string, // owned
	color:     string, // owned
	human:     bool,
	ai:        string, // owned, empty for human
	advantage: i32,
	active:    bool,
	added:     bool,
}

Setup_Side_Library_Entry :: struct {
	name:        string, // owned
	emblem:      string, // owned
	color:       string, // owned
	adjective:   string, // owned
	noun:        string, // owned
	plural_noun: string, // owned
}

Setup_Model :: struct {
	lib_root:            string, // owned
	catalog:             gdl.Catalog,
	query:               string, // owned
	show_unfinished:     bool,
	category:            string, // owned; "All" or GDL genre
	selected:            string, // owned
	selected_variants:   [dynamic]string, // owned
	bool_toggles:        [dynamic]Setup_Variant_Toggle,
	players:             [dynamic]Setup_Player,
	side_library:        [dynamic]Setup_Side_Library_Entry,
	selected_player:     int,
	preview_error:       string, // owned
	preview_path:        string, // owned
	supports_world_size: bool,
	map_width:           i32,
	map_height:          i32,
	map_circumference:   i32,
	default_map:         [3]i32,
	rng_state:           u64,
	module_ui_meta:      engine.Module_Ui_Meta,
}

setup_variant_toggle_destroy :: proc(t: ^Setup_Variant_Toggle) {
	delete(t.key)
	delete(t.label)
	t^ = {}
}

setup_player_destroy :: proc(p: ^Setup_Player) {
	delete(p.name); delete(p.emblem); delete(p.color); delete(p.ai)
	p^ = {}
}

setup_library_entry_destroy :: proc(e: ^Setup_Side_Library_Entry) {
	delete(e.name); delete(e.emblem); delete(e.color)
	delete(e.adjective); delete(e.noun); delete(e.plural_noun)
	e^ = {}
}

setup_model_destroy :: proc(m: ^Setup_Model) {
	delete(m.lib_root)
	gdl.catalog_destroy(&m.catalog)
	delete(m.query)
	delete(m.category)
	delete(m.selected)
	for s in m.selected_variants { delete(s) }
	delete(m.selected_variants)
	for i := 0; i < len(m.bool_toggles); i += 1 { setup_variant_toggle_destroy(&m.bool_toggles[i]) }
	delete(m.bool_toggles)
	for i := 0; i < len(m.players); i += 1 { setup_player_destroy(&m.players[i]) }
	delete(m.players)
	for i := 0; i < len(m.side_library); i += 1 { setup_library_entry_destroy(&m.side_library[i]) }
	delete(m.side_library)
	delete(m.preview_error)
	delete(m.preview_path)
	engine.module_ui_meta_destroy(&m.module_ui_meta)
	m^ = {}
}

setup_global_instance: u64 = 0

setup_next_random :: proc(m: ^Setup_Model) -> u64 {
	// xorshift64* deterministic PRNG; seeded per model with a process counter
	// so repeated Add Side invocations vary visibly without time dependencies.
	if m.rng_state == 0 { m.rng_state = 0x9E3779B97F4A7C15 }
	x := m.rng_state
	x ~= x >> 12
	x ~= x << 25
	x ~= x >> 27
	m.rng_state = x
	return x * 0x2545F4914F6CDD1D
}

// Every variant except world-size is represented as a checkbox row using its
// display label (custom and system variants alike).
setup_is_bool_variant :: proc(v: gdl.Catalog_Variant) -> bool {
	return v.kind != "world-size"
}

setup_default_bool_variant :: proc(v: gdl.Catalog_Variant) -> bool {
	s := strings.trim_space(v.default_value)
	if s == "true" || s == "1" { return true }
	if s == "false" || s == "" || s == "0" || s == "nil" { return false }
	if len(s) > 0 && s[0] == '(' {
		// Tuple defaults (for example real-time values) are enabled when any
		// component is non-zero.
		for i := 0; i < len(s); i += 1 {
			c := s[i]
			if c >= '1' && c <= '9' { return true }
		}
		return false
	}
	if n, ok := strconv.parse_i64(s); ok { return n != 0 }
	return false
}

setup_entry_by_name :: proc(m: ^Setup_Model, name: string) -> ^gdl.Catalog_Entry {
	return gdl.catalog_find(&m.catalog, name)
}

setup_world_clamp :: proc(field: int, value: i32) -> i32 {
	switch field {
	case 0, 1: return clamp(value, 3, 2000)
	case 2: return clamp(value, 1, 4000)
	}
	return value
}

setup_world_get :: proc(m: ^Setup_Model, field: int) -> i32 {
	switch field {
	case 0: return m.map_width
	case 1: return m.map_height
	case 2: return m.map_circumference
	}
	return 0
}

setup_world_set :: proc(m: ^Setup_Model, field: int, value: i32) {
	v := setup_world_clamp(field, value)
	switch field {
	case 0: m.map_width = v
	case 1: m.map_height = v
	case 2: m.map_circumference = v
	}
}

setup_world_add :: proc(m: ^Setup_Model, field: int, delta: i32) {
	if field < 0 || field > 2 { return }
	setup_world_set(m, field, setup_world_get(m, field) + delta)
}

Setup_Row_Kind :: enum u8 {
	Genre,
	Module,
}

Setup_Row :: struct {
	kind:         Setup_Row_Kind,
	genre:        string, // borrowed from Setup_Rows.groups
	entry_index:  int, // catalog index; -1 for genre headers
	is_submodule: bool,
}

Setup_Rows :: struct {
	groups: gdl.Catalog_Grouping,
	rows:   [dynamic]Setup_Row,
}

setup_rows_build :: proc(m: ^Setup_Model) -> Setup_Rows {
	r := Setup_Rows{}
	r.groups = gdl.catalog_grouped_search(&m.catalog, m.query, m.show_unfinished, m.category)
	for &group in r.groups.groups {
		if len(group.entries) == 0 { continue }
		append(&r.rows, Setup_Row{kind = .Genre, genre = group.genre, entry_index = -1})
		for ei in group.entries {
			e := &m.catalog.entries[ei]
			append(&r.rows, Setup_Row{
				kind = .Module, genre = group.genre, entry_index = ei,
				is_submodule = len(e.base_module) > 0,
			})
		}
	}
	return r
}

setup_rows_destroy :: proc(r: ^Setup_Rows) {
	delete(r.rows)
	gdl.catalog_grouping_destroy(&r.groups)
	r^ = {}
}

setup_filtered_entries :: proc(m: ^Setup_Model) -> []int {
	rows := setup_rows_build(m)
	defer setup_rows_destroy(&rows)
	out := make([dynamic]int)
	for row in rows.rows {
		if row.kind == .Module { append(&out, row.entry_index) }
	}
	return out[:]
}

setup_available_categories :: proc(m: ^Setup_Model) -> []string {
	gs := gdl.catalog_genres(&m.catalog, true, false)
	out := make([dynamic]string)
	append(&out, strings.clone("All"))
	for g in gs { append(&out, strings.clone(g)) }
	gdl.catalog_genres_destroy(gs)
	return out[:]
}

setup_categories_destroy :: proc(gs: []string) {
	for g in gs { delete(g) }
	delete(gs)
}

setup_filtered_destroy :: proc(entries: []int) {
	delete(entries)
}

setup_find_rui_side :: proc(meta: ^engine.Module_Ui_Meta, id: i32) -> ^engine.Setup_Side_Visual {
	for &s in meta.sides {
		if s.id == id { return &s }
	}
	return nil
}

setup_default_emblem :: proc(id: i32) -> string {
	// Matches historical default color/flag names s1..s10.
	k := ((id - 1) % 10 + 10) % 10 + 1
	return fmt.tprintf("s%d", k)
}

setup_clear_players :: proc(m: ^Setup_Model) {
	for i := 0; i < len(m.players); i += 1 { setup_player_destroy(&m.players[i]) }
	clear(&m.players)
	m.selected_player = 0
}

setup_clear_side_library :: proc(m: ^Setup_Model) {
	for i := 0; i < len(m.side_library); i += 1 { setup_library_entry_destroy(&m.side_library[i]) }
	clear(&m.side_library)
}

setup_add_library_entry :: proc(m: ^Setup_Model, name, emblem, color, adjective, noun, plural_noun: string) {
	e := Setup_Side_Library_Entry{
		name = strings.clone(name), emblem = strings.clone(emblem),
		color = strings.clone(color), adjective = strings.clone(adjective),
		noun = strings.clone(noun), plural_noun = strings.clone(plural_noun),
	}
	append(&m.side_library, e)
}

setup_library_has_name_or_emblem :: proc(m: ^Setup_Model, name, emblem: string) -> bool {
	for &e in m.side_library {
		if e.name == name { return true }
		if len(emblem) > 0 && e.emblem == emblem { return true }
	}
	return false
}

setup_runtime_options :: proc(m: ^Setup_Model, overrides: ^[dynamic]engine.Variant_Override, include_world: bool) -> engine.Runtime_Options {
	opts := engine.Runtime_Options{}
	opts.variants = m.selected_variants[:]
	clear(overrides)
	for &t in m.bool_toggles {
		append(overrides, engine.Variant_Override{name = t.key, value = t.value})
	}
	opts.variant_overrides = overrides[:]
	if include_world && m.supports_world_size {
		opts.has_world_override = true
		opts.world_override = [3]i64{i64(m.map_width), i64(m.map_height), i64(m.map_circumference)}
	}
	return opts
}

// Select and validate a module, populating variant toggles, default map and
// side/player rows from the authoritative initialized state.
setup_select :: proc(m: ^Setup_Model, name: string) -> string {
	entry := setup_entry_by_name(m, name)
	if entry == nil { return "unknown module" }
	if len(m.selected) > 0 { delete(m.selected); m.selected = "" }
	m.selected = strings.clone(entry.name)
	for s in m.selected_variants { delete(s) }
	clear(&m.selected_variants)
	for i := 0; i < len(m.bool_toggles); i += 1 { setup_variant_toggle_destroy(&m.bool_toggles[i]) }
	clear(&m.bool_toggles)
	if len(m.preview_path) > 0 { delete(m.preview_path); m.preview_path = "" }
	if len(m.preview_error) > 0 { delete(m.preview_error); m.preview_error = "" }
	if len(entry.preview_path) > 0 { m.preview_path = strings.clone(entry.preview_path) }
	for &v in entry.variants {
		if setup_is_bool_variant(v) {
			label := strings.clone(v.label) if len(v.label) > 0 else strings.clone(v.key)
			append(&m.bool_toggles, Setup_Variant_Toggle{
				key = strings.clone(v.key), label = label,
				value = setup_default_bool_variant(v), is_named = v.is_named,
			})
		}
	}
	// Named variants enabled by default flow through selected_variants for
	// metadata expansion; all choices also pass explicit runtime overrides.
	for &t in m.bool_toggles {
		if t.is_named && t.value {
			append(&m.selected_variants, strings.clone(t.key))
		}
	}
	setup_clear_players(m)
	setup_clear_side_library(m)
	engine.module_ui_meta_destroy(&m.module_ui_meta)
	meta, merr := engine.setup_module_ui_meta(m.lib_root, entry.name, m.selected_variants[:])
	if merr != "" {
		m.preview_error = strings.clone(merr)
		return m.preview_error
	}
	m.module_ui_meta = meta
	// Copy side library entries, then merge every declared module side so the
	// Select menu offers the complete side list with flags.
	for &se in m.module_ui_meta.side_library {
		setup_add_library_entry(m, se.name, se.emblem, se.color, se.adjective, se.noun, se.plural_noun)
	}
	overrides := make([dynamic]engine.Variant_Override)
	defer delete(overrides)
	opts := setup_runtime_options(m, &overrides, false)
	rt, rerr := engine.runtime_init_with_options(m.lib_root, entry.name, 12345, opts, false)
	if rerr != "" {
		m.preview_error = strings.clone(rerr)
		return m.preview_error
	}
	defer engine.runtime_destroy(&rt)
	// World-size defaults.
	if m.module_ui_meta.supports_world_size {
		m.supports_world_size = true
		m.default_map = m.module_ui_meta.world_size
		m.map_width = m.default_map[0]
		m.map_height = m.default_map[1]
		m.map_circumference = m.default_map[2]
	} else {
		m.supports_world_size = false
		w := rt.st.area.width if rt.st.area.width > 0 else 60
		h := rt.st.area.height if rt.st.area.height > 0 else 30
		c := i32(engine.init_globals_get_int(&rt.st, "world-circumference"))
		if c <= 0 { c = w }
		m.default_map = [3]i32{w, h, c}
		m.map_width = w; m.map_height = h; m.map_circumference = c
	}
	// Collect real sides (id > 0). Modules such as standard generate default
	// sides during setup; fall back to two usable rows if none are declared.
	first_human := false
	for si := 0; si < len(rt.st.sides); si += 1 {
		s := &rt.st.sides[si]
		if s.id <= 0 { continue }
		visual := setup_find_rui_side(&m.module_ui_meta, s.id)
		emblem := ""
		color := ""
		active := true
		if visual != nil {
			emblem = visual.emblem
			color = visual.color
			active = visual.active
		}
		if len(emblem) == 0 && len(color) > 0 {
			parts := strings.split(color, ",", context.temp_allocator)
			if len(parts) > 0 { emblem = strings.trim_space(parts[0]) }
		}
		if len(emblem) == 0 { emblem = setup_default_emblem(s.id) }
		sname := engine.m9_side_name_str(&rt.st, si)
		if len(sname) == 0 { sname = fmt.tprintf("Side %d", s.id) }
		// Merge side identity into selectable library.
		if !setup_library_has_name_or_emblem(m, sname, emblem) {
			setup_add_library_entry(m, sname, emblem, color, "", "", "")
		}
		human := !first_human && active
		if human { first_human = true }
		append(&m.players, Setup_Player{
			side_id = s.id, name = strings.clone(sname), emblem = strings.clone(emblem),
			color = strings.clone(color), human = human,
			ai = strings.clone("" if human else "mplayer"),
			advantage = 1, active = active, added = false,
		})
	}
	// If the state ignores initial player assignment rows, still surface all
	// declared module sides (for example inactive historical sides).
	for &sv in m.module_ui_meta.sides {
		already := false
		for &p in m.players { if p.side_id == sv.id { already = true; break } }
		if !already {
			name_v := fmt.tprintf("Side %d", sv.id)
			emblem := sv.emblem if len(sv.emblem) > 0 else setup_default_emblem(sv.id)
			if !setup_library_has_name_or_emblem(m, name_v, emblem) {
				setup_add_library_entry(m, name_v, emblem, sv.color, "", "", "")
			}
			append(&m.players, Setup_Player{
				side_id = sv.id, name = strings.clone(name_v), emblem = strings.clone(emblem),
				color = strings.clone(sv.color), human = false, ai = strings.clone("mplayer"),
				advantage = 1, active = sv.active, added = false,
			})
		}
	}
	if len(m.players) == 0 {
		for id: i32 = 1; id <= 2; id += 1 {
			name_v := fmt.tprintf("Side %d", id)
			emblem := setup_default_emblem(id)
			setup_add_library_entry(m, name_v, emblem, "", "", "", "")
			human := id == 1
			if human { first_human = true }
			append(&m.players, Setup_Player{
				side_id = id, name = strings.clone(name_v), emblem = strings.clone(emblem),
				color = strings.clone(""), human = human,
				ai = strings.clone("" if human else "mplayer"),
				advantage = 1, active = true, added = false,
			})
		}
	}
	if len(m.players) > 0 && !first_human {
		m.players[0].human = true
		delete(m.players[0].ai); m.players[0].ai = strings.clone("")
	}
	return ""
}

setup_model_new :: proc(lib_root: string) -> (m: Setup_Model, err: string) {
	setup_global_instance += 1
	m.lib_root = strings.clone(lib_root)
	m.catalog = gdl.catalog_scan(lib_root)
	m.category = strings.clone("All")
	m.query = strings.clone("")
	m.rng_state = 0x9E3779B97F4A7C15 ~ (u64(setup_global_instance) * 0xBF58476D1CE4E5B9)
	// Initial selection defaults to intro when available and finished, else the
	// first filtered entry.
	initial := ""
	intro := setup_entry_by_name(&m, "intro")
	if intro != nil && gdl.catalog_entry_is_finished(intro) { initial = intro.name }
	if len(initial) == 0 {
		for &e in m.catalog.entries {
			if gdl.catalog_entry_is_finished(&e) { initial = e.name; break }
		}
	}
	if len(initial) == 0 && len(m.catalog.entries) > 0 { initial = m.catalog.entries[0].name }
	if len(initial) > 0 {
		sel_err := setup_select(&m, initial)
		_ = sel_err
	}
	return m, ""
}

setup_set_query :: proc(m: ^Setup_Model, query: string) {
	if len(m.query) > 0 { delete(m.query) }
	m.query = strings.clone(query)
}

setup_sync_named_selection :: proc(m: ^Setup_Model, key: string, on: bool) {
	for &s, i in m.selected_variants {
		if s == key {
			if on { return }
			delete(s)
			ordered_remove(&m.selected_variants, i)
			return
		}
	}
	if on { append(&m.selected_variants, strings.clone(key)) }
}

setup_toggle_variant :: proc(m: ^Setup_Model, key: string) {
	for &t in m.bool_toggles {
		if t.key == key {
			setup_set_bool_variant(m, key, !t.value)
			return
		}
	}
	for &s, i in m.selected_variants {
		if s == key {
			delete(s)
			ordered_remove(&m.selected_variants, i)
			return
		}
	}
	append(&m.selected_variants, strings.clone(key))
}

setup_set_bool_variant :: proc(m: ^Setup_Model, key: string, value: bool) -> bool {
	for &t in m.bool_toggles {
		if t.key == key {
			t.value = value
			if t.is_named { setup_sync_named_selection(m, key, value) }
			return true
		}
	}
	return false
}

setup_bool_variant :: proc(m: ^Setup_Model, key: string) -> bool {
	for &t in m.bool_toggles {
		if t.key == key { return t.value }
	}
	return false
}

setup_toggle_role :: proc(m: ^Setup_Model, index: int) {
	if index < 0 || index >= len(m.players) { return }
	p := &m.players[index]
	p.human = !p.human
	delete(p.ai)
	p.ai = strings.clone("" if p.human else "mplayer")
}

setup_selected_valid :: proc(m: ^Setup_Model) -> bool {
	if len(m.selected) == 0 || len(m.preview_error) > 0 { return false }
	if len(m.players) == 0 { return false }
	has_human := false
	for &p in m.players { if p.human { has_human = true; break } }
	if !has_human { return false }
	if m.supports_world_size {
		if m.map_width < 3 || m.map_height < 3 || m.map_circumference <= 0 { return false }
	}
	return true
}

setup_emblem_name_player :: proc(p: ^Setup_Player) -> string {
	if len(p.emblem) > 0 && p.emblem != "none" { return p.emblem }
	if len(p.color) > 0 {
		parts := strings.split(p.color, ",", context.temp_allocator)
		if len(parts) > 0 {
			first := strings.trim_space(parts[0])
			if len(first) > 0 { return first }
		}
	}
	return setup_default_emblem(p.side_id)
}

setup_library_emblem_name :: proc(e: ^Setup_Side_Library_Entry, idx: int) -> string {
	if len(e.emblem) > 0 && e.emblem != "none" { return e.emblem }
	if len(e.color) > 0 {
		parts := strings.split(e.color, ",", context.temp_allocator)
		if len(parts) > 0 {
			first := strings.trim_space(parts[0])
			if len(first) > 0 { return first }
		}
	}
	return fmt.tprintf("s%d", idx % 10 + 1)
}

setup_library_entry_used :: proc(m: ^Setup_Model, entry: ^Setup_Side_Library_Entry, idx: int) -> bool {
	en := setup_library_emblem_name(entry, idx)
	for &p in m.players {
		if p.name == entry.name { return true }
		if setup_emblem_name_player(&p) == en { return true }
	}
	return false
}

setup_add_player :: proc(m: ^Setup_Model) {
	unused := make([dynamic]int)
	defer delete(unused)
	for &e, i in m.side_library {
		if !setup_library_entry_used(m, &e, i) { append(&unused, i) }
	}
	max_id: i32 = 0
	for &p in m.players { if p.side_id > max_id { max_id = p.side_id } }
	new_id := max_id + 1
	p: Setup_Player
	if len(unused) > 0 {
		idx := int(setup_next_random(m) % u64(len(unused)))
		ei := unused[idx]
		e := &m.side_library[ei]
		p = Setup_Player{
			side_id = new_id, name = strings.clone(e.name),
			emblem = strings.clone(setup_library_emblem_name(e, ei)),
			color = strings.clone(e.color), human = false,
			ai = strings.clone("mplayer"), advantage = 1, active = true, added = true,
		}
	} else {
		name_v := fmt.tprintf("Side %d", new_id)
		emblem := setup_default_emblem(new_id)
		p = Setup_Player{
			side_id = new_id, name = strings.clone(name_v), emblem = strings.clone(emblem),
			color = strings.clone(""), human = false, ai = strings.clone("mplayer"),
			advantage = 1, active = true, added = true,
		}
	}
	append(&m.players, p)
	m.selected_player = len(m.players) - 1
}

setup_remove_selected :: proc(m: ^Setup_Model) -> bool {
	if len(m.players) <= 1 || m.selected_player < 0 || m.selected_player >= len(m.players) { return false }
	removed_human := m.players[m.selected_player].human
	setup_player_destroy(&m.players[m.selected_player])
	ordered_remove(&m.players, m.selected_player)
	if removed_human {
		has_human := false
		for &p in m.players { if p.human { has_human = true; break } }
		if !has_human && len(m.players) > 0 {
			m.players[0].human = true
			delete(m.players[0].ai); m.players[0].ai = strings.clone("")
		}
	}
	if m.selected_player >= len(m.players) { m.selected_player = len(m.players) - 1 }
	return true
}

setup_exchange_with :: proc(m: ^Setup_Model, other: int) {
	if other < 0 || other >= len(m.players) || other == m.selected_player { return }
	a := m.selected_player
	if a < 0 || a >= len(m.players) { return }
	tmp_human := m.players[a].human
	tmp_ai := m.players[a].ai
	m.players[a].human = m.players[other].human
	m.players[a].ai = m.players[other].ai
	m.players[other].human = tmp_human
	m.players[other].ai = tmp_ai
	m.selected_player = other
}

setup_exchange_selected :: proc(m: ^Setup_Model) {
	n := len(m.players)
	if n < 2 { return }
	start := m.selected_player
	for step := 1; step <= n; step += 1 {
		idx := (start + step) % n
		if idx != start && m.players[idx].active {
			setup_exchange_with(m, idx)
			return
		}
	}
}

setup_adjust_advantage :: proc(m: ^Setup_Model, delta: i32) {
	if m.selected_player < 0 || m.selected_player >= len(m.players) { return }
	p := &m.players[m.selected_player]
	p.advantage = clamp(p.advantage + delta, 1, 20)
}

setup_cycle_ai :: proc(m: ^Setup_Model) {
	if m.selected_player < 0 || m.selected_player >= len(m.players) { return }
	p := &m.players[m.selected_player]
	if p.human {
		p.human = false
		delete(p.ai)
		p.ai = strings.clone("mplayer")
	} else if p.ai == "mplayer" {
		delete(p.ai)
		p.ai = strings.clone("ai")
	} else if p.ai == "ai" {
		delete(p.ai)
		p.ai = strings.clone("")
	} else {
		p.human = true
		delete(p.ai)
		p.ai = strings.clone("")
	}
}

setup_randomize_name :: proc(m: ^Setup_Model) {
	if m.selected_player < 0 || m.selected_player >= len(m.players) { return }
	cur := m.selected_player
	unused := make([dynamic]int)
	defer delete(unused)
	for &e, i in m.side_library {
		used_elsewhere := false
		for &p, pi in m.players {
			if pi == cur { continue }
			if p.name == e.name || setup_emblem_name_player(&p) == setup_library_emblem_name(&e, i) {
				used_elsewhere = true; break
			}
		}
		if !used_elsewhere { append(&unused, i) }
	}
	if len(unused) > 0 {
		ei := unused[int(setup_next_random(m) % u64(len(unused)))]
		e := &m.side_library[ei]
		p := &m.players[cur]
		delete(p.name); p.name = strings.clone(e.name)
		if len(e.emblem) > 0 { delete(p.emblem); p.emblem = strings.clone(e.emblem) }
		if len(e.color) > 0 { delete(p.color); p.color = strings.clone(e.color) }
		return
	}
	if len(m.side_library) > 0 {
		ei := int(setup_next_random(m) % u64(len(m.side_library)))
		e := &m.side_library[ei]
		p := &m.players[cur]
		delete(p.name); p.name = strings.clone(e.name)
		if len(e.emblem) > 0 { delete(p.emblem); p.emblem = strings.clone(e.emblem) }
		if len(e.color) > 0 { delete(p.color); p.color = strings.clone(e.color) }
		return
	}
	new_id := m.players[cur].side_id
	name_v := fmt.tprintf("Side %d", len(m.players) + 1)
	p := &m.players[cur]
	delete(p.name); p.name = strings.clone(name_v)
	delete(p.emblem); p.emblem = strings.clone(setup_default_emblem(new_id))
}

setup_select_library_entry :: proc(m: ^Setup_Model, entry_idx: int) {
	if entry_idx < 0 || entry_idx >= len(m.side_library) { return }
	e := &m.side_library[entry_idx]
	en := setup_library_emblem_name(e, entry_idx)
	owner := -1
	for &p, i in m.players {
		if p.name == e.name || setup_emblem_name_player(&p) == en { owner = i; break }
	}
	if owner >= 0 {
		if owner != m.selected_player { setup_exchange_with(m, owner) }
		return
	}
	if m.selected_player < 0 || m.selected_player >= len(m.players) { return }
	p := &m.players[m.selected_player]
	delete(p.name); p.name = strings.clone(e.name)
	if len(e.emblem) > 0 { delete(p.emblem); p.emblem = strings.clone(e.emblem) }
	if len(e.color) > 0 { delete(p.color); p.color = strings.clone(e.color) }
	p.active = true
}

// Start the configured game through headless APIs.
setup_configured_runtime :: proc(m: ^Setup_Model, seed: u64) -> (engine.Runtime, string) {
	if !setup_selected_valid(m) {
		return {}, "invalid setup configuration"
	}
	overrides := make([dynamic]engine.Variant_Override)
	defer delete(overrides)
	opts := setup_runtime_options(m, &overrides, true)
	rt, err := engine.runtime_init_with_options(m.lib_root, m.selected, seed, opts, false)
	if err != "" { return rt, err }
	// Apply side identity/role/active flags. Added sides are created through
	// the historical pending-spec path so their state is fully initialized.
	for &p in m.players {
		side_id := p.side_id
		found := false
		for &s in rt.st.sides { if s.id == side_id { found = true; break } }
		if !found {
			new_id, aerr := engine.runtime_setup_add_side(&rt, p.name, p.emblem, "" if p.human else "mplayer")
			if aerr != "" { engine.runtime_destroy(&rt); return {}, aerr }
			side_id = new_id
			p.side_id = new_id
		}
		ai := "" if p.human else (p.ai if len(p.ai) > 0 else "none")
		cerr := engine.runtime_setup_configure_side(&rt, side_id, p.name, ai)
		if cerr != "" { engine.runtime_destroy(&rt); return {}, cerr }
		_ = engine.runtime_setup_side_identity(&rt, side_id, p.name, p.emblem)
		_ = engine.runtime_setup_set_side_active(&rt, side_id, p.active)
	}
	_, _ = engine.runtime_net_prepare_start(&rt)
	// Classic Tk UI leaves autofinish enabled for displayed human sides, so
	// turns with no remaining actor automatically resolve until a unit is
	// ready for orders (for example the introductory game's first infantry).
	for &p in m.players {
		if p.human {
			_ = engine.runtime_ui_set_side_autofinish(&rt, p.side_id, true)
		}
	}
	return rt, ""
}

// Decode the module preview GIF if one was resolved.
setup_preview_image :: proc(m: ^Setup_Model) -> (img: Image, err: string) {
	if len(m.preview_path) == 0 { return {}, "no preview image" }
	return gif_decode_file(m.preview_path)
}
