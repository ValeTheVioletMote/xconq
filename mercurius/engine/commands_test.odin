package engine

import "core:strings"
import "core:testing"

import "mercurius:gdl"

check_command_codec_roundtrip :: proc(t: ^testing.T, cmd: Command_State) {
	script := command_format_script(cmd)
	parsed, err := parse_command_text(nil, script)
	testing.expect_value(t, err, "")
	testing.expect(t, command_equal(cmd, parsed))
	command_destroy(&parsed)
	delete(script)

	bin := command_encode_binary(cmd)
	dec, derr := command_decode_binary(bin)
	testing.expect_value(t, derr, "")
	testing.expect(t, command_equal(cmd, dec))
	command_destroy(&dec)
	delete(bin)

	frame := command_encode_protocol(42, cmd)
	seq, pdec, perr := command_decode_protocol(frame)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, seq, u32(42))
	testing.expect(t, command_equal(cmd, pdec))
	command_destroy(&pdec)
	delete(frame)
}

@(test)
typed_registries_and_command_classification_cover_inventory :: proc(t: ^testing.T) {
	testing.expect_value(t, len(gdl.ACTION_DEFS), 24)
	testing.expect_value(t, len(gdl.TASK_DEFS), 17)
	testing.expect_value(t, len(gdl.PLAN_DEFS), 6)
	testing.expect_value(t, len(gdl.COMMAND_DEFS), 104)
	for row, i in gdl.COMMAND_DEFS {
		class := command_classify_name(row.name)
		testing.expect(t, class != .Unknown, "every historical command needs an explicit classification")
		cmd := Command_State{
			side_id = 1,
			unit_id = 1,
			verb_kind = .Named_Command,
			name = strings.clone(row.name),
			raw_args = strings.clone("1 2"),
			class = class,
			verb_index = i32(i),
			prefix = 2,
		}
		check_command_codec_roundtrip(t, cmd)
		command_destroy(&cmd)
	}
	for row, i in gdl.ACTION_DEFS {
		kind, ok := action_lookup(row.name)
		testing.expect(t, ok && kind == i32(i))
		cmd := Command_State{
			side_id = 1,
			unit_id = 1,
			verb_kind = .Action,
			name = strings.clone(row.name),
			class = .Core_Action,
			verb_index = i32(i),
			prefix = -1,
			arg_count = i32(len(row.argtypes)),
		}
		check_command_codec_roundtrip(t, cmd)
		command_destroy(&cmd)
	}
	for row, i in gdl.TASK_DEFS {
		kind, ok := task_lookup(row.name)
		testing.expect(t, ok && kind == i32(i))
		cmd := Command_State{
			side_id = 1,
			unit_id = 1,
			verb_kind = .Task,
			name = strings.clone(row.name),
			class = .Core_Task,
			verb_index = i32(i),
			prefix = -1,
			arg_count = i32(len(row.argtypes)),
		}
		check_command_codec_roundtrip(t, cmd)
		command_destroy(&cmd)
	}
}

@(test)
action_result_taxonomy_matches_generated_historical_events :: proc(t: ^testing.T) {
	testing.expect_value(t, gdl.result_name(RESULT_OK), "action-ok")
	testing.expect_value(t, gdl.result_name(RESULT_DONE), "action-done")
	testing.expect_value(t, gdl.result_name(RESULT_CANNOT_DO), "cannot-do")
	code, ok := gdl.result_code("cannot-do")
	testing.expect(t, ok)
	testing.expect_value(t, code, RESULT_CANNOT_DO)
	testing.expect(t, action_result_success(RESULT_OK))
	testing.expect(t, action_result_success(RESULT_DONE))
	testing.expect(t, !action_result_success(RESULT_ERROR))
	testing.expect(t, action_check_valid(RESULT_OK))
	testing.expect(t, !action_check_valid(RESULT_DONE))
	testing.expect_value(t, action_check_implemented(i32(Action_Index.None)), true)
	testing.expect_value(t, action_check_implemented(i32(Action_Index.Disband)), true)
	testing.expect_value(t, action_do_implemented(i32(Action_Index.None)), true)
}

@(test)
command_codecs_roundtrip_binary_script_protocol_and_save :: proc(t: ^testing.T) {
	rt, err := runtime_init("lib", "duel", 12345, nil)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")
	cmd := Command_State{
		side_id = 1,
		unit_id = 1,
		verb_kind = .Action,
		name = strings.clone("move"),
		class = .Core_Action,
		verb_index = i32(Action_Index.Move),
		prefix = -1,
		arg_count = 3,
	}
	cmd.args[0] = 10
	cmd.args[1] = 8
	cmd.args[2] = 0
	defer command_destroy(&cmd)

	bin := command_encode_binary(cmd)
	defer delete(bin)
	dec, derr := command_decode_binary(bin)
	testing.expect_value(t, derr, "")
	testing.expect(t, command_equal(cmd, dec))
	command_destroy(&dec)

	frame := command_encode_protocol(77, cmd)
	defer delete(frame)
	seq, pdec, perr := command_decode_protocol(frame)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, seq, u32(77))
	testing.expect(t, command_equal(cmd, pdec))
	command_destroy(&pdec)

	// Protocol rejects bad magic/version/truncation.
	bad := []u8{'B', 'A', 'D'}
	_, _, berr := command_decode_protocol(bad)
	testing.expect(t, berr != "")

	// Save codec carries the command log through the typed Game_State.
	out := runtime_execute_parsed(&rt, &cmd)
	_ = out
	state := runtime_to_state(&rt)
	defer state_destroy(&state)
	state_bytes := state_serialize(&state)
	defer delete(state_bytes)
	decoded, serr := state_deserialize(state_bytes)
	defer state_destroy(&decoded)
	testing.expect_value(t, serr, "")
	testing.expect(t, len(decoded.commands) >= 1)
	if len(decoded.commands) >= 1 {
		testing.expect(t, command_equal(cmd, decoded.commands[0]))
	}
	state_bytes2 := state_serialize(&decoded)
	defer delete(state_bytes2)
	testing.expect_value(t, len(state_bytes2), len(state_bytes))
	if len(state_bytes2) == len(state_bytes) {
		for i := 0; i < len(state_bytes); i += 1 {
			if state_bytes[i] != state_bytes2[i] {
				testing.expect(t, false, "state save codec changed command payload")
				break
			}
		}
	}
}

@(test)
headless_action_pipeline_matches_framework_results_and_rejections :: proc(t: ^testing.T) {
	rt, err := runtime_init("lib", "duel", 12345, nil)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	// Accepted/rejected action results match the historical execute_action path.
	run :: proc(t: ^testing.T, rt: ^Runtime, line, expected_result, expected_line: string) {
		out, cmd, perr := runtime_execute_line(rt, line)
		testing.expect_value(t, perr, "")
		testing.expect_value(t, action_result_name(out.result_code), expected_result)
		testing.expect_value(t, out.has_action_line, true)
		text := runtime_action_line(rt, out.actor_id, out.action, out.result_code)
		testing.expect_value(t, text, expected_line)
		delete(text)
		command_destroy(&cmd)
	}
	run(t, &rt, "(1 1 none)", "action-done", "s1 T 1 (10,7) tries [] - action-done")
	run(t, &rt, "(1 1 move 100 100 0)", "action-error", "s1 T 1 (10,7) tries [move 100 100 0] - action-error")
	run(t, &rt, "(1 1 disband)", "cannot-do", "s1 T 1 (10,7) tries [disband] - cannot-do")
	run(t, &rt, "(1 1 change-type 99)", "action-error", "s1 T 1 (10,7) tries [change-type 99] - action-error")

	// Malformed commands and rejection taxonomy.
	_, perr := parse_command_text(&rt.st, "(1 1")
	testing.expect(t, perr != "")
	_, perr2 := parse_command_text(&rt.st, "(1 1 frobnicate 1)")
	testing.expect(t, perr2 != "")

	out, cmd, e := runtime_execute_line(&rt, "(1 1 move 10)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Rejected)
	testing.expect_value(t, out.reason, Reject_Reason.InvalidArgs)
	testing.expect_value(t, out.has_action_line, false)
	command_destroy(&cmd)

	out, cmd, e = runtime_execute_line(&rt, "(1 99 none)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.reason, Reject_Reason.UnknownUnit)
	command_destroy(&cmd)

	// Foreign unit: side 2 may not command side 1's tank.
	out, cmd, e = runtime_execute_line(&rt, "(2 1 none)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.reason, Reject_Reason.ForeignUnit)
	command_destroy(&cmd)

	// Classified-only UI/system commands are explicit, not silently dropped.
	out, cmd, e = runtime_execute_line(&rt, "(1 1 save)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.ClassifiedOnly)
	testing.expect_value(t, out.reason, Reject_Reason.ClassifiedOnly)
	command_destroy(&cmd)
	out, cmd, e = runtime_execute_line(&rt, "(1 1 zoom-in)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.ClassifiedOnly)
	command_destroy(&cmd)

	// Out-of-turn rejection after the side finishes.
	out, cmd, e = runtime_execute_line(&rt, "(1 1 fin)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	out, cmd, e = runtime_execute_line(&rt, "(1 1 none)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.reason, Reject_Reason.OutOfTurn)
	command_destroy(&cmd)

	// Legality/reason query API.
	q := runtime_query_action(&rt, 1, Action_State{kind = i32(Action_Index.None)})
	testing.expect_value(t, q.result, RESULT_DONE)
	testing.expect(t, action_result_success(q.result))
	testing.expect(t, q.check_implemented && q.do_implemented)
	q2 := runtime_query_action(&rt, 1, Action_State{kind = i32(Action_Index.Disband)})
	testing.expect_value(t, q2.result, RESULT_CANNOT_DO)
	testing.expect(t, q2.check_implemented)
	testing.expect(t, !q2.do_implemented)
	q3 := runtime_query_action(&rt, 1, Action_State{kind = i32(Action_Index.Attack), args = {2, 100, 0, 0}})
	testing.expect(t, q3.check_implemented)
	testing.expect(t, q3.do_implemented)
}

@(test)
plan_and_task_lifecycle_queue_execution_and_typed_roundtrip :: proc(t: ^testing.T) {
	rt, err := runtime_init("lib", "duel", 12345, nil)
	defer runtime_destroy(&rt)
	testing.expect_value(t, err, "")

	// Queue a sentry task and step the passive plan.
	out, cmd, e := runtime_execute_line(&rt, "(1 1 task sentry 2)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	q := runtime_query_plan(&rt, 1)
	testing.expect_value(t, len(q.tasks), 1)
	testing.expect_value(t, q.tasks[0].kind, i32(Task_Index.Sentry))
	testing.expect_value(t, q.tasks[0].args[0], i32(2))
	query_plan_result_destroy(&q)

	testing.expect_value(t, runtime_step_unit_plan(&rt, 1), 1)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, len(q.tasks), 1)
	testing.expect_value(t, q.tasks[0].args[0], i32(1))
	testing.expect_value(t, q.tasks[0].execnum, i32(1))
	testing.expect_value(t, q.reserve, true)
	testing.expect_value(t, q.last_task_outcome, Task_Outcome.Incomplete)
	testing.expect_value(t, q.execs_this_turn, i32(1))
	query_plan_result_destroy(&q)

	ph_set_unit_reserve(&rt.st, action_find_unit_alive(&rt.st, 1), false, false)
	testing.expect_value(t, runtime_step_unit_plan(&rt, 1), 1)
	ph_set_unit_reserve(&rt.st, action_find_unit_alive(&rt.st, 1), false, false)
	testing.expect_value(t, runtime_step_unit_plan(&rt, 1), 1)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, len(q.tasks), 0)
	testing.expect_value(t, q.last_task_outcome, Task_Outcome.Complete)
	query_plan_result_destroy(&q)

	// Typed state carries the completed-plan bookkeeping and task queue.
	out, cmd, e = runtime_execute_line(&rt, "(1 1 task none)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	out, cmd, e = runtime_execute_line(&rt, "(1 1 task sentry 1)")
	testing.expect_value(t, e, "")
	command_destroy(&cmd)
	state := runtime_to_state(&rt)
	defer state_destroy(&state)
	testing.expect_value(t, len(state.units), 2)
	testing.expect(t, state.units[0].has_plan)
	testing.expect_value(t, len(state.units[0].plan.tasks), 2)
	testing.expect_value(t, state.units[0].plan.tasks[0].kind, i32(Task_Index.Sentry))
	testing.expect_value(t, state.units[0].plan.last_task_outcome, Task_Outcome.Complete)
	bytes := state_serialize(&state)
	defer delete(bytes)
	decoded, derr := state_deserialize(bytes)
	defer state_destroy(&decoded)
	testing.expect_value(t, derr, "")
	testing.expect_value(t, len(decoded.units[0].plan.tasks), 2)
	testing.expect_value(t, decoded.units[0].plan.tasks[0].kind, i32(Task_Index.Sentry))
	testing.expect_value(t, decoded.units[0].actor_present, state.units[0].actor_present)
	testing.expect_value(t, decoded.units[0].next_action.kind, state.units[0].next_action.kind)

	// Plan lifecycle flags and clear-plan.
	out, cmd, e = runtime_execute_line(&rt, "(1 1 reserve 1)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, q.reserve, true)
	query_plan_result_destroy(&q)
	out, cmd, e = runtime_execute_line(&rt, "(1 1 clear-plan 1)")
	testing.expect_value(t, e, "")
	testing.expect_value(t, out.status, Command_Status.Accepted)
	command_destroy(&cmd)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, len(q.tasks), 0)
	testing.expect_value(t, q.reserve, false)
	testing.expect_value(t, q.asleep, false)
	testing.expect_value(t, q.waiting_for_tasks, false)
	testing.expect_value(t, q.last_task_outcome, Task_Outcome.Unknown)
	query_plan_result_destroy(&q)

	out, cmd, e = runtime_execute_line(&rt, "(1 1 sleep 1)")
	testing.expect_value(t, e, "")
	command_destroy(&cmd)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, q.asleep, true)
	query_plan_result_destroy(&q)
	out, cmd, e = runtime_execute_line(&rt, "(1 1 wake 1)")
	testing.expect_value(t, e, "")
	command_destroy(&cmd)
	q = runtime_query_plan(&rt, 1)
	testing.expect_value(t, q.asleep, false)
	testing.expect_value(t, q.reserve, false)
	query_plan_result_destroy(&q)

	// Headless unit/cell queries expose only public state.
	uq := runtime_query_unit(&rt, 1)
	testing.expect(t, uq.found)
	testing.expect_value(t, uq.id, i32(1))
	testing.expect_value(t, uq.side_id, i32(1))
	testing.expect_value(t, uq.utype_name, "tank")
	cq := runtime_query_cell(&rt, 10, 7)
	testing.expect(t, cq.in_area)
	testing.expect_value(t, cq.terrain_type, i32(0))
	_ = strings.clone
}
