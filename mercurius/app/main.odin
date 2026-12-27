package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

import "mercurius:engine"
import "mercurius:gdl"
import mnet "mercurius:net"
import "mercurius:oracle"
import "mercurius:trace"
import "mercurius:ui"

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
	fmt.println("  xconq --server (--module NAME | --game PATH | --load-save FILE) [--bind HOST] [--port N] [--auth-token T] [--host-token T] [--max-frame N] [--max-clients N] [--rate-limit N] [--max-requests N] [--duration-ms N] [--once] [--verbose]")
	fmt.println("  xconq client --host HOST --port N [--auth-token T] [--host-token T] [--name NAME] [--side ID] [--resume TOKEN] [--script FILE] [--command LINE] [--snapshot [--snapshot-out FILE]] [--delta-since N --base-snapshot FILE] [--start] [--ai TYPE] [--list] [--ping TEXT] [--shutdown] [--token-out FILE]")
	fmt.println("  xconq design-edit (--module NAME | --game PATH | --load-save FILE) [--script FILE] [--eval FORM] [--import-map FILE] [--export-map FILE] [--save-out FILE] [--export-xcq FILE] [--dump-full] [--dump-units] [--dump-layers] [--side-projection ID] [--lib DIR] [--seed N] [--ai] [--save-root DIR]")
	fmt.println("  xconq gdl-inspect FILE [--canonical] [--out FILE] [--root DIR]")
	fmt.println("  xconq imf-inspect FILE [--canonical] [--out FILE] [--root DIR]")
	fmt.println("  xconq imf-convert FILE [FILE ...] [--out FILE] [--root DIR]")
	fmt.println("  xconq query-action --module NAME --actor ID --action NAME [--arg N ...] [--seed N]")
	fmt.println("  xconq query-unit --module NAME --unit ID [--viewer-side ID] [--seed N]")
	fmt.println("  xconq query-plan --module NAME --unit ID [--seed N]")
	fmt.println("  xconq query-cell --module NAME --x N --y N [--viewer-side ID] [--seed N]")
	fmt.println("  xconq ui-script [--lib DIR] [--save-root DIR] [--script FILE | --eval LINE]")
	fmt.println("  xconq ui-snapshot [--lib DIR] --module NAME --out FILE.ppm [--size WxH] [--start] [--menu ACTION ...]")
	fmt.println("  xconq ui-benchmark [--lib DIR] --module NAME [--start] [--frames N]")
	fmt.println("  xconq audio-probe [--sounds DIR] [--cue NAME] [--volume N]")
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
	seed: u64 = 12345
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
		case "--seed":
			value, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			parsed, parsed_ok := strconv.parse_u64(value)
			if !parsed_ok { fmt.eprintf("bad --seed value %q\n", value); return 2 }
			seed = parsed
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
	if has_module == has_game {
		fmt.eprintln("state-snapshot requires exactly one of --module NAME or --game PATH")
		return 2
	}
	if has_side {
		snap, serr: string
		if has_game { snap, serr = engine.side_projection_game_snapshot(lib_dir, game_path, side_id, seed) }
		else { snap, serr = engine.side_projection_init_snapshot(lib_dir, module, side_id, 12345) }
		if serr != "" {
			fmt.eprintf("state build error: %s\n", serr)
			return 1
		}
		defer delete(snap)
		fmt.print(snap)
		return 0
	}
	state: engine.Game_State
	serr: string
	if has_game {
		state, serr = engine.initialize_game_state(lib_dir, game_path, seed, nil)
	} else {
		state, serr = engine.initialize_module_state(lib_dir, module, seed, nil)
	}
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


// ---- M13 headless authoritative server and protocol client ----

cmd_server :: proc(args: []string, start: int) -> int {
	opts := Runtime_CLI_Options{lib_dir = "lib", seed = 12345}
	cfg := mnet.server_default_config()
	port_set := false
	for i := start; i < len(args); i += 1 {
		arg := args[i]
		switch arg {
		case "--server", "--serve":
			continue
		case "--module":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			opts.module = v; opts.has_module = true
		case "--game":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			opts.game_path = v; opts.has_game = true
		case "--load-save":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			opts.load_save = v
		case "--lib":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			opts.lib_dir = v
		case "--save-root":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			opts.save_root = v
		case "--seed":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_u64(v); if !nok { fmt.eprintf("bad --seed value %q\n", v); return 2 }
			opts.seed = n
		case "--ai":
			opts.allow_ai = true
		case "--bind", "--host", "--address", "--listen":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			cfg.bind_host = v
		case "--port", "--server-port":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n < 0 || n > 65535 { fmt.eprintf("bad --port value %q\n", v); return 2 }
			cfg.port = int(n); port_set = true
		case "--auth-token", "--token", "--password", "--auth":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			cfg.auth_token = v
		case "--host-token", "--admin-token":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			cfg.host_token = v
		case "--max-frame":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --max-frame value %q\n", v); return 2 }
			cfg.max_frame = int(n)
		case "--max-clients":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --max-clients value %q\n", v); return 2 }
			cfg.max_clients = int(n)
		case "--max-sessions":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --max-sessions value %q\n", v); return 2 }
			cfg.max_sessions = int(n)
		case "--rate-limit":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n < 0 { fmt.eprintf("bad --rate-limit value %q\n", v); return 2 }
			cfg.rate_limit = int(n)
		case "--rate-window-ms":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --rate-window-ms value %q\n", v); return 2 }
			cfg.rate_window_ms = int(n)
		case "--duration-ms":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --duration-ms value %q\n", v); return 2 }
			cfg.duration_ms = int(n)
		case "--max-requests":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --max-requests value %q\n", v); return 2 }
			cfg.max_requests = int(n)
		case "--once":
			cfg.once = true
		case "--require-start":
			cfg.require_start = true
		case "--verbose":
			cfg.verbose = true
		case:
			if !port_set && arg[0] >= '0' && arg[0] <= '9' {
				n, nok := strconv.parse_i64(arg)
				if nok && n >= 0 && n <= 65535 { cfg.port = int(n); port_set = true; continue }
			}
			fmt.eprintf("unknown server option: %s\n", arg)
			return 2
		}
	}
	modes := 0
	if opts.has_module { modes += 1 }
	if opts.has_game { modes += 1 }
	if len(opts.load_save) > 0 { modes += 1 }
	if modes != 1 {
		fmt.eprintln("--server requires exactly one of --module NAME, --game PATH, or --load-save FILE")
		return 2
	}
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	code, nerr := mnet.server_run(&rt, cfg)
	if nerr != "" { fmt.eprintf("server error: %s\n", nerr); return 1 }
	return code
}

cmd_client :: proc(args: []string, start: int) -> int {
	host := "127.0.0.1"
	port := 7777
	auth_token := ""
	host_token := ""
	name := ""
	resume := ""
	side_id: i32 = -1
	have_side := false
	script_path := ""
	commands := make([dynamic]string)
	defer delete(commands)
	script_data: []u8 = nil
	defer { if len(script_data) > 0 { delete(script_data) } }
	do_start := false
	do_list := false
	do_snapshot := false
	do_shutdown := false
	do_ping := false
	ping_text := ""
	ai_type := ""
	have_ai := false
	ai_side: i32 = -1
	token_out := ""
	snapshot_out := ""
	base_snapshot := ""
	have_delta := false
	delta_since: u32 = 0
	snapshot_side: i32 = -1
	max_frame := 256 * 1024
	timeout_ms := 5000
	verbose := false
	for i := start; i < len(args); i += 1 {
		arg := args[i]
		switch arg {
		case "--client":
			continue
		case "--host", "--server", "--address", "--server-host":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			host = v
		case "--port", "--server-port":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 || n > 65535 { fmt.eprintf("bad --port value %q\n", v); return 2 }
			port = int(n)
		case "--auth-token", "--token", "--password", "--auth":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			auth_token = v
		case "--host-token", "--admin-token":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			host_token = v
		case "--name", "--display-name", "--player-name", "--user":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			name = v
		case "--resume", "--session-token":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			resume = v
		case "--side", "--side-id", "--assign-side":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok { fmt.eprintf("bad --side value %q\n", v); return 2 }
			side_id = i32(n); have_side = true
		case "--snapshot-side":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok { fmt.eprintf("bad --snapshot-side value %q\n", v); return 2 }
			snapshot_side = i32(n)
		case "--script":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			script_path = v
		case "--command":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			append(&commands, v)
		case "--start", "--start-game":
			do_start = true
		case "--list":
			do_list = true
		case "--snapshot":
			do_snapshot = true
		case "--snapshot-out":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			snapshot_out = v
			do_snapshot = true
		case "--base-snapshot":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			base_snapshot = v
		case "--delta-since":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_u64(v); if !nok { fmt.eprintf("bad --delta-since value %q\n", v); return 2 }
			delta_since = u32(n); have_delta = true; do_snapshot = true
		case "--shutdown", "--stop-server":
			do_shutdown = true
		case "--ping":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			ping_text = v; do_ping = true
		case "--ai":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			ai_type = v; have_ai = true
		case "--ai-side":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok { fmt.eprintf("bad --ai-side value %q\n", v); return 2 }
			ai_side = i32(n)
		case "--token-out":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			token_out = v
		case "--max-frame":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --max-frame value %q\n", v); return 2 }
			max_frame = int(n)
		case "--timeout-ms":
			v, ok := next_flag_value(args, &i, arg); if !ok { return 2 }
			n, nok := strconv.parse_i64(v); if !nok || n <= 0 { fmt.eprintf("bad --timeout-ms value %q\n", v); return 2 }
			timeout_ms = int(n)
		case "--verbose":
			verbose = true
		case:
			fmt.eprintf("unknown client option: %s\n", arg)
			return 2
		}
	}

	client: mnet.Net_Client
	if cerr := mnet.client_connect(&client, host, port, timeout_ms, max_frame); cerr != "" {
		fmt.eprintf("client error: %s\n", cerr)
		return 1
	}
	defer mnet.client_close(&client)

	welcome, herr := mnet.client_hello(&client, auth_token, host_token, name, resume, -1)
	defer mnet.net_welcome_destroy(&welcome)
	if herr != "" { fmt.eprintf("client error: %s\n", herr); return 1 }
	if welcome.status != .Ok {
		fmt.eprintf("connect rejected: %s %s\n", mnet.net_status_name(welcome.status), welcome.message)
		return 1
	}
	if verbose {
		fmt.printf("connected session=%s side=%d host=%v turn=%d\n",
			client.session_token, client.side_id, client.is_host, client.turn)
	}

	if have_side {
		assign, aerr := mnet.client_assign_side(&client, side_id, name)
		defer mnet.net_assign_reply_destroy(&assign)
		if aerr != "" { fmt.eprintf("client error: %s\n", aerr); return 1 }
		if assign.status != .Ok {
			fmt.eprintf("assign rejected: %s %s\n", mnet.net_status_name(assign.status), assign.message)
			return 1
		}
	}
	if len(token_out) > 0 {
		tok_line := strings.concatenate([]string{client.session_token, "\n"})
		defer delete(tok_line)
		if werr := os.write_entire_file(token_out, tok_line); werr != nil {
			fmt.eprintf("cannot write token file %s: %s\n", token_out, os.error_string(werr))
			return 1
		}
	}
	if have_ai {
		target := ai_side
		if target < 0 { target = client.side_id }
		if target < 0 { fmt.eprintln("--ai requires --side or --ai-side"); return 1 }
		sr, serr := mnet.client_set_ai(&client, target, ai_type)
		defer mnet.net_status_reply_destroy(&sr)
		if serr != "" { fmt.eprintf("client error: %s\n", serr); return 1 }
		if sr.status != .Ok {
			fmt.eprintf("set-ai rejected: %s %s\n", mnet.net_status_name(sr.status), sr.message)
			return 1
		}
		if verbose { fmt.printf("ai side=%d type=%s\n", target, ai_type) }
	}
	if do_list {
		lr, lerr := mnet.client_list(&client)
		defer mnet.net_text_reply_destroy(&lr)
		if lerr != "" { fmt.eprintf("client error: %s\n", lerr); return 1 }
		if lr.status != .Ok {
			fmt.eprintf("list rejected: %s %s\n", mnet.net_status_name(lr.status), lr.message)
			return 1
		}
		fmt.print(lr.text)
	}
	if do_start {
		sr, serr := mnet.client_start(&client)
		defer mnet.net_start_reply_destroy(&sr)
		if serr != "" { fmt.eprintf("client error: %s\n", serr); return 1 }
		if sr.status != .Ok {
			fmt.eprintf("start rejected: %s %s\n", mnet.net_status_name(sr.status), sr.message)
			return 1
		}
		if verbose { fmt.printf("started turn=%d state=%d\n", client.turn, client.state_version) }
	}
	if do_ping {
		pr, perr := mnet.client_ping(&client, 0x4d3133, ping_text)
		defer mnet.net_pong_destroy(&pr)
		if perr != "" { fmt.eprintf("client error: %s\n", perr); return 1 }
		if pr.status != .Ok {
			fmt.eprintf("ping rejected: %s %s\n", mnet.net_status_name(pr.status), pr.message)
			return 1
		}
		fmt.printf("pong nonce=%d text=%s state=%d\n", pr.nonce, pr.text, pr.state_version)
	}

	if len(script_path) > 0 {
		data, rerr := os.read_entire_file(script_path, context.allocator)
		if rerr != nil {
			fmt.eprintf("cannot read script %s: %s\n", script_path, os.error_string(rerr))
			return 1
		}
		script_data = data
		it := string(script_data)
		for raw in strings.split_lines_iterator(&it) {
			line := strings.trim_space(raw)
			if len(line) == 0 || strings.has_prefix(line, "#") || strings.has_prefix(line, ";") { continue }
			append(&commands, line)
		}
	}
	for line in commands {
		rep, cerr := mnet.client_command(&client, line)
		if cerr != "" {
			fmt.eprintf("client error: %s\n", cerr)
			return 1
		}
		if rep.status != .Ok {
			if len(rep.display_line) > 0 { fmt.println(rep.display_line) } else {
				fmt.printf("reject %s\n", mnet.net_status_name(rep.status))
			}
		} else {
			fmt.println(rep.display_line)
		}
		mnet.net_command_reply_destroy(&rep)
	}

	if do_snapshot {
		target := snapshot_side
		if target < 0 { target = client.side_id }
		if target < 0 { fmt.eprintln("snapshot requires a side assignment or --snapshot-side"); return 1 }
		base: []u8 = nil
		defer { if len(base) > 0 { delete(base) } }
		base_valid := false
		if have_delta {
			if len(base_snapshot) == 0 {
				fmt.eprintln("--delta-since requires --base-snapshot FILE")
				return 1
			}
			bdata, berr := os.read_entire_file(base_snapshot, context.allocator)
			if berr != nil { fmt.eprintf("cannot read base snapshot %s: %s\n", base_snapshot, os.error_string(berr)); return 1 }
			base = bdata
			base_valid = true
		}
		rep, serr := mnet.client_snapshot(&client, target, delta_since if have_delta else 0, have_delta)
		defer mnet.net_snapshot_reply_destroy(&rep)
		if serr != "" { fmt.eprintf("client error: %s\n", serr); return 1 }
		if rep.status != .Ok {
			fmt.eprintf("snapshot rejected: %s %s\n", mnet.net_status_name(rep.status), rep.message)
			return 1
		}
		final_data: []u8 = nil
		if have_delta && base_valid && !rep.full {
			applied, derr := mnet.net_delta_apply(base, rep.data)
			if derr != "" { fmt.eprintf("delta apply failed: %s\n", derr); return 1 }
			final_data = applied
		} else {
			final_data = mnet.net_clone_bytes(rep.data)
		}
		defer delete(final_data)
		if len(snapshot_out) > 0 {
			if werr := os.write_entire_file(snapshot_out, final_data); werr != nil {
				fmt.eprintf("cannot write snapshot %s: %s\n", snapshot_out, os.error_string(werr))
				return 1
			}
		}
		proj, perr2 := engine.projection_deserialize(final_data)
		if perr2 != "" { fmt.eprintf("snapshot decode failed: %s\n", perr2); return 1 }
		text := engine.projection_format_text(&proj)
		fmt.print(text)
		delete(text)
		engine.projection_clear(&proj)
		if verbose {
			fmt.eprintf("snapshot side=%d version=%d full=%v hash=%d\n", rep.side_id, rep.state_version, rep.full, rep.hash)
		}
	}

	if do_shutdown {
		sr, serr := mnet.client_shutdown(&client)
		defer mnet.net_status_reply_destroy(&sr)
		if serr != "" { fmt.eprintf("client error: %s\n", serr); return 1 }
		if sr.status != .Ok {
			fmt.eprintf("shutdown rejected: %s %s\n", mnet.net_status_name(sr.status), sr.message)
			return 1
		}
		if verbose { fmt.println("shutdown ok") }
	}
	return 0
}


// ---- M14 auxiliary tools and design authoring CLI ----

tool_read_file :: proc(label, path, root: string) -> (data: []u8, resolved: string, err: string) {
	rpath, perr := engine.save_resolve_path(path, root)
	if perr != "" { return nil, "", fmt.aprintf("path error: %s", perr) }
	d, rerr := os.read_entire_file(rpath, context.allocator)
	if rerr != nil {
		delete(rpath)
		return nil, "", fmt.aprintf("cannot read %s: %s", label, os.error_string(rerr))
	}
	if len(d) > 16 * 1024 * 1024 {
		delete(d)
		delete(rpath)
		return nil, "", fmt.aprintf("%s exceeds size limit", label)
	}
	return d, rpath, ""
}

cmd_gdl_inspect :: proc(args: []string) -> int {
	canonical := false
	out_path := ""
	root := ""
	path := ""
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--canonical": canonical = true
		case "--out":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			out_path = v
		case "--root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			root = v
		case:
			if len(path) != 0 { fmt.eprintf("unexpected argument: %s\n", args[i]); return 2 }
			path = args[i]
		}
	}
	if len(path) == 0 { fmt.eprintln("usage: xconq gdl-inspect FILE [--canonical] [--out FILE] [--root DIR]"); return 2 }
	resolved, rerr := engine.save_resolve_path(path, root)
	if rerr != "" { fmt.eprintf("path error: %s\n", rerr); return 1 }
	defer delete(resolved)
	res := gdl.gdl_inspect_file_label(path, resolved)
	defer gdl.gdl_inspect_result_destroy(&res)
	if len(res.err) > 0 {
		fmt.eprintf("%s\n", res.err)
		return 1
	}
	if len(out_path) > 0 {
		op, perr := engine.save_resolve_path(out_path, root)
		if perr != "" { fmt.eprintf("path error: %s\n", perr); return 1 }
		defer delete(op)
		werr := engine.save_write_atomic(op, transmute([]u8)res.canonical)
		if werr != "" { fmt.eprintf("write error: %s\n", werr); return 1 }
		fmt.println(res.summary)
		return 0
	}
	if canonical {
		fmt.print(res.canonical)
		return 0
	}
	fmt.println(res.summary)
	return 0
}

cmd_imf_inspect :: proc(args: []string) -> int {
	canonical := false
	out_path := ""
	root := ""
	path := ""
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--canonical": canonical = true
		case "--out":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			out_path = v
		case "--root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			root = v
		case:
			if len(path) != 0 { fmt.eprintf("unexpected argument: %s\n", args[i]); return 2 }
			path = args[i]
		}
	}
	if len(path) == 0 { fmt.eprintln("usage: xconq imf-inspect FILE [--canonical] [--out FILE] [--root DIR]"); return 2 }
	resolved, rerr := engine.save_resolve_path(path, root)
	if rerr != "" { fmt.eprintf("path error: %s\n", rerr); return 1 }
	defer delete(resolved)
	res := gdl.imf_inspect_file_label(path, resolved)
	defer gdl.imf_inspect_result_destroy(&res)
	if len(res.err) > 0 {
		fmt.eprintf("%s\n", res.err)
		return 1
	}
	if len(out_path) > 0 {
		op, perr := engine.save_resolve_path(out_path, root)
		if perr != "" { fmt.eprintf("path error: %s\n", perr); return 1 }
		defer delete(op)
		werr := engine.save_write_atomic(op, transmute([]u8)res.canonical)
		if werr != "" { fmt.eprintf("write error: %s\n", werr); return 1 }
		fmt.println(res.summary)
		return 0
	}
	if canonical {
		fmt.print(res.canonical)
		return 0
	}
	fmt.println(res.summary)
	return 0
}

cmd_imf_convert :: proc(args: []string) -> int {
	root := ""
	out_path := ""
	inputs := make([dynamic]string)
	defer delete(inputs)
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--out":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			out_path = v
		case "--root":
			v, ok := next_flag_value(args, &i, args[i])
			if !ok { return 2 }
			root = v
		case:
			append(&inputs, args[i])
		}
	}
	if len(inputs) == 0 { fmt.eprintln("usage: xconq imf-convert FILE [FILE ...] [--out FILE] [--root DIR]"); return 2 }
	if len(out_path) > 0 && len(inputs) != 1 {
		fmt.eprintln("imf-convert --out requires exactly one input file")
		return 2
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for path in inputs {
		resolved, rerr := engine.save_resolve_path(path, root)
		if rerr != "" { fmt.eprintf("path error: %s\n", rerr); return 1 }
		data, derr := os.read_entire_file(resolved, context.allocator)
		delete(resolved)
		if derr != nil { fmt.eprintf("cannot read %s: %s\n", path, os.error_string(derr)); return 1 }
		if len(data) > 16 * 1024 * 1024 { delete(data); fmt.eprintf("%s exceeds size limit\n", path); return 1 }
		canon, stats, cerr := gdl.imf_canonicalize_text(path, string(data))
		delete(data)
		if cerr != "" { fmt.eprintf("%s\n", cerr); return 1 }
		strings.write_string(&b, canon)
		delete(canon)
		if len(inputs) > 1 {
			fmt.printf("converted %s forms=%d families=%d images=%d notes=%d\n",
				path, stats.forms, stats.families, stats.images, stats.notes)
		}
	}
	out := strings.to_string(b)
	if len(out_path) > 0 {
		op, perr := engine.save_resolve_path(out_path, root)
		if perr != "" { fmt.eprintf("path error: %s\n", perr); return 1 }
		defer delete(op)
		werr := engine.save_write_atomic(op, transmute([]u8)out)
		if werr != "" { fmt.eprintf("write error: %s\n", werr); return 1 }
		fmt.printf("converted %s (%d bytes)\n", out_path, len(out))
	} else {
		fmt.print(out)
	}
	return 0
}

design_expr_i32 :: proc(e: gdl.Expr) -> (i32, bool) {
	if e.kind != .Atom { return 0, false }
	v: i64 = 0
	ok := false
	switch e.atom.kind {
	case .Number: v = e.atom.number; ok = true
	case .Fixed: v = e.atom.number / 100; ok = true
	case .Symbol, .String, .Dice: ok = false
	}
	if !ok || v < -2147483648 || v > 2147483647 { return 0, false }
	return i32(v), true
}

design_expr_i64 :: proc(e: gdl.Expr) -> (i64, bool) {
	if e.kind != .Atom { return 0, false }
	switch e.atom.kind {
	case .Number: return e.atom.number, true
	case .Fixed: return e.atom.number / 100, true
	case .Symbol, .String, .Dice: return 0, false
	}
	return 0, false
}

design_expr_text :: proc(e: gdl.Expr) -> (string, bool) {
	if e.kind != .Atom { return "", false }
	if e.atom.kind == .String || e.atom.kind == .Symbol { return e.atom.text, true }
	return "", false
}

design_form_args :: proc(items: []gdl.Expr, need: int) -> ([]gdl.Expr, bool) {
	if len(items) < need { return nil, false }
	return items[1:], true
}

design_exec_form :: proc(rt: ^engine.Runtime, e: gdl.Expr, save_root: string) -> (detail: string, err: string) {
	if e.kind != .List || len(e.items) == 0 {
		return "", fmt.aprintf("design form must be a non-empty list")
	}
	head, head_ok := design_expr_text(e.items[0])
	if !head_ok { return "", fmt.aprintf("design form head must be a symbol") }
	st := &rt.st
	args := e.items[1:]
	need_i32 :: proc(args: []gdl.Expr, idx: int) -> (i32, bool) {
		if idx >= len(args) { return 0, false }
		return design_expr_i32(args[idx])
	}
	need_text :: proc(args: []gdl.Expr, idx: int) -> (string, bool) {
		if idx >= len(args) { return "", false }
		return design_expr_text(args[idx])
	}
	i32_arg :: proc(args: []gdl.Expr, idx: int, def: i32, ok: ^bool) -> i32 {
		ok^ = true
		if idx >= len(args) { return def }
		v, vok := design_expr_i32(args[idx])
		if !vok { ok^ = false; return 0 }
		return v
	}
	switch head {
	case "cell", "paint-cell", "set-terrain":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("cell requires x y terrain [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		tname, tok := need_text(args, 2)
		if !xok || !yok || !tok { return "", fmt.aprintf("cell requires numeric x y and terrain name") }
		t, tf := engine.design_terrain_index(st, tname)
		if !tf { return "", fmt.aprintf("unknown terrain %q", tname) }
		rok := true
		r := i32_arg(args, 3, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_cell(st, x, y, r, t)
	case "border", "connection":
		if len(args) != 5 { return "", fmt.aprintf("%s requires x y dir terrain mode", head) }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		dir, dok := need_i32(args, 2); mode, mok := need_i32(args, 4)
		tname, tok := need_text(args, 3)
		if !xok || !yok || !dok || !mok || !tok { return "", fmt.aprintf("bad %s arguments", head) }
		t, tf := engine.design_terrain_index(st, tname)
		if !tf { return "", fmt.aprintf("unknown terrain %q", tname) }
		if head == "border" { return "", engine.design_paint_border(st, x, y, dir, t, mode) }
		return "", engine.design_paint_connection(st, x, y, dir, t, mode)
	case "coating":
		if len(args) < 4 || len(args) > 5 { return "", fmt.aprintf("coating requires x y terrain depth [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		tname, tok := need_text(args, 2); depth, dok := need_i32(args, 3)
		if !xok || !yok || !tok || !dok { return "", fmt.aprintf("bad coating arguments") }
		t, tf := engine.design_terrain_index(st, tname)
		if !tf { return "", fmt.aprintf("unknown terrain %q", tname) }
		rok := true
		r := i32_arg(args, 4, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_coating(st, x, y, r, t, depth)
	case "people", "control":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("%s requires x y side [radius]", head) }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		side, sok := need_i32(args, 2)
		if !xok || !yok || !sok { return "", fmt.aprintf("bad %s arguments", head) }
		rok := true
		r := i32_arg(args, 3, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		if head == "people" { return "", engine.design_paint_people(st, x, y, r, side) }
		return "", engine.design_paint_control(st, x, y, r, side)
	case "feature", "set-feature":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("feature requires x y feature-id [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		fid, fok := need_i32(args, 2)
		if !xok || !yok || !fok { return "", fmt.aprintf("bad feature arguments") }
		rok := true
		r := i32_arg(args, 3, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_feature(st, x, y, r, fid)
	case "create-feature", "add-feature":
		if len(args) != 2 { return "", fmt.aprintf("create-feature requires type and name") }
		ft, ftok := need_text(args, 0); nm, nmok := need_text(args, 1)
		if !ftok || !nmok { return "", fmt.aprintf("create-feature requires strings") }
		fid, ferr := engine.design_create_feature(st, ft, nm)
		if ferr != "" { return "", ferr }
		return fmt.aprintf("feature-id=%d", fid), ""
	case "rename-feature", "feature-rename":
		if len(args) != 2 { return "", fmt.aprintf("rename-feature requires id and name") }
		fid, fok := need_i32(args, 0); nm, nmok := need_text(args, 1)
		if !fok || !nmok { return "", fmt.aprintf("bad rename-feature arguments") }
		return "", engine.design_rename_feature(st, fid, nm)
	case "delete-feature", "remove-feature":
		if len(args) != 1 { return "", fmt.aprintf("delete-feature requires id") }
		fid, fok := need_i32(args, 0)
		if !fok { return "", fmt.aprintf("bad feature id") }
		return "", engine.design_delete_feature(st, fid)
	case "recompute-feature":
		if len(args) != 1 { return "", fmt.aprintf("recompute-feature requires id") }
		fid, fok := need_i32(args, 0)
		if !fok { return "", fmt.aprintf("bad feature id") }
		return "", engine.design_recompute_feature(st, fid)
	case "elevation", "elevation-adjust":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("%s requires x y value [radius]", head) }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		v, vok := need_i32(args, 2)
		if !xok || !yok || !vok { return "", fmt.aprintf("bad elevation arguments") }
		rok := true
		r := i32_arg(args, 3, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_elevation(st, x, y, r, 1 if head == "elevation-adjust" else 0, v, 0)
	case "temperature":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("temperature requires x y value [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		v, vok := need_i32(args, 2)
		if !xok || !yok || !vok { return "", fmt.aprintf("bad temperature arguments") }
		rok := true
		r := i32_arg(args, 3, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_temperature(st, x, y, r, v)
	case "material":
		if len(args) < 4 || len(args) > 5 { return "", fmt.aprintf("material requires x y material amount [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		mn, mnok := need_text(args, 2); amt, aok := design_expr_i64(args[3])
		if !xok || !yok || !mnok || !aok { return "", fmt.aprintf("bad material arguments") }
		m, mf := engine.design_material_index(st, mn)
		if !mf { return "", fmt.aprintf("unknown material %q", mn) }
		rok := true
		r := i32_arg(args, 4, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_material(st, x, y, r, m, amt)
	case "clouds":
		if len(args) < 5 || len(args) > 6 { return "", fmt.aprintf("clouds requires x y type bottom height [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		cl, clok := need_i32(args, 2); bot, bok := need_i32(args, 3); hgt, hok := need_i32(args, 4)
		if !xok || !yok || !clok || !bok || !hok { return "", fmt.aprintf("bad clouds arguments") }
		rok := true
		r := i32_arg(args, 5, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_clouds(st, x, y, r, cl, bot, hgt)
	case "cloud-layer":
		if len(args) < 4 || len(args) > 5 { return "", fmt.aprintf("cloud-layer requires x y layer value [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		layer, lok := need_i32(args, 2); val, vok := need_i32(args, 3)
		if !xok || !yok || !lok || !vok { return "", fmt.aprintf("bad cloud-layer arguments") }
		rok := true
		r := i32_arg(args, 4, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_cloud_layer(st, x, y, r, layer, val)
	case "wind":
		if len(args) < 4 || len(args) > 5 { return "", fmt.aprintf("wind requires x y dir force [radius]") }
		x, xok := need_i32(args, 0); y, yok := need_i32(args, 1)
		dir, dok := need_i32(args, 2); force, fok := need_i32(args, 3)
		if !xok || !yok || !dok || !fok { return "", fmt.aprintf("bad wind arguments") }
		rok := true
		r := i32_arg(args, 4, 0, &rok)
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_winds(st, x, y, r, dir, force)
	case "view":
		if len(args) < 4 || len(args) > 6 { return "", fmt.aprintf("view requires side x y tview [uview] [radius]") }
		side, sok := need_i32(args, 0); x, xok := need_i32(args, 1); y, yok := need_i32(args, 2)
		tv, tok := need_i32(args, 3)
		if !sok || !xok || !yok || !tok { return "", fmt.aprintf("bad view arguments") }
		uvok, uv := true, i32(0)
		if len(args) >= 5 { uv = i32_arg(args, 4, 0, &uvok) }
		if !uvok { return "", fmt.aprintf("bad uview flag") }
		rok, rad := true, i32(0)
		if len(args) >= 6 { rad = i32_arg(args, 5, 0, &rok) }
		if !rok { return "", fmt.aprintf("bad radius") }
		return "", engine.design_paint_view(st, side, x, y, rad, tv, uv)
	case "create-unit", "add-unit", "place-unit":
		if len(args) != 4 { return "", fmt.aprintf("create-unit requires type side x y") }
		tn, tnok := need_text(args, 0); side, sok := need_i32(args, 1)
		x, xok := need_i32(args, 2); y, yok := need_i32(args, 3)
		if !tnok || !sok || !xok || !yok { return "", fmt.aprintf("bad create-unit arguments") }
		id, uerr := engine.design_create_unit(st, tn, side, x, y)
		if uerr != "" { return "", uerr }
		return fmt.aprintf("unit-id=%d", id), ""
	case "remove-unit", "disband-unit", "delete-unit":
		if len(args) != 1 { return "", fmt.aprintf("%s requires unit-id", head) }
		id, iok := need_i32(args, 0)
		if !iok { return "", fmt.aprintf("bad unit id") }
		return "", engine.design_remove_unit(st, id)
	case "teleport":
		if len(args) < 3 || len(args) > 4 { return "", fmt.aprintf("teleport requires unit-id x y [transport-id]") }
		id, iok := need_i32(args, 0); x, xok := need_i32(args, 1); y, yok := need_i32(args, 2)
		if !iok || !xok || !yok { return "", fmt.aprintf("bad teleport arguments") }
		tid: i32 = 0
		if len(args) >= 4 {
			var_, vok := design_expr_i32(args[3])
			if !vok { return "", fmt.aprintf("bad transport id") }
			tid = var_
		}
		return "", engine.design_teleport_unit(st, id, x, y, tid)
	case "change-side", "give-unit", "set-unit-side":
		if len(args) != 2 { return "", fmt.aprintf("%s requires unit-id side", head) }
		id, iok := need_i32(args, 0); side, sok := need_i32(args, 1)
		if !iok || !sok { return "", fmt.aprintf("bad %s arguments", head) }
		return "", engine.design_change_unit_side(st, id, side)
	case "give-side":
		if len(args) != 2 { return "", fmt.aprintf("give-side requires from-side to-side") }
		from, fok := need_i32(args, 0); to, tok := need_i32(args, 1)
		if !fok || !tok { return "", fmt.aprintf("bad give-side arguments") }
		moved, gerr := engine.design_give_side(st, from, to)
		if gerr != "" { return "", gerr }
		return fmt.aprintf("moved=%d", moved), ""
	case "give-supplies":
		if len(args) != 2 { return "", fmt.aprintf("give-supplies requires unit-id amount") }
		id, iok := need_i32(args, 0); amt, aok := need_i32(args, 1)
		if !iok || !aok { return "", fmt.aprintf("bad give-supplies arguments") }
		tid, results, gerr := engine.design_give_supplies(st, id, amt)
		if gerr != "" { return "", gerr }
		delete(results)
		return fmt.aprintf("target=%d", tid), ""
	case "rename-unit", "set-unit-name":
		if len(args) != 2 { return "", fmt.aprintf("rename-unit requires unit-id name") }
		id, iok := need_i32(args, 0); nm, nmok := need_text(args, 1)
		if !iok || !nmok { return "", fmt.aprintf("bad rename-unit arguments") }
		return "", engine.design_set_unit_name(st, id, nm)
	case "set-unit-image-name":
		if len(args) != 2 { return "", fmt.aprintf("set-unit-image-name requires unit-id name") }
		id, iok := need_i32(args, 0); nm, nmok := need_text(args, 1)
		if !iok || !nmok { return "", fmt.aprintf("bad set-unit-image-name arguments") }
		return "", engine.design_set_unit_image_name(st, id, nm)
	case "set-unit-property":
		if len(args) != 3 { return "", fmt.aprintf("set-unit-property requires unit-id property value") }
		id, iok := need_i32(args, 0); prop, pok := need_text(args, 1)
		val, vok := design_expr_i64(args[2])
		if !iok || !pok || !vok { return "", fmt.aprintf("bad set-unit-property arguments") }
		return "", engine.design_set_unit_property(st, id, prop, val)
	case "set-unit-supply":
		if len(args) != 3 { return "", fmt.aprintf("set-unit-supply requires unit-id material amount") }
		id, iok := need_i32(args, 0); mn, mnok := need_text(args, 1); amt, aok := design_expr_i64(args[2])
		if !iok || !mnok || !aok { return "", fmt.aprintf("bad set-unit-supply arguments") }
		return "", engine.design_set_unit_supply(st, id, mn, amt)
	case "world-resize", "resize-world", "set-world-size":
		if len(args) < 2 || len(args) > 3 { return "", fmt.aprintf("world-resize requires width height [circumference]") }
		w, wok := need_i32(args, 0); h, hok := need_i32(args, 1)
		if !wok || !hok { return "", fmt.aprintf("bad world-resize arguments") }
		circ: i32 = 0
		if len(args) == 3 {
			cv, cok := design_expr_i32(args[2])
			if !cok { return "", fmt.aprintf("bad circumference") }
			circ = cv
		}
		return "", engine.design_resize_world(st, w, h, circ)
	case "set-synthesis", "set-synthesis-methods":
		methods := make([dynamic]string)
		defer delete(methods)
		for a in args {
			txt, tok := design_expr_text(a)
			if tok && (txt == "nil" || txt == "none") { continue }
			if a.kind == .List {
				for it in a.items {
					txt2, tok2 := design_expr_text(it)
					if !tok2 { return "", fmt.aprintf("set-synthesis methods must be symbols") }
					if txt2 == "nil" || txt2 == "none" { continue }
					append(&methods, txt2)
				}
			} else if tok {
				append(&methods, txt)
			} else {
				return "", fmt.aprintf("set-synthesis methods must be symbols")
			}
		}
		return "", engine.design_set_synthesis_methods(st, methods[:])
	case "synthesize", "run-synthesis":
		ran, serr := engine.design_run_synthesis(st)
		if serr != "" { return "", serr }
		return fmt.aprintf("ran=%d", ran), ""
	case "fix-elevations":
		fixed, ferr := engine.design_fix_elevations(st)
		if ferr != "" { return "", ferr }
		return fmt.aprintf("fixed=%d", fixed), ""
	case "import-map", "load-map":
		if len(args) != 1 { return "", fmt.aprintf("import-map requires path") }
		path, pok := need_text(args, 0)
		if !pok { return "", fmt.aprintf("import-map requires path string") }
		return "", engine.design_map_import_file(st, path, save_root)
	case "export-map", "save-map":
		if len(args) != 1 { return "", fmt.aprintf("export-map requires path") }
		path, pok := need_text(args, 0)
		if !pok { return "", fmt.aprintf("export-map requires path string") }
		return "", engine.design_map_export_file(st, path, save_root)
	case:
		return "", fmt.aprintf("unknown design form %q", head)
	}
}

cmd_design_edit :: proc(args: []string) -> int {
	opts := Runtime_CLI_Options{}
	script_path := ""
	eval_form := ""
	import_map := ""
	export_map := ""
	save_out := ""
	export_xcq := ""
	dump_full := false
	dump_units := false
	dump_layers := false
	projection_side: i32 = -1
	filtered := make([dynamic]string)
	defer delete(filtered)
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--script", "--eval", "--expr":
			flag := args[i]
			v, ok := next_flag_value(args, &i, flag)
			if !ok { return 2 }
			if flag == "--script" { script_path = v } else { eval_form = v }
		case "--import-map":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			import_map = v
		case "--export-map":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			export_map = v
		case "--save-out":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			save_out = v
		case "--export-xcq":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			export_xcq = v
		case "--dump-full": dump_full = true
		case "--dump-units": dump_units = true
		case "--dump-layers": dump_layers = true
		case "--side-projection":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			n, nok := strconv.parse_i64(v)
			if !nok { fmt.eprintf("bad --side-projection value %q\n", v); return 2 }
			projection_side = i32(n)
		case:
			append(&filtered, args[i])
			if args[i] == "--lib" || args[i] == "--module" || args[i] == "--game" ||
				args[i] == "--seed" || args[i] == "--load-save" || args[i] == "--save-root" {
				if i + 1 >= len(args) { fmt.eprintf("missing value for %s\n", args[i]); return 2 }
				i += 1
				append(&filtered, args[i])
			}
		}
	}
	if !parse_runtime_cli(filtered[:], 0, &opts) { return 2 }
	rt, serr := init_runtime_cli(&opts)
	defer engine.runtime_destroy(&rt)
	if serr != "" { fmt.eprintf("runtime init error: %s\n", serr); return 1 }
	if len(import_map) > 0 {
		merr := engine.design_map_import_file(&rt.st, import_map, opts.save_root)
		if merr != "" { fmt.eprintf("import-map error: %s\n", merr); delete(merr); return 1 }
		delete(merr)
	}
	if len(eval_form) == 0 && len(script_path) == 0 {
		// No scripted edits requested.
	} else {
		parsed: gdl.Parsed_Source
		if len(script_path) > 0 {
			parsed = gdl.parse_file(script_path)
		} else {
			parsed = gdl.parse_source("design-eval", eval_form)
		}
		defer gdl.parsed_source_destroy(&parsed)
		if len(parsed.diagnostics) > 0 {
			d := parsed.diagnostics[0]
			fmt.eprintf("%s:%d:%d: error: %s\n", d.source, d.span.line, d.span.col, d.message)
			return 1
		}
		for e in parsed.exprs {
			detail, derr := design_exec_form(&rt, e, opts.save_root)
			head := "form"
			if e.kind == .List && len(e.items) > 0 {
				if hn, hok := design_expr_text(e.items[0]); hok { head = hn }
			}
			if derr != "" {
				fmt.eprintf("error %s: %s\n", head, derr)
				delete(derr)
				return 1
			}
			if len(detail) > 0 {
				fmt.printf("ok %s %s\n", head, detail)
				delete(detail)
			} else {
				fmt.printf("ok %s\n", head)
			}
		}
	}
	if len(export_map) > 0 {
		merr := engine.design_map_export_file(&rt.st, export_map, opts.save_root)
		if merr != "" { fmt.eprintf("export-map error: %s\n", merr); delete(merr); return 1 }
		delete(merr)
		fmt.printf("exported map %s\n", export_map)
	}
	if len(save_out) > 0 {
		werr := engine.runtime_save_file(&rt, save_out, opts.save_root)
		if werr != "" { fmt.eprintf("save error: %s\n", werr); return 1 }
		fmt.printf("saved %s\n", save_out)
	}
	if len(export_xcq) > 0 {
		werr := engine.xcq_export_file(&rt.st, export_xcq, opts.save_root)
		if werr != "" { fmt.eprintf("export error: %s\n", werr); return 1 }
		fmt.printf("exported %s\n", export_xcq)
	}
	if dump_units {
		text := engine.runtime_format_units(&rt)
		fmt.print(text)
		delete(text)
	}
	if dump_layers {
		text := engine.runtime_dump_full(&rt)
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


default_lib_root :: proc() -> string {
	env := os.get_env("XCONQLIB", context.temp_allocator)
	if len(env) > 0 { return env }
	return "lib"
}

UI_Script_State :: struct {
	app:      ^ui.UI_App,
	fb:       ui.Framebuffer,
	fb_valid: bool,
	fb_w:     int,
	fb_h:     int,
}

ui_script_draw :: proc(s: ^UI_Script_State) -> string {
	if !s.fb_valid || s.fb.width != s.fb_w || s.fb.height != s.fb_h {
		if s.fb_valid { ui.framebuffer_destroy(&s.fb); s.fb_valid = false }
		fb, err := ui.framebuffer_create(s.fb_w, s.fb_h)
		if err != "" { return err }
		s.fb = fb
		s.fb_valid = true
	}
	ui.ui_app_draw(s.app, &s.fb)
	return ""
}

ui_script_hot_kind :: proc(name: string) -> (ui.Hot_Kind, bool) {
	switch name {
	case "menubar": return .MenuBar, true
	case "menuitem": return .MenuItem, true
	case "menugiveunit": return .MenuGiveUnit, true
	case "gamecontrol": return .GameControl, true
	case "gamedynaction": return .GameDynAction, true
	case "gameunittype": return .GameUnitType, true
	case "gameunit-scroll-up": return .GameUnitScrollUp, true
	case "gameunit-scroll-down": return .GameUnitScrollDown, true
	case "gameaction": return .GameAction, true
	case "actionpageprev": return .GameActionPagePrev, true
	case "actionpagenext": return .GameActionPageNext, true
	case "actionhide": return .GameActionHide, true
	case "dialogclose": return .DialogClose, true
	case "dialogconfirm": return .DialogConfirm, true
	case "dialoginput": return .DialogInput, true
	case "dialogstepup": return .DialogStepUp, true
	case "dialogstepdown": return .DialogStepDown, true
	case "dialogrest": return .DialogRest, true
	case "actionchoice": return .ActionChoice, true
	case "planchoice": return .PlanChoice, true
	case "plantask": return .PlanTask, true
	case "planstanding": return .PlanStanding, true
	case "setupstart": return .SetupStart, true
	case "setupmodule": return .SetupModule, true
	case "setupvariant": return .SetupVariant, true
	case "setupsearch": return .SetupSearch, true
	case "setupopen": return .SetupOpen, true
	case "setupprefs": return .SetupPrefs, true
	case "setuphost": return .SetupHost, true
	case "setupjoin": return .SetupJoin, true
	case "setuphelp": return .SetupHelp, true
	case "setupquit": return .SetupQuit, true
	case "setuprename": return .SetupRename, true
	case "setuprandomname": return .SetupRandomName, true
	case "setupunfinished": return .SetupUnfinished, true
	case "setupcategorynext": return .SetupCategoryNext, true
	case "setupcategoryprev": return .SetupCategoryPrev, true
	case "setupplayerrow": return .SetupPlayerRow, true
	case "setupaddside": return .SetupAddSide, true
	case "setupremoveside": return .SetupRemoveSide, true
	case "helptopic": return .HelpTopic, true
	case "researchchoose": return .ResearchChoose, true
	case "researchrest": return .ResearchRest, true
	case "researchtopicchoice": return .ResearchTopicChoice, true
	case "fileentry": return .FileEntry, true
	case "fileup": return .FileUp, true
	case "filerefresh": return .FileRefresh, true
	case "filescrollup": return .FileScrollUp, true
	case "filescrolldown": return .FileScrollDown, true
	case "choicescrollup", "choicesscrollup": return .ChoiceScrollUp, true
	case "choicescrolldown", "choicesscrolldown": return .ChoiceScrollDown, true
	case "designaction": return .DesignAction, true
	case "designparam": return .DesignParam, true
	case "designplace": return .DesignPlace, true
	case "designtterrain", "design-terrain": return .DesignTerrain, true
	case "designunit": return .DesignUnit, true
	case "gameovernew": return .GameOverNew, true
	case "gameoversetup": return .GameOverSetup, true
	case "gameoverquit": return .GameOverQuit, true
	case "prefautosave": return .PrefAutosave, true
	case "prefai": return .PrefAI, true
	case "prefaudio": return .PrefAudio, true
	case "prefvolume": return .PrefVolume, true
	case "prefscale": return .PrefScale, true
	case "prefverbosity": return .PrefVerbosity, true
	case "prefgrid": return .PrefGrid, true
	case "prefcoordinates": return .PrefCoordinates, true
	case "prefcoverage": return .PrefCoverage, true
	case "prefelevations": return .PrefElevations, true
	case "preflight": return .PrefLighting, true
	case "prefpeople": return .PrefPeople, true
	case "prefcontrol": return .PrefControl, true
	case "preftemperature": return .PrefTemperature, true
	case "prefwinds": return .PrefWinds, true
	case "prefclouds": return .PrefClouds, true
	case "gamemap": return .GameMap, true
	case "gameminimap": return .GameMiniMap, true
	case "gameendturn": return .GameEndTurn, true
	case "noticescrollup": return .NoticeScrollUp, true
	case "noticescrolldown": return .NoticeScrollDown, true
	case "noticeexpand": return .NoticeExpand, true
	case "logscrollup": return .LogScrollUp, true
	case "logscrolldown": return .LogScrollDown, true
	case "logscrolltrack": return .LogScrollTrack, true
	case "logcopy": return .LogCopy, true
	case "logselectall": return .LogSelectAll, true
	}
	return .None, false
}

ui_script_key_code :: proc(name: string) -> ui.Key_Code {
	switch name {
	case "escape", "esc": return .Escape
	case "enter", "return": return .Enter
	case "backspace": return .Backspace
	case "delete", "del": return .Delete
	case "tab": return .Tab
	case "home": return .Home
	case "end": return .End
	case "pageup": return .PageUp
	case "pagedown": return .PageDown
	case "up": return .Up
	case "down": return .Down
	case "left": return .Left
	case "right": return .Right
	case "f1": return .F1
	case "f2": return .F2
	case "f3": return .F3
	case "f4": return .F4
	case "f5": return .F5
	case "f6": return .F6
	case "f7": return .F7
	case "f8": return .F8
	case "f9": return .F9
	case "f10": return .F10
	case "f11": return .F11
	case "f12": return .F12
	case "plus", "+": return .Plus
	case "minus", "-": return .Minus
	case "equal", "=": return .Equal
	case "comma": return .Comma
	case "period": return .Period
	case "slash": return .Slash
	case "semicolon": return .Semicolon
	case "quote": return .Quote
	case "0": return .Digit0
	case "1": return .Digit1
	case "2": return .Digit2
	case "3": return .Digit3
	case "4": return .Digit4
	case "5": return .Digit5
	case "6": return .Digit6
	case "7": return .Digit7
	case "8": return .Digit8
	case "9": return .Digit9
	case "a": return .A
	case "b": return .B
	case "c": return .C
	case "d": return .D
	case "e": return .E
	case "f": return .F
	case "g": return .G
	case "h": return .H
	case "i": return .I
	case "j": return .J
	case "k": return .K
	case "l": return .L
	case "m": return .M
	case "n": return .N
	case "o": return .O
	case "p": return .P
	case "q": return .Q
	case "r": return .R
	case "s": return .S
	case "t": return .T
	case "u": return .U
	case "v": return .V
	case "w": return .W
	case "x": return .X
	case "y": return .Y
	case "z": return .Z
	case "space": return .Space
	}
	return .Unknown
}

ui_script_menu_action :: proc(name: string) -> (ui.Menu_Action, bool) {
	switch name {
	case "new-game": return .NewGame, true
	case "open": return .Open, true
	case "chat": return .Chat, true
	case "save": return .Save, true
	case "save-as": return .SaveAs, true
	case "preferences": return .Preferences, true
	case "design-mode": return .DesignMode, true
	case "design-palette": return .DesignPalette, true
	case "design-undo": return .DesignUndo, true
	case "quit": return .Quit, true
	case "find-unit": return .FindUnit, true
	case "closeup": return .Closeup, true
	case "return": return .Return, true
	case "wake": return .Wake, true
	case "sleep": return .Sleep, true
	case "reserve": return .Reserve, true
	case "idle": return .Idle, true
	case "delay": return .Delay, true
	case "attack-mode": return .AttackMode, true
	case "embark": return .Embark, true
	case "disembark": return .Disembark, true
	case "tasks": return .Tasks, true
	case "standing-orders": return .StandingOrders, true
	case "side-controls": return .SideControls, true
	case "agreements": return .Agreements, true
	case "produce": return .Produce, true
	case "develop": return .Develop, true
	case "toolup": return .Toolup, true
	case "build": return .Build, true
	case "repair": return .Repair, true
	case "change-type": return .ChangeType, true
	case "plan": return .Plan, true
	case "doctrine": return .Doctrine, true
	case "agreement": return .Agreement, true
	case "research": return .Research, true
	case "net-host": return .NetHost, true
	case "net-join": return .NetJoin, true
	case "net-lobby": return .NetLobby, true
	case "net-reconnect": return .NetReconnect, true
	case "net-disconnect": return .NetDisconnect, true
	case "scores": return .Scores, true
	case "research-report": return .ResearchReport, true
	case "recenter": return .Recenter, true
	case "closer", "zoom-in": return .Closer, true
	case "farther", "zoom-out": return .Farther, true
	case "reset-zoom": return .ResetZoom, true
	case "grid": return .Grid, true
	case "coordinates": return .Coordinates, true
	case "show-all": return .ShowAll, true
	case "power": return .Power, true
	case "coverage": return .Coverage, true
	case "elevations": return .Elevations, true
	case "lighting": return .Lighting, true
	case "people": return .People, true
	case "control": return .Control, true
	case "temperature": return .Temperature, true
	case "winds": return .Winds, true
	case "clouds": return .Clouds, true
	case "unit-names": return .UnitNames, true
	case "feature-names": return .FeatureNames, true
	case "feature-boundaries": return .FeatureBoundaries, true
	case "meridians": return .Meridians, true
	case "meridian-interval": return .MeridianInterval, true
	case "contour-interval": return .ContourInterval, true
	case "ai-info": return .AiInfo, true
	case "isometric", "iso": return .Isometric, true
	case "help": return .HelpKeys, true
	case "about": return .About, true
	}
	return .None, false
}

ui_script_dump :: proc(s: ^UI_Script_State) {
	app := s.app
	status := app.game.status
	turn: i64 = 0
	side: i32 = app.game.viewer_side
	projection_units := 0
	if app.game.has_rt {
		turn = engine.init_globals_get_int(&app.game.rt.st, "turn")
		side = engine.runtime_ui_active_side_id(&app.game.rt)
		if app.game.proj_valid { projection_units = len(app.game.proj.unit_views) }
	}
	fmt.printf("screen=%s selected=%s query=%s category=%s unfinished=%v players=%d selected_player=%d preview_error=%s world=%dx%d@%d supports_world=%v variants=%d status=\"%s\" turn=%d side=%d selected_unit=%d projection=%v projection_units=%d dialog=%d menu=%d zoom=%d tile=%d grid=%v coords=%v iso=%v\n",
		app.screen == .Game ? "game" : "setup", app.setup.selected, app.setup.query,
		app.setup.category, app.setup.show_unfinished, len(app.setup.players),
		app.setup.selected_player, app.setup.preview_error,
		app.setup.map_width, app.setup.map_height, app.setup.map_circumference,
		app.setup.supports_world_size, len(app.setup.bool_toggles),
		status, turn, side, app.game.selected_unit, app.game.proj_valid,
		projection_units, int(app.dialog), app.menu_open,
		app.game.mapview.zoom_idx, app.game.mapview.tile_size,
		app.game.options.grid, app.game.options.coordinates, app.game.options.isometric)
}

ui_script_run_line :: proc(s: ^UI_Script_State, raw: string) -> string {
	line := strings.trim_space(raw)
	if len(line) == 0 || strings.has_prefix(line, "#") { return "" }
	sp := strings.index_byte(line, ' ')
	cmd := line
	rest := ""
	if sp >= 0 {
		cmd = line[:sp]
		rest = strings.trim_space(line[sp + 1:])
	}
	app := s.app
	switch cmd {
	case "size":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 2 { return "size requires W H" }
		w, wok := strconv.parse_int(fields[0])
		h, hok := strconv.parse_int(fields[1])
		if !wok || !hok || w < 320 || h < 240 { return "bad size" }
		s.fb_w = w; s.fb_h = h
		return ""
	case "draw":
		return ui_script_draw(s)
	case "select":
		ui.app_setup_select_module(app, rest)
		return app.setup.preview_error
	case "query":
		ui.setup_set_query(&app.setup, rest)
		app.setup_list_scroll = 0
		return ""
	case "category":
		if rest == "next" { ui.app_setup_toggle_category(app, 1); return "" }
		if rest == "prev" { ui.app_setup_toggle_category(app, -1); return "" }
		cats := ui.setup_available_categories(&app.setup)
		found := false
		for c in cats { if c == rest { found = true; break } }
		ui.setup_categories_destroy(cats)
		if !found { return "unknown category" }
		if len(app.setup.category) > 0 { delete(app.setup.category) }
		app.setup.category = strings.clone(rest)
		app.setup_list_scroll = 0
		return ""
	case "unfinished":
		if rest == "toggle" { ui.app_setup_toggle_unfinished(app) }
		else {
			app.setup.show_unfinished = rest == "on" || rest == "true" || rest == "1"
			app.setup_list_scroll = 0
		}
		return ""
	case "variant":
		fields := strings.split(rest, " ", context.temp_allocator)
		if len(fields) == 0 { return "variant requires key" }
		key := fields[0]
		mode := "toggle"
		if len(fields) > 1 { mode = fields[1] }
		// Unified variant toggle (custom and system variants).
		was_bool := false
		for &t in app.setup.bool_toggles {
			if t.key == key {
				was_bool = true
				on := !t.value
				if mode == "on" || mode == "true" || mode == "1" { on = true }
				else if mode == "off" || mode == "false" || mode == "0" { on = false }
				ui.setup_set_bool_variant(&app.setup, key, on)
				break
			}
		}
		if !was_bool {
			entry := ui.setup_entry_by_name(&app.setup, app.setup.selected)
			exists := false
			if entry != nil {
				for &v in entry.variants { if v.key == key { exists = true; break } }
			}
			if !exists { return "unknown variant" }
			on := !gdl.slice_contains(app.setup.selected_variants[:], key)
			if mode == "on" || mode == "true" || mode == "1" { on = true }
			else if mode == "off" || mode == "false" || mode == "0" { on = false }
			if on != gdl.slice_contains(app.setup.selected_variants[:], key) {
				ui.setup_toggle_variant(&app.setup, key)
			}
		}
		return ""
	case "world":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 3 { return "world requires W H C" }
		w, wok := strconv.parse_i64(fields[0])
		h, hok := strconv.parse_i64(fields[1])
		c, cok := strconv.parse_i64(fields[2])
		if !wok || !hok || !cok { return "bad world dimensions" }
		app.setup.map_width = i32(w); app.setup.map_height = i32(h); app.setup.map_circumference = i32(c)
		return ""
	case "player":
		idx, ok := strconv.parse_int(rest)
		if !ok || idx < 0 || idx >= len(app.setup.players) { return "bad player index" }
		app.setup.selected_player = idx
		return ""
	case "role":
		idx := app.setup.selected_player
		if len(rest) > 0 { n, ok := strconv.parse_int(rest); if ok { idx = n } }
		ui.setup_toggle_role(&app.setup, idx)
		return ""
	case "role-cycle":
		ui.setup_cycle_ai(&app.setup)
		return ""
	case "add-side":
		ui.setup_add_player(&app.setup)
		return ""
	case "remove-side":
		if !ui.setup_remove_selected(&app.setup) { return "cannot remove side" }
		return ""
	case "library":
		idx, ok := strconv.parse_int(rest)
		if !ok { return "bad library index" }
		ui.setup_select_library_entry(&app.setup, idx)
		return ""
	case "random-name":
		ui.setup_randomize_name(&app.setup)
		return ""
	case "exchange":
		ui.setup_exchange_selected(&app.setup)
		return ""
	case "advantage":
		delta, ok := strconv.parse_i64(rest)
		if !ok { return "bad advantage delta" }
		ui.setup_adjust_advantage(&app.setup, i32(delta))
		return ""
	case "start":
		seed: u64 = 12345
		if len(rest) > 0 {
			n, ok := strconv.parse_u64(rest)
			if !ok { return "bad seed" }
			seed = n
		}
		if !ui.app_start_game(app, seed) { return app.game.status }
		return ""
	case "click", "mouse-click":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 2 { return "click requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad click coords" }
		button: u8 = 1
		clicks: u8 = 1
		if len(fields) > 2 {
			b, bok := strconv.parse_int(fields[2])
			if bok { button = u8(b) }
		}
		if len(fields) > 3 {
			c, cok := strconv.parse_int(fields[3])
			if cok { clicks = u8(c) }
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		ev := ui.Event{kind = .Mouse_Down, x = x, y = y, button = button, clicks = clicks}
		_ = ui.app_handle_event(app, ev)
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Up, x = x, y = y, button = button})
		return ""
	case "mouse-hot":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 1 { return "mouse-hot requires kind [button] [label]" }
		kind, kok := ui_script_hot_kind(fields[0])
		if !kok { return fmt.tprintf("unknown hot kind %s", fields[0]) }
		button: u8 = 1
		label_sub := ""
		start_i := 1
		if len(fields) > 1 && strings.has_prefix(fields[1], "#") {
			b, bok := strconv.parse_int(fields[1][1:])
			if !bok { return "bad mouse-hot button" }
			button = u8(b)
			start_i = 2
		}
		if len(fields) > start_i {
			parts := make([dynamic]string)
			defer delete(parts)
			for f in fields[start_i:] { append(&parts, f) }
			label_sub = strings.join(parts[:], " ")
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		found := false
		hot: ui.Hot_Region
		// Prefer an exact label match before substring matching so e.g. "Orders"
		// selects the Orders menu rather than "More Orders".
		for pass in 0 ..< 2 {
			for i := len(app.hots) - 1; i >= 0; i -= 1 {
				h := app.hots[i]
				if h.kind != kind { continue }
				if len(label_sub) > 0 {
					if pass == 0 && h.label != label_sub { continue }
					if pass == 1 && !strings.contains(h.label, label_sub) { continue }
				}
				hot = h
				found = true
				break
			}
			if found { break }
		}
		if !found {
			return fmt.tprintf("visible hot not found: %s %s", fields[0], label_sub)
		}
		px := hot.rect.x + max(2, min(hot.rect.w / 2, 6))
		py := hot.rect.y + max(2, min(hot.rect.h / 2, 6))
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Move, x = px, y = py})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Down, x = px, y = py, button = button, clicks = 1})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Up, x = px, y = py, button = button})
		return ""
	case "mouse-cell":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 2 { return "mouse-cell requires x y [button]" }
		tx, xok := strconv.parse_int(fields[0])
		ty, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad mouse-cell coords" }
		button: u8 = 1
		if len(fields) > 2 {
			b, bok := strconv.parse_int(fields[2]); if bok { button = u8(b) }
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		lr := ui.app_game_map_rect(app, app.canvas_w, app.canvas_h)
		px, py: int
		if app.game.options.isometric {
			px, py = ui.map_iso_cell_center(lr, &app.game.mapview, int(tx), int(ty), int(app.game.rt.st.area.height))
		} else {
			px, py = ui.map_view_cell_screen(&app.game.mapview, lr, int(tx), int(ty), int(app.game.rt.st.area.height))
		}
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Move, x = px, y = py})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Down, x = px, y = py, button = button, clicks = 1})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Up, x = px, y = py, button = button})
		return ""
	case "mouse-move":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 2 { return "mouse-move requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad mouse coords" }
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Move, x = x, y = y})
		return ""
	case "mouse-down":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 2 { return "mouse-down requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad mouse coords" }
		button: u8 = 1
		clicks: u8 = 1
		if len(fields) > 2 {
			b, bok := strconv.parse_int(fields[2]); if bok { button = u8(b) }
		}
		if len(fields) > 3 {
			c, cok := strconv.parse_int(fields[3]); if cok { clicks = u8(c) }
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Down, x = x, y = y, button = button, clicks = clicks})
		return ""
	case "mouse-up":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 2 { return "mouse-up requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad mouse coords" }
		button: u8 = 1
		if len(fields) > 2 {
			b, bok := strconv.parse_int(fields[2]); if bok { button = u8(b) }
		}
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Up, x = x, y = y, button = button})
		return ""
	case "mouse-drag":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 4 { return "mouse-drag requires x1 y1 x2 y2" }
		x1, x1ok := strconv.parse_int(fields[0]); y1, y1ok := strconv.parse_int(fields[1])
		x2, x2ok := strconv.parse_int(fields[2]); y2, y2ok := strconv.parse_int(fields[3])
		if !x1ok || !y1ok || !x2ok || !y2ok { return "bad mouse drag coords" }
		button: u8 = 3
		if len(fields) > 4 {
			b, bok := strconv.parse_int(fields[4]); if bok { button = u8(b) }
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Down, x = x1, y = y1, button = button, clicks = 1})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Move, x = (x1 + x2) / 2, y = (y1 + y2) / 2})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Move, x = x2, y = y2})
		_ = ui.app_handle_event(app, ui.Event{kind = .Mouse_Up, x = x2, y = y2, button = button})
		return ""
	case "mouse-wheel":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 3 { return "mouse-wheel requires x y delta" }
		x, xok := strconv.parse_int(fields[0]); y, yok := strconv.parse_int(fields[1])
		d, dok := strconv.parse_int(fields[2])
		if !xok || !yok || !dok { return "bad wheel args" }
		if derr := ui_script_draw(s); derr != "" { return derr }
		_ = ui.app_handle_event(app, ui.ui_event_wheel(x, y, d))
		return ""
	case "click-cell":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 2 { return "click-cell requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad cell coords" }
		if derr := ui_script_draw(s); derr != "" { return derr }
		ui.ui_app_click_cell(app, i32(x), i32(y))
		return ""
	case "key":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) < 1 { return "key requires name" }
		code := ui_script_key_code(fields[0])
		ctrl := false; shift := false; alt := false
		for i := 1; i < len(fields); i += 1 {
			if fields[i] == "ctrl" { ctrl = true }
			if fields[i] == "shift" { shift = true }
			if fields[i] == "alt" { alt = true }
		}
		if derr := ui_script_draw(s); derr != "" { return derr }
		ev := ui.ui_event_key_down(code, ctrl, shift, alt)
		_ = ui.app_handle_event(app, ev)
		return ""
	case "text":
		if derr := ui_script_draw(s); derr != "" { return derr }
		_ = ui.app_handle_event(app, ui.ui_event_text(rest))
		return ""
	case "menu":
		action, ok := ui_script_menu_action(rest)
		if !ok { return "unknown menu action" }
		_ = ui.app_handle_menu_action(app, action)
		return ""
	case "command":
		if !app.game.has_rt { return "no game" }
		_ = ui.app_run_command(app, rest)
		return ""
	case "save":
		if len(rest) == 0 { return "save requires path" }
		if !ui.app_save_game_file(app, rest) { return app.game.status }
		return ""
	case "open":
		if len(rest) == 0 { return "open requires path" }
		if !ui.app_load_game_file(app, rest) { return app.game.status }
		return ""
	case "select-unit":
		uid, ok := strconv.parse_i64(rest)
		if !ok { return "bad unit id" }
		_ = ui.app_select_unit(app, i32(uid))
		return ""
	case "choose-action":
		if !app.game.has_rt { return "no game" }
		if !ui.app_choose_action(app, rest) {
			return fmt.tprintf("action unavailable: %s (status=%s)", rest, app.game.status)
		}
		return ""
	case "target-cell":
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) != 2 { return "target-cell requires x y" }
		x, xok := strconv.parse_int(fields[0])
		y, yok := strconv.parse_int(fields[1])
		if !xok || !yok { return "bad target coords" }
		if app.game.target_kind < 0 && (!app.pending_active || app.pending_cell_slot < 0) {
			return "not in target mode"
		}
		ui.ui_app_click_cell(app, i32(x), i32(y))
		return ""
	case "target-unit":
		uid, ok := strconv.parse_i64(rest)
		if !ok { return "bad target unit id" }
		if app.game.target_kind < 0 { return "not in target mode" }
		if !app.game.has_rt { return "no game" }
		q := engine.runtime_query_unit_for_side(&app.game.rt, app.game.viewer_side, i32(uid))
		if !q.found { return "target unit not found" }
		ui.ui_app_click_cell(app, q.x, q.y)
		return ""
	case "choose-arg":
		v, ok := strconv.parse_i64(rest)
		if !ok { return "bad arg value" }
		if !ui.app_choose_arg_value(app, i32(v)) {
			return "no pending action argument"
		}
		return ""
	case "choose-arg-name":
		if len(rest) == 0 { return "choose-arg-name requires text" }
		if !ui.app_choose_arg_name(app, rest) {
			return fmt.tprintf("argument choice not found: %s", rest)
		}
		return ""
	case "set-text":
		if app.text_focus != .DialogInput { return "no dialog text field focused" }
		ui.app_set_text(app, rest)
		app.dirty = true
		return ""
	case "assert-dialog":
		want: ui.UI_Dialog = .None
		switch rest {
		case "none": want = .None
		case "help": want = .Help
		case "about": want = .About
		case "scores": want = .Scores
		case "research": want = .Research
		case "gameover": want = .GameOver
		case "plan": want = .Plan
		case "design": want = .Design
		case "sidecontrols": want = .SideControls
		case "agreements": want = .Agreements
		case "standingorders": want = .StandingOrders
		case "confirm": want = .Confirm
		case "lobby": want = .NetLobby
		case "actionargs": want = .ActionArgs
		case "chatdlg": want = .Chat
		case "log": want = .Log
		case "preferences": want = .Preferences
		case "save": want = .SaveAs
		case "open": want = .Open
		case "command": want = .CommandPrompt
		case: return fmt.tprintf("unknown dialog name %s", rest)
		}
		if app.dialog != want {
			return fmt.tprintf("expected dialog %s, got %d", rest, int(app.dialog))
		}
		return ""
	case "assert-status":
		if !strings.contains(app.game.status, rest) {
			return fmt.tprintf("status %q does not contain %q", app.game.status, rest)
		}
		return ""
	case "wait-ai":
		_ = ui.app_game_refresh(app)
		return ""
	case "end-turn":
		if !app.game.has_rt { return "no game" }
		ui.app_end_turn(app)
		return ""
	case "confirm":
		ui.app_dialog_confirm(app)
		return ""
	case "close-dialog":
		ui.app_close_dialog(app)
		return ""
	case "plan":
		idx, ok := strconv.parse_int(rest)
		if !ok { return "bad plan index" }
		ui.app_plan_select(app, idx)
		return ""
	case "dialog":
		// Open a known dialog for snapshot tests.
		switch rest {
		case "help": ui.app_open_dialog(app, .Help, "Quick Help", "F1 help | G grid | C coordinates", "", "")
		case "about": ui.app_open_dialog(app, .About, "About", "Mercurius native UI", "", "")
		case "scores":
			rep := ui.app_side_report(app, true)
			ui.app_open_dialog(app, .Scores, "Scores", rep, "", "")
			delete(rep)
		case "research":
			rep := ui.app_side_report(app, false)
			ui.app_open_dialog(app, .Research, "Research", rep, "", "")
			delete(rep)
		case "save":
			ui.app_open_dialog(app, .SaveAs, "Save Game As", "path", app.game.save_path, "")
		case "chat": ui.app_open_dialog(app, .Chat, "Chat", "message", "", "")
		case "find": ui.app_open_dialog(app, .FindUnit, "Find Unit", "unit id", "", "")
		case "command": ui.app_open_dialog(app, .CommandPrompt, "Command", "line", "", "")
		case "plan": ui.app_open_dialog(app, .Plan, "Unit Plan", "choose", "", "")
		case: return "unknown dialog"
		}
		return ""
	case "task":
		if !app.game.has_rt { return "no game" }
		if app.game.selected_unit <= 0 { return "select a unit first" }
		fields := strings.fields(rest)
		defer delete(fields)
		if len(fields) == 0 { return "task requires a task name" }
		kind, ok := engine.task_lookup(fields[0])
		if !ok { return "unknown task" }
		args := make([]i32, len(fields) - 1)
		defer delete(args)
		for i := 1; i < len(fields); i += 1 {
			n, nok := strconv.parse_int(fields[i])
			if !nok { return "bad task argument" }
			args[i - 1] = i32(n)
		}
		res := engine.runtime_ui_execute_task(&app.game.rt, app.game.viewer_side,
			app.game.selected_unit, kind, args)
		ui.app_finish_engine_result(app, &res, "Task queued")
		return ""
	case "unit-order":
		if !app.game.has_rt { return "no game" }
		if app.game.selected_unit <= 0 { return "select a unit first" }
		res := engine.runtime_ui_execute_unit_order(&app.game.rt, app.game.viewer_side,
			app.game.selected_unit, rest)
		ui.app_finish_engine_result(app, &res, "Order applied")
		return ""
	case "design-tool":
		if !app.game.has_rt { return "no game" }
		switch rest {
		case "terrain": app.game.design_tool = .Terrain
		case "border-add": app.game.design_tool = .BorderAdd
		case "border-remove": app.game.design_tool = .BorderRemove
		case "connection-add": app.game.design_tool = .ConnectionAdd
		case "connection-remove": app.game.design_tool = .ConnectionRemove
		case "coating": app.game.design_tool = .Coating
		case "people": app.game.design_tool = .People
		case "control": app.game.design_tool = .Control
		case "feature": app.game.design_tool = .Feature
		case "elevation-set": app.game.design_tool = .ElevationSet
		case "elevation-add": app.game.design_tool = .ElevationAdd
		case "temperature": app.game.design_tool = .Temperature
		case "material": app.game.design_tool = .Material
		case "clouds": app.game.design_tool = .Clouds
		case "winds": app.game.design_tool = .Winds
		case "view": app.game.design_tool = .View
		case "place-unit": app.game.design_tool = .PlaceUnit
		case "teleport": app.game.design_tool = .TeleportUnit
		case: return "unknown design tool"
		}
		app.game.design_place = app.game.design_tool == .PlaceUnit
		return ""
	case "design-action":
		if !app.game.has_rt { return "no game" }
		if !app.game.design_mode { return "not in design mode" }
		switch rest {
		case "undo": ui.app_design_action(app, .Undo)
		case "world-size": ui.app_design_action(app, .WorldSize)
		case "export-map": ui.app_design_action(app, .ExportMap)
		case "import-map": ui.app_design_action(app, .ImportMap)
		case "create-feature": ui.app_design_action(app, .CreateFeature)
		case "delete-feature": ui.app_design_action(app, .DeleteFeature)
		case "rename-feature": ui.app_design_action(app, .RenameFeature)
		case "unit-side": ui.app_design_action(app, .UnitSide)
		case "unit-hp": ui.app_design_action(app, .UnitHP)
		case "unit-remove": ui.app_design_action(app, .UnitRemove)
		case "unit-rename": ui.app_design_action(app, .UnitRename)
		case "unit-resupply": ui.app_design_action(app, .UnitResupply)
		case "teleport": ui.app_design_action(app, .Teleport)
		case: return "unknown design action"
		}
		return ""
	case "debug-audio":
		return fmt.tprintf("audio_events=%d cue=%s", app.audio_events, app.audio_cue)
	case "dump":
		ui_script_dump(s)
		return ""
	case "snapshot":
		if derr := ui_script_draw(s); derr != "" { return derr }
		if len(rest) == 0 { return "snapshot requires path" }
		err := ui.framebuffer_write_ppm(&s.fb, rest)
		if err != "" { return err }
		return ""
	case "quit":
		app.quit_requested = true
		return ""
	}
	return fmt.aprintf("unknown ui-script command: %s", cmd)
}

cmd_ui_script :: proc(args: []string) -> int {
	lib_root := default_lib_root()
	save_root := "."
	script_path := ""
	eval_text := ""
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			lib_root = v
		case "--save-root":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			save_root = v
		case "--script":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			script_path = v
		case "--eval":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			eval_text = v
		case:
			fmt.eprintf("unknown option: %s\n", args[i]); return 2
		}
	}
	text_owned := false
	script_text := eval_text
	if len(script_path) > 0 {
		data, rerr := os.read_entire_file(script_path, context.allocator)
		if rerr != nil {
			fmt.eprintf("cannot read UI script %s: %s\n", script_path, os.error_string(rerr))
			return 1
		}
		script_text = string(data)
		text_owned = true
	}
	defer if text_owned { delete(script_text) }
	if len(script_text) == 0 {
		fmt.eprintln("ui-script requires --script FILE or --eval LINE")
		return 2
	}
	app, aerr := ui.ui_app_new(lib_root, save_root)
	if aerr != "" { fmt.eprintf("UI init error: %s\n", aerr); return 1 }
	defer ui.ui_app_destroy(&app)
	state := UI_Script_State{app = &app, fb_w = 960, fb_h = 600}
	defer if state.fb_valid { ui.framebuffer_destroy(&state.fb) }
	lineno := 0
	it := script_text
	for raw in strings.split_lines_iterator(&it) {
		lineno += 1
		err := ui_script_run_line(&state, raw)
		if err != "" {
			fmt.eprintf("ui-script line %d: %s\n", lineno, err)
			return 1
		}
	}
	return 0
}

cmd_ui_snapshot :: proc(args: []string) -> int {
	lib_root := default_lib_root()
	save_root := "."
	module := ""
	out_path := ""
	size := "960x600"
	start := false
	menus := make([dynamic]string)
	defer delete(menus)
	eval_lines := make([dynamic]string)
	defer delete(eval_lines)
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			lib_root = v
		case "--save-root":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			save_root = v
		case "--module":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			module = v
		case "--out":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			out_path = v
		case "--size":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			size = v
		case "--start": start = true
		case "--menu":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			append(&menus, v)
		case "--eval":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			append(&eval_lines, v)
		case:
			fmt.eprintf("unknown option: %s\n", args[i]); return 2
		}
	}
	if len(out_path) == 0 { fmt.eprintln("ui-snapshot requires --out FILE.ppm"); return 2 }
	app, aerr := ui.ui_app_new(lib_root, save_root)
	if aerr != "" { fmt.eprintf("UI init error: %s\n", aerr); return 1 }
	defer ui.ui_app_destroy(&app)
	if len(module) > 0 {
		sel := ui.setup_select(&app.setup, module)
		if sel != "" { fmt.eprintf("module select error: %s\n", sel); return 1 }
		ui.app_reload_preview(&app)
	}
	if start {
		if !ui.app_start_game(&app, 12345) { fmt.eprintf("start error: %s\n", app.game.status); return 1 }
	}
	for m in menus {
		act, ok := ui_script_menu_action(m)
		if !ok { fmt.eprintf("unknown menu action %s\n", m); return 1 }
		_ = ui.app_handle_menu_action(&app, act)
	}
	// Parse size WxH.
	fw := 960; fh := 600
	xi := strings.index_byte(size, 'x')
	if xi < 0 { xi = strings.index_byte(size, 'X') }
	if xi <= 0 { fmt.eprintf("bad --size %s\n", size); return 2 }
	wn, wok := strconv.parse_int(size[:xi])
	hn, hok := strconv.parse_int(size[xi + 1:])
	if !wok || !hok || wn < 320 || hn < 240 { fmt.eprintf("bad --size %s\n", size); return 2 }
	fw = wn; fh = hn
	fb, ferr := ui.framebuffer_create(fw, fh)
	if ferr != "" { fmt.eprintf("framebuffer error: %s\n", ferr); return 1 }
	defer ui.framebuffer_destroy(&fb)
	for line in eval_lines {
		state := UI_Script_State{app = &app, fb = fb, fb_valid = false, fb_w = fw, fb_h = fh}
		err := ui_script_run_line(&state, line)
		if err != "" { fmt.eprintf("eval error: %s\n", err); return 1 }
	}
	ui.ui_app_draw(&app, &fb)
	werr := ui.framebuffer_write_ppm(&fb, out_path)
	if werr != "" { fmt.eprintf("snapshot write error: %s\n", werr); return 1 }
	return 0
}


cmd_ui_benchmark :: proc(args: []string) -> int {
	lib_root := default_lib_root()
	module := ""
	start := false
	frames := 30
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--lib":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			lib_root = v
		case "--module":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			module = v
		case "--start": start = true
		case "--frames":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			n, nok := strconv.parse_int(v)
			if !nok || n < 1 || n > 10000 { fmt.eprintf("bad --frames value %q\n", v); return 2 }
			frames = n
		case:
			fmt.eprintf("unknown option: %s\n", args[i]); return 2
		}
	}
	if len(module) == 0 { fmt.eprintln("ui-benchmark requires --module NAME"); return 2 }
	app, aerr := ui.ui_app_new(lib_root, ".")
	if aerr != "" { fmt.eprintf("UI init error: %s\n", aerr); return 1 }
	defer ui.ui_app_destroy(&app)
	sel := ui.setup_select(&app.setup, module)
	if sel != "" { fmt.eprintf("module select error: %s\n", sel); return 1 }
	ui.app_reload_preview(&app)
	if start {
		if !ui.app_start_game(&app, 12345) { fmt.eprintf("start error: %s\n", app.game.status); return 1 }
	}
	fb, ferr := ui.framebuffer_create(960, 600)
	if ferr != "" { fmt.eprintf("framebuffer error: %s\n", ferr); return 1 }
	defer ui.framebuffer_destroy(&fb)
	durations := make([]f64, frames)
	defer delete(durations)
	total_ms: f64 = 0
	max_ms: f64 = 0
	for i := 0; i < frames; i += 1 {
		t0 := time.tick_now()
		ui.ui_app_draw(&app, &fb)
		ms := f64(time.duration_milliseconds(time.tick_since(t0)))
		durations[i] = ms
		total_ms += ms
		if ms > max_ms { max_ms = ms }
	}
	// Deterministic sample sort for a simple 95th percentile budget metric.
	for i := 1; i < len(durations); i += 1 {
		j := i
		for j > 0 && durations[j - 1] > durations[j] {
			durations[j - 1], durations[j] = durations[j], durations[j - 1]
			j -= 1
		}
	}
	p95 := durations[(len(durations) * 95 + 99) / 100 - 1] if len(durations) > 0 else 0
	avg := total_ms / f64(frames)
	fmt.printf("ui-benchmark module=%s screen=%s frames=%d avg_ms=%.3f p95_ms=%.3f max_ms=%.3f\n",
		module, app.screen == .Game ? "game" : "setup", frames, avg, p95, max_ms)
	return 0
}

cmd_audio_probe :: proc(args: []string) -> int {
	sounds_root := os.get_env("XCONQSOUNDS", context.temp_allocator)
	if len(sounds_root) == 0 { sounds_root = "sounds" }
	cue := "laser"
	volume := 80
	for i := 2; i < len(args); i += 1 {
		switch args[i] {
		case "--sounds":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			sounds_root = v
		case "--cue":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			cue = v
		case "--volume":
			v, ok := next_flag_value(args, &i, args[i]); if !ok { return 2 }
			n, nok := strconv.parse_int(v)
			if !nok || n < 0 || n > 100 { fmt.eprintf("bad --volume value %q\n", v); return 2 }
			volume = n
		case:
			fmt.eprintf("unknown option: %s\n", args[i]); return 2
		}
	}
	samples, ok := ui.audio_load_cue(sounds_root, cue, volume)
	if !ok {
		fmt.printf("audio cue=%s samples=0 rate=%d ok=false\n", cue, ui.AUDIO_PLAYBACK_RATE)
		return 1
	}
	defer delete(samples)
	fmt.printf("audio cue=%s samples=%d rate=%d ok=true\n", cue, len(samples), ui.AUDIO_PLAYBACK_RATE)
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
	case "--server", "server", "serve", "net-server":
		code = cmd_server(args, 2)
	case "--client", "client", "net-client":
		code = cmd_client(args, 2)
	case "import-xcq":
		code = cmd_import_xcq(args)
	case "design-edit":
		code = cmd_design_edit(args)
	case "gdl-inspect":
		code = cmd_gdl_inspect(args)
	case "imf-inspect":
		code = cmd_imf_inspect(args)
	case "imf-convert":
		code = cmd_imf_convert(args)
	case "query-action":
		code = cmd_query_action(args)
	case "query-unit":
		code = cmd_query_unit(args)
	case "query-plan":
		code = cmd_query_plan(args)
	case "query-cell":
		code = cmd_query_cell(args)
	case "ui-script":
		code = cmd_ui_script(args)
	case "ui-snapshot":
		code = cmd_ui_snapshot(args)
	case "ui-benchmark":
		code = cmd_ui_benchmark(args)
	case "audio-probe":
		code = cmd_audio_probe(args)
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
