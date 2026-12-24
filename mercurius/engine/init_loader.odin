package engine

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// Historical module read-order emulation for initialization. Unlike the
// structural catalog resolver (which flattens dependencies for tooling), this
// loader emits forms in the exact order the kernel reads them, applies include
// variants at their historical point, and applies root variant defaults/actions
// after all root forms.

Variant_Def :: struct {
	id:         string, // owned
	has_dflt:   bool,
	dflt:       gdl.Expr,
	cases:      [dynamic]gdl.Expr,
	newvalues:  [3]i64,
	used:       bool,
}

Module_State :: struct {
	name:                 string, // owned
	path:                 string, // owned
	exprs:                [dynamic]gdl.Expr,
	variants:             [dynamic]Variant_Def,
	has_base:             bool,
	base_module:          string, // owned
	has_default_base:     bool,
	default_base_module:  string, // owned
	loaded:               bool,
	open:                 bool,
}

Variant_Arg :: struct {
	id:     string, // owned
	values: [dynamic]gdl.Expr,
}

Form_Loader :: struct {
	root:                string, // owned
	modules:             [dynamic]Module_State,
	forms:               [dynamic]gdl.Expr,
	unit_types_seen:     int,
	diagnostics:         [dynamic]gdl.Diagnostic,
	root_key:            string, // owned
	variant_overrides:   [dynamic]Variant_Override,
	has_world_override:  bool,
	world_override:      [3]i64,
}

Variant_Override :: struct {
	name:  string, // owned
	value: bool,
}

form_loader_destroy :: proc(l: ^Form_Loader) {
	gdl.owned_string_destroy(&l.root)
	gdl.owned_string_destroy(&l.root_key)
	for i := 0; i < len(l.modules); i += 1 {
		m := &l.modules[i]
		gdl.owned_string_destroy(&m.name)
		gdl.owned_string_destroy(&m.path)
		gdl.owned_string_destroy(&m.base_module)
		gdl.owned_string_destroy(&m.default_base_module)
		for j := 0; j < len(m.exprs); j += 1 { gdl.expr_destroy(&m.exprs[j]) }
		delete(m.exprs)
		for j := 0; j < len(m.variants); j += 1 {
			v := &m.variants[j]
			gdl.owned_string_destroy(&v.id)
			if v.has_dflt { gdl.expr_destroy(&v.dflt) }
			for k := 0; k < len(v.cases); k += 1 { gdl.expr_destroy(&v.cases[k]) }
			delete(v.cases)
		}
		delete(m.variants)
	}
	delete(l.modules)
	for i := 0; i < len(l.forms); i += 1 { gdl.expr_destroy(&l.forms[i]) }
	delete(l.forms)
	for i := 0; i < len(l.diagnostics); i += 1 { gdl.diagnostic_destroy(&l.diagnostics[i]) }
	delete(l.diagnostics)
	for i := 0; i < len(l.variant_overrides); i += 1 {
		gdl.owned_string_destroy(&l.variant_overrides[i].name)
	}
	delete(l.variant_overrides)
	l^ = {}
}

synthetic_symbol_expr :: proc(s: string) -> gdl.Expr {
	return gdl.Expr{
		kind = .Atom,
		atom = gdl.Atom{kind = .Symbol, text = strings.clone(s)},
	}
}

synthetic_num_expr :: proc(n: i64) -> gdl.Expr {
	return gdl.Expr{
		kind = .Atom,
		atom = gdl.Atom{kind = .Number, number = n},
	}
}

make_list_expr :: proc(items: [dynamic]gdl.Expr) -> gdl.Expr {
	return gdl.Expr{kind = .List, items = items}
}

append_synthetic_form :: proc(l: ^Form_Loader, items: [dynamic]gdl.Expr) {
	append(&l.forms, make_list_expr(items))
}

form_string :: proc(items: []gdl.Expr, idx: int) -> (string, bool) {
	if idx >= len(items) {
		return "", false
	}
	return gdl.expr_symbol_or_string(items[idx])
}

loader_find_module :: proc(l: ^Form_Loader, name: string) -> int {
	for m, i in l.modules {
		if m.name == name {
			return i
		}
	}
	return -1
}

loader_module_path :: proc(l: ^Form_Loader, name: string) -> string {
	base := name
	base_owned := false
	if os.ext(base) == "" {
		base = fmt.aprintf("%s.g", name)
		base_owned = true
	}
	p, _ := os.join_path({l.root, base}, context.allocator)
	// Historical module lookup searches only the library root, not bitrot/.
	if base_owned { delete(base) }
	return p
}

loader_diag :: proc(l: ^Form_Loader, source, message: string) {
	append(&l.diagnostics, gdl.make_diagnostic(source, {}, message))
}

loader_diagf :: proc(l: ^Form_Loader, source, format: string, args: ..any) {
	msg := fmt.aprintf(format, ..args)
	defer delete(msg)
	loader_diag(l, source, msg)
}

loader_extract_meta :: proc(l: ^Form_Loader, idx: int) {
	gm_idx := -1
	for e, ei in l.modules[idx].exprs {
		if h, ok := gdl.expr_head_symbol(e); ok && h == "game-module" {
			gm_idx = ei
			break
		}
	}
	if gm_idx < 0 {
		return
	}
	gm_items, _ := gdl.expr_list(l.modules[idx].exprs[gm_idx])
	for pi := 2; pi < len(gm_items); pi += 1 {
		prop, pok := gdl.expr_list(gm_items[pi])
		if !pok || len(prop) == 0 {
			continue
		}
		key, kok := gdl.expr_symbol(prop[0])
		if !kok {
			continue
		}
		if key == "base-module" && len(prop) > 1 {
			if s, sok := gdl.expr_symbol_or_string(prop[1]); sok && len(s) > 0 {
				l.modules[idx].has_base = true
				gdl.owned_string_replace(&l.modules[idx].base_module, s)
			}
		} else if key == "default-base-module" && len(prop) > 1 {
			if s, sok := gdl.expr_symbol_or_string(prop[1]); sok && len(s) > 0 {
				l.modules[idx].has_default_base = true
				gdl.owned_string_replace(&l.modules[idx].default_base_module, s)
			}
		} else if key == "variants" {
			loader_parse_variant_defs(l, &l.modules[idx].variants, gm_items[pi:pi + 1])
		}
	}
}

append_variant_def_dflt :: proc(v: ^Variant_Def, e: gdl.Expr) {
	if v.has_dflt {
		gdl.expr_destroy(&v.dflt)
	}
	v.dflt = gdl.expr_clone(e)
	v.has_dflt = true
}

loader_parse_variant_defs :: proc(l: ^Form_Loader, out: ^[dynamic]Variant_Def, props: []gdl.Expr) {
	for prop in props {
		p, pok := gdl.expr_list(prop)
		if !pok || len(p) == 0 {
			continue
		}
		head, hok := gdl.expr_symbol(p[0])
		if !hok || head != "variants" {
			continue
		}
		for vi := 1; vi < len(p); vi += 1 {
			vl, vlok := gdl.expr_list(p[vi])
			if !vlok || len(vl) == 0 {
				continue
			}
			idx := 0
			if _, is_str := gdl.expr_string(vl[idx]); is_str {
				idx += 1
			}
			if idx >= len(vl) {
				continue
			}
			id, id_ok := gdl.expr_symbol_or_string(vl[idx])
			if !id_ok {
				continue
			}
			idx += 1
			if idx < len(vl) {
				if _, is_help := gdl.expr_string(vl[idx]); is_help {
					idx += 1
				}
			}
			var := Variant_Def{
				id = strings.clone(id),
				cases = make([dynamic]gdl.Expr),
			}
			if idx < len(vl) {
				cur := vl[idx]
				_, cur_is_list := gdl.expr_list(cur)
				if !cur_is_list || id == "world-size" || id == "real-time" {
					append_variant_def_dflt(&var, cur)
					idx += 1
				}
			}
			for ci := idx; ci < len(vl); ci += 1 {
				append(&var.cases, gdl.expr_clone(vl[ci]))
			}
			if id == "world-size" {
				if var.has_dflt {
					if dl, dlok := gdl.expr_list(var.dflt); dlok {
						var.newvalues[0] = expr_num_or(dl, 0, 60)
						var.newvalues[1] = expr_num_or(dl, 1, 30)
						var.newvalues[2] = expr_num_or(dl, 2, 360)
					} else {
						var.newvalues = {60, 30, 360}
					}
				} else {
					var.newvalues = {60, 30, 360}
				}
			} else if id == "real-time" {
				if var.has_dflt {
					if dl, dlok := gdl.expr_list(var.dflt); dlok {
						var.newvalues[0] = expr_num_or(dl, 0, 0)
						var.newvalues[1] = expr_num_or(dl, 1, 0)
						var.newvalues[2] = expr_num_or(dl, 2, 0)
					}
				}
			} else if var.has_dflt {
				if n, nok := simple_eval_num(var.dflt); nok {
					var.newvalues[0] = n
				}
			}
			_ = l
			append(out, var)
		}
	}
}

expr_num_or :: proc(items: []gdl.Expr, idx: int, fallback: i64) -> i64 {
	if idx >= len(items) {
		return fallback
	}
	if n, ok := gdl.expr_number(items[idx]); ok {
		return n
	}
	return fallback
}

simple_eval_num :: proc(e: gdl.Expr) -> (i64, bool) {
	if e.kind == .List {
		return 0, false
	}
	switch e.atom.kind {
	case .Number:
		return e.atom.number, true
	case .Fixed:
		return e.atom.number, true
	case .Dice:
		d := e.atom.dice
		nd := clamp(d.count, 1, 8)
		dc := clamp(d.sides, 2, 17)
		neg := d.negative || d.offset < 0
		enc := i64(0)
		if neg { enc |= 1 << 15 } else { enc |= 1 << 14 }
		enc |= (nd - 1) << 11
		enc |= (dc - 2) << 7
		bits := d.offset if d.offset >= 0 else (-d.offset - 1)
		enc |= bits & 0x7f
		return i64(i16(enc)), true
	case .Symbol:
		if e.atom.text == "true" { return 1, true }
		if e.atom.text == "false" { return 0, true }
		return 0, false
	case .String:
		return 0, false
	}
	return 0, false
}

eval_variant_value :: proc(e: gdl.Expr) -> (i64, bool) {
	if n, ok := simple_eval_num(e); ok {
		return n, true
	}
	if e.kind == .Atom && e.atom.kind == .Symbol && e.atom.text == "nil" {
		return 0, true
	}
	return 0, false
}

loader_validate_truth :: proc(e: gdl.Expr) -> bool {
	return gdl.eval_truth(e)
}

loader_ensure_module :: proc(l: ^Form_Loader, name: string) -> (int, bool) {
	existing := loader_find_module(l, name)
	if existing >= 0 {
		return existing, true
	}
	path := loader_module_path(l, name)
	if !os.exists(path) {
		loader_diagf(l, path, "module not found: %s", name)
		delete(path)
		return -1, false
	}
	parsed := gdl.parse_file(path)
	if len(parsed.diagnostics) > 0 {
		for d in parsed.diagnostics {
			append(&l.diagnostics, gdl.make_diagnostic(d.source, d.span, d.message))
		}
		gdl.parsed_source_destroy(&parsed)
		delete(path)
		return -1, false
	}
	declared := ""
	if gi, has := gdl.find_game_module(parsed.exprs[:]); has {
		gitems, _ := gdl.expr_list(parsed.exprs[gi])
		if len(gitems) > 1 {
			if n, nok := gdl.expr_symbol_or_string(gitems[1]); nok {
				declared = n
			}
		}
	}
	key := name if len(name) > 0 else declared
	if len(key) == 0 {
		key = os.stem(path)
		if len(key) == 0 { key = "unnamed" }
	}
	module := Module_State{
		name = strings.clone(key),
		path = path,
		exprs = parsed.exprs,
		variants = make([dynamic]Variant_Def),
		base_module = strings.clone(""),
		default_base_module = strings.clone(""),
	}
	parsed.exprs = nil
	gdl.parsed_source_destroy(&parsed)
	append(&l.modules, module)
	idx := len(l.modules) - 1
	loader_extract_meta(l, idx)
	return idx, true
}

loader_apply_variants :: proc(l: ^Form_Loader, key: string, args: []Variant_Arg) -> bool {
	idx := loader_find_module(l, key)
	if idx < 0 || len(l.modules[idx].variants) == 0 {
		return true
	}
	// Snapshot variant definitions by value (cloning owned fields) because
	// actions may load more modules and reallocate l.modules.
	snapshot := make([dynamic]Variant_Def, 0, len(l.modules[idx].variants))
	for v in l.modules[idx].variants {
		vv := Variant_Def{
			id = strings.clone(v.id),
			has_dflt = v.has_dflt,
			cases = make([dynamic]gdl.Expr, 0, len(v.cases)),
			newvalues = v.newvalues,
			used = v.used,
		}
		if v.has_dflt { vv.dflt = gdl.expr_clone(v.dflt) }
		for c in v.cases { append(&vv.cases, gdl.expr_clone(c)) }
		append(&snapshot, vv)
	}
	defer {
		for i := 0; i < len(snapshot); i += 1 {
			v := &snapshot[i]
			gdl.owned_string_destroy(&v.id)
			if v.has_dflt { gdl.expr_destroy(&v.dflt) }
			for j := 0; j < len(v.cases); j += 1 { gdl.expr_destroy(&v.cases[j]) }
			delete(v.cases)
		}
		delete(snapshot)
	}

	Variant_Order :: struct {
		ix:       int,
		has_args: bool,
		arg_idx:  int,
	}
	order := make([dynamic]Variant_Order)
	defer delete(order)
	explicit_ix := make([]bool, len(snapshot))
	defer delete(explicit_ix)
	for arg, ai in args {
		for v, vi in snapshot {
			if v.id == arg.id {
				append(&order, Variant_Order{ix = vi, has_args = true, arg_idx = ai})
				explicit_ix[vi] = true
				break
			}
		}
	}
	for v, vi in snapshot {
		if !v.used && !explicit_ix[vi] {
			append(&order, Variant_Order{ix = vi, has_args = false, arg_idx = -1})
		}
	}
	for ord in order {
		var := &snapshot[ord.ix]
		val := var.newvalues[0]
		var_vals: []gdl.Expr
		if ord.has_args {
			var_vals = args[ord.arg_idx].values[:]
			if len(var_vals) > 0 {
				if n, nok := eval_variant_value(var_vals[0]); nok {
					val = n
				}
			}
		}
		for ov in l.variant_overrides {
			if ov.name == var.id {
				val = 1 if ov.value else 0
				break
			}
		}
		if !loader_run_variant_action(l, var, val, var_vals) {
			return false
		}
		var.used = true
		// Mirror update back into live module entry by id.
		live_idx := loader_find_module(l, key)
		if live_idx >= 0 {
			for &lv in l.modules[live_idx].variants {
				if lv.id == var.id {
					lv.used = true
					if ord.has_args && len(var_vals) > 0 {
						if n, nok := eval_variant_value(var_vals[0]); nok {
							lv.newvalues[0] = n
						}
					}
					break
				}
			}
		}
	}
	return true
}

loader_run_variant_action :: proc(
	l: ^Form_Loader,
	var: ^Variant_Def,
	val: i64,
	vals: []gdl.Expr,
) -> bool {
	switch var.id {
	case "world-size":
		w := var.newvalues[0]
		h := var.newvalues[1]
		c := var.newvalues[2]
		if len(vals) > 0 {
			if n, ok := eval_variant_value(vals[0]); ok { w = n }
		}
		if len(vals) > 1 {
			if n, ok := eval_variant_value(vals[1]); ok { h = n }
		}
		if len(vals) > 2 {
			if n, ok := eval_variant_value(vals[2]); ok { c = n }
		}
		if l.has_world_override {
			w = l.world_override[0]
			h = l.world_override[1]
			c = l.world_override[2]
		}
		if w >= 3 && h >= 3 && !(w != c && w * 2 < h) {
			items := make([dynamic]gdl.Expr)
			append(&items, synthetic_symbol_expr("__world-size"))
			append(&items, synthetic_num_expr(w))
			append(&items, synthetic_num_expr(h))
			append(&items, synthetic_num_expr(c))
			append_synthetic_form(l, items)
		}
	case "real-time":
		// Timed play is not part of headless initialization state.
	case "world-seen":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("terrain-seen"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case "see-all":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("see-all"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case "sequential":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("use-side-priority"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case "people":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("people"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case "economy":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("economy"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case "supply":
		items := make([dynamic]gdl.Expr)
		append(&items, synthetic_symbol_expr("set"))
		append(&items, synthetic_symbol_expr("supply"))
		append(&items, synthetic_num_expr(val))
		append_synthetic_form(l, items)
	case:
		for case_expr in var.cases {
			cl, cok := gdl.expr_list(case_expr)
			if !cok || len(cl) == 0 {
				continue
			}
			case_val, cvok := eval_variant_value(cl[0])
			if !cvok { case_val = -999999 }
			if case_val == val {
				for fi := 1; fi < len(cl); fi += 1 {
					if !loader_process_action_form(l, cl[fi]) {
						return false
					}
				}
			}
		}
	}
	return true
}

loader_variant_args_from_items :: proc(items: []gdl.Expr, start: int) -> [dynamic]Variant_Arg {
	out := make([dynamic]Variant_Arg)
	for i := start; i < len(items); i += 1 {
		e := items[i]
		if l, ok := gdl.expr_list(e); ok && len(l) > 0 {
			if id, iok := gdl.expr_symbol_or_string(l[0]); iok {
				vals := make([dynamic]gdl.Expr)
				for j := 1; j < len(l); j += 1 {
					append(&vals, gdl.expr_clone(l[j]))
				}
				append(&out, Variant_Arg{id = strings.clone(id), values = vals})
				continue
			}
		}
		if id, iok := gdl.expr_symbol_or_string(e); iok {
			append(&out, Variant_Arg{
				id = strings.clone(id),
				values = make([dynamic]gdl.Expr),
			})
		}
	}
	return out
}

variant_args_destroy :: proc(args: ^[dynamic]Variant_Arg) {
	for i := 0; i < len(args^); i += 1 {
		gdl.owned_string_destroy(&args^[i].id)
		for j := 0; j < len(args^[i].values); j += 1 {
			gdl.expr_destroy(&args^[i].values[j])
		}
		delete(args^[i].values)
	}
	delete(args^)
	args^ = nil
}

loader_append_check_marker :: proc(l: ^Form_Loader) {
	items := make([dynamic]gdl.Expr)
	append(&items, synthetic_symbol_expr("__check_validity"))
	append_synthetic_form(l, items)
}

loader_process_action_form :: proc(l: ^Form_Loader, form: gdl.Expr) -> bool {
	items, is_list := gdl.expr_list(form)
	if !is_list {
		append(&l.forms, gdl.expr_clone(form))
		return true
	}
	head := ""
	if len(items) > 0 {
		if h, ok := gdl.expr_symbol(items[0]); ok { head = h }
	}
	if head == "include" {
		if iname, iok := form_string(items, 1); iok {
			sub_idx, ok := loader_ensure_module(l, iname)
			if ok {
				if !loader_load_module(l, sub_idx) { return false }
				args := loader_variant_args_from_items(items[:], 2)
				defer variant_args_destroy(&args)
				hasvars := len(l.modules[sub_idx].variants) > 0
				if !loader_apply_variants(l, iname, args[:]) { return false }
				if hasvars { loader_append_check_marker(l) }
			}
		}
		return true
	}
	if head == "game-module" {
		append(&l.forms, gdl.expr_clone(form))
		ridx := loader_find_module(l, l.root_key)
		if ridx >= 0 && l.modules[ridx].has_base {
			base := strings.clone(l.modules[ridx].base_module)
			defer gdl.owned_string_destroy(&base)
			bidx, ok := loader_ensure_module(l, base)
			if ok {
				if !loader_load_module(l, bidx) { return false }
			}
		}
		return true
	}
	if head == "unit-type" {
		l.unit_types_seen += 1
	}
	append(&l.forms, gdl.expr_clone(form))
	return true
}

loader_load_module :: proc(l: ^Form_Loader, idx: int) -> bool {
	if idx < 0 || idx >= len(l.modules) {
		return true
	}
	if l.modules[idx].loaded || l.modules[idx].open {
		return true
	}
	has_default := l.modules[idx].has_default_base
	default_base := strings.clone(l.modules[idx].default_base_module)
	defer gdl.owned_string_destroy(&default_base)
	key := strings.clone(l.modules[idx].name)
	defer gdl.owned_string_destroy(&key)

	l.modules[idx].open = true
	if l.unit_types_seen == 0 && has_default {
		if bidx, ok := loader_ensure_module(l, default_base); ok {
			if !loader_load_module(l, bidx) { return false }
		}
	}
	// Move exprs out to avoid pointer invalidation across recursive loads.
	exprs := l.modules[idx].exprs
	l.modules[idx].exprs = nil
	defer { l.modules[idx].exprs = exprs }

	Cond_Frame_Load :: struct { parent_active, active, taken: bool }
	cond := make([dynamic]Cond_Frame_Load)
	defer delete(cond)

	for expr in exprs {
		items, is_list := gdl.expr_list(expr)
		head := ""
		if is_list && len(items) > 0 {
			if h, ok := gdl.expr_symbol(items[0]); ok { head = h }
		}
		if head == "if" {
			parent := true
			if len(cond) > 0 { parent = cond[len(cond) - 1].active }
			active := parent && (gdl.eval_truth(items[1]) if len(items) > 1 else false)
			append(&cond, Cond_Frame_Load{parent_active = parent, active = active, taken = active})
			continue
		}
		if head == "else" {
			if len(cond) > 0 {
				top := &cond[len(cond) - 1]
				if !top.taken {
					top.active = top.parent_active && !top.active
					top.taken = true
				}
			}
			continue
		}
		if head == "end-if" {
			if len(cond) > 0 { pop(&cond) }
			continue
		}
		active := true
		if len(cond) > 0 { active = cond[len(cond) - 1].active }
		if !active { continue }

		if head == "game-module" {
			append(&l.forms, gdl.expr_clone(expr))
			ridx := loader_find_module(l, l.root_key)
			if ridx >= 0 && l.modules[ridx].has_base {
				base := strings.clone(l.modules[ridx].base_module)
				if bidx, ok := loader_ensure_module(l, base); ok {
					if !loader_load_module(l, bidx) {
						gdl.owned_string_destroy(&base)
						return false
					}
				}
				gdl.owned_string_destroy(&base)
			}
		} else if head == "include" {
			if iname, ok := form_string(items, 1); ok {
				sub_idx, sok := loader_ensure_module(l, iname)
				if sok {
					if !loader_load_module(l, sub_idx) { return false }
					args := loader_variant_args_from_items(items[:], 2)
					hasvars := len(l.modules[sub_idx].variants) > 0
					ok2 := loader_apply_variants(l, iname, args[:])
					variant_args_destroy(&args)
					if !ok2 { return false }
					if hasvars { loader_append_check_marker(l) }
				}
			}
		} else {
			if head == "unit-type" { l.unit_types_seen += 1 }
			append(&l.forms, gdl.expr_clone(expr))
		}
	}
	l.modules[idx].open = false
	l.modules[idx].loaded = true
	return true
}

Init_Load_Result :: struct {
	forms:       [dynamic]gdl.Expr,
	names:       [dynamic]string,
	diagnostics: [dynamic]gdl.Diagnostic,
}

init_load_result_destroy :: proc(r: ^Init_Load_Result) {
	for i := 0; i < len(r.forms); i += 1 { gdl.expr_destroy(&r.forms[i]) }
	delete(r.forms)
	for i := 0; i < len(r.names); i += 1 { gdl.owned_string_destroy(&r.names[i]) }
	delete(r.names)
	for i := 0; i < len(r.diagnostics); i += 1 { gdl.diagnostic_destroy(&r.diagnostics[i]) }
	delete(r.diagnostics)
	r^ = {}
}

// Load the root module (given a direct path under lib_root) in historical read
// order. Selected variants apply to the root after its forms have been read.
load_historical_forms :: proc(
	lib_root, root_path: string,
	selected_variants: []string,
	variant_overrides: []Variant_Override,
	has_world_override: bool,
	world_override: [3]i64,
	apply_root_variants: bool = true,
) -> Init_Load_Result {
	result := Init_Load_Result{
		forms = make([dynamic]gdl.Expr),
		names = make([dynamic]string),
		diagnostics = make([dynamic]gdl.Diagnostic),
	}
	root_abs, rerr := os.get_absolute_path(lib_root, context.allocator)
	root_clean := root_abs
	if rerr == nil {
		if c, cerr := os.clean_path(root_abs, context.allocator); cerr == nil {
			delete(root_abs)
			root_clean = c
		} else {
			root_clean = root_abs
		}
	}
	path_abs, perr := os.get_absolute_path(root_path, context.allocator)
	path_clean := path_abs
	if perr == nil {
		if c, cerr := os.clean_path(path_abs, context.allocator); cerr == nil {
			delete(path_abs)
			path_clean = c
		} else {
			path_clean = path_abs
		}
	}

	l := Form_Loader{
		root = strings.clone(root_clean),
		modules = make([dynamic]Module_State),
		forms = result.forms,
		diagnostics = result.diagnostics,
		root_key = strings.clone(""),
		variant_overrides = make([dynamic]Variant_Override),
		has_world_override = has_world_override,
		world_override = world_override,
	}
	for ov in variant_overrides {
		append(&l.variant_overrides, Variant_Override{name = strings.clone(ov.name), value = ov.value})
	}
	defer form_loader_destroy(&l)

	// Parse root file directly because it may not live under root with its
	// declared module name.
	parsed := gdl.parse_file(path_clean if perr == nil else root_path)
	if len(parsed.diagnostics) > 0 {
		for d in parsed.diagnostics {
			append(&l.diagnostics, gdl.make_diagnostic(d.source, d.span, d.message))
		}
	}
	stem := os.stem(path_clean if perr == nil else root_path)
	declared := stem
	if gi, has := gdl.find_game_module(parsed.exprs[:]); has {
		gitems, _ := gdl.expr_list(parsed.exprs[gi])
		if len(gitems) > 1 {
			if n, nok := gdl.expr_symbol_or_string(gitems[1]); nok { declared = n }
		}
	}
	module := Module_State{
		name = strings.clone(declared),
		path = strings.clone(path_clean if perr == nil else root_path),
		exprs = parsed.exprs,
		variants = make([dynamic]Variant_Def),
		base_module = strings.clone(""),
		default_base_module = strings.clone(""),
	}
	parsed.exprs = nil
	gdl.parsed_source_destroy(&parsed)
	append(&l.modules, module)
	gdl.owned_string_replace(&l.root_key, declared)
	loader_extract_meta(&l, len(l.modules) - 1)
	_ = loader_load_module(&l, len(l.modules) - 1)
	// check_game_validity() runs after load_all_modules and before root
	// variants are applied.
	loader_append_check_marker(&l)
	// Selected root variants apply after all read forms.
	ridx := loader_find_module(&l, declared)
	if apply_root_variants && ridx >= 0 {
		hadvars := len(l.modules[ridx].variants) > 0
		for &v in l.modules[ridx].variants {
			if gdl.slice_contains(selected_variants, v.id) {
				v.newvalues[0] = 1
			}
		}
		empty_args := make([dynamic]Variant_Arg)
		defer variant_args_destroy(&empty_args)
		_ = loader_apply_variants(&l, declared, empty_args[:])
		if hadvars { loader_append_check_marker(&l) }
	}
	for m in l.modules {
		append(&result.names, strings.clone(m.name))
	}
	// Transfer forms and diagnostics out before loader destroy.
	result.forms = l.forms
	l.forms = nil
	result.diagnostics = l.diagnostics
	l.diagnostics = nil
	if rerr == nil { delete(root_clean) }
	if perr == nil { delete(path_clean) }
	return result
}
