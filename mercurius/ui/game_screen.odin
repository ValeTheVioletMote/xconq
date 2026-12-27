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
	units:    Rect,
	actions:  Rect,
	sideinfo: Rect,
	notices:  Rect,
	design:   Rect,
	endturn:  Rect,
	controls: Rect,
	minimap:  Rect,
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
	controls_w := 34 if w >= 520 else 28
	lay.controls = Rect{x = 2, y = content_y, w = controls_w, h = content_h}
	map_x := lay.controls.x + controls_w + 3
	lay.map_rect = Rect{x = map_x, y = content_y, w = max(10, panel_x - map_x - 3), h = content_h}
	mm_w := clamp(lay.map_rect.w / 4, 72, 132)
	mm_h := clamp(lay.map_rect.h / 6, 52, 96)
	if lay.map_rect.w < 160 || lay.map_rect.h < 120 {
		lay.minimap = Rect{}
	} else {
		lay.minimap = Rect{x = lay.map_rect.x + lay.map_rect.w - mm_w - 4,
			y = lay.map_rect.y + lay.map_rect.h - mm_h - 4, w = mm_w, h = mm_h}
	}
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
	units_h := clamp(lay.panel.h * 14 / 100, 54, 84)
	lay.units = Rect{x = px, y = y, w = pw, h = units_h}
	y += units_h + 4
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

game_minimap_inner_rect :: proc(mm: Rect, world_w, world_h: int) -> Rect {
	if mm.w <= 4 || mm.h <= 4 || world_w <= 0 || world_h <= 0 { return Rect{} }
	scale := min(f32(mm.w - 4) / f32(world_w), f32(mm.h - 4) / f32(world_h))
	iw := max(1, int(f32(world_w) * scale))
	ih := max(1, int(f32(world_h) * scale))
	return Rect{x = mm.x + (mm.w - iw) / 2, y = mm.y + (mm.h - ih) / 2, w = iw, h = ih}
}

game_minimap_cell_at :: proc(app: ^UI_App, mm: Rect, px, py: int) -> (x, y: i32, ok: bool) {
	g := &app.game
	if !g.has_rt || !g.proj_valid || !rect_contains(mm, px, py) { return 0, 0, false }
	world_w := int(g.proj.geometry.width)
	world_h := int(g.proj.geometry.height)
	inner := game_minimap_inner_rect(mm, world_w, world_h)
	if !rect_contains(inner, px, py) || inner.w <= 0 || inner.h <= 0 { return 0, 0, false }
	nx := f32(px - inner.x) / f32(inner.w)
	ny := f32(py - inner.y) / f32(inner.h)
	if nx < 0 { nx = 0 } else if nx >= 1 { nx = 0.999999 }
	if ny < 0 { ny = 0 } else if ny >= 1 { ny = 0.999999 }
	// Overhead map draws high world-y at the top; invert minimap rows.
	x = i32(int(nx * f32(world_w)))
	y = i32(world_h - 1 - int(ny * f32(world_h)))
	if x < 0 { x = 0 } else if x >= i32(world_w) { x = i32(world_w) - 1 }
	if y < 0 { y = 0 } else if y >= i32(world_h) { y = i32(world_h) - 1 }
	return x, y, true
}

game_draw_minimap :: proc(app: ^UI_App, c: ^Canvas, mm: Rect) {
	g := &app.game
	if !g.has_rt || !g.proj_valid || mm.w <= 4 || mm.h <= 4 { return }
	world_w := int(g.proj.geometry.width)
	world_h := int(g.proj.geometry.height)
	if world_w <= 0 || world_h <= 0 { return }
	inner := game_minimap_inner_rect(mm, world_w, world_h)
	if inner.w <= 0 || inner.h <= 0 { return }
	theme_fill(c, mm, Theme_Color{10, 16, 26, 235})
	canvas_stroke_rect(c, mm.x, mm.y, mm.w, mm.h, 1, T_BORDER[0], T_BORDER[1], T_BORDER[2], 255)
	for py := 0; py < inner.h; py += 1 {
		cy := world_h - 1 - int(f32(py) * f32(world_h) / f32(inner.h))
		if cy < 0 { cy = 0 } else if cy >= world_h { cy = world_h - 1 }
		for px := 0; px < inner.w; px += 1 {
			cx := int(f32(px) * f32(world_w) / f32(inner.w))
			if cx < 0 { cx = 0 } else if cx >= world_w { cx = world_w - 1 }
			idx := cy * world_w + cx
			tv: i16 = 0
			if idx >= 0 && idx < len(g.proj.terrain_view) { tv = g.proj.terrain_view[idx] }
			if tv <= 0 {
				canvas_fill_rect(c, inner.x + px, inner.y + py, 1, 1, 14, 20, 30, 255)
				continue
			}
			tt := int(tv) - 1
			name := "unknown"
			if tt >= 0 && tt < len(g.rt.st.terrain.rows) {
				name = g.rt.st.terrain.rows[tt].name
			}
			col := map_terrain_fallback_color(name)
			canvas_fill_rect(c, inner.x + px, inner.y + py, 1, 1, col[0], col[1], col[2], 255)
		}
	}
	// Own units as bright dots (selected gets an accent ring).
	for &ou in g.proj.own_units {
		if !ou.alive { continue }
		ux := inner.x + int(f32(ou.x) * f32(inner.w) / f32(world_w))
		uy := inner.y + int(f32(world_h - 1 - int(ou.y)) * f32(inner.h) / f32(world_h))
		col := map_side_color(ou.side_id)
		canvas_fill_rect(c, ux - 1, uy - 1, 3, 3, col[0], col[1], col[2], 255)
		if ou.id == g.selected_unit {
			canvas_stroke_rect(c, ux - 2, uy - 2, 5, 5, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
		}
	}
	// Visible enemy views in dimmer dots.
	for &e in g.proj.unit_views {
		owned := false
		for &ou in g.proj.own_units { if ou.id == e.uid { owned = true; break } }
		if owned { continue }
		ux := inner.x + int(f32(e.x) * f32(inner.w) / f32(world_w))
		uy := inner.y + int(f32(world_h - 1 - int(e.y)) * f32(inner.h) / f32(world_h))
		col := map_side_color(e.siden)
		canvas_fill_rect(c, ux, uy, 2, 2, col[0], col[1], col[2], 210)
	}
	// Current viewport outline (approximate world-pixel extent).
	hw := f32(g.mapview.tile_size)
	hh, hch := map_hex_dims(g.mapview.tile_size)
	world_px_w := f32(world_w) * hw + f32(max(world_h - 1, 0)) * hw * 0.5
	world_px_h := f32(max(world_h - 1, 0)) * f32(hch) + f32(hh)
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	if world_px_w > 0 && world_px_h > 0 {
		x0 := inner.x + int(clamp(g.mapview.origin_x / world_px_w, 0, 1) * f32(inner.w))
		y0 := inner.y + int(clamp(g.mapview.origin_y / world_px_h, 0, 1) * f32(inner.h))
		x1 := inner.x + int(clamp((g.mapview.origin_x + f32(lr.w)) / world_px_w, 0, 1) * f32(inner.w))
		y1 := inner.y + int(clamp((g.mapview.origin_y + f32(lr.h)) / world_px_h, 0, 1) * f32(inner.h))
		vw := max(3, x1 - x0)
		vh := max(3, y1 - y0)
		canvas_stroke_rect(c, x0, y0, vw, vh, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
	}
	theme_text_clipped(c, Rect{x = mm.x + 3, y = mm.y + 2, w = mm.w - 6, h = 12},
		mm.x + 3, mm.y + 2, "WORLD", T_TEXT_DIM, 0.8)
}

game_control_label :: proc(action: Game_Control_Action, app: ^UI_App) -> string {
	switch action {
	case .ModeToggle: return "Surv" if app.game.input_mode == .Move else "Move"
	case .ZoomIn: return "Z+"
	case .ZoomOut: return "Z-"
	case .Iso: return "Iso"
	case .Grid: return "Grid"
	case .Recenter: return "Ctr"
	case .Build: return "Build"
	case .Research: return "R&D"
	case .Return: return "Ret"
	case .Sleep: return "Slp"
	case .Wake: return "Wake"
	case .Reserve: return "Rsv"
	case .Delay: return "Dly"
	case .AttackMode: return "Atk"
	}
	return "?"
}

game_control_help :: proc(action: Game_Control_Action) -> string {
	switch action {
	case .ModeToggle: return "Toggle Survey/Move mode (Z)"
	case .ZoomIn: return "Zoom in (+)"
	case .ZoomOut: return "Zoom out (-)"
	case .Iso: return "Toggle isometric/overhead view"
	case .Grid: return "Toggle grid (G)"
	case .Recenter: return "Recenter on selected unit"
	case .Build: return "Build/produce a unit type (P)"
	case .Research: return "Choose research topic"
	case .Return: return "Return for more supplies"
	case .Sleep: return "Sleep indefinitely"
	case .Wake: return "Wake sleeping unit"
	case .Reserve: return "Reserve unit for next turn"
	case .Delay: return "Delay unit until others move"
	case .AttackMode: return "Arm attack mode (A)"
	}
	return ""
}

game_draw_controls :: proc(app: ^UI_App, c: ^Canvas, controls: Rect) {
	if controls.h < 20 { return }
	theme_fill(c, controls, Theme_Color{28, 38, 56, 235})
	canvas_stroke_rect(c, controls.x, controls.y, controls.w, controls.h, 1, T_BORDER[0], T_BORDER[1], T_BORDER[2], 255)
	actions := [14]Game_Control_Action{
		.ModeToggle, .Build, .Research, .AttackMode, .Return, .Sleep, .Wake,
		.Reserve, .Delay, .ZoomIn, .ZoomOut, .Iso, .Grid, .Recenter,
	}
	n := len(actions)
	btn_h := clamp((controls.h - 8) / (n + 2), 14, 22)
	gap := 2
	if btn_h >= 20 { gap = 3 }
	y := controls.y + 4
	for a in actions {
		if y + btn_h > controls.y + controls.h - 2 { break }
		r := Rect{x = controls.x + 3, y = y, w = controls.w - 6, h = btn_h}
		enabled := app_game_control_enabled(app, a)
		hot := rect_contains(r, app.hover_x, app.hover_y)
		theme_button(c, r, game_control_label(a, app), hot, false, !enabled)
		app_list_add_hot(app, r, .GameControl, int(a), 1 if enabled else 0, game_control_help(a))
		y += btn_h + gap
	}
}

Game_Dyn_Entry :: struct {
	kind:  Game_Dyn_Action,
	b:     int,
	c:     int,
	label: string,
}

app_dyn_order_enum :: proc(name: string) -> (Game_Dyn_Order, bool) {
	switch name {
	case "return": return .Return, true
	case "wake": return .Wake, true
	case "sleep": return .Sleep, true
	case "reserve": return .Reserve, true
	case "idle": return .Idle, true
	case "delay": return .Delay, true
	case "auto": return .Auto, true
	case "clear-plan": return .ClearPlan, true
	case "embark": return .Embark, true
	case "disembark": return .Disembark, true
	case "replan": return .Replan, true
	}
	return .Return, false
}

app_collect_dynamic_entries :: proc(app: ^UI_App) -> []Game_Dyn_Entry {
	g := &app.game
	out := make([dynamic]Game_Dyn_Entry)
	if !g.has_rt || g.selected_unit <= 0 { return out[:] }
	orders := engine.runtime_ui_order_choices(&g.rt, g.viewer_side, g.selected_unit)
	for o in orders {
		if !o.available { continue }
		if ord, ok := app_dyn_order_enum(o.name); ok {
			append(&out, Game_Dyn_Entry{kind = .Order, b = int(ord), label = o.label})
		}
	}
	delete(orders)
	if !app.net.connected {
		rc := engine.runtime_ui_research_choices(&g.rt, g.viewer_side)
		legal_topics := 0
		for c in rc { if c.legal && c.value >= 0 { legal_topics += 1 } }
		for c in rc {
			if !c.legal || c.value < 0 { continue }
			if int(c.value) < len(g.rt.st.advances.rows) {
				name := g.rt.st.advances.rows[c.value].name
				label := fmt.tprintf("R&D %s", name)
				append(&out, Game_Dyn_Entry{kind = .ResearchTopic, b = int(c.value), label = label})
			}
		}
		if legal_topics > 1 {
			append(&out, Game_Dyn_Entry{kind = .AutoResearch, label = "Auto R&D"})
		}
		delete(rc)
	}
	specs := [4]struct{kind: engine.Action_Index, prefix: string}{
		{.Develop, "Dev"}, {.Change_Type, "Type"}, {.Create_At, "Make"}, {.Create_In, "Make"},
	}
	for spec in specs {
		if !app_offer_available_kind(app, i32(spec.kind)) { continue }
		base := engine.Action_State{kind = i32(spec.kind)}
		engine.runtime_ui_init_action_defaults(&g.rt, g.viewer_side, g.selected_unit, &base)
		choices := engine.runtime_ui_action_arg_choices(&g.rt, g.viewer_side,
			g.selected_unit, i32(spec.kind), 0, base)
		for c in choices {
			if !c.legal { continue }
			name := fmt.tprintf("#%d", c.value)
			if c.value >= 0 && int(c.value) < len(g.rt.st.units_def.rows) {
				name = g.rt.st.units_def.rows[c.value].name
			}
			label := fmt.tprintf("%s %s", spec.prefix, name)
			append(&out, Game_Dyn_Entry{kind = .ArgAction, b = int(c.value), c = int(spec.kind), label = label})
		}
		delete(choices)
	}
	return out[:]
}

app_dynamic_page_size :: proc(app: ^UI_App) -> int {
	lay := game_layout(app.canvas_w, app.canvas_h)
	if lay.actions.h < 30 { return 2 }
	dyn_h := min(lay.actions.h - 16, clamp(lay.actions.h * 62 / 100, 34, 76))
	if dyn_h < 32 { dyn_h = 32 }
	rows := max(1, (dyn_h - 13) / 19)
	return rows * 2
}

app_dynamic_page_count :: proc(app: ^UI_App, entries: []Game_Dyn_Entry) -> int {
	if len(entries) == 0 { return 1 }
	ps := app_dynamic_page_size(app)
	if ps <= 0 { return 1 }
	return (len(entries) + ps - 1) / ps
}

app_dynamic_page_clamp :: proc(app: ^UI_App, entries: []Game_Dyn_Entry) {
	pages := app_dynamic_page_count(app, entries)
	if app.game.dynamic_page < 0 { app.game.dynamic_page = 0 }
	if app.game.dynamic_page >= pages { app.game.dynamic_page = pages - 1 }
}

app_dynamic_page_step :: proc(app: ^UI_App, delta: int) {
	entries := app_collect_dynamic_entries(app)
	defer delete(entries)
	app_dynamic_page_clamp(app, entries)
	app.game.dynamic_page += delta
	app_dynamic_page_clamp(app, entries)
	app.dirty = true
}

game_draw_unit_panel :: proc(app: ^UI_App, c: ^Canvas, r: Rect) {
	g := &app.game
	if r.h < 24 { return }
	theme_fill(c, r, T_PANEL_LIGHT)
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	app_catalog_ensure(app)
	theme_text_clipped(c, Rect{x = r.x + 4, y = r.y + 2, w = r.w - 36, h = 12},
		r.x + 4, r.y + 2, "UNIT TYPES", T_ACCENT, 1.0)
	mat := g.material_statuses
	mat_h := 0
	if len(mat) > 0 { mat_h = 21 }
	list_h := max(14, r.h - 14 - mat_h)
	row_h := 13
	visible := max(1, list_h / row_h)
	max_scroll := max(0, len(g.unit_types) - visible)
	g.unit_list_scroll = clamp(g.unit_list_scroll, 0, max_scroll)
	scroll_label_y := r.y + 2
	if max_scroll > 0 {
		up := Rect{x = r.x + r.w - 30, y = r.y + 1, w = 13, h = 11}
		dn := Rect{x = r.x + r.w - 15, y = r.y + 1, w = 13, h = 11}
		theme_button(c, up, "^", rect_contains(up, app.hover_x, app.hover_y), false, g.unit_list_scroll <= 0)
		theme_button(c, dn, "v", rect_contains(dn, app.hover_x, app.hover_y), false, g.unit_list_scroll >= max_scroll)
		app_list_add_hot(app, up, .GameUnitScrollUp, 0, 0, "Scroll unit types up")
		app_list_add_hot(app, dn, .GameUnitScrollDown, 0, 0, "Scroll unit types down")
	}
	_ = scroll_label_y
	if len(g.unit_types) == 0 {
		theme_text_clipped(c, r, r.x + 5, r.y + 15, "(no available unit types)", T_TEXT_DIM, 0.95)
	} else {
		for i in 0 ..< visible {
			ti := g.unit_list_scroll + i
			if ti >= len(g.unit_types) { break }
			e := g.unit_types[ti]
			rr := Rect{x = r.x + 2, y = r.y + 14 + i * row_h, w = r.w - 4, h = row_h - 1}
			sel := g.selected_unit_type == e.utype
			hot := rect_contains(rr, app.hover_x, app.hover_y)
			if sel { theme_fill(c, rr, T_SELECT) }
			else if hot { theme_fill(c, rr, T_HOVER) }
			label := e.name
			if e.count > 0 || e.incomplete > 0 {
				label = fmt.tprintf("%s  %d", e.name, e.count)
				if e.incomplete > 0 { label = fmt.tprintf("%s (%d)", label, e.incomplete) }
			}
			theme_text_clipped(c, rr, rr.x + 3, rr.y + 2, label, T_TEXT if !sel else T_ACCENT, 0.95)
			app_list_add_hot(app, rr, .GameUnitType, int(e.utype), 0, e.name)
		}
	}
	if len(mat) > 0 {
		my := r.y + r.h - 21
		theme_text_clipped(c, r, r.x + 4, my, "MATERIAL      sup  prod  cap", T_ACCENT, 0.85)
		my += 9
		shown := 0
		for m in mat {
			if my + 8 > r.y + r.h { break }
			cap := ""
			if m.storage > 0 { cap = fmt.tprintf("%d%%", (m.supply * 100) / m.storage) }
			line := fmt.tprintf("%-12s %4d %5d %5s", m.name, m.supply, m.production, cap)
			theme_text_clipped(c, r, r.x + 4, my, line, T_TEXT_DIM, 0.8)
			my += 9
			shown += 1
			if shown >= 2 { break }
		}
	}
}

app_menu_item_checked :: proc(app: ^UI_App, action: Menu_Action) -> bool {
	g := &app.game
	#partial switch action {
	case .Grid: return g.options.grid
	case .Coordinates: return g.options.coordinates
	case .ShowAll: return g.options.coverage
	case .Coverage: return g.options.coverage
	case .Elevations: return g.options.elevations
	case .Lighting: return g.options.lighting
	case .People: return g.options.people
	case .Control: return g.options.control
	case .Temperature: return g.options.temperature
	case .Winds: return g.options.winds
	case .Clouds: return g.options.clouds
	case .UnitNames: return g.options.unit_names
	case .FeatureNames: return g.options.feature_names
	case .FeatureBoundaries: return g.options.feature_boundaries
	case .Meridians: return g.options.meridians
	case .AiInfo: return g.options.ai_info
	case .Isometric: return g.options.isometric
	case .DesignMode: return g.design_mode
	case .AttackMode: return g.target_kind == i32(engine.Action_Index.Attack) || g.attack_mode
	case .MoveMode: return g.input_mode == .Move
	case .SurveyMode: return g.input_mode == .Survey
	case .Meridian15: return g.options.meridian_interval == 15
	case .Meridian30: return g.options.meridian_interval == 30
	case .Meridian60: return g.options.meridian_interval == 60
	case .Meridian120: return g.options.meridian_interval == 120
	case .Meridian300: return g.options.meridian_interval == 300
	case .Meridian600: return g.options.meridian_interval == 600
	case .PlanNone, .PlanPassive, .PlanDefensive, .PlanExploratory, .PlanOffensive, .PlanImproving:
		if g.selected_unit <= 0 { return false }
		q := app_selected_query(app)
		if !q.found { return false }
		want: i32
		#partial switch action {
		case .PlanNone: want = i32(engine.Plan_Type.None)
		case .PlanPassive: want = i32(engine.Plan_Type.Passive)
		case .PlanDefensive: want = i32(engine.Plan_Type.Defensive)
		case .PlanExploratory: want = i32(engine.Plan_Type.Exploratory)
		case .PlanOffensive: want = i32(engine.Plan_Type.Offensive)
		case .PlanImproving: want = i32(engine.Plan_Type.Improving)
		}
		return q.plan_type == want
	}
	return false
}

app_menu_item_disabled :: proc(app: ^UI_App, action: Menu_Action) -> bool {
	g := &app.game
	#partial switch action {
	case .None: return true
	case .NewGame, .Open, .Preferences, .NetHost, .NetJoin, .NetLobby, .NetReconnect, .NetDisconnect, .Quit, .HelpKeys, .HelpMouse, .HelpSetup, .HelpDesign, .HelpKeyboard, .About:
		return false
	case .Save, .SaveAs, .Chat, .DesignMode, .DesignPalette, .FindUnit, .Closeup,
	     .Research, .Scores, .ResearchReport, .Recenter, .Closer, .Farther, .ZoomIn, .ZoomOut,
	     .ResetZoom, .Power, .Coverage, .Elevations, .Lighting, .People, .Control,
	     .Temperature, .Winds, .Clouds, .UnitNames, .FeatureNames, .FeatureBoundaries,
	     .Meridians, .MeridianInterval, .ContourInterval, .AiInfo, .Isometric,
	     .SideControls, .Agreements, .Doctrine, .StandingOrders, .GiveUnitSubmenu:
		return !g.has_rt
	case .DesignUndo:
		return len(app.design_undo) == 0
	case .Grid, .Coordinates, .ShowAll, .AttackMode, .MoveMode, .SurveyMode,
	     .WeatherSubmenu, .MeridianIntervalSubmenu, .Meridian15, .Meridian30,
	     .Meridian60, .Meridian120, .Meridian300, .Meridian600,
	     .PlanTypeSubmenu, .PlanNone, .PlanPassive, .PlanDefensive,
	     .PlanExploratory, .PlanOffensive, .PlanImproving:
		return !g.has_rt
	case .Return: return !app_order_available_for_selection(app, "return")
	case .Wake: return !app_order_available_for_selection(app, "wake")
	case .Sleep: return !app_order_available_for_selection(app, "sleep")
	case .Reserve: return !app_order_available_for_selection(app, "reserve")
	case .Idle: return !app_order_available_for_selection(app, "idle")
	case .Delay: return !app_order_available_for_selection(app, "delay")
	case .Embark: return !app_order_available_for_selection(app, "embark")
	case .Disembark: return !app_order_available_for_selection(app, "disembark")
	case .Produce: return !app_offer_available_kind(app, i32(engine.Action_Index.Produce))
	case .Develop: return !app_offer_available_kind(app, i32(engine.Action_Index.Develop))
	case .Toolup: return !app_offer_available_kind(app, i32(engine.Action_Index.Tool_Up))
	case .Build: return !app_offer_available_kind(app, i32(engine.Action_Index.Build))
	case .Repair: return !app_offer_available_kind(app, i32(engine.Action_Index.Repair))
	case .ChangeType: return !app_offer_available_kind(app, i32(engine.Action_Index.Change_Type))
	case .Plan, .Tasks: return g.selected_unit <= 0
	case .Agreement: return !g.has_rt
	}
	return false
}

game_menu_item_label :: proc(label: string, kind: Menu_Item_Kind, checked: bool) -> string {
	#partial switch kind {
	case .Check:
		return fmt.tprintf("[%s] %s", "x" if checked else " ", label)
	case .Radio:
		return fmt.tprintf("(%s) %s", "o" if checked else " ", label)
	case .Submenu:
		return fmt.tprintf("%s >", label)
	}
	return label
}

game_draw_submenu :: proc(app: ^UI_App, c: ^Canvas, parent_rect: Rect, parent_x: int, action: Menu_Action) {
	items := menu_submenu_items(action)
	rows := len(items)
	give_choices: []engine.UI_Choice
	dynamic_give := action == .GiveUnitSubmenu
	if dynamic_give {
		if app.game.has_rt && !app.net.connected {
			give_choices = engine.runtime_ui_side_choices(&app.game.rt, true)
		}
		rows = len(give_choices)
	}
	if rows == 0 { return }
	maxw := 130
	for it in items {
		w := text_width(game_menu_item_label(it.label, menu_item_kind(it.action), false), 1.0) + 20
		if w > maxw { maxw = w }
	}
	if dynamic_give {
		for ch in give_choices {
			name := app_side_name(app, ch.value)
			w := text_width(fmt.tprintf("Give to %s", name), 1.0) + 20
			if w > maxw { maxw = w }
		}
	}
	rh := rows * 16 + 4
	rx := parent_x + parent_rect.w + 1
	ry := parent_rect.y
	if rx + maxw > c.fb.width - 4 {
		rx = parent_x - maxw - 1
		if rx < 2 { rx = 2 }
	}
	if ry + rh > c.fb.height - 4 { ry = max(24, c.fb.height - rh - 4) }
	panel := Rect{x = rx, y = ry, w = maxw, h = rh}
	theme_panel(c, panel, Theme_Color{26, 35, 52, 255})
	if dynamic_give {
		for ch, ii in give_choices {
			ir := Rect{x = rx + 2, y = ry + 2 + ii * 16, w = maxw - 4, h = 15}
			hot := rect_contains(ir, app.hover_x, app.hover_y)
			if hot { theme_fill(c, ir, T_SELECT) }
			label := fmt.tprintf("Give to %s", app_side_name(app, ch.value))
			theme_text_clipped(c, ir, ir.x + 4, ir.y + 4, label, T_TEXT, 1.0)
			app_list_add_hot(app, ir, .MenuGiveUnit, int(ch.value), 1, label)
		}
		delete(give_choices)
		return
	}
	for it, ii in items {
		ir := Rect{x = rx + 2, y = ry + 2 + ii * 16, w = maxw - 4, h = 15}
		kind := menu_item_kind(it.action)
		checked := app_menu_item_checked(app, it.action)
		disabled := app_menu_item_disabled(app, it.action)
		hot := rect_contains(ir, app.hover_x, app.hover_y) && !disabled
		if hot { theme_fill(c, ir, T_SELECT) }
		lbl := game_menu_item_label(it.label, kind, checked)
		theme_text_clipped(c, ir, ir.x + 4, ir.y + 4, lbl, T_DISABLED if disabled else (T_TEXT if !hot else T_ACCENT), 1.0)
		app_list_add_hot(app, ir, .MenuItem, int(it.action), 0 if disabled else 1, it.label, 0)
	}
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
			maxw := 130
			for it in items {
				kind := menu_item_kind(it.action)
				checked := app_menu_item_checked(app, it.action)
				disabled := app_menu_item_disabled(app, it.action)
				label := game_menu_item_label(it.label, kind, checked)
				w := text_width(label, 1.15) + 20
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
			sub_action: Menu_Action = .None
			sub_parent: Rect
			sub_x := 0
			for it, ii in items {
				kind := menu_item_kind(it.action)
				checked := app_menu_item_checked(app, it.action)
				disabled := app_menu_item_disabled(app, it.action)
				ir := Rect{x = rx + 2, y = ry + 2 + ii * 16, w = maxw - 4, h = 15}
				hot := rect_contains(ir, app.hover_x, app.hover_y) && !disabled
				if hot { theme_fill(c, ir, T_SELECT) }
				if kind == .Submenu && app.menu_submenu_open == int(it.action) { theme_fill(c, ir, T_SELECT) }
				label := game_menu_item_label(it.label, kind, checked)
				theme_text_clipped(c, ir, ir.x + 4, ir.y + 4, label,
					T_DISABLED if disabled else (T_TEXT if !hot else T_ACCENT), 1.0)
				if it.shortcut != "" {
					sw := text_width(it.shortcut, 1.0)
					theme_text_clipped(c, ir, ir.x + ir.w - sw - 5, ir.y + 5, it.shortcut, T_TEXT_DIM, 1.0)
				}
				app_list_add_hot(app, ir, .MenuItem, int(it.action), 0 if disabled else 1, it.label,
					1 if kind == .Submenu else 0)
				if kind == .Submenu && app.menu_submenu_open == int(it.action) {
					sub_action = it.action
					sub_parent = ir
					sub_x = rx
				}
			}
			if sub_action != .None {
				game_draw_submenu(app, c, sub_parent, sub_x, sub_action)
			}
		}
	}
}

game_screen_draw :: proc(app: ^UI_App, c: ^Canvas) {
	g := &app.game
	lay := game_layout(c.fb.width, c.fb.height)
	if g.has_rt && !g.proj_valid { _ = app_game_refresh(app) }
	// Map viewport. Register the map as a clickable region before later
	// panels/menus/dialogs add their hot regions (hit testing is reverse order).
	render_map_to_canvas(app, c, lay.map_rect)
	app_list_add_hot(app, lay.map_rect, .GameMap, 0, 0, "Map")
	canvas_stroke_rect(c, lay.map_rect.x, lay.map_rect.y, lay.map_rect.w, lay.map_rect.h, 1, T_BORDER[0], T_BORDER[1], T_BORDER[2], 255)
	game_draw_controls(app, c, lay.controls)
	if lay.minimap.w > 0 && g.has_rt && g.proj_valid {
		game_draw_minimap(app, c, lay.minimap)
		app_list_add_hot(app, lay.minimap, .GameMiniMap, 0, 0, "World map (click to center)")
	}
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
			// Selected-unit health bar view (classic selected unit display).
			hp_y := unit_y + 25
			if q.hp_max > 0 && q.hp >= 0 {
				theme_text_clipped(c, Rect{x = lay.card.x + 5, y = hp_y - 1, w = 18, h = 10},
					lay.card.x + 5, hp_y, "HP", T_TEXT_DIM, 0.85)
				bar_w := max(20, lay.card.w - 38)
				map_draw_health_bar(c, lay.card.x + 24, hp_y + 1, bar_w, 8, q.hp, q.hp_max)
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 37,
					fmt.tprintf("hp=%d/%d acp=%d/%d", q.hp, q.hp_max, q.acp, q.init_acp), T_TEXT, 1.0)
			} else {
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 25,
					fmt.tprintf("hp=%d acp=%d/%d", q.hp, q.acp, q.init_acp), T_TEXT, 1.0)
			}
			plan_name := q.plan_type_name
			if len(plan_name) == 0 { plan_name = "?" }
			extra := ""
			if q.transport_uid > 0 { extra = fmt.tprintf(" inside=#%d", q.transport_uid) }
			if q.occupant_count > 0 {
				extra = fmt.tprintf("%s cargo=%d", extra, q.occupant_count)
			}
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 49,
				fmt.tprintf("plan=%s tasks=%d %s%s", plan_name, q.task_count,
					q.asleep ? "asleep" : "", extra), T_TEXT_DIM, 1.0)
			if q.from_view && !q.actor_present {
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 61, "foreign/visible view only", T_TEXT_DIM, 1.0)
			}
			if app.net.connected {
				line := fmt.tprintf("net side=%d turn=%d v=%d", app.net.assigned_side,
					app.net.turn, app.net.state_version)
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 61, line, T_TEXT_DIM, 0.95)
			} else {
				details := engine.runtime_ui_unit_detail_text(&g.rt, g.viewer_side, g.selected_unit)
				dy := unit_y + 61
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

	// Clickable unit-type list and material summary for build/change-type
	// selection, backed by authoritative engine queries.
	game_draw_unit_panel(app, c, lay.units)

	// Dynamic paged unit action buttons (orders, research topics, build/change
	// type choices) mirroring the classic SDL unit action panel.
	theme_text_clipped(c, lay.actions, lay.actions.x, lay.actions.y,
		g.target_kind >= 0 ? "CHOOSE TARGET (Esc cancels)" : (app.net.connected ? "NETWORK PLAY" : "ACTIONS"), T_ACCENT, 1.1)
	ay := lay.actions.y + 13
	if app.dynamic_panel_visible && g.has_rt && g.selected_unit > 0 && !app.net.connected {
		entries := app_collect_dynamic_entries(app)
		defer delete(entries)
		app_dynamic_page_clamp(app, entries)
		if len(entries) > 0 {
			ps := app_dynamic_page_size(app)
			pages := app_dynamic_page_count(app, entries)
			dyn_h := min(lay.actions.h - 16, clamp(lay.actions.h * 62 / 100, 34, 76))
			if dyn_h < 32 { dyn_h = 32 }
			rows := max(1, (dyn_h - 13) / 19)
			// Header controls: page indicator / prev / next / hide.
			hdr := fmt.tprintf("ACTIONS %d/%d", app.game.dynamic_page + 1, pages)
			theme_text_clipped(c, Rect{x = lay.actions.x, y = lay.actions.y, w = 100, h = 12},
				lay.actions.x, lay.actions.y, hdr, T_TEXT_DIM, 0.9)
			hx := lay.actions.x + lay.actions.w
			hide_r := Rect{x = hx - 30, y = lay.actions.y, w = 30, h = 12}
			theme_button(c, hide_r, "Hide", rect_contains(hide_r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, hide_r, .GameActionHide, 0, 0, "Hide unit action panel")
			hx -= 32
			if pages > 1 {
				next_r := Rect{x = hx - 18, y = lay.actions.y, w = 18, h = 12}
				prev_r := Rect{x = hx - 38, y = lay.actions.y, w = 18, h = 12}
				theme_button(c, next_r, ">", rect_contains(next_r, app.hover_x, app.hover_y), false, false)
				theme_button(c, prev_r, "<", rect_contains(prev_r, app.hover_x, app.hover_y), false, false)
				app_list_add_hot(app, prev_r, .GameActionPagePrev, 0, 0, "Previous action page")
				app_list_add_hot(app, next_r, .GameActionPageNext, 0, 0, "Next action page")
			}
			by := ay
			start := app.game.dynamic_page * ps
			cols := 2
			bw := max(20, (lay.actions.w - 3) / cols)
			shown_dyn := 0
			for i := 0; i < ps && start + i < len(entries); i += 1 {
				if shown_dyn >= rows * cols { break }
				e := entries[start + i]
				col := shown_dyn % cols
				row := shown_dyn / cols
				br := Rect{x = lay.actions.x + col * (bw + 2), y = by + row * 19 + 1, w = bw - 2, h = 17}
				hot := rect_contains(br, app.hover_x, app.hover_y)
				theme_button(c, br, e.label, hot, false, false)
				app_list_add_hot(app, br, .GameDynAction, int(e.kind), e.b, e.label, e.c)
				shown_dyn += 1
			}
			ay = by + rows * 19 + 4
		}
	}
	theme_text_clipped(c, Rect{x = lay.actions.x, y = ay, w = lay.actions.w, h = 12},
		lay.actions.x, ay, "OFFERS", T_TEXT_DIM, 0.9)
	ay += 12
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

	// Notices / event log: word-wrapped, expandable modal viewer with text
	// selection/copy support.
	nr := lay.notices
	theme_fill(c, nr, Theme_Color{18, 24, 36, 255})
	canvas_stroke_rect(c, nr.x, nr.y, nr.w, nr.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	theme_text_clipped(c, Rect{x = nr.x + 4, y = nr.y + 2, w = max(10, nr.w - 50), h = 12},
		nr.x + 4, nr.y + 3, "NOTICES / LOG", T_ACCENT, 1.0)
	exp_r := Rect{x = nr.x + nr.w - 48, y = nr.y + 2, w = 44, h = 12}
	theme_button(c, exp_r, "Expand", rect_contains(exp_r, app.hover_x, app.hover_y), false, false)
	app_list_add_hot(app, exp_r, .NoticeExpand, 0, 0, "Open expanded log viewer (wrap, select, copy)")
	ny := nr.y + 16
	lines: [dynamic]string
	defer delete(lines)
	if g.has_rt { app_log_source_lines(app, &lines) }
	wrapped: [dynamic]Log_Display_Line
	defer delete(wrapped)
	app_log_wrap_lines(lines[:], max(8, nr.w - 20), 0.95, &wrapped)
	max_lines := max(1, (nr.h - 18) / 10)
	if app.pref_notice_verbosity == 0 {
		max_lines = min(max_lines, 4)
	} else if app.pref_notice_verbosity >= 2 {
		max_lines = max(1, (nr.h - 18) / 8)
	}
	app.notice_max_scroll = max(0, len(wrapped) - max_lines)
	app.notice_scroll = clamp(app.notice_scroll, 0, app.notice_max_scroll)
	start := max(0, len(wrapped) - max_lines - app.notice_scroll)
	for i := 0; i < max_lines && start + i < len(wrapped); i += 1 {
		dl := wrapped[start + i]
		if dl.src_index < 0 || dl.src_index >= len(lines) { continue }
		src := lines[dl.src_index]
		text := src[dl.start_off:dl.end_off]
		theme_text_clipped(c, Rect{x = nr.x + 4, y = ny, w = nr.w - 18, h = 10},
			nr.x + 4, ny, text, T_TEXT_DIM, 0.95)
		ny += 10
	}
	if app.notice_max_scroll > 0 {
		sb_up := Rect{x = nr.x + nr.w - 14, y = nr.y + 17, w = 12, h = 11}
		sb_dn := Rect{x = nr.x + nr.w - 14, y = nr.y + nr.h - 13, w = 12, h = 11}
		theme_button(c, sb_up, "^", rect_contains(sb_up, app.hover_x, app.hover_y), false, app.notice_scroll >= app.notice_max_scroll)
		theme_button(c, sb_dn, "v", rect_contains(sb_dn, app.hover_x, app.hover_y), false, app.notice_scroll <= 0)
		app_list_add_hot(app, sb_up, .NoticeScrollUp, 0, 0, "Scroll notices back")
		app_list_add_hot(app, sb_dn, .NoticeScrollDown, 0, 0, "Scroll notices forward")
		track := Rect{x = nr.x + nr.w - 10, y = sb_up.y + sb_up.h + 1, w = 4, h = max(1, sb_dn.y - sb_up.y - sb_up.h - 2)}
		theme_fill(c, track, Theme_Color{40, 52, 72, 255})
		track_h := max(8, track.h * max_lines / max(len(wrapped), 1))
		track_y := track.y + (track.h - track_h) * app.notice_scroll / max(app.notice_max_scroll, 1)
		theme_fill(c, Rect{x = track.x, y = track_y, w = track.w, h = track_h}, T_ACCENT)
		app_list_add_hot(app, Rect{x = nr.x + nr.w - 14, y = track.y, w = 12, h = track.h}, .NoticeScrollTrack, 0, 0, "Drag/click notice scroll")
	}

	canvas_pop_clip(c, old)

	if g.has_rt && engine.runtime_turn_loop_active(&g.rt) {
		overlay := Rect{x = lay.map_rect.x + lay.map_rect.w / 2 - 150,
			y = lay.map_rect.y + lay.map_rect.h / 2 - 18, w = 300, h = 36}
		theme_panel(c, overlay, Theme_Color{18, 28, 46, 235})
		theme_text_clipped(c, overlay, overlay.x + 14, overlay.y + 11,
			"Resolving turn / AI...", T_ACCENT, 1.2)
	}

	// Hover tooltip / description: cell info on the map, or control/menu help
	// for any clickable UI region under the pointer.
	if g.has_rt && g.proj_valid && app.dialog == .None && app.menu_open < 0 {
		tip := ""
		owned_tip := false
		hover_kind := Hot_Kind.None
		hover_label := ""
		hover_hot: Hot_Region
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if rect_contains(h.rect, app.hover_x, app.hover_y) {
				hover_kind = h.kind
				hover_label = h.label
				hover_hot = h
				break
			}
		}
		if hover_kind == .GameMap && rect_contains(lay.map_rect, app.hover_x, app.hover_y) {
			tx, ty, ok := app_map_tile_at(app, lay.map_rect, app.hover_x, app.hover_y)
			if ok {
				tip = engine.runtime_ui_cell_tooltip(&g.rt, &g.proj, tx, ty)
				owned_tip = true
			}
		} else if hover_kind == .GameControl {
			action := Game_Control_Action(hover_hot.a)
			tip = hover_label
			if !app_game_control_enabled(app, action) {
				reason := "Select a unit that can perform this action"
				#partial switch action {
				case .Build: reason = "Selected unit has no legal build offer"
				case .Return, .Sleep, .Wake, .Reserve, .Delay: reason = "Order illegal for selected unit"
				case .AttackMode: reason = "Select a unit first"
				}
				tip = fmt.tprintf("%s (disabled: %s)", hover_label, reason)
			}
		} else if hover_kind == .MenuItem && hover_hot.b == 0 {
			tip = fmt.tprintf("%s (disabled)", hover_label)
		} else if hover_kind != Hot_Kind.None && len(hover_label) > 0 {
			tip = hover_label
		}
		if len(tip) > 0 {
			tw := min(lay.map_rect.w - 8, max(120, text_width(tip, 1.0) + 16))
			tr := Rect{x = clamp(app.hover_x + 12, lay.map_rect.x + 2, lay.map_rect.x + lay.map_rect.w - tw - 2),
				y = clamp(app.hover_y + 18, lay.map_rect.y + 2, lay.map_rect.y + lay.map_rect.h - 22), w = tw, h = 18}
			if tr.x < lay.map_rect.x { tr.x = lay.map_rect.x + 2 }
			if tr.x + tr.w > lay.map_rect.x + lay.map_rect.w { tr.x = lay.map_rect.x + lay.map_rect.w - tr.w - 2 }
			if tr.y < lay.map_rect.y { tr.y = lay.map_rect.y + 2 }
			if tr.y + tr.h > lay.map_rect.y + lay.map_rect.h { tr.y = lay.map_rect.y + lay.map_rect.h - tr.h - 2 }
			theme_panel(c, tr, Theme_Color{20, 30, 46, 235})
			theme_text_clipped(c, tr, tr.x + 6, tr.y + 5, tip, T_TEXT, 1.0)
		}
		if owned_tip { delete(tip) }
	}

	// Status/footer.
	theme_fill(c, lay.status, T_FOOTER)
	canvas_fill_rect(c, 0, lay.status.y, lay.status.w, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	status_line := g.status
	if len(status_line) == 0 { status_line = "Ready" }
	theme_text_clipped(c, lay.status, 6, lay.status.y + 6, status_line, T_TEXT, 1.1)
	help := "F1 help | G grid | C coords | +/- zoom | Tab unit | Z mode | F end turn | Esc cancel"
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
	app_game_map_click(app, px, py, 1)
}
