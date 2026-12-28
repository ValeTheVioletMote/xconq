package trace

import "core:fmt"
import "core:strconv"
import "core:strings"

MAX_TRACE_BYTES :: 1_048_576

// Paired functional trace:
//   # @module duel | # @game path/to/game.g
//   # @seed 12345 (optional, default 12345)
//   # @ai / # @no-display (optional)
//   O| historical skelconq command
//   F| Mercurius command
//
// O| lines are fed verbatim to the untouched historical oracle; F| lines are
// fed to the Mercurius command pipeline. The parser rejects malformed traces
// before any engine/oracle process is launched.
Functional_Trace :: struct {
	has_module:    bool,
	module:        string,
	has_game:      bool,
	game:          string,
	seed:          u64,
	ai:            bool,
	no_display:    bool,
	oracle_lines:  [dynamic]string,
	ferrugo_lines: [dynamic]string,
}

safe_module_name :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		     (c >= '0' && c <= '9') || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

parse_ftrace :: proc(text: string) -> (t: Functional_Trace, err: string) {
	if len(text) > MAX_TRACE_BYTES {
		return t, "trace file exceeds 1 MiB bound"
	}
	t.seed = 12345
	saw_seed := false
	it := text
	lineno := 0
	for raw in strings.split_lines_iterator(&it) {
		lineno += 1
		line := strings.trim_space(raw)
		if len(line) == 0 {
			continue
		}
		if strings.has_prefix(line, "# @") {
			directive_text := line[3:]
			fields := strings.fields(directive_text)
			defer delete(fields)
			if len(fields) == 0 {
				return t, fmt.tprintf("line %d: missing directive name", lineno)
			}
			name := fields[0]
			switch name {
			case "module":
				if len(fields) < 2 {
					return t, fmt.tprintf("line %d: @module requires a module name", lineno)
				}
				if len(fields) != 2 {
					return t, fmt.tprintf("line %d: extra tokens after @module", lineno)
				}
				if t.has_module {
					return t, fmt.tprintf("line %d: duplicate @module directive", lineno)
				}
				if !safe_module_name(fields[1]) {
					return t, fmt.tprintf("line %d: unsafe module name %q", lineno, fields[1])
				}
				t.has_module = true
				t.module = fields[1]
			case "game":
				if len(fields) < 2 {
					return t, fmt.tprintf("line %d: @game requires a file path", lineno)
				}
				if len(fields) != 2 {
					return t, fmt.tprintf("line %d: extra tokens after @game", lineno)
				}
				if t.has_game {
					return t, fmt.tprintf("line %d: duplicate @game directive", lineno)
				}
				t.has_game = true
				t.game = fields[1]
			case "seed":
				if saw_seed {
					return t, fmt.tprintf("line %d: duplicate @seed directive", lineno)
				}
				if len(fields) < 2 {
					return t, fmt.tprintf("line %d: @seed requires a number", lineno)
				}
				if len(fields) != 2 {
					return t, fmt.tprintf("line %d: extra tokens after @seed", lineno)
				}
				value, ok := strconv.parse_u64(fields[1])
				if !ok {
					return t, fmt.tprintf("line %d: bad @seed value %q", lineno, fields[1])
				}
				saw_seed = true
				t.seed = value
			case "ai":
				if len(fields) != 1 {
					return t, fmt.tprintf("line %d: extra tokens after @ai", lineno)
				}
				t.ai = true
			case "no-display":
				if len(fields) != 1 {
					return t, fmt.tprintf("line %d: extra tokens after @no-display", lineno)
				}
				t.no_display = true
			case:
				return t, fmt.tprintf("line %d: unknown trace directive @%s", lineno, name)
			}
			continue
		}
		if strings.has_prefix(line, "O|") {
			cmd := strings.trim_space(line[2:])
			if len(cmd) == 0 {
				return t, fmt.tprintf("line %d: empty oracle command", lineno)
			}
			append(&t.oracle_lines, cmd)
			continue
		}
		if strings.has_prefix(line, "F|") {
			cmd := strings.trim_space(line[2:])
			if len(cmd) == 0 {
				return t, fmt.tprintf("line %d: empty Mercurius command", lineno)
			}
			append(&t.ferrugo_lines, cmd)
			continue
		}
		if strings.has_prefix(line, "#") {
			// Ordinary comments are ignored.
			continue
		}
		return t, fmt.tprintf(
			"line %d: unexpected trace line (expected # @directive, O| or F|): %q",
			lineno, line,
		)
	}
	if t.has_module && t.has_game {
		return t, "trace may specify only one of @module or @game"
	}
	if !t.has_module && !t.has_game {
		return t, "trace is missing @module or @game"
	}
	if len(t.oracle_lines) == 0 && len(t.ferrugo_lines) == 0 {
		return t, "trace has no commands"
	}
	return t, ""
}

trace_destroy :: proc(t: ^Functional_Trace) {
	delete(t.oracle_lines)
	delete(t.ferrugo_lines)
}
