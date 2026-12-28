package ui

// Classic dark blue-grey chrome with warm amber highlights, preserving the
// remaster look/feel on the CPU framebuffer.

Theme_Color :: [4]u8

T_BG          :: Theme_Color{18, 24, 36, 255}
T_PANEL       :: Theme_Color{24, 31, 44, 255}
T_PANEL_LIGHT :: Theme_Color{32, 42, 60, 255}
T_BORDER      :: Theme_Color{145, 154, 170, 255}
T_BORDER_DIM  :: Theme_Color{74, 86, 108, 255}
T_TEXT        :: Theme_Color{226, 234, 244, 255}
T_TEXT_DIM    :: Theme_Color{160, 174, 194, 255}
T_ACCENT      :: Theme_Color{235, 193, 96, 255}
T_GREEN       :: Theme_Color{108, 214, 142, 255}
T_RED         :: Theme_Color{224, 96, 96, 255}
T_BLUE        :: Theme_Color{104, 168, 232, 255}
T_SELECT      :: Theme_Color{58, 86, 122, 255}
T_HOVER       :: Theme_Color{46, 68, 96, 255}
T_DISABLED    :: Theme_Color{96, 106, 122, 255}
T_FOOTER      :: Theme_Color{27, 35, 49, 255}

theme_fill :: proc(c: ^Canvas, r: Rect, col: Theme_Color) {
	canvas_fill_rect(c, r.x, r.y, r.w, r.h, col[0], col[1], col[2], col[3])
}

theme_panel :: proc(c: ^Canvas, r: Rect, fill := T_PANEL) {
	theme_fill(c, r, fill)
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 1, T_BORDER[0], T_BORDER[1], T_BORDER[2], 255)
}

theme_text :: proc(c: ^Canvas, x, y: int, text: string, col := T_TEXT, scale := f32(1.0)) {
	draw_text_clipped(c, x, y, text, col[0], col[1], col[2], col[3], scale)
}

theme_text_clipped :: proc(c: ^Canvas, r: Rect, x, y: int, text: string, col := T_TEXT, scale := f32(1.0)) {
	old := c.clip
	c.clip = rect_intersect(c.clip, r)
	draw_text_clipped(c, x, y, text, col[0], col[1], col[2], col[3], scale)
	c.clip = old
}

theme_button :: proc(c: ^Canvas, r: Rect, label: string, hot, selected, disabled: bool) -> bool {
	if !disabled {
		col := T_SELECT if selected else (T_HOVER if hot else T_PANEL_LIGHT)
		theme_fill(c, r, col)
	} else {
		theme_fill(c, r, T_PANEL)
	}
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	tcol := T_DISABLED if disabled else (T_ACCENT if selected else T_TEXT)
	label_scale := f32(1.0)
	avail := max(1, r.w - 8)
	if text_width(label, label_scale) > avail {
		label_scale = 0.6
		s := f32(0.95)
		for s >= 0.6 {
			if text_width(label, s) <= avail { label_scale = s; break }
			s -= 0.05
		}
	}
	ty := r.y + max(1, (r.h - text_height(label_scale)) / 2)
	theme_text_clipped(c, r, r.x + 4, ty, label, tcol, label_scale)
	return !disabled
}
