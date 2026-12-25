package gdl

// Read-only lookups over the checked-in historical definition tables generated
// from kernel/*.def. Runtime property/table paths should go through these
// helpers so defaults have one authoritative source.

global_int_default :: proc(name: string) -> (i64, bool) {
	for row in GLOBAL_INT_DEFAULTS {
		if row.name == name {
			return row.value, true
		}
	}
	return 0, false
}

global_str_default :: proc(name: string) -> (string, bool) {
	for row in GLOBAL_STR_DEFAULTS {
		if row.name == name {
			return row.value, true
		}
	}
	return "", false
}

type_int_default :: proc(kind: Type_Kind, name: string) -> (i64, bool) {
	switch kind {
	case .Terrain:
		for row in TERRAIN_INT_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Unit:
		for row in UNIT_INT_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Material:
		for row in MATERIAL_INT_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Advance:
		for row in ADVANCE_INT_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	}
	return 0, false
}

type_str_default :: proc(kind: Type_Kind, name: string) -> (string, bool) {
	switch kind {
	case .Terrain:
		for row in TERRAIN_STR_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Unit:
		for row in UNIT_STR_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Material:
		for row in MATERIAL_STR_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	case .Advance:
		for row in ADVANCE_STR_DEFAULTS {
			if row.name == name { return row.value, true }
		}
	}
	return "", false
}

table_def_lookup :: proc(name: string) -> (Table_Def, bool) {
	for row in TABLE_DEFS {
		if row.name == name {
			return row, true
		}
	}
	return {}, false
}

action_def_lookup :: proc(name: string) -> (Action_Def, bool) {
	for row in ACTION_DEFS {
		if row.name == name {
			return row, true
		}
	}
	return {}, false
}

command_def_lookup :: proc(name: string) -> (Command_Def, bool) {
	for row in COMMAND_DEFS {
		if row.name == name {
			return row, true
		}
	}
	return {}, false
}


goal_def_lookup :: proc(name: string) -> (Goal_Def, int, bool) {
	for row, i in GOAL_DEFS {
		if row.name == name {
			return row, i, true
		}
	}
	return {}, -1, false
}

task_def_lookup :: proc(name: string) -> (Task_Def, int, bool) {
	for row, i in TASK_DEFS {
		if row.name == name {
			return row, i, true
		}
	}
	return {}, -1, false
}

plan_def_index :: proc(name: string) -> int {
	for row, i in PLAN_DEFS {
		if row == name {
			return i
		}
	}
	return -1
}

hevt_info :: proc(code: i32) -> (Hevt_Def, bool) {
	if code < 0 || int(code) >= len(HEVT_DEFS) {
		return {}, false
	}
	return HEVT_DEFS[code], true
}

hevt_name :: proc(code: i32) -> string {
	info, ok := hevt_info(code)
	if !ok {
		return "unknown"
	}
	return info.name
}

hevt_code :: proc(name: string) -> (i32, bool) {
	for row, i in HEVT_DEFS {
		if row.name == name {
			return i32(i), true
		}
	}
	return 0, false
}

result_name :: proc(code: i32) -> string {
	return hevt_name(code)
}

result_code :: proc(name: string) -> (i32, bool) {
	return hevt_code(name)
}
