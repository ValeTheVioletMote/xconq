package ui

import easy_font "vendor:stb/easy_font"

// Small built-in bitmap/debug text renderer for early UI and progress screens.
// It rasterizes stb_easy_font's stroke quads directly into the CPU framebuffer,
// so no system font, FreeType, or platform text stack is required.

text_width :: proc(text: string, scale := f32(1.0)) -> int {
	return int(f32(easy_font.width(text)) * scale)
}

draw_text :: proc(
	fb: ^Framebuffer,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	clips := make([]easy_font.Quad, 4096)
	defer delete(clips)
	color := easy_font.Color{r, g, b, a}
	n := easy_font.print(f32(x), f32(y), text, color, clips, scale)
	for i := 0; i < n; i += 1 {
		q := clips[i]
		x0 := int(q.tl.v.x)
		y0 := int(q.tl.v.y)
		x1 := int(q.br.v.x)
		y1 := int(q.br.v.y)
		if x1 < x0 {
			x0, x1 = x1, x0
		}
		if y1 < y0 {
			y0, y1 = y1, y0
		}
		w := x1 - x0
		h := y1 - y0
		if w > 0 && h > 0 {
			framebuffer_fill_rect(fb, x0, y0, w, h, r, g, b, a)
		}
	}
}

// Clipped text rasterizer used by Canvas. Avoids allocating a scratch image
// and guarantees glyph quads cannot paint outside the clip rectangle.
draw_text_clipped :: proc(
	c: ^Canvas,
	x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	if len(text) == 0 { return }
	clips := make([]easy_font.Quad, 4096)
	defer delete(clips)
	color := easy_font.Color{r, g, b, a}
	n := easy_font.print(f32(x), f32(y), text, color, clips, scale)
	for i := 0; i < n; i += 1 {
		q := clips[i]
		x0 := int(q.tl.v.x)
		y0 := int(q.tl.v.y)
		x1 := int(q.br.v.x)
		y1 := int(q.br.v.y)
		if x1 < x0 { x0, x1 = x1, x0 }
		if y1 < y0 { y0, y1 = y1, y0 }
		if x1 > x0 && y1 > y0 {
			canvas_fill_rect(c, x0, y0, x1 - x0, y1 - y0, r, g, b, a)
		}
	}
}

draw_text_centered :: proc(
	fb: ^Framebuffer,
	center_x, y: int,
	text: string,
	r, g, b, a: u8,
	scale := f32(1.0),
) {
	width := int(f32(easy_font.width(text)) * scale)
	draw_text(fb, center_x - width / 2, y, text, r, g, b, a, scale)
}
