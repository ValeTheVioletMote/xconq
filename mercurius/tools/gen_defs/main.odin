#+feature dynamic-literals
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

// Development-time generator for Mercurius's checked-in Odin definition tables.
// Reads the untouched historical kernel/*.def files and emits stable constants
// for property defaults, globals, tables, actions, tasks, plans, and commands.
// Run from the repository root:
//   out/mercurius/bin/gen-defs [--kernel DIR] [--out FILE] [--check]

CONSTS := map[string]i64{
	"PROPLO" = -32768,
	"PROPHI" = 32767,
	"VARLO" = -2000000000,
	"VARHI" = 2000000000,
	"TABLO" = -32768,
	"TABHI" = 32767,
	"NONUTYPE" = -1,
	"NONTTYPE" = -1,
	"NONMTYPE" = -1,
	"NONATYPE" = -1,
	"MAXSIDES" = 15,
	"TRUE" = 1,
	"FALSE" = 0,
	"cellsubtype" = 0,
	"bordersubtype" = 1,
	"connectionsubtype" = 2,
	"coatingsubtype" = 3,
	"TABINT" = 0,
	"TABDICE1" = 1,
	"TABDICE2" = 2,
}

is_ident_char :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '_'
}

strip_c_comments :: proc(src: string) -> string {
	b := strings.builder_make()
	i := 0
	for i < len(src) {
		c := src[i]
		if c == '"' || c == '\'' {
			quote := c
			strings.write_byte(&b, c)
			i += 1
			for i < len(src) {
				ch := src[i]
				strings.write_byte(&b, ch)
				i += 1
				if ch == '\\' && i < len(src) {
					strings.write_byte(&b, src[i])
					i += 1
					continue
				}
				if ch == quote {
					break
				}
			}
			continue
		}
		if c == '/' && i + 1 < len(src) {
			if src[i + 1] == '*' {
				i += 2
				for i + 1 < len(src) && !(src[i] == '*' && src[i + 1] == '/') {
					i += 1
				}
				if i + 1 < len(src) {
					i += 2
				}
				strings.write_byte(&b, ' ')
				continue
			}
			if src[i + 1] == '/' {
				i += 2
				for i < len(src) && src[i] != '\n' {
					i += 1
				}
				strings.write_byte(&b, ' ')
				continue
			}
		}
		strings.write_byte(&b, c)
		i += 1
	}
	return strings.to_string(b)
}

// Extract the text between matching parens starting at body_start (just after
// an opening '('), respecting strings, chars, and nested parentheses.
macro_body_end :: proc(src: string, body_start: int) -> int {
	depth := 1
	i := body_start
	for i < len(src) {
		c := src[i]
		if c == '"' || c == '\'' {
			quote := c
			i += 1
			for i < len(src) {
				ch := src[i]
				i += 1
				if ch == '\\' && i < len(src) {
					i += 1
					continue
				}
				if ch == quote {
					break
				}
			}
			continue
		}
		if c == '(' {
			depth += 1
		} else if c == ')' {
			depth -= 1
			if depth == 0 {
				return i
			}
		}
		i += 1
	}
	return -1
}

trim_arg :: proc(s: string) -> string {
	return strings.trim_space(s)
}

split_top_args :: proc(body: string) -> [dynamic]string {
	out := make([dynamic]string)
	depth := 0
	start := 0
	i := 0
	for i < len(body) {
		c := body[i]
		if c == '"' || c == '\'' {
			quote := c
			i += 1
			for i < len(body) {
				ch := body[i]
				i += 1
				if ch == '\\' && i < len(body) {
					i += 1
					continue
				}
				if ch == quote {
					break
				}
			}
			continue
		}
		if c == '(' {
			depth += 1
		} else if c == ')' {
			depth -= 1
		} else if c == ',' && depth == 0 {
			append(&out, trim_arg(body[start:i]))
			start = i + 1
		}
		i += 1
	}
	append(&out, trim_arg(body[start:]))
	return out
}

parse_macro_calls :: proc(src: string, marker: string) -> [dynamic][dynamic]string {
	out := make([dynamic][dynamic]string)
	pos := 0
	for {
		rel := strings.index(src[pos:], marker)
		if rel < 0 {
			break
		}
		at := pos + rel
		if at > 0 && is_ident_char(src[at - 1]) {
			pos = at + 1
			continue
		}
		body_start := at + len(marker)
		end := macro_body_end(src, body_start)
		if end < 0 {
			break
		}
		append(&out, split_top_args(src[body_start:end]))
		pos = end + 1
	}
	return out
}

parse_c_string :: proc(arg: string) -> (string, bool) {
	s := strings.trim_space(arg)
	if len(s) < 2 || s[0] != '"' || s[len(s) - 1] != '"' {
		return "", false
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	i := 1
	limit := len(s) - 1
	for i < limit {
		c := s[i]
		if c != '\\' {
			strings.write_byte(&b, c)
			i += 1
			continue
		}
		i += 1
		if i >= limit {
			strings.write_byte(&b, '\\')
			break
		}
		switch s[i] {
		case 'n':
			strings.write_byte(&b, '\n')
		case 'r':
			strings.write_byte(&b, '\r')
		case 't':
			strings.write_byte(&b, '\t')
		case '0':
			strings.write_byte(&b, 0)
		case '\\':
			strings.write_byte(&b, '\\')
		case '"':
			strings.write_byte(&b, '"')
		case '\'':
			strings.write_byte(&b, '\'')
		case:
			strings.write_byte(&b, s[i])
		}
		i += 1
	}
	return strings.clone(strings.to_string(b)), true
}

value_string :: proc(arg: string) -> (string, bool) {
	t := strings.trim_space(arg)
	if strings.has_prefix(t, "\"") {
		return parse_c_string(t)
	}
	return strings.clone(t), true
}

parse_const_num :: proc(arg: string) -> (i64, bool) {
	t := strings.trim_space(arg)
	if v, ok := CONSTS[t]; ok {
		return v, true
	}
	return strconv.parse_i64_of_base(t, 10)
}

write_odin_string :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '\\':
			strings.write_string(b, "\\\\")
		case '"':
			strings.write_string(b, "\\\"")
		case '\n':
			strings.write_string(b, "\\n")
		case '\r':
			strings.write_string(b, "\\r")
		case '\t':
			strings.write_string(b, "\\t")
		case:
			strings.write_byte(b, c)
		}
	}
	strings.write_byte(b, '"')
}

write_str_value :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '{')
	write_odin_string(b, s)
	strings.write_byte(b, '}')
}

emit_props :: proc(out: ^strings.Builder, label, file, prefix: string, is_var: bool) {
	data, err := os.read_entire_file(file, context.allocator)
	if err != nil {
		fmt.eprintf("cannot read %s: %s\n", file, os.error_string(err))
		os.exit(1)
	}
	src := strip_c_comments(string(data))
	delete(data)

	ints := make([dynamic]string)
	strs := make([dynamic]string)
	lists := make([dynamic]string)
	// Each prefix macro has a concrete _I, _S, or _L suffix.
	suffixes := []string{"I", "S", "L"}
	for suffix in suffixes {
		marker := fmt.aprintf("DEF_%s_%s(", prefix, suffix)
		calls := parse_macro_calls(src, marker)
		for args in calls {
			if len(args) == 0 {
				continue
			}
			name, nok := parse_c_string(args[0])
			if !nok {
				fmt.eprintf("bad property name in %s: %s\n", file, args[0])
				os.exit(1)
			}
			if suffix == "I" {
				idx := 5
				if is_var {
					idx = 6
				}
				if idx >= len(args) {
					fmt.eprintf("short int property macro %s\n", name)
					os.exit(1)
				}
				val, vok := parse_const_num(args[idx])
				if !vok {
					fmt.eprintf("bad int default for %s: %s\n", name, args[idx])
					os.exit(1)
				}
				sb := strings.builder_make()
				strings.write_string(&sb, "{name = ")
				write_odin_string(&sb, strings.clone(name))
				fmt.sbprintf(&sb, ", value = %d}", val)
				append(&ints, strings.to_string(sb))
			} else if suffix == "S" {
				idx := 4
				if is_var {
					idx = 5
				}
				if idx >= len(args) {
					fmt.eprintf("short str property macro %s\n", name)
					os.exit(1)
				}
				val, vok := parse_c_string(args[idx])
				if !vok {
					fmt.eprintf("bad str default for %s: %s\n", name, args[idx])
					os.exit(1)
				}
				sb := strings.builder_make()
				strings.write_string(&sb, "{name = ")
				write_odin_string(&sb, strings.clone(name))
				strings.write_string(&sb, ", value = ")
				write_odin_string(&sb, val)
				strings.write_byte(&sb, '}')
				append(&strs, strings.to_string(sb))
			} else {
				sb := strings.builder_make()
				write_odin_string(&sb, strings.clone(name))
				append(&lists, strings.to_string(sb))
			}
		}
		delete(marker)
	}

	strings.write_string(out, label)
	strings.write_string(out, "_INT_DEFAULTS := [?]Property_Default_Int{\n")
	for row in ints {
		strings.write_string(out, "\t")
		strings.write_string(out, row)
		strings.write_string(out, ",\n")
	}
	strings.write_string(out, "}\n\n")
	strings.write_string(out, label)
	strings.write_string(out, "_STR_DEFAULTS := [?]Property_Default_Str{\n")
	for row in strs {
		strings.write_string(out, "\t")
		strings.write_string(out, row)
		strings.write_string(out, ",\n")
	}
	strings.write_string(out, "}\n\n")
	strings.write_string(out, label)
	strings.write_string(out, "_LISP_PROPS := [?]string{\n")
	for row in lists {
		strings.write_string(out, "\t")
		strings.write_string(out, row)
		strings.write_string(out, ",\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_tables :: proc(out: ^strings.Builder, file: string) {
	data, err := os.read_entire_file(file, context.allocator)
	if err != nil {
		fmt.eprintf("cannot read %s: %s\n", file, os.error_string(err))
		os.exit(1)
	}
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "TABLE_DEFS := [?]Table_Def{\n")
	pos := 0
	for {
		rel := strings.index(src[pos:], "DEF_")
		if rel < 0 {
			break
		}
		at := pos + rel
		if at > 0 && is_ident_char(src[at - 1]) {
			pos = at + 1
			continue
		}
		if at + 13 > len(src) {
			break
		}
		c1 := src[at + 4]
		c2 := src[at + 5]
		if !(c1 >= 'A' && c1 <= 'Z' && c2 >= 'A' && c2 <= 'Z') ||
		   !strings.has_prefix(src[at + 6:], "_TABLE(") {
			pos = at + 4
			continue
		}
		body_start := at + 13
		end := macro_body_end(src, body_start)
		if end < 0 {
			break
		}
		args := split_top_args(src[body_start:end])
		pos = end + 1
		if len(args) < 9 {
			continue
		}
		name, nok := parse_c_string(args[0])
		if !nok {
			continue
		}
		lo, lok := parse_const_num(args[5])
		dflt, dok := parse_const_num(args[6])
		hi, hok := parse_const_num(args[7])
		vt, vok := parse_const_num(args[8])
		if !lok || !dok || !hok || !vok {
			fmt.eprintf("bad table numeric fields for %s\n", name)
			os.exit(1)
		}
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, strings.clone(name))
		fmt.sbprintf(out, ", c1 = '%c', c2 = '%c', valtype = %d, dflt = %d, lo = %d, hi = %d", c1, c2, vt, dflt, lo, hi)
		strings.write_string(out, "},\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_actions :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "ACTION_DEFS := [?]Action_Def{\n")
	for args in parse_macro_calls(src, "DEF_ACTION(") {
		if len(args) < 3 {
			continue
		}
		name, _ := value_string(args[0])
		argtypes, _ := value_string(args[2])
		doc := ""
		if len(args) > 8 {
			doc, _ = value_string(args[8])
		}
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, strings.clone(name))
		strings.write_string(out, ", argtypes = ")
		write_odin_string(out, argtypes)
		strings.write_string(out, ", doc = ")
		write_odin_string(out, doc)
		strings.write_string(out, "},\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_tasks :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "TASK_DEFS := [?]Task_Def{\n")
	for args in parse_macro_calls(src, "DEF_TASK(") {
		if len(args) < 4 {
			continue
		}
		name, _ := value_string(args[0])
		dname, _ := value_string(args[1])
		argtypes, _ := value_string(args[3])
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, strings.clone(name))
		strings.write_string(out, ", display_name = ")
		write_odin_string(out, dname)
		strings.write_string(out, ", argtypes = ")
		write_odin_string(out, argtypes)
		strings.write_string(out, "},\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_plans :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "PLAN_DEFS := [?]string{\n")
	for args in parse_macro_calls(src, "DEF_PLAN(") {
		if len(args) < 1 {
			continue
		}
		name, _ := value_string(args[0])
		strings.write_string(out, "\t")
		write_odin_string(out, name)
		strings.write_string(out, ",\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_goals :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "GOAL_DEFS := [?]Goal_Def{\n")
	for args in parse_macro_calls(src, "DEF_GOAL(") {
		if len(args) < 4 {
			continue
		}
		name, _ := value_string(args[0])
		dname, _ := value_string(args[1])
		argtypes, _ := value_string(args[3])
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, strings.clone(name))
		strings.write_string(out, ", display_name = ")
		write_odin_string(out, dname)
		strings.write_string(out, ", argtypes = ")
		write_odin_string(out, argtypes)
		strings.write_string(out, "},\n")
	}
	strings.write_string(out, "}\n\n")
}

emit_commands :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "COMMAND_DEFS := [?]Command_Def{\n")
	seen := make(map[string]bool)
	for args in parse_macro_calls(src, "DEF_CMD(") {
		if len(args) < 4 {
			continue
		}
		name, _ := value_string(args[1])
		if seen[name] {
			continue
		}
		seen[name] = true
		key := strings.clone(args[0])
		handler := strings.clone(args[2])
		help_text, _ := value_string(args[3])
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, name)
		strings.write_string(out, ", key = ")
		write_odin_string(out, key)
		strings.write_string(out, ", handler = ")
		write_odin_string(out, handler)
		strings.write_string(out, ", help = ")
		write_odin_string(out, help_text)
		strings.write_string(out, "},\n")
	}
	strings.write_string(out, "}\n")
}

emit_hevts :: proc(out: ^strings.Builder, file: string) {
	data, _ := os.read_entire_file(file, context.allocator)
	src := strip_c_comments(string(data))
	delete(data)
	strings.write_string(out, "HEVT_DEFS := [?]Hevt_Def{\n")
	idx := 0
	for args in parse_macro_calls(src, "DEF_HEVT(") {
		if len(args) < 3 {
			continue
		}
		name, _ := value_string(args[0])
		code := strings.clone(args[1])
		descs, _ := value_string(args[2])
		strings.write_string(out, "\t{name = ")
		write_odin_string(out, strings.clone(name))
		strings.write_string(out, ", code = ")
		write_odin_string(out, code)
		strings.write_string(out, ", datadescs = ")
		write_odin_string(out, descs)
		strings.write_string(out, "},\n")
		idx += 1
	}
	strings.write_string(out, "}\n\n")
	// Stable result-code constants derived from the historical enum order.
	idx = 0
	for args in parse_macro_calls(src, "DEF_HEVT(") {
		if len(args) < 3 {
			continue
		}
		code := strings.trim_space(args[1])
		if strings.has_prefix(code, "A_") {
			rest := code[2:]
			fmt.sbprintf(out, "RESULT_%s :: i32(%d)\n", rest, idx)
		}
		idx += 1
	}
}

join_file :: proc(kernel_dir, name: string) -> string {
	p, _ := os.join_path({kernel_dir, name}, context.allocator)
	return p
}

generate :: proc(kernel_dir: string) -> string {
	out := strings.builder_make()
	strings.write_string(&out, "// @generated by mercurius/tools/gen_defs from kernel/*.def\n")
	strings.write_string(&out, "// Do not edit by hand; run mercurius/scripts/gen-defs.sh.\n\n")
	strings.write_string(&out, "package gdl\n\n")
	strings.write_string(&out, "Property_Default_Int :: struct { name: string, value: i64 }\n")
	strings.write_string(&out, "Property_Default_Str :: struct { name: string, value: string }\n")
	strings.write_string(&out, "Table_Def :: struct { name: string, c1, c2: u8, valtype: u8, dflt, lo, hi: i64 }\n")
	strings.write_string(&out, "Action_Def :: struct { name, argtypes, doc: string }\n")
	strings.write_string(&out, "Task_Def :: struct { name, display_name, argtypes: string }\n")
	strings.write_string(&out, "Goal_Def :: struct { name, display_name, argtypes: string }\n")
	strings.write_string(&out, "Command_Def :: struct { name, key, handler, help: string }\n")
	strings.write_string(&out, "Hevt_Def :: struct { name, code, datadescs: string }\n\n")

	emit_props(&out, "GLOBAL", join_file(kernel_dir, "gvar.def"), "VAR", true)
	emit_props(&out, "TERRAIN", join_file(kernel_dir, "ttype.def"), "TPROP", false)
	emit_props(&out, "UNIT", join_file(kernel_dir, "utype.def"), "UPROP", false)
	emit_props(&out, "MATERIAL", join_file(kernel_dir, "mtype.def"), "MPROP", false)
	emit_props(&out, "ADVANCE", join_file(kernel_dir, "atype.def"), "APROP", false)
	emit_tables(&out, join_file(kernel_dir, "table.def"))
	emit_actions(&out, join_file(kernel_dir, "action.def"))
	emit_tasks(&out, join_file(kernel_dir, "task.def"))
	emit_goals(&out, join_file(kernel_dir, "goal.def"))
	emit_plans(&out, join_file(kernel_dir, "plan.def"))
	emit_commands(&out, join_file(kernel_dir, "cmd.def"))
	emit_hevts(&out, join_file(kernel_dir, "history.def"))
	return strings.to_string(out)
}

main :: proc() {
	kernel_dir := "kernel"
	out_path := "mercurius/gdl/defs_generated.odin"
	check := false
	for i := 1; i < len(os.args); i += 1 {
		switch os.args[i] {
		case "--kernel":
			if i + 1 >= len(os.args) { os.exit(2) }
			i += 1
			kernel_dir = os.args[i]
		case "--out":
			if i + 1 >= len(os.args) { os.exit(2) }
			i += 1
			out_path = os.args[i]
		case "--check":
			check = true
		case:
			fmt.eprintf("unknown option: %s\n", os.args[i])
			os.exit(2)
		}
	}
	text := generate(kernel_dir)
	if check {
		existing, err := os.read_entire_file(out_path, context.allocator)
		if err != nil {
			fmt.eprintf("cannot read %s: %s\n", out_path, os.error_string(err))
			os.exit(1)
		}
		if string(existing) != text {
			fmt.eprintf("generated definitions differ from %s\n", out_path)
			os.exit(1)
		}
		fmt.println("OK: generated definitions match kernel/*.def")
		return
	}
	err := os.write_entire_file(out_path, text)
	if err != nil {
		fmt.eprintf("cannot write %s: %s\n", out_path, os.error_string(err))
		os.exit(1)
	}
	fmt.printf("wrote %s\n", out_path)
}
