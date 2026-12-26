package ui

import "core:os"

// Bounded GIF87a/89a decoder for the classic Xconq asset library. Decodes the
// first image frame into RGBA, honoring global/local color tables, the
// graphic-control transparent index and interlacing. Malformed/truncated data
// is rejected without panics or unbounded allocation.

GIF_MAX_PIXELS :: 16 * 1024 * 1024
GIF_MAX_COMPRESSED :: 32 * 1024 * 1024

gif_u16 :: proc(b: []u8, i: int) -> int {
	if i + 1 >= len(b) { return 0 }
	return int(b[i]) | (int(b[i + 1]) << 8)
}

gif_read_subblocks :: proc(data: []u8, pos: ^int, out: ^[dynamic]u8, limit: int) -> (ok: bool, detail: string) {
	for {
		if pos^ >= len(data) { return false, "truncated GIF sub-block header" }
		n := int(data[pos^])
		pos^ += 1
		if n == 0 { return true, "" }
		if pos^ + n > len(data) { return false, "truncated GIF sub-block" }
		if len(out^) + n > limit { return false, "GIF compressed data exceeds limit" }
		for i := 0; i < n; i += 1 { append(out, data[pos^ + i]) }
		pos^ += n
	}
}

gif_skip_subblocks :: proc(data: []u8, pos: ^int) -> bool {
	for {
		if pos^ >= len(data) { return false }
		n := int(data[pos^])
		pos^ += 1
		if n == 0 { return true }
		if pos^ + n > len(data) { return false }
		pos^ += n
	}
}

gif_lzw_decode :: proc(compressed: []u8, min_code_size: int, expected: int) -> (out: []u8, err: string) {
	if min_code_size < 2 || min_code_size > 8 {
		return nil, "invalid GIF LZW minimum code size"
	}
	if expected <= 0 || expected > GIF_MAX_PIXELS {
		return nil, "invalid GIF pixel count"
	}
	prefix: [4096]u16
	suffix: [4096]u8
	stack: [4096]u8
	clear := 1 << uint(min_code_size)
	end := clear + 1
	next := end + 1
	code_size := min_code_size + 1
	bit_pos := 0
	bits_total := len(compressed) * 8
	read_code :: proc(data: []u8, bit_pos: ^int, bits_total, n: int) -> (int, bool) {
		if n <= 0 || n > 12 { return 0, false }
		if bit_pos^ + n > bits_total { return 0, false }
		v := 0
		for i := 0; i < n; i += 1 {
			byte_i := (bit_pos^ + i) >> 3
			bit_i := (bit_pos^ + i) & 7
			v |= (int(data[byte_i]) >> uint(bit_i) & 1) << uint(i)
		}
		bit_pos^ += n
		return v, true
	}
	pixels := make([]u8, expected)
	op := 0
	prev := -1
	var_first: u8 = 0
	for op < expected {
		code, ok := read_code(compressed, &bit_pos, bits_total, code_size)
		if !ok { break }
		if code == clear {
			next = end + 1
			code_size = min_code_size + 1
			prev = -1
			continue
		}
		if code == end { break }
		if prev < 0 {
			if code >= clear { delete(pixels); return nil, "GIF LZW code out of range" }
			var_first = u8(code)
			pixels[op] = u8(code)
			op += 1
			prev = code
			continue
		}
		in_code := code
		sp := 0
		if code >= next {
			if code != next { delete(pixels); return nil, "GIF LZW code beyond dictionary" }
			if sp >= len(stack) { delete(pixels); return nil, "GIF LZW stack overflow" }
			stack[sp] = var_first; sp += 1
			code = prev
		}
		guard := 0
		for code >= clear {
			if code >= 4096 || guard > 4096 { delete(pixels); return nil, "GIF LZW dictionary cycle" }
			if sp >= len(stack) { delete(pixels); return nil, "GIF LZW stack overflow" }
			stack[sp] = suffix[code]; sp += 1
			code = int(prefix[code])
			guard += 1
		}
		var_first = u8(code)
		if sp >= len(stack) { delete(pixels); return nil, "GIF LZW stack overflow" }
		stack[sp] = u8(code); sp += 1
		for sp > 0 {
			sp -= 1
			if op < expected { pixels[op] = stack[sp]; op += 1 }
		}
		if next < 4096 {
			prefix[next] = u16(prev)
			suffix[next] = var_first
			next += 1
			if next == (1 << uint(code_size)) && code_size < 12 {
				code_size += 1
			}
		}
		prev = in_code
	}
	if op != expected {
		// Truncated streams may legally end exactly at expected; reject short.
		delete(pixels)
		return nil, "GIF LZW stream ended before all pixels were decoded"
	}
	return pixels, ""
}

// Decode the first frame of a GIF byte stream.
gif_decode_bytes :: proc(data: []u8) -> (img: Image, err: string) {
	if len(data) < 13 { return {}, "truncated GIF header" }
	if string(data[0:3]) != "GIF" { return {}, "not a GIF file" }
	ver := string(data[3:6])
	if ver != "87a" && ver != "89a" { return {}, "unsupported GIF version" }
	screen_w := gif_u16(data, 6)
	screen_h := gif_u16(data, 8)
	if screen_w <= 0 || screen_h <= 0 || screen_w > 4096 || screen_h > 4096 ||
	   i64(screen_w) * i64(screen_h) > GIF_MAX_PIXELS {
		return {}, "invalid GIF logical screen dimensions"
	}
	packed := data[10]
	gct_flag := (packed & 0x80) != 0
	gct_size := 1 << uint((int(packed) & 7) + 1)
	gct := [256][3]u8{}
	gct_count := 0
	pos := 13
	if gct_flag {
		if pos + gct_size * 3 > len(data) { return {}, "truncated GIF global color table" }
		for i := 0; i < gct_size && i < 256; i += 1 {
			gct[i] = [3]u8{data[pos], data[pos + 1], data[pos + 2]}
			pos += 3
			gct_count += 1
		}
	}
	transparent_valid := false
	transparent_index := 0
	found_frame := false
	frame_left, frame_top, frame_w, frame_h := 0, 0, 0, 0
	frame_interlace := false
	frame_pixels: []u8
	frame_palette_count := 0
	local_pal := [256][3]u8{}
	for pos < len(data) {
		c := data[pos]
		pos += 1
		if c == 0x3B { break }
		if c == 0x21 {
			if pos >= len(data) { return {}, "truncated GIF extension" }
			label := data[pos]; pos += 1
			if label == 0xF9 {
				if pos >= len(data) { return {}, "truncated GIF graphic control" }
				bsize := int(data[pos]); pos += 1
				if bsize < 4 || pos + bsize > len(data) { return {}, "bad GIF graphic control block" }
				gce_packed := data[pos]
				transparent_valid = (gce_packed & 0x01) != 0
				transparent_index = int(data[pos + 3])
				pos += bsize
				if !gif_skip_subblocks(data, &pos) { return {}, "truncated GIF extension terminator" }
			} else {
				if !gif_skip_subblocks(data, &pos) { return {}, "truncated GIF extension" }
			}
			continue
		}
		if c != 0x2C { return {}, "unexpected GIF block marker" }
		if pos + 9 > len(data) { return {}, "truncated GIF image descriptor" }
		frame_left = gif_u16(data, pos)
		frame_top = gif_u16(data, pos + 2)
		frame_w = gif_u16(data, pos + 4)
		frame_h = gif_u16(data, pos + 6)
		ipacked := data[pos + 8]
		pos += 9
		if frame_w <= 0 || frame_h <= 0 || frame_w > screen_w || frame_h > screen_h ||
		   i64(frame_w) * i64(frame_h) > GIF_MAX_PIXELS {
			return {}, "invalid GIF image dimensions"
		}
		frame_interlace = (ipacked & 0x40) != 0
		use_lct := (ipacked & 0x80) != 0
		lct_size := 1 << uint((int(ipacked) & 7) + 1)
		if use_lct {
			if pos + lct_size * 3 > len(data) { return {}, "truncated GIF local color table" }
			for i := 0; i < lct_size && i < 256; i += 1 {
				local_pal[i] = [3]u8{data[pos], data[pos + 1], data[pos + 2]}
				pos += 3
			}
			frame_palette_count = min(lct_size, 256)
		} else {
			frame_palette_count = gct_count
		}
		if pos >= len(data) { return {}, "missing GIF LZW code size" }
		min_code_size := int(data[pos]); pos += 1
		compressed := make([dynamic]u8)
		defer delete(compressed)
		ok, detail := gif_read_subblocks(data, &pos, &compressed, GIF_MAX_COMPRESSED)
		if !ok { return {}, detail }
		decoded, lerr := gif_lzw_decode(compressed[:], min_code_size, frame_w * frame_h)
		if lerr != "" { return {}, lerr }
		// Map indices through palette. Keep first frame only; ignore rest.
		out_w := screen_w
		out_h := screen_h
		px := make([]u8, out_w * out_h * 4)
		// Interlaced rows order.
		row_order := make([]int, frame_h)
		if frame_interlace {
			ri := 0
			starts := [4]int{0, 4, 2, 1}
			steps := [4]int{8, 8, 4, 2}
			for pass := 0; pass < 4; pass += 1 {
				for y := starts[pass]; y < frame_h; y += steps[pass] {
					if ri < frame_h { row_order[ri] = y; ri += 1 }
				}
			}
		} else {
			for y := 0; y < frame_h; y += 1 { row_order[y] = y }
		}
		for srcy := 0; srcy < frame_h; srcy += 1 {
			dy := frame_top + row_order[srcy]
			for dx0 := 0; dx0 < frame_w; dx0 += 1 {
				idx := decoded[srcy * frame_w + dx0]
				dx := frame_left + dx0
				if dx < 0 || dy < 0 || dx >= out_w || dy >= out_h { continue }
				o := (dy * out_w + dx) * 4
				rgb: [3]u8
				if use_lct {
					if int(idx) >= frame_palette_count { rgb = [3]u8{} } else { rgb = local_pal[idx] }
				} else {
					if int(idx) >= gct_count { rgb = [3]u8{} } else { rgb = gct[idx] }
				}
				px[o + 0] = rgb[0]
				px[o + 1] = rgb[1]
				px[o + 2] = rgb[2]
				px[o + 3] = 0 if transparent_valid && int(idx) == transparent_index else 255
			}
		}
		delete(decoded)
		delete(row_order)
		frame_pixels = px
		found_frame = true
		break
	}
	if !found_frame { return {}, "GIF contains no image frames" }
	return Image{width = screen_w, height = screen_h, pixels = frame_pixels}, ""
}

gif_decode_file :: proc(path: string) -> (img: Image, err: string) {
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		return {}, "cannot read GIF file"
	}
	defer delete(data)
	return gif_decode_bytes(data)
}
