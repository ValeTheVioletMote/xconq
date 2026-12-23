package engine

import "core:strings"

import "mercurius:gdl"

// Typed runtime state. Handles are stable integer IDs; collections are flat
// deterministic arrays (no pointer webs), and world cell data lives in layers
// so every field is serializable. M3 fills synthesis/initialization; M2 builds
// the declaration-level state from the authoritative GDL model.

State_Value_Kind :: enum u8 {
	Nil,
	Int,
	Fixed,
	Dice,
	Text,
	Symbol,
	List,
}

State_Value :: struct {
	kind:  State_Value_Kind,
	int:   i64,
	dice:  gdl.Dice,
	text:  string, // owned for Text/Symbol
	list:  [dynamic]State_Value,
}

State_Value_Property :: struct {
	name:   string, // owned
	values: [dynamic]State_Value,
}

Type_Def_State :: struct {
	kind:          gdl.Type_Kind,
	name:          string, // owned
	subtype:       string, // owned
	subtype_x:     string, // owned
	has_subtype:   bool,
	has_subtype_x: bool,
	properties:    [dynamic]State_Value_Property,
}

Table_State :: struct {
	name:     string, // owned
	c1:       u8,
	c2:       u8,
	valtype:  u8,
	dflt:     i64,
	lo:       i64,
	hi:       i64,
	has_def:  bool,
	expr:     State_Value,
}

Global_State :: struct {
	key:    string, // owned
	values: [dynamic]State_Value,
}

Material_Def_State :: struct {
	name: string, // owned
}

Advance_Def_State :: struct {
	name: string, // owned
}

Side_State :: struct {
	id:       i32,
	name:     string, // owned
	finished: bool,
}

Player_State :: struct {
	id:      i32,
	side_id: i32, // -1 if unassigned
	name:    string, // owned
}

Unit_State :: struct {
	id:           i32,
	utype:        i32, // index into types, -1 if unresolved
	side_id:      i32,
	x:            i32,
	y:            i32,
	z:            i32,
	hp:           i32,
	acp:          i32,
	transport_id: i32, // -1 if none
	alive:        bool,
}

Doctrine_State :: struct {
	id:               i32,
	name:             string, // owned
	resupply_percent: i32,
	rearm_percent:    i32,
	repair_percent:   i32,
	locked:           bool,
}

Agreement_State :: struct {
	id:     i32,
	name:   string, // owned
	active: bool,
}

Scorekeeper_State :: struct {
	id:         i32,
	title:      string, // owned
	keep_score: bool,
	initial:    i64,
	triggered:  bool,
	body:       State_Value,
}

History_Event_State :: struct {
	startdate:      i32,
	typ:            string, // owned
	observers_all:  bool,
	observers_mask: i64,
	data:           [4]i32,
}

Past_Unit_State :: struct {
	id:      i32,
	utype:   i32,
	x:       i32,
	y:       i32,
	z:       i32,
	side_id: i32,
	name:    string, // owned
}

Feature_State :: struct {
	id:       i32,
	feattype: string, // owned
	name:     string, // owned
	size:     i32,
	x:        i32,
	y:        i32,
	xmin:     i32,
	xmax:     i32,
	ymin:     i32,
	ymax:     i32,
}

World_Geometry :: struct {
	width:               i32,
	height:              i32,
	halfwidth:           i32,
	halfheight:          i32,
	maxdim:              i32,
	numcells:            i32,
	xwrap:               bool,
	fullwidth:           i32,
	fullheight:          i32,
	fullx:               i32,
	fully:               i32,
	latitude:            i32,
	longitude:           i32,
	cellwidth:           i32,
	projection:          i32,
	sunx:                i32,
	suny:                i32,
	circumference:       i32,
	daylight_fraction:   i32,
	twilight_fraction:   i32,
	daylength:           i32,
	yearlength:          i32,
	axial_tilt:          i32,
	image_name:          string, // owned
}

Aux_Layer :: struct {
	terrain_type: i32,
	cells:        [dynamic]i8,
}

Material_Layer :: struct {
	material_id: i32,
	cells:       [dynamic]i64,
}

Side_Layer :: struct {
	side_id: i32,
	cells:   [dynamic]i16,
}

Unit_View :: struct {
	side_id: i32,
	unit_ids: [dynamic]i32,
}

World_Layers :: struct {
	aux:           [dynamic]Aux_Layer,
	elevations:    [dynamic]i16,
	people:        [dynamic]i8,
	control:       [dynamic]i8,
	materials:     [dynamic]Material_Layer,
	temperatures:  [dynamic]i16,
	clouds:        [dynamic]i16,
	cloud_bottoms: [dynamic]i16,
	cloud_heights: [dynamic]i16,
	winds:         [dynamic]i16,
	terrain_views: [dynamic]Side_Layer,
	coverage:      [dynamic]Side_Layer,
	unit_views:    [dynamic]Unit_View,
	features:      [dynamic]Feature_State,
}

Game_State :: struct {
	module:       string, // owned
	title:        string, // owned
	blurb:        string, // owned
	version:      string, // owned
	genre:        string, // owned

	types:        [dynamic]Type_Def_State,
	tables:       [dynamic]Table_State,
	globals:      [dynamic]Global_State,
	materials:    [dynamic]Material_Def_State,
	advances:     [dynamic]Advance_Def_State,
	sides:        [dynamic]Side_State,
	players:      [dynamic]Player_State,
	units:        [dynamic]Unit_State,
	doctrines:    [dynamic]Doctrine_State,
	agreements:   [dynamic]Agreement_State,
	scorekeepers: [dynamic]Scorekeeper_State,
	history:      [dynamic]History_Event_State,
	past_units:   [dynamic]Past_Unit_State,
	geometry:     World_Geometry,
	layers:       World_Layers,
	rng:          Rng,
	turn:         i32,
	active_side:  i32,
	ended:        bool,
	winner:       i32,
}

state_value_destroy :: proc(v: ^State_Value) {
	if v.kind == .List {
		for i := 0; i < len(v.list); i += 1 {
			state_value_destroy(&v.list[i])
		}
		delete(v.list)
		v.list = nil
	} else if v.kind == .Text || v.kind == .Symbol {
		if len(v.text) > 0 { delete(v.text) }
		v.text = ""
	}
	v^ = {}
}

state_value_from_expr :: proc(e: gdl.Expr) -> State_Value {
	if e.kind == .List {
		out := State_Value{kind = .List}
		out.list = make([dynamic]State_Value, 0, len(e.items))
		for it in e.items {
			append(&out.list, state_value_from_expr(it))
		}
		return out
	}
	switch e.atom.kind {
	case .Symbol:
		return State_Value{kind = .Symbol, text = strings.clone(e.atom.text)}
	case .String:
		return State_Value{kind = .Text, text = strings.clone(e.atom.text)}
	case .Number:
		return State_Value{kind = .Int, int = e.atom.number}
	case .Fixed:
		return State_Value{kind = .Fixed, int = e.atom.number}
	case .Dice:
		return State_Value{kind = .Dice, dice = e.atom.dice}
	}
	return State_Value{kind = .Nil}
}

state_value_property_destroy :: proc(p: ^State_Value_Property) {
	if len(p.name) > 0 { delete(p.name) }
	for i := 0; i < len(p.values); i += 1 {
		state_value_destroy(&p.values[i])
	}
	delete(p.values)
	p^ = {}
}

type_def_state_destroy :: proc(t: ^Type_Def_State) {
	if len(t.name) > 0 { delete(t.name) }
	if len(t.subtype) > 0 { delete(t.subtype) }
	if len(t.subtype_x) > 0 { delete(t.subtype_x) }
	for i := 0; i < len(t.properties); i += 1 {
		state_value_property_destroy(&t.properties[i])
	}
	delete(t.properties)
	t^ = {}
}

table_state_destroy :: proc(t: ^Table_State) {
	if len(t.name) > 0 { delete(t.name) }
	state_value_destroy(&t.expr)
	t^ = {}
}

global_state_destroy :: proc(g: ^Global_State) {
	if len(g.key) > 0 { delete(g.key) }
	for i := 0; i < len(g.values); i += 1 {
		state_value_destroy(&g.values[i])
	}
	delete(g.values)
	g^ = {}
}

side_state_destroy :: proc(s: ^Side_State) {
	if len(s.name) > 0 { delete(s.name) }
	s^ = {}
}

player_state_destroy :: proc(p: ^Player_State) {
	if len(p.name) > 0 { delete(p.name) }
	p^ = {}
}

doctrine_state_destroy :: proc(d: ^Doctrine_State) {
	if len(d.name) > 0 { delete(d.name) }
	d^ = {}
}

agreement_state_destroy :: proc(a: ^Agreement_State) {
	if len(a.name) > 0 { delete(a.name) }
	a^ = {}
}

scorekeeper_state_destroy :: proc(s: ^Scorekeeper_State) {
	if len(s.title) > 0 { delete(s.title) }
	state_value_destroy(&s.body)
	s^ = {}
}

history_event_destroy :: proc(h: ^History_Event_State) {
	if len(h.typ) > 0 { delete(h.typ) }
	h^ = {}
}

past_unit_destroy :: proc(p: ^Past_Unit_State) {
	if len(p.name) > 0 { delete(p.name) }
	p^ = {}
}

feature_state_destroy :: proc(f: ^Feature_State) {
	if len(f.feattype) > 0 { delete(f.feattype) }
	if len(f.name) > 0 { delete(f.name) }
	f^ = {}
}

world_layers_destroy :: proc(l: ^World_Layers) {
	for i := 0; i < len(l.aux); i += 1 { delete(l.aux[i].cells) }
	delete(l.aux)
	delete(l.elevations)
	delete(l.people)
	delete(l.control)
	for i := 0; i < len(l.materials); i += 1 { delete(l.materials[i].cells) }
	delete(l.materials)
	delete(l.temperatures)
	delete(l.clouds)
	delete(l.cloud_bottoms)
	delete(l.cloud_heights)
	delete(l.winds)
	for i := 0; i < len(l.terrain_views); i += 1 { delete(l.terrain_views[i].cells) }
	delete(l.terrain_views)
	for i := 0; i < len(l.coverage); i += 1 { delete(l.coverage[i].cells) }
	delete(l.coverage)
	for i := 0; i < len(l.unit_views); i += 1 { delete(l.unit_views[i].unit_ids) }
	delete(l.unit_views)
	for i := 0; i < len(l.features); i += 1 { feature_state_destroy(&l.features[i]) }
	delete(l.features)
	l^ = {}
}

state_destroy :: proc(s: ^Game_State) {
	if len(s.module) > 0 { delete(s.module) }
	if len(s.title) > 0 { delete(s.title) }
	if len(s.blurb) > 0 { delete(s.blurb) }
	if len(s.version) > 0 { delete(s.version) }
	if len(s.genre) > 0 { delete(s.genre) }
	for i := 0; i < len(s.types); i += 1 { type_def_state_destroy(&s.types[i]) }
	delete(s.types)
	for i := 0; i < len(s.tables); i += 1 { table_state_destroy(&s.tables[i]) }
	delete(s.tables)
	for i := 0; i < len(s.globals); i += 1 { global_state_destroy(&s.globals[i]) }
	delete(s.globals)
	for i := 0; i < len(s.materials); i += 1 {
		if len(s.materials[i].name) > 0 { delete(s.materials[i].name) }
	}
	delete(s.materials)
	for i := 0; i < len(s.advances); i += 1 {
		if len(s.advances[i].name) > 0 { delete(s.advances[i].name) }
	}
	delete(s.advances)
	for i := 0; i < len(s.sides); i += 1 { side_state_destroy(&s.sides[i]) }
	delete(s.sides)
	for i := 0; i < len(s.players); i += 1 { player_state_destroy(&s.players[i]) }
	delete(s.players)
	delete(s.units)
	for i := 0; i < len(s.doctrines); i += 1 { doctrine_state_destroy(&s.doctrines[i]) }
	delete(s.doctrines)
	for i := 0; i < len(s.agreements); i += 1 { agreement_state_destroy(&s.agreements[i]) }
	delete(s.agreements)
	for i := 0; i < len(s.scorekeepers); i += 1 { scorekeeper_state_destroy(&s.scorekeepers[i]) }
	delete(s.scorekeepers)
	for i := 0; i < len(s.history); i += 1 { history_event_destroy(&s.history[i]) }
	delete(s.history)
	for i := 0; i < len(s.past_units); i += 1 { past_unit_destroy(&s.past_units[i]) }
	delete(s.past_units)
	if len(s.geometry.image_name) > 0 { delete(s.geometry.image_name) }
	world_layers_destroy(&s.layers)
	s^ = {}
}

state_find_type_index :: proc(s: ^Game_State, name: string) -> i32 {
	for t, i in s.types {
		if t.name == name {
			return i32(i)
		}
	}
	return -1
}

state_find_property_index :: proc(t: ^Type_Def_State, name: string) -> int {
	for p, i in t.properties {
		if p.name == name {
			return i
		}
	}
	return -1
}

state_type_property :: proc(s: ^Game_State, type_name, prop_name: string) -> ^State_Value_Property {
	ti := state_find_type_index(s, type_name)
	if ti < 0 {
		return nil
	}
	t := &s.types[ti]
	pi := state_find_property_index(t, prop_name)
	if pi < 0 {
		return nil
	}
	return &t.properties[pi]
}

state_find_table :: proc(s: ^Game_State, name: string) -> ^Table_State {
	for t, i in s.tables {
		if t.name == name {
			return &s.tables[i]
		}
	}
	return nil
}

state_find_side_index :: proc(s: ^Game_State, id: i32) -> int {
	for side, i in s.sides {
		if side.id == id {
			return i
		}
	}
	return -1
}

state_find_unit_index :: proc(s: ^Game_State, id: i32) -> int {
	for u, i in s.units {
		if u.id == id {
			return i
		}
	}
	return -1
}

// Build the typed declaration-level state from the structural GDL model.
// Full historical synthesis (terrain/elevation/countries/etc.) is M3; this
// layer already owns every declared type/property/table/global and module
// placement through stable IDs and serializable value trees.
state_from_model :: proc(model: ^gdl.Game_Model) -> (s: Game_State, err: string) {
	s.module = strings.clone(model.module)
	s.title = strings.clone(model.title)
	s.blurb = strings.clone(model.blurb)
	s.version = strings.clone(model.version)
	s.genre = strings.clone(model.genre)
	s.active_side = -1
	s.winner = -1

	for mt in model.types {
		td := Type_Def_State{
			kind = mt.kind,
			name = strings.clone(mt.name),
			subtype = strings.clone(mt.subtype),
			subtype_x = strings.clone(mt.subtype_x),
			has_subtype = mt.has_subtype,
			has_subtype_x = mt.has_subtype_x,
			properties = make([dynamic]State_Value_Property),
		}
		for mp in mt.properties {
			prop := State_Value_Property{
				name = strings.clone(mp.name),
				values = make([dynamic]State_Value, 0, len(mp.values)),
			}
			for val in mp.values {
				append(&prop.values, state_value_from_expr(val))
			}
			append(&td.properties, prop)
		}
		append(&s.types, td)
		if mt.kind == .Material {
			append(&s.materials, Material_Def_State{name = strings.clone(mt.name)})
		} else if mt.kind == .Advance {
			append(&s.advances, Advance_Def_State{name = strings.clone(mt.name)})
		}
	}

	for mt in model.tables {
		ts := Table_State{
			name = strings.clone(mt.name),
			has_def = false,
			expr = state_value_from_expr(mt.expr),
		}
		for def in gdl.TABLE_DEFS {
			if def.name == mt.name {
				ts.has_def = true
				ts.c1 = def.c1
				ts.c2 = def.c2
				ts.valtype = def.valtype
				ts.dflt = def.dflt
				ts.lo = def.lo
				ts.hi = def.hi
				break
			}
		}
		append(&s.tables, ts)
	}

	for mg in model.globals {
		gs := Global_State{
			key = strings.clone(mg.key),
			values = make([dynamic]State_Value, 0, len(mg.forms)),
		}
		for f in mg.forms {
			append(&gs.values, state_value_from_expr(f))
		}
		append(&s.globals, gs)
	}

	for ms in model.sides {
		items, is_list := gdl.expr_list(ms)
		if !is_list || len(items) < 2 {
			continue
		}
		id_num, ok := gdl.expr_number(items[1])
		if !ok {
			continue
		}
		side := Side_State{id = i32(id_num), name = "", finished = false}
		for pi := 2; pi < len(items); pi += 1 {
			prop, pok := gdl.expr_list(items[pi])
			if !pok || len(prop) < 2 {
				continue
			}
			key, kok := gdl.expr_symbol(prop[0])
			if !kok {
				continue
			}
			if key == "name" {
				if nm, nmok := gdl.expr_string(prop[1]); nmok {
					if len(side.name) > 0 { delete(side.name) }
					side.name = strings.clone(nm)
				}
			}
		}
		append(&s.sides, side)
	}

	next_unit_id: i32 = 1
	for mu in model.units {
		items, is_list := gdl.expr_list(mu)
		if !is_list || len(items) < 4 {
			continue
		}
		type_name, tok := gdl.expr_symbol(items[0])
		x_num, xok := gdl.expr_number(items[1])
		y_num, yok := gdl.expr_number(items[2])
		side_num, sok := gdl.expr_number(items[3])
		if !tok || !xok || !yok || !sok {
			continue
		}
		utype := state_find_type_index(&s, type_name)
		append(&s.units, Unit_State{
			id = next_unit_id,
			utype = utype,
			side_id = i32(side_num),
			x = i32(x_num),
			y = i32(y_num),
			z = 0,
			hp = 0,
			acp = 0,
			transport_id = -1,
			alive = true,
		})
		next_unit_id += 1
	}

	for mi := 0; mi < len(model.scorekeepers); mi += 1 {
		append(&s.scorekeepers, Scorekeeper_State{
			id = i32(mi + 1),
			title = strings.clone(""),
			keep_score = false,
			initial = 0,
			triggered = false,
			body = state_value_from_expr(model.scorekeepers[mi]),
		})
	}
	return s, ""
}

value_as_int :: proc(v: State_Value) -> (i64, bool) {
	switch v.kind {
	case .Int, .Fixed:
		return v.int, true
	case .Dice:
		// A pure dice expression has no single integer value until rolled; a
		// fixed dice encoding is represented as Fixed in the parser.
		return 0, false
	case .List:
		if len(v.list) > 0 {
			if n, ok := value_as_int(v.list[0]); ok {
				return n, true
			}
		}
		return 0, false
	case .Nil, .Text, .Symbol:
		return 0, false
	}
	return 0, false
}

value_as_text :: proc(v: State_Value) -> (string, bool) {
	switch v.kind {
	case .Text, .Symbol:
		return v.text, true
	case .List:
		if len(v.list) > 0 {
			return value_as_text(v.list[0])
		}
		return "", false
	case .Nil, .Int, .Fixed, .Dice:
		return "", false
	}
	return "", false
}

// Typed property access with authoritative historical defaults. Declared or
// add/set override values win (last assignment), otherwise the generated
// kernel default for the type kind is returned.
state_type_int :: proc(s: ^Game_State, type_name, prop_name: string) -> (i64, bool) {
	ti := state_find_type_index(s, type_name)
	if ti < 0 {
		return 0, false
	}
	t := &s.types[ti]
	pi := state_find_property_index(t, prop_name)
	if pi >= 0 {
		vals := t.properties[pi].values[:]
		for i := len(vals) - 1; i >= 0; i -= 1 {
			if n, ok := value_as_int(vals[i]); ok {
				return n, true
			}
		}
	}
	return gdl.type_int_default(t.kind, prop_name)
}

state_type_str :: proc(s: ^Game_State, type_name, prop_name: string) -> (string, bool) {
	ti := state_find_type_index(s, type_name)
	if ti < 0 {
		return "", false
	}
	t := &s.types[ti]
	pi := state_find_property_index(t, prop_name)
	if pi >= 0 {
		vals := t.properties[pi].values[:]
		for i := len(vals) - 1; i >= 0; i -= 1 {
			if text, ok := value_as_text(vals[i]); ok {
				return text, true
			}
		}
	}
	return gdl.type_str_default(t.kind, prop_name)
}
