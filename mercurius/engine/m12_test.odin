package engine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// M12 verification: deterministic versioned save/load, checkpoint continuation,
// malformed-input rejection, atomic writes/path containment, fog isolation, and
// historical .xcq import/export parity.

m12_tmp_root :: proc(tag: string) -> string {
	dir := fmt.aprintf("out/mercurius/tmp/m12_%s_%d", tag, os.get_pid())
	_ = os.remove_all(dir)
	_ = os.make_directory_all(dir)
	abs, aerr := os.get_absolute_path(dir, context.allocator)
	delete(dir)
	if aerr != nil { return strings.clone("out/mercurius/tmp") }
	return abs
}

m12_frame_checksum :: proc(data: []u8) -> u64 {
	return save_checksum(data)
}

m12_store_checksum :: proc(data: []u8) {
	n := len(data)
	if n < 8 { return }
	sum := save_checksum(data[:n - 8])
	for i := 0; i < 8; i += 1 {
		data[n - 8 + i] = u8((sum >> uint(i * 8)) & 0xff)
	}
}

m12_copy_bytes :: proc(src: []u8) -> []u8 {
	out := make([]u8, len(src))
	copy(out, src)
	return out
}

m12_run_line :: proc(t: ^testing.T, rt: ^Runtime, line: string) {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
}

m12_execute_only :: proc(t: ^testing.T, rt: ^Runtime, line: string) {
	out, cmd, err := runtime_execute_line(rt, line)
	testing.expect_value(t, err, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
}

@(test)
m12_native_save_roundtrip_byte_dump_and_continuation :: proc(t: ^testing.T) {
	// Save->load->save must be byte-identical and preserve the full dump.
	specs := [?]struct{game: string, module: string, ai: bool, turns: int}{
		{"", "duel", false, 1},
		{"", "fantasy", true, 2},
		{"mercurius/tests/fixtures/m10_weather_fog.g", "", false, 1},
	}
	for spec in specs {
		rt: Runtime
		err: string
		if len(spec.game) > 0 {
			rt, err = runtime_init_game_ai("lib", spec.game, 12345, spec.ai)
		} else {
			rt, err = runtime_init_ai("lib", spec.module, 12345, nil, spec.ai)
		}
		testing.expect_value(t, err, "")
		if err != "" { continue }
		for _i in 0 ..< spec.turns {
			m12_run_line(t, &rt, "(1 1 finall)")
			_ = runtime_run_turn(&rt)
		}
		bytes1 := save_frame_w(&rt)
		dump1 := runtime_dump_full(&rt)
		rt2, lerr := save_frame_r(bytes1)
		testing.expect_value(t, lerr, "")
		bytes2 := save_frame_w(&rt2)
		dump2 := runtime_dump_full(&rt2)
		testing.expect_value(t, len(bytes2), len(bytes1))
		if len(bytes1) == len(bytes2) {
			testing.expect(t, strings.compare(string(bytes1), string(bytes2)) == 0)
		}
		testing.expect_value(t, dump2, dump1)
		delete(bytes2)
		delete(dump2)
		runtime_destroy(&rt2)
		delete(bytes1)
		delete(dump1)
		runtime_destroy(&rt)
	}

	// Mid-turn / mid-action checkpoint continuation must reproduce an
	// uninterrupted run, including pending task/action state and command log.
	rt_all, aerr := runtime_init_game("lib", "mercurius/tests/fixtures/m9_event.g", 12345)
	testing.expect_value(t, aerr, "")
	rt_ck: Runtime
	lerr: string
	rt_part, perr := runtime_init_game("lib", "mercurius/tests/fixtures/m9_event.g", 12345)
	testing.expect_value(t, perr, "")
	m12_execute_only(t, &rt_all, "(1 1 move 2 1 0)")
	ck_bytes := save_frame_w(&rt_all)
	m12_execute_only(t, &rt_part, "(1 1 move 2 1 0)")
	_ = runtime_run_turn(&rt_all)
	_ = runtime_run_turn(&rt_part)
	rt_ck, lerr = save_frame_r(ck_bytes)
	testing.expect_value(t, lerr, "")
	_ = runtime_run_turn(&rt_ck)
	for line in ([?]string{"(1 1 finall)", "(1 1 finall)"}) {
		m12_run_line(t, &rt_all, line)
		_ = runtime_run_turn(&rt_all)
		m12_run_line(t, &rt_ck, line)
		_ = runtime_run_turn(&rt_ck)
	}
	da := runtime_dump_full(&rt_all)
	dc := runtime_dump_full(&rt_ck)
	testing.expect_value(t, dc, da)
	delete(da)
	delete(dc)
	delete(ck_bytes)
	runtime_destroy(&rt_all)
	runtime_destroy(&rt_ck)
	runtime_destroy(&rt_part)
}

@(test)
m12_malformed_truncated_fuzz_and_checksum_rejection :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m9_event.g", 12345)
	testing.expect_value(t, err, "")
	m12_run_line(t, &rt, "(1 1 move 2 1 0)")
	_ = runtime_run_turn(&rt)
	valid := save_frame_w(&rt)
	defer delete(valid)
	runtime_destroy(&rt)

	// Magic and version validation.
	bad_magic := m12_copy_bytes(valid)
	bad_magic[0] = 'X'
	m12_store_checksum(bad_magic)
	_, e1 := save_frame_r(bad_magic)
	testing.expect(t, strings.contains(e1, "magic"))
	delete(bad_magic)

	bad_ver := m12_copy_bytes(valid)
	bad_ver[7] = 99
	bad_ver[8] = 0; bad_ver[9] = 0; bad_ver[10] = 0
	m12_store_checksum(bad_ver)
	_, e2 := save_frame_r(bad_ver)
	testing.expect(t, strings.contains(e2, "version"))
	delete(bad_ver)

	checksum_bad := m12_copy_bytes(valid)
	checksum_bad[len(checksum_bad) - 1] ~= 0x5a
	_, e3 := save_frame_r(checksum_bad)
	testing.expect(t, strings.contains(e3, "checksum"))
	delete(checksum_bad)

	// Truncations at representative boundaries must be rejected cleanly.
	cuts := [?]int{0, 1, 6, 7, 10, 20, len(valid) / 2, len(valid) - 8, len(valid) - 1}
	for cut in cuts {
		if cut < 0 || cut > len(valid) { continue }
		part := m12_copy_bytes(valid[:cut])
		_, le := save_frame_r(part)
		testing.expect(t, le != "")
		delete(part)
	}

	// Trailing bytes inside the checksummed region are rejected.
	trailing := make([]u8, len(valid) + 1)
	copy(trailing[:len(valid) - 8], valid[:len(valid) - 8])
	trailing[len(valid) - 8] = 0
	copy(trailing[len(valid) - 7:], valid[len(valid) - 8:])
	m12_store_checksum(trailing)
	_, e4 := save_frame_r(trailing)
	testing.expect(t, strings.contains(e4, "length") || strings.contains(e4, "trailing"))
	delete(trailing)

	// Deterministic mutation fuzz with recomputed checksums exercises the
	// guarded decoder rather than only the checksum fence.
	rng: u64 = 0x9e3779b97f4a7c15
	for iter in 0 ..< 80 {
		buf := m12_copy_bytes(valid)
		rng = rng * 6364136223846793005 + 1442695040888963407
		pos := int(rng % u64(len(buf) - 8))
		rng = rng * 6364136223846793005 + 1442695040888963407
		buf[pos] ~= u8((rng >> 24) & 0xff)
		m12_store_checksum(buf)
		loaded, le := save_frame_r(buf)
		if le == "" {
			runtime_destroy(&loaded)
		}
		delete(buf)
		_ = iter
	}

	// Oversized envelope is rejected before payload decoding.
	too_big := make([]u8, SAVE_MAX_FILE_BYTES + 1)
	_, e5 := save_frame_r(too_big)
	testing.expect(t, strings.contains(e5, "size limit"))
	delete(too_big)
}

@(test)
m12_atomic_writes_path_containment_and_symlinks :: proc(t: ^testing.T) {
	rt, err := runtime_init("lib", "duel", 12345, nil)
	testing.expect_value(t, err, "")
	defer runtime_destroy(&rt)

	root := m12_tmp_root("atomic")
	defer delete(root)
	defer _ = os.remove_all(root)
	outside := fmt.aprintf("%s_outside", root)
	defer delete(outside)
	_ = os.remove_all(outside)
	_ = os.make_directory_all(outside)
	defer _ = os.remove_all(outside)

	// Atomic replace/rewrite and no stale temp files.
	target := fmt.aprintf("%s/save.mrcs", root)
	defer delete(target)
	werr := runtime_save_file(&rt, target, root)
	testing.expect_value(t, werr, "")
	// Corrupt existing target, then overwrite atomically with a valid save.
	_ = os.write_entire_file(target, []u8{'g', 'a', 'r', 'b', 'a', 'g', 'e'})
	werr = runtime_save_file(&rt, target, root)
	testing.expect_value(t, werr, "")
	loaded, lerr := runtime_load_file(target, root)
	testing.expect_value(t, lerr, "")
	runtime_destroy(&loaded)
	entries, derr := os.read_all_directory_by_path(root, context.allocator)
	if derr == nil {
		for ent in entries {
			testing.expect(t, !strings.contains(ent.name, ".tmp."))
			os.file_info_delete(ent, context.allocator)
		}
		delete(entries)
	}

	// Raw parent traversal is rejected without a root; absolute paths work.
	_, rerr := save_resolve_path("../escape.mrcs", "")
	testing.expect(t, strings.contains(rerr, ".."))
	abs_out := fmt.aprintf("%s/abs-outside.mrcs", outside)
	defer delete(abs_out)
	resolved_abs, rerr2 := save_resolve_path(abs_out, "")
	testing.expect_value(t, rerr2, "")
	delete(resolved_abs)
	werr2 := runtime_save_file(&rt, abs_out, "")
	testing.expect_value(t, werr2, "")

	// Root containment rejects sibling escapes and lexical parent escapes.
	escape := fmt.aprintf("%s/../outside-escape.mrcs", root)
	defer delete(escape)
	_, rerr3 := save_resolve_path(escape, root)
	testing.expect(t, strings.contains(rerr3, "escapes"))
	_, rerr4 := save_resolve_path("/etc/remaster-save.mrcs", root)
	testing.expect(t, strings.contains(rerr4, "escapes"))
	_, rerr5 := save_resolve_path("", root)
	testing.expect(t, strings.contains(rerr5, "empty"))

	// Symlinked parent directory escaping the root is rejected.
	link_out := fmt.aprintf("%s/link-out", root)
	defer delete(link_out)
	link_err := os.symlink(outside, link_out)
	if link_err == nil {
		p := fmt.aprintf("%s/link-out/file.mrcs", root)
		defer delete(p)
		_, se := save_resolve_path(p, root)
		testing.expect(t, strings.contains(se, "escapes"))
		werr3 := runtime_save_file(&rt, p, root)
		testing.expect(t, werr3 != "")
	}
	// Symlinked parent directory remaining inside the root is allowed.
	sub := fmt.aprintf("%s/sub", root)
	defer delete(sub)
	_ = os.make_directory_all(sub)
	link_in := fmt.aprintf("%s/link-in", root)
	defer delete(link_in)
	if os.symlink(sub, link_in) == nil {
		p := fmt.aprintf("%s/link-in/file.mrcs", root)
		defer delete(p)
		werr4 := runtime_save_file(&rt, p, root)
		testing.expect_value(t, werr4, "")
	}
	// Symlinked file pointing outside the root is rejected; a broken link is
	// rejected with a resolution error.
	out_file := fmt.aprintf("%s/target.mrcs", outside)
	defer delete(out_file)
	_ = os.write_entire_file(out_file, []u8{1, 2, 3})
	link_file := fmt.aprintf("%s/link-file.mrcs", root)
	defer delete(link_file)
	if os.symlink(out_file, link_file) == nil {
		_, rerr6 := save_resolve_path(link_file, root)
		testing.expect(t, strings.contains(rerr6, "escapes"))
		werr5 := runtime_save_file(&rt, link_file, root)
		testing.expect(t, werr5 != "")
	}
	broken := fmt.aprintf("%s/broken.mrcs", root)
	defer delete(broken)
	missing := fmt.aprintf("%s/missing.mrcs", outside)
	defer delete(missing)
	if os.symlink(missing, broken) == nil {
		_, rerr7 := save_resolve_path(broken, root)
		testing.expect(t, rerr7 != "")
	}
	// Control characters in paths are rejected.
	_, rerr8 := save_resolve_path("bad\nname.mrcs", root)
	testing.expect(t, rerr8 != "")
}

@(test)
m12_hidden_side_fog_isolation_across_save_load :: proc(t: ^testing.T) {
	rt, err := runtime_init_game("lib", "mercurius/tests/fixtures/m10_vis_matrix.g", 12345)
	testing.expect_value(t, err, "")
	before1, ok1 := runtime_side_projection_text(&rt, 1)
	before2, ok2 := runtime_side_projection_text(&rt, 2)
	testing.expect(t, ok1 && ok2)
	testing.expect(t, !strings.contains(before1, "uid=6 "))
	testing.expect(t, strings.contains(before1, "uid=2 "))
	testing.expect(t, strings.contains(before2, "uid=6 "))
	data := save_frame_w(&rt)
	rt2, lerr := save_frame_r(data)
	testing.expect_value(t, lerr, "")
	after1, aok1 := runtime_side_projection_text(&rt2, 1)
	after2, aok2 := runtime_side_projection_text(&rt2, 2)
	testing.expect(t, aok1 && aok2)
	testing.expect_value(t, after1, before1)
	testing.expect_value(t, after2, before2)
	testing.expect(t, !strings.contains(after1, "uid=6 "))
	delete(after1); delete(after2)
	delete(before1); delete(before2)
	delete(data)
	runtime_destroy(&rt2)
	runtime_destroy(&rt)
}

@(test)
m12_xcq_import_export_roundtrip_and_rejection :: proc(t: ^testing.T) {
	specs := [?]struct{game: string, module: string, ai: bool, turns: int}{
		{"", "duel", false, 1},
		{"", "fantasy", true, 2},
		{"mercurius/tests/fixtures/m10_weather_fog.g", "", false, 1},
	}
	for spec in specs {
		rt: Runtime
		err: string
		if len(spec.game) > 0 {
			rt, err = runtime_init_game_ai("lib", spec.game, 12345, spec.ai)
		} else {
			rt, err = runtime_init_ai("lib", spec.module, 12345, nil, spec.ai)
		}
		testing.expect_value(t, err, "")
		if err != "" { continue }
		for _i in 0 ..< spec.turns {
			m12_run_line(t, &rt, "(1 1 finall)")
			_ = runtime_run_turn(&rt)
		}
		text := xcq_export_text(&rt.st)
		st2, ierr := xcq_import_text(text)
		testing.expect_value(t, ierr, "")
		if ierr == "" {
			rt2 := Runtime{st = st2}
			d1 := runtime_dump_full(&rt)
			d2 := runtime_dump_full(&rt2)
			testing.expect_value(t, d2, d1)
			text2 := xcq_export_text(&rt2.st)
			testing.expect_value(t, text2, text)
			delete(text2)
			delete(d1)
			delete(d2)
			runtime_destroy(&rt2)
		}
		delete(text)
		runtime_destroy(&rt)
	}

	// Malformed historical input is rejected with a parse diagnostic.
	_, perr := xcq_import_text("(side 1 (name \"unterminated)")
	testing.expect(t, perr != "")
	st3, perr2 := xcq_import_text("(table no-such-table (x y 1))")
	// Unknown tables are ignored by the historical reader; import still
	// succeeds structurally.
	testing.expect_value(t, perr2, "")
	if perr2 == "" { init_state_destroy(&st3) }
}
