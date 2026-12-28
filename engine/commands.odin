package engine

import "core:fmt"
import "core:strconv"
import "core:strings"

import "mercurius:gdl"

// M4 command/action/task/plan framework. Definitions are sourced only from the
// generated tables in mercurius:gdl; this file adds typed runtime values,
// explicit command classification, deterministic codecs, and the shared action
// dispatcher. Rule-specific action/task implementations are added by their
// owning milestones without changing this pipeline or result taxonomy.

MAX_ACTION_ARGS :: 4
MAX_TASK_ARGS   :: 6
MAX_COMMAND_ARGS :: 8

ACTION_NONE_INDEX :: i32(0)
TASK_NONE_INDEX   :: i32(0)
PLAN_NONE_INDEX   :: i32(0)
PLAN_PASSIVE_INDEX :: i32(1)

Action_Index :: enum i32 {
	None = 0,
	Move,
	Enter,
	Attack,
	Overrun,
	Fire_At,
	Fire_Into,
	Capture,
	Detonate,
	Produce,
	Extract,
	Transfer,
	Develop,
	Tool_Up,
	Create_In,
	Create_At,
	Build,
	Repair,
	Disband,
	Change_Type,
	Change_Side,
	Alter_Terrain,
	Add_Terrain,
	Remove_Terrain,
}

Task_Index :: enum i32 {
	None = 0,
	Build,
	Capture,
	Collect,
	Construct,
	Develop,
	Disband,
	Hit_Pos,
	Hit_Unit,
	Move_Dir,
	Move_To,
	Occupy,
	Pickup,
	Produce,
	Repair,
	Resupply,
	Sentry,
}

Plan_Type :: enum i32 {
	None = 0,
	Passive,
	Defensive,
	Exploratory,
	Offensive,
	Improving,
}

Action_State :: struct {
	kind:  i32, // index into gdl.ACTION_DEFS
	args:  [MAX_ACTION_ARGS]i32,
	actee: i32, // raw historical actee id; 0 means self
}

Task_Outcome :: enum i32 {
	Unknown = 0,
	Failed = 1,
	Incomplete = 2,
	Prepped_Action = 3,
	Complete = 4,
}

Task_State :: struct {
	kind:     i32, // index into gdl.TASK_DEFS
	args:     [MAX_TASK_ARGS]i32,
	execnum:  i32,
	retrynum: i32,
}

Plan_State :: struct {
	kind:                   i32, // Plan_Type
	creation_turn:          i32,
	initial_turn:           i32,
	final_turn:             i32,
	asleep:                 bool,
	reserve:                bool,
	delayed:                bool,
	waiting_for_tasks:      bool,
	ai_control:             bool,
	supply_alarm:           bool,
	supply_is_low:          bool,
	waiting_for_transport:  bool,
	main_goal:              State_Value,
	formation:              State_Value,
	tasks:                  [dynamic]Task_State,
	last_action:            Action_State,
	last_result:            i32,
	last_task:              Task_State,
	last_task_outcome:      Task_Outcome,
	execs_this_turn:        i32,
	funit_id:               i32,
}

Actor_State :: struct {
	present:      bool,
	init_acp:     i32,
	acp:          i32,
	actual_moves: i32,
	next_action:  Action_State,
}

Verb_Kind :: enum u8 {
	Unknown,
	Action,
	Task,
	Named_Command,
	Builtin,
}

Command_Class :: enum u8 {
	Unknown,
	Core_Action,
	Core_Task,
	Unit_Control,
	Plan_Control,
	Query,
	Setup,
	Diplomacy,
	UI_Only,
	System_Only,
	Debug_Only,
	Design_Only,
}

Command_State :: struct {
	side_id:    i32, // explicit acting side id, -1 if omitted
	unit_id:    i32, // explicit actor unit id, -1 if omitted
	verb_kind:  Verb_Kind,
	name:       string, // owned; canonical action/task/command/builtin name
	prefix:     i32, // historical prefix arg, -1 if absent
	raw_args:   string, // owned; canonical textual args for named commands
	args:       [MAX_COMMAND_ARGS]i32,
	arg_count:  i32,
	class:      Command_Class,
	verb_index: i32,
}

Reject_Reason :: enum u8 {
	None,
	Malformed,
	UnknownCommand,
	UnknownAction,
	UnknownTask,
	UnknownVerb,
	InvalidArgs,
	UnknownSide,
	UnknownUnit,
	OutOfTurn,
	ForeignUnit,
	GameOver,
	ClassifiedOnly,
	Unsupported,
	NoActor,
	NoPlan,
	ActionResultRejected,
	Unauthorized,
	NotHost,
	SetupClosed,
	Internal,
}

Command_Status :: enum u8 {
	Accepted,
	Rejected,
	ClassifiedOnly,
	Unsupported,
}

Command_Outcome :: struct {
	status:        Command_Status,
	reason:        Reject_Reason,
	result_code:   i32,
	task_outcome:  Task_Outcome,
	action:        Action_State,
	has_action_line: bool,
	actor_id:      i32,
	actor_pre_valid: bool,
	actor_pre_x:   i32,
	actor_pre_y:   i32,
	actor_pre_z:   i32,
	actor_pre_transport_id: i32,
	actor_pre_utype: i32,
	actor_pre_side:  i32,
	pre_action_valid: bool,
	pre_action_len:   int,
	pre_action_text:  [512]u8,
}

Action_Query :: struct {
	action:            Action_State,
	result:            i32,
	check_implemented: bool,
	do_implemented:    bool,
}

Command_Result_Code :: enum i32 {
	Any_OK = 36,
	Any_Error = 37,
	Any_Cannot_Do = 38,
	Any_Occ_Cannot_Do = 39,
	Any_No_ACP = 40,
	Any_No_Material = 41,
	Any_No_Ammo = 42,
	Any_Too_Far = 43,
	Any_Too_Near = 44,
	Any_Done = 45,
}

RESULT_OK :: gdl.RESULT_ANY_OK
RESULT_ERROR :: gdl.RESULT_ANY_ERROR
RESULT_CANNOT_DO :: gdl.RESULT_ANY_CANNOT_DO
RESULT_OCC_CANNOT_DO :: gdl.RESULT_ANY_OCC_CANNOT_DO
RESULT_NO_ACP :: gdl.RESULT_ANY_NO_ACP
RESULT_NO_MATERIAL :: gdl.RESULT_ANY_NO_MATERIAL
RESULT_NO_AMMO :: gdl.RESULT_ANY_NO_AMMO
RESULT_TOO_FAR :: gdl.RESULT_ANY_TOO_FAR
RESULT_TOO_NEAR :: gdl.RESULT_ANY_TOO_NEAR
RESULT_DONE :: gdl.RESULT_ANY_DONE
RESULT_MOVE_NO_MP :: gdl.RESULT_MOVE_NO_MP
RESULT_MOVE_BLOCKING_ZOC :: gdl.RESULT_MOVE_BLOCKING_ZOC
RESULT_MOVE_CANNOT_LEAVE_WORLD :: gdl.RESULT_MOVE_CANNOT_LEAVE_WORLD
RESULT_MOVE_DEST_FULL :: gdl.RESULT_MOVE_DEST_FULL
RESULT_MOVE_UNIT_GONE :: gdl.RESULT_MOVE_UNIT_GONE
RESULT_MOVE_NO_PATH :: gdl.RESULT_MOVE_NO_PATH
RESULT_CONSTRUCT_NO_TOOLING :: gdl.RESULT_CONSTRUCT_NO_TOOLING
RESULT_ATTACK_CANNOT_HIT :: gdl.RESULT_ATTACK_CANNOT_HIT
RESULT_OVERRUN_CANNOT_HIT :: gdl.RESULT_OVERRUN_CANNOT_HIT
RESULT_OVERRUN_FAILED :: gdl.RESULT_OVERRUN_FAILED
RESULT_OVERRUN_SUCCEEDED :: gdl.RESULT_OVERRUN_SUCCEEDED
RESULT_FIRE_BLOCKED :: gdl.RESULT_FIRE_BLOCKED
RESULT_FIRE_CANNOT_HIT :: gdl.RESULT_FIRE_CANNOT_HIT
RESULT_FIRE_INTO_OUTSIDE_WORLD :: gdl.RESULT_FIRE_INTO_OUTSIDE_WORLD
RESULT_CAPTURE_FAILED :: gdl.RESULT_CAPTURE_FAILED
RESULT_CAPTURE_SUCCEEDED :: gdl.RESULT_CAPTURE_SUCCEEDED
RESULT_BUILD_COMPLETED :: gdl.RESULT_BUILD_COMPLETED
RESULT_EXTRACT_NO_SOURCE :: gdl.RESULT_EXTRACT_NO_SOURCE

action_result_name :: proc(code: i32) -> string {
	return gdl.hevt_name(code)
}

action_result_success :: proc(code: i32) -> bool {
	return code == gdl.RESULT_ANY_OK || code == gdl.RESULT_ANY_DONE ||
		code == gdl.RESULT_CAPTURE_SUCCEEDED ||
		code == gdl.RESULT_OVERRUN_SUCCEEDED ||
		code == gdl.RESULT_BUILD_COMPLETED
}

action_check_valid :: proc(code: i32) -> bool {
	// Matches historical valid(x) macro: only A_ANY_OK.
	return code == gdl.RESULT_ANY_OK
}

action_lookup :: proc(name: string) -> (i32, bool) {
	for row, i in gdl.ACTION_DEFS {
		if row.name == name {
			return i32(i), true
		}
	}
	return -1, false
}

task_lookup :: proc(name: string) -> (i32, bool) {
	for row, i in gdl.TASK_DEFS {
		if row.name == name {
			return i32(i), true
		}
	}
	return -1, false
}

plan_lookup :: proc(name: string) -> (i32, bool) {
	i := gdl.plan_def_index(name)
	if i < 0 { return -1, false }
	return i32(i), true
}

command_lookup :: proc(name: string) -> (i32, bool) {
	for row, i in gdl.COMMAND_DEFS {
		if row.name == name {
			return i32(i), true
		}
	}
	return -1, false
}

builtin_lookup :: proc(name: string) -> bool {
	switch name {
	case "debug", "debugm", "debugg", "sides", "units", "actors", "cells",
		"task", "fin", "finall", "again", "*", "run", "save", "eval",
		"help", "print", "memory", "quit", "side", "unit":
		return true
	}
	return false
}

command_classify_name :: proc(name: string) -> Command_Class {
	switch name {
	// Action-producing playable commands.
	case "detonate", "attack", "add-terrain", "change-type", "disband",
		"embark", "disembark", "fire", "fire-into", "give-unit",
		"produce", "produce-unit", "repair", "remove-terrain", "give",
		"take":
		return .Core_Action

	// Movement/task-producing playable commands.
	case "southwest", "southwest-multiple", "west", "west-multiple",
		"south", "south-multiple", "north", "north-multiple", "east",
		"east-multiple", "northeast", "northeast-multiple", "southeast",
		"southeast-multiple", "northwest", "northwest-multiple",
		"move-to", "idle", "return", "collect":
		return .Core_Task

	// Unit control commands.
	case "reserve", "sleep", "wake", "wakeall", "auto", "name":
		return .Unit_Control

	// Plan lifecycle commands.
	case "clear-plan", "delay", "replan", "formation":
		return .Plan_Control

	// Headless query / inspection commands.
	case "distance", "in", "side", "unit", "version", "warranty", "copying":
		return .Query

	// Setup, diplomacy, and side-level playable commands.
	case "add-player", "ai", "c-rate", "distrust", "doctrine", "draw",
		"rate", "release", "research", "resign", "run", "submit", "trust",
		"agreement-draft", "agreement-drafter", "agreement-propose",
		"agreement-proposer", "agreement-sign", "agreement-signer",
		"agreement-term":
		return .Setup

	// Message/communication command.
	case "message":
		return .Diplomacy

	// UI-only commands that require a display/map/selection context.
	case "up", "down", "recenter", "help", "angle", "escape", "zoom-out",
		"zoom-in", "flash", "survey", "map", "new-map", "orders", "print",
		"world-map", "follow-action", "other", "refresh", "if":
		return .UI_Only

	// System commands.
	case "end-turn", "quit", "save", "Wlog", "design", "gdl":
		return .System_Only

	// Debug toggles.
	case "DD", "DG", "DM", "DP", "DT":
		return .Debug_Only
	}
	return .Unknown
}

command_classify :: proc(cmd: ^Command_State) -> Command_Class {
	if cmd.verb_kind == .Builtin {
		switch cmd.name {
		case "units", "sides", "actors", "cells", "task":
			return .Query if cmd.name != "task" else .Core_Task
		case "fin", "finall", "quit", "save":
			return .System_Only
		case "debug", "debugm", "debugg":
			return .Debug_Only
		case "run":
			return .Setup
		}
		return .UI_Only
	}
	return command_classify_name(cmd.name)
}

command_destroy :: proc(cmd: ^Command_State) {
	if len(cmd.name) > 0 { delete(cmd.name) }
	if len(cmd.raw_args) > 0 { delete(cmd.raw_args) }
	cmd^ = {}
}

command_clone :: proc(cmd: Command_State) -> Command_State {
	out := cmd
	out.name = strings.clone(cmd.name)
	out.raw_args = strings.clone(cmd.raw_args)
	return out
}

command_equal :: proc(a, b: Command_State) -> bool {
	if a.side_id != b.side_id || a.unit_id != b.unit_id ||
		a.verb_kind != b.verb_kind || a.name != b.name ||
		a.prefix != b.prefix || a.raw_args != b.raw_args ||
		a.arg_count != b.arg_count || a.class != b.class ||
		a.verb_index != b.verb_index {
		return false
	}
	for i := 0; i < MAX_COMMAND_ARGS; i += 1 {
		if a.args[i] != b.args[i] { return false }
	}
	return true
}

// ---- Script/native command parsing ----

parse_i32_token :: proc(tok: string) -> (i32, bool) {
	v, ok := strconv.parse_i64_of_base(tok, 10)
	if !ok || v < -2147483648 || v > 2147483647 {
		return 0, false
	}
	return i32(v), true
}

expr_atom_number :: proc(e: gdl.Expr) -> (i32, bool) {
	if e.kind != .Atom || e.atom.kind != .Number {
		return 0, false
	}
	v := e.atom.number
	if v < -2147483648 || v > 2147483647 {
		return 0, false
	}
	return i32(v), true
}

expr_render_token :: proc(b: ^strings.Builder, e: gdl.Expr) {
	if e.kind == .List {
		strings.write_byte(b, '(')
		for it, i in e.items {
			if i > 0 { strings.write_byte(b, ' ') }
			if it.kind == .Atom && it.atom.kind == .String {
				strings.write_byte(b, '"')
				for j := 0; j < len(it.atom.text); j += 1 {
					if it.atom.text[j] == '"' || it.atom.text[j] == '\\' {
						strings.write_byte(b, '\\')
					}
					strings.write_byte(b, it.atom.text[j])
				}
				strings.write_byte(b, '"')
			} else {
				expr_render_token(b, it)
			}
		}
		strings.write_byte(b, ')')
		return
	}
	#partial switch e.atom.kind {
	case .Symbol:
		strings.write_string(b, e.atom.text)
	case .String:
		strings.write_byte(b, '"')
		strings.write_string(b, e.atom.text)
		strings.write_byte(b, '"')
	case .Number:
		fmt.sbprintf(b, "%d", e.atom.number)
	case .Fixed:
		fmt.sbprintf(b, "%d", e.atom.number / 100)
	case .Dice:
		fmt.sbprintf(b, "%dd%d%+d", e.atom.dice.count, e.atom.dice.sides, e.atom.dice.offset)
	}
}

expr_items_to_raw_args :: proc(items: []gdl.Expr) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for it, i in items {
		if i > 0 { strings.write_byte(&b, ' ') }
		expr_render_token(&b, it)
	}
	return strings.clone(strings.to_string(b))
}

normalize_native_action :: proc(st: ^Init_State, name: string, args: []i32) -> (arr: [MAX_ACTION_ARGS]i32, count: i32, ok: bool) {
	kind, found := action_lookup(name)
	if !found { return arr, 0, false }
	required := len(gdl.ACTION_DEFS[kind].argtypes)
	for i := 0; i < required && i < MAX_ACTION_ARGS; i += 1 {
		if i < len(args) { arr[i] = args[i] }
	}
	count = i32(required)
	return arr, count, true
}

parse_script_command :: proc(st: ^Init_State, line: string) -> (cmd: Command_State, err: string) {
	parsed := gdl.parse_source("command", line)
	defer gdl.parsed_source_destroy(&parsed)
	if len(parsed.diagnostics) > 0 {
		return cmd, "malformed command: invalid GDL syntax"
	}
	if len(parsed.exprs) != 1 || parsed.exprs[0].kind != .List {
		return cmd, "malformed command: expected one list form"
	}
	items := parsed.exprs[0].items
	if len(items) == 0 {
		return cmd, "malformed command: empty form"
	}
	pos := 0
	cmd.side_id = -1
	cmd.unit_id = -1
	cmd.prefix = -1
	cmd.verb_index = -1
	saw_side := false
	if pos < len(items) {
		if n, ok := expr_atom_number(items[pos]); ok {
			cmd.side_id = n
			saw_side = true
			pos += 1
		}
	}
	if saw_side && pos < len(items) {
		if n, ok := expr_atom_number(items[pos]); ok {
			cmd.unit_id = n
			pos += 1
		}
	}
	// Optional canonical extension for historical interactive prefix args.
	if pos < len(items) && items[pos].kind == .Atom &&
		items[pos].atom.kind == .Symbol &&
		strings.has_prefix(items[pos].atom.text, "@") {
		n, ok := parse_i32_token(items[pos].atom.text[1:])
		if !ok { return cmd, "malformed command: bad prefix argument" }
		cmd.prefix = n
		pos += 1
	}
	if pos >= len(items) {
		return cmd, "malformed command: missing verb"
	}
	if items[pos].kind != .Atom || items[pos].atom.kind != .Symbol {
		return cmd, "malformed command: verb must be a symbol"
	}
	verb := items[pos].atom.text
	pos += 1
	rest := items[pos:]

	if verb == ":command" {
		if len(rest) == 0 || rest[0].kind != .Atom || rest[0].atom.kind != .Symbol {
			return cmd, "malformed command: :command requires a command name"
		}
		cname := rest[0].atom.text
		cidx, found := command_lookup(cname)
		if !found { return cmd, "unknown command" }
		cmd.verb_kind = .Named_Command
		cmd.name = strings.clone(cname)
		cmd.verb_index = cidx
		cmd.raw_args = expr_items_to_raw_args(rest[1:])
		cmd.class = command_classify_name(cname)
		return cmd, ""
	}

	if verb == "task" {
		if len(rest) == 0 || rest[0].kind != .Atom || rest[0].atom.kind != .Symbol {
			return cmd, "malformed command: task requires a task name"
		}
		tname := rest[0].atom.text
		kind, found := task_lookup(tname)
		if !found { return cmd, "unknown task type" }
		cmd.verb_kind = .Task
		cmd.name = strings.clone(tname)
		cmd.verb_index = kind
		required := len(gdl.TASK_DEFS[kind].argtypes)
		cmd.arg_count = i32(required)
		for j := 0; j < required; j += 1 {
			if j + 1 < len(rest) {
				n, ok := expr_atom_number(rest[j + 1])
				if !ok {
					command_destroy(&cmd)
					return {}, "malformed command: task arguments must be integers"
				}
				if j < MAX_TASK_ARGS { cmd.args[j] = n }
			}
		}
		cmd.class = .Core_Task
		return cmd, ""
	}

	if kind, found := action_lookup(verb); found {
		cmd.verb_kind = .Action
		cmd.name = strings.clone(verb)
		cmd.verb_index = kind
		required := len(gdl.ACTION_DEFS[kind].argtypes)
		provided := len(rest)
		cmd.arg_count = i32(min(provided, required))
		for j := 0; j < required && j < provided; j += 1 {
			n, ok := expr_atom_number(rest[j])
			if !ok {
				command_destroy(&cmd)
				return {}, "malformed command: action arguments must be integers"
			}
			if j < MAX_ACTION_ARGS { cmd.args[j] = n }
		}
		cmd.class = .Core_Action
		return cmd, ""
	}

	if cidx, found := command_lookup(verb); found {
		cmd.verb_kind = .Named_Command
		cmd.name = strings.clone(verb)
		cmd.verb_index = cidx
		cmd.raw_args = expr_items_to_raw_args(rest)
		cmd.class = command_classify_name(verb)
		return cmd, ""
	}

	if builtin_lookup(verb) {
		cmd.verb_kind = .Builtin
		cmd.name = strings.clone(verb)
		cmd.raw_args = expr_items_to_raw_args(rest)
		cmd.class = command_classify(&cmd)
		return cmd, ""
	}

	command_destroy(&cmd)
	return {}, "unknown command or action"
}

parse_native_command :: proc(st: ^Init_State, line: string) -> (cmd: Command_State, err: string) {
	fields := strings.fields(line)
	defer delete(fields)
	if len(fields) == 0 {
		return cmd, "malformed command: empty line"
	}
	cmd.side_id = -1
	cmd.unit_id = -1
	cmd.prefix = -1
	cmd.verb_index = -1
	pos := 0
	// Optional "side N unit M verb ..." prefix.
	if len(fields) >= 2 && fields[0] == "side" {
		if n, ok := parse_i32_token(fields[1]); ok {
			cmd.side_id = n
			pos = 2
		}
	}
	if pos + 1 < len(fields) && fields[pos] == "unit" {
		if n, ok := parse_i32_token(fields[pos + 1]); ok {
			cmd.unit_id = n
			pos += 2
		}
	}
	if pos >= len(fields) {
		return cmd, "malformed command: missing verb"
	}
	verb := fields[pos]
	pos += 1
	rest := fields[pos:]

	if verb == "task" {
		if len(rest) == 0 { return cmd, "malformed command: task requires unit and name" }
		if cmd.unit_id < 0 {
			n, ok := parse_i32_token(rest[0])
			if !ok { return cmd, "malformed command: bad task unit id" }
			cmd.unit_id = n
			rest = rest[1:]
		}
		if len(rest) == 0 { return cmd, "malformed command: task requires a task name" }
		tname := rest[0]
		kind, found := task_lookup(tname)
		if !found { return cmd, "unknown task type" }
		cmd.verb_kind = .Task
		cmd.name = strings.clone(tname)
		cmd.verb_index = kind
		required := len(gdl.TASK_DEFS[kind].argtypes)
		cmd.arg_count = i32(required)
		for j := 0; j < required; j += 1 {
			if j + 1 < len(rest) {
				n, ok := parse_i32_token(rest[j + 1])
				if !ok {
					command_destroy(&cmd)
					return {}, "malformed command: task arguments must be integers"
				}
				if j < MAX_TASK_ARGS { cmd.args[j] = n }
			}
		}
		cmd.class = .Core_Task
		return cmd, ""
	}

	if kind, found := action_lookup(verb); found {
		if len(rest) > 0 && cmd.unit_id < 0 {
			n, ok := parse_i32_token(rest[0])
			if !ok {
				command_destroy(&cmd)
				return {}, "malformed command: action requires a unit id"
			}
			cmd.unit_id = n
			rest = rest[1:]
		}
		cmd.verb_kind = .Action
		cmd.name = strings.clone(verb)
		cmd.verb_index = kind
		required := len(gdl.ACTION_DEFS[kind].argtypes)
		cmd.arg_count = i32(required)
		for j := 0; j < required; j += 1 {
			if j < len(rest) {
				n, ok := parse_i32_token(rest[j])
				if !ok {
					command_destroy(&cmd)
					return {}, "malformed command: action arguments must be integers"
				}
				if j < MAX_ACTION_ARGS { cmd.args[j] = n }
			}
		}
		cmd.class = .Core_Action
		return cmd, ""
	}

	if cidx, found := command_lookup(verb); found {
		cmd.verb_kind = .Named_Command
		cmd.name = strings.clone(verb)
		cmd.verb_index = cidx
		cmd.class = command_classify_name(verb)
		if cmd.unit_id < 0 && len(rest) > 0 {
			#partial switch cmd.class {
			case .Core_Action, .Core_Task, .Unit_Control, .Plan_Control:
				if n, ok := parse_i32_token(rest[0]); ok {
					cmd.unit_id = n
					rest = rest[1:]
				}
			case:
			}
		}
		cmd.raw_args = strings.join(rest, " ")
		return cmd, ""
	}

	if builtin_lookup(verb) {
		cmd.verb_kind = .Builtin
		cmd.name = strings.clone(verb)
		if len(rest) > 0 && cmd.unit_id < 0 {
			if n, ok := parse_i32_token(rest[0]); ok {
				cmd.unit_id = n
			}
		}
		cmd.raw_args = strings.join(rest, " ")
		cmd.class = command_classify(&cmd)
		return cmd, ""
	}

	command_destroy(&cmd)
	return {}, "unknown command or action"
}

parse_command_text :: proc(st: ^Init_State, line: string) -> (Command_State, string) {
	t := strings.trim_space(line)
	if len(t) == 0 { return {}, "malformed command: empty line" }
	if strings.has_prefix(t, "(") {
		return parse_script_command(st, t)
	}
	return parse_native_command(st, t)
}

command_format_script :: proc(cmd: Command_State) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "(%d %d ", cmd.side_id, cmd.unit_id)
	if cmd.prefix >= 0 { fmt.sbprintf(&b, "@%d ", cmd.prefix) }
	#partial switch cmd.verb_kind {
	case .Action:
		strings.write_string(&b, cmd.name)
		for i := 0; i < int(cmd.arg_count); i += 1 {
			fmt.sbprintf(&b, " %d", cmd.args[i])
		}
	case .Task:
		strings.write_string(&b, "task ")
		strings.write_string(&b, cmd.name)
		for i := 0; i < int(cmd.arg_count); i += 1 {
			fmt.sbprintf(&b, " %d", cmd.args[i])
		}
	case .Named_Command:
		if _, collides := action_lookup(cmd.name); collides {
			strings.write_string(&b, ":command ")
		}
		strings.write_string(&b, cmd.name)
		if len(cmd.raw_args) > 0 {
			strings.write_byte(&b, ' ')
			strings.write_string(&b, cmd.raw_args)
		}
	case .Builtin:
		strings.write_string(&b, cmd.name)
		if len(cmd.raw_args) > 0 {
			strings.write_byte(&b, ' ')
			strings.write_string(&b, cmd.raw_args)
		}
	case:
		strings.write_string(&b, cmd.name)
	}
	strings.write_byte(&b, ')')
	return strings.clone(strings.to_string(b))
}

command_parse_script_text :: proc(st: ^Init_State, text: string) -> (Command_State, string) {
	return parse_script_command(st, strings.trim_space(text))
}


reject_reason_name :: proc(r: Reject_Reason) -> string {
	switch r {
	case .None: return "none"
	case .Malformed: return "malformed"
	case .UnknownCommand: return "unknown-command"
	case .UnknownAction: return "unknown-action"
	case .UnknownTask: return "unknown-task"
	case .UnknownVerb: return "unknown-verb"
	case .InvalidArgs: return "invalid-args"
	case .UnknownSide: return "unknown-side"
	case .UnknownUnit: return "unknown-unit"
	case .OutOfTurn: return "out-of-turn"
	case .ForeignUnit: return "foreign-unit"
	case .GameOver: return "game-over"
	case .ClassifiedOnly: return "classified-only"
	case .Unsupported: return "unsupported"
	case .NoActor: return "no-actor"
	case .NoPlan: return "no-plan"
	case .ActionResultRejected: return "action-result-rejected"
	case .Unauthorized: return "unauthorized"
	case .NotHost: return "not-host"
	case .SetupClosed: return "setup-closed"
	case .Internal: return "internal"
	}
	return "unknown"
}

command_class_name :: proc(c: Command_Class) -> string {
	switch c {
	case .Unknown: return "unknown"
	case .Core_Action: return "core-action"
	case .Core_Task: return "core-task"
	case .Unit_Control: return "unit-control"
	case .Plan_Control: return "plan-control"
	case .Query: return "query"
	case .Setup: return "setup"
	case .Diplomacy: return "diplomacy"
	case .UI_Only: return "ui-only"
	case .System_Only: return "system-only"
	case .Debug_Only: return "debug-only"
	case .Design_Only: return "design-only"
	}
	return "unknown"
}

task_outcome_name :: proc(o: Task_Outcome) -> string {
	switch o {
	case .Unknown: return "task-unknown"
	case .Failed: return "task-failed"
	case .Incomplete: return "task-incomplete"
	case .Prepped_Action: return "task-prepped-action"
	case .Complete: return "task-complete"
	}
	return "task-unknown"
}
