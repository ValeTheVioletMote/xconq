package gdl

import "core:os"
import "core:strings"
import "core:testing"

@(test)
parses_nested_comments_escapes_symbols_and_numbers :: proc(t: ^testing.T) {
	src := "#| outer #| inner |# still comment |# (set x \"a\\\"b\" |a b| 2d6+1 .5 '(+ 1 2))"
	parsed := parse_source("inline", src)
	defer parsed_source_destroy(&parsed)
	testing.expect_value(t, len(parsed.diagnostics), 0)
	testing.expect_value(t, len(parsed.exprs), 1)
	if len(parsed.exprs) != 1 {
		return
	}
	items, ok := expr_list(parsed.exprs[0])
	testing.expect(t, ok)
	if !ok || len(items) < 6 {
		return
	}
	head, _ := expr_symbol(items[0])
	testing.expect_value(t, head, "set")
	key, _ := expr_symbol(items[1])
	testing.expect_value(t, key, "x")
	s, _ := expr_string(items[2])
	testing.expect_value(t, s, "a\"b")
	sym, _ := expr_symbol(items[3])
	testing.expect_value(t, sym, "a b")
	testing.expect_value(t, items[4].atom.kind, Atom_Kind.Dice)
	testing.expect_value(t, items[4].atom.dice.count, i64(2))
	testing.expect_value(t, items[4].atom.dice.sides, i64(6))
	testing.expect_value(t, items[4].atom.dice.offset, i64(1))
	testing.expect_value(t, items[5].atom.kind, Atom_Kind.Fixed)
	testing.expect_value(t, items[5].atom.number, i64(50))
	// quote shorthand parses as (quote ...)
	testing.expect(t, len(items) >= 7)
	if len(items) >= 7 {
		head2, _ := expr_head_symbol(items[6])
		testing.expect_value(t, head2, "quote")
	}
}

@(test)
parses_numbers_and_dice_variants :: proc(t: ^testing.T) {
	Num_Case :: struct {
		src:  string,
		kind: Atom_Kind,
		num:  i64,
	}
	cases := []Num_Case{
		{"42", .Number, 42},
		{"-7", .Number, -7},
		{"1.50", .Fixed, 150},
		{"-0.25", .Fixed, -25},
		{"2d6", .Dice, 0},
		{"1d4-2", .Dice, 0},
	}
	for c in cases {
		p := parse_source("num", c.src)
		defer parsed_source_destroy(&p)
		testing.expect_value(t, len(p.diagnostics), 0)
		if len(p.exprs) == 1 {
			testing.expect_value(t, p.exprs[0].atom.kind, c.kind)
			if c.kind != .Dice {
				testing.expect_value(t, p.exprs[0].atom.number, c.num)
			}
		}
	}
}

@(test)
malformed_input_reports_diagnostics_without_panicking :: proc(t: ^testing.T) {
	p := parse_source("bad", "(set x \"unterminated\n#| open")
	defer parsed_source_destroy(&p)
	testing.expect(t, len(p.diagnostics) > 0, "malformed GDL must report diagnostics")
}

@(test)
formatter_roundtrips_and_is_idempotent :: proc(t: ^testing.T) {
	src := "(game-module \"demo\" (title \"Demo \\\"game\\\"\"))\n;; comment\n(table x (tank tank 1.50) (a b 1d4+2))\n"
	parsed := parse_source("formatter.g", src)
	defer parsed_source_destroy(&parsed)
	testing.expect_value(t, len(parsed.diagnostics), 0)
	text := format_exprs(parsed.exprs[:])
	defer delete(text)
	reparsed := parse_source("formatted.g", text)
	defer parsed_source_destroy(&reparsed)
	testing.expect_value(t, len(reparsed.diagnostics), 0)
	text2 := format_exprs(reparsed.exprs[:])
	defer delete(text2)
	testing.expect_value(t, text, text2)
}

@(test)
corpus_parses_without_diagnostics :: proc(t: ^testing.T) {
	count := 0
	dirs := []string{"lib", "test"}
	for dir in dirs {
		infos, err := os.read_all_directory_by_path(dir, context.allocator)
		testing.expect(t, err == nil, "cannot read corpus directory")
		if err != nil {
			continue
		}
		defer os.file_info_slice_delete(infos, context.allocator)
		for fi in infos {
			if fi.type != .Regular {
				continue
			}
			_, ext := os.split_filename(fi.name)
			if ext != "g" {
				continue
			}
			count += 1
			parsed := parse_file(fi.fullpath)
			defer parsed_source_destroy(&parsed)
			if fi.name == "warn.g" {
				testing.expect(t, len(parsed.diagnostics) > 0, "warn.g should report diagnostics")
			} else {
				testing.expectf(t, len(parsed.diagnostics) == 0, "parse diagnostics for %s", fi.fullpath)
			}
		}
	}
	testing.expect(t, count > 150, "expected historical GDL corpus")
}

@(test)
random_inputs_never_panic :: proc(t: ^testing.T) {
	alphabet := "()\"'`|#;\\ \n\tabcdef0123456789+-."
	state := u64(0x1234_5678_9abc_def0)
	for _ in 0 ..< 300 {
		state = state * 6364136223846793005 + 1
		length := int((state >> 32) % 180) + 1
		b := strings.builder_make()
		for _ in 0 ..< length {
			state = state * 6364136223846793005 + 1
			idx := int((state >> 32) % u64(len(alphabet)))
			strings.write_byte(&b, alphabet[idx])
		}
		text := strings.to_string(b)
		parsed := parse_source("fuzz", text)
		parsed_source_destroy(&parsed)
		strings.builder_destroy(&b)
	}
}
