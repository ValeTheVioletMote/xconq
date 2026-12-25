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
	fmt.println("  xconq state-snapshot --module NAME [--lib DIR] [--side ID]")
	fmt.println("  xconq state-projection --module NAME --side ID [--lib DIR]")
	fmt.println("  xconq state-dump-layers --module NAME [--lib DIR]")
	fmt.println("  xconq state-dump-full --module NAME [--lib DIR]")
	fmt.println("  xconq run-script (--module NAME | --game PATH | --load-save FILE) --script FILE [--lib DIR] [--seed N] [--ai] [--save-out FILE] [--save-root DIR] [--side-projection ID]")
	fmt.println("  xconq save-state (--module NAME | --game PATH) --out FILE [--lib DIR] [--seed N] [--ai] [--script FILE] [--save-root DIR]")
	fmt.println("  xconq load-state FILE [--dump-full] [--dump-units] [--side-projection ID] [--save-root DIR]")
	fmt.println("  xconq import-xcq FILE [--dump-full] [--dump-units] [--side-projection ID] [--save-root DIR]")
	fmt.println("  xconq export-xcq (--module NAME | --game PATH | --load-save FILE) --out FILE [--lib DIR] [--seed N] [--ai] [--script FILE] [--save-root DIR]")
	fmt.println("  xconq query-action --module NAME --actor ID --action NAME [--arg N ...] [--seed N]")
	fmt.println("  xconq query-unit --module NAME --unit ID [--viewer-side ID] [--seed N]")
	fmt.println("  xconq query-plan --module NAME --unit ID [--seed N]")
	fmt.println("  xconq query-cell --module NAME --x N --y N [--viewer-side ID] [--seed N]")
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
	side_id: i32 = -1
	has_side := false
	game_path := ""
	has_game := false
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
		case "--game":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			game_path = value; has_game = true
		case "--side":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			n, nok := strconv.parse_i64(value)
			if !nok { fmt.eprintf("bad --side value %q\n", value); return 2 }
			side_id = i32(n); has_side = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if !has_module && !has_game {
		fmt.eprintln("state-snapshot requires --module NAME or --game PATH")
		return 2
	}
	if has_side {
		snap, serr: string
		if has_game { snap, serr = engine.side_projection_game_snapshot(lib_dir, game_path, side_id, 12345) }
		else { snap, serr = engine.side_projection_init_snapshot(lib_dir, module, side_id, 12345) }
		if serr != "" {
			fmt.eprintf("state build error: %s\n", serr)
			return 1
		}
		defer delete(snap)
		fmt.print(snap)
		return 0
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

cmd_state_projection :: proc(args: []string) -> int {
	lib_dir := "lib"
	module := ""
	has_module := false
	game_path := ""
	has_game := false
	side_id: i32 = -1
	has_side := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			lib_dir = value
		case "--module":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			module = value; has_module = true
		case "--game":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			game_path = value; has_game = true
		case "--side":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			n, nok := strconv.parse_i64(value)
			if !nok { fmt.eprintf("bad --side value %q\n", value); return 2 }
			side_id = i32(n); has_side = true
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if (!has_module && !has_game) || !has_side {
		fmt.eprintln("state-projection requires (--module NAME | --game PATH) --side ID")
		return 2
	}
	rt: engine.Runtime
	serr: string
	if has_game { rt, serr = engine.runtime_init_game(lib_dir, game_path, 12345) }
	else { rt, serr = engine.runtime_init(lib_dir, module, 12345, nil) }
	defer engine.runtime_destroy(&rt)
	if serr != "" {
		fmt.eprintf("runtime init error: %s\n", serr)
		return 1
	}
	text, ok := engine.runtime_side_projection_text(&rt, side_id)
	if !ok {
		fmt.eprintf("unknown side %d\n", side_id)
		return 1
	}
	defer delete(text)
	fmt.print(text)
	return 0
}

Runtime_CLI_Options :: struct {
	lib_dir:    string,
	module:     string,
	has_module: bool,
	game_path:  string,
	has_game:   bool,
	load_save:  string,
	save_root:  string,
	seed:       u64,
	allow_ai:   bool,
}

parse_runtime_cli :: proc(args: []string, start: int, opts: ^Runtime_CLI_Options) -> bool {
	opts.lib_dir = "lib"
	opts.seed = 12345
	for i := start; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			opts.lib_dir = v
		case "--module":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			opts.module = v
			opts.has_module = true
		case "--game":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			opts.game_path = v
			opts.has_game = true
		case "--seed":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			parsed, pok := strconv.parse_u64(v)
			if !pok {
				fmt.eprintf("bad --seed value %q\n", v)
				return false
			}
			opts.seed = parsed
		case "--ai":
			opts.allow_ai = true
		case "--load-save":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			opts.load_save = v
		case "--save-root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return false }
			opts.save_root = v
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return false
		}
	}
	modes := 0
	if opts.has_module { modes += 1 }
	if opts.has_game { modes += 1 }
	if len(opts.load_save) > 0 { modes += 1 }
	if modes != 1 {
		fmt.eprintln("specify exactly one of --module NAME, --game PATH, or --load-save FILE")
		return false
	}
	return true
}

init_runtime_cli :: proc(opts: ^Runtime_CLI_Options) -> (engine.Runtime, string) {
	if len(opts.load_save) > 0 {
		return engine.runtime_load_file(opts.load_save, opts.save_root)
	}
	if opts.has_game {
		return engine.runtime_init_game_ai(opts.lib_dir, opts.game_path, opts.seed, opts.allow_ai)
	}
	return engine.runtime_init_ai(opts.lib_dir, opts.module, opts.seed, nil, opts.allow_ai)
}

cmd_run_script :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	script_path := ""
	save_out := ""
	dump_units := false
	dump_full := false
	projection_side: i32 = -1
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--script" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			script_path = v
			continue
		}
		if args[i] == "--save-out" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			save_out = v
			continue
		}
		if args[i] == "--dump-units" { dump_units = true; continue }
		if args[i] == "--dump-full" { dump_full = true; continue }
		if args[i] == "--ai" { opts.allow_ai = true; continue }
		if args[i] == "--side-projection" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			n, nok := strconv.parse_i64(v)
			if !nok { fmt.eprintf("bad --side-projection value %q\n", v); return 2 }
			projection_side = i32(n)
			continue
		}
		switch args[i] {
		case "--lib", "--module", "--game", "--seed", "--load-save", "--save-root":
			if i + 1 >= len(args) {
				fmt.eprintf("missing value for %s\n", args[i])
				return 2
			}
			i += 1
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	if len(script_path) == 0 {
		fmt.eprintln("run-script requires --script FILE")
		return 2
	}
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--script" || args[i] == "--save-out" {
			i += 1
			continue
		}
		if args[i] == "--dump-units" || args[i] == "--dump-full" || args[i] == "--ai" { continue }
		if args[i] == "--side-projection" { i += 1; continue }
		append(&filtered, args[i])
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	data, rerr := os.read_entire_file(script_path, context.allocator)
	if rerr != nil {
		fmt.eprintf("cannot read %s: %s\n", script_path, os.error_string(rerr))
		return 1
	}
	defer delete(data)
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" {
		fmt.eprintf("runtime init error: %s\n", serr)
		return 1
	}
	last_save_error := ""
	it := string(data)
	for raw in strings.split_lines_iterator(&it) {
		line := strings.trim_space(raw)
		if len(line) == 0 || strings.has_prefix(line, "#") || strings.has_prefix(line, ";") {
			continue
		}
		out, cmd, perr := engine.runtime_execute_line(&rt, line)
		if perr != "" {
			fmt.printf("error %s\n", perr)
			engine.command_destroy(&cmd)
			continue
		}
		if out.has_action_line {
			text := engine.runtime_action_line_outcome(&rt, &out)
			fmt.println(text)
			delete(text)
		} else if out.status == .Rejected {
			fmt.printf("reject %s\n", engine.reject_reason_name(out.reason))
		} else if out.status == .ClassifiedOnly {
			fmt.printf("classified %s %s\n", cmd.name, engine.command_class_name(cmd.class))
		} else if out.status == .Unsupported {
			fmt.printf("unsupported %s\n", cmd.name)
		} else if cmd.verb_kind == .Task {
			fmt.printf("task-queued %s\n", cmd.name)
		} else {
			fmt.printf("ok %s\n", cmd.name)
		}
		if cmd.verb_kind == .Builtin && cmd.name == "save" {
			path_to_save := save_out
			if len(path_to_save) == 0 { path_to_save = "out/mercurius/save.mrcs" }
			last_save_error = engine.runtime_save_file(&rt, path_to_save, opts.save_root)
			if last_save_error != "" {
				fmt.eprintf("save error: %s\n", last_save_error)
			}
		}
		// Mirror the historical post-input run_game loop for pending
		// task/prepped-action work and turn progression.
		_ = engine.runtime_run_turn(&rt)
		engine.command_destroy(&cmd)
	}
	if len(save_out) > 0 {
		last_save_error = engine.runtime_save_file(&rt, save_out, opts.save_root)
		if last_save_error != "" {
			fmt.eprintf("save error: %s\n", last_save_error)
			return 1
		}
	}
	if dump_units {
		text := engine.runtime_format_units(&rt)
		fmt.print(text)
		delete(text)
	}
	if dump_full {
		text := engine.runtime_dump_full(&rt)
		fmt.print(text)
		delete(text)
	}
	if projection_side >= 0 {
		text, ok := engine.runtime_side_projection_text(&rt, projection_side)
		if !ok {
			fmt.eprintf("unknown projection side %d\n", projection_side)
			return 1
		}
		fmt.print(text)
		delete(text)
	}
	return 0
}

cmd_import_xcq :: proc(args: []string) -> int {
	path := ""
	save_root := ""
	dump_units := false
	dump_full := false
	projection_side: i32 = -1
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--save-root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			save_root = v
		case "--dump-units": dump_units = true
		case "--dump-full": dump_full = true
		case "--side-projection":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			n, nok := strconv.parse_i64(v)
			if !nok { fmt.eprintf("bad --side-projection value %q\n", v); return 2 }
			projection_side = i32(n)
		case:
			if len(path) != 0 { fmt.eprintf("unexpected argument: %s\n", args[i]); return 2 }
			path = args[i]
		}
	}
	if len(path) == 0 { fmt.eprintln("import-xcq requires FILE"); return 2 }
	rt, err := engine.runtime_import_xcq_file(path, save_root)
	defer engine.runtime_destroy(&rt)
	if err != "" { fmt.eprintf("import error: %s\n", err); return 1 }
	if dump_units {
		text := engine.runtime_format_units(&rt)
		fmt.print(text)
		delete(text)
	}
	if dump_full {
		text := engine.runtime_dump_full(&rt)
		fmt.print(text)
		delete(text)
	}
	if projection_side >= 0 {
		text, ok := engine.runtime_side_projection_text(&rt, projection_side)
		if !ok { fmt.eprintf("unknown projection side %d\n", projection_side); return 1 }
		fmt.print(text)
		delete(text)
	}
	return 0
}

cmd_save_state :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	out_path := ""
	script_path := ""
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--out" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			out_path = v
			continue
		}
		if args[i] == "--script" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			script_path = v
			continue
		}
		append(&filtered, args[i])
		if args[i] == "--lib" || args[i] == "--module" || args[i] == "--game" ||
			args[i] == "--seed" || args[i] == "--save-root" {
			if i + 1 >= len(args) { fmt.eprintf("missing value for %s\n", args[i]); return 2 }
			i += 1
			append(&filtered, args[i])
		}
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if len(out_path) == 0 {
		fmt.eprintln("save-state requires --out FILE")
		return 2
	}
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	if len(script_path) > 0 {
		data, rerr := os.read_entire_file(script_path, context.allocator)
		if rerr != nil {
			fmt.eprintf("cannot read %s: %s\n", script_path, os.error_string(rerr))
			return 1
		}
		defer delete(data)
		it := string(data)
		for raw in strings.split_lines_iterator(&it) {
			line := strings.trim_space(raw)
			if len(line) == 0 || strings.has_prefix(line, "#") || strings.has_prefix(line, ";") { continue }
			out, cmd, perr := engine.runtime_execute_line(&rt, line)
			if perr != "" {
				fmt.printf("error %s\n", perr)
				engine.command_destroy(&cmd)
				continue
			}
			if out.has_action_line {
				text := engine.runtime_action_line_outcome(&rt, &out)
				fmt.println(text)
				delete(text)
			} else if out.status == .Rejected {
				fmt.printf("reject %s\n", engine.reject_reason_name(out.reason))
			} else if cmd.verb_kind == .Task {
				fmt.printf("task-queued %s\n", cmd.name)
			} else {
				fmt.printf("ok %s\n", cmd.name)
			}
			_ = engine.runtime_run_turn(&rt)
			engine.command_destroy(&cmd)
		}
	}
	werr := engine.runtime_save_file(&rt, out_path, opts.save_root)
	if werr != "" { fmt.eprintf("save error: %s\n", werr); return 1 }
	fmt.printf("saved %s\n", out_path)
	return 0
}

cmd_export_xcq :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	out_path := ""
	script_path := ""
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--out" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			out_path = v
			continue
		}
		if args[i] == "--script" {
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			script_path = v
			continue
		}
		append(&filtered, args[i])
		if args[i] == "--lib" || args[i] == "--module" || args[i] == "--game" ||
			args[i] == "--seed" || args[i] == "--load-save" || args[i] == "--save-root" {
			if i + 1 >= len(args) {
				fmt.eprintf("missing value for %s\n", args[i])
				return 2
			}
			i += 1
			append(&filtered, args[i])
		}
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if len(out_path) == 0 {
		fmt.eprintln("export-xcq requires --out FILE")
		return 2
	}
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	if len(script_path) > 0 {
		data, rerr := os.read_entire_file(script_path, context.allocator)
		if rerr != nil {
			fmt.eprintf("cannot read %s: %s\n", script_path, os.error_string(rerr))
			return 1
		}
		defer delete(data)
		it := string(data)
		for raw in strings.split_lines_iterator(&it) {
			line := strings.trim_space(raw)
			if len(line) == 0 || strings.has_prefix(line, "#") || strings.has_prefix(line, ";") { continue }
			out, cmd, perr := engine.runtime_execute_line(&rt, line)
			if perr != "" {
				fmt.printf("error %s\n", perr)
				engine.command_destroy(&cmd)
				continue
			}
			if out.has_action_line {
				text := engine.runtime_action_line_outcome(&rt, &out)
				fmt.println(text)
				delete(text)
			} else if out.status == .Rejected {
				fmt.printf("reject %s\n", engine.reject_reason_name(out.reason))
			} else if cmd.verb_kind == .Task {
				fmt.printf("task-queued %s\n", cmd.name)
			} else {
				fmt.printf("ok %s\n", cmd.name)
			}
			_ = engine.runtime_run_turn(&rt)
			engine.command_destroy(&cmd)
		}
	}
	werr := engine.xcq_export_file(&rt.st, out_path, opts.save_root)
	if werr != "" { fmt.eprintf("export error: %s\n", werr); return 1 }
	fmt.printf("exported %s\n", out_path)
	return 0
}

cmd_load_state :: proc(args: []string) -> int {
	path := ""
	save_root := ""
	dump_units := false
	dump_full := false
	projection_side: i32 = -1
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--save-root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			save_root = v
		case "--dump-units": dump_units = true
		case "--dump-full": dump_full = true
		case "--side-projection":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			n, nok := strconv.parse_i64(v)
			if !nok { fmt.eprintf("bad --side-projection value %q\n", v); return 2 }
			projection_side = i32(n)
		case:
			if len(path) != 0 {
				fmt.eprintf("unexpected argument: %s\n", args[i])
				return 2
			}
			path = args[i]
		}
	}
	if len(path) == 0 { fmt.eprintln("load-state requires FILE"); return 2 }
	rt, err := engine.runtime_load_file(path, save_root)
	defer engine.runtime_destroy(&rt)
	if err != "" { fmt.eprintf("load error: %s\n", err); return 1 }
	if dump_units {
		text := engine.runtime_format_units(&rt)
		fmt.print(text)
		delete(text)
	}
	if dump_full {
		text := engine.runtime_dump_full(&rt)
		fmt.print(text)
		delete(text)
	}
	if projection_side >= 0 {
		text, ok := engine.runtime_side_projection_text(&rt, projection_side)
		if !ok { fmt.eprintf("unknown projection side %d\n", projection_side); return 1 }
		fmt.print(text)
		delete(text)
	}
	return 0
}

cmd_query_action :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	actor: i32 = -1
	action_name := ""
	arg_vals := make([dynamic]i32)
	defer delete(arg_vals)
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib", "--module", "--game", "--seed":
			if i + 1 >= len(args) || args[i + 1] == "" { return 2 }
			i += 1
		case "--actor":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { fmt.eprintf("bad --actor value\n"); return 2 }
			actor = i32(v)
			i += 1
		case "--action":
			if i + 1 >= len(args) { return 2 }
			action_name = args[i + 1]
			i += 1
		case "--arg":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { fmt.eprintf("bad --arg value\n"); return 2 }
			append(&arg_vals, i32(v))
			i += 1
		case "--args":
			if i + 1 >= len(args) { return 2 }
			fields := strings.fields(args[i + 1])
			defer delete(fields)
			for f in fields {
				v, ok := strconv.parse_i64(f)
				if !ok { fmt.eprintf("bad --args value %q\n", f); return 2 }
				append(&arg_vals, i32(v))
			}
			i += 1
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--actor" || args[i] == "--action" || args[i] == "--arg" || args[i] == "--args" {
			i += 1
			continue
		}
		append(&filtered, args[i])
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if actor < 0 || len(action_name) == 0 {
		fmt.eprintln("query-action requires --actor ID --action NAME")
		return 2
	}
	kind, found := engine.action_lookup(action_name)
	if !found {
		fmt.eprintf("unknown action: %s\n", action_name)
		return 1
	}
	required := len(gdl.ACTION_DEFS[kind].argtypes)
	if len(arg_vals) < required {
		fmt.eprintf("action %s requires %d arguments\n", action_name, required)
		return 1
	}
	action := engine.Action_State{kind = kind}
	for i := 0; i < required && i < engine.MAX_ACTION_ARGS; i += 1 {
		action.args[i] = arg_vals[i]
	}
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" {
		fmt.eprintf("runtime init error: %s\n", serr)
		return 1
	}
	q := engine.runtime_query_action(&rt, actor, action)
	fmt.printf("action %s result=%s legal=%v check-implemented=%v do-implemented=%v\n",
		action_name, engine.action_result_name(q.result),
		engine.action_result_success(q.result), q.check_implemented, q.do_implemented)
	return 0
}

cmd_query_unit :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	unit_id: i32 = -1
	viewer_side: i32 = -1
	has_viewer := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib", "--module", "--game", "--seed":
			if i + 1 >= len(args) { return 2 }
			i += 1
		case "--unit":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			unit_id = i32(v)
			i += 1
		case "--viewer-side":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			viewer_side = i32(v); has_viewer = true
			i += 1
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--unit" || args[i] == "--viewer-side" { i += 1; continue }
		append(&filtered, args[i])
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if unit_id < 0 { fmt.eprintln("query-unit requires --unit ID"); return 2 }
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	q := engine.runtime_query_unit(&rt, unit_id)
	if has_viewer { q = engine.runtime_query_unit_for_side(&rt, viewer_side, unit_id) }
	if !q.found { fmt.printf("unit %d found=false\n", unit_id); return 0 }
	if q.from_view {
		fmt.printf("unit %d type=%s side=%d x=%d y=%d z=0 hp=0 acp=0 init-acp=0 alive=true actor=false plan=false/? tasks=0 asleep=false reserve=false delayed=false wait=false view-date=%d complete=%v\n",
			q.id, q.utype_name, q.side_id, q.x, q.y, q.view_date, q.view_complete)
		return 0
	}
	fmt.printf("unit %d type=%s side=%d x=%d y=%d z=%d hp=%d acp=%d init-acp=%d alive=%v actor=%v plan=%v/%s tasks=%d asleep=%v reserve=%v delayed=%v wait=%v\n",
		q.id, q.utype_name, q.side_id, q.x, q.y, q.z, q.hp, q.acp, q.init_acp,
		q.alive, q.actor_present, q.has_plan, q.plan_type_name, q.task_count,
		q.asleep, q.reserve, q.delayed, q.waiting_for_tasks)
	return 0
}

cmd_query_plan :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	unit_id: i32 = -1
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib", "--module", "--game", "--seed":
			if i + 1 >= len(args) { return 2 }
			i += 1
		case "--unit":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			unit_id = i32(v)
			i += 1
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--unit" { i += 1; continue }
		append(&filtered, args[i])
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if unit_id < 0 { fmt.eprintln("query-plan requires --unit ID"); return 2 }
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	q := engine.runtime_query_plan(&rt, unit_id)
	defer engine.query_plan_result_destroy(&q)
	if !q.found { fmt.printf("plan %d found=false\n", unit_id); return 0 }
	fmt.printf("plan %d present=%v type=%s tasks=%d asleep=%v reserve=%v delayed=%v wait=%v ai=%v last-result=%s last-outcome=%s\n",
		unit_id, q.present, q.kind_name, len(q.tasks), q.asleep, q.reserve, q.delayed,
		q.waiting_for_tasks, q.ai_control, engine.action_result_name(q.last_result),
		engine.task_outcome_name(q.last_task_outcome))
	for t in q.tasks {
		name := "?"
		if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) {
			name = gdl.TASK_DEFS[t.kind].name
		}
		fmt.printf("task %s exec=%d retry=%d", name, t.execnum, t.retrynum)
		argc := 0
		if t.kind >= 0 && int(t.kind) < len(gdl.TASK_DEFS) {
			argc = len(gdl.TASK_DEFS[t.kind].argtypes)
		}
		for i := 0; i < argc && i < engine.MAX_TASK_ARGS; i += 1 {
			fmt.printf(" %d", t.args[i])
		}
		fmt.printf("\n")
	}
	return 0
}

cmd_query_cell :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	x: i32 = 0
	y: i32 = 0
	has_x := false
	has_y := false
	viewer_side: i32 = -1
	has_viewer := false
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib", "--module", "--game", "--seed":
			if i + 1 >= len(args) { return 2 }
			i += 1
		case "--x":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			x = i32(v); has_x = true; i += 1
		case "--y":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			y = i32(v); has_y = true; i += 1
		case "--viewer-side":
			if i + 1 >= len(args) { return 2 }
			v, ok := strconv.parse_i64(args[i + 1])
			if !ok { return 2 }
			viewer_side = i32(v); has_viewer = true; i += 1
		case:
			fmt.eprintf("unknown option: %s\n", args[i])
			return 2
		}
	}
	filtered := make([dynamic]string, 0, len(args))
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		if args[i] == "--x" || args[i] == "--y" || args[i] == "--viewer-side" { i += 1; continue }
		append(&filtered, args[i])
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	if !has_x || !has_y { fmt.eprintln("query-cell requires --x N --y N"); return 2 }
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	q := engine.runtime_query_cell(&rt, x, y)
	if has_viewer { q = engine.runtime_query_cell_for_side(&rt, viewer_side, x, y) }
	if q.from_view {
		fmt.printf("cell %d %d in-area=%v visible=%v terrain=%d elevation=%d people=%v control=%v\n",
			x, y, q.in_area, q.visible, q.terrain_type, q.elevation, q.has_people, q.has_control)
		return 0
	}
	fmt.printf("cell %d %d in-area=%v terrain=%d elevation=%d people=%v control=%v\n",
		x, y, q.in_area, q.terrain_type, q.elevation, q.has_people, q.has_control)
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
	case "state-projection":
		code = cmd_state_projection(args)
	case "state-dump-layers":
		code = cmd_state_dump_layers(args)
	case "state-dump-full":
		code = cmd_state_dump_full(args)
	case "run-script":
		code = cmd_run_script(args)
	case "save-state":
		code = cmd_save_state(args)
	case "load-state":
		code = cmd_load_state(args)
	case "export-xcq":
		code = cmd_export_xcq(args)
	case "import-xcq":
		code = cmd_import_xcq(args)
	case "query-action":
		code = cmd_query_action(args)
	case "query-unit":
		code = cmd_query_unit(args)
	case "query-plan":
		code = cmd_query_plan(args)
	case "query-cell":
		code = cmd_query_cell(args)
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
