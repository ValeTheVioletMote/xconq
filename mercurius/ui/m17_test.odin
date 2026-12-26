package ui

import "core:os"
import "core:strings"
import "core:testing"

import "mercurius:engine"

// M17 P0/P1 proof: structured action offers, target mode, and deterministic
// parity with the equivalent scripted command path.

@(test)
m17_action_offers_targeted_move_parity_cancel_and_end_turn :: proc(t: ^testing.T) {
	app1, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app1)
	app_setup_select_module(&app1, "duel")
	testing.expect(t, app_start_game(&app1, 12345))
	testing.expect(t, app_select_unit(&app1, 1))
	testing.expect(t, app1.game.offers_valid)

	move_idx := -1
	move_offer: engine.UI_Action_Offer
	for &o, i in app1.game.action_offers {
		if o.name == "move" {
			move_idx = i
			move_offer = o
			break
		}
	}
	testing.expect(t, move_idx >= 0)
	testing.expect(t, move_offer.available)
	testing.expect_value(t, move_offer.target_mode, engine.UI_Action_Target_Mode.Cell)

	targets := engine.runtime_ui_action_targets(&app1.game.rt, app1.game.viewer_side, 1,
		i32(engine.Action_Index.Move))
	defer delete(targets)
	has_108 := false
	for target in targets {
		if target.x == 10 && target.y == 8 { has_108 = true; break }
	}
	testing.expect(t, has_108)

	// Choose Move from the action list -> armed target mode, then click cell.
	app_game_action_click(&app1, move_idx)
	testing.expect_value(t, app1.game.target_kind, i32(engine.Action_Index.Move))
	testing.expect(t, app1.game.attack_mode == false)
	testing.expect(t, len(app1.game.targets) > 0)
	ui_app_click_cell(&app1, 10, 8)
	testing.expect(t, strings.contains(app1.game.status, "action-done"))
	testing.expect_value(t, app1.game.target_kind, i32(-1))
	q1 := engine.runtime_query_unit_for_side(&app1.game.rt, 1, 1)
	testing.expect(t, q1.found)
	testing.expect_value(t, q1.x, i32(10))
	testing.expect_value(t, q1.y, i32(8))

	// Same action through the legacy scripted command line must produce the
	// exact same authoritative state (including command log).
	app2, err2 := ui_app_new("lib", ".")
	testing.expect_value(t, err2, "")
	defer ui_app_destroy(&app2)
	app_setup_select_module(&app2, "duel")
	testing.expect(t, app_start_game(&app2, 12345))
	testing.expect(t, app_select_unit(&app2, 1))
	testing.expect(t, app_run_command(&app2, "(1 1 move 10 8 0)"))
	dump1 := engine.runtime_dump_full(&app1.game.rt)
	defer delete(dump1)
	dump2 := engine.runtime_dump_full(&app2.game.rt)
	defer delete(dump2)
	testing.expect(t, dump1 == dump2)

	// Cancel armed target mode with Escape.
	app_refresh_offers(&app1)
	for &o, i in app1.game.action_offers {
		if o.name == "move" && o.available {
			app_game_action_click(&app1, i)
			break
		}
	}
	testing.expect(t, app1.game.target_kind >= 0)
	_ = app_handle_event(&app1, ui_event_key_down(.Escape))
	testing.expect_value(t, app1.game.target_kind, i32(-1))
	testing.expect_value(t, len(app1.game.targets), 0)

	// End turn goes through the structured API and advances the turn.
	turn_before := engine.runtime_ui_turn_state(&app1.game.rt).turn
	app_end_turn(&app1)
	testing.expect(t, strings.contains(app1.game.status, "ok fin"))
	turn_after := engine.runtime_ui_turn_state(&app1.game.rt).turn
	testing.expect(t, turn_after > turn_before)
}

@(test)
m17_attack_target_mode_uses_visible_targets_and_structured_execution :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_attack.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect_value(t, app.game.viewer_side, i32(1))
	testing.expect(t, app_select_unit(&app, 3)) // side-1 tank at 4,2

	attack_offer_idx := -1
	for &o, i in app.game.action_offers {
		if o.name == "attack" {
			attack_offer_idx = i
			testing.expect(t, o.available)
			testing.expect_value(t, o.target_mode, engine.UI_Action_Target_Mode.Unit)
			break
		}
	}
	testing.expect(t, attack_offer_idx >= 0)
	testing.expect(t, app_choose_action(&app, "attack"))
	testing.expect_value(t, app.game.target_kind, i32(engine.Action_Index.Attack))
	testing.expect(t, app.game.attack_mode)

	found_enemy := false
	for target in app.game.targets {
		if target.unit_id == 4 { found_enemy = true; break }
	}
	testing.expect(t, found_enemy)

	// Invalid target cell leaves targeting armed with a readable reason.
	ui_app_click_cell(&app, 10, 10)
	testing.expect_value(t, app.game.target_kind, i32(engine.Action_Index.Attack))
	testing.expect(t, strings.contains(app.game.status, "No legal target"))

	// Valid visible enemy unit at 4,3 resolves and executes the attack.
	enemy := engine.runtime_query_unit_for_side(&app.game.rt, 1, 4)
	testing.expect(t, enemy.found)
	ui_app_click_cell(&app, enemy.x, enemy.y)
	testing.expect(t, strings.contains(app.game.status, "tries [attack"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect_value(t, app.game.target_kind, i32(-1))
	testing.expect(t, !app.game.attack_mode)

	// Next-unit cycling selects another owned unit deterministically.
	before_cycle := app.game.selected_unit
	app_cycle_own_unit(&app, 1)
	testing.expect(t, app.game.selected_unit > 0)
	testing.expect(t, app.game.selected_unit != before_cycle)
}

@(test)
m17_transport_enter_target_flow :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_transport.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m5_transport.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect_value(t, app.game.viewer_side, i32(1))
	testing.expect(t, app_select_unit(&app, 1)) // side-1 tank at 4,6

	enter_idx := -1
	for &o, i in app.game.action_offers {
		if o.name == "enter" {
			enter_idx = i
			testing.expect(t, o.available)
			testing.expect_value(t, o.target_mode, engine.UI_Action_Target_Mode.Unit)
			break
		}
	}
	testing.expect(t, enter_idx >= 0)
	testing.expect(t, app_choose_action(&app, "enter"))
	testing.expect_value(t, app.game.target_kind, i32(engine.Action_Index.Enter))
	barge := engine.runtime_query_unit_for_side(&app.game.rt, 1, 2)
	testing.expect(t, barge.found)
	ui_app_click_cell(&app, barge.x, barge.y)
	testing.expect(t, strings.contains(app.game.status, "tries [enter"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect_value(t, app.game.target_kind, i32(-1))
	transported := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 && int(u.transport_id) >= 0 { transported = true }
	}
	testing.expect(t, transported)
}

@(test)
m17_incremental_turn_stepping_parity :: proc(t: ^testing.T) {
	app_sync, err1 := ui_app_new("lib", ".")
	testing.expect_value(t, err1, "")
	defer ui_app_destroy(&app_sync)
	app_setup_select_module(&app_sync, "duel")
	testing.expect(t, app_start_game(&app_sync, 12345))

	app_inc, err2 := ui_app_new("lib", ".")
	testing.expect_value(t, err2, "")
	defer ui_app_destroy(&app_inc)
	app_set_incremental_turns(&app_inc, true)
	app_setup_select_module(&app_inc, "duel")
	testing.expect(t, app_start_game(&app_inc, 12345))
	steps := 0
	for engine.runtime_turn_loop_active(&app_inc.game.rt) && steps < 5000 {
		app_tick_turn(&app_inc)
		steps += 1
	}
	testing.expect(t, !engine.runtime_turn_loop_active(&app_inc.game.rt))
	d1 := engine.runtime_dump_full(&app_sync.game.rt)
	defer delete(d1)
	d2 := engine.runtime_dump_full(&app_inc.game.rt)
	defer delete(d2)
	testing.expect(t, d1 == d2)

	// End turn with incremental loop stepping must also match sync execution.
	app_end_turn(&app_sync)
	app_end_turn(&app_inc)
	steps = 0
	for engine.runtime_turn_loop_active(&app_inc.game.rt) && steps < 5000 {
		app_tick_turn(&app_inc)
		steps += 1
	}
	testing.expect(t, !engine.runtime_turn_loop_active(&app_inc.game.rt))
	d1b := engine.runtime_dump_full(&app_sync.game.rt)
	defer delete(d1b)
	d2b := engine.runtime_dump_full(&app_inc.game.rt)
	defer delete(d2b)
	testing.expect(t, d1b == d2b)
}

@(test)
m17_action_argument_wizards_economy_actions :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_economy.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect_value(t, app.game.viewer_side, i32(1))
	testing.expect(t, app_select_unit(&app, 1)) // factory at 3,3

	// Produce food: material choice list filtered to legal material, then numeric count.
	testing.expect(t, app_choose_action(&app, "produce"))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .ActionArgs)
	food_before := i64(0)
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 && len(u.supply) > 0 { food_before = u.supply[0] }
	}
	testing.expect(t, app_choose_arg_name(&app, "food"))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "1")
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)
	food_after := i64(0)
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 && len(u.supply) > 0 { food_after = u.supply[0] }
	}
	testing.expect(t, food_after != food_before)

	// Develop veteran via unit-type choice list.
	testing.expect(t, app_choose_action(&app, "develop"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "veteran"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)

	// Build the unfinished town chosen from the visible-unit list.
	testing.expect(t, app_choose_action(&app, "build"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "town"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)

	// Create-at recruit: unit-type choice, map cell collection, numeric altitude.
	unit_count_before := 0
	for &u in app.game.rt.st.units { if u.used && u.alive { unit_count_before += 1 } }
	testing.expect(t, app_choose_action(&app, "create-at"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "recruit"))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .None)
	ui_app_click_cell(&app, 3, 4)
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "0")
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)
	unit_count_after := 0
	for &u in app.game.rt.st.units { if u.used && u.alive { unit_count_after += 1 } }
	testing.expect(t, unit_count_after > unit_count_before)
}

@(test)
m17_research_topic_selection_dialog :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_research.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_research.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect(t, app_handle_menu_action(&app, .Research))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .ActionArgs)
	testing.expect(t, app_choose_arg_name(&app, "alpha"))
	testing.expect(t, !app.pending_active)
	testing.expect(t, strings.contains(app.game.status, "ok research"))
	side_slot := engine.m9_side_slot_by_id(&app.game.rt.st, 1)
	testing.expect(t, side_slot >= 0)
	alpha_idx := i32(-1)
	for &a, ai in app.game.rt.st.advances.rows {
		if a.name == "alpha" { alpha_idx = i32(ai) }
	}
	testing.expect(t, alpha_idx >= 0)
	advances := app.game.rt.st.sides[side_slot].advances
	testing.expect(t, int(alpha_idx) < len(advances))
	testing.expect(t, advances[alpha_idx] != 0)
}

@(test)
m17_file_browser_preferences_and_setup_ai_roles :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	app, err := ui_app_new("lib", tmp)
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	// Setup AI role cycling: mplayer -> ai -> none(CPU) -> human.
	if len(app.setup.players) > 1 {
		app.setup.selected_player = 1
		app.setup.players[1].human = false
		delete(app.setup.players[1].ai)
		app.setup.players[1].ai = strings.clone("mplayer")
		setup_cycle_ai(&app.setup)
		testing.expect_value(t, app.setup.players[1].ai, "ai")
		setup_cycle_ai(&app.setup)
		testing.expect_value(t, app.setup.players[1].ai, "")
		setup_cycle_ai(&app.setup)
		testing.expect(t, app.setup.players[1].human)
		setup_cycle_ai(&app.setup)
		testing.expect(t, !app.setup.players[1].human)
		testing.expect_value(t, app.setup.players[1].ai, "mplayer")
	}
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app_save_game_file(&app, "m17_browser.mrcs"))
	testing.expect(t, os.exists("out/mercurius/tmp/m17_browser.mrcs"))

	// File browser lists saves under the configured root and clicking fills path.
	testing.expect(t, app_handle_menu_action(&app, .Open))
	testing.expect_value(t, app.dialog, .Open)
	has_file := false
	for f in app.file_entries {
		if f == "m17_browser.mrcs" { has_file = true; break }
	}
	testing.expect(t, has_file)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	target_idx := -1
	for f, fi in app.file_entries { if f == "m17_browser.mrcs" { target_idx = fi; break } }
	testing.expect(t, target_idx >= 0)
	app.file_scroll = target_idx
	ui_app_draw(&app, &fb)
	clicked := false
	for h in app.hots {
		if h.kind == .FileEntry && h.label == "m17_browser.mrcs" {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
			clicked = true
			break
		}
	}
	testing.expect(t, clicked)
	testing.expect_value(t, app_text_string(&app), "m17_browser.mrcs")
	app_dialog_confirm(&app)
	testing.expect(t, app.game.has_rt)
	testing.expect_value(t, app.game.viewer_side, i32(1))

	// Preferences dialog interaction persists settings.
	testing.expect(t, app_handle_menu_action(&app, .Preferences))
	testing.expect_value(t, app.dialog, .Preferences)
	ui_app_draw(&app, &fb)
	pref_clicked := false
	for h in app.hots {
		if h.kind == .PrefAI {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
			pref_clicked = true
			break
		}
	}
	testing.expect(t, pref_clicked)
	testing.expect_value(t, app.pref_ai_passes, 2)
	app2, err2 := ui_app_new("lib", tmp)
	testing.expect_value(t, err2, "")
	defer ui_app_destroy(&app2)
	testing.expect_value(t, app2.pref_ai_passes, 2)
	// Restore default pref file state.
	app_pref_update(&app, .PrefAI)
	app_pref_update(&app, .PrefAI)
	testing.expect_value(t, app.pref_ai_passes, 1)
}
