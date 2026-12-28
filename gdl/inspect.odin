package gdl

import "core:fmt"
import "core:strings"

// M14 auxiliary GDL/IMF inspection and canonicalization tools. Validation is
// deterministic and bounded, and canonical output reuses the historical GDL
// reader's formatter.

GDL_Stats :: struct {
	forms:   int,
	lists:   int,
	atoms:   int,
	symbols: int,
	strings: int,
	numbers: int,
	fixed:   int,
	dice:    int,
	max_depth: int,
}

gdl_stats_collect :: proc(e: Expr, depth: int, st: ^GDL_Stats) {
	if depth > st.max_depth { st.max_depth = depth }
	if e.kind == .List {
		st.lists += 1
		for it in e.items { gdl_stats_collect(it, depth + 1, st) }
		return
	}
	st.atoms += 1
	switch e.atom.kind {
	case .Symbol: st.symbols += 1
	case .String: st.strings += 1
	case .Number: st.numbers += 1
	case .Fixed:  st.fixed += 1
	case .Dice:   st.dice += 1
	}
}

gdl_stats_parsed :: proc(p: ^Parsed_Source) -> GDL_Stats {
	st := GDL_Stats{forms = len(p.exprs)}
	for e in p.exprs { gdl_stats_collect(e, 1, &st) }
	return st
}

GDL_Inspect_Result :: struct {
	summary: string, // owned
	canonical: string, // owned
	err: string, // owned; empty ok
}

gdl_inspect_file :: proc(path: string) -> GDL_Inspect_Result {
	return gdl_inspect_file_label(path, path)
}

gdl_inspect_file_label :: proc(label, path: string) -> GDL_Inspect_Result {
	res := GDL_Inspect_Result{}
	parsed := parse_file(path)
	defer parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		res.err = fmt.aprintf("%s:%d:%d: error: %s", d.source, d.span.line, d.span.col, d.message)
		return res
	}
	st := gdl_stats_parsed(&parsed)
	res.summary = fmt.aprintf(
		"gdl file=%s forms=%d lists=%d atoms=%d symbols=%d strings=%d numbers=%d fixed=%d dice=%d max-depth=%d malformed=0",
		label, st.forms, st.lists, st.atoms, st.symbols, st.strings,
		st.numbers, st.fixed, st.dice, st.max_depth,
	)
	res.canonical = format_exprs(parsed.exprs[:])
	return res
}

gdl_inspect_result_destroy :: proc(r: ^GDL_Inspect_Result) {
	if len(r.summary) > 0 { delete(r.summary) }
	if len(r.canonical) > 0 { delete(r.canonical) }
	if len(r.err) > 0 { delete(r.err) }
	r^ = {}
}

// ---- IMF semantic validation ----

IMF_Stats :: struct {
	forms:    int,
	images:   int,
	notes:    int,
	families: int,
}

IMF_Inspect_Result :: struct {
	summary:   string, // owned
	canonical: string, // owned
	err:       string, // owned
	stats:     IMF_Stats,
}

imf_valid_name :: proc(name: string) -> bool {
	if len(name) == 0 || len(name) > 254 { return false }
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		alnum := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		if !alnum && !(i > 0 && c == '-') { return false }
	}
	return true
}

imf_int_expr :: proc(e: Expr) -> (i64, bool) {
	if e.kind != .Atom { return 0, false }
	switch e.atom.kind {
	case .Number: return e.atom.number, true
	case .Fixed: return e.atom.number / 100, true
	case .Symbol, .String, .Dice: return 0, false
	}
	return 0, false
}

imf_hex_data_valid :: proc(s: string) -> bool {
	digits := 0
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '/' { continue }
		ok := (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
		if !ok { return false }
		digits += 1
	}
	return digits % 2 == 0
}

imf_validate_image :: proc(size: Expr, parts: []Expr, stats: ^IMF_Stats) -> string {
	items := size.items
	if len(items) < 2 { return strings.clone("image size requires width and height") }
	w, wok := imf_int_expr(items[0])
	h, hok := imf_int_expr(items[1])
	if !wok || !hok { return strings.clone("image size dimensions must be numeric") }
	if w <= 0 || h <= 0 || w > 16384 || h > 16384 || w * h > 16 * 1024 * 1024 {
		return fmt.aprintf("invalid image dimensions %dd%d", w, h)
	}
	for i := 2; i < len(items); i += 1 {
		if items[i].kind != .Atom { return strings.clone("malformed image size specification") }
		switch items[i].atom.kind {
		case .Number, .Fixed:
			// Historical reader ignores trailing numeric size qualifiers.
		case .Symbol:
			switch items[i].atom.text {
			case "tile", "terrain", "connection", "border", "transition":
			case:
				return fmt.aprintf("unknown image size flag %q", items[i].atom.text)
			}
		case .String, .Dice:
			return strings.clone("image size flag must be a symbol or number")
		}
	}
	// 1x1 color form: three raw channel values or a single color name.
	if w == 1 && h == 1 {
		for part in parts {
			if part.kind == .List { return imf_validate_part(part, w, h) }
		}
		if len(parts) == 1 {
			nm, nok := expr_symbol_or_string(parts[0])
			if !nok || len(nm) == 0 { return strings.clone("invalid 1x1 color name") }
		} else if len(parts) == 3 {
			for part in parts {
				if _, ok := imf_int_expr(part); !ok {
					return strings.clone("1x1 color channels must be numeric")
				}
			}
		} else {
			return strings.clone("1x1 color requires a name or three channel values")
		}
		stats.images += 1
		return ""
	}
	for part in parts {
		if part.kind != .List || len(part.items) == 0 {
			return strings.clone("image part must be a list")
		}
		perr := imf_validate_part(part, w, h)
		if perr != "" { return perr }
	}
	stats.images += 1
	return ""
}

imf_validate_part :: proc(part: Expr, w, h: i64) -> string {
	head := part.items[0]
	if head.kind != .Atom || head.atom.kind != .Symbol {
		return strings.clone("image part head must be a symbol")
	}
	name := head.atom.text
	switch name {
	case "mono", "mask", "color", "file":
		rest := part.items[1:]
		idx := 0
		for idx < len(rest) {
			if rest[idx].kind != .List || len(rest[idx].items) == 0 { break }
			prop := rest[idx]
			ph := prop.items[0]
			if ph.kind != .Atom || ph.atom.kind != .Symbol {
				return strings.clone("image subproperty head must be a symbol")
			}
			switch ph.atom.text {
			case "actual":
				if len(prop.items) != 3 { return strings.clone("actual requires width and height") }
				aw, aok := imf_int_expr(prop.items[1])
				ah, ahok := imf_int_expr(prop.items[2])
				if !aok || !ahok || aw <= 0 || ah <= 0 || aw > w || ah > h {
					return strings.clone("invalid actual image size")
				}
			case "pixel-size":
				if len(prop.items) != 2 { return strings.clone("pixel-size requires one value") }
				ps, pok := imf_int_expr(prop.items[1])
				if !pok || (ps != 1 && ps != 2 && ps != 4 && ps != 8) {
					return strings.clone("invalid pixel-size")
				}
			case "palette":
			case:
				return fmt.aprintf("unknown image subproperty %q", ph.atom.text)
			}
			idx += 1
		}
		if name == "color" || name == "mono" || name == "mask" {
			for idx < len(rest) {
				d := rest[idx]
				if d.kind == .Atom && d.atom.kind == .String {
					if !imf_hex_data_valid(d.atom.text) {
						return strings.clone("invalid hex data in image data list")
					}
				} else if d.kind == .Atom && d.atom.kind == .Symbol && d.atom.text == "nil" {
				} else {
					return strings.clone("image data list contains non-string")
				}
				idx += 1
			}
		}
	case "embed":
		if len(part.items) < 2 { return strings.clone("embed requires a name") }
		e := part.items[1]
		if e.kind != .Atom || (e.atom.kind != .String && e.atom.kind != .Symbol) {
			return strings.clone("embed name must be a string or symbol")
		}
	case "embed-at":
		if len(part.items) != 3 { return strings.clone("embed-at requires x and y") }
		x, xok := imf_int_expr(part.items[1])
		y, yok := imf_int_expr(part.items[2])
		if !xok || !yok || x < 0 || y < 0 || x > 32767 || y > 32767 {
			return strings.clone("invalid embed-at coordinates")
		}
	case "embed-size":
		if len(part.items) != 3 { return strings.clone("embed-size requires width and height") }
		ew, ewok := imf_int_expr(part.items[1])
		eh, ehok := imf_int_expr(part.items[2])
		if !ewok || !ehok || ew <= 0 || eh <= 0 || ew > 32767 || eh > 32767 {
			return strings.clone("invalid embed-size")
		}
	case "hexgrid":
		if len(part.items) != 3 { return strings.clone("hexgrid requires x and y") }
		hx, hxok := imf_int_expr(part.items[1])
		hy, hyok := imf_int_expr(part.items[2])
		if !hxok || !hyok || hx < 0 || hy < 0 || hx > 4096 || hy > 4096 || hx * hy > 4096 {
			return strings.clone("invalid hexgrid")
		}
	case "x":
		if len(part.items) < 2 { return strings.clone("x requires subimage count") }
		n, nok := imf_int_expr(part.items[1])
		if !nok || n < 0 || n > 4096 { return strings.clone("invalid subimage count") }
		if len(part.items) >= 4 {
			sx, sxok := imf_int_expr(part.items[2])
			sy, syok := imf_int_expr(part.items[3])
			if !sxok || !syok || sx < -32768 || sx > 32767 || sy < -32768 || sy > 32767 {
				return strings.clone("invalid subimage offset")
			}
		} else if len(part.items) != 2 {
			return strings.clone("malformed x property")
		}
	case "notes":
		if len(part.items) < 2 { return strings.clone("notes requires a value") }
	case:
		return fmt.aprintf("unknown image property %q", name)
	}
	return ""
}

imf_validate_source :: proc(label, text: string) -> (stats: IMF_Stats, err: string) {
	parsed := parse_source(label, text)
	defer parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		return stats, fmt.aprintf("%s:%d:%d: error: %s", d.source, d.span.line, d.span.col, d.message)
	}
	seen_names := make(map[string]bool)
	defer delete(seen_names)
	for e in parsed.exprs {
		if e.kind != .List || len(e.items) < 2 {
			return stats, strings.clone("IMF top-level form must be (imf \"name\" ...)")
		}
		head := e.items[0]
		if head.kind != .Atom || head.atom.kind != .Symbol || head.atom.text != "imf" {
			return stats, strings.clone("IMF top-level form must start with imf")
		}
		name_expr := e.items[1]
		if name_expr.kind != .Atom || name_expr.atom.kind != .String {
			return stats, strings.clone("image family name must be a string")
		}
		if !imf_valid_name(name_expr.atom.text) {
			return stats, fmt.aprintf("invalid image family name %q", name_expr.atom.text)
		}
		if !seen_names[name_expr.atom.text] {
			seen_names[name_expr.atom.text] = true
			stats.families += 1
		}
		stats.forms += 1
		for ci := 2; ci < len(e.items); ci += 1 {
			clause := e.items[ci]
			if clause.kind != .List || len(clause.items) == 0 {
				return stats, strings.clone("bogus image family clause")
			}
			if clause.items[0].kind == .Atom && clause.items[0].atom.kind == .Symbol {
				if clause.items[0].atom.text != "notes" {
					return stats, fmt.aprintf("unknown image family property %q", clause.items[0].atom.text)
				}
				if len(clause.items) < 2 { return stats, strings.clone("notes requires a value") }
				stats.notes += 1
				continue
			}
			if clause.items[0].kind == .List {
				size := clause.items[0]
				if len(size.items) == 0 {
					return stats, strings.clone("empty image size specification")
				}
				perr := imf_validate_image(size, clause.items[1:], &stats)
				if perr != "" { return stats, perr }
				continue
			}
			return stats, strings.clone("clause is neither image nor family property")
		}
	}
	return stats, ""
}

imf_inspect_file :: proc(path: string) -> IMF_Inspect_Result {
	return imf_inspect_file_label(path, path)
}

imf_inspect_file_label :: proc(label, path: string) -> IMF_Inspect_Result {
	res := IMF_Inspect_Result{}
	parsed := parse_file(path)
	defer parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		res.err = fmt.aprintf("%s:%d:%d: error: %s", d.source, d.span.line, d.span.col, d.message)
		return res
	}
	// Re-serialize parsed forms to a canonical text buffer and validate it.
	// This keeps both tools on the same bounded parser/formatter path.
	text := format_exprs(parsed.exprs[:])
	defer delete(text)
	stats, verr := imf_validate_source(path, text)
	if verr != "" {
		res.err = verr
		return res
	}
	res.stats = stats
	res.summary = fmt.aprintf(
		"imf file=%s forms=%d families=%d images=%d notes=%d valid=1",
		label, stats.forms, stats.families, stats.images, stats.notes,
	)
	res.canonical = format_exprs(parsed.exprs[:])
	return res
}

imf_canonicalize_text :: proc(label, text: string) -> (canonical: string, stats: IMF_Stats, err: string) {
	s, verr := imf_validate_source(label, text)
	stats = s
	if verr != "" { return "", stats, verr }
	parsed := parse_source(label, text)
	defer parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		return "", stats, fmt.aprintf("%s:%d:%d: error: %s", d.source, d.span.line, d.span.col, d.message)
	}
	canonical = format_exprs(parsed.exprs[:])
	return canonical, stats, ""
}

imf_inspect_result_destroy :: proc(r: ^IMF_Inspect_Result) {
	if len(r.summary) > 0 { delete(r.summary) }
	if len(r.canonical) > 0 { delete(r.canonical) }
	if len(r.err) > 0 { delete(r.err) }
	r^ = {}
}
