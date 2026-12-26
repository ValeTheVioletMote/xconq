package oracle

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

ORACLE_TIMEOUT :: 30 * time.Second
MAX_SAVE_BYTES :: 16 * 1024 * 1024

NONDETERMINISTIC_GLOBALS :: []string{
	"elapsed-real-time",
	"zz-run-serial-number",
	"run-serial-number",
}

Oracle_Run :: struct {
	stdout:    string,
	stderr:    string,
	exit_code: int,
	home:      string,
}

absolute_path :: proc(path: string) -> (string, string) {
	if os.is_absolute_path(path) {
		return path, ""
	}
	abs, err := os.get_absolute_path(path, context.allocator)
	if err != nil {
		return "", fmt.tprintf("cannot resolve absolute path %s: %s", path, os.error_string(err))
	}
	return abs, ""
}

// Low-level process runner. The caller owns result.home and must remove it.
// The historical skelconq is unmodified; HOME/XCONQHOME are isolated inside the
// repository output tree and its stdout/stderr are redirected to files.
run_script :: proc(
	skel_path,
	game_path,
	lib_dir: string,
	seed: u64,
	script: string,
	no_ai, no_display: bool,
	tmp_root: string,
) -> (result: Oracle_Run, err: string) {
	skel_abs, skel_err := absolute_path(skel_path)
	if skel_err != "" {
		return result, skel_err
	}
	game_abs, game_err := absolute_path(game_path)
	if game_err != "" {
		return result, game_err
	}
	lib_abs, lib_err := absolute_path(lib_dir)
	if lib_err != "" {
		return result, lib_err
	}
	tmp_abs, tmp_err := absolute_path(tmp_root)
	if tmp_err != "" {
		return result, tmp_err
	}
	if !os.exists(skel_abs) {
		return result, fmt.tprintf(
			"historical oracle not built at %s; run mercurius/scripts/build-oracle.sh",
			skel_abs,
		)
	}
	if merr := os.make_directory_all(tmp_abs); merr != nil && merr != .Exist {
		return result, fmt.tprintf(
			"cannot create oracle temp root %s: %s", tmp_abs, os.error_string(merr),
		)
	}
	home, herr := os.make_directory_temp(tmp_abs, "run-*", context.allocator)
	if herr != nil {
		return result, fmt.tprintf(
			"cannot create oracle temp home: %s", os.error_string(herr),
		)
	}
	result.home = home

	stdin_path, _ := os.join_path({home, "stdin.txt"}, context.allocator)
	stdout_path, _ := os.join_path({home, "stdout.log"}, context.allocator)
	stderr_path, _ := os.join_path({home, "stderr.log"}, context.allocator)
	werr := os.write_entire_file(stdin_path, script)
	if werr != nil {
		return result, fmt.tprintf("cannot write oracle stdin: %s", os.error_string(werr))
	}

	stdin_file, oerr := os.open(stdin_path)
	if oerr != nil {
		return result, fmt.tprintf("cannot open oracle stdin: %s", os.error_string(oerr))
	}
	stdout_file, cerr := os.create(stdout_path)
	if cerr != nil {
		os.close(stdin_file)
		return result, fmt.tprintf("cannot create oracle stdout: %s", os.error_string(cerr))
	}
	stderr_file, eerr := os.create(stderr_path)
	if eerr != nil {
		os.close(stdin_file)
		os.close(stdout_file)
		return result, fmt.tprintf("cannot create oracle stderr: %s", os.error_string(eerr))
	}

	args := make([dynamic]string, 0, 16)
	defer delete(args)
	append(&args, skel_abs)
	append(&args, "-w")
	append(&args, "-R")
	seed_text := fmt.aprintf("%d", seed)
	append(&args, seed_text)
	if no_ai {
		append(&args, "-noai")
	}
	if no_display {
		append(&args, "-r", "-h", "1")
	}
	append(&args, "-f", game_abs)
	append(&args, "-L", lib_abs)

	env := make([dynamic]string, 0, 64)
	defer delete(env)
	current_env, env_err := os.environ(context.allocator)
	if env_err == nil {
		for entry in current_env {
			if strings.has_prefix(entry, "HOME=") || strings.has_prefix(entry, "XCONQHOME=") {
				continue
			}
			append(&env, entry)
		}
	}
	append(&env, fmt.aprintf("HOME=%s", home))
	append(&env, fmt.aprintf("XCONQHOME=%s", home))

	desc := os.Process_Desc{
		working_dir = home,
		command     = args[:],
		env         = env[:],
		stdin       = stdin_file,
		stdout      = stdout_file,
		stderr      = stderr_file,
	}
	process, perr := os.process_start(desc)
	if perr != nil {
		os.close(stdin_file)
		os.close(stdout_file)
		os.close(stderr_file)
		return result, fmt.tprintf("cannot launch historical oracle: %s", os.error_string(perr))
	}

	state, wait_err := os.process_wait(process, ORACLE_TIMEOUT)
	if wait_err == .Timeout {
		_ = os.process_kill(process)
		_, _ = os.process_wait(process)
		os.close(stdin_file)
		os.close(stdout_file)
		os.close(stderr_file)
		return result, "historical oracle timed out"
	}
	os.close(stdin_file)
	os.close(stdout_file)
	os.close(stderr_file)
	if wait_err != nil {
		return result, fmt.tprintf("waiting for historical oracle failed: %s", os.error_string(wait_err))
	}

	out_data, _ := os.read_entire_file(stdout_path, context.allocator)
	err_data, _ := os.read_entire_file(stderr_path, context.allocator)
	result.stdout = string(out_data)
	result.stderr = string(err_data)
	result.exit_code = state.exit_code
	return result, ""
}

resolve_game_path :: proc(
	repo_root,
	oracle_dir: string,
	has_module: bool,
	module: string,
	has_game: bool,
	game: string,
) -> (string, string) {
	build_lib, _ := os.join_path({oracle_dir, "build", "lib"}, context.allocator)
	if has_module {
		direct, _ := os.join_path({build_lib, fmt.aprintf("%s.g", module)}, context.allocator)
		if os.exists(direct) {
			return direct, ""
		}
		fallback, _ := os.join_path(
			{build_lib, "bitrot", fmt.aprintf("%s.g", module)},
			context.allocator,
		)
		if os.exists(fallback) {
			return fallback, ""
		}
		return "", fmt.tprintf("cannot find module %s under %s", module, build_lib)
	}
	if has_game {
		if os.is_absolute_path(game) {
			return game, ""
		}
		resolved, _ := os.join_path({repo_root, game}, context.allocator)
		if os.exists(resolved) {
			return resolved, ""
		}
		if os.exists(game) {
			return game, ""
		}
		return "", fmt.tprintf("cannot find game file %s", game)
	}
	return "", "trace/oracle request has neither module nor game"
}

skip_ws_comments :: proc(s: string, start: int) -> int {
	i := start
	for i < len(s) {
		c := s[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
			i += 1
			continue
		}
		if c == ';' {
			for i < len(s) && s[i] != '\n' {
				i += 1
			}
			continue
		}
		break
	}
	return i
}

// Find the byte just past the balanced form that starts at s[start] == '('.
// Understands double-quoted strings, escapes, and GDL ';' line comments.
form_end :: proc(s: string, start: int) -> int {
	if start < 0 || start >= len(s) || s[start] != '(' {
		return -1
	}
	depth := 0
	in_string := false
	i := start
	for i < len(s) {
		c := s[i]
		if in_string {
			if c == '\\' && i + 1 < len(s) {
				i += 2
				continue
			}
			if c == '"' {
				in_string = false
			}
			i += 1
			continue
		}
		switch c {
		case '"':
			in_string = true
		case ';':
			for i < len(s) && s[i] != '\n' {
				i += 1
			}
			continue
		case '(':
			depth += 1
		case ')':
			depth -= 1
			if depth == 0 {
				return i + 1
			}
		}
		i += 1
	}
	return -1
}

read_token :: proc(s: string, start: int) -> (tok: string, next: int) {
	i := start
	for i < len(s) {
		c := s[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' ||
		   c == '(' || c == ')' || c == ';' {
			break
		}
		i += 1
	}
	return s[start:i], i
}

form_head :: proc(form: string) -> string {
	i := skip_ws_comments(form, 1)
	tok, _ := read_token(form, i)
	return tok
}

form_second :: proc(form: string) -> string {
	i := skip_ws_comments(form, 1)
	_, after_head := read_token(form, i)
	i = skip_ws_comments(form, after_head)
	tok, _ := read_token(form, i)
	return tok
}

is_nondeterministic_global :: proc(key: string) -> bool {
	for g in NONDETERMINISTIC_GLOBALS {
		if key == g {
			return true
		}
	}
	return false
}

// Remove the historical save writer's embedded temp filename from game-module,
// preserving all unknown/other child forms and fields verbatim.
strip_filename_children :: proc(form: string) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	head_start := skip_ws_comments(form, 1)
	_, after_head := read_token(form, head_start)
	strings.write_string(&b, form[:after_head])
	i := after_head
	last := len(form) - 1
	for i < last {
		if form[i] == '(' {
			end := form_end(form, i)
			if end < 0 {
				strings.write_string(&b, form[i:last])
				i = last
				break
			}
			child := form[i:end]
			if form_head(child) != "filename" {
				strings.write_string(&b, child)
			}
			i = end
			continue
		}
		strings.write_byte(&b, form[i])
		i += 1
	}
	strings.write_byte(&b, ')')
	return strings.clone(strings.to_string(b))
}

// Canonicalize a historical full-state save without parsing/dropping unknown
// GDL fields: documented runtime-only globals and the temp save filename are
// removed, everything else is preserved. Full canonical GDL formatting arrives
// with the M2 parser; M0 deliberately avoids deleting unknown state.
canonicalize_oracle_save :: proc(text: string) -> (string, string) {
	if len(text) > MAX_SAVE_BYTES {
		return "", "oracle save exceeds 16 MiB bound"
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	i := 0
	for {
		i = skip_ws_comments(text, i)
		if i >= len(text) {
			break
		}
		if text[i] != '(' {
			return "", fmt.tprintf("oracle save parse error at byte %d: expected '('", i)
		}
		end := form_end(text, i)
		if end < 0 {
			return "", fmt.tprintf("oracle save parse error at byte %d: unbalanced form", i)
		}
		form := text[i:end]
		head := form_head(form)
		if head == "set" {
			key := form_second(form)
			if !is_nondeterministic_global(key) {
				strings.write_string(&b, form)
				strings.write_byte(&b, '\n')
			}
		} else if head == "game-module" {
			cleaned := strip_filename_children(form)
			strings.write_string(&b, cleaned)
			delete(cleaned)
			strings.write_byte(&b, '\n')
		} else {
			strings.write_string(&b, form)
			strings.write_byte(&b, '\n')
		}
		i = end
	}
	out := strings.clone(strings.to_string(b))
	return out, ""
}

// Keep deterministic historical action/result/notice lines and remove host
// paths, banners, progress percentages, and temp save locations.
canonicalize_oracle_stdout :: proc(stdout: string) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	it := stdout
	for raw in strings.split_lines_iterator(&it) {
		line := strings.trim_space(strings.trim_left(raw, "> "))
		if len(line) == 0 {
			continue
		}
		is_action := strings.contains(line, " tries ") && strings.contains(line, " - ")
		is_outcome := strings.has_suffix(line, " lost!") || strings.has_suffix(line, " won!") ||
			strings.contains(line, " lost!") || strings.contains(line, " won!")
		is_notice := strings.has_prefix(line, "To s")
		if !(is_action || is_outcome || is_notice) {
			continue
		}
		if strings.contains(line, "Game was saved to ") {
			strings.write_string(&b, "Game was saved.\n")
			continue
		}
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	out := strings.clone(strings.to_string(b))
	return out
}

Snap_Line :: struct {
	id:   int,
	text: string,
}

snap_line_less :: proc(a, b: Snap_Line) -> bool {
	return a.id < b.id
}

parse_side_id_prefix :: proc(line: string) -> (id: int, rest: string, ok: bool) {
	if len(line) < 3 || line[0] != 's' {
		return 0, "", false
	}
	i := 1
	if line[i] < '1' || line[i] > '9' {
		return 0, "", false
	}
	for i < len(line) && line[i] >= '0' && line[i] <= '9' {
		i += 1
	}
	if i >= len(line) || line[i] != ' ' {
		return 0, "", false
	}
	value, parsed := strconv.parse_int(line[1:i], 10)
	if !parsed {
		return 0, "", false
	}
	return value, line[i + 1:], true
}

parse_unit_side_prefix :: proc(token: string) -> (id: string, ok: bool) {
	if len(token) < 2 || token[0] != 's' {
		return "", false
	}
	for i := 1; i < len(token); i += 1 {
		if token[i] < '0' || token[i] > '9' {
			return "", false
		}
	}
	return token[1:], true
}

// Parse/canonicalize the historical `units`/`sides` listing used for fast
// initialization/state checks. Output lines are sorted deterministically.
canonicalize_snapshot :: proc(stdout: string) -> (string, string) {
	sides := make([dynamic]Snap_Line)
	defer delete(sides)
	units := make([dynamic]Snap_Line)
	defer delete(units)
	mode := 0 // 0 none, 1 sides, 2 units
	it := stdout
	for raw in strings.split_lines_iterator(&it) {
		line := strings.trim_right_space(raw)
		if strings.has_prefix(line, "> Units:") {
			mode = 2
			continue
		}
		if strings.has_prefix(line, "> Sides:") {
			mode = 1
			continue
		}
		if strings.has_prefix(line, ">") {
			mode = 0
			continue
		}
		if mode == 2 {
			if !strings.has_prefix(line, "  ") {
				continue
			}
			trimmed := strings.trim_left_space(line)
			{
				fields := strings.fields(trimmed)
				defer delete(fields)
				if len(fields) >= 4 {
					sid, ok := parse_unit_side_prefix(fields[0])
					if !ok {
						continue
					}
					coord := fields[3]
					if strings.has_prefix(coord, "(") && strings.has_suffix(coord, ")") {
						coord = coord[1 : len(coord) - 1]
					}
					if cut := strings.index(coord, ",in"); cut >= 0 {
						coord = coord[:cut]
					}
					comma := strings.index_byte(coord, ',')
					if comma <= 0 || comma + 1 >= len(coord) {
						continue
					}
					x := coord[:comma]
					y := coord[comma + 1:]
					uid, uok := strconv.parse_int(fields[2], 10)
					if !uok {
						continue
					}
					text := fmt.aprintf(
						"unit %s %s %s %s %s", fields[2], fields[1], x, y, sid,
					)
					append(&units, Snap_Line{id = uid, text = text})
				}
			}
			continue
		}
		if mode == 1 {
			sid, rest, ok := parse_side_id_prefix(line)
			if !ok {
				continue
			}
			if cut := strings.index(rest, " played by "); cut >= 0 {
				rest = rest[:cut]
			}
			text := fmt.aprintf("side %d %s", sid, rest)
			append(&sides, Snap_Line{id = sid, text = text})
		}
	}
	slice.sort_by(sides[:], snap_line_less)
	slice.sort_by(units[:], snap_line_less)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for s in sides {
		strings.write_string(&b, s.text)
		strings.write_byte(&b, '\n')
	}
	for u in units {
		strings.write_string(&b, u.text)
		strings.write_byte(&b, '\n')
	}
	for s in sides {
		delete(s.text)
	}
	for u in units {
		delete(u.text)
	}
	out := strings.clone(strings.to_string(b))
	return out, ""
}

oracle_paths :: proc(repo_root, oracle_dir: string) -> (skel, build_lib, tmp_root: string) {
	skel, _ = os.join_path({oracle_dir, "build", "kernel", "skelconq"}, context.allocator)
	build_lib, _ = os.join_path({oracle_dir, "build", "lib"}, context.allocator)
	tmp_root, _ = os.join_path({repo_root, "out", "mercurius", "tmp"}, context.allocator)
	return
}

// Run a pure initialization snapshot (units before sides) and canonicalize it.
run_snapshot :: proc(
	repo_root,
	oracle_dir: string,
	has_module: bool,
	module: string,
	has_game: bool,
	game: string,
	seed: u64,
) -> (string, string) {
	skel, _, tmp_root := oracle_paths(repo_root, oracle_dir)
	game_path, gerr := resolve_game_path(
		repo_root, oracle_dir, has_module, module, has_game, game,
	)
	if gerr != "" {
		return "", gerr
	}
	_, build_lib, _ := oracle_paths(repo_root, oracle_dir)
	script := "units\nsides\nquit\n"

	run, err := run_script(skel, game_path, build_lib, seed, script, false, false, tmp_root)
	if err != "" {
		return "", err
	}
	defer { _ = os.remove_all(run.home) }
	ok := run.exit_code == 0 && strings.contains(run.stdout, "> Units:")
	if !ok {
		// Match the historical parity harness fallback: some research-display
		// modules need a non-displayed human player/no AI to avoid a benign
		// headless display-hook crash.
		run2, err2 := run_script(skel, game_path, build_lib, seed, script, true, true, tmp_root)
		if err2 != "" {
			return "", err2
		}
		defer { _ = os.remove_all(run2.home) }
		if run2.exit_code != 0 || !strings.contains(run2.stdout, "> Units:") {
			return "", fmt.tprintf(
				"historical skelconq failed for %s (exit %d)%s",
				game_path, run2.exit_code,
				len(run2.stderr) > 0 ? fmt.tprintf(": %s", strings.trim_space(run2.stderr)) : "",
			)
		}
		return canonicalize_snapshot(run2.stdout)
	}
	return canonicalize_snapshot(run.stdout)
}

// Run a paired ftrace against the historical oracle and emit canonical action
// results/events plus the canonical full-state save.
run_trace :: proc(
	repo_root,
	oracle_dir: string,
	has_module: bool,
	module: string,
	has_game: bool,
	game: string,
	seed: u64,
	ai: bool,
	no_display: bool,
	oracle_lines: []string,
) -> (string, string) {
	skel, build_lib, tmp_root := oracle_paths(repo_root, oracle_dir)
	game_path, gerr := resolve_game_path(
		repo_root, oracle_dir, has_module, module, has_game, game,
	)
	if gerr != "" {
		return "", gerr
	}
	script_b := strings.builder_make()
	defer strings.builder_destroy(&script_b)
	for line in oracle_lines {
		strings.write_string(&script_b, line)
		strings.write_byte(&script_b, '\n')
	}
	strings.write_string(&script_b, "save\nquit\n")
	script := strings.to_string(script_b)

	run, err := run_script(
		skel, game_path, build_lib, seed, script, !ai, no_display, tmp_root,
	)
	if err != "" {
		return "", err
	}
	defer { _ = os.remove_all(run.home) }
	if run.exit_code != 0 {
		return "", fmt.tprintf(
			"historical oracle failed with exit %d%s",
			run.exit_code,
			len(run.stderr) > 0 ? fmt.tprintf("; stderr: %s", strings.trim_space(run.stderr)) : "",
		)
	}

	infos, derr := os.read_all_directory_by_path(run.home, context.allocator)
	if derr != nil {
		return "", fmt.tprintf("cannot inspect oracle output dir: %s", os.error_string(derr))
	}
	defer os.file_info_slice_delete(infos, context.allocator)
	saves := make([dynamic]string)
	defer delete(saves)
	for fi in infos {
		if fi.type != .Regular {
			continue
		}
		_, ext := os.split_filename(fi.name)
		if ext == "xcq" {
			// A completed game can also drop the historical score file
			// (for example `standard.xcq`) into HOME.  Only full game saves
			// start with a game-module form.
			peek_data, rerr := os.read_entire_file(fi.fullpath, context.allocator)
			if rerr != nil {
				continue
			}
			peek := strings.trim_space(string(peek_data))
			is_save := strings.has_prefix(peek, "(game-module")
			delete(peek_data)
			if is_save {
				append(&saves, fi.fullpath)
			}
		}
	}
	if len(saves) == 0 {
		return "", "historical oracle produced no save snapshot"
	}
	if len(saves) > 1 {
		return "", fmt.tprintf(
			"historical oracle produced %d save snapshots; expected exactly one",
			len(saves),
		)
	}
	save_data, rerr := os.read_entire_file(saves[0], context.allocator)
	if rerr != nil {
		return "", fmt.tprintf("cannot read oracle save: %s", os.error_string(rerr))
	}
	save_text := string(save_data)
	state, cerr := canonicalize_oracle_save(save_text)
	if cerr != "" {
		return "", cerr
	}
	events := canonicalize_oracle_stdout(run.stdout)
	identity := module if has_module else os.stem(game_path)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, fmt.tprintf("trace %s seed=%d\n", identity, seed))
	strings.write_string(&b, "[events]\n")
	strings.write_string(&b, events)
	strings.write_string(&b, "[state]\n")
	strings.write_string(&b, state)
	out := strings.clone(strings.to_string(b))
	return out, ""
}
