package gdl

import "core:fmt"
import "core:os"
import "core:strings"

// Historical game.dir module catalog and setup metadata. This is a headless
// query layer used by setup CLI/tests and the native UI; it never mutates the
// library or duplicates engine rule logic.

Catalog_Variant :: struct {
	key:           string, // owned
	label:         string, // owned
	description:   string, // owned
	kind:          string, // owned
	default_value: string, // owned
	is_named:      bool,
}

Catalog_Entry :: struct {
	name:         string, // owned
	title:        string, // owned
	blurb:        string, // owned
	version:      string, // owned
	picture_name: string, // owned
	preview_path: string, // owned, empty if no classic preview exists
	genre:        string, // owned
	group_name:   string, // owned
	group_title:  string, // owned
	base_module:  string, // owned, empty if none
	base_modules: [dynamic]string, // owned
	includes:     [dynamic]string, // owned
	variants:     [dynamic]Catalog_Variant,
	path:         string, // owned
}

Catalog :: struct {
	root:        string, // owned
	entries:     [dynamic]Catalog_Entry,
	diagnostics: [dynamic]string, // owned
}

catalog_variant_destroy :: proc(v: ^Catalog_Variant) {
	delete(v.key)
	delete(v.label)
	delete(v.description)
	delete(v.kind)
	delete(v.default_value)
	v^ = {}
}

catalog_entry_destroy :: proc(e: ^Catalog_Entry) {
	delete(e.name)
	delete(e.title)
	delete(e.blurb)
	delete(e.version)
	delete(e.picture_name)
	delete(e.preview_path)
	delete(e.genre)
	delete(e.group_name)
	delete(e.group_title)
	delete(e.base_module)
	for s in e.base_modules { if len(s) > 0 { delete(s) } }
	delete(e.base_modules)
	for s in e.includes { if len(s) > 0 { delete(s) } }
	delete(e.includes)
	for i := 0; i < len(e.variants); i += 1 { catalog_variant_destroy(&e.variants[i]) }
	delete(e.variants)
	delete(e.path)
	e^ = {}
}

catalog_destroy :: proc(c: ^Catalog) {
	delete(c.root)
	for i := 0; i < len(c.entries); i += 1 { catalog_entry_destroy(&c.entries[i]) }
	delete(c.entries)
	for i := 0; i < len(c.diagnostics); i += 1 { delete(c.diagnostics[i]) }
	delete(c.diagnostics)
	c^ = {}
}

CATALOG_GENRE_ORDER := [10]string{
	"Generic Games", "Ancient History", "European History", "American History",
	"World War II", "Empire-Building", "Fantasy", "Science Fiction",
	"Modern", "Miscellaneous",
}

catalog_legacy_genre :: proc(name: string) -> string {
	switch name {
	case "roman", "rom-civ-war", "anc-near-east", "ancient-days", "advances":
		return "Ancient History"
	case "1756", "1757", "fred", "feb-1917", "magellan", "red-october", "russian-rev", "voyages":
		return "European History"
	case "cil", "cil-rules", "gettysburg":
		return "American History"
	case "cherbourg", "cobra", "coral-sea", "coral-sea-th", "dukla", "flattop", "gazala",
		"magnuszew", "metz-1944", "midway", "normandy", "nw-europe", "omaha", "panzer",
		"pearl", "pgu", "tailhook", "ww2-38", "ww2-39", "ww2-42", "ww2-adv", "ww2-bn",
		"ww2-div-eur", "ww2-div-pac", "ww2-eur-42", "ww2-pac-41", "ww2s-42",
		"ww2s-eur-42", "ww2s-pac-41":
		return "World War II"
	case "antar-stdgame", "classic", "crater-lake", "duel", "hill", "intro", "log",
		"neurope", "old-empire", "standard", "steppes", "tank":
		return "Generic Games"
	case "civ2", "time":
		return "Empire-Building"
	case "3rd-age", "bolodd2", "cave", "cave2", "fantasy", "lord-rings", "opal",
		"opal-heroes", "opal-rules", "quest", "valhalla", "valhalla-beach", "wizard":
		return "Fantasy"
	case "battles", "conquest", "future", "galaxy", "galaxy2", "kob-maru", "mars",
		"monster", "postmodern", "space", "tokyo", "wrath-khan":
		return "Science Fiction"
	case "awls-rules", "korea-2006", "lhs":
		return "Modern"
	}
	return "Miscellaneous"
}

catalog_module_path :: proc(root, name: string) -> (path: string, ok: bool) {
	ok_name, err := validate_module_name(name)
	if !ok_name {
		delete(err)
		return "", false
	}
	p, _ := os.join_path({root, fmt.tprintf("%s.g", name)}, context.allocator)
	if os.exists(p) { return p, true }
	alt, _ := os.join_path({root, "bitrot", fmt.tprintf("%s.g", name)}, context.allocator)
	if os.exists(alt) {
		delete(p)
		return alt, true
	}
	delete(p)
	delete(alt)
	return "", false
}

catalog_parse_meta_only :: proc(path: string) -> (Module_Meta, bool) {
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil { return Module_Meta{}, false }
	defer delete(data)
	raw := string(data)
	parsed := parse_source(path, raw)
	defer parsed_source_destroy(&parsed)
	meta := module_meta_from_parsed(path, raw, parsed.exprs[:])
	return meta, true
}

catalog_copy_variant :: proc(src: Variant_Meta) -> Catalog_Variant {
	return Catalog_Variant{
		key = strings.clone(src.key),
		label = strings.clone(src.label),
		description = strings.clone(src.description),
		kind = strings.clone(src.kind),
		default_value = strings.clone(src.default_value),
		is_named = src.is_named,
	}
}

catalog_resolve_genre :: proc(key: string, metas: ^map[string]int, metas_arr: []Module_Meta, depth: int) -> string {
	if depth > 32 { return strings.clone(catalog_legacy_genre(key)) }
	if idx, ok := metas[key]; ok {
		v := &metas_arr[idx]
		trimmed := strings.trim_space(v.genre)
		if len(trimmed) > 0 {
			return strings.clone(trimmed)
		}
		base := ""
		if len(v.base_modules) > 0 { base = v.base_modules[0] } else if len(v.default_base_modules) > 0 {
			base = v.default_base_modules[0]
		}
		if len(base) > 0 {
			if _, found := metas[base]; found {
				return catalog_resolve_genre(base, metas, metas_arr, depth + 1)
			}
		}
	}
	return strings.clone(catalog_legacy_genre(key))
}

catalog_ascii_lower :: proc(s: string, buf: []u8) -> string {
	n := min(len(s), len(buf))
	for i := 0; i < n; i += 1 {
		c := s[i]
		buf[i] = c + 32 if c >= 'A' && c <= 'Z' else c
	}
	return string(buf[:n])
}

catalog_contains_ci :: proc(hay, needle: string) -> bool {
	n := len(needle)
	if n == 0 { return true }
	if len(hay) < n { return false }
	for i := 0; i + n <= len(hay); i += 1 {
		ok := true
		for j := 0; j < n; j += 1 {
			a := hay[i + j]
			b := needle[j]
			if a >= 'A' && a <= 'Z' { a += 32 }
			if b >= 'A' && b <= 'Z' { b += 32 }
			if a != b { ok = false; break }
		}
		if ok { return true }
	}
	return false
}

catalog_less_ci :: proc(a, b: string) -> bool {
	n := min(len(a), len(b))
	for i := 0; i < n; i += 1 {
		ca := a[i]; cb := b[i]
		if ca >= 'A' && ca <= 'Z' { ca += 32 }
		if cb >= 'A' && cb <= 'Z' { cb += 32 }
		if ca != cb { return ca < cb }
	}
	return len(a) < len(b)
}

catalog_resolve_preview :: proc(root: string, meta: ^Module_Meta, metas: ^map[string]int, metas_arr: []Module_Meta) -> string {
	// lib_root is usually <repo>/lib; images sits beside it. A bare "lib"
	// path has no separator, so its parent is the current directory.
	parent := ""
	if idx := strings.last_index_byte(root, '/'); idx >= 0 {
		parent = root[:idx]
	} else if idx := strings.last_index_byte(root, '\\'); idx >= 0 {
		parent = root[:idx]
	}
	images := ""
	if len(parent) > 0 && parent != "/" {
		images = fmt.tprintf("%s/images", parent)
	} else if parent == "/" {
		images = "/images"
	} else {
		images = "images"
	}
	// Build candidate names in historical priority order.
	names := make([dynamic]string)
	defer {
		for s in names { delete(s) }
		delete(names)
	}
	if len(meta.picture_name) > 0 { append(&names, strings.clone(meta.picture_name)) }
	append(&names, strings.clone(meta.name))
	for base in meta.base_modules {
		if bi, ok := metas[base]; ok {
			bm := &metas_arr[bi]
			if len(bm.picture_name) > 0 { append(&names, strings.clone(bm.picture_name)) }
			append(&names, strings.clone(bm.name))
		}
		append(&names, strings.clone(base))
	}
	for base in meta.default_base_modules {
		if bi, ok := metas[base]; ok {
			bm := &metas_arr[bi]
			if len(bm.picture_name) > 0 { append(&names, strings.clone(bm.picture_name)) }
			append(&names, strings.clone(bm.name))
		}
		append(&names, strings.clone(base))
	}
	append(&names, strings.clone("default"))
	for n in names {
		p := fmt.tprintf("%s/%s.gif", images, n)
		if os.exists(p) { return strings.clone(p) }
	}
	return ""
}

catalog_entry_matches :: proc(e: ^Catalog_Entry, query: string) -> bool {
	q := strings.trim_space(query)
	if len(q) == 0 { return true }
	return catalog_contains_ci(e.name, q) || catalog_contains_ci(e.title, q) ||
		catalog_contains_ci(e.blurb, q)
}

catalog_entry_is_finished :: proc(e: ^Catalog_Entry) -> bool {
	v := strings.trim_left_space(e.version)
	if len(v) == 0 { return false }
	return v[0] >= '1' && v[0] <= '9'
}

catalog_genre_rank :: proc(genre: string) -> int {
	for g, i in CATALOG_GENRE_ORDER {
		if g == genre { return i }
	}
	return len(CATALOG_GENRE_ORDER)
}

catalog_entry_less :: proc(a, b: ^Catalog_Entry) -> bool {
	ar := 0 if len(a.base_module) == 0 else 1
	br := 0 if len(b.base_module) == 0 else 1
	if a.group_title != b.group_title {
		if catalog_less_ci(a.group_title, b.group_title) { return true }
		if catalog_less_ci(b.group_title, a.group_title) { return false }
	}
	if ar != br { return ar < br }
	if a.title != b.title {
		if catalog_less_ci(a.title, b.title) { return true }
		if catalog_less_ci(b.title, a.title) { return false }
	}
	return a.name < b.name
}

// Build the catalog from historical lib/game.dir plus referenced base modules.
catalog_scan :: proc(lib_root: string) -> Catalog {
	cat := Catalog{root = strings.clone(lib_root)}
	dir_path := fmt.tprintf("%s/game.dir", lib_root)
	parsed := parse_file(dir_path)
	defer parsed_source_destroy(&parsed)
	for d in parsed.diagnostics {
		append(&cat.diagnostics, fmt.aprintf("%s:%d:%d: %s", d.source, d.span.line, d.span.col, d.message))
	}
	root_names := make([dynamic]string)
	defer { for s in root_names { delete(s) }; delete(root_names) }
	for e in parsed.exprs {
		items, ok := expr_list(e)
		if !ok { continue }
		for it in items {
			if s, sok := expr_string(it); sok && len(strings.trim_space(s)) > 0 {
				append(&root_names, strings.clone(strings.trim_space(s)))
			} else if s2, sok2 := expr_symbol(it); sok2 && len(s2) > 0 {
				append(&root_names, strings.clone(s2))
			}
		}
	}
	metas := make([dynamic]Module_Meta)
	meta_index := make(map[string]int)
	meta_key_owned := make(map[string]string)
	defer {
		for key, idx in meta_index {
			_ = idx
			_ = key
		}
		for k in meta_key_owned { delete(k) }
		delete(meta_key_owned)
		delete(meta_index)
		for i := 0; i < len(metas); i += 1 { module_meta_destroy(&metas[i]) }
		delete(metas)
	}
	queued := make(map[string]bool)
	defer delete(queued)
	pending := make([dynamic]string)
	defer { for s in pending { delete(s) }; delete(pending) }
	for n in root_names {
		if !queued[n] {
			queued[n] = true
			append(&pending, strings.clone(n))
		}
	}
	for len(pending) > 0 {
		name := pending[0]
		ordered_remove(&pending, 0)
		path, ok := catalog_module_path(lib_root, name)
		if !ok {
			append(&cat.diagnostics, fmt.aprintf("%s: module file not found", name))
			delete(name)
			continue
		}
		meta, mok := catalog_parse_meta_only(path)
		delete(path)
		if !mok {
			append(&cat.diagnostics, fmt.aprintf("%s: cannot parse module metadata", name))
			delete(name)
			continue
		}
		// Key entries by requested name to match historical game.dir lookup;
		// base modules discovered from metadata are keyed by their own names.
		key := strings.clone(name)
		if old, has := meta_index[key]; has {
			// Duplicate listing: replace existing metadata payload.
			module_meta_destroy(&metas[old])
			metas[old] = meta
		} else {
			meta_index[key] = len(metas)
			meta_key_owned[key] = key
			append(&metas, meta)
		}
		for base in metas[meta_index[key]].base_modules {
			if !queued[base] {
				queued[base] = true
				append(&pending, strings.clone(base))
			}
		}
		for base in metas[meta_index[key]].default_base_modules {
			if !queued[base] {
				queued[base] = true
				append(&pending, strings.clone(base))
			}
		}
		delete(name)
	}
	// Deterministic sorted keys.
	keys := make([dynamic]string)
	defer delete(keys)
	for k in meta_index { append(&keys, k) }
	for i := 1; i < len(keys); i += 1 {
		j := i
		for j > 0 && keys[j] < keys[j - 1] { keys[j], keys[j - 1] = keys[j - 1], keys[j]; j -= 1 }
	}
	for key in keys {
		idx := meta_index[key]
		meta := &metas[idx]
		base := ""
		if len(meta.base_modules) > 0 { base = meta.base_modules[0] }
		group_name := base if len(base) > 0 else meta.name
		group_title := meta.title
		if len(base) > 0 {
			if bi, bok := meta_index[base]; bok {
				bm := &metas[bi]
				group_title = bm.title if len(bm.title) > 0 else bm.name
			}
		}
		if len(group_title) == 0 { group_title = meta.name }
		title := meta.title if len(meta.title) > 0 else meta.name
		e := Catalog_Entry{
			name = strings.clone(key),
			title = strings.clone(title),
			blurb = strings.clone(meta.blurb),
			version = strings.clone(meta.version),
			picture_name = strings.clone(meta.picture_name),
			preview_path = catalog_resolve_preview(lib_root, meta, &meta_index, metas[:]),
			genre = catalog_resolve_genre(key, &meta_index, metas[:], 0),
			group_name = strings.clone(group_name),
			group_title = strings.clone(group_title),
			base_module = strings.clone(base),
			base_modules = make([dynamic]string),
			includes = make([dynamic]string),
			variants = make([dynamic]Catalog_Variant),
			path = strings.clone(meta.path),
		}
		for b in meta.base_modules { append(&e.base_modules, strings.clone(b)) }
		for inc in meta.includes { append(&e.includes, strings.clone(inc)) }
		for v in meta.variants { append(&e.variants, catalog_copy_variant(v)) }
		append(&cat.entries, e)
	}
	for i := 1; i < len(cat.entries); i += 1 {
		j := i
		for j > 0 && catalog_entry_less(&cat.entries[j], &cat.entries[j - 1]) {
			cat.entries[j], cat.entries[j - 1] = cat.entries[j - 1], cat.entries[j]
			j -= 1
		}
	}
	return cat
}

catalog_find :: proc(c: ^Catalog, name: string) -> ^Catalog_Entry {
	for &e in c.entries {
		if e.name == name { return &e }
	}
	// Also match path stem like historical UI.
	for &e in c.entries {
		if os.stem(e.path) == name { return &e }
	}
	return nil
}

// Collect ordered genre categories present in the catalog. Returned strings
// are owned by caller (free each with delete and delete slice).
// Ordered genre groups for setup/UI queries, mirroring the ferrugo catalog:
// genres are the organizational layer, and entries within each genre keep the
// historical base-module -> submodule ordering (base entry before children).
Catalog_Group :: struct {
	genre:   string, // owned
	entries: [dynamic]int, // indices into Catalog.entries
}

Catalog_Grouping :: struct {
	groups: [dynamic]Catalog_Group,
}

catalog_grouping_destroy :: proc(g: ^Catalog_Grouping) {
	for &group in g.groups {
		delete(group.genre)
		delete(group.entries)
	}
	delete(g.groups)
	g^ = {}
}

catalog_grouped_search :: proc(
	c: ^Catalog,
	query: string,
	include_unfinished: bool,
	category: string,
) -> Catalog_Grouping {
	out := Catalog_Grouping{}
	present := make(map[string]bool)
	defer delete(present)
	for &e in c.entries {
		if !include_unfinished && !catalog_entry_is_finished(&e) { continue }
		if len(category) > 0 && category != "All" && e.genre != category { continue }
		if !catalog_entry_matches(&e, query) { continue }
		present[e.genre] = true
	}
	ordered := make([dynamic]string)
	defer delete(ordered)
	for g in CATALOG_GENRE_ORDER {
		if present[g] { append(&ordered, g) }
	}
	extras := make([dynamic]string)
	defer delete(extras)
	for g in present {
		found := false
		for kg in CATALOG_GENRE_ORDER { if kg == g { found = true; break } }
		if !found { append(&extras, g) }
	}
	for i := 1; i < len(extras); i += 1 {
		j := i
		for j > 0 && extras[j] < extras[j - 1] {
			extras[j], extras[j - 1] = extras[j - 1], extras[j]
			j -= 1
		}
	}
	for g in extras { append(&ordered, g) }
	group_index := make(map[string]int)
	defer delete(group_index)
	for g in ordered {
		group_index[g] = len(out.groups)
		append(&out.groups, Catalog_Group{genre = strings.clone(g)})
	}
	for &e, i in c.entries {
		if !include_unfinished && !catalog_entry_is_finished(&e) { continue }
		if len(category) > 0 && category != "All" && e.genre != category { continue }
		if !catalog_entry_matches(&e, query) { continue }
		if gi, ok := group_index[e.genre]; ok {
			append(&out.groups[gi].entries, i)
		}
	}
	for &group in out.groups {
		for i := 1; i < len(group.entries); i += 1 {
			j := i
			for j > 0 && catalog_entry_less(&c.entries[group.entries[j]], &c.entries[group.entries[j - 1]]) {
				group.entries[j], group.entries[j - 1] = group.entries[j - 1], group.entries[j]
				j -= 1
			}
		}
	}
	return out
}

catalog_genres :: proc(c: ^Catalog, include_unfinished, finished_only: bool) -> []string {
	_ = finished_only
	present := make(map[string]bool)
	defer delete(present)
	for &e in c.entries {
		if !include_unfinished && !catalog_entry_is_finished(&e) { continue }
		present[e.genre] = true
	}
	out := make([dynamic]string)
	for g in CATALOG_GENRE_ORDER {
		if present[g] { append(&out, strings.clone(g)) }
	}
	// Extra genres sorted alphabetically.
	extras := make([dynamic]string)
	defer delete(extras)
	for g in present {
		found := false
		for kg in CATALOG_GENRE_ORDER { if kg == g { found = true; break } }
		if !found { append(&extras, g) }
	}
	for i := 1; i < len(extras); i += 1 {
		j := i
		for j > 0 && extras[j] < extras[j - 1] { extras[j], extras[j - 1] = extras[j - 1], extras[j]; j -= 1 }
	}
	for g in extras { append(&out, strings.clone(g)) }
	return out[:]
}

catalog_genres_destroy :: proc(gs: []string) {
	for g in gs { delete(g) }
	delete(gs)
}
