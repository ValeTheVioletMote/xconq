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
	controls_w := 38 if w >= 520 else 30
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
	card_h := clamp(lay.panel.h * 22 / 100, 100, 160)
	side_h := clamp(lay.panel.h * 10 / 100, 48, 84)
	units_h := clamp(lay.panel.h * 26 / 100, 110, 200)
	notices_h := clamp(lay.panel.h * 13 / 100, 60, 100)
	if lay.panel.h < 600 {
		// Compact-height layout keeps the build list, actions/offers, and log
		// usable at 640x480/960x600 with the larger system font.
		card_h = clamp(lay.panel.h * 24 / 100, 120, 138)
		side_h = clamp(lay.panel.h * 9 / 100, 46, 54)
		units_h = clamp(lay.panel.h * 26 / 100, 110, 150)
		notices_h = clamp(lay.panel.h * 12 / 100, 56, 68)
	}
	if lay.panel.h < 480 {
		card_h = max(100, lay.panel.h * 22 / 100)
		side_h = clamp(lay.panel.h * 10 / 100, 40, 54)
		units_h = clamp(lay.panel.h * 22 / 100, 82, 110)
		notices_h = clamp(lay.panel.h * 12 / 100, 48, 66)
	}
	lay.card = Rect{x = px, y = y, w = pw, h = card_h}
	y += card_h + 4
	lay.sideinfo = Rect{x = px, y = y, w = pw, h = side_h}
	y += side_h + 4
	lay.units = Rect{x = px, y = y, w = pw, h = units_h}
	y += units_h + 4
	design_h := 54
	if lay.panel.h > 420 { design_h = 38 }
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
	case .Reserve: return "Skip unit's turn (reserve until next turn)"
	case .Delay: return "Skip unit for now (delay until others move)"
	case .AttackMode: return "Arm attack mode (A)"
	}
	return ""
}

game_control_icon :: proc(action: Game_Control_Action) -> Action_Icon_Kind {
	switch action {
	case .ModeToggle: return .Eye
	case .Build: return .Wrench
	case .Research: return .Flask
	case .AttackMode: return .Sword
	case .Return: return .ArrowLeft
	case .Sleep: return .Moon
	case .Wake: return .Sun
	case .Reserve: return .Flag
	case .Delay: return .Hourglass
	case .ZoomIn: return .Plus
	case .ZoomOut: return .Minus
	case .Iso: return .IsoDiamond
	case .Grid: return .Grid
	case .Recenter: return .Target
	}
	return .Star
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
	btn_h := clamp((controls.h - 8) / (n + 2), 14, 24)
	gap := 2
	if btn_h >= 22 { gap = 3 }
	y := controls.y + 4
	for a in actions {
		if y + btn_h > controls.y + controls.h - 2 { break }
		r := Rect{x = controls.x + 3, y = y, w = controls.w - 6, h = btn_h}
		enabled := app_game_control_enabled(app, a)
		hot := rect_contains(r, app.hover_x, app.hover_y)
		game_draw_plain_icon_button(c, r, hot, false, !enabled, game_control_icon(a))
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

Action_Icon_Kind :: enum u8 {
	ArrowLeft, ArrowRight, Sun, Moon, Flag, Pause, Hourglass, Sword, Flame,
	Bomb, Gear, Pick, EnterBox, LeaveBox, Wrench, Swap, Shield, Target, Block,
	Flask, Cross, Star, Eye, Plus, Minus, IsoDiamond, Grid,
	FireCell, ToolUp, BuildIn, BuildAt, Repair, Retype, SideSwap, Terrain,
	TerrainAdd, TerrainDel,
}

Action_Icon_Size :: 24
Action_Icon_Gap  :: 2

action_icon_for_order :: proc(ord: Game_Dyn_Order) -> Action_Icon_Kind {
	#partial switch ord {
	case .Return: return .ArrowLeft
	case .Wake: return .Sun
	case .Sleep: return .Moon
	case .Reserve: return .Flag
	case .Idle: return .Pause
	case .Delay: return .Hourglass
	case .Embark: return .EnterBox
	case .Disembark: return .LeaveBox
	case .Auto, .Replan: return .Gear
	case .ClearPlan: return .Cross
	}
	return .ArrowRight
}

action_icon_for_offer :: proc(name: string) -> Action_Icon_Kind {
	// Every GDL action has its own glyph so the Offers grid never collapses
	// unrelated actions (for example all construction/engineering actions) to
	// one indistinguishable icon.
	switch name {
	case "move": return .ArrowRight
	case "overrun": return .Target
	case "attack": return .Sword
	case "fire-at": return .Flame
	case "fire-into": return .FireCell
	case "capture": return .Flag
	case "detonate": return .Bomb
	case "produce": return .Gear
	case "extract", "collect": return .Pick
	case "transfer": return .Swap
	case "develop": return .Flask
	case "toolup": return .ToolUp
	case "create-in": return .BuildIn
	case "create-at": return .BuildAt
	case "build": return .Wrench
	case "repair": return .Repair
	case "disband": return .Cross
	case "change-type": return .Retype
	case "change-side": return .SideSwap
	case "enter": return .EnterBox
	case "alter-terrain": return .Terrain
	case "add-terrain": return .TerrainAdd
	case "remove-terrain": return .TerrainDel
	case "none": return .Star
	}
	// Deterministic fallback for any future action definition not yet mapped.
	h: u32 = 0
	for i in 0 ..< len(name) { h = h * 31 + u32(name[i]) }
	fallback := [8]Action_Icon_Kind{.Star, .Gear, .Wrench, .Flask, .Flag, .Target, .Bomb, .Pick}
	return fallback[h % u32(len(fallback))]
}

game_action_help_text :: proc(label: string) -> string {
	switch label {
	case "move": return "Move to clicked location"
	case "enter": return "Enter transport or friendly unit"
	case "attack": return "Attack target unit"
	case "overrun": return "Overrun target cell"
	case "fire-at": return "Fire at target unit"
	case "fire-into": return "Fire into target cell"
	case "capture": return "Capture target unit"
	case "detonate": return "Detonate at target cell"
	case "produce": return "Produce materials"
	case "extract": return "Extract or load materials"
	case "transfer": return "Transfer materials"
	case "develop": return "Develop selected unit type"
	case "toolup": return "Tool up production"
	case "create-in": return "Create unit inside transport"
	case "create-at": return "Create unit at cell"
	case "build": return "Build/complete unit"
	case "repair": return "Repair unit"
	case "disband": return "Disband unit"
	case "change-type": return "Change unit type"
	case "change-side": return "Change unit side"
	case "alter-terrain": return "Alter terrain"
	case "add-terrain": return "Add terrain"
	case "remove-terrain": return "Remove terrain"
	}
	return label
}

game_dyn_help_text :: proc(label: string) -> string {
	switch label {
	case "Return": return "Return for more supplies"
	case "Wake": return "Wake sleeping unit"
	case "Sleep": return "Sleep indefinitely"
	case "Reserve": return "Skip unit's turn (reserve until next turn)"
	case "Idle": return "Idle (sentry) for a while"
	case "Delay": return "Skip unit for now (delay until others move)"
	case "Disembark": return "Disembark from transport"
	case "Embark": return "Embark into transport"
	case "Auto R&D": return "Automatically pick a research topic"
	}
	return label
}

action_icon_fill :: proc(c: ^Canvas, ox, oy, ix, iy, iw, ih: int, col: Theme_Color) {
	canvas_fill_rect(c, ox + ix, oy + iy, iw, ih, col[0], col[1], col[2], col[3])
}

action_icon_draw :: proc(c: ^Canvas, ox, oy: int, kind: Action_Icon_Kind, col: Theme_Color) {
	switch kind {
	case .ArrowLeft:
		action_icon_fill(c, ox, oy, 3, 7, 10, 2, col)
		for k := 0; k < 5; k += 1 {
			action_icon_fill(c, ox, oy, 3 + k, 7 - k, 2, 1, col)
			action_icon_fill(c, ox, oy, 3 + k, 8 + k, 2, 1, col)
		}
	case .ArrowRight:
		action_icon_fill(c, ox, oy, 3, 7, 10, 2, col)
		for k := 0; k < 5; k += 1 {
			action_icon_fill(c, ox, oy, 13 - k, 7 - k, 2, 1, col)
			action_icon_fill(c, ox, oy, 13 - k, 8 + k, 2, 1, col)
		}
	case .Sun:
		action_icon_fill(c, ox, oy, 6, 6, 4, 4, col)
		action_icon_fill(c, ox, oy, 7, 2, 2, 3, col)
		action_icon_fill(c, ox, oy, 7, 11, 2, 3, col)
		action_icon_fill(c, ox, oy, 2, 7, 3, 2, col)
		action_icon_fill(c, ox, oy, 11, 7, 3, 2, col)
		action_icon_fill(c, ox, oy, 3, 3, 2, 2, col)
		action_icon_fill(c, ox, oy, 11, 3, 2, 2, col)
		action_icon_fill(c, ox, oy, 3, 11, 2, 2, col)
		action_icon_fill(c, ox, oy, 11, 11, 2, 2, col)
	case .Moon:
		action_icon_fill(c, ox, oy, 5, 2, 4, 1, col)
		action_icon_fill(c, ox, oy, 4, 3, 4, 2, col)
		action_icon_fill(c, ox, oy, 3, 5, 4, 5, col)
		action_icon_fill(c, ox, oy, 4, 10, 4, 2, col)
		action_icon_fill(c, ox, oy, 5, 12, 4, 1, col)
		action_icon_fill(c, ox, oy, 5, 6, 4, 5, Theme_Color{24, 34, 54, 255})
	case .Flag:
		action_icon_fill(c, ox, oy, 3, 2, 2, 12, col)
		action_icon_fill(c, ox, oy, 5, 3, 7, 1, col)
		action_icon_fill(c, ox, oy, 5, 4, 6, 1, col)
		action_icon_fill(c, ox, oy, 5, 5, 5, 1, col)
		action_icon_fill(c, ox, oy, 5, 6, 4, 1, col)
		action_icon_fill(c, ox, oy, 5, 7, 3, 1, col)
	case .Pause:
		action_icon_fill(c, ox, oy, 4, 3, 3, 10, col)
		action_icon_fill(c, ox, oy, 9, 3, 3, 10, col)
	case .Hourglass:
		action_icon_fill(c, ox, oy, 3, 2, 10, 2, col)
		action_icon_fill(c, ox, oy, 3, 12, 10, 2, col)
		for k := 0; k < 5; k += 1 {
			action_icon_fill(c, ox, oy, 4 + k, 4 + k, 8 - k * 2, 1, col)
			action_icon_fill(c, ox, oy, 4 + k, 11 - k, 8 - k * 2, 1, col)
		}
	case .Sword:
		for k := 0; k < 9; k += 1 {
			action_icon_fill(c, ox, oy, 3 + k, 12 - k, 2, 2, col)
		}
		action_icon_fill(c, ox, oy, 2, 10, 4, 2, col)
		action_icon_fill(c, ox, oy, 10, 2, 3, 3, col)
	case .Flame:
		action_icon_fill(c, ox, oy, 7, 1, 2, 3, col)
		action_icon_fill(c, ox, oy, 6, 4, 4, 3, col)
		action_icon_fill(c, ox, oy, 5, 7, 6, 4, col)
		action_icon_fill(c, ox, oy, 4, 11, 8, 3, col)
	case .Bomb:
		action_icon_fill(c, ox, oy, 5, 6, 6, 7, col)
		action_icon_fill(c, ox, oy, 6, 5, 4, 1, col)
		action_icon_fill(c, ox, oy, 7, 4, 2, 1, col)
		action_icon_fill(c, ox, oy, 9, 2, 3, 2, Theme_Color{255, 170, 50, 255})
	case .Gear:
		action_icon_fill(c, ox, oy, 5, 3, 6, 10, col)
		action_icon_fill(c, ox, oy, 3, 5, 10, 6, col)
		action_icon_fill(c, ox, oy, 7, 1, 2, 2, col)
		action_icon_fill(c, ox, oy, 7, 13, 2, 2, col)
		action_icon_fill(c, ox, oy, 6, 6, 4, 4, Theme_Color{24, 34, 54, 255})
	case .Pick:
		for k := 0; k < 9; k += 1 {
			action_icon_fill(c, ox, oy, 4 + k, 12 - k, 2, 2, col)
		}
		action_icon_fill(c, ox, oy, 8, 3, 5, 2, col)
		action_icon_fill(c, ox, oy, 11, 5, 2, 2, col)
	case .EnterBox, .LeaveBox:
		action_icon_fill(c, ox, oy, 3, 5, 2, 8, col)
		action_icon_fill(c, ox, oy, 3, 11, 8, 2, col)
		action_icon_fill(c, ox, oy, 3, 5, 5, 2, col)
		if kind == .EnterBox {
			action_icon_fill(c, ox, oy, 8, 7, 6, 2, col)
			action_icon_fill(c, ox, oy, 11, 5, 2, 2, col)
			action_icon_fill(c, ox, oy, 11, 9, 2, 2, col)
		} else {
			action_icon_fill(c, ox, oy, 2, 7, 6, 2, col)
			action_icon_fill(c, ox, oy, 2, 5, 2, 2, col)
			action_icon_fill(c, ox, oy, 2, 9, 2, 2, col)
		}
	case .Wrench:
		for k := 0; k < 9; k += 1 {
			action_icon_fill(c, ox, oy, 4 + k, 11 - k, 3, 3, col)
		}
		action_icon_fill(c, ox, oy, 3, 11, 5, 2, col)
		action_icon_fill(c, ox, oy, 10, 2, 4, 4, col)
		action_icon_fill(c, ox, oy, 11, 3, 2, 2, Theme_Color{24, 34, 54, 255})
	case .Swap:
		action_icon_fill(c, ox, oy, 3, 4, 9, 2, col)
		action_icon_fill(c, ox, oy, 9, 2, 2, 2, col)
		action_icon_fill(c, ox, oy, 9, 6, 2, 2, col)
		action_icon_fill(c, ox, oy, 4, 10, 9, 2, col)
		action_icon_fill(c, ox, oy, 4, 8, 2, 2, col)
		action_icon_fill(c, ox, oy, 4, 12, 2, 2, col)
	case .Shield:
		action_icon_fill(c, ox, oy, 4, 2, 8, 3, col)
		action_icon_fill(c, ox, oy, 3, 5, 10, 4, col)
		action_icon_fill(c, ox, oy, 4, 9, 8, 3, col)
		action_icon_fill(c, ox, oy, 6, 12, 4, 2, col)
	case .Target:
		action_icon_fill(c, ox, oy, 7, 2, 2, 12, col)
		action_icon_fill(c, ox, oy, 2, 7, 12, 2, col)
		action_icon_fill(c, ox, oy, 5, 5, 6, 2, col)
		action_icon_fill(c, ox, oy, 5, 9, 6, 2, col)
		action_icon_fill(c, ox, oy, 5, 5, 2, 6, col)
		action_icon_fill(c, ox, oy, 9, 5, 2, 6, col)
		action_icon_fill(c, ox, oy, 7, 7, 2, 2, Theme_Color{255, 90, 70, 255})
	case .Block:
		action_icon_fill(c, ox, oy, 3, 9, 4, 4, col)
		action_icon_fill(c, ox, oy, 8, 9, 4, 4, col)
		action_icon_fill(c, ox, oy, 5, 4, 4, 4, col)
	case .Flask:
		action_icon_fill(c, ox, oy, 3, 11, 10, 3, col)
		action_icon_fill(c, ox, oy, 4, 8, 8, 3, col)
		action_icon_fill(c, ox, oy, 5, 5, 6, 3, col)
		action_icon_fill(c, ox, oy, 7, 2, 2, 3, col)
	case .Cross:
		for k := 0; k < 9; k += 1 {
			action_icon_fill(c, ox, oy, 3 + k, 3 + k, 2, 2, col)
			action_icon_fill(c, ox, oy, 11 - k, 3 + k, 2, 2, col)
		}
	case .Star:
		action_icon_fill(c, ox, oy, 7, 3, 2, 10, col)
		action_icon_fill(c, ox, oy, 3, 7, 10, 2, col)
		action_icon_fill(c, ox, oy, 5, 5, 6, 6, col)
	case .Eye:
		action_icon_fill(c, ox, oy, 2, 7, 2, 2, col)
		action_icon_fill(c, ox, oy, 4, 5, 2, 2, col)
		action_icon_fill(c, ox, oy, 6, 4, 4, 1, col)
		action_icon_fill(c, ox, oy, 10, 5, 2, 2, col)
		action_icon_fill(c, ox, oy, 12, 7, 2, 2, col)
		action_icon_fill(c, ox, oy, 10, 9, 2, 2, col)
		action_icon_fill(c, ox, oy, 6, 11, 4, 1, col)
		action_icon_fill(c, ox, oy, 4, 9, 2, 2, col)
		action_icon_fill(c, ox, oy, 7, 7, 2, 2, col)
	case .Plus:
		action_icon_fill(c, ox, oy, 7, 3, 2, 10, col)
		action_icon_fill(c, ox, oy, 3, 7, 10, 2, col)
	case .Minus:
		action_icon_fill(c, ox, oy, 3, 7, 10, 2, col)
	case .IsoDiamond:
		for k := 0; k < 5; k += 1 {
			action_icon_fill(c, ox, oy, 7 - k, 7 - k, 2, 2, col)
			action_icon_fill(c, ox, oy, 7 + k, 7 - k, 2, 2, col)
			action_icon_fill(c, ox, oy, 7 - k, 7 + k, 2, 2, col)
			action_icon_fill(c, ox, oy, 7 + k, 7 + k, 2, 2, col)
		}
	case .Grid:
		action_icon_fill(c, ox, oy, 3, 3, 10, 1, col)
		action_icon_fill(c, ox, oy, 3, 7, 10, 1, col)
		action_icon_fill(c, ox, oy, 3, 12, 10, 1, col)
		action_icon_fill(c, ox, oy, 3, 3, 1, 10, col)
		action_icon_fill(c, ox, oy, 7, 3, 1, 10, col)
		action_icon_fill(c, ox, oy, 12, 3, 1, 10, col)
	case .FireCell:
		// Framed cell with a flame burst inside.
		action_icon_fill(c, ox, oy, 2, 2, 12, 1, col)
		action_icon_fill(c, ox, oy, 2, 13, 12, 1, col)
		action_icon_fill(c, ox, oy, 2, 2, 1, 12, col)
		action_icon_fill(c, ox, oy, 13, 2, 1, 12, col)
		action_icon_fill(c, ox, oy, 7, 4, 2, 2, col)
		action_icon_fill(c, ox, oy, 6, 6, 4, 3, col)
		action_icon_fill(c, ox, oy, 5, 9, 6, 3, col)
	case .ToolUp:
		// Upward upgrade arrow over a tool block.
		action_icon_fill(c, ox, oy, 7, 1, 2, 7, col)
		action_icon_fill(c, ox, oy, 5, 3, 2, 2, col)
		action_icon_fill(c, ox, oy, 9, 3, 2, 2, col)
		action_icon_fill(c, ox, oy, 4, 4, 2, 2, col)
		action_icon_fill(c, ox, oy, 10, 4, 2, 2, col)
		action_icon_fill(c, ox, oy, 5, 9, 6, 4, col)
		action_icon_fill(c, ox, oy, 3, 11, 10, 2, col)
	case .BuildIn:
		// Open container box with a plus sign for construction inside.
		action_icon_fill(c, ox, oy, 2, 4, 2, 10, col)
		action_icon_fill(c, ox, oy, 2, 12, 8, 2, col)
		action_icon_fill(c, ox, oy, 2, 4, 6, 2, col)
		action_icon_fill(c, ox, oy, 10, 6, 2, 7, col)
		action_icon_fill(c, ox, oy, 8, 8, 6, 2, col)
	case .BuildAt:
		// Corner placement brackets around a construction plus.
		action_icon_fill(c, ox, oy, 2, 2, 4, 1, col)
		action_icon_fill(c, ox, oy, 2, 2, 1, 4, col)
		action_icon_fill(c, ox, oy, 10, 2, 4, 1, col)
		action_icon_fill(c, ox, oy, 13, 2, 1, 4, col)
		action_icon_fill(c, ox, oy, 2, 13, 4, 1, col)
		action_icon_fill(c, ox, oy, 2, 10, 1, 4, col)
		action_icon_fill(c, ox, oy, 10, 13, 4, 1, col)
		action_icon_fill(c, ox, oy, 13, 10, 1, 4, col)
		action_icon_fill(c, ox, oy, 7, 5, 2, 6, col)
		action_icon_fill(c, ox, oy, 5, 7, 6, 2, col)
	case .Repair:
		// Medical kit box with a cut-out plus.
		action_icon_fill(c, ox, oy, 3, 4, 10, 9, col)
		action_icon_fill(c, ox, oy, 7, 5, 2, 7, Theme_Color{24, 34, 54, 255})
		action_icon_fill(c, ox, oy, 5, 7, 6, 2, Theme_Color{24, 34, 54, 255})
		action_icon_fill(c, ox, oy, 6, 2, 4, 2, col)
	case .Retype:
		// Two differently sized unit blocks connected by a swap arrow.
		action_icon_fill(c, ox, oy, 2, 4, 4, 6, col)
		action_icon_fill(c, ox, oy, 10, 6, 4, 6, col)
		action_icon_fill(c, ox, oy, 6, 6, 4, 2, col)
		action_icon_fill(c, ox, oy, 8, 4, 2, 2, col)
		action_icon_fill(c, ox, oy, 8, 8, 2, 2, col)
	case .SideSwap:
		// Flag pole/pennant with a rightward transfer arrow.
		action_icon_fill(c, ox, oy, 3, 2, 2, 12, col)
		action_icon_fill(c, ox, oy, 5, 3, 7, 1, col)
		action_icon_fill(c, ox, oy, 5, 4, 6, 1, col)
		action_icon_fill(c, ox, oy, 5, 5, 5, 1, col)
		action_icon_fill(c, ox, oy, 5, 6, 4, 1, col)
		action_icon_fill(c, ox, oy, 5, 7, 3, 1, col)
		action_icon_fill(c, ox, oy, 7, 10, 6, 2, col)
		action_icon_fill(c, ox, oy, 11, 8, 2, 2, col)
		action_icon_fill(c, ox, oy, 11, 12, 2, 2, col)
	case .Terrain:
		// Mountain silhouette for terrain alteration.
		action_icon_fill(c, ox, oy, 2, 12, 12, 2, col)
		action_icon_fill(c, ox, oy, 3, 10, 10, 2, col)
		action_icon_fill(c, ox, oy, 4, 8, 8, 2, col)
		action_icon_fill(c, ox, oy, 5, 6, 6, 2, col)
		action_icon_fill(c, ox, oy, 6, 4, 4, 2, col)
		action_icon_fill(c, ox, oy, 7, 2, 2, 2, col)
	case .TerrainAdd:
		// Mountain with a plus sign.
		action_icon_fill(c, ox, oy, 2, 12, 8, 2, col)
		action_icon_fill(c, ox, oy, 3, 10, 6, 2, col)
		action_icon_fill(c, ox, oy, 4, 8, 4, 2, col)
		action_icon_fill(c, ox, oy, 5, 6, 2, 2, col)
		action_icon_fill(c, ox, oy, 11, 3, 2, 8, col)
		action_icon_fill(c, ox, oy, 8, 6, 8, 2, col)
	case .TerrainDel:
		// Mountain with a minus sign.
		action_icon_fill(c, ox, oy, 2, 12, 8, 2, col)
		action_icon_fill(c, ox, oy, 3, 10, 6, 2, col)
		action_icon_fill(c, ox, oy, 4, 8, 4, 2, col)
		action_icon_fill(c, ox, oy, 5, 6, 2, 2, col)
		action_icon_fill(c, ox, oy, 8, 6, 7, 2, col)
	}
}

game_draw_plain_icon_button :: proc(
	c: ^Canvas,
	r: Rect,
	hot, selected, disabled: bool,
	icon_kind: Action_Icon_Kind,
) {
	bg := T_PANEL_LIGHT
	if disabled { bg = T_PANEL } else if selected { bg = T_SELECT } else if hot { bg = T_HOVER }
	theme_fill(c, r, bg)
	bc := T_ACCENT if selected else T_BORDER_DIM
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 1, bc[0], bc[1], bc[2], 255)
	col := T_DISABLED if disabled else ((T_ACCENT if selected || hot else Theme_Color{220, 228, 240, 255}))
	action_icon_draw(c, r.x + max(1, (r.w - 16) / 2), r.y + max(1, (r.h - 16) / 2), icon_kind, col)
}

game_draw_action_icon_button :: proc(
	app: ^UI_App,
	c: ^Canvas,
	r: Rect,
	hot, selected: bool,
	unit_type: i32,
	icon_kind: Action_Icon_Kind,
) {
	img: ^Image = nil
	if unit_type >= 0 && int(unit_type) < len(app.game.rt.st.units_def.rows) {
		name := engine.ui_unit_image_name(&app.game.rt.st, unit_type)
		if len(name) > 0 {
			img, _ = assets_get_image_fit(&app.assets, name, r.w - 4, r.h - 4)
		}
	}
	if img == nil {
		game_draw_plain_icon_button(c, r, hot, selected, false, icon_kind)
		return
	}
	bg := T_PANEL_LIGHT
	if selected { bg = T_SELECT } else if hot { bg = T_HOVER }
	theme_fill(c, r, bg)
	bc := T_ACCENT if selected else T_BORDER_DIM
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 1, bc[0], bc[1], bc[2], 255)
	iw := r.w - 4
	ih := r.h - 4
	if img.width == 1 && img.height == 1 {
		rp, gp, bp, _, okp := image_pixel(img, 0, 0)
		if okp { canvas_fill_rect(c, r.x + 2, r.y + 2, iw, ih, rp, gp, bp, 255) }
	} else {
		canvas_draw_image_scaled(c, img, r.x + 2, r.y + 2, iw, ih)
	}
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
	specs := [2]struct{kind: engine.Action_Index, prefix: string}{
		{.Develop, "Dev"}, {.Change_Type, "Type"},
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

app_dynamic_grid_cols :: proc(lay: Game_Layout) -> int {
	cell := Action_Icon_Size + Action_Icon_Gap
	return max(1, (lay.actions.w + Action_Icon_Gap) / cell)
}

app_dynamic_page_size :: proc(app: ^UI_App) -> int {
	lay := game_layout(app.canvas_w, app.canvas_h)
	if lay.actions.h < 30 { return 2 }
	return app_dynamic_grid_cols(lay) * 2
}

game_build_row_label :: proc(e: engine.UI_Unit_Type_Info) -> string {
	if e.count <= 0 && e.incomplete <= 0 { return e.name }
	if e.count > 0 && e.incomplete > 0 {
		return fmt.tprintf("%s %d (%d)", e.name, e.count, e.incomplete)
	}
	if e.count > 0 { return fmt.tprintf("%s %d", e.name, e.count) }
	return fmt.tprintf("%s (%d)", e.name, e.incomplete)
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

app_build_page_size :: proc(app: ^UI_App) -> int {
	lay := game_layout(app.canvas_w, app.canvas_h)
	return max(1, (lay.actions.h - 28) / 26)
}

app_build_page_count :: proc(app: ^UI_App, choices: []engine.UI_Choice) -> int {
	count := 0
	for c in choices { if c.legal { count += 1 } }
	if count == 0 { return 1 }
	ps := app_build_page_size(app)
	return (count + ps - 1) / ps
}

app_dynamic_page_step :: proc(app: ^UI_App, delta: int) {
	if app.pending_active && app.pending_kind == -7 {
		choices := engine.runtime_ui_build_choices(&app.game.rt, app.game.viewer_side, app.game.selected_unit)
		defer delete(choices)
		pages := app_build_page_count(app, choices)
		app.game.dynamic_page = clamp(app.game.dynamic_page + delta, 0, pages - 1)
		app.dirty = true
		return
	}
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
	theme_text_clipped(c, Rect{x = r.x + 4, y = r.y + 1, w = r.w - 36, h = 17},
		r.x + 4, r.y + 1, "UNIT TYPES / BUILD", T_ACCENT, 1.0)
	mat := g.material_statuses
	mat_h := 0
	if len(mat) > 0 { mat_h = 42 }
	list_h := max(16, r.h - 20 - mat_h)
	row_h := 19
	visible := max(1, list_h / row_h)
	max_scroll := max(0, len(g.unit_types) - visible)
	g.unit_list_scroll = clamp(g.unit_list_scroll, 0, max_scroll)
	build_choices: []engine.UI_Choice
	if g.has_rt && g.selected_unit > 0 {
		build_choices = engine.runtime_ui_build_choices(&g.rt, g.viewer_side, g.selected_unit)
	}
	defer delete(build_choices)
	if max_scroll > 0 {
		up := Rect{x = r.x + r.w - 42, y = r.y + 1, w = 18, h = 17}
		dn := Rect{x = r.x + r.w - 22, y = r.y + 1, w = 18, h = 17}
		theme_button(c, up, "^", rect_contains(up, app.hover_x, app.hover_y), false, g.unit_list_scroll <= 0)
		theme_button(c, dn, "v", rect_contains(dn, app.hover_x, app.hover_y), false, g.unit_list_scroll >= max_scroll)
		app_list_add_hot(app, up, .GameUnitScrollUp, 0, 0, "Scroll unit types up")
		app_list_add_hot(app, dn, .GameUnitScrollDown, 0, 0, "Scroll unit types down")
	}
	if len(g.unit_types) == 0 {
		theme_text_clipped(c, r, r.x + 5, r.y + 20, "(no available unit types)", T_TEXT_DIM, 0.9)
	} else {
		for i in 0 ..< visible {
			ti := g.unit_list_scroll + i
			if ti >= len(g.unit_types) { break }
			e := g.unit_types[ti]
			rr := Rect{x = r.x + 2, y = r.y + 20 + i * row_h, w = r.w - 4, h = row_h - 1}
			sel := g.selected_unit_type == e.utype
			hot := rect_contains(rr, app.hover_x, app.hover_y)
			buildable := false
			for ch in build_choices {
				if ch.value == e.utype && ch.legal { buildable = true; break }
			}
			if sel { theme_fill(c, rr, T_SELECT) }
			else if hot && buildable { theme_fill(c, rr, T_HOVER) }
			else if !buildable { theme_fill(c, rr, Theme_Color{25, 33, 47, 255}) }
			img: ^Image = nil
			uname := engine.ui_unit_image_name(&g.rt.st, e.utype)
			icon_sz := row_h - 6
			if len(uname) > 0 {
				img, _ = assets_get_image_fit(&app.assets, uname, icon_sz, icon_sz)
			}
			if img != nil {
				if img.width == 1 && img.height == 1 {
					rp, gp, bp, _, okp := image_pixel(img, 0, 0)
					if okp {
						if buildable {
							canvas_fill_rect(c, rr.x + 1, rr.y + 2, icon_sz, icon_sz, rp, gp, bp, 255)
						} else {
							canvas_fill_rect(c, rr.x + 1, rr.y + 2, icon_sz, icon_sz, rp / 2, gp / 2, bp / 2, 255)
						}
					}
				} else {
					canvas_draw_image_scaled(c, img, rr.x + 1, rr.y + 2, icon_sz, icon_sz)
					if !buildable {
						theme_fill(c, Rect{x = rr.x + 1, y = rr.y + 2, w = icon_sz, h = icon_sz},
							Theme_Color{18, 25, 38, 130})
					}
				}
			}
			label := game_build_row_label(e)
			if len(label) == 0 { label = e.name }
			cost := engine.runtime_ui_build_cost_text(&g.rt, g.viewer_side, g.selected_unit, e.utype)
			defer delete(cost)
			cost_w := text_width(cost, 0.8)
			cost_x := rr.x + rr.w - cost_w - 2
			name_w := max(20, cost_x - (rr.x + row_h) - 2)
			tcol := T_ACCENT if sel else (T_TEXT if buildable else T_DISABLED)
			theme_text_clipped(c, Rect{x = rr.x + row_h, y = rr.y, w = name_w, h = rr.h},
				rr.x + row_h, rr.y + 1, label, tcol, 0.9)
			theme_text_clipped(c, Rect{x = cost_x, y = rr.y, w = max(1, cost_w + 2), h = rr.h},
				cost_x, rr.y + 2, cost, T_TEXT_DIM if buildable else T_DISABLED, 0.8)
			app_list_add_hot(app, rr, .GameUnitType, int(e.utype), 1 if buildable else 0, e.name)
		}
	}
	if len(mat) > 0 {
		my := r.y + r.h - mat_h
		theme_text_clipped(c, r, r.x + 4, my, "MATERIAL      sup  prod  cap", T_ACCENT, 0.8)
		my += 13
		shown := 0
		for m in mat {
			if my + 12 > r.y + r.h { break }
			cap := ""
			if m.storage > 0 { cap = fmt.tprintf("%d%%", (m.supply * 100) / m.storage) }
			line := fmt.tprintf("%-12s %4d %5d %5s", m.name, m.supply, m.production, cap)
			theme_text_clipped(c, r, r.x + 4, my, line, T_TEXT_DIM, 0.8)
			my += 12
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
	case .Build:
		if app_offer_available_kind(app, i32(engine.Action_Index.Build)) { return false }
		if g.has_rt && g.selected_unit > 0 {
			choices := engine.runtime_ui_build_choices(&g.rt, g.viewer_side, g.selected_unit)
			defer delete(choices)
			for c in choices { if c.legal { return false } }
		}
		return true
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
	rh := rows * 20 + 4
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
			ir := Rect{x = rx + 2, y = ry + 2 + ii * 20, w = maxw - 4, h = 19}
			hot := rect_contains(ir, app.hover_x, app.hover_y)
			if hot { theme_fill(c, ir, T_SELECT) }
			label := fmt.tprintf("Give to %s", app_side_name(app, ch.value))
			theme_text_clipped(c, ir, ir.x + 4, ir.y + 3, label, T_TEXT, 1.0)
			app_list_add_hot(app, ir, .MenuGiveUnit, int(ch.value), 1, label)
		}
		delete(give_choices)
		return
	}
	for it, ii in items {
		ir := Rect{x = rx + 2, y = ry + 2 + ii * 20, w = maxw - 4, h = 19}
		kind := menu_item_kind(it.action)
		checked := app_menu_item_checked(app, it.action)
		disabled := app_menu_item_disabled(app, it.action)
		hot := rect_contains(ir, app.hover_x, app.hover_y) && !disabled
		if hot { theme_fill(c, ir, T_SELECT) }
		lbl := game_menu_item_label(it.label, kind, checked)
		theme_text_clipped(c, ir, ir.x + 4, ir.y + 3, lbl, T_DISABLED if disabled else (T_TEXT if !hot else T_ACCENT), 1.0)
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
			rh := len(items) * 20 + 4
			panel := Rect{x = rx, y = ry, w = maxw, h = rh}
			theme_panel(c, panel, Theme_Color{26, 35, 52, 255})
			sub_action: Menu_Action = .None
			sub_parent: Rect
			sub_x := 0
			for it, ii in items {
				kind := menu_item_kind(it.action)
				checked := app_menu_item_checked(app, it.action)
				disabled := app_menu_item_disabled(app, it.action)
				ir := Rect{x = rx + 2, y = ry + 2 + ii * 20, w = maxw - 4, h = 19}
				hot := rect_contains(ir, app.hover_x, app.hover_y) && !disabled
				if hot { theme_fill(c, ir, T_SELECT) }
				if kind == .Submenu && app.menu_submenu_open == int(it.action) { theme_fill(c, ir, T_SELECT) }
				label := game_menu_item_label(it.label, kind, checked)
				theme_text_clipped(c, ir, ir.x + 4, ir.y + 3, label,
					T_DISABLED if disabled else (T_TEXT if !hot else T_ACCENT), 1.0)
				if it.shortcut != "" {
					sw := text_width(it.shortcut, 1.0)
					theme_text_clipped(c, ir, ir.x + ir.w - sw - 5, ir.y + 4, it.shortcut, T_TEXT_DIM, 1.0)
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

game_draw_build_palette :: proc(app: ^UI_App, c: ^Canvas, lay: Game_Layout) {
	g := &app.game
	choices := engine.runtime_ui_build_choices(&g.rt, g.viewer_side, g.selected_unit)
	defer delete(choices)
	ps := app_build_page_size(app)
	pages := app_build_page_count(app, choices)
	if g.dynamic_page < 0 { g.dynamic_page = 0 }
	if g.dynamic_page >= pages { g.dynamic_page = pages - 1 }
	hdr := "BUILD UNIT"
	if pages > 1 { hdr = fmt.tprintf("BUILD UNIT %d/%d", g.dynamic_page + 1, pages) }
	theme_text_clipped(c, Rect{x = lay.actions.x, y = lay.actions.y, w = max(40, lay.actions.w - 80), h = 14},
		lay.actions.x, lay.actions.y, hdr, T_ACCENT, 1.0)
	hx := lay.actions.x + lay.actions.w
	hide_r := Rect{x = hx - 40, y = lay.actions.y, w = 40, h = 13}
	theme_button(c, hide_r, "Hide", rect_contains(hide_r, app.hover_x, app.hover_y), false, false)
	app_list_add_hot(app, hide_r, .GameActionHide, 0, 0, "Hide unit action panel")
	hx -= 42
	if pages > 1 {
		next_r := Rect{x = hx - 18, y = lay.actions.y, w = 18, h = 13}
		prev_r := Rect{x = hx - 38, y = lay.actions.y, w = 18, h = 13}
		theme_button(c, next_r, ">", rect_contains(next_r, app.hover_x, app.hover_y), false, g.dynamic_page >= pages - 1)
		theme_button(c, prev_r, "<", rect_contains(prev_r, app.hover_x, app.hover_y), false, g.dynamic_page <= 0)
		app_list_add_hot(app, prev_r, .GameActionPagePrev, 0, 0, "Previous build page")
		app_list_add_hot(app, next_r, .GameActionPageNext, 0, 0, "Next build page")
	}
	start := g.dynamic_page * ps
	idx := 0
	shown := 0
	for ch in choices {
		if !ch.legal { continue }
		if idx < start { idx += 1; continue }
		if shown >= ps { break }
		utype := ch.value
		name := fmt.tprintf("#%d", utype)
		if utype >= 0 && int(utype) < len(g.rt.st.units_def.rows) {
			name = g.rt.st.units_def.rows[utype].name
		}
		cost := engine.runtime_ui_build_cost_text(&g.rt, g.viewer_side, g.selected_unit, utype)
		defer delete(cost)
		row := Rect{x = lay.actions.x, y = lay.actions.y + 16 + shown * 26, w = lay.actions.w, h = 24}
		hot := rect_contains(row, app.hover_x, app.hover_y)
		if hot { theme_fill(c, row, T_HOVER) } else { theme_fill(c, row, T_PANEL_LIGHT) }
		canvas_stroke_rect(c, row.x, row.y, row.w, row.h, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
		// Unit sprite icon.
		icon_box := Rect{x = row.x + 2, y = row.y + 2, w = 20, h = 20}
		img: ^Image = nil
		uname := engine.ui_unit_image_name(&g.rt.st, utype)
		if len(uname) > 0 { img, _ = assets_get_image_fit(&app.assets, uname, 20, 20) }
		if img != nil {
			if img.width == 1 && img.height == 1 {
				rp, gp, bp, _, okp := image_pixel(img, 0, 0)
				if okp { canvas_fill_rect(c, icon_box.x, icon_box.y, 20, 20, rp, gp, bp, 255) }
			} else {
				canvas_draw_image_scaled(c, img, icon_box.x, icon_box.y, 20, 20)
			}
		} else {
			action_icon_draw(c, icon_box.x + 2, icon_box.y + 2, .Wrench, T_ACCENT)
		}
		// Name and authoritative construction cost.
		cost_w := text_width(cost, 0.85)
		cost_x := row.x + row.w - cost_w - 4
		name_w := max(20, cost_x - (row.x + 26) - 4)
		theme_text_clipped(c, Rect{x = row.x + 26, y = row.y, w = name_w, h = row.h},
			row.x + 26, row.y + 5, name, T_TEXT, 1.0)
		theme_text_clipped(c, Rect{x = cost_x, y = row.y, w = cost_w + 2, h = row.h},
			cost_x, row.y + 5, cost, T_ACCENT, 0.85)
		app_list_add_hot(app, row, .GameDynAction, int(Game_Dyn_Action.ArgAction), int(utype),
			fmt.tprintf("Build %s", name), -7)
		shown += 1
		idx += 1
	}
	if shown == 0 {
		theme_text_clipped(c, lay.actions, lay.actions.x, lay.actions.y + 18,
			"No unit types can be built here.", T_TEXT_DIM, 1.0)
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
			title := q.utype_name
			handle := ""
			if g.has_rt {
				handle = engine.runtime_ui_unit_handle(&g.rt, g.viewer_side, g.selected_unit)
				if len(handle) > 0 { title = handle }
			}
			// Classic unit-info card capitalizes the handle initial.
			display_title := engine.m9_capitalize(title)
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y, display_title, T_TEXT, 1.15)
			delete(display_title)
			if len(handle) > 0 { delete(handle) }
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 17, fmt.tprintf("side=%d x=%d y=%d z=%d", q.side_id, q.x, q.y, q.z), T_TEXT_DIM, 1.0)
			// Selected-unit health bar view (classic selected unit display).
			hp_y := unit_y + 33
			if q.hp_max > 0 && q.hp >= 0 {
				theme_text_clipped(c, Rect{x = lay.card.x + 5, y = hp_y - 1, w = 22, h = 17},
					lay.card.x + 5, hp_y, "HP", T_TEXT_DIM, 0.85)
				bar_w := max(20, lay.card.w - 38)
				map_draw_health_bar(c, lay.card.x + 28, hp_y + 2, bar_w, 8, q.hp, q.hp_max)
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 50,
					fmt.tprintf("hp=%d/%d acp=%d/%d", q.hp, q.hp_max, q.acp, q.init_acp), T_TEXT, 1.0)
			} else {
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 33,
					fmt.tprintf("hp=%d acp=%d/%d", q.hp, q.acp, q.init_acp), T_TEXT, 1.0)
			}
			plan_name := q.plan_type_name
			if len(plan_name) == 0 { plan_name = "?" }
			extra := ""
			if q.transport_uid > 0 { extra = fmt.tprintf(" inside=#%d", q.transport_uid) }
			if q.occupant_count > 0 {
				extra = fmt.tprintf("%s cargo=%d", extra, q.occupant_count)
			}
			theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 67,
				fmt.tprintf("plan=%s tasks=%d %s%s", plan_name, q.task_count,
					q.asleep ? "asleep" : "", extra), T_TEXT_DIM, 1.0)
			if q.from_view && !q.actor_present {
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 84, "foreign/visible view only", T_TEXT_DIM, 0.95)
			}
			if app.net.connected {
				line := fmt.tprintf("net side=%d turn=%d v=%d", app.net.assigned_side,
					app.net.turn, app.net.state_version)
				theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 84, line, T_TEXT_DIM, 0.95)
			} else {
				details := engine.runtime_ui_unit_detail_text(&g.rt, g.viewer_side, g.selected_unit)
				defer delete(details)
				detail_lines: [1]string
				detail_lines[0] = details
				wrapped_details: [dynamic]Log_Display_Line
				defer delete(wrapped_details)
				app_log_wrap_lines(detail_lines[:], max(20, lay.card.w - 10), 1.0, &wrapped_details)
				dy := unit_y + 83
				limit_y := lay.card.y + lay.card.h - 2
				for dl in wrapped_details {
					if dy + text_height(0.9) > limit_y { break }
					if dl.start_off < dl.end_off && dl.end_off <= len(details) {
						theme_text_clipped(c, lay.card, lay.card.x + 5, dy,
							details[dl.start_off:dl.end_off], T_TEXT_DIM, 0.9)
					}
					dy += 15
				}
			}
		}
	} else {
		theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y, "Click a unit on the map", T_TEXT_DIM, 1.05)
		theme_text_clipped(c, lay.card, lay.card.x + 5, unit_y + 13, "or Find Unit to select.", T_TEXT_DIM, 1.05)
	}

	// Side status summary.
	theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, lay.sideinfo.y, "SIDES", T_ACCENT, 1.1)
	if app.net.connected {
		sy := lay.sideinfo.y + 18
		net_lines := [5]string{
			fmt.tprintf("side=%d player=%d", app.net.assigned_side, app.net.player_id),
			fmt.tprintf("turn=%d version=%d", app.net.turn, app.net.state_version),
			fmt.tprintf("server=%s:%d", app.net.host, app.net.port),
			app.net.is_host ? "role=host" : "role=client",
			len(app.net.resume_token) > 0 ? "resume token saved" : "no resume token",
		}
		for line in net_lines {
			theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, sy, line,
				T_TEXT if app.net.is_host else T_TEXT_DIM, 0.95)
			sy += 16
		}
	} else if g.has_rt {
		rows := engine.runtime_ui_side_statuses(&g.rt)
		sy := lay.sideinfo.y + 18
		limit := max(1, (lay.sideinfo.h - 18) / 16)
		for &r, i in rows {
			if i >= limit { break }
			score_label := r.score_text
			if len(score_label) == 0 { score_label = fmt.tprintf("Score: %d", r.score) }
			line := fmt.tprintf("s%d %s %s %s %s %s", r.id, r.name,
				r.human ? "H" : (r.ai ? "AI" : "CPU"),
				r.finished ? "fin" : "act", score_label,
				len(r.advance_name) > 0 ? r.advance_name : "")
			col := T_ACCENT if r.id == g.viewer_side else T_TEXT_DIM
			theme_text_clipped(c, lay.sideinfo, lay.sideinfo.x, sy, line, col, 0.95)
			sy += 16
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
	ay := lay.actions.y + 17
	if app.dynamic_panel_visible && g.has_rt && g.selected_unit > 0 && !app.net.connected {
		entries := app_collect_dynamic_entries(app)
		defer delete(entries)
		app_dynamic_page_clamp(app, entries)
		if len(entries) > 0 {
			ps := app_dynamic_page_size(app)
			pages := app_dynamic_page_count(app, entries)
			cols := app_dynamic_grid_cols(lay)
			// Compact header controls: page fraction / prev / next / hide; the
			// ACTIONS title itself is drawn once above.
			hx := lay.actions.x + lay.actions.w
			hide_r := Rect{x = hx - 42, y = lay.actions.y, w = 42, h = 17}
			theme_button(c, hide_r, "Hide", rect_contains(hide_r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, hide_r, .GameActionHide, 0, 0, "Hide unit action panel")
			hx -= 44
			if pages > 1 {
				next_r := Rect{x = hx - 18, y = lay.actions.y, w = 18, h = 17}
				prev_r := Rect{x = hx - 38, y = lay.actions.y, w = 18, h = 17}
				theme_button(c, next_r, ">", rect_contains(next_r, app.hover_x, app.hover_y), false, false)
				theme_button(c, prev_r, "<", rect_contains(prev_r, app.hover_x, app.hover_y), false, false)
				app_list_add_hot(app, prev_r, .GameActionPagePrev, 0, 0, "Previous action page")
				app_list_add_hot(app, next_r, .GameActionPageNext, 0, 0, "Next action page")
				pg := fmt.tprintf("%d/%d", app.game.dynamic_page + 1, pages)
				pg_w := text_width(pg, 0.9)
				pg_x := prev_r.x - pg_w - 5
				theme_text_clipped(c, Rect{x = pg_x, y = lay.actions.y, w = pg_w + 2, h = 17},
					pg_x, lay.actions.y + 1, pg, T_TEXT_DIM, 0.9)
			}
			by := lay.actions.y + 20
			start := app.game.dynamic_page * ps
			shown_dyn := 0
			for i := 0; i < ps && start + i < len(entries); i += 1 {
				if shown_dyn >= cols * 2 { break }
				e := entries[start + i]
				col := shown_dyn % cols
				row := shown_dyn / cols
				br := Rect{
					x = lay.actions.x + col * (Action_Icon_Size + Action_Icon_Gap),
					y = by + row * (Action_Icon_Size + Action_Icon_Gap),
					w = Action_Icon_Size, h = Action_Icon_Size,
				}
				hot := rect_contains(br, app.hover_x, app.hover_y)
				selected := false
				unit_type: i32 = -1
				icon_kind := Action_Icon_Kind.Star
				#partial switch e.kind {
				case .Order:
					icon_kind = action_icon_for_order(Game_Dyn_Order(e.b))
				case .ResearchTopic:
					icon_kind = .Flask
				case .AutoResearch:
					icon_kind = .Gear
				case .ArgAction:
					unit_type = i32(e.b)
					if e.c >= 0 && e.c < len(gdl.ACTION_DEFS) {
						icon_kind = action_icon_for_offer(gdl.ACTION_DEFS[e.c].name)
					} else {
						icon_kind = .Wrench
					}
				}
				game_draw_action_icon_button(app, c, br, hot, selected, unit_type, icon_kind)
				app_list_add_hot(app, br, .GameDynAction, int(e.kind), e.b, e.label, e.c)
				shown_dyn += 1
			}
			rows_shown := (shown_dyn + cols - 1) / cols
			ay = by + rows_shown * (Action_Icon_Size + Action_Icon_Gap) + 2
		}
	}
	theme_text_clipped(c, Rect{x = lay.actions.x, y = ay, w = lay.actions.w, h = 12},
		lay.actions.x, ay, "OFFERS", T_TEXT_DIM, 0.9)
	ay += 11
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
		cols := app_dynamic_grid_cols(lay)
		avail_h := lay.actions.y + lay.actions.h - ay
		max_rows := max(1, (avail_h + Action_Icon_Gap) / (Action_Icon_Size + Action_Icon_Gap))
		shown := 0
		max_items := cols * max_rows
		for &offer, i in g.action_offers {
			if !offer.available { continue }
			if shown >= max_items { break }
			col := shown % cols
			row := shown / cols
			ar := Rect{
				x = lay.actions.x + col * (Action_Icon_Size + Action_Icon_Gap),
				y = ay + row * (Action_Icon_Size + Action_Icon_Gap),
				w = Action_Icon_Size, h = Action_Icon_Size,
			}
			hot := rect_contains(ar, app.hover_x, app.hover_y)
			selected := g.target_kind == offer.kind
			icon_kind := action_icon_for_offer(offer.name)
			game_draw_action_icon_button(app, c, ar, hot, selected, -1, icon_kind)
			app_list_add_hot(app, ar, .GameAction, i, 0, offer.name)
			shown += 1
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
	notice_scale :: f32(0.9)
	notice_line_h := max(13, text_line_height(notice_scale))
	app_log_wrap_lines(lines[:], max(8, nr.w - 20), notice_scale, &wrapped)
	max_lines := max(1, (nr.h - 18) / notice_line_h)
	if app.pref_notice_verbosity == 0 {
		max_lines = min(max_lines, 4)
	} else if app.pref_notice_verbosity >= 2 {
		max_lines = max(1, (nr.h - 18) / max(11, notice_line_h - 2))
	}
	app.notice_max_scroll = max(0, len(wrapped) - max_lines)
	app.notice_scroll = clamp(app.notice_scroll, 0, app.notice_max_scroll)
	start := max(0, len(wrapped) - max_lines - app.notice_scroll)
	for i := 0; i < max_lines && start + i < len(wrapped); i += 1 {
		dl := wrapped[start + i]
		if dl.src_index < 0 || dl.src_index >= len(lines) { continue }
		src := lines[dl.src_index]
		text := src[dl.start_off:dl.end_off]
		theme_text_clipped(c, Rect{x = nr.x + 4, y = ny, w = nr.w - 18, h = notice_line_h},
			nr.x + 4, ny, text, T_TEXT_DIM, notice_scale)
		ny += notice_line_h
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
		track_y := track.y + (track.h - track_h) * (app.notice_max_scroll - app.notice_scroll) / max(app.notice_max_scroll, 1)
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
		tip_icon: ^Image = nil
		tip_title := ""
		tip_cost := ""
		tip_line1 := ""
		tip_line2 := ""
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
		} else if hover_kind == .GameUnitType {
			ut := i32(hover_hot.a)
			if ut >= 0 && int(ut) < len(g.rt.st.units_def.rows) {
				tip_title = g.rt.st.units_def.rows[ut].name
				tip_cost = engine.runtime_ui_build_cost_text(&g.rt, g.viewer_side,
					g.selected_unit, ut)
				uname := engine.ui_unit_image_name(&g.rt.st, ut)
				if len(uname) > 0 {
					tip_icon, _ = assets_get_image_fit(&app.assets, uname, 48, 48)
				}
				if hover_hot.b != 0 {
					tip_line1 = "Left-click: single production"
					tip_line2 = "Right-click: continuous production"
				} else {
					tip_line1 = "Not buildable for the selected unit"
				}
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
		} else if hover_kind == .GameAction && len(hover_label) > 0 {
			tip = game_action_help_text(hover_label)
		} else if hover_kind == .GameDynAction && len(hover_label) > 0 {
			if strings.has_prefix(hover_label, "Build ") {
				tip = fmt.tprintf("%s (left-click: single, right-click: continuous)", hover_label)
			} else {
				tip = game_dyn_help_text(hover_label)
			}
		} else if hover_kind != Hot_Kind.None && len(hover_label) > 0 {
			tip = hover_label
		}
		if len(tip_title) > 0 {
			icon_sz := 48
			text_w := max(text_width(tip_title, 1.05),
				max(text_width(tip_cost, 0.85), max(text_width(tip_line1, 0.9), text_width(tip_line2, 0.9))))
			tw := min(lay.map_rect.w - 8, max(180, icon_sz + text_w + 28))
			th := max(icon_sz, 62) + 12
			tr := Rect{x = clamp(app.hover_x + 12, lay.map_rect.x + 2, lay.map_rect.x + lay.map_rect.w - tw - 2),
				y = clamp(app.hover_y + 18, lay.map_rect.y + 2, lay.map_rect.y + lay.map_rect.h - th - 2),
				w = tw, h = th}
			if tr.x < lay.map_rect.x { tr.x = lay.map_rect.x + 2 }
			if tr.x + tr.w > lay.map_rect.x + lay.map_rect.w { tr.x = lay.map_rect.x + lay.map_rect.w - tr.w - 2 }
			if tr.y < lay.map_rect.y { tr.y = lay.map_rect.y + 2 }
			if tr.y + tr.h > lay.map_rect.y + lay.map_rect.h { tr.y = lay.map_rect.y + lay.map_rect.h - tr.h - 2 }
			theme_panel(c, tr, Theme_Color{20, 30, 46, 245})
			ix := tr.x + 7
			iy := tr.y + (tr.h - icon_sz) / 2
			if tip_icon != nil {
				if tip_icon.width == 1 && tip_icon.height == 1 {
					rp, gp, bp, _, okp := image_pixel(tip_icon, 0, 0)
					if okp { canvas_fill_rect(c, ix, iy, icon_sz, icon_sz, rp, gp, bp, 255) }
				} else {
					dw := icon_sz
					dh := icon_sz
					if tip_icon.width != tip_icon.height {
						if tip_icon.width > tip_icon.height {
							dh = max(1, (icon_sz * tip_icon.height) / tip_icon.width)
						} else {
							dw = max(1, (icon_sz * tip_icon.width) / tip_icon.height)
						}
					}
					canvas_draw_image_scaled(c, tip_icon, ix + (icon_sz - dw) / 2, iy + (icon_sz - dh) / 2, dw, dh)
				}
			}
			tx := ix + icon_sz + 8
			theme_text_clipped(c, tr, tx, tr.y + 6, tip_title, T_TEXT, 1.05)
			theme_text_clipped(c, tr, tx, tr.y + 23, tip_cost, T_TEXT_DIM, 0.85)
			theme_text_clipped(c, tr, tx, tr.y + 38, tip_line1, T_ACCENT, 0.9)
			theme_text_clipped(c, tr, tx, tr.y + 53, tip_line2, T_TEXT_DIM, 0.9)
		} else if len(tip) > 0 {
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
		if len(tip_cost) > 0 { delete(tip_cost) }
	}

	// Status/footer.
	theme_fill(c, lay.status, T_FOOTER)
	canvas_fill_rect(c, 0, lay.status.y, lay.status.w, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	status_line := g.status
	if len(status_line) == 0 { status_line = "Ready" }
	full_help := "F1 help | G grid | C coords | +/- zoom | Tab unit | Z mode | F end turn | Esc cancel"
	short_help := "F1 help | Esc cancel"
	status_px := text_width(status_line, 1.1)
	help := ""
	help_px := 0
	if status_px + text_width(full_help, 1.0) + 20 <= lay.status.w - 12 {
		help = full_help
		help_px = text_width(full_help, 1.0)
	} else if status_px + text_width(short_help, 1.0) + 20 <= lay.status.w - 12 {
		help = short_help
		help_px = text_width(short_help, 1.0)
	}
	status_clip := Rect{x = 0, y = lay.status.y, w = lay.status.w, h = lay.status.h}
	if help_px > 0 {
		help_x := lay.status.w - help_px - 8
		status_clip.w = max(1, help_x - 4)
		theme_text_clipped(c, lay.status, help_x, lay.status.y + 6, help, T_TEXT_DIM, 1.0)
	}
	theme_text_clipped(c, status_clip, 6, lay.status.y + 6, status_line, T_TEXT, 1.1)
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
