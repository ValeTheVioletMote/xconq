package gdl

import "core:fmt"
import "core:strings"

// Typed structural GDL model built from resolved modules. Declarations,
// property overrides, aliases, tables, globals, and placement/init forms are
// retained in stable source order; no pointer webs or duplicate side-channel
// state are introduced.

Type_Kind :: enum {
	Terrain,
	Unit,
	Material,
	Advance,
}

Type_Property :: struct {
	name:   string, // owned
	values: [dynamic]Expr,
}

Type_Decl :: struct {
	kind:        Type_Kind,
	name:        string, // owned
	subtype:     string, // owned
	subtype_x:   string, // owned
	has_subtype: bool,
	has_subtype_x: bool,
	properties:  [dynamic]Type_Property,
}

Table_Decl :: struct {
	name: string, // owned
	expr: Expr,
}

Global_Decl :: struct {
	key:   string, // owned ("set:name" / "add:name")
	forms: [dynamic]Expr,
}

Alias_Decl :: struct {
	name:    string, // owned
	members: [dynamic]string,
}

Game_Model :: struct {
	module:      string, // owned
	title:       string, // owned
	blurb:       string, // owned
	version:     string, // owned
	genre:       string, // owned
	types:       [dynamic]Type_Decl,
	tables:      [dynamic]Table_Decl,
	globals:     [dynamic]Global_Decl,
	aliases:     [dynamic]Alias_Decl,
	worlds:      [dynamic]Expr,
	areas:       [dynamic]Expr,
	sides:       [dynamic]Expr,
	units:       [dynamic]Expr,
	scorekeepers: [dynamic]Expr,
	other_forms: [dynamic]Expr,
	diagnostics: [dynamic]Diagnostic,
}

type_property_destroy :: proc(p: ^Type_Property) {
	owned_string_destroy(&p.name)
	for i := 0; i < len(p.values); i += 1 {
		expr_destroy(&p.values[i])
	}
	delete(p.values)
	p^ = {}
}

type_decl_destroy :: proc(t: ^Type_Decl) {
	owned_string_destroy(&t.name)
	owned_string_destroy(&t.subtype)
	owned_string_destroy(&t.subtype_x)
	for i := 0; i < len(t.properties); i += 1 {
		type_property_destroy(&t.properties[i])
	}
	delete(t.properties)
	t^ = {}
}

table_decl_destroy :: proc(t: ^Table_Decl) {
	owned_string_destroy(&t.name)
	expr_destroy(&t.expr)
	t^ = {}
}

global_decl_destroy :: proc(g: ^Global_Decl) {
	owned_string_destroy(&g.key)
	for i := 0; i < len(g.forms); i += 1 {
		expr_destroy(&g.forms[i])
	}
	delete(g.forms)
	g^ = {}
}

alias_decl_destroy :: proc(a: ^Alias_Decl) {
	owned_string_destroy(&a.name)
	for s in a.members {
		if len(s) > 0 { delete(s) }
	}
	delete(a.members)
	a^ = {}
}

model_destroy :: proc(m: ^Game_Model) {
	owned_string_destroy(&m.module)
	owned_string_destroy(&m.title)
	owned_string_destroy(&m.blurb)
	owned_string_destroy(&m.version)
	owned_string_destroy(&m.genre)
	for i := 0; i < len(m.types); i += 1 {
		type_decl_destroy(&m.types[i])
	}
	delete(m.types)
	for i := 0; i < len(m.tables); i += 1 {
		table_decl_destroy(&m.tables[i])
	}
	delete(m.tables)
	for i := 0; i < len(m.globals); i += 1 {
		global_decl_destroy(&m.globals[i])
	}
	delete(m.globals)
	for i := 0; i < len(m.aliases); i += 1 {
		alias_decl_destroy(&m.aliases[i])
	}
	delete(m.aliases)
	for i := 0; i < len(m.worlds); i += 1 { expr_destroy(&m.worlds[i]) }
	delete(m.worlds)
	for i := 0; i < len(m.areas); i += 1 { expr_destroy(&m.areas[i]) }
	delete(m.areas)
	for i := 0; i < len(m.sides); i += 1 { expr_destroy(&m.sides[i]) }
	delete(m.sides)
	for i := 0; i < len(m.units); i += 1 { expr_destroy(&m.units[i]) }
	delete(m.units)
	for i := 0; i < len(m.scorekeepers); i += 1 { expr_destroy(&m.scorekeepers[i]) }
	delete(m.scorekeepers)
	for i := 0; i < len(m.other_forms); i += 1 { expr_destroy(&m.other_forms[i]) }
	delete(m.other_forms)
	for i := 0; i < len(m.diagnostics); i += 1 {
		diagnostic_destroy(&m.diagnostics[i])
	}
	delete(m.diagnostics)
	m^ = {}
}

model_find_type_index :: proc(m: ^Game_Model, name: string) -> int {
	for t, i in m.types {
		if t.name == name {
			return i
		}
	}
	return -1
}

model_get_type :: proc(m: ^Game_Model, name: string) -> ^Type_Decl {
	i := model_find_type_index(m, name)
	if i < 0 {
		return nil
	}
	return &m.types[i]
}

type_find_property_index :: proc(t: ^Type_Decl, name: string) -> int {
	for p, i in t.properties {
		if p.name == name {
			return i
		}
	}
	return -1
}

type_get_property :: proc(t: ^Type_Decl, name: string) -> ^Type_Property {
	i := type_find_property_index(t, name)
	if i < 0 {
		return nil
	}
	return &t.properties[i]
}

type_append_property :: proc(t: ^Type_Decl, name: string, value: Expr) {
	i := type_find_property_index(t, name)
	if i >= 0 {
		append(&t.properties[i].values, value)
		return
	}
	values := make([dynamic]Expr)
	append(&values, value)
	append(&t.properties, Type_Property{name = strings.clone(name), values = values})
}

model_find_table_index :: proc(m: ^Game_Model, name: string) -> int {
	for t, i in m.tables {
		if t.name == name {
			return i
		}
	}
	return -1
}

model_get_table :: proc(m: ^Game_Model, name: string) -> ^Table_Decl {
	i := model_find_table_index(m, name)
	if i < 0 {
		return nil
	}
	return &m.tables[i]
}

model_find_global_index :: proc(m: ^Game_Model, key: string) -> int {
	for g, i in m.globals {
		if g.key == key {
			return i
		}
	}
	return -1
}

model_find_alias_index :: proc(m: ^Game_Model, name: string) -> int {
	for a, i in m.aliases {
		if a.name == name {
			return i
		}
	}
	return -1
}

model_get_alias :: proc(m: ^Game_Model, name: string) -> ^Alias_Decl {
	i := model_find_alias_index(m, name)
	if i < 0 {
		return nil
	}
	return &m.aliases[i]
}

collect_expr_symbols :: proc(e: Expr, out: ^[dynamic]string) {
	if e.kind == .Atom {
		if e.atom.kind == .Symbol || e.atom.kind == .String {
			append(out, strings.clone(e.atom.text))
		}
		return
	}
	items := e.items[:]
	start := 0
	if len(items) > 0 {
		if h, ok := expr_symbol(items[0]); ok && h == "list" {
			start = 1
		}
	}
	for i := start; i < len(items); i += 1 {
		collect_expr_symbols(items[i], out)
	}
}

eval_truth :: proc(e: Expr) -> bool {
	if e.kind == .Atom {
		if e.atom.kind == .Number || e.atom.kind == .Fixed {
			return e.atom.number != 0
		}
		if e.atom.kind == .Symbol {
			return e.atom.text == "true" || e.atom.text == "yes" || e.atom.text == "t"
		}
		return false
	}
	items := e.items[:]
	if len(items) == 0 {
		return false
	}
	head, hok := expr_symbol(items[0])
	if !hok {
		return false
	}
	if head == "not" {
		return !(eval_truth(items[1]) if len(items) > 1 else false)
	}
	if head == "and" {
		for i := 1; i < len(items); i += 1 {
			if !eval_truth(items[i]) {
				return false
			}
		}
		return true
	}
	if head == "or" {
		for i := 1; i < len(items); i += 1 {
			if eval_truth(items[i]) {
				return true
			}
		}
		return false
	}
	return false
}

form_label :: proc(e: Expr) -> (string, bool) {
	items, is_list := expr_list(e)
	if !is_list || len(items) < 3 {
		return "", false
	}
	return expr_symbol_or_string(items[2])
}

Cond_Frame :: struct {
	label_has:     bool,
	label:         string,
	parent_active: bool,
	active:        bool,
	taken:         bool,
	in_else:       bool,
}

slice_contains :: proc(haystack: []string, needle: string) -> bool {
	for s in haystack {
		if s == needle {
			return true
		}
	}
	return false
}

expand_module :: proc(
	module: ^Resolved_Module,
	selected_variants: []string,
	out: ^[dynamic]Expr,
	diagnostics: ^[dynamic]Diagnostic,
) {
	stack := make([dynamic]Cond_Frame)
	defer delete(stack)
	variant_forms := make([dynamic]Expr)
	defer delete(variant_forms)
	diag_before := len(diagnostics^)

	for expr in module.exprs {
		items, is_list := expr_list(expr)
		head := ""
		if is_list && len(items) > 0 {
			if h, ok := expr_symbol(items[0]); ok {
				head = h
			}
		}
		if head == "if" {
			parent_active := true
			if len(stack) > 0 {
				parent_active = stack[len(stack) - 1].active
			}
			cond := parent_active && eval_truth(items[1]) if len(items) > 1 else false
			label, lhas := form_label(expr)
			append(&stack, Cond_Frame{
				label_has = lhas,
				label = label,
				parent_active = parent_active,
				active = cond,
				taken = cond,
				in_else = false,
			})
			continue
		}
		if head == "else" {
			label, lhas := form_label(expr)
			if len(stack) == 0 {
				append(diagnostics, make_diagnostic(
					module.meta.path, expr.span, "else without matching if",
				))
			} else {
				top := &stack[len(stack) - 1]
				if top.label_has && lhas && top.label != label {
					append(diagnostics, make_diagnostic(
						module.meta.path, expr.span, "else label does not match if label",
					))
				}
				if !top.in_else {
					top.in_else = true
					top.active = top.parent_active && !top.taken
					top.taken = true
				}
			}
			continue
		}
		if head == "end-if" {
			label, lhas := form_label(expr)
			if len(stack) == 0 {
				append(diagnostics, make_diagnostic(
					module.meta.path, expr.span, "end-if without matching if",
				))
			} else {
				top := stack[len(stack) - 1]
				if top.label_has && lhas && top.label != label {
					append(diagnostics, make_diagnostic(
						module.meta.path, expr.span, "end-if label does not match if label",
					))
				}
				pop(&stack)
			}
			continue
		}
		active := true
		if len(stack) > 0 {
			active = stack[len(stack) - 1].active
		}
		if !active {
			continue
		}
		if head == "include" {
			// Dependencies are resolved by module.odin; suppress include forms.
			continue
		}
		if head == "variants" {
			append(out, expr_clone(expr))
			for vi := 1; vi < len(items); vi += 1 {
				vitems, vis_list := expr_list(items[vi])
				if !vis_list || len(vitems) == 0 {
					continue
				}
				label, is_string := expr_string(vitems[0])
				_ = label
				if !is_string || len(vitems) < 2 {
					continue
				}
				key, kok := expr_symbol_or_string(vitems[1])
				if !kok {
					continue
				}
				selected := slice_contains(selected_variants, key)
				for ci := 2; ci < len(vitems); ci += 1 {
					clause, cok := expr_list(vitems[ci])
					if !cok || len(clause) == 0 {
						continue
					}
					flag, fok := expr_symbol(clause[0])
					if !fok {
						continue
					}
					matches := (flag == "true" && selected) || (flag == "false" && !selected)
					if matches {
						for fi := 1; fi < len(clause); fi += 1 {
							append(&variant_forms, expr_clone(clause[fi]))
						}
					}
				}
			}
			continue
		}
		append(out, expr_clone(expr))
	}
	if len(stack) > 0 {
		append(diagnostics, make_diagnostic(
			module.meta.path, {}, "unterminated conditional",
		))
	}
	for vf in variant_forms {
		append(out, vf)
	}
	_ = diag_before
}

clone_args_list :: proc(items: []Expr, span: Span) -> Expr {
	out := Expr{kind = .List, span = span}
	out.items = make([dynamic]Expr, 0, len(items))
	for it in items {
		append(&out.items, expr_clone(it))
	}
	return out
}

model_set_owned :: proc(dst: ^string, src: string) {
	owned_string_replace(dst, src)
}

model_absorb :: proc(m: ^Game_Model, expr: Expr) {
	items, is_list := expr_list(expr)
	if !is_list || len(items) == 0 {
		return
	}
	head, hok := expr_symbol(items[0])
	if !hok {
		return
	}
	switch head {
	case "game-module":
		if len(items) > 1 {
			if name, nok := expr_symbol_or_string(items[1]); nok {
				model_set_owned(&m.module, name)
			}
		}
		for pi := 2; pi < len(items); pi += 1 {
			prop, pok := expr_list(items[pi])
			if !pok || len(prop) == 0 {
				continue
			}
			key, kok := expr_symbol(prop[0])
			if !kok {
				continue
			}
			if key == "title" && len(prop) > 1 {
				if s, sok := expr_string(prop[1]); sok { model_set_owned(&m.title, s) }
			} else if key == "blurb" && len(prop) > 1 {
				if s, sok := expr_string(prop[1]); sok { model_set_owned(&m.blurb, s) }
			} else if key == "version" && len(prop) > 1 {
				if s, sok := expr_symbol_or_string(prop[1]); sok { model_set_owned(&m.version, s) }
			} else if key == "genre" && len(prop) > 1 {
				if s, sok := expr_symbol_or_string(prop[1]); sok { model_set_owned(&m.genre, s) }
			}
		}
	case "terrain-type", "unit-type", "material-type", "advance-type":
		if len(items) < 2 {
			return
		}
		name, nok := expr_symbol_or_string(items[1])
		if !nok {
			return
		}
		kind: Type_Kind
		if head == "terrain-type" {
			kind = .Terrain
		} else if head == "unit-type" {
			kind = .Unit
		} else if head == "material-type" {
			kind = .Material
		} else {
			kind = .Advance
		}
		ti := model_find_type_index(m, name)
		if ti < 0 {
			append(&m.types, Type_Decl{
				kind = kind,
				name = strings.clone(name),
				subtype = "",
				subtype_x = "",
				properties = make([dynamic]Type_Property),
			})
			ti = len(m.types) - 1
		} else {
			m.types[ti].kind = kind
		}
		decl := &m.types[ti]
		for pi := 2; pi < len(items); pi += 1 {
			prop, pok := expr_list(items[pi])
			if !pok || len(prop) == 0 {
				continue
			}
			key, kok := expr_symbol(prop[0])
			if !kok {
				continue
			}
			if key == "subtype" && len(prop) > 1 {
				if s, sok := expr_symbol(prop[1]); sok {
					owned_string_replace(&decl.subtype, s)
					decl.has_subtype = true
				}
			} else if key == "subtype-x" && len(prop) > 1 {
				if s, sok := expr_symbol(prop[1]); sok {
					owned_string_replace(&decl.subtype_x, s)
					decl.has_subtype_x = true
				}
			} else {
				type_append_property(decl, key, clone_args_list(prop[1:], expr.span))
			}
		}
	case "define":
		if len(items) < 3 {
			return
		}
		alias_name, nok := expr_symbol_or_string(items[1])
		if !nok {
			return
		}
		members := make([dynamic]string)
		collect_expr_symbols(items[2], &members)
		ai := model_find_alias_index(m, alias_name)
		if ai >= 0 {
			for s in m.aliases[ai].members {
				delete(s)
			}
			delete(m.aliases[ai].members)
			m.aliases[ai].members = members
		} else {
			append(&m.aliases, Alias_Decl{
				name = strings.clone(alias_name),
				members = members,
			})
		}
	case "undefine":
		if len(items) < 2 {
			return
		}
		alias_name, nok := expr_symbol_or_string(items[1])
		if !nok {
			return
		}
		ai := model_find_alias_index(m, alias_name)
		if ai >= 0 {
			alias_decl_destroy(&m.aliases[ai])
			for j := ai; j + 1 < len(m.aliases); j += 1 {
				m.aliases[j] = m.aliases[j + 1]
			}
			resize(&m.aliases, len(m.aliases) - 1)
		}
	case "add", "set":
		if len(items) < 2 {
			return
		}
		name, nok := expr_symbol_or_string(items[1])
		if !nok {
			return
		}
		key := fmt.aprintf("%s:%s", head, name)
		gi := model_find_global_index(m, key)
		if gi >= 0 {
			append(&m.globals[gi].forms, expr_clone(expr))
			delete(key)
		} else {
			forms := make([dynamic]Expr)
			append(&forms, expr_clone(expr))
			append(&m.globals, Global_Decl{key = key, forms = forms})
		}
		append(&m.other_forms, expr_clone(expr))
	case "table":
		if len(items) < 2 {
			return
		}
		name, nok := expr_symbol_or_string(items[1])
		if !nok {
			return
		}
		ti := model_find_table_index(m, name)
		if ti >= 0 {
			expr_destroy(&m.tables[ti].expr)
			m.tables[ti].expr = expr_clone(expr)
		} else {
			append(&m.tables, Table_Decl{name = strings.clone(name), expr = expr_clone(expr)})
		}
	case "world":
		append(&m.worlds, expr_clone(expr))
	case "area":
		append(&m.areas, expr_clone(expr))
	case "side":
		append(&m.sides, expr_clone(expr))
	case "unit":
		append(&m.units, expr_clone(expr))
	case "scorekeeper":
		append(&m.scorekeepers, expr_clone(expr))
	case "variants", "if", "else", "end-if", "include", "print", "imf", "palette", "color":
		// Metadata/handled during expansion; not structural model payloads.
	case:
		if len(items) > 1 {
			direct := len(items) > 3
			if direct {
				_, xok := expr_number(items[1])
				_, yok := expr_number(items[2])
				_, sok := expr_number(items[3])
				if xok && yok && sok {
					append(&m.units, expr_clone(expr))
					return
				}
			}
			// Unit calls may give coordinates/side as properties:
			//   (kid (n "Tommy") (@ 7 10) (s 1))
			property_coords := false
			for i := 1; i < len(items); i += 1 {
				if sub, is_list := expr_list(items[i]); is_list && len(sub) > 0 {
					if k, kok := expr_symbol(sub[0]); kok {
						if k == "@" || k == "at" || k == "s" {
							property_coords = true
							break
						}
					}
				}
			}
			if property_coords {
				append(&m.units, expr_clone(expr))
				return
			}
		}
		append(&m.other_forms, expr_clone(expr))
	}
}

model_rebuild_masks :: proc(m: ^Game_Model) {
	// Apply add/set overrides to matching type declarations, expanding lists,
	// aliases, and t*/u*/m*/a* wildcards exactly at declaration level.
	for oi := 0; oi < len(m.other_forms); oi += 1 {
		expr := m.other_forms[oi]
		items, is_list := expr_list(expr)
		if !is_list || len(items) < 4 {
			continue
		}
		head, hok := expr_symbol(items[0])
		if !hok || (head != "add" && head != "set") {
			continue
		}
		prop_name, pok := expr_symbol(items[2])
		if !pok {
			continue
		}
		target_names := make([dynamic]string)
		collect_expr_symbols(items[1], &target_names)
		value := items[3]

		if len(target_names) > 0 {
			first := target_names[0]
			wildcard_kind := false
			wk: Type_Kind
			if first == "t*" {
				wildcard_kind = true
				wk = .Terrain
			} else if first == "u*" {
				wildcard_kind = true
				wk = .Unit
			} else if first == "m*" {
				wildcard_kind = true
				wk = .Material
			} else if first == "a*" {
				wildcard_kind = true
				wk = .Advance
			}
			if wildcard_kind {
				for s in target_names { if len(s) > 0 { delete(s) } }
				clear(&target_names)
				for t in m.types {
					if t.kind == wk {
						append(&target_names, strings.clone(t.name))
					}
				}
			} else {
				expanded := make([dynamic]string)
				for name in target_names {
					if alias := model_get_alias(m, name); alias != nil {
						for member in alias.members {
							append(&expanded, strings.clone(member))
						}
					} else {
						append(&expanded, strings.clone(name))
					}
				}
				for s in target_names { if len(s) > 0 { delete(s) } }
				delete(target_names)
				target_names = expanded
			}
		}
		for tn in target_names {
			ti := model_find_type_index(m, tn)
			if ti >= 0 {
				type_append_property(&m.types[ti], prop_name, expr_clone(value))
			}
		}
		for s in target_names { if len(s) > 0 { delete(s) } }
		delete(target_names)
	}
}

model_add_resolution_diagnostics :: proc(m: ^Game_Model, res: ^Resolution) {
	for i := 0; i < len(res.diagnostics); i += 1 {
		d := res.diagnostics[i]
		append(&m.diagnostics, make_diagnostic(d.source, d.span, d.message))
	}
}

model_from_resolution :: proc(res: ^Resolution, selected_variants: []string) -> Game_Model {
	m := Game_Model{}
	model_add_resolution_diagnostics(&m, res)
	for mi := 0; mi < len(res.modules); mi += 1 {
		module := &res.modules[mi]
		expanded := make([dynamic]Expr)
		expand_module(module, selected_variants, &expanded, &m.diagnostics)
		for ei := 0; ei < len(expanded); ei += 1 {
			model_absorb(&m, expanded[ei])
			expr_destroy(&expanded[ei])
		}
		delete(expanded)
		if len(m.module) == 0 {
			m.module = strings.clone(module.meta.name)
		}
		if len(m.title) == 0 && len(module.meta.title) > 0 {
			m.title = strings.clone(module.meta.title)
		}
		if len(m.blurb) == 0 && len(module.meta.blurb) > 0 {
			m.blurb = strings.clone(module.meta.blurb)
		}
		if len(m.version) == 0 && len(module.meta.version) > 0 {
			m.version = strings.clone(module.meta.version)
		}
		if len(m.genre) == 0 && len(module.meta.genre) > 0 {
			m.genre = strings.clone(module.meta.genre)
		}
	}
	model_rebuild_masks(&m)
	return m
}

// Stable summary counts for CLI diagnostics/tests.
type_property_count :: proc(m: ^Game_Model) -> int {
	n := 0
	for t in m.types {
		n += len(t.properties)
	}
	return n
}

model_diagnostic_count :: proc(m: ^Game_Model) -> int {
	return len(m.diagnostics)
}
