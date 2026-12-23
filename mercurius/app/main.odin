package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "mercurius:engine"
import "mercurius:gdl"
import "mercurius:oracle"
import "mercurius:trace"

usage :: proc() {
	fmt.println("Mercurius - native Odin implementation of classic remaster/Xconq")
	fmt.println("")
	fmt.println("Usage:")
	fmt.println("  xconq version")
	fmt.println("  xconq inventory [--repo DIR] [--out FILE]")
	fmt.println("  xconq trace-check FILE")
	fmt.println("  xconq oracle-init (--module NAME | --game PATH) [--seed N] [--repo DIR] [--oracle-dir DIR]")
	fmt.println("  xconq oracle-trace FILE [--repo DIR] [--oracle-dir DIR]")
}

repo_default :: proc() -> string {
	return "."
}

oracle_dir_default :: proc(repo: string) -> string {
	path, _ := os.join_path({repo, "out", "mercurius", "oracle"}, context.allocator)
	return path
}

next_flag_value :: proc(args: []string, idx: ^int, flag: string) -> (string, bool) {
	if idx^ + 1 >= len(args) {
		fmt.eprintf("missing value for %s\n", flag)
		return "", false
	}
	idx^ += 1
	return args[idx^], true
}

// Parse the two common oracle flags. Returns false after printing a diagnostic.
parse_oracle_flags :: proc(
	args: []string,
	start: int,
	allow_module_game: bool,
) -> (
	repo: string,
	oracle_dir: string,
	has_module: bool,
	module: string,
	has_game: bool,
	game: string,
	seed: u64,
	ok: bool,
) {
	repo = repo_default()
	oracle_dir = ""
	seed = 12345
	for i := start; i < len(args); i += 1 {
		arg := args[i]
		switch arg {
		case "--repo":
			value, valid := next_flag_value(args, &i, arg)
			if !valid {
				return
			}
			repo = value
		case "--oracle-dir":
			value, valid := next_flag_value(args, &i, arg)
			if !valid {
				return
			}
			oracle_dir = value
		case "--seed":
			value, valid := next_flag_value(args, &i, arg)
			if !valid {
				return
			}
			parsed, parsed_ok := strconv.parse_u64(value)
			if !parsed_ok {
				fmt.eprintf("bad --seed value %q\n", value)
				return
			}
			seed = parsed
		case "--module":
			if !allow_module_game {
				fmt.eprintf("unexpected --module for this command\n")
				return
			}
			value, valid := next_flag_value(args, &i, arg)
			if !valid {
				return
			}
			if has_game {
				fmt.eprintf("specify only one of --module or --game\n")
				return
			}
			has_module = true
			module = value
		case "--game":
			if !allow_module_game {
				fmt.eprintf("unexpected --game for this command\n")
				return
			}
			value, valid := next_flag_value(args, &i, arg)
			if !valid {
				return
			}
			if has_module {
				fmt.eprintf("specify only one of --module or --game\n")
				return
			}
			has_game = true
			game = value
		case:
			fmt.eprintf("unknown option: %s\n", arg)
			return
		}
	}
	if oracle_dir == "" {
		oracle_dir = oracle_dir_default(repo)
	}
	ok = true
	return
}

cmd_version :: proc() -> int {
	fmt.println(engine.version_string())
	return 0
}

cmd_inventory :: proc(args: []string) -> int {
	repo := repo_default()
	out_path := ""
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--repo":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok {
				return 2
			}
			repo = value
		case "--out":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok {
				return 2
			}
			out_path = value
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	kernel_dir, _ := os.join_path({repo, "kernel"}, context.allocator)
	rows, err := gdl.kernel_inventory(kernel_dir)
	if err != "" {
		fmt.eprintf("inventory error: %s\n", err)
		return 1
	}
	defer gdl.inventory_destroy(&rows)
	counts := gdl.inventory_counts(rows[:])
	fmt.println(counts)
	delete(counts)
	if werr := gdl.write_inventory(rows[:], out_path); werr != "" {
		fmt.eprintf("%s\n", werr)
		return 1
	}
	return 0
}

cmd_trace_check :: proc(args: []string) -> int {
	if len(args) != 3 {
		fmt.eprintln("usage: xconq trace-check FILE")
		return 2
	}
	path := args[2]
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		fmt.eprintf("cannot read %s: %s\n", path, os.error_string(rerr))
		return 1
	}
	t, err := trace.parse_ftrace(string(data))
	if err != "" {
		fmt.eprintf("%s: %s\n", path, err)
		return 1
	}
	defer trace.trace_destroy(&t)
	identity := t.module if t.has_module else t.game
	fmt.printf(
		"OK: trace %s seed=%d oracle=%d ferrugo=%d\n",
		identity, t.seed, len(t.oracle_lines), len(t.ferrugo_lines),
	)
	return 0
}

cmd_oracle_init :: proc(args: []string) -> int {
	repo, oracle_dir, has_module, module, has_game, game, seed, ok :=
		parse_oracle_flags(args, 2, true)
	if !ok {
		return 2
	}
	if !has_module && !has_game {
		fmt.eprintln("oracle-init requires --module NAME or --game PATH")
		return 2
	}
	snapshot, err := oracle.run_snapshot(
		repo, oracle_dir, has_module, module, has_game, game, seed,
	)
	if err != "" {
		fmt.eprintf("oracle-init error: %s\n", err)
		return 1
	}
	fmt.print(snapshot)
	return 0
}

cmd_oracle_trace :: proc(args: []string) -> int {
	if len(args) < 3 {
		fmt.eprintln("usage: xconq oracle-trace FILE [--repo DIR] [--oracle-dir DIR]")
		return 2
	}
	trace_path := args[2]
	repo, oracle_dir, _, _, _, _, _, ok := parse_oracle_flags(args, 3, false)
	if !ok {
		return 2
	}
	data, rerr := os.read_entire_file(trace_path, context.allocator)
	if rerr != nil {
		fmt.eprintf("cannot read %s: %s\n", trace_path, os.error_string(rerr))
		return 1
	}
	t, err := trace.parse_ftrace(string(data))
	if err != "" {
		fmt.eprintf("%s: %s\n", trace_path, err)
		return 1
	}
	defer trace.trace_destroy(&t)
	if len(t.oracle_lines) == 0 {
		fmt.eprintln("oracle-trace requires at least one O| command")
		return 1
	}
	out, oerr := oracle.run_trace(
		repo, oracle_dir,
		t.has_module, t.module, t.has_game, t.game,
		t.seed, t.ai, t.no_display, t.oracle_lines[:],
	)
	if oerr != "" {
		fmt.eprintf("oracle-trace error: %s\n", oerr)
		return 1
	}
	fmt.print(out)
	return 0
}

main :: proc() {
	args := os.args
	if len(args) < 2 {
		usage()
		os.exit(2)
	}
	code := 0
	switch args[1] {
	case "version", "--version":
		code = cmd_version()
	case "inventory":
		code = cmd_inventory(args)
	case "trace-check":
		code = cmd_trace_check(args)
	case "oracle-init":
		code = cmd_oracle_init(args)
	case "oracle-trace":
		code = cmd_oracle_trace(args)
	case "help", "--help", "-h":
		usage()
		code = 0
	case:
		fmt.eprintf("unknown command: %s\n", args[1])
		usage()
		code = 2
	}
	os.exit(code)
}
