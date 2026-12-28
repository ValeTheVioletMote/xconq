package gdl

import "core:fmt"
import "core:os"
import "core:strings"

// Historical module resolution and metadata extraction. Module names are
// validated before joining to a library root; base-module/default-base-module
// and include dependencies are loaded deterministically with cycle detection.
// Optional includes inside variants are tolerated when missing.

Variant_Meta :: struct {
	key:           string, // owned
	label:         string, // owned
	description:   string, // owned
	kind:          string, // owned
	default_value: string, // owned
	is_named:      bool,
}

Module_Meta :: struct {
	name:                   string, // owned
	title:                  string, // owned
	blurb:                  string, // owned
	version:                string, // owned
	picture_name:           string, // owned
	genre:                  string, // owned
	base_modules:           [dynamic]string,
	default_base_modules:   [dynamic]string,
	includes:               [dynamic]string,
	variant_includes:       [dynamic]string,
	variants:               [dynamic]Variant_Meta,
	path:                   string, // owned
}

Resolved_Module :: struct {
	meta:  Module_Meta,
	exprs: [dynamic]Expr,
}

Resolution :: struct {
	modules:     [dynamic]Resolved_Module,
	diagnostics: [dynamic]Diagnostic,
}

make_diagnostic :: proc(source: string, span: Span, message: string) -> Diagnostic {
	return Diagnostic{
		source = strings.clone(source),
		span = span,
		message = strings.clone(message),
	}
}

make_diagnosticf :: proc(source: string, span: Span, format: string, args: ..any) -> Diagnostic {
	msg := fmt.aprintf(format, ..args)
	defer delete(msg)
	return make_diagnostic(source, span, msg)
}

variant_meta_destroy :: proc(v: ^Variant_Meta) {
	delete(v.key)
	delete(v.label)
	delete(v.description)
	delete(v.kind)
	delete(v.default_value)
	v^ = {}
}

string_array_destroy :: proc(a: ^[dynamic]string) {
	for s in a^ {
		if len(s) > 0 {
			delete(s)
		}
	}
	delete(a^)
	a^ = nil
}

module_meta_destroy :: proc(m: ^Module_Meta) {
	owned_string_destroy(&m.name)
	owned_string_destroy(&m.title)
	owned_string_destroy(&m.blurb)
	owned_string_destroy(&m.version)
	owned_string_destroy(&m.picture_name)
	owned_string_destroy(&m.genre)
	owned_string_destroy(&m.path)
	string_array_destroy(&m.base_modules)
	string_array_destroy(&m.default_base_modules)
	string_array_destroy(&m.includes)
	string_array_destroy(&m.variant_includes)
	for i := 0; i < len(m.variants); i += 1 {
		variant_meta_destroy(&m.variants[i])
	}
	delete(m.variants)
	m^ = {}
}

resolved_module_destroy :: proc(m: ^Resolved_Module) {
	module_meta_destroy(&m.meta)
	for i := 0; i < len(m.exprs); i += 1 {
		expr_destroy(&m.exprs[i])
	}
	delete(m.exprs)
	m.exprs = nil
}

resolution_destroy :: proc(r: ^Resolution) {
	for i := 0; i < len(r.modules); i += 1 {
		resolved_module_destroy(&r.modules[i])
	}
	delete(r.modules)
	for i := 0; i < len(r.diagnostics); i += 1 {
		diagnostic_destroy(&r.diagnostics[i])
	}
	delete(r.diagnostics)
	r^ = {}
}

ci_equal :: proc(a, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		ca := a[i] if a[i] < 'A' || a[i] > 'Z' else a[i] + ('a' - 'A')
		cb := b[i] if b[i] < 'A' || b[i] > 'Z' else b[i] + ('a' - 'A')
		if ca != cb {
			return false
		}
	}
	return true
}

// Validate a module-relative GDL name before joining it to a library root.
validate_module_name :: proc(name: string) -> (ok: bool, err_msg: string) {
	if len(name) == 0 {
		return false, fmt.aprintf("empty module name")
	}
	if strings.has_prefix(name, "/") || strings.index_byte(name, '\\') >= 0 {
		return false, fmt.aprintf("module path must be relative: %s", name)
	}
	parts := 0
	start := 0
	for i := 0; i <= len(name); i += 1 {
		if i == len(name) || name[i] == '/' {
			part := name[start:i]
			if len(part) == 0 || part == "." || part == ".." {
				return false, fmt.aprintf("invalid module path component: %s", name)
			}
			for j := 0; j < len(part); j += 1 {
				c := part[j]
				if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
				     (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') {
					return false, fmt.aprintf("invalid character in module name: %s", name)
				}
			}
			parts += 1
			start = i + 1
		}
	}
	if parts == 0 {
		return false, fmt.aprintf("invalid module name: %s", name)
	}
	return true, ""
}

genre_comment_directive :: proc(raw_text: string) -> string {
	it := raw_text
	for raw in strings.split_lines_iterator(&it) {
		trimmed := strings.trim_left_space(raw)
		comment := ""
		if strings.has_prefix(trimmed, ";;") {
			comment = trimmed[2:]
		} else if strings.has_prefix(trimmed, ";") {
			comment = trimmed[1:]
		} else {
			continue
		}
		comment = strings.trim_left_space(comment)
		if !strings.has_prefix(comment, "@") {
			continue
		}
		rest := comment[1:]
		ws := -1
		for i := 0; i < len(rest); i += 1 {
			if rest[i] == ' ' || rest[i] == '\t' || rest[i] == '\r' || rest[i] == '\n' {
				ws = i
				break
			}
		}
		tag := rest[:ws] if ws >= 0 else rest
		if !ci_equal(tag, "genre") {
			continue
		}
		value := strings.trim_space(rest[ws + 1:] if ws >= 0 else "")
		if len(value) == 0 {
			continue
		}
		if len(value) >= 2 && ((value[0] == '"' && value[len(value) - 1] == '"') ||
		                       (value[0] == '\'' && value[len(value) - 1] == '\'')) {
			value = value[1 : len(value) - 1]
		}
		if len(value) > 0 {
			return strings.clone(value)
		}
	}
	return ""
}

variant_display_name :: proc(key: string) -> string {
	switch key {
	case "world-seen": return strings.clone("World Seen")
	case "see-all": return strings.clone("See All")
	case "sequential": return strings.clone("Sequential Play")
	case "people": return strings.clone("People")
	case "economy": return strings.clone("Economy")
	case "supply": return strings.clone("Supply System")
	case "world-size": return strings.clone("World Size")
	case "real-time": return strings.clone("Real Time")
	case "day-night": return strings.clone("Day/Night")
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	start := true
	for c in transmute([]byte)key {
		if c == '-' || c == '_' {
			start = true
			continue
		}
		if start {
			if c >= 'a' && c <= 'z' {
				strings.write_byte(&b, c - 32)
			} else {
				strings.write_byte(&b, c)
			}
			start = false
		} else {
			strings.write_byte(&b, c)
		}
	}
	return strings.clone(strings.to_string(b))
}

variant_help :: proc(key: string) -> string {
	switch key {
	case "world-seen": return strings.clone("If set, world's terrain will be seen at start of game.")
	case "see-all": return strings.clone("If set, everything in the game is seen all the time.")
	case "sequential": return strings.clone("If set, each side moves one at a time.")
	case "people": return strings.clone("If set, cities have populations and can grow in size.")
	case "economy": return strings.clone("If set, economy code is enabled.")
	case "supply": return strings.clone("If set, supply system code is enabled.")
	}
	return ""
}

find_game_module :: proc(exprs: []Expr) -> (int, bool) {
	for e, i in exprs {
		if head, ok := expr_head_symbol(e); ok && head == "game-module" {
			return i, true
		}
	}
	return -1, false
}

collect_includes :: proc(e: Expr, out: ^[dynamic]string) {
	items, is_list := expr_list(e)
	if !is_list {
		return
	}
	if len(items) > 0 {
		if head, ok := expr_symbol(items[0]); ok && head == "include" && len(items) > 1 {
			if name, nok := expr_symbol_or_string(items[1]); nok {
				append(out, strings.clone(name))
			}
		}
	}
	for it in items {
		collect_includes(it, out)
	}
}

collect_variant_includes :: proc(e: Expr, inside_variants: bool, out: ^[dynamic]string) {
	items, is_list := expr_list(e)
	if !is_list {
		return
	}
	head := ""
	if len(items) > 0 {
		h, hok := expr_symbol(items[0])
		if hok {
			head = h
		}
	}
	is_variants := head == "variants" || head == "original-variants"
	if inside_variants && head == "include" && len(items) > 1 {
		if name, nok := expr_symbol_or_string(items[1]); nok {
			append(out, strings.clone(name))
		}
	}
	for it in items {
		collect_variant_includes(it, inside_variants || is_variants, out)
	}
}

parse_variant_metas :: proc(variants_list: []Expr, out: ^[dynamic]Variant_Meta) {
	for v in variants_list[1:] {
		vitems, is_list := expr_list(v)
		if !is_list || len(vitems) == 0 {
			continue
		}
		// Historical syntax: ("Display Label" key [help] [default] cases...)
		// or (system-key [help] [default] cases...).  A list value is a
		// default only for world-size/real-time; otherwise lists are cases.
		if label, is_string := expr_string(vitems[0]); is_string {
			if len(vitems) < 2 {
				continue
			}
			key, kok := expr_symbol_or_string(vitems[1])
			if !kok {
				continue
			}
			desc := ""
			idx := 2
			if idx < len(vitems) {
				if d, dok := expr_string(vitems[idx]); dok {
					desc = strings.clone(d)
					idx += 1
				}
			}
			if len(desc) == 0 {
				delete(desc)
				desc = variant_help(key)
			}
			default_value := ""
			if idx < len(vitems) {
				_, is_cons := expr_list(vitems[idx])
				if !is_cons || key == "world-size" || key == "real-time" {
					default_value = format_expr(vitems[idx])
					idx += 1
				}
			}
			if len(default_value) == 0 && key != "world-size" && key != "real-time" {
				default_value = strings.clone("false")
			}
			append(out, Variant_Meta{
				key = strings.clone(key),
				label = strings.clone(label),
				description = desc,
				kind = strings.clone(key),
				default_value = default_value,
				is_named = true,
			})
		} else if kind, is_symbol := expr_symbol(vitems[0]); is_symbol {
			desc := ""
			idx := 1
			if idx < len(vitems) {
				if d, dok := expr_string(vitems[idx]); dok {
					desc = strings.clone(d)
					idx += 1
				}
			}
			if len(desc) == 0 {
				delete(desc)
				desc = variant_help(kind)
			}
			default_value := ""
			if idx < len(vitems) {
				_, is_cons := expr_list(vitems[idx])
				if !is_cons || kind == "world-size" || kind == "real-time" {
					default_value = format_expr(vitems[idx])
					idx += 1
				}
			}
			if len(default_value) == 0 && kind != "world-size" && kind != "real-time" {
				default_value = strings.clone("false")
			}
			append(out, Variant_Meta{
				key = strings.clone(kind),
				label = variant_display_name(kind),
				description = desc,
				kind = strings.clone(kind),
				default_value = default_value,
				is_named = false,
			})
		}
	}
}

module_meta_from_parsed :: proc(path, raw_text: string, exprs: []Expr) -> Module_Meta {
	name := os.stem(path)
	if name == "" {
		name = "anonymous"
	}
	meta := Module_Meta{
		name = strings.clone(name),
		title = "",
		blurb = "",
		version = "",
		picture_name = "",
		genre = "",
		path = strings.clone(path),
	}
	gm_index, has_gm := find_game_module(exprs)
	if !has_gm {
		return meta
	}
	gm_items, _ := expr_list(exprs[gm_index])
	if len(gm_items) > 1 {
		if n, nok := expr_symbol_or_string(gm_items[1]); nok && len(n) > 0 {
			owned_string_replace(&meta.name, n)
		}
	}
	for pi := 2; pi < len(gm_items); pi += 1 {
		prop_items, is_list := expr_list(gm_items[pi])
		if !is_list || len(prop_items) == 0 {
			continue
		}
		key, kok := expr_symbol(prop_items[0])
		if !kok {
			continue
		}
		switch key {
		case "title":
			if len(prop_items) > 1 {
				if s, sok := expr_string(prop_items[1]); sok {
					owned_string_replace(&meta.title, s)
				}
			}
		case "blurb":
			if len(prop_items) > 1 {
				if s, sok := expr_string(prop_items[1]); sok {
					owned_string_replace(&meta.blurb, s)
				}
			}
		case "version":
			if len(prop_items) > 1 {
				if s, sok := expr_symbol_or_string(prop_items[1]); sok {
					owned_string_replace(&meta.version, s)
				}
			}
		case "picture-name":
			if len(prop_items) > 1 {
				if s, sok := expr_symbol_or_string(prop_items[1]); sok {
					owned_string_replace(&meta.picture_name, s)
				}
			}
		case "genre":
			if len(prop_items) > 1 {
				if s, sok := expr_symbol_or_string(prop_items[1]); sok {
					owned_string_replace(&meta.genre, s)
				}
			}
		case "base-module":
			if len(prop_items) > 1 {
				if s, sok := expr_symbol_or_string(prop_items[1]); sok {
					append(&meta.base_modules, strings.clone(s))
				}
			}
		case "default-base-module":
			if len(prop_items) > 1 {
				if s, sok := expr_symbol_or_string(prop_items[1]); sok {
					append(&meta.default_base_modules, strings.clone(s))
				}
			}
		case "variants":
			parse_variant_metas(prop_items, &meta.variants)
		}
	}
	for e in exprs {
		collect_includes(e, &meta.includes)
		collect_variant_includes(e, false, &meta.variant_includes)
	}
	if len(meta.genre) == 0 {
		meta.genre = genre_comment_directive(raw_text)
	}
	return meta
}

has_unit_type_form :: proc(exprs: []Expr) -> bool {
	for e in exprs {
		if head, ok := expr_head_symbol(e); ok && head == "unit-type" {
			return true
		}
	}
	return false
}

Resolver :: struct {
	lib_root:        string,
	loaded_paths:    [dynamic]string,
	stack:           [dynamic]string,
	modules:         [dynamic]Resolved_Module,
	diagnostics:     [dynamic]Diagnostic,
	unit_types_seen: bool,
}

resolver_has_loaded :: proc(r: ^Resolver, path: string) -> bool {
	for p in r.loaded_paths {
		if p == path {
			return true
		}
	}
	return false
}

resolver_in_stack :: proc(r: ^Resolver, path: string) -> bool {
	for p in r.stack {
		if p == path {
			return true
		}
	}
	return false
}

string_in_slice :: proc(haystack: []string, needle: string) -> bool {
	for s in haystack {
		if s == needle {
			return true
		}
	}
	return false
}

path_is_within :: proc(root, path: string) -> bool {
	if path == root {
		return true
	}
	if !strings.has_prefix(path, root) {
		return false
	}
	if len(root) > 0 && (root[len(root) - 1] == '/' || root[len(root) - 1] == '\\') {
		return true
	}
	return len(path) > len(root) && (path[len(root)] == '/' || path[len(root)] == '\\')
}

resolve_impl :: proc(r: ^Resolver, name: string, direct_path: string, has_direct: bool) -> bool {
	path := ""
	if has_direct {
		path = strings.clone(direct_path)
	} else {
		ok, err_msg := validate_module_name(name)
		if !ok {
			append(&r.diagnostics, make_diagnostic(r.lib_root, {}, err_msg))
			delete(err_msg)
			return false
		}
		base_name := name
		base_owned := false
		if os.ext(base_name) == "" {
			base_name = fmt.aprintf("%s.g", name)
			base_owned = true
		}
		path, _ = os.join_path({r.lib_root, base_name}, context.allocator)
		if !os.exists(path) {
			fallback, _ := os.join_path({r.lib_root, "bitrot", base_name}, context.allocator)
			if os.exists(fallback) {
				delete(path)
				path = fallback
			} else {
				delete(fallback)
			}
		}
		if base_owned {
			delete(base_name)
		}
	}
	abs, aerr := os.get_absolute_path(path, context.allocator)
	if aerr != nil || !os.exists(path) {
		msg := fmt.aprintf("module not found: %s", name)
		append(&r.diagnostics, make_diagnostic(path, {}, msg))
		delete(msg)
		delete(path)
		if aerr == nil { delete(abs) }
		return false
	}
	clean, cerr := os.clean_path(abs, context.allocator)
	if cerr != nil {
		clean = strings.clone(abs)
	}
	delete(abs)
	delete(path)

	if !has_direct {
		if !path_is_within(r.lib_root, clean) {
			msg := fmt.aprintf("module escapes library root: %s", name)
			append(&r.diagnostics, make_diagnostic(clean, {}, msg))
			delete(msg)
			delete(clean)
			return false
		}
	}

	if resolver_has_loaded(r, clean) {
		delete(clean)
		return true
	}
	if resolver_in_stack(r, clean) {
		msg := fmt.aprintf("cyclic module dependency involving: %s", name)
		append(&r.diagnostics, make_diagnostic(clean, {}, msg))
		delete(msg)
		delete(clean)
		return false
	}

	parsed := parse_file(clean)
	// Move parse diagnostics into the resolution.
	for i := 0; i < len(parsed.diagnostics); i += 1 {
		append(&r.diagnostics, parsed.diagnostics[i])
	}
	delete(parsed.diagnostics)
	parsed.diagnostics = nil
	meta := module_meta_from_parsed(clean, parsed.raw_text, parsed.exprs[:])
	delete(parsed.label)
	delete(parsed.raw_text)
	// Take ownership of parsed exprs.
	exprs := parsed.exprs
	parsed.exprs = nil

	append(&r.stack, strings.clone(clean))

	has_types_now := r.unit_types_seen || has_unit_type_form(exprs[:])
	deps := make([dynamic]string)
	defer string_array_destroy(&deps)
	for b in meta.base_modules {
		append(&deps, strings.clone(b))
	}
	if !has_types_now {
		for b in meta.default_base_modules {
			append(&deps, strings.clone(b))
		}
	}
	for inc in meta.includes {
		append(&deps, strings.clone(inc))
	}

	for dep in deps {
		optional := string_in_slice(meta.variant_includes[:], dep)
		before := len(r.diagnostics)
		if !resolve_impl(r, dep, "", false) && optional {
			for i := before; i < len(r.diagnostics); i += 1 {
				diagnostic_destroy(&r.diagnostics[i])
			}
			resize(&r.diagnostics, before)
		}
	}

	if has_unit_type_form(exprs[:]) {
		r.unit_types_seen = true
	}
	append(&r.modules, Resolved_Module{meta = meta, exprs = exprs})
	append(&r.loaded_paths, strings.clone(clean))
	// Pop stack.
	pop_key := pop(&r.stack)
	delete(pop_key)
	delete(clean)
	return true
}

resolve_entry :: proc(lib_root: string, name: string, direct_path: string, has_direct: bool) -> Resolution {
	abs_root, rerr := os.get_absolute_path(lib_root, context.allocator)
	clean_root := abs_root
	if rerr == nil {
		if c, cerr := os.clean_path(abs_root, context.allocator); cerr == nil {
			delete(abs_root)
			clean_root = c
		} else {
			clean_root = abs_root
		}
	}
	r := Resolver{lib_root = strings.clone(clean_root)}
	if rerr == nil {
		delete(clean_root)
	}
	if !resolve_impl(&r, name, direct_path, has_direct) {
		// Diagnostics were already recorded where applicable.
	}
	for p in r.loaded_paths {
		delete(p)
	}
	delete(r.loaded_paths)
	for s in r.stack {
		delete(s)
	}
	delete(r.stack)
	delete(r.lib_root)
	return Resolution{modules = r.modules, diagnostics = r.diagnostics}
}

resolve_library_module :: proc(lib_root, name: string) -> Resolution {
	return resolve_entry(lib_root, name, "", false)
}

resolve_module_file :: proc(lib_root, path: string) -> Resolution {
	return resolve_entry(lib_root, path, path, true)
}
