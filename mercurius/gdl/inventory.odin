package gdl

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// Definition inventory generated from the untouched historical kernel/*.def
// files. This is the M0 coverage ledger: every action, task, plan, command,
// table, and property symbol that exists in the historical kernel is listed
// with its Mercurius milestone owner.
Inventory_Row :: struct {
	kind:   string,
	name:   string,
	source: string,
	owner:  string,
}

inventory_spec :: struct {
	file:   string,
	marker: string,
	kind:   string,
}

INVENTORY_SPECS :: []inventory_spec{
	{"action.def", "DEF_ACTION(", "action"},
	{"task.def", "DEF_TASK(", "task"},
	{"plan.def", "DEF_PLAN(", "plan"},
	{"table.def", "DEF_", "table"},
	{"cmd.def", "DEF_CMD(", "command"},
	{"utype.def", "DEF_UPROP_", "unit-property"},
	{"ttype.def", "DEF_TPROP_", "terrain-property"},
	{"mtype.def", "DEF_MPROP_", "material-property"},
	{"atype.def", "DEF_APROP_", "advance-property"},
	{"gvar.def", "DEF_VAR_", "global"},
}

ci_char :: proc(c: byte) -> byte {
	if c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}

ci_has :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 {
		return true
	}
	if len(needle) > len(haystack) {
		return false
	}
	for i := 0; i <= len(haystack) - len(needle); i += 1 {
		ok := true
		for j := 0; j < len(needle); j += 1 {
			if ci_char(haystack[i + j]) != ci_char(needle[j]) {
				ok = false
				break
			}
		}
		if ok {
			return true
		}
	}
	return false
}

ci_starts :: proc(s, prefix: string) -> bool {
	if len(prefix) > len(s) {
		return false
	}
	for i := 0; i < len(prefix); i += 1 {
		if ci_char(s[i]) != ci_char(prefix[i]) {
			return false
		}
	}
	return true
}

ci_has_any :: proc(s: string, needles: ..string) -> bool {
	for n in needles {
		if ci_has(s, n) {
			return true
		}
	}
	return false
}

owner_action :: proc(name: string) -> string {
	if name == "none" {
		return "M4"
	}
	if name == "move" || name == "enter" {
		return "M5"
	}
	if name == "attack" || name == "overrun" || name == "fire-at" ||
	   name == "fire-into" || name == "capture" || name == "detonate" {
		return "M6"
	}
	if name == "produce" || name == "extract" || name == "transfer" ||
	   name == "develop" || name == "toolup" || name == "create-in" ||
	   name == "create-at" || name == "build" || name == "repair" ||
	   name == "disband" || name == "change-type" {
		return "M7"
	}
	if name == "change-side" {
		return "M9"
	}
	if name == "alter-terrain" || name == "add-terrain" || name == "remove-terrain" {
		return "M14"
	}
	return "M4"
}

owner_task :: proc(name: string) -> string {
	if name == "none" {
		return "M4"
	}
	if name == "move-dir" || name == "move-to" || name == "occupy" ||
	   name == "pickup" || name == "collect" || name == "resupply" ||
	   name == "sentry" {
		return "M5"
	}
	if name == "hit-pos" || name == "hit-unit" || name == "capture" {
		return "M6"
	}
	if name == "build" || name == "construct" || name == "develop" ||
	   name == "disband" || name == "produce" || name == "repair" {
		return "M7"
	}
	return "M4"
}

owner_rule :: proc(name: string) -> string {
	if ci_starts(name, "ai-") || ci_has(name, "-ai-") {
		return "M11"
	}
	if ci_has_any(name, "see-", "vision", "spy", "coverage", "lose-track",
	              "already-seen", "looks-like") {
		return "M10"
	}
	if ci_has_any(name, "hit", "damage", "attack", "defend", "fire-", "fire",
	              "capture", "detonat", "retreat", "withdraw", "protection",
	              "counter", "cxp", "wound", "wreck", "destruction", "garrison",
	              "scuttle", "occupant-combat", "occupant-escape") {
		return "M6"
	}
	if ci_has_any(name, "produce", "production", "build", "repair", "develop",
	              "toolup", "tp-", "cp-", "material", "consumption", "supply",
	              "storage", "treasury", "advance", "tech", "research", "recycle",
	              "productivity", "change-type", "create", "disband", "load",
	              "unload", "extract", "conversion", "constructor-absorbed",
	              "complete-occs", "incomplete-occs") {
		return "M7"
	}
	if ci_has_any(name, "mp-", "move", "enter", "leave", "traverse", "zoc",
	              "border", "connection", "coating", "road", "river", "capacity",
	              "size", "ferry", "bridge", "vanishes", "favored",
	              "terrain-density", "adjacent-terrain", "unit-separation",
	              "stack-order", "drawable", "altitude", "maze-", "elevation",
	              "wet-percentile", "country-", "occurrence", "subtype", "liquid") {
		return "M5"
	}
	if ci_has_any(name, "weather", "wind", "cloud", "temperature", "season",
	              "sun", "night", "appear", "disappear", "accident", "attrition",
	              "growth", "leak", "people", "feature", "date", "turn", "revolt",
	              "surrender", "morale", "opinion", "tracking", "fate") {
		return "M8"
	}
	if ci_has_any(name, "score", "plan", "doctrine", "agreement", "trust",
	              "trade", "advantage", "goal", "standing", "event", "notice",
	              "message", "player", "side") {
		return "M9"
	}
	return "M3"
}

owner_for :: proc(kind, name: string) -> string {
	switch kind {
	case "action":
		return owner_action(name)
	case "task":
		return owner_task(name)
	case "plan", "command":
		return "M9" if kind == "plan" else "M4"
	case:
		return owner_rule(name)
	}
}

quoted_name_from_line :: proc(line: string) -> (string, bool) {
	q := strings.index_byte(line, '"')
	if q < 0 {
		return "", false
	}
	rest := line[q + 1:]
	e := strings.index_byte(rest, '"')
	if e < 0 {
		return "", false
	}
	return rest[:e], true
}

inventory_has :: proc(rows: []Inventory_Row, kind, name: string) -> bool {
	for r in rows {
		if r.kind == kind && r.name == name {
			return true
		}
	}
	return false
}

inventory_less :: proc(a, b: Inventory_Row) -> bool {
	if a.kind != b.kind {
		return a.kind < b.kind
	}
	return a.name < b.name
}

// kernel_inventory reads the historical definitions without modifying them.
// Unknown/duplicate commands are deduplicated by (kind, name), matching the
// historical DTD-style macro inventory behavior.
kernel_inventory :: proc(kernel_dir: string) -> (rows: [dynamic]Inventory_Row, err: string) {
	for spec in INVENTORY_SPECS {
		path, jerr := os.join_path({kernel_dir, spec.file}, context.allocator)
		if jerr != nil {
			return rows, fmt.tprintf("cannot join %s: %s", spec.file, os.error_string(jerr))
		}
		defer delete(path)
		data, rerr := os.read_entire_file(path, context.allocator)
		if rerr != nil {
			return rows, fmt.tprintf("cannot read %s: %s", path, os.error_string(rerr))
		}
		text := string(data)
		it := text
		for raw in strings.split_lines_iterator(&it) {
			line := strings.trim_left_space(raw)
			if !strings.has_prefix(line, spec.marker) {
				continue
			}
			if spec.kind == "table" && !strings.contains(line, "_TABLE(") {
				continue
			}
			name, ok := quoted_name_from_line(line)
			if !ok {
				continue
			}
			if inventory_has(rows[:], spec.kind, name) {
				continue
			}
			name_clone := strings.clone(name)
			source := fmt.aprintf("kernel/%s", spec.file)
			append(&rows, Inventory_Row{
				kind = spec.kind,
				name = name_clone,
				source = source,
				owner = owner_for(spec.kind, name),
			})
		}
		delete(data)
	}
	if len(rows) == 0 {
		return rows, "kernel inventory is empty"
	}
	slice.sort_by(rows[:], inventory_less)
	return rows, ""
}

inventory_counts :: proc(rows: []Inventory_Row) -> string {
	// Stable category order independent of sorted rows.
	kinds := []string{
		"action", "task", "plan", "command", "table", "unit-property",
		"terrain-property", "material-property", "advance-property", "global",
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	first := true
	for kind in kinds {
		n := 0
		for r in rows {
			if r.kind == kind {
				n += 1
			}
		}
		if !first {
			strings.write_byte(&b, ' ')
		}
		first = false
		strings.write_string(&b, kind)
		strings.write_byte(&b, '=')
		strings.write_int(&b, n)
	}
	return strings.clone(strings.to_string(b))
}

inventory_destroy :: proc(rows: ^[dynamic]Inventory_Row) {
	for r in rows^ {
		delete(r.name)
		delete(r.source)
	}
	delete(rows^)
	rows^ = nil
}

write_inventory :: proc(rows: []Inventory_Row, out_path: string) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for r in rows {
		strings.write_string(&b, r.kind)
		strings.write_byte(&b, '\t')
		strings.write_string(&b, r.name)
		strings.write_byte(&b, '\t')
		strings.write_string(&b, r.source)
		strings.write_byte(&b, '\t')
		strings.write_string(&b, r.owner)
		strings.write_byte(&b, '\n')
	}
	text := strings.to_string(b)
	if out_path != "" {
		werr := os.write_entire_file(out_path, text)
		if werr != nil {
			return fmt.tprintf("cannot write %s: %s", out_path, os.error_string(werr))
		}
	} else {
		fmt.print(text)
	}
	return ""
}
