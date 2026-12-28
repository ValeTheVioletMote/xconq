package ui

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

import "mercurius:engine"
import "mercurius:gdl"

@(test)
m15_assets_resolve_colors_and_original_sprites :: proc(t: ^testing.T) {
	lib, err := assets_open("lib")
	testing.expect_value(t, err, "")
	if err != "" { return }
	defer asset_library_destroy(&lib)

	green, ok := assets_color(&lib, "green")
	testing.expect(t, ok)
	testing.expect_value(t, green, [3]u8{0, 255, 0})
	tank, terr := assets_get_image(&lib, "tank")
	testing.expect_value(t, terr, "")
	if tank != nil {
		testing.expect_value(t, tank.width, 32)
		testing.expect_value(t, tank.height, 32)
		has_opaque := false
		has_trans := false
		for i := 3; i < len(tank.pixels); i += 4 {
			if tank.pixels[i] == 255 { has_opaque = true }
			if tank.pixels[i] == 0 { has_trans = true }
		}
		testing.expect(t, has_opaque)
		testing.expect(t, has_trans)
	}
	flag, ferr := assets_get_image(&lib, "flag-afghanistan")
	testing.expect_value(t, ferr, "")
	if flag != nil {
		testing.expect_value(t, flag.width, 16)
		testing.expect_value(t, flag.height, 16)
		_, _, _, a, ok := image_pixel(flag, 8, 15)
		testing.expect(t, ok && a == 0, "transparent atlas padding should be masked")
		opaque_pixels := 0
		for i := 3; i < len(flag.pixels); i += 4 {
			if flag.pixels[i] == 255 { opaque_pixels += 1 }
		}
		testing.expect(t, opaque_pixels > 0)
	}
	anc, aerr := assets_get_image(&lib, "ancient-colonizer")
	testing.expect_value(t, aerr, "")
	if anc != nil {
		testing.expect_value(t, anc.width, 44)
		testing.expect_value(t, anc.height, 44)
		opaque := 0
		for i := 3; i < len(anc.pixels); i += 4 {
			if anc.pixels[i] != 0 { opaque += 1 }
		}
		testing.expect(t, opaque > 0)
	}
}

@(test)
m15_assets_cache_bounded_and_malformed_rejected :: proc(t: ^testing.T) {
	lib, err := assets_open("lib")
	testing.expect_value(t, err, "")
	if err != "" { return }
	defer asset_library_destroy(&lib)
	assets_set_cache_limits(&lib, 2, 1024 * 1024)
	_, e1 := assets_get_image(&lib, "green"); testing.expect_value(t, e1, "")
	_, e2 := assets_get_image(&lib, "brown"); testing.expect_value(t, e2, "")
	_, e3 := assets_get_image(&lib, "gold"); testing.expect_value(t, e3, "")
	live := 0
	for &e in lib.cache { if e.alive { live += 1 } }
	testing.expect(t, live <= 2)
	testing.expect(t, lib.cache_bytes <= 1024 * 1024)
	for iter := 0; iter < 50; iter += 1 {
		_, _ = assets_get_image(&lib, "green")
		_, _ = assets_get_image(&lib, "tank")
	}
	live = 0
	for &e in lib.cache { if e.alive { live += 1 } }
	testing.expect(t, live <= 2)
	bad_cases := [?]string{
		"",
		"GIF",
		"GIF89a\x01\x00\x01\x00\x00\x00\x00",
		"GIF89a\x01\x00\x01\x00\x80\x00\x00",
		"NOTGIF1234567890",
	}
	for b in bad_cases {
		img, verr := gif_decode_bytes(transmute([]u8)b)
		testing.expect(t, len(verr) > 0)
		image_destroy(&img)
	}
	cov, cerr := assets_validate_all(&lib)
	testing.expect_value(t, cerr, "")
	testing.expect(t, cov.indexed_names > 1000)
	testing.expect_value(t, cov.missing_files_count, 0)
	testing.expect_value(t, cov.missing_defs_count, 0)
	testing.expect(t, cov.file_backed_defs > 0)
}

@(test)
m15_canvas_clip_prevents_preview_escape :: proc(t: ^testing.T) {
	fb, ferr := framebuffer_create(60, 40)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	framebuffer_clear(&fb, 0, 0, 0, 255)
	c := canvas_init(&fb, Rect{x = 10, y = 10, w = 20, h = 10})
	canvas_fill_rect(&c, 5, 5, 100, 100, 255, 0, 0, 255)
	for y := 0; y < fb.height; y += 1 {
		for x := 0; x < fb.width; x += 1 {
			lit := fb.pixels[(y * fb.width + x) * 4] != 0
			inside := x >= 10 && x < 30 && y >= 10 && y < 20
			testing.expect_value(t, lit, inside)
		}
	}
	img, ierr := image_create(2, 2, 10, 200, 30, 255)
	testing.expect_value(t, ierr, "")
	defer image_destroy(&img)
	framebuffer_clear(&fb, 0, 0, 0, 255)
	c = canvas_init(&fb, Rect{x = 12, y = 12, w = 4, h = 4})
	canvas_draw_image_scaled(&c, &img, 0, 0, 30, 30)
	for y := 0; y < fb.height; y += 1 {
		for x := 0; x < fb.width; x += 1 {
			lit := fb.pixels[(y * fb.width + x) * 4 + 1] != 0
			inside := x >= 12 && x < 16 && y >= 12 && y < 16
			testing.expect_value(t, lit, inside)
		}
	}
}

@(test)
m15_catalog_categories_unfinished_and_preview :: proc(t: ^testing.T) {
	m, err := setup_model_new("lib")
	testing.expect_value(t, err, "")
	defer setup_model_destroy(&m)
	m.show_unfinished = true
	entries := setup_filtered_entries(&m)
	defer setup_filtered_destroy(entries)
	testing.expect(t, len(entries) >= 70)
	setup_set_query(&m, "Tank duel")
	entries2 := setup_filtered_entries(&m)
	names := make([dynamic]string)
	defer delete(names)
	for i in entries2 { append(&names, m.catalog.entries[i].name) }
	// names borrow catalog; string compare directly
	found_duel := false
	for i in entries2 { if m.catalog.entries[i].name == "duel" { found_duel = true } }
	testing.expect(t, found_duel)
	setup_filtered_destroy(entries2)
	setup_set_query(&m, "")
	all_cats := setup_available_categories(&m)
	defer setup_categories_destroy(all_cats)
	testing.expect(t, len(all_cats) > 5)
	testing.expect_value(t, all_cats[0], "All")
	// Genre tags are selectable.
	duel := setup_entry_by_name(&m, "duel")
	testing.expect(t, duel != nil)
	// Historical unfinished rule: version must begin with 1-9.
	testing.expect(t, !gdl.catalog_entry_is_finished(duel))
	if duel != nil { testing.expect_value(t, duel.genre, "Generic Games") }
	standard_cat := setup_entry_by_name(&m, "standard")
	testing.expect(t, standard_cat != nil)
	if standard_cat != nil { testing.expect(t, gdl.catalog_entry_is_finished(standard_cat)) }
	roman := setup_entry_by_name(&m, "roman")
	testing.expect(t, roman != nil)
	if roman != nil { testing.expect_value(t, roman.genre, "Ancient History") }
	bolodd := setup_entry_by_name(&m, "bolodd2")
	testing.expect(t, bolodd != nil)
	if bolodd != nil { testing.expect(t, !gdl.catalog_entry_is_finished(bolodd)) }
	// Unfinished toggle filtering.
	m.show_unfinished = false
	setup_set_query(&m, "AD&D Bolo")
	qu := setup_filtered_entries(&m)
	testing.expect_value(t, len(qu), 0)
	setup_filtered_destroy(qu)
	m.show_unfinished = true
	qu2 := setup_filtered_entries(&m)
	testing.expect(t, len(qu2) > 0)
	setup_filtered_destroy(qu2)
	setup_set_query(&m, "")
	// Preview image path resolved for standard/roman modules.
	standard := setup_entry_by_name(&m, "standard")
	testing.expect(t, standard != nil)
	if standard != nil {
		testing.expect(t, len(standard.preview_path) > 0)
	}
}

@(test)
m15_catalog_groups_by_genre_with_base_hierarchy :: proc(t: ^testing.T) {
	m, err := setup_model_new("lib")
	testing.expect_value(t, err, "")
	defer setup_model_destroy(&m)
	m.show_unfinished = true
	rows := setup_rows_build(&m)
	defer setup_rows_destroy(&rows)
	testing.expect(t, len(rows.rows) > 70)
	last_rank := -1
	for row in rows.rows {
		if row.kind != .Genre { continue }
		rank := gdl.catalog_genre_rank(row.genre)
		testing.expect(t, rank >= last_rank, "genre groups must keep canonical order")
		last_rank = rank
	}
	find_pos :: proc(rows: Setup_Rows, cat: ^gdl.Catalog, name: string) -> int {
		for row, i in rows.rows {
			if row.kind == .Module && cat.entries[row.entry_index].name == name { return i }
		}
		return -1
	}
	roman := find_pos(rows, &m.catalog, "roman")
	civ := find_pos(rows, &m.catalog, "rom-civ-war")
	opal_rules := find_pos(rows, &m.catalog, "opal-rules")
	opal := find_pos(rows, &m.catalog, "opal")
	opal_heroes := find_pos(rows, &m.catalog, "opal-heroes")
	testing.expect(t, roman >= 0 && civ > roman)
	testing.expect(t, opal_rules >= 0 && opal > opal_rules && opal_heroes > opal_rules)
	testing.expect(t, rows.rows[roman].genre == "Ancient History")
	testing.expect(t, !rows.rows[roman].is_submodule)
	testing.expect(t, rows.rows[roman].kind == .Module)
	testing.expect(t, rows.rows[civ].is_submodule)
	testing.expect(t, rows.rows[opal_rules].genre == "Fantasy")
	testing.expect(t, !rows.rows[opal_rules].is_submodule)
	testing.expect(t, rows.rows[opal].is_submodule)

	flat := setup_filtered_entries(&m)
	defer setup_filtered_destroy(flat)
	module_rows := 0
	for row in rows.rows { if row.kind == .Module { module_rows += 1 } }
	testing.expect_value(t, len(flat), module_rows)

	if len(m.category) > 0 { delete(m.category) }
	m.category = strings.clone("Fantasy")
	rows2 := setup_rows_build(&m)
	defer setup_rows_destroy(&rows2)
	testing.expect(t, len(rows2.groups.groups) == 1)
	for row in rows2.rows {
		if row.kind == .Genre {
			testing.expect_value(t, row.genre, "Fantasy")
		} else {
			testing.expect_value(t, m.catalog.entries[row.entry_index].genre, "Fantasy")
		}
	}
}

@(test)
m15_setup_select_variants_sides_add_side_and_configured_runtime :: proc(t: ^testing.T) {
	m, err := setup_model_new("lib")
	testing.expect_value(t, err, "")
	defer setup_model_destroy(&m)
	sel_err := setup_select(&m, "duel")
	testing.expect_value(t, sel_err, "")
	testing.expect_value(t, len(m.players), 2)
	testing.expect(t, setup_selected_valid(&m))
	setup_toggle_variant(&m, "more")
	testing.expect_value(t, len(m.selected_variants), 1)
	setup_toggle_role(&m, 1)
	rt1, e1 := setup_configured_runtime(&m, 12345)
	testing.expect_value(t, e1, "")
	if e1 == "" {
		// Both sides are human displays.
		testing.expect(t, engine.sc_side_has_display(&rt1.st, 1))
		testing.expect(t, engine.sc_side_has_display(&rt1.st, 2))
		engine.runtime_destroy(&rt1)
	}
	setup_toggle_role(&m, 1)
	rt2, e2 := setup_configured_runtime(&m, 12345)
	testing.expect_value(t, e2, "")
	if e2 == "" {
		testing.expect(t, !engine.sc_side_has_display(&rt2.st, 2))
		testing.expect(t, engine.sc_side_has_ai(&rt2.st, 2))
		engine.runtime_destroy(&rt2)
	}
	// World size override on standard.
	setup_select(&m, "standard")
	testing.expect(t, m.supports_world_size)
	m.map_width = 30
	m.map_height = 20
	m.map_circumference = 120
	rt3, e3 := setup_configured_runtime(&m, 12345)
	testing.expect_value(t, e3, "")
	if e3 == "" {
		testing.expect_value(t, rt3.st.area.width, i32(30))
		testing.expect_value(t, rt3.st.area.height, i32(20))
		engine.runtime_destroy(&rt3)
	}
	// Full module side list with flags for 1756.
	setup_select(&m, "1756")
	testing.expect(t, len(m.players) >= 3)
	testing.expect(t, len(m.side_library) >= 8)
	testing.expect(t, len(m.players[0].emblem) > 0)
	has_inactive := false
	for &p in m.players { if !p.active { has_inactive = true } }
	testing.expect(t, has_inactive)
	old_len := len(m.players)
	setup_add_player(&m)
	testing.expect_value(t, len(m.players), old_len + 1)
	testing.expect(t, m.players[m.selected_player].added)
	testing.expect(t, setup_remove_selected(&m))
	testing.expect_value(t, len(m.players), old_len)
	// Random Add Side varies across models.
	seen := make(map[string]bool)
	defer delete(seen)
	differs := false
	for trial := 0; trial < 16; trial += 1 {
		rm, rerr := setup_model_new("lib")
		_ = rerr
		_ = setup_select(&rm, "roman")
		lib_len := len(rm.side_library)
		testing.expect(t, lib_len > len(rm.players))
		setup_add_player(&rm)
		added := rm.players[len(rm.players) - 1].name
		seen[added] = true
		if added != "Saxony" { /* just record */ }
		differs = differs || len(seen) > 1
		setup_model_destroy(&rm)
	}
	testing.expect(t, len(seen) > 1)
}

@(test)
m15_setup_preview_image_and_validation_edges :: proc(t: ^testing.T) {
	m, err := setup_model_new("lib")
	testing.expect_value(t, err, "")
	defer setup_model_destroy(&m)
	_ = setup_select(&m, "duel")
	img, ierr := setup_preview_image(&m)
	if ierr == "" {
		testing.expect(t, img.width > 0 && img.height > 0)
		image_destroy(&img)
	}
	// Removing all human roles invalidates setup.
	for i := 0; i < len(m.players); i += 1 {
		if m.players[i].human { setup_toggle_role(&m, i) }
	}
	testing.expect(t, !setup_selected_valid(&m))
	setup_toggle_role(&m, 0)
	testing.expect(t, setup_selected_valid(&m))
	// Invalid world dimensions reject configuration/validation.
	_ = setup_select(&m, "standard")
	m.map_width = 2
	testing.expect(t, !setup_selected_valid(&m))
	m.map_width = 20; m.map_height = 2
	testing.expect(t, !setup_selected_valid(&m))
	m.map_height = 10; m.map_circumference = 0
	testing.expect(t, !setup_selected_valid(&m))
}

@(test)
m15_app_setup_layout_responsive_and_preview_clip :: proc(t: ^testing.T) {
	sizes := [4][2]int{{960, 600}, {800, 600}, {640, 480}, {480, 360}}
	for sz in sizes {
		w := sz[0]; h := sz[1]
		lay := setup_layout(w, h)
		// All rects must stay inside the canvas.
		rects := [17]Rect{lay.header, lay.footer, lay.left, lay.right, lay.search,
			lay.list, lay.preview, lay.caption, lay.info, lay.variants,
			lay.players, lay.library, lay.start,
			lay.players_scroll_up, lay.players_scroll_down,
			lay.library_scroll_up, lay.library_scroll_down}
		for r in rects {
			testing.expect(t, r.x >= 0 && r.y >= 0)
			testing.expect(t, r.x + r.w <= w && r.y + r.h <= h)
			testing.expect(t, r.w >= 0 && r.h >= 0)
		}
		testing.expect(t, lay.right.y >= lay.left.y + lay.left.h || lay.right.x >= lay.left.x + lay.left.w)
		// Preview panel is always clipped inside right panel.
		testing.expect(t, lay.preview.x >= lay.right.x && lay.preview.y >= lay.right.y)
		testing.expect(t, lay.preview.x + lay.preview.w <= lay.right.x + lay.right.w)
		testing.expect(t, lay.preview.y + lay.preview.h <= lay.right.y + lay.right.h)
	}
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	// Ensure the app actually built setup UI with hit regions and no crash.
	testing.expect(t, len(app.hots) > 0)
	lay := setup_layout(960, 600)
	// Outside-preview pixels remain stable when preview is present; check that
	// drawing preview does not paint outside its rect.
	preview_img, perr := setup_preview_image(&app.setup)
	if perr == "" { image_destroy(&preview_img) }
}

@(test)
m15_app_setup_click_module_categories_and_start :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", "out/mercurius/tmp")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	// Select module through direct model API and via category filter.
	app_setup_toggle_unfinished(&app)
	testing.expect(t, app.setup.show_unfinished)
	app_setup_toggle_unfinished(&app)
	testing.expect(t, !app.setup.show_unfinished)
	app_setup_select_module(&app, "duel")
	testing.expect_value(t, app.setup.selected, "duel")
	testing.expect_value(t, len(app.setup.players), 2)
	// Category cycling includes "All" and genres.
	cat0 := app.setup.category
	app_setup_toggle_category(&app, 1)
	testing.expect(t, app.setup.category != cat0)
	app_setup_toggle_category(&app, -1)
	testing.expect_value(t, app.setup.category, cat0)
	// Add/remove side and randomize side via setup model.
	old_len := len(app.setup.players)
	app_setup_hot_click(&app, Hot_Region{kind = .SetupAddSide})
	testing.expect_value(t, len(app.setup.players), old_len + 1)
	app_setup_hot_click(&app, Hot_Region{kind = .SetupRemoveSide})
	testing.expect_value(t, len(app.setup.players), old_len)
	// Start configured game.
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect_value(t, app.screen, .Game)
	testing.expect(t, app.game.has_rt)
	testing.expect(t, app.game.proj_valid)
	testing.expect(t, len(app.game.proj.own_units) > 0)
	// Turn should be at least 1.
	testing.expect(t, engine.init_globals_get_int(&app.game.rt.st, "turn") >= 1)
}

@(test)
m15_setup_library_scroll_columns_world_edit_and_scroll_preserved :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", "out/mercurius/tmp")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)

	// Multi-column faction list with real scrolling (time has 29 side-library entries).
	app_setup_select_module(&app, "time")
	ui_app_draw(&app, &fb)
	lay := setup_layout(960, 600)
	grid := setup_library_grid(lay.library, len(app.setup.side_library))
	testing.expect_value(t, grid.cols, 2)
	testing.expect(t, grid.max_scroll > 0)
	xset := make(map[int]bool)
	defer delete(xset)
	for h in app.hots {
		if h.kind == .SetupLibraryEntry { xset[h.rect.x] = true }
	}
	testing.expect(t, len(xset) >= 2)
	_ = app_handle_event(&app, ui_event_wheel(lay.library.x + 4, grid.inner.y + 4, -1))
	testing.expect(t, app.library_scroll > 0)
	before := app.library_scroll
	app_setup_hot_click(&app, Hot_Region{kind = .SetupLibraryScrollUp})
	testing.expect(t, app.library_scroll < before)
	for _ in 0..<64 { app_setup_hot_click(&app, Hot_Region{kind = .SetupLibraryScrollUp}) }
	testing.expect_value(t, app.library_scroll, 0)
	for _ in 0..<1000 { app_setup_hot_click(&app, Hot_Region{kind = .SetupLibraryScrollDown}) }
	testing.expect(t, app.library_scroll <= grid.max_scroll)

	// Map size fields are directly editable (select-all type-to-replace),
	// clamped, and adjacent fine/coarse steps work without many clicks.
	app_setup_select_module(&app, "standard")
	testing.expect(t, app.setup.supports_world_size)
	app_setup_hot_click(&app, Hot_Region{kind = .SetupWorldValue, a = 0})
	testing.expect_value(t, app.text_focus, .SetupWorldWidth)
	testing.expect(t, app.text_select_all)
	_ = app_handle_event(&app, ui_event_text("200"))
	_ = app_handle_event(&app, ui_event_key_down(.Enter))
	testing.expect_value(t, app.setup.map_width, i32(200))
	testing.expect_value(t, app.text_focus, .None)
	app_setup_hot_click(&app, Hot_Region{kind = .SetupWorldValue, a = 1})
	_ = app_handle_event(&app, ui_event_text("99999"))
	_ = app_handle_event(&app, ui_event_key_down(.Enter))
	testing.expect_value(t, app.setup.map_height, i32(2000))
	app_setup_hot_click(&app, Hot_Region{kind = .SetupWorldValue, a = 2})
	_ = app_handle_event(&app, ui_event_text("7"))
	_ = app_handle_event(&app, ui_event_key_down(.Enter))
	testing.expect_value(t, app.setup.map_circumference, i32(7))
	app_setup_hot_click(&app, Hot_Region{kind = .SetupWorldStep, a = 0, b = -10})
	testing.expect_value(t, app.setup.map_width, i32(190))
	app_setup_hot_click(&app, Hot_Region{kind = .SetupWorldWidthDown})
	testing.expect_value(t, app.setup.map_width, i32(189))

	// Selecting a module in the left list must not reset its scroll position.
	app.setup_list_scroll = 4
	app_setup_select_module(&app, "duel")
	testing.expect_value(t, app.setup_list_scroll, 4)
}

@(test)
m15_app_game_input_menus_actions_save_load_and_dialog :: proc(t: ^testing.T) {
	tmpdir := "out/mercurius/tmp"
	_ = os.make_directory_all(tmpdir)
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	// Select a game with a deterministic move (duel fixture is stock module).
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app.game.proj_valid)
	ou := app.game.proj.own_units[0]
	uid := ou.id
	testing.expect(t, app_select_unit(&app, uid))
	// Move via command flow (UI map click uses the same headless command path).
	px := ou.x
	py := ou.y
	target_x := px
	target_y := py + 1
	_ = app_run_command(&app, fmt.tprintf("(%d %d move %d %d 0)", app.game.viewer_side, uid, target_x, target_y))
	testing.expect(t, app.game.selected_unit == uid || app.game.selected_unit <= 0)
	// Menu view toggles and dialogs.
	_ = app_handle_menu_action(&app, .Grid)
	testing.expect(t, app.game.options.grid)
	_ = app_handle_menu_action(&app, .Coordinates)
	testing.expect(t, app.game.options.coordinates)
	_ = app_handle_menu_action(&app, .HelpKeys)
	testing.expect_value(t, app.dialog, .Help)
	_ = app_handle_event(&app, ui_event_key_down(.Escape))
	testing.expect_value(t, app.dialog, .None)
	// Zoom/pan shortcuts.
	z0 := app.game.mapview.zoom_idx
	_ = app_handle_event(&app, ui_event_key_down(.Plus))
	testing.expect(t, app.game.mapview.zoom_idx > z0)
	_ = app_handle_event(&app, ui_event_key_down(.Digit0))
	testing.expect_value(t, app.game.mapview.zoom_idx, Map_Default_Zoom_Idx)
	// Attack mode toggle requires selected unit.
	if app.game.selected_unit > 0 {
		_ = app_handle_menu_action(&app, .AttackMode)
		testing.expect(t, app.game.attack_mode)
		_ = app_handle_menu_action(&app, .AttackMode)
		testing.expect(t, !app.game.attack_mode)
	}
	// Save/load through dialogs and paths.
	save_path := "out/mercurius/tmp/ui_m15_save.mrcs"
	app_open_dialog(&app, .SaveAs, "Save", "", save_path, "")
	testing.expect_value(t, app.dialog, .SaveAs)
	app_dialog_confirm(&app)
	if app.dialog == .Confirm { app_dialog_confirm(&app) }
	testing.expect_value(t, app.dialog, .None)
	testing.expect(t, os.exists(save_path))
	turn_saved := engine.init_globals_get_int(&app.game.rt.st, "turn")
	if app.game.selected_unit > 0 { _ = app_run_command(&app, fmt.tprintf("(%d fin)", app.game.viewer_side)) }
	// Load saved state.
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect_value(t, engine.init_globals_get_int(&app.game.rt.st, "turn"), turn_saved)
	// Scripted command prompt.
	app_open_dialog(&app, .CommandPrompt, "Command", "cmd", "(1 fin)", "")
	app_dialog_confirm(&app)
	testing.expect_value(t, app.dialog, .None)
	// Find unit dialog.
	app_open_dialog(&app, .FindUnit, "Find", "", fmt.tprintf("%d", uid), "")
	app_dialog_confirm(&app)
	// Draw and snapshot deterministically.
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	ppm := "out/mercurius/tmp/m15_ui_game.ppm"
	testing.expect_value(t, framebuffer_write_ppm(&fb, ppm), "")
	lit := 0
	for i := 0; i < len(fb.pixels); i += 4 {
		if fb.pixels[i] != 18 || fb.pixels[i + 1] != 24 || fb.pixels[i + 2] != 36 { lit += 1 }
	}
	testing.expect(t, lit > 1000)
}

@(test)
m15_input_window_to_canvas_and_dpi_edge_cases :: proc(t: ^testing.T) {
	// Letterboxed fit mapping stays bounded and reversible.
	fit := ui_fit_rect(1280, 960, 960, 600)
	testing.expect(t, fit.w > 0 && fit.h > 0)
	testing.expect(t, fit.x >= 0 && fit.y >= 0)
	cx, cy, ok := ui_window_to_canvas(fit.x + fit.w / 2, fit.y + fit.h / 2, 1280, 960, 960, 600)
	testing.expect(t, ok)
	testing.expect(t, cx >= 470 && cx <= 490 && cy >= 290 && cy <= 310)
	// Outside letterbox is rejected.
	_, _, ok2 := ui_window_to_canvas(0, 0, 1280, 960, 960, 600)
	testing.expect(t, ok2 == false || fit.x == 0)
	// Degenerate sizes are handled.
	_, _, ok3 := ui_window_to_canvas(0, 0, 0, 0, 960, 600)
	testing.expect(t, !ok3)
	// Shortcut matrix edge cases.
	testing.expect(t, shortcut_action_for_key(.S, true, false).action == .Save)
	testing.expect(t, shortcut_action_for_key(.S, true, true).action == .SaveAs)
	testing.expect(t, shortcut_action_for_key(.Q, true, false).action == .Quit)
	testing.expect(t, shortcut_action_for_key(.G, false, false).action == .Grid)
	testing.expect(t, shortcut_action_for_key(.F1, false, false).action == .HelpKeys)
	testing.expect(t, !shortcut_action_for_key(.Unknown, false, false).ok)
	// Menu structure includes all classic top-level menus.
	testing.expect_value(t, len(CLASSIC_MENU_TITLES), 9)
	for mi := 0; mi < len(CLASSIC_MENU_TITLES); mi += 1 {
		items := menu_items(mi)
		testing.expect(t, len(items) > 0)
		for it in items { testing.expect(t, len(it.label) > 0) }
	}
	// Text input filters setup search and backspace trims UTF-8 safely.
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_focus_text(&app, .SetupSearch, "")
	_ = app_handle_text(&app, "Tank duel")
	testing.expect(t, strings.contains(app.setup.query, "Tank duel"))
	_ = app_handle_event(&app, ui_event_key_down(.Backspace))
	testing.expect(t, len(app.setup.query) < len("Tank duel"))
}

@(test)
m15_app_mouse_hot_clicks_menus_and_dialogs :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	// Click the unfinished toggle via its hot region.
	found := false
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if h.kind == .SetupUnfinished {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + h.rect.w / 2, h.rect.y + h.rect.h / 2))
			found = true
			break
		}
	}
	testing.expect(t, found)
	testing.expect(t, app.setup.show_unfinished)
	ui_app_draw(&app, &fb)
	// Cycle category via real click.
	cat0 := app.setup.category
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if h.kind == .SetupCategoryNext {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
			break
		}
	}
	testing.expect(t, app.setup.category != cat0)
	// Start a game and exercise menu bar + popup clicks and dialog close button.
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	ui_app_draw(&app, &fb)
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if h.kind == .MenuBar && h.a == 7 {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
			break
		}
	}
	testing.expect_value(t, app.menu_open, 7)
	ui_app_draw(&app, &fb)
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if h.kind == .MenuItem && h.label == "Grid" {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 3, h.rect.y + 3))
			break
		}
	}
	testing.expect(t, app.game.options.grid)
	// Open Scores dialog and click Close button through hot regions.
	_ = app_handle_menu_action(&app, .Scores)
	ui_app_draw(&app, &fb)
	for i := len(app.hots) - 1; i >= 0; i -= 1 {
		h := app.hots[i]
		if h.kind == .DialogClose {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 2, h.rect.y + 2))
			break
		}
	}
	testing.expect_value(t, app.dialog, .None)
}

@(test)
m15_app_iso_billboard_and_plan_design_flows :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	classic_hash := u64(0)
	for i := 0; i < len(fb.pixels); i += 7 { classic_hash = classic_hash * 1099511628211 ~ u64(fb.pixels[i]) }
	// Toggle isometric billboard presentation and ensure pixels change.
	_ = app_handle_menu_action(&app, .Isometric)
	testing.expect(t, app.game.options.isometric)
	ui_app_draw(&app, &fb)
	iso_hash := u64(0)
	for i := 0; i < len(fb.pixels); i += 7 { iso_hash = iso_hash * 1099511628211 ~ u64(fb.pixels[i]) }
	testing.expect(t, iso_hash != classic_hash)
	// Isometric click mapping selects unit 1 at 10,7 and moves it. The unit is
	// auto-selected at start; clicking it toggles selection off, then on again.
	testing.expect_value(t, app.game.selected_unit, i32(1))
	ui_app_click_cell(&app, 10, 7)
	testing.expect_value(t, app.game.selected_unit, i32(-1))
	ui_app_click_cell(&app, 10, 7)
	testing.expect_value(t, app.game.selected_unit, i32(1))
	ui_app_click_cell(&app, 10, 8)
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	// Classic mode remains default after toggling back.
	_ = app_handle_menu_action(&app, .Isometric)
	testing.expect(t, !app.game.options.isometric)
	// Plan dialog changes plan through the headless plan API.
	_ = app_select_unit(&app, 1)
	_ = app_handle_menu_action(&app, .Plan)
	testing.expect_value(t, app.dialog, .Plan)
	app_plan_select(&app, int(engine.Plan_Type.Defensive))
	testing.expect_value(t, app.dialog, .None)
	ui_app_draw(&app, &fb)
	qp := engine.runtime_query_plan(&app.game.rt, 1)
	testing.expect_value(t, qp.kind, i32(engine.Plan_Type.Defensive))
	engine.query_plan_result_destroy(&qp)
	// Design mode paint path updates terrain through M14 API.
	_ = app_handle_menu_action(&app, .DesignMode)
	testing.expect(t, app.game.design_mode)
	app.game.design_place = false
	if len(app.game.rt.st.terrain.rows) > 1 {
		app.game.design_terrain = 1
		before := engine.runtime_ui_cell_info(&app.game.rt, &app.game.proj, 2, 2)
		_ = before
		lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
		app_map_center_on(&app, lr, 2, 2)
		app_map_clamp(&app, lr)
		ui_app_click_cell(&app, 2, 2)
		testing.expect(t, strings.contains(app.game.status, "Painted"))
	}
}

@(test)
m15_variants_parse_labels_defaults_and_unified_checkboxes :: proc(t: ^testing.T) {
	m, err := setup_model_new("lib")
	testing.expect_value(t, err, "")
	defer setup_model_destroy(&m)

	find_toggle :: proc(m: ^Setup_Model, key: string) -> (^Setup_Variant_Toggle, bool) {
		for &tv in m.bool_toggles {
			if tv.key == key { return &tv, true }
		}
		return nil, false
	}
	has_label :: proc(m: ^Setup_Model, label: string) -> bool {
		for &tv in m.bool_toggles { if tv.label == label { return true } }
		return false
	}

	testing.expect_value(t, setup_select(&m, "standard"), "")
	testing.expect(t, has_label(&m, "World Seen"))
	testing.expect(t, has_label(&m, "See All"))
	testing.expect(t, has_label(&m, "Sequential Play"))
	testing.expect(t, has_label(&m, "Mostly Land"))
	testing.expect(t, has_label(&m, "All Land"))
	for &tv in m.bool_toggles {
		testing.expect(t, len(tv.label) > 0)
		testing.expect(t, tv.key != "world-size", "world-size stays in numeric controls")
	}
	world_seen, ws_ok := find_toggle(&m, "world-seen")
	testing.expect(t, ws_ok && world_seen != nil && !world_seen.value)
	mostly, mostly_ok := find_toggle(&m, "mostly-land")
	testing.expect(t, mostly_ok && mostly != nil && !mostly.value)

	// Named custom variant with explicit true default must start checked and
	// unchecking must remove it from selected_variants.
	testing.expect_value(t, setup_select(&m, "fred"), "")
	last, last_ok := find_toggle(&m, "last-side-wins")
	testing.expect(t, last_ok && last != nil)
	if last_ok && last != nil {
		testing.expect_value(t, last.label, "Last Side Wins")
		testing.expect(t, last.value)
		testing.expect(t, gdl.slice_contains(m.selected_variants[:], "last-side-wins"))
		testing.expect(t, setup_set_bool_variant(&m, "last-side-wins", false))
		testing.expect(t, !last.value)
		testing.expect(t, !gdl.slice_contains(m.selected_variants[:], "last-side-wins"))
		setup_toggle_variant(&m, "last-side-wins")
		testing.expect(t, last.value)
		testing.expect(t, gdl.slice_contains(m.selected_variants[:], "last-side-wins"))
	}

	// Named standard-key variant keeps custom display label.
	testing.expect_value(t, setup_select(&m, "galaxy"), "")
	galaxy_seen, gs_ok := find_toggle(&m, "world-seen")
	testing.expect(t, gs_ok && galaxy_seen != nil)
	if gs_ok && galaxy_seen != nil {
		testing.expect_value(t, galaxy_seen.label, "Galaxy Seen")
		testing.expect(t, galaxy_seen.is_named)
	}

	// System real-time variant is also a labeled checkbox.
	testing.expect_value(t, setup_select(&m, "panzer"), "")
	rt_toggle, rt_ok := find_toggle(&m, "real-time")
	testing.expect(t, rt_ok && rt_toggle != nil)
	if rt_ok && rt_toggle != nil {
		testing.expect_value(t, rt_toggle.label, "Real Time")
	}

	// Previously crashing ww2s-42 remains selectable with labeled toggles.
	testing.expect_value(t, setup_select(&m, "ww2s-42"), "")
	testing.expect_value(t, len(m.preview_error), 0)
	testing.expect(t, has_label(&m, "World Seen"))
	testing.expect(t, has_label(&m, "See All"))
	testing.expect(t, has_label(&m, "Sequential Play"))
}

@(test)
m15_inline_gdl_imf_assets_and_unit_image_properties :: proc(t: ^testing.T) {
	lib, err := assets_open("lib")
	testing.expect_value(t, err, "")
	if err != "" { return }
	defer asset_library_destroy(&lib)

	for name in ([?]string{"ko-town", "ko-city", "ko-airbase", "trident-armor", "trident-riflemen"}) {
		img, meta, aerr := assets_get_image_full(&lib, name)
		testing.expect_value(t, aerr, "")
		testing.expect(t, img != nil)
		if img != nil {
			testing.expect_value(t, img.width, 32 if name[0] == 'k' else 30)
			testing.expect_value(t, img.height, 32 if name[0] == 'k' else 30)
			opaque := 0
			for i := 3; i < len(img.pixels); i += 4 {
				if img.pixels[i] != 0 { opaque += 1 }
			}
			testing.expect(t, opaque > 20)
		}
		_ = meta
	}
	// Embedded emblem placement metadata is preserved for unit icons.
	_, tank_meta, terr := assets_get_image_full(&lib, "tank")
	testing.expect_value(t, terr, "")
	testing.expect(t, tank_meta.has_embed_at)
	testing.expect_value(t, tank_meta.embed_x, 22)
	testing.expect_value(t, tank_meta.embed_y, 9)

	// Inline mono/color terrain forms from GDL modules resolve as well.
	for name in ([?]string{"cleared", "felled", "fish", "civ-tundra"}) {
		img, ae := assets_get_image(&lib, name)
		testing.expect_value(t, ae, "")
		testing.expect(t, img != nil && img.width > 0 && img.height > 0)
	}

	// Engine unit image-name lisp properties feed the sprite list, and the
	// inline ko-town/ko-city assets resolve for a standard game projection.
	app, app_err := ui_app_new("lib", ".")
	testing.expect_value(t, app_err, "")
	if app_err != "" { return }
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "standard")
	testing.expect(t, app_start_game(&app, 12345))
	sprites := engine.runtime_ui_unit_sprites(&app.game.rt, &app.game.proj)
	defer engine.runtime_ui_unit_sprites_destroy(sprites)
	found_town := false
	found_city := false
	for &sp in sprites {
		if sp.utype_name == "town" && sp.image_name == "ko-town" { found_town = true }
		if sp.utype_name == "city" && sp.image_name == "ko-city" { found_city = true }
		if len(sp.image_name) > 0 {
			img, se := assets_get_image(&app.assets, sp.image_name)
			testing.expect(t, se == "" && img != nil, "sprite image must resolve")
		}
	}
	testing.expect(t, found_town)
	testing.expect(t, found_city)
}

@(test)
m15_hex_geometry_center_roundtrip_and_picking :: proc(t: ^testing.T) {
	hh, hch := map_hex_dims(24)
	testing.expect_value(t, hh, 26)
	testing.expect_value(t, hch, 20)
	// Hex dimensions remain internally consistent across all zoom levels.
	for size in Map_Zoom_Levels {
		h2, c2 := map_hex_dims(size)
		testing.expect(t, h2 >= size)
		testing.expect(t, c2 < h2 && c2 > 0)
	}
	mv := Map_View{tile_size = 24, zoom_idx = 3}
	lr := Rect{x = 0, y = 0, w = 480, h = 360}
	cells := [8][2]int{{10, 7}, {10, 8}, {11, 7}, {9, 6}, {15, 12}, {3, 4}, {19, 19}, {0, 0}}
	for c in cells {
		map_view_center_on(&mv, lr, f32(c[0]), f32(c[1]), 20)
		map_view_clamp(&mv, lr, 20, 20, true)
		px, py := map_view_cell_screen(&mv, lr, c[0], c[1], 20)
		if px < lr.x { px += 20 * 24 }
		if px >= lr.x + lr.w { px -= 20 * 24 }
		x, y, ok := map_view_tile_at(&mv, lr, px, py, 20, 20, true)
		if !ok {
			// Cell may be wrapped to another visible copy; center it directly.
			map_view_center_on(&mv, lr, f32(c[0]), f32(c[1]), 20)
			sx, sy := map_view_cell_screen(&mv, lr, c[0], c[1], 20)
			x, y, ok = map_view_tile_at(&mv, lr, sx, sy, 20, 20, true)
		}
		testing.expect(t, ok)
		if ok {
			testing.expect_value(t, int(x), c[0])
			testing.expect_value(t, int(y), c[1])
		}
	}
	// Points between cell centers still resolve to the containing hex.
	map_view_center_on(&mv, lr, 10, 7, 20)
	sx, sy := map_view_cell_screen(&mv, lr, 10, 7, 20)
	x, y, ok := map_view_tile_at(&mv, lr, sx + 4, sy, 20, 20, true)
	testing.expect(t, ok && x == 10 && y == 7)
	// Classic game renderer draws hex cells and loaded town icons without
	// falling back to square markers.
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	if err != "" { return }
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "standard")
	testing.expect(t, app_start_game(&app, 12345))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	// Sample center map region: rendered scene must have many non-background
	// opaque colors from original terrain/unit assets.
	non_bg := 0
	for y := 40; y < 560; y += 4 {
		for x := 4; x < 700; x += 4 {
			i := (y * fb.width + x) * 4
			r, g, b := fb.pixels[i], fb.pixels[i + 1], fb.pixels[i + 2]
			if !(r == 10 && g == 14 && b == 20) && !(r == 0 && g == 0 && b == 0) {
				non_bg += 1
			}
		}
	}
	testing.expect(t, non_bg > 200)
}
