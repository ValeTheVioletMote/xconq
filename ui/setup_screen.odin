package ui

import "core:fmt"
import "core:strings"

import "mercurius:gdl"

// Responsive setup/new-game screen: module categories + GDL genre tags,
// unfinished toggle, clipped preview panel, variants/world size, full module
// side/player list with flags, side-identity list, and random Add Side.

Setup_Layout :: struct {
	header:          Rect,
	footer:          Rect,
	left:            Rect,
	search:          Rect,
	category:        Rect,
	cat_prev:        Rect,
	cat_next:        Rect,
	unfinished:      Rect,
	list:            Rect,
	scroll_up:       Rect,
	scroll_down:     Rect,
	right:           Rect,
	preview:         Rect,
	caption:         Rect,
	info:            Rect,
	variants:        Rect,
	players:         Rect,
	library:         Rect,
	player_buttons:  Rect,
	players_scroll_up:   Rect,
	players_scroll_down: Rect,
	library_scroll_up:   Rect,
	library_scroll_down: Rect,
	start:           Rect,
	narrow:          bool,
}

Setup_Library_Grid :: struct {
	inner:        Rect,
	cols:         int,
	cell_w:       int,
	gap:          int,
	row_h:        int,
	rows_visible: int,
	total_rows:   int,
	max_scroll:   int,
}

setup_fit_rect :: proc(outer: Rect, x, y, w, h, inset: int) -> Rect {
	r := Rect{x = outer.x + inset, y = outer.y + inset, w = outer.w - inset * 2, h = outer.h - inset * 2}
	if r.w < 0 { r.w = 0 }
	if r.h < 0 { r.h = 0 }
	_ = x; _ = y; _ = w; _ = h
	return r
}

setup_layout :: proc(w, h: int) -> Setup_Layout {
	lay: Setup_Layout
	lay.header = Rect{x = 0, y = 0, w = w, h = 34}
	lay.footer = Rect{x = 0, y = h - 22, w = w, h = 22}
	cy := 38
	ch := max(20, h - 38 - 22)
	lay.narrow = w < 760
	if !lay.narrow {
		lw := clamp(w * 29 / 100, 220, 310)
		lay.left = Rect{x = 8, y = cy, w = lw, h = ch}
		rx := lay.left.x + lay.left.w + 8
		lay.right = Rect{x = rx, y = cy, w = max(20, w - rx - 8), h = ch}
	} else {
		lh := min(230, max(70, ch * 42 / 100))
		lay.left = Rect{x = 4, y = cy, w = max(20, w - 8), h = lh}
		lay.right = Rect{x = 4, y = cy + lh + 4, w = max(20, w - 8), h = max(20, ch - lh - 4)}
	}
	// Left panel internals.
	lsx := lay.left.x + 6
	lsw := max(10, lay.left.w - 12)
	sy := lay.left.y + 6
	lay.search = Rect{x = lsx, y = sy, w = lsw, h = 22}
	sy += 26
	lay.category = Rect{x = lsx, y = sy, w = lsw, h = 22}
	lay.cat_prev = Rect{x = lsx, y = sy, w = 22, h = 22}
	lay.cat_next = Rect{x = lsx + lsw - 22, y = sy, w = 22, h = 22}
	sy += 25
	lay.unfinished = Rect{x = lsx, y = sy, w = lsw, h = 16}
	sy += 19
	lay.scroll_up = Rect{x = lsx, y = sy, w = lsw, h = 13}
	sy += 14
	lay.list = Rect{x = lsx, y = sy, w = lsw, h = max(12, lay.left.y + lay.left.h - sy - 18)}
	lay.scroll_down = Rect{x = lsx, y = lay.list.y + lay.list.h + 1, w = lsw, h = 13}

	// Right panel internals.
	rsx := lay.right.x + 6
	rsw := max(10, lay.right.w - 12)
	ry := lay.right.y + 6
	prev_h := clamp(lay.right.h * 22 / 100, 50, 120)
	lay.preview = Rect{x = rsx, y = ry, w = rsw, h = prev_h}
	ry += prev_h + 3
	lay.caption = Rect{x = rsx, y = ry, w = rsw, h = 13}
	ry += 16
	info_h := clamp(lay.right.h * 10 / 100, 30, 48)
	lay.info = Rect{x = rsx, y = ry, w = rsw, h = info_h}
	ry += info_h + 3
	var_h := clamp(lay.right.h * 21 / 100, 50, 108)
	lay.variants = Rect{x = rsx, y = ry, w = rsw, h = var_h}
	ry += var_h + 4
	lay.start = Rect{x = rsx + rsw - 106, y = lay.right.y + lay.right.h - 28, w = 106, h = 22}
	bottom_y := min(ry, lay.start.y - 20)
	avail_h := max(20, lay.start.y - 6 - bottom_y)
	if rsw >= 420 {
		pw := (rsw - 6) * 56 / 100
		lay.players = Rect{x = rsx, y = bottom_y, w = pw, h = avail_h}
		lay.library = Rect{x = rsx + pw + 6, y = bottom_y, w = rsw - pw - 6, h = avail_h}
	} else {
		half := avail_h / 2
		lay.players = Rect{x = rsx, y = bottom_y, w = rsw, h = max(20, half - 2)}
		lay.library = Rect{x = rsx, y = bottom_y + half + 2, w = rsw, h = max(20, avail_h - half - 2)}
	}
	lay.player_buttons = Rect{x = lay.players.x, y = lay.players.y + lay.players.h - 20, w = lay.players.w, h = 20}
	lay.players_scroll_up = Rect{x = lay.players.x + max(0, lay.players.w - 28), y = lay.players.y, w = 12, h = 11}
	lay.players_scroll_down = Rect{x = lay.players.x + max(0, lay.players.w - 14), y = lay.players.y, w = 12, h = 11}
	lay.library_scroll_up = Rect{x = lay.library.x + max(0, lay.library.w - 28), y = lay.library.y, w = 12, h = 11}
	lay.library_scroll_down = Rect{x = lay.library.x + max(0, lay.library.w - 14), y = lay.library.y, w = 12, h = 11}
	_ = setup_fit_rect
	return lay
}

setup_players_visible :: proc(lay: Setup_Layout) -> (visible_rows: int, row_h: int) {
	row_h = 18
	inner_h := max(1, lay.player_buttons.y - (lay.players.y + 12))
	visible_rows = max(1, inner_h / row_h)
	return
}

setup_library_grid :: proc(panel: Rect, count: int) -> Setup_Library_Grid {
	grid: Setup_Library_Grid
	grid.inner = Rect{x = panel.x, y = panel.y + 12, w = max(1, panel.w), h = max(1, panel.h - 14)}
	grid.cols = 2 if grid.inner.w >= 180 else 1
	grid.gap = 4
	grid.cell_w = max(20, (grid.inner.w - grid.gap * (grid.cols - 1)) / grid.cols)
	grid.row_h = 18
	grid.rows_visible = max(1, grid.inner.h / grid.row_h)
	grid.total_rows = (count + grid.cols - 1) / grid.cols
	grid.max_scroll = max(0, grid.total_rows - grid.rows_visible)
	return grid
}

setup_scroll_players :: proc(app: ^UI_App, delta: int) {
	lay := setup_layout(app.canvas_w, app.canvas_h)
	visible, _ := setup_players_visible(lay)
	max_scroll := max(0, len(app.setup.players) - visible)
	app.player_scroll = clamp(app.player_scroll + delta, 0, max_scroll)
	app.dirty = true
}

setup_scroll_library :: proc(app: ^UI_App, delta: int) {
	lay := setup_layout(app.canvas_w, app.canvas_h)
	grid := setup_library_grid(lay.library, len(app.setup.side_library))
	app.library_scroll = clamp(app.library_scroll + delta, 0, grid.max_scroll)
	app.dirty = true
}

setup_draw_library_cell :: proc(app: ^UI_App, c: ^Canvas, cell: Rect, idx: int, clipped: Rect) {
	if idx < 0 || idx >= len(app.setup.side_library) { return }
	if cell.y + cell.h <= clipped.y || cell.y >= clipped.y + clipped.h { return }
	e := &app.setup.side_library[idx]
	name := e.name
	emblem := setup_library_emblem_name(e, idx)
	hot := rect_contains(cell, app.hover_x, app.hover_y)
	if hot { theme_fill(c, cell, T_HOVER) }
	icon := app_get_icon(app, emblem)
	ix := cell.x + 2
	if icon != nil {
		canvas_draw_image_scaled(c, icon, ix, cell.y + 1, 14, 14)
	} else {
		canvas_fill_rect(c, ix, cell.y + 1, 14, 14, 60, 74, 96, 255)
		col := map_side_color(i32(idx + 1))
		canvas_fill_rect(c, ix + 3, cell.y + 4, 8, 8, col[0], col[1], col[2], 255)
	}
	theme_text_clipped(c, cell, cell.x + 20, cell.y + 4, name, T_TEXT, 1.0)
	app_list_add_hot(app, rect_intersect(cell, clipped), .SetupLibraryEntry, idx, 0, name)
}

setup_clamp_scroll :: proc(app: ^UI_App, visible_rows: int) {
	rows := setup_rows_build(&app.setup)
	defer setup_rows_destroy(&rows)
	max_scroll := max(0, len(rows.rows) - visible_rows)
	if app.setup_list_scroll > max_scroll { app.setup_list_scroll = max_scroll }
	if app.setup_list_scroll < 0 { app.setup_list_scroll = 0 }
}

setup_draw_player_row :: proc(app: ^UI_App, c: ^Canvas, row: Rect, idx: int, clipped: Rect, y_offset: int, show_library: bool) {
	// Draws either a player row or a side-library entry at y_offset.
	ry := row.y + y_offset
	if ry + 16 < clipped.y || ry >= clipped.y + clipped.h { return }
	rr := Rect{x = row.x, y = ry, w = row.w, h = 17}
	selected := false
	name := ""
	emblem := ""
	flags := ""
	adv := i32(0)
	if show_library {
		if idx < 0 || idx >= len(app.setup.side_library) { return }
		e := &app.setup.side_library[idx]
		name = e.name
		emblem = setup_library_emblem_name(e, idx)
	} else {
		if idx < 0 || idx >= len(app.setup.players) { return }
		p := &app.setup.players[idx]
		selected = idx == app.setup.selected_player
		name = p.name
		emblem = setup_emblem_name_player(p)
		role := "H"
		if !p.human {
			role = "AI"
			if len(p.ai) == 0 { role = "CPU" }
			else if p.ai != "mplayer" { role = fmt.tprintf("AI:%s", p.ai) }
		}
		flags = fmt.tprintf("%s%s%s%s", role, p.active ? "" : " off", p.added ? " +" : "", "")
		adv = p.advantage
	}
	hot := rect_contains(rr, app.hover_x, app.hover_y)
	if selected { theme_fill(c, rr, T_SELECT) }
	else if hot { theme_fill(c, rr, T_HOVER) }
	if selected { canvas_stroke_rect(c, rr.x, rr.y, rr.w, rr.h, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255) }
	// Flag icon (16x16 trimmed) drawn at 14x14.
	icon := app_get_icon(app, emblem)
	ix := rr.x + 2
	if icon != nil {
		canvas_draw_image_scaled(c, icon, ix, rr.y + 1, 14, 14)
	} else {
		canvas_fill_rect(c, ix, rr.y + 1, 14, 14, 60, 74, 96, 255)
		col := map_side_color(i32(idx + 1))
		canvas_fill_rect(c, ix + 3, rr.y + 4, 8, 8, col[0], col[1], col[2], 255)
	}
	theme_text_clipped(c, rr, rr.x + 20, rr.y + 4, name, T_TEXT if !selected else T_ACCENT, 1.0)
	if !show_library {
		theme_text_clipped(c, rr, rr.x + max(rr.w - 46, 40), rr.y + 4, fmt.tprintf("%s +%d", flags, adv), T_TEXT_DIM, 1.0)
	}
	if show_library {
		app_list_add_hot(app, rr, .SetupLibraryEntry, idx, 0, name)
	} else {
		app_list_add_hot(app, rr, .SetupPlayerRow, idx, 0, name)
	}
}

setup_screen_draw :: proc(app: ^UI_App, c: ^Canvas) {
	lay := setup_layout(c.fb.width, c.fb.height)
	m := &app.setup
	// Header.
	theme_fill(c, lay.header, Theme_Color{31, 42, 62, 255})
	canvas_fill_rect(c, 0, lay.header.h - 1, lay.header.w, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
	theme_text_clipped(c, lay.header, 14, 9, "XCONQ MERCURIUS", T_TEXT, 1.8)
	sub_x := 14 + text_width("XCONQ MERCURIUS", 1.8) + 10
	theme_text_clipped(c, lay.header, sub_x, 12, "NEW GAME SETUP", T_ACCENT, 1.4)
	header_btns := [6]struct{label: string, kind: Hot_Kind}{
		{"Open", .SetupOpen}, {"Prefs", .SetupPrefs}, {"Host", .SetupHost},
		{"Join", .SetupJoin}, {"Help", .SetupHelp}, {"Quit", .SetupQuit},
	}
	hbx := lay.header.w - 18
	for i := len(header_btns) - 1; i >= 0; i -= 1 {
		b := header_btns[i]
		bw := max(38, text_width(b.label, 1.0) + 12)
		hbx -= bw + 2
		br := Rect{x = hbx, y = 7, w = bw, h = 20}
		theme_button(c, br, b.label, rect_contains(br, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, br, b.kind, 0, 0, b.label)
	}

	// Left module browser panel.
	theme_panel(c, lay.left)
	old := canvas_push_clip(c, lay.left)
	// Search field.
	theme_fill(c, lay.search, Theme_Color{15, 21, 32, 255})
	focused := app.text_focus == .SetupSearch
	canvas_stroke_rect(c, lay.search.x, lay.search.y, lay.search.w, lay.search.h, 1,
		T_ACCENT[0] if focused else T_BORDER_DIM[0],
		T_ACCENT[1] if focused else T_BORDER_DIM[1],
		T_ACCENT[2] if focused else T_BORDER_DIM[2], 255)
	if len(m.query) == 0 && !focused {
		theme_text_clipped(c, lay.search, lay.search.x + 5, lay.search.y + 7, "Search modules...", T_DISABLED, 1.0)
	}
	if focused { app_set_text(app, m.query) }
	theme_text_clipped(c, lay.search, lay.search.x + 5, lay.search.y + 7, app_text_string(app) if focused else m.query, T_TEXT, 1.0)
	if focused {
		cx := lay.search.x + 6 + text_width(app_text_string(app), 1.0)
		canvas_fill_rect(c, min(cx, lay.search.x + lay.search.w - 2), lay.search.y + 4, 1, lay.search.h - 8, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
	}
	app_list_add_hot(app, lay.search, .SetupSearch, 0, 0, "Search modules (Tab/Esc)")
	// Category selector.
	theme_button(c, lay.cat_prev, "<", rect_contains(lay.cat_prev, app.hover_x, app.hover_y), false, false)
	theme_button(c, lay.cat_next, ">", rect_contains(lay.cat_next, app.hover_x, app.hover_y), false, false)
	app_list_add_hot(app, lay.cat_prev, .SetupCategoryPrev, 0, 0, "<")
	app_list_add_hot(app, lay.cat_next, .SetupCategoryNext, 0, 0, ">")
	cat_label := fmt.tprintf("Category: %s", m.category)
	theme_text_clipped(c, Rect{x = lay.category.x + 24, y = lay.category.y, w = lay.category.w - 48, h = lay.category.h},
		lay.category.x + 26, lay.category.y + 7, cat_label, T_ACCENT, 1.0)
	// Unfinished toggle.
	box := fmt.tprintf("[%s] Show unfinished games", m.show_unfinished ? "x" : " ")
	uhot := rect_contains(lay.unfinished, app.hover_x, app.hover_y)
	if uhot { theme_fill(c, lay.unfinished, T_HOVER) }
	theme_text_clipped(c, lay.unfinished, lay.unfinished.x + 2, lay.unfinished.y + 3, box, T_TEXT, 1.0)
	app_list_add_hot(app, lay.unfinished, .SetupUnfinished, 0, 0, "unfinished")
	// Scroll buttons.
	theme_button(c, lay.scroll_up, "^", rect_contains(lay.scroll_up, app.hover_x, app.hover_y), false, len(m.catalog.entries) == 0)
	theme_button(c, lay.scroll_down, "v", rect_contains(lay.scroll_down, app.hover_x, app.hover_y), false, len(m.catalog.entries) == 0)
	app_list_add_hot(app, lay.scroll_up, .SetupScrollUp, 0, 0, "up")
	app_list_add_hot(app, lay.scroll_down, .SetupScrollDown, 0, 0, "down")
	// Module list clipped; GDL genres are headers above the historical
	// base-module -> submodule ordering.
	rows := setup_rows_build(m)
	defer setup_rows_destroy(&rows)
	row_h := 17
	visible_rows := max(1, lay.list.h / row_h)
	setup_clamp_scroll(app, visible_rows)
	old_list := canvas_push_clip(c, lay.list)
	theme_fill(c, lay.list, Theme_Color{16, 22, 33, 255})
	for vi := 0; vi < visible_rows; vi += 1 {
		ri := app.setup_list_scroll + vi
		if ri >= len(rows.rows) { break }
		row := rows.rows[ri]
		rr := Rect{x = lay.list.x, y = lay.list.y + vi * row_h, w = lay.list.w, h = row_h - 1}
		if row.kind == .Genre {
			theme_fill(c, rr, Theme_Color{22, 30, 46, 255})
			canvas_fill_rect(c, rr.x, rr.y + rr.h - 1, rr.w, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
			theme_text_clipped(c, rr, rr.x + 3, rr.y + 4, row.genre, T_ACCENT, 1.05)
			continue
		}
		e := &m.catalog.entries[row.entry_index]
		sel := e.name == m.selected
		hot := rect_contains(rr, app.hover_x, app.hover_y)
		if sel { theme_fill(c, rr, T_SELECT) }
		else if hot { theme_fill(c, rr, T_HOVER) }
		title := e.title
		if !gdl.catalog_entry_is_finished(e) { title = fmt.tprintf("%s ~", title) }
		// Children are indented beneath their base module and prefixed with '-'.
		indent := 10 if row.is_submodule else 0
		label := fmt.tprintf("%s (%s)", title, e.name)
		if row.is_submodule { label = fmt.tprintf("- %s", label) }
		theme_text_clipped(c, rr, rr.x + 3 + indent, rr.y + 4, label, T_TEXT if !sel else T_ACCENT, 1.0)
		// Only the visible portion of the row is clickable; clip-aware hot rect.
		app_list_add_hot(app, rect_intersect(rr, lay.list), .SetupModule, row.entry_index, 0, e.name)
	}
	canvas_pop_clip(c, old_list)
	canvas_pop_clip(c, old)

	// Right details panel.
	theme_panel(c, lay.right)
	oldr := canvas_push_clip(c, lay.right)
	// Preview panel: image is explicitly clipped to preview rect.
	theme_fill(c, lay.preview, Theme_Color{8, 12, 18, 255})
	canvas_stroke_rect(c, lay.preview.x, lay.preview.y, lay.preview.w, lay.preview.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	old_prev := canvas_push_clip(c, lay.preview)
	if app.preview_valid && app.preview_img.width > 0 && app.preview_img.height > 0 {
		avail_w := max(1, lay.preview.w - 8)
		avail_h := max(1, lay.preview.h - 8)
		scale := min(f32(avail_w) / f32(app.preview_img.width), f32(avail_h) / f32(app.preview_img.height))
		dw := max(1, int(f32(app.preview_img.width) * scale))
		dh := max(1, int(f32(app.preview_img.height) * scale))
		dx := lay.preview.x + (lay.preview.w - dw) / 2
		dy := lay.preview.y + (lay.preview.h - dh) / 2
		canvas_draw_image_scaled(c, &app.preview_img, dx, dy, dw, dh)
	} else {
		theme_text_clipped(c, lay.preview, lay.preview.x + 8, lay.preview.y + 8, "No preview image", T_TEXT_DIM, 1.1)
	}
	app_list_add_hot(app, lay.preview, .None, 0, 0, "preview")
	canvas_pop_clip(c, old_prev)
	// Caption line.
	entry := setup_entry_by_name(m, m.selected)
	cap := ""
	if entry != nil {
		cap = fmt.tprintf("%s  |  %s  |  v%s%s", entry.title, entry.genre,
			entry.version, "" if gdl.catalog_entry_is_finished(entry) else " (unfinished)")
	} else {
		cap = "No module selected"
	}
	theme_text_clipped(c, lay.caption, lay.caption.x + 2, lay.caption.y + 2, cap, T_ACCENT, 1.05)

	// Info box.
	theme_fill(c, lay.info, T_PANEL_LIGHT)
	canvas_stroke_rect(c, lay.info.x, lay.info.y, lay.info.w, lay.info.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	iy := lay.info.y + 4
	if len(m.preview_error) > 0 {
		theme_text_clipped(c, lay.info, lay.info.x + 5, iy, fmt.tprintf("Error: %s", m.preview_error), T_RED, 1.0)
	} else if entry != nil {
		theme_text_clipped(c, lay.info, lay.info.x + 5, iy, fmt.tprintf("%s (%s)", entry.title, entry.name), T_TEXT, 1.1)
		iy += 12
		// Wrap blurb by splitting into clipped chunks of characters (UTF-8 safe
		// enough for ASCII classic library; content is clipped by rect anyway).
		blurb := entry.blurb
		max_chars := max(8, (lay.info.w - 10) / 7)
		li := 0
		start := 0
		for i := 0; i <= len(blurb) && iy < lay.info.y + lay.info.h - 8; i += 1 {
			if i == len(blurb) || blurb[i] == '\n' || i - start >= max_chars {
				// Try to break at last space for readability.
				end := i
				if i < len(blurb) && blurb[i] != '\n' {
					j := i - 1
					for j > start && blurb[j] != ' ' { j -= 1 }
					if j > start { end = j; i = j }
				}
				theme_text_clipped(c, lay.info, lay.info.x + 5, iy, blurb[start:end], T_TEXT_DIM, 1.0)
				iy += 11
				start = i + 1
				li += 1
				if li > 3 { break }
			}
		}
	}

	// Variants / world size.
	theme_text_clipped(c, lay.variants, lay.variants.x, lay.variants.y, "VARIANTS / WORLD", T_ACCENT, 1.05)
	vy := lay.variants.y + 13
	vx := lay.variants.x
	if entry != nil {
		world_reserved := 17 if m.supports_world_size else 0
		variant_bottom := lay.variants.y + lay.variants.h - 2 - world_reserved
		// Unified checkbox rows (custom and system variants) with display
		// names; use multiple columns when the panel is wide enough.
		cols := 1
		if lay.variants.w >= 560 { cols = 3 }
		else if lay.variants.w >= 360 { cols = 2 }
		col_w := max(20, lay.variants.w / cols)
		row_h := 13
		rows_avail := max(1, (variant_bottom - vy) / row_h)
		for &t, ti in m.bool_toggles {
			row_i := ti / cols
			col_i := ti % cols
			if row_i >= rows_avail { break }
			row := Rect{
				x = lay.variants.x + col_i * col_w,
				y = vy + row_i * row_h,
				w = col_w - 2, h = row_h,
			}
			hot := rect_contains(row, app.hover_x, app.hover_y)
			if hot { theme_fill(c, row, T_HOVER) }
			label := fmt.tprintf("[%s] %s", t.value ? "x" : " ", t.label)
			theme_text_clipped(c, row, row.x + 2, row.y + 2, label, T_TEXT, 1.0)
			app_list_add_hot(app, row, .SetupVariant, ti, 0, t.key)
		}
		_ = vx
		// World-size controls: compact per-field controls adjacent to editable
		// values, with fine +/-1 and coarse +/-10 steps.
		if m.supports_world_size {
			wy := lay.variants.y + lay.variants.h - 17
			if wy > lay.variants.y + 14 {
				labels := [3]string{"W", "H", "C"}
				if lay.variants.w >= 560 {
					labels = [3]string{"Width", "Height", "Circ"}
				}
				fields := [3]struct{label: string, field: int, dec: Hot_Kind, inc: Hot_Kind}{
					{labels[0], 0, .SetupWorldWidthDown, .SetupWorldWidthUp},
					{labels[1], 1, .SetupWorldHeightDown, .SetupWorldHeightUp},
					{labels[2], 2, .SetupWorldCircDown, .SetupWorldCircUp},
				}
				bx := lay.variants.x
				for f in fields {
					lw := text_width(f.label, 1.0)
					theme_text_clipped(c, Rect{x = bx, y = wy, w = lw + 3, h = 16}, bx + 1, wy + 5, f.label, T_ACCENT, 1.0)
					bx += lw + 4
					coarse_dec := Rect{x = bx, y = wy + 1, w = 26, h = 14}
					theme_button(c, coarse_dec, "-10", rect_contains(coarse_dec, app.hover_x, app.hover_y), false, false)
					app_list_add_hot(app, coarse_dec, .SetupWorldStep, f.field, -10, f.label)
					bx += 27
					fine_dec := Rect{x = bx, y = wy + 1, w = 14, h = 14}
					theme_button(c, fine_dec, "-", rect_contains(fine_dec, app.hover_x, app.hover_y), false, false)
					app_list_add_hot(app, fine_dec, f.dec, f.field, 0, f.label)
					bx += 15
					value_rect := Rect{x = bx, y = wy + 1, w = 36, h = 14}
					focus := setup_world_focus_for_field(f.field)
					if app.text_focus == focus {
						theme_fill(c, value_rect, Theme_Color{15, 21, 32, 255})
						canvas_stroke_rect(c, value_rect.x, value_rect.y, value_rect.w, value_rect.h, 1,
							T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
						txt := app_text_string(app)
						if app.text_select_all && len(txt) > 0 {
							sel_w := min(text_width(txt, 1.0) + 4, value_rect.w - 4)
							canvas_fill_rect(c, value_rect.x + 2, value_rect.y + 2, sel_w, value_rect.h - 4,
								T_SELECT[0], T_SELECT[1], T_SELECT[2], 255)
						}
						theme_text_clipped(c, value_rect, value_rect.x + 4, value_rect.y + 4, txt, T_TEXT, 1.0)
						cursor_x := min(value_rect.x + 5 + text_width(txt, 1.0), value_rect.x + value_rect.w - 2)
						canvas_fill_rect(c, cursor_x, value_rect.y + 3, 1, value_rect.h - 6, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
					} else {
						theme_button(c, value_rect, fmt.tprintf("%d", setup_world_get(m, f.field)),
							rect_contains(value_rect, app.hover_x, app.hover_y), false, false)
					}
					app_list_add_hot(app, value_rect, .SetupWorldValue, f.field, 0, f.label)
					bx += 37
					fine_inc := Rect{x = bx, y = wy + 1, w = 14, h = 14}
					theme_button(c, fine_inc, "+", rect_contains(fine_inc, app.hover_x, app.hover_y), false, false)
					app_list_add_hot(app, fine_inc, f.inc, f.field, 0, f.label)
					bx += 15
					coarse_inc := Rect{x = bx, y = wy + 1, w = 26, h = 14}
					theme_button(c, coarse_inc, "+10", rect_contains(coarse_inc, app.hover_x, app.hover_y), false, false)
					app_list_add_hot(app, coarse_inc, .SetupWorldStep, f.field, 10, f.label)
					bx += 33
				}
			}
		}
	}

	// Player / side list panel.
	old_pl := canvas_push_clip(c, lay.players)
	theme_fill(c, lay.players, Theme_Color{14, 20, 30, 255})
	visible, player_row_h := setup_players_visible(lay)
	max_player_scroll := max(0, len(m.players) - visible)
	app.player_scroll = clamp(app.player_scroll, 0, max_player_scroll)
	theme_text_clipped(c, Rect{x = lay.players.x, y = lay.players.y, w = max(10, lay.players.w - 30), h = 12},
		lay.players.x, lay.players.y, "SIDES / PLAYERS", T_ACCENT, 1.05)
	players_up := app.player_scroll > 0
	players_down := app.player_scroll < max_player_scroll
	theme_button(c, lay.players_scroll_up, "^", rect_contains(lay.players_scroll_up, app.hover_x, app.hover_y), false, !players_up)
	theme_button(c, lay.players_scroll_down, "v", rect_contains(lay.players_scroll_down, app.hover_x, app.hover_y), false, !players_down)
	app_list_add_hot(app, lay.players_scroll_up, .SetupPlayerScrollUp, 0, 0, "players up")
	app_list_add_hot(app, lay.players_scroll_down, .SetupPlayerScrollDown, 0, 0, "players down")
	player_list_clip := Rect{x = lay.players.x, y = lay.players.y + 12, w = lay.players.w, h = max(1, lay.player_buttons.y - (lay.players.y + 12))}
	old_pl_list := canvas_push_clip(c, player_list_clip)
	for i := 0; i < visible; i += 1 {
		pi := app.player_scroll + i
		if pi >= len(m.players) { break }
		setup_draw_player_row(app, c, Rect{x = lay.players.x, y = lay.players.y + 12, w = lay.players.w, h = lay.players.h - 12}, pi, player_list_clip, i * player_row_h, false)
	}
	canvas_pop_clip(c, old_pl_list)
	canvas_pop_clip(c, old_pl)

	// Side identity library: scrollable multi-column grid of all module sides.
	old_lib := canvas_push_clip(c, lay.library)
	theme_fill(c, lay.library, Theme_Color{14, 20, 30, 255})
	grid := setup_library_grid(lay.library, len(m.side_library))
	app.library_scroll = clamp(app.library_scroll, 0, grid.max_scroll)
	theme_text_clipped(c, Rect{x = lay.library.x, y = lay.library.y, w = max(10, lay.library.w - 30), h = 12},
		lay.library.x, lay.library.y, "SELECT SIDE / FLAGS", T_ACCENT, 1.05)
	lib_up := app.library_scroll > 0
	lib_down := app.library_scroll < grid.max_scroll
	theme_button(c, lay.library_scroll_up, "^", rect_contains(lay.library_scroll_up, app.hover_x, app.hover_y), false, !lib_up)
	theme_button(c, lay.library_scroll_down, "v", rect_contains(lay.library_scroll_down, app.hover_x, app.hover_y), false, !lib_down)
	app_list_add_hot(app, lay.library_scroll_up, .SetupLibraryScrollUp, 0, 0, "library up")
	app_list_add_hot(app, lay.library_scroll_down, .SetupLibraryScrollDown, 0, 0, "library down")
	old_lib_list := canvas_push_clip(c, grid.inner)
	for row_i := 0; row_i < grid.rows_visible; row_i += 1 {
		for col := 0; col < grid.cols; col += 1 {
			li := (app.library_scroll + row_i) * grid.cols + col
			if li >= len(m.side_library) { break }
			cell := Rect{
				x = grid.inner.x + col * (grid.cell_w + grid.gap),
				y = grid.inner.y + row_i * grid.row_h,
				w = grid.cell_w, h = grid.row_h - 1,
			}
			setup_draw_library_cell(app, c, cell, li, grid.inner)
		}
	}
	canvas_pop_clip(c, old_lib_list)
	canvas_pop_clip(c, old_lib)

	// Player action buttons.
	pb := lay.player_buttons
	role_label := "Human"
	if m.selected_player >= 0 && m.selected_player < len(m.players) && !m.players[m.selected_player].human {
		role_label = "Role"
	}
	btn_defs := [8]struct{label: string, w: int}{
		{role_label, 43}, {"Exch", 36}, {"Rand", 36}, {"Rename", 50}, {"+Side", 43}, {"Remove", 50}, {"Adv-", 36}, {"Adv+", 36},
	}
	bx := pb.x
	selected_ok := m.selected_player >= 0 && m.selected_player < len(m.players)
	btn_gap := 2
	total_btn_w := 0
	for b in btn_defs { total_btn_w += b.w }
	if total_btn_w + btn_gap * (len(btn_defs) - 1) > pb.w { btn_gap = 1 }
	for b, bi in btn_defs {
		if bx + b.w > pb.x + pb.w { break }
		br := Rect{x = bx, y = pb.y + 1, w = b.w, h = 18}
		theme_button(c, br, b.label, rect_contains(br, app.hover_x, app.hover_y), false, !selected_ok)
		hot_kind: Hot_Kind = .None
		switch bi {
		case 0: hot_kind = .SetupRole
		case 1: hot_kind = .SetupExchange
		case 2: hot_kind = .SetupRandomName
		case 3: hot_kind = .SetupRename
		case 4: hot_kind = .SetupAddSide
		case 5: hot_kind = .SetupRemoveSide
		case 6: hot_kind = .SetupAdvDown
		case 7: hot_kind = .SetupAdvUp
		}
		app_list_add_hot(app, br, hot_kind, m.selected_player, 0, b.label)
		bx += b.w + btn_gap
	}

	// Start Game button.
	valid := setup_selected_valid(m)
	sh := rect_contains(lay.start, app.hover_x, app.hover_y)
	theme_button(c, lay.start, "Start Game", sh, valid, false)
	app_list_add_hot(app, lay.start, .SetupStart, 0, 0, "Start Game")
	canvas_pop_clip(c, oldr)

	// Footer.
	theme_fill(c, lay.footer, T_FOOTER)
	canvas_fill_rect(c, 0, lay.footer.y, lay.footer.w, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	right_hint := "Esc quits setup"
	right_w := text_width(right_hint, 1.0)
	right_x := lay.footer.w - right_w - 8
	left_full := "Click module  |  Tab search  |  Up/Down select  |  Wheel/^/v scroll  |  Start Game"
	left_short := "Click module | Search | Start Game"
	left_hint := left_full
	if text_width(left_full, 1.0) + 16 + right_w + 8 > lay.footer.w {
		left_hint = left_short
	}
	left_clip := Rect{x = 0, y = lay.footer.y, w = max(1, right_x - 8), h = lay.footer.h}
	theme_text_clipped(c, left_clip, 8, lay.footer.y + 6, left_hint, T_TEXT_DIM, 1.0)
	theme_text_clipped(c, lay.footer, right_x, lay.footer.y + 6, right_hint, T_TEXT_DIM, 1.0)
}
