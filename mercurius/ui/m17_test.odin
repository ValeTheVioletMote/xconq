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
