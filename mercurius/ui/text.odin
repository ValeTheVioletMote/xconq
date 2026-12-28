package ui

import "core:math"
import "core:os"

// System TrueType text renderer backed by the installed UI font (with the
// classic 7x15 bitmap glyph masks retained only as a no-font fallback). Glyphs
// are rasterized once per pixel size into a fixed cache and blended into the
// CPU framebuffer with antialiasing; integer layout metrics keep text from
// looking doubled or pixelated.

MAX_FONT_PX :: 31
FONT_BITMAP_DIM :: 32
FONT_STORAGE_MAX :: 4 * 1024 * 1024

Font_Glyph :: struct {
	ready:      bool,
	has_bitmap: bool,
	w, h:       int,
	xoff, yoff: int,
	adv:        f32,
	bitmap:     [FONT_BITMAP_DIM * FONT_BITMAP_DIM]u8,
}

@(private="file")
font_storage: [FONT_STORAGE_MAX]u8
@(private="file")
font_ttf_data: []u8
@(private="file")
font_load_attempted: bool
@(private="file")
font_ttf_ok: bool
@(private="file")
font_glyphs: [MAX_FONT_PX + 1][95]Font_Glyph

foreign {
	mfont_init :: proc(data: [^]u8, len: i32) -> i32 ---
	mfont_metrics :: proc(px: i32, ascent, descent, line_gap: ^f32) ---
	mfont_glyph :: proc(
		px: i32, cp: i32, out: [^]u8, cap_w, cap_h: i32,
		w, h, xoff, yoff: ^i32, advance: ^f32,
	) -> i32 ---
}

@(private="file")
font_try_load :: proc(path: string) -> bool {
	if len(path) == 0 || !os.exists(path) { return false }
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil || len(data) == 0 {
		if err == nil { delete(data) }
		return false
	}
	defer delete(data)
	n := len(data)
	if n > FONT_STORAGE_MAX { return false }
	copy(font_storage[:n], data)
	if mfont_init(&font_storage[0], i32(n)) == 0 { return false }
	font_ttf_data = font_storage[:n]
	return true
}

@(private="file")
font_ensure_loaded :: proc() -> bool {
	if font_load_attempted { return font_ttf_ok }
	font_load_attempted = true
	env_path := os.get_env("XCONQ_UI_FONT", context.temp_allocator)
	if len(env_path) > 0 && font_try_load(env_path) {
		font_ttf_ok = true
		return true
	}
	// Prefer a normal system UI face, then monospace fallbacks, across common
	// Linux/macOS/Windows font locations. The AppImage AppRun also exports
	// XCONQ_UI_FONT to its bundled DejaVu Sans copy.
	candidates := [?]string{
		"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
		"/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf",
		"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
		"/usr/share/fonts/truetype/liberation2/LiberationMono-Regular.ttf",
		"/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
		"C:/Windows/Fonts/segoeui.ttf",
		"C:/Windows/Fonts/arial.ttf",
		"C:/Windows/Fonts/consola.ttf",
		"/System/Library/Fonts/Supplemental/Arial.ttf",
		"/Library/Fonts/Arial.ttf",
	}
	for path in candidates {
		if font_try_load(path) {
			font_ttf_ok = true
			return true
		}
	}
	font_ttf_ok = false
	return false
}

@(private="file")
text_px_size :: proc(scale: f32) -> int {
	px := int(f32(14) * scale + 0.5)
	if px < 6 { px = 6 }
	if px > MAX_FONT_PX { px = MAX_FONT_PX }
	return px
}

@(private="file")
font_get_glyph :: proc(px: int, ch: u8) -> ^Font_Glyph {
	idx := int(ch) - 32
	if idx < 0 || idx >= 95 { return nil }
	g := &font_glyphs[px][idx]
	if g.ready { return g }
	g.ready = true
	w, h, xoff, yoff: i32
	adv: f32
	ok := mfont_glyph(i32(px), i32(ch), &g.bitmap[0], FONT_BITMAP_DIM, FONT_BITMAP_DIM,
		&w, &h, &xoff, &yoff, &adv) != 0
	g.adv = adv
	if ok && w > 0 && h > 0 && w <= FONT_BITMAP_DIM && h <= FONT_BITMAP_DIM {
		g.has_bitmap = true
		g.w = int(w)
		g.h = int(h)
		g.xoff = int(xoff)
		g.yoff = int(yoff)
	}
	return g
}

@(private="file")
font_line_height_px :: proc(px: int) -> int {
	return max(px + 2, int(math.round(f32(px) * 1.33)))
}

text_pixel_scale :: proc(scale: f32) -> int {
	if scale <= 0 { return 1 }
	s := int(scale + 0.49)
	return max(1, s)
}

text_width :: proc(text: string, scale := f32(1.0)) -> int {
	if font_ensure_loaded() {
		px := text_px_size(scale)
		max_w: f32 = 0
		cur: f32 = 0
		for i := 0; i < len(text); i += 1 {
			c := text[i]
			if c == '\n' {
				if cur > max_w { max_w = cur }
				cur = 0
			} else if c == '\t' {
				if sp := font_get_glyph(px, ' '); sp != nil { cur += sp.adv * 4 }
			} else if c >= 32 && c <= 126 {
				if gl := font_get_glyph(px, c); gl != nil { cur += gl.adv }
			}
		}
		if cur > max_w { max_w = cur }
		return int(math.ceil(max_w))
	}
	s := text_pixel_scale(scale)
	adv := 7 * s
	max_chars := 0
	cur := 0
	for i := 0; i < len(text); i += 1 {
		c := text[i]
		if c == '\n' {
			if cur > max_chars { max_chars = cur }
			cur = 0
		} else if c == '\t' {
			cur += 4
		} else if c >= 32 && c <= 126 {
			cur += 1
		}
	}
	if cur > max_chars { max_chars = cur }
	return max_chars * adv
}

text_line_height :: proc(scale := f32(1.0)) -> int {
	if font_ensure_loaded() {
		px := text_px_size(scale)
		return font_line_height_px(px)
	}
	return 16 * text_pixel_scale(scale)
}

text_height :: proc(scale := f32(1.0)) -> int {
	if font_ensure_loaded() {
		return text_px_size(scale)
	}
	return 15 * text_pixel_scale(scale)
}

@(private="file")
text_fb_blend_pixel :: proc(
	fb: ^Framebuffer, x, y: int, r, g, b, a: u8,
) {
	if x < 0 || y < 0 || x >= fb.width || y >= fb.height { return }
	if a == 0 { return }
	i := (y * fb.width + x) * 4
	if a == 255 {
		fb.pixels[i + 0] = r; fb.pixels[i + 1] = g; fb.pixels[i + 2] = b; fb.pixels[i + 3] = 255
		return
	}
	ia := 255 - a
	fb.pixels[i + 0] = u8((u16(r) * u16(a) + u16(fb.pixels[i + 0]) * u16(ia)) / 255)
	fb.pixels[i + 1] = u8((u16(g) * u16(a) + u16(fb.pixels[i + 1]) * u16(ia)) / 255)
	fb.pixels[i + 2] = u8((u16(b) * u16(a) + u16(fb.pixels[i + 2]) * u16(ia)) / 255)
	fb.pixels[i + 3] = 255
}

@(private="file")
text_blit_glyph_bitmap :: proc(
	fb: ^Framebuffer,
	c: ^Canvas,
	use_canvas: bool,
	x, y, s: int,
	ch: u8,
	r, g, b, a: u8,
) {
	if ch < 32 || ch > 126 { return }
	idx := int(ch - 32)
	core := font_core_masks[idx]
	for gy := 0; gy < 15; gy += 1 {
		for gx := 0; gx < 7; gx += 1 {
			bit := gy * 7 + gx
			word := bit >> 6
			mask := u64(1) << uint(bit & 63)
			is_core := (core[word] & mask) != 0
			if !is_core { continue }
			px := x + gx * s
			py := y + gy * s
			if s == 1 {
				if use_canvas {
					canvas_fill_rect(c, px, py, 1, 1, r, g, b, a)
				} else {
					framebuffer_fill_rect(fb, px, py, 1, 1, r, g, b, a)
				}
			} else {
				for sy := 0; sy < s; sy += 1 {
					for sx := 0; sx < s; sx += 1 {
						if use_canvas {
							canvas_fill_rect(c, px + sx, py + sy, 1, 1, r, g, b, a)
						} else {
							framebuffer_fill_rect(fb, px + sx, py + sy, 1, 1, r, g, b, a)
						}
					}
				}
			}
		}
	}
}

@(private="file")
text_draw_ttf :: proc(
	fb: ^Framebuffer,
	c: ^Canvas,
	use_canvas: bool,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale: f32,
) {
	px := text_px_size(scale)
	ascent, _, _: f32
	mfont_metrics(i32(px), &ascent, nil, nil)
	line_h := font_line_height_px(px)
	start_x := x
	cx := f32(x)
	cy := y
	baseline := cy + int(math.round(ascent))
	space := font_get_glyph(px, ' ')
	tab_adv: f32 = 0
	if space != nil { tab_adv = space.adv * 4 }
	for i := 0; i < len(text); i += 1 {
		ch := text[i]
		if ch == '\n' {
			cx = f32(start_x)
			cy += line_h
			baseline = cy + int(math.round(ascent))
		} else if ch == '\t' {
			cx += tab_adv
		} else if ch >= 32 && ch <= 126 {
			gl := font_get_glyph(px, ch)
			if gl != nil {
				if gl.has_bitmap {
					gx := int(math.round(cx)) + gl.xoff
					gy := baseline + gl.yoff
					for gyi := 0; gyi < gl.h; gyi += 1 {
						for gxi := 0; gxi < gl.w; gxi += 1 {
							cov := gl.bitmap[gyi * gl.w + gxi]
							if cov == 0 { continue }
							alpha := u8((u16(a) * u16(cov)) / 255)
							if use_canvas {
								canvas_blend_pixel(c, gx + gxi, gy + gyi, r, g, b, alpha)
							} else {
								text_fb_blend_pixel(fb, gx + gxi, gy + gyi, r, g, b, alpha)
							}
						}
					}
				}
				cx += gl.adv
			}
		}
	}
}

@(private="file")
text_draw_bitmap :: proc(
	fb: ^Framebuffer,
	c: ^Canvas,
	use_canvas: bool,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale: f32,
) {
	s := text_pixel_scale(scale)
	adv := 7 * s
	line_h := 16 * s
	cx := x
	cy := y
	for i := 0; i < len(text); i += 1 {
		ch := text[i]
		if ch == '\n' {
			cx = x
			cy += line_h
		} else if ch == '\t' {
			cx += adv * 4
		} else if ch >= 32 && ch <= 126 {
			text_blit_glyph_bitmap(fb, c, use_canvas, cx, cy, s, ch, r, g, b, a)
			cx += adv
		}
	}
}

draw_text :: proc(
	fb: ^Framebuffer,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	if font_ensure_loaded() {
		text_draw_ttf(fb, nil, false, x, y, text, r, g, b, a, scale)
	} else {
		text_draw_bitmap(fb, nil, false, x, y, text, r, g, b, a, scale)
	}
}

// Clipped text rasterizer used by Canvas.
draw_text_clipped :: proc(
	c: ^Canvas,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	if len(text) == 0 { return }
	if font_ensure_loaded() {
		text_draw_ttf(nil, c, true, x, y, text, r, g, b, a, scale)
	} else {
		text_draw_bitmap(nil, c, true, x, y, text, r, g, b, a, scale)
	}
}

draw_text_centered :: proc(
	fb: ^Framebuffer,
	center_x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	width := text_width(text, scale)
	draw_text(fb, center_x - width / 2, y, text, r, g, b, a, scale)
}
