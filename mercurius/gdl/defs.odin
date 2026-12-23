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
