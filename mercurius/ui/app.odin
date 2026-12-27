package ui

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "mercurius:engine"
import "mercurius:gdl"

// Native UI application controller: setup screen, game screen, dialogs, input
// dispatch, save/load/network-safe paths, and headless script hooks. Platform
// backends (SDL3) only forward logical Events and present the framebuffer.

UI_PREFS_PATH :: "out/mercurius/ui_prefs.cfg"

app_save_prefs :: proc(app: ^UI_App) {
	if !app.pref_dirty { return }
	_ = os.make_directory_all("out/mercurius")
	text := fmt.tprintf("ai_passes=%d\nautosave=%d\naudio=%d\nvolume=%d\nwindow_scale=%d\nnotice_verbosity=%d\n",
		app.pref_ai_passes, 1 if app.pref_autosave else 0,
		1 if app.pref_audio_enabled else 0, app.pref_volume,
		app.pref_window_scale, app.pref_notice_verbosity)
	_ = os.write_entire_file(UI_PREFS_PATH, text)
	app.pref_dirty = false
}

app_load_prefs :: proc(app: ^UI_App) {
	app.pref_ai_passes = 1
	app.pref_autosave = false
	app.pref_audio_enabled = true
	app.pref_volume = 70
	app.pref_window_scale = 100
	app.pref_notice_verbosity = 1
	data, rerr := os.read_entire_file(UI_PREFS_PATH, context.allocator)
	if rerr != nil { return }
	defer delete(data)
	it := string(data)
	for line in strings.split_lines_iterator(&it) {
		eq := strings.index_byte(line, '=')
		if eq <= 0 { continue }
		k := strings.trim_space(line[:eq])
		v := strings.trim_space(line[eq + 1:])
		n, ok := strconv.parse_int(v)
		if !ok { continue }
		switch k {
		case "ai_passes": app.pref_ai_passes = clamp(n, 1, 4)
		case "autosave": app.pref_autosave = n != 0
		case "audio": app.pref_audio_enabled = n != 0
		case "volume": app.pref_volume = clamp(n, 0, 100)
		case "window_scale":
			app.pref_window_scale = 100 if n < 100 else (200 if n > 200 else n)
		case "notice_verbosity": app.pref_notice_verbosity = clamp(n, 0, 2)
		}
	}
}

app_finish_engine_result :: proc(app: ^UI_App, res: ^engine.Net_Command_Result, fallback: string) {
	if len(res.display_line) > 0 {
		app_set_status(app, res.display_line)
	} else if res.status == .Accepted {
		app_set_status(app, fallback)
	} else {
		app_set_status(app, fmt.tprintf("reject %s", res.command_name))
	}
	engine.net_command_result_destroy(res)
	_ = app_game_refresh(app)
	app_check_game_over(app)
	app_maybe_autosave(app)
	app.dirty = true
}

app_current_side_ai_type :: proc(app: ^UI_App, side_id: i32) -> string {
	if !app.game.has_rt { return "none" }
	rows := engine.runtime_net_side_list(&app.game.rt)
	defer engine.runtime_net_side_list_destroy(rows)
	for &r in rows {
		if r.id == side_id {
			if len(r.ai_type) > 0 { return r.ai_type }
			return "none"
		}
	}
	return "none"
}

app_side_name :: proc(app: ^UI_App, side_id: i32) -> string {
	if !app.game.has_rt { return fmt.tprintf("Side %d", side_id) }
	for &s, si in app.game.rt.st.sides {
		if s.id == side_id { return engine.m9_side_name_str(&app.game.rt.st, si) }
	}
	return fmt.tprintf("Side %d", side_id)
}

app_open_side_controls :: proc(app: ^UI_App) {
	if !app.game.has_rt { return }
	if app.selected_side_target <= 0 { app.selected_side_target = app.game.viewer_side }
	app_open_dialog(app, .SideControls, "Side Controls",
		"Select a side row, then apply authoritative engine controls.", "", "")
}

app_open_agreements :: proc(app: ^UI_App) {
	if !app.game.has_rt { return }
	if app.selected_agreement <= 0 {
		rows := engine.runtime_ui_agreement_list(&app.game.rt)
		if len(rows) > 0 { app.selected_agreement = rows[0].id }
		engine.runtime_ui_agreement_list_destroy(rows)
	}
	app_open_dialog(app, .Agreements, "Agreements",
		"Select an agreement or create a draft; Enter/term prompts commit safely.", "", "")
}

app_open_standing_orders :: proc(app: ^UI_App) {
	if !app.game.has_rt { return }
	app_open_dialog(app, .StandingOrders, "Standing Orders",
		"Structured conditional standing orders for the active side.", "", "")
}

app_resolve_save_arg :: proc(app: ^UI_App, path: string) -> (string, bool) {
	if len(app.save_root) == 0 || app.save_root == "." || os.is_absolute_path(path) {
		return path, false
	}
	if strings.has_prefix(path, app.save_root) {
		return path, false
	}
	joined, err := os.join_path({app.save_root, path}, context.allocator)
	if err != nil { return path, false }
	return joined, true
}

app_clear_file_entries :: proc(app: ^UI_App) {
	for s in app.file_entries { delete(s) }
	clear(&app.file_entries)
	app.file_scroll = 0
}

app_file_browse_dir :: proc(app: ^UI_App) -> (string, bool) {
	if len(app.file_subdir) == 0 { return app.save_root, false }
	joined, err := os.join_path({app.save_root, app.file_subdir}, context.allocator)
	if err != nil { return app.save_root, false }
	return joined, true
}

app_refresh_file_list :: proc(app: ^UI_App) {
	app_clear_file_entries(app)
	dir, owned := app_file_browse_dir(app)
	defer if owned { delete(dir) }
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil { return }
	defer os.file_info_slice_delete(infos, context.allocator)
	for fi in infos {
		if fi.type == .Directory {
			append(&app.file_entries, strings.clone(fmt.tprintf("%s/", fi.name)))
			continue
		}
		if fi.type != .Regular { continue }
		if !strings.has_suffix(fi.name, ".mrcs") { continue }
		append(&app.file_entries, strings.clone(fi.name))
	}
	for i := 1; i < len(app.file_entries); i += 1 {
		j := i
		for j > 0 && app.file_entries[j] < app.file_entries[j - 1] {
			app.file_entries[j], app.file_entries[j - 1] = app.file_entries[j - 1], app.file_entries[j]
			j -= 1
		}
	}
}

app_file_entry_display :: proc(name: string) -> string {
	clean := strings.trim_right(name, "/")
	return clean
}

app_file_navigate_up :: proc(app: ^UI_App) {
	if len(app.file_subdir) == 0 {
		app_set_status(app, "Already at save root")
		return
	}
	trimmed := strings.trim_right(app.file_subdir, "/")
	idx := strings.last_index_byte(trimmed, '/')
	if idx <= 0 {
		delete(app.file_subdir)
		app.file_subdir = ""
	} else {
		parent := strings.clone(trimmed[:idx])
		delete(app.file_subdir)
		app.file_subdir = parent
	}
	app_refresh_file_list(app)
	app.dirty = true
}

app_file_enter_entry :: proc(app: ^UI_App, idx: int) {
	if idx < 0 || idx >= len(app.file_entries) { return }
	name := app.file_entries[idx]
	if strings.has_suffix(name, "/") {
		base := strings.trim_right(name, "/")
		next := strings.clone(base)
		if len(app.file_subdir) > 0 {
			joined := fmt.tprintf("%s/%s", app.file_subdir, next)
			delete(next)
			next = strings.clone(joined)
		}
		delete(app.file_subdir)
		app.file_subdir = next
		app_refresh_file_list(app)
		app.dirty = true
		return
	}
	rel := strings.clone(name)
	if len(app.file_subdir) > 0 {
		joined := fmt.tprintf("%s/%s", app.file_subdir, name)
		delete(rel)
		rel = strings.clone(joined)
	}
	app_set_text(app, rel)
	app_focus_text(app, .DialogInput, rel)
	delete(rel)
	app.dirty = true
}

app_pref_update :: proc(app: ^UI_App, kind: Hot_Kind) {
	#partial switch kind {
	case .PrefAI:
		if app.pref_ai_passes == 1 { app.pref_ai_passes = 2 }
		else if app.pref_ai_passes == 2 { app.pref_ai_passes = 4 }
		else { app.pref_ai_passes = 1 }
	case .PrefAutosave:
		app.pref_autosave = !app.pref_autosave
	case .PrefAudio:
		app.pref_audio_enabled = !app.pref_audio_enabled
	case .PrefVolume:
		vals := [5]int{0, 25, 50, 75, 100}
		idx := 0
		for v, i in vals { if app.pref_volume == v { idx = i } }
		app.pref_volume = vals[(idx + 1) % len(vals)]
	case .PrefScale:
		vals := [3]int{100, 150, 200}
		idx := 0
		for v, i in vals { if app.pref_window_scale == v { idx = i } }
		app.pref_window_scale = vals[(idx + 1) % len(vals)]
	case .PrefVerbosity:
		app.pref_notice_verbosity = (app.pref_notice_verbosity + 1) % 3
	case .PrefGrid: app.game.options.grid = !app.game.options.grid
	case .PrefCoordinates: app.game.options.coordinates = !app.game.options.coordinates
	case .PrefCoverage: app.game.options.coverage = !app.game.options.coverage
	case .PrefElevations: app.game.options.elevations = !app.game.options.elevations
	case .PrefLighting: app.game.options.lighting = !app.game.options.lighting
	case .PrefPeople: app.game.options.people = !app.game.options.people
	case .PrefControl: app.game.options.control = !app.game.options.control
	case .PrefTemperature: app.game.options.temperature = !app.game.options.temperature
	case .PrefWinds: app.game.options.winds = !app.game.options.winds
	case .PrefClouds: app.game.options.clouds = !app.game.options.clouds
	case:
		return
	}
	app.pref_dirty = true
	app.dirty = true
	app_save_prefs(app)
	app_set_status(app, fmt.tprintf("Preferences: AI steps=%d, autosave=%v, audio=%v, volume=%d, scale=%d%%, notices=%d",
		app.pref_ai_passes, app.pref_autosave, app.pref_audio_enabled, app.pref_volume,
		app.pref_window_scale, app.pref_notice_verbosity))
	app.dirty = true
}

app_maybe_autosave :: proc(app: ^UI_App) {
	g := &app.game
	if app.net.connected { return }
	if !app.pref_autosave || !g.has_rt || engine.runtime_net_ended(&g.rt) { return }
	_ = os.make_directory_all("out/mercurius/tmp")
	_ = engine.runtime_save_file(&g.rt, "out/mercurius/tmp/ui_autosave.mrcs", ".")
}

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
	app.game.selected_unit_type = -1
	app.dynamic_panel_visible = true
	app.menu_open = -1
	app.menu_submenu_open = -1
	app.help_topic = 0
	app.game.input_mode = .Move
	app.game.target_kind = -1
	app.pending_cell_slot = -1
	app.pending_kind = -1
	app.game.viewer_side = 1
	app.game.mapview = map_view_default()
	app.game.options = Map_Options{
		meridian_interval = 30,
		contour_interval = 100,
	}
	app.game.design_tool = .Terrain
	app.game.design_dir = 1
	app.game.design_side = 1
	app.game.design_value = 1
	app_load_prefs(&app)
	app_net_load_prefs(&app)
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
	app_net_destroy(app)
	if app.game.has_rt { engine.runtime_destroy(&app.game.rt) }
	if app.game.proj_valid { engine.projection_clear(&app.game.proj) }
	delete(app.game.status)
	delete(app.game.save_path)
	delete(app.game.targets)
	delete(app.game.action_offers)
	delete(app.game.unit_types)
	delete(app.game.material_statuses)
	if len(app.pending_choices) > 0 { delete(app.pending_choices) }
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
	delete(app.confirm_text)
	delete(app.audio_cue)
	delete(app.clipboard_text)
	delete(app.log_all_lines)
	app_save_prefs(app)
	for f in app.file_entries { delete(f) }
	delete(app.file_entries)
	delete(app.file_subdir)
	if len(app.design_undo) > 0 { delete(app.design_undo); app.design_undo = nil }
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
	if len(app.confirm_text) > 0 { delete(app.confirm_text); app.confirm_text = "" }
}

app_open_dialog :: proc(app: ^UI_App, dlg: UI_Dialog, title, message: string, initial: string, cmd := "") {
	if dlg == .Open || dlg == .SaveAs { app_refresh_file_list(app) }
	app_free_dialog_strings(app)
	app.dialog = dlg
	app.dialog_title = strings.clone(title)
	app.dialog_message = strings.clone(message)
	app.dialog_command = strings.clone(cmd)
	if dlg == .Log {
		app.log_scroll = 0
		app.log_max_scroll = 0
		app.log_selecting = false
		app.log_sel_valid = false
	}
	if dlg == .SaveAs || dlg == .Open || dlg == .Chat || dlg == .FindUnit || dlg == .CommandPrompt || dlg == .SidePrompt {
		app_focus_text(app, .DialogInput, initial)
	} else {
		app_clear_text_focus(app)
	}
	app.dirty = true
}

app_close_dialog :: proc(app: ^UI_App) {
	app.dialog = .None
	app.log_selecting = false
	app_free_dialog_strings(app)
	app_clear_text_focus(app)
	app.dirty = true
}

app_free_game :: proc(app: ^UI_App) {
	app_cancel_pending_action(app)
	if app.game.proj_valid { engine.projection_clear(&app.game.proj); app.game.proj_valid = false }
	if app.game.has_rt {
		engine.runtime_destroy(&app.game.rt)
		app.game.has_rt = false
	}
	app.game.selected_unit = -1
	app.game.selected_unit_type = -1
	app.game.input_mode = .Move
	app.game.attack_mode = false
	app.game.selected_action = 0
	app.game.target_kind = -1
	app.game.dynamic_page = 0
	app.game.unit_list_scroll = 0
	if len(app.game.unit_types) > 0 { delete(app.game.unit_types); app.game.unit_types = nil }
	if len(app.game.material_statuses) > 0 { delete(app.game.material_statuses); app.game.material_statuses = nil }
	app.game.catalog_valid = false
	if len(app.game.targets) > 0 { delete(app.game.targets); app.game.targets = nil }
	if len(app.game.action_offers) > 0 { delete(app.game.action_offers); app.game.action_offers = nil }
	app.game.offers_valid = false
	app.game.design_mode = false
	if len(app.design_undo) > 0 { delete(app.design_undo); app.design_undo = nil }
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

app_cancel_pending_action :: proc(app: ^UI_App) {
	if app.pending_active && app.dialog == .ActionArgs { app_close_dialog_silent(app) }
	app.pending_active = false
	app.pending_kind = -1
	app.pending_action = {}
	app.pending_slot = 0
	app.pending_argtypes = ""
	app.pending_cell_slot = -1
	app.pending_task_kind = 0
	app.pending_task_args = {}
	app.pending_so_utype = -1
	app.pending_so_cond = 1
	app.pending_so_a1 = 0
	app.pending_so_a2 = 0
	app.pending_so_a3 = 1
	if len(app.pending_choices) > 0 {
		delete(app.pending_choices)
		app.pending_choices = nil
	}
	app.pending_choice_scroll = 0
	app.dirty = true
}

app_action_arg_label :: proc(ch: u8) -> string {
	switch ch {
	case 'm': return "material"
	case 'u': return "unit type"
	case 't': return "terrain"
	case 'd': return "direction"
	case 'U': return "unit"
	case 'S': return "side"
	case 'x', 'y': return "cell"
	case 'g': return "doctrine"
	case 'p': return "property"
	case 'c': return "flight mode"
	case 'k': return "condition"
	case 'T': return "task type"
	}
	return "value"
}

app_choice_label :: proc(app: ^UI_App, ch: u8, value: i32) -> string {
	g := &app.game
	switch ch {
	case 'm':
		if value >= 0 && int(value) < len(g.rt.st.materials.rows) {
			return g.rt.st.materials.rows[value].name
		}
	case 'u':
		if value == -1 { return "all" }
		if value >= 0 && int(value) < len(g.rt.st.units_def.rows) {
			return g.rt.st.units_def.rows[value].name
		}
	case 't':
		if value >= 0 && int(value) < len(g.rt.st.terrain.rows) {
			return g.rt.st.terrain.rows[value].name
		}
	case 'd':
		dirs := [6]string{"northeast", "east", "southeast", "southwest", "west", "northwest"}
		if value >= 0 && value < 6 { return dirs[value] }
	case 'g':
		if value >= 0 && int(value) < len(g.rt.st.doctrines) {
			return g.rt.st.doctrines[value].name
		}
	case 'p':
		props := [3]string{"resupply", "rearm", "repair"}
		if value >= 0 && value < 3 { return props[value] }
	case 'c':
		modes := [5]string{"eitherway", "left-then-right", "right-then-left", "left-only", "right-only"}
		if value >= 0 && value < 5 { return modes[value] }
	case 'k':
		conds := [4]string{"", "At cell", "In unit", "Near cell"}
		if value >= 1 && value <= 3 { return conds[value] }
	case 'T':
		if value > 0 && int(value) < len(gdl.TASK_DEFS) {
			d := gdl.TASK_DEFS[value]
			if len(d.display_name) > 0 { return fmt.tprintf("%s (%s)", d.name, d.display_name) }
			return d.name
		}
	case 'a':
		if value < 0 { return "nothing" }
		if value >= 0 && int(value) < len(g.rt.st.advances.rows) {
			return g.rt.st.advances.rows[value].name
		}
		return "nothing"
	case 'S':
		for &s, si in g.rt.st.sides {
			if s.id == value { return engine.m9_side_name_str(&g.rt.st, si) }
		}
	case 'U':
		q := engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, value)
		if q.found { return fmt.tprintf("%s #%d @%d,%d", q.utype_name, q.id, q.x, q.y) }
		return fmt.tprintf("unit #%d", value)
	}
	return fmt.tprintf("%d", value)
}

app_dialog_action_visible_rows :: proc(canvas_h: int) -> int {
	h := min(canvas_h - 20, 360)
	return max(1, (h - 58 - 38) / 14)
}

app_advance_pending_arg :: proc(app: ^UI_App) {
	if !app.pending_active { return }
	g := &app.game
	if app.pending_kind == -4 || app.pending_kind == -6 {
		app_advance_task_arg(app)
		return
	}
	if app.pending_kind == -5 {
		app_advance_standing_order(app)
		return
	}
	if app.pending_slot >= len(app.pending_argtypes) {
		app_finish_pending_action(app)
		return
	}
	ch := app.pending_argtypes[app.pending_slot]
	aname := gdl.ACTION_DEFS[app.pending_kind].name if app.pending_kind >= 0 &&
		int(app.pending_kind) < len(gdl.ACTION_DEFS) else "action"
	if app.pending_kind == -2 { aname = "research" }
	if app.pending_kind == -3 { aname = "doctrine" }
	if ch == 'x' && app.pending_slot + 1 < len(app.pending_argtypes) &&
		app.pending_argtypes[app.pending_slot + 1] == 'y' {
		app.pending_cell_slot = app.pending_slot
		app_close_dialog_silent(app)
		app_set_status(app, fmt.tprintf("Click target cell for %s (Esc cancels)", aname))
		app.dirty = true
		return
	}
	if ch == 'x' || ch == 'y' {
		app.pending_cell_slot = app.pending_slot
		app_close_dialog_silent(app)
		app_set_status(app, fmt.tprintf("Click target cell for %s (Esc cancels)", aname))
		app.dirty = true
		return
	}
	if ch == 'n' || ch == 'z' {
		if len(app.pending_choices) > 0 {
			delete(app.pending_choices)
			app.pending_choices = nil
		}
		initial := fmt.tprintf("%d", app.pending_action.args[app.pending_slot])
		prompt := fmt.tprintf("Enter %s for %s, then press Enter (Esc cancels).",
			app_action_arg_label(ch), aname)
		app_open_dialog(app, .ActionArgs, aname, prompt, initial, "")
		app_focus_text(app, .DialogInput, initial)
		app.text_select_all = true
		app.dirty = true
		return
	}
	if len(app.pending_choices) > 0 {
		delete(app.pending_choices)
		app.pending_choices = nil
	}
	if app.pending_kind == -3 {
		choices := make([dynamic]engine.UI_Choice)
		if app.pending_slot == 0 {
			for &d, di in g.rt.st.doctrines {
				append(&choices, engine.UI_Choice{value = i32(di), legal = d.locked == 0})
			}
		} else if app.pending_slot == 1 {
			for p := 0; p < 3; p += 1 {
				append(&choices, engine.UI_Choice{value = i32(p), legal = true})
			}
		}
		any_legal := false
		for c in choices { if c.legal { any_legal = true; break } }
		if any_legal {
			filtered := make([dynamic]engine.UI_Choice)
			for c in choices { if c.legal { append(&filtered, c) } }
			delete(choices)
			choices = filtered
		}
		app.pending_choices = choices[:]
		app.pending_choice_scroll = 0
		if len(app.pending_choices) == 0 {
			app_open_dialog(app, .ActionArgs, "Doctrine", "No doctrines available.", "", "")
			app_clear_text_focus(app)
			return
		}
		prompt := fmt.tprintf("Choose %s for doctrine (%d choices; Esc cancels).",
			app_action_arg_label(ch), len(app.pending_choices))
		app_open_dialog(app, .ActionArgs, "Doctrine", prompt, "", "")
		app_clear_text_focus(app)
		app.dirty = true
		return
	}
	choices := engine.runtime_ui_action_arg_choices(&g.rt, g.viewer_side, g.selected_unit,
		app.pending_kind, app.pending_slot, app.pending_action)
	any_legal := false
	for c in choices {
		if c.legal { any_legal = true; break }
	}
	if any_legal {
		filtered := make([dynamic]engine.UI_Choice)
		for c in choices { if c.legal { append(&filtered, c) } }
		delete(choices)
		choices = filtered[:]
	}
	app.pending_choices = choices
	app.pending_choice_scroll = 0
	if len(app.pending_choices) == 0 {
		prompt := fmt.tprintf("No choices available for %s.", aname)
		app_open_dialog(app, .ActionArgs, aname, prompt, "", "")
		app_clear_text_focus(app)
		return
	}
	prompt := fmt.tprintf("Choose %s for %s (%d choices; wheel scrolls, Esc cancels).",
		app_action_arg_label(ch), aname, len(app.pending_choices))
	app_open_dialog(app, .ActionArgs, aname, prompt, "", "")
	app_clear_text_focus(app)
	app.dirty = true
}

app_begin_task_picker :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	app_cancel_pending_action(app)
	app.pending_active = true
	app.pending_kind = -4
	app.pending_task_kind = 0
	app.pending_argtypes = "T"
	app.pending_slot = 0
	app.pending_cell_slot = -1
	app.pending_action = {}
	app_advance_pending_arg(app)
}

app_begin_standing_order :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	app_cancel_pending_action(app)
	app.pending_active = true
	app.pending_kind = -5
	app.pending_slot = 0
	app.pending_argtypes = "u"
	app.pending_cell_slot = -1
	app.pending_so_utype = -1
	app.pending_so_cond = 1
	app.pending_so_a1 = 0
	app.pending_so_a2 = 0
	app.pending_so_a3 = 1
	app.pending_task_kind = 0
	app.pending_action = {}
	app_advance_pending_arg(app)
}

app_advance_task_arg :: proc(app: ^UI_App) {
	g := &app.game
	if app.pending_task_kind <= 0 {
		choices := engine.runtime_ui_task_choices(&g.rt, g.viewer_side, g.selected_unit)
		any := false
		for c in choices { if c.legal { any = true; break } }
		legal := make([dynamic]engine.UI_Choice)
		for c in choices { if c.legal { append(&legal, c) } }
		delete(choices)
		if !any { delete(legal); app_set_status(app, "No tasks available"); app_cancel_pending_action(app); return }
		app.pending_choices = legal[:]
		app.pending_choice_scroll = 0
		app_open_dialog(app, .ActionArgs, "Task",
			"Choose a task type to queue (wheel scrolls, Esc cancels).", "", "")
		app_clear_text_focus(app)
		app.dirty = true
		return
	}
	if app.pending_slot >= len(app.pending_argtypes) {
		app_finish_pending_action(app)
		return
	}
	ch := app.pending_argtypes[app.pending_slot]
	task_name := gdl.TASK_DEFS[app.pending_task_kind].name
	if ch == 'x' || ch == 'y' {
		app.pending_cell_slot = app.pending_slot
		app_close_dialog_silent(app)
		app_set_status(app, fmt.tprintf("Click target cell for task %s (Esc cancels)", task_name))
		app.dirty = true
		return
	}
	if ch == 'n' || ch == 'z' {
		if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
		initial := fmt.tprintf("%d", app.pending_task_args[app.pending_slot])
		prompt := fmt.tprintf("Enter %s for task %s, then press Enter (Esc cancels).",
			app_action_arg_label(ch), task_name)
		app_open_dialog(app, .ActionArgs, task_name, prompt, initial, "")
		app_focus_text(app, .DialogInput, initial)
		app.text_select_all = true
		app.dirty = true
		return
	}
	choices := engine.runtime_ui_task_arg_choices(&g.rt, g.viewer_side, g.selected_unit,
		app.pending_task_kind, app.pending_slot)
	if len(choices) == 0 {
		if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
		app_open_dialog(app, .ActionArgs, task_name, "No choices available for task argument.", "", "")
		app_clear_text_focus(app)
		return
	}
	app.pending_choices = choices
	app.pending_choice_scroll = 0
	prompt := fmt.tprintf("Choose %s for task %s (%d choices; wheel scrolls, Esc cancels).",
		app_action_arg_label(ch), task_name, len(app.pending_choices))
	app_open_dialog(app, .ActionArgs, task_name, prompt, "", "")
	app_clear_text_focus(app)
	app.dirty = true
}

app_advance_standing_order :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { app_cancel_pending_action(app); return }
	if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
	switch app.pending_slot {
	case 0:
		choices := make([dynamic]engine.UI_Choice)
		append(&choices, engine.UI_Choice{value = -1, legal = true})
		for &d, di in g.rt.st.units_def.rows {
			append(&choices, engine.UI_Choice{value = i32(di), legal = true})
			_ = d
		}
		app.pending_argtypes = "u"
		app.pending_choices = choices[:]
		app.pending_choice_scroll = 0
		app_open_dialog(app, .ActionArgs, "Standing Order",
			"Choose unit type for the standing order (all or one type).", "", "")
		app_clear_text_focus(app)
		app.dirty = true
	case 1:
		app.pending_argtypes = "k"
		choices := make([dynamic]engine.UI_Choice)
		append(&choices, engine.UI_Choice{value = 1, legal = true})
		append(&choices, engine.UI_Choice{value = 2, legal = true})
		append(&choices, engine.UI_Choice{value = 3, legal = true})
		app.pending_choices = choices[:]
		app.pending_choice_scroll = 0
		app_open_dialog(app, .ActionArgs, "Standing Order",
			"Choose condition: At cell, In unit, or Near cell.", "", "")
		app_clear_text_focus(app)
		app.dirty = true
	case 2:
		if app.pending_argtypes == "xy" && app.pending_cell_slot < 0 {
			app.pending_so_a1 = app.pending_action.args[0]
			app.pending_so_a2 = app.pending_action.args[1]
			if app.pending_so_cond == 3 {
				app.pending_slot = 3
			} else {
				app.pending_slot = 4
			}
			app.pending_argtypes = ""
			app_advance_standing_order(app)
			return
		}
		if app.pending_so_cond == 2 {
			app.pending_argtypes = "U"
			uids := engine.runtime_ui_own_unit_ids(&g.rt, &g.proj)
			defer delete(uids)
			choices := make([dynamic]engine.UI_Choice)
			for uid in uids { append(&choices, engine.UI_Choice{value = uid, legal = true}) }
			if len(choices) == 0 {
				delete(choices)
				app_open_dialog(app, .ActionArgs, "Standing Order", "No units available for In condition.", "", "")
				app_clear_text_focus(app)
				return
			}
			app.pending_choices = choices[:]
			app.pending_choice_scroll = 0
			app_open_dialog(app, .ActionArgs, "Standing Order", "Choose unit for condition.", "", "")
			app_clear_text_focus(app)
			app.dirty = true
		} else {
			app.pending_argtypes = "xy"
			app.pending_cell_slot = 0
			app.pending_slot = 2
			app_close_dialog_silent(app)
			app_set_status(app, "Click condition target cell for standing order (Esc cancels)")
			app.dirty = true
		}
	case 3:
		app.pending_argtypes = "n"
		initial := "1"
		prompt := "Enter range distance for Near condition (Esc cancels)."
		app_open_dialog(app, .ActionArgs, "Standing Order", prompt, initial, "")
		app_focus_text(app, .DialogInput, initial)
		app.text_select_all = true
		app.dirty = true
	case 4:
		choices := engine.runtime_ui_task_choices(&g.rt, g.viewer_side, g.selected_unit)
		legal := make([dynamic]engine.UI_Choice)
		for c in choices { if c.legal { append(&legal, c) } }
		delete(choices)
		if len(legal) == 0 {
			delete(legal)
			app_open_dialog(app, .ActionArgs, "Standing Order", "No tasks available.", "", "")
			app_clear_text_focus(app)
			return
		}
		app.pending_argtypes = "T"
		app.pending_choices = legal[:]
		app.pending_choice_scroll = 0
		app_open_dialog(app, .ActionArgs, "Standing Order",
			"Choose task to run when the standing order condition holds.", "", "")
		app_clear_text_focus(app)
		app.dirty = true
	}
}

app_standing_order_finish :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { app_cancel_pending_action(app); return }
	argc := 0
	if app.pending_task_kind > 0 && int(app.pending_task_kind) < len(gdl.TASK_DEFS) {
		argc = len(gdl.TASK_DEFS[app.pending_task_kind].argtypes)
	}
	task_args := make([]i32, argc)
	defer delete(task_args)
	for i := 0; i < argc; i += 1 { task_args[i] = app.pending_task_args[i] }
	res := engine.runtime_ui_standing_order_add(&g.rt, g.viewer_side,
		app.pending_so_utype, app.pending_so_cond,
		app.pending_so_a1, app.pending_so_a2, app.pending_so_a3,
		app.pending_task_kind, task_args)
	app_cancel_pending_action(app)
	app_finish_engine_result(app, &res, "Standing order added")
}

app_begin_doctrine_select :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	app_cancel_pending_action(app)
	app.pending_active = true
	app.pending_kind = -3
	app.pending_argtypes = "gpn"
	app.pending_slot = 0
	app.pending_cell_slot = -1
	app.pending_doctrine_index = -1
	app.pending_doctrine_prop = 0
	app_advance_pending_arg(app)
}

app_start_offer_action :: proc(app: ^UI_App, kind: i32) -> bool {
	g := &app.game
	if !g.has_rt { return false }
	if g.selected_unit <= 0 {
		app_set_status(app, "Select a unit first")
		return false
	}
	if !g.offers_valid { app_refresh_offers(app) }
	found := false
	available := false
	argtypes := ""
	target_mode: engine.UI_Action_Target_Mode = .None
	for &o in g.action_offers {
		if o.kind == kind {
			found = true
			available = o.available
			argtypes = o.argtypes
			target_mode = o.target_mode
			break
		}
	}
	if !found || !available {
		name := "action"
		if kind >= 0 && int(kind) < len(gdl.ACTION_DEFS) { name = gdl.ACTION_DEFS[kind].name }
		app_set_status(app, fmt.tprintf("%s unavailable for this unit", name))
		return false
	}
	if target_mode != .None {
		app_begin_targeting(app, kind)
		return true
	}
	if len(argtypes) > 0 {
		app_begin_action_args(app, kind)
		return true
	}
	return app_execute_structured_action(app, kind)
}

app_begin_research_select :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	app_cancel_pending_action(app)
	app.pending_active = true
	app.pending_kind = -2
	app.pending_argtypes = "a"
	app.pending_slot = 0
	app.pending_cell_slot = -1
	app.pending_choices = engine.runtime_ui_research_choices(&g.rt, g.viewer_side)
	any_legal := false
	for c in app.pending_choices { if c.legal { any_legal = true; break } }
	if any_legal {
		filtered := make([dynamic]engine.UI_Choice)
		for c in app.pending_choices { if c.legal { append(&filtered, c) } }
		delete(app.pending_choices)
		app.pending_choices = filtered[:]
	}
	if len(app.pending_choices) == 0 {
		app.pending_active = false
		app.pending_kind = -1
		app.pending_argtypes = ""
		app_set_status(app, "No research topics available")
		return
	}
	app.pending_choice_scroll = 0
	app_open_dialog(app, .ActionArgs, "Research Topic",
		"Choose a research topic (wheel scrolls, Esc cancels).", "", "")
	app_clear_text_focus(app)
	app.dirty = true
}

app_begin_action_args :: proc(app: ^UI_App, kind: i32) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	if kind < 0 || int(kind) >= len(gdl.ACTION_DEFS) { return }
	app_cancel_pending_action(app)
	app.pending_active = true
	app.pending_kind = kind
	app.pending_argtypes = gdl.ACTION_DEFS[kind].argtypes
	app.pending_slot = 0
	app.pending_cell_slot = -1
	app.pending_action = engine.Action_State{kind = kind}
	engine.runtime_ui_init_action_defaults(&g.rt, g.viewer_side, g.selected_unit, &app.pending_action)
	app_advance_pending_arg(app)
}

app_choose_arg_value :: proc(app: ^UI_App, value: i32) -> bool {
	if !app.pending_active { return false }
	if app.pending_kind == -4 && app.pending_task_kind <= 0 {
		if value <= 0 || int(value) >= len(gdl.TASK_DEFS) { return false }
		app.pending_task_kind = value
		app.pending_argtypes = gdl.TASK_DEFS[value].argtypes
		app.pending_slot = 0
		engine.runtime_ui_init_task_defaults(&app.game.rt, app.game.viewer_side,
			app.game.selected_unit, value, &app.pending_task_args)
		if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
		app.pending_choice_scroll = 0
		app_close_dialog_silent(app)
		app_advance_pending_arg(app)
		return true
	}
	if app.pending_kind == -5 {
		g := &app.game
		switch app.pending_slot {
		case 0:
			app.pending_so_utype = value
			app.pending_slot = 1
		case 1:
			app.pending_so_cond = value
			app.pending_slot = 2
		case 2:
			app.pending_so_a1 = value
			app.pending_so_a2 = 0
			app.pending_slot = 4
		case 3:
			app.pending_so_a3 = clamp(value, 1, 999)
			app.pending_slot = 4
		case 4:
			if value <= 0 || int(value) >= len(gdl.TASK_DEFS) { return false }
			app.pending_task_kind = value
			app.pending_kind = -6
			app.pending_argtypes = gdl.TASK_DEFS[value].argtypes
			app.pending_slot = 0
			engine.runtime_ui_init_task_defaults(&g.rt, g.viewer_side,
				g.selected_unit, value, &app.pending_task_args)
			if len(app.pending_argtypes) > 0 && app.pending_argtypes[0] == 'U' {
				app.pending_task_args[0] = g.selected_unit
			}
			if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
			app.pending_choice_scroll = 0
			app_close_dialog_silent(app)
			app_advance_pending_arg(app)
			return true
		}
		if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
		app.pending_choice_scroll = 0
		app_close_dialog_silent(app)
		app_advance_pending_arg(app)
		return true
	}
	if app.pending_kind == -2 {
		g := &app.game
		app_cancel_pending_action(app)
		res := engine.runtime_ui_set_research_topic(&g.rt, g.viewer_side, value)
		if len(res.display_line) > 0 {
			app_set_status(app, res.display_line)
		} else {
			app_set_status(app, "Research topic selected")
		}
		engine.net_command_result_destroy(&res)
		_ = app_game_refresh(app)
		app_check_game_over(app)
		app.dirty = true
		return true
	}
	if app.pending_kind == -3 {
		g := &app.game
		if app.pending_slot == 0 {
			app.pending_doctrine_index = int(value)
			app.pending_slot = 1
		} else if app.pending_slot == 1 {
			app.pending_doctrine_prop = int(value)
			app.pending_slot = 2
		} else if app.pending_slot == 2 {
			val := clamp(value, 0, 100)
			doc_name := ""
			if app.pending_doctrine_index >= 0 &&
				app.pending_doctrine_index < len(g.rt.st.doctrines) {
				doc_name = g.rt.st.doctrines[app.pending_doctrine_index].name
			}
			props := [3]string{"resupply", "rearm", "repair"}
			prop_name := props[clamp(app.pending_doctrine_prop, 0, 2)]
			app_cancel_pending_action(app)
			res := engine.runtime_ui_doctrine_set(&g.rt, g.viewer_side, doc_name, prop_name, val)
			if len(res.display_line) > 0 {
				app_set_status(app, res.display_line)
			} else {
				app_set_status(app, "Doctrine updated")
			}
			engine.net_command_result_destroy(&res)
			_ = app_game_refresh(app)
			app_check_game_over(app)
			app.dirty = true
			return true
		} else {
			return false
		}
		app.pending_action.args[app.pending_slot] = value
		if len(app.pending_choices) > 0 { delete(app.pending_choices); app.pending_choices = nil }
		app.pending_choice_scroll = 0
		app_close_dialog_silent(app)
		app_advance_pending_arg(app)
		return true
	}
	if app.pending_kind == -4 || app.pending_kind == -6 {
		app.pending_task_args[app.pending_slot] = value
	} else {
		app.pending_action.args[app.pending_slot] = value
	}
	app.pending_slot += 1
	if len(app.pending_choices) > 0 {
		delete(app.pending_choices)
		app.pending_choices = nil
	}
	app.pending_choice_scroll = 0
	app_close_dialog_silent(app)
	app_advance_pending_arg(app)
	return true
}

app_pending_choice_ch :: proc(app: ^UI_App) -> u8 {
	if app.pending_kind == -5 {
		switch app.pending_slot {
		case 0: return 'u'
		case 1: return 'k'
		case 2: return 'U' if app.pending_so_cond == 2 else 0
		case 4: return 'T'
		}
		return 0
	}
	if (app.pending_kind == -4 || app.pending_kind == -6) && app.pending_task_kind <= 0 {
		return 'T'
	}
	if app.pending_slot >= 0 && app.pending_slot < len(app.pending_argtypes) {
		return app.pending_argtypes[app.pending_slot]
	}
	return 0
}

app_choose_arg_name :: proc(app: ^UI_App, name: string) -> bool {
	if !app.pending_active { return false }
	ch := app_pending_choice_ch(app)
	for c in app.pending_choices {
		label := app_choice_label(app, ch, c.value)
		if label == name || strings.contains(label, name) {
			return app_choose_arg_value(app, c.value)
		}
	}
	return false
}

app_action_choice_selected :: proc(app: ^UI_App, value: i32) {
	_ = app_choose_arg_value(app, value)
}

app_begin_targeting :: proc(app: ^UI_App, kind: i32) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	app_cancel_pending_action(app)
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

app_catalog_invalidate :: proc(app: ^UI_App) {
	g := &app.game
	if len(g.unit_types) > 0 { delete(g.unit_types); g.unit_types = nil }
	if len(g.material_statuses) > 0 { delete(g.material_statuses); g.material_statuses = nil }
	g.catalog_valid = false
}

app_catalog_ensure :: proc(app: ^UI_App) {
	g := &app.game
	if g.catalog_valid || !g.has_rt { return }
	if len(g.unit_types) > 0 { delete(g.unit_types); g.unit_types = nil }
	if len(g.material_statuses) > 0 { delete(g.material_statuses); g.material_statuses = nil }
	g.unit_types = engine.runtime_ui_unit_types(&g.rt, g.viewer_side)
	g.material_statuses = engine.runtime_ui_material_statuses(&g.rt, g.viewer_side)
	g.catalog_valid = true
}

app_game_refresh :: proc(app: ^UI_App) -> bool {
	g := &app.game
	if !g.has_rt { return false }
	app_catalog_invalidate(app)
	if app.net.connected {
		if app.net.assigned_side > 0 { g.viewer_side = app.net.assigned_side }
		if g.selected_unit > 0 && !app_projection_has_unit(app, g.selected_unit) {
			g.selected_unit = -1
			app_cancel_targeting(app)
		}
		return true
	}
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
	// Selection validity: keep selected id if still visible/owned. If there is
	// no current unit, auto-select the authoritative next ready actor.
	if g.selected_unit > 0 {
		q := engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, g.selected_unit)
		if !q.found || !q.alive {
			g.selected_unit = -1
			app_cancel_targeting(app)
		}
	}
	if g.selected_unit <= 0 {
		next_uid := engine.runtime_ui_next_own_unit(&g.rt, g.viewer_side)
		if next_uid > 0 {
			g.selected_unit = next_uid
			g.selected_unit_type = -1
			g.dynamic_page = 0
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

app_set_incremental_turns :: proc(app: ^UI_App, enabled: bool) {
	app.incremental_turns = enabled
	if app.game.has_rt { app.game.rt.defer_turn_loop = enabled }
}

app_tick_turn :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	app_game_autoscroll(app)
	if app.net.connected {
		if app.net.poll_enabled {
			app.net.poll_counter += 1
			if app.net.poll_counter >= 30 {
				app.net.poll_counter = 0
				_ = app_net_poll(app)
			}
		}
		return
	}
	if !engine.runtime_turn_loop_active(&g.rt) { return }
	done, _ := engine.runtime_turn_loop_step(&g.rt, clamp(app.pref_ai_passes, 1, 4))
	if done {
		_ = app_game_refresh(app)
		app_check_game_over(app)
		if !engine.runtime_net_ended(&g.rt) && app.dialog == .None {
			ts := engine.runtime_ui_turn_state(&g.rt)
			app_set_status(app, fmt.tprintf("Turn %d, side %d.", ts.turn, ts.active_side_id))
		}
	} else if g.status != "Resolving turn..." {
		app_set_status(app, "Resolving turn...")
	}
	app.dirty = true
}

app_start_game :: proc(app: ^UI_App, seed: u64 = 12345) -> bool {
	rt, err := setup_configured_runtime(&app.setup, seed)
	if err != "" {
		app_open_dialog(app, .About, "Cannot Start Game", err, "")
		app.dialog = .About
		app.dirty = true
		return false
	}
	rt.defer_turn_loop = app.incremental_turns
	app_free_game(app)
	app.game.rt = rt
	app.game.has_rt = true
	app.screen = .Game
	app.menu_open = -1
	app.notice_scroll = 0
	app.game.attack_mode = false
	app.game.target_kind = -1
	app.game.design_mode = false
	app.game.design_tool = .Terrain
	app.game.design_radius = 0
	app.game.design_dir = 1
	app.game.design_side = 1
	app.game.design_value = 1
	app.game.design_value2 = 0
	app.game.design_value3 = 0
	// Initialize view and status from live turn/AI state. Incremental UI
	// sessions step the loop in app_tick_turn instead of blocking here.
	if app.game.rt.defer_turn_loop {
		_ = engine.runtime_run_turn_begin(&app.game.rt)
	} else {
		_ = engine.runtime_run_turn(&app.game.rt)
	}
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
	arg, owned := app_resolve_save_arg(app, path)
	defer if owned { delete(arg) }
	rt, err := engine.runtime_load_file(arg, app.save_root)
	if err != "" {
		app_set_status(app, fmt.tprintf("load failed: %s", err))
		return false
	}
	rt.defer_turn_loop = app.incremental_turns
	app_free_game(app)
	app.game.rt = rt
	app.game.has_rt = true
	if len(app.game.save_path) > 0 { delete(app.game.save_path) }
	app.game.save_path = strings.clone(arg)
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
	arg, owned := app_resolve_save_arg(app, path)
	defer if owned { delete(arg) }
	err := engine.runtime_save_file(&app.game.rt, arg, app.save_root)
	if err != "" {
		app_set_status(app, fmt.tprintf("save failed: %s", err))
		return false
	}
	if len(app.game.save_path) > 0 { delete(app.game.save_path) }
	app.game.save_path = strings.clone(arg)
	app_set_status(app, fmt.tprintf("Saved %s", path))
	return true
}

app_run_command :: proc(app: ^UI_App, line: string) -> bool {
	g := &app.game
	if app.net.connected && app.net.started {
		return app_net_command(app, line)
	}
	if !g.has_rt {
		app_set_status(app, "No game running")
		return false
	}
	if engine.runtime_turn_loop_active(&g.rt) {
		app_set_status(app, "Turn resolving...")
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
	app_maybe_autosave(app)
	app.dirty = true
	return ok
}

app_select_unit :: proc(app: ^UI_App, uid: i32) -> bool {
	g := &app.game
	if !g.has_rt || uid <= 0 { g.selected_unit = -1; return false }
	q: engine.Query_Unit_Result
	if app.net.connected {
		q = app_projection_query_unit(app, uid)
	} else {
		q = engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, uid)
	}
	if !q.found || !q.alive { g.selected_unit = -1; return false }
	app_cancel_targeting(app)
	g.selected_unit = uid
	g.selected_unit_type = -1
	g.dynamic_page = 0
	app_refresh_offers(app)
	app_set_status(app, fmt.tprintf("Selected %s #%d at %d,%d (hp=%d acp=%d)",
		q.utype_name, q.id, q.x, q.y, q.hp, q.acp))
	app.dirty = true
	return true
}

app_selected_query :: proc(app: ^UI_App) -> engine.Query_Unit_Result {
	if !app.game.has_rt || app.game.selected_unit <= 0 { return {} }
	if app.net.connected { return app_projection_query_unit(app, app.game.selected_unit) }
	return engine.runtime_query_unit_for_side(&app.game.rt, app.game.viewer_side, app.game.selected_unit)
}

app_set_input_mode :: proc(app: ^UI_App, mode: Input_Mode) {
	app.game.input_mode = mode
	label := "MOVE" if mode == .Move else "SURVEY"
	app_set_status(app, fmt.tprintf("Input mode: %s", label))
	app.dirty = true
}

app_toggle_move_mode :: proc(app: ^UI_App) {
	next: Input_Mode = .Survey if app.game.input_mode == .Move else .Move
	app_set_input_mode(app, next)
}

app_help_topic_text :: proc(topic: int) -> (title, message: string) {
	switch topic {
	case 1:
		return "Mouse & Controls",
			"Map: click own unit to select/cycle; click destination to move; click enemy to attack/enter; right-click moves in Survey mode.\n" +
			"Right/middle drag pans, wheel zooms, map edge auto-scrolls.\n" +
			"Left control strip: Mode, Build, R&D, Attack, Return, Sleep/Wake, Reserve, Delay, Zoom +/-, Iso, Grid, Center.\n" +
			"World map: click to center. Unit list: click a type for legal build/develop/change-type; wheel or ^/v scrolls.\n" +
			"Dynamic action buttons page through orders, R&D topics, and build/change types."
	case 2:
		return "Setup & Files",
			"Setup: click module/category/variants/sides; double-click a module to start; buttons edit role/exchange/name/random/rename/sides/advantage. Header buttons: Open, Prefs, Host, Join, Help, Quit.\n" +
			"Dialogs: click list entries and buttons; file browser scrolls with wheel or ^/v; failed loads keep the current game."
	case 3:
		return "Design Mode",
			"Edit > Design Mode opens the palette while the map remains clickable. Choose a tool and parameters, then click or drag cells to paint.\n" +
			"Unit actions and Undo/World Size/Map import-export are palette buttons; confirmations require Enter/OK."
	case 4:
		return "Keyboard",
			"F1 help | G grid | C coordinates | +/-/0 zoom | Tab unit | Z move/survey mode | A attack mode | F end turn | Esc cancel/close | Ctrl+S save | Ctrl+O open | Ctrl+Q quit | arrow keys pan."
	}
	return "Quick Help",
		"F1 help | G grid | C coordinates | +/-/0 zoom | Tab unit | Z move/survey mode | A attack mode | F end turn | Esc cancel/close | Ctrl+S save | Ctrl+O open | Ctrl+Q quit.\n" +
		"Use mouse: click own unit to select; click destination to move; click enemy to attack; right-click in Survey mode; wheel zooms; drag pans; map edge scrolls; left controls and side buttons are clickable."
}

app_open_help_topic :: proc(app: ^UI_App, topic: int) {
	app.help_topic = clamp(topic, 0, 4)
	title, msg := app_help_topic_text(app.help_topic)
	app_open_dialog(app, .Help, title, msg, "", "")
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
		if app.net.connected && app.net.started {
			app_set_status(app, "Network games are authoritative on the server; use server save or replay cover")
			return false
		}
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
		if app.net.connected {
			_ = app_net_refresh_chat(app)
			msg := fmt.tprintf("Network chat:\n%s", app.net.chat_log)
			app_open_dialog(app, .Chat, "Chat", msg, "", "")
		} else {
			app_open_dialog(app, .Chat, "Chat", "Type a message; Enter commits.", "", "")
		}
		return true
	case .NetHost:
		app_net_action(app, .Host)
		return true
	case .NetJoin:
		app_net_action(app, .Join)
		return true
	case .NetLobby:
		if !app.net.connected {
			app_net_set_status(app, "Not connected to a network game")
			return false
		}
		_ = app_net_refresh_lobby(app)
		app_open_dialog(app, .NetLobby, "Network Lobby",
			"Select side/role, refresh lobby, then host starts the game.", "", "")
		return true
	case .NetReconnect:
		_ = app_net_reconnect(app)
		return true
	case .NetDisconnect:
		app_net_disconnect(app)
		return true
	case .Preferences:
		app_open_dialog(app, .Preferences, "Preferences",
			"Click a setting to change it. Preferences persist under out/mercurius/ui_prefs.cfg. View toggles live in the View menu; save root is fixed by launch configuration for path safety.", "", "")
		return true
	case .DesignMode:
		if !g.has_rt { return false }
		g.design_mode = !g.design_mode
		if g.design_mode {
			app_open_dialog(app, .Design, "Design Palette",
				"Select Tool < > and parameters; Close palette then click map to apply.", "", "")
		} else if app.dialog == .Design {
			app_close_dialog(app)
		}
		app_set_status(app, g.design_mode ? "Design mode enabled" : "Design mode disabled")
		app.dirty = true
		return true
	case .DesignPalette:
		if !g.has_rt { return false }
		if !g.design_mode { g.design_mode = true }
		app_open_dialog(app, .Design, "Design Palette",
			"Select Tool < > and parameters; Close palette then click map to apply.", "", "")
		return true
	case .DesignUndo:
		if !g.has_rt { return false }
		app_design_undo(app)
		return true
	case .FindUnit:
		app_open_dialog(app, .FindUnit, "Find Unit", "Enter unit id, name, or type substring and press Enter.", "", "")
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
		app_open_help_topic(app, 0)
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
	case .Research:
		if !g.has_rt { return false }
		app_begin_research_select(app)
		return true
	case .ResearchReport:
		rep := app_side_report(app, false)
		app_open_dialog(app, .Research, "Research", rep, "", "")
		delete(rep)
		return true
	case .HelpMouse:
		app_open_help_topic(app, 1)
		return true
	case .HelpSetup:
		app_open_help_topic(app, 2)
		return true
	case .HelpDesign:
		app_open_help_topic(app, 3)
		return true
	case .HelpKeyboard:
		app_open_help_topic(app, 4)
		return true
	case .WeatherSubmenu, .MeridianIntervalSubmenu, .PlanTypeSubmenu, .GiveUnitSubmenu:
		app.menu_submenu_open = app.menu_submenu_open if app.menu_submenu_open == int(action) else int(action)
		app.dirty = true
		return true
	case .Meridian15, .Meridian30, .Meridian60, .Meridian120, .Meridian300, .Meridian600:
		#partial switch action {
		case .Meridian15: g.options.meridian_interval = 15
		case .Meridian30: g.options.meridian_interval = 30
		case .Meridian60: g.options.meridian_interval = 60
		case .Meridian120: g.options.meridian_interval = 120
		case .Meridian300: g.options.meridian_interval = 300
		case .Meridian600: g.options.meridian_interval = 600
		}
		app_set_status(app, fmt.tprintf("Meridian interval: %d", g.options.meridian_interval))
		app.dirty = true
		return true
	case .PlanNone: app_plan_select(app, int(engine.Plan_Type.None)); return true
	case .PlanPassive: app_plan_select(app, int(engine.Plan_Type.Passive)); return true
	case .PlanDefensive: app_plan_select(app, int(engine.Plan_Type.Defensive)); return true
	case .PlanExploratory: app_plan_select(app, int(engine.Plan_Type.Exploratory)); return true
	case .PlanOffensive: app_plan_select(app, int(engine.Plan_Type.Offensive)); return true
	case .PlanImproving: app_plan_select(app, int(engine.Plan_Type.Improving)); return true
	case .MoveMode:
		app_set_input_mode(app, .Move)
		return true
	case .SurveyMode:
		app_set_input_mode(app, .Survey)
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
	case .Return, .Wake, .Sleep, .Reserve, .Idle, .Delay, .Embark, .Disembark:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		name := ""
		#partial switch action {
		case .Return: name = "return"
		case .Wake: name = "wake"
		case .Sleep: name = "sleep"
		case .Reserve: name = "reserve"
		case .Idle: name = "idle"
		case .Delay: name = "delay"
		case .Embark: name = "embark"
		case .Disembark: name = "disembark"
		}
		if app.net.connected && app.net.started {
			return app_net_command(app, fmt.tprintf("(%d %d %s)", app.net.assigned_side, g.selected_unit, name))
		}
		res := engine.runtime_ui_execute_unit_order(&g.rt, g.viewer_side, g.selected_unit, name)
		ok := res.status == .Accepted
		app_finish_engine_result(app, &res, fmt.tprintf("ok %s", name))
		return ok
	case .Produce:
		return app_start_offer_action(app, i32(engine.Action_Index.Produce))
	case .Develop:
		return app_start_offer_action(app, i32(engine.Action_Index.Develop))
	case .Toolup:
		return app_start_offer_action(app, i32(engine.Action_Index.Tool_Up))
	case .Build:
		return app_start_offer_action(app, i32(engine.Action_Index.Build))
	case .Repair:
		return app_start_offer_action(app, i32(engine.Action_Index.Repair))
	case .ChangeType:
		return app_start_offer_action(app, i32(engine.Action_Index.Change_Type))
	case .Plan:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_open_dialog(app, .Plan, "Unit Plan",
			"Choose a plan type, add a task, or edit standing orders.", "", "")
		return true
	case .Tasks:
		if !g.has_rt || g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return false }
		app_begin_task_picker(app)
		return true
	case .StandingOrders:
		if !g.has_rt { return false }
		app_open_standing_orders(app)
		return true
	case .Doctrine:
		if !g.has_rt { return false }
		app_begin_doctrine_select(app)
		return true
	case .Agreement:
		if !g.has_rt { return false }
		app_open_agreements(app)
		return true
	case .SideControls:
		if !g.has_rt { return false }
		app_open_side_controls(app)
		return true
	case .Agreements:
		if !g.has_rt { return false }
		app_open_agreements(app)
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
		} else {
			resolved, owned := app_resolve_save_arg(app, text)
			defer if owned { delete(resolved) }
			if os.exists(resolved) {
				app_open_confirm(app, "Overwrite Save",
					fmt.tprintf("Overwrite existing save %s? Enter confirms, Esc cancels.", text),
					"save-overwrite", text)
				return
			}
			if app_save_game_file(app, text) {
				app_close_dialog(app)
				return
			}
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
		if !g.has_rt {
			app_set_status(app, "No game running")
			app_close_dialog(app)
			return
		}
		matches: []i32
		if app.net.connected {
			matches = app_projection_find_units(app, text)
		} else {
			matches = engine.runtime_ui_find_units(&g.rt, g.viewer_side, text)
		}
		defer delete(matches)
		if len(matches) == 0 {
			app_set_status(app, fmt.tprintf("No unit matches %q", strings.trim_space(text)))
			app.dirty = true
			return
		}
		if app_select_unit(app, matches[0]) {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			q := app_selected_query(app)
			if q.found {
				app_map_center_on(app, lr, f32(q.x), f32(q.y))
				app_map_clamp(app, lr)
			}
			if len(matches) > 1 {
				app_set_status(app, fmt.tprintf("Found %d matches; selected #%d", len(matches), matches[0]))
			}
			app_close_dialog(app)
			return
		}
		app_set_status(app, "Unit match not selectable")
		app.dirty = true
		return
	case .Chat:
		if len(strings.trim_space(text)) == 0 {
			app_set_status(app, "Chat cancelled")
		} else if app.net.connected {
			_ = app_net_chat(app, text)
		} else {
			app_set_status(app, fmt.tprintf("Chat: %s", text))
		}
		app_close_dialog(app)
		return
	case .Confirm:
		cmd := strings.clone(app.dialog_command)
		ctext := strings.clone(app.confirm_text)
		app_close_dialog(app)
		app_confirm_execute(app, cmd, ctext)
		delete(cmd)
		delete(ctext)
		return
	case .ActionArgs:
		if !app.pending_active { app_close_dialog(app); return }
		if app.text_focus != .DialogInput { return }
		n, ok := strconv.parse_int(strings.trim_space(text))
		if !ok {
			app_set_status(app, "Invalid integer value")
			return
		}
		_ = app_choose_arg_value(app, i32(n))
		return
	case .SidePrompt:
		cmdn := strings.clone(app.dialog_command)
		defer delete(cmdn)
		spec := strings.trim_space(text)
		allow_empty := cmdn == "net-host-auth" || cmdn == "net-host-hosttoken" || cmdn == "net-join-auth"
		if len(spec) == 0 && !allow_empty {
			app_set_status(app, "Cancelled: empty input")
			app_close_dialog(app)
			return
		}
		app_close_dialog(app)
		if app_net_prompt_confirm(app, cmdn, spec) { return }
		if cmdn == "setup-rename" {
			if app.setup.selected_player >= 0 && app.setup.selected_player < len(app.setup.players) {
				p := &app.setup.players[app.setup.selected_player]
				delete(p.name)
				p.name = strings.clone(spec)
				app_set_status(app, fmt.tprintf("Renamed side to %s", spec))
			} else {
				app_set_status(app, "Select a side to rename")
			}
			app.dirty = true
			return
		}
		if !g.has_rt { return }
		if cmdn == "agreement-draft" {
			res := engine.runtime_ui_agreement_draft(&g.rt, g.viewer_side, spec)
			if len(res.display_line) > 0 { app_set_status(app, res.display_line) }
			else { app_set_status(app, "Agreement drafted") }
			engine.net_command_result_destroy(&res)
			_ = app_game_refresh(app)
			app_check_game_over(app)
			app.dirty = true
		} else if cmdn == "agreement-term" {
			if app.selected_agreement <= 0 {
				app_set_status(app, "Select an agreement first")
				return
			}
			res := engine.runtime_ui_agreement_term(&g.rt, g.viewer_side, app.selected_agreement, spec)
			app_finish_engine_result(app, &res, "Agreement term added")
		} else if cmdn == "design-world" {
			fields := strings.fields(spec)
			defer delete(fields)
			if len(fields) != 3 {
				app_set_status(app, "Enter three numbers: width height circumference")
				return
			}
			w, wok := strconv.parse_int(fields[0])
			h, hok := strconv.parse_int(fields[1])
			c, cok := strconv.parse_int(fields[2])
			if !wok || !hok || !cok || w < 1 || h < 1 || c < 1 {
				app_set_status(app, "Invalid world dimensions")
				return
			}
			raw := fmt.tprintf("design-resize %d %d %d", w, h, c)
			app_open_confirm(app, "Resize World",
				fmt.tprintf("Resize world to %dx%d (circumference %d)? Enter confirms, Esc cancels.", w, h, c),
				raw)
		} else if cmdn == "design-export-map" {
			derr := engine.design_map_export_file(&g.rt.st, spec, app.save_root)
			if derr != "" { app_set_status(app, derr) }
			else { app_set_status(app, fmt.tprintf("Exported map to %s", spec)) }
		} else if cmdn == "design-import-map" {
			app_open_confirm(app, "Import Map",
				fmt.tprintf("Import map from %s and replace current map? Enter confirms, Esc cancels.", spec),
				"design-import", spec)
		} else if cmdn == "design-create-feature" {
			fields := strings.fields(spec)
			defer delete(fields)
			if len(fields) < 1 {
				app_set_status(app, "Enter feature-type and feature-name")
				return
			}
			ftype := fields[0]
			name := ""
			if len(fields) > 1 { name = spec[strings.index(spec, " ") + 1:] }
			app_design_snapshot(app)
			fid, derr := engine.design_create_feature(&g.rt.st, ftype, name)
			if derr != "" { app_set_status(app, derr) }
			else {
				g.design_feature = fid
				app_set_status(app, fmt.tprintf("Created feature #%d %s", fid, name))
			}
		} else if cmdn == "design-rename-feature" {
			if g.design_feature <= 0 { app_set_status(app, "Select a feature parameter first"); return }
			app_design_snapshot(app)
			derr := engine.design_rename_feature(&g.rt.st, g.design_feature, spec)
			if derr != "" { app_set_status(app, derr) }
			else { app_set_status(app, fmt.tprintf("Renamed feature #%d", g.design_feature)) }
		} else if cmdn == "design-rename-unit" {
			if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
			app_design_snapshot(app)
			derr := engine.design_set_unit_name(&g.rt.st, g.selected_unit, spec)
			if derr != "" { app_set_status(app, derr) }
			else { app_set_status(app, fmt.tprintf("Renamed unit #%d", g.selected_unit)) }
		}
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
	app_close_dialog(app)
	res := engine.runtime_ui_set_unit_plan(&g.rt, g.viewer_side, g.selected_unit, i32(plan_index))
	app_finish_engine_result(app, &res, fmt.tprintf("Plan set: %s", gdl.PLAN_DEFS[plan_index]))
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
	// Expanded log viewer keyboard shortcuts (copy/select/scroll/close).
	if app.dialog == .Log {
		if ev.ctrl && ev.key == .C {
			_ = app_log_copy_selection(app)
			return true
		}
		if ev.ctrl && ev.key == .A {
			app_log_select_all(app)
			return true
		}
		#partial switch ev.key {
		case .Escape:
			app_close_dialog(app); return true
		case .Up:
			app.log_scroll = clamp(app.log_scroll + 1, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		case .Down:
			app.log_scroll = clamp(app.log_scroll - 1, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		case .PageUp:
			app.log_scroll = clamp(app.log_scroll + 10, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		case .PageDown:
			app.log_scroll = clamp(app.log_scroll - 10, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		}
	}
	// Dialog input handling first.
	if app.dialog != .None {
		if app.text_focus == .DialogInput {
			if ev.key == .Escape {
				if app.pending_active { app_cancel_pending_action(app) } else { app_close_dialog(app) }
				return true
			}
			if ev.key == .Enter { app_dialog_confirm(app); return true }
			if ev.key == .Backspace { app_text_backspace(app); app.dirty = true; return true }
			if ev.key == .Delete { app_text_delete(app); app.dirty = true; return true }
			if ev.ctrl && ev.key == .A {
				app.text_len = 0
				if app.text_focus == .SetupSearch { setup_set_query(&app.setup, "") }
				app.dirty = true; return true
			}
		}
		if ev.key == .Escape {
			if app.pending_active { app_cancel_pending_action(app) } else { app_close_dialog(app) }
			return true
		}
		if ev.key == .F1 { app_open_help_topic(app, 0); return true }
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
	if app.pending_active && ev.key == .Escape {
		app_cancel_pending_action(app)
		app_set_status(app, "Action cancelled")
		return true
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
			app_open_help_topic(app, 2)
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
	case .Z:
		if !ev.ctrl {
			app_toggle_move_mode(app)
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
	case .PageUp:
		app.notice_scroll += 4
		app.dirty = true
		return true
	case .PageDown:
		app.notice_scroll = max(0, app.notice_scroll - 4)
		app.dirty = true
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
	if ev.key == .F && !ev.ctrl { app_end_turn(app); return true }
	if ev.key == .A && !ev.ctrl { _ = app_handle_menu_action(app, .AttackMode); return true }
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
		if app.dialog == .Log && app.log_selecting {
			app_log_selection_update(app, ev.x, ev.y)
			return true
		}
		if app.design_dragging && app.screen == .Game && app.game.has_rt && app.game.design_mode {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			if rect_contains(lr, ev.x, ev.y) {
				if h, ok := app_top_hot_at(app, ev.x, ev.y); ok && h.kind == .DialogPanel {
					app.dirty = true
					return false
				}
				if tx, ty, tok := app_map_tile_at(app, lr, ev.x, ev.y); tok &&
					(tx != app.game.last_x || ty != app.game.last_y) {
					app.game.last_x = tx
					app.game.last_y = ty
					if app.mouse_down_button == 3 { app_design_apply_alt_cell(app, tx, ty) }
					else { app_design_apply_cell(app, tx, ty) }
					app.dirty = true
					return true
				}
			}
		}
		if app.menu_open >= 0 {
			if h, ok := app_top_hot_at(app, ev.x, ev.y); ok && h.kind == .MenuItem && h.c == 1 {
				if app.menu_submenu_open != h.a {
					app.menu_submenu_open = h.a
					app.dirty = true
				}
			}
		}
		if app.screen == .Game && app.game.has_rt {
			if app.drag_pan {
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
			if app.drag_candidate {
				lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
				if rect_contains(lr, app.mouse_down_x, app.mouse_down_y) &&
					(abs(ev.x - app.mouse_down_x) >= 4 || abs(ev.y - app.mouse_down_y) >= 4) {
					app.drag_pan = true
					dx := ev.x - app.mouse_down_x
					dy := ev.y - app.mouse_down_y
					map_view_pan(&app.game.mapview, dx, dy)
					app_map_clamp(app, lr)
					app.drag_last_x = ev.x
					app.drag_last_y = ev.y
					app.dirty = true
					return true
				}
			}
		}
		if app.screen == .Game && !app.mouse_down && !app.drag_pan && !app.drag_candidate {
			app_game_autoscroll(app)
		}
		app.dirty = true
		return false
	case .Mouse_Leave:
		app.hover_x = -10000; app.hover_y = -10000
		app.drag_pan = false
		app.drag_candidate = false
		app.dirty = true
		return false
	case .Mouse_Down:
		app.mouse_down = true
		app.mouse_down_x = ev.x
		app.mouse_down_y = ev.y
		app.mouse_down_button = ev.button
		app.last_click_count = max(ev.clicks, 1)
		app.hover_x = ev.x; app.hover_y = ev.y
		if app.screen == .Game && app.game.has_rt && app.game.design_mode && (ev.button == 1 || ev.button == 3) &&
			(app.dialog == .Design || app.dialog == .None) &&
			rect_contains(app_game_map_rect(app, app.canvas_w, app.canvas_h), ev.x, ev.y) {
			app.design_dragging = true
		}
		if app.screen == .Game && app.dialog == .None && app.menu_open < 0 &&
			app.game.has_rt && (ev.button == 2 || ev.button == 3) {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			if rect_contains(lr, ev.x, ev.y) {
				// Start a possible pan gesture; a release without motion is
				// dispatched as a classic right-click map action.
				app.drag_candidate = true
				app.drag_pan = false
				app.drag_button = ev.button
				app.drag_last_x = ev.x
				app.drag_last_y = ev.y
				return true
			}
		}
		handled := app_handle_click(app, ev.x, ev.y, ev.button)
		app.dirty = true
		return handled
	case .Mouse_Up:
		if app.dialog == .Log && app.log_selecting {
			app_log_selection_update(app, ev.x, ev.y)
			app.log_selecting = false
			app.mouse_down = false
			app.dirty = true
			return true
		}
		was_candidate := app.drag_candidate
		was_pan := app.drag_pan
		button := app.drag_button if app.drag_button > 0 else ev.button
		app.mouse_down = false
		app.design_dragging = false
		app.drag_candidate = false
		app.drag_pan = false
		app.drag_button = 0
		if was_candidate && !was_pan && app.screen == .Game && app.game.has_rt &&
			app.dialog == .None && app.menu_open < 0 {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			if rect_contains(lr, ev.x, ev.y) {
				app_game_map_click(app, ev.x, ev.y, button)
				app.dirty = true
			}
		}
		return false
	case .Mouse_Wheel:
		if app.dialog == .Log {
			app.log_scroll = clamp(app.log_scroll - ev.wheel_y * 3, 0, max(app.log_max_scroll, 0))
			app.dirty = true
			return true
		}
		if (app.dialog == .Open || app.dialog == .SaveAs) && len(app.file_entries) > 0 {
			h := min(app.canvas_h - 20, 320)
			rows := max(1, (h - 56 - 72) / 14)
			max_scroll := max(0, len(app.file_entries) - rows)
			app.file_scroll = clamp(app.file_scroll - ev.wheel_y * 3, 0, max_scroll)
			app.dirty = true
			return true
		}
	if app.dialog == .ActionArgs && len(app.pending_choices) > 0 {
			rows := app_dialog_action_visible_rows(app.canvas_h)
			max_scroll := max(0, len(app.pending_choices) - rows)
			app.pending_choice_scroll = clamp(app.pending_choice_scroll - ev.wheel_y * 3, 0, max_scroll)
			app.dirty = true
			return true
		}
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
			lay := game_layout(app.canvas_w, app.canvas_h)
			if rect_contains(lay.units, ev.x, ev.y) {
				app.game.unit_list_scroll = max(0, app.game.unit_list_scroll - ev.wheel_y * 3)
				app.dirty = true
				return true
			}
			if rect_contains(lay.notices, ev.x, ev.y) {
				app.notice_scroll = max(0, app.notice_scroll + ev.wheel_y * 2)
				app.dirty = true
				return true
			}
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
		setup_cycle_ai(&app.setup)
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

app_dialog_file_scroll :: proc(app: ^UI_App, delta: int) {
	h := min(app.canvas_h - 20, 320)
	rows := max(1, (h - 56 - 72) / 14)
	max_scroll := max(0, len(app.file_entries) - rows)
	app.file_scroll = clamp(app.file_scroll + delta * max(1, rows - 1), 0, max_scroll)
	app.dirty = true
}

app_dialog_choice_scroll :: proc(app: ^UI_App, delta: int) {
	h := min(app.canvas_h - 20, 360)
	rows := max(1, (h - 60 - 40) / 14)
	max_scroll := max(0, len(app.pending_choices) - rows)
	app.pending_choice_scroll = clamp(app.pending_choice_scroll + delta * max(1, rows - 1), 0, max_scroll)
	app.dirty = true
}

// ---- Wrapped, selectable log helpers ----

app_log_source_lines :: proc(app: ^UI_App, out: ^[dynamic]string) {
	g := &app.game
	if g.has_rt && g.proj_valid {
		for n in g.proj.notices { append(out, n) }
	}
	for l in g.log_lines { append(out, l) }
}

app_log_wrap_lines :: proc(lines: []string, max_px: int, scale: f32, out: ^[dynamic]Log_Display_Line) {
	limit_px := max(max_px, 8)
	for line, si in lines {
		if len(line) == 0 {
			append(out, Log_Display_Line{src_index = si, start_off = 0, end_off = 0})
			continue
		}
		n := len(line)
		pos := 0
		for pos <= n {
			nl := pos
			for nl < n && line[nl] != '\n' { nl += 1 }
			para_start := pos
			para_end := nl
			if para_start == para_end {
				append(out, Log_Display_Line{src_index = si, start_off = para_start, end_off = para_end})
			} else {
				col := para_start
				for col < para_end {
					if col > para_start {
						for col < para_end && line[col] == ' ' { col += 1 }
						if col >= para_end { break }
					}
					if text_width(line[col:para_end], scale) <= limit_px {
						append(out, Log_Display_Line{src_index = si, start_off = col, end_off = para_end})
						break
					}
					end := col
					last_space := -1
					for end < para_end {
						if text_width(line[col:end+1], scale) > limit_px { break }
						if line[end] == ' ' { last_space = end }
						end += 1
					}
					if end == col { end = col + 1 }
					wrap_end := end
					if end < para_end && last_space > col { wrap_end = last_space }
					if wrap_end <= col { wrap_end = min(col + 1, para_end) }
					append(out, Log_Display_Line{src_index = si, start_off = col, end_off = wrap_end})
					col = wrap_end
				}
			}
			if nl >= n { break }
			pos = nl + 1
			if pos == n {
				append(out, Log_Display_Line{src_index = si, start_off = pos, end_off = pos})
				break
			}
		}
	}
}

app_log_build_display :: proc(app: ^UI_App, max_px: int, scale: f32) -> []string {
	lines := make([dynamic]string)
	app_log_source_lines(app, &lines)
	clear(&app.log_all_lines)
	app_log_wrap_lines(lines[:], max_px, scale, &app.log_all_lines)
	return lines[:]
}

app_log_reset_selection :: proc(app: ^UI_App) {
	app.log_sel_valid = false
	app.log_selecting = false
	app.log_sel_start_src = 0
	app.log_sel_start_off = 0
	app.log_sel_end_src = 0
	app.log_sel_end_off = 0
}

app_log_select_all :: proc(app: ^UI_App) {
	lines := make([dynamic]string)
	defer delete(lines)
	app_log_source_lines(app, &lines)
	if len(lines) == 0 { app_log_reset_selection(app); return }
	app.log_sel_valid = true
	app.log_sel_start_src = 0
	app.log_sel_start_off = 0
	app.log_sel_end_src = len(lines) - 1
	app.log_sel_end_off = len(lines[len(lines) - 1])
	app.dirty = true
}

app_log_sel_normalized :: proc(app: ^UI_App) -> (ss, so, es, eo: int, ok: bool) {
	if !app.log_sel_valid { return 0, 0, 0, 0, false }
	ss = app.log_sel_start_src; so = app.log_sel_start_off
	es = app.log_sel_end_src; eo = app.log_sel_end_off
	if ss > es || (ss == es && so > eo) {
		ss, es = es, ss
		so, eo = eo, so
	}
	return ss, so, es, eo, true
}

app_log_pos_at :: proc(app: ^UI_App, x_in, y_in: int) -> (src_idx, off: int, ok: bool) {
	tr := app.log_text_rect
	if tr.w <= 0 || tr.h <= 0 || len(app.log_all_lines) == 0 { return 0, 0, false }
	x := x_in
	y := y_in
	if x < tr.x { x = tr.x }
	if x >= tr.x + tr.w { x = tr.x + tr.w - 1 }
	if y < tr.y { y = tr.y }
	if y >= tr.y + tr.h { y = tr.y + tr.h - 1 }
	line_h := max(app.log_line_h, 1)
	visible := max(1, tr.h / line_h)
	max_scroll := max(0, len(app.log_all_lines) - visible)
	scroll := clamp(app.log_scroll, 0, max_scroll)
	top := max(0, len(app.log_all_lines) - visible - scroll)
	row := top + (y - tr.y) / line_h
	if row < 0 { row = 0 }
	if row >= len(app.log_all_lines) { row = len(app.log_all_lines) - 1 }
	dl := app.log_all_lines[row]
	lines := make([dynamic]string)
	defer delete(lines)
	app_log_source_lines(app, &lines)
	if dl.src_index < 0 || dl.src_index >= len(lines) { return 0, 0, false }
	line := lines[dl.src_index]
	start_off := clamp(dl.start_off, 0, len(line))
	end_off := clamp(dl.end_off, start_off, len(line))
	scale := app.log_scale if app.log_scale > 0 else 1.0
	rel_x := x - tr.x
	chosen := start_off
	for j := start_off; j < end_off; j += 1 {
		if text_width(line[start_off:j+1], scale) <= rel_x { chosen = j + 1 } else { break }
	}
	return dl.src_index, chosen, true
}

app_log_selection_begin :: proc(app: ^UI_App, x, y: int) -> bool {
	src, off, ok := app_log_pos_at(app, x, y)
	if !ok { return false }
	app.log_sel_valid = true
	app.log_sel_start_src = src; app.log_sel_start_off = off
	app.log_sel_end_src = src; app.log_sel_end_off = off
	app.log_selecting = true
	app.dirty = true
	return true
}

app_log_selection_update :: proc(app: ^UI_App, x, y: int) {
	if !app.log_selecting { return }
	src, off, ok := app_log_pos_at(app, x, y)
	if !ok { return }
	app.log_sel_end_src = src; app.log_sel_end_off = off
	app.dirty = true
}

app_log_copy_selection :: proc(app: ^UI_App) -> bool {
	lines := make([dynamic]string)
	defer delete(lines)
	app_log_source_lines(app, &lines)
	if len(lines) == 0 { return false }
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	ss, so, es, eo, has_sel := app_log_sel_normalized(app)
	use_sel := has_sel && (ss != es || so != eo)
	first := true
	if use_sel {
		if ss < 0 { ss = 0; so = 0 }
		if es >= len(lines) { es = len(lines) - 1; eo = len(lines[es]) }
		for i := ss; i <= es && i < len(lines); i += 1 {
			if i < 0 { continue }
			line := lines[i]
			lo := 0
			hi := len(line)
			if i == ss { lo = clamp(so, 0, len(line)) }
			if i == es { hi = clamp(eo, 0, len(line)) }
			if hi < lo { lo, hi = hi, lo }
			if !first { strings.write_byte(&b, '\n') }
			if hi > lo { strings.write_string(&b, line[lo:hi]) }
			first = false
		}
	} else {
		for line in lines {
			if !first { strings.write_byte(&b, '\n') }
			strings.write_string(&b, line)
			first = false
		}
	}
	if len(app.clipboard_text) > 0 { delete(app.clipboard_text) }
	app.clipboard_text = strings.clone(strings.to_string(b))
	app.clipboard_seq += 1
	msg := fmt.tprintf("Copied %d characters to clipboard", len(app.clipboard_text))
	if len(app.game.status) > 0 { delete(app.game.status) }
	app.game.status = strings.clone(msg)
	app.dirty = true
	return len(app.clipboard_text) > 0
}

app_notice_scroll_step :: proc(app: ^UI_App, delta: int) {
	app.notice_scroll = clamp(app.notice_scroll + delta, 0, max(app.notice_max_scroll, 0))
	app.dirty = true
}

app_menu_give_unit_click :: proc(app: ^UI_App, target_side_id: i32) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 {
		app_set_status(app, "Select a unit to give")
		return
	}
	res := engine.runtime_ui_give_unit_to_side(&g.rt, g.viewer_side, g.selected_unit, target_side_id)
	app_finish_engine_result(app, &res, fmt.tprintf("Gave unit to side %d", target_side_id))
}

app_dialog_numeric_step :: proc(app: ^UI_App, delta: int) {
	if app.text_focus != .DialogInput { return }
	cur, ok := strconv.parse_int(strings.trim_space(app_text_string(app)))
	if !ok { cur = 0 }
	next := cur + delta
	if next > 1000000 { next = 1000000 }
	if next < -1000000 { next = -1000000 }
	app_set_text(app, fmt.tprintf("%d", next))
	app.dirty = true
}

app_handle_click :: proc(app: ^UI_App, x, y: int, button: u8) -> bool {
	// Dialog modal click handling: buttons/list entries inside panel; clicking
	// outside closes. The design palette is intentionally non-modal so map
	// painting remains clickable while the palette stays open.
	if app.dialog != .None {
		if app.dialog == .Log && rect_contains(app.log_text_rect, x, y) {
			return app_log_selection_begin(app, x, y)
		}
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if !rect_contains(h.rect, x, y) { continue }
			if app.dialog == .Design {
				#partial switch h.kind {
				case .DialogClose:
					app_close_dialog(app)
					return true
				case .DialogPanel:
					return true
				case .DesignParam:
					app_design_adjust_param(app, Design_Param(h.a), h.b)
					return true
				case .DesignAction:
					app_design_action(app, Design_Action(h.a))
					return true
				case .GameMap:
					app_game_map_click(app, x, y, button)
					return true
				case .GameMiniMap:
					app_minimap_click(app, x, y, h.rect)
					return true
				case .GameControl:
					app_game_control_click(app, Game_Control_Action(h.a), h.b != 0)
					return true
				case .GameEndTurn:
					app_end_turn(app)
					return true
				case:
					return true
				}
			}
			#partial switch h.kind {
			case .DialogPanel:
				return true
			case .DialogClose:
				if app.pending_active { app_cancel_pending_action(app) } else { app_close_dialog(app) }
				return true
			case .DialogConfirm:
				app_dialog_confirm(app)
				return true
			case .DialogInput:
				app.text_focus = .DialogInput
				if app.last_click_count >= 2 { app.text_select_all = true }
				app.dirty = true
				return true
			case .DialogStepDown:
				app_dialog_numeric_step(app, -1)
				return true
			case .DialogStepUp:
				app_dialog_numeric_step(app, 1)
				return true
			case .DialogRest:
				if app.pending_kind == -2 { _ = app_choose_arg_value(app, -1) }
				return true
			case .DialogScrollUp, .FileScrollUp: app_dialog_file_scroll(app, -1); return true
			case .DialogScrollDown, .FileScrollDown: app_dialog_file_scroll(app, 1); return true
			case .ChoiceScrollUp: app_dialog_choice_scroll(app, -1); return true
			case .ChoiceScrollDown: app_dialog_choice_scroll(app, 1); return true
			case .HelpTopic:
				app_open_help_topic(app, h.a)
				return true
			case .ResearchChoose:
				app_close_dialog(app)
				app_begin_research_select(app)
				return true
			case .ResearchRest:
				if app.game.has_rt {
					res := engine.runtime_ui_set_research_topic(&app.game.rt, app.game.viewer_side, -1)
					app_finish_engine_result(app, &res, "Research rested")
				}
				return true
			case .ResearchTopicChoice:
				if app.game.has_rt {
					res := engine.runtime_ui_set_research_topic(&app.game.rt, app.game.viewer_side, i32(h.a))
					app_finish_engine_result(app, &res, "Research topic selected")
				}
				return true
			case .LogScrollUp:
				app.log_scroll = clamp(app.log_scroll + 3, 0, max(app.log_max_scroll, 0))
				app.dirty = true; return true
			case .LogScrollDown:
				app.log_scroll = clamp(app.log_scroll - 3, 0, max(app.log_max_scroll, 0))
				app.dirty = true; return true
			case .LogScrollTrack:
				if app.log_max_scroll > 0 {
					frac := f32(y - h.rect.y) / f32(max(h.rect.h, 1))
					app.log_scroll = int(clamp(1.0 - clamp(frac, 0, 1), 0, 1) * f32(app.log_max_scroll))
					app.dirty = true
				}
				return true
			case .LogCopy:
				_ = app_log_copy_selection(app)
				return true
			case .LogSelectAll:
				app_log_select_all(app)
				return true
			case .NoticeScrollUp: app_notice_scroll_step(app, -3); return true
			case .NoticeScrollDown: app_notice_scroll_step(app, 3); return true
			case .PrefGrid, .PrefCoordinates, .PrefCoverage, .PrefElevations, .PrefLighting,
			     .PrefPeople, .PrefControl, .PrefTemperature, .PrefWinds, .PrefClouds:
				app_pref_update(app, h.kind)
				return true
			case .PlanChoice:
				app_plan_select(app, h.a)
				return true
			case .ActionChoice:
				if h.a >= 0 && h.a < len(app.pending_choices) {
					app_action_choice_selected(app, app.pending_choices[h.a].value)
				}
				return true
			case .FileEntry:
				if h.a >= 0 && h.a < len(app.file_entries) {
					app_file_enter_entry(app, h.a)
				}
				return true
			case .FileUp:
				app_file_navigate_up(app)
				return true
			case .FileRefresh:
				app_refresh_file_list(app)
				app_set_status(app, "File list refreshed")
				app.dirty = true
				return true
			case .GameOverNew:
				app_close_dialog(app)
				_ = app_handle_menu_action(app, .NewGame)
				return true
			case .GameOverSetup:
				app_close_dialog(app)
				app.screen = .Setup
				app_reload_preview(app)
				app.dirty = true
				return true
			case .GameOverQuit:
				app_close_dialog(app)
				app.quit_requested = true
				return true
			case .PlanTask:
				app_begin_task_picker(app)
				return true
			case .PlanStanding:
				app_open_standing_orders(app)
				return true
			case .SideRow:
				app.selected_side_target = i32(h.a)
				app.dirty = true
				return true
			case .SideAICycle:
				if app.game.has_rt {
					cur := app_current_side_ai_type(app, app.selected_side_target)
					next := "mplayer"
					if cur == "mplayer" { next = "ai" }
					else if cur == "ai" { next = "none" }
					res := engine.runtime_ui_set_side_ai(&app.game.rt, app.selected_side_target, next)
					app_finish_engine_result(app, &res, fmt.tprintf("Side %d AI=%s", app.selected_side_target, next))
				}
				return true
			case .SideTrust:
				if app.game.has_rt {
					viewer := app.game.viewer_side
					tgt := app.selected_side_target
					if tgt == viewer {
						app_set_status(app, "Select another side to trust/distrust")
					} else {
						want := !engine.runtime_ui_side_trusted(&app.game.rt, viewer, tgt)
						res := engine.runtime_ui_side_trust(&app.game.rt, viewer, tgt, want)
						app_finish_engine_result(app, &res, "Trust updated")
					}
				}
				return true
			case .SideSubmit:
				if app.game.has_rt {
					res := engine.runtime_ui_side_submit(&app.game.rt, app.game.viewer_side, app.selected_side_target, false)
					app_finish_engine_result(app, &res, "Submitted control")
				}
				return true
			case .SideRelease:
				if app.game.has_rt {
					res := engine.runtime_ui_side_submit(&app.game.rt, app.game.viewer_side, app.selected_side_target, true)
					app_finish_engine_result(app, &res, "Released control")
				}
				return true
			case .SideDraw:
				if app.game.has_rt {
					side_slot := engine.m9_side_slot_by_id(&app.game.rt.st, app.game.viewer_side)
					cur := false
					if side_slot >= 0 { cur = app.game.rt.st.sides[side_slot].willingtodraw }
					res := engine.runtime_ui_side_draw(&app.game.rt, app.game.viewer_side, !cur)
					app_finish_engine_result(app, &res, "Draw willingness updated")
				}
				return true
			case .SideResign:
				if app.game.has_rt {
					res := engine.runtime_ui_side_resign(&app.game.rt, app.game.viewer_side)
					app_finish_engine_result(app, &res, "Resigned")
				}
				return true
			case .SideReplan:
				if app.game.has_rt {
					res := engine.runtime_ui_execute_side_command(&app.game.rt, app.game.viewer_side, "replan", "")
					app_finish_engine_result(app, &res, "Replanned")
				}
				return true
			case .AgreementRow:
				app.selected_agreement = i32(h.a)
				app.dirty = true
				return true
			case .AgreementNew:
				app_open_dialog(app, .SidePrompt, "Agreement Draft",
					"Enter agreement title; Enter commits.", "", "agreement-draft")
				return true
			case .AgreementTerm:
				if app.selected_agreement <= 0 {
					app_set_status(app, "Select an agreement first")
				} else {
					app_open_dialog(app, .SidePrompt, "Agreement Term",
						"Enter agreement term text; Enter commits.", "", "agreement-term")
				}
				return true
			case .AgreementPropose:
				if app.game.has_rt && app.selected_agreement > 0 {
					res := engine.runtime_ui_agreement_propose(&app.game.rt, app.game.viewer_side, app.selected_agreement)
					app_finish_engine_result(app, &res, "Agreement proposed")
				} else {
					app_set_status(app, "Select an agreement first")
				}
				return true
			case .AgreementSign:
				if app.game.has_rt && app.selected_agreement > 0 {
					res := engine.runtime_ui_agreement_sign(&app.game.rt, app.game.viewer_side, app.selected_agreement)
					app_finish_engine_result(app, &res, "Agreement signed")
				} else {
					app_set_status(app, "Select an agreement first")
				}
				return true
			case .StandingOrderAdd:
				if app.dialog == .StandingOrders {
					app_begin_standing_order(app)
				} else {
					app_open_standing_orders(app)
				}
				return true
			case .StandingOrderClear:
				if app.game.has_rt {
					res := engine.runtime_ui_clear_standing_orders(&app.game.rt, app.game.viewer_side)
					app_finish_engine_result(app, &res, "Standing orders cleared")
				}
				return true
			case .DesignParam:
				app_design_adjust_param(app, Design_Param(h.a), h.b)
				return true
			case .DesignAction:
				app_design_action(app, Design_Action(h.a))
				return true
			case .NetAction:
				app_net_action(app, Net_Action(h.a))
				return true
			case .PrefAI, .PrefAutosave, .PrefAudio, .PrefVolume, .PrefScale, .PrefVerbosity:
				app_pref_update(app, h.kind)
				return true
			}
		}
		// Non-modal design palette: clicks on the scene around it are handled by
		// the game hot regions above/fall through without closing the palette.
		if app.dialog == .Design { return true }
		// Clicking the dim area outside dialog closes/cancels it.
		if app.pending_active { app_cancel_pending_action(app) } else { app_close_dialog(app) }
		return true
	}
	// Menu bar/popup gets priority.
	if app.menu_open >= 0 {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if !rect_contains(h.rect, x, y) { continue }
			if h.kind == .MenuItem {
				if h.b == 0 { return true }
				if h.c == 1 {
					app.menu_submenu_open = -1 if app.menu_submenu_open == h.a else h.a
					app.dirty = true
					return true
				}
				app.menu_open = -1
				app.menu_submenu_open = -1
				_ = app_handle_menu_action(app, Menu_Action(h.a))
				return true
			}
			if h.kind == .MenuGiveUnit {
				app.menu_open = -1
				app.menu_submenu_open = -1
				app_menu_give_unit_click(app, i32(h.a))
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
			app.menu_submenu_open = -1
			app.dirty = true
			return true
		case .MenuItem:
			if h.b == 0 { return true }
			if h.c == 1 {
				app.menu_submenu_open = -1 if app.menu_submenu_open == h.a else h.a
				app.dirty = true
				return true
			}
			app.menu_open = -1
			app.menu_submenu_open = -1
			_ = app_handle_menu_action(app, Menu_Action(h.a))
			return true
		case .MenuGiveUnit:
			app_menu_give_unit_click(app, i32(h.a))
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
			if h.kind == .SetupModule && app.last_click_count >= 2 && app.screen == .Setup {
				_ = app_start_game(app)
			}
			return true
		case .SetupSearch:
			app_focus_text(app, .SetupSearch, app.setup.query)
			app.dirty = true
			return true
		case .SetupOpen: _ = app_handle_menu_action(app, .Open); return true
		case .SetupPrefs: _ = app_handle_menu_action(app, .Preferences); return true
		case .SetupHost: _ = app_handle_menu_action(app, .NetHost); return true
		case .SetupJoin: _ = app_handle_menu_action(app, .NetJoin); return true
		case .SetupHelp: app_open_help_topic(app, 2); return true
		case .SetupQuit: _ = app_handle_menu_action(app, .Quit); return true
		case .SetupRename:
			if app.setup.selected_player >= 0 && app.setup.selected_player < len(app.setup.players) {
				app_open_dialog(app, .SidePrompt, "Rename Side",
					"Enter a new side/player name; Enter commits.", app.setup.players[app.setup.selected_player].name, "setup-rename")
			}
			return true
		case .NoticeExpand:
			app_open_dialog(app, .Log, "Notices / Log", "", "", "")
			return true
		case .LogScrollUp:
			app.log_scroll = clamp(app.log_scroll + 3, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		case .LogScrollDown:
			app.log_scroll = clamp(app.log_scroll - 3, 0, max(app.log_max_scroll, 0))
			app.dirty = true; return true
		case .LogScrollTrack:
			if app.log_max_scroll > 0 {
				frac := f32(y - h.rect.y) / f32(max(h.rect.h, 1))
				app.log_scroll = int(clamp(1.0 - clamp(frac, 0, 1), 0, 1) * f32(app.log_max_scroll))
				app.dirty = true
			}
			return true
		case .LogCopy:
			_ = app_log_copy_selection(app)
			return true
		case .LogSelectAll:
			app_log_select_all(app)
			return true
		case .HelpTopic:
			app_open_help_topic(app, h.a)
			return true
		case .ResearchChoose:
			app_close_dialog(app); app_begin_research_select(app); return true
		case .ResearchRest:
			if app.game.has_rt {
				res := engine.runtime_ui_set_research_topic(&app.game.rt, app.game.viewer_side, -1)
				app_finish_engine_result(app, &res, "Research rested")
			}
			return true
		case .ResearchTopicChoice:
			if app.game.has_rt {
				res := engine.runtime_ui_set_research_topic(&app.game.rt, app.game.viewer_side, i32(h.a))
				app_finish_engine_result(app, &res, "Research topic selected")
			}
			return true
		case .NoticeScrollUp: app_notice_scroll_step(app, -3); return true
		case .NoticeScrollDown: app_notice_scroll_step(app, 3); return true
		case .NoticeScrollTrack:
			if app.notice_max_scroll > 0 {
				frac := f32(y - h.rect.y) / f32(max(h.rect.h, 1))
				app.notice_scroll = int(clamp(frac, 0, 1) * f32(app.notice_max_scroll))
				app.dirty = true
			}
			return true
		case .FileScrollUp: app_dialog_file_scroll(app, -1); return true
		case .FileScrollDown: app_dialog_file_scroll(app, 1); return true
		case .FileUp: app_file_navigate_up(app); return true
		case .FileRefresh: app_refresh_file_list(app); app_set_status(app, "File list refreshed"); app.dirty = true; return true
		case .GameOverNew:
			app_close_dialog(app)
			_ = app_handle_menu_action(app, .NewGame)
			return true
		case .GameOverSetup:
			app_close_dialog(app); app.screen = .Setup; app_reload_preview(app); app.dirty = true; return true
		case .GameOverQuit:
			app_close_dialog(app); app.quit_requested = true; return true
		case .ChoiceScrollUp: app_dialog_choice_scroll(app, -1); return true
		case .ChoiceScrollDown: app_dialog_choice_scroll(app, 1); return true
		case .PrefGrid, .PrefCoordinates, .PrefCoverage, .PrefElevations, .PrefLighting,
		     .PrefPeople, .PrefControl, .PrefTemperature, .PrefWinds, .PrefClouds:
			app_pref_update(app, h.kind)
			return true
		case .GameEndTurn:
			if app.game.has_rt { app_end_turn(app) }
			return true
		case .GameControl:
			app_game_control_click(app, Game_Control_Action(h.a), h.b != 0)
			return true
		case .GameMiniMap:
			app_minimap_click(app, x, y, h.rect)
			return true
		case .GameAction:
			app_game_action_click(app, h.a)
			return true
		case .GameDynAction:
			app_dyn_action_click(app, Game_Dyn_Action(h.a), h.b, h.c)
			return true
		case .GameActionPagePrev:
			app_dynamic_page_step(app, -1)
			return true
		case .GameActionPageNext:
			app_dynamic_page_step(app, 1)
			return true
		case .GameActionHide:
			app.dynamic_panel_visible = !app.dynamic_panel_visible
			app.dirty = true
			return true
		case .GameUnitType:
			app_unit_type_click(app, i32(h.a))
			return true
		case .GameUnitScrollUp:
			if app.game.unit_list_scroll > 0 { app.game.unit_list_scroll -= 1 }
			app.dirty = true
			return true
		case .GameUnitScrollDown:
			app.game.unit_list_scroll += 1
			app.dirty = true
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
			app_game_map_click(app, x, y, button)
			return true
		}
	}
	// Menu close on any other click.
	if app.menu_open >= 0 { app.menu_open = -1; app.menu_submenu_open = -1; app.dirty = true; return true }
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
	if app.net.connected && app.net.started {
		app_cancel_targeting(app)
		_ = app_net_command(app, fmt.tprintf("(%d 1 fin)", app.net.assigned_side))
		return
	}
	if engine.runtime_turn_loop_active(&g.rt) { return }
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
	app_maybe_autosave(app)
	app.dirty = true
}

app_execute_action_state :: proc(app: ^UI_App, action: engine.Action_State) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	if engine.runtime_turn_loop_active(&g.rt) { return false }
	app_cancel_targeting(app)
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
	app_maybe_autosave(app)
	app.dirty = true
	return ok
}

app_execute_structured_action :: proc(app: ^UI_App, kind: i32) -> bool {
	return app_execute_action_state(app, engine.Action_State{kind = kind})
}

app_finish_pending_action :: proc(app: ^UI_App) {
	if !app.pending_active { return }
	g := &app.game
	if app.pending_kind == -6 {
		app_standing_order_finish(app)
		return
	}
	if app.pending_kind == -4 {
		argc := 0
		if app.pending_task_kind > 0 && int(app.pending_task_kind) < len(gdl.TASK_DEFS) {
			argc = len(gdl.TASK_DEFS[app.pending_task_kind].argtypes)
		}
		task_args := make([]i32, argc)
		defer delete(task_args)
		for i := 0; i < argc; i += 1 { task_args[i] = app.pending_task_args[i] }
		task_kind := app.pending_task_kind
		app_cancel_pending_action(app)
		res := engine.runtime_ui_execute_task(&g.rt, g.viewer_side, g.selected_unit, task_kind, task_args)
		app_finish_engine_result(app, &res, "Task queued")
		return
	}
	if app.pending_kind == -5 {
		app_standing_order_finish(app)
		return
	}
	action := app.pending_action
	app_cancel_pending_action(app)
	_ = app_execute_action_state(app, action)
}

app_game_action_click :: proc(app: ^UI_App, index: int) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	if engine.runtime_turn_loop_active(&g.rt) { return }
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
		if len(offer.argtypes) > 0 {
			app_begin_action_args(app, offer.kind)
		} else {
			app_open_dialog(app, .CommandPrompt, fmt.tprintf("Action: %s", offer.name),
				offer.name, "", offer.name)
		}
	}
	app.dirty = true
}

app_choose_action :: proc(app: ^UI_App, name: string) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	if engine.runtime_turn_loop_active(&g.rt) {
		app_set_status(app, "Turn resolving...")
		return false
	}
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

app_action_arg_label_design :: proc(param: Design_Param) -> string {
	switch param {
	case .Terrain: return "Terrain"
	case .Direction: return "Direction"
	case .Side: return "Side"
	case .Material: return "Material"
	case .Feature: return "Feature"
	case .Unit: return "Unit type"
	case .Radius: return "Radius"
	case .Value: return "Value"
	case .Value2: return "Cloud bottom"
	case .Value3: return "Cloud height"
	case .Tool: return "Tool"
	}
	return "Value"
}

app_design_tool_label :: proc(t: Design_Tool) -> string {
	switch t {
	case .Terrain: return "Terrain"
	case .BorderAdd: return "Add Border"
	case .BorderRemove: return "Remove Border"
	case .ConnectionAdd: return "Add Connection"
	case .ConnectionRemove: return "Remove Connection"
	case .Coating: return "Coating"
	case .People: return "People"
	case .Control: return "Control"
	case .Feature: return "Feature"
	case .ElevationSet: return "Set Elevation"
	case .ElevationAdd: return "Add Elevation"
	case .Temperature: return "Temperature"
	case .Material: return "Material"
	case .Clouds: return "Clouds"
	case .Winds: return "Winds"
	case .View: return "Side View"
	case .PlaceUnit: return "Place Unit"
	case .TeleportUnit: return "Teleport Unit"
	}
	return "Terrain"
}

app_design_snapshot :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt { return }
	if len(app.design_undo) > 0 { delete(app.design_undo) }
	app.design_undo = engine.runtime_save_bytes(&g.rt)
}

app_design_undo :: proc(app: ^UI_App) -> bool {
	g := &app.game
	if !g.has_rt { return false }
	if len(app.design_undo) == 0 {
		app_set_status(app, "No design edit to undo")
		return false
	}
	rt, err := engine.runtime_load_bytes(app.design_undo)
	if err != "" {
		app_set_status(app, fmt.tprintf("undo failed: %s", err))
		return false
	}
	rt.defer_turn_loop = app.incremental_turns
	if g.proj_valid { engine.projection_clear(&g.proj); g.proj_valid = false }
	engine.runtime_destroy(&g.rt)
	g.rt = rt
	g.has_rt = true
	_ = app_game_refresh(app)
	app_set_status(app, "Design edit undone")
	app.dirty = true
	return true
}

app_design_param_relevant :: proc(tool: Design_Tool, param: Design_Param) -> bool {
	switch param {
	case .Tool: return true
	case .Terrain: return tool == .Terrain || tool == .BorderAdd || tool == .BorderRemove ||
		tool == .ConnectionAdd || tool == .ConnectionRemove || tool == .Coating
	case .Direction: return tool == .BorderAdd || tool == .BorderRemove ||
		tool == .ConnectionAdd || tool == .ConnectionRemove || tool == .Winds
	case .Side: return tool == .People || tool == .Control || tool == .View || tool == .PlaceUnit
	case .Material: return tool == .Material
	case .Feature: return tool == .Feature
	case .Unit: return tool == .PlaceUnit
	case .Radius: return tool == .Terrain || tool == .Coating || tool == .People ||
		tool == .Control || tool == .Feature || tool == .ElevationSet || tool == .ElevationAdd ||
		tool == .Temperature || tool == .Material || tool == .Clouds || tool == .Winds ||
		tool == .View
	case .Value: return tool == .Coating || tool == .ElevationSet || tool == .ElevationAdd ||
		tool == .Temperature || tool == .Material || tool == .Clouds || tool == .Winds ||
		tool == .View
	case .Value2, .Value3: return tool == .Clouds
	}
	return false
}

app_design_param_text :: proc(app: ^UI_App, param: Design_Param) -> string {
	g := &app.game
	switch param {
	case .Tool: return app_design_tool_label(g.design_tool)
	case .Terrain:
		if len(g.rt.st.terrain.rows) == 0 { return "none" }
		ti := clamp(g.design_terrain, 0, len(g.rt.st.terrain.rows) - 1)
		return g.rt.st.terrain.rows[ti].name
	case .Direction:
		dirs := [8]string{"NE", "E", "SE", "SW", "W", "NW", "N", "S"}
		if g.design_dir < 0 || g.design_dir >= len(dirs) { return "?" }
		return dirs[g.design_dir]
	case .Side:
		if g.design_side <= 0 { return "nobody" }
		return app_side_name(app, g.design_side)
	case .Material:
		if len(g.rt.st.materials.rows) == 0 { return "none" }
		mi := clamp(g.design_material, 0, len(g.rt.st.materials.rows) - 1)
		return g.rt.st.materials.rows[mi].name
	case .Feature:
		if g.design_feature <= 0 { return "none" }
		for &f in g.rt.st.features {
			if f.id == g.design_feature {
				if len(f.name) > 0 { return fmt.tprintf("#%d %s", f.id, f.name) }
				return fmt.tprintf("#%d %s", f.id, f.feattype)
			}
		}
		return "none"
	case .Unit:
		if len(g.rt.st.units_def.rows) == 0 { return "none" }
		ui := clamp(g.design_unit, 0, len(g.rt.st.units_def.rows) - 1)
		return g.rt.st.units_def.rows[ui].name
	case .Radius: return fmt.tprintf("%d", g.design_radius)
	case .Value: return fmt.tprintf("%d", g.design_value)
	case .Value2: return fmt.tprintf("%d", g.design_value2)
	case .Value3: return fmt.tprintf("%d", g.design_value3)
	}
	return ""
}

app_design_cycle_tool :: proc(app: ^UI_App, delta: int) {
	g := &app.game
	n := int(max(Design_Tool)) + 1
	idx := (int(g.design_tool) + delta) % n
	if idx < 0 { idx += n }
	g.design_tool = Design_Tool(idx)
	g.design_place = g.design_tool == .PlaceUnit
	app.dirty = true
}

app_design_adjust_param :: proc(app: ^UI_App, param: Design_Param, delta: int) {
	g := &app.game
	if delta == 0 { return }
	switch param {
	case .Tool:
		app_design_cycle_tool(app, delta)
	case .Terrain:
		n := len(g.rt.st.terrain.rows)
		if n > 0 {
			g.design_terrain = ((g.design_terrain + delta) % n + n) % n
		}
	case .Direction:
		n := int(engine.NUMDIRS)
		if g.design_tool == .Winds { n = 8 }
		g.design_dir = ((g.design_dir + delta) % n + n) % n
	case .Side:
		ids := make([dynamic]i32)
		defer delete(ids)
		if g.design_tool != .PlaceUnit { append(&ids, 0) }
		for &s in g.rt.st.sides {
			if s.id > 0 { append(&ids, s.id) }
		}
		if len(ids) == 0 { return }
		cur := 0
		for id, i in ids { if id == g.design_side { cur = i; break } }
		cur = ((cur + delta) % len(ids) + len(ids)) % len(ids)
		g.design_side = ids[cur]
	case .Material:
		n := len(g.rt.st.materials.rows)
		if n > 0 {
			g.design_material = ((g.design_material + delta) % n + n) % n
		}
	case .Feature:
		fids := make([dynamic]i32)
		defer delete(fids)
		append(&fids, 0)
		for &f in g.rt.st.features { append(&fids, f.id) }
		cur := 0
		for id, i in fids { if id == g.design_feature { cur = i; break } }
		cur = ((cur + delta) % len(fids) + len(fids)) % len(fids)
		g.design_feature = fids[cur]
	case .Unit:
		n := len(g.rt.st.units_def.rows)
		if n > 0 {
			g.design_unit = ((g.design_unit + delta) % n + n) % n
		}
	case .Radius:
		g.design_radius = clamp(g.design_radius + delta, 0, 8)
	case .Value:
		g.design_value = clamp(g.design_value + delta, -32768, 32767)
	case .Value2:
		g.design_value2 = clamp(g.design_value2 + delta, -32768, 32767)
	case .Value3:
		g.design_value3 = clamp(g.design_value3 + delta, -32768, 32767)
	}
	app.dirty = true
}

app_design_apply_cell :: proc(app: ^UI_App, tx, ty: i32) {
	g := &app.game
	if !g.has_rt { return }
	x := tx; y := ty
	if g.design_place || g.design_tool == .PlaceUnit {
		if len(g.rt.st.units_def.rows) == 0 { app_set_status(app, "No unit types available"); return }
		ti := clamp(g.design_unit, 0, len(g.rt.st.units_def.rows) - 1)
		side_id := g.design_side
		if side_id <= 0 { side_id = g.viewer_side }
		ut_name := g.rt.st.units_def.rows[ti].name
		app_design_snapshot(app)
		uid, derr := engine.design_create_unit(&g.rt.st, ut_name, side_id, x, y)
		if derr != "" { app_set_status(app, derr) }
		else {
			g.selected_unit = uid
			app_set_status(app, fmt.tprintf("Placed unit %s #%d at %d,%d", ut_name, uid, tx, ty))
		}
		_ = app_game_refresh(app)
		app.dirty = true
		return
	}
	if g.design_tool == .TeleportUnit {
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit to teleport"); return }
		app_design_snapshot(app)
		derr := engine.design_teleport_unit(&g.rt.st, g.selected_unit, x, y)
		if derr != "" { app_set_status(app, derr) }
		else { app_set_status(app, fmt.tprintf("Teleported unit #%d to %d,%d", g.selected_unit, tx, ty)) }
		_ = app_game_refresh(app)
		app.dirty = true
		return
	}
	app_design_snapshot(app)
	derr := ""
	label := ""
	switch g.design_tool {
	case .Terrain:
		if len(g.rt.st.terrain.rows) == 0 { app_set_status(app, "No terrain types available"); return }
		ti := clamp(g.design_terrain, 0, len(g.rt.st.terrain.rows) - 1)
		derr = engine.design_paint_cell(&g.rt.st, x, y, i32(g.design_radius), ti)
		label = fmt.tprintf("Painted %s at %d,%d", g.rt.st.terrain.rows[ti].name, tx, ty)
	case .BorderAdd, .BorderRemove:
		ti := clamp(g.design_terrain, 0, max(0, len(g.rt.st.terrain.rows) - 1))
		mode: i32 = 1 if g.design_tool == .BorderAdd else 0
		derr = engine.design_paint_border(&g.rt.st, x, y, i32(g.design_dir), ti, mode)
		label = fmt.tprintf("Updated border at %d,%d", tx, ty)
	case .ConnectionAdd, .ConnectionRemove:
		ti := clamp(g.design_terrain, 0, max(0, len(g.rt.st.terrain.rows) - 1))
		mode: i32 = 1 if g.design_tool == .ConnectionAdd else 0
		derr = engine.design_paint_connection(&g.rt.st, x, y, i32(g.design_dir), ti, mode)
		label = fmt.tprintf("Updated connection at %d,%d", tx, ty)
	case .Coating:
		ti := clamp(g.design_terrain, 0, max(0, len(g.rt.st.terrain.rows) - 1))
		depth := i32(clamp(g.design_value, 0, 100))
		derr = engine.design_paint_coating(&g.rt.st, x, y, i32(g.design_radius), ti, depth)
		label = fmt.tprintf("Painted coating %s at %d,%d", g.rt.st.terrain.rows[ti].name, tx, ty)
	case .People:
		side_id := g.design_side
		allow_nobody := side_id <= 0
		if allow_nobody { side_id = -1 }
		derr = engine.design_paint_people(&g.rt.st, x, y, i32(g.design_radius), side_id, allow_nobody)
		label = fmt.tprintf("Updated people at %d,%d", tx, ty)
	case .Control:
		side_id := g.design_side
		allow_nobody := side_id <= 0
		if allow_nobody { side_id = -1 }
		derr = engine.design_paint_control(&g.rt.st, x, y, i32(g.design_radius), side_id, allow_nobody)
		label = fmt.tprintf("Updated control at %d,%d", tx, ty)
	case .Feature:
		derr = engine.design_paint_feature(&g.rt.st, x, y, i32(g.design_radius), i32(g.design_feature))
		label = fmt.tprintf("Painted feature at %d,%d", tx, ty)
	case .ElevationSet, .ElevationAdd:
		code := i32(0) if g.design_tool == .ElevationSet else i32(1)
		derr = engine.design_paint_elevation(&g.rt.st, x, y, i32(g.design_radius), code,
			i32(g.design_value), 0)
		label = fmt.tprintf("Updated elevation at %d,%d", tx, ty)
	case .Temperature:
		derr = engine.design_paint_temperature(&g.rt.st, x, y, i32(g.design_radius), i32(g.design_value))
		label = fmt.tprintf("Updated temperature at %d,%d", tx, ty)
	case .Material:
		if len(g.rt.st.materials.rows) == 0 { app_set_status(app, "No materials available"); return }
		mi := clamp(g.design_material, 0, len(g.rt.st.materials.rows) - 1)
		derr = engine.design_paint_material(&g.rt.st, x, y, i32(g.design_radius), mi,
			i64(clamp(g.design_value, 0, 1000000)))
		label = fmt.tprintf("Updated material %s at %d,%d", g.rt.st.materials.rows[mi].name, tx, ty)
	case .Clouds:
		derr = engine.design_paint_clouds(&g.rt.st, x, y, i32(g.design_radius),
			i32(g.design_value), i32(g.design_value2), i32(g.design_value3))
		label = fmt.tprintf("Updated clouds at %d,%d", tx, ty)
	case .Winds:
		derr = engine.design_paint_winds(&g.rt.st, x, y, i32(g.design_radius),
			i32(g.design_dir % 8), i32(g.design_value))
		label = fmt.tprintf("Updated winds at %d,%d", tx, ty)
	case .View:
		side_id := g.design_side
		if side_id <= 0 { side_id = g.viewer_side }
		derr = engine.design_paint_view(&g.rt.st, side_id, x, y, i32(g.design_radius),
			i32(g.design_value), 1)
		label = fmt.tprintf("Updated side view at %d,%d", tx, ty)
	case .PlaceUnit, .TeleportUnit:
		// Handled above.
	}
	if derr != "" { app_set_status(app, derr) }
	else { app_set_status(app, label) }
	_ = app_game_refresh(app)
	app.dirty = true
}

app_design_apply_alt_cell :: proc(app: ^UI_App, tx, ty: i32) {
	g := &app.game
	if !g.has_rt { return }
	x := tx; y := ty
	radius := i32(g.design_radius)
	ti := clamp(g.design_terrain, 0, max(0, len(g.rt.st.terrain.rows) - 1))
	app_design_snapshot(app)
	derr := ""
	label := ""
	switch g.design_tool {
	case .Terrain:
		if len(g.rt.st.terrain.rows) > 0 {
			derr = engine.design_paint_cell(&g.rt.st, x, y, radius, 0)
			label = fmt.tprintf("Erased terrain at %d,%d", tx, ty)
		}
	case .BorderAdd, .BorderRemove:
		mode: i32 = 0 if g.design_tool == .BorderAdd else 1
		derr = engine.design_paint_border(&g.rt.st, x, y, i32(g.design_dir), ti, mode)
		label = fmt.tprintf("Inverted border edit at %d,%d", tx, ty)
	case .ConnectionAdd, .ConnectionRemove:
		mode: i32 = 0 if g.design_tool == .ConnectionAdd else 1
		derr = engine.design_paint_connection(&g.rt.st, x, y, i32(g.design_dir), ti, mode)
		label = fmt.tprintf("Inverted connection edit at %d,%d", tx, ty)
	case .Coating:
		derr = engine.design_paint_coating(&g.rt.st, x, y, radius, ti, 0)
		label = fmt.tprintf("Erased coating at %d,%d", tx, ty)
	case .People:
		derr = engine.design_paint_people(&g.rt.st, x, y, radius, -1, true)
		label = fmt.tprintf("Erased people at %d,%d", tx, ty)
	case .Control:
		derr = engine.design_paint_control(&g.rt.st, x, y, radius, -1, true)
		label = fmt.tprintf("Erased control at %d,%d", tx, ty)
	case .Feature:
		derr = engine.design_paint_feature(&g.rt.st, x, y, radius, 0)
		label = fmt.tprintf("Erased feature at %d,%d", tx, ty)
	case .ElevationSet, .ElevationAdd:
		derr = engine.design_paint_elevation(&g.rt.st, x, y, radius, 0, 0, 0)
		label = fmt.tprintf("Cleared elevation at %d,%d", tx, ty)
	case .Temperature:
		derr = engine.design_paint_temperature(&g.rt.st, x, y, radius, 0)
		label = fmt.tprintf("Cleared temperature at %d,%d", tx, ty)
	case .Material:
		if len(g.rt.st.materials.rows) > 0 {
			mi := clamp(g.design_material, 0, len(g.rt.st.materials.rows) - 1)
			derr = engine.design_paint_material(&g.rt.st, x, y, radius, mi, 0)
			label = fmt.tprintf("Cleared material at %d,%d", tx, ty)
		}
	case .Clouds:
		derr = engine.design_paint_clouds(&g.rt.st, x, y, radius, 0, 0, 0)
		label = fmt.tprintf("Cleared clouds at %d,%d", tx, ty)
	case .Winds:
		derr = engine.design_paint_winds(&g.rt.st, x, y, radius, 0, 0)
		label = fmt.tprintf("Cleared winds at %d,%d", tx, ty)
	case .View:
		side_id := g.design_side
		if side_id <= 0 { side_id = g.viewer_side }
		derr = engine.design_paint_view(&g.rt.st, side_id, x, y, radius, 0, 1)
		label = fmt.tprintf("Cleared side view at %d,%d", tx, ty)
	case .PlaceUnit, .TeleportUnit:
		app_design_apply_cell(app, tx, ty)
		return
	}
	if derr != "" { app_set_status(app, derr) }
	else if len(label) > 0 { app_set_status(app, label) }
	_ = app_game_refresh(app)
	app.dirty = true
}

app_open_confirm :: proc(app: ^UI_App, title, message, cmd: string, text: string = "") {
	app_open_dialog(app, .Confirm, title, message, "", cmd)
	if len(text) > 0 { app.confirm_text = strings.clone(text) }
}

app_design_action :: proc(app: ^UI_App, action: Design_Action) {
	g := &app.game
	if !g.has_rt { return }
	switch action {
	case .Undo:
		app_design_undo(app)
	case .WorldSize:
		app_open_dialog(app, .SidePrompt, "World Size",
			"Enter width height circumference; Enter asks for confirmation.", "", "design-world")
	case .ExportMap:
		app_open_dialog(app, .SidePrompt, "Export Map",
			"Enter export path under save root; Enter exports.", "", "design-export-map")
	case .ImportMap:
		app_open_dialog(app, .SidePrompt, "Import Map",
			"Enter map file path under save root; Enter asks for confirmation.", "", "design-import-map")
	case .CreateFeature:
		app_open_dialog(app, .SidePrompt, "Create Feature",
			"Enter feature-type feature-name; Enter creates.", "", "design-create-feature")
	case .DeleteFeature:
		if g.design_feature <= 0 {
			app_set_status(app, "Select a feature parameter first")
		} else {
			app_open_confirm(app, "Delete Feature",
				fmt.tprintf("Delete feature #%d? Enter confirms, Esc cancels.", g.design_feature),
				fmt.tprintf("design-delete-feature %d", g.design_feature))
		}
	case .RenameFeature:
		if g.design_feature <= 0 {
			app_set_status(app, "Select a feature parameter first")
		} else {
			app_open_dialog(app, .SidePrompt, "Rename Feature",
				"Enter new feature name; Enter commits.", "", "design-rename-feature")
		}
	case .UnitSide:
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
		side_id := g.design_side
		if side_id <= 0 { side_id = g.viewer_side }
		app_design_snapshot(app)
		derr := engine.design_change_unit_side(&g.rt.st, g.selected_unit, side_id)
		if derr != "" { app_set_status(app, derr) }
		else { app_set_status(app, fmt.tprintf("Unit #%d changed to side %d", g.selected_unit, side_id)) }
		_ = app_game_refresh(app)
		app.dirty = true
	case .UnitHP:
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
		app_design_snapshot(app)
		derr := engine.design_set_unit_hp(&g.rt.st, g.selected_unit, i32(clamp(g.design_value, 0, 100000)))
		if derr != "" { app_set_status(app, derr) }
		else { app_set_status(app, fmt.tprintf("Unit #%d HP set to %d", g.selected_unit, g.design_value)) }
		_ = app_game_refresh(app)
		app.dirty = true
	case .UnitRemove:
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
		app_open_confirm(app, "Remove Unit",
			fmt.tprintf("Remove selected unit #%d? Enter confirms, Esc cancels.", g.selected_unit),
			fmt.tprintf("design-remove-unit %d", g.selected_unit))
	case .UnitRename:
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
		app_open_dialog(app, .SidePrompt, "Rename Unit",
			"Enter new unit name; Enter commits.", "", "design-rename-unit")
	case .UnitResupply:
		if g.selected_unit <= 0 { app_set_status(app, "Select a unit first"); return }
		app_design_snapshot(app)
		amt := i32(clamp(g.design_value, 0, 10000))
		target_id, results, derr := engine.design_give_supplies(&g.rt.st, g.selected_unit, amt)
		if len(results) > 0 { delete(results) }
		if derr != "" { app_set_status(app, derr) }
		else if target_id > 0 { app_set_status(app, fmt.tprintf("Supplies given toward unit #%d", target_id)) }
		else { app_set_status(app, "No supply target found") }
		_ = app_game_refresh(app)
		app.dirty = true
	case .Teleport:
		g.design_tool = .TeleportUnit
		g.design_place = false
		app_set_status(app, "Teleport tool active; close palette and click destination cell")
		app.dirty = true
	}
}

app_confirm_execute :: proc(app: ^UI_App, cmd: string, text: string) {
	g := &app.game
	if !g.has_rt { return }
	if cmd == "save-overwrite" {
		_ = app_save_game_file(app, text)
		return
	}
	if strings.has_prefix(cmd, "design-resize ") {
		fields := strings.fields(cmd)
		defer delete(fields)
		if len(fields) < 4 { app_set_status(app, "Invalid resize confirmation"); return }
		w, wok := strconv.parse_int(fields[1])
		h, hok := strconv.parse_int(fields[2])
		c, cok := strconv.parse_int(fields[3])
		if !wok || !hok || !cok { app_set_status(app, "Invalid resize values"); return }
		app_design_snapshot(app)
		derr := engine.design_resize_world(&g.rt.st, i32(w), i32(h), i32(c))
		if derr != "" { app_set_status(app, derr) }
		else { app_set_status(app, fmt.tprintf("World resized to %dx%d circumference %d", w, h, c)) }
		_ = app_game_refresh(app)
		app.dirty = true
	} else if cmd == "design-import" {
		app_design_snapshot(app)
		derr := engine.design_map_import_file(&g.rt.st, text, app.save_root)
		if derr != "" { app_set_status(app, derr) }
		else { app_set_status(app, fmt.tprintf("Imported map %s", text)) }
		_ = app_game_refresh(app)
		app.dirty = true
	} else if strings.has_prefix(cmd, "design-delete-feature ") {
		fields := strings.fields(cmd)
		defer delete(fields)
		if len(fields) < 2 { app_set_status(app, "Invalid feature confirmation"); return }
		fid, ok := strconv.parse_int(fields[1])
		if !ok { app_set_status(app, "Invalid feature id"); return }
		app_design_snapshot(app)
		derr := engine.design_delete_feature(&g.rt.st, i32(fid))
		if derr != "" { app_set_status(app, derr) }
		else {
			if g.design_feature == i32(fid) { g.design_feature = 0 }
			app_set_status(app, fmt.tprintf("Deleted feature #%d", fid))
		}
		_ = app_game_refresh(app)
		app.dirty = true
	} else if strings.has_prefix(cmd, "design-remove-unit ") {
		fields := strings.fields(cmd)
		defer delete(fields)
		if len(fields) < 2 { app_set_status(app, "Invalid unit confirmation"); return }
		uid, ok := strconv.parse_int(fields[1])
		if !ok { app_set_status(app, "Invalid unit id"); return }
		app_design_snapshot(app)
		derr := engine.design_remove_unit(&g.rt.st, i32(uid))
		if derr != "" { app_set_status(app, derr) }
		else {
			if g.selected_unit == i32(uid) { g.selected_unit = -1 }
			app_set_status(app, fmt.tprintf("Removed unit #%d", uid))
		}
		_ = app_game_refresh(app)
		app.dirty = true
	}
}

app_top_hot_at :: proc(app: ^UI_App, x, y: int) -> (Hot_Region, bool) {
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if rect_contains(h.rect, x, y) { return h, true }
	}
	return {}, false
}

app_map_hovered :: proc(app: ^UI_App) -> bool {
	if app.screen != .Game || app.dialog != .None || app.menu_open >= 0 { return false }
	h, ok := app_top_hot_at(app, app.hover_x, app.hover_y)
	return ok && h.kind == .GameMap
}

app_offer_available_kind :: proc(app: ^UI_App, kind: i32) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	if !g.offers_valid { app_refresh_offers(app) }
	for &o in g.action_offers {
		if o.kind == kind { return o.available }
	}
	return false
}

app_order_available_for_selection :: proc(app: ^UI_App, name: string) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	if app.net.connected { return true }
	choices := engine.runtime_ui_order_choices(&g.rt, g.viewer_side, g.selected_unit)
	defer delete(choices)
	for c in choices {
		if c.name == name { return c.available }
	}
	return false
}

app_game_control_enabled :: proc(app: ^UI_App, action: Game_Control_Action) -> bool {
	g := &app.game
	if !g.has_rt { return false }
	switch action {
	case .ModeToggle, .ZoomIn, .ZoomOut, .Iso, .Grid, .Recenter:
		return true
	case .Build:
		return app_offer_available_kind(app, i32(engine.Action_Index.Produce))
	case .Research:
		return true
	case .Return: return app_order_available_for_selection(app, "return")
	case .Sleep: return app_order_available_for_selection(app, "sleep")
	case .Wake: return app_order_available_for_selection(app, "wake")
	case .Reserve: return app_order_available_for_selection(app, "reserve")
	case .Delay: return app_order_available_for_selection(app, "delay")
	case .AttackMode:
		return g.selected_unit > 0
	}
	return false
}

app_game_control_click :: proc(app: ^UI_App, action: Game_Control_Action, enabled: bool) {
	g := &app.game
	if !g.has_rt { return }
	if !enabled {
		#partial switch action {
		case .Build: app_set_status(app, "Build unavailable: select a unit that can produce")
		case .Return, .Sleep, .Wake, .Reserve, .Delay:
			app_set_status(app, "Order unavailable for the selected unit")
		case .AttackMode: app_set_status(app, "Select a unit first")
		case: app_set_status(app, "Control unavailable")
		}
		return
	}
	switch action {
	case .ModeToggle: app_toggle_move_mode(app)
	case .ZoomIn: _ = app_handle_menu_action(app, .ZoomIn)
	case .ZoomOut: _ = app_handle_menu_action(app, .ZoomOut)
	case .Iso: _ = app_handle_menu_action(app, .Isometric)
	case .Grid: _ = app_handle_menu_action(app, .Grid)
	case .Recenter: _ = app_handle_menu_action(app, .Recenter)
	case .Build: _ = app_handle_menu_action(app, .Produce)
	case .Research: _ = app_handle_menu_action(app, .Research)
	case .Return: _ = app_handle_menu_action(app, .Return)
	case .Sleep: _ = app_handle_menu_action(app, .Sleep)
	case .Wake: _ = app_handle_menu_action(app, .Wake)
	case .Reserve: _ = app_handle_menu_action(app, .Reserve)
	case .Delay: _ = app_handle_menu_action(app, .Delay)
	case .AttackMode: _ = app_handle_menu_action(app, .AttackMode)
	}
	app.dirty = true
}


app_dyn_order_name :: proc(ord: Game_Dyn_Order) -> string {
	switch ord {
	case .Return: return "return"
	case .Wake: return "wake"
	case .Sleep: return "sleep"
	case .Reserve: return "reserve"
	case .Idle: return "idle"
	case .Delay: return "delay"
	case .Auto: return "auto"
	case .ClearPlan: return "clear-plan"
	case .Embark: return "embark"
	case .Disembark: return "disembark"
	case .Replan: return "replan"
	}
	return ""
}

app_dyn_order_action :: proc(app: ^UI_App, ord: Game_Dyn_Order) {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return }
	name := app_dyn_order_name(ord)
	if len(name) == 0 { return }
	if app.net.connected && app.net.started {
		_ = app_net_command(app, fmt.tprintf("(%d %d %s)", app.net.assigned_side, g.selected_unit, name))
		return
	}
	res := engine.runtime_ui_execute_unit_order(&g.rt, g.viewer_side, g.selected_unit, name)
	app_finish_engine_result(app, &res, fmt.tprintf("ok %s", name))
}

app_start_offer_and_choose_value :: proc(app: ^UI_App, kind: i32, value: i32) -> bool {
	if !app_start_offer_action(app, kind) { return false }
	if app.pending_active && app.pending_kind == kind &&
		app.pending_slot == 0 && len(app.pending_argtypes) > 0 && app.pending_argtypes[0] == 'u' {
		_ = app_choose_arg_value(app, value)
	}
	return true
}

app_unit_type_click :: proc(app: ^UI_App, utype: i32) {
	g := &app.game
	if !g.has_rt { return }
	g.selected_unit_type = utype
	if app.pending_active && app.pending_kind > 0 &&
		app.pending_slot >= 0 && app.pending_slot < len(app.pending_argtypes) &&
		app.pending_argtypes[app.pending_slot] == 'u' {
		if app_choose_arg_value(app, utype) { return }
	}
	if g.selected_unit > 0 {
		kinds := [4]engine.Action_Index{.Change_Type, .Develop, .Create_At, .Create_In}
		for kind in kinds {
			if !app_offer_available_kind(app, i32(kind)) { continue }
			base := engine.Action_State{kind = i32(kind)}
			engine.runtime_ui_init_action_defaults(&g.rt, g.viewer_side, g.selected_unit, &base)
			choices := engine.runtime_ui_action_arg_choices(&g.rt, g.viewer_side,
				g.selected_unit, i32(kind), 0, base)
			legal := false
			for c in choices {
				if c.value == utype && c.legal { legal = true; break }
			}
			delete(choices)
			if !legal { continue }
			if app_start_offer_action(app, i32(kind)) && app.pending_active && app.pending_kind == i32(kind) {
				_ = app_choose_arg_value(app, utype)
			}
			app.dirty = true
			return
		}
	}
	name := fmt.tprintf("#%d", utype)
	if int(utype) >= 0 && int(utype) < len(g.rt.st.units_def.rows) {
		name = g.rt.st.units_def.rows[utype].name
	}
	app_set_status(app, fmt.tprintf("Selected unit type: %s", name))
	app.dirty = true
}

app_dyn_action_click :: proc(app: ^UI_App, dyn: Game_Dyn_Action, b, c: int) {
	g := &app.game
	if !g.has_rt { return }
	switch dyn {
	case .Order:
		app_dyn_order_action(app, Game_Dyn_Order(b))
	case .ResearchTopic:
		res := engine.runtime_ui_set_research_topic(&g.rt, g.viewer_side, i32(b))
		app_finish_engine_result(app, &res, "Research topic updated")
	case .AutoResearch:
		res := engine.runtime_ui_toggle_auto_research(&g.rt, g.viewer_side)
		app_finish_engine_result(app, &res, "Auto research toggled")
	case .ArgAction:
		_ = app_start_offer_and_choose_value(app, i32(c), i32(b))
	}
	app.dirty = true
}

app_minimap_click :: proc(app: ^UI_App, px, py: int, mm: Rect) {
	tx, ty, ok := game_minimap_cell_at(app, mm, px, py)
	if !ok { return }
	g := &app.game
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	app_map_center_on(app, lr, f32(tx), f32(ty))
	app_map_clamp(app, lr)
	app_set_status(app, fmt.tprintf("Centered map on %d,%d", tx, ty))
	app.dirty = true
}

app_game_autoscroll :: proc(app: ^UI_App) {
	g := &app.game
	if !g.has_rt || !g.proj_valid || !app_map_hovered(app) { return }
	if app.mouse_down || app.drag_pan { return }
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	if !rect_contains(lr, app.hover_x, app.hover_y) { return }
	edge :: 14
	step :: 10
	dx: int = 0
	dy: int = 0
	if app.hover_x - lr.x < edge { dx = -step } else if lr.x + lr.w - app.hover_x < edge { dx = step }
	if app.hover_y - lr.y < edge { dy = step } else if lr.y + lr.h - app.hover_y < edge { dy = -step }
	if dx != 0 || dy != 0 {
		map_view_pan(&g.mapview, dx, dy)
		app_map_clamp(app, lr)
		app.dirty = true
	}
}

ui_app_cursor_kind :: proc(app: ^UI_App) -> UI_Cursor_Kind {
	if app.dialog != .None {
		if app.text_focus == .DialogInput { return .Text }
		return .Default
	}
	if app.text_focus != .None { return .Text }
	if app.drag_pan { return .Move }
	h, ok := app_top_hot_at(app, app.hover_x, app.hover_y)
	if !ok { return .Default }
	if h.kind == .GameMap {
		g := &app.game
		if g.has_rt && g.proj_valid && g.selected_unit > 0 {
			lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
			tx, ty, cell_ok := app_map_tile_at(app, lr, app.hover_x, app.hover_y)
			if cell_ok {
				for &e in g.proj.unit_views {
					if e.x == tx && e.y == ty && e.siden != g.viewer_side {
						return .Attack
					}
				}
			}
			if g.input_mode == .Move { return .Move }
		}
		return .Default
	}
	if h.kind != .None { return .Hand }
	return .Default
}

app_unit_is_own :: proc(app: ^UI_App, uid: i32) -> bool {
	if uid <= 0 { return false }
	if app.net.connected {
		if app.net.assigned_side <= 0 { return false }
		q := app_projection_query_unit(app, uid)
		return q.found && q.side_id == app.net.assigned_side
	}
	g := &app.game
	if !g.has_rt { return false }
	q := engine.runtime_query_unit_for_side(&g.rt, g.viewer_side, uid)
	return q.found && q.side_id == g.viewer_side
}

app_select_own_from_stack :: proc(app: ^UI_App, stack: []i32) -> bool {
	g := &app.game
	own := make([dynamic]i32)
	defer delete(own)
	for uid in stack {
		if app_unit_is_own(app, uid) { append(&own, uid) }
	}
	if len(own) == 0 { return false }
	// Put the engine's authoritative next ready actor first so an occupant
	// sharing a cell with its transport is directly selectable, while repeated
	// clicks still cycle deterministically through the rest of the stack.
	next_uid := engine.runtime_ui_next_own_unit(&g.rt, g.viewer_side)
	if len(own) > 1 && next_uid > 0 {
		for id, i in own {
			if id == next_uid {
				if i > 0 {
					// Swap to front without disturbing relative order of others.
					tmp := own[0]
					own[0] = own[i]
					own[i] = tmp
				}
				break
			}
		}
	}
	chosen := own[0]
	if len(own) > 1 {
		for id, i in own {
			if id == g.selected_unit {
				chosen = own[(i + 1) % len(own)]
				break
			}
		}
	}
	return app_select_unit(app, chosen)
}

app_clicked_cell_has_own :: proc(app: ^UI_App, stack: []i32) -> bool {
	for uid in stack {
		if app_unit_is_own(app, uid) { return true }
	}
	return false
}

// Resolve a map click against engine-offered target actions before falling
// back to a normal move. Attack/capture use visible enemy unit targets; right-
// clicking an own transport tries Enter before Move.
app_try_clicked_unit_targets :: proc(app: ^UI_App, tx, ty: i32, stack: []i32) -> bool {
	g := &app.game
	if !g.has_rt || g.selected_unit <= 0 { return false }
	side := g.viewer_side
	kinds := [2]engine.Action_Index{.Attack, .Capture}
	for kind in kinds {
		for uid in stack {
			if app_unit_is_own(app, uid) { continue }
			target, found := engine.runtime_ui_resolve_target(&g.rt, side,
				g.selected_unit, i32(kind), tx, ty, uid)
			if !found { continue }
			res := engine.runtime_ui_execute_target_action(&g.rt, side,
				g.selected_unit, i32(kind), target.unit_id, target.x, target.y)
			if len(res.display_line) > 0 {
				app_set_status(app, res.display_line)
			} else {
				name := "action"
				if int(kind) < len(gdl.ACTION_DEFS) { name = gdl.ACTION_DEFS[int(kind)].name }
				app_set_status(app, fmt.tprintf("%s %s", res.status == .Accepted ? "ok" : "reject", name))
			}
			engine.net_command_result_destroy(&res)
			app_cancel_targeting(app)
			_ = app_game_refresh(app)
			app_check_game_over(app)
			app.dirty = true
			return true
		}
	}
	sq := app_selected_query(app)
	for uid in stack {
		if uid == g.selected_unit || !app_unit_is_own(app, uid) { continue }
		// Clicking the transport that already carries the selected unit is a
		// stack selection click, not a redundant Enter order into the same hull.
		if sq.transport_uid == uid { continue }
		target, found := engine.runtime_ui_resolve_target(&g.rt, side,
			g.selected_unit, i32(engine.Action_Index.Enter), tx, ty, uid)
		if !found { continue }
		res := engine.runtime_ui_execute_target_action(&g.rt, side,
			g.selected_unit, i32(engine.Action_Index.Enter), target.unit_id, target.x, target.y)
		if len(res.display_line) > 0 {
			app_set_status(app, res.display_line)
		} else {
			app_set_status(app, fmt.tprintf("%s enter", res.status == .Accepted ? "ok" : "reject"))
		}
		engine.net_command_result_destroy(&res)
		app_cancel_targeting(app)
		_ = app_game_refresh(app)
		app_check_game_over(app)
		app.dirty = true
		return true
	}
	return false
}

app_click_move_selected :: proc(app: ^UI_App, tx, ty: i32) {
	g := &app.game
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
}

app_click_cell_report :: proc(app: ^UI_App, tx, ty: i32) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	info := engine.runtime_ui_cell_info(&g.rt, &g.proj, tx, ty)
	if info.in_area {
		app_set_status(app, fmt.tprintf("Cell %d,%d: %s", tx, ty, info.terrain_name))
	} else {
		app_set_status(app, fmt.tprintf("Cell %d,%d is outside the area", tx, ty))
	}
	app.dirty = true
}

app_game_map_click :: proc(app: ^UI_App, px, py: int, button: u8 = 1) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	if engine.runtime_turn_loop_active(&g.rt) {
		app_set_status(app, "Turn resolving...")
		return
	}
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	tx, ty, ok := app_map_tile_at(app, lr, px, py)
	if !ok { return }
	g.last_x = tx; g.last_y = ty
	if app.net.connected && app.net.started {
		_ = app_net_game_click(app, tx, ty, button)
		return
	}
	if app.pending_active && app.pending_cell_slot >= 0 {
		info := engine.runtime_ui_cell_info(&g.rt, &g.proj, tx, ty)
		if !info.in_area {
			app_set_status(app, fmt.tprintf("%d,%d is outside the area", tx, ty))
			return
		}
		slot := app.pending_cell_slot
		if app.pending_kind == -4 || app.pending_kind == -6 {
			app.pending_task_args[slot] = tx
		} else {
			app.pending_action.args[slot] = tx
		}
		if slot + 1 < len(app.pending_argtypes) && app.pending_argtypes[slot + 1] == 'y' {
			if app.pending_kind == -4 || app.pending_kind == -6 {
				app.pending_task_args[slot + 1] = ty
			} else {
				app.pending_action.args[slot + 1] = ty
			}
			app.pending_slot = slot + 2
		} else {
			app.pending_slot = slot + 1
		}
		app.pending_cell_slot = -1
		app_advance_pending_arg(app)
		app.dirty = true
		return
	}
	// Design mode applies the selected M14 authoring tool/parameters. Right-click
	// invokes the inverse/erase variant for drag painting parity.
	if g.design_mode {
		if button == 3 { app_design_apply_alt_cell(app, tx, ty) }
		else { app_design_apply_cell(app, tx, ty) }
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
	has_own := app_clicked_cell_has_own(app, stack)
	// With a selected own unit, clicking a visible transport/other own unit that
	// has a legal engine Enter target prefers that structured action over merely
	// selecting the clicked stack (classic transport mouse behavior).
	if button != 3 && has_own && g.selected_unit > 0 {
		for uid in stack {
			if uid == g.selected_unit || !app_unit_is_own(app, uid) { continue }
			if app_try_clicked_unit_targets(app, tx, ty, stack) { return }
			break
		}
	}
	// Clicking your own unit (including repeated clicks on a stack) selects or
	// cycles it. Survey-mode right-click on an own cell still acts as a target.
	if button != 3 && has_own {
		if app_select_own_from_stack(app, stack) { return }
	}
	if g.input_mode == .Survey && button == 1 && !has_own {
		if g.selected_unit > 0 { app_cancel_targeting(app) }
		g.selected_unit = -1
		app_click_cell_report(app, tx, ty)
		return
	}
	if g.selected_unit > 0 && (g.input_mode == .Move || button == 3) {
		if app_try_clicked_unit_targets(app, tx, ty, stack) { return }
		app_click_move_selected(app, tx, ty)
		return
	}
	if button == 3 && has_own {
		if app_select_own_from_stack(app, stack) { return }
	}
	if len(stack) > 0 && g.selected_unit <= 0 {
		app_click_cell_report(app, tx, ty)
		return
	}
	app_click_cell_report(app, tx, ty)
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
	// Generic mouseover description/tooltip for dialogs, menus and setup. The
	// game scene draws its own cell/control tooltip above.
	show_generic_tip := app.screen == .Setup || app.dialog != .None || app.menu_open >= 0
	if show_generic_tip {
		tip := ""
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if !rect_contains(h.rect, app.hover_x, app.hover_y) { continue }
			if h.kind == .DialogPanel || h.kind == .None || len(h.label) == 0 { continue }
			tip = h.label
			if h.kind == .MenuItem && h.b == 0 { tip = fmt.tprintf("%s (disabled)", h.label) }
			break
		}
		if len(tip) > 0 {
			tw := min(c.fb.width - 8, max(80, text_width(tip, 1.0) + 16))
			tx := clamp(app.hover_x + 12, 2, max(2, c.fb.width - tw - 2))
			ty := clamp(app.hover_y + 18, 2, max(2, c.fb.height - 20))
			tr := Rect{x = tx, y = ty, w = tw, h = 18}
			theme_panel(&c, tr, Theme_Color{20, 30, 46, 240})
			theme_text_clipped(&c, tr, tr.x + 6, tr.y + 5, tip, T_TEXT, 1.0)
		}
	}
	app.render_frames += 1
	app.dirty = false
}

app_dialog_draw :: proc(app: ^UI_App, c: ^Canvas) {
	// Modal dialogs dim the scene; the design palette is non-modal and docked
	// at the right edge so the map remains clickable for drag painting.
	w := min(560, c.fb.width - 40)
	h_plan := 0
	if app.dialog == .Plan { h_plan = 30 + 30 * len(gdl.PLAN_DEFS) + 72 }
	h := 190 if h_plan == 0 else h_plan
	if app.dialog == .Scores || app.dialog == .Research || app.dialog == .ResearchReport { h = 260 }
	if app.dialog == .ActionArgs { h = min(c.fb.height - 20, 360) }
	if app.dialog == .Open || app.dialog == .SaveAs { h = min(c.fb.height - 20, 320) }
	if app.dialog == .Preferences { h = min(c.fb.height - 20, 420) }
	if app.dialog == .SideControls || app.dialog == .Agreements || app.dialog == .StandingOrders {
		h = min(c.fb.height - 20, 360)
	}
	if app.dialog == .Design { h = min(c.fb.height - 20, 500) }
	if app.dialog == .Help { h = min(c.fb.height - 20, 290) }
	if app.dialog == .Log {
		w = min(760, c.fb.width - 40)
		h = min(c.fb.height - 20, 520)
	}
	if app.dialog == .Confirm { h = 200 }
	if app.dialog == .NetLobby { h = min(c.fb.height - 20, 420) }
	x := (c.fb.width - w) / 2
	y := (c.fb.height - h) / 2
	if app.dialog == .Design {
		w = min(460, c.fb.width - 40)
		x = c.fb.width - w - 8
		y = 30
	}
	panel := Rect{x = x, y = y, w = w, h = h}
	canvas_push_clip(c, Rect{x = 0, y = 0, w = c.fb.width, h = c.fb.height})
	if app.dialog != .Design {
		canvas_fill_rect(c, 0, 0, c.fb.width, c.fb.height, 4, 8, 14, 150)
	}
	theme_panel(c, panel)
	app_list_add_hot(app, panel, .DialogPanel, 0, 0, "")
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
		case .ActionArgs: title = "Action"
		case .SidePrompt: title = "Side Command"
		case .SideControls: title = "Side Controls"
		case .Agreements: title = "Agreements"
		case .StandingOrders: title = "Standing Orders"
		case .Confirm: title = "Confirm"
		case .Design: title = "Design Palette"
		case .NetLobby: title = "Network Lobby"
		case .Log: title = "Notices / Log"
		}
	}
	theme_text_clipped(c, Rect{x = x + 12, y = y + 8, w = w - 24, h = 20}, x + 12, y + 8, title, T_ACCENT, 1.6)
	canvas_fill_rect(c, x + 10, y + 32, w - 20, 1, T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
	msg_rect := Rect{x = x + 12, y = y + 42, w = w - 24, h = h - 96}
	// Word-wrap dialog message with simple line splitting/newlines and clipping.
	message := app.dialog_message
	if app.dialog == .Log { message = "" }
	if len(message) == 0 { message = "" }
	ly := y + 44
	mi := 0
	msg_limit := y + h - 52
	if app.dialog == .ActionArgs { msg_limit = y + 60 }
	if app.dialog == .Open || app.dialog == .SaveAs { msg_limit = y + 56 }
	if app.dialog == .Preferences { msg_limit = y + 60 }
	if app.dialog == .SideControls || app.dialog == .Agreements || app.dialog == .StandingOrders || app.dialog == .Design {
		msg_limit = y + 56
	}
	if app.dialog == .Confirm { msg_limit = y + 80 }
	if app.dialog == .NetLobby { msg_limit = y + 56 }
	if app.dialog == .Help { msg_limit = y + h - 74 }
	if app.dialog == .GameOver { msg_limit = y + h - 66 }
	if app.dialog == .Research { msg_limit = y + 96 }
	if app.dialog == .Log { msg_limit = y + 40 }
	// Parse lines/newlines manually.
	start := 0
	for i := 0; i <= len(message) && ly < msg_limit; i += 1 {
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
		task_r := Rect{x = x + 20, y = by, w = 170, h = 22}
		theme_button(c, task_r, "Add Task...", rect_contains(task_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, task_r, .PlanTask, 0, 0, "Add Task")
		stand_r := Rect{x = x + 200, y = by, w = 190, h = 22}
		theme_button(c, stand_r, "Standing Orders...", rect_contains(stand_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, stand_r, .PlanStanding, 0, 0, "Standing Orders")
	}
	if app.dialog == .SideControls || app.dialog == .Agreements || app.dialog == .StandingOrders {
		cy := y + 60
		if app.dialog == .SideControls {
			if app.game.has_rt {
				for &sd, si in app.game.rt.st.sides {
					if sd.id <= 0 { continue }
					r := Rect{x = x + 14, y = cy, w = w - 28, h = 14}
					if app.selected_side_target == sd.id { theme_fill(c, r, T_SELECT) }
					else if rect_contains(r, app.hover_x, app.hover_y) { theme_fill(c, r, T_HOVER) }
					ai := app_current_side_ai_type(app, sd.id)
					line := fmt.tprintf("side %d %s | ingame=%v active=%v AI=%s", sd.id,
						engine.m9_side_name_str(&app.game.rt.st, si), sd.ingame, sd.active, ai)
					theme_text_clipped(c, r, r.x + 4, r.y + 2, line, T_TEXT, 1.0)
					app_list_add_hot(app, r, .SideRow, int(sd.id), 0, line)
					cy += 15
				}
			}
			target := app.selected_side_target
			status_line := fmt.tprintf("Selected target side: %d %s | viewer side: %d",
				target, app_side_name(app, target), app.game.viewer_side)
			theme_text_clipped(c, Rect{x = x + 14, y = cy + 4, w = w - 28, h = 14},
				x + 14, cy + 4, status_line, T_TEXT_DIM, 1.0)
			btns := [8]struct{label: string, kind: Hot_Kind}{
				{"Cycle AI", .SideAICycle}, {"Toggle Trust", .SideTrust},
				{"Submit To", .SideSubmit}, {"Release", .SideRelease},
				{"Toggle Draw", .SideDraw}, {"Resign", .SideResign},
				{"Replan", .SideReplan}, {"Standing Orders", .StandingOrderAdd},
			}
			bx := x + 20
			by2 := y + h - 108
			for b, i in btns {
				if i == 4 { bx = x + 20; by2 += 28 }
				r := Rect{x = bx, y = by2, w = 118, h = 22}
				theme_button(c, r, b.label, rect_contains(r, app.hover_x, app.hover_y), false, false)
				app_list_add_hot(app, r, b.kind, 0, 0, b.label)
				bx += 124
			}
		} else if app.dialog == .Agreements {
			rows := engine.runtime_ui_agreement_list(&app.game.rt)
			if len(rows) == 0 {
				theme_text_clipped(c, Rect{x = x + 14, y = cy, w = w - 28, h = 14},
					x + 14, cy, "(no agreements yet; use New Draft)", T_TEXT_DIM, 1.0)
			}
			for &row, ri in rows {
				if ri >= 8 { break }
				r := Rect{x = x + 14, y = cy, w = w - 28, h = 14}
				if app.selected_agreement == row.id { theme_fill(c, r, T_SELECT) }
				else if rect_contains(r, app.hover_x, app.hover_y) { theme_fill(c, r, T_HOVER) }
				line := fmt.tprintf("#%d %s [%s] terms=%d", row.id, row.name, row.state_name, row.term_count)
				theme_text_clipped(c, r, r.x + 4, r.y + 2, line, T_TEXT, 1.0)
				app_list_add_hot(app, r, .AgreementRow, int(row.id), 0, line)
				cy += 15
			}
			engine.runtime_ui_agreement_list_destroy(rows)
			btns := [4]struct{label: string, kind: Hot_Kind}{
				{"New Draft...", .AgreementNew}, {"Add Term...", .AgreementTerm},
				{"Propose", .AgreementPropose}, {"Sign", .AgreementSign},
			}
			bx := x + 20
			by2 := y + h - 76
			for b in btns {
				r := Rect{x = bx, y = by2, w = 120, h = 22}
				theme_button(c, r, b.label, rect_contains(r, app.hover_x, app.hover_y), false, false)
				app_list_add_hot(app, r, b.kind, 0, 0, b.label)
				bx += 126
			}
		} else if app.dialog == .StandingOrders {
			summary := engine.runtime_ui_standing_orders_summary(&app.game.rt, app.game.viewer_side)
			defer delete(summary)
			it := summary
			sy := cy
			for line in strings.split_lines_iterator(&it) {
				if sy > y + h - 84 { break }
				theme_text_clipped(c, Rect{x = x + 14, y = sy, w = w - 28, h = 14},
					x + 14, sy, line, T_TEXT, 1.0)
				sy += 13
			}
			add_r := Rect{x = x + 20, y = y + h - 76, w = 150, h = 22}
			theme_button(c, add_r, "Add Standing Order...", rect_contains(add_r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, add_r, .StandingOrderAdd, 0, 0, "Add")
			clr_r := Rect{x = x + 178, y = y + h - 76, w = 120, h = 22}
			theme_button(c, clr_r, "Clear All", rect_contains(clr_r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, clr_r, .StandingOrderClear, 0, 0, "Clear")
		}
	}
		if app.dialog == .Open || app.dialog == .SaveAs {
		rows := max(1, (h - 56 - 72) / 14)
		max_scroll := max(0, len(app.file_entries) - rows)
		app.file_scroll = clamp(app.file_scroll, 0, max_scroll)
		cy := y + 60
		if len(app.file_entries) == 0 {
			theme_text_clipped(c, Rect{x = x + 14, y = cy, w = w - 28, h = 14},
				x + 14, cy, "(no .mrcs saves under save root)", T_TEXT_DIM, 1.0)
		}
		for i := 0; i < rows && app.file_scroll + i < len(app.file_entries); i += 1 {
			fi := app.file_scroll + i
			r := Rect{x = x + 14, y = cy, w = w - 28, h = 13}
			hot := rect_contains(r, app.hover_x, app.hover_y)
			if hot { theme_fill(c, r, T_HOVER) }
			disp := app_file_entry_display(app.file_entries[fi])
			label := fmt.tprintf("[DIR] %s", disp) if strings.has_suffix(app.file_entries[fi], "/") else disp
			theme_text_clipped(c, r, r.x + 4, r.y + 2, label, T_TEXT, 1.0)
			app_list_add_hot(app, r, .FileEntry, fi, 0, app.file_entries[fi])
			cy += 14
		}
		if len(app.file_entries) > rows {
			hint := fmt.tprintf("%d-%d / %d (wheel)", app.file_scroll + 1,
				min(app.file_scroll + rows, len(app.file_entries)), len(app.file_entries))
			theme_text_clipped(c, Rect{x = x + w - 190, y = y + 10, w = 150, h = 16},
				x + w - 20 - text_width(hint, 1.0), y + 10, hint, T_TEXT_DIM, 1.0)
		}
	}
	if app.dialog == .Preferences {
		verb := [3]string{"quiet", "normal", "verbose"}
		prefs := [6]struct{kind: Hot_Kind, label: string}{
			{.PrefAI, fmt.tprintf("AI turn steps/frame: %d", app.pref_ai_passes)},
			{.PrefAutosave, fmt.tprintf("Autosave: %v", app.pref_autosave)},
			{.PrefAudio, fmt.tprintf("Audio enabled: %v", app.pref_audio_enabled)},
			{.PrefVolume, fmt.tprintf("Volume: %d%%", app.pref_volume)},
			{.PrefScale, fmt.tprintf("Window scale (next launch): %d%%", app.pref_window_scale)},
			{.PrefVerbosity, fmt.tprintf("Notice verbosity: %s", verb[clamp(app.pref_notice_verbosity, 0, 2)])},
		}
		py := y + 66
		for p in prefs {
			r := Rect{x = x + 20, y = py, w = w - 40, h = 22}
			theme_button(c, r, p.label, rect_contains(r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, r, p.kind, 0, 0, p.label)
			py += 26
		}
		// Clickable persistent map-view toggles.
		mp := [10]struct{kind: Hot_Kind, label: string, val: bool}{
			{.PrefGrid, "Map Grid", app.game.options.grid},
			{.PrefCoordinates, "Coordinates", app.game.options.coordinates},
			{.PrefCoverage, "Coverage", app.game.options.coverage},
			{.PrefElevations, "Elevations", app.game.options.elevations},
			{.PrefLighting, "Day/Night", app.game.options.lighting},
			{.PrefPeople, "People", app.game.options.people},
			{.PrefControl, "Control", app.game.options.control},
			{.PrefTemperature, "Temperature", app.game.options.temperature},
			{.PrefWinds, "Winds", app.game.options.winds},
			{.PrefClouds, "Clouds", app.game.options.clouds},
		}
		mx := [2]int{x + 20, x + w / 2 + 4}
		my := y + 234
		for item, i in mp {
			col := i % 2
			row := i / 2
			r := Rect{x = mx[col], y = my + row * 21, w = w / 2 - 24, h = 18}
			lbl := fmt.tprintf("[%s] %s", "x" if item.val else " ", item.label)
			theme_button(c, r, lbl, rect_contains(r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, r, item.kind, 0, 0, item.label)
		}
	}
	if app.dialog == .Design {
		cy := y + 54
		tool_row := Rect{x = x + 14, y = cy, w = w - 28, h = 20}
		theme_text_clipped(c, tool_row, tool_row.x + 4, tool_row.y + 5,
			fmt.tprintf("Tool: %s", app_design_tool_label(app.game.design_tool)), T_ACCENT, 1.05)
		prev_r := Rect{x = tool_row.x + tool_row.w - 78, y = cy, w = 34, h = 20}
		next_r := Rect{x = tool_row.x + tool_row.w - 40, y = cy, w = 34, h = 20}
		theme_button(c, prev_r, "<", rect_contains(prev_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, prev_r, .DesignParam, int(Design_Param.Tool), -1, "ToolPrev")
		theme_button(c, next_r, ">", rect_contains(next_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, next_r, .DesignParam, int(Design_Param.Tool), 1, "ToolNext")
		cy += 24
		params := [10]Design_Param{.Terrain, .Direction, .Side, .Material, .Feature,
			.Unit, .Radius, .Value, .Value2, .Value3}
		for prm in params {
			if !app_design_param_relevant(app.game.design_tool, prm) { continue }
			r := Rect{x = x + 14, y = cy, w = w - 28, h = 19}
			theme_text_clipped(c, r, r.x + 4, r.y + 5,
				fmt.tprintf("%s: %s", app_action_arg_label_design(prm), app_design_param_text(app, prm)),
				T_TEXT, 1.0)
			prev_p := Rect{x = r.x + r.w - 78, y = cy, w = 34, h = 19}
			next_p := Rect{x = r.x + r.w - 40, y = cy, w = 34, h = 19}
			theme_button(c, prev_p, "-", rect_contains(prev_p, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, prev_p, .DesignParam, int(prm), -1, "ParamDown")
			theme_button(c, next_p, "+", rect_contains(next_p, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, next_p, .DesignParam, int(prm), 1, "ParamUp")
			cy += 22
		}
		actions := [13]struct{act: Design_Action, label: string}{
			{.Undo, "Undo"}, {.WorldSize, "World Size..."},
			{.ExportMap, "Export Map..."}, {.ImportMap, "Import Map..."},
			{.CreateFeature, "Create Feature..."}, {.DeleteFeature, "Delete Feature"},
			{.RenameFeature, "Rename Feature..."}, {.UnitSide, "Unit -> Side"},
			{.UnitHP, "Unit HP"}, {.UnitRemove, "Remove Unit"},
			{.UnitRename, "Rename Unit..."}, {.UnitResupply, "Resupply Unit"},
			{.Teleport, "Teleport Tool"},
		}
		ay := y + h - 158
		ai := 0
		for a in actions {
			col := ai % 3
			row := ai / 3
			r := Rect{x = x + 14 + col * 144, y = ay + row * 24, w = 140, h = 20}
			theme_button(c, r, a.label, rect_contains(r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, r, .DesignAction, int(a.act), 0, a.label)
			ai += 1
		}
	}
	if app.dialog == .NetLobby {
		cy := y + 58
		it := app.net.lobby_text
		for line in strings.split_lines_iterator(&it) {
			if cy > y + h - 128 { break }
			theme_text_clipped(c, Rect{x = x + 14, y = cy, w = w - 28, h = 13},
				x + 14, cy, line, T_TEXT, 1.0)
			cy += 12
		}
		if len(app.net.lobby_text) == 0 {
			theme_text_clipped(c, Rect{x = x + 14, y = cy, w = w - 28, h = 14},
				x + 14, cy, "(no lobby data; Refresh)", T_TEXT_DIM, 1.0)
		}
		nb := [8]struct{act: Net_Action, label: string}{
			{.Refresh, "Refresh"}, {.AssignSide, "Assign Side..."},
			{.DisplayName, "Display Name..."}, {.CycleAI, "Cycle AI"},
			{.Start, "Start Game"}, {.Shutdown, "Shutdown Server"},
			{.Reconnect, "Reconnect"}, {.Disconnect, "Disconnect"},
		}
		by := y + h - 112
		for b, i in nb {
			col := i % 4
			row := i / 4
			r := Rect{x = x + 14 + col * 132, y = by + row * 26, w = 128, h = 22}
			theme_button(c, r, b.label, rect_contains(r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, r, .NetAction, int(b.act), 0, b.label)
		}
		conn_line := app.net.error if len(app.net.error) > 0 else app.net.status
		theme_text_clipped(c, Rect{x = x + 14, y = y + h - 58, w = w - 28, h = 14},
			x + 14, y + h - 58, conn_line, T_TEXT_DIM, 1.0)
	}
	if app.dialog == .Research {
		if app.game.has_rt {
			choices := engine.runtime_ui_research_choices(&app.game.rt, app.game.viewer_side)
			defer delete(choices)
			theme_text_clipped(c, Rect{x = x + 14, y = y + 98, w = w - 28, h = 14},
				x + 14, y + 98, "RESEARCH TOPICS (click to select)", T_ACCENT, 1.0)
			index := 0
			for ch in choices {
				if !ch.legal { continue }
				if ch.value < 0 { continue }
				if index >= 8 { break }
				col := index % 2
				row := index / 2
				label := fmt.tprintf("Topic %d", ch.value)
				if int(ch.value) < len(app.game.rt.st.advances.rows) {
					label = app.game.rt.st.advances.rows[ch.value].name
				}
				r := Rect{x = x + 16 + col * ((w - 32) / 2), y = y + 114 + row * 16, w = (w - 36) / 2, h = 14}
				if rect_contains(r, app.hover_x, app.hover_y) { theme_fill(c, r, T_HOVER) }
				theme_text_clipped(c, r, r.x + 4, r.y + 2, label, T_TEXT, 1.0)
				app_list_add_hot(app, r, .ResearchTopicChoice, int(ch.value), 0, fmt.tprintf("Research: %s", label))
				index += 1
			}
			if index == 0 {
				theme_text_clipped(c, Rect{x = x + 14, y = y + 114, w = w - 28, h = 14},
					x + 14, y + 114, "(no legal research topics)", T_TEXT_DIM, 1.0)
			}
		}
		rb := Rect{x = x + 14, y = y + h - 32, w = 96, h = 22}
		theme_button(c, rb, "Research...", rect_contains(rb, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, rb, .ResearchChoose, 0, 0, "Choose a research topic")
		rest_r := Rect{x = x + 116, y = y + h - 32, w = 72, h = 22}
		theme_button(c, rest_r, "Rest", rect_contains(rest_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, rest_r, .ResearchRest, 0, 0, "Rest (no research topic)")
	}
	if app.dialog == .Help {
		names := [5]string{"Quick", "Mouse", "Setup", "Design", "Keys"}
		bx := x + 14
		by := y + h - 62
		for name, ti in names {
			br := Rect{x = bx, y = by, w = 72, h = 20}
			theme_button(c, br, name, rect_contains(br, app.hover_x, app.hover_y), app.help_topic == ti, false)
			app_list_add_hot(app, br, .HelpTopic, ti, 0, fmt.tprintf("Help topic: %s", name))
			bx += 76
		}
	}
	if app.dialog == .GameOver {
		btns := [3]struct{label: string, kind: Hot_Kind}{
			{"New Game", .GameOverNew}, {"Setup", .GameOverSetup}, {"Quit", .GameOverQuit},
		}
		bx := x + 14
		by := y + h - 62
		for b in btns {
			br := Rect{x = bx, y = by, w = 104, h = 21}
			theme_button(c, br, b.label, rect_contains(br, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, br, b.kind, 0, 0, b.label)
			bx += 110
		}
	}
	if app.dialog == .ActionArgs && app.pending_kind == -2 {
		r := Rect{x = x + 14, y = y + h - 32, w = 80, h = 22}
		theme_button(c, r, "Rest", rect_contains(r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, r, .DialogRest, 0, 0, "Rest (no research)")
	}
	if app.dialog == .Open || app.dialog == .SaveAs {
		rows := max(1, (h - 56 - 72) / 14)
		up := Rect{x = x + w - 42, y = y + 8, w = 30, h = 13}
		theme_button(c, up, "^", rect_contains(up, app.hover_x, app.hover_y), false, app.file_scroll <= 0)
		app_list_add_hot(app, up, .FileScrollUp, 0, 0, "Scroll files up")
		dn := Rect{x = x + w - 42, y = y + 22, w = 30, h = 13}
		theme_button(c, dn, "v", rect_contains(dn, app.hover_x, app.hover_y), false, app.file_scroll >= max(0, len(app.file_entries) - rows))
		app_list_add_hot(app, dn, .FileScrollDown, 0, 0, "Scroll files down")
		fup := Rect{x = x + 14, y = y + 8, w = 40, h = 14}
		theme_button(c, fup, "Up", rect_contains(fup, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, fup, .FileUp, 0, 0, "Parent folder")
		fref := Rect{x = x + 58, y = y + 8, w = 56, h = 14}
		theme_button(c, fref, "Refresh", rect_contains(fref, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, fref, .FileRefresh, 0, 0, "Refresh file list")
	}
	if app.dialog == .ActionArgs && len(app.pending_choices) > 0 {
		rows := max(1, (h - 60 - 40) / 14)
		max_scroll := max(0, len(app.pending_choices) - rows)
		if app.pending_choice_scroll > max_scroll { app.pending_choice_scroll = max_scroll }
		if app.pending_choice_scroll < 0 { app.pending_choice_scroll = 0 }
		ch := app_pending_choice_ch(app)
		cy := y + 60
		for i := 0; i < rows && app.pending_choice_scroll + i < len(app.pending_choices); i += 1 {
			ci := app.pending_choice_scroll + i
			r := Rect{x = x + 14, y = cy, w = w - 28, h = 13}
			hot := rect_contains(r, app.hover_x, app.hover_y)
			if hot { theme_fill(c, r, T_HOVER) }
			label := app_choice_label(app, ch, app.pending_choices[ci].value)
			theme_text_clipped(c, r, r.x + 4, r.y + 2, label, T_TEXT, 1.05)
			app_list_add_hot(app, r, .ActionChoice, ci, 0, label)
			cy += 14
		}
		if len(app.pending_choices) > rows {
			up := Rect{x = x + w - 42, y = y + 8, w = 30, h = 13}
			theme_button(c, up, "^", rect_contains(up, app.hover_x, app.hover_y), false, app.pending_choice_scroll <= 0)
			app_list_add_hot(app, up, .ChoiceScrollUp, 0, 0, "Scroll choices up")
			dn := Rect{x = x + w - 42, y = y + 22, w = 30, h = 13}
			theme_button(c, dn, "v", rect_contains(dn, app.hover_x, app.hover_y), false, app.pending_choice_scroll >= max_scroll)
			app_list_add_hot(app, dn, .ChoiceScrollDown, 0, 0, "Scroll choices down")
			hint := fmt.tprintf("%d-%d / %d (wheel)", app.pending_choice_scroll + 1,
				min(app.pending_choice_scroll + rows, len(app.pending_choices)),
				len(app.pending_choices))
			theme_text_clipped(c, Rect{x = x + w - 190, y = y + 30, w = 150, h = 16},
				x + w - 20 - text_width(hint, 1.0), y + 30, hint, T_TEXT_DIM, 1.0)
		}
	}
	if app.dialog == .Log {
		theme_text_clipped(c, Rect{x = x + 14, y = y + 38, w = w - 28, h = 14},
			x + 14, y + 38, "Drag to select text. Ctrl+C or Copy copies; Ctrl+A selects all; wheel/arrows scroll.", T_TEXT_DIM, 0.95)
		text_area := Rect{x = x + 14, y = y + 56, w = w - 36, h = h - 56 - 46}
		app.log_text_rect = text_area
		app.log_line_h = 12
		app.log_scale = 0.95
		lines := make([dynamic]string)
		defer delete(lines)
		app_log_source_lines(app, &lines)
		clear(&app.log_all_lines)
		app_log_wrap_lines(lines[:], max(8, text_area.w - 6), app.log_scale, &app.log_all_lines)
		theme_fill(c, text_area, Theme_Color{12, 17, 26, 255})
		canvas_stroke_rect(c, text_area.x, text_area.y, text_area.w, text_area.h, 1,
			T_BORDER_DIM[0], T_BORDER_DIM[1], T_BORDER_DIM[2], 255)
		visible := max(1, text_area.h / app.log_line_h)
		app.log_max_scroll = max(0, len(app.log_all_lines) - visible)
		app.log_scroll = clamp(app.log_scroll, 0, app.log_max_scroll)
		top := max(0, len(app.log_all_lines) - visible - app.log_scroll)
		old_clip_log := canvas_push_clip(c, text_area)
		if len(app.log_all_lines) == 0 {
			theme_text_clipped(c, text_area, text_area.x + 8, text_area.y + 8, "(no log entries yet)", T_TEXT_DIM, 1.0)
		}
		ss, so, es, eo, has_sel := app_log_sel_normalized(app)
		for i := 0; i < visible && top + i < len(app.log_all_lines); i += 1 {
			dl := app.log_all_lines[top + i]
			if dl.src_index < 0 || dl.src_index >= len(lines) { continue }
			src := lines[dl.src_index]
			lo_chunk := clamp(dl.start_off, 0, len(src))
			hi_chunk := clamp(dl.end_off, lo_chunk, len(src))
			chunk := src[lo_chunk:hi_chunk]
			ly_line := text_area.y + i * app.log_line_h
			if has_sel && dl.src_index >= ss && dl.src_index <= es {
				lo_sel := lo_chunk
				hi_sel := hi_chunk
				if dl.src_index == ss { lo_sel = max(lo_sel, clamp(so, 0, len(src))) }
				if dl.src_index == es { hi_sel = min(hi_sel, clamp(eo, 0, len(src))) }
				if hi_sel > lo_sel {
					hx0 := text_area.x + 3 + text_width(src[lo_chunk:lo_sel], app.log_scale)
					hx1 := text_area.x + 3 + text_width(src[lo_chunk:hi_sel], app.log_scale)
					canvas_fill_rect(c, hx0, ly_line, max(1, hx1 - hx0), app.log_line_h - 1,
						T_SELECT[0], T_SELECT[1], T_SELECT[2], 255)
				}
			}
			theme_text_clipped(c, Rect{x = text_area.x + 3, y = ly_line + 1, w = text_area.w - 8, h = app.log_line_h - 1},
				text_area.x + 3, ly_line + 1, chunk, T_TEXT, app.log_scale)
		}
		canvas_pop_clip(c, old_clip_log)
		// Scroll controls on the right edge.
		if app.log_max_scroll > 0 {
			sb_x := text_area.x + text_area.w + 5
			sb_up := Rect{x = sb_x, y = text_area.y + 1, w = 15, h = 13}
			sb_dn := Rect{x = sb_x, y = text_area.y + text_area.h - 14, w = 15, h = 13}
			theme_button(c, sb_up, "^", rect_contains(sb_up, app.hover_x, app.hover_y), false, app.log_scroll >= app.log_max_scroll)
			theme_button(c, sb_dn, "v", rect_contains(sb_dn, app.hover_x, app.hover_y), false, app.log_scroll <= 0)
			app_list_add_hot(app, sb_up, .LogScrollUp, 0, 0, "Scroll log up (older)")
			app_list_add_hot(app, sb_dn, .LogScrollDown, 0, 0, "Scroll log down (newer)")
			track := Rect{x = sb_x + 5, y = sb_up.y + sb_up.h + 1, w = 5, h = max(1, sb_dn.y - sb_up.y - sb_up.h - 2)}
			theme_fill(c, track, Theme_Color{40, 52, 72, 255})
			th := max(10, track.h * visible / max(len(app.log_all_lines), 1))
			ty := track.y + (track.h - th) * (app.log_max_scroll - app.log_scroll) / max(app.log_max_scroll, 1)
			theme_fill(c, Rect{x = track.x, y = ty, w = track.w, h = th}, T_ACCENT)
			app_list_add_hot(app, Rect{x = sb_x - 2, y = track.y, w = 19, h = track.h}, .LogScrollTrack, 0, 0, "Log scrollbar (click/drag track)")
		}
		copy_r := Rect{x = x + 14, y = y + h - 32, w = 72, h = 22}
		theme_button(c, copy_r, "Copy", rect_contains(copy_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, copy_r, .LogCopy, 0, 0, "Copy selected log text (or all if none selected)")
		all_r := Rect{x = x + 92, y = y + h - 32, w = 88, h = 22}
		theme_button(c, all_r, "Select All", rect_contains(all_r, app.hover_x, app.hover_y), false, false)
		app_list_add_hot(app, all_r, .LogSelectAll, 0, 0, "Select all log text")
	}
	if app.dialog == .CommandPrompt || app.dialog == .SaveAs || app.dialog == .Open || app.dialog == .Chat || app.dialog == .FindUnit || app.dialog == .SidePrompt ||
		(app.dialog == .ActionArgs && app.text_focus == .DialogInput) {
		fr := Rect{x = x + 14, y = y + h - 66, w = w - 28, h = 26}
		theme_fill(c, fr, Theme_Color{16, 22, 33, 255})
		canvas_stroke_rect(c, fr.x, fr.y, fr.w, fr.h, 1, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
		txt := app_text_string(app)
		if app.text_select_all && len(txt) > 0 {
			sel_w := min(text_width(txt, 1.2) + 4, fr.w - 14)
			canvas_fill_rect(c, fr.x + 4, fr.y + 4, sel_w, fr.h - 8, T_SELECT[0], T_SELECT[1], T_SELECT[2], 255)
		}
		theme_text_clipped(c, fr, fr.x + 5, fr.y + 8, txt, T_TEXT, 1.2)
		// Blinking-free caret marker.
		cx0 := fr.x + 6 + text_width(txt, 1.2)
		canvas_fill_rect(c, min(cx0, fr.x + fr.w - 2), fr.y + 5, 1, fr.h - 10, T_ACCENT[0], T_ACCENT[1], T_ACCENT[2], 255)
		app_list_add_hot(app, fr, .DialogInput, 0, 0, "Click to focus text input (double-click selects)")
		if app.dialog == .ActionArgs && app.pending_active && app.text_focus == .DialogInput &&
			len(app.pending_choices) == 0 {
			minus_r := Rect{x = fr.x + fr.w - 58, y = fr.y + 2, w = 24, h = fr.h - 4}
			plus_r := Rect{x = fr.x + fr.w - 30, y = fr.y + 2, w = 26, h = fr.h - 4}
			theme_button(c, minus_r, "-", rect_contains(minus_r, app.hover_x, app.hover_y), false, false)
			theme_button(c, plus_r, "+", rect_contains(plus_r, app.hover_x, app.hover_y), false, false)
			app_list_add_hot(app, minus_r, .DialogStepDown, 0, 0, "Decrease value")
			app_list_add_hot(app, plus_r, .DialogStepUp, 0, 0, "Increase value")
		}
	}
	// Buttons.
	close_r := Rect{x = x + w - 96, y = y + h - 32, w = 80, h = 22}
	hotc := rect_contains(close_r, app.hover_x, app.hover_y)
	close_label := "Cancel" if app.dialog == .Confirm else "Close"
	theme_button(c, close_r, close_label, hotc, false, false)
	app_list_add_hot(app, close_r, .DialogClose, 0, 0, close_label)
	if app.dialog == .CommandPrompt || app.dialog == .SaveAs || app.dialog == .Open || app.dialog == .Chat || app.dialog == .FindUnit || app.dialog == .SidePrompt || app.dialog == .Confirm ||
		(app.dialog == .ActionArgs && app.text_focus == .DialogInput) {
		ok_r := Rect{x = x + w - 188, y = y + h - 32, w = 80, h = 22}
		hoto := rect_contains(ok_r, app.hover_x, app.hover_y)
		theme_button(c, ok_r, "OK", hoto, true, false)
		app_list_add_hot(app, ok_r, .DialogConfirm, 0, 0, "OK")
	}
	canvas_pop_clip(c, Rect{x = 0, y = 0, w = c.fb.width, h = c.fb.height})
}
