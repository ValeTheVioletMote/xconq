package ui

import "core:fmt"
import "core:strconv"
import "core:strings"

import "mercurius:engine"
import "mercurius:gdl"

// Native UI application controller: setup screen, game screen, dialogs, input
// dispatch, save/load/network-safe paths, and headless script hooks. Platform
// backends (SDL3) only forward logical Events and present the framebuffer.

ui_app_new :: proc(lib_root: string, save_root := ".") -> (app: UI_App, err: string) {
	app.lib_root = strings.clone(lib_root)
	app.save_root = strings.clone(save_root)
	app.setup, err = setup_model_new(lib_root)
	if err != "" { return app, err }
	assets, aerr := assets_open(lib_root)
	if aerr == "" {
		app.assets = assets
		app.assets_ok = true
	}
	app.screen = .Setup
	app.menu_open = -1
	app.menu_hover = -1
	app.dialog = .None
	app.game.selected_unit = -1
	app.game.target_kind = -1
	app.game.viewer_side = 1
	app.game.mapview = map_view_default()
	app.game.options = Map_Options{
		meridian_interval = 30,
		contour_interval = 100,
	}
	app.game.status = strings.clone("Ready")
	app.game.save_path = strings.clone("out/mercurius/tmp/ui_save.mrcs")
	app.canvas_w = 960
	app.canvas_h = 600
	app.dirty = true
	app.setup_list_scroll = 0
	app.player_scroll = 0
	app.library_scroll = 0
	app_reload_preview(&app)
	return app, ""
}

ui_app_destroy :: proc(app: ^UI_App) {
	if app.game.has_rt { engine.runtime_destroy(&app.game.rt) }
	if app.game.proj_valid { engine.projection_clear(&app.game.proj) }
	delete(app.game.status)
	delete(app.game.save_path)
	delete(app.game.targets)
	delete(app.game.action_offers)
	for s in app.game.log_lines { delete(s) }
	delete(app.game.log_lines)
	if app.assets_ok { asset_library_destroy(&app.assets) }
	setup_model_destroy(&app.setup)
	for i := 0; i < len(app.icons); i += 1 {
		delete(app.icons[i].name)
		if app.icons[i].alive { image_destroy(&app.icons[i].img) }
	}
	delete(app.icons)
	delete(app.save_root)
	delete(app.lib_root)
	delete(app.dialog_command)
	delete(app.dialog_title)
	delete(app.dialog_message)
	delete(app.preview_key)
	if app.preview_valid { image_destroy(&app.preview_img) }
	delete(app.hots)
	app^ = {}
}

app_reload_preview :: proc(app: ^UI_App) {
	if app.preview_valid && app.preview_key == app.setup.preview_path { return }
	if app.preview_valid { image_destroy(&app.preview_img); app.preview_valid = false }
	if len(app.preview_key) > 0 { delete(app.preview_key); app.preview_key = "" }
	if len(app.setup.preview_path) == 0 { return }
	app.preview_key = strings.clone(app.setup.preview_path)
	img, err := gif_decode_file(app.setup.preview_path)
	if err == "" {
		app.preview_img = img
		app.preview_valid = true
	}
}

app_get_icon :: proc(app: ^UI_App, name: string) -> ^Image {
	if len(name) == 0 || name == "none" || !app.assets_ok { return nil }
	for &ic, i in app.icons {
		if ic.alive && ic.name == name { return &app.icons[i].img }
	}
	if len(app.icons) >= 64 {
		// Evict the first live entry deterministically.
		for &ic in app.icons {
			if ic.alive {
				image_destroy(&ic.img)
				delete(ic.name)
				ic.name = ""
				ic.alive = false
				break
			}
		}
	}
	src, err := assets_get_image(&app.assets, name)
	if err != "" || src == nil { return nil }
	trimmed, did_trim := image_trim_opaque(src)
	img: Image
	if did_trim {
		img = trimmed
	} else {
		img, _ = image_crop(src, 0, 0, src.width, src.height)
	}
	slot := -1
	for &ic, i in app.icons {
		if !ic.alive { slot = i; break }
	}
	if slot < 0 { slot = len(app.icons); append(&app.icons, Icon_Cache_Entry{}) }
	app.icons[slot] = Icon_Cache_Entry{name = strings.clone(name), img = img, alive = true}
	return &app.icons[slot].img
}

app_set_text :: proc(app: ^UI_App, s: string) {
	n := min(len(s), len(app.text_buf) - 1)
	for i := 0; i < n; i += 1 { app.text_buf[i] = s[i] }
	app.text_len = n
}

app_text_string :: proc(app: ^UI_App) -> string {
	return string(app.text_buf[:app.text_len])
}

setup_world_focus_for_field :: proc(field: int) -> Text_Focus {
	switch field {
	case 0: return .SetupWorldWidth
	case 1: return .SetupWorldHeight
	case 2: return .SetupWorldCircumference
	}
	return .None
}

setup_world_field_for_focus :: proc(focus: Text_Focus) -> int {
	#partial switch focus {
	case .SetupWorldWidth: return 0
	case .SetupWorldHeight: return 1
	case .SetupWorldCircumference: return 2
	}
	return -1
}

app_text_append :: proc(app: ^UI_App, s: string) {
	if setup_world_field_for_focus(app.text_focus) >= 0 {
		if app.text_select_all {
			app.text_len = 0
			app.text_select_all = false
		}
		for i := 0; i < len(s) && app.text_len < 5; i += 1 {
			c := s[i]
			if c < '0' || c > '9' { continue }
			app.text_buf[app.text_len] = c
			app.text_len += 1
		}
		return
	}
	for i := 0; i < len(s) && app.text_len < len(app.text_buf) - 1; i += 1 {
		c := s[i]
		if c < 0x20 || c == 0x7f { continue }
		app.text_buf[app.text_len] = c
		app.text_len += 1
	}
	if app.text_focus == .SetupSearch {
		setup_set_query(&app.setup, app_text_string(app))
	}
}

app_setup_world_commit_focus :: proc(app: ^UI_App) {
	field := setup_world_field_for_focus(app.text_focus)
	if field < 0 { return }
	if app.setup.supports_world_size {
		if value, ok := strconv.parse_int(app_text_string(app)); ok {
			setup_world_set(&app.setup, field, i32(value))
		}
	}
	app_clear_text_focus(app)
	app.dirty = true
}

app_text_backspace :: proc(app: ^UI_App) {
	if app.text_len <= 0 { return }
	if app.text_select_all {
		app.text_len = 0
		app.text_select_all = false
		return
	}
	app.text_len -= 1
	for app.text_len > 0 && (app.text_buf[app.text_len] & 0xC0) == 0x80 {
		app.text_len -= 1
	}
	if app.text_focus == .SetupSearch {
		setup_set_query(&app.setup, app_text_string(app))
	}
}

app_text_delete :: proc(app: ^UI_App) {
	// Delete acts as backspace for end-of-line simple input fields.
	app_text_backspace(app)
}

app_focus_text :: proc(app: ^UI_App, focus: Text_Focus, initial: string) {
	app.text_focus = focus
	app_set_text(app, initial)
	app.text_select_all = setup_world_field_for_focus(focus) >= 0
}

app_clear_text_focus :: proc(app: ^UI_App) {
	app.text_focus = .None
	app.text_select_all = false
}

app_free_dialog_strings :: proc(app: ^UI_App) {
	if len(app.dialog_command) > 0 { delete(app.dialog_command); app.dialog_command = "" }
	if len(app.dialog_title) > 0 { delete(app.dialog_title); app.dialog_title = "" }
	if len(app.dialog_message) > 0 { delete(app.dialog_message); app.dialog_message = "" }
}

app_open_dialog :: proc(app: ^UI_App, dlg: UI_Dialog, title, message: string, initial: string, cmd := "") {
	app_free_dialog_strings(app)
	app.dialog = dlg
	app.dialog_title = strings.clone(title)
	app.dialog_message = strings.clone(message)
	app.dialog_command = strings.clone(cmd)
	if dlg == .SaveAs || dlg == .Open || dlg == .Chat || dlg == .FindUnit || dlg == .CommandPrompt {
		app_focus_text(app, .DialogInput, initial)
	} else {
		app_clear_text_focus(app)
	}
	app.dirty = true
}

app_close_dialog :: proc(app: ^UI_App) {
	app.dialog = .None
	app_free_dialog_strings(app)
	app_clear_text_focus(app)
	app.dirty = true
}

app_free_game :: proc(app: ^UI_App) {
	if app.game.proj_valid { engine.projection_clear(&app.game.proj); app.game.proj_valid = false }
	if app.game.has_rt {
		engine.runtime_destroy(&app.game.rt)
		app.game.has_rt = false
	}
	app.game.selected_unit = -1
	app.game.attack_mode = false
	app.game.selected_action = 0
	app.game.target_kind = -1
	if len(app.game.targets) > 0 { delete(app.game.targets); app.game.targets = nil }
	if len(app.game.action_offers) > 0 { delete(app.game.action_offers); app.game.action_offers = nil }
	app.game.offers_valid = false
	app.game.design_mode = false
}

app_cancel_targeting :: proc(app: ^UI_App) {
	app.game.target_kind = -1
	app.game.attack_mode = false
	if len(app.game.targets) > 0 { delete(app.game.targets); app.game.targets = nil }
}

app_refresh_offers :: proc(app: ^UI_App) {
	g := &app.game
	if len(g.action_offers) > 0 { delete(g.action_offers); g.action_offers = nil }
	if !g.has_rt || g.selected_unit <= 0 {
		g.offers_valid = true
		return
	}
	g.action_offers = engine.runtime_ui_action_offers(&g.rt, g.viewer_side, g.selected_unit)
	g.offers_valid = true
}

app_begin_targeting :: proc(app: ^UI_App, kind: i32) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	app_cancel_targeting(app)
	g.target_kind = kind
	g.attack_mode = kind == i32(engine.Action_Index.Attack)
	if len(g.targets) > 0 { delete(g.targets); g.targets = nil }
	g.targets = engine.runtime_ui_action_targets(&g.rt, g.viewer_side, g.selected_unit, kind)
	if len(g.action_offers) > 0 {
		for &o in g.action_offers {
			if o.kind == kind {
				app_set_status(app, fmt.tprintf("Choose target for %s (%d legal)", o.name, len(g.targets)))
				break
			}
		}
	}
	app.dirty = true
}

app_check_game_over :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt || !engine.runtime_net_ended(&g.rt) { return }
	if app.dialog != .None { return }
	rep := app_side_report(app, true)
	app_open_dialog(app, .GameOver, "Game Over", rep, "")
	delete(rep)
	app_cancel_targeting(app)
	app_set_status(app, "Game over")
}

app_game_refresh :: proc(app: ^UI_App) -> bool {
	g := &app.game
	if !g.has_rt { return false }
	new_side := engine.runtime_ui_active_side_id(&g.rt)
	if new_side != g.viewer_side {
		g.selected_unit = -1
		app_cancel_targeting(app)
	}
	g.viewer_side = new_side
	if g.proj_valid { engine.projection_clear(&g.proj); g.proj_valid = false }
	p, ok := engine.runtime_side_projection(&g.rt, g.viewer_side)
	if ok {
		g.proj = p
		g.proj_valid = true
	}
	// Selection validity: keep selected id if still visible/owned.
	if g.selected_unit > 0 {
		q := engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, g.selected_unit)
		if !q.found || !q.alive {
			g.selected_unit = -1
			app_cancel_targeting(app)
		}
	}
	app_refresh_offers(app)
	// Target lists depend on current state/projection; refresh an armed mode.
	if g.target_kind >= 0 && g.selected_unit > 0 {
		if len(g.targets) > 0 { delete(g.targets); g.targets = nil }
		g.targets = engine.runtime_ui_action_targets(&g.rt, g.viewer_side, g.selected_unit, g.target_kind)
	}
	return ok
}

app_map_center_on :: proc(app: ^UI_App, lr: Rect, cx, cy: f32) {
	g := &app.game
	if !g.has_rt { return }
	ww := int(g.rt.st.area.width)
	wh := int(g.rt.st.area.height)
	if g.options.isometric {
		map_view_center_on_iso(&g.mapview, lr, cx, cy, ww, wh)
	} else {
		map_view_center_on(&g.mapview, lr, cx, cy, wh)
	}
}

app_map_clamp :: proc(app: ^UI_App, lr: Rect) {
	g := &app.game
	if !g.has_rt { return }
	ww := int(g.rt.st.area.width)
	wh := int(g.rt.st.area.height)
	if g.options.isometric {
		map_view_clamp_iso(&g.mapview, lr, ww, wh)
	} else {
		map_view_clamp(&g.mapview, lr, ww, wh, g.rt.st.area.xwrap)
	}
}

app_map_tile_at :: proc(app: ^UI_App, lr: Rect, px, py: int) -> (i32, i32, bool) {
	g := &app.game
	if !g.has_rt { return 0, 0, false }
	wh := int(g.rt.st.area.height)
	if g.options.isometric {
		return map_view_tile_at_iso(&g.mapview, lr, px, py, wh)
	}
	ww := int(g.rt.st.area.width)
	return map_view_tile_at(&g.mapview, lr, px, py, ww, wh, g.rt.st.area.xwrap)
}

app_game_reset_view :: proc(app: ^UI_App, map_rect: Rect) {
	g := &app.game
	if !g.has_rt { return }
	// Focus the first own unit, else map center.
	cx := f32(g.rt.st.area.width) * 0.5
	cy := f32(g.rt.st.area.height) * 0.5
	if g.proj_valid && len(g.proj.own_units) > 0 {
		ou := &g.proj.own_units[0]
		cx = f32(ou.x); cy = f32(ou.y)
	}
	app_map_center_on(app, map_rect, cx, cy)
	app_map_clamp(app, map_rect)
}

app_start_game :: proc(app: ^UI_App, seed: u64 = 12345) -> bool {
	rt, err := setup_configured_runtime(&app.setup, seed)
	if err != "" {
		app_open_dialog(app, .About, "Cannot Start Game", err, "")
		app.dialog = .About
		app.dirty = true
		return false
	}
	app_free_game(app)
	app.game.rt = rt
	app.game.has_rt = true
	app.screen = .Game
	app.menu_open = -1
	app.notice_scroll = 0
	app.game.attack_mode = false
	app.game.target_kind = -1
	app.game.design_mode = false
	// Initialize view and status from live turn/AI state.
	_ = engine.runtime_run_turn(&app.game.rt)
	app_game_refresh(app)
	app.game.mapview = map_view_default()
	// World might be large; startup zoom fits the configured default screen.
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	app_game_reset_view(app, lr)
	app_set_status(app, fmt.tprintf("Started %s. Turn %d, side %d.",
		app.setup.selected,
		engine.init_globals_get_int(&app.game.rt.st, "turn"),
		app.game.viewer_side))
	app.dirty = true
	return true
}

app_load_game_file :: proc(app: ^UI_App, path: string) -> bool {
	rt, err := engine.runtime_load_file(path, app.save_root)
	if err != "" {
		app_set_status(app, fmt.tprintf("load failed: %s", err))
		return false
	}
	app_free_game(app)
	app.game.rt = rt
	app.game.has_rt = true
	if len(app.game.save_path) > 0 { delete(app.game.save_path) }
	app.game.save_path = strings.clone(path)
	app.screen = .Game
	app_close_dialog_silent(app)
	_ = app_game_refresh(app)
	app.game.mapview = map_view_default()
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	app_game_reset_view(app, lr)
	app_set_status(app, fmt.tprintf("Loaded %s. Turn %d, side %d.",
		path, engine.init_globals_get_int(&app.game.rt.st, "turn"), app.game.viewer_side))
	app.dirty = true
	return true
}

app_close_dialog_silent :: proc(app: ^UI_App) {
	app.dialog = .None
	app_free_dialog_strings(app)
	app_clear_text_focus(app)
}

app_save_game_file :: proc(app: ^UI_App, path: string) -> bool {
	if !app.game.has_rt { return false }
	err := engine.runtime_save_file(&app.game.rt, path, app.save_root)
	if err != "" {
		app_set_status(app, fmt.tprintf("save failed: %s", err))
		return false
	}
	if len(app.game.save_path) > 0 { delete(app.game.save_path) }
	app.game.save_path = strings.clone(path)
	app_set_status(app, fmt.tprintf("Saved %s", path))
	return true
}

app_run_command :: proc(app: ^UI_App, line: string) -> bool {
	g := &app.game
	if !g.has_rt {
		app_set_status(app, "No game running")
		return false
	}
	side_id := engine.runtime_ui_active_side_id(&g.rt)
	res := engine.runtime_net_execute_command(&g.rt, line, side_id, true, true, true)
	ok := res.status == .Accepted
	if len(res.display_line) > 0 {
		app_set_status(app, res.display_line)
	} else {
		app_set_status(app, fmt.tprintf("%s %s", res.status == .Accepted ? "ok" : "reject", res.command_name))
	}
	engine.net_command_result_destroy(&res)
	_ = app_game_refresh(app)
	app_check_game_over(app)
	app.dirty = true
	return ok
}

app_select_unit :: proc(app: ^UI_App, uid: i32) -> bool {
	g := &app.game
	if !g.has_rt || uid <= 0 { g.selected_unit = -1; return false }
	q := engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, uid)
	if !q.found || !q.alive { g.selected_unit = -1; return false }
	app_cancel_targeting(app)
	g.selected_unit = uid
	app_refresh_offers(app)
	app_set_status(app, fmt.tprintf("Selected %s #%d at %d,%d (hp=%d acp=%d)",
		q.utype_name, q.id, q.x, q.y, q.hp, q.acp))
	app.dirty = true
	return true
}

app_selected_query :: proc(app: ^UI_App) -> engine.Query_Unit_Result {
	if !app.game.has_rt || app.game.selected_unit <= 0 { return {} }
	return engine.runtime_query_unit_for_side(&app.game.rt, app.game.viewer_side, app.game.selected_unit)
}

app_handle_menu_action :: proc(app: ^UI_App, action: Menu_Action) -> bool {
	g := &app.game
	#partial switch action {
	case .NewGame:
		app.screen = .Setup
		app.menu_open = -1
		app_reload_preview(app)
		app.dirty = true
		return true
	case .Quit:
		app.quit_requested = true
		return true
	case .Open:
		app_open_dialog(app, .Open, "Open Saved Game",
			"Enter a save path under the configured save root. Enter confirms, Esc cancels.",
			app.game.save_path, "")
		return true
	case .Save:
		if !g.has_rt { app_set_status(app, "No game to save"); return false }
		if len(g.save_path) == 0 {
			app_open_dialog(app, .SaveAs, "Save Game As", "Enter destination path.", "", "")
		} else {
			_ = app_save_game_file(app, g.save_path)
		}
		return true
	case .SaveAs:
		if !g.has_rt { app_set_status(app, "No game to save"); return false }
		app_open_dialog(app, .SaveAs, "Save Game As", "Enter destination path.", g.save_path, "")
		return true
	case .Chat:
		app_open_dialog(app, .Chat, "Chat", "Type a message; Enter commits.", "", "")
		return true
	case .Preferences:
		app_open_dialog(app, .Preferences, "Preferences",
			"Portable CPU framebuffer UI. View toggles live in the View menu. Save root is fixed by launch configuration for path safety. DPI/window scaling is handled by the SDL3 backend.", "", "")
		return true
	case .DesignMode:
		if !g.has_rt { return false }
		g.design_mode = !g.design_mode
		app_set_status(app, g.design_mode ? "Design mode enabled" : "Design mode disabled")
		app.dirty = true
		return true
	case .FindUnit:
		app_open_dialog(app, .FindUnit, "Find Unit", "Enter unit id and press Enter.", "", "")
		return true
	case .Closeup:
		if g.selected_unit > 0 {
			q := app_selected_query(app)
			if q.found {
				lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
				app_map_center_on(app, lr, f32(q.x), f32(q.y))
				app_map_clamp(app, lr)
			}
		}
		app.dirty = true
		return true
	case .HelpKeys:
		app_open_dialog(app, .Help, "Quick Help",
			"F1 help | + / - / 0 zoom | G grid | C coordinates | Tab next unit | F end turn | Ctrl+S save | Ctrl+O open | Ctrl+Q quit | drag middle/right to pan | click unit/select, click cell to move, Attack Mode then click target.", "", "")
		return true
	case .About:
		app_open_dialog(app, .About, "About Mercurius",
			fmt.tprintf("%s\nNative Odin CPU-framebuffer UI on portable SDL3.", engine.version_string()), "", "")
		return true
	case .Scores:
		rep := app_side_report(app, true)
		app_open_dialog(app, .Scores, "Scores", rep, "", "")
		delete(rep)
		return true
	case .Research, .ResearchReport:
		rep := app_side_report(app, false)
		app_open_dialog(app, .Research, "Research", rep, "", "")
		delete(rep)
		return true
	case .Recenter:
		if g.has_rt {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			app_game_reset_view(app, lr)
			app.dirty = true
		}
		return true
	case .Closer, .ZoomIn:
		if g.has_rt {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			map_view_zoom(&g.mapview, lr, 1)
			app_map_clamp(app, lr)
			app.dirty = true
		}
		return true
	case .Farther, .ZoomOut:
		if g.has_rt {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			map_view_zoom(&g.mapview, lr, -1)
			app_map_clamp(app, lr)
			app.dirty = true
		}
		return true
	case .ResetZoom:
		if g.has_rt {
			g.mapview.zoom_idx = 3
			g.mapview.tile_size = Map_Zoom_Levels[3]
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			app_game_reset_view(app, lr)
			app.dirty = true
		}
		return true
	case .Grid: g.options.grid = !g.options.grid; app.dirty = true; return true
	case .Coordinates: g.options.coordinates = !g.options.coordinates; app.dirty = true; return true
	case .ShowAll:
		g.options.coverage = !g.options.coverage
		g.options.feature_boundaries = !g.options.feature_boundaries
		app.dirty = true; return true
	case .Power: g.options.power = !g.options.power; app.dirty = true; return true
	case .Coverage: g.options.coverage = !g.options.coverage; app.dirty = true; return true
	case .Elevations: g.options.elevations = !g.options.elevations; app.dirty = true; return true
	case .Lighting: g.options.lighting = !g.options.lighting; app.dirty = true; return true
	case .People: g.options.people = !g.options.people; app.dirty = true; return true
	case .Control: g.options.control = !g.options.control; app.dirty = true; return true
	case .Temperature: g.options.temperature = !g.options.temperature; app.dirty = true; return true
	case .Winds: g.options.winds = !g.options.winds; app.dirty = true; return true
	case .Clouds: g.options.clouds = !g.options.clouds; app.dirty = true; return true
	case .UnitNames: g.options.unit_names = !g.options.unit_names; app.dirty = true; return true
	case .FeatureNames: g.options.feature_names = !g.options.feature_names; app.dirty = true; return true
	case .FeatureBoundaries: g.options.feature_boundaries = !g.options.feature_boundaries; app.dirty = true; return true
	case .Meridians: g.options.meridians = !g.options.meridians; app.dirty = true; return true
	case .MeridianInterval:
		g.options.meridian_interval = g.options.meridian_interval == 30 ? 10 : (g.options.meridian_interval == 10 ? 60 : 30)
		app.dirty = true; return true
	case .ContourInterval:
		g.options.contour_interval = g.options.contour_interval == 100 ? 50 : (g.options.contour_interval == 50 ? 250 : 100)
		app.dirty = true; return true
	case .AiInfo: g.options.ai_info = !g.options.ai_info; app.dirty = true; return true
	case .Isometric:
		if g.has_rt {
			g.options.isometric = !g.options.isometric
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			app_game_reset_view(app, lr)
			app_set_status(app, g.options.isometric ? "Isometric billboard view" : "Classic top-down view")
			app.dirty = true
		}
		return true
	case .AttackMode:
		if g.has_rt && g.selected_unit > 0 {
			if g.target_kind == i32(engine.Action_Index.Attack) {
				app_cancel_targeting(app)
				app_set_status(app, "Attack mode off")
			} else {
				app_begin_targeting(app, i32(engine.Action_Index.Attack))
				g.attack_mode = true
				app_set_status(app, "Attack mode: click a target unit/cell")
			}
			app.dirty = true
			return true
		}
		app_set_status(app, "Select a unit first")
		return false
	case .Return, .Wake, .Sleep, .Reserve, .Idle, .Delay:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		cmd := ""
		#partial switch action {
		case .Return: cmd = "return"
		case .Wake: cmd = "wake"
		case .Sleep: cmd = "sleep"
		case .Reserve: cmd = "reserve"
		case .Idle: cmd = "idle"
		case .Delay: cmd = "delay"
		}
		return app_run_command(app, fmt.tprintf("(%d %d %s)", g.viewer_side, g.selected_unit, cmd))
	case .Produce:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Produce", "produce <material> <count>", "", "produce")
		return true
	case .Develop:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Develop", "develop <unit-type>", "", "develop")
		return true
	case .Toolup:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Toolup", "toolup <unit-type>", "", "toolup")
		return true
	case .Build:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Build", "build <unit-id>", "", "build")
		return true
	case .Repair:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Repair", "repair <unit-id>", "", "repair")
		return true
	case .ChangeType:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .CommandPrompt, "Change Type", "change-type <unit-type>", "", "change-type")
		return true
	case .Plan:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .Plan, "Unit Plan", "Choose a plan for the selected unit.", "", "")
		return true
	case .Doctrine:
		if !g.has_rt { return false }
		app_open_dialog(app, .CommandPrompt, "Doctrine", "doctrine set <property> <value>", "", "doctrine")
		return true
	case .Agreement:
		if !g.has_rt { return false }
		app_open_dialog(app, .CommandPrompt, "Agreement", "agreement-draft <title>", "", "agreement-draft")
		return true
	}
	return false
}

app_side_report :: proc(app: ^UI_App, scores: bool) -> string {
	if !app.game.has_rt { return "No game running" }
	rows := engine.runtime_ui_side_statuses(&app.game.rt)
	defer engine.runtime_ui_side_statuses_destroy(rows)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if scores {
		strings.write_string(&b, "Score summary\n")
		for &r in rows {
			fmt.sbprintf(&b, "Side %d %s: score=%d treasury=%d units=%d%s\n",
				r.id, r.name, r.score, r.treasury_sum, r.unit_count,
				r.finished ? " [finished]" : "")
		}
	} else {
		strings.write_string(&b, "Research summary\n")
		for &r in rows {
			fmt.sbprintf(&b, "Side %d %s: %s\n", r.id, r.name,
				len(r.advance_name) > 0 ? r.advance_name : "no research topic")
		}
	}
	if turn := engine.init_globals_get_int(&app.game.rt.st, "turn"); turn >= 0 {
		fmt.sbprintf(&b, "Turn: %d", turn)
	}
	return strings.clone(strings.to_string(b))
}

app_dialog_confirm :: proc(app: ^UI_App) {
	g := &app.game
	text := app_text_string(app)
	#partial switch app.dialog {
	case .SaveAs:
		if len(text) == 0 {
			app_set_status(app, "Save cancelled: empty path")
		} else if app_save_game_file(app, text) {
			app_close_dialog(app)
			return
		}
		app.dirty = true
		return
	case .Open:
		if len(text) == 0 {
			app_set_status(app, "Open cancelled: empty path")
		} else if app_load_game_file(app, text) {
			return
		}
		app.dirty = true
		return
	case .FindUnit:
		id_i, ok := strconv.parse_int(text)
		id := i32(id_i)
		if !ok || !g.has_rt {
			app_set_status(app, "Invalid unit id")
		} else if app_select_unit(app, id) {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			q := app_selected_query(app)
			if q.found {
				app_map_center_on(app, lr, f32(q.x), f32(q.y))
				app_map_clamp(app, lr)
			}
			app_close_dialog(app)
			return
		}
		app.dirty = true
		return
	case .Chat:
		if len(strings.trim_space(text)) == 0 {
			app_set_status(app, "Chat cancelled")
		} else {
			app_set_status(app, fmt.tprintf("Chat: %s", text))
		}
		app_close_dialog(app)
		return
	case .CommandPrompt:
		spec := strings.trim_space(text)
		if len(spec) == 0 {
			app_set_status(app, "Command cancelled: empty input")
			app_close_dialog(app)
			return
		}
		cmd_name := app.dialog_command
		app_close_dialog(app)
		if !g.has_rt { return }
		line := ""
		if strings.has_prefix(spec, "(") {
			line = spec
		} else if len(cmd_name) > 0 {
			if g.selected_unit <= 0 {
				app_set_status(app, "Select a unit first")
				return
			}
			line = fmt.tprintf("(%d %d %s %s)", engine.runtime_ui_active_side_id(&g.rt), g.selected_unit, cmd_name, spec)
		} else {
			line = fmt.tprintf("(%d %s)", engine.runtime_ui_active_side_id(&g.rt), spec)
		}
		_ = app_run_command(app, line)
		return
	}
	app_close_dialog(app)
}

app_plan_select :: proc(app: ^UI_App, plan_index: int) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { app_close_dialog(app); return }
	err := engine.runtime_ui_set_plan(&g.rt, g.selected_unit, i32(plan_index))
	if err != "" {
		app_set_status(app, err)
	} else {
		app_set_status(app, fmt.tprintf("Plan set: %s", gdl.PLAN_DEFS[plan_index]))
		_ = app_game_refresh(app)
	}
	app_close_dialog(app)
}

app_cycle_own_unit :: proc(app: ^UI_App, delta: int) {
	g := &app.game
	if !g.has_rt || !g.proj_valid || delta == 0 { return }
	ids := engine.runtime_ui_own_unit_ids(&g.rt, &g.proj)
	defer delete(ids)
	if len(ids) == 0 { return }
	cur := -1
	for id, i in ids {
		if id == g.selected_unit { cur = i; break }
	}
	next := (cur + delta + len(ids)) % len(ids)
	if cur < 0 && delta < 0 { next = len(ids) - 1 }
	if app_select_unit(app, ids[next]) {
		q := app_selected_query(app)
		if q.found {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			app_map_center_on(app, lr, f32(q.x), f32(q.y))
			app_map_clamp(app, lr)
		}
		app.dirty = true
	}
}

app_handle_key :: proc(app: ^UI_App, ev: Event) -> bool {
	// Dialog input handling first.
	if app.dialog != .None {
		if app.text_focus == .DialogInput {
			if ev.key == .Escape { app_close_dialog(app); return true }
			if ev.key == .Enter { app_dialog_confirm(app); return true }
			if ev.key == .Backspace { app_text_backspace(app); app.dirty = true; return true }
			if ev.key == .Delete { app_text_delete(app); app.dirty = true; return true }
			if ev.ctrl && ev.key == .A {
				app.text_len = 0
				if app.text_focus == .SetupSearch { setup_set_query(&app.setup, "") }
				app.dirty = true; return true
			}
		}
		if ev.key == .Escape { app_close_dialog(app); return true }
		if ev.key == .F1 { app_open_dialog(app, .Help, "Quick Help", "Esc closes dialogs.", "", ""); return true }
		return false
	}
	// Setup world-size numeric field editing.
	if setup_world_field_for_focus(app.text_focus) >= 0 {
		#partial switch ev.key {
		case .Enter, .Tab:
			app_setup_world_commit_focus(app); return true
		case .Escape:
			app_clear_text_focus(app); app.dirty = true; return true
		case .Backspace:
			app_text_backspace(app); app.dirty = true; return true
		case .Delete:
			app_text_delete(app); app.dirty = true; return true
		case .A:
			if ev.ctrl { app.text_len = 0; app.text_select_all = false; app.dirty = true; return true }
		}
		return true
	}
	// Setup search text focus.
	if app.text_focus == .SetupSearch {
		if ev.key == .Escape || ev.key == .Enter {
			app_clear_text_focus(app); app.dirty = true; return true
		}
		if ev.key == .Backspace { app_text_backspace(app); app.dirty = true; return true }
		if ev.key == .Delete { app_text_delete(app); app.dirty = true; return true }
	}
	// Menus.
	if app.menu_open >= 0 {
		if ev.key == .Escape { app.menu_open = -1; app.dirty = true; return true }
	}
	// Shortcuts.
	sc := shortcut_action_for_key(ev.key, ev.ctrl, ev.shift)
	if sc.ok {
		_ = app_handle_menu_action(app, sc.action)
		return true
	}
	if app.screen == .Setup {
		#partial switch ev.key {
		case .Up:
			app_setup_move_selection(app, -1); return true
		case .Down:
			app_setup_move_selection(app, 1); return true
		case .F1:
			app_open_dialog(app, .Help, "Quick Help",
				"Setup: click a module, choose genre category, toggle unfinished, configure sides/players, then Start Game. Enter activates search field.", "", "")
			return true
		case .Tab:
			if app.text_focus == .SetupSearch { app_clear_text_focus(app) }
			else { app_focus_text(app, .SetupSearch, app.setup.query) }
			app.dirty = true; return true
		}
		if ev.key == .Escape { app.quit_requested = true; return true }
		return false
	}
	// Game view keys.
	g := &app.game
	if !g.has_rt { return false }
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	#partial switch ev.key {
	case .F:
		if !ev.ctrl {
			app_end_turn(app)
			return true
		}
	case .Up, .K:
		map_view_pan(&g.mapview, 0, g.mapview.tile_size)
		app_map_clamp(app, lr)
		app.dirty = true; return true
	case .Down, .J:
		map_view_pan(&g.mapview, 0, -g.mapview.tile_size)
		app_map_clamp(app, lr)
		app.dirty = true; return true
	case .Left:
		map_view_pan(&g.mapview, g.mapview.tile_size, 0)
		app_map_clamp(app, lr)
		app.dirty = true; return true
	case .Right:
		map_view_pan(&g.mapview, -g.mapview.tile_size, 0)
		app_map_clamp(app, lr)
		app.dirty = true; return true
	case .Escape:
		if g.target_kind >= 0 || g.attack_mode {
			app_cancel_targeting(app)
			app_set_status(app, "Targeting cancelled")
		} else if g.design_mode {
			g.design_mode = false
			app_set_status(app, "Design mode disabled")
		} else if g.selected_unit > 0 {
			g.selected_unit = -1
		} else {
			app.quit_requested = true
		}
		app.dirty = true; return true
	case .Tab:
		app_cycle_own_unit(app, -1 if ev.shift else 1)
		return true
	case .Enter:
		app_open_dialog(app, .CommandPrompt, "Command", "Enter a command or script line.", "", "")
		return true
	case .Slash:
		if ev.shift { app_open_dialog(app, .Help, "Quick Help", "Enter opens the command prompt.", "", ""); return true }
	case .P:
		if !ev.ctrl { _ = app_handle_menu_action(app, .Plan); return true }
	}
	if ev.key == .G && !ev.ctrl { _ = app_handle_menu_action(app, .Grid); return true }
	if ev.key == .C && !ev.ctrl { _ = app_handle_menu_action(app, .Coordinates); return true }
	return false
}

app_handle_text :: proc(app: ^UI_App, text: string) -> bool {
	if app.text_focus == .None { return false }
	app_text_append(app, text)
	app.text_events += 1
	app.dirty = true
	return true
}

app_setup_move_selection :: proc(app: ^UI_App, delta: int) {
	entries := setup_filtered_entries(&app.setup)
	defer setup_filtered_destroy(entries)
	if len(entries) == 0 { return }
	cur := -1
	for idx, ei in entries {
		if app.setup.catalog.entries[ei].name == app.setup.selected { cur = idx; break }
	}
	next := cur + delta
	if next < 0 { next = 0 }
	if next >= len(entries) { next = len(entries) - 1 }
	name := app.setup.catalog.entries[entries[next]].name
	_ = setup_select(&app.setup, name)
	app_reload_preview(app)
	app_setup_ensure_selected_visible(app)
	app.dirty = true
}

app_setup_ensure_selected_visible :: proc(app: ^UI_App) {
	lay := setup_layout(app.canvas_w, app.canvas_h)
	rows := setup_rows_build(&app.setup)
	defer setup_rows_destroy(&rows)
	visible_rows := max(1, lay.list.h / 17)
	sel_row := -1
	for row, i in rows.rows {
		if row.kind == .Module && app.setup.catalog.entries[row.entry_index].name == app.setup.selected {
			sel_row = i
			break
		}
	}
	if sel_row < 0 { return }
	if sel_row < app.setup_list_scroll {
		app.setup_list_scroll = sel_row
	} else if sel_row >= app.setup_list_scroll + visible_rows {
		app.setup_list_scroll = sel_row - visible_rows + 1
	}
	if app.setup_list_scroll < 0 { app.setup_list_scroll = 0 }
}

app_handle_event :: proc(app: ^UI_App, ev: Event) -> bool {
	app.events_handled += 1
	#partial switch ev.kind {
	case .Mouse_Move:
		app.hover_x = ev.x
		app.hover_y = ev.y
		if app.drag_pan && app.screen == .Game && app.game.has_rt {
			dx := ev.x - app.drag_last_x
			dy := ev.y - app.drag_last_y
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			map_view_pan(&app.game.mapview, dx, dy)
			app_map_clamp(app, lr)
			app.drag_last_x = ev.x
			app.drag_last_y = ev.y
			app.dirty = true
			return true
		}
		app.dirty = true
		return false
	case .Mouse_Leave:
		app.hover_x = -10000; app.hover_y = -10000
		app.drag_pan = false
		app.dirty = true
		return false
	case .Mouse_Down:
		app.mouse_down = true
		app.hover_x = ev.x; app.hover_y = ev.y
		if ev.button == 2 || ev.button == 3 {
			if app.screen == .Game && app.dialog == .None && app.menu_open < 0 {
				app.drag_pan = true
				app.drag_last_x = ev.x; app.drag_last_y = ev.y
				return true
			}
		}
		handled := app_handle_click(app, ev.x, ev.y, ev.button)
		app.dirty = true
		return handled
	case .Mouse_Up:
		app.mouse_down = false
		app.drag_pan = false
		return false
	case .Mouse_Wheel:
		if app.screen == .Setup {
			lay := setup_layout(app.canvas_w, app.canvas_h)
			if rect_contains(lay.list, ev.x, ev.y) {
				rows := setup_rows_build(&app.setup)
				defer setup_rows_destroy(&rows)
				visible_rows := max(1, lay.list.h / 17)
				max_scroll := max(0, len(rows.rows) - visible_rows)
				app.setup_list_scroll = clamp(app.setup_list_scroll - ev.wheel_y * 3, 0, max_scroll)
				app.dirty = true
				return true
			}
			if rect_contains(lay.players, ev.x, ev.y) {
				setup_scroll_players(app, -ev.wheel_y * 2)
				return true
			}
			if rect_contains(lay.library, ev.x, ev.y) {
				setup_scroll_library(app, -ev.wheel_y * 2)
				return true
			}
		} else if app.screen == .Game && app.game.has_rt && app.menu_open < 0 && app.dialog == .None {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			if rect_contains(lr, ev.x, ev.y) {
				map_view_zoom(&app.game.mapview, lr, 1 if ev.wheel_y > 0 else -1)
				app_map_clamp(app, lr)
				app.dirty = true
				return true
			}
		}
		return false
	case .Key_Down:
		app.keys_handled += 1
		return app_handle_key(app, ev)
	case .Text_Input:
		return app_handle_text(app, ev.text)
	case .Window_Resize:
		if ev.window_w > 0 && ev.window_h > 0 {
			app.canvas_w = max(ev.window_w, 320)
			app.canvas_h = max(ev.window_h, 240)
			// Keep map view clamped after logical resize.
			if app.screen == .Game && app.game.has_rt {
				lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
				app_map_clamp(app, lr)
			}
			app.dirty = true
		}
		return true
	case .Dpi_Changed, .Focus:
		app.dirty = true
		return true
	}
	return false
}

// ---- Setup hot actions ----

app_setup_select_module :: proc(app: ^UI_App, name: string) {
	err := setup_select(&app.setup, name)
	if err != "" {
		if len(app.setup.preview_error) == 0 {
			app.setup.preview_error = strings.clone(err)
		} else if app.setup.preview_error != err {
			delete(app.setup.preview_error)
			app.setup.preview_error = strings.clone(err)
		}
		app.dirty = true
		return
	}
	// Preserve the module list scroll position when clicking an item; the
	// side/faction lists are rebuilt for the new module.
	app.player_scroll = 0
	app.library_scroll = 0
	app_reload_preview(app)
	app.dirty = true
}

app_setup_toggle_category :: proc(app: ^UI_App, delta: int) {
	cats := setup_available_categories(&app.setup)
	defer setup_categories_destroy(cats)
	if len(cats) == 0 { return }
	cur := 0
	for c, i in cats { if c == app.setup.category { cur = i; break } }
	next := (cur + delta + len(cats)) % len(cats)
	if len(app.setup.category) > 0 { delete(app.setup.category) }
	app.setup.category = strings.clone(cats[next])
	app.setup_list_scroll = 0
	app.dirty = true
}

app_setup_toggle_unfinished :: proc(app: ^UI_App) {
	app.setup.show_unfinished = !app.setup.show_unfinished
	app.setup_list_scroll = 0
	app.dirty = true
}

app_setup_adjust_world :: proc(app: ^UI_App, field: int, delta: i32) {
	if !app.setup.supports_world_size { return }
	setup_world_add(&app.setup, field, delta)
	app.dirty = true
}

app_setup_hot_click :: proc(app: ^UI_App, hot: Hot_Region) {
	if setup_world_field_for_focus(app.text_focus) >= 0 {
		app_setup_world_commit_focus(app)
	}
	#partial switch hot.kind {
	case .SetupCategoryPrev: app_setup_toggle_category(app, -1)
	case .SetupCategoryNext: app_setup_toggle_category(app, 1)
	case .SetupUnfinished: app_setup_toggle_unfinished(app)
	case .SetupModule:
		if hot.a >= 0 && hot.a < len(app.setup.catalog.entries) {
			app_setup_select_module(app, app.setup.catalog.entries[hot.a].name)
		}
	case .SetupVariant:
		if hot.a >= 0 && hot.a < len(app.setup.bool_toggles) {
			t := &app.setup.bool_toggles[hot.a]
			setup_set_bool_variant(&app.setup, t.key, !t.value)
			app.dirty = true
		}
	case .SetupWorldWidthDown: app_setup_adjust_world(app, 0, -1)
	case .SetupWorldWidthUp: app_setup_adjust_world(app, 0, 1)
	case .SetupWorldHeightDown: app_setup_adjust_world(app, 1, -1)
	case .SetupWorldHeightUp: app_setup_adjust_world(app, 1, 1)
	case .SetupWorldCircDown: app_setup_adjust_world(app, 2, -1)
	case .SetupWorldCircUp: app_setup_adjust_world(app, 2, 1)
	case .SetupWorldValue:
		field := clamp(hot.a, 0, 2)
		if app.setup.supports_world_size {
			app_focus_text(app, setup_world_focus_for_field(field),
				fmt.tprintf("%d", setup_world_get(&app.setup, field)))
			app.dirty = true
		}
	case .SetupWorldStep:
		field := clamp(hot.a, 0, 2)
		if app.setup.supports_world_size {
			setup_world_add(&app.setup, field, i32(hot.b))
			app.dirty = true
		}
	case .SetupStart:
		_ = app_start_game(app)
	case .SetupPlayerRow:
		if hot.a >= 0 && hot.a < len(app.setup.players) {
			app.setup.selected_player = hot.a
			app.dirty = true
		}
	case .SetupRole:
		setup_toggle_role(&app.setup, hot.a)
		app.dirty = true
	case .SetupExchange:
		setup_exchange_selected(&app.setup)
		app.dirty = true
	case .SetupRandomName:
		setup_randomize_name(&app.setup)
		app.dirty = true
	case .SetupAddSide:
		setup_add_player(&app.setup)
		app.dirty = true
	case .SetupRemoveSide:
		if setup_remove_selected(&app.setup) { app.dirty = true }
	case .SetupAdvDown:
		setup_adjust_advantage(&app.setup, -1); app.dirty = true
	case .SetupAdvUp:
		setup_adjust_advantage(&app.setup, 1); app.dirty = true
	case .SetupLibraryEntry:
		setup_select_library_entry(&app.setup, hot.a); app.dirty = true
	case .SetupPlayerScrollUp:
		setup_scroll_players(app, -1)
	case .SetupPlayerScrollDown:
		setup_scroll_players(app, 1)
	case .SetupLibraryScrollUp:
		setup_scroll_library(app, -1)
	case .SetupLibraryScrollDown:
		setup_scroll_library(app, 1)
	case .SetupScrollUp:
		rows := setup_rows_build(&app.setup)
		defer setup_rows_destroy(&rows)
		lay := setup_layout(app.canvas_w, app.canvas_h)
		visible_rows := max(1, lay.list.h / 17)
		max_scroll := max(0, len(rows.rows) - visible_rows)
		app.setup_list_scroll = clamp(app.setup_list_scroll - 8, 0, max_scroll)
		app.dirty = true
	case .SetupScrollDown:
		rows := setup_rows_build(&app.setup)
		defer setup_rows_destroy(&rows)
		lay := setup_layout(app.canvas_w, app.canvas_h)
		visible_rows := max(1, lay.list.h / 17)
		max_scroll := max(0, len(rows.rows) - visible_rows)
		app.setup_list_scroll = clamp(app.setup_list_scroll + 8, 0, max_scroll)
		app.dirty = true
	}
}

app_handle_click :: proc(app: ^UI_App, x, y: int, button: u8) -> bool {
	// Dialog modal click handling: confirm/close buttons only.
	if app.dialog != .None {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if !rect_contains(h.rect, x, y) { continue }
			#partial switch h.kind {
			case .DialogClose:
				app_close_dialog(app)
				return true
			case .DialogConfirm:
				app_dialog_confirm(app)
				return true
			case .PlanChoice:
				app_plan_select(app, h.a)
				return true
			}
		}
		// Clicking the dim area outside dialog closes it.
		app_close_dialog(app)
		return true
	}
	// Menu bar/popup gets priority.
	if app.menu_open >= 0 {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if rect_contains(h.rect, x, y) && h.kind == .MenuItem {
				app.menu_open = -1
				_ = app_handle_menu_action(app, Menu_Action(h.a))
				return true
			}
		}
	}
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if !rect_contains(h.rect, x, y) { continue }
		#partial switch h.kind {
		case .MenuBar:
			app.menu_open = -1 if app.menu_open == h.a else h.a
			app.dirty = true
			return true
		case .MenuItem:
			app.menu_open = -1
			_ = app_handle_menu_action(app, Menu_Action(h.a))
			return true
		case .SetupCategory, .SetupCategoryPrev, .SetupCategoryNext, .SetupUnfinished,
		     .SetupModule, .SetupVariant, .SetupWorldWidthDown, .SetupWorldWidthUp,
		     .SetupWorldHeightDown, .SetupWorldHeightUp, .SetupWorldCircDown, .SetupWorldCircUp,
		     .SetupWorldValue, .SetupWorldStep,
		     .SetupStart, .SetupPlayerRow, .SetupRole, .SetupExchange, .SetupRandomName,
		     .SetupAddSide, .SetupRemoveSide, .SetupAdvDown, .SetupAdvUp, .SetupLibraryEntry,
		     .SetupPlayerScrollUp, .SetupPlayerScrollDown,
		     .SetupLibraryScrollUp, .SetupLibraryScrollDown,
		     .SetupScrollUp, .SetupScrollDown:
			app_setup_hot_click(app, h)
			return true
		case .GameEndTurn:
			if app.game.has_rt { app_end_turn(app) }
			return true
		case .GameAction:
			app_game_action_click(app, h.a)
			return true
		case .DesignTerrain:
			if app.game.has_rt && len(app.game.rt.st.terrain.rows) > 0 {
				n := len(app.game.rt.st.terrain.rows)
				app.game.design_terrain = (h.a + n) % n
				app.dirty = true
			}
			return true
		case .DesignUnit:
			if app.game.has_rt && len(app.game.rt.st.units_def.rows) > 0 {
				n := len(app.game.rt.st.units_def.rows)
				app.game.design_unit = (h.a + n) % n
				app.dirty = true
			}
			return true
		case .DesignPlace:
			app.game.design_place = !app.game.design_place
			app.dirty = true
			return true
		case .GameMap:
			app_game_map_click(app, x, y)
			return true
		}
	}
	// Menu close on any other click.
	if app.menu_open >= 0 { app.menu_open = -1; app.dirty = true; return true }
	// Clicking empty setup area commits world-field edits and clears search focus.
	if app.screen == .Setup && setup_world_field_for_focus(app.text_focus) >= 0 {
		app_setup_world_commit_focus(app)
	}
	if app.screen == .Setup && app.text_focus == .SetupSearch {
		app_clear_text_focus(app)
	}
	return false
}

// ---- Game hot actions ----

app_end_turn :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	app_cancel_targeting(app)
	res := engine.runtime_ui_end_turn(&g.rt, g.viewer_side)
	if len(res.display_line) > 0 {
		app_set_status(app, res.display_line)
	} else {
		app_set_status(app, fmt.tprintf("%s %s", res.status == .Accepted ? "ok" : "reject", res.command_name))
	}
	engine.net_command_result_destroy(&res)
	_ = app_game_refresh(app)
	app_check_game_over(app)
	app.dirty = true
}

app_execute_structured_action :: proc(app: ^UI_App, kind: i32) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	app_cancel_targeting(app)
	action := engine.Action_State{kind = kind}
	res := engine.runtime_ui_execute_action(&g.rt, g.viewer_side, g.selected_unit, action)
	ok := res.status == .Accepted
	if len(res.display_line) > 0 {
		app_set_status(app, res.display_line)
	} else {
		app_set_status(app, fmt.tprintf("%s %s", ok ? "ok" : "reject", res.command_name))
	}
	engine.net_command_result_destroy(&res)
	_ = app_game_refresh(app)
	app_check_game_over(app)
	app.dirty = true
	return ok
}

app_game_action_click :: proc(app: ^UI_App, index: int) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	if !g.offers_valid { app_refresh_offers(app) }
	if index < 0 || index >= len(g.action_offers) { return }
	offer := &g.action_offers[index]
	if !offer.available {
		app_set_status(app, fmt.tprintf("%s: %s", offer.name, engine.action_result_name(offer.result)))
		return
	}
	if offer.target_mode != .None {
		app_begin_targeting(app, offer.kind)
		return
	}
	// Core parameterless actions execute through the structured engine API.
	// Remaining parameterized actions still use the command-prompt fallback
	// until their picker/dialog surfaces land.
	#partial switch engine.Action_Index(offer.kind) {
	case .None, .Disband:
		_ = app_execute_structured_action(app, offer.kind)
	case:
		app_open_dialog(app, .CommandPrompt, fmt.tprintf("Action: %s", offer.name),
			offer.name, "", offer.name)
	}
	app.dirty = true
}

app_choose_action :: proc(app: ^UI_App, name: string) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	if !g.offers_valid { app_refresh_offers(app) }
	for i := 0; i < len(g.action_offers); i += 1 {
		if g.action_offers[i].name == name {
			if !g.action_offers[i].available {
				app_set_status(app, fmt.tprintf("%s: %s", name, engine.action_result_name(g.action_offers[i].result)))
				return false
			}
			app_game_action_click(app, i)
			return true
		}
	}
	app_set_status(app, fmt.tprintf("Action not available: %s", name))
	return false
}

app_game_map_click :: proc(app: ^UI_App, px, py: int) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	tx, ty, ok := app_map_tile_at(app, lr, px, py)
	if !ok { return }
	g.last_x = tx; g.last_y = ty
	// Design mode paints terrain or places units through the M14 headless API.
	if g.design_mode {
		if g.design_place {
			if len(g.rt.st.units_def.rows) == 0 { return }
			ti := clamp(g.design_unit, 0, len(g.rt.st.units_def.rows) - 1)
			ut_name := g.rt.st.units_def.rows[ti].name
			uid, derr := engine.design_create_unit(&g.rt.st, ut_name, g.viewer_side, tx, ty)
			if derr != "" { app_set_status(app, derr) }
			else {
				g.selected_unit = uid
				app_set_status(app, fmt.tprintf("Placed unit %s #%d at %d,%d", ut_name, uid, tx, ty))
			}
		} else {
			if len(g.rt.st.terrain.rows) == 0 { return }
			ti := clamp(g.design_terrain, 0, len(g.rt.st.terrain.rows) - 1)
			derr := engine.design_paint_cell(&g.rt.st, tx, ty, 0, ti)
			if derr != "" { app_set_status(app, derr) }
			else { app_set_status(app, fmt.tprintf("Painted %s at %d,%d", g.rt.st.terrain.rows[ti].name, tx, ty)) }
		}
		_ = app_game_refresh(app)
		app.dirty = true
		return
	}
	if !engine.runtime_ui_cell_info(&g.rt, &g.proj, tx, ty).visible {
		app_set_status(app, "Cell is not visible")
		return
	}
	stack := engine.runtime_ui_units_at_cell(&g.rt, &g.proj, tx, ty)
	defer delete(stack)
	uid_at: i32 = stack[0] if len(stack) > 0 else -1
	// Structured target mode: resolve target from engine-offered targets and
	// execute the exact action through the same authoritative pipeline.
	if g.target_kind >= 0 && g.selected_unit > 0 {
		kind := g.target_kind
		target, found := engine.runtime_ui_resolve_target(&g.rt, g.viewer_side,
			g.selected_unit, kind, tx, ty, uid_at)
		if !found {
			rslt := engine.runtime_ui_action_target_result(&g.rt, g.viewer_side,
				g.selected_unit, kind, uid_at, tx, ty)
			app_set_status(app, fmt.tprintf("No legal target at %d,%d: %s",
				tx, ty, engine.action_result_name(rslt)))
			return
		}
		res := engine.runtime_ui_execute_target_action(&g.rt, g.viewer_side,
			g.selected_unit, kind, target.unit_id, target.x, target.y)
		if len(res.display_line) > 0 {
			app_set_status(app, res.display_line)
		} else {
			app_set_status(app, fmt.tprintf("%s action", res.status == .Accepted ? "ok" : "reject"))
		}
		engine.net_command_result_destroy(&res)
		app_cancel_targeting(app)
		_ = app_game_refresh(app)
		app_check_game_over(app)
		app.dirty = true
		return
	}
	if len(stack) > 0 {
		chosen := stack[0]
		if len(stack) > 1 {
			for id, i in stack {
				if id == g.selected_unit {
					chosen = stack[(i + 1) % len(stack)]
					break
				}
			}
		}
		if app_select_unit(app, chosen) { return }
	}
	if g.selected_unit > 0 {
		res := engine.runtime_ui_execute_target_action(&g.rt, g.viewer_side,
			g.selected_unit, i32(engine.Action_Index.Move), 0, tx, ty)
		if len(res.display_line) > 0 {
			app_set_status(app, res.display_line)
		} else {
			app_set_status(app, fmt.tprintf("%s move", res.status == .Accepted ? "ok" : "reject"))
		}
		engine.net_command_result_destroy(&res)
		_ = app_game_refresh(app)
		app_check_game_over(app)
		app.dirty = true
	} else {
		app_set_status(app, fmt.tprintf("Cell %d,%d selected (no unit)", tx, ty))
	}
}

// ---- Draw dispatch ----

ui_app_draw :: proc(app: ^UI_App, fb: ^Framebuffer) {
	app.canvas_w = fb.width
	app.canvas_h = fb.height
	app_list_clear(app)
	c := canvas_init(fb)
	canvas_clear(&c, T_BG[0], T_BG[1], T_BG[2], T_BG[3])
	if app.screen == .Setup {
		setup_screen_draw(app, &c)
	} else {
		game_screen_draw(app, &c)
	}
	if app.dialog != .None {
		app_dialog_draw(app, &c)
	}
	app.hover_x = app.hover_x
	app.render_frames += 1
	app.dirty = false
}

app_dialog_draw :: proc(app: ^UI_App, c: ^Canvas) {
	// Dim background then modal centered and clipped to canvas.
	canvas_fill_rect(c, 0, 0, c.fb.width, c.fb.height, 4, 8, 14, 150)
	w := min(560, c.fb.width - 40)
	h_plan := 0
	if app.dialog == .Plan { h_plan = 30 + 30 * len(gdl.PLAN_DEFS) + 44 }
	h := 190 if h_plan == 0 else h_plan
	if app.dialog == .Scores || app.dialog == .Research || app.dialog == .ResearchReport { h = 260 }
	x := (c.fb.width - w) / 2
	y := (c.fb.height - h) / 2
	panel := Rect{x = x, y = y, w = w, h = h}
	canvas_push_clip(c, Rect{x = 0, y = 0, w = c.fb.width, h = c.fb.height})
	theme_panel(c, panel)
	title := app.dialog_title
	if len(title) == 0 {
		#partial switch app.dialog {
		case .Help: title = "Quick Help"
		case .About: title = "About"
		case .Scores: title = "Scores"
		case .Research, .ResearchReport: title = "Research"
		case .FindUnit: title = "Find Unit"
		case .SaveAs: title = "Save Game As"
		case .Open: title = "Open Saved Game"
		case .Chat: title = "Chat"
		case .Preferences: title = "Preferences"
		case .CommandPrompt: title = "Command"
		case .Plan: title = "Unit Plan"
		}
	}
	theme_text_clipped(c, Rect{x = x + 12, y = y + 8, w = w - 24, h = 20}, x + 12, y + 8, title, T_ACCENT, 1.6)
	canvas_fill_rect(c, x + 10, y + 32, w - 20, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	msg_rect := Rect{x = x + 12, y = y + 42, w = w - 24, h = h - 96}
	// Word-wrap dialog message with simple line splitting/newlines and clipping.
	message := app.dialog_message
	if len(message) == 0 { message = "" }
	ly := y + 44
	mi := 0
	// Parse lines/newlines manually.
	start := 0
	for i := 0; i <= len(message) && ly < y + h - 52; i += 1 {
		if i == len(message) || message[i] == '\n' {
			line := message[start:i]
			// Clip long single lines by width via theme_text_clipped.
			theme_text_clipped(c, msg_rect, x + 14, ly, line, T_TEXT, 1.1)
			ly += 13
			start = i + 1
			mi += 1
			if mi > 20 { break }
		}
	}
	if app.dialog == .Plan {
		bw := 140
		bx := x + 20
		by := y + 44
		for p, i in gdl.PLAN_DEFS {
			r := Rect{x = bx, y = by, w = bw, h = 24}
			hot := rect_contains(r, app.hover_x, app.hover_y)
			theme_button(c, r, p, hot, false, false)
			app_list_add_hot(app, r, .PlanChoice, i, 0, p)
			by += 28
		}
	}
	if app.dialog == .CommandPrompt || app.dialog == .SaveAs || app.dialog == .Open || app.dialog == .Chat || app.dialog == .FindUnit {
		fr := Rect{x = x + 14, y = y + h - 66, w = w - 28, h = 26}
		theme_fill(c, fr, Theme_Color{16, 22, 33, 255})
		canvas_stroke_rect(c, fr.x, fr.y, fr.w, fr.h, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
		txt := app_text_string(app)
		theme_text_clipped(c, fr, fr.x + 5, fr.y + 8, txt, T_TEXT, 1.2)
		// Blinking-free caret marker.
		cx0 := fr.x + 6 + text_width(txt, 1.2)
		canvas_fill_rect(c, min(cx0, fr.x + fr.w - 2), fr.y + 5, 1, fr.h - 10, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
	}
	// Buttons.
	close_r := Rect{x = x + w - 96, y = y + h - 32, w = 80, h = 22}
	hotc := rect_contains(close_r, app.hover_x, app.hover_y)
	theme_button(c, close_r, "Close", hotc, false, false)
	app_list_add_hot(app, close_r, .DialogClose, 0, 0, "Close")
	if app.dialog == .CommandPrompt || app.dialog == .SaveAs || app.dialog == .Open || app.dialog == .Chat || app.dialog == .FindUnit {
		ok_r := Rect{x = x + w - 188, y = y + h - 32, w = 80, h = 22}
		hoto := rect_contains(ok_r, app.hover_x, app.hover_y)
		theme_button(c, ok_r, "OK", hoto, true, false)
		app_list_add_hot(app, ok_r, .DialogConfirm, 0, 0, "OK")
	}
	canvas_pop_clip(c, Rect{x = 0, y = 0, w = c.fb.width, h = c.fb.height})
}
