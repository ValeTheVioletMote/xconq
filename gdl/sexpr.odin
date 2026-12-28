package gdl

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

// Historical GDL reader: byte-oriented lexer/parser matching the kernel's
// Lisp-like reader syntax. It supports nested #|...|# block comments, ; line
// comments, escaped strings, |quoted symbols|, quote/backquote shorthand,
// fixed-point decimals (scaled by 100), and NdM+/-K dice atoms.

MAX_EXPR_DEPTH :: 2048

Span :: struct {
	start: int,
	end:   int,
	line:  int,
	col:   int,
}

Dice :: struct {
	count:    i64,
	sides:    i64,
	offset:   i64,
	negative: bool,
}

Atom_Kind :: enum {
	Symbol,
	String,
	Number,
	Fixed,
	Dice,
}

Atom :: struct {
	kind:   Atom_Kind,
	text:   string, // owned for Symbol/String
	number: i64,   // Number, or Fixed scaled by 100
	dice:   Dice,
}

Expr_Kind :: enum {
	Atom,
	List,
}

Expr :: struct {
	kind:  Expr_Kind,
	span:  Span,
	atom:  Atom,
	items: [dynamic]Expr,
}

Diagnostic :: struct {
	source:  string, // owned
	span:    Span,
	message: string, // owned
}

Parsed_Source :: struct {
	label:       string, // owned
	raw_text:    string, // owned
	exprs:       [dynamic]Expr,
	diagnostics: [dynamic]Diagnostic,
}

Parser :: struct {
	src:         string,
	pos:         int,
	line:        int,
	col:         int,
	label:       string,
	diagnostics: [dynamic]Diagnostic,
}

parser_span :: proc(p: ^Parser, start, line, col: int) -> Span {
	return Span{start = start, end = p.pos, line = line, col = col}
}

parser_error :: proc(p: ^Parser, span: Span, message: string) {
	append(&p.diagnostics, Diagnostic{
		source = strings.clone(p.label),
		span = span,
		message = strings.clone(message),
	})
}

parser_errorf :: proc(p: ^Parser, span: Span, format: string, args: ..any) {
	message := fmt.aprintf(format, ..args)
	defer delete(message)
	parser_error(p, span, message)
}

parser_peek :: proc(p: ^Parser) -> (byte, bool) {
	if p.pos >= len(p.src) {
		return 0, false
	}
	return p.src[p.pos], true
}

parser_bump :: proc(p: ^Parser) -> (byte, bool) {
	b, ok := parser_peek(p)
	if !ok {
		return 0, false
	}
	p.pos += 1
	if b == '\n' {
		p.line += 1
		p.col = 1
	} else {
		p.col += 1
	}
	return b, true
}

skip_ws_and_comments :: proc(p: ^Parser) {
	for {
		for {
			b, ok := parser_peek(p)
			if !ok {
				break
			}
			if b == ' ' || b == '\t' || b == '\r' || b == '\n' || b == '\v' || b == '\f' {
				parser_bump(p)
				continue
			}
			break
		}
		b, ok := parser_peek(p)
		if !ok {
			return
		}
		if b == ';' {
			for {
				c, cok := parser_bump(p)
				if !cok || c == '\n' {
					break
				}
			}
			continue
		}
		if b == '#' && p.pos + 1 < len(p.src) && p.src[p.pos + 1] == '|' {
			start := p.pos
			sl := p.line
			sc := p.col
			parser_bump(p)
			parser_bump(p)
			depth := 1
			for depth > 0 {
				c, cok := parser_bump(p)
				if !cok {
					parser_error(p, Span{start = start, end = p.pos, line = sl, col = sc}, "unterminated block comment")
					return
				}
				if c == '#' {
					if next, nok := parser_peek(p); nok && next == '|' {
						parser_bump(p)
						depth += 1
					}
				} else if c == '|' {
					if next, nok := parser_peek(p); nok && next == '#' {
						parser_bump(p)
						depth -= 1
					}
				}
			}
			continue
		}
		return
	}
}

read_delimited :: proc(p: ^Parser, delim: byte, symbol: bool) -> (string, bool) {
	start := p.pos
	sl := p.line
	sc := p.col
	parser_bump(p)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for {
		c, ok := parser_bump(p)
		if !ok {
			msg := "unterminated quoted symbol" if symbol else "unterminated string"
			parser_error(p, Span{start = start, end = p.pos, line = sl, col = sc}, msg)
			return strings.clone(strings.to_string(b)), false
		}
		if c == delim {
			break
		}
		if c == '\\' {
			n, nok := parser_bump(p)
			if !nok {
				strings.write_byte(&b, '\\')
				break
			}
			if n == '0' {
				oct := 0
				for {
					d, dok := parser_peek(p)
					if !dok || d < '0' || d > '7' {
						break
					}
					parser_bump(p)
					oct = oct * 8 + int(d - '0')
					if oct > 255 {
						oct = 255
					}
				}
				strings.write_byte(&b, byte(oct))
			} else {
				strings.write_byte(&b, n)
			}
			continue
		}
		strings.write_byte(&b, c)
	}
	return strings.clone(strings.to_string(b)), true
}

read_token :: proc(p: ^Parser) -> string {
	start := p.pos
	for {
		b, ok := parser_peek(p)
		if !ok {
			break
		}
		if b == ' ' || b == '\t' || b == '\r' || b == '\n' || b == '\v' || b == '\f' ||
		   b == '(' || b == ')' || b == '"' || b == '\'' || b == '`' {
			break
		}
		if b == '#' {
			next_is_digit := p.pos + 1 < len(p.src) && p.src[p.pos + 1] >= '0' && p.src[p.pos + 1] <= '9'
			if p.pos == start || !next_is_digit {
				break
			}
		}
		parser_bump(p)
	}
	if p.pos == start {
		parser_bump(p)
	}
	return strings.clone(p.src[start:p.pos])
}

all_digits :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

parse_number :: proc(token: string) -> (Atom, bool) {
	if len(token) == 0 {
		return {}, false
	}
	idx := 0
	negative := false
	if token[0] == '-' {
		idx = 1
		negative = true
	} else if token[0] == '+' {
		idx = 1
	} else if token[0] < '0' || token[0] > '9' {
		if token[0] != '.' {
			return {}, false
		}
	}
	if idx == len(token) {
		return {}, false
	}
	if !((token[idx] >= '0' && token[idx] <= '9') || token[idx] == '.') {
		return {}, false
	}
	rest := token[idx:]
	// Dice grammar: N d M [+|- offset].
	if dpos_rel := strings.index_byte(rest, 'd'); dpos_rel >= 0 {
		dpos := idx + dpos_rel
		if dpos > idx && dpos + 1 < len(token) {
			count_s := token[idx:dpos]
			if all_digits(count_s) {
				j := dpos + 1
				sides_start := j
				for j < len(token) && token[j] >= '0' && token[j] <= '9' {
					j += 1
				}
				if j > sides_start {
					sides_s := token[sides_start:j]
					off := i64(0)
					neg_off := false
					valid := true
					if j < len(token) && (token[j] == '+' || token[j] == '-') {
						neg_off = token[j] == '-'
						j += 1
						os := j
						for j < len(token) && token[j] >= '0' && token[j] <= '9' {
							j += 1
						}
						if j == os {
							valid = false
						} else {
							v, vok := strconv.parse_i64_of_base(token[os:j], 10)
							if !vok {
								valid = false
							} else {
								off = v
							}
						}
					}
					if valid && j == len(token) {
						count, cok := strconv.parse_i64_of_base(count_s, 10)
						sides, sok := strconv.parse_i64_of_base(sides_s, 10)
						if cok && sok {
							if negative || neg_off {
								off = -off
							}
							return Atom{
								kind = .Dice,
								dice = Dice{
									count = count,
									sides = sides,
									offset = off,
									negative = negative || neg_off,
								},
							}, true
						}
					}
				}
			}
		}
	}
	if strings.index_byte(rest, '.') >= 0 {
		frac_buf: [2]byte
		for i := 0; i < len(rest); i += 1 {
			if (rest[i] < '0' || rest[i] > '9') && rest[i] != '.' {
				return {}, false
			}
		}
		dot := strings.index_byte(rest, '.')
		whole := rest[:dot] if dot > 0 else "0"
		frac_raw := rest[dot + 1:]
		if len(frac_raw) > 2 {
			// Keep historical permissiveness only for empty/one/two digit
			// fractional parts; reject malformed extra dots.
			return {}, false
		}
		frac := frac_raw
		if len(frac) == 0 {
			frac_buf = [2]byte{'0', '0'}
			frac = string(frac_buf[:])
		} else if len(frac) == 1 {
			frac_buf = [2]byte{frac[0], '0'}
			frac = string(frac_buf[:])
		}
		whole_v, wok := strconv.parse_i64_of_base(whole, 10)
		frac_v, fok := strconv.parse_i64_of_base(frac, 10)
		if !wok || !fok {
			return {}, false
		}
		v := whole_v * 100 + frac_v
		if negative {
			v = -v
		}
		return Atom{kind = .Fixed, number = v}, true
	}
	if !all_digits(rest) {
		return {}, false
	}
	v, ok := strconv.parse_i64_of_base(rest, 10)
	if !ok {
		return {}, false
	}
	if negative {
		v = -v
	}
	return Atom{kind = .Number, number = v}, true
}

parse_atom :: proc(token: string) -> Atom {
	if atom, ok := parse_number(token); ok {
		return atom
	}
	return Atom{kind = .Symbol, text = strings.clone(token)}
}

parse_expr :: proc(p: ^Parser, depth: int) -> (Expr, bool) {
	if depth > MAX_EXPR_DEPTH {
		span := Span{start = p.pos, end = p.pos, line = p.line, col = p.col}
		parser_error(p, span, "form nested too deeply")
		return {}, false
	}
	skip_ws_and_comments(p)
	start := p.pos
	sl := p.line
	sc := p.col
	b, ok := parser_peek(p)
	if !ok {
		return {}, false
	}
	switch b {
	case '(':
		parser_bump(p)
		items := make([dynamic]Expr)
		for {
			skip_ws_and_comments(p)
			c, cok := parser_peek(p)
			if !cok {
				span := Span{start = start, end = p.pos, line = sl, col = sc}
				parser_error(p, span, "missing close paren")
				break
			}
			if c == ')' {
				parser_bump(p)
				break
			}
			item, iok := parse_expr(p, depth + 1)
			if iok {
				append(&items, item)
			} else {
				// Avoid spinning on an unrecoverable token.
				if p.pos < len(p.src) {
					parser_bump(p)
				}
			}
		}
		return Expr{
			kind = .List,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			items = items,
		}, true
	case '"':
		s, _ := read_delimited(p, '"', false)
		return Expr{
			kind = .Atom,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			atom = Atom{kind = .String, text = s},
		}, true
	case '|':
		s, _ := read_delimited(p, '|', true)
		return Expr{
			kind = .Atom,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			atom = Atom{kind = .Symbol, text = s},
		}, true
	case '\'', '`':
		parser_bump(p)
		quoted, qok := parse_expr(p, depth + 1)
		items := make([dynamic]Expr)
		append(&items, Expr{
			kind = .Atom,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			atom = Atom{kind = .Symbol, text = strings.clone("quote")},
		})
		if qok {
			append(&items, quoted)
		}
		return Expr{
			kind = .List,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			items = items,
		}, true
	case:
		token := read_token(p)
		defer delete(token)
		atom := parse_atom(token)
		return Expr{
			kind = .Atom,
			span = Span{start = start, end = p.pos, line = sl, col = sc},
			atom = atom,
		}, true
	}
}

parse_source :: proc(label, source: string) -> Parsed_Source {
	p := Parser{
		src = source,
		pos = 0,
		line = 1,
		col = 1,
		label = label,
	}
	exprs := make([dynamic]Expr)
	for {
		skip_ws_and_comments(&p)
		b, ok := parser_peek(&p)
		if !ok {
			break
		}
		if b == ')' {
			start := p.pos
			sl := p.line
			sc := p.col
			parser_bump(&p)
			parser_error(&p, Span{start = start, end = p.pos, line = sl, col = sc}, "unexpected close paren")
			continue
		}
		expr, eok := parse_expr(&p, 0)
		if eok {
			append(&exprs, expr)
		} else if p.pos < len(p.src) {
			parser_bump(&p)
		} else {
			break
		}
	}
	return Parsed_Source{
		label = strings.clone(label),
		raw_text = strings.clone(source),
		exprs = exprs,
		diagnostics = p.diagnostics,
	}
}

parse_file :: proc(path: string) -> Parsed_Source {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		diagnostics := make([dynamic]Diagnostic)
		msg := fmt.aprintf("cannot read file: %s", os.error_string(err))
		append(&diagnostics, Diagnostic{
			source = strings.clone(path),
			span = {},
			message = msg,
		})
		return Parsed_Source{
			label = strings.clone(path),
			raw_text = "",
			exprs = make([dynamic]Expr),
			diagnostics = diagnostics,
		}
	}
	text := string(data)
	parsed := parse_source(path, text)
	delete(data)
	return parsed
}

expr_destroy :: proc(e: ^Expr) {
	if e.kind == .List {
		for i := 0; i < len(e.items); i += 1 {
			expr_destroy(&e.items[i])
		}
		delete(e.items)
		e.items = nil
	} else if e.atom.kind == .Symbol || e.atom.kind == .String {
		owned_string_destroy(&e.atom.text)
	}
	e^ = {}
}

diagnostic_destroy :: proc(d: ^Diagnostic) {
	owned_string_destroy(&d.source)
	owned_string_destroy(&d.message)
	d^ = {}
}

parsed_source_destroy :: proc(p: ^Parsed_Source) {
	for i := 0; i < len(p.exprs); i += 1 {
		expr_destroy(&p.exprs[i])
	}
	delete(p.exprs)
	for i := 0; i < len(p.diagnostics); i += 1 {
		diagnostic_destroy(&p.diagnostics[i])
	}
	delete(p.diagnostics)
	owned_string_destroy(&p.label)
	owned_string_destroy(&p.raw_text)
	p^ = {}
}

expr_clone :: proc(e: Expr) -> Expr {
	out := Expr{kind = e.kind, span = e.span}
	if e.kind == .List {
		out.items = make([dynamic]Expr, 0, len(e.items))
		for it in e.items {
			append(&out.items, expr_clone(it))
		}
	} else {
		out.atom = e.atom
		if e.atom.kind == .Symbol || e.atom.kind == .String {
			out.atom.text = strings.clone(e.atom.text)
		}
	}
	return out
}


owned_string_replace :: proc(dst: ^string, src: string) {
	if len(dst^) > 0 {
		delete(dst^)
	}
	dst^ = strings.clone(src)
}

owned_string_destroy :: proc(dst: ^string) {
	if len(dst^) > 0 {
		delete(dst^)
	}
	dst^ = ""
}

expr_symbol :: proc(e: Expr) -> (string, bool) {
	if e.kind == .Atom && e.atom.kind == .Symbol {
		return e.atom.text, true
	}
	return "", false
}

expr_string :: proc(e: Expr) -> (string, bool) {
	if e.kind == .Atom && e.atom.kind == .String {
		return e.atom.text, true
	}
	return "", false
}

expr_symbol_or_string :: proc(e: Expr) -> (string, bool) {
	if e.kind == .Atom && (e.atom.kind == .Symbol || e.atom.kind == .String) {
		return e.atom.text, true
	}
	return "", false
}

expr_number :: proc(e: Expr) -> (i64, bool) {
	if e.kind != .Atom {
		return 0, false
	}
	switch e.atom.kind {
	case .Number:
		return e.atom.number, true
	case .Fixed:
		return e.atom.number / 100, true
	case .Symbol, .String, .Dice:
		return 0, false
	}
	return 0, false
}

expr_list :: proc(e: Expr) -> ([]Expr, bool) {
	if e.kind == .List {
		return e.items[:], true
	}
	return nil, false
}

expr_head_symbol :: proc(e: Expr) -> (string, bool) {
	items, ok := expr_list(e)
	if !ok || len(items) == 0 {
		return "", false
	}
	return expr_symbol(items[0])
}

expr_is_nil :: proc(e: Expr) -> bool {
	if e.kind == .Atom && e.atom.kind == .Symbol && e.atom.text == "nil" {
		return true
	}
	if e.kind == .List && len(e.items) == 0 {
		return true
	}
	return false
}

needs_symbol_quotes :: proc(s: string) -> bool {
	if len(s) == 0 {
		return true
	}
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f' ||
		   c == '(' || c == ')' || c == '"' || c == '\'' || c == '`' || c == ';' || c == '|' {
			return true
		}
	}
	if s[0] == '#' {
		return true
	}
	return false
}

write_escaped_string :: proc(b: ^strings.Builder, s: string) {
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

write_symbol :: proc(b: ^strings.Builder, s: string) {
	if needs_symbol_quotes(s) {
		strings.write_byte(b, '|')
		for i := 0; i < len(s); i += 1 {
			if s[i] == '|' || s[i] == '\\' {
				strings.write_byte(b, '\\')
			}
			strings.write_byte(b, s[i])
		}
		strings.write_byte(b, '|')
	} else {
		strings.write_string(b, s)
	}
}

write_expr_builder :: proc(b: ^strings.Builder, e: Expr) {
	if e.kind == .List {
		strings.write_byte(b, '(')
		for item, i in e.items {
			if i > 0 {
				strings.write_byte(b, ' ')
			}
			write_expr_builder(b, item)
		}
		strings.write_byte(b, ')')
		return
	}
	switch e.atom.kind {
	case .Symbol:
		write_symbol(b, e.atom.text)
	case .String:
		write_escaped_string(b, e.atom.text)
	case .Number:
		strings.write_i64(b, e.atom.number)
	case .Fixed:
		n := e.atom.number
		if n < 0 {
			strings.write_byte(b, '-')
			n = -n
		}
		strings.write_i64(b, n / 100)
		strings.write_byte(b, '.')
		frac := n % 100
		if frac < 10 {
			strings.write_byte(b, '0')
		}
		strings.write_i64(b, frac)
	case .Dice:
		d := e.atom.dice
		if d.negative {
			strings.write_byte(b, '-')
		}
		strings.write_i64(b, d.count)
		strings.write_byte(b, 'd')
		strings.write_i64(b, d.sides)
		if d.offset > 0 {
			strings.write_byte(b, '+')
			strings.write_i64(b, d.offset)
		} else if d.offset < 0 {
			strings.write_i64(b, d.offset)
		}
	}
}

format_expr :: proc(e: Expr) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	write_expr_builder(&b, e)
	return strings.clone(strings.to_string(b))
}

format_exprs :: proc(exprs: []Expr) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for e in exprs {
		write_expr_builder(&b, e)
		strings.write_byte(&b, '\n')
	}
	return strings.clone(strings.to_string(b))
}
