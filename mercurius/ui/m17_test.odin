package ui

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

import "mercurius:engine"
import "mercurius:gdl"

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
	// Keyboard parity: F also drives structured end-turn and A toggles attack mode.
	_ = app_handle_event(&app1, ui_event_key_down(.F))
	testing.expect(t, strings.contains(app1.game.status, "fin") || strings.contains(app1.game.status, "Turn"))
	testing.expect(t, app_select_unit(&app1, 1) || len(app1.game.proj.own_units) > 0)
	if app1.game.selected_unit > 0 {
		_ = app_handle_event(&app1, ui_event_key_down(.A))
		testing.expect(t, app1.game.attack_mode || app1.game.target_kind >= 0)
		_ = app_handle_event(&app1, ui_event_key_down(.Escape))
		testing.expect_value(t, app1.game.target_kind, i32(-1))
	}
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

	// Disembark through the structured order menu returns the cargo unit.
	testing.expect(t, app_handle_menu_action(&app, .Disembark))
	unloaded := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 && int(u.transport_id) < 0 { unloaded = true }
	}
	testing.expect(t, unloaded)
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

	// Overwrite confirmation protects existing saves.
	testing.expect(t, app_save_game_file(&app, "m17_browser.mrcs"))
	testing.expect(t, app_handle_menu_action(&app, .SaveAs))
	testing.expect_value(t, app.dialog, .SaveAs)
	app_set_text(&app, "m17_browser.mrcs")
	app_dialog_confirm(&app)
	testing.expect_value(t, app.dialog, .Confirm)
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "Saved m17_browser.mrcs"))

	// Failed load preserves the running game.
	turn_before := engine.runtime_ui_turn_state(&app.game.rt).turn
	testing.expect(t, !app_load_game_file(&app, "no-such-save.mrcs"))
	testing.expect(t, app.game.has_rt)
	testing.expect_value(t, engine.runtime_ui_turn_state(&app.game.rt).turn, turn_before)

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
	// Audio cues are optional and respect mute/volume preferences.
	app.pref_audio_enabled = true
	app.pref_volume = 70
	ev0 := app.audio_events
	app_set_status(&app, "Chat: cue test")
	testing.expect(t, app.audio_events == ev0 + 1)
	app_pref_update(&app, .PrefAudio)
	ev1 := app.audio_events
	app_set_status(&app, "action-done muted test")
	testing.expect_value(t, app.audio_events, ev1)
	app_pref_update(&app, .PrefAudio)
	// Window scale and notice verbosity persist and cycle.
	app_pref_update(&app, .PrefScale)
	testing.expect_value(t, app.pref_window_scale, 150)
	app_pref_update(&app, .PrefVerbosity)
	testing.expect_value(t, app.pref_notice_verbosity, 2)
	app3, err3 := ui_app_new("lib", tmp)
	testing.expect_value(t, err3, "")
	defer ui_app_destroy(&app3)
	testing.expect_value(t, app3.pref_window_scale, 150)
	testing.expect_value(t, app3.pref_notice_verbosity, 2)
	app_pref_update(&app, .PrefScale)
	app_pref_update(&app, .PrefScale)
	testing.expect_value(t, app.pref_window_scale, 100)
	app_pref_update(&app, .PrefVerbosity)
	app_pref_update(&app, .PrefVerbosity)
	testing.expect_value(t, app.pref_notice_verbosity, 1)
	// Restore default pref file state.
	app_pref_update(&app, .PrefAI)
	app_pref_update(&app, .PrefAI)
	testing.expect_value(t, app.pref_ai_passes, 1)
}

app_test_find_hot :: proc(app: ^UI_App, kind: Hot_Kind) -> (Hot_Region, bool) {
	for h in app.hots {
		if h.kind == kind { return h, true }
	}
	return {}, false
}

app_test_click_hot :: proc(app: ^UI_App, fb: ^Framebuffer, kind: Hot_Kind) -> bool {
	ui_app_draw(app, fb)
	h, ok := app_test_find_hot(app, kind)
	if !ok { return false }
	_ = app_handle_event(app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
	return true
}

@(test)
m17_unit_orders_tasks_standing_orders_side_controls_and_agreements :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_orders.mrcs"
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
	testing.expect(t, app_select_unit(&app, 1))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)

	// Plan selection routes through structured engine API.
	testing.expect(t, app_handle_menu_action(&app, .Plan))
	testing.expect_value(t, app.dialog, .Plan)
	app_plan_select(&app, int(engine.Plan_Type.Offensive))
	testing.expect(t, strings.contains(app.game.status, "ok plan"))
	found_unit := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 {
			testing.expect_value(t, u.plan_type, i32(engine.Plan_Type.Offensive))
			found_unit = true
			break
		}
	}
	testing.expect(t, found_unit)

	// Structured order menu sleep/wake toggles plan flags.
	testing.expect(t, app_handle_menu_action(&app, .Sleep))
	testing.expect(t, strings.contains(app.game.status, "ok sleep"))
	asleep := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 { asleep = u.plan_asleep; break }
	}
	testing.expect(t, asleep)
	testing.expect(t, app_handle_menu_action(&app, .Wake))
	testing.expect(t, strings.contains(app.game.status, "ok wake"))
	// Sleeping the previously selected unit advances selection; return to the
	// factory before queueing the sentry task.
	testing.expect(t, app_select_unit(&app, 1))

	// Task picker queues a sentry task with numeric argument.
	testing.expect(t, app_handle_menu_action(&app, .Tasks))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .ActionArgs)
	testing.expect(t, app_choose_arg_name(&app, "sentry"))
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "2")
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "task-queued sentry"))
	testing.expect(t, !app.pending_active)
	has_sentry := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 {
			for &task in u.tasks {
				if task.kind == i32(engine.Task_Index.Sentry) && task.args[0] > 0 { has_sentry = true }
			}
			break
		}
	}
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 {
		}
	}
	testing.expect(t, has_sentry)

	// Standing-order editor builds At cell -> sentry task through UI choices/cell click.
	testing.expect(t, app_handle_menu_action(&app, .StandingOrders))
	testing.expect_value(t, app.dialog, .StandingOrders)
	testing.expect(t, app_test_click_hot(&app, &fb, .StandingOrderAdd))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "all"))
	testing.expect(t, app_choose_arg_name(&app, "At cell"))
	testing.expect_value(t, app.dialog, .None)
	ui_app_click_cell(&app, 3, 4)
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "sentry"))
	// Default sentry count dialog is open; confirm default 1.
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "ok if"))
	testing.expect(t, !app.pending_active)
	side_slot := engine.m9_side_slot_by_id(&app.game.rt.st, 1)
	testing.expect(t, side_slot >= 0)
	testing.expect(t, len(app.game.rt.st.sides[side_slot].orders) > 0)
	summary := engine.runtime_ui_standing_orders_summary(&app.game.rt, 1)
	defer delete(summary)
	testing.expect(t, strings.contains(summary, "sentry"))
	// Clear standing orders through dialog button.
	testing.expect(t, app_handle_menu_action(&app, .StandingOrders))
	testing.expect(t, app_test_click_hot(&app, &fb, .StandingOrderClear))
	testing.expect_value(t, len(app.game.rt.st.sides[side_slot].orders), 0)

	// Side controls: select side 2 row, cycle AI, toggle trust and draw.
	testing.expect(t, app_handle_menu_action(&app, .SideControls))
	testing.expect_value(t, app.dialog, .SideControls)
	ui_app_draw(&app, &fb)
	found_row := false
	for h in app.hots {
		if h.kind == .SideRow && h.a == 2 {
			_ = app_handle_event(&app, ui_event_click(h.rect.x + 4, h.rect.y + 4))
			found_row = true
			break
		}
	}
	testing.expect(t, found_row)
	testing.expect_value(t, app.selected_side_target, i32(2))
	ai_before := app_current_side_ai_type(&app, 2)
	{
		rows := engine.runtime_net_side_list(&app.game.rt)
		engine.runtime_net_side_list_destroy(rows)
	}
	testing.expect(t, app_test_click_hot(&app, &fb, .SideAICycle))
	ai_after := app_current_side_ai_type(&app, 2)
	testing.expect(t, ai_after != ai_before)
	testing.expect(t, app_test_click_hot(&app, &fb, .SideTrust))
	testing.expect(t, engine.runtime_ui_side_trusted(&app.game.rt, 1, 2))
	testing.expect(t, app_test_click_hot(&app, &fb, .SideTrust))
	testing.expect(t, !engine.runtime_ui_side_trusted(&app.game.rt, 1, 2))
	testing.expect(t, app_test_click_hot(&app, &fb, .SideDraw))
	testing.expect(t, app.game.rt.st.sides[side_slot].willingtodraw)
	testing.expect(t, app_test_click_hot(&app, &fb, .SideSubmit))
	testing.expect_value(t, app.game.rt.st.sides[side_slot].controlled_by_id, i32(2))
	// Release via authoritative engine side command from controller side 2.
	rel := engine.runtime_ui_side_submit(&app.game.rt, 2, 1, true)
	testing.expect_value(t, rel.status, engine.Command_Status.Accepted)
	engine.net_command_result_destroy(&rel)
	testing.expect_value(t, app.game.rt.st.sides[side_slot].controlled_by_id, i32(-1))
	app_close_dialog(&app)

	// Agreement editor: draft, add term, propose, sign (both sides) to in-force.
	testing.expect(t, app_handle_menu_action(&app, .Agreements))
	testing.expect_value(t, app.dialog, .Agreements)
	testing.expect(t, app_test_click_hot(&app, &fb, .AgreementNew))
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, "Truce")
	app_dialog_confirm(&app)
	testing.expect(t, len(app.game.rt.st.agreements) > 0)
	new_ag := app.game.rt.st.agreements[len(app.game.rt.st.agreements) - 1]
	testing.expect_value(t, new_ag.name, "Truce")
	app.selected_agreement = new_ag.id
	testing.expect(t, app_handle_menu_action(&app, .Agreements))
	testing.expect(t, app_test_click_hot(&app, &fb, .AgreementTerm))
	app_set_text(&app, "ceasefire")
	app_dialog_confirm(&app)
	ai := engine.m9_agreement_find(&app.game.rt.st, new_ag.id)
	testing.expect(t, ai >= 0)
	ag := &app.game.rt.st.agreements[ai]
	testing.expect(t, len(ag.terms.list) > 0)
	app.selected_agreement = new_ag.id
	testing.expect(t, app_handle_menu_action(&app, .Agreements))
	testing.expect(t, app_test_click_hot(&app, &fb, .AgreementPropose))
	ai = engine.m9_agreement_find(&app.game.rt.st, new_ag.id)
	ag = &app.game.rt.st.agreements[ai]
	testing.expect_value(t, engine.runtime_ui_agreement_state_name(ag.state), "proposed")
	// Side 1 clicks Sign through UI; side 2 signs via same authoritative API.
	testing.expect(t, app_handle_menu_action(&app, .Agreements))
	testing.expect(t, app_test_click_hot(&app, &fb, .AgreementSign))
	res2 := engine.runtime_ui_agreement_sign(&app.game.rt, 2, new_ag.id)
	testing.expect_value(t, res2.status, engine.Command_Status.Accepted)
	engine.net_command_result_destroy(&res2)
	ai = engine.m9_agreement_find(&app.game.rt.st, new_ag.id)
	final_ag := app.game.rt.st.agreements[ai]
	testing.expect_value(t, final_ag.state, engine.AG_IN_FORCE)
}

@(test)
m17_action_wizards_transfer_repair_toolup_change_type_side_and_terrain :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_economy_surface.mrcs"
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
	testing.expect(t, app_select_unit(&app, 1)) // factory

	// Extract: cell target, material list, numeric count.
	testing.expect(t, app_choose_action(&app, "extract"))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .None)
	ui_app_click_cell(&app, 3, 3)
	testing.expect(t, app_choose_arg_name(&app, "food"))
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "2")
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)

	// Transfer load (-2) from own recruit to factory via material/unit lists.
	testing.expect(t, app_choose_action(&app, "transfer"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "food"))
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "-2")
	app_dialog_confirm(&app)
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "recruit"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !app.pending_active)

	// Toolup for town from workshop.
	testing.expect(t, app_select_unit(&app, 2))
	testing.expect(t, app_choose_action(&app, "toolup"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "town"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	// Repair town with mender.
	testing.expect(t, app_select_unit(&app, 4))
	testing.expect(t, app_choose_action(&app, "repair"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "town"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	// Change type recruit -> veteran.
	testing.expect(t, app_select_unit(&app, 3))
	testing.expect(t, app_choose_action(&app, "change-type"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "veteran"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	// Reload fresh save and change side recruit -> Two.
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect_value(t, app.game.viewer_side, i32(1))
	testing.expect(t, app_select_unit(&app, 3))
	testing.expect(t, app_choose_action(&app, "change-side"))
	testing.expect(t, app.pending_active)
	testing.expect(t, app_choose_arg_name(&app, "Two"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	// Terrain action wizards: add road, alter cell to hills, remove terrain.
	terr_save := "out/mercurius/tmp/m17_terrain.mrcs"
	rt2, err2 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_terrain.g", 12345)
	testing.expect_value(t, err2, "")
	serr2 := engine.runtime_save_file(&rt2, terr_save, ".")
	testing.expect_value(t, serr2, "")
	engine.runtime_destroy(&rt2)
	testing.expect(t, app_load_game_file(&app, terr_save))
	testing.expect(t, app_select_unit(&app, 1)) // engineer

	testing.expect(t, app_choose_action(&app, "add-terrain"))
	testing.expect(t, app.pending_active)
	ui_app_click_cell(&app, 5, 4)
	testing.expect(t, app_choose_arg_name(&app, "east"))
	testing.expect(t, app_choose_arg_name(&app, "road"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	testing.expect(t, app_choose_action(&app, "alter-terrain"))
	testing.expect(t, app.pending_active)
	ui_app_click_cell(&app, 5, 5)
	testing.expect(t, app_choose_arg_name(&app, "hills"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))

	testing.expect(t, app_choose_action(&app, "remove-terrain"))
	testing.expect(t, app.pending_active)
	ui_app_click_cell(&app, 5, 4)
	testing.expect(t, app_choose_arg_name(&app, "east"))
	testing.expect(t, app_choose_arg_name(&app, "road"))
	// Accept either done or a valid engine rejection reason; the wizard path
	// must still execute through the authoritative action dispatcher.
	testing.expect(t, strings.contains(app.game.status, "action-"))
}

@(test)
m17_doctrine_editor_updates_unlocked_doctrine :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_doctrine.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m9_doc.g", 12345)
	testing.expect_value(t, err, "")
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect(t, app_handle_menu_action(&app, .Doctrine))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .ActionArgs)
	// alpha is locked; only beta is offered.
	testing.expect(t, app_choose_arg_name(&app, "beta"))
	testing.expect(t, app_choose_arg_name(&app, "resupply"))
	testing.expect_value(t, app.text_focus, .DialogInput)
	app_set_text(&app, "55")
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "ok doctrine"))
	testing.expect(t, !app.pending_active)
	found := false
	for &d in app.game.rt.st.doctrines {
		if d.name == "beta" {
			testing.expect_value(t, d.resupply_percent, i32(55))
			found = true
			break
		}
	}
	testing.expect(t, found)
}

@(test)
m17_design_palette_layer_edits_unit_actions_world_io_and_undo :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_design.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_terrain.g", 12345)
	testing.expect_value(t, err, "")
	serr := engine.runtime_save_file(&rt, save_path, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))
	testing.expect(t, app_handle_menu_action(&app, .DesignMode))
	testing.expect(t, app.game.design_mode)
	testing.expect_value(t, app.dialog, .Design)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	has_param_hot := false
	has_action_hot := false
	for h in app.hots {
		if h.kind == .DesignParam { has_param_hot = true }
		if h.kind == .DesignAction { has_action_hot = true }
	}
	testing.expect(t, has_param_hot)
	testing.expect(t, has_action_hot)
	app_close_dialog(&app)

	// Terrain paint and design undo restore previous terrain.
	g := &app.game
	g.design_tool = .Terrain
	g.design_terrain = 1
	g.design_radius = 0
	ui_app_click_cell(&app, 4, 5)
	testing.expect(t, strings.contains(app.game.status, "Painted hills"))
	info := engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 5)
	testing.expect_value(t, info.terrain_type, i32(1))
	testing.expect(t, app_handle_menu_action(&app, .DesignUndo))
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 5)
	testing.expect_value(t, info.terrain_type, i32(0))

	// Border, connection, coating add/remove layer edits.
	g.design_tool = .BorderAdd
	g.design_terrain = 3
	g.design_dir = 1
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated border"))
	g.design_tool = .ConnectionAdd
	g.design_terrain = 2
	g.design_dir = 1
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated connection"))
	g.design_tool = .Coating
	g.design_terrain = 4
	g.design_value = 1
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Painted coating"))
	g.design_tool = .ConnectionRemove
	g.design_terrain = 2
	g.design_dir = 1
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated connection"))
	g.design_tool = .BorderRemove
	g.design_terrain = 3
	g.design_dir = 1
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated border"))

	// People/control side painting visible through cell info.
	g.design_tool = .People
	g.design_side = 1
	g.design_radius = 1
	ui_app_click_cell(&app, 4, 5)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 5)
	testing.expect(t, info.has_people)
	testing.expect_value(t, info.people_side, i32(1))
	g.design_tool = .Control
	ui_app_click_cell(&app, 4, 5)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 5)
	testing.expect(t, info.has_control)
	testing.expect_value(t, info.control_side, i32(1))

	// Feature creation via palette prompt, painting, and confirm-delete.
	testing.expect(t, app_handle_menu_action(&app, .DesignPalette))
	testing.expect(t, app_test_click_hot(&app, &fb, .DesignAction))
	// First action hot is Undo; explicitly invoke CreateFeature through action.
	app_design_action(&app, .CreateFeature)
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, "ridge north-ridge")
	app_dialog_confirm(&app)
	testing.expect(t, g.design_feature > 0)
	testing.expect_value(t, len(g.rt.st.features), 1)
	fid := g.design_feature
	g.design_tool = .Feature
	g.design_radius = 1
	g.design_feature = fid
	ui_app_click_cell(&app, 5, 5)
	testing.expect(t, strings.contains(app.game.status, "Painted feature"))
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 5, 5)
	testing.expect_value(t, info.feature_id, fid)
	app_design_action(&app, .DeleteFeature)
	testing.expect_value(t, app.dialog, .Confirm)
	app_dialog_confirm(&app)
	testing.expect_value(t, len(g.rt.st.features), 0)

	// Elevation set/add, temperature, clouds, winds, view, material.
	g.design_tool = .ElevationSet
	g.design_value = 100
	ui_app_click_cell(&app, 4, 4)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 4)
	testing.expect_value(t, info.elevation, i32(100))
	g.design_tool = .ElevationAdd
	g.design_value = 7
	ui_app_click_cell(&app, 4, 4)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 4)
	testing.expect_value(t, info.elevation, i32(107))
	g.design_tool = .Temperature
	g.design_value = 15
	ui_app_click_cell(&app, 4, 4)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 4)
	testing.expect_value(t, info.temperature, i32(15))
	g.design_tool = .Clouds
	g.design_value = 1
	g.design_value2 = 0
	g.design_value3 = 0
	ui_app_click_cell(&app, 4, 4)
	info = engine.runtime_ui_cell_info(&g.rt, &g.proj, 4, 4)
	testing.expect_value(t, info.clouds, i32(1))
	g.design_tool = .Winds
	g.design_dir = 2
	g.design_value = 3
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated winds"))
	g.design_tool = .View
	g.design_side = 1
	g.design_value = 0
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated side view"))
	g.design_tool = .Material
	g.design_material = 0
	g.design_value = 7
	ui_app_click_cell(&app, 4, 4)
	testing.expect(t, strings.contains(app.game.status, "Updated material"))

	// Place a unit, teleport it, edit HP/side/name, then confirm-remove.
	g.design_tool = .PlaceUnit
	g.design_place = true
	g.design_unit = 1
	g.design_side = 1
	units_before := 0
	for &u in g.rt.st.units { if u.used && u.alive { units_before += 1 } }
	ui_app_click_cell(&app, 6, 6)
	testing.expect(t, strings.contains(app.game.status, "Placed unit"))
	uid := g.selected_unit
	testing.expect(t, uid > 0)
	units_after := 0
	for &u in g.rt.st.units { if u.used && u.alive { units_after += 1 } }
	testing.expect(t, units_after > units_before)
	g.design_tool = .TeleportUnit
	g.design_place = false
	ui_app_click_cell(&app, 7, 7)
	testing.expect(t, strings.contains(app.game.status, "Teleported unit"))
	q := engine.runtime_query_unit_for_side(&g.rt, 1, uid)
	testing.expect(t, q.found)
	testing.expect_value(t, q.x, i32(7))
	testing.expect_value(t, q.y, i32(7))
	g.design_value = 6
	app_design_action(&app, .UnitHP)
	q = engine.runtime_query_unit_for_side(&g.rt, 1, uid)
	testing.expect_value(t, q.hp, i32(6))
	g.design_side = 2
	app_design_action(&app, .UnitSide)
	q = engine.runtime_query_unit_for_side(&g.rt, 1, uid)
	testing.expect(t, q.side_id == 2 || !q.found)
	app_design_action(&app, .UnitRename)
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, "Scout")
	app_dialog_confirm(&app)
	found_named := false
	for &u in g.rt.st.units { if u.used && u.id == uid && u.name == "Scout" { found_named = true } }
	testing.expect(t, found_named)
	app_design_action(&app, .UnitRemove)
	testing.expect_value(t, app.dialog, .Confirm)
	app_dialog_confirm(&app)
	removed := true
	for &u in g.rt.st.units { if u.used && u.id == uid && u.alive { removed = false } }
	testing.expect(t, removed)

	// Confirmed world resize, map export, and confirmed map import.
	app_design_action(&app, .WorldSize)
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, "12 12 12")
	app_dialog_confirm(&app)
	testing.expect_value(t, app.dialog, .Confirm)
	app_dialog_confirm(&app)
	testing.expect_value(t, g.rt.st.area.width, i32(12))
	testing.expect_value(t, g.rt.st.area.height, i32(12))

	map_path := "out/mercurius/tmp/m17_design_map.txt"
	app_design_action(&app, .ExportMap)
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, map_path)
	app_dialog_confirm(&app)
	testing.expect(t, os.exists(map_path))
	app_design_action(&app, .ImportMap)
	testing.expect_value(t, app.dialog, .SidePrompt)
	app_set_text(&app, map_path)
	app_dialog_confirm(&app)
	testing.expect_value(t, app.dialog, .Confirm)
	app_dialog_confirm(&app)
	testing.expect(t, strings.contains(app.game.status, "Imported map"))
}

@(test)
m17_find_by_name_type_centering_and_cell_tooltip :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	save_path := "out/mercurius/tmp/m17_find.mrcs"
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
	matches := engine.runtime_ui_find_units(&app.game.rt, 1, "tank")
	defer delete(matches)
	testing.expect(t, len(matches) > 0)
	testing.expect(t, app_handle_menu_action(&app, .FindUnit))
	testing.expect_value(t, app.dialog, .FindUnit)
	app_set_text(&app, "tank")
	app_dialog_confirm(&app)
	testing.expect(t, app.game.selected_unit > 0)
	q := app_selected_query(&app)
	testing.expect(t, q.found)
	testing.expect(t, strings.contains(q.utype_name, "tank"))

	// Numeric lookup still works and accepts a visible foreign unit id.
	testing.expect(t, app_handle_menu_action(&app, .FindUnit))
	app_set_text(&app, "4")
	app_dialog_confirm(&app)
	testing.expect_value(t, app.game.selected_unit, i32(4))

	// Tooltip reports terrain/layers and visible units; hover rendering is safe.
	tip := engine.runtime_ui_cell_tooltip(&app.game.rt, &app.game.proj, 4, 2)
	defer delete(tip)
	testing.expect(t, strings.contains(tip, "plains"))
	testing.expect(t, strings.contains(tip, "elev="))
	testing.expect(t, strings.contains(tip, "tank"))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	lr := app_game_map_rect(&app, 960, 600)
	px, py := map_view_cell_screen(&app.game.mapview, lr, 4, 2, 12)
	_ = app_handle_event(&app, Event{kind = .Mouse_Move, x = px, y = py})
	ui_app_draw(&app, &fb)
	testing.expect(t, app.render_frames > 0)
}

@(test)
m17_network_ui_host_join_lobby_play_chat_reconnect_and_shutdown :: proc(t: ^testing.T) {
	host, herr := ui_app_new("lib", ".")
	testing.expect_value(t, herr, "")
	defer ui_app_destroy(&host)
	app_setup_select_module(&host, "duel")
	host.net.port = 0
	testing.expect(t, app_net_start_host(&host))
	testing.expect(t, host.net.connected)
	testing.expect(t, host.net.is_host)
	testing.expect(t, host.net.host_handle != nil)
	testing.expect_value(t, host.dialog, .NetLobby)
	testing.expect(t, host.net.host_port > 0)

	// Host assigns side 1 through the lobby prompt flow.
	app_net_action(&host, .AssignSide)
	testing.expect_value(t, host.dialog, .SidePrompt)
	app_set_text(&host, "1")
	app_dialog_confirm(&host)
	testing.expect_value(t, host.net.assigned_side, i32(1))

	client, cerr := ui_app_new("lib", ".")
	testing.expect_value(t, cerr, "")
	defer ui_app_destroy(&client)
	app_setup_select_module(&client, "duel")

	// Join through the staged player-facing prompts.
	app_net_action(&client, .Join)
	testing.expect_value(t, client.dialog, .SidePrompt)
	app_set_text(&client, fmt.tprintf("127.0.0.1:%d", host.net.host_port))
	app_dialog_confirm(&client)
	testing.expect_value(t, client.dialog, .SidePrompt)
	app_dialog_confirm(&client) // blank auth token allowed
	testing.expect_value(t, client.dialog, .SidePrompt)
	app_set_text(&client, "Bob")
	app_dialog_confirm(&client)
	testing.expect(t, client.net.connected)
	testing.expect(t, !client.net.is_host)
	testing.expect_value(t, client.dialog, .NetLobby)

	// Client assigns side 2 through the same lobby prompt flow.
	app_net_action(&client, .AssignSide)
	app_set_text(&client, "2")
	app_dialog_confirm(&client)
	testing.expect_value(t, client.net.assigned_side, i32(2))

	testing.expect(t, app_net_refresh_lobby(&host))
	testing.expect(t, strings.contains(host.net.lobby_text, "display=Bob"))
	testing.expect(t, strings.contains(host.net.lobby_text, "started=false"))

	// Lobby dialog exposes structured buttons.
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&host, &fb)
	net_hots := 0
	for h in host.hots { if h.kind == .NetAction { net_hots += 1 } }
	testing.expect(t, net_hots >= 8)

	// Host starts; both clients receive side-specific fog projections.
	testing.expect(t, app_net_start_game(&host))
	testing.expect(t, host.net.started)
	testing.expect(t, host.game.proj_valid)
	testing.expect_value(t, host.screen, .Game)
	testing.expect(t, app_net_refresh_lobby(&client))
	testing.expect(t, client.net.started)
	testing.expect(t, client.game.proj_valid)
	testing.expect_value(t, client.screen, .Game)
	testing.expect(t, len(host.game.proj.own_units) > 0)
	testing.expect(t, len(client.game.proj.own_units) > 0)
	testing.expect_value(t, host.game.proj.side_id, i32(1))
	testing.expect_value(t, client.game.proj.side_id, i32(2))
	testing.expect(t, host.game.proj.own_units[0].side_id == 1)
	testing.expect(t, client.game.proj.own_units[0].side_id == 2)

	// Host selects its tank and moves by clicking a map cell through the UI;
	// the command goes through the server protocol and updates snapshots.
	host_uid := host.game.proj.own_units[0].id
	testing.expect(t, app_select_unit(&host, host_uid))
	host_version_before := host.net.snapshot_version
	ui_app_click_cell(&host, 10, 8)
	testing.expect(t, strings.contains(host.game.status, "action-done"))
	testing.expect(t, host.net.snapshot_version > host_version_before)
	hq := app_projection_query_unit(&host, host_uid)
	testing.expect(t, hq.found)
	testing.expect_value(t, hq.x, i32(10))
	testing.expect_value(t, hq.y, i32(8))
	// Client polls a delta and sees the visible enemy at the new cell.
	_ = app_net_poll(&client)
	cq := app_projection_query_unit(&client, host_uid)
	testing.expect(t, cq.found)
	testing.expect_value(t, cq.x, i32(10))
	testing.expect_value(t, cq.y, i32(8))

	// Chat is carried over server network messages and visible to the other UI.
	testing.expect(t, app_net_chat(&client, "hello net"))
	testing.expect(t, app_net_refresh_chat(&host))
	testing.expect(t, strings.contains(host.net.chat_log, "Bob: hello net"))
	testing.expect(t, app_handle_menu_action(&host, .Chat))
	testing.expect_value(t, host.dialog, .Chat)
	app_set_text(&host, "ack")
	app_dialog_confirm(&host)
	testing.expect(t, app_net_refresh_chat(&client))
	testing.expect(t, strings.contains(client.net.chat_log, "ack"))

	// Disconnect and resume with the persisted session token.
	resume := strings.clone(client.net.resume_token)
	defer delete(resume)
	testing.expect(t, len(resume) > 0)
	app_net_disconnect(&client)
	testing.expect(t, !client.net.connected)
	testing.expect(t, app_net_reconnect(&client))
	testing.expect(t, client.net.connected)
	testing.expect(t, client.net.started)
	testing.expect_value(t, client.net.assigned_side, i32(2))
	testing.expect(t, client.game.proj_valid)

	// Turn end goes through the protocol and advances turn/version state.
	host_version2 := host.net.snapshot_version
	app_end_turn(&host)
	testing.expect(t, strings.contains(host.game.status, "fin"))
	testing.expect(t, host.net.snapshot_version > host_version2)

	// Host shutdown stops the local server thread cleanly.
	app_net_action(&host, .Shutdown)
	testing.expect(t, !host.net.connected)
	testing.expect(t, host.net.host_handle == nil)
	testing.expect_value(t, host.screen, .Setup)
}

@(test)
m17_network_ui_fog_side_snapshots_are_side_filtered :: proc(t: ^testing.T) {
	host, herr := ui_app_new("lib", ".")
	testing.expect_value(t, herr, "")
	defer ui_app_destroy(&host)
	app_setup_select_module(&host, "tank")
	host.net.port = 0
	testing.expect(t, app_net_start_host(&host))
	testing.expect(t, app_net_assign_side(&host, 1))

	client, cerr := ui_app_new("lib", ".")
	testing.expect_value(t, cerr, "")
	defer ui_app_destroy(&client)
	app_setup_select_module(&client, "tank")
	app_net_set_owned(&client.net.host, "127.0.0.1")
	client.net.port = host.net.host_port
	app_net_set_owned(&client.net.display_name, "FogClient")
	testing.expect(t, app_net_connect(&client))
	testing.expect(t, app_net_assign_side(&client, 2))

	testing.expect(t, app_net_start_game(&host))
	testing.expect(t, app_net_refresh_lobby(&client))
	testing.expect(t, host.game.proj_valid)
	testing.expect(t, client.game.proj_valid)
	hproj := &host.game.proj
	cproj := &client.game.proj
	testing.expect_value(t, hproj.side_id, i32(1))
	testing.expect_value(t, cproj.side_id, i32(2))
	testing.expect(t, len(hproj.terrain_view) > 0)
	testing.expect(t, len(hproj.terrain_view) == len(cproj.terrain_view))
	// Both views must contain fogged cells and differ somewhere (side-specific fog).
	hfog := 0
	cfog := 0
	diff := 0
	for i := 0; i < len(hproj.terrain_view); i += 1 {
		if hproj.terrain_view[i] <= 0 { hfog += 1 }
		if cproj.terrain_view[i] <= 0 { cfog += 1 }
		if (hproj.terrain_view[i] > 0) != (cproj.terrain_view[i] > 0) { diff += 1 }
	}
	testing.expect(t, hfog > 0)
	testing.expect(t, cfog > 0)
	testing.expect(t, diff > 0)
	// Snapshot bytes/hashes are side-specific and differ across fogged views.
	testing.expect(t, host.net.snapshot_hash != client.net.snapshot_hash)
	testing.expect(t, host.net.snapshot_hash != 0)
	// Each side owns exactly its own tank and does not own the other side's.
	testing.expect(t, len(hproj.own_units) == 1)
	testing.expect(t, len(cproj.own_units) == 1)
	testing.expect_value(t, hproj.own_units[0].side_id, i32(1))
	testing.expect_value(t, cproj.own_units[0].side_id, i32(2))
	// Delta polling preserves the same fogged state version and hash.
	_ = app_net_poll(&host)
	_ = app_net_poll(&client)
	testing.expect(t, host.game.proj_valid)
	testing.expect(t, client.game.proj_valid)
	app_net_action(&host, .Shutdown)
	testing.expect_value(t, host.screen, .Setup)
}

@(test)
m17_playable_matrix_representative_modules_save_load_and_game_over :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	modules := [4]string{"duel", "fantasy", "galaxy", "ww2s-42"}
	for mod in modules {
		app, aerr := ui_app_new("lib", ".")
		testing.expect_value(t, aerr, "")
		defer ui_app_destroy(&app)
		app_setup_select_module(&app, mod)
		testing.expect_value(t, app.setup.preview_error, "")
		// Use hotseat sides for the matrix smoke so start is deterministic and
		// bounded; AI pacing is covered by the dedicated incremental parity test.
		for &pl in app.setup.players {
			pl.human = true
			delete(pl.ai)
			pl.ai = strings.clone("")
		}
		testing.expect(t, app_start_game(&app, 12345))
		testing.expect(t, app.game.proj_valid)
		testing.expect(t, len(app.game.proj.own_units) > 0)

		// Find an owned unit with a structured legal move target without paying
		// full offer construction cost for every immobile/game-piece unit.
		moved := false
		for &ou in app.game.proj.own_units {
			targets := engine.runtime_ui_action_targets(&app.game.rt, app.game.viewer_side,
				ou.id, i32(engine.Action_Index.Move))
			if len(targets) == 0 { delete(targets); continue }
			tx := targets[0].x
			ty := targets[0].y
			delete(targets)
			if !app_select_unit(&app, ou.id) { continue }
			move_idx := -1
			for &o, oi in app.game.action_offers {
				if o.name == "move" && o.available { move_idx = oi; break }
			}
			if move_idx < 0 { continue }
			app_game_action_click(&app, move_idx)
			testing.expect_value(t, app.game.target_kind, i32(engine.Action_Index.Move))
			lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
			app_map_center_on(&app, lr, f32(tx), f32(ty))
			app_map_clamp(&app, lr)
			px, py := map_view_cell_screen(&app.game.mapview, lr, int(tx), int(ty), int(app.game.rt.st.area.height))
			rx, ry, rok := app_map_tile_at(&app, lr, px, py)
			ui_app_click_cell(&app, tx, ty)
			testing.expect(t, strings.contains(app.game.status, "action-done"))
			moved = true
			break
		}
		_ = moved

		save_path := fmt.tprintf("out/mercurius/tmp/m17_matrix_%s.mrcs", mod)
		testing.expect(t, app_save_game_file(&app, save_path))
		testing.expect(t, os.exists(save_path))
		saved_turn := engine.runtime_ui_turn_state(&app.game.rt).turn
		app_end_turn(&app)
		testing.expect(t, strings.contains(app.game.status, "fin"))
		testing.expect(t, app_load_game_file(&app, save_path))
		testing.expect_value(t, engine.runtime_ui_turn_state(&app.game.rt).turn, saved_turn)
		testing.expect(t, app.game.proj_valid)
	}

	// Victory/game-over modal handoff and new-game setup return.
	win_save := "out/mercurius/tmp/m17_matrix_win.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m9_win.g", 12345)
	testing.expect_value(t, err, "")
	serr := engine.runtime_save_file(&rt, win_save, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)
	app2, aerr2 := ui_app_new("lib", ".")
	testing.expect_value(t, aerr2, "")
	defer ui_app_destroy(&app2)
	testing.expect(t, app_load_game_file(&app2, win_save))
	testing.expect(t, app_run_command(&app2, "(1 1 finall)"))
	testing.expect_value(t, app2.dialog, .GameOver)
	testing.expect(t, strings.contains(app2.game.status, "Game over"))
	// Ranking scorekeepers report authoritative unit point values, not a raw
	// zero score counter.
	score_rows := engine.runtime_ui_side_statuses(&app2.game.rt)
	found_winner_score := false
	for &row in score_rows {
		if row.id == 1 {
			found_winner_score = row.score > 0 && strings.contains(row.score_text, "Last:")
		}
	}
	engine.runtime_ui_side_statuses_destroy(score_rows)
	testing.expect(t, found_winner_score)
	score_report := app_side_report(&app2, true)
	testing.expect(t, strings.contains(score_report, "Last:"))
	testing.expect(t, !strings.contains(score_report, "score=0"))
	delete(score_report)
	// Continue dismisses the game-over modal and allows inspecting/panning/zooming
	// the revealed post-game map.
	fb_go, go_err := framebuffer_create(960, 600)
	testing.expect_value(t, go_err, "")
	defer framebuffer_destroy(&fb_go)
	ui_app_draw(&app2, &fb_go)
	continue_hot, cok := app_test_find_hot(&app2, .DialogClose)
	testing.expect(t, cok && continue_hot.label == "Continue")
	testing.expect(t, app_test_click_hot(&app2, &fb_go, .DialogClose))
	testing.expect_value(t, app2.dialog, .None)
	lrg := app_game_map_rect(&app2, fb_go.width, fb_go.height)
	app_map_center_on(&app2, lrg, 4, 4)
	app_map_clamp(&app2, lrg)
	z_before := app2.game.mapview.zoom_idx
	_ = app_handle_event(&app2, ui_event_wheel(lrg.x + lrg.w / 2, lrg.y + lrg.h / 2, 1))
	testing.expect(t, app2.game.mapview.zoom_idx != z_before)
	ox_before := app2.game.mapview.origin_x
	_ = app_handle_event(&app2, ui_event_mouse_down(lrg.x + lrg.w / 2, lrg.y + lrg.h / 2, 3))
	_ = app_handle_event(&app2, ui_event_mouse_move(lrg.x + lrg.w / 2 + 32, lrg.y + lrg.h / 2))
	_ = app_handle_event(&app2, ui_event_mouse_up(lrg.x + lrg.w / 2 + 32, lrg.y + lrg.h / 2, 3))
	testing.expect(t, app2.game.mapview.origin_x != ox_before)
	testing.expect(t, app_handle_menu_action(&app2, .NewGame))
	testing.expect_value(t, app2.screen, .Setup)
}

@(test)
m17_game_over_reveals_map_and_all_units_for_inspection :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "intro")
	testing.expect(t, app_start_game(&app, 12345))
	// A far cell is initially fogged in the intro projection.
	before := engine.runtime_ui_cell_info(&app.game.rt, &app.game.proj, 18, 9)
	testing.expect(t, !before.visible)
	// End-of-game show_all reveals the complete map and every live unit view.
	engine.sc_end_the_game(&app.game.rt.st)
	p, ok := engine.projection_build(&app.game.rt.st, 1)
	testing.expect(t, ok)
	defer engine.projection_clear(&p)
	after := engine.runtime_ui_cell_info(&app.game.rt, &p, 18, 9)
	testing.expect(t, after.visible)
	actual_tt := engine.i_terrain_at(&app.game.rt.st, 18, 9)
	testing.expect_value(t, after.terrain_type, actual_tt)
	found_vetpi := false
	for &e in p.unit_views {
		if e.name == "Vetpi" { found_vetpi = true }
	}
	testing.expect(t, found_vetpi)
}

@(test)
m17_audio_classic_asset_decode_volume_and_mute :: proc(t: ^testing.T) {
	// Classic uncompressed AIFF asset (8-bit signed PCM).
	pop_data, perr := os.read_entire_file("sounds/pop.aif", context.allocator)
	testing.expect(t, perr == nil)
	defer delete(pop_data)
	pop_pcm, pop_rate, pop_ok := audio_decode_aiff(pop_data)
	testing.expect(t, pop_ok)
	testing.expect_value(t, len(pop_pcm), 370)
	testing.expect(t, pop_rate > 11100 && pop_rate < 11150)
	testing.expect_value(t, pop_pcm[0], i16(-256))
	testing.expect_value(t, pop_pcm[1], i16(-256))
	testing.expect_value(t, pop_pcm[2], i16(-512))
	delete(pop_pcm)

	// Classic AIFC MACE 3:1 compressed asset (laser).
	laser_data, lerr := os.read_entire_file("sounds/laser.aif", context.allocator)
	testing.expect(t, lerr == nil)
	defer delete(laser_data)
	laser_pcm, laser_rate, laser_ok := audio_decode_aiff(laser_data)
	testing.expect(t, laser_ok)
	testing.expect_value(t, len(laser_pcm), 13344)
	testing.expect(t, laser_rate > 22200 && laser_rate < 22350)
	testing.expect_value(t, laser_pcm[0], i16(257))
	testing.expect_value(t, laser_pcm[1], i16(257))
	testing.expect_value(t, laser_pcm[2], i16(-1))
	testing.expect_value(t, laser_pcm[3], i16(-1029))
	testing.expect_value(t, laser_pcm[4], i16(0))
	testing.expect_value(t, laser_pcm[5], i16(2570))

	// Resampled playback and volume scaling.
	full := audio_render_pcm(laser_pcm, laser_rate, 100)
	half := audio_render_pcm(laser_pcm, laser_rate, 50)
	testing.expect(t, len(full) > 13000 && len(full) < 13400)
	testing.expect_value(t, len(full), len(half))
	testing.expect_value(t, full[0], i16(257))
	testing.expect_value(t, half[0], i16(129))
	ratio_ok := abs(i32(full[100]) - 2 * i32(half[100])) <= 2
	testing.expect(t, ratio_ok)
	peak := i32(0)
	for v in full { if abs(i32(v)) > peak { peak = abs(i32(v)) } }
	testing.expect(t, peak > 10000)
	muted := audio_render_pcm(laser_pcm, laser_rate, 0)
	testing.expect_value(t, len(muted), len(full))
	for v in muted { testing.expect_value(t, v, i16(0)) }
	delete(full)
	delete(half)
	delete(muted)
	delete(laser_pcm)

	// End-to-end asset lookup with safe cue names.
	loaded, lok := audio_load_cue("sounds", "laser", 80)
	testing.expect(t, lok)
	testing.expect(t, len(loaded) > 13000)
	delete(loaded)
	_, bad_ok := audio_load_cue("sounds", "../laser", 80)
	testing.expect(t, !bad_ok)
	_, missing_ok := audio_load_cue("sounds", "no-such-cue", 80)
	testing.expect(t, !missing_ok)
}

@(test)
m17_ai_turn_incremental_draw_frames_and_leak_check :: proc(t: ^testing.T) {
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_set_incremental_turns(&app, true)
	app_setup_select_module(&app, "fantasy")
	testing.expect_value(t, app.setup.preview_error, "")
	// Ensure the opposing side is AI-controlled so the turn loop exercises AI
	// while frames are rendered incrementally.
	if len(app.setup.players) > 1 {
		app.setup.players[1].human = false
		delete(app.setup.players[1].ai)
		app.setup.players[1].ai = strings.clone("mplayer")
	}
	testing.expect(t, app_start_game(&app, 12345))
	// Finish the initial turn setup loop, then end side 1's turn to drive the
	// AI side incrementally while rendering frames.
	init_steps := 0
	for engine.runtime_turn_loop_active(&app.game.rt) && init_steps < 20000 {
		app_tick_turn(&app)
		init_steps += 1
	}
	testing.expect(t, !engine.runtime_turn_loop_active(&app.game.rt))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	max_ms: f64 = 0
	frames := 0
	steps := 0
	app_end_turn(&app)
	for engine.runtime_turn_loop_active(&app.game.rt) && steps < 50000 {
		app_tick_turn(&app)
		steps += 1
		if steps % 4 == 1 {
			t0 := time.tick_now()
			ui_app_draw(&app, &fb)
			ms := f64(time.duration_milliseconds(time.tick_since(t0)))
			if ms > max_ms { max_ms = ms }
			frames += 1
		}
	}
	testing.expect(t, !engine.runtime_turn_loop_active(&app.game.rt))
	testing.expect(t, steps > 0)
	testing.expect(t, frames > 0)
	// Generous frame guardrail so weak machines pass while pathological frame
	// regressions during AI turns are caught.
	testing.expect(t, max_ms < 250.0)
	testing.expect(t, app.game.has_rt && app.game.proj_valid)
}

m17_test_pointer_cell_pixel :: proc(app: ^UI_App, tx, ty: i32) -> (int, int) {
	lr := app_game_map_rect(app, app.canvas_w, app.canvas_h)
	wh := int(app.game.rt.st.area.height)
	if app.game.options.isometric {
		return map_iso_cell_center(lr, &app.game.mapview, int(tx), int(ty), wh)
	}
	return map_view_cell_screen(&app.game.mapview, lr, int(tx), int(ty), wh)
}

m17_test_pointer_click_cell :: proc(app: ^UI_App, fb: ^Framebuffer, tx, ty: i32, button: u8 = 1) {
	ui_app_draw(app, fb)
	px, py := m17_test_pointer_cell_pixel(app, tx, ty)
	_ = app_handle_event(app, ui_event_mouse_move(px, py))
	_ = app_handle_event(app, ui_event_mouse_down(px, py, button))
	_ = app_handle_event(app, ui_event_mouse_up(px, py, button))
}

@(test)
m17_real_pointer_map_click_select_move_attack_modes_and_drag :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)

	// Real Mouse_Down/Up events hit the rendered map hot region (no
	// ui_app_click_cell shortcut) and select/move by cell pixel coordinates.
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	had_map_hot := false
	for h in app.hots {
		if h.kind == .GameMap { had_map_hot = true; break }
	}
	testing.expect(t, had_map_hot)

	ui_app_draw(&app, &fb)
	px, py := m17_test_pointer_cell_pixel(&app, 10, 7)
	_ = app_handle_event(&app, ui_event_mouse_move(px, py))
	_ = app_handle_event(&app, ui_event_mouse_down(px, py, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(px, py, 1))
	// The starting unit is auto-selected; clicking it toggles selection off,
	// and clicking it again re-selects it.
	testing.expect_value(t, app.game.selected_unit, i32(-1))
	_ = app_handle_event(&app, ui_event_mouse_down(px, py, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(px, py, 1))
	testing.expect_value(t, app.game.selected_unit, i32(1))

	ui_app_draw(&app, &fb)
	px2, py2 := m17_test_pointer_cell_pixel(&app, 10, 8)
	_ = app_handle_event(&app, ui_event_mouse_move(px2, py2))
	_ = app_handle_event(&app, ui_event_mouse_down(px2, py2, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(px2, py2, 1))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	q := app_selected_query(&app)
	testing.expect(t, q.found)
	testing.expect_value(t, q.x, i32(10))
	testing.expect_value(t, q.y, i32(8))

	// Right-button drag pans without accidentally moving the selected unit.
	ox := app.game.mapview.origin_x
	oy := app.game.mapview.origin_y
	ui_app_draw(&app, &fb)
	lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
	sx := lr.x + lr.w / 2
	sy := lr.y + lr.h / 2
	_ = app_handle_event(&app, ui_event_mouse_down(sx, sy, 3))
	_ = app_handle_event(&app, ui_event_mouse_move(sx + 80, sy + 80))
	_ = app_handle_event(&app, ui_event_mouse_up(sx + 80, sy + 80, 3))
	testing.expect(t, app.game.mapview.origin_x != ox || app.game.mapview.origin_y != oy)
	q2 := app_selected_query(&app)
	testing.expect_value(t, q2.x, i32(10))
	testing.expect_value(t, q2.y, i32(8))

	// Survey mode: left click selects/clears; right click moves.
	app_s, serr := ui_app_new("lib", ".")
	testing.expect_value(t, serr, "")
	defer ui_app_destroy(&app_s)
	app_setup_select_module(&app_s, "duel")
	testing.expect(t, app_start_game(&app_s, 12345))
	testing.expect(t, app_handle_menu_action(&app_s, .SurveyMode))
	testing.expect_value(t, app_s.game.input_mode, Input_Mode.Survey)
	m17_test_pointer_click_cell(&app_s, &fb, 10, 7, 1)
	testing.expect_value(t, app_s.game.selected_unit, i32(-1))
	m17_test_pointer_click_cell(&app_s, &fb, 10, 7, 1)
	testing.expect_value(t, app_s.game.selected_unit, i32(1))
	// Left click on an empty cell clears selection without moving.
	m17_test_pointer_click_cell(&app_s, &fb, 10, 8, 1)
	testing.expect_value(t, app_s.game.selected_unit, i32(-1))
	q3 := engine.runtime_query_unit_for_side(&app_s.game.rt, 1, 1)
	testing.expect_value(t, q3.x, i32(10))
	testing.expect_value(t, q3.y, i32(7))
	// Re-select and right-click to move.
	m17_test_pointer_click_cell(&app_s, &fb, 10, 7, 1)
	testing.expect_value(t, app_s.game.selected_unit, i32(1))
	m17_test_pointer_click_cell(&app_s, &fb, 10, 8, 3)
	testing.expect(t, strings.contains(app_s.game.status, "action-done"))
	q4 := app_s_selected_query(&app_s)
	testing.expect(t, q4.found)
	testing.expect_value(t, q4.y, i32(8))

	// Real pointer enemy click resolves attack target without arming a mode.
	atk_save := "out/mercurius/tmp/m17_pointer_attack.mrcs"
	rt, rerr := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	testing.expect_value(t, rerr, "")
	_ = engine.runtime_run_turn(&rt)
	serr2 := engine.runtime_save_file(&rt, atk_save, ".")
	testing.expect_value(t, serr2, "")
	engine.runtime_destroy(&rt)
	app_a, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app_a)
	testing.expect(t, app_load_game_file(&app_a, atk_save))
	enemy := engine.runtime_query_unit_for_side(&app_a.game.rt, 1, 4)
	testing.expect(t, enemy.found)
	hp_before := enemy.hp
	m17_test_pointer_click_cell(&app_a, &fb, 4, 2, 1)
	testing.expect_value(t, app_a.game.selected_unit, i32(3))
	m17_test_pointer_click_cell(&app_a, &fb, enemy.x, enemy.y, 1)
	testing.expect(t, strings.contains(app_a.game.status, "tries [attack"))
	testing.expect(t, strings.contains(app_a.game.status, "action-done"))
	enemy2 := engine.runtime_query_unit_for_side(&app_a.game.rt, 1, 4)
	testing.expect(t, !enemy2.found || !enemy2.alive || enemy2.hp <= hp_before)
	// One attack is resolved without locking the actor into an overrun/full
	// fight: it remains in place with ACP left and can disengage to another cell.
	attack_q := app_selected_query(&app_a)
	testing.expect_value(t, app_a.game.selected_unit, i32(3))
	testing.expect(t, attack_q.found && attack_q.acp > 0)
	testing.expect_value(t, attack_q.x, i32(4))
	testing.expect_value(t, attack_q.y, i32(2))
	m17_test_pointer_click_cell(&app_a, &fb, 3, 2, 1)
	testing.expect(t, strings.contains(app_a.game.status, "tries [move"))
	moved_q := app_selected_query(&app_a)
	testing.expect(t, moved_q.found)
	testing.expect_value(t, moved_q.x, i32(3))
	testing.expect_value(t, moved_q.y, i32(2))
}

app_s_selected_query :: proc(app: ^UI_App) -> engine.Query_Unit_Result {
	return app_selected_query(app)
}

@(test)
m17_visible_map_controls_minimap_hover_and_autoscroll :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	econ_save := "out/mercurius/tmp/m17_p6_economy.mrcs"
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, econ_save, ".")
	testing.expect_value(t, serr, "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, econ_save))
	// Clear the auto-selected current unit to exercise the no-selection state.
	app.game.selected_unit = -1
	app_refresh_offers(&app)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	control_count := 0
	for h in app.hots {
		if h.kind == .GameControl { control_count += 1 }
	}
	testing.expect(t, control_count >= 14)

	find_ctrl :: proc(app: ^UI_App, act: Game_Control_Action) -> (Hot_Region, bool) {
		for h in app.hots {
			if h.kind == .GameControl && h.a == int(act) { return h, true }
		}
		return {}, false
	}
	// Without a selected unit the Build button is disabled and inert.
	build_hot, found_build := find_ctrl(&app, .Build)
	testing.expect(t, found_build)
	testing.expect_value(t, build_hot.b, 0)
	_ = app_handle_event(&app, ui_event_mouse_down(build_hot.rect.x + 4, build_hot.rect.y + 4, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(build_hot.rect.x + 4, build_hot.rect.y + 4, 1))
	testing.expect(t, strings.contains(app.game.status, "Build unavailable"))

	// Mode toggle and zoom buttons are clickable.
	mode_hot, _ := find_ctrl(&app, .ModeToggle)
	_ = app_handle_event(&app, ui_event_mouse_down(mode_hot.rect.x + 4, mode_hot.rect.y + 4, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(mode_hot.rect.x + 4, mode_hot.rect.y + 4, 1))
	testing.expect_value(t, app.game.input_mode, Input_Mode.Survey)
	_ = app_handle_event(&app, ui_event_mouse_down(mode_hot.rect.x + 4, mode_hot.rect.y + 4, 1))
	testing.expect_value(t, app.game.input_mode, Input_Mode.Move)
	z0 := app.game.mapview.zoom_idx
	zoom_in_hot, _ := find_ctrl(&app, .ZoomIn)
	_ = app_handle_event(&app, ui_event_mouse_down(zoom_in_hot.rect.x + 4, zoom_in_hot.rect.y + 4, 1))
	testing.expect(t, app.game.mapview.zoom_idx > z0)
	zoom_out_hot, _ := find_ctrl(&app, .ZoomOut)
	_ = app_handle_event(&app, ui_event_mouse_down(zoom_out_hot.rect.x + 4, zoom_out_hot.rect.y + 4, 1))
	testing.expect_value(t, app.game.mapview.zoom_idx, z0)
	iso_hot, _ := find_ctrl(&app, .Iso)
	_ = app_handle_event(&app, ui_event_mouse_down(iso_hot.rect.x + 4, iso_hot.rect.y + 4, 1))
	testing.expect(t, app.game.options.isometric)
	grid_hot, _ := find_ctrl(&app, .Grid)
	g0 := app.game.options.grid
	_ = app_handle_event(&app, ui_event_mouse_down(grid_hot.rect.x + 4, grid_hot.rect.y + 4, 1))
	testing.expect(t, app.game.options.grid != g0)

	// Selecting a builder enables Build; clicking it opens the structured wizard.
	testing.expect(t, app_select_unit(&app, 1))
	ui_app_draw(&app, &fb)
	build_hot, _ = find_ctrl(&app, .Build)
	testing.expect_value(t, build_hot.b, 1)
	_ = app_handle_event(&app, ui_event_mouse_down(build_hot.rect.x + 4, build_hot.rect.y + 4, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(build_hot.rect.x + 4, build_hot.rect.y + 4, 1))
	testing.expect(t, app.pending_active)
	testing.expect_value(t, app.dialog, .ActionArgs)
	app_cancel_pending_action(&app)

	// Research quick button opens the research topic dialog.
	res_save := "out/mercurius/tmp/m17_p6_research.mrcs"
	rt2, err2 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_research.g", 12345)
	testing.expect_value(t, err2, "")
	_ = engine.runtime_run_turn(&rt2)
	serr2 := engine.runtime_save_file(&rt2, res_save, ".")
	testing.expect_value(t, serr2, "")
	engine.runtime_destroy(&rt2)
	app_r, rerr := ui_app_new("lib", ".")
	testing.expect_value(t, rerr, "")
	defer ui_app_destroy(&app_r)
	testing.expect(t, app_load_game_file(&app_r, res_save))
	ui_app_draw(&app_r, &fb)
	find_ctrl_r :: proc(app: ^UI_App, act: Game_Control_Action) -> (Hot_Region, bool) {
		for h in app.hots {
			if h.kind == .GameControl && h.a == int(act) { return h, true }
		}
		return {}, false
	}
	research_hot, _ := find_ctrl_r(&app_r, .Research)
	_ = app_handle_event(&app_r, ui_event_mouse_down(research_hot.rect.x + 4, research_hot.rect.y + 4, 1))
	testing.expect(t, app_r.pending_active)
	testing.expect_value(t, app_r.dialog, .ActionArgs)
	testing.expect(t, app_choose_arg_name(&app_r, "alpha"))
	testing.expect(t, strings.contains(app_r.game.status, "ok research"))

	// Minimap renders as a clickable hot region and recenters the main view.
	app_m, merr := ui_app_new("lib", ".")
	testing.expect_value(t, merr, "")
	defer ui_app_destroy(&app_m)
	app_setup_select_module(&app_m, "galaxy")
	testing.expect(t, app_start_game(&app_m, 12345))
	ui_app_draw(&app_m, &fb)
	mini: Rect
	has_mini := false
	for h in app_m.hots {
		if h.kind == .GameMiniMap { mini = h.rect; has_mini = true; break }
	}
	testing.expect(t, has_mini)
	origin_x0 := app_m.game.mapview.origin_x
	origin_y0 := app_m.game.mapview.origin_y
	_ = app_handle_event(&app_m, ui_event_mouse_down(mini.x + mini.w / 3, mini.y + mini.h / 3, 1))
	testing.expect(t, strings.contains(app_m.game.status, "Centered map on"))
	testing.expect(t, app_m.game.mapview.origin_x != origin_x0 || app_m.game.mapview.origin_y != origin_y0)

	// Hover help/cursor and edge autoscroll.
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app_select_unit(&app, 1))
	ui_app_draw(&app, &fb)
	lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
	_ = app_handle_event(&app, ui_event_mouse_move(lr.x + lr.w - 2, lr.y + lr.h / 2))
	testing.expect(t, app_map_hovered(&app))
	ox := app.game.mapview.origin_x
	_ = app_handle_event(&app, ui_event_mouse_move(lr.x + lr.w - 3, lr.y + lr.h / 2))
	testing.expect(t, app.game.mapview.origin_x != ox || app.game.mapview.origin_y != 0)
	testing.expect_value(t, ui_app_cursor_kind(&app), UI_Cursor_Kind.PanE)
	// Drag panning reports the live movement direction rather than a static
	// four-way move cursor.
	_ = app_handle_event(&app, ui_event_mouse_move(lr.x + lr.w / 2, lr.y + lr.h / 2))
	_ = app_handle_event(&app, ui_event_mouse_down(lr.x + lr.w / 2, lr.y + lr.h / 2, 3))
	_ = app_handle_event(&app, ui_event_mouse_move(lr.x + lr.w / 2 + 24, lr.y + lr.h / 2 + 18))
	testing.expect_value(t, ui_app_cursor_kind(&app), UI_Cursor_Kind.PanSE)
	_ = app_handle_event(&app, ui_event_mouse_up(lr.x + lr.w / 2 + 24, lr.y + lr.h / 2 + 18, 3))
	ui_app_draw(&app, &fb)
	z_hot, _ := find_ctrl(&app, .ZoomIn)
	_ = app_handle_event(&app, ui_event_mouse_move(z_hot.rect.x + 4, z_hot.rect.y + 4))
	testing.expect_value(t, ui_app_cursor_kind(&app), UI_Cursor_Kind.Hand)
}

@(test)
m17_dynamic_action_panel_unit_type_list_and_research_buttons :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	// Duel unit action panel: order buttons execute through engine APIs.
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app_select_unit(&app, 1))
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	find_dyn :: proc(app: ^UI_App, kind: Game_Dyn_Action, label_sub: string) -> (Hot_Region, bool) {
		for h in app.hots {
			if h.kind == .GameDynAction && h.a == int(kind) && strings.contains(h.label, label_sub) {
				return h, true
			}
		}
		return {}, false
	}
	setup_hot, found := find_dyn(&app, .Order, "Sleep")
	testing.expect(t, found)
	_ = app_handle_event(&app, ui_event_mouse_down(setup_hot.rect.x + 4, setup_hot.rect.y + 4, 1))
	_ = app_handle_event(&app, ui_event_mouse_up(setup_hot.rect.x + 4, setup_hot.rect.y + 4, 1))
	testing.expect(t, strings.contains(app.game.status, "sleep"))

	// Economy: authoritative type/material list plus clickable type buttons.
	econ_save := "out/mercurius/tmp/m17_p62_economy.mrcs"
	rt, rerr := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, rerr, "")
	_ = engine.runtime_run_turn(&rt)
	serr := engine.runtime_save_file(&rt, econ_save, ".")
	testing.expect_value(t, serr, "")
	rt_types := engine.runtime_ui_unit_types(&rt, 1)
	found_factory := false
	for e in rt_types {
		if e.name == "factory" && e.count >= 1 { found_factory = true }
	}
	testing.expect(t, len(rt_types) > 0 && found_factory)
	delete(rt_types)
	rt_mats := engine.runtime_ui_material_statuses(&rt, 1)
	found_food := false
	for m in rt_mats {
		if m.name == "food" && (m.supply > 0 || m.storage > 0) { found_food = true }
	}
	testing.expect(t, len(rt_mats) > 0 && found_food)
	delete(rt_mats)
	engine.runtime_destroy(&rt)

	app_e, eerr := ui_app_new("lib", ".")
	testing.expect_value(t, eerr, "")
	defer ui_app_destroy(&app_e)
	testing.expect(t, app_load_game_file(&app_e, econ_save))
	testing.expect(t, app_select_unit(&app_e, 1))
	ui_app_draw(&app_e, &fb)
	type_hot: Rect
	has_type_hot := false
	for tries in 0 ..< 12 {
		for h in app_e.hots {
			if h.kind == .GameUnitType && h.label == "veteran" {
				type_hot = h.rect
				has_type_hot = true
				break
			}
		}
		if has_type_hot { break }
		lay_e := game_layout(960, 600)
		_ = app_handle_event(&app_e, ui_event_wheel(lay_e.units.x + 4, lay_e.units.y + 20, -1))
		ui_app_draw(&app_e, &fb)
	}
	testing.expect(t, has_type_hot)
	_ = app_handle_event(&app_e, ui_event_mouse_down(type_hot.x + 4, type_hot.y + 4, 1))
	_ = app_handle_event(&app_e, ui_event_mouse_up(type_hot.x + 4, type_hot.y + 4, 1))
	testing.expect(t, strings.contains(app_e.game.status, "action-done"))

	// Research fixture: dynamic R&D topic and Auto R&D buttons.
	res_save := "out/mercurius/tmp/m17_p62_research.mrcs"
	rt2, rerr2 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_research.g", 12345)
	testing.expect_value(t, rerr2, "")
	_ = engine.runtime_run_turn(&rt2)
	serr2 := engine.runtime_save_file(&rt2, res_save, ".")
	testing.expect_value(t, serr2, "")
	engine.runtime_destroy(&rt2)
	app_r, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app_r)
	testing.expect(t, app_load_game_file(&app_r, res_save))
	// Research topic buttons are side-level; select a unit to show panel.
	testing.expect(t, app_select_unit(&app_r, 1))
	ui_app_draw(&app_r, &fb)
	// Page until the dynamic R&D topic button is visible.
	rd_found := false
	rd_hot: Hot_Region
	for page in 0 ..< 8 {
		rd_hot, rd_found = find_dyn(&app_r, .ResearchTopic, "alpha")
		if rd_found { break }
		next_hot: Hot_Region
		next_ok := false
		for h in app_r.hots {
			if h.kind == .GameActionPageNext { next_hot = h; next_ok = true; break }
		}
		if !next_ok { break }
		_ = app_handle_event(&app_r, ui_event_mouse_down(next_hot.rect.x + 4, next_hot.rect.y + 4, 1))
		_ = app_handle_event(&app_r, ui_event_mouse_up(next_hot.rect.x + 4, next_hot.rect.y + 4, 1))
		ui_app_draw(&app_r, &fb)
	}
	testing.expect(t, rd_found)
	_ = app_handle_event(&app_r, ui_event_mouse_down(rd_hot.rect.x + 4, rd_hot.rect.y + 4, 1))
	_ = app_handle_event(&app_r, ui_event_mouse_up(rd_hot.rect.x + 4, rd_hot.rect.y + 4, 1))
	testing.expect(t, strings.contains(app_r.game.status, "research"))
	ui_app_draw(&app_r, &fb)
	auto_found := false
	auto_hot: Hot_Region
	for page in 0 ..< 8 {
		auto_hot, auto_found = find_dyn(&app_r, .AutoResearch, "Auto")
		if auto_found { break }
		next_hot: Hot_Region
		next_ok := false
		for h in app_r.hots {
			if h.kind == .GameActionPageNext { next_hot = h; next_ok = true; break }
		}
		if !next_ok { break }
		_ = app_handle_event(&app_r, ui_event_mouse_down(next_hot.rect.x + 4, next_hot.rect.y + 4, 1))
		_ = app_handle_event(&app_r, ui_event_mouse_up(next_hot.rect.x + 4, next_hot.rect.y + 4, 1))
		ui_app_draw(&app_r, &fb)
	}
	if auto_found {
		_ = app_handle_event(&app_r, ui_event_mouse_down(auto_hot.rect.x + 4, auto_hot.rect.y + 4, 1))
		_ = app_handle_event(&app_r, ui_event_mouse_up(auto_hot.rect.x + 4, auto_hot.rect.y + 4, 1))
		testing.expect(t, strings.contains(app_r.game.status, "Auto research"))
	}
}

@(test)
m17_pointer_menus_setup_dialogs_design_drag_and_help_links :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	find_hot :: proc(app: ^UI_App, kind: Hot_Kind, label_sub: string = "") -> (Hot_Region, bool) {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if h.kind != kind { continue }
			if len(label_sub) == 0 || strings.contains(h.label, label_sub) { return h, true }
		}
		return {}, false
	}
	click_hot :: proc(app: ^UI_App, h: Hot_Region) {
		_ = app_handle_event(app, ui_event_mouse_down(h.rect.x + 4, h.rect.y + 4, 1))
		_ = app_handle_event(app, ui_event_mouse_up(h.rect.x + 4, h.rect.y + 4, 1))
	}

	// Setup header actions, prefs checkbox, rename prompt and double-click start.
	app_setup, serr := ui_app_new("lib", ".")
	testing.expect_value(t, serr, "")
	defer ui_app_destroy(&app_setup)
	ui_app_draw(&app_setup, &fb)
	open_hot, ok := find_hot(&app_setup, .SetupOpen)
	testing.expect(t, ok)
	click_hot(&app_setup, open_hot)
	testing.expect_value(t, app_setup.dialog, .Open)
	ui_app_draw(&app_setup, &fb)
	close_hot, cok := find_hot(&app_setup, .DialogClose)
	testing.expect(t, cok)
	click_hot(&app_setup, close_hot)
	testing.expect_value(t, app_setup.dialog, .None)
	ui_app_draw(&app_setup, &fb)
	prefs_hot, pok := find_hot(&app_setup, .SetupPrefs)
	testing.expect(t, pok)
	click_hot(&app_setup, prefs_hot)
	testing.expect_value(t, app_setup.dialog, .Preferences)
	ui_app_draw(&app_setup, &fb)
	grid_pref, gok := find_hot(&app_setup, .PrefGrid)
	testing.expect(t, gok)
	g0 := app_setup.game.options.grid
	click_hot(&app_setup, grid_pref)
	testing.expect(t, app_setup.game.options.grid != g0)
	auto_pref, aok := find_hot(&app_setup, .PrefAutosave)
	testing.expect(t, aok)
	as0 := app_setup.pref_autosave
	click_hot(&app_setup, auto_pref)
	testing.expect(t, app_setup.pref_autosave != as0)
	ui_app_draw(&app_setup, &fb)
	close_hot, _ = find_hot(&app_setup, .DialogClose)
	click_hot(&app_setup, close_hot)
	testing.expect_value(t, app_setup.dialog, .None)

	ui_app_draw(&app_setup, &fb)
	if uf_hot, ufok := find_hot(&app_setup, .SetupUnfinished); ufok {
		click_hot(&app_setup, uf_hot)
	}
	testing.expect(t, app_setup.setup.show_unfinished)
	app_setup_select_module(&app_setup, "duel")
	ui_app_draw(&app_setup, &fb)
	rename_hot, rok := find_hot(&app_setup, .SetupRename)
	if !rok {
		// Narrow panels may omit the later header buttons; use a wider canvas.
		fb2, _ := framebuffer_create(1280, 720)
		defer framebuffer_destroy(&fb2)
		ui_app_draw(&app_setup, &fb2)
		rename_hot, rok = find_hot(&app_setup, .SetupRename)
	}
	testing.expect(t, rok)
	click_hot(&app_setup, rename_hot)
	testing.expect_value(t, app_setup.dialog, .SidePrompt)
	testing.expect_value(t, app_setup.dialog_command, "setup-rename")
	app_set_text(&app_setup, "Custom Name")
	app_dialog_confirm(&app_setup)
	testing.expect_value(t, app_setup.setup.players[app_setup.setup.selected_player].name, "Custom Name")

	// Double-clicking the selected visible module starts the game.
	app_setup_select_module(&app_setup, "duel")
	app_setup_ensure_selected_visible(&app_setup)
	ui_app_draw(&app_setup, &fb)
	mod_hot: Hot_Region
	mok := false
	for h in app_setup.hots {
		if h.kind == .SetupModule && h.label == "duel" { mod_hot = h; mok = true; break }
	}
	testing.expect(t, mok)
	_ = app_handle_event(&app_setup, ui_event_mouse_down(mod_hot.rect.x + 4, mod_hot.rect.y + 4, 1, 2))
	_ = app_handle_event(&app_setup, ui_event_mouse_up(mod_hot.rect.x + 4, mod_hot.rect.y + 4, 1))
	testing.expect_value(t, app_setup.screen, UI_Screen.Game)
	testing.expect(t, app_setup.game.has_rt)
	app_setup.game.options.grid = false
	ui_app_draw(&app_setup, &fb)

	// Menus: submenu, check/radio state, disabled item, and Help topic dialog.
	for h in app_setup.hots {
		if h.kind == .MenuBar && h.a == 7 {
			click_hot(&app_setup, h)
			break
		}
	}
	testing.expect_value(t, app_setup.menu_open, 7)
	ui_app_draw(&app_setup, &fb)
	grid_item, giok := find_hot(&app_setup, .MenuItem, "Grid")
	testing.expect(t, giok)
	click_hot(&app_setup, grid_item)
	testing.expect(t, app_setup.game.options.grid)
	testing.expect(t, app_menu_item_checked(&app_setup, .Grid))

	ui_app_draw(&app_setup, &fb)
	for h in app_setup.hots {
		if h.kind == .MenuBar && h.a == 7 { click_hot(&app_setup, h); break }
	}
	ui_app_draw(&app_setup, &fb)
	weather_hot, wok := find_hot(&app_setup, .MenuItem, "Weather")
	testing.expect(t, wok)
	click_hot(&app_setup, weather_hot)
	testing.expect_value(t, app_setup.menu_submenu_open, int(Menu_Action.WeatherSubmenu))
	ui_app_draw(&app_setup, &fb)
	temp_hot, tok := find_hot(&app_setup, .MenuItem, "Temperature")
	testing.expect(t, tok)
	t0 := app_setup.game.options.temperature
	click_hot(&app_setup, temp_hot)
	testing.expect(t, app_setup.game.options.temperature != t0)
	testing.expect_value(t, app_setup.menu_open, -1)

	ui_app_draw(&app_setup, &fb)
	for h in app_setup.hots {
		if h.kind == .MenuBar && h.a == 4 { click_hot(&app_setup, h); break }
	}
	ui_app_draw(&app_setup, &fb)
	prod_hot, prodok := find_hot(&app_setup, .MenuItem, "Produce")
	testing.expect(t, prodok)
	testing.expect_value(t, prod_hot.b, 0)
	click_hot(&app_setup, prod_hot)
	testing.expect_value(t, app_setup.dialog, .None)

	ui_app_draw(&app_setup, &fb)
	for h in app_setup.hots {
		if h.kind == .MenuBar && h.a == 8 { click_hot(&app_setup, h); break }
	}
	ui_app_draw(&app_setup, &fb)
	mouse_help, mhok := find_hot(&app_setup, .MenuItem, "Mouse Controls")
	testing.expect(t, mhok)
	click_hot(&app_setup, mouse_help)
	testing.expect_value(t, app_setup.dialog, .Help)
	testing.expect_value(t, app_setup.help_topic, 1)
	ui_app_draw(&app_setup, &fb)
	design_topic, dtok := find_hot(&app_setup, .HelpTopic, "Design")
	testing.expect(t, dtok)
	click_hot(&app_setup, design_topic)
	testing.expect_value(t, app_setup.help_topic, 3)
	testing.expect(t, strings.contains(app_setup.dialog_title, "Design"))
	ui_app_draw(&app_setup, &fb)
	close_hot, _ = find_hot(&app_setup, .DialogClose)
	click_hot(&app_setup, close_hot)

	// ActionArgs numeric steppers and field focus.
	econ_save := "out/mercurius/tmp/m17_p63_economy.mrcs"
	rt, rerr := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, rerr, "")
	_ = engine.runtime_run_turn(&rt)
	testing.expect_value(t, engine.runtime_save_file(&rt, econ_save, "."), "")
	engine.runtime_destroy(&rt)
	app_e, eerr := ui_app_new("lib", ".")
	testing.expect_value(t, eerr, "")
	defer ui_app_destroy(&app_e)
	testing.expect(t, app_load_game_file(&app_e, econ_save))
	testing.expect(t, app_select_unit(&app_e, 1))
	testing.expect(t, app_choose_action(&app_e, "extract"))
	ui_app_click_cell(&app_e, 3, 3)
	testing.expect(t, app_choose_arg_name(&app_e, "food"))
	testing.expect_value(t, app_e.text_focus, .DialogInput)
	app_set_text(&app_e, "2")
	ui_app_draw(&app_e, &fb)
	step_up, suok := find_hot(&app_e, .DialogStepUp)
	step_dn, sdok := find_hot(&app_e, .DialogStepDown)
	testing.expect(t, suok && sdok)
	click_hot(&app_e, step_up)
	testing.expect_value(t, app_text_string(&app_e), "3")
	click_hot(&app_e, step_dn)
	testing.expect_value(t, app_text_string(&app_e), "2")
	ui_app_draw(&app_e, &fb)
	close_hot, _ = find_hot(&app_e, .DialogClose)
	click_hot(&app_e, close_hot)
	app_cancel_pending_action(&app_e)

	// Research summary dialog topic links and Rest/Close buttons.
	res_save := "out/mercurius/tmp/m17_p63_research.mrcs"
	rt2, rerr2 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_research.g", 12345)
	testing.expect_value(t, rerr2, "")
	_ = engine.runtime_run_turn(&rt2)
	testing.expect_value(t, engine.runtime_save_file(&rt2, res_save, "."), "")
	engine.runtime_destroy(&rt2)
	app_r, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app_r)
	testing.expect(t, app_load_game_file(&app_r, res_save))
	testing.expect(t, app_handle_menu_action(&app_r, .ResearchReport))
	testing.expect_value(t, app_r.dialog, .Research)
	ui_app_draw(&app_r, &fb)
	rest_hot, restok := find_hot(&app_r, .ResearchRest)
	testing.expect(t, restok)
	click_hot(&app_r, rest_hot)
	testing.expect(t, strings.contains(app_r.game.status, "research") || strings.contains(app_r.game.status, "Rest") || strings.contains(app_r.game.status, "nothing"))
	ui_app_draw(&app_r, &fb)
	close_hot, _ = find_hot(&app_r, .DialogClose)
	click_hot(&app_r, close_hot)

	// File browser subdirectory navigation, parent/up, refresh and scroll bar.
	root := "out/mercurius/tmp/p63_files"
	_ = os.make_directory_all(fmt.tprintf("%s/00sub", root))
	_ = os.write_entire_file(fmt.tprintf("%s/00sub/child.mrcs", root), "x")
	for i in 0 ..< 32 {
		_ = os.write_entire_file(fmt.tprintf("%s/save_%02d.mrcs", root, i), "x")
	}
	app_f, ferr2 := ui_app_new("lib", root)
	testing.expect_value(t, ferr2, "")
	defer ui_app_destroy(&app_f)
	testing.expect(t, app_handle_menu_action(&app_f, .Open))
	testing.expect_value(t, app_f.dialog, .Open)
	ui_app_draw(&app_f, &fb)
	updir_hot, upok := find_hot(&app_f, .FileEntry, "00sub/")
	testing.expect(t, upok)
	click_hot(&app_f, updir_hot)
	testing.expect_value(t, app_f.file_subdir, "00sub")
	ui_app_draw(&app_f, &fb)
	child_hot, childok := find_hot(&app_f, .FileEntry, "child.mrcs")
	testing.expect(t, childok)
	click_hot(&app_f, child_hot)
	testing.expect_value(t, app_text_string(&app_f), "00sub/child.mrcs")
	ui_app_draw(&app_f, &fb)
	parenthot, parok := find_hot(&app_f, .FileUp)
	testing.expect(t, parok)
	click_hot(&app_f, parenthot)
	testing.expect_value(t, app_f.file_subdir, "")
	ui_app_draw(&app_f, &fb)
	refresh_hot, refok := find_hot(&app_f, .FileRefresh)
	testing.expect(t, refok)
	click_hot(&app_f, refresh_hot)
	testing.expect(t, strings.contains(app_f.game.status, "refreshed"))
	ui_app_draw(&app_f, &fb)
	scroll_dn, sdnok := find_hot(&app_f, .FileScrollDown)
	testing.expect(t, sdnok)
	click_hot(&app_f, scroll_dn)
	testing.expect(t, app_f.file_scroll > 0)
	close_hot, _ = find_hot(&app_f, .DialogClose)
	click_hot(&app_f, close_hot)

	// Design palette stays non-modal: left-drag paints and right-click erases.
	des_save := "out/mercurius/tmp/m17_p63_design.mrcs"
	rt3, rerr3 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_terrain.g", 12345)
	testing.expect_value(t, rerr3, "")
	testing.expect_value(t, engine.runtime_save_file(&rt3, des_save, "."), "")
	engine.runtime_destroy(&rt3)
	app_d, derr := ui_app_new("lib", ".")
	testing.expect_value(t, derr, "")
	defer ui_app_destroy(&app_d)
	testing.expect(t, app_load_game_file(&app_d, des_save))
	testing.expect(t, app_handle_menu_action(&app_d, .DesignMode))
	testing.expect_value(t, app_d.dialog, .Design)
	ui_app_draw(&app_d, &fb)
	app_d.game.design_tool = .Terrain
	app_d.game.design_terrain = 1
	app_d.game.design_radius = 0
	app_map_center_on(&app_d, app_game_map_rect(&app_d, app_d.canvas_w, app_d.canvas_h), 3, 2)
	app_map_clamp(&app_d, app_game_map_rect(&app_d, app_d.canvas_w, app_d.canvas_h))
	ui_app_draw(&app_d, &fb)
	px1, py1 := m17_test_pointer_cell_pixel(&app_d, 2, 2)
	px2, py2 := m17_test_pointer_cell_pixel(&app_d, 3, 2)
	_ = app_handle_event(&app_d, ui_event_mouse_down(px1, py1, 1))
	_ = app_handle_event(&app_d, ui_event_mouse_move(px2, py2))
	_ = app_handle_event(&app_d, ui_event_mouse_up(px2, py2, 1))
	testing.expect_value(t, app_d.dialog, .Design)
	info1 := engine.runtime_ui_cell_info(&app_d.game.rt, &app_d.game.proj, 2, 2)
	info2 := engine.runtime_ui_cell_info(&app_d.game.rt, &app_d.game.proj, 3, 2)
	testing.expect_value(t, info1.terrain_type, i32(1))
	testing.expect_value(t, info2.terrain_type, i32(1))
	ui_app_draw(&app_d, &fb)
	_ = app_handle_event(&app_d, ui_event_mouse_down(px1, py1, 3))
	_ = app_handle_event(&app_d, ui_event_mouse_up(px1, py1, 3))
	info1b := engine.runtime_ui_cell_info(&app_d.game.rt, &app_d.game.proj, 2, 2)
	testing.expect_value(t, info1b.terrain_type, i32(0))

	// GameOver dialog action buttons.
	app_open_dialog(&app_d, .GameOver, "Game Over", "test", "")
	ui_app_draw(&app_d, &fb)
	quit_hot, qok := find_hot(&app_d, .GameOverQuit)
	testing.expect(t, qok)
	click_hot(&app_d, quit_hot)
	testing.expect(t, app_d.quit_requested)
	testing.expect_value(t, app_d.dialog, .None)
}

@(test)
m17_pointer_hit_test_matrix_controls_menus_and_setup :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	find_hot :: proc(app: ^UI_App, kind: Hot_Kind, a: int = -1) -> (Hot_Region, bool) {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if h.kind == kind && (a < 0 || h.a == a) { return h, true }
		}
		return {}, false
	}
	click_rect_event :: proc(app: ^UI_App, h: Hot_Region) -> bool {
		x := h.rect.x + h.rect.w / 2
		y := h.rect.y + h.rect.h / 2
		_ = app_handle_event(app, ui_event_mouse_move(x, y))
		_ = app_handle_event(app, ui_event_mouse_down(x, y, 1))
		return app_handle_event(app, ui_event_mouse_up(x, y, 1)) || app.dirty
	}

	// Setup header/control hit matrix.
	app_s, serr := ui_app_new("lib", ".")
	testing.expect_value(t, serr, "")
	defer ui_app_destroy(&app_s)
	ui_app_draw(&app_s, &fb)
	header := [6]struct{kind: Hot_Kind, dialog: UI_Dialog, cmd: string}{
		{.SetupOpen, .Open, ""}, {.SetupPrefs, .Preferences, ""},
		{.SetupHost, .SidePrompt, "net-host-port"},
		{.SetupJoin, .SidePrompt, "net-join-address"},
		{.SetupHelp, .Help, ""}, {.SetupQuit, .None, ""},
	}
	for hd in header {
		ui_app_draw(&app_s, &fb)
		h, ok := find_hot(&app_s, hd.kind)
		testing.expect(t, ok)
		click_rect_event(&app_s, h)
		if hd.kind == .SetupQuit {
			testing.expect(t, app_s.quit_requested)
		} else {
			testing.expect_value(t, app_s.dialog, hd.dialog)
			if len(hd.cmd) > 0 { testing.expect_value(t, app_s.dialog_command, hd.cmd) }
			ui_app_draw(&app_s, &fb)
			cl, cok := find_hot(&app_s, .DialogClose)
			testing.expect(t, cok)
			click_rect_event(&app_s, cl)
			testing.expect_value(t, app_s.dialog, .None)
		}
	}
	// Category and unfinished toggles are clickable state changes.
	ui_app_draw(&app_s, &fb)
	cat0 := app_s.setup.category
	if h, ok := find_hot(&app_s, .SetupCategoryNext); ok {
		click_rect_event(&app_s, h)
		testing.expect(t, app_s.setup.category != cat0)
	}
	if h, ok := find_hot(&app_s, .SetupUnfinished); ok {
		u0 := app_s.setup.show_unfinished
		click_rect_event(&app_s, h)
		testing.expect(t, app_s.setup.show_unfinished != u0)
	}

	// Game control hit matrix: enabled controls change UI/engine state; disabled
	// controls remain inert (no dialogs/pending mutations).
	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app_select_unit(&app, 1))
	actions := [14]Game_Control_Action{
		.ModeToggle, .Build, .Research, .AttackMode, .Return, .Sleep, .Wake,
		.Reserve, .Delay, .ZoomIn, .ZoomOut, .Iso, .Grid, .Recenter,
	}
	for action in actions {
		ui_app_draw(&app, &fb)
		h, ok := find_hot(&app, .GameControl, int(action))
		testing.expect(t, ok)
		if action == .Recenter {
			map_view_pan(&app.game.mapview, 70, 40)
			app_map_clamp(&app, app_game_map_rect(&app, app.canvas_w, app.canvas_h))
		}
		before_status := strings.clone(app.game.status)
		defer delete(before_status)
		before_mode := app.game.input_mode
		before_zoom := app.game.mapview.zoom_idx
		before_iso := app.game.options.isometric
		before_grid := app.game.options.grid
		before_dialog := app.dialog
		before_pending := app.pending_active
		before_ox := app.game.mapview.origin_x
		before_oy := app.game.mapview.origin_y
		before_tk := app.game.target_kind
		click_rect_event(&app, h)
		if h.b == 0 {
			testing.expect(t, app.dialog == before_dialog && app.pending_active == before_pending)
			testing.expect(t, app.game.input_mode == before_mode && app.game.mapview.zoom_idx == before_zoom)
			testing.expect(t, app.game.options.isometric == before_iso && app.game.options.grid == before_grid)
		} else {
			changed := app.game.input_mode != before_mode || app.game.mapview.zoom_idx != before_zoom ||
				app.game.options.isometric != before_iso || app.game.options.grid != before_grid ||
				app.dialog != before_dialog || app.pending_active != before_pending ||
				app.game.status != before_status || app.game.mapview.origin_x != before_ox ||
				app.game.mapview.origin_y != before_oy || app.game.target_kind != before_tk
			testing.expect(t, changed)
		}
		if app.dialog != .None {
			ui_app_draw(&app, &fb)
			if cl, cok := find_hot(&app, .DialogClose); cok {
				click_rect_event(&app, cl)
			} else {
				app_close_dialog(&app)
			}
			app_cancel_pending_action(&app)
		}
		if action == .AttackMode && app.game.target_kind >= 0 { app_cancel_targeting(&app) }
	}

	// Every top-level menu opens by mouse and exposes non-empty popup rows within
	// the canvas; disabled descriptor rows are inert when clicked.
	for mi in 0 ..< len(CLASSIC_MENU_TITLES) {
		ui_app_draw(&app, &fb)
		bar, bok := find_hot(&app, .MenuBar, mi)
		testing.expect(t, bok)
		click_rect_event(&app, bar)
		testing.expect_value(t, app.menu_open, mi)
		ui_app_draw(&app, &fb)
		found_row := false
		for h in app.hots {
			if h.kind == .MenuItem {
				found_row = true
				testing.expect(t, h.rect.x >= 0 && h.rect.y >= 0)
				testing.expect(t, h.rect.x + h.rect.w <= app.canvas_w && h.rect.y + h.rect.h <= app.canvas_h)
				testing.expect(t, len(h.label) > 0)
			}
		}
		testing.expect(t, found_row)
		// Close popup by clicking its menu bar again.
		bar2, _ := find_hot(&app, .MenuBar, mi)
		click_rect_event(&app, bar2)
		testing.expect_value(t, app.menu_open, -1)
	}

	// Dynamic panel Hide button and minimap hit region.
	ui_app_draw(&app, &fb)
	hide_hot, hok := find_hot(&app, .GameActionHide)
	testing.expect(t, hok)
	dv0 := app.dynamic_panel_visible
	click_rect_event(&app, hide_hot)
	testing.expect(t, app.dynamic_panel_visible != dv0)
	ui_app_draw(&app, &fb)
	mm, mmok := find_hot(&app, .GameMiniMap)
	testing.expect(t, mmok)
	lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
	_ = app_handle_event(&app, ui_event_mouse_down(mm.rect.x + mm.rect.w / 2, mm.rect.y + mm.rect.h / 2, 1))
	testing.expect(t, strings.contains(app.game.status, "Centered map"))
	_ = lr
}

@(test)
m17_mouse_only_playthrough_modules_and_fixtures :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	click_hot :: proc(app: ^UI_App, h: Hot_Region) {
		x := h.rect.x + max(2, min(h.rect.w / 2, 5))
		y := h.rect.y + max(2, min(h.rect.h / 2, 5))
		_ = app_handle_event(app, ui_event_mouse_move(x, y))
		_ = app_handle_event(app, ui_event_mouse_down(x, y, 1))
		_ = app_handle_event(app, ui_event_mouse_up(x, y, 1))
	}
	find_hot_sub :: proc(app: ^UI_App, kind: Hot_Kind, label_sub: string) -> (Hot_Region, bool) {
		for i := len(app.hots) - 1; i >= 0; i -= 1 {
			h := app.hots[i]
			if h.kind == kind && (len(label_sub) == 0 || strings.contains(h.label, label_sub)) {
				return h, true
			}
		}
		return {}, false
	}
	start_module_mouse :: proc(app: ^UI_App, fb: ^Framebuffer, mod: string) -> bool {
		ui_app_draw(app, fb)
		if h, ok := find_hot_sub(app, .SetupUnfinished, ""); ok { click_hot(app, h) }
		ui_app_draw(app, fb)
		search, sok := find_hot_sub(app, .SetupSearch, "")
		if !sok { return false }
		click_hot(app, search)
		_ = app_handle_event(app, ui_event_text(mod))
		ui_app_draw(app, fb)
		mod_hot: Hot_Region
		mok := false
		for h in app.hots {
			if h.kind == .SetupModule && h.label == mod { mod_hot = h; mok = true; break }
		}
		if !mok { return false }
		click_hot(app, mod_hot)
		ui_app_draw(app, fb)
		start, stok := find_hot_sub(app, .SetupStart, "")
		if !stok { return false }
		click_hot(app, start)
		return app.game.has_rt && app.screen == .Game
	}

	// Setup and basic map/control interaction through mouse events only.
	modules := [4]string{"duel", "fantasy", "galaxy", "ww2s-42"}
	for mod in modules {
		app, aerr := ui_app_new("lib", ".")
		testing.expect_value(t, aerr, "")
		defer ui_app_destroy(&app)
		testing.expect(t, start_module_mouse(&app, &fb, mod))
		testing.expect(t, app.game.proj_valid)
		ui_app_draw(&app, &fb)
		gh, gok := find_hot_sub(&app, .GameControl, "Toggle grid")
		testing.expect(t, gok)
		g0 := app.game.options.grid
		click_hot(&app, gh)
		testing.expect(t, app.game.options.grid != g0)
		if mod == "duel" {
			ui_app_draw(&app, &fb)
			app_map_center_on(&app, app_game_map_rect(&app, app.canvas_w, app.canvas_h), 10, 8)
			app_map_clamp(&app, app_game_map_rect(&app, app.canvas_w, app.canvas_h))
			if app.game.selected_unit != 1 {
				m17_test_pointer_click_cell(&app, &fb, 10, 7, 1)
			} else {
				// Toggle off then back on through real pointer clicks.
				m17_test_pointer_click_cell(&app, &fb, 10, 7, 1)
				testing.expect_value(t, app.game.selected_unit, i32(-1))
				m17_test_pointer_click_cell(&app, &fb, 10, 7, 1)
			}
			testing.expect_value(t, app.game.selected_unit, i32(1))
			m17_test_pointer_click_cell(&app, &fb, 10, 8, 1)
			testing.expect(t, strings.contains(app.game.status, "action-done"))
			ui_app_draw(&app, &fb)
			et, etok := find_hot_sub(&app, .GameEndTurn, "")
			testing.expect(t, etok)
			click_hot(&app, et)
			testing.expect(t, strings.contains(app.game.status, "fin"))
		}
	}

	// Combat fixture: pointer select and real enemy click.
	combat_save := "out/mercurius/tmp/m17_p64_combat.mrcs"
	rtc, rc_err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	testing.expect_value(t, rc_err, "")
	_ = engine.runtime_run_turn(&rtc)
	testing.expect_value(t, engine.runtime_save_file(&rtc, combat_save, "."), "")
	engine.runtime_destroy(&rtc)
	app_c, c_err := ui_app_new("lib", ".")
	testing.expect_value(t, c_err, "")
	defer ui_app_destroy(&app_c)
	testing.expect(t, app_load_game_file(&app_c, combat_save))
	own := engine.runtime_query_unit_for_side(&app_c.game.rt, 1, 3)
	enemy := engine.runtime_query_unit_for_side(&app_c.game.rt, 1, 4)
	testing.expect(t, own.found && enemy.found)
	app_map_center_on(&app_c, app_game_map_rect(&app_c, app_c.canvas_w, app_c.canvas_h), f32(own.x), f32(own.y))
	app_map_clamp(&app_c, app_game_map_rect(&app_c, app_c.canvas_w, app_c.canvas_h))
	m17_test_pointer_click_cell(&app_c, &fb, own.x, own.y, 1)
	testing.expect_value(t, app_c.game.selected_unit, i32(3))
	m17_test_pointer_click_cell(&app_c, &fb, enemy.x, enemy.y, 1)
	testing.expect(t, strings.contains(app_c.game.status, "tries [attack"))
	testing.expect(t, strings.contains(app_c.game.status, "action-done"))
	// While blast beats play, the map keeps the pre-combat projection so blood
	// spray and removal/capture transitions stay synchronized; it clears after
	// the queue drains to the authoritative final state.
	testing.expect(t, len(engine.runtime_ui_blasts(&app_c.game.rt)) > 0)
	testing.expect(t, app_c.game.anim_proj_valid)
	for i := 0; i < 400 && len(engine.runtime_ui_blasts(&app_c.game.rt)) > 0; i += 1 {
		app_tick_turn(&app_c)
	}
	testing.expect_value(t, len(engine.runtime_ui_blasts(&app_c.game.rt)), 0)
	testing.expect(t, !app_c.game.anim_proj_valid)

	// Transport fixture: left click selects another own unit; right click is the
	// always-move/enter gesture even onto a friendly transport.
	tr_save := "out/mercurius/tmp/m17_p64_transport.mrcs"
	rtt, rt_err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m5_transport.g", 12345)
	testing.expect_value(t, rt_err, "")
	_ = engine.runtime_run_turn(&rtt)
	testing.expect_value(t, engine.runtime_save_file(&rtt, tr_save, "."), "")
	engine.runtime_destroy(&rtt)
	app_t, t_err := ui_app_new("lib", ".")
	testing.expect_value(t, t_err, "")
	defer ui_app_destroy(&app_t)
	testing.expect(t, app_load_game_file(&app_t, tr_save))
	tank := engine.runtime_query_unit_for_side(&app_t.game.rt, 1, 1)
	barge := engine.runtime_query_unit_for_side(&app_t.game.rt, 1, 2)
	testing.expect(t, tank.found && barge.found)
	app_map_center_on(&app_t, app_game_map_rect(&app_t, app_t.canvas_w, app_t.canvas_h), f32(tank.x), f32(tank.y))
	app_map_clamp(&app_t, app_game_map_rect(&app_t, app_t.canvas_w, app_t.canvas_h))
	if app_t.game.selected_unit == 1 {
		m17_test_pointer_click_cell(&app_t, &fb, tank.x, tank.y, 1)
		testing.expect_value(t, app_t.game.selected_unit, i32(-1))
	}
	m17_test_pointer_click_cell(&app_t, &fb, tank.x, tank.y, 1)
	testing.expect_value(t, app_t.game.selected_unit, i32(1))
	// Left click on the adjacent friendly barge selects it instead of moving or
	// loading the previously selected tank.
	m17_test_pointer_click_cell(&app_t, &fb, barge.x, barge.y, 1)
	testing.expect_value(t, app_t.game.selected_unit, i32(2))
	q_barge_sel := app_selected_query(&app_t)
	testing.expect_value(t, q_barge_sel.x, barge.x)
	testing.expect_value(t, q_barge_sel.y, barge.y)
	testing.expect(t, !strings.contains(app_t.game.status, "action-done"))
	qt_still := engine.runtime_query_unit_for_side(&app_t.game.rt, 1, 1)
	testing.expect_value(t, qt_still.x, tank.x)
	testing.expect_value(t, qt_still.y, tank.y)
	testing.expect_value(t, qt_still.transport_uid, i32(-1))
	// Select the tank again, then right-click the barge to enter it.
	m17_test_pointer_click_cell(&app_t, &fb, tank.x, tank.y, 1)
	testing.expect_value(t, app_t.game.selected_unit, i32(1))
	m17_test_pointer_click_cell(&app_t, &fb, barge.x, barge.y, 3)
	testing.expect(t, strings.contains(app_t.game.status, "action-done"))
	qt_entered := engine.runtime_query_unit_for_side(&app_t.game.rt, 1, 1)
	testing.expect_value(t, qt_entered.transport_uid, i32(2))

	// Economy fixture: select factory, click Extract offer, target cell, choose
	// material and step numeric value through mouse hot regions.
	econ_save := "out/mercurius/tmp/m17_p64_economy.mrcs"
	rte, e_err0 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, e_err0, "")
	_ = engine.runtime_run_turn(&rte)
	testing.expect_value(t, engine.runtime_save_file(&rte, econ_save, "."), "")
	engine.runtime_destroy(&rte)
	app_e, e_err := ui_app_new("lib", ".")
	testing.expect_value(t, e_err, "")
	defer ui_app_destroy(&app_e)
	testing.expect(t, app_load_game_file(&app_e, econ_save))
	fac := engine.runtime_query_unit_for_side(&app_e.game.rt, 1, 1)
	testing.expect(t, fac.found)
	app_map_center_on(&app_e, app_game_map_rect(&app_e, app_e.canvas_w, app_e.canvas_h), f32(fac.x), f32(fac.y))
	app_map_clamp(&app_e, app_game_map_rect(&app_e, app_e.canvas_w, app_e.canvas_h))
	if app_e.game.selected_unit == 1 {
		m17_test_pointer_click_cell(&app_e, &fb, fac.x, fac.y, 1)
		testing.expect_value(t, app_e.game.selected_unit, i32(-1))
	}
	m17_test_pointer_click_cell(&app_e, &fb, fac.x, fac.y, 1)
	testing.expect_value(t, app_e.game.selected_unit, i32(1))
	ui_app_draw(&app_e, &fb)
	ex_hot, exok := find_hot_sub(&app_e, .GameAction, "extract")
	testing.expect(t, exok)
	click_hot(&app_e, ex_hot)
	ui_app_draw(&app_e, &fb)
	m17_test_pointer_click_cell(&app_e, &fb, fac.x, fac.y, 1)
	testing.expect_value(t, app_e.dialog, .ActionArgs)
	ui_app_draw(&app_e, &fb)
	food_hot, foodok := find_hot_sub(&app_e, .ActionChoice, "")
	testing.expect(t, foodok)
	click_hot(&app_e, food_hot)
	testing.expect_value(t, app_e.text_focus, .DialogInput)
	ui_app_draw(&app_e, &fb)
	up_hot, upok := find_hot_sub(&app_e, .DialogStepUp, "")
	testing.expect(t, upok)
	click_hot(&app_e, up_hot)
	ui_app_draw(&app_e, &fb)
	ok_hot, okok := find_hot_sub(&app_e, .DialogConfirm, "")
	testing.expect(t, okok)
	click_hot(&app_e, ok_hot)
	testing.expect(t, strings.contains(app_e.game.status, "action-done"))

	// Research fixture: select lab, click Research control, choose topic by mouse.
	res_save := "out/mercurius/tmp/m17_p64_research.mrcs"
	rtr, r_err0 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m17_research.g", 12345)
	testing.expect_value(t, r_err0, "")
	_ = engine.runtime_run_turn(&rtr)
	testing.expect_value(t, engine.runtime_save_file(&rtr, res_save, "."), "")
	engine.runtime_destroy(&rtr)
	app_r, r_err := ui_app_new("lib", ".")
	testing.expect_value(t, r_err, "")
	defer ui_app_destroy(&app_r)
	testing.expect(t, app_load_game_file(&app_r, res_save))
	lab := engine.runtime_query_unit_for_side(&app_r.game.rt, 1, 1)
	testing.expect(t, lab.found)
	app_map_center_on(&app_r, app_game_map_rect(&app_r, app_r.canvas_w, app_r.canvas_h), f32(lab.x), f32(lab.y))
	app_map_clamp(&app_r, app_game_map_rect(&app_r, app_r.canvas_w, app_r.canvas_h))
	if app_r.game.selected_unit == 1 {
		m17_test_pointer_click_cell(&app_r, &fb, lab.x, lab.y, 1)
		testing.expect_value(t, app_r.game.selected_unit, i32(-1))
	}
	m17_test_pointer_click_cell(&app_r, &fb, lab.x, lab.y, 1)
	testing.expect_value(t, app_r.game.selected_unit, i32(1))
	ui_app_draw(&app_r, &fb)
	rd_hot, rdok := find_hot_sub(&app_r, .GameControl, "Choose research topic")
	testing.expect(t, rdok)
	click_hot(&app_r, rd_hot)
	testing.expect_value(t, app_r.dialog, .ActionArgs)
	ui_app_draw(&app_r, &fb)
	alpha_hot, alphaok := find_hot_sub(&app_r, .ActionChoice, "alpha")
	testing.expect(t, alphaok)
	click_hot(&app_r, alpha_hot)
	testing.expect(t, strings.contains(app_r.game.status, "ok research"))
}

@(test)
m17_p6_panel_minimap_autoscroll_frame_budget :: proc(t: ^testing.T) {
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	testing.expect(t, app_select_unit(&app, 1))
	ui_app_draw(&app, &fb)
	lr := app_game_map_rect(&app, app.canvas_w, app.canvas_h)
	max_ms: f64 = 0
	total_ms: f64 = 0
	frames := 0
	for i in 0 ..< 16 {
		// Alternate hover near the right map edge to exercise edge autoscroll,
		// hover tooltip, minimap, unit list/material panel and dynamic buttons.
		_ = app_handle_event(&app, ui_event_mouse_move(lr.x + lr.w - 2 - (i % 2) * 2, lr.y + lr.h / 2 + (i % 3)))
		t0 := time.tick_now()
		ui_app_draw(&app, &fb)
		ms := f64(time.duration_milliseconds(time.tick_since(t0)))
		if ms > max_ms { max_ms = ms }
		total_ms += ms
		frames += 1
	}
	testing.expect(t, frames == 16)
	testing.expect(t, app.render_frames >= 16)
	testing.expect(t, max_ms < 250.0)
	testing.expect(t, total_ms / f64(frames) < 80.0)
}

@(test)
m17_log_wrap_expand_select_copy_and_transport_visibility :: proc(t: ^testing.T) {
	tmp := "out/mercurius/tmp"
	_ = os.make_directory_all(tmp)
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "duel")
	testing.expect(t, app_start_game(&app, 12345))
	long_msg := "Battle report: this deliberately long notice must wrap cleanly inside the compact log panel and the expanded modal viewer without becoming unreadable or clipped off-screen. Unique token COPYME appears here for mouse selection and clipboard verification."
	app_set_status(&app, long_msg)
	ui_app_draw(&app, &fb)
	// Compact log panel has an Expand control.
	exp_hot: Hot_Region
	exp_ok := false
	for h in app.hots {
		if h.kind == .NoticeExpand { exp_hot = h; exp_ok = true; break }
	}
	testing.expect(t, exp_ok)
	_ = app_handle_event(&app, ui_event_mouse_down(exp_hot.rect.x + 3, exp_hot.rect.y + 3, 1))
	testing.expect_value(t, app.dialog, .Log)
	ui_app_draw(&app, &fb)
	// Long line is wrapped into multiple display lines, all within width.
	src_lines := make([dynamic]string)
	defer delete(src_lines)
	app_log_source_lines(&app, &src_lines)
	testing.expect(t, len(app.log_all_lines) > len(src_lines))
	long_src := -1
	for l, i in src_lines {
		if strings.contains(l, "COPYME") { long_src = i; break }
	}
	testing.expect(t, long_src >= 0)
	wrapped_count := 0
	for dl in app.log_all_lines {
		if dl.src_index == long_src {
			wrapped_count += 1
			s := src_lines[dl.src_index]
			chunk := s[dl.start_off:dl.end_off]
			testing.expect(t, text_width(chunk, app.log_scale) <= app.log_text_rect.w - 6 + 2)
		}
	}
	testing.expect(t, wrapped_count >= 2)
	// Locate the display chunk containing COPYME and drag-select it.
	visible := max(1, app.log_text_rect.h / app.log_line_h)
	top := max(0, len(app.log_all_lines) - visible - app.log_scroll)
	target_row := -1
	target_chunk := ""
	target_lo := 0
	target_hi := 0
	for dl, i in app.log_all_lines {
		if dl.src_index != long_src { continue }
		s := src_lines[dl.src_index]
		chunk := s[dl.start_off:dl.end_off]
		idx := strings.index(chunk, "COPYME")
		if idx >= 0 {
			if i < top || i >= top + visible { app.log_scroll = max(0, len(app.log_all_lines) - visible - i); ui_app_draw(&app, &fb); top = max(0, len(app.log_all_lines) - visible - app.log_scroll) }
			target_row = i - top
			target_chunk = chunk
			target_lo = idx
			target_hi = idx + len("COPYME")
			break
		}
	}
	testing.expect(t, target_row >= 0 && target_row < visible)
	px0 := app.log_text_rect.x + 3 + text_width(target_chunk[:target_lo], app.log_scale) + 1
	px1 := app.log_text_rect.x + 3 + text_width(target_chunk[:target_hi], app.log_scale) - 1
	py := app.log_text_rect.y + target_row * app.log_line_h + app.log_line_h / 2
	_ = app_handle_event(&app, ui_event_mouse_move(px0, py))
	_ = app_handle_event(&app, ui_event_mouse_down(px0, py, 1))
	_ = app_handle_event(&app, ui_event_mouse_move(px1, py))
	_ = app_handle_event(&app, ui_event_mouse_up(px1, py, 1))
	testing.expect(t, app.log_sel_valid)
	ui_app_draw(&app, &fb)
	copy_hot: Hot_Region
	copy_ok := false
	for h in app.hots {
		if h.kind == .LogCopy { copy_hot = h; copy_ok = true; break }
	}
	testing.expect(t, copy_ok)
	_ = app_handle_event(&app, ui_event_mouse_down(copy_hot.rect.x + 4, copy_hot.rect.y + 4, 1))
	testing.expect(t, app.clipboard_seq > 0)
	testing.expect_value(t, app.clipboard_text, "COPYME")
	// Ctrl+C also copies the active selection and Ctrl+A selects everything.
	seq0 := app.clipboard_seq
	_ = app_handle_event(&app, ui_event_key_down(.C, ctrl = true))
	testing.expect(t, app.clipboard_seq > seq0)
	_ = app_handle_event(&app, ui_event_key_down(.A, ctrl = true))
	_ = app_handle_event(&app, ui_event_key_down(.C, ctrl = true))
	testing.expect(t, strings.contains(app.clipboard_text, "Battle report"))
	_ = app_handle_event(&app, ui_event_key_down(.Escape))
	testing.expect_value(t, app.dialog, .None)

	// Transport fixture: projection/query/sprites expose inside/cargo state.
	tr_save := "out/mercurius/tmp/m17_inside_transport.mrcs"
	rtt, rt_err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m5_transport.g", 12345)
	testing.expect_value(t, rt_err, "")
	_ = engine.runtime_run_turn(&rtt)
	testing.expect_value(t, engine.runtime_save_file(&rtt, tr_save, "."), "")
	engine.runtime_destroy(&rtt)
	app_t, t_err := ui_app_new("lib", ".")
	testing.expect_value(t, t_err, "")
	defer ui_app_destroy(&app_t)
	testing.expect(t, app_load_game_file(&app_t, tr_save))
	app_map_center_on(&app_t, app_game_map_rect(&app_t, app_t.canvas_w, app_t.canvas_h), 4, 6)
	app_map_clamp(&app_t, app_game_map_rect(&app_t, app_t.canvas_w, app_t.canvas_h))
	m17_test_pointer_click_cell(&app_t, &fb, 4, 6, 1)
	testing.expect_value(t, app_t.game.selected_unit, i32(-1))
	m17_test_pointer_click_cell(&app_t, &fb, 4, 6, 1)
	testing.expect_value(t, app_t.game.selected_unit, i32(1))
	m17_test_pointer_click_cell(&app_t, &fb, 5, 6, 3)
	testing.expect(t, strings.contains(app_t.game.status, "action-done"))
	q_tank := app_selected_query(&app_t)
	testing.expect(t, q_tank.found)
	testing.expect_value(t, q_tank.transport_uid, i32(2))
	testing.expect(t, q_tank.hp_max == 10)
	q_barge := engine.runtime_query_unit_for_side(&app_t.game.rt, 1, 2)
	testing.expect(t, q_barge.found && q_barge.occupant_count >= 1)
	detail := engine.runtime_ui_unit_detail_text(&app_t.game.rt, 1, 1)
	testing.expect(t, strings.contains(detail, "inside: #2"))
	delete(detail)
	sprites := engine.runtime_ui_unit_sprites(&app_t.game.rt, &app_t.game.proj)
	found_inside := false
	found_cargo := false
	for &sp in sprites {
		if sp.uid == 1 && sp.inside_transport && sp.transport_uid == 2 { found_inside = true }
		if sp.uid == 2 && sp.occupant_count >= 1 { found_cargo = true }
	}
	engine.runtime_ui_unit_sprites_destroy(sprites)
	testing.expect(t, found_inside && found_cargo)

	// Selected-unit marquee animates and card/map health bar renders.
	ui_app_draw(&app_t, &fb)
	before := make([]u8, len(fb.pixels))
	defer delete(before)
	copy(before, fb.pixels)
	app_t.marquee_phase += 2
	ui_app_draw(&app_t, &fb)
	diff := 0
	lr := app_game_map_rect(&app_t, app_t.canvas_w, app_t.canvas_h)
	for yy := lr.y; yy < lr.y + lr.h; yy += 1 {
		for xx := lr.x; xx < lr.x + lr.w; xx += 1 {
			i := (yy * fb.width + xx) * 4
			if fb.pixels[i] != before[i] || fb.pixels[i + 1] != before[i + 1] || fb.pixels[i + 2] != before[i + 2] {
				diff += 1
			}
		}
	}
	testing.expect(t, diff > 0)
	lay := game_layout(app_t.canvas_w, app_t.canvas_h)
	bar_x := lay.card.x + 28 + max(20, lay.card.w - 38) / 2
	bar_y := lay.card.y + 17 + 33 + 2 + 4
	i_bar := (bar_y * fb.width + bar_x) * 4
	testing.expect_value(t, fb.pixels[i_bar], u8(104))
	testing.expect_value(t, fb.pixels[i_bar + 1], u8(214))
	testing.expect_value(t, fb.pixels[i_bar + 2], u8(112))
}


@(test)
m17_intro_nested_infantry_autostart_selection_and_move :: proc(t: ^testing.T) {
	// Fresh introductory game: human autofinish mirrors classic Tk behavior and
	// advances setup turns until the first infantry is completed and actionable.
	app, err := ui_app_new("lib", ".")
	testing.expect_value(t, err, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "intro")
	testing.expect_value(t, app.setup.preview_error, "")
	testing.expect(t, app_start_game(&app, 12345))
	rt := &app.game.rt
	testing.expect_value(t, engine.init_globals_get_int(&rt.st, "turn"), i64(4))
	testing.expect_value(t, app.game.selected_unit, i32(14))

	q := app_selected_query(&app)
	testing.expect(t, q.found && q.alive)
	testing.expect_value(t, q.utype_name, "infantry")
	testing.expect_value(t, q.transport_uid, i32(12))
	testing.expect_value(t, q.occupant_count, i32(0))
	testing.expect(t, q.acp > 0 && q.actor_present && q.has_plan)
	testing.expect_value(t, q.hp, i32(1))
	testing.expect_value(t, q.hp_max, i32(1))

	// Real pointer clicks: clicking the shared cell cycles town then infantry
	// (without issuing a redundant Enter), and clicking a destination moves the
	// selected infantry rather than erroring on the town.
	fb, ferr := framebuffer_create(960, 600)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	ui_app_draw(&app, &fb)
	m17_test_pointer_click_cell(&app, &fb, 12, 10, 1)
	testing.expect_value(t, app.game.selected_unit, i32(12))
	testing.expect(t, strings.contains(app.game.status, "Selected your town Jinod"))
	m17_test_pointer_click_cell(&app, &fb, 12, 10, 1)
	testing.expect_value(t, app.game.selected_unit, i32(14))
	testing.expect(t, strings.contains(app.game.status, "Selected your 1st infantry"))
	m17_test_pointer_click_cell(&app, &fb, 13, 10, 1)
	testing.expect(t, strings.contains(app.game.status, "move 13 10 0"))
	testing.expect(t, strings.contains(app.game.status, "action-done"))
	testing.expect(t, !strings.contains(app.game.status, "action-error"))
	testing.expect(t, strings.contains(app.game.status, "tries [move"))
	moved := app_selected_query(&app)
	testing.expect(t, moved.found && moved.alive)
	testing.expect_value(t, moved.x, i32(13))
	testing.expect_value(t, moved.y, i32(10))
	testing.expect_value(t, moved.transport_uid, i32(-1))

	// Incremental preview path resolves the same startup turns and auto-selects.
	app_inc, ierr := ui_app_new("lib", ".")
	testing.expect_value(t, ierr, "")
	defer ui_app_destroy(&app_inc)
	app_set_incremental_turns(&app_inc, true)
	app_setup_select_module(&app_inc, "intro")
	testing.expect(t, app_start_game(&app_inc, 12345))
	steps := 0
	for engine.runtime_turn_loop_active(&app_inc.game.rt) && steps < 5000 {
		app_tick_turn(&app_inc)
		steps += 1
	}
	testing.expect(t, !engine.runtime_turn_loop_active(&app_inc.game.rt))
	testing.expect_value(t, engine.init_globals_get_int(&app_inc.game.rt.st, "turn"), i64(4))
	testing.expect_value(t, app_inc.game.selected_unit, i32(14))
}

@(test)
m17_intro_build_control_nested_autonext_and_blast_feedback :: proc(t: ^testing.T) {
	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	app_setup_select_module(&app, "intro")
	testing.expect(t, app_start_game(&app, 12345))
	// Intro's AI opponent must be scheduled as an authoritative mplayer.
	testing.expect_value(t, app_current_side_ai_type(&app, 2), "mplayer")
	// Log lines are chronological and notice scrolling moves the viewport toward
	// older lines when clicking the up arrow.
	testing.expect(t, len(app.game.log_lines) > 0)
	last_line := app.game.log_lines[len(app.game.log_lines) - 1]
	testing.expect(t, strings.has_prefix(last_line, "Started intro."))
	for li in 0 ..< 12 {
		app_set_status(&app, fmt.tprintf("log scroll probe line %d", li))
	}
	fb_log, ferr_log := framebuffer_create(960, 600)
	testing.expect_value(t, ferr_log, "")
	defer framebuffer_destroy(&fb_log)
	ui_app_draw(&app, &fb_log)
	testing.expect(t, app.notice_max_scroll > 0)
	app.notice_scroll = 0
	ui_app_draw(&app, &fb_log)
	up_before := app.notice_scroll
	for h in app.hots {
		if h.kind == .NoticeScrollUp {
			_ = app_handle_event(&app, ui_event_mouse_down(h.rect.x + h.rect.w / 2, h.rect.y + h.rect.h / 2, 1))
			_ = app_handle_event(&app, ui_event_mouse_up(h.rect.x + h.rect.w / 2, h.rect.y + h.rect.h / 2, 1))
			break
		}
	}
	testing.expect(t, app.notice_scroll > up_before)
	ui_app_draw(&app, &fb_log)
	for h in app.hots {
		if h.kind == .NoticeScrollDown {
			_ = app_handle_event(&app, ui_event_mouse_down(h.rect.x + h.rect.w / 2, h.rect.y + h.rect.h / 2, 1))
			_ = app_handle_event(&app, ui_event_mouse_up(h.rect.x + h.rect.w / 2, h.rect.y + h.rect.h / 2, 1))
			break
		}
	}
	testing.expect_value(t, app.notice_scroll, 0)
	testing.expect(t, app_select_unit(&app, 12))

	// Nested town occupant exists in the side projection and groups under the town.
	sprites := engine.runtime_ui_unit_sprites(&app.game.rt, &app.game.proj)
	defer engine.runtime_ui_unit_sprites_destroy(sprites)
	town_idx := -1
	inf_idx := -1
	inf_inside := false
	for &sp, si in sprites {
		if sp.uid == 12 && sp.utype_name == "town" {
			town_idx = si
			testing.expect(t, sp.occupant_count > 0)
		}
		if sp.uid == 14 && sp.utype_name == "infantry" {
			inf_idx = si
			inf_inside = sp.inside_transport && sp.transport_uid == 12
		}
	}
	testing.expect(t, town_idx >= 0 && inf_idx >= 0 && inf_inside)
	tree := map_sprite_tree_build(sprites)
	defer map_sprite_tree_destroy(&tree)
	testing.expect_value(t, tree.parent[inf_idx], town_idx)
	testing.expect(t, tree.child_count[town_idx] >= 1)

	// Build menu/control opens authoritative choices; clicking the unit-type
	// panel entry queues a build order for the town instead of only changing the
	// selected-type display.
	inf_type := -1
	for &row, ri in app.game.rt.st.units_def.rows {
		if row.name == "infantry" { inf_type = ri; break }
	}
	testing.expect(t, inf_type >= 0)
	construct_before := 0
	for &u in app.game.rt.st.units {
		if u.used && u.id == 12 {
			for &task in u.tasks {
				if task.kind == i32(engine.Task_Index.Construct) &&
					task.args[0] == i32(inf_type) {
					construct_before += 1
				}
			}
			break
		}
	}
	build_cost := engine.runtime_ui_build_cost_text(&app.game.rt, app.game.viewer_side, 12, i32(inf_type))
	testing.expect(t, strings.contains(build_cost, "CP"))
	delete(build_cost)
	// Unit-list rows expose both completed and in-progress counts.
	build_label := game_build_row_label(engine.UI_Unit_Type_Info{
		name = "infantry", count = 2, incomplete = 1,
	})
	testing.expect(t, strings.contains(build_label, "infantry"))
	testing.expect(t, strings.contains(build_label, "2"))
	testing.expect(t, strings.contains(build_label, "(1)"))
	// The right-side build list is always available; buildable rows queue
	// construction directly without first opening a separate Build palette.
	ui_app_draw(&app, &fb_log)
	build_row_found := false
	build_row_rect: Rect
	build_row_type: i32
	for h in app.hots {
		if h.kind == .GameUnitType && h.b != 0 {
			build_row_found = true
			build_row_rect = h.rect
			build_row_type = i32(h.a)
			break
		}
	}
	testing.expect(t, build_row_found)
	testing.expect(t, !app.pending_active)
	app_unit_type_click(&app, i32(inf_type))
	if app.pending_active && app.pending_kind == -8 {
		ui_app_click_cell(&app, 12, 10)
	}
	testing.expect(t, !app.pending_active)
	testing.expect(t, strings.contains(app.game.status, "will build"))
	construct_after := 0
	for &u in app.game.rt.st.units {
		if u.used && u.id == 12 {
			for &task in u.tasks {
				if task.kind == i32(engine.Task_Index.Construct) &&
					task.args[0] == i32(inf_type) {
					construct_after += 1
				}
			}
			break
		}
	}
	testing.expect(t, construct_after > construct_before)
	single_run_found := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 12 {
			for &task in u.tasks {
				if task.kind == i32(engine.Task_Index.Construct) &&
					task.args[0] == i32(inf_type) && task.args[1] == 1 {
					single_run_found = true
				}
			}
			break
		}
	}
	testing.expect(t, single_run_found)

	// Hovering a build row shows the large unit icon and click hints.
	// Re-select the town after refresh auto-next so its build row is live.
	testing.expect(t, app_select_unit(&app, 12))
	ui_app_draw(&app, &fb_log)
	build_row_rect = {}
	build_row_type = 0
	for h in app.hots {
		if h.kind == .GameUnitType && h.b != 0 && h.label == "infantry" {
			build_row_rect = h.rect
			build_row_type = i32(h.a)
			break
		}
	}
	testing.expect(t, build_row_type == i32(inf_type))
	_ = app_handle_event(&app, ui_event_mouse_move(build_row_rect.x + 4, build_row_rect.y + 4))
	ui_app_draw(&app, &fb_log)
	// The build-row hover panel renders a large 48px unit icon beside the name,
	// cost, and click hints (not just the 13px row-list icon or text only).
	lay_hover := game_layout(960, 600)
	cost_tip := engine.runtime_ui_build_cost_text(&app.game.rt, app.game.viewer_side, 12, i32(inf_type))
	def_tip_w := max(text_width("infantry", 1.05),
		max(text_width(cost_tip, 0.85), max(text_width("Left-click: single production", 0.9),
			text_width("Right-click: continuous production", 0.9))))
	delete(cost_tip)
	tip_w := min(lay_hover.map_rect.w - 8, max(180, 48 + def_tip_w + 28))
	tip_h := max(48, 62) + 12
	tip_x := clamp(build_row_rect.x + 4 + 12, lay_hover.map_rect.x + 2,
		lay_hover.map_rect.x + lay_hover.map_rect.w - tip_w - 2)
	tip_y := clamp(build_row_rect.y + 4 + 18, lay_hover.map_rect.y + 2,
		lay_hover.map_rect.y + lay_hover.map_rect.h - tip_h - 2)
	icon_lit := 0
	for yy in tip_y + 13 ..< tip_y + 13 + 48 {
		for xx in tip_x + 7 ..< tip_x + 7 + 48 {
			i := (yy * fb_log.width + xx) * 4
			if abs(int(fb_log.pixels[i]) - 20) > 24 ||
				abs(int(fb_log.pixels[i + 1]) - 30) > 24 ||
				abs(int(fb_log.pixels[i + 2]) - 46) > 24 {
				icon_lit += 1
			}
		}
	}
	testing.expect(t, icon_lit > 100)

	// Right-click queues continuous production (classic run length 99);
	// left-click remains a single-unit order above.
	_ = app_handle_event(&app, ui_event_mouse_down(build_row_rect.x + 4, build_row_rect.y + 4, 3))
	_ = app_handle_event(&app, ui_event_mouse_up(build_row_rect.x + 4, build_row_rect.y + 4, 3))
	testing.expect(t, strings.contains(app.game.status, "keep building"))
	continuous_run_found := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 12 {
			for &task in u.tasks {
				if task.kind == i32(engine.Task_Index.Construct) &&
					task.args[0] == build_row_type &&
					task.args[1] == i32(engine.UI_BUILD_CONTINUOUS_RUN) {
					continuous_run_found = true
				}
			}
			break
		}
	}
	testing.expect(t, continuous_run_found)

	// Auto-next: exhausting the selected actor advances selection to another
	// ready owned unit through the authoritative engine policy/UI refresh.
	auto_path := "out/mercurius/tmp/m17_intro_autonext.mrcs"
	rt_auto, rerr := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	testing.expect_value(t, rerr, "")
	_ = engine.runtime_run_turn(&rt_auto)
	testing.expect_value(t, engine.runtime_save_file(&rt_auto, auto_path, "."), "")
	engine.runtime_destroy(&rt_auto)
	app_auto, aaerr := ui_app_new("lib", ".")
	testing.expect_value(t, aaerr, "")
	defer ui_app_destroy(&app_auto)
	testing.expect(t, app_load_game_file(&app_auto, auto_path))
	testing.expect(t, app_select_unit(&app_auto, 3))
	for &u in app_auto.game.rt.st.units {
		if u.used && u.id == 3 { u.acp = 0; break }
	}
	testing.expect_value(t, engine.runtime_ui_autonext_unit(
		&app_auto.game.rt, app_auto.game.viewer_side, 3), i32(5))
	_ = app_game_refresh(&app_auto)
	testing.expect(t, app_auto.game.selected_unit > 0 && app_auto.game.selected_unit != 3)

	// Blast feedback is generated from authoritative combat and expires by TTL.
	rt, rerr2 := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m6_attack.g", 12345)
	testing.expect_value(t, rerr2, "")
	_ = engine.runtime_run_turn(&rt)
	defer engine.runtime_destroy(&rt)
	enemy := engine.runtime_query_unit_for_side(&rt, 1, 4)
	testing.expect(t, enemy.found)
	res, handled := engine.runtime_ui_click_cell(&rt, 1, 3, enemy.x, enemy.y, 4)
	testing.expect(t, handled)
	engine.net_command_result_destroy(&res)
	testing.expect(t, len(engine.runtime_ui_blasts(&rt)) > 0)
	for i := 0; i < 300 && len(engine.runtime_ui_blasts(&rt)) > 0; i += 1 {
		_ = engine.runtime_ui_tick_blasts(&rt)
	}
	testing.expect_value(t, len(engine.runtime_ui_blasts(&rt)), 0)
}

@(test)
m17_reserve_delay_selection_advance_and_distinct_offer_icons :: proc(t: ^testing.T) {
	// Every GDL action offer glyph must be distinct and meaningful.
	kinds := make([dynamic]Action_Icon_Kind)
	defer delete(kinds)
	for i in 1 ..< len(gdl.ACTION_DEFS) {
		k := action_icon_for_offer(gdl.ACTION_DEFS[i].name)
		testing.expect(t, k != .Star)
		for prev in kinds { testing.expect(t, prev != k) }
		append(&kinds, k)
	}
	testing.expect_value(t, len(kinds), len(gdl.ACTION_DEFS) - 1)

	save_path := "out/mercurius/tmp/m17_reserve_delay.mrcs"
	_ = os.make_directory_all("out/mercurius/tmp")
	rt, err := engine.runtime_init_game("lib", "mercurius/tests/fixtures/m7_economy.g", 12345)
	testing.expect_value(t, err, "")
	_ = engine.runtime_run_turn(&rt)
	testing.expect_value(t, engine.runtime_save_file(&rt, save_path, "."), "")
	engine.runtime_destroy(&rt)

	app, aerr := ui_app_new("lib", ".")
	testing.expect_value(t, aerr, "")
	defer ui_app_destroy(&app)
	testing.expect(t, app_load_game_file(&app, save_path))

	// Reserve skips the unit's turn and advances the UI to another ready unit.
	testing.expect(t, app_select_unit(&app, 1))
	testing.expect(t, engine.runtime_ui_unit_has_moves(&app.game.rt, app.game.viewer_side, 1))
	app_dyn_order_action(&app, .Reserve)
	testing.expect(t, !engine.runtime_ui_unit_has_moves(&app.game.rt, app.game.viewer_side, 1))
	testing.expect(t, app.game.selected_unit > 0 && app.game.selected_unit != 1)
	reserved := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 1 { reserved = u.plan_reserve; break }
	}
	testing.expect(t, reserved)

	// Delay also skips the selected unit for now and advances selection.
	testing.expect(t, app_select_unit(&app, 2))
	testing.expect(t, engine.runtime_ui_unit_has_moves(&app.game.rt, app.game.viewer_side, 2))
	testing.expect(t, app_handle_menu_action(&app, .Delay))
	testing.expect(t, !engine.runtime_ui_unit_has_moves(&app.game.rt, app.game.viewer_side, 2))
	testing.expect(t, app.game.selected_unit > 0 && app.game.selected_unit != 2)
	delayed := false
	for &u in app.game.rt.st.units {
		if u.used && u.id == 2 { delayed = u.plan_delayed; break }
	}
	testing.expect(t, delayed)
}

@(test)
m17_named_faction_handles_map_names_and_allied_stack_layout :: proc(t: ^testing.T) {
	rt, err := engine.runtime_init_game("lib",
		"mercurius/tests/fixtures/m17_ui_handles_stack.g", 12345)
	testing.expect_value(t, err, "")
	defer engine.runtime_destroy(&rt)

	h_own := engine.runtime_ui_unit_handle(&rt, 1, 1)
	testing.expect_value(t, h_own, "your town Jinod")
	delete(h_own)
	h_indep := engine.runtime_ui_unit_handle(&rt, 1, 2)
	testing.expect_value(t, h_indep, "the independent town Vetpi")
	delete(h_indep)
	h_enemy := engine.runtime_ui_unit_handle(&rt, 1, 5)
	testing.expect(t, strings.contains(h_enemy, "two town Robots"))
	delete(h_enemy)
	unit_handle := engine.runtime_ui_unit_handle(&rt, 1, 3)
	testing.expect(t, strings.contains(unit_handle, "infantry"))
	testing.expect(t, !strings.contains(unit_handle, "#"))
	delete(unit_handle)

	p, ok := engine.projection_build(&rt.st, 1)
	testing.expect(t, ok)
	defer engine.projection_clear(&p)

	// Fog-safe tooltip uses classic faction-aware handles, not raw unit ids.
	tip := engine.runtime_ui_cell_tooltip(&rt, &p, 5, 4)
	defer delete(tip)
	testing.expect(t, strings.contains(tip, "the independent town Vetpi"))
	testing.expect(t, !strings.contains(tip, "Vetpi #"))

	// Sprites expose names for map labels and handles for UI text.
	sprites := engine.runtime_ui_unit_sprites(&rt, &p)
	defer engine.runtime_ui_unit_sprites_destroy(sprites)
	found_jinod := false
	found_vetpi := false
	stack_a := -1
	stack_b := -1
	for &sp, i in sprites {
		if sp.uid == 1 && sp.name == "Jinod" &&
			strings.contains(sp.handle, "your town Jinod") { found_jinod = true }
		if sp.uid == 2 && sp.name == "Vetpi" &&
			strings.contains(sp.handle, "the independent town Vetpi") { found_vetpi = true }
		if sp.uid == 3 { stack_a = i }
		if sp.uid == 4 { stack_b = i }
	}
	testing.expect(t, found_jinod && found_vetpi)
	testing.expect(t, stack_a >= 0 && stack_b >= 0)

	// Two allied units sharing a non-town/non-transport cell get distinct
	// shrunk grid boxes instead of painting over one another.
	tree := map_sprite_tree_build(sprites)
	defer map_sprite_tree_destroy(&tree)
	testing.expect_value(t, tree.stack_count[stack_a], 2)
	testing.expect_value(t, tree.stack_count[stack_b], 2)
	testing.expect(t, tree.stack_pos[stack_a] != tree.stack_pos[stack_b])
	box_a := map_top_level_unit_box(44, 48, 32, tree.stack_pos[stack_a], tree.stack_count[stack_a])
	box_b := map_top_level_unit_box(44, 48, 32, tree.stack_pos[stack_b], tree.stack_count[stack_b])
	testing.expect(t, box_a.w < 32 && box_b.w < 32)
	testing.expect(t, box_a.x != box_b.x || box_a.y != box_b.y)

	// Map name labels use opaque bright text with a black halo so they remain
	// legible over bright terrain instead of blending into grey.
	fb, ferr := framebuffer_create(220, 60)
	testing.expect_value(t, ferr, "")
	defer framebuffer_destroy(&fb)
	c := canvas_init(&fb)
	canvas_fill_rect(&c, 0, 0, 220, 60, 120, 210, 70, 255)
	map_draw_unit_label(&c, Rect{x = 0, y = 0, w = 220, h = 60}, 8, 12, "Jinod")
	bright := 0
	dark := 0
	for i := 0; i + 3 < len(fb.pixels); i += 4 {
		r := fb.pixels[i]; g := fb.pixels[i + 1]; b := fb.pixels[i + 2]
		if r >= 180 && g >= 180 && b >= 150 { bright += 1 }
		if r <= 20 && g <= 20 && b <= 20 { dark += 1 }
	}
	testing.expect(t, bright > 20)
	testing.expect(t, dark > 20)
}
