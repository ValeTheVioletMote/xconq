package ui

import "core:fmt"
import "core:strings"

import "mercurius:engine"
import "mercurius:gdl"

Game_Layout :: struct {
	menubar:  Rect,
	map_rect: Rect,
	panel:    Rect,
	status:   Rect,
	card:     Rect,
	actions:  Rect,
	sideinfo: Rect,
	notices:  Rect,
	design:   Rect,
	endturn:  Rect,
}

game_layout :: proc(w, h: int) -> Game_Layout {
	lay: Game_Layout
	lay.menubar = Rect{x = 0, y = 0, w = w, h = 24}
	lay.status = Rect{x = 0, y = h - 22, w = w, h = 22}
	panel_w := clamp(w * 27 / 100, 190, 290)
	if w < 640 { panel_w = max(150, w * 32 / 100) }
	panel_x := w - panel_w
	content_y := 26
	content_h := max(40, h - 50)
	lay.panel = Rect{x = panel_x, y = content_y, w = panel_w - 2, h = content_h}
	lay.map_rect = Rect{x = 2, y = content_y, w = max(10, panel_x - 4), h = content_h}
	px := lay.panel.x + 6
	pw := lay.panel.w - 12
	y := lay.panel.y + 4
	lay.endturn = Rect{x = px, y = y, w = pw, h = 22}
	y += 26
	card_h := clamp(lay.panel.h * 24 / 100, 72, 150)
	lay.card = Rect{x = px, y = y, w = pw, h = card_h}
	y += card_h + 4
	side_h := clamp(lay.panel.h * 18 / 100, 42, 100)
	lay.sideinfo = Rect{x = px, y = y, w = pw, h = side_h}
	y += side_h + 4
	design_h := 54
	if lay.panel.h > 420 { design_h = 38 }
	notices_h := clamp(lay.panel.h * 16 / 100, 48, 100)
	lay.notices = Rect{x = px, y = lay.panel.y + lay.panel.h - notices_h - 4, w = pw, h = notices_h}
	actions_bottom := lay.notices.y - 4
	if actions_bottom < y + 40 { actions_bottom = lay.panel.y + lay.panel.h - 4 }
	lay.actions = Rect{x = px, y = y, w = pw, h = max(20, actions_bottom - y)}
	lay.design = Rect{x = px, y = lay.panel.y + lay.panel.h - notices_h - 4, w = pw, h = design_h}
	_ = design_h
	return lay
}

app_game_map_rect :: proc(app: ^UI_App, w, h: int) -> Rect {
	_ = app
	return game_layout(w, h).map_rect
}

game_draw_menubar :: proc(app: ^UI_App, c: ^Canvas, menubar: Rect) {
	theme_fill(c, menubar, Theme_Color{31, 42, 62, 255})
	canvas_fill_rect(c, 0, menubar.h - 1, menubar.w, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
	x := 6
	bar_rects: [9]Rect
	for mi := 0; mi < len(CLASSIC_MENU_TITLES); mi += 1 {
		title := CLASSIC_MENU_TITLES[mi]
		tw := text_width(title, 1.15) + 12
		r := Rect{x = x, y = 2, w = tw, h = 20}
		bar_rects[mi] = r
		hot := rect_contains(r, app.hover_x, app.hover_y)
		if app.menu_open == mi || hot {
			theme_fill(c, r, T_SELECT if app.menu_open == mi else T_HOVER)
		}
		theme_text_clipped(c, r, r.x + 6, r.y + 6, title, T_TEXT if app.menu_open != mi else T_ACCENT, 1.15)
		app_list_add_hot(app, r, .MenuBar, mi, 0, title)
		x += tw + 1
	}
	if app.menu_open >= 0 && app.menu_open < len(CLASSIC_MENU_TITLES) {
		items := menu_items(app.menu_open)
		if len(items) > 0 {
			maxw := 120
			for it in items {
				w := text_width(it.label, 1.15) + 28
				if it.shortcut != "" { w += text_width(it.shortcut, 1.0) + 12 }
				if w > maxw { maxw = w }
			}
			rx := bar_rects[app.menu_open].x
			if rx + maxw > c.fb.width - 4 { rx = c.fb.width - maxw - 4 }
			if rx < 2 { rx = 2 }
			ry := 24
			rh := len(items) * 16 + 4
			panel := Rect{x = rx, y = ry, w = maxw, h = rh}
			theme_panel(c, panel, Theme_Color{26, 35, 52, 255})
			for it, ii in items {
				ir := Rect{x = rx + 2, y = ry + 2 + ii * 16, w = maxw - 4, h = 15}
				hot := rect_contains(ir, app.hover_x, app.hover_y)
				if hot { theme_fill(c, ir, T_SELECT) }
				theme_text_clipped(c, ir, ir.x + 5, ir.y + 4, it.label, T_TEXT if !hot else T_ACCENT, 1.15)
				if it.shortcut != "" {
					sw := text_width(it.shortcut, 1.0)
					theme_text_clipped(c, ir, ir.x + ir.w - sw - 5, ir.y + 5, it.shortcut, T_TEXT_DIM, 1.0)
				}
				app_list_add_hot(app, ir, .MenuItem, int(it.action), 0, it.label)
			}
		}
	}
}

game_screen_draw :: proc(app: ^UI_App, c: ^Canvas) {
	g := &app.game
	lay := game_layout(c.fb.width, c.fb.height)
	if g.has_rt && !g.proj_valid { _ = app_game_refresh(app) }
	// Map viewport.
	render_map_to_canvas(app, c, lay.map_rect)
	canvas_stroke_rect(c, lay.map_rect.x, lay.map_rect.y, lay.map_rect.w, lay.map_rect.h, 1, T_BORDER[0], T_BORDER[1], T_BORDER[2], 255)
	// Map focus viewport may be smaller than map; draw simple scrollbars/edges.
	if g.has_rt && g.proj_valid {
		// Draw map legend/status watermark for selected/fog modes.
		if g.design_mode {
			theme_text_clipped(c, lay.map_rect, lay.map_rect.x + 6, lay.map_rect.y + 4, "DESIGN MODE", T_ACCENT, 1.4)
		}
	}

	game_draw_menubar(app, c, lay.menubar)

	// Right side panel (clipped).
	if g.design_mode && lay.notices.h > 76 {
		lay.design = Rect{x = lay.notices.x, y = lay.notices.y + lay.notices.h - 54,
			w = lay.notices.w, h = 54}
		lay.notices.h -= 58
	}
	old := canvas_push_clip(c, lay.panel)
	theme_panel(c, lay.panel)
	px := lay.panel.x + 6
	pw := lay.panel.w - 12
	// End Turn button + turn/side context.
	turn := i32(0)
	if g.has_rt { turn = i32(engine.init_globals_get_int(&g.rt.st, "turn")) }
	if app.net.connected {
		turn = app.net.turn
		et_label := fmt.tprintf("End Turn (side %d)  T%d [NET]", app.net.assigned_side, turn)
		theme_button(c, lay.endturn, et_label, rect_contains(lay.endturn, app.hover_x, app.hover_y), false, !g.has_rt)
		app_list_add_hot(app, lay.endturn, .GameEndTurn, 0, 0, "End Turn")
	} else {
		et_label := fmt.tprintf("End Turn (side %d)  T%d", g.viewer_side, turn)
		theme_button(c, lay.endturn, et_label, rect_contains(lay.endturn, app.hover_x, app.hover_y), false, !g.has_rt)
		app_list_add_hot(app, lay.endturn, .GameEndTurn, 0, 0, "End Turn")
	}

	// Selected unit card.
	theme_fill(c, lay.card, T_PANEL_LIGHT)
	canvas_stroke_rect(c, lay.card.x, lay.card.y, lay.card.w, lay.card.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	theme_text_clipped(c, lay.card, lay.card.x + 5, lay.card.y + 4, "SELECTED UNIT", T_ACCENT, 1.15)
	unit_y := lay.card.y + 17
	if g.has_rt && g.selected_unit > 0 {
		q := app_selected_query(app)
		if q.found {
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y, fmt.tprintf("#%d %s", q.id, q.utype_name), T_TEXT, 1.15)
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 12, fmt.tprintf("side=%d x=%d y=%d z=%d", q.side_id, q.x, q.y, q.z), T_TEXT_DIM, 1.0)
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 24, fmt.tprintf("hp=%d acp=%d/%d", q.hp, q.acp, q.init_acp), T_TEXT, 1.0)
			plan_name := q.plan_type_name
			if len(plan_name) == 0 { plan_name = "?" }
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 36, fmt.tprintf("plan=%s tasks=%d %s", plan_name, q.task_count,
				q.asleep ? "asleep" : ""), T_TEXT_DIM, 1.0)
			if q.from_view && !q.actor_present {
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 48, "foreign/visible view only", T_TEXT_DIM, 1.0)
			}
			if app.net.connected {
				line := fmt.tprintf("net side=%d turn=%d v=%d", app.net.assigned_side,
					app.net.turn, app.net.state_version)
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 48, line, T_TEXT_DIM, 0.95)
			} else {
				details := engine.runtime_ui_unit_detail_text(&g.rt, g.viewer_side, g.selected_unit)
				dy := unit_y + 48
				theme_text_clipped(c, lay.card, lay.card.x + 5, dy, details, T_TEXT_DIM, 0.95)
				delete(details)
			}
		}
	} else {
		theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y, "Click a unit on the map", T_TEXT_DIM, 1.05)
		theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 13, "or Find Unit to select.", T_TEXT_DIM, 1.05)
	}

	// Side status summary.
	theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, lay.sideinfo.y, "SIDES", T_ACCENT, 1.1)
	if app.net.connected {
		sy := lay.sideinfo.y + 12
		net_lines := [5]string{
			fmt.tprintf("side=%d player=%d", app.net.assigned_side, app.net.player_id),
			fmt.tprintf("turn=%d version=%d", app.net.turn, app.net.state_version),
			fmt.tprintf("server=%s:%d", app.net.host, app.net.port),
			app.net.is_host ? "role=host" : "role=client",
			len(app.net.resume_token) > 0 ? "resume token saved" : "no resume token",
		}
		for line in net_lines {
			theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, sy, line,
				T_TEXT if app.net.is_host else T_TEXT_DIM, 1.0)
			sy += 11
		}
	} else if g.has_rt {
		rows := engine.runtime_ui_side_statuses(&g.rt)
		sy := lay.sideinfo.y + 12
		limit := max(1, (lay.sideinfo.h - 12) / 11)
		for &r, i in rows {
			if i >= limit { break }
			line := fmt.tprintf("s%d %s %s %s score=%d %s", r.id, r.name,
				r.human ? "H" : (r.ai ? "AI" : "CPU"),
				r.finished ? "fin" : "act", r.score,
				len(r.advance_name) > 0 ? r.advance_name : "")
			col := T_ACCENT if r.id == g.viewer_side else T_TEXT_DIM
			theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, sy, line, col, 1.0)
			sy += 11
		}
		engine.runtime_ui_side_statuses_destroy(rows)
	}

	// Action offers for selected unit (structured engine-offered targets/args).
	theme_text_clipped(c, lay.actions, lay.actions.x, lay.actions.y,
		g.target_kind >= 0 ? "CHOOSE TARGET (Esc cancels)" : (app.net.connected ? "NETWORK PLAY" : "ACTIONS"), T_ACCENT, 1.1)
	ay := lay.actions.y + 13
	if app.net.connected {
		hints := [6]string{
			"Click own unit to select.",
			"Click cell to move selected unit.",
			"Click enemy to attack (if able).",
			"End Turn finishes your side.",
			"FILE > Chat for network chat.",
			"FILE > Reconnect uses saved token.",
		}
		for line in hints {
			if ay > lay.actions.y + lay.actions.h - 8 { break }
			theme_text_clipped(c, lay.actions, lay.actions.x, ay, line, T_TEXT_DIM, 1.0)
			ay += 12
		}
	} else if g.has_rt && g.selected_unit > 0 {
		if !g.offers_valid { app_refresh_offers(app) }
		shown := 0
		max_rows := max(1, (lay.actions.h - 14) / 14)
		for &offer, i in g.action_offers {
			if !offer.available { continue }
			if shown >= max_rows { break }
			ar := Rect{x = lay.actions.x, y = ay, w = lay.actions.w, h = 13}
			hot := rect_contains(ar, app.hover_x, app.hover_y)
			if hot { theme_fill(c, ar, T_HOVER) }
			if g.target_kind == offer.kind {
				theme_fill(c, ar, T_SELECT)
			}
			label := offer.name
			if offer.target_mode != .None && g.target_kind == offer.kind {
				label = fmt.tprintf("%s ...", offer.name)
			}
			theme_text_clipped(c, ar, ar.x + 3, ar.y + 3, label, T_GREEN if hot else T_TEXT, 1.0)
			app_list_add_hot(app, ar, .GameAction, i, 0, offer.name)
			ay += 14
			shown += 1
		}
		if shown == 0 {
			theme_text_clipped(c, lay.actions, lay.actions.x, ay, "(no legal actions)", T_TEXT_DIM, 1.0)
		}
	} else {
		theme_text_clipped(c, lay.actions, lay.actions.x, ay, "Select a unit to list actions.", T_TEXT_DIM, 1.0)
	}

	// Design mode palette (when enabled).
	if g.design_mode && g.has_rt {
		dr := lay.design
		theme_fill(c, dr, Theme_Color{24, 38, 54, 255})
		canvas_stroke_rect(c, dr.x, dr.y, dr.w, dr.h, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
		if len(g.rt.st.terrain.rows) > 0 {
			ti := clamp(g.design_terrain, 0, len(g.rt.st.terrain.rows) - 1)
			tr := Rect{x = dr.x + 4, y = dr.y + 4, w = 70, h = 18}
			theme_button(c, tr, "Terr<", rect_contains(tr, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, tr, .DesignTerrain, g.design_terrain - 1, 0, "terrain")
			theme_text_clipped(c, dr, tr.x + tr.w + 4, dr.y + 8, g.rt.st.terrain.rows[ti].name, T_TEXT, 1.0)
			tr2 := Rect{x = dr.x + dr.w - 50, y = dr.y + 4, w = 44, h = 18}
			theme_button(c, tr2, "Terr>", rect_contains(tr2, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, tr2, .DesignTerrain, g.design_terrain + 1, 0, "terrain")
		}
		if len(g.rt.st.units_def.rows) > 0 && dr.h >= 54 {
			ui := clamp(g.design_unit, 0, len(g.rt.st.units_def.rows) - 1)
			ur := Rect{x = dr.x + 4, y = dr.y + 28, w = 90, h = 18}
			theme_button(c, ur, "Place Unit", rect_contains(ur, app.hover_x, app.hover_y), g.design_place, false)
			app_list_add_hot(app, ur, .DesignPlace, 0, 0, "place")
			theme_text_clipped(c, dr, ur.x + ur.w + 4, dr.y + 32, g.rt.st.units_def.rows[ui].name, T_TEXT, 1.0)
			ur2 := Rect{x = dr.x + dr.w - 50, y = dr.y + 28, w = 44, h = 18}
			theme_button(c, ur2, "Unit>", rect_contains(ur2, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, ur2, .DesignUnit, g.design_unit + 1, 0, "unit")
		}
		// Reposition notices downward to avoid overlap when design panel visible.
	}

	// Notices / event log.
	nr := lay.notices
	theme_fill(c, nr, Theme_Color{18, 24, 36, 255})
	canvas_stroke_rect(c, nr.x, nr.y, nr.w, nr.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	theme_text_clipped(c, nr, nr.x + 4, nr.y + 3, "NOTICES / LOG", T_ACCENT, 1.0)
	ny := nr.y + 15
	lines: [dynamic]string
	defer delete(lines)
	if g.has_rt {
		if g.proj_valid {
			for n in g.proj.notices { append(&lines, n) }
		}
		for l in g.log_lines { append(&lines, l) }
	}
	max_lines := max(1, (nr.h - 17) / 10)
	if app.pref_notice_verbosity == 0 {
		max_lines = min(max_lines, 4)
	} else if app.pref_notice_verbosity >= 2 {
		max_lines = max(1, (nr.h - 17) / 8)
	}
	start := max(0, len(lines) - max_lines - app.notice_scroll)
	for i := start; i < len(lines) && ny < nr.y + nr.h - 4; i += 1 {
		theme_text_clipped(c, nr, nr.x + 4, ny, lines[i], T_TEXT_DIM, 1.0)
		ny += 10
	}

	canvas_pop_clip(c, old)

	if g.has_rt && engine.runtime_turn_loop_active(&g.rt) {
		overlay := Rect{x = lay.map_rect.x + lay.map_rect.w / 2 - 150,
			y = lay.map_rect.y + lay.map_rect.h / 2 - 18, w = 300, h = 36}
		theme_panel(c, overlay, Theme_Color{18, 28, 46, 235})
		theme_text_clipped(c, overlay, overlay.x + 14, overlay.y + 11,
			"Resolving turn / AI...", T_ACCENT, 1.2)
	}

	// Hover tooltip for map cells (only outside modal/menu states).
	if g.has_rt && g.proj_valid && app.dialog == .None && app.menu_open < 0 &&
		app.hover_x >= lay.map_rect.x && app.hover_x < lay.map_rect.x + lay.map_rect.w &&
		app.hover_y >= lay.map_rect.y && app.hover_y < lay.map_rect.y + lay.map_rect.h {
		tx, ty, ok := app_map_tile_at(app, lay.map_rect, app.hover_x, app.hover_y)
		if ok {
			tip := engine.runtime_ui_cell_tooltip(&g.rt, &g.proj, tx, ty)
			defer delete(tip)
			tw := min(lay.map_rect.w - 8, max(120, text_width(tip, 1.0) + 16))
			tr := Rect{x = clamp(app.hover_x + 12, lay.map_rect.x + 2, lay.map_rect.x + lay.map_rect.w - tw - 2),
				y = clamp(app.hover_y + 18, lay.map_rect.y + 2, lay.map_rect.y + lay.map_rect.h - 22), w = tw, h = 18}
			theme_panel(c, tr, Theme_Color{20, 30, 46, 235})
			theme_text_clipped(c, tr, tr.x + 6, tr.y + 5, tip, T_TEXT, 1.0)
		}
	}

	// Status/footer.
	theme_fill(c, lay.status, T_FOOTER)
	canvas_fill_rect(c, 0, lay.status.y, lay.status.w, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	status_line := g.status
	if len(status_line) == 0 { status_line = "Ready" }
	theme_text_clipped(c, lay.status, 6, lay.status.y + 6, status_line, T_TEXT, 1.1)
	help := "F1 help | G grid | C coords | +/- zoom | Tab unit | F end turn | Esc cancel"
	theme_text_clipped(c, lay.status, max(320, lay.status.w - text_width(help, 1.0) - 8), lay.status.y + 6, help, T_TEXT_DIM, 1.0)
}


// Convert a world cell to a canvas click point and run the normal map-click
// input path. Used by deterministic UI script/snapshot tests.
ui_app_click_cell :: proc(app: ^UI_App, tx, ty: i32) {
	if !app.game.has_rt || !app.game.proj_valid { return }
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	px, py: int
	if app.game.options.isometric {
		px, py = map_iso_cell_center(lr, &app.game.mapview, int(tx), int(ty), int(app.game.rt.st.area.height))
	} else {
		ww := int(app.game.rt.st.area.width)
		wh := int(app.game.rt.st.area.height)
		hw := app.game.mapview.tile_size
		if hw <= 0 { return }
		px, py = map_view_cell_screen(&app.game.mapview, lr, int(tx), int(ty), wh)
		if app.game.rt.st.area.xwrap && ww > 0 {
			period := ww * hw
			if period > 0 {
				off := ((px - lr.x) % period + period) % period
				if off >= lr.w && lr.w < period && off - period + hw > 0 {
					off -= period
				}
				px = lr.x + off
			}
		}
	}
	app_game_map_click(app, px, py)
}
