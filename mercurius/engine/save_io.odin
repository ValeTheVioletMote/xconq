package engine

import "core:fmt"
import "core:os"
import "core:strings"

// Runtime snapshot framing, checksum validation, atomic writes, and path
// containment for save files.

save_checksum :: proc(data: []u8) -> u64 {
	h: u64 = 14695981039346656037
	for b in data {
		h = (h ~ u64(b)) * 1099511628211
	}
	return h
}

save_frame_w :: proc(rt: ^Runtime) -> []u8 {
	state_payload := save_init_state_w(&rt.st)
	defer delete(state_payload)
	w := State_Writer{}
	magic := SAVE_MAGIC
	for i := 0; i < len(magic); i += 1 { w_u8(&w, magic[i]) }
	w_u32(&w, SAVE_FORMAT_VERSION)
	w_i64(&w, rt.cur_unit_priority)
	w_i64(&w, rt.highest_unit_priority)
	w_i64(&w, rt.lowest_unit_priority)
	w_bool(&w, rt.at_turn_start)
	w_u32(&w, u32(len(rt.side_cursor_pos)))
	for v in rt.side_cursor_pos { w_i64(&w, i64(v)) }
	w_u32(&w, u32(len(rt.side_cursor_id)))
	for v in rt.side_cursor_id { w_i32(&w, v) }
	w_u32(&w, u32(len(state_payload)))
	for b in state_payload { w_u8(&w, b) }
	sum := save_checksum(w.buf[:])
	w_i64(&w, transmute(i64)sum)
	return w.buf[:]
}

save_frame_r :: proc(data: []u8) -> (rt: Runtime, err: string) {
	magic := SAVE_MAGIC
	header_len := len(magic) + 4
	if len(data) > SAVE_MAX_FILE_BYTES { return rt, "save file exceeds size limit" }
	if len(data) < header_len + 8 { return rt, "truncated save header" }
	for i := 0; i < len(magic); i += 1 {
		if data[i] != magic[i] { return rt, "invalid save magic" }
	}
	trunc := data[:len(data) - 8]
	sum_stored := u64(0)
	for i := 0; i < 8; i += 1 {
		sum_stored |= u64(data[len(data) - 8 + i]) << uint(i * 8)
	}
	if save_checksum(trunc) != sum_stored {
		return rt, "save checksum mismatch"
	}
	// Decode metadata within the checksummed region.
	pos := len(magic)
	version: u32 = 0
	for i := 0; i < 4; i += 1 {
		version |= u32(data[pos]); pos += 1
	}
	if version != SAVE_FORMAT_VERSION {
		return rt, fmt.tprintf("unsupported save version %d", version)
	}
	read_i64 :: proc(d: []u8, pos: ^int) -> (i64, bool) {
		if pos^ + 8 > len(d) { return 0, false }
		u: u64 = 0
		for i := 0; i < 8; i += 1 {
			u |= u64(d[pos^ + i]) << uint(i * 8)
		}
		pos^ += 8
		return transmute(i64)u, true
	}
	read_i32 :: proc(d: []u8, pos: ^int) -> (i32, bool) {
		if pos^ + 4 > len(d) { return 0, false }
		u: u32 = 0
		for i := 0; i < 4; i += 1 {
			u |= u32(d[pos^ + i]) << uint(i * 8)
		}
		pos^ += 4
		return transmute(i32)u, true
	}
	read_u32 :: proc(d: []u8, pos: ^int) -> (u32, bool) {
		v, ok := read_i32(d, pos)
		return transmute(u32)v, ok
	}
	read_bool :: proc(d: []u8, pos: ^int) -> (bool, bool) {
		if pos^ >= len(d) { return false, false }
		v := d[pos^]
		pos^ += 1
		if v > 1 { return false, false }
		return v != 0, true
	}
	v, ok := read_i64(trunc, &pos)
	if !ok { return rt, "truncated save runtime cursor" }
	rt.cur_unit_priority = v
	v, ok = read_i64(trunc, &pos)
	if !ok { return rt, "truncated save runtime priority" }
	rt.highest_unit_priority = v
	v, ok = read_i64(trunc, &pos)
	if !ok { return rt, "truncated save runtime priority" }
	rt.lowest_unit_priority = v
	rt.at_turn_start, ok = read_bool(trunc, &pos)
	if !ok { return rt, "truncated save runtime flag" }
	n, nok := read_u32(trunc, &pos)
	if !nok || int(n) > SAVE_MAX_ELEMS || int(n) * 8 > len(trunc) - pos {
		return rt, "malformed save cursor positions"
	}
	rt.side_cursor_pos = make([dynamic]int, 0, int(n))
	for i := 0; i < int(n); i += 1 {
		iv, iok := read_i64(trunc, &pos)
		if !iok {
			delete(rt.side_cursor_pos)
			return rt, "truncated save cursor positions"
		}
		append(&rt.side_cursor_pos, int(iv))
	}
	n, nok = read_u32(trunc, &pos)
	if !nok || int(n) > SAVE_MAX_ELEMS || int(n) * 4 > len(trunc) - pos {
		delete(rt.side_cursor_pos)
		return rt, "malformed save cursor ids"
	}
	rt.side_cursor_id = make([dynamic]i32, 0, int(n))
	for i := 0; i < int(n); i += 1 {
		iv, iok := read_i32(trunc, &pos)
		if !iok {
			delete(rt.side_cursor_pos)
			delete(rt.side_cursor_id)
			return rt, "truncated save cursor ids"
		}
		append(&rt.side_cursor_id, iv)
	}
	plen, pok := read_u32(trunc, &pos)
	if !pok || int(plen) < 0 || pos + int(plen) != len(trunc) {
		delete(rt.side_cursor_pos)
		delete(rt.side_cursor_id)
		return rt, "save state length mismatch"
	}
	sd := Save_Decoder{d = Decoder{r = State_Reader{data = trunc[pos:], pos = 0}, ok = true}, depth = 0}
	st := save_init_state_r(&sd)
	if !sd.d.ok {
		delete(rt.side_cursor_pos)
		delete(rt.side_cursor_id)
		return rt, "malformed save state payload"
	}
	if sd.d.r.pos != len(sd.d.r.data) {
		init_state_destroy(&st)
		delete(rt.side_cursor_pos)
		delete(rt.side_cursor_id)
		return rt, "trailing bytes in save state payload"
	}
	rt.st = st
	return rt, ""
}

runtime_save_bytes :: proc(rt: ^Runtime) -> []u8 {
	return save_frame_w(rt)
}

runtime_load_bytes :: proc(data: []u8) -> (Runtime, string) {
	return save_frame_r(data)
}

save_raw_contains_parent_component :: proc(path: string) -> bool {
	i := 0
	for i < len(path) {
		j := i
		for j < len(path) && !os.is_path_separator(path[j]) {
			j += 1
		}
		if j - i == 2 && path[i] == '.' && path[i + 1] == '.' {
			return true
		}
		if j >= len(path) { break }
		i = j + 1
	}
	return false
}

save_path_within :: proc(root, candidate: string) -> bool {
	if root == "/" { return len(candidate) > 0 && candidate[0] == '/' }
	if candidate == root { return true }
	if !strings.has_prefix(candidate, root) { return false }
	if len(candidate) <= len(root) { return false }
	return os.is_path_separator(candidate[len(root)])
}

save_canonicalize_existing_prefix :: proc(abs_clean: string) -> (string, string) {
	suffix := make([dynamic]string)
	defer {
		for s in suffix { delete(s) }
		delete(suffix)
	}
	cur := strings.clone(abs_clean)
	defer delete(cur)
	for {
		fi, lerr := os.lstat(cur, context.allocator)
		if lerr == nil {
			os.file_info_delete(fi, context.allocator)
			resolved, gerr := os.get_absolute_path(cur, context.allocator)
			if gerr != nil {
				return "", "cannot resolve save path"
			}
			result := resolved
			for i := len(suffix) - 1; i >= 0; i -= 1 {
				joined, jerr := os.join_path({result, suffix[i]}, context.allocator)
				delete(result)
				if jerr != nil {
					return "", "cannot normalize save path"
				}
				result = joined
			}
			return result, ""
		}
		if lerr != .Not_Exist {
			return "", "cannot inspect save path"
		}
		parent, base := os.split_path(cur)
		if len(base) == 0 || parent == cur {
			return strings.clone(abs_clean), ""
		}
		append(&suffix, strings.clone(base))
		next := strings.clone(parent)
		delete(cur)
		cur = next
	}
}

save_resolve_path :: proc(path, root: string) -> (string, string) {
	if len(path) == 0 { return "", "save path is empty" }
	if len(path) > 4096 { return "", "save path too long" }
	for i := 0; i < len(path); i += 1 {
		if path[i] == 0 || path[i] == '\n' || path[i] == '\r' {
			return "", "save path contains control character"
		}
	}
	cwd, werr := os.get_working_directory(context.allocator)
	if werr != nil { return "", "cannot determine working directory" }
	defer delete(cwd)
	abs_in: string = path
	abs_owned := false
	if !os.is_absolute_path(path) {
		abs_in, _ = os.join_path({cwd, path}, context.allocator)
		abs_owned = true
	}
	cleaned, cerr := os.clean_path(abs_in, context.allocator)
	if abs_owned { delete(abs_in) }
	if cerr != nil { return "", "cannot normalize save path" }
	if len(root) == 0 {
		if save_raw_contains_parent_component(path) {
			delete(cleaned)
			return "", "save path must not contain '..' components"
		}
		canonical, cerr2 := save_canonicalize_existing_prefix(cleaned)
		delete(cleaned)
		if cerr2 != "" { return "", cerr2 }
		return canonical, ""
	}
	root_abs: string
	root_owned := false
	if os.is_absolute_path(root) {
		root_abs = root
	} else {
		root_abs, _ = os.join_path({cwd, root}, context.allocator)
		root_owned = true
	}
	root_clean, rcerr := os.clean_path(root_abs, context.allocator)
	if root_owned { delete(root_abs) }
	if rcerr != nil {
		delete(cleaned)
		return "", "cannot normalize save root"
	}
	root_canon, rce := save_canonicalize_existing_prefix(root_clean)
	if rce != "" {
		delete(root_clean)
		delete(cleaned)
		return "", rce
	}
	delete(root_clean)
	cand_canon, cce := save_canonicalize_existing_prefix(cleaned)
	if cce != "" {
		delete(root_canon)
		delete(cleaned)
		return "", cce
	}
	delete(cleaned)
	if !save_path_within(root_canon, cand_canon) {
		delete(root_canon)
		delete(cand_canon)
		return "", "save path escapes save root"
	}
	delete(root_canon)
	return cand_canon, ""
}

save_write_atomic :: proc(resolved_path: string, data: []u8) -> string {
	parent := os.dir(resolved_path)
	if len(parent) > 0 && parent != "." {
		merr := os.make_directory_all(parent)
		if merr != nil && merr != .Exist {
			return fmt.tprintf("cannot create save directory: %s", os.error_string(merr))
		}
	}
	tmp := fmt.aprintf("%s.tmp.%d", resolved_path, os.get_pid())
	defer delete(tmp)
	// Ensure stale temp files do not break exclusive creates.
	_ = os.remove(tmp)
	f, oerr := os.create(tmp)
	if oerr != nil {
		return fmt.tprintf("cannot create save temp file: %s", os.error_string(oerr))
	}
	off := 0
	for off < len(data) {
		n, werr := os.write(f, data[off:])
		if werr != nil {
			_ = os.close(f)
			_ = os.remove(tmp)
			return fmt.tprintf("cannot write save: %s", os.error_string(werr))
		}
		if n <= 0 {
			_ = os.close(f)
			_ = os.remove(tmp)
			return "cannot write save: short write"
		}
		off += n
	}
	if serr := os.sync(f); serr != nil {
		_ = os.close(f)
		_ = os.remove(tmp)
		return fmt.tprintf("cannot sync save: %s", os.error_string(serr))
	}
	if cerr := os.close(f); cerr != nil {
		_ = os.remove(tmp)
		return fmt.tprintf("cannot close save: %s", os.error_string(cerr))
	}
	if rerr := os.rename(tmp, resolved_path); rerr != nil {
		_ = os.remove(tmp)
		return fmt.tprintf("cannot install save atomically: %s", os.error_string(rerr))
	}
	return ""
}

runtime_save_file :: proc(rt: ^Runtime, path, root: string) -> string {
	resolved, perr := save_resolve_path(path, root)
	if perr != "" { return perr }
	// resolved is owned
	data := save_frame_w(rt)
	err := save_write_atomic(resolved, data)
	delete(data)
	delete(resolved)
	return err
}

runtime_load_file :: proc(path, root: string) -> (rt: Runtime, err: string) {
	resolved, perr := save_resolve_path(path, root)
	if perr != "" { return rt, perr }
	data, rerr := os.read_entire_file(resolved, context.allocator)
	delete(resolved)
	if rerr != nil {
		return rt, fmt.tprintf("cannot read save: %s", os.error_string(rerr))
	}
	defer delete(data)
	return save_frame_r(data)
}
