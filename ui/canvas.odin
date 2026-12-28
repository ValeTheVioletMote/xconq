package ui

// Clipping canvas over the CPU framebuffer. All UI panels, previews, text and
// map rendering draw through a Canvas so content cannot escape its allocated
// rectangle (mandatory preview clipping).

Rect :: struct {
	x, y, w, h: int,
}

rect_contains :: proc(r: Rect, x, y: int) -> bool {
	return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h
}

rect_empty :: proc(r: Rect) -> bool {
	return r.w <= 0 || r.h <= 0
}

rect_intersect :: proc(a, b: Rect) -> Rect {
	x0 := max(a.x, b.x)
	y0 := max(a.y, b.y)
	x1 := min(a.x + a.w, b.x + b.w)
	y1 := min(a.y + a.h, b.y + b.h)
	if x1 <= x0 || y1 <= y0 { return Rect{} }
	return Rect{x = x0, y = y0, w = x1 - x0, h = y1 - y0}
}

Canvas :: struct {
	fb:     ^Framebuffer,
	clip:   Rect,
	clipped: bool,
}

canvas_init :: proc(fb: ^Framebuffer, clip := Rect{}) -> Canvas {
	r := clip
	if r.w <= 0 || r.h <= 0 {
		r = Rect{x = 0, y = 0, w = fb.width, h = fb.height}
	}
	return Canvas{fb = fb, clip = rect_intersect(r, Rect{x = 0, y = 0, w = fb.width, h = fb.height}), clipped = true}
}

canvas_push_clip :: proc(c: ^Canvas, clip: Rect) -> Rect {
	old := c.clip
	c.clip = rect_intersect(c.clip, clip)
	c.clipped = true
	return old
}

canvas_pop_clip :: proc(c: ^Canvas, old: Rect) {
	c.clip = old
}

canvas_clear :: proc(c: ^Canvas, r, g, b, a: u8) {
	x1 := min(c.fb.width, c.clip.x + c.clip.w)
	y1 := min(c.fb.height, c.clip.y + c.clip.h)
	for y := max(0, c.clip.y); y < y1; y += 1 {
		for x := max(0, c.clip.x); x < x1; x += 1 {
			framebuffer_set_pixel(c.fb, x, y, r, g, b, a)
		}
	}
}

canvas_blend_pixel :: proc(c: ^Canvas, x, y: int, r, g, b, a: u8) {
	if !rect_contains(c.clip, x, y) { return }
	if a == 255 {
		framebuffer_set_pixel(c.fb, x, y, r, g, b, 255)
		return
	}
	if a == 0 { return }
	if x < 0 || y < 0 || x >= c.fb.width || y >= c.fb.height { return }
	i := (y * c.fb.width + x) * 4
	ia := 255 - a
	// Integer alpha blend over an opaque framebuffer.
	c.fb.pixels[i + 0] = u8((u16(r) * u16(a) + u16(c.fb.pixels[i + 0]) * u16(ia)) / 255)
	c.fb.pixels[i + 1] = u8((u16(g) * u16(a) + u16(c.fb.pixels[i + 1]) * u16(ia)) / 255)
	c.fb.pixels[i + 2] = u8((u16(b) * u16(a) + u16(c.fb.pixels[i + 2]) * u16(ia)) / 255)
	c.fb.pixels[i + 3] = 255
}

canvas_fill_rect :: proc(c: ^Canvas, x, y, w, h: int, r, g, b, a: u8) {
	if w <= 0 || h <= 0 { return }
	x0 := max(x, c.clip.x)
	y0 := max(y, c.clip.y)
	x1 := min(x + w, c.clip.x + c.clip.w)
	y1 := min(y + h, c.clip.y + c.clip.h)
	for yy := y0; yy < y1; yy += 1 {
		for xx := x0; xx < x1; xx += 1 {
			if a == 255 {
				framebuffer_set_pixel(c.fb, xx, yy, r, g, b, a)
			} else {
				canvas_blend_pixel(c, xx, yy, r, g, b, a)
			}
		}
	}
}

canvas_stroke_rect :: proc(c: ^Canvas, x, y, w, h, t: int, r, g, b, a: u8) {
	canvas_fill_rect(c, x, y, w, t, r, g, b, a)
	canvas_fill_rect(c, x, y + h - t, w, t, r, g, b, a)
	canvas_fill_rect(c, x, y, t, h, r, g, b, a)
	canvas_fill_rect(c, x + w - t, y, t, h, r, g, b, a)
}

canvas_draw_text :: proc(c: ^Canvas, x, y: int, text: string, r, g, b, a: u8, scale := f32(1.0)) {
	// draw_text uses framebuffer_fill_rect internally; clip by temporarily
	// wrapping each glyph quad through a clipped helper.
	if len(text) == 0 { return }
	// Use a tiny offscreen scratch only for the glyph bounding rectangle, then
	// blit clipped. Simpler: render to framebuffer while checking clip via a
	// custom clipped text rasterizer below.
	draw_text_clipped(c, x, y, text, r, g, b, a, scale)
}

canvas_draw_text_centered :: proc(c: ^Canvas, center_x, y: int, text: string, r, g, b, a: u8, scale := f32(1.0)) {
	w := text_width(text, scale)
	draw_text_clipped(c, center_x - w / 2, y, text, r, g, b, a, scale)
}

canvas_id_text :: proc(c: ^Canvas, x, y, right, bottom: int, text: string, r, g, b, a: u8, scale := f32(1.0)) {
	// Draw text clipped to a box; useful for preview captions.
	old := canvas_push_clip(c, Rect{x = x, y = y, w = right - x, h = bottom - y})
	draw_text_clipped(c, x, y, text, r, g, b, a, scale)
	canvas_pop_clip(c, old)
}

canvas_draw_hline :: proc(c: ^Canvas, x, y, w: int, r, g, b, a: u8) {
	canvas_fill_rect(c, x, y, w, 1, r, g, b, a)
}

canvas_draw_vline :: proc(c: ^Canvas, x, y, h: int, r, g, b, a: u8) {
	canvas_fill_rect(c, x, y, 1, h, r, g, b, a)
}
