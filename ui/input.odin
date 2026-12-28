package ui

// Logical input events and window-to-canvas coordinate mapping. SDL3 (or any
// other backend) translates platform events into these portable events; UI
// tests drive the same event stream directly.

Event_Kind :: enum u8 {
	Mouse_Move,
	Mouse_Down,
	Mouse_Up,
	Mouse_Wheel,
	Key_Down,
	Key_Up,
	Text_Input,
	Window_Resize,
	Dpi_Changed,
	Focus,
	Mouse_Leave,
}

Key_Code :: enum u16 {
	Unknown,
	Escape, Enter, Backspace, Delete, Tab, Insert, Home, End, PageUp, PageDown,
	Up, Down, Left, Right,
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
	Plus, Minus, Equal, Comma, Period, Slash, Semicolon, Quote, LeftBracket, RightBracket,
	Digit0, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6, Digit7, Digit8, Digit9,
	A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
	Space,
}

Event :: struct {
	kind:      Event_Kind,
	x, y:      int,
	dx, dy:    int,
	wheel_y:   int,
	button:    u8, // 1=left, 2=middle, 3=right
	clicks:    u8, // 1=single, 2=double, etc.
	key:       Key_Code,
	ctrl:      bool,
	shift:     bool,
	alt:       bool,
	repeat:    bool,
	text:      string, // borrowed; valid for Text_Input during handling
	window_w:  int,
	window_h:  int,
	dpi_x:     int,
	dpi_y:     int,
	focused:   bool,
}

UI_Fit :: struct {
	x, y, w, h: int,
}

ui_fit_rect :: proc(window_w, window_h, canvas_w, canvas_h: int) -> UI_Fit {
	if window_w <= 0 || window_h <= 0 || canvas_w <= 0 || canvas_h <= 0 {
		return UI_Fit{x = 0, y = 0, w = max(canvas_w, 0), h = max(canvas_h, 0)}
	}
	// Integer nearest-neighbour fit preserving aspect and avoiding fractional
	// input drift across DPI/window sizes.
	scale_num := min(i64(window_w) * i64(canvas_h), i64(window_h) * i64(canvas_w))
	_ = scale_num
	sw := f32(window_w) / f32(canvas_w)
	sh := f32(window_h) / f32(canvas_h)
	scale := min(sw, sh)
	w := int(f32(canvas_w) * scale + 0.5)
	h := int(f32(canvas_h) * scale + 0.5)
	if w <= 0 || h <= 0 { return UI_Fit{} }
	x := (window_w - w) / 2
	y := (window_h - h) / 2
	return UI_Fit{x = x, y = y, w = w, h = h}
}

ui_window_to_canvas :: proc(px, py, window_w, window_h, canvas_w, canvas_h: int) -> (int, int, bool) {
	if window_w <= 0 || window_h <= 0 || canvas_w <= 0 || canvas_h <= 0 { return 0, 0, false }
	fit := ui_fit_rect(window_w, window_h, canvas_w, canvas_h)
	if fit.w <= 0 || fit.h <= 0 { return 0, 0, false }
	if px < fit.x || py < fit.y || px >= fit.x + fit.w || py >= fit.y + fit.h {
		return 0, 0, false
	}
	cx := ((px - fit.x) * canvas_w) / fit.w
	cy := ((py - fit.y) * canvas_h) / fit.h
	if cx < 0 { cx = 0 }
	if cy < 0 { cy = 0 }
	if cx >= canvas_w { cx = canvas_w - 1 }
	if cy >= canvas_h { cy = canvas_h - 1 }
	return cx, cy, true
}

ui_event_key_down :: proc(key: Key_Code, ctrl := false, shift := false, alt := false) -> Event {
	return Event{kind = .Key_Down, key = key, ctrl = ctrl, shift = shift, alt = alt}
}

ui_event_text :: proc(text: string) -> Event {
	return Event{kind = .Text_Input, text = text}
}

ui_event_click :: proc(x, y: int, button: u8 = 1) -> Event {
	return Event{kind = .Mouse_Down, x = x, y = y, button = button, clicks = 1}
}

ui_event_mouse_down :: proc(x, y: int, button: u8 = 1, clicks: u8 = 1) -> Event {
	return Event{kind = .Mouse_Down, x = x, y = y, button = button, clicks = clicks}
}

ui_event_mouse_up :: proc(x, y: int, button: u8 = 1) -> Event {
	return Event{kind = .Mouse_Up, x = x, y = y, button = button}
}

ui_event_mouse_move :: proc(x, y: int) -> Event {
	return Event{kind = .Mouse_Move, x = x, y = y}
}

ui_event_wheel :: proc(x, y, wheel_y: int) -> Event {
	return Event{kind = .Mouse_Wheel, x = x, y = y, wheel_y = wheel_y}
}
