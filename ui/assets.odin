package ui

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// Historical IMF/GIF asset library for the native map renderer. Bounded,
// deterministic caches keep weak machines responsive; malformed assets are
// rejected without affecting other families.

ASSET_DEFAULT_CACHE_IMAGES :: 256
ASSET_DEFAULT_CACHE_BYTES  :: 32 * 1024 * 1024
ASSET_GIF_CACHE_BYTES      :: 24 * 1024 * 1024

IMF_Def_Kind :: enum u8 { Embedded, File_Ref }

IMF_Def :: struct {
	name:            string, // owned
	width:           int,
	height:          int,
	kind:            IMF_Def_Kind,
	img:             Image, // valid when Embedded
	file:            string, // owned, valid when File_Ref
	x, y:            int,
	embed_name:      string, // owned, optional embedded emblem name
	has_embed_at:    bool,
	embed_x:         int,
	embed_y:         int,
	has_embed_size:  bool,
	embed_w:         int,
	embed_h:         int,
	is_tile:         bool,
	is_terrain:      bool,
	is_border:       bool,
	is_connection:   bool,
	is_transition:   bool,
}

imf_def_destroy :: proc(d: ^IMF_Def) {
	delete(d.name)
	if d.kind == .Embedded { image_destroy(&d.img) }
	delete(d.file)
	delete(d.embed_name)
	d^ = {}
}

Loaded_IMF :: struct {
	file: string, // owned
	defs: [dynamic]IMF_Def,
}

loaded_imf_destroy :: proc(l: ^Loaded_IMF) {
	delete(l.file)
	for i := 0; i < len(l.defs); i += 1 { imf_def_destroy(&l.defs[i]) }
	delete(l.defs)
	l^ = {}
}

IMF_Index_Row :: struct {
	name: string, // owned
	file: string, // owned
}

Asset_Library :: struct {
	lib_root:      string, // owned
	images_root:   string, // owned
	index:         [dynamic]IMF_Index_Row,
	colors:        map[string][3]u8,
	color_keys:    [dynamic]string,
	files:         [dynamic]Loaded_IMF,
	inline_defs:   [dynamic]IMF_Def,
	inline_loaded: bool,
	cache:         [dynamic]Image_Cache_Entry,
	cache_index:   map[string]int,
	cache_tick:    u64,
	cache_bytes:   int,
	cache_limit:   int,
	cache_bytes_limit: int,
	gif_cache:     [dynamic]GIF_Cache_Entry,
	gif_tick:      u64,
	gif_bytes:     int,
	gif_bytes_limit: int,
}

Image_Cache_Entry :: struct {
	name:           string, // owned
	img:            Image,
	tick:           u64,
	bytes:          int,
	alive:          bool,
	embed_name:     string, // owned
	has_embed_at:   bool,
	embed_x:        int,
	embed_y:        int,
	has_embed_size: bool,
	embed_w:        int,
	embed_h:        int,
}

GIF_Cache_Entry :: struct {
	path:  string, // owned
	img:   Image,
	tick:  u64,
	bytes: int,
	alive: bool,
}

asset_expected_pixels_limit :: 16 * 1024 * 1024

asset_safe_relative :: proc(p: string) -> string {
	if len(p) == 0 || len(p) > 254 { return "" }
	if p[0] == '/' || p[0] == '\\' { return "" }
	if len(p) >= 2 && p[1] == ':' { return "" }
	parts := strings.split(p, "/", context.temp_allocator)
	for part in parts {
		if len(part) == 0 || part == "." || part == ".." { return "" }
	}
	// Reject backslash components as well for portability.
	for i := 0; i < len(p); i += 1 {
		if p[i] == '\\' { return "" }
	}
	return p
}

asset_parent_dir :: proc(p: string) -> string {
	for i := len(p) - 1; i >= 0; i -= 1 {
		if p[i] == '/' || p[i] == '\\' {
			if i == 0 { return "/" }
			return p[:i]
		}
	}
	return "."
}

asset_library_destroy :: proc(a: ^Asset_Library) {
	for i := 0; i < len(a.index); i += 1 {
		delete(a.index[i].name)
		delete(a.index[i].file)
	}
	delete(a.index)
	for i := 0; i < len(a.color_keys); i += 1 { delete(a.color_keys[i]) }
	delete(a.color_keys)
	delete(a.colors)
	for i := 0; i < len(a.files); i += 1 { loaded_imf_destroy(&a.files[i]) }
	delete(a.files)
	for i := 0; i < len(a.inline_defs); i += 1 { imf_def_destroy(&a.inline_defs[i]) }
	delete(a.inline_defs)
	for i := 0; i < len(a.cache); i += 1 {
		if a.cache[i].alive { image_destroy(&a.cache[i].img) }
		delete(a.cache[i].name)
		delete(a.cache[i].embed_name)
	}
	delete(a.cache)
	delete(a.cache_index)
	for i := 0; i < len(a.gif_cache); i += 1 {
		if a.gif_cache[i].alive { image_destroy(&a.gif_cache[i].img) }
		delete(a.gif_cache[i].path)
	}
	delete(a.gif_cache)
	delete(a.lib_root)
	delete(a.images_root)
	a^ = {}
}

assets_set_cache_limits :: proc(a: ^Asset_Library, max_images, max_bytes: int) {
	a.cache_limit = max(1, max_images)
	a.cache_bytes_limit = max(1, max_bytes)
	// Evict immediately if limits shrank.
	for {
		if len(a.cache) == 0 { break }
		// Only count live entries.
		live := 0
		for &e in a.cache { if e.alive { live += 1 } }
		if live <= a.cache_limit && a.cache_bytes <= a.cache_bytes_limit { break }
		asset_cache_evict_one(a)
	}
}

asset_release_map_key :: proc(a: ^Asset_Library, name: string) {
	// String map keys are owned by cache entries; remove lookup before entry free.
	if _, ok := a.cache_index[name]; ok {
		delete_key(&a.cache_index, name)
	}
}

asset_cache_evict_one :: proc(a: ^Asset_Library) {
	best := -1
	best_tick: u64 = max(u64)
	for &e, i in a.cache {
		if !e.alive { continue }
		if e.tick < best_tick { best_tick = e.tick; best = i }
	}
	if best < 0 { return }
	e := &a.cache[best]
	asset_release_map_key(a, e.name)
	a.cache_bytes -= e.bytes
	image_destroy(&e.img)
	delete(e.name)
	delete(e.embed_name)
	e.name = ""
	e.embed_name = ""
	e.bytes = 0
	e.alive = false
}

asset_gif_evict_one :: proc(a: ^Asset_Library) {
	best := -1
	best_tick: u64 = max(u64)
	for &e, i in a.gif_cache {
		if !e.alive { continue }
		if e.tick < best_tick { best_tick = e.tick; best = i }
	}
	if best < 0 { return }
	e := &a.gif_cache[best]
	a.gif_bytes -= e.bytes
	image_destroy(&e.img)
	delete(e.path)
	e.path = ""
	e.bytes = 0
	e.alive = false
}

asset_load_gif_source :: proc(a: ^Asset_Library, file_name: string) -> (^Image, string) {
	if len(file_name) == 0 { return nil, "empty GIF path" }
	path := fmt.tprintf("%s/%s", a.images_root, file_name)
	for &e, i in a.gif_cache {
		if e.alive && e.path == path {
			a.gif_tick += 1
			e.tick = a.gif_tick
			return &a.gif_cache[i].img, ""
		}
	}
	img, gerr := gif_decode_file(path)
	if gerr != "" { return nil, gerr }
	bytes := len(img.pixels)
	if bytes > ASSET_GIF_CACHE_BYTES {
		// Too large to cache; return a heap image only if tracked. Simpler:
		// still place in cache and let a later eviction handle it.
	}
	for {
		if len(a.gif_cache) == 0 { break }
		live := 0
		for &e in a.gif_cache { if e.alive { live += 1 } }
		if a.gif_bytes + bytes <= ASSET_GIF_CACHE_BYTES && live < 32 { break }
		old_count := len(a.gif_cache)
		asset_gif_evict_one(a)
		if len(a.gif_cache) == old_count && a.gif_bytes == 0 { break }
	}
	slot := -1
	for &e, i in a.gif_cache {
		if !e.alive { slot = i; break }
	}
	a.gif_tick += 1
	if slot < 0 {
		append(&a.gif_cache, GIF_Cache_Entry{
			path = strings.clone(path), img = img, tick = a.gif_tick,
			bytes = bytes, alive = true,
		})
		if len(a.gif_cache) > 0 { slot = len(a.gif_cache) - 1 }
	} else {
		a.gif_cache[slot] = GIF_Cache_Entry{
			path = strings.clone(path), img = img, tick = a.gif_tick,
			bytes = bytes, alive = true,
		}
	}
	a.gif_bytes += bytes
	return &a.gif_cache[slot].img, ""
}

imf_parse_hex_digit :: proc(c: u8) -> (int, bool) {
	switch c {
	case '0'..='9': return int(c - '0'), true
	case 'a'..='f': return int(c - 'a') + 10, true
	case 'A'..='F': return int(c - 'A') + 10, true
	}
	return 0, false
}

imf_rgb_from_vals :: proc(vals: []i64) -> ([3]u8, bool) {
	if len(vals) < 3 { return {}, false }
	conv :: proc(v: i64) -> u8 {
		x := clamp(v, 0, 65535)
		return u8(u32(x) >> 8)
	}
	return [3]u8{conv(vals[0]), conv(vals[1]), conv(vals[2])}, true
}

imf_split_rows :: proc(strings_list: []string) -> [dynamic]string {
	rows := make([dynamic]string)
	for s in strings_list {
		start := 0
		for i := 0; i <= len(s); i += 1 {
			if i == len(s) || s[i] == '/' {
				if i > start { append(&rows, s[start:i]) }
				start = i + 1
			}
		}
	}
	return rows
}

imf_decode_color_rows :: proc(width, height, pixel_size: int, strings_list: []string, palette: ^map[u32][3]u8) -> (Image, string) {
	rows := imf_split_rows(strings_list)
	defer delete(rows)
	px := make([]u8, width * height * 4)
	for y := 0; y < height && y < len(rows); y += 1 {
		row := rows[y]
		for x := 0; x < width; x += 1 {
			idx: int
			switch pixel_size {
			case 4:
				if x >= len(row) { idx = 0 } else {
					v, ok := imf_parse_hex_digit(row[x]); if !ok { delete(px); return {}, "bad IMF hex digit" }
					idx = v
				}
			case 2, 1:
				if x / 4 >= len(row) { idx = 0 } else {
					v, ok := imf_parse_hex_digit(row[x / 4]); if !ok { delete(px); return {}, "bad IMF hex digit" }
					idx = (v >> uint(3 - (x % 4))) & 0xf
				}
			case 8:
				if x * 2 + 1 >= len(row) { idx = 0 } else {
					a, ok1 := imf_parse_hex_digit(row[x * 2])
					b, ok2 := imf_parse_hex_digit(row[x * 2 + 1])
					if !ok1 || !ok2 { delete(px); return {}, "bad IMF hex digit" }
					idx = a * 16 + b
				}
			case:
				idx = 0
			}
			if rgb, ok := palette[u32(idx)]; ok {
				off := (y * width + x) * 4
				px[off + 0] = rgb[0]
				px[off + 1] = rgb[1]
				px[off + 2] = rgb[2]
				px[off + 3] = 255
			}
		}
	}
	return Image{width = width, height = height, pixels = px}, ""
}

imf_decode_mask_rows :: proc(width, height: int, strings_list: []string) -> ([]bool, string) {
	rows := imf_split_rows(strings_list)
	defer delete(rows)
	out := make([]bool, width * height)
	for y := 0; y < height && y < len(rows); y += 1 {
		row := rows[y]
		for x := 0; x < width; x += 1 {
			if x / 4 >= len(row) { continue }
			v, ok := imf_parse_hex_digit(row[x / 4])
			if !ok { delete(out); return nil, "bad IMF mask hex digit" }
			bit := (v >> uint(3 - (x % 4))) & 1
			out[y * width + x] = bit != 0
		}
	}
	return out, ""
}

imf_expr_all_numbers :: proc(items: []gdl.Expr) -> bool {
	for e in items {
		if _, ok := gdl.expr_number(e); !ok { return false }
	}
	return true
}

imf_parse_def :: proc(name: string, spec: []gdl.Expr, colors: ^map[string][3]u8) -> (IMF_Def, string) {
	d := IMF_Def{name = strings.clone(name)}
	if len(spec) == 0 { imf_def_destroy(&d); return {}, "IMF missing dimensions" }
	dims, dok := gdl.expr_list(spec[0])
	if !dok || len(dims) < 2 { imf_def_destroy(&d); return {}, "IMF missing dimensions" }
	w64, wok := gdl.expr_number(dims[0])
	h64, hok := gdl.expr_number(dims[1])
	if !wok || !hok || w64 <= 0 || h64 <= 0 || w64 > 16384 || h64 > 16384 ||
	   i64(w64) * i64(h64) > asset_expected_pixels_limit {
		imf_def_destroy(&d); return {}, "invalid IMF dimensions"
	}
	d.width = int(w64); d.height = int(h64)
	for di := 2; di < len(dims); di += 1 {
		if tag, tok := gdl.expr_symbol_or_string(dims[di]); tok {
			switch tag {
			case "tile": d.is_tile = true
			case "terrain": d.is_terrain = true
			case "border": d.is_border = true
			case "connection": d.is_connection = true
			case "transition": d.is_transition = true
			}
		}
	}
	// Flat colour form ((1 1) r g b).
	if len(spec) >= 4 && imf_expr_all_numbers(spec[1:]) {
		vals := make([dynamic]i64)
		defer delete(vals)
		for e in spec[1:] { v, _ := gdl.expr_number(e); append(&vals, v) }
		if rgb, ok := imf_rgb_from_vals(vals[:]); ok {
			img, ierr := image_create(d.width, d.height, rgb[0], rgb[1], rgb[2], 255)
			if ierr != "" { imf_def_destroy(&d); return {}, ierr }
			d.kind = .Embedded; d.img = img
			return d, ""
		}
	}
	color_img: Image
	has_color := false
	mask_vals: []bool
	has_mask := false
	mono_vals: []bool
	has_mono := false
	file_name := ""
	file_x, file_y := 0, 0
	has_file := false
	// Cleanup intermediate allocations on error.
	fail := proc(d: ^IMF_Def, color_img: ^Image, has_color: bool, mask_vals: []bool, mono_vals: []bool, msg: string) -> (IMF_Def, string) {
		if has_color { image_destroy(color_img) }
		delete(mask_vals)
		delete(mono_vals)
		delete(d.file)
		imf_def_destroy(d)
		return {}, msg
	}
	for ai := 1; ai < len(spec); ai += 1 {
		attr, aok := gdl.expr_list(spec[ai])
		if !aok || len(attr) == 0 { continue }
		key, kok := gdl.expr_symbol(attr[0])
		if !kok { continue }
		switch key {
		case "color":
			pixel_size := 1
			palette := make(map[u32][3]u8)
			defer delete(palette)
			srows := make([dynamic]string)
			defer delete(srows)
			for ii := 1; ii < len(attr); ii += 1 {
				if sub, sok := gdl.expr_list(attr[ii]); sok && len(sub) > 0 {
					skey, _ := gdl.expr_symbol(sub[0])
					if skey == "pixel-size" && len(sub) > 1 {
						if n, nok := gdl.expr_number(sub[1]); nok { pixel_size = int(n) }
					} else if skey == "palette" {
						for pi := 1; pi < len(sub); pi += 1 {
							pl, pok := gdl.expr_list(sub[pi])
							if !pok || len(pl) < 2 { continue }
							idx64, iok := gdl.expr_number(pl[0])
							if !iok { continue }
							nums := make([dynamic]i64)
							defer delete(nums)
							for vi := 1; vi < len(pl); vi += 1 {
								if n, nok := gdl.expr_number(pl[vi]); nok { append(&nums, n) }
							}
							if rgb, rok := imf_rgb_from_vals(nums[:]); rok {
								palette[u32(idx64)] = rgb
							} else if len(pl) > 1 {
								if cname, cok := gdl.expr_symbol_or_string(pl[1]); cok {
									if rgb2, ok2 := colors[cname]; ok2 { palette[u32(idx64)] = rgb2 }
								}
							}
						}
					}
				} else if s, sok := gdl.expr_string(attr[ii]); sok {
					append(&srows, s)
				}
			}
			img, cerr := imf_decode_color_rows(d.width, d.height, pixel_size, srows[:], &palette)
			if cerr != "" { return fail(&d, &color_img, has_color, mask_vals, mono_vals, cerr) }
			if has_color { image_destroy(&color_img) }
			color_img = img; has_color = true
		case "file":
			if len(attr) >= 2 {
				fn, fok := gdl.expr_string(attr[1])
				if !fok || asset_safe_relative(fn) == "" {
					return fail(&d, &color_img, has_color, mask_vals, mono_vals, "bad IMF file reference")
				}
				idx := 2
				std_layout := false
				if idx < len(attr) {
					if tag, tok := gdl.expr_symbol_or_string(attr[idx]); tok && tag == "std" {
						std_layout = true; idx += 1
					}
				}
				x := 0; y := 0
				if idx < len(attr) {
					if n, ok := gdl.expr_number(attr[idx]); ok { x = int(n) }
				}
				if idx + 1 < len(attr) {
					if n, ok := gdl.expr_number(attr[idx + 1]); ok { y = int(n) }
				}
				if x < 0 { x = 0 }
				if y < 0 { y = 0 }
				if std_layout {
					x = x * (d.width + 2) + 2
					y = y * (d.height + 2) + 2
				}
				if len(file_name) > 0 { delete(file_name) }
				file_name = strings.clone(fn)
				file_x = x; file_y = y; has_file = true
			}
		case "embed":
			if len(attr) >= 2 {
				if en, eok := gdl.expr_symbol_or_string(attr[1]); eok {
					if len(d.embed_name) > 0 { delete(d.embed_name) }
					d.embed_name = strings.clone(en)
				}
			}
		case "embed-at":
			if len(attr) >= 3 {
				ex, exok := gdl.expr_number(attr[1])
				ey, eyok := gdl.expr_number(attr[2])
				if exok && eyok && ex >= 0 && ey >= 0 {
					d.has_embed_at = true
					d.embed_x = int(ex)
					d.embed_y = int(ey)
				}
			}
		case "embed-size":
			if len(attr) >= 3 {
				ew, ewok := gdl.expr_number(attr[1])
				eh, ehok := gdl.expr_number(attr[2])
				if ewok && ehok && ew > 0 && eh > 0 {
					d.has_embed_size = true
					d.embed_w = int(ew)
					d.embed_h = int(eh)
				}
			}
		case "mask", "mono":
			srows := make([dynamic]string)
			defer delete(srows)
			for ii := 1; ii < len(attr); ii += 1 {
				if s, sok := gdl.expr_string(attr[ii]); sok { append(&srows, s) }
			}
			vals, merr := imf_decode_mask_rows(d.width, d.height, srows[:])
			if merr != "" { return fail(&d, &color_img, has_color, mask_vals, mono_vals, merr) }
			if key == "mask" {
				delete(mask_vals); mask_vals = vals; has_mask = true
			} else {
				delete(mono_vals); mono_vals = vals; has_mono = true
			}
		}
	}
	if has_file {
		if has_color { image_destroy(&color_img) }
		delete(mask_vals); delete(mono_vals)
		d.kind = .File_Ref
		d.file = file_name
		d.x = file_x; d.y = file_y
		return d, ""
	}
	delete(file_name)
	if has_color {
		if has_mask || has_mono {
			m := mask_vals if has_mask else mono_vals
			for i := 0; i < len(m) && i * 4 + 3 < len(color_img.pixels); i += 1 {
				if !m[i] { color_img.pixels[i * 4 + 3] = 0 }
			}
		}
		delete(mask_vals); delete(mono_vals)
		d.kind = .Embedded; d.img = color_img
		return d, ""
	}
	if has_mask || has_mono {
		m := mask_vals if has_mask else mono_vals
		img, ierr := image_create(d.width, d.height, 0, 0, 0, 0)
		if ierr != "" { delete(mask_vals); delete(mono_vals); imf_def_destroy(&d); return {}, ierr }
		for i := 0; i < len(m) && i * 4 + 3 < len(img.pixels); i += 1 {
			if m[i] { img.pixels[i * 4 + 3] = 255 }
		}
		delete(mask_vals); delete(mono_vals)
		d.kind = .Embedded; d.img = img
		return d, ""
	}
	img, ierr := image_create(d.width, d.height, 0, 0, 0, 0)
	if ierr != "" { imf_def_destroy(&d); return {}, ierr }
	d.kind = .Embedded; d.img = img
	return d, ""
}

asset_load_imf_file :: proc(a: ^Asset_Library, file_name: string) -> (int, string) {
	for &lf, i in a.files {
		if lf.file == file_name { return i, "" }
	}
	if asset_safe_relative(file_name) == "" { return -1, "bad IMF file path" }
	path := fmt.tprintf("%s/%s", a.lib_root, file_name)
	parsed := gdl.parse_file(path)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		d := parsed.diagnostics[0]
		return -1, fmt.tprintf("%s:%d:%d: %s", d.source, d.span.line, d.span.col, d.message)
	}
	loaded := Loaded_IMF{file = strings.clone(file_name), defs = make([dynamic]IMF_Def)}
	for e in parsed.exprs {
		items, ok := gdl.expr_list(e)
		if !ok || len(items) < 3 { continue }
		head, hok := gdl.expr_symbol(items[0])
		if !hok || head != "imf" { continue }
		name, nok := gdl.expr_string(items[1])
		if !nok { continue }
		spec, sok := gdl.expr_list(items[2])
		if !sok { continue }
		def, derr := imf_parse_def(name, spec, &a.colors)
		if derr != "" {
			// Skip malformed family entries; keep other families usable.
			continue
		}
		append(&loaded.defs, def)
	}
	idx := len(a.files)
	append(&a.files, loaded)
	return idx, ""
}

asset_parse_colors :: proc(a: ^Asset_Library) {
	path := fmt.tprintf("%s/colors.imf", a.lib_root)
	if !os.exists(path) { return }
	parsed := gdl.parse_file(path)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 { return }
	for e in parsed.exprs {
		items, ok := gdl.expr_list(e)
		if !ok || len(items) < 3 { continue }
		head, hok := gdl.expr_symbol(items[0]); if !hok || head != "imf" { continue }
		name, nok := gdl.expr_string(items[1]); if !nok { continue }
		spec, sok := gdl.expr_list(items[2]); if !sok || len(spec) < 4 { continue }
		if !imf_expr_all_numbers(spec[1:]) { continue }
		nums := make([dynamic]i64)
		defer delete(nums)
		for x in spec[1:] { n, _ := gdl.expr_number(x); append(&nums, n) }
		if rgb, rok := imf_rgb_from_vals(nums[:]); rok {
			key := strings.clone(name)
			a.colors[key] = rgb
			append(&a.color_keys, key)
		}
	}
}

assets_open :: proc(lib_root: string) -> (a: Asset_Library, err: string) {
	a.lib_root = strings.clone(lib_root)
	parent := asset_parent_dir(lib_root)
	if parent == "." || parent == "/" || parent == "" {
		a.images_root = strings.clone("images")
	} else {
		a.images_root = fmt.aprintf("%s/images", parent)
	}
	a.cache_limit = ASSET_DEFAULT_CACHE_IMAGES
	a.cache_bytes_limit = ASSET_DEFAULT_CACHE_BYTES
	a.gif_bytes_limit = ASSET_GIF_CACHE_BYTES
	a.cache_index = make(map[string]int)
	// Load colors palette first so named palette entries resolve.
	asset_parse_colors(&a)
	idx_path := fmt.tprintf("%s/imf.dir", lib_root)
	data, rerr := os.read_entire_file(idx_path, context.allocator)
	if rerr != nil {
		asset_library_destroy(&a)
		return a, "cannot read imf.dir"
	}
	defer delete(data)
	text := string(data)
	it := text
	for line_raw in strings.split_lines_iterator(&it) {
		line := strings.trim_space(line_raw)
		if len(line) == 0 || strings.has_prefix(line, "ImageFamilyName") { continue }
		// Split by ASCII whitespace.
		fields := make([dynamic]string)
		defer delete(fields)
		start := -1
		for i := 0; i <= len(line); i += 1 {
			ws := i == len(line) || line[i] == ' ' || line[i] == '\t' || line[i] == '\r'
			if ws {
				if start >= 0 {
					append(&fields, line[start:i]); start = -1
				}
			} else if start < 0 { start = i }
		}
		if len(fields) < 2 { continue }
		name := fields[0]
		file := fields[1]
		if name == "." || file == "." { continue }
		if asset_safe_relative(file) == "" { continue }
		append(&a.index, IMF_Index_Row{name = strings.clone(name), file = strings.clone(file)})
	}
	return a, ""
}

asset_find_index :: proc(a: ^Asset_Library, name: string) -> (int, bool) {
	for &row, i in a.index {
		if row.name == name { return i, true }
	}
	return -1, false
}

asset_gif_transparent_colors :: proc(src: ^Image) -> [dynamic][3]u8 {
	out := make([dynamic][3]u8)
	if src == nil { return out }
	r0, g0, b0, a0, ok := image_pixel(src, 0, 0)
	if !ok || a0 == 0 { return out }
	first := [3]u8{r0, g0, b0}
	append(&out, first)
	for i := 1; i < 12; i += 1 {
		x := i * 2
		if x >= src.width { break }
		r, g, b, a, oki := image_pixel(src, x, 0)
		if !oki || a == 0 { continue }
		rgb := [3]u8{r, g, b}
		if rgb == first { break }
		dup := false
		for c in out { if c == rgb { dup = true; break } }
		if !dup { append(&out, rgb) }
	}
	return out
}

assets_collect_inline_imfs :: proc(a: ^Asset_Library, e: gdl.Expr) {
	items, ok := gdl.expr_list(e)
	if !ok || len(items) == 0 { return }
	if head, hok := gdl.expr_symbol(items[0]); hok && head == "imf" && len(items) >= 3 {
		if name, nok := gdl.expr_string(items[1]); nok {
			if spec, sok := gdl.expr_list(items[2]); sok {
				def, derr := imf_parse_def(name, spec, &a.colors)
				if derr == "" { append(&a.inline_defs, def) }
			}
		}
		return
	}
	for it in items { assets_collect_inline_imfs(a, it) }
}

// Inline `(imf ...)` forms embedded in GDL modules are part of the historical
// asset namespace (for example stdunit's ko-town/ko-city and terrain/unit
// definitions). Scan deterministically on first unresolved lookup.
assets_ensure_inline_loaded :: proc(a: ^Asset_Library) {
	if a.inline_loaded { return }
	a.inline_loaded = true
	infos, err := os.read_all_directory_by_path(a.lib_root, context.allocator)
	if err != nil { return }
	defer os.file_info_slice_delete(infos, context.allocator)
	names := make([dynamic]string)
	defer delete(names)
	for fi in infos {
		if fi.type != .Regular { continue }
		_, ext := os.split_filename(fi.name)
		if ext != "g" { continue }
		append(&names, fi.name)
	}
	// Deterministic insertion sort of file names.
	for i := 1; i < len(names); i += 1 {
		j := i
		for j > 0 && names[j] < names[j - 1] {
			names[j], names[j - 1] = names[j - 1], names[j]
			j -= 1
		}
	}
	for name in names {
		path := fmt.tprintf("%s/%s", a.lib_root, name)
		data, rerr := os.read_entire_file(path, context.allocator)
		if rerr != nil { continue }
		has_imf := strings.contains(string(data), "(imf")
		delete(data)
		if !has_imf { continue }
		parsed := gdl.parse_file(path)
		for e in parsed.exprs {
			assets_collect_inline_imfs(a, e)
		}
		gdl.parsed_source_destroy(&parsed)
	}
}

asset_size_match_score :: proc(wa_in, ha_in, wb_in, hb_in: int) -> i64 {
	wa := max(wa_in, 1)
	ha := max(ha_in, 1)
	wb := max(wb_in, 1)
	hb := max(hb_in, 1)
	return i64((wa * 100) / wb + (wb * 100) / wa +
		(ha * 100) / hb + (hb * 100) / ha - 400)
}

asset_pick_def_index :: proc(defs: []IMF_Def, name: string) -> (int, bool) {
	best := -1
	best_score: i64 = -1
	for &d, di in defs {
		if d.name != name { continue }
		score := i64(d.width) * i64(d.height)
		if d.width == d.height { score += 10_000_000 }
		if score > best_score { best_score = score; best = di }
	}
	return best, best >= 0
}

// Historical best_image selection: prefer a non-tile image whose dimensions
// best match the requested draw box, using the original aspect/orientation and
// size_score rules instead of blindly downscaling the largest asset.
asset_pick_def_index_fit :: proc(defs: []IMF_Def, name: string, w, h: int) -> (int, bool) {
	best := -1
	best_score: i64 = 1 << 60
	best_tile := -1
	tile_score: i64 = 1 << 60
	for &d, di in defs {
		if d.name != name { continue }
		terrain_like := d.is_terrain || d.is_border || d.is_connection || d.is_transition
		if terrain_like {
			if d.width > d.height && w <= h { continue }
			if d.width <= d.height && w > h { continue }
		}
		score := asset_size_match_score(w, h, d.width, d.height)
		if d.is_tile {
			if best_tile < 0 || score < tile_score {
				best_tile = di
				tile_score = score
			}
		} else if best < 0 || score < best_score {
			best = di
			best_score = score
		}
	}
	if best >= 0 { return best, true }
	if best_tile >= 0 { return best_tile, true }
	return -1, false
}

Asset_Image_Meta :: struct {
	embed_name:     string, // borrowed from cache entry
	has_embed_at:   bool,
	embed_x:        int,
	embed_y:        int,
	has_embed_size: bool,
	embed_w:        int,
	embed_h:        int,
}

asset_def_image :: proc(a: ^Asset_Library, def: ^IMF_Def) -> (img: Image, meta: Asset_Image_Meta, err: string) {
	if def.kind == .Embedded {
		cp, ierr := image_crop(&def.img, 0, 0, def.width, def.height)
		if ierr != "" { return {}, {}, ierr }
		img = cp
	} else {
		src, gerr := asset_load_gif_source(a, def.file)
		if gerr != "" { return {}, {}, gerr }
		cropped, cerr := image_crop(src, def.x, def.y, def.width, def.height)
		if cerr != "" { return {}, {}, cerr }
		trans := asset_gif_transparent_colors(src)
		if len(trans) > 0 {
			for i := 0; i + 3 < len(cropped.pixels); i += 4 {
				if cropped.pixels[i + 3] == 0 { continue }
				rgb := [3]u8{cropped.pixels[i], cropped.pixels[i + 1], cropped.pixels[i + 2]}
				for c in trans {
					if c == rgb { cropped.pixels[i + 3] = 0; break }
				}
			}
		}
		delete(trans)
		img = cropped
	}
	meta = Asset_Image_Meta{
		embed_name = def.embed_name,
		has_embed_at = def.has_embed_at, embed_x = def.embed_x, embed_y = def.embed_y,
		has_embed_size = def.has_embed_size, embed_w = def.embed_w, embed_h = def.embed_h,
	}
	return img, meta, ""
}

asset_lookup_image_common :: proc(
	a: ^Asset_Library,
	name: string,
	cache_key: string,
	fit: bool,
	fit_w, fit_h: int,
) -> (^Image, Asset_Image_Meta, string) {
	if len(name) == 0 { return nil, {}, "empty asset name" }
	// Cache hit.
	if slot, ok := a.cache_index[cache_key]; ok && slot >= 0 && slot < len(a.cache) && a.cache[slot].alive {
		a.cache_tick += 1
		a.cache[slot].tick = a.cache_tick
		e := &a.cache[slot]
		return &e.img, Asset_Image_Meta{
			embed_name = e.embed_name,
			has_embed_at = e.has_embed_at, embed_x = e.embed_x, embed_y = e.embed_y,
			has_embed_size = e.has_embed_size, embed_w = e.embed_w, embed_h = e.embed_h,
		}, ""
	}
	img: Image
	meta: Asset_Image_Meta
	found := false
	row_i, indexed := asset_find_index(a, name)
	if indexed {
		file := a.index[row_i].file
		fi, ferr := asset_load_imf_file(a, file)
		if ferr == "" {
			best, bok := 0, false
			if fit {
				best, bok = asset_pick_def_index_fit(a.files[fi].defs[:], name, fit_w, fit_h)
			} else {
				best, bok = asset_pick_def_index(a.files[fi].defs[:], name)
			}
			if bok {
				def := &a.files[fi].defs[best]
				img, meta, ferr = asset_def_image(a, def)
				if ferr == "" { found = true }
			}
		}
	}
	if !found {
		assets_ensure_inline_loaded(a)
		best, bok := 0, false
		if fit {
			best, bok = asset_pick_def_index_fit(a.inline_defs[:], name, fit_w, fit_h)
		} else {
			best, bok = asset_pick_def_index(a.inline_defs[:], name)
		}
		if !bok {
			if indexed { return nil, {}, "asset definition missing" }
			return nil, {}, "asset not indexed"
		}
		def := &a.inline_defs[best]
		ierr: string
		img, meta, ierr = asset_def_image(a, def)
		if ierr != "" { return nil, {}, ierr }
		found = true
	}
	bytes := len(img.pixels)
	for {
		live := 0
		for &e in a.cache { if e.alive { live += 1 } }
		if live < a.cache_limit && a.cache_bytes + bytes <= a.cache_bytes_limit { break }
		before := a.cache_bytes
		asset_cache_evict_one(a)
		if a.cache_bytes == before { break }
	}
	slot := -1
	for &e, i in a.cache {
		if !e.alive { slot = i; break }
	}
	a.cache_tick += 1
	embed_name := strings.clone(meta.embed_name)
	if slot < 0 {
		slot = len(a.cache)
		append(&a.cache, Image_Cache_Entry{
			name = strings.clone(cache_key), img = img, tick = a.cache_tick,
			bytes = bytes, alive = true,
			embed_name = embed_name,
			has_embed_at = meta.has_embed_at, embed_x = meta.embed_x, embed_y = meta.embed_y,
			has_embed_size = meta.has_embed_size, embed_w = meta.embed_w, embed_h = meta.embed_h,
		})
	} else {
		old := &a.cache[slot]
		if old.alive { image_destroy(&old.img) }
		delete(old.name)
		delete(old.embed_name)
		old^ = Image_Cache_Entry{
			name = strings.clone(cache_key), img = img, tick = a.cache_tick,
			bytes = bytes, alive = true,
			embed_name = embed_name,
			has_embed_at = meta.has_embed_at, embed_x = meta.embed_x, embed_y = meta.embed_y,
			has_embed_size = meta.has_embed_size, embed_w = meta.embed_w, embed_h = meta.embed_h,
		}
	}
	a.cache_bytes += bytes
	a.cache_index[a.cache[slot].name] = slot
	e := &a.cache[slot]
	return &e.img, Asset_Image_Meta{
		embed_name = e.embed_name,
		has_embed_at = e.has_embed_at, embed_x = e.embed_x, embed_y = e.embed_y,
		has_embed_size = e.has_embed_size, embed_w = e.embed_w, embed_h = e.embed_h,
	}, ""
}

asset_lookup_image_full :: proc(a: ^Asset_Library, name: string) -> (^Image, Asset_Image_Meta, string) {
	return asset_lookup_image_common(a, name, name, false, 0, 0)
}

asset_lookup_image_fit_full :: proc(
	a: ^Asset_Library,
	name: string,
	w, h: int,
) -> (^Image, Asset_Image_Meta, string) {
	key := fmt.tprintf("%s@%dx%d", name, w, h)
	return asset_lookup_image_common(a, name, key, true, w, h)
}

assets_get_image_full :: proc(a: ^Asset_Library, name: string) -> (^Image, Asset_Image_Meta, string) {
	return asset_lookup_image_full(a, name)
}

assets_get_image_fit :: proc(a: ^Asset_Library, name: string, w, h: int) -> (^Image, string) {
	img, _, err := asset_lookup_image_fit_full(a, name, w, h)
	return img, err
}

assets_get_image :: proc(a: ^Asset_Library, name: string) -> (^Image, string) {
	img, _, err := asset_lookup_image_full(a, name)
	return img, err
}

assets_color :: proc(a: ^Asset_Library, name: string) -> ([3]u8, bool) {
	rgb, ok := a.colors[name]
	return rgb, ok
}

Asset_Coverage :: struct {
	indexed_names:       int,
	files_loaded:        int,
	definitions:         int,
	file_backed_defs:    int,
	missing_files_count: int,
	missing_defs_count:  int,
}

// Validate every indexed family file and file-backed reference exists.
assets_validate_all :: proc(a: ^Asset_Library) -> (cov: Asset_Coverage, err: string) {
	cov.indexed_names = len(a.index)
	seen_files := make(map[string]bool)
	defer delete(seen_files)
	for &row in a.index {
		if !seen_files[row.file] {
			seen_files[row.file] = true
			fi, ferr := asset_load_imf_file(a, row.file)
			if ferr != "" { return cov, ferr }
			cov.files_loaded += 1
			for &d in a.files[fi].defs {
				cov.definitions += 1
				if d.kind == .File_Ref {
					cov.file_backed_defs += 1
					p := fmt.tprintf("%s/%s", a.images_root, d.file)
					if !os.exists(p) { cov.missing_files_count += 1 }
				}
			}
		}
	}
	// Check each indexed name has a definition in its file.
	for &row in a.index {
		fi, _ := asset_load_imf_file(a, row.file)
		found := false
		if fi >= 0 {
			for &d in a.files[fi].defs {
				if d.name == row.name { found = true; break }
			}
		}
		if !found { cov.missing_defs_count += 1 }
	}
	return cov, ""
}
