package trace

import "core:testing"

@(test)
ftrace_parser_accepts_paired_commands :: proc(t: ^testing.T) {
	text := "# comment\n# @module duel\n# @seed 7\nO| (1 1 task move-to 10 8)\nF| move 1 10 8\n"
	tr, err := parse_ftrace(text)
	testing.expect_value(t, err, "")
	if err != "" {
		return
	}
	defer trace_destroy(&tr)
	testing.expect_value(t, tr.has_module, true)
	testing.expect_value(t, tr.module, "duel")
	testing.expect_value(t, tr.seed, u64(7))
	testing.expect_value(t, len(tr.oracle_lines), 1)
	testing.expect_value(t, tr.oracle_lines[0], "(1 1 task move-to 10 8)")
	testing.expect_value(t, len(tr.ferrugo_lines), 1)
	testing.expect_value(t, tr.ferrugo_lines[0], "move 1 10 8")
}

@(test)
ftrace_parser_rejects_bad_input :: proc(t: ^testing.T) {
	cases := []string{
		"# @module duel\n# @seed nope\nO| units\n",
		"# @module duel\n# @game other.g\nO| units\n",
		"# @module ../duel\nO| units\n",
		"# @module duel\nbogus line\n",
		"# @module duel\n",
		"# @module duel\nO|\n",
		"# @module duel\n# @seed 1\n# @seed 2\nO| units\n",
	}
	for text in cases {
		tr, err := parse_ftrace(text)
		testing.expect(t, err != "", "malformed trace must fail")
		trace_destroy(&tr)
	}
}
