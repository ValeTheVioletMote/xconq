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
	fmt.println("  xconq gdl-parse FILE")
	fmt.println("  xconq gdl-check [--lib DIR]")
	fmt.println("  xconq gdl-model --module NAME [--lib DIR] [--variant KEY] [--state]")
	fmt.println("  xconq state-snapshot --module NAME [--lib DIR]")
	fmt.println("  xconq state-dump-layers --module NAME [--lib DIR]")
	fmt.println("  xconq state-dump-full --module NAME [--lib DIR]")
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


cmd_gdl_parse :: proc(args: []string) -> int {
	if len(args) != 3 {
		fmt.eprintln("usage: xconq gdl-parse FILE")
		return 2
	}
	parsed := gdl.parse_file(args[2])
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		for d in parsed.diagnostics {
			fmt.eprintf("%s:%d:%d: error: %s\n", d.source, d.span.line, d.span.col, d.message)
		}
		return 1
	}
	fmt.printf("OK: %s parsed %d top-level forms\n", args[2], len(parsed.exprs))
	return 0
}

cmd_gdl_check :: proc(args: []string) -> int {
	lib_dir := "lib"
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	infos, derr := os.read_all_directory_by_path(lib_dir, context.allocator)
	if derr != nil {
		fmt.eprintf("cannot read %s: %s\n", lib_dir, os.error_string(derr))
		return 1
	}
	defer os.file_info_slice_delete(infos, context.allocator)
	count := 0
	bad := 0
	for fi in infos {
		if fi.type != .Regular { continue }
		_, ext := os.split_filename(fi.name)
		if ext != "g" { continue }
		count += 1
		parsed := gdl.parse_file(fi.fullpath)
		if len(parsed.diagnostics) > 0 {
			bad += 1
			for d in parsed.diagnostics {
				fmt.eprintf("%s:%d:%d: error: %s\n", d.source, d.span.line, d.span.col, d.message)
			}
		}
		gdl.parsed_source_destroy(&parsed)
	}
	if bad > 0 {
		fmt.eprintf("FAILED: %d of %d GDL files had parse diagnostics\n", bad, count)
		return 1
	}
	fmt.printf("OK: %d GDL library files parsed without diagnostics\n", count)
	return 0
}

cmd_gdl_model :: proc(args: []string) -> int {
	lib_dir := "lib"
	module := ""
	has_module := false
	build_state := false
	variants := make([dynamic]string)
	defer delete(variants)
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case "--module":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			module = value
			has_module = true
		case "--variant":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			append(&variants, value)
		case "--state":
			build_state = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if !has_module {
		fmt.eprintln("gdl-model requires --module NAME")
		return 2
	}
	res := gdl.resolve_library_module(lib_dir, module)
	defer gdl.resolution_destroy(&res)
	model := gdl.model_from_resolution(&res, variants[:])
	defer gdl.model_destroy(&model)
	if len(model.diagnostics) > 0 {
		for d in model.diagnostics {
			fmt.eprintf("%s:%d:%d: error: %s\n", d.source, d.span.line, d.span.col, d.message)
		}
		return 1
	}
	fmt.printf(
		"module=%s title=%q types=%d props=%d tables=%d globals=%d sides=%d units=%d scorekeepers=%d diagnostics=%d\n",
		model.module, model.title, len(model.types), gdl.type_property_count(&model),
		len(model.tables), len(model.globals), len(model.sides), len(model.units),
		len(model.scorekeepers), gdl.model_diagnostic_count(&model),
	)
	if build_state {
		state, serr := engine.state_from_model(&model)
		defer engine.state_destroy(&state)
		if serr != "" {
			fmt.eprintf("state build error: %s\n", serr)
			return 1
		}
		bytes := engine.state_serialize(&state)
		defer delete(bytes)
		roundtrip, derr := engine.state_deserialize(bytes)
		defer engine.state_destroy(&roundtrip)
		if derr != "" {
			fmt.eprintf("state roundtrip error: %s\n", derr)
			delete(derr)
			return 1
		}
		bytes2 := engine.state_serialize(&roundtrip)
		defer delete(bytes2)
		if len(bytes) != len(bytes2) {
			fmt.eprintf("state roundtrip length mismatch\n")
			return 1
		}
		for i := 0; i < len(bytes); i += 1 {
			if bytes[i] != bytes2[i] {
				fmt.eprintf("state roundtrip byte mismatch at %d\n", i)
				return 1
			}
		}
		fmt.printf(
			"state types=%d tables=%d globals=%d sides=%d units=%d codec_bytes=%d roundtrip=ok\n",
			len(state.types), len(state.tables), len(state.globals), len(state.sides),
			len(state.units), len(bytes),
		)
	}
	return 0
}


cmd_state_dump_layers :: proc(args: []string) -> int {
	lib_dir := "lib"
	module := ""
	has_module := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case "--module":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			module = value
			has_module = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if !has_module {
		fmt.eprintln("state-dump-layers requires --module NAME")
		return 2
	}
	state, serr := engine.initialize_module_state(lib_dir, module, 12345, nil)
	defer engine.state_destroy(&state)
	if serr != "" {
		fmt.eprintf("state build error: %s\n", serr)
		return 1
	}
	w := int(state.geometry.width)
	h := int(state.geometry.height)
	fmt.printf("geometry %d %d xwrap=%v\n", w, h, state.geometry.xwrap)
	emit := proc(kind: string, id: i32, vals: []i32, w, h: int) {
		fmt.printf("layer %s %d %d %d\n", kind, id, w, h)
		for y := h - 1; y >= 0; y -= 1 {
			for x := 0; x < w; x += 1 {
				if x > 0 { fmt.print(" ") }
				fmt.print(vals[y * w + x])
			}
			fmt.print("\n")
		}
	}
	{
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.terrain { if i < len(vals) { vals[i] = i32(c) } }
		emit("terrain", 0, vals, w, h)
	}
	for al in state.layers.aux {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in al.cells { if i < len(vals) { vals[i] = i32(c) } }
		emit("aux", al.terrain_type, vals, w, h)
	}
	if len(state.layers.elevations) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.elevations { if i < len(vals) { vals[i] = i32(c) } }
		emit("elevations", 0, vals, w, h)
	}
	if len(state.layers.people) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.people { if i < len(vals) { vals[i] = i32(c) } }
		emit("people-sides", 0, vals, w, h)
	}
	if len(state.layers.control) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.control { if i < len(vals) { vals[i] = i32(c) } }
		emit("control-sides", 0, vals, w, h)
	}
	for ml in state.layers.materials {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in ml.cells { if i < len(vals) { vals[i] = i32(c) } }
		emit("material", ml.material_id, vals, w, h)
	}
	if len(state.layers.temperatures) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.temperatures { if i < len(vals) { vals[i] = i32(c) } }
		emit("temperatures", 0, vals, w, h)
	}
	if len(state.layers.clouds) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.clouds { if i < len(vals) { vals[i] = i32(c) } }
		emit("clouds", 0, vals, w, h)
	}
	if len(state.layers.winds) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.winds { if i < len(vals) { vals[i] = i32(c) } }
		emit("winds", 0, vals, w, h)
	}
	if len(state.layers.users) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.users { if i < len(vals) { vals[i] = i32(c) } }
		emit("user", 0, vals, w, h)
	}
	if len(state.layers.features) > 0 {
		fmt.printf("features %d\n", len(state.layers.features))
		for f in state.layers.features {
			fmt.printf("feature %d\t%s\t%s\t%d %d %d %d %d %d %d\n",
				f.id, f.feattype, f.name, f.size, f.x, f.y, f.xmin, f.xmax, f.ymin, f.ymax)
		}
	}
	if len(state.layers.feature_cells) > 0 {
		vals := make([]i32, w * h)
		defer delete(vals)
		for c, i in state.layers.feature_cells { if i < len(vals) { vals[i] = i32(c) } }
		emit("features-map", 0, vals, w, h)
	}
	return 0
}

cmd_state_dump_full :: proc(args: []string) -> int {
	lib_dir := "lib"
	module := ""
	has_module := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case "--module":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			module = value
			has_module = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if !has_module {
		fmt.eprintln("state-dump-full requires --module NAME")
		return 2
	}
	text, serr := engine.init_state_full_dump(lib_dir, module, 12345, nil)
	defer delete(text)
	if serr != "" {
		fmt.eprintf("state build error: %s\n", serr)
		return 1
	}
	fmt.print(text)
	return 0
}

cmd_state_snapshot :: proc(args: []string) -> int {
	lib_dir := "lib"
	module := ""
	has_module := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case "--module":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			module = value
			has_module = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if !has_module {
		fmt.eprintln("state-snapshot requires --module NAME")
		return 2
	}
	state, serr := engine.initialize_module_state(lib_dir, module, 12345, nil)
	defer engine.state_destroy(&state)
	if serr != "" {
		fmt.eprintf("state build error: %s\n", serr)
		return 1
	}
	snap := engine.state_canonical_init_snapshot(&state)
	defer delete(snap)
	fmt.print(snap)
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
	case "gdl-parse":
		code = cmd_gdl_parse(args)
	case "gdl-check":
		code = cmd_gdl_check(args)
	case "gdl-model":
		code = cmd_gdl_model(args)
	case "state-snapshot":
		code = cmd_state_snapshot(args)
	case "state-dump-layers":
		code = cmd_state_dump_layers(args)
	case "state-dump-full":
		code = cmd_state_dump_full(args)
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
