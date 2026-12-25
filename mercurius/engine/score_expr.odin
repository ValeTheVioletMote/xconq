package engine

import "core:strings"
import "mercurius:gdl"

// Historical scorekeeper expression evaluation (kernel/score.c eval_sk_test,
// eval_sk_form, sum_uprop) and side-class matching used by applies-to/known-to
// and unit possible-sides. This intentionally mirrors the historical Lisp
// evaluator's binding and short-circuit behavior.

sc_has_env_binding :: proc(st: ^Init_State, name: string) -> bool {
	v, ok := init_env_get(st, name)
	if ok { ival_destroy(&v) }
	return ok
}

sc_is_number :: proc(v: I_Val) -> bool {
	return v.kind == .Int || v.kind == .Fixed
}

sc_eval_arith_pair :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, op: string, a, b: I_Val) -> I_Val {
	form := ival_list()
	append(&form.list, ival_sym(op))
	append(&form.list, ival_clone(a))
	append(&form.list, ival_clone(b))
	res := sc_eval_expr(st, side_slot, sk, form)
	ival_destroy(&form)
	return res
}

sc_arith_list_scalar :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, op: string, lst, scalar: I_Val) -> I_Val {
	out := ival_list()
	for it in lst.list {
		append(&out.list, sc_eval_arith_pair(st, side_slot, sk, op, it, scalar))
	}
	if len(out.list) == 0 { delete(out.list); return ival_nil() }
	return out
}

sc_arith_list_list :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, op: string, a, b: I_Val) -> I_Val {
	out := ival_list()
	n := min(len(a.list), len(b.list))
	for i := 0; i < n; i += 1 {
		append(&out.list, sc_eval_arith_pair(st, side_slot, sk, op, a.list[i], b.list[i]))
	}
	if len(out.list) == 0 { delete(out.list); return ival_nil() }
	return out
}

sc_arith_scalar_op :: proc(op: string, a, b: i64) -> (i64, bool) {
	switch op {
	case "+": return a + b, true
	case "-": return a - b, true
	case "*": return a * b, true
	case "/":
		if b == 0 { return 0, false }
		return a / b, true
	}
	return 0, false
}

sc_eval_arith_operand :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, raw: I_Val) -> I_Val {
	if raw.kind == .Sym {
		return init_eval_symbol(st, raw.text)
	}
	if raw.kind == .List && len(raw.list) > 0 && raw.list[0].kind == .Sym {
		return sc_eval_expr(st, side_slot, sk, raw)
	}
	return ival_clone(raw)
}

sc_eval_arith :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, op: string, form: []I_Val) -> I_Val {
	opnd := ival_nil()
	opnd_set := false
	rslt := ival_nil()
	rslt_set := false
	opndlen := -1
	operated := false
	defer if opnd_set { ival_destroy(&opnd) }
	for i := 1; i < len(form); i += 1 {
		raw := form[i]
		if ival_is_nil(raw) { continue }
		ev := sc_eval_arith_operand(st, side_slot, sk, raw)
		is_num := sc_is_number(ev)
		is_list := ev.kind == .List
		if !is_num && !is_list {
			ival_destroy(&ev)
			if rslt_set { ival_destroy(&rslt) }
			return ival_nil()
		}
		if is_list {
			if opndlen < 0 {
				opndlen = len(ev.list)
			} else if opndlen != len(ev.list) {
				ival_destroy(&ev)
				if rslt_set { ival_destroy(&rslt) }
				return ival_nil()
			}
		}
		if !opnd_set {
			opnd = ev
			opnd_set = true
			continue
		}
		operated = true
		if !rslt_set && sc_is_number(opnd) {
			rslt = ival_clone(opnd)
			rslt_set = true
		}
		if rslt_set && sc_is_number(rslt) {
			if is_num {
				rn, _ := ival_as_num(rslt)
				en, _ := ival_as_num(ev)
				n, ok := sc_arith_scalar_op(op, rn, en)
				ival_destroy(&rslt)
				if !ok {
					ival_destroy(&ev)
					return ival_nil()
				}
				rslt = ival_int(n)
			} else {
				rn := rslt
				rslt_set = false
				rslt = ival_nil()
				rslt = sc_arith_list_scalar(st, side_slot, sk, op, ev, rn)
				rslt_set = true
				ival_destroy(&rn)
			}
		} else if rslt_set && rslt.kind == .List {
			if is_num {
				old := rslt
				rslt_set = false
				rslt = ival_nil()
				rslt = sc_arith_list_scalar(st, side_slot, sk, op, old, ev)
				rslt_set = true
				ival_destroy(&old)
			} else {
				old := rslt
				rslt_set = false
				rslt = ival_nil()
				rslt = sc_arith_list_list(st, side_slot, sk, op, old, ev)
				rslt_set = true
				ival_destroy(&old)
			}
		} else if !rslt_set && opnd_set && opnd.kind == .List {
			if is_num {
				rslt = sc_arith_list_scalar(st, side_slot, sk, op, opnd, ev)
			} else {
				rslt = sc_arith_list_list(st, side_slot, sk, op, opnd, ev)
			}
			rslt_set = true
		}
		ival_destroy(&ev)
	}
	if operated {
		if rslt_set { return rslt }
		return ival_nil()
	}
	if !opnd_set {
		if op == "+" { return ival_int(0) }
		if op == "*" { return ival_int(1) }
		return ival_nil()
	}
	if op == "+" { return ival_clone(opnd) }
	if op == "-" {
		if opnd.kind == .List {
			zero := ival_int(0)
			return sc_arith_list_scalar(st, side_slot, sk, "-", opnd, zero)
		}
		return sc_eval_arith_pair(st, side_slot, sk, "-", ival_int(0), opnd)
	}
	return ival_nil()
}

sc_eval_compare :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, op: string, form: []I_Val) -> I_Val {
	has_prev := false
	prev: i64 = 0
	for i := 1; i < len(form); i += 1 {
		raw := form[i]
		if ival_is_nil(raw) { continue }
		ev: I_Val
		owned := false
		if raw.kind == .Sym {
			ev = init_eval_symbol(st, raw.text)
			owned = true
		} else if raw.kind == .List {
			ev = sc_eval_expr(st, side_slot, sk, raw)
			owned = true
		} else {
			ev = ival_clone(raw)
			owned = true
		}
		if ival_is_nil(ev) {
			if owned { ival_destroy(&ev) }
			continue
		}
		if !sc_is_number(ev) {
			ival_destroy(&ev)
			return ival_nil()
		}
		n, _ := ival_as_num(ev)
		ival_destroy(&ev)
		if has_prev {
			pass := false
			switch op {
			case "=": pass = prev == n
			case "/=": pass = prev != n
			case "<": pass = prev < n
			case "<=": pass = prev <= n
			case ">": pass = prev > n
			case ">=": pass = prev >= n
			}
			if !pass { return ival_nil() }
		}
		prev = n
		has_prev = true
	}
	if has_prev { return ival_int(1) }
	return ival_nil()
}

// Mirrors eval_boolean_expression(Obj *) in kernel/lisp.c, including its
// historical short-circuit/return quirks.
sc_eval_boolean_old :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, expr: I_Val) -> I_Val {
	if ival_is_nil(expr) { return ival_nil() }
	if expr.kind == .List {
		if len(expr.list) == 0 { return ival_nil() }
		opv := expr.list[0]
		if opv.kind == .Sym && !sc_has_env_binding(st, opv.text) {
			switch opv.text {
			case "not":
				if len(expr.list) <= 1 { return ival_int(1) }
				return ival_nil()
			case "and":
				for i := 1; i < len(expr.list); i += 1 {
					ev := sc_eval_expr(st, side_slot, sk, expr.list[i])
					nilv := ival_is_nil(ev)
					ival_destroy(&ev)
					if nilv { return ival_nil() }
					if i == len(expr.list) - 1 {
						return ival_clone(expr.list[i])
					}
				}
				return ival_nil()
			case "or":
				for i := 1; i < len(expr.list); i += 1 {
					ev := sc_eval_expr(st, side_slot, sk, expr.list[i])
					if !ival_is_nil(ev) { return ev }
					ival_destroy(&ev)
				}
				return ival_nil()
			case:
				return ival_nil()
			}
		}
		return ival_nil()
	}
	return ival_clone(expr)
}

sc_eval_expr :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, form: I_Val) -> I_Val {
	#partial switch form.kind {
	case .Nil:
		return ival_nil()
	case .Sym:
		if ev, ok := init_env_get(st, form.text); ok { return ev }
		if ev, ok := init_lazy_bind(st, form.text); ok { return ev }
		return ival_clone(form)
	case .List:
		if len(form.list) == 0 { return ival_nil() }
		head := form.list[0]
		if head.kind == .Sym && !sc_has_env_binding(st, head.text) {
			switch head.text {
			case "quote":
				if len(form.list) > 1 { return ival_clone(form.list[1]) }
				return ival_nil()
			case "list":
				out := ival_list()
				for i := 1; i < len(form.list); i += 1 {
					append(&out.list, sc_eval_expr(st, side_slot, sk, form.list[i]))
				}
				if len(out.list) == 0 { delete(out.list); return ival_nil() }
				return out
			case "append":
				flat := make([dynamic]I_Val)
				for i := 1; i < len(form.list); i += 1 {
					ev := sc_eval_expr(st, side_slot, sk, form.list[i])
					ival_append_into(ev, &flat)
					ival_destroy(&ev)
				}
				out := I_Val{kind = .List, list = flat}
				if len(out.list) == 0 { delete(out.list); return ival_nil() }
				return out
			case "remove":
				a := ival_nil()
				b := ival_nil()
				if len(form.list) > 1 { a = sc_eval_expr(st, side_slot, sk, form.list[1]) }
				if len(form.list) > 2 { b = sc_eval_expr(st, side_slot, sk, form.list[2]) }
				out := init_remove_from_list(a, b)
				ival_destroy(&a); ival_destroy(&b)
				return out
			case "remove-list":
				rem := ival_nil()
				lst := ival_nil()
				if len(form.list) > 1 { rem = sc_eval_expr(st, side_slot, sk, form.list[1]) }
				if len(form.list) > 2 { lst = sc_eval_expr(st, side_slot, sk, form.list[2]) }
				res: I_Val
				if ival_is_nil(rem) {
					res = ival_clone(lst)
				} else if ival_is_nil(lst) {
					res = ival_nil()
				} else if rem.kind != .List {
					res = ival_nil()
				} else {
					res = ival_clone(lst)
					for r in rem.list {
						nxt := init_remove_from_list(r, res)
						ival_destroy(&res)
						res = nxt
					}
				}
				ival_destroy(&rem); ival_destroy(&lst)
				return res
			case "not", "and", "or":
				return sc_eval_boolean_old(st, side_slot, sk, form)
			case "+", "-", "*", "/":
				return sc_eval_arith(st, side_slot, sk, head.text, form.list[:])
			case "=", "/=", "<", "<=", ">", ">=":
				return sc_eval_compare(st, side_slot, sk, head.text, form.list[:])
			}
		}
		out := ival_list()
		for it in form.list {
			append(&out.list, sc_eval_expr(st, side_slot, sk, it))
		}
		if len(out.list) == 0 { delete(out.list); return ival_nil() }
		return out
	}
	return ival_clone(form)
}

sc_fill_utype_array :: proc(
	st: ^Init_State,
	side_slot: int,
	sk: ^I_Scorekeeper,
	obj: I_Val,
	sel: ^[dynamic]bool,
) {
	if ival_is_nil(obj) { return }
	#partial switch obj.kind {
	case .Sym:
		if obj.text == "u*" {
			for i := 0; i < len(sel); i += 1 { sel[i] = true }
			return
		}
		if ev, ok := init_env_get(st, obj.text); ok {
			sc_fill_utype_array(st, side_slot, sk, ev, sel)
			ival_destroy(&ev)
			return
		}
		for r, i in st.units_def.rows {
			if r.name == obj.text {
				if i < len(sel) { sel[i] = true }
				return
			}
		}
	case .Text:
		for r, i in st.units_def.rows {
			if r.name == obj.text {
				if i < len(sel) { sel[i] = true }
				return
			}
		}
	case .Type:
		if obj.type_kind == .Unit && int(obj.type_id) >= 0 && int(obj.type_id) < len(sel) {
			sel[obj.type_id] = true
		}
	case .Int, .Fixed:
		if n, ok := ival_as_num(obj); ok && n >= 0 && int(n) < len(sel) {
			sel[n] = true
		}
	case .List:
		ev := sc_eval_expr(st, side_slot, sk, obj)
		if ev.kind == .List {
			for it in ev.list {
				if it.kind == .List || ival_is_nil(it) { continue }
				sc_fill_utype_array(st, side_slot, sk, it, sel)
			}
		} else if !ival_is_nil(ev) {
			sc_fill_utype_array(st, side_slot, sk, ev, sel)
		}
		ival_destroy(&ev)
	}
}

sc_sum_uprop :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, args: []I_Val) -> I_Val {
	if len(args) < 2 { return ival_nil() }
	nu := len(st.units_def.rows)
	sel := make([dynamic]bool, nu)
	defer delete(sel)
	sc_fill_utype_array(st, side_slot, sk, args[0], &sel)

	uprop_name := ""
	uprop_name_owned := false
	defer if uprop_name_owned { delete(uprop_name) }
	uprop_val := ival_clone(args[1])
	up_owned := true
	steps := 0
	for uprop_val.kind == .Sym && sc_has_env_binding(st, uprop_val.text) && steps < 32 {
		ev, ok := init_env_get(st, uprop_val.text)
		if !ok { break }
		same := ev.kind == .Sym && ev.text == uprop_val.text
		if up_owned { ival_destroy(&uprop_val) }
		uprop_val = ev
		up_owned = true
		steps += 1
		if same { break }
	}
	if uprop_val.kind == .Text || uprop_val.kind == .Sym {
		uprop_name = strings.clone(uprop_val.text)
		uprop_name_owned = true
	}
	if up_owned { ival_destroy(&uprop_val) }
	if len(uprop_name) == 0 { return ival_nil() }
	use_pointval := uprop_name == "point-value"
	if !use_pointval {
		if _, ok := st.units_def.int_index[uprop_name]; !ok { return ival_nil() }
	}
	if side_slot < 0 || side_slot >= len(st.sides) { return ival_nil() }
	sum: i64 = 0
	if side_slot < len(st.side_lists) {
		for s32 in st.side_lists[side_slot] {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			ui := &st.units[slot]
			if !ui.used { continue }
			ut := int(ui.utype)
			if ut < 0 || ut >= nu || !sel[ut] { continue }
			if use_pointval {
				sum += i64(sc_unit_point_value(st, slot))
			} else {
				sum += itypes_get_int(&st.units_def, i32(ut), uprop_name)
			}
		}
	}
	return ival_int(sum)
}

sc_eval_sk_test :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, form: I_Val) -> I_Val {
	if ival_is_nil(form) { return ival_nil() }
	if form.kind == .List {
		if len(form.list) == 0 { return ival_nil() }
		if form.list[0].kind == .Sym && !sc_has_env_binding(st, form.list[0].text) &&
			form.list[0].text == "sum-uprop" {
			return sc_sum_uprop(st, side_slot, sk, form.list[1:])
		}
		out := ival_list()
		for it in form.list {
			append(&out.list, sc_eval_sk_test(st, side_slot, sk, it))
		}
		if len(out.list) == 0 { delete(out.list); return ival_nil() }
		res := sc_eval_expr(st, side_slot, sk, out)
		ival_destroy(&out)
		return res
	}
	if form.kind == .Sym {
		name := form.text
		if bval, ok := init_env_get(st, name); ok {
			sub := sc_eval_sk_test(st, side_slot, sk, bval)
			ival_destroy(&bval)
			ival_destroy(&sub)
			if name == "turn" {
				return ival_int(init_globals_get_int(st, "turn"))
			}
			if name == "score" {
				if !sk.keepscore { return ival_nil() }
				if sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
					return ival_int(st.sides[side_slot].scores[sk.scorenum])
				}
				return ival_int(0)
			}
			// C returns the original symbol form after the switch default.
			return ival_clone(form)
		}
		if name == "turn" {
			return ival_int(init_globals_get_int(st, "turn"))
		}
		if name == "score" {
			if !sk.keepscore { return ival_nil() }
			if sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
				return ival_int(st.sides[side_slot].scores[sk.scorenum])
			}
			return ival_int(0)
		}
		return ival_clone(form)
	}
	return sc_eval_expr(st, side_slot, sk, form)
}

sc_eval_sk_form :: proc(st: ^Init_State, side_slot: int, sk: ^I_Scorekeeper, form: I_Val) -> I_Val {
	if ival_is_nil(form) { return ival_nil() }
	if form.kind == .List {
		if len(form.list) == 0 { return ival_nil() }
		head := form.list[0]
		if head.kind == .Sym && !sc_has_env_binding(st, head.text) {
			switch head.text {
			case "if":
				cond := sc_eval_sk_test(st, side_slot, sk,
					form.list[1] if len(form.list) > 1 else ival_nil())
				cond_true := !ival_is_nil(cond)
				ival_destroy(&cond)
				if cond_true {
					if len(form.list) > 2 {
						return sc_eval_sk_form(st, side_slot, sk, form.list[2])
					}
				} else if len(form.list) > 3 {
					return sc_eval_sk_form(st, side_slot, sk, form.list[3])
				}
				return ival_nil()
			case "cond":
				for ci := 1; ci < len(form.list); ci += 1 {
					clause := form.list[ci]
					if clause.kind != .List || len(clause.list) == 0 { continue }
					testv := sc_eval_sk_test(st, side_slot, sk, clause.list[0])
					if !ival_is_nil(testv) {
						if len(clause.list) == 1 { return testv }
						ival_destroy(&testv)
						result := ival_nil()
						for bi := 1; bi < len(clause.list); bi += 1 {
							ival_destroy(&result)
							result = sc_eval_sk_form(st, side_slot, sk, clause.list[bi])
						}
						return result
					}
					ival_destroy(&testv)
				}
				return ival_nil()
			case "set-score":
				if !sk.keepscore { return ival_nil() }
				val := sc_eval_sk_test(st, side_slot, sk,
					form.list[1] if len(form.list) > 1 else ival_nil())
				if (val.kind == .Int || val.kind == .Fixed) &&
					sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
					n, _ := ival_as_num(val)
					st.sides[side_slot].scores[sk.scorenum] = n
				}
				return val
			case "add-score":
				if !sk.keepscore { return ival_nil() }
				val := sc_eval_sk_test(st, side_slot, sk,
					form.list[1] if len(form.list) > 1 else ival_nil())
				if (val.kind == .Int || val.kind == .Fixed) &&
					sk.scorenum >= 0 && int(sk.scorenum) < len(st.sides[side_slot].scores) {
					n, _ := ival_as_num(val)
					st.sides[side_slot].scores[sk.scorenum] += n
				}
				return val
			}
		}
		out := ival_list()
		for it in form.list {
			append(&out.list, sc_eval_sk_form(st, side_slot, sk, it))
		}
		if len(out.list) == 0 { delete(out.list); return ival_nil() }
		res := sc_eval_expr(st, side_slot, sk, out)
		ival_destroy(&out)
		return res
	}
	if form.kind == .Sym {
		name := form.text
		newform := ival_nil()
		if bval, ok := init_env_get(st, name); ok {
			newform = sc_eval_sk_form(st, side_slot, sk, bval)
			ival_destroy(&bval)
		}
		switch name {
		case "last-side-wins":
			sc_eval_last_side_wins(st, sk)
		case "last-alliance-wins":
			sc_eval_last_alliance_wins(st, sk)
		case "win":
			if side_slot >= 0 && side_slot < len(st.sides) && st.sides[side_slot].ingame &&
				!st.score_only_checking {
				sc_side_wins(st, side_slot, sk.id)
			}
		case "lose":
			if side_slot >= 0 && side_slot < len(st.sides) && st.sides[side_slot].ingame &&
				!st.score_only_checking {
				sc_side_loses(st, side_slot, -1, sk.id)
			}
		case "end":
			if !st.score_only_checking { sc_all_sides_draw(st) }
		case:
			ival_destroy(&newform)
			return ival_clone(form)
		}
		res := sc_eval_expr(st, side_slot, sk, newform)
		ival_destroy(&newform)
		return res
	}
	return sc_eval_expr(st, side_slot, sk, form)
}
