package engine

import "core:fmt"
import "core:os"
import "core:strings"

import "mercurius:gdl"

// Historical initialization interpreter for M3. This processes the exact
// forms emitted by the historical read-order loader into live typed state:
// declarations, properties, tables, globals, world/area layers, sides, and
// units, followed by the deterministic synthesis/finalization passes.

I_Kind :: enum u8 {
	Nil,
	Int,
	Fixed,
	Roll,
	Text,
	Sym,
	Type,
	Namer,
	List,
}

I_Val :: struct {
	kind:      I_Kind,
	int:       i64,
	text:      string, // owned for Text/Sym/Namer
	type_kind: gdl.Type_Kind,
	type_id:   i32,
	roll:      gdl.Dice,
	list:      [dynamic]I_Val,
}

ival_destroy :: proc(v: ^I_Val) {
	if v.kind == .Text || v.kind == .Sym || v.kind == .Namer {
		if len(v.text) > 0 { delete(v.text) }
	} else if v.kind == .List {
		for i := 0; i < len(v.list); i += 1 { ival_destroy(&v.list[i]) }
		delete(v.list)
	}
	v^ = {}
}

ival_clone :: proc(v: I_Val) -> I_Val {
	out := v
	out.text = ""
	out.list = nil
	if v.kind == .Text || v.kind == .Sym || v.kind == .Namer {
		out.text = strings.clone(v.text)
	} else if v.kind == .List {
		out.list = make([dynamic]I_Val, 0, len(v.list))
		for it in v.list {
			append(&out.list, ival_clone(it))
		}
	}
	return out
}

ival_nil :: proc() -> I_Val { return I_Val{kind = .Nil} }
ival_int :: proc(n: i64) -> I_Val { return I_Val{kind = .Int, int = n} }
ival_sym :: proc(s: string) -> I_Val { return I_Val{kind = .Sym, text = strings.clone(s)} }
ival_text :: proc(s: string) -> I_Val { return I_Val{kind = .Text, text = strings.clone(s)} }
ival_type :: proc(k: gdl.Type_Kind, id: i32) -> I_Val {
	return I_Val{kind = .Type, type_kind = k, type_id = id}
}

ival_list :: proc() -> I_Val {
	return I_Val{kind = .List, list = make([dynamic]I_Val)}
}

ival_list_append :: proc(l: ^I_Val, item: I_Val) {
	if l.kind != .List {
		l.kind = .List
		l.list = make([dynamic]I_Val)
	}
	append(&l.list, item)
}

ival_is_nil :: proc(v: I_Val) -> bool {
	return v.kind == .Nil || (v.kind == .List && len(v.list) == 0)
}

ival_as_num :: proc(v: I_Val) -> (i64, bool) {
	#partial switch v.kind {
	case .Int, .Fixed:
		return v.int, true
	case .Roll:
		return encode_dice(v.roll), true
	case .Type:
		return i64(v.type_id), true
	}
	return 0, false
}

ival_as_text :: proc(v: I_Val) -> (string, bool) {
	if v.kind == .Text || v.kind == .Sym || v.kind == .Namer {
		return v.text, true
	}
	return "", false
}

ival_as_list :: proc(v: ^I_Val) -> ([]I_Val, bool) {
	if v.kind == .List {
		return v.list[:], true
	}
	if v.kind == .Nil {
		return nil, true
	}
	return nil, false
}

encode_dice_roll :: proc(d: gdl.Dice) -> i64 {
	nd := clamp(d.count, 1, 8)
	dc := clamp(d.sides, 2, 17)
	neg := d.negative || d.offset < 0
	off := d.offset
	if neg && off < 0 { off = -off - 1 }
	if off < 0 { off = 0 }
	if off > 127 { off = 127 }
	enc: i64 = 0
	if neg { enc |= 1 << 15 } else { enc |= 1 << 14 }
	enc |= (nd - 1) << 11
	enc |= (dc - 2) << 7
	enc |= off & 0x7f
	return i64(i16(enc))
}

encode_dice :: proc(d: gdl.Dice) -> i64 {
	return encode_dice_roll(d)
}

ival_from_expr :: proc(e: gdl.Expr) -> I_Val {
	if e.kind == .List {
		out := I_Val{kind = .List, list = make([dynamic]I_Val, 0, len(e.items))}
		for it in e.items {
			append(&out.list, ival_from_expr(it))
		}
		if len(out.list) == 0 {
			delete(out.list)
			return ival_nil()
		}
		return out
	}
	switch e.atom.kind {
	case .Number:
		return I_Val{kind = .Int, int = e.atom.number}
	case .Fixed:
		return I_Val{kind = .Fixed, int = e.atom.number}
	case .String:
		return I_Val{kind = .Text, text = strings.clone(e.atom.text)}
	case .Dice:
		return I_Val{kind = .Roll, roll = e.atom.dice, int = encode_dice_roll(e.atom.dice)}
	case .Symbol:
		s := e.atom.text
		if s == "nil" { return ival_nil() }
		if len(s) >= 3 && s[1] == '#' {
			kind: gdl.Type_Kind
			ok := true
			switch s[0] {
			case 'u', 'U': kind = .Unit
			case 'm', 'M': kind = .Material
			case 't', 'T': kind = .Terrain
			case 'a', 'A': kind = .Advance
			case: ok = false
			}
			if ok {
				n := 0
				for i := 2; i < len(s); i += 1 {
					c := s[i]
					if c < '0' || c > '9' { ok = false; break }
					n = n * 10 + int(c - '0')
				}
				if ok {
					return I_Val{kind = .Type, type_kind = kind, type_id = i32(n)}
				}
			}
		}
		return I_Val{kind = .Sym, text = strings.clone(s)}
	}
	return ival_nil()
}

I_Type_Row :: struct {
	name:         string, // owned internal name
	display_name: string, // owned
}

I_Prop_Int :: struct {
	name:   string,
	dflt:   i64,
	values: [dynamic]i64,
}

I_Prop_Str :: struct {
	name:   string,
	dflt:   string,
	values: [dynamic]string, // owned elements
}

I_Prop_Lisp :: struct {
	name:   string,
	values: [dynamic]I_Val,
}

I_Type_Set :: struct {
	kind:      gdl.Type_Kind,
	rows:      [dynamic]I_Type_Row,
	ints:      [dynamic]I_Prop_Int,
	strs:      [dynamic]I_Prop_Str,
	lisps:     [dynamic]I_Prop_Lisp,
	int_index: map[string]int,
	str_index: map[string]int,
	lisp_index: map[string]int,
}

I_Globals :: struct {
	ints:  map[string]i64,
	strs:  map[string]string,
	lisps: map[string]I_Val,
}

I_Env_Binding :: struct {
	name: string, // owned
	val:  I_Val,
}

I_Table :: struct {
	name:    string,
	c1:      u8,
	c2:      u8,
	valtype: u8,
	dflt:    i64,
	lo:      i64,
	hi:      i64,
	has_def: bool,
	values:  map[u64]i64,
	vals:    map[u64]I_Val,
}

I_Area :: struct {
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
	world_circumference: i32,
	daylight_fraction:   i32,
	twilight_fraction:   i32,
	daylight_width:      i32,
	twilight_width:      i32,
	daylength:           i32,
	yearlength:          i32,
	axial_tilt:          i32,
	image_name:          string, // owned
}

I_Doctrine :: struct {
	id:                   i32,
	name:                 string, // owned
	resupply_percent:     i32,
	rearm_percent:        i32,
	repair_percent:       i32,
	resupply_complete:    i32,
	rearm_complete:       i32,
	repair_complete:      i32,
	min_turns_food:       i32,
	min_distance_fuel:    i32,
	locked:               i32,
	construction_run:     [dynamic]i32,
}

I_Player :: struct {
	id:           i32,
	name:         string, // owned
	configname:   string, // owned
	displayname:  string, // owned
	aitypename:   string, // owned
	advantage:    i32,
	side_id:      i32, // -1 none
}

I_Scorekeeper :: struct {
	id:        i32,
	title:     string, // owned
	when_val:  I_Val,
	who:       I_Val,
	knownto:   I_Val,
	trigger:   I_Val,
	body:      I_Val,
	notes:     I_Val,
	triggered: bool,
	keepscore: bool,
	initial:   i64,
	scorenum:  i32,
	whomask:    i64,
	knowntomask: i64,
}

I_UView :: struct {
	alive:         bool,
	utype:         i32,
	siden:         i32,
	name:          string, // owned; empty denotes (null)
	image_name:    string, // owned; empty denotes (null)
	size:          i32,
	x:             i32,
	y:             i32,
	complete:      i32,
	date:          i32,
	uid:           i32,
	transport:     int, // view index of transport view, -1 top-level
	nextinhash:    int, // next view in hash bucket (top-level only)
	nexthere:      int, // next sibling (occupant list or hash chain? in C nexthere for occupant sibling)
	occupant:      int, // head occupant view
}

I_Side :: struct {
	id:            i32,
	name:          string, // owned
	longname:      string, // owned
	shortname:     string, // owned
	noun:          string, // owned
	pluralnoun:    string, // owned
	adjective:     string, // owned
	emblemname:    string, // owned
	colorscheme:   string, // owned
	sideclass:     string, // owned
	ingame:        bool,
	active:        bool,
	everingame:    bool,
	advantage:     i32,
	minadvantage:  i32,
	maxadvantage:  i32,
	has_player:    bool,
	player_id:     i32,
	startx:        i32,
	starty:        i32,
	self_unit_id:  i32,
	self_unit:     i32,
	names_locked:  bool,
	names:         [dynamic]string, // owned identity names (for name_in_use)
	unitnamers:    [dynamic]string, // owned; index by utype, "" none
	possible_units: I_Val,
	feature_namers: I_Val,
	controlled_by: i32,
	controlled_by_id: i32,
	instructions: I_Val,
	finished_turn: bool,
	finished_by_user: bool,
	turntimeused:  i32,
	totaltimeused: i32,
	timeouts:      i32,
	timeoutsused:  i32,
	autofinish:    bool,
	ai_may_resign: bool,
	doctrines_locked: bool,
	raw_scores:    [dynamic]i64,
	willingtodraw: bool,
	last_notice_date: i32,
	priority:      i32,
	status:        i32,
	default_doctrine: i32,
	current_advance: i32,
	advance_goal:  i32,
	autoresearch:  bool,
	advances:      [dynamic]i32,
	treasury:      [dynamic]i64,
	c_rates:       [dynamic]i32,
	trusts:        [dynamic]i32,
	trades:        [dynamic]i32,
	udoctrines:    [dynamic]i32,
	startwith:     [dynamic]i32,
	tech:          [dynamic]i32,
	inittech:      [dynamic]i32,
	already_seen:  [dynamic]i32,
	already_seen_indep: [dynamic]i32,
	gaincounts:    [dynamic]i32,
	losscounts:    [dynamic]i32,
	atkstats:      [dynamic][dynamic]i32,
	hitstats:      [dynamic][dynamic]i32,
	scores:        [dynamic]i64,
	could_act_with: [dynamic]i32,
	could_construct: [dynamic]i32,
	could_develop: [dynamic]i32,
	could_research: [dynamic]i32,
	canbuild: [dynamic]i32,
	cancarry: [dynamic]i32,
	candevelop: [dynamic]i32,
	canresearch: [dynamic]i32,
	research_precluded: [dynamic]i32,
	uavail: [dynamic]bool,
	numunits: [dynamic]i32,
	counts: [dynamic]i32,
	finalradius: i32,
	// Side view layers (exact historical storage).
	view_initialized:  bool,
	unit_view_restored: bool,
	terrview_alloc:    bool,
	terrain_view_vals: [dynamic]i16,
	terrview_date_alloc: bool,
	terrain_view_dates: [dynamic]i16,
	auxterrview:       [dynamic][dynamic]i16,
	materialview:      [dynamic][dynamic]i16,
	materialview_dates: [dynamic][dynamic]i16,
	tempview:          [dynamic]i16,
	tempview_date:     [dynamic]i16,
	cloudview:         [dynamic]i16,
	cloudbottomview:   [dynamic]i16,
	cloudheightview:   [dynamic]i16,
	cloudview_date:    [dynamic]i16,
	windview:          [dynamic]i16,
	windview_date:     [dynamic]i16,
	unit_views_alloc:  bool,
	unit_views:        [dynamic]I_UView,
	uv_hash:           [dynamic]int,
	// mplayer AI snapshot captured at player assignment time (before turn start)
	ai_has_state: bool,
	ai_points0: [dynamic]i32,
	ai_alpoints0: [dynamic]i32,
	ai_strengths0: [dynamic][dynamic]i32,
	ai_alstrengths0: [dynamic][dynamic]i32,
	ai:                ^AI_State,
	orders:            [dynamic]I_Standing_Order,
}

I_Past_Unit :: struct {
	id: i32,
	utype: i32,
	x: i32,
	y: i32,
	z: i32,
	side_id: i32,
	name: string,
	number: i32,
}

I_Hist_Event :: struct {
	type: i32,
	startdate: i32,
	enddate: i32,
	observers: i32,
	data: [4]i32,
}

I_Unit :: struct {
	used:         bool,
	id:           i32,
	utype:        i32,
	side:         i32,
	origside:     i32,
	x:            i32,
	y:            i32,
	prevx:        i32,
	prevy:        i32,
	z:            i32,
	hp:           i32,
	hp2:          i32,
	cp:           i32,
	cxp:          i32,
	name:         string, // owned
	image_name:   string, // owned
	number:       i32,
	alive:        bool,
	was_detonated: bool,
	from_synth:   bool,
	complete_default: bool,
	transport_id: i32,
	transport_ref: I_Val,
	sides_lisp:   I_Val,
	sym:          I_Val,
	nexthere:     i32,
	occupant:     i32,
	disappear:    i32,
	appear:       i32,
	appear_var_x: i32,
	appear_var_y: i32,
	researchdone: bool,
	size:         i32,
	reach:        i32,
	usedcells:    i32,
	maxcells:     i32,
	acp:          i32,
	initacp:      i32,
	actualmoves:  i32,
	act_present:  bool,
	tracking:     i32,
	morale:       i32,
	point_value:  i32,
	priority:     i32,
	extras_alloc: bool,
	supply:       [dynamic]i64,
	production:   [dynamic]i64,
	tooling:      [dynamic]i32,
	opinions:     [dynamic]i32,
	curadvance:   i32,
	population:   i64,
	cp_stash:     i64,
	creation_id:  i32,
	plan_present: bool,
	plan_type:    i32,
	plan_creation_turn: i32,
	plan_initial_turn:  i32,
	plan_final_turn:    i32,
	plan_asleep:        bool,
	plan_reserve:       bool,
	plan_delayed:       bool,
	plan_wait:          bool,
	plan_aicontrol:     bool,
	plan_supply_alarm:  bool,
	plan_supply_is_low: bool,
	plan_wait_transport: bool,
	plan_maingoal:      I_Val,
	plan_formation:     I_Val,
	plan_tasks:         I_Val,
	nextaction:         Action_State,
	tasks:              [dynamic]Task_State,
	plan_lastaction:    Action_State,
	plan_lastresult:    i32,
	plan_last_task:     Task_State,
	plan_last_task_outcome: i32,
	plan_execs_this_turn: i32,
	plan_funit_id:      i32,
	ai_theater_id:      i32,
	// Cached master uview (kernel/side.c update_master_uview); allocated
	// lazily by AI master-view queries and intentionally allowed to be stale
	// until that unit's master view is refreshed.
	mu_alloc:           bool,
	mu_id:              i32,
	mu_utype:           i32,
	mu_siden:           i32,
	mu_x:               i32,
	mu_y:               i32,
	mu_complete:        bool,
	mu_transport:       int,
	mu_occupant:        int,
	mu_nexthere:        int,
	s_flow:             i32,
	s_conn:             i32,
}

I_Unit_Defaults :: struct {
	uxoffset: i32,
	uyoffset: i32,
	side:     i32,
	origside: i32,
	cp:       i32,
	hp:       i32,
	cxp:      i32,
	z:        i32,
	transport_id: i32,
	raw:      I_Val,
}

View_Sim :: struct {
	active:              bool,
	cover:               [dynamic][dynamic]i16,
	terrain_known:       [dynamic][dynamic]bool,
	terrview_null:       [dynamic]bool,
	side_has_view:       [dynamic]bool,
	see_all:             bool,
	show_all:            bool,
	terrain_seen:        bool,
	see_terrain_always:  bool,
	see_weather_always:  bool,
	any_material_views:  bool,
	any_material_views_by_m: [dynamic]bool,
	any_los:             bool,
	max_see_range:       i32,
	people_always_see:   bool,
	any_people_see_chances: bool,
	suppress_see_wakeup: bool,
	suppress_see_cell:   bool,
	overwatch_ready:     bool,
	any_overwatch_cache: bool,
	any_overwatch_by_u:  [dynamic]bool,
	overwatch_range_max: [dynamic]i32,
	overwatch_range_min: [dynamic]i32,
	tmp1:                [dynamic]i32,
	tmp2:                [dynamic]i32,
	tmp3:                [dynamic]i32,
}

UI_Blast_Kind :: enum u8 { Miss, Hit, Kill, Nuke }

// Transient presentation event for combat damage feedback. Never serialized,
// dumped, or included in checksums.
UI_Blast :: struct {
	x, y:     i32,
	kind:     UI_Blast_Kind,
	ttl:      i32,
	max_ttl:  i32,
	hit:      i32,
	serial:   u64,
}

Init_State :: struct {
	rng_state: i64,
	env:       [dynamic]I_Env_Binding,
	terrain:   I_Type_Set,
	units_def: I_Type_Set,
	materials: I_Type_Set,
	advances:  I_Type_Set,
	globals:   I_Globals,
	tables:    [dynamic]I_Table,
	area:      I_Area,
	terrain_cells: [dynamic]i8,
	elev_def:  bool,
	elevations: [dynamic]i16,
	people_def: bool,
	people:    [dynamic]i8,
	aux:       [dynamic][dynamic]i8, // indexed by terrain type
	cell_top:  [dynamic]i32,        // unit slot + 1, 0 none
	sides:     [dynamic]I_Side,
	doctrines: [dynamic]I_Doctrine,
	next_doctrine_id: i32,
	players:   [dynamic]I_Player,
	pending_side_specs: [dynamic]string,
	need_ai_for_new_side: bool,
	ai_need_init_turn: bool,
	ai_need_planning: bool,
	ai_need_action_reaction: bool,
	ai_need_finish_movement: bool,
	ai_taskexecs: i32,
	ai_latest_action_x: i32,
	ai_latest_action_y: i32,
	ai_num_local_ais: i32,
	ai_could_attack_any_init: bool,
	ai_could_attack_any_first_u: int,
	ai_game_class: i32,
	allow_default_ai: bool,
	table_index: map[string]int,
	ai_bhw_max: i32,
	// Runtime cache equivalent to C area.landsea_regions (computed after
	// map generation and never invalidated by later terrain changes).
	landsea_regions: I_Region_Cache,
	landsea_regions_valid: bool,
	curpriority: i32,
	next_player_id: i32,
	indep_created: bool,
	nextsideid: i32,
	side_defaults: I_Val,
	unit_defaults: I_Unit_Defaults,
	unit_specs:    [dynamic]I_Val,
	units:     [dynamic]I_Unit,
	unit_order: [dynamic]i32, // newest first slot index
	side_lists: [dynamic][dynamic]i32,
	// Historical per-side action vectors live on Side; make_unit_complete
	// appends newly completed units immediately for the current scan.
	action_vectors: [dynamic][dynamic]i32,
	nextunitid: i32,
	total_created: i64,
	namer_defs: [dynamic]I_Globals_Entry,
	module: string, // owned
	title: string, // owned
	blurb: string, // owned
	version: string, // owned
	genre: string, // owned
	scorekeepers: [dynamic]I_Scorekeeper,
	next_scorekeeper_id: i32,
	agreements: [dynamic]I_Agreement,
	next_agreement_id: i32,
	notices: [dynamic]string,
	diag: [dynamic]string,
	// Additional dynamic world layers and state.
	feature_cells: [dynamic]i16,
	features:      [dynamic]Feature_State,
	features_def:  bool,
	next_feature_id: i32,
	material_cells: [dynamic][dynamic]i64, // indexed by material; empty = undefined
	temperatures:  [dynamic]i16,
	temps_def:     bool,
	clouds:        [dynamic]i16,
	clouds_def:    bool,
	cloud_bottoms: [dynamic]i16,
	cloud_bottoms_def: bool,
	cloud_heights: [dynamic]i16,
	cloud_heights_def: bool,
	winds:         [dynamic]i16,
	winds_def:     bool,
	control:       [dynamic]i8,
	control_def:   bool,
	users:         [dynamic]i16,
	users_def:     bool,
	// synthesis scratch
	tmp1: [dynamic]i16,
	tmp2: [dynamic]i16,
	tmp3: [dynamic]i16,
	any_elev_variation: bool,
	minelev: i32,
	maxelev: i32,
	mintemp: i32,
	maxtemp: i32,
	any_temp_variation: bool,
	minwindforce: i32,
	maxwindforce: i32,
	any_wind_variation: bool,
	any_wind_variation_in_layer: bool,
	minclouds: i32,
	maxclouds: i32,
	any_clouds: bool,
	temp_year: I_Val,
	country_favorite: [dynamic]i32,
	country_numcells: [dynamic]i32,
	country_tmpside: i32,
	baseradius: i32,
	tmpradius: i32,
	curmindistance: i32,
	curmaxdistance: i32,
	badcountryplaces: i32,
	mungterrain: bool,
	tmp_utype: i32,
	sideprogress: i32,
	sidedeltahalf: i32,
	total_side_weights: i64,
	total_color_weights: i64,
	grammar_maxdepth: int,
	maze_numsolidtypes: i32,
	maze_numroomtypes: i32,
	maze_numpassagetypes: i32,
	maze_sumsolidoccur: i32,
	maze_sumroomoccur: i32,
	maze_sumpassageoccur: i32,
	maze_solidtype: i32,
	maze_roomtype: i32,
	maze_passagetype: i32,
	maze_numpassagecells: i32,
	orig_side_count: int,
	growth: i32,
	totnumtodo: i32,
	totnumdone: i32,
	root_dir: string, // owned
	loaded_modules: [dynamic]string, // owned names
	touchedwater: bool,
	view_sim: View_Sim,
	daynight: bool,
	sunx: i32,
	suny: i32,
	lastsunx: i32,
	lastsuny: i32,
	area_lighting: i32,
	curyearpart: i32,
	past_units: [dynamic]I_Past_Unit,
	hist_events: [dynamic]I_Hist_Event,
	cm_max_t_detonate_effect_range: i32,
	command_log: [dynamic]Command_State,
	next_past_unit_id: i32,
	history_started: bool,
	history_ended: bool,
	need_post_event_scores: bool,
	score_only_checking: bool,
	score_we_have_a_winner: bool,
	num_sides_originally: int,
	endofgame: bool,
	gameinited: bool,
	beforestart: bool,
	quiet_notices: bool,
	suppress_reactions: bool,
	ui_blasts: [dynamic]UI_Blast,
	ui_blast_seq: u64,
}

I_Globals_Entry :: struct {
	name: string, // owned
	val: I_Val,
}

i_prepend_i32 :: proc(arr: ^[dynamic]i32, v: i32) {
	append(arr, 0)
	for i := len(arr) - 1; i > 0; i -= 1 {
		arr[i] = arr[i - 1]
	}
	arr[0] = v
}

init_rng_xrandom :: proc(st: ^Init_State, m: i32) -> i32 {
	st.rng_state = (8121 * st.rng_state + 28411) % 134456
	if m <= 0 { return 0 }
	return i32((i64(m) * st.rng_state) / 134456)
}

init_rng_probability :: proc(st: ^Init_State, prob: i32) -> bool {
	if prob <= 0 { return false }
	if prob >= 100 { return true }
	return init_rng_xrandom(st, 100) < prob
}

init_rng_flip_coin :: proc(st: ^Init_State) -> bool {
	return init_rng_xrandom(st, 257) % 2 != 0
}

init_rng_random_dir :: proc(st: ^Init_State) -> i32 {
	return init_rng_xrandom(st, 6)
}

// ---- Type property sets ----

itypes_add_type :: proc(ts: ^I_Type_Set, name: string) -> i32 {
	id := i32(len(ts.rows))
	append(&ts.rows, I_Type_Row{name = strings.clone(name), display_name = strings.clone("")})
	for &p in ts.ints { append(&p.values, p.dflt) }
	for &p in ts.strs { append(&p.values, strings.clone(p.dflt)) }
	for &p in ts.lisps { append(&p.values, ival_nil()) }
	return id
}

itypes_set_int :: proc(ts: ^I_Type_Set, id: i32, name: string, val: i64) {
	if idx, ok := ts.int_index[name]; ok && int(id) >= 0 && int(id) < len(ts.ints[idx].values) {
		ts.ints[idx].values[id] = val
	}
}

itypes_get_int :: proc(ts: ^I_Type_Set, id: i32, name: string) -> i64 {
	if idx, ok := ts.int_index[name]; ok && int(id) >= 0 && int(id) < len(ts.ints[idx].values) {
		return ts.ints[idx].values[id]
	}
	return 0
}

itypes_set_str :: proc(ts: ^I_Type_Set, id: i32, name: string, val: string) {
	if idx, ok := ts.str_index[name]; ok && int(id) >= 0 && int(id) < len(ts.strs[idx].values) {
		old := ts.strs[idx].values[id]
		if len(old) > 0 { delete(old) }
		ts.strs[idx].values[id] = strings.clone(val)
	}
}

itypes_get_str :: proc(ts: ^I_Type_Set, id: i32, name: string) -> string {
	if idx, ok := ts.str_index[name]; ok && int(id) >= 0 && int(id) < len(ts.strs[idx].values) {
		return ts.strs[idx].values[id]
	}
	return ""
}

itypes_has_int :: proc(ts: ^I_Type_Set, name: string) -> bool {
	_, ok := ts.int_index[name]
	return ok
}

itypes_has_str :: proc(ts: ^I_Type_Set, name: string) -> bool {
	_, ok := ts.str_index[name]
	return ok
}

itypes_has_lisp :: proc(ts: ^I_Type_Set, name: string) -> bool {
	_, ok := ts.lisp_index[name]
	return ok
}

itypes_set_lisp :: proc(ts: ^I_Type_Set, id: i32, name: string, val: I_Val) {
	if idx, ok := ts.lisp_index[name]; ok && int(id) >= 0 && int(id) < len(ts.lisps[idx].values) {
		ival_destroy(&ts.lisps[idx].values[id])
		ts.lisps[idx].values[id] = val
	}
}

itypes_get_lisp :: proc(ts: ^I_Type_Set, id: i32, name: string) -> (I_Val, bool) {
	if idx, ok := ts.lisp_index[name]; ok && int(id) >= 0 && int(id) < len(ts.lisps[idx].values) {
		return ctx_ival_clone(ts.lisps[idx].values[id]), true
	}
	return ival_nil(), false
}

ctx_ival_clone :: proc(v: I_Val) -> I_Val {
	return ival_clone(v)
}

itypes_type_name :: proc(ts: ^I_Type_Set, id: i32) -> string {
	if int(id) >= 0 && int(id) < len(ts.rows) {
		d := itypes_get_str(ts, id, "name")
		if len(d) > 0 { return d }
		return ts.rows[id].name
	}
	return ""
}

itypes_char :: proc(ts: ^I_Type_Set, id: i32) -> string {
	c := itypes_get_str(ts, id, "char")
	if len(c) > 0 {
		return c[:1]
	}
	n := itypes_type_name(ts, id)
	if len(n) > 0 { return n[:1] }
	return "?"
}

init_type_set_init :: proc(ts: ^I_Type_Set, kind: gdl.Type_Kind) {
	ts.kind = kind
	ts.int_index = make(map[string]int)
	ts.str_index = make(map[string]int)
	ts.lisp_index = make(map[string]int)
	int_defaults: []gdl.Property_Default_Int
	str_defaults: []gdl.Property_Default_Str
	lisp_names: []string
	switch kind {
	case .Terrain:
		int_defaults = gdl.TERRAIN_INT_DEFAULTS[:]
		str_defaults = gdl.TERRAIN_STR_DEFAULTS[:]
		lisp_names = gdl.TERRAIN_LISP_PROPS[:]
	case .Unit:
		int_defaults = gdl.UNIT_INT_DEFAULTS[:]
		str_defaults = gdl.UNIT_STR_DEFAULTS[:]
		lisp_names = gdl.UNIT_LISP_PROPS[:]
	case .Material:
		int_defaults = gdl.MATERIAL_INT_DEFAULTS[:]
		str_defaults = gdl.MATERIAL_STR_DEFAULTS[:]
		lisp_names = gdl.MATERIAL_LISP_PROPS[:]
	case .Advance:
		int_defaults = gdl.ADVANCE_INT_DEFAULTS[:]
		str_defaults = gdl.ADVANCE_STR_DEFAULTS[:]
		lisp_names = gdl.ADVANCE_LISP_PROPS[:]
	}
	for row in int_defaults {
		idx := len(ts.ints)
		pname := strings.clone(row.name)
		append(&ts.ints, I_Prop_Int{name = pname, dflt = row.value})
		ts.int_index[pname] = idx
	}
	for row in str_defaults {
		idx := len(ts.strs)
		pname := strings.clone(row.name)
		append(&ts.strs, I_Prop_Str{
			name = pname,
			dflt = strings.clone(row.value),
		})
		ts.str_index[pname] = idx
	}
	for name in lisp_names {
		idx := len(ts.lisps)
		pname := strings.clone(name)
		append(&ts.lisps, I_Prop_Lisp{name = pname})
		ts.lisp_index[pname] = idx
	}
}


// ---- Globals / tables / tables lookup ----

init_globals_init :: proc(g: ^I_Globals) {
	g.ints = make(map[string]i64)
	g.strs = make(map[string]string)
	g.lisps = make(map[string]I_Val)
	for row in gdl.GLOBAL_INT_DEFAULTS {
		g.ints[row.name] = row.value
	}
	for row in gdl.GLOBAL_STR_DEFAULTS {
		g.strs[row.name] = strings.clone(row.value)
	}
	for name in gdl.GLOBAL_LISP_PROPS {
		g.lisps[name] = ival_nil()
	}
	synth := ival_list()
	for s in ([?]string{
		"make-fractal-percentile-terrain", "make-rivers", "make-countries",
		"make-independent-units", "make-initial-materials", "name-units-randomly",
		"name-geographical-features", "make-roads", "make-weather",
	}) {
		n := ival_sym(s)
		append(&synth.list, n)
	}
	old := g.lisps["synthesis-methods"]
	ival_destroy(&old)
	g.lisps["synthesis-methods"] = synth
}

init_globals_get_int :: proc(st: ^Init_State, name: string) -> i64 {
	if v, ok := st.globals.ints[name]; ok { return v }
	return 0
}

init_globals_get_str :: proc(st: ^Init_State, name: string) -> string {
	if v, ok := st.globals.strs[name]; ok { return v }
	return ""
}

init_globals_get_lisp :: proc(st: ^Init_State, name: string) -> I_Val {
	if v, ok := st.globals.lisps[name]; ok { return ival_clone(v) }
	return ival_nil()
}

init_globals_set_lisp :: proc(st: ^Init_State, name: string, v: I_Val) {
	old, ok := st.globals.lisps[name]
	if ok { ival_destroy(&old) }
	st.globals.lisps[name] = v
}

itable_find :: proc(st: ^Init_State, name: string) -> int {
	if idx, ok := st.table_index[name]; ok { return idx }
	return -1
}

itable_ensure_from_defs :: proc(st: ^Init_State, name: string) {
	if itable_find(st, name) >= 0 { return }
	for def in gdl.TABLE_DEFS {
		if def.name == name {
			owned_name := strings.clone(name)
			append(&st.tables, I_Table{
				name = owned_name,
				c1 = def.c1,
				c2 = def.c2,
				valtype = def.valtype,
				dflt = def.dflt,
				lo = def.lo,
				hi = def.hi,
				has_def = true,
				values = make(map[u64]i64),
				vals = make(map[u64]I_Val),
			})
			if _, exists := st.table_index[owned_name]; !exists {
				st.table_index[owned_name] = len(st.tables) - 1
			}
			return
		}
	}
}

itable_reset :: proc(st: ^Init_State, name: string) {
	idx := itable_find(st, name)
	if idx < 0 { return }
	t := &st.tables[idx]
	for k in t.values { _ = k }
	delete(t.values)
	for k, v in t.vals {
		_ = k
		vv := v
		ival_destroy(&vv)
	}
	delete(t.vals)
	t.valtype = t.valtype
	t.has_def = t.has_def
	// preserve def metadata; clear maps
	t.values = make(map[u64]i64)
	t.vals = make(map[u64]I_Val)
	// assign defaults for declared def
	for def in gdl.TABLE_DEFS {
		if def.name == name {
			t.c1 = def.c1
			t.c2 = def.c2
			t.valtype = def.valtype
			t.dflt = def.dflt
			t.lo = def.lo
			t.hi = def.hi
			break
		}
	}
}

itable_key :: proc(a, b: int) -> u64 {
	return (u64(u32(a)) << 32) | u64(u32(b))
}

itable_set :: proc(st: ^Init_State, name: string, a, b: int, val: i64, raw: I_Val) {
	idx := itable_find(st, name)
	if idx < 0 { return }
	t := &st.tables[idx]
	t.values[itable_key(a, b)] = val
	if old, ok := t.vals[itable_key(a, b)]; ok {
		ival_destroy(&old)
	}
	t.vals[itable_key(a, b)] = ival_clone(raw)
}

itable_get :: proc(st: ^Init_State, name: string, a, b: int) -> i32 {
	idx := itable_find(st, name)
	if idx < 0 {
		itable_ensure_from_defs(st, name)
		idx = itable_find(st, name)
	}
	if idx < 0 { return 0 }
	t := &st.tables[idx]
	if v, ok := t.values[itable_key(a, b)]; ok {
		return i32(v)
	}
	return i32(t.dflt)
}

// ---- Geometry helpers ----

NUMDIRS :: i32(6)
DIRX := [6]i32{0, 1, 1, 0, -1, -1}
DIRY := [6]i32{1, 0, -1, -1, 0, 1}
MAXALT :: i32(4000)
NOBODY :: i8(60)

i_wrapx :: proc(st: ^Init_State, x: i32) -> i32 {
	if st.area.xwrap && st.area.width > 0 {
		w := st.area.width
		return (((x + (w << 8)) % w) + w) % w
	}
	return x
}

i_x_in_area :: proc(st: ^Init_State, x, y: i32) -> bool {
	a := st.area
	if a.xwrap { return true }
	return x >= 0 && x <= a.width - 1 && x + y >= a.halfheight &&
		x + y <= a.width + a.halfheight - 1
}

i_in_area :: proc(st: ^Init_State, x, y: i32) -> bool {
	a := st.area
	if y < 0 || y > a.height - 1 { return false }
	return i_x_in_area(st, x, y)
}

i_x_inside_area :: proc(st: ^Init_State, x, y: i32) -> bool {
	a := st.area
	if a.xwrap { return true }
	return x >= 1 && x <= a.width - 2 && x + y >= a.halfheight + 1 &&
		x + y <= a.width + a.halfheight - 2
}

i_inside_area :: proc(st: ^Init_State, x, y: i32) -> bool {
	a := st.area
	if y < 1 || y > a.height - 2 { return false }
	return i_x_inside_area(st, x, y)
}

i_cell_count :: proc(st: ^Init_State) -> int {
	if st.area.width < 0 || st.area.height < 0 { return 0 }
	return int(st.area.width) * int(st.area.height)
}

i_cell_index :: proc(st: ^Init_State, x, y: i32) -> int {
	w := st.area.width if st.area.width > 0 else 0
	return int(y) * int(w) + int(max(i_wrapx(st, x), 0))
}

i_f_lidx :: proc(st: ^Init_State, x, y: i32) -> int {
	if i_in_area(st, x, y) {
		return int(y) * int(st.area.width) + int(i_wrapx(st, x))
	}
	return -1
}

i_distance :: proc(st: ^Init_State, x1, y1, x2, y2: i32) -> i32 {
	dx := x2 - x1
	dy := y2 - y1
	if st.area.xwrap {
		if dx < 0 {
			if dx < -(st.area.width / 2) { dx += st.area.width }
		} else if dx > st.area.width / 2 {
			dx -= st.area.width
		}
	}
	if dx >= 0 {
		if dy >= 0 { return dx + dy }
		if -dy <= dx { return dx }
		return -dy
	}
	if dy <= 0 { return -(dx + dy) }
	if dy <= -dx { return -dx }
	return dy
}

i_point_in_dir :: proc(st: ^Init_State, x, y, dir: i32) -> (i32, i32, bool) {
	d := ((dir % 6) + 6) % 6
	nx := i_wrapx(st, x + DIRX[d])
	ny := y + DIRY[d]
	return nx, ny, i_in_area(st, nx, ny)
}

i_interior_point_in_dir :: proc(st: ^Init_State, x, y, dir: i32) -> (i32, i32, bool) {
	d := ((dir % 6) + 6) % 6
	nx := i_wrapx(st, x + DIRX[d])
	ny := y + DIRY[d]
	return nx, ny, i_inside_area(st, nx, ny)
}

i_dleft :: proc(d: i32) -> i32 { return (d + 5) % 6 }
i_dright :: proc(d: i32) -> i32 { return (d + 1) % 6 }
i_dopp :: proc(d: i32) -> i32 { return (d + 3) % 6 }

i_between :: proc(lo, n, hi: i32) -> bool {
	return lo <= n && n <= hi
}

i_isqrt :: proc(n: i32) -> i32 {
	if n <= 0 { return 0 }
	nn := i64(n)
	lo: i64 = 0
	hi: i64 = 46340
	if nn < hi * hi {
		for lo < hi {
			mid := (lo + hi + 1) / 2
			if mid * mid <= nn { lo = mid } else { hi = mid - 1 }
		}
		return i32(lo)
	}
	for lo < hi {
		mid := (lo + hi + 1) / 2
		if mid * mid <= nn { lo = mid } else { hi = mid - 1 }
	}
	return i32(lo)
}

i_terrain_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if len(st.terrain_cells) == 0 || !i_in_area(st, x, y) { return 0 }
	idx := i_cell_index(st, x, y)
	if idx < len(st.terrain_cells) { return i32(st.terrain_cells[idx]) }
	return 0
}

i_set_terrain_at :: proc(st: ^Init_State, x, y, t: i32) {
	if len(st.terrain_cells) == 0 || !i_in_area(st, x, y) { return }
	if t < 0 || int(t) >= len(st.terrain.rows) { return }
	idx := i_cell_index(st, x, y)
	if idx < len(st.terrain_cells) { st.terrain_cells[idx] = i8(t) }
}

i_ensure_terrain :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if len(st.terrain_cells) == 0 {
		st.terrain_cells = make([dynamic]i8)
		for i := 0; i < n; i += 1 { append(&st.terrain_cells, 0) }
	} else {
		for len(st.terrain_cells) < n { append(&st.terrain_cells, 0) }
		if len(st.terrain_cells) > n { resize(&st.terrain_cells, n) }
	}
}

i_terrain_defined :: proc(st: ^Init_State) -> bool {
	return len(st.terrain_cells) > 0
}

i_ensure_aux :: proc(st: ^Init_State, t: int) {
	for len(st.aux) <= t { append(&st.aux, make([dynamic]i8)) }
	n := i_cell_count(st)
	if n == 0 { return }
	if len(st.aux[t]) != n {
		resize(&st.aux[t], n)
		for i := 0; i < n; i += 1 {
			// preserve old values? resize zeroes new; set old if needed
		}
	}
}

i_aux_at :: proc(st: ^Init_State, x, y: i32, t: int) -> i32 {
	if t < len(st.aux) && i_in_area(st, x, y) {
		idx := i_cell_index(st, x, y)
		if idx < len(st.aux[t]) { return i32(st.aux[t][idx]) }
	}
	return 0
}

i_set_aux_at :: proc(st: ^Init_State, x, y: i32, t: int, val: i32) {
	i_ensure_aux(st, t)
	if i_in_area(st, x, y) {
		idx := i_cell_index(st, x, y)
		if idx < len(st.aux[t]) { st.aux[t][idx] = i8(val & 0x3f) }
	}
}

i_ensure_elev :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.elev_def {
		st.elevations = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.elevations, 0) }
		st.elev_def = true
		if i_terrain_defined(st) {
			for y := i32(0); y < st.area.height; y += 1 {
				for x := i32(0); x < st.area.width; x += 1 {
					if i_x_in_area(st, x, y) {
						t := i_terrain_at(st, x, y)
						e := itypes_get_int(&st.terrain, t, "elevation-min")
						i_set_elev_at(st, x, y, i32(e))
					}
				}
			}
		}
	} else {
		for len(st.elevations) < n { append(&st.elevations, 0) }
		if len(st.elevations) > n { resize(&st.elevations, n) }
	}
}

i_elev_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.elev_def && i_in_area(st, x, y) {
		idx := i_cell_index(st, x, y)
		if idx < len(st.elevations) { return i32(st.elevations[idx]) }
	}
	return 0
}

i_set_elev_at :: proc(st: ^Init_State, x, y, v: i32) {
	if st.elev_def && i_in_area(st, x, y) {
		idx := i_cell_index(st, x, y)
		if idx < len(st.elevations) { st.elevations[idx] = i16(v) }
	}
}

i_ensure_people :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.people_def {
		st.people = make([dynamic]i8)
		for i := 0; i < n; i += 1 { append(&st.people, NOBODY) }
		st.people_def = true
	} else {
		for len(st.people) < n { append(&st.people, NOBODY) }
		if len(st.people) > n { resize(&st.people, n) }
	}
}

i_people_side_at :: proc(st: ^Init_State, x, y: i32) -> i8 {
	if !st.people_def { return NOBODY }
	// Matches aref(area.peopleside, x, y): out-of-area reads as zero.
	if !i_in_area(st, x, y) { return 0 }
	idx := i_cell_index(st, x, y)
	if idx < len(st.people) { return st.people[idx] }
	return 0
}

i_set_people_side_at :: proc(st: ^Init_State, x, y: i32, s: i8) {
	if !i_in_area(st, x, y) { return }
	i_ensure_people(st)
	idx := i_cell_index(st, x, y)
	if idx < len(st.people) { st.people[idx] = s }
}

i_ensure_control :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.control_def {
		st.control = make([dynamic]i8)
		for i := 0; i < n; i += 1 { append(&st.control, NOBODY) }
		st.control_def = true
	} else {
		for len(st.control) < n { append(&st.control, NOBODY) }
		if len(st.control) > n { resize(&st.control, n) }
	}
}

i_control_side_at :: proc(st: ^Init_State, x, y: i32) -> i8 {
	if !st.control_def { return 0 }
	if !i_in_area(st, x, y) { return 0 }
	idx := i_cell_index(st, x, y)
	if idx < len(st.control) { return st.control[idx] }
	return 0
}

i_set_control_side_at :: proc(st: ^Init_State, x, y: i32, s: i8) {
	if !i_in_area(st, x, y) { return }
	i_ensure_control(st)
	idx := i_cell_index(st, x, y)
	if idx < len(st.control) { st.control[idx] = s }
}

i_ensure_temps :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.temps_def {
		st.temperatures = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.temperatures, 0) }
		st.temps_def = true
	} else if len(st.temperatures) != n {
		resize(&st.temperatures, n)
	}
}
i_temp_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.temps_def && i_in_area(st, x, y) {
		return i32(st.temperatures[i_cell_index(st, x, y)])
	}
	return 0
}
i_set_temp_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_temps(st)
	if i_in_area(st, x, y) { st.temperatures[i_cell_index(st, x, y)] = i16(v) }
}
i_ensure_clouds :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.clouds_def {
		st.clouds = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.clouds, 0) }
		st.clouds_def = true
	} else if len(st.clouds) != n { resize(&st.clouds, n) }
}
i_cloud_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.clouds_def && i_in_area(st, x, y) { return i32(st.clouds[i_cell_index(st, x, y)]) }
	return 0
}
i_set_cloud_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_clouds(st)
	if i_in_area(st, x, y) { st.clouds[i_cell_index(st, x, y)] = i16(v) }
}
i_ensure_cloud_bottoms :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.cloud_bottoms_def {
		st.cloud_bottoms = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.cloud_bottoms, 0) }
		st.cloud_bottoms_def = true
	} else if len(st.cloud_bottoms) != n { resize(&st.cloud_bottoms, n) }
}
i_cloud_bottom_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.cloud_bottoms_def && i_in_area(st, x, y) { return i32(st.cloud_bottoms[i_cell_index(st, x, y)]) }
	return 0
}
i_set_cloud_bottom_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_cloud_bottoms(st)
	if i_in_area(st, x, y) { st.cloud_bottoms[i_cell_index(st, x, y)] = i16(v) }
}
i_ensure_cloud_heights :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.cloud_heights_def {
		st.cloud_heights = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.cloud_heights, 0) }
		st.cloud_heights_def = true
	} else if len(st.cloud_heights) != n { resize(&st.cloud_heights, n) }
}
i_cloud_height_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.cloud_heights_def && i_in_area(st, x, y) { return i32(st.cloud_heights[i_cell_index(st, x, y)]) }
	return 0
}
i_set_cloud_height_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_cloud_heights(st)
	if i_in_area(st, x, y) { st.cloud_heights[i_cell_index(st, x, y)] = i16(v) }
}
i_ensure_winds :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.winds_def {
		st.winds = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.winds, 0) }
		st.winds_def = true
	} else if len(st.winds) != n { resize(&st.winds, n) }
}
i_raw_wind_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.winds_def && i_in_area(st, x, y) { return i32(st.winds[i_cell_index(st, x, y)]) }
	return 0
}
i_set_raw_wind_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_winds(st)
	if i_in_area(st, x, y) { st.winds[i_cell_index(st, x, y)] = i16(v) }
}
i_wind_dir_at :: proc(st: ^Init_State, x, y: i32) -> i32 { return i_raw_wind_at(st, x, y) & 7 }
i_wind_force_at :: proc(st: ^Init_State, x, y: i32) -> i32 { return i_raw_wind_at(st, x, y) >> 3 }
i_set_wind_at :: proc(st: ^Init_State, x, y, d, f: i32) {
	i_set_raw_wind_at(st, x, y, ((f << 3) | d))
}
i_ensure_users :: proc(st: ^Init_State) {
	n := i_cell_count(st)
	if !st.users_def {
		st.users = make([dynamic]i16)
		for i := 0; i < n; i += 1 { append(&st.users, 0) }
		st.users_def = true
	} else if len(st.users) != n { resize(&st.users, n) }
}
i_user_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.users_def && i_in_area(st, x, y) { return i32(st.users[i_cell_index(st, x, y)]) }
	return 0
}
i_set_user_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	i_ensure_users(st)
	if i_in_area(st, x, y) { st.users[i_cell_index(st, x, y)] = i16(v) }
}
i_ensure_material_layer :: proc(st: ^Init_State, m: int) {
	for len(st.material_cells) <= m { append(&st.material_cells, make([dynamic]i64)) }
	n := i_cell_count(st)
	if len(st.material_cells[m]) == 0 {
		st.material_cells[m] = make([dynamic]i64)
		for i := 0; i < n; i += 1 { append(&st.material_cells[m], 0) }
	} else if len(st.material_cells[m]) != n {
		resize(&st.material_cells[m], n)
	}
}
i_material_cell_defined :: proc(st: ^Init_State, m: int) -> bool {
	return m >= 0 && m < len(st.material_cells) && len(st.material_cells[m]) > 0
}
i_material_at :: proc(st: ^Init_State, x, y: i32, m: int) -> i64 {
	if i_material_cell_defined(st, m) && i_in_area(st, x, y) {
		return st.material_cells[m][i_cell_index(st, x, y)]
	}
	return 0
}
i_set_material_at :: proc(st: ^Init_State, x, y: i32, m: int, v: i64) {
	if !i_in_area(st, x, y) { return }
	i_ensure_material_layer(st, m)
	st.material_cells[m][i_cell_index(st, x, y)] = v
}
i_features_defined :: proc(st: ^Init_State) -> bool {
	return st.features_def
}
i_init_features :: proc(st: ^Init_State) {
	if st.features_def { return }
	n := i_cell_count(st)
	st.feature_cells = make([dynamic]i16)
	for i := 0; i < n; i += 1 { append(&st.feature_cells, 0) }
	st.features_def = true
}
i_set_raw_feature_at :: proc(st: ^Init_State, x, y: i32, v: i32) {
	if !i_in_area(st, x, y) { return }
	if !st.features_def { i_init_features(st) }
	st.feature_cells[i_cell_index(st, x, y)] = i16(v)
}
i_raw_feature_at :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if !st.features_def || !i_in_area(st, x, y) { return 0 }
	return i32(st.feature_cells[i_cell_index(st, x, y)])
}
i_find_feature :: proc(st: ^Init_State, id: i32) -> int {
	for f, i in st.features {
		if f.id == id { return i }
	}
	return -1
}
i_create_feature :: proc(st: ^Init_State, feattype, name: string) -> int {
	if !st.features_def { i_init_features(st) }
	id := st.next_feature_id
	st.next_feature_id += 1
	append(&st.features, Feature_State{
		id = id,
		feattype = strings.clone(feattype),
		name = strings.clone(name),
		xmin = st.area.maxdim + 1,
		ymin = st.area.maxdim + 1,
		xmax = -1,
		ymax = -1,
	})
	return len(st.features) - 1
}

// ---- Lisp environment / evaluator ----

init_env_get :: proc(st: ^Init_State, name: string) -> (I_Val, bool) {
	for b in st.env {
		if b.name == name {
			return ival_clone(b.val), true
		}
	}
	return ival_nil(), false
}

init_env_bind :: proc(st: ^Init_State, name: string, val: I_Val) {
	for i := 0; i < len(st.env); i += 1 {
		if st.env[i].name == name {
			ival_destroy(&st.env[i].val)
			st.env[i].val = val
			return
		}
	}
	append(&st.env, I_Env_Binding{name = strings.clone(name), val = val})
}

init_env_unbind :: proc(st: ^Init_State, name: string) {
	for i := 0; i < len(st.env); i += 1 {
		if st.env[i].name == name {
			delete(st.env[i].name)
			ival_destroy(&st.env[i].val)
			ordered_remove(&st.env, i)
			return
		}
	}
}

init_type_count :: proc(st: ^Init_State, kind: gdl.Type_Kind) -> int {
	switch kind {
	case .Unit: return len(st.units_def.rows)
	case .Terrain: return len(st.terrain.rows)
	case .Material: return len(st.materials.rows)
	case .Advance: return len(st.advances.rows)
	}
	return 0
}

init_lazy_bind :: proc(st: ^Init_State, name: string) -> (I_Val, bool) {
	kind: gdl.Type_Kind
	ok := true
	switch name {
	case "u*": kind = .Unit
	case "m*": kind = .Material
	case "t*": kind = .Terrain
	case "a*": kind = .Advance
	case: ok = false
	}
	if !ok { return ival_nil(), false }
	n := init_type_count(st, kind)
	out := ival_list()
	for i := 0; i < n; i += 1 {
		append(&out.list, ival_type(kind, i32(i)))
	}
	if len(out.list) == 0 {
		delete(out.list)
		return ival_nil(), true
	}
	return out, true
}

init_eval_symbol :: proc(st: ^Init_State, name: string) -> I_Val {
	if name == "nil" { return ival_nil() }
	if v, ok := init_env_get(st, name); ok { return v }
	if v, ok := init_lazy_bind(st, name); ok { return v }
	return ival_sym(name)
}

init_types_equal :: proc(a: I_Val, b: I_Val) -> bool {
	if a.kind == .Nil && b.kind == .Nil { return true }
	if a.kind == .Text && b.kind == .Text { return a.text == b.text }
	if a.kind == .Sym && b.kind == .Sym { return a.text == b.text }
	if a.kind == .Type && b.kind == .Type {
		return a.type_kind == b.type_kind && a.type_id == b.type_id
	}
	an, aok := ival_as_num(a)
	bn, bok := ival_as_num(b)
	if aok && bok { return an == bn }
	if a.kind == .List && b.kind == .List {
		if len(a.list) != len(b.list) { return false }
		for i := 0; i < len(a.list); i += 1 {
			if !init_types_equal(a.list[i], b.list[i]) { return false }
		}
		return true
	}
	if a.kind == .Namer && b.kind == .Namer { return a.text == b.text }
	return false
}

ival_append_into :: proc(v: I_Val, out: ^[dynamic]I_Val) {
	if v.kind == .Nil { return }
	if v.kind == .List {
		for it in v.list { append(out, ival_clone(it)) }
	} else {
		append(out, ival_clone(v))
	}
}

init_remove_from_list :: proc(element: I_Val, list: I_Val) -> I_Val {
	if list.kind == .List {
		out := ival_list()
		for it in list.list {
			if !init_types_equal(it, element) {
				append(&out.list, ival_clone(it))
			}
		}
		if len(out.list) == 0 { delete(out.list); return ival_nil() }
		return out
	}
	if list.kind == .Nil { return ival_nil() }
	if init_types_equal(list, element) { return ival_nil() }
	return ival_clone(list)
}

init_eval_arithmetic :: proc(st: ^Init_State, op: string, args: []I_Val) -> I_Val {
	vals := make([dynamic]I_Val)
	defer {
		for i := 0; i < len(vals); i += 1 { ival_destroy(&vals[i]) }
		delete(vals)
	}
	for a in args {
		if ival_is_nil(a) { continue }
		ev: I_Val
		if a.kind == .Sym {
			ev = init_eval_symbol(st, a.text)
		} else if a.kind == .List && len(a.list) > 0 && a.list[0].kind == .Sym {
			ev = init_eval_val(st, a)
		} else {
			ev = ival_clone(a)
		}
		append(&vals, ev)
	}
	if len(vals) == 0 {
		if op == "+" { return ival_int(0) }
		if op == "*" { return ival_int(1) }
		return ival_nil()
	}
	if len(vals) == 1 {
		if op == "+" {
			out := vals[0]
			vals[0] = ival_nil()
			return out
		}
		if op == "-" {
			n, _ := ival_as_num(vals[0])
			return ival_int(-n)
		}
		return ival_nil()
	}
	acc, _ := ival_as_num(vals[0])
	for i := 1; i < len(vals); i += 1 {
		n, _ := ival_as_num(vals[i])
		switch op {
		case "+": acc += n
		case "-": acc -= n
		case "*": acc *= n
		case "/":
			if n != 0 { acc /= n } else { return ival_nil() }
		}
	}
	return ival_int(acc)
}

init_eval_comparison :: proc(st: ^Init_State, op: string, args: []I_Val) -> I_Val {
	has_prev := false
	prev: i64 = 0
	ok := true
	for a in args {
		if ival_is_nil(a) { continue }
		ev: I_Val
		owned_ev := false
		if a.kind == .Sym {
			ev = init_eval_symbol(st, a.text); owned_ev = true
		} else if a.kind == .List && len(a.list) > 0 && a.list[0].kind == .Sym {
			ev = init_eval_val(st, a); owned_ev = true
		} else {
			ev = a
		}
		if ival_is_nil(ev) {
			if owned_ev { ival_destroy(&ev) }
			continue
		}
		n, nok := ival_as_num(ev)
		if owned_ev { ival_destroy(&ev) }
		if !nok { return ival_nil() }
		if has_prev {
			pass := false
			switch op {
			case "=": pass = prev == n
			case "/=": pass = prev != n
			case "<": pass = prev < n
			case "<=": pass = prev <= n
			case ">": pass = prev > n
			case ">=": pass = prev >= n
			}
			if !pass { ok = false; break }
		}
		prev = n
		has_prev = true
	}
	if ok && has_prev { return ival_int(1) }
	return ival_nil()
}

init_eval_val :: proc(st: ^Init_State, v: I_Val) -> I_Val {
	#partial switch v.kind {
	case .Sym:
		return init_eval_symbol(st, v.text)
	case .List:
		if len(v.list) == 0 { return ival_nil() }
		head_sym := ""
		head_is_sym := false
		if v.list[0].kind == .Sym {
			head_sym = v.list[0].text
			head_is_sym = true
		}
		if head_is_sym {
			bound_val, bound := init_env_get(st, head_sym)
			ival_destroy(&bound_val)
			if !bound {
				switch head_sym {
				case "quote":
					if len(v.list) > 1 { return ival_clone(v.list[1]) }
					return ival_nil()
				case "list":
					out := ival_list()
					for i := 1; i < len(v.list); i += 1 {
						append(&out.list, init_eval_val(st, v.list[i]))
					}
					if len(out.list) == 0 { delete(out.list); return ival_nil() }
					return out
				case "append":
					flat := make([dynamic]I_Val)
					for i := 1; i < len(v.list); i += 1 {
						ev := init_eval_val(st, v.list[i])
						ival_append_into(ev, &flat)
						ival_destroy(&ev)
					}
					out := I_Val{kind = .List, list = flat}
					if len(out.list) == 0 { delete(out.list); return ival_nil() }
					return out
				case "remove":
					a := ival_nil()
					b := ival_nil()
					if len(v.list) > 1 { a = init_eval_val(st, v.list[1]) }
					if len(v.list) > 2 { b = init_eval_val(st, v.list[2]) }
					out := init_remove_from_list(a, b)
					ival_destroy(&a); ival_destroy(&b)
					return out
				case "remove-list":
					rem := ival_nil()
					lst := ival_nil()
					if len(v.list) > 1 { rem = init_eval_val(st, v.list[1]) }
					if len(v.list) > 2 { lst = init_eval_val(st, v.list[2]) }
					res := ival_clone(lst)
					if rem.kind == .List {
						for r in rem.list {
							nxt := init_remove_from_list(r, res)
							ival_destroy(&res)
							res = nxt
						}
					}
					ival_destroy(&rem); ival_destroy(&lst)
					return res
				case "+", "-", "*", "/":
					return init_eval_arithmetic(st, head_sym, v.list[1:])
				case "=", "/=", "<", "<=", ">", ">=":
					return init_eval_comparison(st, head_sym, v.list[1:])
				}
			}
		}
		out := ival_list()
		for it in v.list {
			append(&out.list, init_eval_val(st, it))
		}
		if len(out.list) == 0 { delete(out.list); return ival_nil() }
		return out
	}
	return ival_clone(v)
}

// Historical `evt` and `exu` forms (kernel/read.c interp_history /
// interp_past_unit). These appear in saved games and hand-authored scenarios.
i_interp_past_unit :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 3 { return }
	pid: i64 = 0
	if n, ok := ival_as_num(items[1]); ok { pid = n } else { return }
	utype: i32 = -1
	if items[2].kind == .Sym || items[2].kind == .Text {
		utype = i32(init_utype_from_name(st, items[2].text))
	}
	if utype < 0 { return }
	x: i64 = 0; y: i64 = 0; z: i64 = 0; side_num: i64 = -1
	pos := 3
	if pos < len(items) {
		if n, ok := ival_as_num(items[pos]); ok { x = n; pos += 1 }
	}
	if pos < len(items) {
		if n, ok := ival_as_num(items[pos]); ok { y = n; pos += 1 }
	}
	if pos < len(items) {
		if items[pos].kind == .List {
			// omitted side: skip property list
		} else {
			ev := init_eval_val(st, items[pos])
			if n, ok := ival_as_num(ev); ok { side_num = n }
			ival_destroy(&ev)
			pos += 1
		}
	}
	name := ""
	defer if len(name) > 0 { delete(name) }
	number: i64 = 0
	for pos < len(items) {
		prop := items[pos]
		pos += 1
		if prop.kind != .List || len(prop.list) < 2 || prop.list[0].kind != .Sym { continue }
		val := prop.list[1]
		switch prop.list[0].text {
		case "z": if n, ok := ival_as_num(val); ok { z = n }
		case "n":
			if val.kind == .Text || val.kind == .Sym {
				if len(name) > 0 { delete(name) }
				name = strings.clone(val.text)
			}
		case "nb": if n, ok := ival_as_num(val); ok { number = n }
		}
	}
	_ = ph_create_past_unit(st, utype, i32(pid), name, i32(number), i32(x), i32(y), i32(z), i32(side_num))
}

i_interp_history :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 3 { return }
	date: i64 = 0
	if n, ok := ival_as_num(items[1]); ok { date = n } else { return }
	evtype := m9_hevt_name_index(items[2].text if items[2].kind == .Sym || items[2].kind == .Text else "")
	if evtype < 0 { return }
	pos := 3
	if pos >= len(items) { return }
	observers: i64 = -1
	if items[pos].kind == .Sym && items[pos].text == "all" {
		observers = -1
		pos += 1
	} else if n, ok := ival_as_num(items[pos]); ok {
		observers = n
		pos += 1
	} else {
		return
	}
	ev := I_Hist_Event{type = evtype, startdate = i32(date), enddate = i32(date),
		observers = i32(observers)}
	i := 0
	for pos < len(items) && i < 4 {
		if n, ok := ival_as_num(items[pos]); ok { ev.data[i] = i32(n) }
		pos += 1
		i += 1
	}
	append(&st.hist_events, ev)
}

// ---- Init state lifecycle ----

init_side_destroy :: proc(s: ^I_Side) {
	if len(s.name) > 0 { delete(s.name) }
	if len(s.longname) > 0 { delete(s.longname) }
	if len(s.shortname) > 0 { delete(s.shortname) }
	if len(s.noun) > 0 { delete(s.noun) }
	if len(s.pluralnoun) > 0 { delete(s.pluralnoun) }
	if len(s.adjective) > 0 { delete(s.adjective) }
	if len(s.emblemname) > 0 { delete(s.emblemname) }
	if len(s.colorscheme) > 0 { delete(s.colorscheme) }
	if len(s.sideclass) > 0 { delete(s.sideclass) }
	for n in s.names { if len(n) > 0 { delete(n) } }
	delete(s.names)
	for n in s.unitnamers { if len(n) > 0 { delete(n) } }
	delete(s.unitnamers)
	delete(s.uavail)
	delete(s.numunits)
	delete(s.counts)
	delete(s.advances)
	delete(s.treasury)
	delete(s.c_rates)
	delete(s.trusts)
	delete(s.trades)
	delete(s.udoctrines)
	delete(s.startwith)
	delete(s.tech)
	delete(s.inittech)
	delete(s.already_seen)
	delete(s.already_seen_indep)
	delete(s.gaincounts)
	delete(s.losscounts)
	for &a in s.atkstats { delete(a) }
	delete(s.atkstats)
	for &a in s.hitstats { delete(a) }
	delete(s.hitstats)
	delete(s.scores)
	delete(s.could_act_with)
	delete(s.could_construct)
	delete(s.could_develop)
	delete(s.could_research)
	delete(s.canbuild)
	delete(s.cancarry)
	delete(s.candevelop)
	delete(s.canresearch)
	delete(s.research_precluded)
	delete(s.raw_scores)
	delete(s.terrain_view_vals)
	delete(s.terrain_view_dates)
	for &a in s.auxterrview { delete(a) }
	delete(s.auxterrview)
	for &a in s.materialview { delete(a) }
	delete(s.materialview)
	for &a in s.materialview_dates { delete(a) }
	delete(s.materialview_dates)
	delete(s.tempview)
	delete(s.tempview_date)
	delete(s.cloudview)
	delete(s.cloudbottomview)
	delete(s.cloudheightview)
	delete(s.cloudview_date)
	delete(s.windview)
	delete(s.windview_date)
	for &uv in s.unit_views {
		if len(uv.name) > 0 { delete(uv.name) }
		if len(uv.image_name) > 0 { delete(uv.image_name) }
	}
	delete(s.unit_views)
	delete(s.uv_hash)
	delete(s.ai_points0)
	delete(s.ai_alpoints0)
	for a in s.ai_strengths0 { delete(a) }
	delete(s.ai_strengths0)
	for a in s.ai_alstrengths0 { delete(a) }
	delete(s.ai_alstrengths0)
	ai_state_destroy(s.ai)
	s.ai = nil
	ival_destroy(&s.possible_units)
	ival_destroy(&s.feature_namers)
	ival_destroy(&s.instructions)
	for &o in s.orders { delete(o.types) }
	delete(s.orders)
	s^ = {}
}

init_unit_destroy :: proc(u: ^I_Unit) {
	delete(u.supply)
	delete(u.production)
	delete(u.tooling)
	delete(u.opinions)
	if len(u.name) > 0 { delete(u.name) }
	if len(u.image_name) > 0 { delete(u.image_name) }
	ival_destroy(&u.transport_ref)
	ival_destroy(&u.sides_lisp)
	ival_destroy(&u.sym)
	ival_destroy(&u.plan_maingoal)
	ival_destroy(&u.plan_formation)
	ival_destroy(&u.plan_tasks)
	delete(u.tasks)
	u^ = {}
}

init_table_destroy :: proc(t: ^I_Table) {
	if len(t.name) > 0 { delete(t.name) }
	delete(t.values)
	for k, v in t.vals {
		_ = k
		vv := v
		ival_destroy(&vv)
	}
	delete(t.vals)
	t^ = {}
}

init_itypes_destroy :: proc(ts: ^I_Type_Set) {
	for &r in ts.rows {
		if len(r.name) > 0 { delete(r.name) }
		if len(r.display_name) > 0 { delete(r.display_name) }
	}
	delete(ts.rows)
	for &p in ts.ints {
		if len(p.name) > 0 { delete(p.name) }
		delete(p.values)
	}
	delete(ts.ints)
	for &p in ts.strs {
		if len(p.name) > 0 { delete(p.name) }
		if len(p.dflt) > 0 { delete(p.dflt) }
		for s in p.values { if len(s) > 0 { delete(s) } }
		delete(p.values)
	}
	delete(ts.strs)
	for &p in ts.lisps {
		if len(p.name) > 0 { delete(p.name) }
		for i := 0; i < len(p.values); i += 1 { ival_destroy(&p.values[i]) }
		delete(p.values)
	}
	delete(ts.lisps)
	delete(ts.int_index)
	delete(ts.str_index)
	delete(ts.lisp_index)
	ts^ = {}
}

init_state_destroy :: proc(st: ^Init_State) {
	for i := 0; i < len(st.env); i += 1 {
		delete(st.env[i].name)
		ival_destroy(&st.env[i].val)
	}
	delete(st.env)
	init_itypes_destroy(&st.terrain)
	init_itypes_destroy(&st.units_def)
	init_itypes_destroy(&st.materials)
	init_itypes_destroy(&st.advances)
	for k, v in st.globals.strs {
		_ = k
		if len(v) > 0 { delete(v) }
	}
	delete(st.globals.strs)
	for k, v in st.globals.lisps {
		_ = k
		vv := v
		ival_destroy(&vv)
	}
	delete(st.globals.lisps)
	delete(st.globals.ints)
	delete(st.table_index)
	for &t in st.tables { init_table_destroy(&t) }
	delete(st.tables)
	if len(st.area.image_name) > 0 { delete(st.area.image_name) }
	i_region_cache_destroy(&st.landsea_regions)
	delete(st.terrain_cells)
	delete(st.elevations)
	delete(st.people)
	for &a in st.aux { delete(a) }
	delete(st.aux)
	delete(st.cell_top)
	for &s in st.sides { init_side_destroy(&s) }
	delete(st.sides)
	for &d in st.doctrines {
		if len(d.name) > 0 { delete(d.name) }
		delete(d.construction_run)
	}
	delete(st.doctrines)
	for &pl in st.players {
		if len(pl.name) > 0 { delete(pl.name) }
		if len(pl.configname) > 0 { delete(pl.configname) }
		if len(pl.displayname) > 0 { delete(pl.displayname) }
		if len(pl.aitypename) > 0 { delete(pl.aitypename) }
	}
	delete(st.players)
	for spec in st.pending_side_specs { if len(spec) > 0 { delete(spec) } }
	delete(st.pending_side_specs)
	ival_destroy(&st.side_defaults)
	ival_destroy(&st.unit_defaults.raw)
	for &sp in st.unit_specs { ival_destroy(&sp) }
	delete(st.unit_specs)
	for &u in st.units { init_unit_destroy(&u) }
	delete(st.units)
	delete(st.unit_order)
	for &sl in st.side_lists { delete(sl) }
	delete(st.side_lists)
	for &av in st.action_vectors { delete(av) }
	delete(st.action_vectors)
	for &ne in st.namer_defs {
		delete(ne.name)
		ival_destroy(&ne.val)
	}
	delete(st.namer_defs)
	if len(st.module) > 0 { delete(st.module) }
	if len(st.title) > 0 { delete(st.title) }
	if len(st.blurb) > 0 { delete(st.blurb) }
	if len(st.version) > 0 { delete(st.version) }
	if len(st.genre) > 0 { delete(st.genre) }
	for &sk in st.scorekeepers {
		if len(sk.title) > 0 { delete(sk.title) }
		ival_destroy(&sk.when_val); ival_destroy(&sk.who); ival_destroy(&sk.knownto)
		ival_destroy(&sk.trigger); ival_destroy(&sk.body); ival_destroy(&sk.notes)
	}
	delete(st.scorekeepers)
	for &ag in st.agreements {
		if len(ag.agtype) > 0 { delete(ag.agtype) }
		if len(ag.name) > 0 { delete(ag.name) }
		ival_destroy(&ag.terms)
	}
	delete(st.agreements)
	for n in st.notices { if len(n) > 0 { delete(n) } }
	delete(st.notices)
	for d in st.diag { if len(d) > 0 { delete(d) } }
	delete(st.diag)
	delete(st.feature_cells)
	for &f in st.features {
		if len(f.feattype) > 0 { delete(f.feattype) }
		if len(f.name) > 0 { delete(f.name) }
	}
	delete(st.features)
	for &m in st.material_cells { delete(m) }
	delete(st.material_cells)
	delete(st.temperatures)
	delete(st.clouds)
	delete(st.cloud_bottoms)
	delete(st.cloud_heights)
	delete(st.winds)
	delete(st.control)
	delete(st.users)
	ival_destroy(&st.temp_year)
	delete(st.tmp1)
	delete(st.tmp2)
	delete(st.tmp3)
	delete(st.country_favorite)
	delete(st.country_numcells)
	if len(st.root_dir) > 0 { delete(st.root_dir) }
	for m in st.loaded_modules { if len(m) > 0 { delete(m) } }
	delete(st.loaded_modules)
	for i := 0; i < len(st.view_sim.cover); i += 1 { delete(st.view_sim.cover[i]) }
	delete(st.view_sim.cover)
	for i := 0; i < len(st.view_sim.terrain_known); i += 1 { delete(st.view_sim.terrain_known[i]) }
	delete(st.view_sim.terrain_known)
	delete(st.view_sim.terrview_null)
	delete(st.view_sim.side_has_view)
	delete(st.view_sim.any_material_views_by_m)
	delete(st.view_sim.any_overwatch_by_u)
	delete(st.view_sim.overwatch_range_max)
	delete(st.view_sim.overwatch_range_min)
	delete(st.view_sim.tmp1)
	delete(st.view_sim.tmp2)
	delete(st.view_sim.tmp3)
	for &pu in st.past_units { if len(pu.name) > 0 { delete(pu.name) } }
	delete(st.past_units)
	delete(st.hist_events)
	for i := 0; i < len(st.command_log); i += 1 { command_destroy(&st.command_log[i]) }
	delete(st.command_log)
	delete(st.ui_blasts)
	st^ = {}
}

init_state_new :: proc(seed: u64) -> Init_State {
	st := Init_State{
		rng_state = i64(seed) % 100000,
		env = make([dynamic]I_Env_Binding),
		tables = make([dynamic]I_Table),
		table_index = make(map[string]int),
		terrain_cells = make([dynamic]i8),
		elevations = make([dynamic]i16),
		people = make([dynamic]i8),
		aux = make([dynamic][dynamic]i8),
		cell_top = make([dynamic]i32),
		sides = make([dynamic]I_Side),
		doctrines = make([dynamic]I_Doctrine),
		next_doctrine_id = 1,
		ai_num_local_ais = -1,
		players = make([dynamic]I_Player),
		pending_side_specs = make([dynamic]string),
		next_player_id = 0,
		side_defaults = ival_nil(),
		unit_specs = make([dynamic]I_Val),
		units = make([dynamic]I_Unit),
		unit_order = make([dynamic]i32),
		side_lists = make([dynamic][dynamic]i32),
		action_vectors = make([dynamic][dynamic]i32),
		nextunitid = 1,
		namer_defs = make([dynamic]I_Globals_Entry),
		scorekeepers = make([dynamic]I_Scorekeeper),
		next_scorekeeper_id = 1,
		agreements = make([dynamic]I_Agreement),
		next_agreement_id = 1,
		notices = make([dynamic]string),
		diag = make([dynamic]string),
		feature_cells = make([dynamic]i16),
		features = make([dynamic]Feature_State),
		next_feature_id = 1,
		material_cells = make([dynamic][dynamic]i64),
		temperatures = make([dynamic]i16),
		clouds = make([dynamic]i16),
		cloud_bottoms = make([dynamic]i16),
		cloud_heights = make([dynamic]i16),
		winds = make([dynamic]i16),
		control = make([dynamic]i8),
		users = make([dynamic]i16),
		tmp1 = make([dynamic]i16),
		tmp2 = make([dynamic]i16),
		tmp3 = make([dynamic]i16),
		country_favorite = make([dynamic]i32),
		country_numcells = make([dynamic]i32),
		temp_year = ival_nil(),
		grammar_maxdepth = 5,
		module = strings.clone(""),
		title = strings.clone(""),
		blurb = strings.clone(""),
		version = strings.clone(""),
		genre = strings.clone(""),
		unit_defaults = I_Unit_Defaults{
			uxoffset = 0, uyoffset = 0, side = -1, origside = -1,
			cp = -1, hp = -1, cxp = -1, z = -1, transport_id = -1,
			raw = ival_nil(),
		},
		orig_side_count = 0,
		past_units = make([dynamic]I_Past_Unit),
		hist_events = make([dynamic]I_Hist_Event),
		cm_max_t_detonate_effect_range = -1,
		command_log = make([dynamic]Command_State),
		next_past_unit_id = -2,
		history_started = false,
		history_ended = false,
		need_post_event_scores = false,
		score_only_checking = false,
		score_we_have_a_winner = false,
		num_sides_originally = 0,
		endofgame = false,
		gameinited = false,
		beforestart = true,
		quiet_notices = false,
		suppress_reactions = false,
		root_dir = strings.clone(""),
		loaded_modules = make([dynamic]string),
		ui_blasts = make([dynamic]UI_Blast),
	}
	if st.rng_state < 0 { st.rng_state = -st.rng_state }
	// Historical init_world defaults.
	st.area.daylength = 1
	st.area.yearlength = 1
	st.area.daylight_fraction = 50
	st.area.twilight_fraction = 60
	st.area.daylight_width = 0
	st.area.twilight_width = 0
	st.area.sunx = -1
	st.area.suny = -1
	st.lastsunx = -1
	st.lastsuny = -1
	append(&st.side_lists, make([dynamic]i32))
	append(&st.sides, I_Side{
		id = 0,
		name = strings.clone(""), longname = strings.clone(""), noun = strings.clone(""),
		pluralnoun = strings.clone(""), adjective = strings.clone(""),
		emblemname = strings.clone(""), colorscheme = strings.clone(""),
		sideclass = strings.clone(""), ingame = true, active = true,
		player_id = -1, self_unit_id = 0, self_unit = -1, controlled_by = -1,
		controlled_by_id = 0,
		instructions = ival_nil(),
		startx = -1, starty = -1,
		names = make([dynamic]string), unitnamers = make([dynamic]string),
		possible_units = ival_nil(), feature_namers = ival_nil(),
		uavail = make([dynamic]bool), numunits = make([dynamic]i32),
		counts = make([dynamic]i32), finalradius = -1,
		orders = make([dynamic]I_Standing_Order),
	})
	init_type_set_init(&st.terrain, .Terrain)
	init_type_set_init(&st.units_def, .Unit)
	init_type_set_init(&st.materials, .Material)
	init_type_set_init(&st.advances, .Advance)
	init_globals_init(&st.globals)
	// Historical environment constants.
	for kv in ([?]struct{k: string, v: i64}{
		{"non-unit", -1}, {"non-material", -1}, {"non-terrain", -1},
		{"non-advance", -1}, {"cell", 0}, {"border", 1}, {"connection", 2},
		{"coating", 3}, {"river-x", 10}, {"valley-x", 11}, {"road-x", 12},
		{"over-nothing", 0}, {"over-own", 1}, {"over-border", 2}, {"over-all", 3},
		{"win", 1}, {"lose", -1}, {"draw", 0},
	}) {
		init_env_bind(&st, kv.k, ival_int(kv.v))
	}
	init_env_bind(&st, "true", ival_int(1))
	init_env_bind(&st, "false", ival_int(0))
	init_env_bind(&st, "read-from-string", ival_nil())
	for k in ([?]string{"and", "or", "not", "reset", "usual"}) {
		init_env_bind(&st, k, ival_sym(k))
	}
	return st
}

// ---- Global / env property forms ----

init_set_global_or_env :: proc(st: ^Init_State, name: string, val: I_Val) {
	lv := val
	if _, ok := st.globals.ints[name]; ok {
		if n, nok := ival_as_num(lv); nok { st.globals.ints[name] = n }
		ival_destroy(&lv)
		return
	}
	if old, ok := st.globals.strs[name]; ok {
		if sv, sok := ival_as_text(lv); sok {
			if len(old) > 0 { delete(old) }
			st.globals.strs[name] = strings.clone(sv)
		}
		ival_destroy(&lv)
		return
	}
	if old, ok := st.globals.lisps[name]; ok {
		ival_destroy(&old)
		st.globals.lisps[name] = lv
		return
	}
	bound_val, bound := init_env_get(st, name)
	ival_destroy(&bound_val)
	if bound {
		init_env_bind(st, name, lv)
		return
	}
	ival_destroy(&lv)
}

init_prop_set_typed :: proc(st: ^Init_State, ts: ^I_Type_Set, id: i32, prop: string, val: I_Val, from_add: bool) {
	if itypes_has_int(ts, prop) {
		ev := val if from_add else init_eval_val(st, val)
		defer if !from_add { ival_destroy(&ev) }
		if n, ok := ival_as_num(ev); ok {
			itypes_set_int(ts, id, prop, n)
		}
	} else if itypes_has_str(ts, prop) {
		ev := val if from_add else init_eval_val(st, val)
		defer if !from_add { ival_destroy(&ev) }
		if s, ok := ival_as_text(ev); ok {
			itypes_set_str(ts, id, prop, s)
		}
	} else if itypes_has_lisp(ts, prop) {
		itypes_set_lisp(ts, id, prop, ival_clone(val))
	}
}

init_set_property :: proc(st: ^Init_State, ts: ^I_Type_Set, id: i32, prop: string, val: I_Val, from_add: bool) {
	if id < 0 || int(id) >= len(ts.rows) { return }
	init_prop_set_typed(st, ts, id, prop, val, from_add)
}

// ---- Parse RLE layers ----

i_read_rle :: proc(st: ^Init_State, contents: []I_Val, kind: int, terrain_type: i32, side_idx: int = -1, material_id: int = -1) {
	chartable: [256]i16
	usechartable := false
	ignore_specials := false
	multiplier := i32(1)
	adder := i32(0)
	layer_x := st.area.fullx
	layer_y := st.area.fully
	layer_w := st.area.fullwidth if st.area.fullwidth > 0 else st.area.width
	layer_h := st.area.fullheight if st.area.fullheight > 0 else st.area.height
	rows_start := -1
	for desc, i in contents {
		if desc.kind == .Text {
			rows_start = i
			break
		}
		if desc.kind == .List && len(desc.list) > 0 && desc.list[0].kind == .Sym {
			kw := desc.list[0].text
			switch kw {
			case "xform":
				multiplier = 1
				adder = 0
				if len(desc.list) > 1 {
					if n, ok := ival_as_num(desc.list[1]); ok { multiplier = i32(n) }
				}
				if len(desc.list) > 2 {
					if n, ok := ival_as_num(desc.list[2]); ok { adder = i32(n) }
				}
			case "by-bits":
			case "by-char":
				for i := 0; i < 128; i += 1 {
					c := u8(i)
					if c >= 'a' && c <= '~' {
						chartable[i] = i16(c - 'a')
					} else if c >= ':' && c <= '[' {
						chartable[i] = i16(c - ':') + 30
					} else {
						chartable[i] = 0
					}
				}
				if len(desc.list) > 1 && desc.list[1].kind == .Text {
					s := desc.list[1].text
					for i := 0; i < len(s) && i < 128; i += 1 {
						ch := s[i]
						chartable[ch] = i16(i)
						if ch == '*' || ch == ',' { ignore_specials = true }
					}
				}
				usechartable = true
			case "by-name":
				for i := 0; i < 128; i += 1 {
					c := u8(i)
					if c >= 'a' && c <= '~' {
						chartable[i] = i16(c - 'a')
					} else if c >= ':' && c <= '[' {
						chartable[i] = i16(c - ':') + 30
					} else {
						chartable[i] = 0
					}
				}
				explicit := ""
				explicit_ok := false
				start_idx := 1
				if len(desc.list) > 1 && desc.list[1].kind == .Text {
					explicit = desc.list[1].text
					explicit_ok = true
					for i := 0; i < len(explicit) && i < 128; i += 1 {
						chartable[explicit[i]] = i16(i)
					}
					start_idx = 2
				}
				seq: i64 = 0
				for di := start_idx; di < len(desc.list); di += 1 {
					d := desc.list[di]
					ix: i64 = 0
					val: I_Val
					owned := false
					if d.kind == .List && len(d.list) >= 2 {
						if n, ok := ival_as_num(d.list[1]); ok { ix = n }
						val = d.list[0]
					} else if d.kind == .Sym {
						ix = seq
						seq += 1
						val = d
					} else {
						continue
					}
					var_ev: I_Val
					if owned { var_ev = val } else { var_ev = init_eval_val(st, val); owned = true }
					n: i16 = 0
					if num, ok := ival_as_num(var_ev); ok {
						n = i16(num)
					} else {
						if owned { ival_destroy(&var_ev) }
						return
					}
					if owned { ival_destroy(&var_ev) }
					code: u8
					has_code := false
					if explicit_ok {
						if ix >= 0 && int(ix) < len(explicit) {
							code = explicit[ix]
							has_code = true
						}
					} else if ix >= 0 && ix <= 29 {
						code = u8('a' + u8(ix))
						has_code = true
					} else if ix >= 30 && ix <= 59 {
						code = u8(':' + u8(ix - 30))
						has_code = true
					}
					if has_code && int(code) < 128 {
						chartable[code] = n
					}
				}
				usechartable = true
			}
		}
	}
	if rows_start < 0 { return }
	rows := contents[rows_start:]
	y := layer_h - 1
	for rowval in rows {
		if y < 0 { break }
		if rowval.kind != .Text {
			y -= 1
			continue
		}
		row := rowval.text
		bytes := make([]u8, len(row) + 1)
		defer delete(bytes)
		for i := 0; i < len(row); i += 1 { bytes[i] = row[i] }
		bytes[len(row)] = 0
		idx := 0
		x := i32(0)
		for idx < len(bytes) {
			ch := bytes[idx]
			idx += 1
			if ch == 0 || x >= layer_w { break }
			sawval := false
			sawneg := false
			run: i32 = 1
			val: i32 = 0
			recovery := false
			if (ch >= '0' && ch <= '9') || ch == '-' {
				if ch == '-' {
					sawneg = true
					if idx >= len(bytes) {
						recovery = true
					} else {
						ch = bytes[idx]
						idx += 1
						if !(ch >= '0' && ch <= '9') { recovery = true }
					}
					if recovery {
						y -= 1
						continue
					}
				}
				run = i32(ch - '0')
				for {
					if idx >= len(bytes) { ch = 0; break }
					ch = bytes[idx]
					idx += 1
					if ch == 0 { break }
					if ch >= '0' && ch <= '9' {
						run = run * 10 + i32(ch - '0')
					} else {
						break
					}
				}
				val = 0
				if ch == '*' && !ignore_specials {
					if sawneg { y -= 1; continue }
					if idx >= len(bytes) { y -= 1; continue }
					ch = bytes[idx]
					idx += 1
					if ch == 0 { y -= 1; continue }
					sgn: i32 = 1
					if ch == '-' {
						sgn = -1
						if idx >= len(bytes) { ch = 0 } else { ch = bytes[idx]; idx += 1 }
						if ch == 0 { y -= 1; continue }
					}
					if ch >= '0' && ch <= '9' {
						v := i32(ch - '0')
						for {
							if idx >= len(bytes) { ch = 0; break }
							ch = bytes[idx]
							idx += 1
							if ch == 0 { break }
							if ch >= '0' && ch <= '9' {
								v = v * 10 + i32(ch - '0')
							} else {
								break
							}
						}
						sawval = true
						val = sgn * v
					}
					if ch == 0 { y -= 1; continue }
				}
				if ch == 0 { y -= 1; continue }
			} else {
				run = 1
				val = 0
			}
			if ch == ',' && !ignore_specials {
				if !sawval {
					val = run
					if sawneg { val = -val }
					run = 1
				}
			} else if usechartable {
				val = i32(chartable[ch])
			} else if ch >= 'a' && ch <= '~' {
				val = i32(ch - 'a')
			} else if ch >= ':' && ch <= '[' {
				val = i32(ch - ':') + 30
			} else {
				val = 0
			}
			val = val * multiplier + adder
			for run > 0 {
				x1 := x - layer_x
				y1 := y - layer_y
				if i_in_area(st, x1, y1) {
					switch kind {
					case 0:
						nt := len(st.terrain.rows)
						t := val
						if t < 0 || int(t) >= nt { t = 0 }
						i_set_terrain_at(st, x1, y1, t)
					case 1:
						i_set_aux_at(st, x1, y1, int(terrain_type), val)
					case 2:
						i_ensure_people(st)
						i_set_people_side_at(st, x1, y1, i8(val))
					case 3:
						i_ensure_elev(st)
						i_set_elev_at(st, x1, y1, val)
					case 4:
						if side_idx >= 0 && side_idx < len(st.sides) {
							idx := i_cell_index(st, x1, y1)
							if idx >= 0 && idx < len(st.sides[side_idx].terrain_view_vals) {
								st.sides[side_idx].terrain_view_vals[idx] = i16(val)
							}
						}
					case 5:
						i_set_raw_feature_at(st, x1, y1, val)
					case 6:
						i_set_control_side_at(st, x1, y1, i8(val))
					case 7:
						if material_id >= 0 { i_set_material_at(st, x1, y1, material_id, i64(val)) }
					case 8:
						i_set_temp_at(st, x1, y1, val)
					case 9:
						i_set_cloud_at(st, x1, y1, val)
					case 10:
						i_set_cloud_bottom_at(st, x1, y1, val)
					case 11:
						i_set_cloud_height_at(st, x1, y1, val)
					case 12:
						i_set_raw_wind_at(st, x1, y1, val)
					case 13:
						i_set_user_at(st, x1, y1, val)
					case 14:
						if side_idx >= 0 && side_idx < len(st.sides) {
							vi := i_cell_index(st, x1, y1)
							if vi >= 0 && vi < len(st.sides[side_idx].terrain_view_dates) {
								st.sides[side_idx].terrain_view_dates[vi] = i16(val)
							}
						}
					case 15:
						if side_idx >= 0 && side_idx < len(st.sides) &&
							terrain_type >= 0 && int(terrain_type) < len(st.sides[side_idx].auxterrview) {
							vi := i_cell_index(st, x1, y1)
							row := &st.sides[side_idx].auxterrview[int(terrain_type)]
							if vi >= 0 && vi < len(row^) { row^[vi] = i16(val) }
						}
					case 16:
						if side_idx >= 0 && side_idx < len(st.sides) &&
							material_id >= 0 && material_id < len(st.sides[side_idx].materialview) {
							vi := i_cell_index(st, x1, y1)
							row := &st.sides[side_idx].materialview[material_id]
							if vi >= 0 && vi < len(row^) { row^[vi] = i16(val) }
						}
					case 17:
						if side_idx >= 0 && side_idx < len(st.sides) &&
							material_id >= 0 && material_id < len(st.sides[side_idx].materialview_dates) {
							vi := i_cell_index(st, x1, y1)
							row := &st.sides[side_idx].materialview_dates[material_id]
							if vi >= 0 && vi < len(row^) { row^[vi] = i16(val) }
						}
					case 18, 19, 20, 21, 22, 23, 24, 25:
						if side_idx >= 0 && side_idx < len(st.sides) {
							vi := i_cell_index(st, x1, y1)
							side := &st.sides[side_idx]
							arr: ^[dynamic]i16
							switch kind {
							case 18: arr = &side.tempview
							case 19: arr = &side.tempview_date
							case 20: arr = &side.cloudview
							case 21: arr = &side.cloudbottomview
							case 22: arr = &side.cloudheightview
							case 23: arr = &side.cloudview_date
							case 24: arr = &side.windview
							case 25: arr = &side.windview_date
							}
							if vi >= 0 && vi < len(arr^) { arr^[vi] = i16(val) }
						}
					}
				}
				x += 1
				run -= 1
			}
		}
		y -= 1
	}
}

// ---- Form interpreters: declarations, variables, tables, geometry ----

init_interp_utype :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	id := itypes_add_type(&st.units_def, name)
	init_env_bind(st, name, ival_type(.Unit, id))
	for pi := 2; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		if strings.has_prefix(prop, "zz-") { continue }
		val := p.list[1] if len(p.list) > 1 else ival_nil()
		init_prop_set_typed(st, &st.units_def, id, prop, val, false)
	}
	if len(itypes_get_str(&st.units_def, id, "name")) == 0 {
		itypes_set_str(&st.units_def, id, "name", name)
	}
	display := itypes_get_str(&st.units_def, id, "name")
	if display != name && len(display) > 0 {
		init_env_bind(st, display, ival_type(.Unit, id))
	}
}

init_interp_ttype :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	id := itypes_add_type(&st.terrain, name)
	init_env_bind(st, name, ival_type(.Terrain, id))
	for pi := 2; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		if strings.has_prefix(prop, "zz-") { continue }
		val := p.list[1] if len(p.list) > 1 else ival_nil()
		init_prop_set_typed(st, &st.terrain, id, prop, val, false)
	}
	if len(itypes_get_str(&st.terrain, id, "name")) == 0 {
		itypes_set_str(&st.terrain, id, "name", name)
	}
}

init_interp_mtype :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	id := itypes_add_type(&st.materials, name)
	init_env_bind(st, name, ival_type(.Material, id))
	for pi := 2; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		if strings.has_prefix(prop, "zz-") { continue }
		val := p.list[1] if len(p.list) > 1 else ival_nil()
		init_prop_set_typed(st, &st.materials, id, prop, val, false)
	}
	if len(itypes_get_str(&st.materials, id, "name")) == 0 {
		itypes_set_str(&st.materials, id, "name", name)
	}
}

init_interp_atype :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	id := itypes_add_type(&st.advances, name)
	init_env_bind(st, name, ival_type(.Advance, id))
	for pi := 2; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		if strings.has_prefix(prop, "zz-") { continue }
		val := p.list[1] if len(p.list) > 1 else ival_nil()
		init_prop_set_typed(st, &st.advances, id, prop, val, false)
	}
	if len(itypes_get_str(&st.advances, id, "name")) == 0 {
		itypes_set_str(&st.advances, id, "name", name)
	}
}

init_interp_variable :: proc(st: ^Init_State, items: []I_Val, isnew: bool) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	raw := items[2] if len(items) > 2 else ival_nil()
	val := init_eval_val(st, raw)
	if isnew {
		init_env_bind(st, name, val)
		return
	}
	init_set_global_or_env(st, name, val)
}

init_table_index_ok :: proc(v: I_Val, c: u8) -> (int, bool) {
	if v.kind == .Type {
		want: gdl.Type_Kind
		switch c {
		case 'U': want = .Unit
		case 'T': want = .Terrain
		case 'M': want = .Material
		case 'A': want = .Advance
		case: return 0, false
		}
		if v.type_kind == want { return int(v.type_id), true }
		return 0, false
	}
	if n, ok := ival_as_num(v); ok {
		if n < 0 { return 0, false }
		return int(n), true
	}
	return 0, false
}

init_table_val_ok :: proc(v: I_Val, lo, hi: i64) -> (i64, bool) {
	n, ok := ival_as_num(v)
	if !ok { return 0, false }
	if n < lo || n > hi { return 0, false }
	return n, true
}

init_table_clause :: proc(st: ^Init_State, table_name: string, c1, c2: u8, lo, hi: i64, i1_in, i2_in, values: I_Val) {
	i1 := i1_in
	i2 := i2_in
	list1, l1ok := ival_as_list(&i1)
	list2, l2ok := ival_as_list(&i2)
	nonlist1 := !l1ok || i1.kind != .List
	nonlist2 := !l2ok || i2.kind != .List
	if nonlist1 {
		a, aok := init_table_index_ok(i1, c1)
		if !aok { return }
		if nonlist2 {
			b, bok := init_table_index_ok(i2, c2)
			if !bok { return }
			if n, nok := init_table_val_ok(values, lo, hi); nok {
				itable_set(st, table_name, a, b, n, values)
			}
		} else if l2ok {
			vals := ival_clone(values)
			defer ival_destroy(&vals)
			for v2 in list2 {
				b, bok := init_table_index_ok(v2, c2)
				if !bok { continue }
				value: I_Val
				owned_val := false
				if vals.kind == .List && len(vals.list) > 0 {
					value = ival_clone(vals.list[0])
					owned_val = true
					rest := ival_list()
					for j := 1; j < len(vals.list); j += 1 { append(&rest.list, ival_clone(vals.list[j])) }
					if len(rest.list) == 0 { delete(rest.list); rest = ival_nil() }
					ival_destroy(&vals)
					vals = rest
				} else if vals.kind == .Nil {
					value = ival_nil()
				} else {
					value = ival_clone(vals)
					owned_val = true
				}
				if n, nok := init_table_val_ok(value, lo, hi); nok {
					itable_set(st, table_name, a, b, n, value)
				}
				if owned_val { ival_destroy(&value) }
			}
		}
	} else if l1ok {
		vals_outer := ival_clone(values)
		defer ival_destroy(&vals_outer)
		for v1 in list1 {
			a, aok := init_table_index_ok(v1, c1)
			if !aok { continue }
			value: I_Val
			owned_val := false
			if vals_outer.kind == .List && len(vals_outer.list) > 0 {
				value = ival_clone(vals_outer.list[0])
				owned_val = true
				rest := ival_list()
				for j := 1; j < len(vals_outer.list); j += 1 { append(&rest.list, ival_clone(vals_outer.list[j])) }
				if len(rest.list) == 0 { delete(rest.list); rest = ival_nil() }
				ival_destroy(&vals_outer)
				vals_outer = rest
			} else if vals_outer.kind == .Nil {
				value = ival_nil()
			} else {
				value = ival_clone(vals_outer)
				owned_val = true
			}
			if nonlist2 {
				b, bok := init_table_index_ok(i2, c2)
				if bok {
					if n, nok := init_table_val_ok(value, lo, hi); nok {
						itable_set(st, table_name, a, b, n, value)
					}
				}
			} else if value.kind != .List {
				if n, nok := init_table_val_ok(value, lo, hi); nok {
					for v2 in list2 {
						b, bok := init_table_index_ok(v2, c2)
						if bok { itable_set(st, table_name, a, b, n, value) }
					}
				}
			} else if l2ok && value.kind == .List && len(list2) == len(value.list) {
				for v2, vi in list2 {
					b, bok := init_table_index_ok(v2, c2)
					if !bok { continue }
					iv := value.list[vi]
					if n, nok := init_table_val_ok(iv, lo, hi); nok {
						itable_set(st, table_name, a, b, n, iv)
					}
				}
			}
			if owned_val { ival_destroy(&value) }
		}
	}
}

init_interp_table :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	name, ok := ival_as_text(items[1])
	if !ok { return }
	if strings.has_prefix(name, "zz-") { return }
	itable_ensure_from_defs(st, name)
	ti := itable_find(st, name)
	if ti < 0 { return }
	reset := true
	body_start := 2
	if len(items) > 2 && items[2].kind == .Sym && items[2].text == "add" {
		reset = false
		body_start = 3
	}
	if reset {
		itable_reset(st, name)
		ti = itable_find(st, name)
	}
	t := &st.tables[ti]
	c1 := t.c1
	c2 := t.c2
	lo := t.lo
	hi := t.hi
	for ci := body_start; ci < len(items); ci += 1 {
		clause := items[ci]
		if clause.kind == .Text { continue }
		if clause.kind != .List {
			ev := init_eval_val(st, clause)
			defer ival_destroy(&ev)
			if n, nok := init_table_val_ok(ev, lo, hi); nok {
				// Broadcast scalar over all allocated entries; clear existing and
				// rely on default? Explicit scalar table body initializes every pair.
				// Materialize dimensions now.
				d1 := init_type_count(st, gdl.Type_Kind.Unit)
				switch c1 {
				case 'U': d1 = len(st.units_def.rows)
				case 'T': d1 = len(st.terrain.rows)
				case 'M': d1 = len(st.materials.rows)
				case 'A': d1 = len(st.advances.rows)
				}
				d2 := init_type_count(st, .Unit)
				switch c2 {
				case 'U': d2 = len(st.units_def.rows)
				case 'T': d2 = len(st.terrain.rows)
				case 'M': d2 = len(st.materials.rows)
				case 'A': d2 = len(st.advances.rows)
				}
				for a := 0; a < d1; a += 1 {
					for b := 0; b < d2; b += 1 {
						itable_set(st, name, a, b, n, ev)
					}
				}
			}
			continue
		}
		if len(clause.list) < 3 { continue }
		i1 := init_eval_val(st, clause.list[0])
		i2 := init_eval_val(st, clause.list[1])
		vals := init_eval_val(st, clause.list[2])
		init_table_clause(st, name, c1, c2, lo, hi, i1, i2, vals)
		ival_destroy(&i1)
		ival_destroy(&i2)
		ival_destroy(&vals)
	}
}

init_add_properties :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 4 { return }
	targets_expr := items[1]
	prop, prop_ok := ival_as_text(items[2])
	if !prop_ok { return }
	rawval := items[3]
	is_quoted := rawval.kind == .List && len(rawval.list) > 0 &&
		rawval.list[0].kind == .Sym && rawval.list[0].text == "quote"
	values: I_Val
	if is_quoted {
		values = ival_clone(rawval)
	} else {
		values = init_eval_val(st, rawval)
	}
	defer ival_destroy(&values)
	target := init_eval_val(st, targets_expr)
	defer ival_destroy(&target)
	kind: gdl.Type_Kind
	kind_ok := false
	if target.kind == .Type {
		kind = target.type_kind
		kind_ok = true
	} else if target.kind == .List && len(target.list) > 0 {
		// find first type
		for it in target.list {
			if it.kind == .Type { kind = it.type_kind; kind_ok = true; break }
		}
	}
	if !kind_ok { return }
	target_types := make([dynamic]I_Val)
	defer delete(target_types)
	if target.kind == .Type {
		append(&target_types, target)
	} else if target.kind == .List {
		for it in target.list {
			if it.kind == .Type { append(&target_types, it) }
		}
	}
	target_is_list := target.kind == .List
	if target_is_list && is_quoted {
		ev := init_eval_val(st, rawval)
		ival_destroy(&values)
		values = ev
	}
	vals_list := make([dynamic]I_Val)
	defer delete(vals_list)
	if values.kind == .List {
		for it in values.list { append(&vals_list, it) }
	}
	values_is_list_expr := values.kind == .List &&
		!(len(values.list) > 0 && values.list[0].kind == .Sym && values.list[0].text == "quote")
	pairwise := false
	if target_is_list && !is_quoted && values_is_list_expr {
		if len(vals_list) != len(target_types) { return }
		pairwise = true
	}
	ts: ^I_Type_Set
	switch kind {
	case .Unit: ts = &st.units_def
	case .Terrain: ts = &st.terrain
	case .Material: ts = &st.materials
	case .Advance: ts = &st.advances
	}
	for ti := 0; ti < len(target_types); ti += 1 {
		tt := target_types[ti]
		id := tt.type_id
		if pairwise {
			init_prop_set_typed(st, ts, id, prop, vals_list[ti], false)
		} else {
			init_prop_set_typed(st, ts, id, prop, values, false)
		}
	}
}

i_resize_grid_i8 :: proc(arr: ^[dynamic]i8, old_w, old_h, new_w, new_h: int) {
	if len(arr^) == 0 { return }
	new_n := new_w * new_h
	if new_n < 0 { new_n = 0 }
	out := make([dynamic]i8, new_n)
	if old_w > 0 && old_h > 0 && len(arr^) >= old_w * old_h {
		for y := 0; y < min(old_h, new_h); y += 1 {
			for x := 0; x < min(old_w, new_w); x += 1 {
				out[y * new_w + x] = arr^[y * old_w + x]
			}
		}
	}
	delete(arr^)
	arr^ = out
}

i_resize_grid_i16 :: proc(arr: ^[dynamic]i16, old_w, old_h, new_w, new_h: int) {
	if len(arr^) == 0 { return }
	new_n := new_w * new_h
	if new_n < 0 { new_n = 0 }
	out := make([dynamic]i16, new_n)
	if old_w > 0 && old_h > 0 && len(arr^) >= old_w * old_h {
		for y := 0; y < min(old_h, new_h); y += 1 {
			for x := 0; x < min(old_w, new_w); x += 1 {
				out[y * new_w + x] = arr^[y * old_w + x]
			}
		}
	}
	delete(arr^)
	arr^ = out
}

i_resize_grid_i32 :: proc(arr: ^[dynamic]i32, old_w, old_h, new_w, new_h: int) {
	if len(arr^) == 0 { return }
	new_n := new_w * new_h
	if new_n < 0 { new_n = 0 }
	out := make([dynamic]i32, new_n)
	if old_w > 0 && old_h > 0 && len(arr^) >= old_w * old_h {
		for y := 0; y < min(old_h, new_h); y += 1 {
			for x := 0; x < min(old_w, new_w); x += 1 {
				out[y * new_w + x] = arr^[y * old_w + x]
			}
		}
	}
	delete(arr^)
	arr^ = out
}

i_resize_grid_i64 :: proc(arr: ^[dynamic]i64, old_w, old_h, new_w, new_h: int) {
	if len(arr^) == 0 { return }
	new_n := new_w * new_h
	if new_n < 0 { new_n = 0 }
	out := make([dynamic]i64, new_n)
	if old_w > 0 && old_h > 0 && len(arr^) >= old_w * old_h {
		for y := 0; y < min(old_h, new_h); y += 1 {
			for x := 0; x < min(old_w, new_w); x += 1 {
				out[y * new_w + x] = arr^[y * old_w + x]
			}
		}
	}
	delete(arr^)
	arr^ = out
}

i_resize_area_layers :: proc(st: ^Init_State, old_w, old_h, new_w, new_h: int) {
	if old_w == new_w && old_h == new_h { return }
	i_resize_grid_i8(&st.terrain_cells, old_w, old_h, new_w, new_h)
	i_resize_grid_i8(&st.people, old_w, old_h, new_w, new_h)
	i_resize_grid_i8(&st.control, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.elevations, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.feature_cells, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.temperatures, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.clouds, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.cloud_bottoms, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.cloud_heights, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.winds, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.users, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.tmp1, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.tmp2, old_w, old_h, new_w, new_h)
	i_resize_grid_i16(&st.tmp3, old_w, old_h, new_w, new_h)
	i_resize_grid_i32(&st.cell_top, old_w, old_h, new_w, new_h)
	for &row in st.aux { i_resize_grid_i8(&row, old_w, old_h, new_w, new_h) }
	for &row in st.material_cells { i_resize_grid_i64(&row, old_w, old_h, new_w, new_h) }
	for &side in st.sides {
		i_resize_grid_i16(&side.terrain_view_vals, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.terrain_view_dates, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.tempview, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.tempview_date, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.cloudview, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.cloudbottomview, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.cloudheightview, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.cloudview_date, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.windview, old_w, old_h, new_w, new_h)
		i_resize_grid_i16(&side.windview_date, old_w, old_h, new_w, new_h)
		for &row in side.auxterrview { i_resize_grid_i16(&row, old_w, old_h, new_w, new_h) }
		for &row in side.materialview { i_resize_grid_i16(&row, old_w, old_h, new_w, new_h) }
		for &row in side.materialview_dates { i_resize_grid_i16(&row, old_w, old_h, new_w, new_h) }
	}
	if st.view_sim.active {
		for &row in st.view_sim.cover { i_resize_grid_i16(&row, old_w, old_h, new_w, new_h) }
	}
}

init_set_area_shape :: proc(st: ^Init_State, width, height: i32) -> bool {
	if width < 3 || height < 3 { return false }
	if width != st.area.world_circumference && width * 2 < height { return false }
	old_w := int(max(st.area.width, 0))
	old_h := int(max(st.area.height, 0))
	if old_w != int(width) || old_h != int(height) {
		i_resize_area_layers(st, old_w, old_h, int(width), int(height))
	}
	st.area.width = width
	st.area.height = height
	st.area.halfwidth = width / 2
	st.area.halfheight = height / 2
	st.area.maxdim = max(width, height)
	st.area.xwrap = st.area.world_circumference == width
	st.area.numcells = width * height
	if !st.area.xwrap { st.area.numcells = (st.area.numcells * 3) / 4 }
	n := int(max(width, 0)) * int(max(height, 0))
	if len(st.cell_top) != n {
		if len(st.cell_top) == 0 { st.cell_top = make([dynamic]i32) }
		resize(&st.cell_top, n)
	}
	return true
}

init_set_world_circumference :: proc(st: ^Init_State, c: i32) {
	st.area.world_circumference = c
	st.area.daylight_width = ((st.area.daylight_fraction * c) / 100) / 2
	st.area.twilight_width = ((st.area.twilight_fraction * c) / 100) / 2
	st.area.xwrap = c == st.area.width
}

init_interp_world :: proc(st: ^Init_State, items: []I_Val) {
	idx := 1
	if idx < len(items) && (items[idx].kind == .Sym || items[idx].kind == .Text) { idx += 1 }
	if idx < len(items) {
		if n, ok := ival_as_num(items[idx]); ok {
			init_set_world_circumference(st, i32(n))
			idx += 1
		}
	}
	for ; idx < len(items); idx += 1 {
		p := items[idx]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		val: i64 = 0
		if len(p.list) > 1 {
			if n, ok := ival_as_num(p.list[1]); ok { val = n }
		}
		switch prop {
		case "circumference": init_set_world_circumference(st, i32(val))
		case "daylength", "day-length": st.area.daylength = i32(val)
		case "yearlength", "year-length": st.area.yearlength = i32(val)
		case "axial-tilt": st.area.axial_tilt = i32(val)
		case "daylight-fraction": st.area.daylight_fraction = i32(val)
		case "twilight-fraction": st.area.twilight_fraction = i32(val)
		}
	}
}

i_fill_in_features :: proc(st: ^Init_State, contents: []I_Val) {
	if len(contents) < 1 { return }
	i_init_features(st)
	specs := contents[0]
	if specs.kind == .List {
		for spec in specs.list {
			if spec.kind != .List || len(spec.list) == 0 { continue }
			idx := 0
			fid: i32 = 0
			if n, ok := ival_as_num(spec.list[0]); ok {
				fid = i32(n)
				idx = 1
				if fi := i_find_feature(st, fid); fi >= 0 { continue }
			}
			if idx + 1 >= len(spec.list) { continue }
			ft, ft_ok := ival_as_text(spec.list[idx])
			fn, fn_ok := ival_as_text(spec.list[idx + 1])
			if !ft_ok || !fn_ok { continue }
			fi := i_create_feature(st, ft, fn)
			if fid > 0 { st.features[fi].id = fid }
		}
	}
	if len(contents) >= 2 {
		i_read_rle(st, contents[1:], 5, 0)
	}
}

init_interp_area :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	// (area add x y w h terrain T)
	if items[1].kind == .Sym && items[1].text == "add" {
		spec := items[2:]
		if len(spec) < 1 { return }
		x0: i32 = 0; y0: i32 = 0; w: i32 = 1; h: i32 = 1
		idx := 0
		if n, ok := ival_as_num(spec[idx]); ok { x0 = i32(n); idx += 1 }
		if idx < len(spec) {
			if n, ok := ival_as_num(spec[idx]); ok { y0 = i32(n); idx += 1 }
		}
		if idx < len(spec) {
			if n, ok := ival_as_num(spec[idx]); ok {
				w = i32(n); idx += 1; h = w
				if idx < len(spec) {
					if n2, ok2 := ival_as_num(spec[idx]); ok2 { h = i32(n2); idx += 1 }
				}
			}
		}
		if idx >= len(spec) { return }
		propv := spec[idx]
		prop := ""
		val: I_Val
		has_val := false
		if propv.kind == .Sym {
			prop = propv.text
			if idx + 1 < len(spec) { val = spec[idx + 1]; has_val = true }
		} else if propv.kind == .List && len(propv.list) >= 2 && propv.list[0].kind == .Sym {
			prop = propv.list[0].text
			val = propv.list[1]
			has_val = true
		}
		if prop == "terrain" && has_val {
			if len(st.terrain_cells) == 0 { i_ensure_terrain(st) }
			ev := init_eval_val(st, val)
			defer ival_destroy(&ev)
			if ev.kind == .Type && ev.type_kind == .Terrain {
				for x := x0; x < x0 + w; x += 1 {
					for y := y0; y < y0 + h; y += 1 {
						if i_in_area(st, x, y) { i_set_terrain_at(st, x, y, ev.type_id) }
					}
				}
			}
		}
		return
	}
	props := items[1:]
	if len(props) > 0 && (props[0].kind == .Sym || props[0].kind == .Text) {
		props = props[1:]
	}
	newarea := false
	newwidth: i32 = 0
	newheight: i32 = 0
	pi := 0
	if pi < len(props) {
		if n, ok := ival_as_num(props[pi]); ok {
			newwidth = i32(n); newheight = newwidth
			if st.area.fullwidth == 0 { newarea = true }
			pi += 1
		}
	}
	if pi < len(props) {
		if n, ok := ival_as_num(props[pi]); ok {
			newheight = i32(n)
			if st.area.fullwidth == 0 { newarea = true }
			pi += 1
		}
	}
	if pi < len(props) && props[pi].kind == .List && len(props[pi].list) > 0 &&
		props[pi].list[0].kind == .Sym && props[pi].list[0].text == "restrict" {
		rp := props[pi].list[1:]
		ridx := 0
		if len(rp) > 0 && rp[0].kind == .Sym && rp[0].text == "reset" {
			st.area.fullwidth = 0; st.area.fullheight = 0
			st.area.fullx = 0; st.area.fully = 0
			ridx = 1
		} else {
			if len(rp) > 0 { if n, ok := ival_as_num(rp[0]); ok { st.area.fullwidth = i32(n) } }
			if len(rp) > 1 { if n, ok := ival_as_num(rp[1]); ok { st.area.fullheight = i32(n) } }
			if len(rp) > 2 { if n, ok := ival_as_num(rp[2]); ok { st.area.fullx = i32(n) } }
			if len(rp) > 3 { if n, ok := ival_as_num(rp[3]); ok { st.area.fully = i32(n) } }
		}
		_ = ridx
		pi += 1
	}
	if newarea {
		init_set_area_shape(st, newwidth, newheight)
	}
	for ; pi < len(props); pi += 1 {
		p := props[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		switch prop {
		case "width":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok {
				init_set_area_shape(st, i32(n), st.area.height)
			} }
		case "height":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok {
				init_set_area_shape(st, st.area.width, i32(n))
			} }
		case "latitude":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok { st.area.latitude = i32(n) } }
		case "longitude":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok { st.area.longitude = i32(n) } }
		case "projection":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok { st.area.projection = i32(n) } }
		case "cell-width":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok { st.area.cellwidth = i32(n) } }
		case "sun":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok { st.area.sunx = i32(n) } }
			if len(p.list) > 2 { if n, ok := ival_as_num(p.list[2]); ok { st.area.suny = i32(n) } }
		case "terrain":
			if len(st.terrain.rows) == 0 { init_load_default_game(st) }
			i_ensure_terrain(st)
			i_read_rle(st, p.list[1:], 0, 0)
		case "aux-terrain":
			if len(p.list) > 1 {
				ev := init_eval_val(st, p.list[1])
				if ev.kind == .Type && ev.type_kind == .Terrain {
					i_read_rle(st, p.list[2:], 1, ev.type_id)
					i_patch_linear_terrain(st, int(ev.type_id))
				}
				ival_destroy(&ev)
			}
		case "people-sides":
			i_ensure_people(st)
			i_read_rle(st, p.list[1:], 2, 0)
		case "control-sides":
			i_ensure_control(st)
			i_read_rle(st, p.list[1:], 6, 0)
		case "features":
			i_fill_in_features(st, p.list[1:])
		case "elevations":
			i_ensure_elev(st)
			i_read_rle(st, p.list[1:], 3, 0)
		case "material":
			if len(p.list) > 1 {
				ev := init_eval_val(st, p.list[1])
				if ev.kind == .Type && ev.type_kind == .Material {
					i_read_rle(st, p.list[2:], 7, 0, -1, int(ev.type_id))
				}
				ival_destroy(&ev)
			}
		case "temperatures":
			i_ensure_temps(st)
			i_read_rle(st, p.list[1:], 8, 0)
		case "clouds":
			i_ensure_clouds(st)
			i_read_rle(st, p.list[1:], 9, 0)
		case "cloud-bottoms":
			i_ensure_cloud_bottoms(st)
			i_read_rle(st, p.list[1:], 10, 0)
		case "cloud-heights":
			i_ensure_cloud_heights(st)
			i_read_rle(st, p.list[1:], 11, 0)
		case "winds":
			i_ensure_winds(st)
			i_read_rle(st, p.list[1:], 12, 0)
		case "user":
			i_ensure_users(st)
			i_read_rle(st, p.list[1:], 13, 0)
		case "temperature-year-cycle":
			if len(p.list) > 1 {
				nv := ival_clone(p.list[1])
				ival_destroy(&st.temp_year)
				st.temp_year = nv
			}
		case "image-name":
			if len(p.list) > 1 {
				if s, ok := ival_as_text(p.list[1]); ok {
					if len(st.area.image_name) > 0 { delete(st.area.image_name) }
					st.area.image_name = strings.clone(s)
				}
			}
		}
	}
}

// ---- Namer and weighted selection ----

init_namer_entry_index :: proc(st: ^Init_State, name: string) -> int {
	for ne, i in st.namer_defs {
		if ne.name == name { return i }
	}
	return -1
}

init_namer_set :: proc(st: ^Init_State, name: string, val: I_Val) {
	idx := init_namer_entry_index(st, name)
	if idx >= 0 {
		ival_destroy(&st.namer_defs[idx].val)
		st.namer_defs[idx].val = val
		return
	}
	append(&st.namer_defs, I_Globals_Entry{name = strings.clone(name), val = val})
}

init_weighted_select :: proc(st: ^Init_State, lis_in: I_Val, cache: ^i64, flat: bool) -> I_Val {
	lis := lis_in
	items, ok := ival_as_list(&lis)
	if !ok || len(items) == 0 { return ival_nil() }
	if cache^ <= 0 {
		idx := 0
		for idx < len(items) {
			if flat {
				if n, nok := ival_as_num(items[idx]); nok {
					cache^ += n
					idx += 1
					if idx >= len(items) { break }
				} else {
					cache^ += 1
				}
			} else {
				head := items[idx]
				if head.kind == .List && len(head.list) > 0 {
					if n, nok := ival_as_num(head.list[0]); nok {
						cache^ += n
					} else {
						cache^ += 1
					}
				} else {
					cache^ += 1
				}
			}
			idx += 1
		}
	}
	n := init_rng_xrandom(st, i32(cache^))
	sofar := i64(0)
	idx := 0
	for idx < len(items) {
		tail: I_Val
		owned_tail := false
		if flat {
			if w, wok := ival_as_num(items[idx]); wok {
				sofar += w
				idx += 1
				if idx >= len(items) { break }
				tail = ival_clone(items[idx])
				owned_tail = true
			} else {
				sofar += 1
				tail = ival_clone(items[idx])
				owned_tail = true
			}
		} else {
			head := items[idx]
			if head.kind == .List && len(head.list) > 0 {
				if w, wok := ival_as_num(head.list[0]); wok {
					sofar += w
					tail = ival_list()
					for j := 1; j < len(head.list); j += 1 {
						append(&tail.list, ival_clone(head.list[j]))
					}
					if len(tail.list) == 0 { delete(tail.list); tail = ival_nil() }
					owned_tail = true
				} else {
					sofar += 1
					tail = ival_clone(head)
					owned_tail = true
				}
			} else {
				sofar += 1
				tail = ival_clone(head)
				owned_tail = true
			}
		}
		if sofar > i64(n) {
			return tail
		}
		if owned_tail { ival_destroy(&tail) }
		idx += 1
	}
	return ival_nil()
}

init_choose_weighted :: proc(st: ^Init_State, lis: I_Val, cache: ^i64, flat: bool) -> I_Val {
	return init_weighted_select(st, lis, cache, flat)
}

init_namer_matches :: proc(st: ^Init_State, name: string, depth: int) -> string {
	idx := init_namer_entry_index(st, name)
	if idx < 0 { return strings.clone("?format?") }
	code := ival_clone(st.namer_defs[idx].val)
	defer ival_destroy(&code)
	if code.kind != .List || len(code.list) == 0 { return strings.clone("?format?") }
	typ := ""
	if code.list[0].kind == .Sym { typ = code.list[0].text }
	switch typ {
	case "random", "junky":
		rest := make([dynamic]I_Val)
		for j := 1; j < len(code.list); j += 1 { append(&rest, ival_clone(code.list[j])) }
		if len(rest) > 0 {
			len_i := i32(len(rest))
			ix := init_rng_xrandom(st, len_i - 1) + 1
			msg := rest[ix - 1]
			msg_str := ""
			if s, sok := ival_as_text(msg); sok { msg_str = strings.clone(s) }
			// remove selected
			ordered_remove(&rest, int(ix - 1))
			ival_destroy(&msg)
			nv := ival_list()
			append(&nv.list, ival_sym(typ))
			for it in rest { append(&nv.list, ival_clone(it)) }
			init_namer_set(st, name, nv)
			for &it in rest { ival_destroy(&it) }
			delete(rest)
			return msg_str
		} else {
			def := init_globals_get_str(st, "default-namer")
			if len(def) > 0 {
				return init_namer_matches(st, def, depth)
			}
			return strings.clone("?no more names?")
		}
	case "in-order":
		rest := make([dynamic]I_Val)
		for j := 1; j < len(code.list); j += 1 { append(&rest, ival_clone(code.list[j])) }
		if len(rest) > 0 {
			msg := rest[0]
			msg_str := ""
			if s, sok := ival_as_text(msg); sok { msg_str = strings.clone(s) }
			ordered_remove(&rest, 0)
			ival_destroy(&msg)
			nv := ival_list()
			append(&nv.list, ival_sym(typ))
			for &it in rest {
				append(&nv.list, ival_clone(it))
				ival_destroy(&it)
			}
			delete(rest)
			init_namer_set(st, name, nv)
			return msg_str
		} else {
			delete(rest)
			def := init_globals_get_str(st, "default-namer")
			if len(def) > 0 {
				return init_namer_matches(st, def, depth)
			}
			return strings.clone("?no more names?")
		}
	case "grammar":
		return init_name_from_grammar(st, code)
	}
	return strings.clone("?method?")
}

init_gen_name :: proc(st: ^Init_State, nonterm: I_Val, rules: []I_Val, depth: int, out: ^strings.Builder) {
	if nonterm.kind == .Sym {
		for rule in rules {
			if rule.kind == .List && len(rule.list) >= 2 && init_types_equal(rule.list[0], nonterm) {
				init_gen_from_rule(st, rule.list[1], rules, depth, out)
				return
			}
		}
		if b, bound := init_env_get(st, nonterm.text); bound {
			if b.kind == .Namer {
				s := init_namer_matches(st, b.text, depth)
				strings.write_string(out, s)
				if len(s) > 0 { delete(s) }
				ival_destroy(&b)
				return
			}
			ival_destroy(&b)
		}
		strings.write_string(out, nonterm.text)
	} else if nonterm.kind == .Text {
		strings.write_string(out, nonterm.text)
	} else if s, ok := ival_as_text(nonterm); ok {
		strings.write_string(out, s)
	}
}

init_gen_from_rule :: proc(st: ^Init_State, rule: I_Val, rules: []I_Val, depth: int, out: ^strings.Builder) {
	if depth >= st.grammar_maxdepth { return }
	#partial switch rule.kind {
	case .Nil:
	case .Text:
		strings.write_string(out, rule.text)
	case .Sym:
		init_gen_name(st, rule, rules, depth, out)
	case .List:
		if len(rule.list) == 0 { return }
		if rule.list[0].kind == .Sym {
			head := rule.list[0].text
			switch head {
			case "or":
				opts := ival_list()
				for j := 1; j < len(rule.list); j += 1 { append(&opts.list, ival_clone(rule.list[j])) }
				cache: i64 = 0
				sub := init_choose_weighted(st, opts, &cache, true)
				init_gen_from_rule(st, sub, rules, depth + 1, out)
				ival_destroy(&sub)
				ival_destroy(&opts)
			case "capitalize":
				if len(rule.list) > 1 {
					old := len(strings.to_string(out^))
					init_gen_from_rule(st, rule.list[1], rules, depth + 1, out)
					s := strings.to_string(out^)
					if old < len(s) {
						sbytes := transmute([]byte)strings.to_string(out^)
						if sbytes[old] >= 'a' && sbytes[old] <= 'z' {
							// rebuild builder is hard; use mutation of builder buffer
							out.buf[old] = sbytes[old] - 32
						}
					}
				}
			case "reject":
				if len(rule.list) > 1 {
					for tries := 0; tries < 100; tries += 1 {
						old := len(strings.to_string(out^))
						init_gen_from_rule(st, rule.list[1], rules, depth + 1, out)
						s := strings.to_string(out^)
						found := false
						for j := 2; j < len(rule.list); j += 1 {
							rs, rok := ival_as_text(rule.list[j])
							if rok && len(rs) > 0 && strings.contains(s[old:], rs) {
								found = true
								break
							}
						}
						if !found { break }
						if tries >= 99 { break }
						// truncate builder to old
						resize(&out.buf, old)
					}
				}
			case:
				for sub in rule.list {
					init_gen_from_rule(st, sub, rules, depth + 1, out)
				}
			}
		} else if rule.list[0].kind == .Text {
			for sub in rule.list {
				init_gen_from_rule(st, sub, rules, depth + 1, out)
			}
		}
		// A list whose first element is neither symbol nor string is an
		// invalid grammar rule in the historical interpreter: warn and
		// emit nothing.
	}
}

init_name_from_grammar :: proc(st: ^Init_State, code: I_Val) -> string {
	if code.kind != .List || len(code.list) < 2 { return strings.clone("") }
	root := code.list[1]
	depth := 5
	if len(code.list) > 2 {
		if n, ok := ival_as_num(code.list[2]); ok { depth = int(n) }
	}
	if depth < 0 { depth = 0 }
	st.grammar_maxdepth = depth
	rules := code.list[3:]
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	init_gen_name(st, root, rules, 0, &b)
	s := strings.to_string(b)
	sb := transmute([]byte)s
	if len(sb) > 0 && sb[0] >= 'a' && sb[0] <= 'z' {
		sb[0] = sb[0] - 32
	}
	return strings.clone(s)
}

// ---- Sides ----

i_init_side_dynamic_arrays :: proc(st: ^Init_State, s: ^I_Side) {
	nu := len(st.units_def.rows)
	nm := len(st.materials.rows)
	na := len(st.advances.rows)
	sm := int(init_globals_get_int(st, "sides-max")) + 2
	if sm < 32 { sm = 32 }
	for len(s.advances) < na { append(&s.advances, 0) }
	for len(s.treasury) < nm { append(&s.treasury, 0) }
	for len(s.c_rates) < nm { append(&s.c_rates, 0) }
	for len(s.numunits) < nu { append(&s.numunits, 0) }
	for len(s.counts) < nu { append(&s.counts, 1) }
	for len(s.udoctrines) < nu { append(&s.udoctrines, 0) }
	for len(s.startwith) < nu { append(&s.startwith, 0) }
	for len(s.tech) < nu { append(&s.tech, 0) }
	for len(s.inittech) < nu { append(&s.inittech, 0) }
	for len(s.already_seen) < nu { append(&s.already_seen, -1) }
	for len(s.already_seen_indep) < nu { append(&s.already_seen_indep, -1) }
	for len(s.trusts) < sm { append(&s.trusts, 0) }
	for len(s.trades) < sm { append(&s.trades, 0) }
	for len(s.gaincounts) < nu * 4 { append(&s.gaincounts, 0) }
	for len(s.losscounts) < nu * 7 { append(&s.losscounts, 0) }
	for len(s.could_act_with) < nu { append(&s.could_act_with, i32(257) if s.id != 0 else 0) }
	for len(s.could_construct) < nu { append(&s.could_construct, 257) }
	for len(s.could_develop) < nu { append(&s.could_develop, 257) }
	for len(s.could_research) < na { append(&s.could_research, 257) }
	for len(s.canbuild) < nu { append(&s.canbuild, 0) }
	for len(s.cancarry) < nu { append(&s.cancarry, 0) }
	for len(s.candevelop) < nu { append(&s.candevelop, 0) }
	for len(s.canresearch) < na { append(&s.canresearch, 0) }
	for len(s.research_precluded) < na { append(&s.research_precluded, 0) }
}

i_init_side_treasury_and_rates :: proc(st: ^Init_State, s: ^I_Side) {
	nm := len(st.materials.rows)
	i_init_side_dynamic_arrays(st, s)
	for m := 0; m < nm; m += 1 {
		has_t := i_m_prop_int(st, m, "treasury") != 0
		if s.id == 0 { has_t = has_t && init_globals_get_int(st, "indepside-has-treasury") != 0 }
		if has_t { s.treasury[m] = i_m_prop_int(st, m, "initial-treasury") }
	}
	// c_rates: first material with any positive conversion, defaults from
	// conversion-default table.
	first_m := -1
	for m1 := 0; m1 < nm && first_m < 0; m1 += 1 {
		for m2 := 0; m2 < nm; m2 += 1 {
			if itable_get(st, "conversion", m1, m2) > 0 { first_m = m1; break }
		}
	}
	if first_m >= 0 {
		for m2 := 0; m2 < nm; m2 += 1 {
			s.c_rates[m2] = itable_get(st, "conversion-default", first_m, m2)
		}
	}
}

init_side_create :: proc(st: ^Init_State) -> int {
	if !st.indep_created {
		st.indep_created = true
		// The initial blank side 0 already exists (mirrors HSide::blank(0)).
		owned_replace_string(&st.sides[0].name, "Independents")
		owned_replace_string(&st.sides[0].noun, "Independent")
		owned_replace_string(&st.sides[0].pluralnoun, "Independents")
		owned_replace_string(&st.sides[0].adjective, "independent")
		owned_replace_string(&st.sides[0].emblemname, "none")
		owned_replace_string(&st.sides[0].colorscheme, "black,black,white")
		st.sides[0].ingame = true
		st.sides[0].active = true
		st.sides[0].id = 0
		st.sides[0].player_id = -1
		st.sides[0].self_unit_id = 0
		st.sides[0].self_unit = -1
		st.sides[0].controlled_by_id = -1
		st.sides[0].default_doctrine = 0
		st.sides[0].autofinish = true
		if len(st.advances.rows) > 0 {
			st.sides[0].current_advance = -3
			st.sides[0].advance_goal = -1
		} else {
			st.sides[0].current_advance = 0
			st.sides[0].advance_goal = 0
		}
		st.sides[0].priority = -1
		for i := 0; i < len(st.units_def.rows); i += 1 {
			append(&st.sides[0].unitnamers, strings.clone(""))
		}
		i_init_side_treasury_and_rates(st, &st.sides[0])
		st.nextsideid = 1
		return 0
	}
	id := st.nextsideid
	st.nextsideid += 1
	default_colors := [?]string{
		"lemon-chiffon", "blue", "red", "yellow", "green", "dark-orange",
		"deep-pink", "cyan", "purple", "tomato", "violet", "dodger-blue",
		"light-sea-green", "rosy-brown", "slate-blue", "firebrick",
	}
	s := I_Side{
		id = id,
		name = strings.clone(""),
		longname = strings.clone(""),
		shortname = strings.clone(""),
		noun = strings.clone(""),
		pluralnoun = strings.clone(""),
		adjective = strings.clone(""),
		emblemname = strings.clone(default_colors[int(id) % len(default_colors)]),
		colorscheme = strings.clone(""),
		sideclass = strings.clone(""),
		ingame = true,
		active = true,
		player_id = -1,
		self_unit_id = 0,
		self_unit = -1,
		controlled_by = -1,
		controlled_by_id = -1,
		instructions = ival_nil(),
		startx = -1, starty = -1,
		priority = -1,
		willingtodraw = false,
		autofinish = true,
		finished_by_user = false,
		default_doctrine = 0,
		current_advance = -3 if len(st.advances.rows) > 0 else 0,
		advance_goal = -1 if len(st.advances.rows) > 0 else 0,
		names = make([dynamic]string),
		unitnamers = make([dynamic]string),
		possible_units = ival_nil(),
		feature_namers = ival_nil(),
		uavail = make([dynamic]bool), numunits = make([dynamic]i32),
		counts = make([dynamic]i32), finalradius = -1,
		advances = make([dynamic]i32),
		treasury = make([dynamic]i64),
		c_rates = make([dynamic]i32),
		gaincounts = make([dynamic]i32),
		losscounts = make([dynamic]i32),
		scores = make([dynamic]i64),
		could_act_with = make([dynamic]i32),
		could_construct = make([dynamic]i32),
		could_develop = make([dynamic]i32),
		could_research = make([dynamic]i32),
		udoctrines = make([dynamic]i32),
		startwith = make([dynamic]i32),
		tech = make([dynamic]i32),
		inittech = make([dynamic]i32),
		already_seen = make([dynamic]i32),
		already_seen_indep = make([dynamic]i32),
		trusts = make([dynamic]i32),
		trades = make([dynamic]i32),
		raw_scores = make([dynamic]i64),
		orders = make([dynamic]I_Standing_Order),
	}
	for i := 0; i < len(st.units_def.rows); i += 1 {
		append(&s.unitnamers, strings.clone(""))
	}
	append(&st.sides, s)
	i_init_side_treasury_and_rates(st, &st.sides[len(st.sides)-1])
	append(&st.side_lists, make([dynamic]i32))
	return len(st.sides) - 1
}

init_side_index_by_id :: proc(st: ^Init_State, id: i32) -> int {
	for s, i in st.sides {
		if s.id == id { return i }
	}
	return -1
}

init_side_ensure_lists_for_types :: proc(st: ^Init_State) {
	for &s in st.sides {
		i_init_side_dynamic_arrays(st, &s)
	}
}

init_side_name_in_use :: proc(st: ^Init_State, side: int, name: string) -> bool {
	if len(name) == 0 { return false }
	for s, i in st.sides {
		if i == side { continue }
		if s.name == name || s.noun == name || s.pluralnoun == name ||
			s.adjective == name || s.colorscheme == name {
			return true
		}
	}
	return false
}

init_resolve_side_value :: proc(st: ^Init_State, val: I_Val) -> I_Val {
	if val.kind == .Sym { return init_eval_val(st, val) }
	return ival_clone(val)
}

init_side_utype_list :: proc(st: ^Init_State, arr: ^[dynamic]i32, lis: []I_Val) {
	u := 0
	nu := len(st.units_def.rows)
	if len(arr^) < nu {
		old := len(arr^)
		for len(arr^) < nu { append(&arr^, 0) }
		_ = old
	}
	for item in lis {
		if item.kind == .Int || item.kind == .Fixed {
			if n, ok := ival_as_num(item); ok {
				if u < len(arr^) { arr^[u] = i32(n); u += 1 }
			}
		} else if item.kind == .List && len(item.list) >= 2 {
			types := init_eval_val(st, item.list[0])
			values := init_eval_val(st, item.list[1])
			if types.kind == .Type && types.type_kind == .Unit {
				id := int(types.type_id)
				if id < len(arr^) {
					if n, ok := ival_as_num(values); ok { arr^[id] = i32(n) }
					u = id + 1
				}
			} else if types.kind == .List {
				if values.kind == .List && len(types.list) == len(values.list) {
					for j := 0; j < len(types.list); j += 1 {
						t := types.list[j]
						if t.kind == .Type && t.type_kind == .Unit {
							id := int(t.type_id)
							if id < len(arr^) {
								if n, ok := ival_as_num(values.list[j]); ok { arr^[id] = i32(n) }
								u = id + 1
							}
						}
					}
				} else {
					vn: i64 = 0
					if n, ok := ival_as_num(values); ok { vn = n }
					for t in types.list {
						if t.kind == .Type && t.type_kind == .Unit {
							id := int(t.type_id)
							if id < len(arr^) {
								arr^[id] = i32(vn)
								u = id + 1
							}
						}
					}
				}
			}
			ival_destroy(&types)
			ival_destroy(&values)
		}
	}
}

init_side_parse_unit_namers :: proc(st: ^Init_State, si: int, pi: []I_Val) {
	nu := len(st.units_def.rows)
	for len(st.sides[si].unitnamers) < nu { append(&st.sides[si].unitnamers, strings.clone("")) }
	u2 := 0
	for element in pi {
		if element.kind == .List && len(element.list) >= 2 {
			types_ev := init_eval_val(st, element.list[0])
			namer := ""
			if s, ok := ival_as_text(element.list[1]); ok { namer = strings.clone(s) }
			if types_ev.kind == .Type && types_ev.type_kind == .Unit {
				id := int(types_ev.type_id)
				if id < nu {
					if len(st.sides[si].unitnamers[id]) > 0 { delete(st.sides[si].unitnamers[id]) }
					st.sides[si].unitnamers[id] = namer
					namer = ""
				}
			} else if types_ev.kind == .List {
				for t in types_ev.list {
					tv: I_Val
					if t.kind == .Type { tv = ival_clone(t) } else { tv = init_eval_val(st, t) }
					if tv.kind == .Type && tv.type_kind == .Unit {
						id := int(tv.type_id)
						if id < nu {
							if len(st.sides[si].unitnamers[id]) > 0 { delete(st.sides[si].unitnamers[id]) }
							st.sides[si].unitnamers[id] = strings.clone(namer)
						}
					}
					ival_destroy(&tv)
				}
			}
			if len(namer) > 0 { delete(namer) }
			ival_destroy(&types_ev)
		} else if s, ok := ival_as_text(element); ok {
			if u2 < nu {
				if len(st.sides[si].unitnamers[u2]) > 0 { delete(st.sides[si].unitnamers[u2]) }
				st.sides[si].unitnamers[u2] = strings.clone(s)
			}
			u2 += 1
		}
	}
}

i_find_doctrine_by_id :: proc(st: ^Init_State, id: i32) -> int {
	for d, i in st.doctrines {
		if d.id == id { return i }
	}
	return -1
}

i_find_doctrine_by_name :: proc(st: ^Init_State, name: string) -> int {
	for d, i in st.doctrines {
		if len(d.name) > 0 && d.name == name { return i }
	}
	return -1
}

i_new_doctrine :: proc(st: ^Init_State, id: i32, name: string) -> int {
	d_id := id
	if d_id <= 0 {
		d_id = st.next_doctrine_id
		st.next_doctrine_id += 1
	} else if d_id + 1 > st.next_doctrine_id {
		st.next_doctrine_id = d_id + 1
	}
	nu := len(st.units_def.rows)
	d := I_Doctrine{
		id = d_id,
		name = strings.clone(name),
		resupply_percent = 50,
		rearm_percent = 20,
		repair_percent = 35,
		resupply_complete = 100,
		rearm_complete = 100,
		repair_complete = 100,
		min_turns_food = 5,
		min_distance_fuel = 20,
		locked = 0,
		construction_run = make([dynamic]i32),
	}
	for _i := 0; _i < nu; _i += 1 { append(&d.construction_run, 0) }
	append(&st.doctrines, d)
	return len(st.doctrines) - 1
}

i_doctrine_ref_index :: proc(st: ^Init_State, items: []I_Val) -> int {
	if len(items) == 0 { return -1 }
	v := items[0]
	if v.kind == .Sym {
		if ev, ok := init_env_get(st, v.text); ok {
			if n, nok := ival_as_num(ev); nok && ev.kind == .Int {
				ival_destroy(&ev)
				idx := i_find_doctrine_by_id(st, i32(n))
				if idx < 0 { idx = i_new_doctrine(st, i32(n), v.text) }
				return idx
			}
			ival_destroy(&ev)
		}
		idx := i_find_doctrine_by_name(st, v.text)
		if idx < 0 { idx = i_new_doctrine(st, 0, v.text) }
		return idx
	}
	if v.kind == .Text {
		idx := i_find_doctrine_by_name(st, v.text)
		if idx < 0 { idx = i_new_doctrine(st, 0, v.text) }
		return idx
	}
	if n, ok := ival_as_num(v); ok {
		idx := i_find_doctrine_by_id(st, i32(n))
		if idx < 0 { idx = i_new_doctrine(st, i32(n), "") }
		return idx
	}
	return -1
}

i_interp_doctrine :: proc(st: ^Init_State, items: []I_Val) {
	idx := -1
	pos := 1
	if len(items) >= 2 {
		ident := items[pos]
		if !(ident.kind == .List) {
			pos = 2
			if ident.kind == .Sym {
				idx = i_find_doctrine_by_name(st, ident.text)
				if idx < 0 { idx = i_new_doctrine(st, 0, ident.text) }
				init_env_bind(st, ident.text, I_Val{kind = .Text, text = strings.clone(ident.text)})
			} else if ident.kind == .Text {
				idx = i_find_doctrine_by_name(st, ident.text)
				if idx < 0 { idx = i_new_doctrine(st, 0, ident.text) }
			} else if n, ok := ival_as_num(ident); ok {
				idx = i_find_doctrine_by_id(st, i32(n))
				if idx < 0 { idx = i_new_doctrine(st, i32(n), "") }
			}
		} else {
			idx = i_new_doctrine(st, 0, "")
		}
	} else {
		idx = i_new_doctrine(st, 0, "")
	}
	if idx < 0 { return }
	d := &st.doctrines[idx]
	last_num: i64 = 0
	for pi := pos; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		key := p.list[0].text
		// Historical fill_in_doctrine keeps numval from the previous numeric
		// property when the current property value is non-numeric.
		if len(p.list) > 1 && (p.list[1].kind == .Int || p.list[1].kind == .Fixed) {
			if n, ok := ival_as_num(p.list[1]); ok { last_num = n }
		}
		switch key {
		case "resupply-percent":
			d.resupply_percent = i32(last_num)
		case "rearm-percent":
			d.rearm_percent = i32(last_num)
		case "repair-percent":
			d.repair_percent = i32(last_num)
		case "locked":
			d.locked = i32(last_num)
		case "construction-run":
			i_side_parse_type_values(st, &d.construction_run, p.list[1:], .Unit)
		}
	}
}

i_side_parse_type_values :: proc(st: ^Init_State, arr: ^[dynamic]i32, lis: []I_Val, kind: gdl.Type_Kind) {
	nu := init_type_count(st, kind)
	for len(arr^) < nu { append(&arr^, 0) }
	u := 0
	for item in lis {
		if item.kind == .Int || item.kind == .Fixed {
			if n, ok := ival_as_num(item); ok {
				if u < nu { arr^[u] = i32(n) }
				u += 1
			}
		} else if item.kind == .List && len(item.list) >= 2 {
			types := init_eval_val(st, item.list[0])
			values := init_eval_val(st, item.list[1])
			if types.kind == .Type && types.type_kind == kind {
				id := int(types.type_id)
				if id < nu { if n, ok := ival_as_num(values); ok { arr^[id] = i32(n) } }
				u = id + 1
			} else if types.kind == .List {
				if values.kind == .List && len(types.list) == len(values.list) {
					for j := 0; j < len(types.list); j += 1 {
						t := types.list[j]
						if t.kind == .Type && t.type_kind == kind {
							id := int(t.type_id)
							if id < nu {
								if n, ok := ival_as_num(values.list[j]); ok { arr^[id] = i32(n) }
							}
							u = id + 1
						}
					}
				} else {
					vn: i64 = 0
					if n, ok := ival_as_num(values); ok { vn = n }
					for t in types.list {
						if t.kind == .Type && t.type_kind == kind {
							id := int(t.type_id)
							if id < nu { arr^[id] = i32(vn) }
							u = id + 1
						}
					}
				}
			}
			ival_destroy(&types)
			ival_destroy(&values)
		}
	}
}

i_side_parse_treasury_values :: proc(st: ^Init_State, arr: ^[dynamic]i64, lis: []I_Val) {
	nm := len(st.materials.rows)
	for len(arr^) < nm { append(&arr^, 0) }
	m := 0
	for item in lis {
		if item.kind == .Int || item.kind == .Fixed {
			if n, ok := ival_as_num(item); ok {
				if m < nm { arr^[m] = n }
				m += 1
			}
		} else if item.kind == .List && len(item.list) >= 2 {
			types := init_eval_val(st, item.list[0])
			values := init_eval_val(st, item.list[1])
			if types.kind == .Type && types.type_kind == .Material {
				id := int(types.type_id)
				if id < nm { if n, ok := ival_as_num(values); ok { arr^[id] = n } }
				m = id + 1
			} else if types.kind == .List {
				if values.kind == .List && len(types.list) == len(values.list) {
					for j := 0; j < len(types.list); j += 1 {
						t := types.list[j]
						if t.kind == .Type && t.type_kind == .Material {
							id := int(t.type_id)
							if id < nm {
								if n, ok := ival_as_num(values.list[j]); ok { arr^[id] = n }
							}
							m = id + 1
						}
					}
				} else {
					vn: i64 = 0
					if n, ok := ival_as_num(values); ok { vn = n }
					for t in types.list {
						if t.kind == .Type && t.type_kind == .Material {
							id := int(t.type_id)
							if id < nm { arr^[id] = vn }
							m = id + 1
						}
					}
				}
			}
			ival_destroy(&types)
			ival_destroy(&values)
		}
	}
}

i_side_parse_side_value_list :: proc(st: ^Init_State, arr: ^[dynamic]i32, lis: []I_Val) {
	sm := int(init_globals_get_int(st, "sides-max"))
	for len(arr^) < sm + 2 { append(&arr^, 0) }
	s := 0
	for item in lis {
		if item.kind == .Int || item.kind == .Fixed {
			if n, ok := ival_as_num(item); ok {
				if s <= sm { arr^[s] = i32(n) }
				s += 1
			}
		} else if item.kind == .Sym {
			ev := init_eval_val(st, item)
			if n, ok := ival_as_num(ev); ok {
				s2 := int(n)
				if s2 >= 1 && s2 <= sm { arr^[s2] = 1 }
			}
			ival_destroy(&ev)
		} else if item.kind == .List && len(item.list) >= 2 {
			ss := item.list[0]
			var2 := item.list[1]
			s2 := -1
			if ss.kind == .Int || ss.kind == .Fixed {
				if n, ok := ival_as_num(ss); ok { s2 = int(n) }
			} else if ss.kind == .Sym {
				ev := init_eval_val(st, ss)
				if n, ok := ival_as_num(ev); ok { s2 = int(n) }
				ival_destroy(&ev)
			}
			if s2 >= 1 && s2 <= sm {
				ev2 := init_eval_val(st, var2)
				if n, ok := ival_as_num(ev2); ok { arr^[s2] = i32(n) }
				ival_destroy(&ev2)
			}
		}
	}
}

init_side_fill :: proc(st: ^Init_State, si: int, props: I_Val) {
	if props.kind != .List { return }
	for p in props.list {
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		raw := p.list[1] if len(p.list) > 1 else ival_nil()
		val := init_resolve_side_value(st, raw)
		numval: i64 = 0
		has_num := false
		if numval_v, ok := ival_as_num(val); ok { numval = numval_v; has_num = true }
		strval, has_str := ival_as_text(val)
		switch prop {
		case "name":
			if has_str {
				if len(st.sides[si].name) > 0 { delete(st.sides[si].name) }
				st.sides[si].name = strings.clone(strval)
			}
		case "long-name":
			if has_str {
				if len(st.sides[si].longname) > 0 { delete(st.sides[si].longname) }
				st.sides[si].longname = strings.clone(strval)
			}
		case "short-name":
			if has_str {
				if len(st.sides[si].shortname) > 0 { delete(st.sides[si].shortname) }
				st.sides[si].shortname = strings.clone(strval)
			}
		case "noun":
			if has_str {
				if len(st.sides[si].noun) > 0 { delete(st.sides[si].noun) }
				st.sides[si].noun = strings.clone(strval)
			}
		case "plural-noun":
			if has_str {
				if len(st.sides[si].pluralnoun) > 0 { delete(st.sides[si].pluralnoun) }
				st.sides[si].pluralnoun = strings.clone(strval)
			}
		case "adjective":
			if has_str {
				if len(st.sides[si].adjective) > 0 { delete(st.sides[si].adjective) }
				st.sides[si].adjective = strings.clone(strval)
			}
		case "emblem-name":
			if has_str {
				if len(st.sides[si].emblemname) > 0 { delete(st.sides[si].emblemname) }
				st.sides[si].emblemname = strings.clone(strval)
			}
		case "color":
			if has_str {
				if len(st.sides[si].colorscheme) > 0 { delete(st.sides[si].colorscheme) }
				st.sides[si].colorscheme = strings.clone(strval)
			}
		case "class":
			if has_str {
				if len(st.sides[si].sideclass) > 0 { delete(st.sides[si].sideclass) }
				st.sides[si].sideclass = strings.clone(strval)
			}
		case "names-locked":
			st.sides[si].names_locked = has_num && numval != 0
		case "units":
			ival_destroy(&st.sides[si].possible_units)
			st.sides[si].possible_units = ival_clone(raw)
		case "unit-namers":
			init_side_parse_unit_namers(st, si, p.list[1:])
		case "self-unit":
			st.sides[si].self_unit_id = i32(numval)
		case "active":
			st.sides[si].ingame = has_num && numval != 0
			st.sides[si].active = st.sides[si].ingame
		case "advantage":
			st.sides[si].advantage = i32(numval)
		case "advantage-min":
			st.sides[si].minadvantage = i32(numval)
		case "advantage-max":
			st.sides[si].maxadvantage = i32(numval)
		case "player":
			pid := i32(-1)
			if has_num { pid = i32(numval) }
			st.sides[si].player_id = pid
			st.sides[si].has_player = pid >= 0
		case "controlled-by":
			st.sides[si].controlled_by_id = i32(numval) if has_num else -1
		case "finished-turn":
			st.sides[si].finished_turn = has_num && numval != 0
		case "willing-to-draw":
			st.sides[si].willingtodraw = has_num && numval != 0
		case "priority":
			st.sides[si].priority = i32(numval)
		case "status":
			st.sides[si].status = i32(numval)
		case "ever-active":
			st.sides[si].everingame = has_num && numval != 0
		case "turn-time-used":
			st.sides[si].turntimeused = i32(numval)
		case "total-time-used":
			st.sides[si].totaltimeused = i32(numval)
		case "timeouts":
			st.sides[si].timeouts = i32(numval)
		case "timeouts-used":
			st.sides[si].timeoutsused = i32(numval)
		case "autofinish":
			st.sides[si].autofinish = has_num && numval != 0
		case "ai-may-resign":
			st.sides[si].ai_may_resign = has_num && numval != 0
		case "doctrines-locked":
			st.sides[si].doctrines_locked = has_num && numval != 0
		case "current-advance":
			if has_num { st.sides[si].current_advance = i32(numval) }
		case "advance-goal":
			if has_num { st.sides[si].advance_goal = i32(numval) }
		case "default-doctrine":
			didx := i_doctrine_ref_index(st, p.list[1:])
			if didx >= 0 { st.sides[si].default_doctrine = st.doctrines[didx].id }
		case "doctrines":
			nu := len(st.units_def.rows)
			for len(st.sides[si].udoctrines) < nu { append(&st.sides[si].udoctrines, 0) }
			for item in p.list[1:] {
				if item.kind != .List || len(item.list) < 2 { continue }
				didx := i_doctrine_ref_index(st, item.list[1:])
				if didx < 0 { continue }
				did := st.doctrines[didx].id
				types := init_eval_val(st, item.list[0])
				if types.kind == .Type && types.type_kind == .Unit {
					id := int(types.type_id)
					if id < nu { st.sides[si].udoctrines[id] = did }
				} else if types.kind == .List {
					for t in types.list {
						if t.kind == .Type && t.type_kind == .Unit {
							id := int(t.type_id)
							if id < nu { st.sides[si].udoctrines[id] = did }
						}
					}
				}
				ival_destroy(&types)
			}
		case "next-numbers":
			i_side_parse_type_values(st, &st.sides[si].counts, p.list[1:], .Unit)
		case "start-with":
			i_side_parse_type_values(st, &st.sides[si].startwith, p.list[1:], .Unit)
		case "tech":
			i_side_parse_type_values(st, &st.sides[si].tech, p.list[1:], .Unit)
		case "init-tech":
			i_side_parse_type_values(st, &st.sides[si].inittech, p.list[1:], .Unit)
		case "already-seen":
			nu := len(st.units_def.rows)
			if len(st.sides[si].already_seen) == 0 {
				for _i := 0; _i < nu; _i += 1 { append(&st.sides[si].already_seen, -1) }
			}
			i_side_parse_type_values(st, &st.sides[si].already_seen, p.list[1:], .Unit)
		case "already-seen-independent":
			nu := len(st.units_def.rows)
			if len(st.sides[si].already_seen_indep) == 0 {
				for _i := 0; _i < nu; _i += 1 { append(&st.sides[si].already_seen_indep, -1) }
			}
			i_side_parse_type_values(st, &st.sides[si].already_seen_indep, p.list[1:], .Unit)
		case "could-act-with":
			i_side_parse_type_values(st, &st.sides[si].could_act_with, p.list[1:], .Unit)
		case "could-construct":
			i_side_parse_type_values(st, &st.sides[si].could_construct, p.list[1:], .Unit)
		case "could-develop":
			i_side_parse_type_values(st, &st.sides[si].could_develop, p.list[1:], .Unit)
		case "could-research":
			i_side_parse_type_values(st, &st.sides[si].could_research, p.list[1:], .Advance)
		case "advances-done":
			i_side_parse_type_values(st, &st.sides[si].advances, p.list[1:], .Advance)
		case "treasury":
			i_side_parse_treasury_values(st, &st.sides[si].treasury, p.list[1:])
		case "trusts":
			i_side_parse_side_value_list(st, &st.sides[si].trusts, p.list[1:])
		case "trades":
			i_side_parse_side_value_list(st, &st.sides[si].trades, p.list[1:])
		case "scores":
			clear(&st.sides[si].raw_scores)
			for it in p.list[1:] {
				if n, ok := ival_as_num(it); ok { append(&st.sides[si].raw_scores, n) }
			}
		case "gain-counts":
			nu := len(st.units_def.rows)
			if len(st.sides[si].gaincounts) < nu * 4 {
				for len(st.sides[si].gaincounts) < nu * 4 { append(&st.sides[si].gaincounts, 0) }
			}
			gi := 0
			for it in p.list[1:] {
				if n, ok := ival_as_num(it); ok {
					if gi < len(st.sides[si].gaincounts) { st.sides[si].gaincounts[gi] = i32(n) }
					gi += 1
				}
			}
		case "loss-counts":
			nu := len(st.units_def.rows)
			if len(st.sides[si].losscounts) < nu * 7 {
				for len(st.sides[si].losscounts) < nu * 7 { append(&st.sides[si].losscounts, 0) }
			}
			li := 0
			for it in p.list[1:] {
				if n, ok := ival_as_num(it); ok {
					if li < len(st.sides[si].losscounts) { st.sides[si].losscounts[li] = i32(n) }
					li += 1
				}
			}
		case "feature-namers":
			old := ival_clone(st.sides[si].feature_namers)
			nv := ival_list()
			for j := 1; j < len(p.list); j += 1 { append(&nv.list, ival_clone(p.list[j])) }
			if old.kind == .List {
				for it in old.list { append(&nv.list, ival_clone(it)) }
			}
			ival_destroy(&old)
			ival_destroy(&st.sides[si].feature_namers)
			st.sides[si].feature_namers = nv
		case "terrain-view":
			i_side_read_terrain_view(st, si, p.list[1:])
		case "instructions":
			// C stores propval = cdr of (instructions ...), i.e. second item.
			ival_destroy(&st.sides[si].instructions)
			if len(p.list) > 1 {
				if len(p.list) == 2 && p.list[1].kind == .List {
					// copy list of strings
					mv := ival_list()
					for it in p.list[1].list { append(&mv.list, ival_clone(it)) }
					st.sides[si].instructions = mv
				} else {
					st.sides[si].instructions = ival_clone(p.list[1])
				}
			} else {
				st.sides[si].instructions = ival_nil()
			}
		case "standing-order":
			if order, ok := m9_parse_standing_order(st, p.list[1:]); ok {
				append(&st.sides[si].orders, order)
			}
		case "action-priorities", "aux-terrain-view",
			"material-view", "attack-stats", "hit-stats", "ai-data", "ui-data",
			"terminal-status":
			// Retained elsewhere in full state.
		}
		ival_destroy(&val)
	}
	noun := st.sides[si].noun
	if len(noun) > 0 && len(st.sides[si].pluralnoun) == 0 {
		if len(st.sides[si].pluralnoun) > 0 { delete(st.sides[si].pluralnoun) }
		st.sides[si].pluralnoun = plural_form(noun)
	}
}

init_side_name_desig :: proc(st: ^Init_State, si: int) -> string {
	s := &st.sides[si]
	if len(s.name) > 0 { return s.name }
	if len(s.adjective) > 0 { return s.adjective }
	if len(s.pluralnoun) > 0 { return s.pluralnoun }
	if len(s.noun) > 0 { return s.noun }
	return ""
}

init_make_up_side_name :: proc(st: ^Init_State, si: int) {
	sidelib := init_globals_get_lisp(st, "side-library")
	defer ival_destroy(&sidelib)
	filler := ival_nil()
	found := false
	numsides := i32(0)
	for s in st.sides { if s.id > 0 { numsides += 1 } }
	if sidelib.kind != .Nil && st.sides[si].id != 0 {
		tries := 0
		for tries < 100 * int(numsides) {
			tries += 1
			cache := st.total_side_weights
			subobj := init_choose_weighted(st, sidelib, &cache, false)
			st.total_side_weights = cache
			if subobj.kind == .Nil {
				ival_destroy(&subobj)
				break
			}
			uniq := true
			if subobj.kind == .List {
				for prop in subobj.list {
					if prop.kind == .List && len(prop.list) >= 2 {
						if vs, ok := ival_as_text(prop.list[1]); ok {
							found = true
							if init_side_name_in_use(st, si, vs) {
								uniq = false
								found = false
								break
							}
						}
					}
				}
			}
			if uniq {
				filler = subobj
				break
			}
			ival_destroy(&subobj)
		}
	}
	if !found && st.sides[si].id != 0 {
		method := init_globals_get_str(st, "side-namer")
		// Lazily load ng-sides for the default grammar namer.
		if init_namer_entry_index(st, method) < 0 {
			init_load_extra_module_from_root(st, "ng-sides")
		}
		if init_namer_entry_index(st, method) >= 0 {
			tries := 0
			for tries < 100 * int(numsides) {
				tries += 1
				sidename := init_namer_matches(st, method, 0)
				if !init_side_name_in_use(st, si, sidename) {
					noun := fmt.aprintf("%sian", sidename)
					props := ival_list()
					p1 := ival_list()
					append(&p1.list, ival_sym("name"))
					append(&p1.list, ival_text(sidename))
					append(&props.list, p1)
					p2 := ival_list()
					append(&p2.list, ival_sym("noun"))
					append(&p2.list, ival_text(noun))
					append(&props.list, p2)
					ival_destroy(&filler)
					filler = props
					delete(noun)
					delete(sidename)
					break
				}
				delete(sidename)
			}
		} else {
			ch := u8('A' + u8(max(st.sides[si].id - 1, 0)))
			sidename := string([]u8{ch})
			noun := fmt.aprintf("%sian", sidename)
			props := ival_list()
			p1 := ival_list(); append(&p1.list, ival_sym("name")); append(&p1.list, ival_text(sidename)); append(&props.list, p1)
			p2 := ival_list(); append(&p2.list, ival_sym("noun")); append(&p2.list, ival_text(noun)); append(&props.list, p2)
			ival_destroy(&filler)
			filler = props
			delete(noun)
		}
	}
	if filler.kind != .Nil {
		init_side_fill(st, si, filler)
	}
	ival_destroy(&filler)
	colorlib := init_globals_get_lisp(st, "side-color-library")
	defer ival_destroy(&colorlib)
	if colorlib.kind != .Nil &&
		(len(st.sides[si].colorscheme) == 0 || st.sides[si].colorscheme == "black,black,white") {
		tries := 0
		for tries < 100 * int(numsides) {
			tries += 1
			cache := st.total_color_weights
			col := init_choose_weighted(st, colorlib, &cache, false)
			st.total_color_weights = cache
			if col.kind == .Nil { ival_destroy(&col); break }
			v := col
			if col.kind == .List && len(col.list) > 0 { v = col.list[0] }
			if cs, ok := ival_as_text(v); ok {
				if !init_side_name_in_use(st, si, cs) {
					if len(st.sides[si].colorscheme) > 0 { delete(st.sides[si].colorscheme) }
					st.sides[si].colorscheme = strings.clone(cs)
					ival_destroy(&col)
					break
				}
			}
			ival_destroy(&col)
		}
	}
}

init_side_advantage :: proc(st: ^Init_State, si: int) {
	s := &st.sides[si]
	if s.advantage == 0 { s.advantage = i32(init_globals_get_int(st, "advantage-default")) }
	if s.minadvantage == 0 { s.minadvantage = i32(init_globals_get_int(st, "advantage-min")) }
	if s.maxadvantage == 0 { s.maxadvantage = i32(init_globals_get_int(st, "advantage-max")) }
	if s.maxadvantage == 0 {
		synth := init_globals_get_lisp(st, "synthesis-methods")
		defer ival_destroy(&synth)
		found := false
		has_start := false
		if synth.kind == .List {
			for m in synth.list {
				if m.kind == .Sym && m.text == "make-countries" { found = true; break }
			}
		}
		if found {
			for u := 0; u < len(st.units_def.rows); u += 1 {
				if itypes_get_int(&st.units_def, i32(u), "start-with") > 0 { has_start = true; break }
			}
		}
		if found && has_start { s.maxadvantage = 10 }
	}
	if s.minadvantage == 0 { s.minadvantage = 1 }
	if s.maxadvantage == 0 { s.maxadvantage = s.minadvantage }
}

init_interp_side_indep :: proc(st: ^Init_State, items: []I_Val) {
	if !st.indep_created {
		init_side_create(st)
	}
	props := ival_list()
	for j := 1; j < len(items); j += 1 { append(&props.list, ival_clone(items[j])) }
	defer ival_destroy(&props)
	defaults := ival_clone(st.side_defaults)
	init_side_fill(st, 0, defaults)
	ival_destroy(&defaults)
	init_side_fill(st, 0, props)
	init_side_ensure_lists_for_types(st)
}

i_side_read_terrain_view :: proc(st: ^Init_State, si: int, contents: []I_Val) {
	if si < 0 || si >= len(st.sides) { return }
	if init_globals_get_int(st, "see-all") != 0 { return }
	// read_view_layer calls init_view(side) before reading.
	st.sides[si].view_initialized = true
	_ = i_init_view(st, si)
	n := i_cell_count(st)
	if len(st.sides[si].terrain_view_vals) != n {
		delete(st.sides[si].terrain_view_vals)
		st.sides[si].terrain_view_vals = make([dynamic]i16, n)
	}
	i_read_rle(st, contents, 4, 0, si)
}

init_interp_side :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 {
		// no identifier: create side
		if !st.indep_created { _ = init_side_create(st) }
		si := init_side_create(st)
		defaults := ival_clone(st.side_defaults)
		init_side_fill(st, si, defaults)
		ival_destroy(&defaults)
		return
	}
	props_start := 1
	first := items[1]
	id: i32 = -1
	has_id := false
	sym := ""
	has_sym := false
	existing_si := -1
	if first.kind != .List {
		props_start = 2
		if n, ok := ival_as_num(first); ok {
			id = i32(n); has_id = true
		} else if first.kind == .Text {
			if s, ok := ival_as_text(first); ok {
				for ss, i in st.sides {
					if ss.name == s || ss.noun == s || ss.pluralnoun == s || ss.adjective == s {
						existing_si = i; break
					}
				}
			}
		} else if first.kind == .Sym {
			if v, vok := init_env_get(st, first.text); vok {
				if n, nok := ival_as_num(v); nok {
					id = i32(n); has_id = true
				} else {
					sym = first.text; has_sym = true
				}
				ival_destroy(&v)
			} else {
				sym = first.text; has_sym = true
			}
		}
	}
	// Additionally get the side symbol, if we haven't already.
	if props_start < len(items) && items[props_start].kind == .Sym && !has_sym {
		sym = items[props_start].text
		has_sym = true
		props_start += 1
	}
	si := -1
	if existing_si >= 0 {
		si = existing_si
	} else if has_id {
		si = init_side_index_by_id(st, id)
		if si == 0 && !st.indep_created {
			_ = init_side_create(st)
			si = 0
		} else if si < 0 && id == 0 {
			_ = init_side_create(st)
			si = 0
		}
	}
	if si < 0 {
		if !st.indep_created { _ = init_side_create(st) }
		// If a symbolic id is actually bound to an existing numeric side,
		// reuse that side (modification form).
		if has_sym && !has_id {
			if v, vok := init_env_get(st, sym); vok {
				if n, nok := ival_as_num(v); nok {
					found := init_side_index_by_id(st, i32(n))
					if found >= 0 { si = found }
				}
				ival_destroy(&v)
			}
		}
		if si < 0 {
			si = init_side_create(st)
			if has_id { st.sides[si].id = id }
		}
	}
	if has_sym {
		if len(sym) > 0 {
			init_env_bind(st, sym, ival_int(i64(st.sides[si].id)))
		}
	}
	defaults := ival_clone(st.side_defaults)
	init_side_fill(st, si, defaults)
	ival_destroy(&defaults)
	props := ival_list()
	for j := props_start; j < len(items); j += 1 { append(&props.list, ival_clone(items[j])) }
	init_side_fill(st, si, props)
	ival_destroy(&props)
	init_side_ensure_lists_for_types(st)
}

// ---- Units ----

init_utype_from_name :: proc(st: ^Init_State, name: string) -> int {
	for u := 0; u < len(st.units_def.rows); u += 1 {
		if itypes_get_str(&st.units_def, i32(u), "name") == name { return u }
	}
	if v, ok := init_env_get(st, name); ok {
		defer ival_destroy(&v)
		if v.kind == .Type && v.type_kind == .Unit { return int(v.type_id) }
	}
	for u := 0; u < len(st.units_def.rows); u += 1 {
		if len(name) == 0 { continue }
		if itypes_get_str(&st.units_def, i32(u), "short-name") == name { return u }
		if itypes_get_str(&st.units_def, i32(u), "long-name") == name { return u }
	}
	return -1
}

init_utype_from_symbol :: proc(st: ^Init_State, sym: string) -> int {
	if v, ok := init_env_get(st, sym); ok {
		defer ival_destroy(&v)
		if v.kind == .Type && v.type_kind == .Unit { return int(v.type_id) }
	}
	return init_utype_from_name(st, sym)
}

init_unit_alloc :: proc(st: ^Init_State, ut: int, from_synth: bool) -> int {
	if len(st.units_def.rows) == 0 { return -1 }
	umax := itypes_get_int(&st.units_def, i32(ut), "type-in-game-max")
	if umax >= 0 {
		n := i64(0)
		for u in st.units {
			if u.used && u.alive && int(u.utype) == ut { n += 1 }
		}
		if n >= umax { return -1 }
	}
	gmax := init_globals_get_int(st, "units-in-game-max")
	if gmax >= 0 {
		n := i64(0)
		for u in st.units {
			if u.used && u.alive { n += 1 }
		}
		if n >= gmax { return -1 }
	}
	id := st.nextunitid
	st.nextunitid += 1
	st.total_created += 1
	init_hp := i32(itypes_get_int(&st.units_def, i32(ut), "hp-max"))
	u := I_Unit{
		used = true,
		id = id,
		utype = i32(ut),
		side = 0,
		origside = 0,
		x = -1, y = -1, prevx = -1, prevy = -1, z = 0,
		hp = init_hp,
		hp2 = init_hp,
		cp = i32(itypes_get_int(&st.units_def, i32(ut), "cp")),
		cxp = 0,
		name = strings.clone(""),
		image_name = strings.clone(""),
		number = 0,
		alive = init_hp > 0,
		was_detonated = false,
		from_synth = from_synth,
		complete_default = true,
		transport_id = -1,
		transport_ref = ival_nil(),
		sides_lisp = ival_nil(),
		sym = ival_nil(),
		nexthere = -1,
		occupant = -1,
		disappear = -1,
		appear = -1,
		appear_var_x = -1,
		appear_var_y = -1,
		size = 1,
		reach = i32(itypes_get_int(&st.units_def, i32(ut), "reach")),
		usedcells = 0,
		maxcells = 1,
		acp = 0,
		initacp = 0,
		actualmoves = 0,
		tracking = 0,
		point_value = -1,
		priority = -1,
		extras_alloc = false,
		supply = make([dynamic]i64),
		production = make([dynamic]i64),
		tooling = make([dynamic]i32),
		opinions = make([dynamic]i32),
		curadvance = -1,
		population = 1,
		cp_stash = 0,
		creation_id = 0,
		plan_present = false,
		plan_type = 0,
		plan_creation_turn = 0,
		plan_initial_turn = 0,
		plan_final_turn = 0,
		plan_aicontrol = true,
		plan_supply_alarm = true,
		plan_maingoal = ival_nil(),
		plan_formation = ival_nil(),
		plan_tasks = ival_nil(),
		tasks = make([dynamic]Task_State),
		plan_last_task_outcome = i32(Task_Outcome.Unknown),
		plan_funit_id = -1,
	}
	slot := len(st.units)
	append(&st.units, u)
	i_prepend_i32(&st.unit_order, i32(slot))
	if len(st.side_lists) == 0 { append(&st.side_lists, make([dynamic]i32)) }
	i_prepend_i32(&st.side_lists[0], i32(slot))
	if from_synth {
		if i_can_be_actor(st, slot) {
			uu := &st.units[slot]
			uu.act_present = true
			uu.acp = i32(i_u_prop_int(st, ut, "acp-min")) - 1
			uu.initacp = uu.acp
			uu.actualmoves = 0
			i_init_unit_plan(st, slot)
		}
	}
	return slot
}

i_init_supply :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	nm := len(st.materials.rows)
	resize(&u.supply, nm)
	for m := 0; m < nm; m += 1 {
		// C leaves uninitialized slots zeroed, then takes min(storage, initial).
		supply_storage := itable_get(st, "unit-storage-x", int(u.utype), m)
		supply_initial := itable_get(st, "unit-initial-supply", int(u.utype), m)
		// Missing storage means effectively unconstrained for initial 0?
		// Hist table lookups return their compiled default; emulate exact min.
		u.supply[m] = i64(min(supply_storage, supply_initial))
	}
}

init_unit_set_side :: proc(st: ^Init_State, slot: int, side_idx: int) {
	if slot < 0 || slot >= len(st.units) { return }
	old := st.units[slot].side
	if int(old) == side_idx { return }
	// Keep global creation order (historical unitlist is not reordered by side changes).
	for &sl in st.side_lists {
		keep := make([dynamic]i32, 0, len(sl))
		for v in sl { if v != i32(slot) { append(&keep, v) } }
		delete(sl)
		sl = keep
	}
	if side_idx >= 0 && side_idx < len(st.side_lists) {
		i_prepend_i32(&st.side_lists[side_idx], i32(slot))
	}
	nu := len(st.units_def.rows)
	ut := int(st.units[slot].utype)
	if int(old) >= 0 && int(old) < len(st.sides) {
		os := &st.sides[old]
		for len(os.numunits) < nu { append(&os.numunits, 0) }
		if ut < len(os.numunits) { os.numunits[ut] -= 1 }
	}
	st.units[slot].side = i32(side_idx)
	if side_idx >= 0 && side_idx < len(st.sides) {
		ns := &st.sides[side_idx]
		for len(ns.numunits) < nu { append(&ns.numunits, 0) }
		if ut < len(ns.numunits) { ns.numunits[ut] += 1 }
		if ut >= 0 && ut < len(ns.tech) {
			tfo := i32(i_u_prop_int(st, ut, "tech-from-ownership"))
			if ns.tech[ut] < tfo { ns.tech[ut] = tfo }
		}
	}
}

init_interp_unit_defaults :: proc(st: ^Init_State, items: []I_Val) {
	props := make([dynamic]I_Val)
	for j := 1; j < len(items); j += 1 { append(&props, ival_clone(items[j])) }
	// save raw defaults spec? store in unit_defaults.raw
	ival_destroy(&st.unit_defaults.raw)
	st.unit_defaults.raw = ival_list()
	for it in props { append(&st.unit_defaults.raw.list, ival_clone(it)) }
	pi := 0
	if len(props) > 0 && props[pi].kind == .Sym && props[pi].text == "reset" {
		st.unit_defaults = I_Unit_Defaults{
			uxoffset = 0, uyoffset = 0, side = -1, origside = -1,
			cp = -1, hp = -1, cxp = -1, z = -1, transport_id = -1,
			raw = st.unit_defaults.raw,
		}
		pi += 1
	}
	for ; pi < len(props); pi += 1 {
		p := props[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		val := p.list[1] if len(p.list) > 1 else ival_nil()
		evalval: I_Val
		if val.kind == .Sym { evalval = init_eval_val(st, val) } else { evalval = ival_clone(val) }
		numval: i64 = 0
		if n, ok := ival_as_num(evalval); ok { numval = n }
		switch prop {
		case "@", "at":
			st.unit_defaults.uxoffset = i32(numval)
			uy: i64 = 0
			if len(p.list) > 2 { if n, ok := ival_as_num(p.list[2]); ok { uy = n } }
			st.unit_defaults.uyoffset = i32(uy)
		case "s": st.unit_defaults.side = i32(numval)
		case "os": st.unit_defaults.origside = i32(numval)
		case "cp": st.unit_defaults.cp = i32(numval)
		case "hp": st.unit_defaults.hp = i32(numval)
		case "cxp": st.unit_defaults.cxp = i32(numval)
		case "z": st.unit_defaults.z = i32(numval)
		case "in": st.unit_defaults.transport_id = i32(numval)
		case "tp":
		}
		ival_destroy(&evalval)
	}
	for &it in props { ival_destroy(&it) }
	delete(props)
}

i_eval_int_or_sym :: proc(st: ^Init_State, v: I_Val) -> (i64, bool) {
	if n, ok := ival_as_num(v); ok { return n, true }
	if v.kind == .Sym {
		ev := init_eval_val(st, v)
		defer ival_destroy(&ev)
		if n, ok := ival_as_num(ev); ok { return n, true }
		if ev.kind == .Sym {
			if ev.text == "true" { return 1, true }
			if ev.text == "false" { return 0, true }
		}
	}
	return 0, false
}

i_lookup_plan_type :: proc(name: string) -> i32 {
	switch name {
	case "None": return 0
	case "Passive": return 1
	case "Defensive": return 2
	case "Exploratory": return 3
	case "Offensive": return 4
	case "Improving": return 5
	}
	return 0
}

i_parse_unit_plan :: proc(st: ^Init_State, slot: int, props: []I_Val) {
	if slot < 0 || slot >= len(st.units) || len(props) == 0 { return }
	u := &st.units[slot]
	if !u.plan_present {
		u.plan_present = true
		u.plan_type = 0
		u.plan_creation_turn = 0
		u.plan_initial_turn = 0
		u.plan_final_turn = 0
		u.plan_asleep = false
		u.plan_reserve = false
		u.plan_delayed = false
		u.plan_wait = false
		u.plan_aicontrol = true
		u.plan_supply_alarm = true
		u.plan_supply_is_low = false
		u.plan_wait_transport = false
		ival_destroy(&u.plan_maingoal)
		ival_destroy(&u.plan_formation)
		ival_destroy(&u.plan_tasks)
		u.plan_maingoal = ival_nil()
		u.plan_formation = ival_nil()
		u.plan_tasks = ival_nil()
	}
	pt := props[0]
	if pt.kind == .Sym {
		u.plan_type = i_lookup_plan_type(pt.text)
	} else {
		u.plan_type = 0
	}
	pi := 1
	if pi < len(props) {
		if n, ok := ival_as_num(props[pi]); ok {
			u.plan_creation_turn = i32(n)
			pi += 1
		}
	}
	for ; pi < len(props); pi += 1 {
		pr := props[pi]
		if pr.kind != .List || len(pr.list) < 1 || pr.list[0].kind != .Sym { continue }
		key := pr.list[0].text
		val := pr.list[1] if len(pr.list) > 1 else ival_nil()
		switch key {
		case "initial-turn":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_initial_turn = i32(n) }
		case "final-turn":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_final_turn = i32(n) }
		case "asleep":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_asleep = n != 0 }
		case "reserve":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_reserve = n != 0 }
		case "delayed":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_delayed = n != 0 }
		case "wait":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_wait = n != 0 }
		case "ai-control":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_aicontrol = n != 0 }
		case "supply-alarm":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_supply_alarm = n != 0 }
		case "supply-is-low":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_supply_is_low = n != 0 }
		case "wait-transport":
			if n, ok := i_eval_int_or_sym(st, val); ok { u.plan_wait_transport = n != 0 }
		case "goal":
			ival_destroy(&u.plan_maingoal)
			if gv, gok := m9_parse_goal(st, pr.list[1:]); gok {
				u.plan_maingoal = gv
			} else {
				u.plan_maingoal = ival_nil()
			}
		case "formation":
			ival_destroy(&u.plan_formation)
			if gv, gok := m9_parse_goal(st, pr.list[1:]); gok {
				u.plan_formation = gv
			} else {
				u.plan_formation = ival_nil()
			}
		case "tasks":
			clear(&u.tasks)
			if len(pr.list) > 1 {
				for it in pr.list[1:] {
					if t, tok := m9_parse_task_form(st, it); tok {
						append(&u.tasks, t)
					}
				}
			}
			ph_sync_plan_tasks_ival(st, slot)
		}
	}
}

i_parse_saved_action :: proc(form: I_Val) -> (Action_State, bool) {
	out := Action_State{}
	if form.kind != .List || len(form.list) < 1 { return out, false }
	name := ""
	if form.list[0].kind == .Sym || form.list[0].kind == .Text {
		name = form.list[0].text
	} else {
		return out, false
	}
	kind, found := action_lookup(name)
	if !found { return out, false }
	out.kind = kind
	argc := 0
	if int(kind) >= 0 && int(kind) < len(gdl.ACTION_DEFS) {
		argc = len(gdl.ACTION_DEFS[kind].argtypes)
	}
	for i := 0; i < argc; i += 1 {
		idx := i + 1
		if idx < len(form.list) {
			if n, ok := ival_as_num(form.list[idx]); ok { out.args[i] = i32(n) }
		}
	}
	actee_idx := argc + 1
	if actee_idx < len(form.list) {
		if n, ok := ival_as_num(form.list[actee_idx]); ok { out.actee = i32(n) }
	}
	return out, true
}

init_interp_unit_call :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) == 0 { return }
	slot := -1
	head := items[0]
	if head.kind == .Sym {
		ut := init_utype_from_symbol(st, head.text)
		if ut < 0 { return }
		slot = init_unit_alloc(st, ut, false)
	} else if head.kind == .Text {
		for i := len(st.units) - 1; i >= 0; i -= 1 {
			if st.units[i].used && st.units[i].name == head.text { slot = i; break }
		}
	} else if n, ok := ival_as_num(head); ok {
		for i := len(st.units) - 1; i >= 0; i -= 1 {
			if st.units[i].used && st.units[i].id == i32(n) { slot = i; break }
		}
	}
	if slot < 0 { return }
	// Apply defaults.
	nusn: i32 = -1
	nuosn: i32 = -1
	if st.unit_defaults.side >= 0 { nusn = st.unit_defaults.side }
	if st.unit_defaults.origside >= 0 { nuosn = st.unit_defaults.origside }
	if st.unit_defaults.cp >= 0 { st.units[slot].cp = st.unit_defaults.cp }
	if st.unit_defaults.hp >= 0 {
		st.units[slot].hp = st.unit_defaults.hp
		st.units[slot].hp2 = st.unit_defaults.hp
		st.units[slot].alive = st.unit_defaults.hp > 0
	}
	st.units[slot].z = st.unit_defaults.z if st.unit_defaults.z >= 0 else 0
	i_init_supply(st, slot)

	props_start := 1
	if len(items) > 1 {
		if n, ok := ival_as_num(items[1]); ok {
			st.units[slot].prevx = i32(n) + st.unit_defaults.uxoffset - st.area.fullx
			props_start = 2
			if len(items) > 2 {
				if n2, ok2 := ival_as_num(items[2]); ok2 {
					st.units[slot].prevy = i32(n2) + st.unit_defaults.uyoffset - st.area.fully
					props_start = 3
				}
			}
		}
	}
	if props_start < len(items) {
		sv := items[props_start]
		if sv.kind != .List && sv.kind != .Text {
			n: i64 = 0
			nok := false
			if nn, ok := ival_as_num(sv); ok { n = nn; nok = true }
			else if sv.kind == .Sym {
				ev := init_eval_val(st, sv)
				if nn, ok := ival_as_num(ev); ok { n = nn; nok = true }
				ival_destroy(&ev)
			}
			if nok { nusn = i32(n); props_start += 1 }
		}
	}
	nuid: i32 = 0
	for pi := props_start; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		prop := p.list[0].text
		raw := p.list[1] if len(p.list) > 1 else ival_nil()
		ev := init_eval_val(st, raw)
		numval: i32 = 0
		if n, ok := ival_as_num(ev); ok { numval = i32(n) }
		switch prop {
		case "n":
			if s, ok := ival_as_text(ev); ok {
				if len(st.units[slot].name) > 0 { delete(st.units[slot].name) }
				st.units[slot].name = strings.clone(s)
			}
		case "image-name":
			if s, ok := ival_as_text(ev); ok {
				if len(st.units[slot].image_name) > 0 { delete(st.units[slot].image_name) }
				st.units[slot].image_name = strings.clone(s)
			}
		case "#": nuid = numval
		case "s": nusn = numval
		case "os": nuosn = numval
		case "@", "at":
			if len(p.list) > 1 { if n, ok := ival_as_num(p.list[1]); ok {
				st.units[slot].prevx = i32(n) + st.unit_defaults.uxoffset - st.area.fullx
			} }
			if len(p.list) > 2 { if n, ok := ival_as_num(p.list[2]); ok {
				st.units[slot].prevy = i32(n) + st.unit_defaults.uyoffset - st.area.fully
			} }
		case "nb": st.units[slot].number = numval
		case "cp": st.units[slot].cp = numval
		case "hp":
			st.units[slot].hp = numval
			st.units[slot].hp2 = numval
			st.units[slot].alive = numval > 0
		case "cxp": st.units[slot].cxp = numval
		case "mo": st.units[slot].morale = numval
		case "z": st.units[slot].z = numval
		case "size": st.units[slot].size = numval
		case "reach": st.units[slot].reach = numval
		case "usedcells": st.units[slot].usedcells = numval
		case "maxcells": st.units[slot].maxcells = numval
		case "point-value": st.units[slot].point_value = numval; st.units[slot].extras_alloc = true
		case "priority": st.units[slot].priority = numval; st.units[slot].extras_alloc = true
		case "trk": st.units[slot].tracking = numval
		case "in":
			ival_destroy(&st.units[slot].transport_ref)
			st.units[slot].transport_ref = ival_clone(raw)
		case "sides":
			st.units[slot].extras_alloc = true
			ival_destroy(&st.units[slot].sides_lisp)
			nv := ival_list()
			for j := 1; j < len(p.list); j += 1 { append(&nv.list, ival_clone(p.list[j])) }
			st.units[slot].sides_lisp = nv
		case "sym":
			st.units[slot].extras_alloc = true
			ival_destroy(&st.units[slot].sym)
			st.units[slot].sym = ival_clone(raw)
		case "appear":
			st.units[slot].extras_alloc = true
			st.units[slot].appear = numval
			if len(p.list) > 2 {
				if n2, ok := ival_as_num(p.list[2]); ok { st.units[slot].appear_var_x = i32(n2) }
			}
			if len(p.list) > 3 {
				if n3, ok := ival_as_num(p.list[3]); ok { st.units[slot].appear_var_y = i32(n3) }
			}
		case "disappear": st.units[slot].disappear = numval; st.units[slot].extras_alloc = true
		case "tp":
			i_side_parse_type_values(st, &st.units[slot].tooling, p.list[1:], .Unit)
		case "opinions":
			i_side_parse_side_value_list(st, &st.units[slot].opinions, p.list[1:])
		case "plan":
			i_parse_unit_plan(st, slot, p.list[1:])
		case "acp":
			if !st.units[slot].act_present {
				st.units[slot].act_present = true
				minacp := i32(i_u_prop_int(st, int(st.units[slot].utype), "acp-min"))
				st.units[slot].acp = minacp - 1
				st.units[slot].initacp = minacp - 1
			}
			st.units[slot].acp = numval
		case "acp0":
			if !st.units[slot].act_present {
				st.units[slot].act_present = true
				minacp := i32(i_u_prop_int(st, int(st.units[slot].utype), "acp-min"))
				st.units[slot].acp = minacp - 1
				st.units[slot].initacp = minacp - 1
			}
			st.units[slot].initacp = numval
		case "am":
			if !st.units[slot].act_present {
				st.units[slot].act_present = true
				minacp := i32(i_u_prop_int(st, int(st.units[slot].utype), "acp-min"))
				st.units[slot].acp = minacp - 1
				st.units[slot].initacp = minacp - 1
			}
			st.units[slot].actualmoves = numval
		case "a":
			if !st.units[slot].act_present {
				st.units[slot].act_present = true
				minacp := i32(i_u_prop_int(st, int(st.units[slot].utype), "acp-min"))
				st.units[slot].acp = minacp - 1
				st.units[slot].initacp = minacp - 1
			}
			if len(p.list) > 1 {
				if act, aok := i_parse_saved_action(p.list[1]); aok {
					st.units[slot].nextaction = act
				}
			}
		case "curadvance":
			st.units[slot].curadvance = numval
			if n, nok := ival_as_num(raw); nok { st.units[slot].curadvance = i32(n) }
		case "population":
			if n, nok := ival_as_num(raw); nok { st.units[slot].population = n }
		case "production":
			i_side_parse_treasury_values(st, &st.units[slot].production, p.list[1:])
		case "cp-stash":
			if n, nok := ival_as_num(raw); nok { st.units[slot].cp_stash = n }
		case "creation-id":
			st.units[slot].creation_id = numval
		case "m":
			i_side_parse_treasury_values(st, &st.units[slot].supply, p.list[1:])
		}
		ival_destroy(&ev)
	}
	if nuid > 0 {
		st.units[slot].id = nuid
		if nuid + 1 > st.nextunitid { st.nextunitid = nuid + 1 }
	}
	if nusn >= 0 {
		si := init_side_index_by_id(st, nusn)
		if si >= 0 { init_unit_set_side(st, slot, si) }
	}
	if nuosn >= 0 {
		si := init_side_index_by_id(st, nuosn)
		if si >= 0 { st.units[slot].origside = st.sides[si].id }
		else { st.units[slot].origside = st.sides[st.units[slot].side].id }
	} else {
		st.units[slot].origside = st.sides[st.units[slot].side].id
	}
}

init_interp_namer :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 || items[1].kind != .Sym { return }
	name := items[1].text
	meth := items[2] if len(items) > 2 else ival_nil()
	init_namer_set(st, name, ival_clone(meth))
	init_env_bind(st, name, I_Val{kind = .Namer, text = strings.clone(name)})
}

// ---- Unit placement and patching ----

i_m_prop_int :: proc(st: ^Init_State, m: int, name: string) -> i64 {
	return itypes_get_int(&st.materials, i32(m), name)
}
i_t_prop_int :: proc(st: ^Init_State, t: int, name: string) -> i64 {
	return itypes_get_int(&st.terrain, i32(t), name)
}

i_u_prop_int :: proc(st: ^Init_State, u: int, name: string) -> i64 {
	return itypes_get_int(&st.units_def, i32(u), name)
}

i_u_prop_str :: proc(st: ^Init_State, u: int, name: string) -> string {
	return itypes_get_str(&st.units_def, i32(u), name)
}

i_t_prop_str :: proc(st: ^Init_State, t: int, name: string) -> string {
	return itypes_get_str(&st.terrain, i32(t), name)
}

i_u_prop_lisp :: proc(st: ^Init_State, u: int, name: string) -> I_Val {
	v, _ := itypes_get_lisp(&st.units_def, i32(u), name)
	return v
}

i_a_prop_int :: proc(st: ^Init_State, a: int, name: string) -> i64 {
	return itypes_get_int(&st.advances, i32(a), name)
}

i_t_is_cell :: proc(st: ^Init_State, t: int) -> bool { return i_t_prop_int(st, t, "subtype") == 0 }
i_t_is_border :: proc(st: ^Init_State, t: int) -> bool { return i_t_prop_int(st, t, "subtype") == 1 }
i_t_is_connection :: proc(st: ^Init_State, t: int) -> bool { return i_t_prop_int(st, t, "subtype") == 2 }
i_t_is_coating :: proc(st: ^Init_State, t: int) -> bool { return i_t_prop_int(st, t, "subtype") == 3 }
i_t_liquid :: proc(st: ^Init_State, t: int) -> i64 { return i_t_prop_int(st, t, "liquid") }
i_t_capacity :: proc(st: ^Init_State, t: int) -> i32 { return i32(i_t_prop_int(st, t, "capacity")) }

i_ut_favored :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "favored-terrain", u, t) }
i_ut_vanishes_on :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "vanishes-on", u, t) }
i_ut_wrecks_on :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "wrecks-on", u, t) }
i_ut_indep_density :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "independent-density", u, t) }
i_uu_separation_min :: proc(st: ^Init_State, u, u2: int) -> i32 { return itable_get(st, "unit-separation-min", u, u2) }
i_ct_capacity_x :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "terrain-capacity-x", u, t) }
i_c_u_size :: proc(st: ^Init_State, u, t: int) -> i32 { return itable_get(st, "unit-size-in-terrain", u, t) }
i_u_capacity :: proc(st: ^Init_State, u: int) -> i32 { return i32(i_u_prop_int(st, u, "capacity")) }
i_uu_capacity_x :: proc(st: ^Init_State, ut, u: int) -> i32 { return itable_get(st, "unit-capacity-x", ut, u) }
i_uu_size :: proc(st: ^Init_State, u, ut: int) -> i32 { return itable_get(st, "unit-size-as-occupant", u, ut) }
i_uu_occ_max :: proc(st: ^Init_State, ut, u: int) -> i32 { return itable_get(st, "occupant-max", ut, u) }

i_type_survives_in_terrain :: proc(st: ^Init_State, u, t: int) -> bool {
	return i_ut_vanishes_on(st, u, t) == 0 && i_ut_wrecks_on(st, u, t) == 0
}

i_type_survives_in_cell :: proc(st: ^Init_State, u: int, x, y: i32) -> bool {
	for t := 0; t < len(st.terrain.rows); t += 1 {
		if i_t_is_connection(st, t) && t < len(st.aux) && len(st.aux[t]) > 0 &&
			i_aux_at(st, x, y, t) != 0 && i_type_survives_in_terrain(st, u, t) {
			return true
		}
	}
	if i_in_area(st, x, y) {
		t := int(i_terrain_at(st, x, y))
		if i_type_survives_in_terrain(st, u, t) { return true }
	}
	return false
}

i_stack_at :: proc(st: ^Init_State, x, y: i32) -> int {
	if !i_in_area(st, x, y) { return -1 }
	idx := i_cell_index(st, x, y)
	if idx >= 0 && idx < len(st.cell_top) && st.cell_top[idx] > 0 {
		return int(st.cell_top[idx] - 1)
	}
	return -1
}

i_unit_is_top :: proc(st: ^Init_State, slot: int) -> bool {
	return slot >= 0 && slot < len(st.units) && st.units[slot].transport_id < 0
}

i_direct_occupant_head :: proc(st: ^Init_State, transport_slot: int) -> int {
	if transport_slot < 0 || transport_slot >= len(st.units) { return -1 }
	return int(st.units[transport_slot].occupant)
}

i_link_occupant :: proc(st: ^Init_State, slot: int, transport_slot: int) {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return }
	top := int(st.units[transport_slot].occupant)
	prev := -1
	next := -1
	cur := top
	for cur >= 0 && cur < len(st.units) {
		if i_correct_stack_pos(st, slot, cur) {
			next = cur
			if cur == top { top = slot }
			break
		}
		prev = cur
		cur = int(st.units[cur].nexthere)
	}
	if prev >= 0 {
		st.units[prev].nexthere = i32(slot)
	} else if top < 0 {
		top = slot
	}
	st.units[slot].nexthere = i32(next)
	st.units[transport_slot].occupant = i32(top)
}

i_unlink_occupant :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	t := int(st.units[slot].transport_id)
	if t < 0 || t >= len(st.units) { return }
	top := int(st.units[t].occupant)
	if top == slot {
		st.units[t].occupant = st.units[slot].nexthere
	} else {
		cur := top
		for cur >= 0 && cur < len(st.units) {
			if int(st.units[cur].nexthere) == slot {
				st.units[cur].nexthere = st.units[slot].nexthere
				break
			}
			cur = int(st.units[cur].nexthere)
		}
	}
	st.units[slot].nexthere = -1
	st.units[slot].transport_id = -1
}

i_set_unit_position_simple :: proc(st: ^Init_State, slot: int, x, y: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	u.x = x
	u.y = y
	// Constrain explicit altitude to terrain limits (z&1 == 0 means absolute).
	if u.z != 0 && (u.z & 1) == 0 {
		ut := int(u.utype)
		t := int(i_terrain_at(st, x, y))
		tmpz := u.z / 2
		tmpz = min(tmpz, i32(itable_get(st, "altitude-max", ut, t)))
		tmpz = max(tmpz, i32(itable_get(st, "altitude-min", ut, t)))
		u.z = tmpz * 2
	}
}

i_enter_cell_aux_rec :: proc(st: ^Init_State, slot: int, x, y: i32) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	i_set_unit_position_simple(st, slot, x, y)
	if st.view_sim.active {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, int(u.transport_id), -1, -1, x, y)
	}
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		i_enter_cell_aux_rec(st, occ, x, y)
		occ = next
	}
}

i_leave_cell_aux_rec :: proc(st: ^Init_State, slot: int, oldtransport_slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ux := u.x
	uy := u.y
	u.prevx = ux
	u.prevy = uy
	u.x = -1
	u.y = -1
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		i_leave_cell_aux_rec(st, occ, slot)
		occ = next
	}
	if st.view_sim.active {
		i_sim_cover_area(st, &st.view_sim, int(u.side), slot, oldtransport_slot,
			ux, uy, -1, -1)
	}
}

i_leave_cell :: proc(st: ^Init_State, slot: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if u.x < 0 || u.y < 0 { return }
	ux := u.x
	uy := u.y
	transport := int(u.transport_id)
	if transport >= 0 {
		i_unlink_occupant(st, slot)
		i_leave_cell_aux_rec(st, slot, transport)
		if st.view_sim.active {
			i_sim_all_see_leave(st, &st.view_sim, slot, ux, uy, false)
		}
	} else {
		i_remove_from_cell_stack(st, slot, ux, uy)
		i_leave_cell_aux_rec(st, slot, -1)
		if st.view_sim.active {
			i_sim_all_see_leave(st, &st.view_sim, slot, ux, uy, true)
		}
	}
}

i_enter_transport :: proc(st: ^Init_State, slot: int, transport_slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) || transport_slot < 0 || transport_slot >= len(st.units) { return false }
	if slot == transport_slot { return false }
	u := &st.units[slot]
	tr := &st.units[transport_slot]
	if !u.used || !u.alive || !tr.used || !tr.alive { return false }
	if !i_can_occupy_transport(st, int(u.utype), transport_slot) {
		// Historical enter_transport kills the unit unconditionally here.
		ph_kill_unit(st, slot, 27)
		return false
	}
	// If unit is currently top-level in a cell, detach it from that stack.
	if int(u.transport_id) < 0 && i_inside_area(st, u.x, u.y) {
		i_remove_from_cell_stack(st, slot, u.x, u.y)
	}
	i_link_occupant(st, slot, transport_slot)
	u.transport_id = i32(transport_slot)
	if i_inside_area(st, tr.x, tr.y) {
		i_enter_cell_aux_rec(st, slot, tr.x, tr.y)
		if st.view_sim.active {
			i_sim_all_see_occupy(st, &st.view_sim, slot, tr.x, tr.y, false)
		}
	}
	return true
}

i_correct_stack_pos :: proc(st: ^Init_State, a, b: int) -> bool {
	ua := &st.units[a]
	ub := &st.units[b]
	sa := st.sides[ua.side].id if int(ua.side) < len(st.sides) else 0
	sb := st.sides[ub.side].id if int(ub.side) < len(st.sides) else 0
	if sa != 0 || sb != 0 {
		if sa == 0 { return true }
		if sb == 0 { return false }
		if sa != sb { return sa < sb }
	}
	soa := i_u_prop_int(st, int(ua.utype), "stack-order")
	sob := i_u_prop_int(st, int(ub.utype), "stack-order")
	if soa != sob { return soa > sob }
	if ua.utype != ub.utype { return ua.utype < ub.utype }
	return ua.id < ub.id
}

i_add_unit_to_cell_stack :: proc(st: ^Init_State, idx: int, x, y: i32) {
	if idx < 0 || idx >= len(st.units) || int(st.units[idx].transport_id) >= 0 { return }
	ci := i_cell_index(st, x, y)
	if ci >= len(st.cell_top) { return }
	top := st.cell_top[ci]
	prev := -1
	next := -1
	cur := top
	for cur > 0 {
		u2 := int(cur - 1)
		if i_correct_stack_pos(st, idx, u2) {
			next = u2
			if i32(u2 + 1) == top { top = i32(idx + 1) }
			break
		}
		prev = u2
		cur = st.units[u2].nexthere + 1
	}
	if prev >= 0 {
		st.units[prev].nexthere = i32(idx)
	} else if top != i32(idx + 1) {
		top = i32(idx + 1)
	}
	st.units[idx].nexthere = i32(next)
	st.cell_top[ci] = top
}

i_remove_from_cell_stack :: proc(st: ^Init_State, idx: int, x, y: i32) {
	if !i_in_area(st, x, y) { return }
	ci := i_cell_index(st, x, y)
	if ci >= len(st.cell_top) { return }
	cur := st.cell_top[ci]
	prev := -1
	for cur > 0 {
		u := int(cur - 1)
		if u == idx {
			next := st.units[u].nexthere
			if prev >= 0 {
				st.units[prev].nexthere = next
			} else {
				st.cell_top[ci] = next + 1
			}
			st.units[u].nexthere = -1
			return
		}
		prev = u
		cur = st.units[u].nexthere + 1
	}
}

i_type_can_occupy_cell_without :: proc(st: ^Init_State, u: int, x, y: i32, skip: int) -> bool {
	if !i_in_area(st, x, y) { return false }
	t := int(i_terrain_at(st, x, y))
	if i_t_capacity(st, t) <= 0 && i_ct_capacity_x(st, u, t) <= 0 { return false }
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	numthistype := i32(0)
	fullness := i32(0)
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		u2 := cur
		if u2 == skip {
			cur = int(st.units[u2].nexthere)
			continue
		}
		ut2 := int(st.units[u2].utype)
		if ut2 >= 0 && ut2 < nu {
			counts[ut2] += 1
			if ut2 == u { numthistype += 1 }
			if counts[ut2] > i_ct_capacity_x(st, ut2, t) {
				fullness += i_c_u_size(st, ut2, t)
			}
		}
		cur = int(st.units[u2].nexthere)
	}
	if numthistype + 1 <= i_ct_capacity_x(st, u, t) { return true }
	return fullness + i_c_u_size(st, u, t) <= i_t_capacity(st, t)
}

i_type_can_occupy_cell :: proc(st: ^Init_State, u: int, x, y: i32) -> bool {
	return i_type_can_occupy_cell_without(st, u, x, y, -1)
}

i_kick_out_enemy_users :: proc(st: ^Init_State, side_slot: int, x, y: i32) {
	if !st.users_def { return }
	uid := i_user_at(st, x, y)
	if uid == 0 { return }
	uslot := i_find_unit_by_id(st, uid)
	if uslot >= 0 && i_hu_in_play(st, uslot) {
		if i_trusted_side(st, int(st.units[uslot].side), side_slot) { return }
	}
	i_set_user_at(st, x, y, 0)
	if uslot >= 0 && i_hu_in_play(st, uslot) {
		st.units[uslot].usedcells -= 1
	}
}

i_enter_cell :: proc(st: ^Init_State, idx: int, x_in, y_in: i32) -> bool {
	x := i_wrapx(st, x_in)
	if !i_inside_area(st, x, y_in) { return false }
	if idx < 0 || idx >= len(st.units) { return false }
	if int(st.units[idx].transport_id) >= 0 { return false }
	i_add_unit_to_cell_stack(st, idx, x, y_in)
	i_enter_cell_aux_rec(st, idx, x, y_in)
	if st.view_sim.active {
		i_sim_all_see_occupy(st, &st.view_sim, idx, x, y_in, true)
	}
	i_kick_out_enemy_users(st, int(st.units[idx].side), x, y_in)
	return true
}

i_init_unit_actorstate_turnstart :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	ut := int(u.utype)
	if u.act_present {
		u.act_present = false
		u.acp = 0
		u.initacp = 0
		u.actualmoves = 0
	}
	if i_can_be_actor(st, slot) {
		u.act_present = true
		u.acp = i32(i_u_prop_int(st, ut, "acp-min")) - 1
		u.initacp = u.acp
		u.actualmoves = 0
	}
}

// Historical init_unit_actorstate(unit, FALSE): clear any actor state without
// seeding acp from acp-min.
i_init_unit_actorstate_reset :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	u.acp = 0
	u.initacp = 0
	u.actualmoves = 0
	u.nextaction = Action_State{}
	if i_can_be_actor(st, slot) {
		u.act_present = true
	} else {
		u.act_present = false
	}
}

i_can_be_actor :: proc(st: ^Init_State, slot: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	if u.cp < 0 { return false }
	if i_u_prop_int(st, ut, "acp-per-turn") > 0 { return true }
	if i_u_prop_int(st, ut, "acp-independent") != 0 { return true }
	for i := 0; i < len(st.units); i += 1 {
		ou := &st.units[i]
		if !ou.used || !ou.alive { continue }
		if int(ou.transport_id) != slot { continue }
		if itable_get(st, "occupant-adds-acp", ut, int(ou.utype)) > 0 { return true }
	}
	if i_hu_in_play(st, slot) {
		if i_sim_night_at(st, u.x, u.y) {
			t := int(i_terrain_at(st, u.x, u.y))
			if itable_get(st, "night-adds-acp", ut, t) > 0 { return true }
		}
	}
	return false
}

i_init_unit_plan :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	clear(&u.tasks)
	u.nextaction = Action_State{}
	u.plan_lastaction = Action_State{}
	u.plan_lastresult = 0
	u.plan_last_task = Task_State{}
	u.plan_last_task_outcome = i32(Task_Outcome.Unknown)
	u.plan_execs_this_turn = 0
	u.plan_funit_id = -1
	if i_can_be_actor(st, slot) {
		if !u.plan_present {
			u.plan_present = true
		}
		u.plan_type = 1 // PLAN_PASSIVE
		u.plan_creation_turn = i32(init_globals_get_int(st, "turn"))
		u.plan_initial_turn = 0
		u.plan_final_turn = 0
		u.plan_asleep = false
		u.plan_reserve = false
		u.plan_delayed = false
		u.plan_wait = false
		u.plan_aicontrol = true
		u.plan_supply_alarm = true
		u.plan_supply_is_low = false
		u.plan_wait_transport = false
		ival_destroy(&u.plan_maingoal)
		ival_destroy(&u.plan_formation)
		ival_destroy(&u.plan_tasks)
		u.plan_maingoal = ival_nil()
		u.plan_formation = ival_nil()
		u.plan_tasks = ival_nil()
	} else {
		u.plan_present = false
		ival_destroy(&u.plan_maingoal)
		ival_destroy(&u.plan_formation)
		ival_destroy(&u.plan_tasks)
		u.plan_maingoal = ival_nil()
		u.plan_formation = ival_nil()
		u.plan_tasks = ival_nil()
	}
}
i_damaged_acp :: proc(st: ^Init_State, slot: int, effect: I_Val) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	rslt: i32 = 0
	err := i_interpolate_in_list(u.hp, effect.list[:], &rslt)
	if err != 0 || effect.kind != .List {
		return i32(i_u_prop_int(st, ut, "acp-per-turn"))
	}
	return rslt
}

i_new_acp_for_turn :: proc(st: ^Init_State, slot: int) -> i32 {
	if slot < 0 || slot >= len(st.units) { return 0 }
	u := &st.units[slot]
	if !i_hu_completed(st, slot) || !i_hu_in_play(st, slot) { return 0 }
	ut := int(u.utype)
	t := int(i_terrain_at(st, u.x, u.y))
	acp := i32(i_u_prop_int(st, ut, "acp-per-turn"))
	// Damage effect
	eff := i_u_prop_lisp(st, ut, "acp-damage-effect")
	if eff.kind != .Nil && u.hp < i32(i_u_prop_int(st, ut, "hp-max")) {
		acp = i_damaged_acp(st, slot, eff)
	}
	ival_destroy(&eff)
	// Occupant additive effects
	for i := 0; i < len(st.units); i += 1 {
		ou := &st.units[i]
		if !ou.used || !ou.alive || int(ou.transport_id) != slot { continue }
		if i_hu_in_play(st, i) && i_hu_completed(st, i) {
			acp += i32(itable_get(st, "occupant-adds-acp", ut, int(ou.utype)))
		}
	}
	if i_sim_night_at(st, u.x, u.y) {
		acp += i32(itable_get(st, "night-adds-acp", ut, t))
	}
	if acp <= 0 { return 0 }
	for i := 0; i < len(st.units); i += 1 {
		ou := &st.units[i]
		if !ou.used || !ou.alive || int(ou.transport_id) != slot { continue }
		if i_hu_in_play(st, i) && i_hu_completed(st, i) {
			acp = (acp * i32(itable_get(st, "occupant-multiplies-acp", ut, int(ou.utype)))) / 100
		}
	}
	if i_sim_night_at(st, u.x, u.y) {
		acp = (acp * i32(itable_get(st, "night-multiplies-acp", ut, t))) / 100
	}
	// Morale effect
	eff = i_u_prop_lisp(st, ut, "acp-morale-effect")
	if eff.kind != .Nil {
		moreff: i32 = 0
		err := i_interpolate_in_list(u.morale, eff.list[:], &moreff)
		if err == 0 { acp = (acp * moreff) / 100 }
	}
	ival_destroy(&eff)
	// Temperature effect
	eff = i_u_prop_lisp(st, ut, "acp-temperature-effect")
	if len(st.temperatures) > 0 && eff.kind != .Nil {
		tempeff: i32 = 0
		err := i_interpolate_in_list(i_temp_at(st, u.x, u.y), eff.list[:], &tempeff)
		if err == 0 { acp = (acp * tempeff) / 100 }
	}
	ival_destroy(&eff)
	// Season effect
	eff = i_u_prop_lisp(st, ut, "acp-season-effect")
	if eff.kind != .Nil {
		se: i32 = 0
		err := i_interpolate_in_list(st.curyearpart, eff.list[:], &se)
		if err != 0 { se = 100 }
		acp = (acp * se) / 100
	}
	ival_destroy(&eff)
	minacp := i32(i_u_prop_int(st, ut, "acp-per-turn-min"))
	if acp < minacp { acp = minacp }
	maxacp := i32(i_u_prop_int(st, ut, "acp-per-turn-max"))
	if maxacp >= 0 && acp > maxacp { acp = maxacp }
	return acp
}

i_total_acp_for_turn :: proc(st: ^Init_State, slot: int) -> i32 {
	u := &st.units[slot]
	if !u.act_present { return 0 }
	ut := int(u.utype)
	newacp := i_new_acp_for_turn(st, slot)
	turnacp := u.acp + newacp
	minacp := i32(i_u_prop_int(st, ut, "acp-min"))
	if turnacp < minacp { turnacp = minacp }
	maxprop := i32(i_u_prop_int(st, ut, "acp-max"))
	maxacp := newacp if maxprop < 0 else maxprop
	if turnacp > maxacp { turnacp = maxacp }
	return turnacp
}

i_set_unit_acp_for_turn :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	if !u.act_present { return }
	if !i_hu_completed(st, slot) || !i_hu_in_play(st, slot) {
		u.acp = 0
		u.initacp = 0
		return
	}
	acp := i_total_acp_for_turn(st, slot)
	u.acp = acp
	u.initacp = acp
	u.actualmoves = 0
}

i_compute_moves :: proc(st: ^Init_State) {
	curturn := i32(init_globals_get_int(st, "turn"))
	for si := 0; si < len(st.sides); si += 1 {
		list := make([dynamic]i32, len(st.side_lists[si]))
		copy(list[:], st.side_lists[si][:])
		defer delete(list)
		for s32 in list {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.used || !u.alive { continue }
			cba := i_can_be_actor(st, slot)
			if (cba && !u.act_present) || (!cba && u.act_present) {
				i_init_unit_actorstate_turnstart(st, slot)
				if !u.plan_present { i_init_unit_plan(st, slot) }
			}
			if u.act_present {
				if curturn == 1 { u.acp = 0 }
				i_set_unit_acp_for_turn(st, slot)
			}
		}
	}
}

i_replace_owned_string_existing :: proc(dst: ^string, src: string) {
	if len(dst^) > 0 { delete(dst^) }
	dst^ = strings.clone(src)
}

i_c_strtol_i32 :: proc(s: string) -> i32 {
	i := 0
	for i < len(s) && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r') { i += 1 }
	sign: i64 = 1
	if i < len(s) && (s[i] == '+' || s[i] == '-') {
		if s[i] == '-' { sign = -1 }
		i += 1
	}
	start := i
	val: i64 = 0
	for i < len(s) && s[i] >= '0' && s[i] <= '9' {
		if val < (1 << 40) { val = val * 10 + i64(s[i] - '0') }
		i += 1
	}
	if i == start { return 1 } // C uses end==start -> advance 1
	val *= sign
	if val < 1 { return 1 }
	if val > 32767 { return 32767 }
	return i32(val)
}

i_parse_player_spec :: proc(st: ^Init_State, pidx: int, spec_in: string) {
	if pidx < 0 || pidx >= len(st.players) { return }
	if spec_in == "*" { return }
	spec := spec_in
	pl := &st.players[pidx]
	pluspos := strings.index_byte(spec, '+')
	if pluspos >= 0 {
		adv := i_c_strtol_i32(spec[pluspos + 1:])
		if adv < 1 { adv = 1 }
		if adv > 32767 { adv = 32767 }
		pl.advantage = adv
		spec = spec[:pluspos]
	}
	atpos := strings.index_byte(spec, '@')
	if atpos >= 0 {
		i_replace_owned_string_existing(&pl.displayname, spec[atpos + 1:])
		spec = spec[:atpos]
	}
	slashpos := strings.index_byte(spec, '/')
	if slashpos >= 0 {
		i_replace_owned_string_existing(&pl.configname, spec[slashpos + 1:])
		spec = spec[:slashpos]
	}
	commapos := strings.index_byte(spec, ',')
	if commapos >= 0 {
		i_replace_owned_string_existing(&pl.aitypename, spec[commapos + 1:])
		spec = spec[:commapos]
	}
	if len(spec) > 0 {
		if atpos >= 0 {
			i_replace_owned_string_existing(&pl.name, spec)
		} else {
			i_replace_owned_string_existing(&pl.displayname, spec)
		}
	}
	// canonicalize_player: empty displayname/aitypename become NULL. Native
	// player fields represent NULL as an empty (already allocated) string.
}

i_request_additional_side :: proc(st: ^Init_State, playerspec: string) {
	real := i_real_side_count(st)
	smax := int(init_globals_get_int(st, "sides-max"))
	if real + len(st.pending_side_specs) + 1 <= smax {
		spec := playerspec
		if len(spec) == 0 { spec = ",ai" }
		append(&st.pending_side_specs, strings.clone(spec))
	}
}

i_init_self_unit :: proc(st: ^Init_State, si: int) {
	if si <= 0 || si >= len(st.sides) { return }
	if init_globals_get_int(st, "self-required") == 0 { return }
	if st.sides[si].self_unit >= 0 { return }
	if si >= len(st.side_lists) { return }
	for s32 in st.side_lists[si] {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used || !u.alive { continue }
		if i_u_prop_int(st, int(u.utype), "can-be-self") == 0 { continue }
		if !i_hu_in_play(st, slot) || !i_hu_completed(st, slot) { continue }
		st.sides[si].self_unit = i32(slot)
		break
	}
}

i_add_new_sides_to_game :: proc(st: ^Init_State) {
	if len(st.pending_side_specs) == 0 { return }
	smax := int(init_globals_get_int(st, "sides-max"))
	added := 0
	for pi := 0; pi < len(st.pending_side_specs); pi += 1 {
		if i_real_side_count(st) >= smax { break }
		si := i_make_up_a_side(st)
		// Grow side-referencing objects for existing units.
		for ui := 0; ui < len(st.units); ui += 1 {
			if len(st.units[ui].opinions) > 0 {
				i_init_unit_opinions(st, ui, len(st.sides))
			}
		}
		pidx := i_add_player(st)
		i_parse_player_spec(st, pidx, st.pending_side_specs[pi])
		pl := &st.players[pidx]
		pl.side_id = st.sides[si].id
		st.sides[si].player_id = pl.id
		st.sides[si].has_player = true
		if pl.advantage == 0 {
			pl.advantage = st.sides[si].advantage
		}
		// run_synth_methods with gameinited=true: flush dead units and sort
		// side lists only; synthesis methods are not rerun.
		i_flush_dead_units(st)
		i_sort_side_lists_by_id(st)
		i_init_doctrine(st, si)
		i_init_self_unit(st, si)
		if init_globals_get_int(st, "use-side-priority") != 0 {
			maxpri: i32 = 0
			for s in st.sides {
				if s.priority > maxpri { maxpri = s.priority }
			}
			st.sides[si].priority = maxpri + 1
			if len(st.sides) > 0 && st.sides[0].priority == st.sides[si].priority {
				st.sides[0].priority += 1
			}
		}
		if si < len(st.side_lists) {
			for s32 in st.side_lists[si] {
				slot := int(s32)
				if slot < 0 || slot >= len(st.units) { continue }
				if !st.units[slot].used || !st.units[slot].alive { continue }
				i_count_gain(st, si, int(st.units[slot].utype), 0)
			}
		}
		if len(pl.aitypename) > 0 {
			st.need_ai_for_new_side = true
		}
		for si2 := 0; si2 < len(st.sides); si2 += 1 {
			if ai_side_has_ai(st, si2) && si2 != si {
				ai_mplayer_react_to_new_side(st, si2, si)
			}
			if sc_side_has_display(st, si2) {
				sd := init_side_desig_notice(st, si)
				pd := init_player_desig_notice(pl)
				msg := fmt.aprintf(
					"A new side %s (played by %s) is in the game.", sd, pd)
				m9_notify_side(st, si2, msg)
				delete(msg); delete(sd); delete(pd)
			}
		}
		// Newly-created historical sides have no init_view/coverage layer.
		sim := &st.view_sim
		for len(sim.cover) < len(st.sides) {
			append(&sim.cover, make([dynamic]i16))
			append(&sim.terrain_known, make([dynamic]bool))
			append(&sim.terrview_null, true)
			append(&sim.side_has_view, false)
		}
		added += 1
	}
	if added > 0 {
		i_really_reset_coverage(st)
		i_reset_all_views(st)
		i_compute_all_feature_centroids(st)
	}
	if added < len(st.pending_side_specs) {
		missing := len(st.pending_side_specs) - added
		msg := fmt.aprintf("Cannot create %d of the requested new sides", missing)
		m9_notify_all_sides(st, msg)
		delete(msg)
	}
	for spec in st.pending_side_specs { if len(spec) > 0 { delete(spec) } }
	clear(&st.pending_side_specs)
}

init_side_desig_notice :: proc(st: ^Init_State, si: int) -> string {
	base := fmt.aprintf("s%d %s", st.sides[si].id, m9_side_name_str(st, si))
	lead := init_side_leader_desig(st, si)
	if len(lead) > 0 {
		out := fmt.aprintf("%s (%s)", base, lead)
		delete(base)
		delete(lead)
		return out
	}
	delete(lead)
	return base
}

init_player_desig_notice :: proc(pl: ^I_Player) -> string {
	if pl == nil { return strings.clone("nullplayer") }
	return fmt.aprintf("%s,%s/%s@%s+%d", pl.name, pl.aitypename,
		pl.configname, pl.displayname, pl.advantage)
}

i_really_reset_coverage :: proc(st: ^Init_State) {
	if st.view_sim.see_all { return }
	for si := 0; si < len(st.sides); si += 1 {
		i_sim_calc_coverage(st, &st.view_sim, si)
	}
}

i_reset_view :: proc(st: ^Init_State, side_slot: int) {
	if side_slot < 0 || side_slot >= len(st.sides) { return }
	if !st.sides[side_slot].unit_views_alloc { return }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			if i_sim_cover_at(&st.view_sim, st, side_slot, x, y) >= 1 { continue }
			for {
				found := -1
				uv := i_uv_first_at(st, side_slot, x, y)
				for uv >= 0 {
					v := &st.sides[side_slot].unit_views[uv]
					if v.alive && v.siden == st.sides[side_slot].id {
						found = uv
						break
					}
					uv = i_uv_traversal_next(st, side_slot, uv, x, y)
				}
				if found < 0 { break }
				if !i_uv_remove(st, side_slot, found) { break }
			}
		}
	}
}

i_reset_all_views :: proc(st: ^Init_State) {
	if st.view_sim.see_all { return }
	for si := 0; si < len(st.sides); si += 1 {
		i_reset_view(st, si)
	}
}

i_init_movement :: proc(st: ^Init_State) {
	if init_globals_get_int(st, "indepside-has-ai") == 0 && len(st.sides) > 0 {
		st.sides[0].finished_turn = true
	}
	i: i32 = 1
	use_pri := init_globals_get_int(st, "use-side-priority") != 0
	st.curpriority = 9999
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.ingame { s.everingame = true }
		if use_pri && s.priority < 0 {
			s.priority = i
			i += 1
		}
	}
	if use_pri && len(st.sides) > 0 && st.sides[0].priority < 0 {
		st.sides[0].priority = i
	}
	if use_pri {
		for si := 0; si < len(st.sides); si += 1 {
			s := &st.sides[si]
			if !s.finished_turn && s.priority >= 0 && s.priority < st.curpriority {
				st.curpriority = s.priority
			}
		}
	}
}

i_resolve_side_refs_partial :: proc(st: ^Init_State) {
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.controlled_by_id >= 0 {
			found := init_side_index_by_id(st, s.controlled_by_id)
			s.controlled_by = st.sides[found].id if found >= 0 else -1
		}
	}
}

i_patch_object_references :: proc(st: ^Init_State) {
	i_resolve_side_refs_partial(st)
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].has_player && st.sides[si].player_id >= 0 &&
			i_find_player_index(st, st.sides[si].player_id) < 0 {
			st.sides[si].player_id = -1
			st.sides[si].has_player = false
		}
	}
	for si := 0; si < len(st.sides); si += 1 {
		if st.sides[si].self_unit_id > 0 {
			found := -1
			for u, ui in st.units {
				if u.id == st.sides[si].self_unit_id { found = ui; break }
			}
			st.sides[si].self_unit = i32(found)
		}
	}
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for oi := 0; oi < len(order); oi += 1 {
		idx := int(order[oi])
		if idx < 0 || idx >= len(st.units) { continue }
		u := &st.units[idx]
		if !u.used { continue }
		if !u.alive {
			if i_inside_area(st, u.x, u.y) { i_remove_from_cell_stack(st, idx, u.x, u.y) }
			u.x = -1; u.y = -1; u.occupant = -1
			continue
		}
		if u.transport_ref.kind != .Nil {
			// Resolve by symbol binding, numeric id, name, or symbol.
			ref := ival_clone(u.transport_ref)
			defer ival_destroy(&ref)
			if ref.kind == .Sym {
				ev, bound := init_env_get(st, ref.text)
				if bound && ev.kind != .Nil {
					ival_destroy(&ref)
					ref = ev
				} else {
					ival_destroy(&ev)
				}
			}
			tr := -1
			if n, ok := ival_as_num(ref); ok {
				for i := len(st.units) - 1; i >= 0; i -= 1 {
					uu := &st.units[i]
					if uu.used && uu.alive && uu.id == i32(n) { tr = i; break }
				}
			} else if ref.kind == .Text {
				for i := len(st.units) - 1; i >= 0; i -= 1 {
					uu := &st.units[i]
					if uu.used && uu.alive && uu.name == ref.text { tr = i; break }
				}
			} else if ref.kind == .Sym {
				for i := len(st.units) - 1; i >= 0; i -= 1 {
					uu := &st.units[i]
					if uu.used && uu.sym.kind != .Nil && uu.sym.kind == .Sym &&
						uu.sym.text == ref.text {
						tr = i; break
					}
				}
			}
			if tr >= 0 {
				if int(u.transport_id) != tr {
					if int(u.transport_id) >= 0 { i_unlink_occupant(st, idx) }
					_ = i_enter_transport(st, idx, tr)
				}
			}
		} else {
			if !i_inside_area(st, u.x, u.y) {
				px := u.prevx
				py := u.prevy
				if i_inside_area(st, px, py) {
					ut := int(u.utype)
					if i_type_can_occupy_cell(st, ut, px, py) &&
						i_type_survives_in_cell(st, ut, px, py) {
						_ = i_enter_cell(st, idx, px, py)
					} else {
						// Search for a transport that unit can enter.
						tcur := i_stack_at(st, px, py)
						for tcur >= 0 {
							next := int(st.units[tcur].nexthere)
							if i_unit_trusts_unit(st, tcur, idx) &&
								i_can_occupy_transport(st, ut, tcur) {
								_ = i_enter_transport(st, idx, tcur)
								break
							}
							tcur = next
						}
						if !i_inside_area(st, u.x, u.y) {
							// Load as many units as possible from the cell into this unit.
							order2 := make([dynamic]i32, len(st.unit_order))
							copy(order2[:], st.unit_order[:])
							defer delete(order2)
							for o32 in order2 {
								occ := int(o32)
								if occ < 0 || occ >= len(st.units) || occ == idx { continue }
								ou := &st.units[occ]
								if ou.used && ou.alive &&
									int(ou.transport_id) < 0 &&
									ou.x == px && ou.y == py &&
									i_unit_trusts_unit(st, idx, occ) &&
									i_can_occupy_transport(st, int(ou.utype), idx) {
									i_leave_cell(st, occ)
									_ = i_enter_transport(st, occ, idx)
								}
							}
							_ = i_enter_cell(st, idx, px, py)
						}
					}
					// prevent second entrance
					u.prevx = -1; u.prevy = -1
				} else if !(u.prevx == -1 && u.prevy == -1) {
					if u.cp >= 0 { u.cp = -1 }
				}
			}
		}
		// Keep side numbering above explicitly assigned unit numbers.
		if int(u.side) >= 0 && int(u.side) < len(st.sides) {
			ut := int(u.utype)
			si := int(u.side)
			if ut >= 0 && ut < len(st.sides[si].counts) && u.number > 0 {
				if st.sides[si].counts[ut] < u.number + 1 {
					st.sides[si].counts[ut] = u.number + 1
				}
			}
		}
		if i_hu_completed(st, idx) {
			if !u.act_present && i_can_be_actor(st, idx) {
				u.act_present = true
				ut := int(u.utype)
				acp_def := i32(i_u_prop_int(st, ut, "acp-per-turn"))
				u.acp = acp_def
				u.initacp = acp_def
			} else if u.act_present {
				ut := int(u.utype)
				minacp := i32(i_u_prop_int(st, ut, "acp-min"))
				acpdef := i32(i_u_prop_int(st, ut, "acp-per-turn"))
				if u.acp < minacp { u.acp = acpdef }
				if u.initacp < minacp { u.initacp = acpdef }
			}
			if !u.plan_present {
				i_init_unit_plan(st, idx)
			}
		}
		// Fill in a formation's leader slot and cancel missing leaders.
		if u.plan_present && !ival_is_nil(u.plan_formation) {
			id := i32(m9_goal_arg(u.plan_formation, 0))
			if id > 0 {
				ls := action_find_unit_alive(st, id)
				if ls >= 0 {
					u.plan_funit_id = id
				} else {
					ival_destroy(&u.plan_formation)
					u.plan_formation = ival_nil()
					u.plan_funit_id = -1
				}
			}
		}
	}
	// Propagate cell positions from transports to occupants (possibly nested).
	for pass := 0; pass < 8; pass += 1 {
		changed := false
		for i := 0; i < len(st.units); i += 1 {
			u := &st.units[i]
			if !u.used || !u.alive { continue }
			if u.transport_id >= 0 && int(u.transport_id) < len(st.units) {
				tr := &st.units[u.transport_id]
				if i_inside_area(st, tr.x, tr.y) && (u.x != tr.x || u.y != tr.y) {
					u.x = tr.x
					u.y = tr.y
					changed = true
				}
			}
		}
		if !changed { break }
	}
}

// ---- Globals calculation / trial assignments ----

i_calculate_globals :: proc(st: ^Init_State) {
	sc_finalize_scorekeepers(st)
	if st.area.width <= 0 && st.area.height <= 0 {
		_ = init_set_area_shape(st, 60, 30)
	}
	if st.area.world_circumference == 0 {
		c := max(st.area.width, i32(360))
		init_set_world_circumference(st, c)
	} else {
		// A saved/loaded module calling set_area_shape can change xwrap.
		st.area.xwrap = st.area.world_circumference == st.area.width
	}
	if st.area.sunx < 0 { st.area.sunx = st.area.width / 2 }
	if st.area.suny < 0 { st.area.suny = st.area.halfheight }
	nt := len(st.terrain.rows)
	if nt > 0 {
		st.minelev = i32(i_t_prop_int(st, 0, "elevation-min"))
		st.maxelev = i32(i_t_prop_int(st, 0, "elevation-max"))
		st.mintemp = i32(i_t_prop_int(st, 0, "temperature-min"))
		st.maxtemp = i32(i_t_prop_int(st, 0, "temperature-max"))
		st.minwindforce = i32(i_t_prop_int(st, 0, "wind-force-min"))
		st.maxwindforce = i32(i_t_prop_int(st, 0, "wind-force-max"))
		st.minclouds = i32(i_t_prop_int(st, 0, "clouds-min"))
		st.maxclouds = i32(i_t_prop_int(st, 0, "clouds-max"))
		for t := 0; t < nt; t += 1 {
			lo := i32(i_t_prop_int(st, t, "elevation-min"))
			hi := i32(i_t_prop_int(st, t, "elevation-max"))
			if lo < st.minelev { st.minelev = lo }
			if hi > st.maxelev { st.maxelev = hi }
			tlo := i32(i_t_prop_int(st, t, "temperature-min"))
			thi := i32(i_t_prop_int(st, t, "temperature-max"))
			if tlo < st.mintemp { st.mintemp = tlo }
			if thi > st.maxtemp { st.maxtemp = thi }
			// Preserve historical typo: minimum compared against maxwindforce.
			wmin := i32(i_t_prop_int(st, t, "wind-force-min"))
			wmax := i32(i_t_prop_int(st, t, "wind-force-max"))
			if wmin < st.maxwindforce { st.minwindforce = wmin }
			if wmax > st.maxwindforce { st.maxwindforce = wmax }
			clo := i32(i_t_prop_int(st, t, "clouds-min"))
			chi := i32(i_t_prop_int(st, t, "clouds-max"))
			if clo < st.minclouds { st.minclouds = clo }
			if chi > st.maxclouds { st.maxclouds = chi }
		}
		st.any_elev_variation = st.minelev != st.maxelev
		st.any_temp_variation = st.mintemp != st.maxtemp
		st.any_wind_variation = st.minwindforce != st.maxwindforce
		st.any_wind_variation_in_layer = st.minwindforce != st.maxwindforce
		st.any_clouds = st.minclouds != st.maxclouds
	}
	for si := 0; si < len(st.sides); si += 1 {
		econ_update_canbuild_vector(st, si)
		econ_update_cancarry_vector(st, si)
		if len(st.advances.rows) > 0 {
			econ_update_canresearch_vector(st, si)
		}
	}
}

i_real_side_count :: proc(st: ^Init_State) -> int {
	n := 0
	for s in st.sides { if s.id != 0 { n += 1 } }
	return n
}

i_make_up_a_side :: proc(st: ^Init_State) -> int {
	si := init_side_create(st)
	init_side_fill(st, si, st.side_defaults)
	init_make_up_side_name(st, si)
	init_side_advantage(st, si)
	return si
}

i_interp_scorekeeper :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	pos := 1
	id: i32 = 0
	if items[pos].kind == .Int || items[pos].kind == .Fixed {
		if n, ok := ival_as_num(items[pos]); ok { id = i32(n); pos += 1 }
	}
	idx := -1
	if id > 0 {
		for sk, i in st.scorekeepers { if sk.id == id { idx = i; break } }
	}
	if idx < 0 {
		sk := I_Scorekeeper{
			id = st.next_scorekeeper_id,
			title = strings.clone(""),
			when_val = ival_nil(), who = ival_nil(), knownto = ival_nil(),
			trigger = ival_nil(), body = ival_nil(), notes = ival_nil(),
			triggered = false, keepscore = true, initial = 0, scorenum = -1,
			whomask = -1, knowntomask = -1,
		}
		st.next_scorekeeper_id += 1
		if id > 0 { sk.id = id }
		append(&st.scorekeepers, sk)
		idx = len(st.scorekeepers) - 1
	}
	sk := &st.scorekeepers[idx]
	for pi := pos; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		key := p.list[0].text
		raw := p.list[1] if len(p.list) > 1 else ival_nil()
		switch key {
		case "title":
			if s, ok := ival_as_text(raw); ok {
				if len(sk.title) > 0 { delete(sk.title) }
				sk.title = strings.clone(s)
			}
		case "when": ival_destroy(&sk.when_val); sk.when_val = ival_clone(raw)
		case "applies-to": ival_destroy(&sk.who); sk.who = ival_clone(raw)
		case "known-to": ival_destroy(&sk.knownto); sk.knownto = ival_clone(raw)
		case "trigger": ival_destroy(&sk.trigger); sk.trigger = ival_clone(raw)
		case "do": ival_destroy(&sk.body); sk.body = ival_clone(raw)
		case "notes": ival_destroy(&sk.notes); sk.notes = ival_clone(raw)
		case "triggered":
			ev := init_eval_val(st, raw)
			if n, ok := ival_as_num(ev); ok { sk.triggered = n != 0 }
			ival_destroy(&ev)
		case "keep-score":
			ev := init_eval_val(st, raw)
			if n, ok := ival_as_num(ev); ok { sk.keepscore = n != 0 }
			ival_destroy(&ev)
		case "initial-score":
			ev := init_eval_val(st, raw)
			if n, ok := ival_as_num(ev); ok { sk.initial = n }
			ival_destroy(&ev)
		}
	}
}

i_add_player :: proc(st: ^Init_State) -> int {
	pl := I_Player{
		id = st.next_player_id,
		name = strings.clone(""), configname = strings.clone(""),
		displayname = strings.clone(""), aitypename = strings.clone(""),
		advantage = 0, side_id = -1,
	}
	st.next_player_id += 1
	append(&st.players, pl)
	return len(st.players) - 1
}

i_find_player_index :: proc(st: ^Init_State, id: i32) -> int {
	for pl, i in st.players { if pl.id == id { return i } }
	return -1
}

i_interp_player :: proc(st: ^Init_State, items: []I_Val) {
	if len(items) < 2 { return }
	pos := 1
	id: i32 = -1
	if items[pos].kind != .List {
		if n, ok := ival_as_num(items[pos]); ok { id = i32(n); pos = 2 }
	}
	idx := -1
	if id >= 0 { idx = i_find_player_index(st, id) }
	if idx < 0 {
		idx = i_add_player(st)
		if id >= 0 { st.players[idx].id = id }
	}
	pl := &st.players[idx]
	for pi := pos; pi < len(items); pi += 1 {
		p := items[pi]
		if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
		key := p.list[0].text
		raw := p.list[1] if len(p.list) > 1 else ival_nil()
		switch key {
		case "name", "config-name", "display-name", "ai-type-name":
			sval, ok := ival_as_text(raw)
			if !ok { sval = "" }
			dst: ^string
			switch key {
			case "name": dst = &pl.name
			case "config-name": dst = &pl.configname
			case "display-name": dst = &pl.displayname
			case "ai-type-name": dst = &pl.aitypename
			}
			if len(dst^) > 0 { delete(dst^) }
			dst^ = strings.clone(sval)
		case "initial-advantage":
			if n, ok := ival_as_num(raw); ok { pl.advantage = i32(n) }
		}
	}
}

i_indepside_needed :: proc(st: ^Init_State) -> bool {
	if init_globals_get_int(st, "no-indepside-ingame") != 0 { return false }
	for u in st.units {
		if u.used && int(u.side) == 0 { return true }
	}
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "independent-growth-chance") > 0 { return true }
		if i_u_prop_int(st, u, "independent-near-start") > 0 { return true }
		for t := 0; t < nt; t += 1 {
			if itable_get(st, "independent-density", u, t) > 0 &&
				itable_get(st, "vanishes-on", u, t) == 0 { return true }
		}
	}
	return false
}

i_init_doctrine :: proc(st: ^Init_State, si: int) {
	s := &st.sides[si]
	if s.default_doctrine == 0 {
		idx := i_new_doctrine(st, 0, "")
		s.default_doctrine = st.doctrines[idx].id
	}
	nu := len(st.units_def.rows)
	for len(s.udoctrines) < nu { append(&s.udoctrines, 0) }
	for u := 0; u < nu; u += 1 {
		if s.udoctrines[u] == 0 { s.udoctrines[u] = s.default_doctrine }
	}
}

i_init_side_balance :: proc(st: ^Init_State) {
	for s in st.sides {
		for u := 0; u < len(st.units_def.rows); u += 1 {
			total: i64 = 0
			base := u * 4
			for k := 0; k < 4; k += 1 {
				if base + k < len(s.gaincounts) { total += i64(s.gaincounts[base + k]) }
			}
			if total > 0 { return }
		}
	}
	for u in st.units {
		if !u.used || !u.alive { continue }
		si := int(u.side)
		if si < 0 || si >= len(st.sides) { continue }
		ut := int(u.utype)
		if ut < 0 || ut >= len(st.units_def.rows) { continue }
		gi := ut * 4
		if gi < len(st.sides[si].gaincounts) { st.sides[si].gaincounts[gi] += 1 }
	}
}

i_init_scores :: proc(st: ^Init_State) {
	numscores := 0
	for &sk in st.scorekeepers {
		if sk.keepscore {
			sk.scorenum = i32(numscores)
			numscores += 1
		}
	}
	st.num_sides_originally = 0
	for s in st.sides {
		if s.ingame { st.num_sides_originally += 1 }
	}
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		clear(&s.scores)
		if numscores > 0 {
			for _i := 0; _i < numscores; _i += 1 { append(&s.scores, 0) }
			rawi := 0
			for &sk in st.scorekeepers {
				if !sk.keepscore { continue }
				score := sk.initial
				if rawi < len(s.raw_scores) {
					score = s.raw_scores[rawi]
					rawi += 1
				}
				if int(sk.scorenum) < len(s.scores) { s.scores[sk.scorenum] = score }
			}
		}
	}
}

i_make_trial_assignments :: proc(st: ^Init_State) {
	for si := 0; si < len(st.sides); si += 1 {
		init_side_advantage(st, si)
	}
	sides_min := int(init_globals_get_int(st, "sides-min"))
	sides_max := int(init_globals_get_int(st, "sides-max"))
	sides_wanted := int(init_globals_get_int(st, "sides-wanted"))
	for i_real_side_count(st) < sides_min {
		_ = i_make_up_a_side(st)
	}
	want := min(sides_wanted, sides_max)
	for i_real_side_count(st) < want {
		_ = i_make_up_a_side(st)
	}
	// Keep adding sides if there are unassigned players. Historical code
	// subtracts one from numplayers because of the implied indepside player.
	unassigned_limit := len(st.players) - 1
	if unassigned_limit < 0 { unassigned_limit = 0 }
	for i_real_side_count(st) < min(unassigned_limit, sides_max) {
		_ = i_make_up_a_side(st)
	}
	if !i_indepside_needed(st) {
		if len(st.sides) > 0 { st.sides[0].ingame = false }
	}
	indep_ingame := len(st.sides) > 0 && st.sides[0].ingame
	needed0: i32 = 1 if indep_ingame else 0
	if i32(len(st.players)) < needed0 {
		_ = i_add_player(st)
	}
	if i32(len(st.players)) == needed0 {
		idx := i_add_player(st)
		if len(st.players[idx].displayname) > 0 { delete(st.players[idx].displayname) }
		st.players[idx].displayname = strings.clone("stdio")
	}
	// Prespecified side->player assignments first (historical trial order).
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if !s.has_player || s.player_id < 0 { continue }
		pidx := i_find_player_index(st, s.player_id)
		if pidx < 0 {
			s.has_player = false
			s.player_id = -1
			continue
		}
		pl := &st.players[pidx]
		if pl.side_id < 0 {
			pl.side_id = s.id
			if pl.advantage == 0 { pl.advantage = s.advantage }
		}
	}
	// Assign remaining unassigned players to ingame sides without a player.
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if !s.ingame { continue }
		if s.has_player && s.player_id >= 0 { continue }
		pick := -1
		for pi := 0; pi < len(st.players); pi += 1 {
			if st.players[pi].side_id < 0 { pick = pi; break }
		}
		if pick < 0 { break }
		pid := st.players[pick].id
		st.players[pick].side_id = s.id
		if st.players[pick].advantage == 0 { st.players[pick].advantage = s.advantage }
		s.player_id = pid
		s.has_player = true
	}
	// Add default players for ingame sides with none (separate loop so new
	// player creation does not disturb traversal above).
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if !s.ingame { continue }
		if s.has_player && s.player_id >= 0 { continue }
		idx := i_add_player(st)
		pid := st.players[idx].id
		st.players[idx].side_id = s.id
		if st.players[idx].advantage == 0 { st.players[idx].advantage = s.advantage }
		// Historical default players for unassigned sides are AIs unless
		// -noai was requested (native default trace semantics mirror -noai).
		if st.allow_default_ai && len(st.players[idx].aitypename) == 0 {
			st.players[idx].aitypename = strings.clone("mplayer")
		}
		s.player_id = pid
		s.has_player = true
	}
	// Re-sync player->side for any side that already referenced a player id.
	for si := 0; si < len(st.sides); si += 1 {
		s := &st.sides[si]
		if s.has_player && s.player_id >= 0 {
			pidx := i_find_player_index(st, s.player_id)
			if pidx >= 0 {
				st.players[pidx].side_id = s.id
				if st.players[pidx].advantage == 0 { st.players[pidx].advantage = s.advantage }
			}
		}
	}
	// Indepside AI setup.
	if indep_ingame && len(st.sides) > 0 {
		s0 := &st.sides[0]
		pidx := i_find_player_index(st, s0.player_id)
		if pidx >= 0 {
			pl := &st.players[pidx]
			if len(pl.aitypename) == 0 && init_globals_get_int(st, "indepside-has-ai") != 0 {
				if len(pl.aitypename) > 0 { delete(pl.aitypename) }
				pl.aitypename = strings.clone("mplayer")
			}
			if len(pl.aitypename) > 0 && s0.emblemname == "none" {
				if len(s0.emblemname) > 0 { delete(s0.emblemname) }
				s0.emblemname = strings.clone("flag-pirate")
			}
		}
	}
	// Historical assign_players_to_sides clamps player advantages to the
	// assigned side's allowed range.
	for &pl in st.players {
		if pl.side_id < 0 { continue }
		si := init_side_index_by_id(st, pl.side_id)
		if si < 0 { continue }
		s := &st.sides[si]
		if pl.advantage < s.minadvantage { pl.advantage = s.minadvantage }
		if pl.advantage > s.maxadvantage { pl.advantage = s.maxadvantage }
	}
	// Historical init_ui disables autofinish for sides with a display.
	for si := 0; si < len(st.sides); si += 1 {
		st.sides[si].autofinish = !sc_side_has_display(st, si)
	}
}

init_load_extra_module_from_root :: proc(st: ^Init_State, name: string) -> bool {
	for m in st.loaded_modules {
		if m == name { return false }
	}
	// Mark loaded.
	append(&st.loaded_modules, strings.clone(name))
	base := name
	base_owned := false
	if os.ext(base) == "" {
		base = fmt.aprintf("%s.g", name)
		base_owned = true
	}
	path, _ := os.join_path({st.root_dir, base}, context.allocator)
	if base_owned { delete(base) }
	if !os.exists(path) { delete(path); return false }
	parsed := gdl.parse_file(path)
	defer gdl.parsed_source_destroy(&parsed)
	delete(path)
	if len(parsed.diagnostics) > 0 { return false }
	for e in parsed.exprs {
		v := ival_from_expr(e)
		init_process_form(st, v)
		ival_destroy(&v)
	}
	return true
}


init_loaded_has :: proc(st: ^Init_State, name: string) -> bool {
	for m in st.loaded_modules { if m == name { return true } }
	return false
}

init_load_default_game :: proc(st: ^Init_State) {
	if init_loaded_has(st, "standard") || len(st.units_def.rows) > 0 { return }
	path, _ := os.join_path({st.root_dir, "standard.g"}, context.allocator)
	if !os.exists(path) {
		alt, _ := os.join_path({st.root_dir, "bitrot", "standard.g"}, context.allocator)
		delete(path); path = alt
	}
	if !os.exists(path) { delete(path); return }
	res := load_historical_forms(st.root_dir, path, nil, nil, false, {}, false)
	defer init_load_result_destroy(&res)
	delete(path)
	for name in res.names {
		if !init_loaded_has(st, name) { append(&st.loaded_modules, strings.clone(name)) }
	}
	for f in res.forms {
		v := ival_from_expr(f)
		init_process_form(st, v)
		ival_destroy(&v)
	}
}

init_process_form :: proc(st: ^Init_State, form: I_Val) {
	if form.kind != .List || len(form.list) == 0 { return }
	items := form.list[:]
	head := ""
	head_is_sym := false
	if items[0].kind == .Sym {
		head = items[0].text
		head_is_sym = true
	}
	if !head_is_sym {
		// Try bound type or named unit.
		if items[0].kind == .Text || items[0].kind == .Int || items[0].kind == .Fixed {
			init_interp_unit_call(st, items)
		}
		return
	}
	switch head {
	case "game-module":
		gm_name := ""
		if len(items) > 1 {
			if s, ok := ival_as_text(items[1]); ok { gm_name = s }
		}
		is_root_decl := len(gm_name) > 0 &&
			(len(st.loaded_modules) == 0 || gm_name == st.loaded_modules[0])
		if is_root_decl {
			if len(st.module) > 0 { delete(st.module) }
			st.module = strings.clone(gm_name)
		}
		if is_root_decl {
		for pi := 2; pi < len(items); pi += 1 {
			p := items[pi]
			if p.kind != .List || len(p.list) < 1 || p.list[0].kind != .Sym { continue }
			key := p.list[0].text
			switch key {
			case "title":
				if len(p.list) > 1 {
					if s, ok := ival_as_text(p.list[1]); ok {
						if len(st.title) > 0 { delete(st.title) }
						st.title = strings.clone(s)
					}
				}
			case "blurb":
				if len(p.list) > 1 {
					if s, ok := ival_as_text(p.list[1]); ok {
						if len(st.blurb) > 0 { delete(st.blurb) }
						st.blurb = strings.clone(s)
					}
				}
			case "version":
				if len(p.list) > 1 {
					if s, ok := ival_as_text(p.list[1]); ok {
						if len(st.version) > 0 { delete(st.version) }
						st.version = strings.clone(s)
					}
				}
			case "genre":
				if len(p.list) > 1 {
					if s, ok := ival_as_text(p.list[1]); ok {
						if len(st.genre) > 0 { delete(st.genre) }
						st.genre = strings.clone(s)
					}
				}
			case "base-module":
				if len(p.list) > 1 {
					if s, ok := ival_as_text(p.list[1]); ok {
						init_load_extra_module_from_root(st, s)
					}
				}
			}
		}
		}
	case "unit-type": init_interp_utype(st, items)
	case "material-type": init_interp_mtype(st, items)
	case "terrain-type": init_interp_ttype(st, items)
	case "advance-type": init_interp_atype(st, items)
	case "table": init_interp_table(st, items)
	case "define": init_interp_variable(st, items, true)
	case "set": init_interp_variable(st, items, false)
	case "undefine":
		if len(items) > 1 {
			if s, ok := ival_as_text(items[1]); ok { init_env_unbind(st, s) }
		}
	case "add": init_add_properties(st, items)
	case "world": init_interp_world(st, items)
	case "area": init_interp_area(st, items)
	case "side": init_interp_side(st, items)
	case "side-defaults":
		ival_destroy(&st.side_defaults)
		nv := ival_list()
		for j := 1; j < len(items); j += 1 { append(&nv.list, ival_clone(items[j])) }
		st.side_defaults = nv
	case "independent-units": init_interp_side_indep(st, items)
	case "unit":
		if len(st.units_def.rows) == 0 { init_load_default_game(st) }
		init_interp_unit_call(st, items[1:])
	case "unit-defaults": init_interp_unit_defaults(st, items)
	case "namer": init_interp_namer(st, items)
	case "scorekeeper": i_interp_scorekeeper(st, items)
	case "doctrine": i_interp_doctrine(st, items)
	case "player": i_interp_player(st, items)
	case "evt": i_interp_history(st, items)
	case "exu": i_interp_past_unit(st, items)
	case "agreement", "imf", "print",
		"if", "else", "end-if", "include":
		// Retained or skipped for now; snapshot state is unaffected.
	case "__check_validity":
		i_resolve_side_refs_partial(st)
	case "__world-size":
		w: i64 = 60; h: i64 = 30; c: i64 = 360
		if len(items) > 1 { if n, ok := ival_as_num(items[1]); ok { w = n } }
		if len(items) > 2 { if n, ok := ival_as_num(items[2]); ok { h = n } }
		if len(items) > 3 { if n, ok := ival_as_num(items[3]); ok { c = n } }
		if w > 0 && h > 0 { _ = init_set_area_shape(st, i32(w), i32(h)) }
		init_set_world_circumference(st, i32(c))
	case:
		if len(st.units_def.rows) == 0 { init_load_default_game(st) }
		ut := init_utype_from_symbol(st, head)
		if ut >= 0 || init_utype_from_name(st, head) >= 0 {
			init_interp_unit_call(st, items)
		}
	}
}


// ---- Initial view computation and RNG parity (side.c/init.c) ----

i_sim_cell_index :: proc(st: ^Init_State, x, y: i32) -> int {
	return i_cell_index(st, x, y)
}

i_sim_cover_at :: proc(sim: ^View_Sim, st: ^Init_State, side: int, x, y: i32) -> i32 {
	if side < 0 || side >= len(sim.cover) || !i_in_area(st, x, y) { return 0 }
	idx := i_sim_cell_index(st, x, y)
	if idx < 0 || idx >= len(sim.cover[side]) { return 0 }
	return i32(sim.cover[side][idx])
}

i_sim_set_cover :: proc(sim: ^View_Sim, st: ^Init_State, side: int, x, y: i32, v: i32) {
	if side < 0 || side >= len(sim.cover) || !i_in_area(st, x, y) { return }
	idx := i_sim_cell_index(st, x, y)
	if idx >= 0 && idx < len(sim.cover[side]) { sim.cover[side][idx] = i16(v) }
}

i_sim_add_cover :: proc(sim: ^View_Sim, st: ^Init_State, side: int, x, y: i32, v: i32) {
	if side < 0 || side >= len(sim.cover) || !i_in_area(st, x, y) { return }
	idx := i_sim_cell_index(st, x, y)
	if idx >= 0 && idx < len(sim.cover[side]) { sim.cover[side][idx] += i16(v) }
}

i_sim_terrain_known :: proc(sim: ^View_Sim, st: ^Init_State, side: int, x, y: i32) -> bool {
	if !i_in_area(st, x, y) { return false }
	if sim.see_all { return true }
	if side < 0 || side >= len(st.sides) { return false }
	return i_terrain_view_val(st, side, x, y) != 0
}

i_sim_set_terrain_known :: proc(sim: ^View_Sim, st: ^Init_State, side: int, x, y: i32) {
	if !i_in_area(st, x, y) { return }
	if side < 0 || side >= len(st.sides) { return }
	i_set_tview_val(st, sim, side, x, y, i_terrain_at(st, x, y) + 1)
}

i_sim_checked_elev :: proc(st: ^Init_State, x, y: i32) -> i32 {
	if st.elev_def { return i_elev_at(st, x, y) }
	return 0
}

i_sim_unit_alt :: proc(u: ^I_Unit) -> i32 {
	if (u.z & 1) == 0 { return u.z >> 1 }
	return 0
}

i_sim_see_unit_utypes :: proc(st: ^Init_State, seer: int, tosee: int, dist: i32) -> i32 {
	// Mirrors see_chance(u, u2, dist) helper.
	vr := i32(i_u_prop_int(st, seer, "vision-range"))
	if vr < dist { return 0 }
	if i_u_prop_int(st, tosee, "see-always") != 0 { return 100 }
	if dist == 0 { return itable_get(st, "see-chance-at", seer, tosee) }
	if dist == 1 { return itable_get(st, "see-chance-adjacent", seer, tosee) }
	return itable_get(st, "see-chance", seer, tosee)
}

i_world_distance :: proc(st: ^Init_State, x1, y1, x2, y2: i32) -> i32 {
	circ := st.area.world_circumference
	dx := x2 - x1
	dy := y2 - y1
	if dx < 0 {
		if dx < -(circ / 2) { dx += circ }
	} else if dx > circ / 2 { dx -= circ }
	if dx >= 0 {
		if dy >= 0 { return dx + dy }
		if -dy <= dx { return dx }
		return -dy
	}
	if dy <= 0 { return -(dx + dy) }
	if dy <= -dx { return -dx }
	return dy
}

i_sim_night_at :: proc(st: ^Init_State, x, y: i32) -> bool {
	if !st.daynight { return false }
	d := i_world_distance(st, x, y, st.sunx, st.suny)
	return !(d < st.area.daylight_width || d < st.area.twilight_width)
}

i_lighting_at :: proc(st: ^Init_State, x, y, snx, sny: i32) -> i32 {
	d := i_world_distance(st, x, y, snx, sny)
	if d < st.area.daylight_width { return 2 }
	if d < st.area.twilight_width { return 1 }
	return 0
}

i_sim_see_chance :: proc(st: ^Init_State, sim: ^View_Sim, seer_slot: int, tosee_slot: int) -> i32 {
	seer := &st.units[seer_slot]
	tosee := &st.units[tosee_slot]
	sside := int(seer.side)
	tv := i_terrain_view_val(st, sside, tosee.x, tosee.y)
	if tv == 0 { return 0 }
	t := int(tv - 1)
	tu := int(tosee.utype)
	if itable_get(st, "visibility", tu, t) <= 0 { return 0 }
	if len(st.aux) > 0 {
		for ta := 0; ta < len(st.aux); ta += 1 {
			if i_aux_defined(st, ta) && i_aux_at(st, tosee.x, tosee.y, ta) != 0 &&
				itable_get(st, "visibility", tu, ta) <= 0 {
				return 0
			}
		}
	}
	su := int(seer.utype)
	if seer.transport_id >= 0 && int(seer.transport_id) < len(st.units) {
		tr := &st.units[seer.transport_id]
		if itable_get(st, "occupant-vision", su, int(tr.utype)) == 0 { return 0 }
	}
	dist := i_distance(st, seer.x, seer.y, tosee.x, tosee.y)
	chance := i32(i_sim_see_unit_utypes(st, su, tu, dist))
	chance = (chance * i32(itable_get(st, "visibility", tu, t))) / 100
	if len(st.aux) > 0 {
		for ta := 0; ta < len(st.aux); ta += 1 {
			if i_aux_defined(st, ta) && i_aux_at(st, tosee.x, tosee.y, ta) != 0 {
				chance = (chance * i32(itable_get(st, "visibility", tu, ta))) / 100
			}
		}
	}
	if seer.transport_id >= 0 && int(seer.transport_id) < len(st.units) {
		tr := &st.units[seer.transport_id]
		chance = (chance * i32(itable_get(st, "occupant-vision", su, int(tr.utype)))) / 100
	}
	if i_sim_night_at(st, tosee.x, tosee.y) {
		eff := i32(itable_get(st, "vision-night-effect", su, t))
		vr := i32(i_u_prop_int(st, su, "vision-range"))
		if (eff * vr) / 100 < dist { chance = 0 }
	}
	return chance
}

i_sim_see_unit :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	seer_slot: int,
	tosee_slot: int,
	mistakes: ^[dynamic]bool,
	numseers: ^i32,
) -> bool {
	if seer_slot == tosee_slot { return false }
	if st.units[seer_slot].side == st.units[tosee_slot].side { return false }
	su := int(st.units[seer_slot].utype)
	tu := int(st.units[tosee_slot].utype)
	dist := i_distance(st, st.units[tosee_slot].x, st.units[tosee_slot].y,
		st.units[seer_slot].x, st.units[seer_slot].y)
	chance := i_sim_see_chance(st, sim, seer_slot, tosee_slot)
	if init_rng_probability(st, i32(chance)) {
		mis := false
		if itable_get(st, "see-mistake-range-min", su, tu) <= dist &&
			itable_get(st, "see-mistake-chance", su, tu) > 0 {
			if init_rng_xrandom(st, 10000) < itable_get(st, "see-mistake-chance", su, tu) {
				mis = true
			}
		}
		append(mistakes, mis)
		numseers^ += 1
		return true
	}
	return false
}

i_sim_side_occs_see_unit :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	x, y: i32,
	target_slot: int,
	transport_slot: int,
	mistakes: ^[dynamic]bool,
	numseers: ^i32,
) {
	if transport_slot < 0 || transport_slot >= len(st.units) { return }
	transport := &st.units[transport_slot]
	occ := int(transport.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		seer := &st.units[occ]
		if !i_hu_in_play(st, occ) { occ = next; continue }
		if seer.side != transport.side { occ = next; continue }
		if seer.occupant >= 0 {
			i_sim_side_occs_see_unit(st, sim, x, y, target_slot, occ, mistakes, numseers)
		}
		_ = i_sim_see_unit(st, sim, occ, target_slot, mistakes, numseers)
		if numseers^ >= i_sim_cover_at(sim, st, int(transport.side), x, y) { break }
		occ = next
	}
}

i_sim_side_ustack_see_unit :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	side: int,
	x, y: i32,
	target_slot: int,
	mistakes: ^[dynamic]bool,
	numseers: ^i32,
) {
	if i_stack_at(st, x, y) < 0 { return }
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if i_hu_in_play(st, cur) && int(st.units[cur].side) == side {
			// Occupants see before transport itself.
			if i_sim_has_occupants(st, cur) {
				i_sim_side_occs_see_unit(st, sim, x, y, target_slot, cur, mistakes, numseers)
			}
			_ = i_sim_see_unit(st, sim, cur, target_slot, mistakes, numseers)
			if numseers^ >= i_sim_cover_at(sim, st, side, x, y) { break }
		}
		cur = next
	}
}

i_sim_has_occupants :: proc(st: ^Init_State, transport_slot: int) -> bool {
	if transport_slot < 0 || transport_slot >= len(st.units) { return false }
	return st.units[transport_slot].occupant >= 0
}

i_sim_limited_search_around :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	side: int,
	x0, y0, range_in: i32,
	target_slot: int,
	mistakes: ^[dynamic]bool,
	numseers: ^i32,
	rsltlimit: i32,
) {
	area := &st.area
	range := max(min(range_in, area.width), min(range_in, area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= range {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for j := i32(0); j < dist; j += 1 {
				dir2 := ((dir + clockwise + 3) % NUMDIRS + NUMDIRS) % NUMDIRS
				x := x1 + j * DIRX[dir2]
				y := y1 + j * DIRY[dir2]
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) {
					i_sim_side_ustack_see_unit(st, sim, side, xw, y, target_slot, mistakes, numseers)
					if numseers^ >= rsltlimit { return }
				}
			}
		}
		dist += 1
	}
}

i_sim_side_sees_unit :: proc(st: ^Init_State, sim: ^View_Sim, side: int, target_slot: int) -> bool {
	if side < 0 || side >= len(st.sides) { return false }
	if target_slot < 0 || target_slot >= len(st.units) { return false }
	u := &st.units[target_slot]
	if sim.see_all || sim.show_all { return true }
	if i_u_prop_int(st, int(u.utype), "see-always") != 0 &&
		i_inside_area(st, u.x, u.y) &&
		i_sim_terrain_known(sim, st, side, u.x, u.y) {
		return true
	}
	if i_side_controls_side(st, side, int(u.side)) { return true }
	if i_trusted_side(st, int(u.side), side) { return true }
	if st.endofgame { return true }
	if sim.people_always_see && st.people_def && i_people_side_at(st, u.x, u.y) == i8(st.sides[side].id) {
		return true
	}
	return false
}

i_sim_see_cell :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x, y: i32) -> bool {
	if !i_in_area(st, x, y) { return false }
	rslt := false
	if i_sim_cover_at(sim, st, side, x, y) <= 0 { return false }
	curview := i_terrain_view_val(st, side, x, y)
	if curview == 0 || !sim.see_terrain_always {
		i_set_tview_val(st, sim, side, x, y, i_terrain_at(st, x, y) + 1)
		if !sim.see_terrain_always {
			i_set_tview_date(st, side, x, y, i_view_turn(st))
		}
		if sim.see_all {
			i_sim_add_cover(sim, st, side, x, y, 1)
		} else {
			cur := i_stack_at(st, x, y)
			for cur >= 0 {
				if i_u_prop_int(st, int(st.units[cur].utype), "see-always") != 0 {
					i_sim_add_cover(sim, st, side, x, y, 1)
					break
				}
				cur = int(st.units[cur].nexthere)
			}
		}
	}
	if sim.any_material_views {
		_ = i_sim_see_materials(st, sim, side, x, y)
	}
	if st.temps_def || st.clouds_def || st.winds_def {
		_ = i_sim_see_weather(st, sim, side, x, y)
	}
	// Flush invalid top-level unit views in this cell.
	for {
		domore := false
		uv := i_uv_first_at(st, side, x, y)
		for uv >= 0 {
			v := &st.sides[side].unit_views[uv]
			uslot := i_uv_view_unit_slot(st, side, uv)
			bad := false
			if uslot < 0 { bad = true }
			else {
				u := &st.units[uslot]
				if v.x != u.x || v.y != u.y { bad = true }
				if v.transport >= 0 {
					if int(u.transport_id) < 0 { bad = true }
					else if v.transport >= len(st.sides[side].unit_views) ||
						st.sides[side].unit_views[v.transport].uid != st.units[int(u.transport_id)].id { bad = true }
				}
				if !bad && i_u_prop_int(st, int(v.utype), "see-always") == 0 && v.date < i_view_turn(st) {
					bad = true
				}
			}
			if bad {
				if i_uv_remove(st, side, uv) { domore = true }
				break
			}
			uv = i_uv_next_top(st, side, uv, x, y)
		}
		if !domore { break }
	}
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		target := cur
		if i_hu_in_play(st, target) {
			if i_sim_side_sees_unit(st, sim, side, target) {
				_, _ = i_uv_add(st, sim, side, target)
				rslt = true
			} else {
				cellcover := i_sim_cover_at(sim, st, side, x, y)
				mistakes := make([dynamic]bool)
				defer delete(mistakes)
				numseers: i32 = 0
				if cellcover > 0 {
					i_sim_side_ustack_see_unit(st, sim, side, x, y, target, &mistakes, &numseers)
				}
				if numseers < cellcover && sim.max_see_range > 0 {
					i_sim_limited_search_around(st, sim, side, x, y, sim.max_see_range,
						target, &mistakes, &numseers, cellcover)
				}
				if numseers > 0 { rslt = true }
				seenclearly := false
				for i := 0; i < len(mistakes); i += 1 {
					if mistakes[i] { continue }
					_, _ = i_uv_add(st, sim, side, target)
					seenclearly = true
					break
				}
				if !seenclearly {
					for i := 0; i < len(mistakes); i += 1 {
						if seenclearly { break }
						uv, nonnull := i_uv_add(st, sim, side, target)
						if nonnull {
							// seers[xrandom(numseers)].seer
							_ = init_rng_xrandom(st, numseers)
							i_uv_mistake(st, side, uv)
							break
						}
					}
				}
			}
		}
		cur = next
	}
	// Populations in the cell may see something on their own.
	if !sim.people_always_see && sim.any_people_see_chances && st.people_def &&
		i_people_side_at(st, x, y) == i8(st.sides[side].id) &&
		i_any_cell_materials_defined(st) {
		cur = i_stack_at(st, x, y)
		for cur >= 0 {
			next := int(st.units[cur].nexthere)
			ut := int(st.units[cur].utype)
			nm := len(st.materials.rows)
			for m := 0; m < nm; m += 1 {
				if i_material_cell_defined(st, m) && i_material_at(st, x, y, m) > 0 {
					chance := itable_get(st, "people-see-chance", ut, m)
					if init_rng_probability(st, chance) {
						_, _ = i_uv_add(st, sim, side, cur)
						break
					}
				}
			}
			cur = next
		}
	}
	return rslt
}

i_any_cell_materials_defined :: proc(st: ^Init_State) -> bool {
	for m := 0; m < len(st.material_cells); m += 1 {
		if len(st.material_cells[m]) > 0 { return true }
	}
	return false
}

i_sim_all_see_occupy :: proc(st: ^Init_State, sim: ^View_Sim, unit_slot: int, x, y: i32, inopen: bool) {
	i_sim_all_see_occupy_exact(st, sim, unit_slot, x, y, inopen)
}
i_sim_side_tracking_unit :: proc(st: ^Init_State, side: int, slot: int) -> bool {
	if side < 0 || side >= len(st.sides) || slot < 0 || slot >= len(st.units) { return false }
	sid := st.sides[side].id
	if sid < 0 || sid >= 32 { return false }
	return (st.units[slot].tracking & (i32(1) << u32(sid))) != 0
}

i_sim_all_see_leave :: proc(st: ^Init_State, sim: ^View_Sim, unit_slot: int, x, y: i32, inopen: bool) {
	i_sim_all_see_leave_exact(st, sim, unit_slot, x, y, inopen)
}
i_sim_init_view_cell :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x, y: i32) {
	if !i_in_area(st, x, y) { return }
	i_set_tview_val(st, sim, side, x, y, i_terrain_at(st, x, y) + 1)
	if i_sim_cover_at(sim, st, side, x, y) > 0 { return }
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		if i_hu_in_play(st, cur) {
			ut := int(st.units[cur].utype)
			if i_u_prop_int(st, ut, "see-always") != 0 {
				i_sim_see_exact(st, sim, side, x, y)
				i_sim_set_cover(sim, st, side, x, y, 1)
				return
			}
			if !st.sides[side].unit_view_restored {
				chance: i64 = 0
				if int(st.units[cur].side) == 0 {
					chance = i_u_prop_int(st, ut, "already-seen-independent")
				} else {
					chance = i_u_prop_int(st, ut, "already-seen")
				}
				side_already := i32(-1)
				if int(st.units[cur].side) == 0 {
					if len(st.sides[side].already_seen_indep) > ut {
						side_already = st.sides[side].already_seen_indep[ut]
					}
				} else {
					if len(st.sides[side].already_seen) > ut {
						side_already = st.sides[side].already_seen[ut]
					}
				}
				if side_already >= 0 { chance = i64(side_already) }
				if init_rng_probability(st, i32(chance)) {
					_, _ = i_uv_add(st, sim, side, cur)
				}
			}
		}
		cur = next
	}
	if st.winds_def {
		s := &st.sides[side]
		if side >= 0 && side < len(st.sides) && len(s.windview) > 0 {
			idx := i_cell_index(st, x, y)
			if idx >= 0 && idx < len(s.windview) { s.windview[idx] = i16(i_raw_wind_at(st, x, y)) }
		}
	}
}
i_sim_calc_vis_layer :: proc(
	st: ^Init_State,
	tmp: ^[dynamic]i32,
	cx, cy, nz, r: i32,
) {
	// apply_to_area then rings for LOS visibility elevation (flat/general).
	if r < 0 { return }
	// init_visible_elevation over the area.
	y1 := cy - r
	y2 := cy + r
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := cx - (y < cy ? (y - y1) : r)
			x2 := cx + (y > cy ? (y2 - y) : r)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					idx := i_f_lidx(st, x, y)
					if idx >= 0 && idx < len(tmp^) {
						tmp^[idx] = i_sim_checked_elev(st, x, y) - nz
					}
				}
			}
		}
	}
	cellwid := st.area.cellwidth
	if cellwid <= 0 { cellwid = 1 }
	for rr := i32(2); rr <= r; rr += 1 {
		// apply_to_ring(cx, cy, rr, rr, calc_visible_elevation)
		y1r := cy - rr
		y2r := cy + rr
		for y := y1r; y <= y2r; y += 1 {
			if i_between(1, y, st.area.height - 2) {
				x1 := cx - (y < cy ? (y - y1r) : rr)
				x2 := cx + (y > cy ? (y2r - y) : rr)
				for x := x1; x <= x2; x += 1 {
					if i_in_area(st, x, y) && i_distance(st, x, y, cx, cy) >= rr {
						idx := i_f_lidx(st, x, y)
						if idx < 0 || idx >= len(tmp^) { continue }
						elev := i_sim_checked_elev(st, x, y)
						dist := i_distance(st, x, y, cx, cy)
						adjelev: i32 = 9999
						for dir := i32(0); dir < NUMDIRS; dir += 1 {
							ox, oy, ok := i_point_in_dir(st, x, y, dir)
							if ok {
								dist1 := i_distance(st, ox, oy, cx, cy)
								if dist1 < dist {
									ni := i_f_lidx(st, ox, oy)
									if ni < 0 || ni >= len(tmp^) { continue }
									tmpa := tmp^[ni]
									tmpa = (tmpa * dist * cellwid) / (dist1 * cellwid)
									tmpb := i_sim_checked_elev(st, ox, oy) +
										i32(i_t_prop_int(st, int(i_terrain_at(st, ox, oy)), "thickness")) - nz
									tmpb = (tmpb * dist * cellwid) / (dist1 * cellwid)
									tv := max(tmpa, tmpb)
									adjelev = min(adjelev, tv + nz)
								}
							}
						}
						viselev := max(adjelev, elev)
						tmp^[idx] = viselev - nz
					}
				}
			}
		}
	}
}

i_sim_react_to_seen_unit :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	side: int,
	unit_slot: int,
	x, y: i32,
) {
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	unit := &st.units[unit_slot]
	if !unit.plan_present { return }
	if init_globals_get_int(st, "see-all") != 0 {
		eunit_slot := i_stack_at(st, x, y)
		if eunit_slot >= 0 {
			es := int(st.units[eunit_slot].side)
			if !i_sim_allied_side(st, es, side) {
				ph_selectively_wake_unit(st, unit_slot, true, false)
			}
		}
	} else if side >= 0 && side < len(sim.cover) {
		uv := i_uv_first_at(st, side, x, y)
		if uv >= 0 {
			v := &st.sides[side].unit_views[uv]
			es := i_sim_side_slot_by_id(st, v.siden)
			if !i_sim_allied_side(st, es, side) {
				ph_selectively_wake_unit(st, unit_slot, true, false)
			}
		}
	}
}

i_sim_side_slot_by_id :: proc(st: ^Init_State, sid: i32) -> int {
	for s, i in st.sides {
		if s.id == sid { return i }
	}
	return -1
}

i_sim_allied_side :: proc(st: ^Init_State, a, b: int) -> bool {
	if a < 0 || a >= len(st.sides) || b < 0 || b >= len(st.sides) {
		return a == b && a >= 0 && a < len(st.sides)
	}
	return i_trusted_side(st, a, b)
}

i_sim_enemy_side :: proc(st: ^Init_State, a, b: int) -> bool {
	return !i_sim_allied_side(st, a, b)
}

i_sim_cover_area_1 :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	side: int,
	unit_slot: int,
	x0, y0, nx, ny: i32,
) {
	u := &st.units[unit_slot]
	ut := int(u.utype)
	if !i_hu_completed(st, unit_slot) { return }
	if side < 0 || side >= len(sim.cover) || side >= len(sim.side_has_view) || !sim.side_has_view[side] { return }
	range0 := i32(i_u_prop_int(st, ut, "vision-range"))
	nrange := range0
	if i_in_area(st, x0, y0) {
		if i_sim_night_at(st, x0, y0) {
			range0 = (range0 * itable_get(st, "vision-night-effect", ut,
				int(i_terrain_at(st, x0, y0)))) / 100
		}
	} else {
		range0 = 0
	}
	if i_in_area(st, nx, ny) {
		if i_sim_night_at(st, nx, ny) {
			nrange = (nrange * itable_get(st, "vision-night-effect", ut,
				int(i_terrain_at(st, nx, ny)))) / 100
		}
	} else {
		nrange = 0
	}
	range := max(range0, nrange)
	// Union bounds.
	ymin: i32 = 0; ymax: i32 = 0
	xmin: i32 = 0; xmax: i32 = 0
	if y0 >= 0 {
		if ny >= 0 { ymin = min(y0, ny); ymax = max(y0, ny) }
		else { ymin = y0; ymax = y0 }
	} else if ny >= 0 { ymin = ny; ymax = ny }
	if x0 >= 0 {
		if nx >= 0 { xmin = min(x0, nx); xmax = max(x0, nx) }
		else { xmin = x0; xmax = x0 }
	} else if nx >= 0 { xmin = nx; xmax = nx }

	// Scratch arrays ensure full size.
	n := i_cell_count(st)
	if len(sim.tmp1) < n {
		resize(&sim.tmp1, n)
		resize(&sim.tmp2, n)
		resize(&sim.tmp3, n)
	}
	// Copy current coverage into tmp1 over bounding box.
	y1c := max(ymin - range, 0)
	y2c := min(ymax + range, st.area.height - 1)
	for y := y1c; y <= y2c; y += 1 {
		x1c := xmin - range
		x2c := xmax + range
		for x := x1c; x <= x2c; x += 1 {
			if i_in_area(st, x, y) {
				idx := i_f_lidx(st, x, y)
				if idx >= 0 { sim.tmp1[idx] = i_sim_cover_at(sim, st, side, x, y) }
			}
		}
	}
	los := i_u_prop_int(st, ut, "can-see-behind") == 0
	tmpz0: i32 = 0
	tmpnz: i32 = 0
	if los {
		if i_in_area(st, x0, y0) {
			tmpz0 = i_sim_checked_elev(st, x0, y0) + i_sim_unit_alt(u) +
				itable_get(st, "eye-height", ut, int(i_terrain_at(st, x0, y0)))
			i_sim_calc_vis_layer(st, &sim.tmp2, x0, y0, tmpz0, range0)
		}
		if i_in_area(st, nx, ny) {
			tmpnz = i_sim_checked_elev(st, nx, ny) + i_sim_unit_alt(u) +
				itable_get(st, "eye-height", ut, int(i_terrain_at(st, nx, ny)))
			i_sim_calc_vis_layer(st, &sim.tmp3, nx, ny, tmpnz, nrange)
		}
	}
	// Decrement old location.
	if i_in_area(st, x0, y0) {
		yy1 := y0 - range0
		yy2 := y0 + range0
		ly1 := max(yy1, 0)
		ly2 := min(yy2, st.area.height - 1)
		for y := ly1; y <= ly2; y += 1 {
			x1 := x0 - (y < y0 ? (y - yy1) : range0)
			x2 := x0 + (y > y0 ? (yy2 - y) : range0)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					idx := i_f_lidx(st, x, y)
					if idx < 0 { continue }
					t := int(i_terrain_at(st, x, y))
					thick := i32(i_t_prop_int(st, t, "thickness"))
					if !los || (sim.tmp2[idx] + tmpz0 <= i_sim_checked_elev(st, x, y) + thick) {
						sim.tmp1[idx] -= 1
					}
				}
			}
		}
	}
	// Increment new location.
	if i_in_area(st, nx, ny) {
		yy1 := ny - nrange
		yy2 := ny + nrange
		ly1 := max(yy1, 0)
		ly2 := min(yy2, st.area.height - 1)
		for y := ly1; y <= ly2; y += 1 {
			x1 := nx - (y < ny ? (y - yy1) : nrange)
			x2 := nx + (y > ny ? (yy2 - y) : nrange)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					idx := i_f_lidx(st, x, y)
					if idx < 0 { continue }
					t := int(i_terrain_at(st, x, y))
					thick := i32(i_t_prop_int(st, t, "thickness"))
					if !los || (sim.tmp3[idx] + tmpnz <= i_sim_checked_elev(st, x, y) + thick) {
						sim.tmp1[idx] += 1
					}
				}
			}
		}
	}
	// Update actual coverage and call see_cell where coverage grows.
	ly1 := max(ymin - range, 0)
	ly2 := min(ymax + range, st.area.height - 1)
	for y := ly1; y <= ly2; y += 1 {
		x1 := xmin - range
		x2 := xmax + range
		for x := x1; x <= x2; x += 1 {
			if i_in_area(st, x, y) {
				idx := i_f_lidx(st, x, y)
				if idx < 0 { continue }
				oldcov := i_sim_cover_at(sim, st, side, x, y)
				newcov := sim.tmp1[idx]
				if newcov != oldcov {
					i_sim_set_cover(sim, st, side, x, y, newcov)
					if sim.suppress_see_cell {
						continue
					}
					if newcov > oldcov {
						if i_sim_see_cell(st, sim, side, x, y) && !sim.suppress_see_wakeup {
							i_sim_react_to_seen_unit(st, sim, side, unit_slot, x, y)
						}
					}
				}
			}
		}
	}
}

i_sim_cover_area :: proc(
	st: ^Init_State,
	sim: ^View_Sim,
	source_side: int,
	unit_slot: int,
	oldtransport: int,
	x0, y0, nx, ny: i32,
) {
	if source_side < 0 || source_side >= len(st.sides) { return }
	if unit_slot < 0 || unit_slot >= len(st.units) { return }
	u := &st.units[unit_slot]
	if !u.used || !u.alive { return }
	if oldtransport >= 0 {
		if oldtransport >= len(st.units) { return }
		if itable_get(st, "occupant-vision", int(u.utype), int(st.units[oldtransport].utype)) <= 0 {
			return
		}
	}
	if st.sides[source_side].ingame {
		for s2 := 0; s2 < len(st.sides); s2 += 1 {
			if (i_trusted_side(st, source_side, s2) || sim.see_all) &&
				s2 < len(sim.side_has_view) && sim.side_has_view[s2] {
				i_sim_cover_area_1(st, sim, s2, unit_slot, x0, y0, nx, ny)
			}
		}
	} else if source_side < len(sim.side_has_view) && sim.side_has_view[source_side] {
		i_sim_cover_area_1(st, sim, source_side, unit_slot, x0, y0, nx, ny)
	}
}

i_sim_calc_coverage :: proc(st: ^Init_State, sim: ^View_Sim, side: int) {
	if side < 0 || side >= len(sim.side_has_view) || !sim.side_has_view[side] { return }
	// calc_coverage resets coverage cells first.
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			v := i32(0)
			if st.people_def {
				pop := i_people_side_at(st, x, y)
				if pop != NOBODY {
					psi := init_side_index_by_id(st, i32(pop))
					if psi >= 0 && (i_trusted_side(st, psi, side) ||
						(st.sides[psi].controlled_by == st.sides[side].id)) {
						v = 1
					}
				}
			}
			i_sim_set_cover(sim, st, side, x, y, v)
		}
	}
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used || !u.alive || !i_inside_area(st, u.x, u.y) { continue }
		if i_trusted_side(st, int(u.side), side) || sim.see_all {
			i_sim_cover_area(st, sim, side, slot, int(u.transport_id), -1, -1, u.x, u.y)
		} else if i_u_prop_int(st, int(u.utype), "see-always") != 0 &&
			i_sim_terrain_known(sim, st, side, u.x, u.y) {
			i_sim_add_cover(sim, st, side, u.x, u.y, 1)
		}
	}
}

i_sim_init_view_side :: proc(st: ^Init_State, sim: ^View_Sim, side: int, terrainset: bool) {
	i_sim_calc_coverage(st, sim, side)
	// init_view_cell pass for this side
	if sim.terrain_seen || sim.see_all {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if i_x_in_area(st, x, y) {
					i_sim_init_view_cell(st, sim, side, x, y)
				}
			}
		}
	} else {
		if !terrainset {
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if i_x_in_area(st, x, y) {
						i_set_tview_val(st, sim, side, x, y, 0)
					}
				}
			}
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if i_x_in_area(st, x, y) {
					if i_terrain_view_val(st, side, x, y) != 0 {
						i_sim_init_view_cell(st, sim, side, x, y)
					}
				}
			}
		}
	}
}

i_sim_adj_seen_terrain :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x, y: i32) -> bool {
	if !i_in_area(st, x, y) { return false }
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_point_in_dir(st, x, y, dir)
		if ok && i_sim_terrain_known(sim, st, side, ox, oy) {
			return true
		}
	}
	return false
}

i_sim_maybe_init_view_cell :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x, y: i32) {
	if i_sim_adj_seen_terrain(st, sim, side, x, y) && init_rng_flip_coin(st) {
		i_sim_init_view_cell(st, sim, side, x, y)
		for dir := i32(0); dir < NUMDIRS; dir += 1 {
			ox, oy, ok := i_point_in_dir(st, x, y, dir)
			if ok { i_sim_init_view_cell(st, sim, side, ox, oy) }
		}
	}
}

i_sim_apply_area_view_cell :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x0, y0, dist_in: i32, maybe: bool) {
	dist := min(dist_in, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y < y0 ? (y - y1) : dist)
			x2 := x0 + (y > y0 ? (y2 - y) : dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					wx := i_wrapx(st, x)
					if maybe {
						i_sim_maybe_init_view_cell(st, sim, side, wx, y)
					} else {
						i_sim_init_view_cell(st, sim, side, wx, y)
					}
				}
			}
		}
	}
}

i_sim_apply_ring_view_cell :: proc(st: ^Init_State, sim: ^View_Sim, side: int, x0, y0, dmin, dmax: i32, maybe: bool) {
	dist := min(dmax, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y < y0 ? (y - y1) : dist)
			x2 := x0 + (y > y0 ? (y2 - y) : dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) && i_distance(st, x, y, x0, y0) >= dmin {
					wx := i_wrapx(st, x)
					if maybe {
						i_sim_maybe_init_view_cell(st, sim, side, wx, y)
					} else {
						i_sim_init_view_cell(st, sim, side, wx, y)
					}
				}
			}
		}
	}
}

i_sim_ranged_views :: proc(st: ^Init_State, sim: ^View_Sim) {
	if !i_terrain_defined(st) { return }
	if sim.see_all || sim.terrain_seen { return }
	for side := 0; side < len(st.sides); side += 1 {
		order := make([dynamic]i32, len(st.unit_order))
		copy(order[:], st.unit_order[:])
		defer delete(order)
		for s32 in order {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.used || !u.alive { continue }
			if i_trusted_side(st, int(u.side), side) {
				i_sim_see_exact(st, sim, side, u.x, u.y)
				rad := i32(i_u_prop_int(st, int(u.utype), "initial-seen-radius"))
				if rad >= st.area.maxdim {
					for x := i32(0); x < st.area.width; x += 1 {
						for y := i32(0); y < st.area.height; y += 1 {
							if i_x_in_area(st, x, y) { i_sim_init_view_cell(st, sim, side, x, y) }
						}
					}
				} else if rad >= 0 {
					i_sim_apply_area_view_cell(st, sim, side, u.x, u.y, rad, false)
				}
			}
		}
		if st.people_def {
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(1); y < st.area.height - 1; y += 1 {
					if !i_x_inside_area(st, x, y) { continue }
					pop := i_people_side_at(st, x, y)
					psi := init_side_index_by_id(st, i32(pop))
					if pop != NOBODY && psi >= 0 && i_trusted_side(st, psi, side) {
						i_sim_see_exact(st, sim, side, x, y)
						for dir := i32(0); dir < NUMDIRS; dir += 1 {
							ox, oy, ok := i_point_in_dir(st, x, y, dir)
							if ok { i_sim_init_view_cell(st, sim, side, ox, oy) }
						}
					}
				}
			}
		}
		if st.sides[side].finalradius > 0 {
			sx := st.sides[side].startx; sy := st.sides[side].starty
			// calc_start_xy already ran, but finalradius used with startx/starty.
			i_sim_apply_ring_view_cell(st, sim, side, sx, sy, 1, st.sides[side].finalradius - 1, false)
			i_sim_apply_ring_view_cell(st, sim, side, sx, sy, st.sides[side].finalradius - 2,
				st.sides[side].finalradius + 2, true)
		}
	}
}

i_sim_compute_config :: proc(st: ^Init_State, sim: ^View_Sim) {
	sim.terrain_seen = init_globals_get_int(st, "terrain-seen") != 0
	sim.see_terrain_always = init_globals_get_int(st, "see-terrain-always") != 0
	sim.see_all = init_globals_get_int(st, "see-all") != 0
	sim.show_all = sim.see_all
	sim.see_weather_always = init_globals_get_int(st, "see-weather-always") != 0
	sim.people_always_see = true
	sim.any_people_see_chances = false
	sim.any_los = false
	// Compute any_material_views and per-material flags like init_view().
	sim.any_material_views = false
	delete(sim.any_material_views_by_m)
	nm0 := len(st.materials.rows)
	sim.any_material_views_by_m = make([dynamic]bool, nm0)
	nt0 := len(st.terrain.rows)
	for m := 0; m < nm0; m += 1 {
		doany := false
		for t := 0; t < nt0; t += 1 {
			if itable_get(st, "terrain-storage-x", t, m) > 0 &&
				itable_get(st, "see-material-always", t, m) == 0 {
				doany = true
				break
			}
		}
		sim.any_material_views_by_m[m] = doany
		if doany { sim.any_material_views = true }
	}
	nu := len(st.units_def.rows)
	sim.max_see_range = 0
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "can-see-behind") == 0 { sim.any_los = true }
		vr := i32(i_u_prop_int(st, u, "vision-range"))
		if vr > sim.max_see_range { sim.max_see_range = vr }
	}
	nm := len(st.materials.rows)
	for u := 0; u < nu; u += 1 {
		for m := 0; m < nm; m += 1 {
			if i_m_prop_int(st, m, "people") > 0 {
				chance := itable_get(st, "people-see-chance", u, m)
				if chance > 0 {
					sim.any_people_see_chances = true
					if chance < 100 { sim.people_always_see = false }
				}
			}
		}
	}
	if st.people_def { sim.any_people_see_chances = true }
}

i_sim_alloc_layers :: proc(st: ^Init_State, sim: ^View_Sim, preserve_existing: bool) {
	n := i_cell_count(st)
	if preserve_existing && len(sim.cover) == len(st.sides) {
		for len(sim.side_has_view) < len(st.sides) { append(&sim.side_has_view, false) }
		for len(sim.terrview_null) < len(st.sides) { append(&sim.terrview_null, false) }
		return
	}
	for i := 0; i < len(sim.cover); i += 1 { delete(sim.cover[i]) }
	delete(sim.cover)
	for i := 0; i < len(sim.terrain_known); i += 1 { delete(sim.terrain_known[i]) }
	delete(sim.terrain_known)
	delete(sim.terrview_null)
	delete(sim.side_has_view)
	sim.cover = make([dynamic][dynamic]i16)
	sim.terrain_known = make([dynamic][dynamic]bool)
	sim.terrview_null = make([dynamic]bool)
	sim.side_has_view = make([dynamic]bool)
	for si := 0; si < len(st.sides); si += 1 {
		cv := make([dynamic]i16, n)
		tk := make([dynamic]bool, n)
		for i := 0; i < n; i += 1 { cv[i] = 0; tk[i] = false }
		append(&sim.cover, cv)
		append(&sim.terrain_known, tk)
		append(&sim.terrview_null, false)
		append(&sim.side_has_view, false)
	}
}

i_sim_prepare_previews :: proc(st: ^Init_State) {
	sim := &st.view_sim
	n := i_cell_count(st)
	if n <= 0 { return }
	i_sim_compute_config(st, sim)
	i_sim_alloc_layers(st, sim, false)
	for si := 0; si < len(st.sides); si += 1 {
		side := &st.sides[si]
		if side.view_initialized {
			sim.side_has_view[si] = true
			sim.terrview_null[si] = !side.terrview_alloc
			if !sim.terrview_null[si] {
				for i := 0; i < n; i += 1 {
					sim.terrain_known[si][i] = i < len(side.terrain_view_vals) &&
						side.terrain_view_vals[i] != 0
				}
			}
		}
	}
	sim.active = true
}

i_calc_start_xy :: proc(st: ^Init_State, side: int) {
	if side < 0 || side >= len(st.sides) || side >= len(st.side_lists) { return }
	num, sumx, sumy: i32 = 0, 0, 0
	for s32 in st.side_lists[side] {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		if !i_hu_in_play(st, slot) { continue }
		sumx += st.units[slot].x
		sumy += st.units[slot].y
		num += 1
	}
	if num > 0 {
		st.sides[side].startx = i_wrapx(st, sumx / num)
		st.sides[side].starty = sumy / num
	}
}

i_init_all_views :: proc(st: ^Init_State) {
	sim := &st.view_sim
	n := i_cell_count(st)
	if n <= 0 { return }
	i_sim_compute_config(st, sim)
	// Preserve preloaded per-side layers (e.g. magellan terrain-view), allocate
	// missing sides' arrays.
	if len(sim.cover) != len(st.sides) {
		if sim.active && len(sim.cover) > 0 {
			// Existing preloaded arrays sized same; only possible if side count changed.
		}
		// When no preview prepare happened, alloc fresh.
		i_sim_alloc_layers(st, sim, false)
	} else {
		i_sim_alloc_layers(st, sim, true)
	}
	// Preloaded side terrain_known may have been built in prepare_previews.
	// For those sides, preserve; fresh sides get new view allocation state below.
	sim.active = true
	sim.suppress_see_wakeup = true
	// First phase: per-side init_view, calc_coverage, init_view_cell pass.
	for side := 0; side < len(st.sides); side += 1 {
		terrainset := i_init_view(st, side)
		sim.side_has_view[side] = true
		sim.terrview_null[side] = !st.sides[side].terrview_alloc
		if side < len(sim.terrain_known) {
			for i := 0; i < len(sim.terrain_known[side]) && i < len(st.sides[side].terrain_view_vals); i += 1 {
				sim.terrain_known[side][i] = st.sides[side].terrain_view_vals[i] != 0
			}
		}
		i_sim_init_view_side(st, sim, side, terrainset)
		i_calc_start_xy(st, side)
	}
	if sim.see_all { return }
	// Second phase: all-cells see_cell for each side.
	for side := 0; side < len(st.sides); side += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if i_x_in_area(st, x, y) {
					_ = i_sim_see_cell(st, sim, side, x, y)
				}
			}
		}
	}
	i_sim_ranged_views(st, sim)
	sim.suppress_see_wakeup = false
}

// ---- Advanced unit economy support ----

Alloc_Free_Ctx :: struct { slot: int, ut: int }
Alloc_Select_Ctx :: struct { slot: int, ut: int, mlim: int, tmpx, tmpy: i32, tmpprod: i64 }
Adv_Collect_Ctx :: struct { slot: int, ux, uy: i32 }

i_side_slot_is_indep :: proc(st: ^Init_State, side_slot: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	return st.sides[side_slot].id == 0
}

i_side_has_treasury :: proc(st: ^Init_State, side_slot: int, m: int) -> bool {
	if m < 0 || m >= len(st.materials.rows) { return false }
	if i_m_prop_int(st, m, "treasury") == 0 { return false }
	if i_side_slot_is_indep(st, side_slot) {
		return init_globals_get_int(st, "indepside-has-treasury") != 0
	}
	return true
}

i_unit_doctrine :: proc(st: ^Init_State, slot: int) -> ^I_Doctrine {
	if slot < 0 || slot >= len(st.units) { return nil }
	u := &st.units[slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return nil }
	s := &st.sides[int(u.side)]
	did: i32 = s.default_doctrine
	ut := int(u.utype)
	if ut >= 0 && ut < len(s.udoctrines) && s.udoctrines[ut] != 0 {
		did = s.udoctrines[ut]
	}
	for &d in st.doctrines {
		if d.id == did { return &d }
	}
	if did == 0 { return nil }
	return nil
}

i_side_advance_done :: proc(st: ^Init_State, side_slot: int, a: int) -> bool {
	if side_slot < 0 || side_slot >= len(st.sides) { return false }
	if a < 0 || a >= len(st.sides[side_slot].advances) { return false }
	return st.sides[side_slot].advances[a] == -2
}

i_unit_occupant_indices :: proc(st: ^Init_State, transport_slot: int, out: ^[dynamic]int) {
	clear(out)
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used || !u.alive { continue }
		if int(u.transport_id) == transport_slot { append(out, i) }
	}
	// Oracle ustack insertion places units sorted by side id, stack-order,
	// type, then id. Preserve that ordering for multiplicative effects.
	for i := 1; i < len(out); i += 1 {
		j := i
		for j > 0 && i_correct_stack_pos(st, out[j], out[j-1]) {
			tmp := out[j-1]; out[j-1] = out[j]; out[j] = tmp
			j -= 1
		}
	}
}

i_terrain_visible_for_side :: proc(st: ^Init_State, side_slot: int, x, y: i32) -> bool {
	if init_globals_get_int(st, "see-all") != 0 { return true }
	if !i_in_area(st, x, y) { return false }
	if st.view_sim.active {
		if side_slot >= 0 && side_slot < len(st.view_sim.terrain_known) {
			idx := i_cell_index(st, x, y)
			if idx >= 0 && idx < len(st.view_sim.terrain_known[side_slot]) &&
				st.view_sim.terrain_known[side_slot][idx] { return true }
			if side_slot < len(st.view_sim.cover) && idx >= 0 && idx < len(st.view_sim.cover[side_slot]) &&
				st.view_sim.cover[side_slot][idx] > 0 { return true }
		}
	}
	return init_globals_get_int(st, "terrain-seen") != 0
}

i_production_at :: proc(st: ^Init_State, x, y: i32, m: int) -> i64 {
	t := int(i_terrain_at(st, x, y))
	prod := i64(itable_get(st, "production-from-terrain", t, m))
	nt := len(st.terrain.rows)
	for t2 := 0; t2 < nt; t2 += 1 {
		sub := i_t_prop_int(st, t2, "subtype")
		if sub != 1 && sub != 2 && sub != 3 { continue }
		if !i_aux_defined(st, t2) { continue }
		if i_aux_at(st, x, y, t2) == 0 { continue }
		bonus := itable_get(st, "production-from-terrain", t2, m)
		if bonus > 0 { prod += i64(bonus) }
	}
	return prod
}

i_material_storage_x :: proc(st: ^Init_State, ut: int, m: int) -> i64 {
	return i64(itable_get(st, "unit-storage-x", ut, m))
}

i_take_all_from_treasury :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return }
	s := &st.sides[int(u.side)]
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if !i_side_has_treasury(st, int(u.side), m) { continue }
		if itable_get(st, "takes-from-treasury", int(u.utype), m) == 0 { continue }
		storage := i_material_storage_x(st, int(u.utype), m)
		amount: i64 = 0
		if storage <= 0 { amount = s.treasury[m] }
		else { amount = min(s.treasury[m], storage - u.supply[m]) }
		u.supply[m] += amount
		s.treasury[m] -= amount
	}
}

i_give_all_to_treasury :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return }
	s := &st.sides[int(u.side)]
	nm := len(st.materials.rows)
	tsize := init_globals_get_int(st, "treasury-size")
	for m := 0; m < nm; m += 1 {
		if !i_side_has_treasury(st, int(u.side), m) { continue }
		if itable_get(st, "gives-to-treasury", int(u.utype), m) == 0 { continue }
		amount := min(u.supply[m], tsize - s.treasury[m])
		s.treasury[m] += amount
		u.supply[m] -= amount
	}
}

i_for_cells_within_reach :: proc(st: ^Init_State, ux, uy, reach: i32, body: proc(st: ^Init_State, x, y: i32, data: rawptr), data: rawptr) {
	if reach < 0 { return }
	x1: i32 = ux - reach
	for x1 <= ux + reach {
		y1 := max(uy - reach, uy - reach + ux - x1)
		yend := min(uy + reach, uy + reach + ux - x1)
		for y1 <= yend {
			if i_inside_area(st, x1, y1) {
				body(st, x1, y1, data)
			}
			y1 += 1
		}
		x1 += 1
	}
}

i_alloc_used_free_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^Alloc_Free_Ctx)(data)
	u := &st.units[ctx.slot]
	if i_user_at(st, x, y) == u.id {
		indep := i_side_slot_is_indep(st, int(u.side))
		ai := false
		// At the first turn there are no prior allocations; side_has_ai
		// only affects redistribution of old allocations.
		if indep || ai {
			i_set_user_at(st, x, y, 0)
			u.usedcells -= 1
		}
	} else if i_user_at(st, x, y) != 0 && i_stack_at(st, x, y) >= 0 {
		// Kick enemy users if one of our units occupies this cell.
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			uu := &st.units[cur]
			if uu.used && uu.alive && int(uu.side) == int(u.side) {
				i_kick_out_enemy_users(st, int(u.side), x, y)
				break
			}
			cur = int(uu.nexthere)
		}
	}
}

i_alloc_used_select_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^Alloc_Select_Ctx)(data)
	if i_user_at(st, x, y) != 0 { return }
	if !i_terrain_visible_for_side(st, int(st.units[ctx.slot].side), x, y) { return }
	top := i_stack_at(st, x, y)
	if top >= 0 {
		cur := top
		for cur >= 0 {
			uu := &st.units[cur]
			if !i_trusted_side(st, int(uu.side), int(st.units[ctx.slot].side)) {
				return
			}
			cur = int(uu.nexthere)
		}
	}
	prod := i_production_at(st, x, y, ctx.mlim)
	if prod > ctx.tmpprod || i_user_at(st, ctx.tmpx, ctx.tmpy) != 0 {
		ctx.tmpprod = prod
		ctx.tmpx = x
		ctx.tmpy = y
	}
}

i_allocate_used_cells :: proc(st: ^Init_State, slot: int) {
	u := &st.units[slot]
	ut := int(u.utype)
	u.maxcells = u.size
	if i_u_prop_int(st, ut, "use-own-cell") != 0 { u.maxcells += 1 }
	occs := make([dynamic]int)
	defer delete(occs)
	i_unit_occupant_indices(st, slot, &occs)
	for oi in occs {
		ou := &st.units[oi]
		if !(i_hu_in_play(st, oi) && i_hu_completed(st, oi)) { continue }
		u.maxcells += i32(itable_get(st, "occ-add-maxcells", ut, int(ou.utype)))
	}
	na := len(st.advances.rows)
	if int(u.side) >= 0 && int(u.side) < len(st.sides) {
		for a := 0; a < na; a += 1 {
			if i_side_advance_done(st, int(u.side), a) {
				u.maxcells += i32(itable_get(st, "advance-add-maxcells", ut, a))
			}
		}
	}
	for oi in occs {
		ou := &st.units[oi]
		if !(i_hu_in_play(st, oi) && i_hu_completed(st, oi)) { continue }
		u.maxcells = (u.maxcells * i32(itable_get(st, "occ-multiply-maxcells", ut, int(ou.utype)))) / 100
	}
	if int(u.side) >= 0 && int(u.side) < len(st.sides) {
		for a := 0; a < na; a += 1 {
			if i_side_advance_done(st, int(u.side), a) {
				u.maxcells = (u.maxcells * i32(itable_get(st, "advance-mult-maxcells", ut, a))) / 100
			}
		}
	}
	// Count existing used cells within reach.
	u.usedcells = 0
	{
		ctx := Alloc_Free_Ctx{slot, ut}
		// inline count loop to avoid closure data lifetime issues
		reach := u.reach
		ux := u.x; uy := u.y
		x1: i32 = ux - reach
		for x1 <= ux + reach {
			y1 := max(uy - reach, uy - reach + ux - x1)
			yend := min(uy + reach, uy + reach + ux - x1)
			for y1 <= yend {
				if i_inside_area(st, x1, y1) {
					if i_user_at(st, x1, y1) == u.id { u.usedcells += 1 }
				}
				y1 += 1
			}
			x1 += 1
		}
		_ = ctx
	}
	// Find limiting material for population maintenance.
	mlim := 0
	lim: i64 = 0
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		c := i64(itable_get(st, "unit-consumption-per-size", ut, m))
		if c > lim { lim = c; mlim = m }
	}
	// Free old allocation / kick enemy users within reach.
	{
		ctx := Alloc_Free_Ctx{slot, ut}
		i_for_cells_within_reach(st, u.x, u.y, u.reach, i_alloc_used_free_cb, &ctx)
	}
	// Own cell if desired.
	if i_u_prop_int(st, ut, "use-own-cell") != 0 && i_user_at(st, u.x, u.y) == 0 {
		i_set_user_at(st, u.x, u.y, u.id)
		u.usedcells += 1
	}
	// Select new cells up to maxcells.
	i := u.usedcells + 1
	for i <= u.maxcells {
		ctx := Alloc_Select_Ctx{slot, ut, mlim, u.x, u.y, 0}
		i_for_cells_within_reach(st, u.x, u.y, u.reach, i_alloc_used_select_cb, &ctx)
		if i_user_at(st, ctx.tmpx, ctx.tmpy) == 0 {
			i_set_user_at(st, ctx.tmpx, ctx.tmpy, u.id)
			u.usedcells += 1
		}
		i += 1
	}
}

i_unit_trusts_unit :: proc(st: ^Init_State, u1, u2: int) -> bool {
	a := &st.units[u1]; b := &st.units[u2]
	return int(a.side) == int(b.side) || i_trusted_side(st, int(a.side), int(b.side))
}

i_direct_occupants :: proc(st: ^Init_State, transport_slot: int, out: ^[dynamic]int) {
	clear(out)
	for i := 0; i < len(st.units); i += 1 {
		ui := &st.units[i]
		if !ui.used || !ui.alive { continue }
		if int(ui.transport_id) == transport_slot { append(out, i) }
	}
	for i := 1; i < len(out); i += 1 {
		j := i
		for j > 0 && i_correct_stack_pos(st, out[j], out[j-1]) {
			tmp := out[j-1]; out[j-1] = out[j]; out[j] = tmp
			j -= 1
		}
	}
}

i_for_all_occs_preorder :: proc(st: ^Init_State, transport_slot: int, fn: proc(st: ^Init_State, occ: int, data: rawptr), data: rawptr) {
	occs := make([dynamic]int)
	defer delete(occs)
	i_direct_occupants(st, transport_slot, &occs)
	for occ in occs {
		fn(st, occ, data)
		i_for_all_occs_preorder(st, occ, fn, data)
	}
}

i_base_production_unit :: proc(st: ^Init_State, slot: int, m: int) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	if u.transport_id >= 0 {
		occprod := itable_get(st, "occupant-base-production", ut, m)
		return occprod if occprod >= 0 else itable_get(st, "base-production", ut, m)
	}
	return itable_get(st, "base-production", ut, m)
}

i_total_production_unit :: proc(st: ^Init_State, slot: int, m: int) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	t := int(i_terrain_at(st, u.x, u.y))
	prod := i_base_production_unit(st, slot, m)
	prod = (prod * itable_get(st, "productivity", ut, t)) / 100
	if i_u_prop_int(st, ut, "advanced") != 0 && m < len(u.production) {
		prod += i32(u.production[m])
	}
	return prod
}

i_base_consumption_unit :: proc(st: ^Init_State, slot: int, m: int) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	consum := itable_get(st, "base-consumption", ut, m)
	if u.transport_id >= 0 {
		consum *= itable_get(st, "consumption-as-occupant", ut, m)
	}
	return consum
}

i_total_consumption_unit :: proc(st: ^Init_State, slot: int, m: int) -> i32 {
	u := &st.units[slot]
	ut := int(u.utype)
	consum := i_base_consumption_unit(st, slot, m)
	if i_u_prop_int(st, ut, "advanced") != 0 {
		consum += u.size * itable_get(st, "unit-consumption-per-size", ut, m)
	}
	return consum
}

i_survival_time :: proc(st: ^Init_State, slot: int) -> i32 {
	least: i32 = 99999
	nm := len(st.materials.rows)
	u := &st.units[slot]
	for m := 0; m < nm; m += 1 {
		rate := i_total_consumption_unit(st, slot, m) - i_total_production_unit(st, slot, m)
		if rate > 0 {
			tmp := i32(u.supply[m]) / rate
			if tmp < least { least = tmp }
		}
	}
	return least
}

i_will_not_move :: proc(st: ^Init_State, slot: int) -> bool {
	u := &st.units[slot]
	ut := int(u.utype)
	if i_u_prop_int(st, ut, "speed") <= 0 { return true }
	if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { return true }
	if u.plan_present && u.plan_asleep { return true }
	// The AI may have assigned the unit to occupy something (kernel/unit.c
	// will_not_move).
	if u.plan_present && !ival_is_nil(u.plan_maingoal) {
		idx := ai_goal_type_index(u.plan_maingoal)
		if idx == int(AI_GOAL_UNIT_OCCUPIED) {
			target := i_find_unit_by_id(st, ai_goal_arg_i32(u.plan_maingoal, 0))
			if int(u.transport_id) >= 0 && int(u.transport_id) == target { return true }
		} else if idx == int(AI_GOAL_CELL_OCCUPIED) {
			x := ai_goal_arg_i32(u.plan_maingoal, 0)
			y := ai_goal_arg_i32(u.plan_maingoal, 1)
			if x == u.x && y == u.y { return true }
		}
	}
	return false
}

i_needs_material_to_survive :: proc(st: ^Init_State, slot: int, m: int) -> bool {
	return i_total_consumption_unit(st, slot, m) > 0
}

i_can_satisfy_need :: proc(st: ^Init_State, slot: int, m: int, need: i32) -> bool {
	supp := i32(st.units[slot].supply[m])
	return need < supp / 2
}

i_transfer_supply_units :: proc(st: ^Init_State, from_slot, to_slot, m: int, amount_in: i32) -> i32 {
	from := &st.units[from_slot]
	to := &st.units[to_slot]
	origfrom := i32(from.supply[m])
	origto := i32(to.supply[m])
	amount := min(amount_in, origfrom)
	um := itable_get(st, "unload-max", int(from.utype), m)
	if um >= 0 { amount = min(amount, um) }
	lm := itable_get(st, "load-max", int(to.utype), m)
	if lm >= 0 { amount = min(amount, lm) }
	amt2 := min(amount, itable_get(st, "unit-storage-x", int(to.utype), m) - origto)
	from.supply[m] -= i64(amt2)
	to.supply[m] += i64(amt2)
	return amt2
}

i_type_can_occupy_empty_type :: proc(st: ^Init_State, u: int, u2: int) -> bool {
	ucap := i_u_capacity(st, u2)
	uucap := i_uu_capacity_x(st, u2, u)
	if ucap <= 0 && uucap <= 0 { return false }
	if uucap >= 1 { return true }
	occmax := i_uu_occ_max(st, u2, u)
	if occmax >= 0 && 1 - uucap > occmax { return false }
	fmax := i_u_prop_int(st, u2, "facility-total-max")
	if fmax >= 0 && i_u_facility(st, u) && 1 > i32(fmax) { return false }
	mmax := i_u_prop_int(st, u2, "mobile-total-max")
	if mmax >= 0 && i_u_mobile(st, u) && 1 > i32(mmax) { return false }
	totmax := i_u_prop_int(st, u2, "occupant-total-max")
	if totmax >= 0 && 1 > i32(totmax) { return false }
	return i_uu_size(st, u, u2) <= ucap
}

i_type_max_speed :: proc(st: ^Init_State, u: int) -> i32 {
	speed := i32(i_u_prop_int(st, u, "speed"))
	// Historical kernel/move.c keeps maxspeed across u3 iterations.
	maxspeed: i32 = 0
	nu := len(st.units_def.rows)
	for u3 := 0; u3 < nu && u3 <= u; u3 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			sp := itable_get(st, "occupant-adds-acp", u3, u2)
			if sp != 0 && i_type_can_occupy_empty_type(st, u2, u3) {
				if sp > maxspeed { maxspeed = sp }
			}
		}
	}
	return speed + maxspeed
}

i_try_transfer_aux :: proc(st: ^Init_State, from_slot, to_slot, m: int) {
	from := &st.units[from_slot]
	to := &st.units[to_slot]
	u := int(from.utype); u2 := int(to.utype)
	if i_will_not_move(st, to_slot) && !i_needs_material_to_survive(st, to_slot, m) {
		return
	}
	if itable_get(st, "out-length", u, m) == -1 && from_slot != int(to.transport_id) {
		return
	}
	if from_slot != to_slot &&
		itable_get(st, "in-length", u2, m) >= i_distance(st, from.x, from.y, to.x, to.y) {
		if i_hu_completed(st, to_slot) {
			nd := itable_get(st, "unit-storage-x", u2, m) - i32(to.supply[m])
			if nd > 0 {
				if (itable_get(st, "base-production", u, m) > itable_get(st, "base-consumption", u, m)) ||
					(i_survival_time(st, to_slot) < 3) ||
					(i_will_not_move(st, from_slot) && !i_needs_material_to_survive(st, from_slot, m)) ||
					(itable_get(st, "unit-storage-x", u, m) >= itable_get(st, "unit-storage-x", u2, m) / 4) {
					if i_can_satisfy_need(st, from_slot, m, nd) {
						_ = i_transfer_supply_units(st, from_slot, to_slot, m, nd)
					} else if i_can_satisfy_need(st, from_slot, m, max(1, nd / 2)) {
						_ = i_transfer_supply_units(st, from_slot, to_slot, m, max(1, nd / 2))
					} else if i32(from.supply[m]) > itable_get(st, "unit-storage-x", u, m) {
						_ = i_transfer_supply_units(st, from_slot, to_slot, m, i32(from.supply[m]) - itable_get(st, "unit-storage-x", u, m))
					} else if i_will_not_move(st, from_slot) && !i_needs_material_to_survive(st, from_slot, m) {
						_ = i_transfer_supply_units(st, from_slot, to_slot, m, max(i32(from.supply[m]), nd))
					}
				} else {
					fromrate := i_type_max_speed(st, u) * itable_get(st, "consumption-per-move", u, m) * 3
					fromrate = max(1, fromrate)
					torate := i_type_max_speed(st, u2) * itable_get(st, "consumption-per-move", u2, m) * 3
					torate = max(1, torate)
					if (i32(from.supply[m]) / fromrate) > (i32(to.supply[m]) / torate) {
						sx := itable_get(st, "unit-storage-x", u, m) - 8
						num := (8 + i32(from.supply[m])) if sx > i32(from.supply[m]) else itable_get(st, "unit-storage-x", u, m)
						_ = i_transfer_supply_units(st, from_slot, to_slot, m, min(nd, num / 9))
					}
				}
			}
		} else {
			if i32(from.supply[m]) > itable_get(st, "unit-storage-x", u, m) &&
				i32(to.supply[m]) < itable_get(st, "unit-storage-x", u2, m) {
				nd := min(itable_get(st, "unit-storage-x", u2, m) - i32(to.supply[m]),
					i32(from.supply[m]) - itable_get(st, "unit-storage-x", u, m))
				_ = i_transfer_supply_units(st, from_slot, to_slot, m, nd)
			}
		}
	}
}

Econ_Transfer_Ctx :: struct { unit_slot: int, m: int, excess: i32, need: i32 }

i_try_transfer_cb :: proc(st: ^Init_State, from_slot, to_slot, m: int, ctx: ^Econ_Transfer_Ctx, is_need: bool) {
	oldsupply := i32(st.units[from_slot].supply[m])
	if is_need {
		// try_sharing_need(from, to, m)
		if itable_get(st, "out-length", int(st.units[from_slot].utype), m) == -1 &&
			from_slot != int(st.units[to_slot].transport_id) { return }
		oldto := i32(st.units[to_slot].supply[m])
		i_try_transfer_aux(st, from_slot, to_slot, m)
		ctx.need -= i32(st.units[to_slot].supply[m]) - oldto
	} else {
		i_try_transfer_aux(st, from_slot, to_slot, m)
		ctx.excess -= oldsupply - i32(st.units[from_slot].supply[m])
	}
}

i_econ_occ_transfer_cb :: proc(st: ^Init_State, occ: int, data: rawptr) {
	ctx := (^Econ_Transfer_Ctx)(data)
	to_slot := ctx.unit_slot
	if i_hu_in_play(st, occ) && int(st.units[occ].side) == int(st.units[to_slot].side) {
		i_try_transfer_cb(st, to_slot, occ, ctx.m, ctx, false)
	}
}

i_try_transfer_to_cell_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^Econ_Transfer_Ctx)(data)
	donor := ctx.unit_slot
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := cur
		cur = next
		if i_hu_in_play(st, u2) && int(st.units[u2].side) == int(st.units[donor].side) {
			i_try_transfer_cb(st, donor, u2, ctx.m, ctx, false)
		}
	}
	cur = i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := cur
		cur = next
		if i_hu_in_play(st, u2) && int(st.units[u2].side) == int(st.units[donor].side) {
			i_for_all_occs_preorder(st, u2, i_econ_occ_transfer_cb, ctx)
		}
	}
}

i_try_sharing_occ_cb :: proc(st: ^Init_State, occ: int, data: rawptr) {
	ctx := (^Econ_Transfer_Ctx)(data)
	receiver := ctx.unit_slot
	if i_hu_in_play(st, occ) && i_unit_trusts_unit(st, occ, receiver) {
		i_try_transfer_cb(st, occ, receiver, ctx.m, ctx, true)
	}
}

i_try_sharing_with_cell_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^Econ_Transfer_Ctx)(data)
	receiver := ctx.unit_slot
	cur := i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := cur
		cur = next
		if i_hu_in_play(st, u2) && i_unit_trusts_unit(st, u2, receiver) {
			i_try_transfer_cb(st, u2, receiver, ctx.m, ctx, true)
		}
	}
	cur = i_stack_at(st, x, y)
	for cur >= 0 {
		next := int(st.units[cur].nexthere)
		u2 := cur
		cur = next
		if i_hu_in_play(st, u2) && i_unit_trusts_unit(st, u2, receiver) {
			i_for_all_occs_preorder(st, u2, i_try_sharing_occ_cb, ctx)
		}
	}
}

i_search_and_apply :: proc(st: ^Init_State, x0, y0, maxdist: i32, ctx: ^Econ_Transfer_Ctx,
	fn: proc(st: ^Init_State, x, y: i32, data: rawptr), is_need: bool) {
	a := st.area
	maxd := max(min(maxdist, a.width), min(maxdist, a.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	pred_ok :: proc(ctx: ^Econ_Transfer_Ctx, is_need: bool) -> bool {
		return (ctx.need > 0) if is_need else (ctx.excess > 0)
	}
	if maxd >= 0 {
		x0w := i_wrapx(st, x0)
		if i_inside_area(st, x0w, y0) {
			if pred_ok(ctx, is_need) {
				fn(st, x0w, y0, ctx)
			} else {
				return
			}
		}
	}
	dist: i32 = 1
	for dist <= maxd {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			i: i32 = 0
			for i < dist {
				dir2 := ((dir + clockwise + 3) % NUMDIRS + NUMDIRS) % NUMDIRS
				x := x1 + i * DIRX[dir2]
				y := y1 + i * DIRY[dir2]
				if y >= 0 && y <= a.height - 1 {
					xw := i_wrapx(st, x)
					if i_inside_area(st, x, y) {
						if pred_ok(ctx, is_need) {
							fn(st, xw, y, ctx)
						} else {
							return
						}
					}
				}
				i += 1
			}
		}
		dist += 1
	}
}

i_econ_produces_for_treasury_directly :: proc(st: ^Init_State, slot: int, m: int) -> bool {
	u := &st.units[slot]
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	if !i_side_has_treasury(st, int(u.side), m) { return false }
	if itable_get(st, "gives-to-treasury", int(u.utype), m) == 0 { return false }
	return itable_get(st, "unit-storage-x", int(u.utype), m) <= 0
}

i_run_economy :: proc(st: ^Init_State) {
	nm := len(st.materials.rows)
	if nm == 0 { return }
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	any_unit_prod := false
	any_terrain_prod := false
	any_people_prod := false
	for u := 0; u < nu; u += 1 {
		for m := 0; m < nm; m += 1 {
			if max(itable_get(st, "base-production", u, m),
				itable_get(st, "occupant-base-production", u, m)) > 0 {
				any_unit_prod = true
				break
			}
		}
	}
	for t := 0; t < nt; t += 1 {
		for m := 0; m < nm; m += 1 {
			if itable_get(st, "terrain-production", t, m) > 0 { any_terrain_prod = true; break }
		}
	}
	for m1 := 0; m1 < nm; m1 += 1 {
		if i_m_prop_int(st, m1, "people") > 0 {
			for m2 := 0; m2 < nm; m2 += 1 {
				if itable_get(st, "people-production", m1, m2) > 0 { any_people_prod = true; break }
			}
		}
	}
	any_cell_mat := false
	for m := 0; m < nm; m += 1 {
		if i_material_cell_defined(st, m) { any_cell_mat = true; break }
	}
	if (any_terrain_prod || any_people_prod) && any_cell_mat {
		for m := 0; m < nm; m += 1 {
			if !i_material_cell_defined(st, m) { continue }
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					if any_terrain_prod {
						t := int(i_terrain_at(st, x, y))
						prod := itable_get(st, "terrain-production", t, m)
						for t2 := 0; t2 < nt; t2 += 1 {
							if i_aux_defined(st, t2) && i_aux_at(st, x, y, t2) != 0 {
								prod += itable_get(st, "terrain-production", t2, m)
							}
						}
						if prod > 0 {
							oldamt := i_material_at(st, x, y, m)
							newamt := min(oldamt + i64(prod), 32767)
							i_set_material_at(st, x, y, m, newamt)
						}
					}
					if any_people_prod {
						for m1 := 0; m1 < nm; m1 += 1 {
							if i_m_prop_int(st, m1, "people") > 0 {
								prod := itable_get(st, "people-production", m1, m)
								if prod > 0 {
									oldamt := i_material_at(st, x, y, m)
									newamt := min(oldamt + i64(prod), 32767)
									i_set_material_at(st, x, y, m, newamt)
								}
							}
						}
					}
				}
			}
		}
	}
	if any_unit_prod {
		order := make([dynamic]i32, len(st.unit_order))
		copy(order[:], st.unit_order[:])
		defer delete(order)
		for s32 in order {
			slot := int(s32)
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !(i_hu_in_play(st, slot) && i_hu_completed(st, slot)) { continue }
			ut := int(u.utype)
			for m := 0; m < nm; m += 1 {
				t := int(i_terrain_at(st, u.x, u.y))
				prod := i_base_production_unit(st, slot, m)
				if prod > 0 {
					ptivity := itable_get(st, "productivity", ut, t)
					ptivity = max(ptivity, itable_get(st, "productivity-min", ut, m))
					ptivity = min(ptivity, itable_get(st, "productivity-max", ut, m))
					amt := i_prob_fraction(st, prod * ptivity)
					ptivityadj: i32 = 0
					for dir := i32(0); dir < NUMDIRS; dir += 1 {
						x1, y1, ok := i_point_in_dir(st, u.x, u.y, dir)
						if ok {
							t2 := int(i_terrain_at(st, x1, y1))
							ptivityadj = max(ptivityadj, itable_get(st, "productivity-adjacent", ut, t2))
						}
					}
					ptivityadj = max(ptivityadj, itable_get(st, "productivity-min", ut, m))
					ptivityadj = min(ptivityadj, itable_get(st, "productivity-max", ut, m))
					amt += i_prob_fraction(st, prod * ptivityadj)
					u.supply[m] += i64(min(amt, 32767 - i32(u.supply[m])))
				}
			}
		}
	}
	if init_globals_get_int(st, "backdrop-model") == 1 {
		econ_distribute_materials_1(st)
	} else {
	// Backdrop model 0 (historical default).
	for s32 in st.unit_order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !(i_hu_in_play(st, slot) && !i_side_slot_is_indep(st, int(u.side))) { continue }
		ut := int(u.utype)
		for m := 0; m < nm; m += 1 {
			stor := itable_get(st, "unit-storage-x", ut, m)
			ctx := Econ_Transfer_Ctx{unit_slot = slot, m = m, excess = i32(u.supply[m]) - stor, need = 0}
			if ctx.excess > 0 {
				dist := itable_get(st, "out-length", ut, m)
				if dist >= 0 {
					i_search_and_apply(st, u.x, u.y, dist, &ctx, i_try_transfer_to_cell_cb, false)
				}
			}
			if ctx.excess > 0 && i_econ_produces_for_treasury_directly(st, slot, m) {
				s := &st.sides[int(u.side)]
				s.treasury[m] += i64(ctx.excess)
				u.supply[m] -= i64(ctx.excess)
				ctx.excess = 0
			}
		}
	}
	}
	any_cell_mat = false
	for m := 0; m < nm; m += 1 {
		if i_material_cell_defined(st, m) { any_cell_mat = true; break }
	}
	if any_cell_mat {
		for m := 0; m < nm; m += 1 {
			if !i_material_cell_defined(st, m) { continue }
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					t := int(i_terrain_at(st, x, y))
					stor := itable_get(st, "terrain-storage-x", t, m)
					oldamt := i_material_at(st, x, y, m)
					newamt := min(oldamt, i64(stor))
					i_set_material_at(st, x, y, m, newamt)
				}
			}
		}
	}
	for s32 in st.unit_order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		ut := int(u.utype)
		for m := 0; m < nm; m += 1 {
			stor := itable_get(st, "unit-storage-x", ut, m)
			oldamt := u.supply[m]
			newamt := min(oldamt, i64(stor))
			newamt = max(newamt, 0)
			u.supply[m] = newamt
		}
	}
	// Share scarce materials (model 0 only).
	if init_globals_get_int(st, "backdrop-model") != 1 {
	for s32 in st.unit_order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !(i_hu_in_play(st, slot) && !i_side_slot_is_indep(st, int(u.side))) { continue }
		ut := int(u.utype)
		for m := 0; m < nm; m += 1 {
			stor := itable_get(st, "unit-storage-x", ut, m)
			if i32(u.supply[m]) < stor {
				dist := itable_get(st, "in-length", ut, m)
				if dist >= 0 {
					ctx := Econ_Transfer_Ctx{unit_slot = slot, m = m, need = stor - i32(u.supply[m])}
					i_search_and_apply(st, u.x, u.y, dist, &ctx, i_try_sharing_with_cell_cb, true)
				}
			}
		}
	}
	}
	// Reset supply alarms.
	for s32 in st.unit_order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if i_hu_in_play(st, slot) && u.plan_present && u.plan_supply_is_low && !i_past_halfway_point(st, slot) {
			u.plan_supply_alarm = true
			u.plan_supply_is_low = false
		}
	}
}

i_past_halfway_point :: proc(st: ^Init_State, slot: int) -> bool {
	u := &st.units[slot]
	ut := int(u.utype)
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		if (itable_get(st, "base-consumption", ut, m) > 0 || itable_get(st, "consumption-per-move", ut, m) > 0) &&
			u.transport_id < 0 {
			rsplypct: i32 = 50
			if int(u.side) >= 0 && int(u.side) < len(st.sides) {
				doc := i_unit_doctrine(st, slot)
				if doc != nil {
					rsplypct = doc.resupply_percent
				}
			}
			if i32(u.supply[m]) <= (rsplypct * itable_get(st, "unit-storage-x", ut, m)) / 100 {
				return true
			}
		}
	}
	return false
}

i_run_population :: proc(st: ^Init_State, slot: int) {
	if init_globals_get_int(st, "people") == 0 { return }
	u := &st.units[slot]
	ut := int(u.utype)
	nm := len(st.materials.rows)
	starved := false
	i_take_all_from_treasury(st, slot)
	for m := 0; m < nm; m += 1 {
		u.supply[m] -= i64(u.size) * i64(itable_get(st, "unit-consumption-per-size", ut, m))
		if u.supply[m] < 0 {
			u.supply[m] = 0
			starved = true
		}
	}
	i_give_all_to_treasury(st, slot)
	if starved && u.size > i32(i_u_prop_int(st, ut, "size-min")) {
		u.size -= 1
		if u.size <= 0 {
			ph_kill_unit(st, slot, 28)
			return
		}
		return
	}
	if u.size >= i32(i_u_prop_int(st, ut, "size-max")) { return }
	na := len(st.advances.rows)
	if int(u.side) >= 0 && int(u.side) < len(st.sides) {
		for a := 0; a < na; a += 1 {
			if !i_side_advance_done(st, int(u.side), a) &&
				itable_get(st, "size-limit-without-advance", ut, a) <= u.size {
				return
			}
		}
	}
	nu := len(st.units_def.rows)
	occs := make([dynamic]int)
	defer delete(occs)
	i_unit_occupant_indices(st, slot, &occs)
	for u2 := 0; u2 < nu; u2 += 1 {
		if itable_get(st, "size-limit-without-occupant", ut, u2) <= u.size {
			hasocc := false
			for oi in occs {
				if i_hu_in_play(st, oi) && i_hu_completed(st, oi) &&
					int(st.units[oi].utype) == u2 { hasocc = true; break }
			}
			if !hasocc { return }
		}
	}
	i_take_all_from_treasury(st, slot)
	for m := 0; m < nm; m += 1 {
		need := i64(u.size) * i64(itable_get(st, "unit-consumption-to-grow", ut, m))
		if u.supply[m] < need {
			i_give_all_to_treasury(st, slot)
			return
		}
	}
	for m := 0; m < nm; m += 1 {
		consump := i64(u.size) * i64(itable_get(st, "unit-consumption-to-grow", ut, m))
		u.supply[m] -= consump
	}
	u.size += 1
	i_give_all_to_treasury(st, slot)
}

i_advanced_collect_cb :: proc(st: ^Init_State, x, y: i32, data: rawptr) {
	ctx := (^Adv_Collect_Ctx)(data)
	u := &st.units[ctx.slot]
	if i_user_at(st, x, y) != u.id { return }
	nm := len(st.materials.rows)
	for m := 0; m < nm; m += 1 {
		u.production[m] += i_production_at(st, x, y, m)
	}
}

i_run_advanced_units :: proc(st: ^Init_State) {
	nm := len(st.materials.rows)
	na := len(st.advances.rows)
	nu := len(st.units_def.rows)
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for oi := 0; oi < len(order); oi += 1 {
		slot := int(order[oi])
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used { continue }
		ut := int(u.utype)
		if i_u_prop_int(st, ut, "advanced") == 0 { continue }
		if i_side_slot_is_indep(st, int(u.side)) &&
			init_globals_get_int(st, "indepside-has-economy") == 0 { continue }
		if !i_hu_completed(st, slot) || !i_hu_in_play(st, slot) { continue }
		if u.size == 0 { u.size = 1 }
		oldsize := u.size
		if nm == 0 { continue }
		i_allocate_used_cells(st, slot)
		for len(u.production) < nm { append(&u.production, 0) }
		for m := 0; m < nm; m += 1 { u.production[m] = 0 }
		{
			ctx := Adv_Collect_Ctx{slot, u.x, u.y}
			i_for_cells_within_reach(st, u.x, u.y, u.reach, i_advanced_collect_cb, &ctx)
		}
		occs := make([dynamic]int)
		defer delete(occs)
		i_unit_occupant_indices(st, slot, &occs)
		for m := 0; m < nm; m += 1 {
			for occ in occs {
				if !(i_hu_in_play(st, occ) && i_hu_completed(st, occ)) { continue }
				u.production[m] += i64(itable_get(st, "occupant-add-production", int(st.units[occ].utype), m))
			}
			if int(u.side) >= 0 && int(u.side) < len(st.sides) {
				for a := 0; a < na; a += 1 {
					if i_side_advance_done(st, int(u.side), a) {
						u.production[m] += i64(itable_get(st, "advance-add-production", a, m))
					}
				}
			}
			for occ in occs {
				if !(i_hu_in_play(st, occ) && i_hu_completed(st, occ)) { continue }
				u.production[m] = (u.production[m] * i64(itable_get(st, "occupant-multiply-production", int(st.units[occ].utype), m))) / 100
			}
			if int(u.side) >= 0 && int(u.side) < len(st.sides) {
				for a := 0; a < na; a += 1 {
					if i_side_advance_done(st, int(u.side), a) {
						u.production[m] = (u.production[m] * i64(itable_get(st, "advance-multiply-production", a, m))) / 100
					}
				}
			}
			// Material conversion.
			if int(u.side) >= 0 && int(u.side) < len(st.sides) {
				rates := st.sides[int(u.side)].c_rates
				incrs := make([]i64, nm)
				defer delete(incrs)
				for m2 := 0; m2 < nm; m2 += 1 { incrs[m2] = 0 }
				anyconv := false
				tot: i64 = 0
				for m2 := 0; m2 < nm; m2 += 1 {
					if itable_get(st, "conversion", m, m2) > 0 &&
						m2 < len(rates) && rates[m2] > 0 {
						anyconv = true
						tot += i64(rates[m2])
					}
				}
				for anyconv && u.production[m] > 0 {
					for m2 := 0; m2 < nm; m2 += 1 {
						if itable_get(st, "conversion", m, m2) > 0 &&
							m2 < len(rates) && rates[m2] > 0 {
							incrs[m2] += i64(rates[m2])
						}
					}
					for m2 := 0; m2 < nm; m2 += 1 {
						if incrs[m2] >= tot && u.production[m] > 0 {
							incrs[m2] -= tot
							u.production[m2] += 1
							u.production[m] -= 1
						}
					}
				}
			}
		}
		// Move production into supply / treasury.
		tsize := init_globals_get_int(st, "treasury-size")
		for m := 0; m < nm; m += 1 {
			space := i_material_storage_x(st, ut, m) - u.supply[m]
			if u.production[m] <= space {
				u.supply[m] += u.production[m]
			} else {
				u.supply[m] = i_material_storage_x(st, ut, m) if i_material_storage_x(st, ut, m) >= 0 else 0
				amount := u.production[m] - space
				if i_side_has_treasury(st, int(u.side), m) &&
					itable_get(st, "gives-to-treasury", ut, m) != 0 {
					if amount > tsize - st.sides[int(u.side)].treasury[m] {
						amount = tsize - st.sides[int(u.side)].treasury[m]
					}
					if amount > 0 { st.sides[int(u.side)].treasury[m] += amount }
				}
			}
		}
		i_run_population(st, slot)
		if !i_hu_in_play(st, slot) { continue }
		if u.size != oldsize {
			i_allocate_used_cells(st, slot)
		}
		_ = nu
	}
}

// ---- Turn-start unit effects (revolts/surrenders) ----

i_trusted_side :: proc(st: ^Init_State, a, b: int) -> bool {
	if a == b { return true }
	if a < 0 || a >= len(st.sides) || b < 0 || b >= len(st.sides) { return false }
	s2id := int(st.sides[b].id)
	if s2id < 0 || s2id >= len(st.sides[a].trusts) { return false }
	return st.sides[a].trusts[s2id] != 0
}

i_side_controls_side :: proc(st: ^Init_State, controller, controlled: int) -> bool {
	if controller < 0 || controller >= len(st.sides) { return false }
	if controlled < 0 || controlled >= len(st.sides) { return false }
	if controller == controlled { return true }
	// Historical side_controls_side checks direct control (and pointer
	// equality for the same side), not a transitive chain.
	return st.sides[controlled].controlled_by == st.sides[controller].id
}

i_unit_allowed_on_side :: proc(st: ^Init_State, slot: int, side_idx: int) -> bool {
	if slot < 0 || slot >= len(st.units) { return false }
	u := &st.units[slot]
	ut := int(u.utype)
	if !i_type_allowed_on_side(st, ut, side_idx) { return false }
	tpsmax := i_u_prop_int(st, ut, "type-per-side-max")
	if tpsmax >= 0 {
		if side_idx >= 0 && side_idx < len(st.sides) && ut < len(st.sides[side_idx].numunits) &&
			st.sides[side_idx].numunits[ut] >= i32(tpsmax) {
			return false
		}
	}
	upsmax := i32(init_globals_get_int(st, "units-per-side-max"))
	if upsmax >= 0 {
		if side_idx >= 0 && side_idx < len(st.sides) {
			sum: i32 = 0
			for v in st.sides[side_idx].numunits { sum += v }
			if sum >= upsmax { return false }
		}
	}
	return true
}

i_side_sees_image :: proc(st: ^Init_State, side_idx: int, unit_slot: int) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) { return false }
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := &st.units[unit_slot]
	if st.view_sim.see_all || st.view_sim.show_all { return true }
	if i_u_prop_int(st, int(u.utype), "see-always") != 0 &&
		i_inside_area(st, u.x, u.y) &&
		i_terrain_view_val(st, side_idx, u.x, u.y) != 0 {
		return true
	}
	if i_side_controls_side(st, side_idx, int(u.side)) { return true }
	if int(u.side) < 0 || int(u.side) >= len(st.sides) { return false }
	usid := st.sides[int(u.side)].id
	uv := i_uv_first_at(st, side_idx, u.x, u.y)
	for uv >= 0 {
		v := &st.sides[side_idx].unit_views[uv]
		if v.alive && v.utype == u.utype && v.siden == usid && v.uid == u.id {
			return true
		}
		uv = i_uv_traversal_next(st, side_idx, uv, u.x, u.y)
	}
	return false
}

i_side_sees_unit :: proc(st: ^Init_State, side_idx: int, unit_slot: int) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) { return false }
	if unit_slot < 0 || unit_slot >= len(st.units) { return false }
	u := &st.units[unit_slot]
	if st.view_sim.see_all || st.view_sim.show_all { return true }
	if i_u_prop_int(st, int(u.utype), "see-always") != 0 &&
		i_inside_area(st, u.x, u.y) &&
		i_terrain_view_val(st, side_idx, u.x, u.y) != 0 {
		return true
	}
	if i_side_controls_side(st, side_idx, int(u.side)) { return true }
	if i_trusted_side(st, int(u.side), side_idx) { return true }
	if st.endofgame { return true }
	if st.view_sim.people_always_see && st.people_def &&
		i_people_side_at(st, u.x, u.y) == i8(st.sides[side_idx].id) {
		return true
	}
	return false
}

i_visible_to :: proc(st: ^Init_State, viewer_slot, target_slot: int) -> bool {
	if init_globals_get_int(st, "see-all") != 0 { return true }
	if viewer_slot < 0 || viewer_slot >= len(st.units) ||
		target_slot < 0 || target_slot >= len(st.units) { return false }
	v := &st.units[viewer_slot]
	if i_side_sees_unit(st, int(v.side), target_slot) { return true }
	t := &st.units[target_slot]
	vr := i_u_prop_int(st, int(v.utype), "vision-range")
	return i_distance(st, v.x, v.y, t.x, t.y) <= i32(vr)
}

i_count_gain :: proc(st: ^Init_State, side_slot: int, ut: int, reason: int) {
	if side_slot < 0 || side_slot >= len(st.sides) || ut < 0 || ut >= len(st.units_def.rows) { return }
	idx := ut * 4 + reason
	if idx >= 0 && idx < len(st.sides[side_slot].gaincounts) {
		st.sides[side_slot].gaincounts[idx] += 1
	}
}

i_count_loss :: proc(st: ^Init_State, side_slot: int, ut: int, reason: int) {
	if side_slot < 0 || side_slot >= len(st.sides) || ut < 0 || ut >= len(st.units_def.rows) { return }
	idx := ut * 7 + reason
	if idx >= 0 && idx < len(st.sides[side_slot].losscounts) {
		st.sides[side_slot].losscounts[idx] += 1
	}
}

i_unit_kill_simple :: proc(st: ^Init_State, slot: int, loss_reason: int = -1) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	if !u.used || !u.alive { return }
	i_leave_cell(st, slot)
	occ := int(u.occupant)
	for occ >= 0 && occ < len(st.units) {
		next := int(st.units[occ].nexthere)
		if st.units[occ].alive {
			i_unit_kill_simple(st, occ, loss_reason)
		}
		occ = next
	}
	if loss_reason >= 0 {
		i_count_loss(st, int(u.side), int(u.utype), loss_reason)
	}
	u.alive = false
	u.hp = 0
	u.hp2 = 0
}

i_set_unit_side_change :: proc(st: ^Init_State, slot: int, new_side_idx: int, recurse_occs: bool, count_kind: int = 0) {
	if slot < 0 || slot >= len(st.units) { return }
	if !i_unit_allowed_on_side(st, slot, new_side_idx) { return }
	u := &st.units[slot]
	if int(u.side) == new_side_idx { return }
	old_side := int(u.side)
	ut := int(u.utype)
	if count_kind >= 1 {
		// capture (surrender/capture): capture_loss / capture_gain
		i_count_loss(st, old_side, ut, 1)
		i_count_gain(st, new_side_idx, ut, 2)
	} else if count_kind == 0 {
		// revolt/other: other_loss / other_gain
		i_count_loss(st, old_side, ut, 6)
		i_count_gain(st, new_side_idx, ut, 3)
	}
	if st.view_sim.active && u.alive && i_inside_area(st, u.x, u.y) {
		i_sim_cover_area(st, &st.view_sim, old_side, slot, int(u.transport_id), u.x, u.y, -1, -1)
	}
	init_unit_set_side(st, slot, new_side_idx)
	if st.view_sim.active && u.alive && i_inside_area(st, u.x, u.y) {
		i_sim_cover_area(st, &st.view_sim, new_side_idx, slot, int(u.transport_id), -1, -1, u.x, u.y)
	}
	if recurse_occs {
		// Recursively move direct occupants; collect slots first because lists mutate.
		occs := make([dynamic]int)
		defer delete(occs)
		for i := 0; i < len(st.units); i += 1 {
			if st.units[i].used && st.units[i].alive && int(st.units[i].transport_id) == slot {
				append(&occs, i)
			}
		}
		for i in occs { i_set_unit_side_change(st, i, new_side_idx, true, count_kind) }
	}
}

i_capture_unit_turnstart :: proc(st: ^Init_State, initiator_slot, pris_slot: int) {
	cm_capture_unit(st, initiator_slot, pris_slot, CM_H_UNIT_SURRENDERED)
}

// Historical init_unit_opinions: clear opinions when the type has a fixed
// opinion range, otherwise allocate or grow the per-side opinion array while
// preserving existing entries.
i_init_unit_opinions :: proc(st: ^Init_State, slot: int, nsides: int) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	n := max(nsides, 0)
	if i_u_prop_int(st, ut, "opinion-min") != i_u_prop_int(st, ut, "opinion-max") {
		if len(u.opinions) == 0 {
			for _i := 0; _i < n; _i += 1 { append(&u.opinions, 0) }
		} else if n > len(u.opinions) {
			for len(u.opinions) < n { append(&u.opinions, 0) }
		}
	} else {
		clear(&u.opinions)
	}
}

i_unit_revolt_one :: proc(st: ^Init_State, slot: int, force: bool) {
	if slot < 0 || slot >= len(st.units) { return }
	u := &st.units[slot]
	ut := int(u.utype)
	chance := i32(i_u_prop_int(st, ut, "revolt-chance"))
	opinion_min := i32(i_u_prop_int(st, ut, "opinion-min"))
	if len(u.opinions) > 0 && opinion_min < 0 {
		revop := i32(i_u_prop_int(st, ut, "revolt-at-opinion-min"))
		if revop > 0 {
			old_sid := st.sides[int(u.side)].id if int(u.side) >= 0 && int(u.side) < len(st.sides) else 0
			if int(old_sid) >= 0 && int(old_sid) < len(u.opinions) {
				opin := (u.opinions[int(old_sid)] & 0xff) - 128
				if opin < 0 {
					chance += ((revop - chance) * (0 - opin)) / (0 - opinion_min)
				}
			}
		}
	}
	if !(force || init_rng_xrandom(st, 10000) < chance) { return }
	oldside := int(u.side)
	newside := oldside
	orig_idx := init_side_index_by_id(st, u.origside)
	if oldside != orig_idx && orig_idx >= 0 &&
		(orig_idx == 0 || st.sides[orig_idx].ingame) &&
		!i_trusted_side(st, oldside, orig_idx) &&
		i_unit_allowed_on_side(st, slot, orig_idx) {
		newside = orig_idx
	} else {
		// Opinion-weighted selection when an opinions array exists; otherwise
		// weight sides by count of same-type units present.
		weights := make([]i32, len(st.sides))
		defer delete(weights)
		sum: i32 = 0
		has_op := len(u.opinions) > 0
		for si := 0; si < len(st.sides); si += 1 {
			weights[si] = 0
			eligible := (si == 0 || st.sides[si].ingame) && si != oldside &&
				!i_trusted_side(st, oldside, si) &&
				i_unit_allowed_on_side(st, slot, si) &&
				i_side_sees_image(st, si, slot)
			if eligible {
				if has_op {
					sid := int(st.sides[si].id)
					opval := i32(0)
					if sid >= 0 && sid < len(u.opinions) {
						opval = (u.opinions[sid] & 0xff) - 128
					}
					weights[si] = opval + opinion_min
				} else {
					w: i32 = 1
					if si < len(st.side_lists) {
						for s32 in st.side_lists[si] {
							s := int(s32)
							if s >= 0 && s < len(st.units) && st.units[s].used &&
								i_hu_in_play(st, s) && int(st.units[s].utype) == ut {
								w += 1
							}
						}
					}
					weights[si] = w
				}
			}
			sum += weights[si]
		}
		if sum > 0 {
			n := init_rng_xrandom(st, sum)
			psum: i32 = 0
			for i := 0; i <= len(st.sides) - 1; i += 1 {
				// side_n(i) by id
				si := init_side_index_by_id(st, i32(i))
				if si < 0 { continue }
				psum += weights[si]
				if n <= psum {
					newside = si
					break
				}
			}
		}
	}
	if newside == oldside { return }
	ux := u.x; uy := u.y
	// Historical notify() messages before the side change.
	if newside == 0 {
		uh := m9_unit_handle_slot(st, oldside, slot)
		msg := fmt.aprintf("%s revolts, becomes independent!", uh)
		delete(uh)
		m9_notify_side(st, oldside, msg)
		delete(msg)
	} else {
		uh1 := m9_unit_handle_slot(st, oldside, slot)
		title := m9_short_side_title(st, newside)
		msg1 := fmt.aprintf("%s revolts, goes over to %s!", uh1, title)
		delete(uh1)
		delete(title)
		m9_notify_side(st, oldside, msg1)
		delete(msg1)
		uh2 := m9_unit_handle_slot(st, newside, slot)
		msg2 := fmt.aprintf("%s revolts, comes over to your side!", uh2)
		delete(uh2)
		m9_notify_side(st, newside, msg2)
		delete(msg2)
	}
	ph_change_unit_side(st, slot, newside, PH_H_UNIT_REVOLTED, -1)
	if st.view_sim.active && i_in_area(st, ux, uy) {
		i_sim_see_exact(st, &st.view_sim, oldside, ux, uy)
		i_sim_all_see_cell(st, &st.view_sim, ux, uy)
	}
}

i_run_revolts :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	for u := 0; u < nu; u += 1 {
		if i_u_prop_int(st, u, "revolt-chance") > 0 ||
			i_u_prop_int(st, u, "revolt-at-opinion-min") > 0 {
			any = true
			break
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used || !i_hu_in_play(st, slot) { continue }
		if i_u_prop_int(st, int(u.utype), "revolt-chance") > 0 ||
			(len(u.opinions) > 0 &&
				i_u_prop_int(st, int(u.utype), "revolt-at-opinion-min") > 0) {
			i_unit_revolt_one(st, slot, false)
		}
	}
}

i_run_surrenders :: proc(st: ^Init_State) {
	nu := len(st.units_def.rows)
	any := false
	ranges := make([]i32, nu)
	defer delete(ranges)
	for u := 0; u < nu; u += 1 { ranges[u] = -1 }
	for u1 := 0; u1 < nu; u1 += 1 {
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "surrender-chance", u1, u2) > 0 {
				any = true
				r := itable_get(st, "surrender-range", u1, u2)
				if r > ranges[u1] { ranges[u1] = r }
			}
		}
	}
	if !any { return }
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	for s32 in order {
		slot := int(s32)
		if slot < 0 || slot >= len(st.units) { continue }
		u := &st.units[slot]
		if !u.used || !i_hu_in_play(st, slot) || int(u.side) == 0 { continue }
		u_type := int(u.utype)
		rng := ranges[u_type]
		if rng < 0 { continue }
		if rng > 1 { continue }
		// Same cell stack, then adjacent stacks if range == 1.
		check_stack :: proc(st: ^Init_State, slot: int, x, y: i32) {
			cur := i_stack_at(st, x, y)
			for cur >= 0 {
				// Save next before possible side changes/captures.
				next := int(st.units[cur].nexthere)
				if cur != slot && st.units[cur].used && i_hu_in_play(st, cur) &&
					int(st.units[cur].side) != int(st.units[slot].side) {
					ch := itable_get(st, "surrender-chance", int(st.units[slot].utype), int(st.units[cur].utype))
					if ch > 0 && i_visible_to(st, slot, cur) {
						if init_rng_xrandom(st, 10000) < ch {
							i_capture_unit_turnstart(st, slot, cur)
						}
					}
				}
				cur = next
			}
		}
		check_stack(st, slot, u.x, u.y)
		if rng == 1 {
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				x1, y1, ok := i_interior_point_in_dir(st, u.x, u.y, dir)
				if ok { check_stack(st, slot, x1, y1) }
			}
		}
	}
}

i_compute_season :: proc(st: ^Init_State) {
	if st.area.yearlength > 1 {
		yrp := init_globals_get_int(st, "initial-year-part")
		st.curyearpart = i32((init_globals_get_int(st, "turn") + yrp) % i64(st.area.yearlength))
	} else {
		st.curyearpart = 0
	}
}

i_compute_sun :: proc(st: ^Init_State) {
	dl := st.area.daylength
	yl := st.area.yearlength
	if dl == 0 {
		st.daynight = true
		st.sunx = st.area.sunx
		st.suny = st.area.suny
	} else if dl == 1 {
		st.daynight = false
	} else {
		st.daynight = true
		if st.area.world_circumference >= st.area.width {
			st.lastsunx = st.sunx
			st.lastsuny = st.suny
			curtime := i32((init_globals_get_int(st, "turn") * 100 +
				init_globals_get_int(st, "initial-day-part")) % i64(dl * 100))
			st.sunx = ((curtime * st.area.world_circumference) / (dl * 100) + st.area.sunx)
			st.sunx %= st.area.world_circumference
		}
	}
	if yl == 0 || yl == 1 {
		st.suny = st.area.suny
	} else {
		st.lastsuny = st.suny
		highest := (st.area.axial_tilt * (st.area.world_circumference / 4)) / 90
		y := i32(init_globals_get_int(st, "turn") + init_globals_get_int(st, "initial-year-part"))
		if st.area.axial_tilt < 0 { y += yl / 2 }
		y %= yl
		if y > yl / 4 && y <= (3 * yl) / 4 {
			highest = -highest
			y -= yl / 4
		} else {
			y += yl / 4
		}
		y %= yl
		st.suny = -highest + ((4 * highest * y) / yl)
		st.suny -= st.area.latitude
	}
}

i_run_sun :: proc(st: ^Init_State) {
	i_compute_sun(st)
	if st.area.daylength <= 1 || st.area.world_circumference < st.area.width { return }
	oldlighting := st.area_lighting
	st.area_lighting = -1
	anychange := false
	anyvariation := false
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			l := i_lighting_at(st, x, y, st.sunx, st.suny)
			if st.area_lighting < 0 { st.area_lighting = l }
			if !anychange && l != i_lighting_at(st, x, y, st.lastsunx, st.lastsuny) {
				if init_globals_get_int(st, "see-all") == 0 {
					for side := 0; side < len(st.sides); side += 1 {
						if side < len(st.view_sim.side_has_view) && st.view_sim.side_has_view[side] {
							i_sim_calc_coverage(st, &st.view_sim, side)
						}
					}
				}
				anychange = true
			}
			if !anyvariation && l != st.area_lighting {
				st.area_lighting = -1
				anyvariation = true
			}
		}
	}
	if st.area_lighting >= 0 {
		i_compute_season(st)
	}
	_ = oldlighting
}
i_vec_approx_dir :: proc(dx, dy: i32) -> i32 {
	if dx == 0 {
		if dy == 0 { return -1 }
		if dy > 0 { return 0 }
		return 3
	} else if dx > 0 {
		if dy == 0 { return 1 }
		if dy == -dx { return 2 }
		if dy > dx { return 0 }
		if -dy <= dx / 2 { return 1 }
		if -dy < dx * 2 { return 2 }
		return 3
	} else {
		if dy == 0 { return 4 }
		if dy == -dx { return 5 }
		if dy > (-dx) * 2 { return 0 }
		if dy >= (-dx) / 2 { return 5 }
		if dy > dx { return 4 }
		return 3
	}
}

i_run_environment_temps :: proc(st: ^Init_State) {
	if st.mintemp == st.maxtemp { return }
	any_annual := st.area.yearlength > 0 && st.temp_year.kind != .Nil
	// Key points for annual temperature cycle.
	key_points := make([dynamic]struct{x, y, temp: i32})
	defer delete(key_points)
	if any_annual && st.temp_year.kind == .List {
		for item in st.temp_year.list {
			if item.kind != .List || len(item.list) < 2 { continue }
			loc := item.list[0]
			kx: i32 = 0; ky: i32 = 0
			if loc.kind == .List && len(loc.list) >= 2 {
				if n, ok := ival_as_num(loc.list[0]); ok { kx = i32(n) }
				if n, ok := ival_as_num(loc.list[1]); ok { ky = i32(n) }
			}
			rslt: i32 = 0
			if e := i_interpolate_in_list(st.curyearpart, item.list[1:], &rslt); e != 0 { rslt = 0 }
			append(&key_points, struct{x, y, temp: i32}{kx, ky, rslt})
		}
	}
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			t := int(i_terrain_at(st, x, y))
			celltemp: i32 = 0
			if any_annual {
				nk := len(key_points)
				if nk == 0 { celltemp = 0 }
				else if nk == 1 { celltemp = key_points[0].temp }
				else {
					besti := 0
					dbest := i_distance(st, x, y, key_points[0].x, key_points[0].y)
					nextbesti := -1
					dnext := i32(0)
					for i := 1; i < nk; i += 1 {
						d := i_distance(st, x, y, key_points[i].x, key_points[i].y)
						if d < dbest {
							nextbesti = besti
							dnext = dbest
							besti = i
							dbest = d
						} else if nextbesti < 0 || d < dnext {
							nextbesti = i
							dnext = d
						}
					}
					tbest := key_points[besti].temp
					if nextbesti < 0 { celltemp = tbest }
					else {
						tnext := key_points[nextbesti].temp
						celltemp = (tbest * dnext + tnext * dbest) / (dnext + dbest)
					}
				}
			} else {
				celltemp = i32(i_t_prop_int(st, t, "temperature-average"))
			}
			variability := i32(i_t_prop_int(st, t, "temperature-variability"))
			if variability > 0 {
				celltemp += init_rng_xrandom(st, variability) - variability / 2
			}
			floor_elev := i32(init_globals_get_int(st, "temperature-floor-elevation"))
			if st.elev_def && floor_elev != 0 && i_elev_at(st, x, y) < floor_elev {
				floor_temp := i32(init_globals_get_int(st, "temperature-floor"))
				celltemp -= ((celltemp - floor_temp) * i_elev_at(st, x, y)) / floor_elev
			}
			tmin := i32(i_t_prop_int(st, t, "temperature-min"))
			tmax := i32(i_t_prop_int(st, t, "temperature-max"))
			if celltemp < tmin { celltemp = tmin }
			if celltemp > tmax { celltemp = tmax }
			i_set_temp_at(st, x, y, celltemp)
		}
	}
	if init_globals_get_int(st, "temperature-moderation-range") > 0 {
		// tmp3 scratch
		if len(st.tmp3) < i_cell_count(st) { resize(&st.tmp3, i_cell_count(st)) }
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				sum := i_temp_at(st, x, y)
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					sum += i_temp_at(st, x + DIRX[dir], y + DIRY[dir])
				}
				idx := i_f_lidx(st, x, y)
				if idx >= 0 && idx < len(st.tmp3) { st.tmp3[idx] = i16(sum / (NUMDIRS + 1)) }
			}
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				idx := i_f_lidx(st, x, y)
				if idx < 0 || idx >= len(st.tmp3) { continue }
				celltemp := i32(st.tmp3[idx])
				t := int(i_terrain_at(st, x, y))
				tmin := i32(i_t_prop_int(st, t, "temperature-min"))
				tmax := i32(i_t_prop_int(st, t, "temperature-max"))
				if celltemp < tmin { celltemp = tmin }
				if celltemp > tmax { celltemp = tmax }
				i_set_temp_at(st, x, y, celltemp)
			}
		}
	}
	// Coating updates (snow/mud) keyed on temperature thresholds.
	// Historical run_environment allocates every coating-type aux layer even
	// when the computed depth stays zero, and always clamps through the
	// coating-depth tables (whose defaults are zero).
	nt := len(st.terrain.rows)
	for t := 0; t < nt; t += 1 {
		if i_t_is_coating(st, t) { i_ensure_aux(st, t) }
	}
	for t := 0; t < nt; t += 1 {
		tname := st.terrain.rows[t].name
		if tname != "snow" && tname != "mud" { continue }
		is_snow := tname == "snow"
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				olddepth := i_aux_at(st, x, y, t)
				newdepth: i32 = 0
				if is_snow {
					if i_temp_at(st, x, y) <= 3 { newdepth = 1 }
				} else {
					if i_temp_at(st, x, y) >= 4 && i_temp_at(st, x, y) <= 9 { newdepth = 1 }
				}
				tx := int(i_terrain_at(st, x, y))
				tmax := itable_get(st, "coating-depth-max", t, tx)
				tmin := itable_get(st, "coating-depth-min", t, tx)
				if newdepth > tmax { newdepth = tmax }
				if newdepth < tmin { newdepth = tmin }
				if newdepth != olddepth { i_set_aux_at(st, x, y, t, newdepth) }
			}
		}
	}
}

i_run_environment_clouds :: proc(st: ^Init_State) {
	if !st.any_clouds { return }
	// Save previous cloud state only for interior cells (tmp2).
	n := i_cell_count(st)
	if len(st.tmp2) < n { resize(&st.tmp2, n) }
	for i := 0; i < n; i += 1 { st.tmp2[i] = 0 }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			idx := i_f_lidx(st, x, y)
			if idx >= 0 && idx < len(st.tmp2) { st.tmp2[idx] = i16(i_cloud_at(st, x, y)) }
		}
	}
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			cloud := i_cloud_at(st, x, y)
			t := int(i_terrain_at(st, x, y))
			if init_rng_probability(st, 10) {
				newcloud := cloud + (1 if init_rng_flip_coin(st) else -1)
				tmin := i32(i_t_prop_int(st, t, "clouds-min"))
				tmax := i32(i_t_prop_int(st, t, "clouds-max"))
				if newcloud < tmin { newcloud = tmin }
				if newcloud > tmax { newcloud = tmax }
				if newcloud != cloud { i_set_cloud_at(st, x, y, newcloud) }
			}
		}
	}
	if st.winds_def {
		if len(st.tmp3) < n { resize(&st.tmp3, n) }
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				sum := 6 * 100 * i_cloud_at(st, x, y)
				count: i32 = 6
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok && i_wind_force_at(st, ox, oy) > 0 {
						wdir := i_wind_dir_at(st, ox, oy)
						if wdir == i_dopp(dir) {
							sum += 100 * i_cloud_at(st, ox, oy)
							count += 1
						}
					}
				}
				raw := sum / count
				newcloud := raw / 100
				if raw % 100 > 50 { newcloud += 1 }
				t := int(i_terrain_at(st, x, y))
				tmin := i32(i_t_prop_int(st, t, "clouds-min"))
				tmax := i32(i_t_prop_int(st, t, "clouds-max"))
				if newcloud < tmin { newcloud = tmin }
				if newcloud > tmax { newcloud = tmax }
				idx := i_f_lidx(st, x, y)
				if idx >= 0 && idx < len(st.tmp3) { st.tmp3[idx] = i16(newcloud) }
			}
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				idx := i_f_lidx(st, x, y)
				if idx >= 0 && idx < len(st.tmp3) { i_set_cloud_at(st, x, y, i32(st.tmp3[idx])) }
			}
		}
	}
}

i_run_environment_winds :: proc(st: ^Init_State) {
	if !st.any_wind_variation_in_layer { return }
	// vary_winds
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			wdir := i_wind_dir_at(st, x, y)
			wforce := i_wind_force_at(st, x, y)
			t := int(i_terrain_at(st, x, y))
			any := false
			if init_rng_probability(st, i32(i_t_prop_int(st, t, "wind-variability"))) {
				wdir = i_dright(wdir) if init_rng_flip_coin(st) else i_dleft(wdir)
				any = true
			}
			if init_rng_probability(st, i32(i_t_prop_int(st, t, "wind-force-variability"))) {
				newwforce := wforce + (1 if init_rng_flip_coin(st) else -1)
				wmin := i32(i_t_prop_int(st, t, "wind-force-min"))
				wmax := i32(i_t_prop_int(st, t, "wind-force-max"))
				if newwforce < wmin { newwforce = wmin }
				if newwforce > wmax { newwforce = wmax }
				if newwforce != wforce {
					wforce = newwforce
					any = true
				}
			}
			if any { i_set_wind_at(st, x, y, wdir, wforce) }
		}
	}
	if init_globals_get_int(st, "wind-mix-range") > 0 {
		num := (st.area.width * st.area.height) / 6
		for _i := i32(0); _i < num; _i += 1 {
			x, y := i_random_point_xy(st)
			wdir := i_wind_dir_at(st, x, y)
			wforce := i_wind_force_at(st, x, y)
			sumx := DIRX[wdir] * wforce
			sumy := DIRY[wdir] * wforce
			n: i32 = 1
			for dir := i32(0); dir < NUMDIRS; dir += 1 {
				ox, oy, ok := i_point_in_dir(st, x, y, dir)
				if ok {
					wd := i_wind_dir_at(st, ox, oy)
					wf := i_wind_force_at(st, ox, oy)
					sumx += DIRX[wd] * wf
					sumy += DIRY[wd] * wf
					n += 1
				}
			}
			sumx += n - 1; sumy += n - 1
			sumx = sumx / n; sumy = sumy / n
			if sumx == 0 && sumy == 0 {
				wdir = init_rng_random_dir(st)
				wforce = 0
			} else {
				wdir = i_vec_approx_dir(sumx, sumy)
				wforce = i_distance(st, 0, 0, sumx, sumy)
			}
			t := int(i_terrain_at(st, x, y))
			wmin := i32(i_t_prop_int(st, t, "wind-force-min"))
			wmax := i32(i_t_prop_int(st, t, "wind-force-max"))
			if wforce < wmin { wforce = wmin }
			if wforce > wmax { wforce = wmax }
			i_set_wind_at(st, x, y, wdir, wforce)
		}
	}
}

i_run_environment :: proc(st: ^Init_State) {
	if st.mintemp == st.maxtemp && !st.any_wind_variation_in_layer && !st.any_clouds { return }
	i_run_environment_temps(st)
	i_run_environment_clouds(st)
	i_run_environment_winds(st)
}

i_final_init_world :: proc(st: ^Init_State) {
	i_compute_all_feature_centroids(st)
	if st.any_temp_variation && !st.temps_def { i_ensure_temps(st) }
	if st.any_clouds && !st.clouds_def { i_ensure_clouds(st) }
	if st.any_wind_variation_in_layer && !st.winds_def { i_ensure_winds(st) }
	if st.any_elev_variation && !st.elev_def { i_ensure_elev(st) }
	for u := 0; u < len(st.units_def.rows); u += 1 {
		if i_u_prop_int(st, u, "advanced") != 0 {
			i_ensure_users(st)
			break
		}
	}
	if !st.landsea_regions_valid {
		_ = i_landsea_regions_cached(st)
	}
}

i_interpolate_in_list :: proc(val: i32, lis: []I_Val, rslt: ^i32) -> i32 {
	first := true
	for i := 0; i < len(lis); i += 1 {
		head := lis[i]
		if head.kind != .List || len(head.list) < 2 { continue }
		thisin: i64 = 0; thisval: i64 = 0
		if n, ok := ival_as_num(head.list[0]); ok { thisin = n }
		if n, ok := ival_as_num(head.list[1]); ok { thisval = n }
		if i + 1 < len(lis) {
			xt := lis[i + 1]
			if xt.kind == .List && len(xt.list) >= 2 {
				nextin: i64 = 0; nextval: i64 = 0
				if n, ok := ival_as_num(xt.list[0]); ok { nextin = n }
				if n, ok := ival_as_num(xt.list[1]); ok { nextval = n }
				first = false
				if i64(val) < thisin { return -1 }
				if i64(val) >= thisin && i64(val) <= nextin {
					if i64(val) == thisin { rslt^ = i32(thisval) }
					else if i64(val) == nextin { rslt^ = i32(nextval) }
					else {
						rslt^ = i32(thisval)
						if nextin != thisin {
							rslt^ += i32(((nextval - thisval) * (i64(val) - thisin)) / (nextin - thisin))
						}
					}
					return 0
				}
				continue
			}
		}
		if first {
			if i64(val) == thisin { rslt^ = i32(thisval); return 0 }
			if i64(val) < thisin { return -1 }
			return 1
		}
		return 1
	}
	return -1
}

i_run_appearances :: proc(st: ^Init_State, curturn: i32) {
	any := false
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if u.used && u.cp < 0 && u.appear >= 0 { any = true; break }
	}
	if !any { return }
	need_rescan := true
	scan_tries := 5
	for need_rescan && scan_tries > 0 {
		scan_tries -= 1
		need_rescan = false
		order := make([dynamic]i32, len(st.unit_order))
		copy(order[:], st.unit_order[:])
		defer delete(order)
		for oi := 0; oi < len(order); oi += 1 {
			slot := int(order[oi])
			if slot < 0 || slot >= len(st.units) { continue }
			u := &st.units[slot]
			if !u.used || !u.alive { continue }
			if !(u.cp < 0 && u.appear >= 0 && u.appear <= curturn) { continue }
			u.cp = -u.cp
			nx0 := -u.prevx
			ny0 := -u.prevy
			nx := nx0
			ny := ny0
			nw := u.appear_var_x
			nh := u.appear_var_y
			tries := i32(1)
			if nw >= 0 && nh >= 0 { tries = 100 }
			for tries > 0 {
				tries -= 1
				if nw >= 0 && nh >= 0 {
					nx1, ny1, ok := i_random_point_in_area(st, nx0, ny0, nw, nh)
					if ok { nx = nx1; ny = ny1 }
				}
				if i_inside_area(st, nx, ny) {
					ut := int(u.utype)
					if int(u.transport_id) >= 0 {
						// nothing to do
					} else if i_type_can_occupy_cell(st, ut, nx, ny) &&
						i_type_survives_in_cell(st, ut, nx, ny) {
						_ = i_enter_cell(st, slot, nx, ny)
						tries = 0
					} else {
						tcur := i_stack_at(st, nx, ny)
						for tcur >= 0 {
							next := int(st.units[tcur].nexthere)
							if int(st.units[tcur].side) == int(u.side) &&
								i_can_occupy_transport(st, ut, tcur) {
								_ = i_enter_transport(st, slot, tcur)
								tries = 0
								break
							}
							tcur = next
						}
					}
				}
			}
			u = &st.units[slot]
			if i_inside_area(st, u.x, u.y) {
				// init_unit_actorstate(unit, FALSE)
				if i_can_be_actor(st, slot) {
					u.act_present = true
					u.acp = 0
					u.initacp = 0
					u.actualmoves = 0
				} else {
					u.act_present = false
					u.acp = 0
					u.initacp = 0
					u.actualmoves = 0
				}
				i_init_unit_plan(st, slot)
			} else {
				u.cp = -u.cp
				need_rescan = true
			}
		}
	}
}

init_final_init :: proc(st: ^Init_State) {
	for si := 0; si < len(st.sides); si += 1 { i_init_doctrine(st, si) }
	// Make sure each side has a self-unit if it needs one (historical order:
	// before excess-unit cleanup).
	self_required := init_globals_get_int(st, "self-required") != 0
	if self_required {
		for si := 0; si < len(st.sides); si += 1 {
			if st.sides[si].id == 0 || st.sides[si].self_unit >= 0 { continue }
			if si < len(st.side_lists) {
				for slot in st.side_lists[si] {
					u := &st.units[slot]
					if u.used && u.alive && i_u_prop_int(st, int(u.utype), "can-be-self") != 0 &&
						i_inside_area(st, u.x, u.y) && i_hu_completed(st, int(slot)) {
						st.sides[si].self_unit = i32(slot)
						break
					}
				}
			}
		}
	}
	// kill_excess_units
	for i := 0; i < len(st.units); i += 1 {
		u := &st.units[i]
		if !u.used || !u.alive { continue }
		if !i_inside_area(st, u.x, u.y) && u.appear < 0 {
			u.alive = false
		}
	}
	i_flush_dead_units(st)
	i_init_side_balance(st)
	i_sort_side_lists_by_id(st)
}

init_run :: proc(st: ^Init_State, lib_root, module: string, seed: u64, variants: []string) -> string {
	_ = variants
	if len(st.root_dir) > 0 { delete(st.root_dir) }
	st.root_dir = strings.clone(lib_root)
	// Load root module in historical read order.
	path, _ := os.join_path({lib_root, fmt.tprintf("%s.g", module)}, context.allocator)
	if !os.exists(path) {
		alt, _ := os.join_path({lib_root, "bitrot", fmt.tprintf("%s.g", module)}, context.allocator)
		delete(path)
		path = alt
	}
	res := load_historical_forms(lib_root, path, nil, nil, false, {})
	defer init_load_result_destroy(&res)
	delete(path)
	return init_run_loaded(st, &res, seed)
}

init_run_game_file :: proc(st: ^Init_State, lib_root, game_path: string, seed: u64) -> string {
	if len(st.root_dir) > 0 { delete(st.root_dir) }
	st.root_dir = strings.clone(lib_root)
	res := load_historical_forms(lib_root, game_path, nil, nil, false, {})
	defer init_load_result_destroy(&res)
	return init_run_loaded(st, &res, seed)
}

i_side_has_units :: proc(st: ^Init_State, si: int) -> bool {
	if si < 0 || si >= len(st.side_lists) { return false }
	for s32 in st.side_lists[si] {
		slot := int(s32)
		if slot >= 0 && slot < len(st.units) && st.units[slot].used && st.units[slot].alive {
			return true
		}
	}
	return false
}

i_side_display_has_units :: proc(st: ^Init_State) -> bool {
	for si := 0; si < len(st.sides); si += 1 {
		if sc_side_has_display(st, si) && i_side_has_units(st, si) { return true }
	}
	return false
}

i_validate_game :: proc(st: ^Init_State) -> string {
	if len(st.units_def.rows) == 0 { return "no unit types defined" }
	if len(st.terrain.rows) == 0 { return "no terrain types defined" }
	for u := 0; u < len(st.units_def.rows); u += 1 {
		if i_u_prop_int(st, u, "available") != 1 {
			return fmt.aprintf("unit type %d must always be available", u)
		}
		if i_u_prop_int(st, u, "cp") < 0 {
			return fmt.aprintf("unit type %d has nonpositive cp", u)
		}
		if i_u_prop_int(st, u, "hp-max") <= 0 {
			return fmt.aprintf("unit type %d has nonpositive hp", u)
		}
		if i_u_prop_int(st, u, "wrecked-type") == i64(u) {
			return fmt.aprintf("unit type %d wrecks to same type.", u)
		}
	}
	cell_types := 0
	for t := 0; t < len(st.terrain.rows); t += 1 {
		if i_t_prop_int(st, t, "subtype") == 0 { cell_types += 1 }
	}
	if cell_types == 0 { return "no terrain type has been allowed for cells" }
	real_sides := 0
	for sd in st.sides { if sd.id > 0 { real_sides += 1 } }
	sides_max := int(init_globals_get_int(st, "sides-max"))
	if real_sides > sides_max {
		return fmt.aprintf("Cannot have more than %d sides total!", sides_max)
	}
	return ""
}

init_run_loaded :: proc(st: ^Init_State, res: ^Init_Load_Result, seed: u64) -> string {
	if len(res.diagnostics) > 0 {
		// still process forms; diagnostics kept by caller if needed
	}
	for name in res.names {
		append(&st.loaded_modules, strings.clone(name))
	}
	fi := 0
	for f in res.forms {
		v := ival_from_expr(f)
		init_process_form(st, v)
		ival_destroy(&v)
		fi += 1
	}
	if verr := i_validate_game(st); verr != "" { return verr }
	// Historical set_players_from_options honors -noai by clearing every
	// player AI type after the module/player forms have been read.
	if !st.allow_default_ai {
		for &pl in st.players {
			if len(pl.aitypename) > 0 { delete(pl.aitypename) }
			pl.aitypename = strings.clone("")
		}
	}
	// Historical module loading reseeds the generator when random-state >= 0.
	rs := init_globals_get_int(st, "random-state")
	if rs >= 0 {
		val := rs if rs >= 0 else -rs
		st.rng_state = val % 100000
	}
	i_sim_prepare_previews(st)
	i_patch_object_references(st)
	i_make_trial_assignments(st)
	i_calculate_globals(st)
	init_run_synth_methods(st)
	init_final_init(st)
	i_init_all_views(st)
	i_init_scores(st)
	i_final_init_world(st)
	ph_history_start(st)
	ai_init_shared(st)
	ph_compute_ai_snapshots(st)
	// run_game(0): historically the game only starts if some displayed side
	// owns at least one unit (test_for_game_start).
	st.gameinited = true
	if i_side_display_has_units(st) {
		st.beforestart = false
		ph_record_event_n(st, 4, -1, nil)
		// run_game(0) enters the first turn start before the interactive loop.
		i_run_turn_start(st)
		// update_research_display / test_for_game_end happen at the end of turn
		// start in historical run_game; post-event scorekeepers run at run_game's
		// return path (e.g. game-started event with when after-event).
		if !st.endofgame { sc_test_for_game_end(st) }
		if !st.endofgame {
			st.ai_need_init_turn = true
			st.ai_need_planning = true
		}
		if st.need_post_event_scores { sc_check_post_event_scores(st) }
	} else {
		st.beforestart = true
	}
	st.globals.ints["zz-run-serial-number"] = init_globals_get_int(st, "zz-run-serial-number") + 1
	return ""
}

// Historical run_turn_start (kernel/run2.c). Shared by initialization's
// initial turn and runtime turn advancement.
i_run_turn_start :: proc(st: ^Init_State) {
	curturn := init_globals_get_int(st, "turn")
	curturn += 1
	st.globals.ints["turn"] = curturn
	// Add any sides requested during the previous turn, before turn warnings
	// and before resetting finished-turn flags.
	i_add_new_sides_to_game(st)
	for si := 0; si < len(st.sides); si += 1 {
		st.sides[si].finished_turn = false
		st.sides[si].finished_by_user = false
	}
	i_compute_season(st)
	i_run_sun(st)
	i_run_environment(st)
	i_run_advanced_units(st)
	// run_people is a no-op in the historical kernel.
	if init_globals_get_int(st, "economy") != 0 { i_run_economy(st) }
	if init_globals_get_int(st, "supply") != 0 { supply_run_all(st) }
	ph_run_auto_repair(st)
	ph_run_self_builds(st)
	ph_run_morale_recovery(st)
	ph_run_auto_change_types(st)
	i_run_appearances(st, i32(curturn))
	ph_run_accidents(st)
	ph_run_attrition(st)
	i_run_revolts(st)
	i_run_surrenders(st)
	ph_run_unit_fates(st)
	ph_run_detonation_accidents(st)
	// sort_units(TRUE) sorts each side list by id.
	i_sort_side_lists_by_id(st)
	i_compute_moves(st)
	ph_run_spies(st)
	ph_run_tech_leakage(st)
	ph_run_tooling_attrition(st)
	ph_run_cp_attrition(st)
	ph_cache_init_tech_levels(st)
	ph_reset_all_reserves(st)
	i_init_movement(st)
	// run_game's update_research_display loop. Headless single-display games
	// pick side research for displayed sides here.
	for si := 0; si < len(st.sides); si += 1 {
		if sc_side_has_display(st, si) {
			econ_update_research_display(st, si)
		}
	}
}
// ---- Conversion to typed Game_State ----

ival_to_state_value :: proc(v: I_Val) -> State_Value {
	#partial switch v.kind {
	case .Nil:
		return State_Value{kind = .Nil}
	case .Int:
		return State_Value{kind = .Int, int = v.int}
	case .Fixed:
		return State_Value{kind = .Fixed, int = v.int}
	case .Roll:
		return State_Value{kind = .Dice, int = v.int, dice = v.roll}
	case .Text:
		return State_Value{kind = .Text, text = strings.clone(v.text)}
	case .Sym:
		return State_Value{kind = .Symbol, text = strings.clone(v.text)}
	case .Type:
		return State_Value{kind = .Symbol, text = strings.clone(fmt.tprintf("%s#%d",
			"u" if v.type_kind == .Unit else ("m" if v.type_kind == .Material else ("t" if v.type_kind == .Terrain else "a")),
			v.type_id))}
	case .Namer:
		return State_Value{kind = .Symbol, text = strings.clone(v.text)}
	case .List:
		out := State_Value{kind = .List, list = make([dynamic]State_Value, 0, len(v.list))}
		for it in v.list { append(&out.list, ival_to_state_value(it)) }
		return out
	}
	return State_Value{kind = .Nil}
}

init_add_types_to_state :: proc(s: ^Game_State, ts: ^I_Type_Set) {
	for r, ti in ts.rows {
		td := Type_Def_State{
			kind = ts.kind,
			name = strings.clone(r.name),
			subtype = strings.clone(""),
			subtype_x = strings.clone(""),
			properties = make([dynamic]State_Value_Property),
		}
		for p in ts.ints {
			prop := State_Value_Property{
				name = strings.clone(p.name),
				values = make([dynamic]State_Value, 0, 1),
			}
			append(&prop.values, State_Value{kind = .Int, int = p.values[ti]})
			append(&td.properties, prop)
		}
		for p in ts.strs {
			prop := State_Value_Property{
				name = strings.clone(p.name),
				values = make([dynamic]State_Value, 0, 1),
			}
			append(&prop.values, State_Value{kind = .Text, text = strings.clone(p.values[ti])})
			append(&td.properties, prop)
		}
		for p in ts.lisps {
			prop := State_Value_Property{
				name = strings.clone(p.name),
				values = make([dynamic]State_Value, 0, 1),
			}
			append(&prop.values, ival_to_state_value(p.values[ti]))
			append(&td.properties, prop)
		}
		append(&s.types, td)
	}
}

init_ordinal_suffix :: proc(n: i32) -> string {
	m := n % 10
	if m == 1 && n % 100 != 11 { return "st" }
	if m == 2 && n % 100 != 12 { return "nd" }
	if m == 3 && n % 100 != 13 { return "rd" }
	return "th"
}

init_unit_short_handle :: proc(st: ^Init_State, idx: int) -> string {
	u := &st.units[idx]
	if len(u.name) > 0 { return strings.clone(u.name) }
	ut := int(u.utype)
	typename := i_u_prop_str(st, ut, "short-name")
	if len(typename) == 0 { typename = i_u_prop_str(st, ut, "name") }
	if len(typename) == 0 { typename = itypes_type_name(&st.units_def, i32(ut)) }
	if u.number > 0 {
		return fmt.aprintf("%d%s %s", u.number, init_ordinal_suffix(u.number), typename)
	}
	return strings.clone(typename)
}

init_side_leader_desig :: proc(st: ^Init_State, si: int) -> string {
	u_slot := int(st.sides[si].self_unit)
	if u_slot < 0 || u_slot >= len(st.units) { return "" }
	u := &st.units[u_slot]
	if !u.used || !u.alive || !i_inside_area(st, u.x, u.y) { return "" }
	handle := init_unit_short_handle(st, u_slot)
	defer delete(handle)
	mobile := i_u_prop_int(st, int(u.utype), "speed") > 0
	advanced := i_u_prop_int(st, int(u.utype), "advanced") != 0
	kind := "leader" if mobile && !advanced else "capital"
	iswas := "is" if st.sides[si].ingame else "was"
	return fmt.aprintf("%s %s %s", kind, iswas, handle)
}

init_state_to_game_state :: proc(st: ^Init_State) -> Game_State {
	s := Game_State{
		module = strings.clone(st.module),
		title = strings.clone(st.title),
		blurb = strings.clone(st.blurb),
		version = strings.clone(st.version),
		genre = strings.clone(st.genre),
		active_side = -1,
		winner = -1,
		rng = Rng{seed = u32(st.rng_state)},
		types = make([dynamic]Type_Def_State),
		tables = make([dynamic]Table_State),
		globals = make([dynamic]Global_State),
		materials = make([dynamic]Material_Def_State),
		advances = make([dynamic]Advance_Def_State),
		sides = make([dynamic]Side_State),
		players = make([dynamic]Player_State),
		units = make([dynamic]Unit_State),
		doctrines = make([dynamic]Doctrine_State),
		agreements = make([dynamic]Agreement_State),
		scorekeepers = make([dynamic]Scorekeeper_State),
		history = make([dynamic]History_Event_State),
		past_units = make([dynamic]Past_Unit_State),
		commands = make([dynamic]Command_State),
		layers = World_Layers{
			terrain = make([dynamic]i8),
			aux = make([dynamic]Aux_Layer),
			elevations = make([dynamic]i16),
			people = make([dynamic]i8),
			control = make([dynamic]i8),
			materials = make([dynamic]Material_Layer),
			temperatures = make([dynamic]i16),
			clouds = make([dynamic]i16),
			cloud_bottoms = make([dynamic]i16),
			cloud_heights = make([dynamic]i16),
			winds = make([dynamic]i16),
			terrain_views = make([dynamic]Side_Layer),
			terrain_view_dates = make([dynamic]Side_Layer),
			aux_terrain_views = make([dynamic]Side_Layer),
			material_views = make([dynamic]Side_Layer),
			material_view_dates = make([dynamic]Side_Layer),
			temperature_views = make([dynamic]Side_Layer),
			temperature_view_dates = make([dynamic]Side_Layer),
			cloud_views = make([dynamic]Side_Layer),
			cloud_bottom_views = make([dynamic]Side_Layer),
			cloud_height_views = make([dynamic]Side_Layer),
			cloud_view_dates = make([dynamic]Side_Layer),
			wind_views = make([dynamic]Side_Layer),
			wind_view_dates = make([dynamic]Side_Layer),
			coverage = make([dynamic]Side_Layer),
			unit_views = make([dynamic]Unit_View),
			features = make([dynamic]Feature_State),
			feature_cells = make([dynamic]i16),
			users = make([dynamic]i16),
		},
	}
	// Units first so utype indices match st.units_def ids.
	init_add_types_to_state(&s, &st.units_def)
	init_add_types_to_state(&s, &st.terrain)
	init_add_types_to_state(&s, &st.materials)
	init_add_types_to_state(&s, &st.advances)
	for r in st.materials.rows {
		append(&s.materials, Material_Def_State{name = strings.clone(r.name)})
	}
	for r in st.advances.rows {
		append(&s.advances, Advance_Def_State{name = strings.clone(r.name)})
	}
	unit_type_count := len(st.units_def.rows)
	// Tables
	for t in st.tables {
		ts := Table_State{
			name = strings.clone(t.name),
			c1 = t.c1, c2 = t.c2, valtype = t.valtype,
			dflt = t.dflt, lo = t.lo, hi = t.hi,
			has_def = t.has_def,
			expr = State_Value{kind = .Nil},
		}
		append(&s.tables, ts)
	}
	// Globals in generated order for deterministic encoding.
	for row in gdl.GLOBAL_INT_DEFAULTS {
		gs := Global_State{key = strings.clone(row.name), values = make([dynamic]State_Value)}
		if v, ok := st.globals.ints[row.name]; ok {
			append(&gs.values, State_Value{kind = .Int, int = v})
		}
		append(&s.globals, gs)
	}
	for row in gdl.GLOBAL_STR_DEFAULTS {
		gs := Global_State{key = strings.clone(row.name), values = make([dynamic]State_Value)}
		if v, ok := st.globals.strs[row.name]; ok {
			append(&gs.values, State_Value{kind = .Text, text = strings.clone(v)})
		}
		append(&s.globals, gs)
	}
	for name in gdl.GLOBAL_LISP_PROPS {
		gs := Global_State{key = strings.clone(name), values = make([dynamic]State_Value)}
		if v, ok := st.globals.lisps[name]; ok {
			append(&gs.values, ival_to_state_value(v))
		}
		append(&s.globals, gs)
	}
	// Geometry
	a := &st.area
	s.geometry = World_Geometry{
		width = a.width, height = a.height,
		halfwidth = a.halfwidth, halfheight = a.halfheight,
		maxdim = a.maxdim, numcells = a.numcells,
		xwrap = a.xwrap,
		fullwidth = a.fullwidth, fullheight = a.fullheight,
		fullx = a.fullx, fully = a.fully,
		latitude = a.latitude, longitude = a.longitude,
		cellwidth = a.cellwidth, projection = a.projection,
		sunx = a.sunx, suny = a.suny,
		circumference = a.world_circumference,
		daylight_fraction = a.daylight_fraction,
		twilight_fraction = a.twilight_fraction,
		daylength = a.daylength, yearlength = a.yearlength,
		axial_tilt = a.axial_tilt,
		image_name = strings.clone(a.image_name),
	}
	for c in st.terrain_cells { append(&s.layers.terrain, c) }
	for e in st.elevations { append(&s.layers.elevations, e) }
	for p in st.people { append(&s.layers.people, p) }
	for a_idx in 0 ..< len(st.aux) {
		if len(st.aux[a_idx]) == 0 { continue }
		al := Aux_Layer{terrain_type = i32(a_idx)}
		for c in st.aux[a_idx] { append(&al.cells, c) }
		append(&s.layers.aux, al)
	}
	if st.control_def {
		for c in st.control { append(&s.layers.control, c) }
	}
	for m := 0; m < len(st.materials.rows); m += 1 {
		if !i_material_cell_defined(st, m) { continue }
		ml := Material_Layer{material_id = i32(m), cells = make([dynamic]i64)}
		for c in st.material_cells[m] { append(&ml.cells, c) }
		append(&s.layers.materials, ml)
	}
	if st.temps_def { for c in st.temperatures { append(&s.layers.temperatures, c) } }
	if st.clouds_def { for c in st.clouds { append(&s.layers.clouds, c) } }
	if st.cloud_bottoms_def { for c in st.cloud_bottoms { append(&s.layers.cloud_bottoms, c) } }
	if st.cloud_heights_def { for c in st.cloud_heights { append(&s.layers.cloud_heights, c) } }
	if st.winds_def { for c in st.winds { append(&s.layers.winds, c) } }
	if st.users_def { for c in st.users { append(&s.layers.users, c) } }
	for &f in st.features {
		append(&s.layers.features, Feature_State{
			id = f.id,
			feattype = strings.clone(f.feattype),
			name = strings.clone(f.name),
			size = f.size,
			x = f.x, y = f.y,
			xmin = f.xmin, xmax = f.xmax,
			ymin = f.ymin, ymax = f.ymax,
		})
	}
	for c in st.feature_cells { append(&s.layers.feature_cells, c) }
	view_layer_copy :: proc(dst: ^[dynamic]Side_Layer, sid, param: i32, src: []i16) {
		sl := Side_Layer{side_id = sid, param = param, cells = make([dynamic]i16, 0, len(src))}
		for c in src { append(&sl.cells, c) }
		append(dst, sl)
	}
	for si := 0; si < len(st.sides); si += 1 {
		side := &st.sides[si]
		sid := side.id
		if side.terrview_alloc {
			n := i_cell_count(st)
			sl := Side_Layer{side_id = sid, param = 0, cells = make([dynamic]i16)}
			for i := 0; i < n; i += 1 {
				v: i16 = 0
				if i < len(side.terrain_view_vals) { v = side.terrain_view_vals[i] }
				if si < len(st.view_sim.terrain_known) && i < len(st.view_sim.terrain_known[si]) &&
					st.view_sim.terrain_known[si][i] {
					x := i32(i % int(max(st.area.width, 1)))
					y := i32(i / int(max(st.area.width, 1)))
					if i_in_area(st, x, y) {
						v = i16(i_terrain_at(st, x, y) + 1)
					}
				}
				append(&sl.cells, v)
			}
			append(&s.layers.terrain_views, sl)
		}
		if side.terrview_date_alloc && len(side.terrain_view_dates) > 0 {
			view_layer_copy(&s.layers.terrain_view_dates, sid, 0, side.terrain_view_dates[:])
		}
		for t := 0; t < len(st.terrain.rows); t += 1 {
			if i_t_is_cell(st, t) { continue }
			if t < len(side.auxterrview) && len(side.auxterrview[t]) > 0 {
				view_layer_copy(&s.layers.aux_terrain_views, sid, i32(t), side.auxterrview[t][:])
			}
		}
		for m := 0; m < len(st.materials.rows); m += 1 {
			flag := m < len(st.view_sim.any_material_views_by_m) &&
				st.view_sim.any_material_views_by_m[m]
			if flag && m < len(side.materialview) && len(side.materialview[m]) > 0 {
				view_layer_copy(&s.layers.material_views, sid, i32(m), side.materialview[m][:])
			}
			if flag && m < len(side.materialview_dates) && len(side.materialview_dates[m]) > 0 {
				view_layer_copy(&s.layers.material_view_dates, sid, i32(m), side.materialview_dates[m][:])
			}
		}
		if len(side.tempview) > 0 {
			view_layer_copy(&s.layers.temperature_views, sid, 0, side.tempview[:])
		}
		if len(side.tempview_date) > 0 {
			view_layer_copy(&s.layers.temperature_view_dates, sid, 0, side.tempview_date[:])
		}
		if len(side.cloudview) > 0 {
			view_layer_copy(&s.layers.cloud_views, sid, 0, side.cloudview[:])
		}
		if len(side.cloudbottomview) > 0 {
			view_layer_copy(&s.layers.cloud_bottom_views, sid, 0, side.cloudbottomview[:])
		}
		if len(side.cloudheightview) > 0 {
			view_layer_copy(&s.layers.cloud_height_views, sid, 0, side.cloudheightview[:])
		}
		if len(side.cloudview_date) > 0 {
			view_layer_copy(&s.layers.cloud_view_dates, sid, 0, side.cloudview_date[:])
		}
		if len(side.windview) > 0 {
			view_layer_copy(&s.layers.wind_views, sid, 0, side.windview[:])
		}
		if len(side.windview_date) > 0 {
			view_layer_copy(&s.layers.wind_view_dates, sid, 0, side.windview_date[:])
		}
		if st.view_sim.active && si < len(st.view_sim.cover) {
			cl := Side_Layer{side_id = sid, cells = make([dynamic]i16)}
			for c in st.view_sim.cover[si] { append(&cl.cells, c) }
			append(&s.layers.coverage, cl)
		}
		if side.unit_views_alloc {
			uvs := Unit_View{side_id = sid, entries = make([dynamic]Unit_View_Entry)}
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					uv := i_uv_first_at(st, si, x, y)
					for uv >= 0 {
						v := &side.unit_views[uv]
						append(&uvs.entries, Unit_View_Entry{
							utype = v.utype,
							siden = v.siden,
							size = v.size,
							x = v.x,
							y = v.y,
							complete = v.complete,
							date = v.date,
							uid = v.uid,
							name = strings.clone(v.name),
							image_name = strings.clone(v.image_name),
						})
						uv = i_uv_traversal_next(st, si, uv, x, y)
					}
				}
			}
			if len(uvs.entries) > 0 {
				append(&s.layers.unit_views, uvs)
			} else {
				delete(uvs.entries)
			}
		}
	}
	for pu in st.past_units {
		append(&s.past_units, Past_Unit_State{
			id = pu.id,
			utype = pu.utype,
			x = pu.x, y = pu.y, z = pu.z,
			side_id = pu.side_id,
			name = strings.clone(pu.name),
			number = pu.number,
		})
	}
	for ev in st.hist_events {
		append(&s.history, History_Event_State{
			startdate = ev.startdate,
			enddate = ev.enddate,
			typ = strings.clone(dump_hevt_name(ev.type)),
			observers_all = ev.observers == -1,
			observers_mask = 0 if ev.observers == -1 else i64(ev.observers),
			data = ev.data,
		})
	}
	for c in st.command_log {
		append(&s.commands, command_clone(c))
	}
	// Sides sorted by id (real only)
	side_order := make([dynamic]int)
	defer delete(side_order)
	for sidx := 0; sidx < len(st.sides); sidx += 1 {
		if st.sides[sidx].id > 0 { append(&side_order, sidx) }
	}
	for i := 1; i < len(side_order); i += 1 {
		j := i
		for j > 0 && st.sides[side_order[j - 1]].id > st.sides[side_order[j]].id {
			tmp := side_order[j - 1]
			side_order[j - 1] = side_order[j]
			side_order[j] = tmp
			j -= 1
		}
	}
	slot_to_side_id := make(map[int]i32)
	defer delete(slot_to_side_id)
	for sidx in side_order {
		id := st.sides[sidx].id
		desig := init_side_name_desig(st, sidx)
		leader := init_side_leader_desig(st, sidx)
		append(&s.sides, Side_State{
			id = id,
			name = strings.clone(desig),
			leader = leader,
			finished = st.sides[sidx].finished_turn,
		})
		for slot in st.side_lists[sidx] {
			slot_to_side_id[int(slot)] = id
		}
	}
	// Units sorted by id.
	order := make([dynamic]int)
	defer delete(order)
	for u, ui in st.units {
		if u.used && u.alive && u.id > 0 { append(&order, ui) }
	}
	for i := 1; i < len(order); i += 1 {
		j := i
		for j > 0 && st.units[order[j - 1]].id > st.units[order[j]].id {
			tmp := order[j - 1]
			order[j - 1] = order[j]
			order[j] = tmp
			j -= 1
		}
	}
	for ui in order {
		u := &st.units[ui]
		side_id := i32(0)
		if int(u.side) >= 0 && int(u.side) < len(st.sides) {
			side_id = st.sides[u.side].id
		} else if sid, ok := slot_to_side_id[ui]; ok {
			side_id = sid
		}
		_ = unit_type_count
		orig_side_id: i32 = 0
		if int(u.origside) >= 0 && int(u.origside) < len(st.sides) {
			orig_side_id = st.sides[u.origside].id
		}
		us := Unit_State{
			id = u.id,
			utype = u.utype,
			side_id = side_id,
			orig_side_id = orig_side_id,
			x = u.x, y = u.y, z = u.z,
			hp = u.hp, acp = u.acp,
			transport_id = u.transport_id,
			alive = u.alive,
			name = strings.clone(u.name),
			image_name = strings.clone(u.image_name),
			number = u.number,
			cp = u.cp,
			cxp = u.cxp,
			morale = u.morale,
			tracking = u.tracking,
			point_value = u.point_value,
			appear = u.appear,
			disappear = u.disappear,
			supply = make([dynamic]i64),
			actor_present = u.act_present,
			init_acp = u.initacp,
			actual_moves = u.actualmoves,
			next_action = u.nextaction,
			has_plan = u.plan_present,
			plan = ph_plan_zero(),
		}
		for v in u.supply { append(&us.supply, v) }
		us.plan.kind = u.plan_type
		us.plan.creation_turn = u.plan_creation_turn
		us.plan.initial_turn = u.plan_initial_turn
		us.plan.final_turn = u.plan_final_turn
		us.plan.asleep = u.plan_asleep
		us.plan.reserve = u.plan_reserve
		us.plan.delayed = u.plan_delayed
		us.plan.waiting_for_tasks = u.plan_wait
		us.plan.ai_control = u.plan_aicontrol
		us.plan.supply_alarm = u.plan_supply_alarm
		us.plan.supply_is_low = u.plan_supply_is_low
		us.plan.waiting_for_transport = u.plan_wait_transport
		state_value_destroy(&us.plan.main_goal)
		us.plan.main_goal = ival_to_state_value(u.plan_maingoal)
		state_value_destroy(&us.plan.formation)
		us.plan.formation = ival_to_state_value(u.plan_formation)
		for t in u.tasks { append(&us.plan.tasks, t) }
		us.plan.last_action = u.plan_lastaction
		us.plan.last_result = u.plan_lastresult
		us.plan.last_task = u.plan_last_task
		us.plan.last_task_outcome = Task_Outcome(u.plan_last_task_outcome)
		us.plan.execs_this_turn = u.plan_execs_this_turn
		us.plan.funit_id = u.plan_funit_id
		append(&s.units, us)
	}
	return s
}

initialize_module_state :: proc(lib_root, module: string, seed: u64, variants: []string) -> (Game_State, string) {
	st := init_state_new(seed)
	st.quiet_notices = true
	err := init_run(&st, lib_root, module, seed, variants)
	gs := init_state_to_game_state(&st)
	init_state_destroy(&st)
	return gs, err
}

initialize_game_state :: proc(lib_root, game_path: string, seed: u64, variants: []string) -> (Game_State, string) {
	_ = variants
	st := init_state_new(seed)
	st.quiet_notices = true
	err := init_run_game_file(&st, lib_root, game_path, seed)
	gs := init_state_to_game_state(&st)
	init_state_destroy(&st)
	return gs, err
}

// ---- Synthesis: terrain generation helpers ----

i_tt_density :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "terrain-density", t1, t2) }
i_tt_adj_effect :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-effect", t1, t2) }
i_tt_adj_border :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-border", t1, t2) }
i_tt_adj_border_chance :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-border-chance", t1, t2) }
i_tt_adj_connection :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-connection", t1, t2) }
i_tt_adj_connection_chance :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-connection-chance", t1, t2) }
i_tt_adj_effect_chance :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-effect-chance", t1, t2) }
i_tt_adj_effect_passes :: proc(st: ^Init_State, t1, t2: int) -> i32 { return itable_get(st, "adjacent-terrain-effect-passes", t1, t2) }

i_random_point_xy :: proc(st: ^Init_State) -> (i32, i32) {
	x: i32 = 0
	y: i32 = 0
	w := st.area.width
	h := st.area.height
	tries := 500
	for tries > 0 {
		tries -= 1
		x = init_rng_xrandom(st, w)
		y = init_rng_xrandom(st, h - 2) + 1
		if i_inside_area(st, x, y) { return x, y }
	}
	return x, y
}

i_random_point_near_xy :: proc(st: ^Init_State, cx, cy, radius: i32) -> (i32, i32, bool) {
	if radius <= 0 { return 0, 0, false }
	tries := 500
	x: i32 = 0
	y: i32 = 0
	for tries > 0 {
		tries -= 1
		x = cx + init_rng_xrandom(st, 2 * radius + 1) - radius
		y = cy + init_rng_xrandom(st, 2 * radius + 1) - radius
		if i_inside_area(st, x, y) && i_distance(st, cx, cy, x, y) <= radius {
			return x, y, true
		}
	}
	return 0, 0, false
}

i_random_point_in_area :: proc(st: ^Init_State, cx, cy, rx_in, ry_in: i32) -> (i32, i32, bool) {
	rx := rx_in; ry := ry_in
	if rx < 0 { rx = 0 }
	if ry < 0 { ry = 0 }
	if rx == 0 && ry == 0 {
		if i_inside_area(st, cx, cy) { return cx, cy, true }
		return cx, cy, false
	}
	tries := 500
	x: i32 = 0; y: i32 = 0
	for tries > 0 {
		tries -= 1
		x = cx + init_rng_xrandom(st, 2 * rx + 1) - rx
		y = cy + init_rng_xrandom(st, 2 * ry + 1) - ry
		if i_inside_area(st, x, y) && i_distance(st, cx, cy, x, y) <= max(rx - ry, ry - rx) {
			return x, y, true
		}
	}
	return x, y, false
}

i_limit_layer_local :: proc(st: ^Init_State, layer: ^[dynamic]i16, hi, lo: i32) {
	for y := i32(0); y < st.area.height; y += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			if i_x_in_area(st, x, y) {
				idx := i_f_lidx(st, x, y)
				if idx >= 0 {
					v := i32(layer[idx])
					if v < lo { v = lo }
					if v > hi { v = hi }
					layer[idx] = i16(v)
				}
			}
		}
	}
}

i_make_blobs_local :: proc(st: ^Init_State, which: int, numblobs_in, blobradius, blobalt: i32) {
	layer: ^[dynamic]i16
	if which == 1 { layer = &st.tmp1 } else { layer = &st.tmp2 }
	for y := i32(0); y < st.area.height; y += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			if i_x_in_area(st, x, y) {
				idx := i_f_lidx(st, x, y)
				if idx >= 0 { layer[idx] = i16(MAXALT / 2) }
			}
		}
	}
	numblobs := max(numblobs_in, 1)
	maxdz := min(max(blobalt, 1), MAXALT / 2)
	for _ in 0 ..< numblobs {
		updown: i32 = 1 if init_rng_flip_coin(st) else -1
		x0, y0 := i_random_point_xy(st)
		if blobradius <= 0 {
			idx := i_f_lidx(st, x0, y0)
			if idx >= 0 {
				layer[idx] = i16(i32(layer[idx]) + updown * maxdz)
			}
		} else {
			x1 := x0 - blobradius
			y1 := y0 - blobradius
			x2 := x0 + blobradius
			y2 := y0 + blobradius
			for yy := y1; yy <= y2; yy += 1 {
				for xx := x1; xx <= x2; xx += 1 {
					if (xx - x1 + yy - y1 > blobradius) && (x2 - xx + y2 - yy > blobradius) {
						idx := i_f_lidx(st, xx, yy)
						if idx >= 0 {
							oz := i32(layer[idx])
							dz := updown * (maxdz + init_rng_xrandom(st, maxdz / 2))
							if !i_between(0, oz + dz, MAXALT) { dz /= 2 }
							if !i_between(0, oz + dz, MAXALT) { dz /= 2 }
							layer[idx] = i16(oz + dz)
						}
					}
				}
			}
		}
	}
	i_limit_layer_local(st, layer, MAXALT - 1, 0)
}

i_smooth_layer_local :: proc(st: ^Init_State, which: int, times: i32) {
	layer: ^[dynamic]i16
	if which == 1 { layer = &st.tmp1 }
	else if which == 2 { layer = &st.tmp2 }
	else { layer = &st.tmp3 }
	tmp := make([]i16, len(layer^))
	defer delete(tmp)
	for _ in 0 ..< times {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if i_x_in_area(st, x, y) {
					idx := i_f_lidx(st, x, y)
					if idx >= 0 {
						sum := i32(layer[idx])
						if i_inside_area(st, x, y) {
							for off in ([?][2]i32{{0,1},{1,0},{1,-1},{0,-1},{-1,0},{-1,1}}) {
								ni := i_f_lidx(st, x + off[0], y + off[1])
								if ni >= 0 { sum += i32(layer[ni]) }
							}
							sum /= NUMDIRS + 1
						} else {
							ndirs: i32 = 0
							for dir := i32(0); dir < NUMDIRS; dir += 1 {
								ox, oy, ok := i_point_in_dir(st, x, y, dir)
								if ok {
									ni := i_f_lidx(st, ox, oy)
									if ni >= 0 { sum += i32(layer[ni]) }
									ndirs += 1
								}
							}
							if ndirs > 0 { sum /= ndirs + 1 }
						}
						if idx < len(tmp) { tmp[idx] = i16(sum) }
					}
				}
			}
		}
		for y := i32(0); y < st.area.height; y += 1 {
			for x := i32(0); x < st.area.width; x += 1 {
				if i_x_in_area(st, x, y) {
					idx := i_f_lidx(st, x, y)
					if idx >= 0 && idx < len(tmp) { layer[idx] = tmp[idx] }
				}
			}
		}
	}
}

i_percentile_local :: proc(st: ^Init_State, layer: ^[dynamic]i16) -> [dynamic]i32 {
	i_limit_layer_local(st, layer, MAXALT - 1, 0)
	histo := make([]i32, MAXALT)
	defer delete(histo)
	for y := i32(1); y < st.area.height - 1; y += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			if i_x_inside_area(st, x, y) {
				idx := i_f_lidx(st, x, y)
				if idx >= 0 {
					v := int(layer[idx])
					if v >= 0 && v < int(MAXALT) { histo[v] += 1 }
				}
			}
		}
	}
	for i := 1; i < int(MAXALT); i += 1 { histo[i] += histo[i - 1] }
	total := histo[MAXALT - 1]
	pct := make([dynamic]i32, MAXALT)
	for i := 0; i < int(MAXALT); i += 1 {
		pct[i] = (100 * histo[i]) / total if total != 0 else 0
	}
	return pct
}

i_compose_area_local :: proc(st: ^Init_State, alts: []i32, wets: []i32) {
	nt := len(st.terrain.rows)
	if nt == 0 { return }
	// allocate terrain
	n := i_cell_count(st)
	st.terrain_cells = make([dynamic]i8)
	for i := 0; i < n; i += 1 { append(&st.terrain_cells, 0) }
	for y := i32(1); y < st.area.height - 1; y += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			idx := i_f_lidx(st, x, y)
			if idx < 0 { continue }
			rawalt := int(st.tmp1[idx])
			rawwet := int(st.tmp2[idx])
			found := -1
			if nt > 1 {
				for t := 0; t < nt; t += 1 {
					if i_t_is_cell(st, t) &&
						i_between(i32(i_t_prop_int(st, t, "alt-percentile-min")),
							alts[rawalt] if rawalt >= 0 && rawalt < len(alts) else 0,
							i32(i_t_prop_int(st, t, "alt-percentile-max"))) &&
						i_between(i32(i_t_prop_int(st, t, "wet-percentile-min")),
							wets[rawwet] if rawwet >= 0 && rawwet < len(wets) else 0,
							i32(i_t_prop_int(st, t, "wet-percentile-max"))) {
						found = t
						break
					}
				}
			} else {
				found = 0
			}
			t := found if found >= 0 else 0
			if t < nt { st.terrain_cells[idx] = i8(t) }
		}
	}
	if st.any_elev_variation {
		i_ensure_elev(st)
		raw_lo := make([]i32, nt)
		raw_hi := make([]i32, nt)
		defer delete(raw_lo); defer delete(raw_hi)
		for t := 0; t < nt; t += 1 { raw_lo[t] = MAXALT + 1; raw_hi[t] = -1 }
		for y := i32(1); y < st.area.height - 1; y += 1 {
			for x := i32(0); x < st.area.width; x += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				ii := i_f_lidx(st, x, y)
				if ii < 0 { continue }
				ti := int(st.terrain_cells[ii])
				v := i32(st.tmp1[ii])
				if ti < nt {
					if v < raw_lo[ti] { raw_lo[ti] = v }
					if v > raw_hi[ti] { raw_hi[ti] = v }
				}
			}
		}
		elev_lo := make([]i32, nt)
		elev_hi := make([]i32, nt)
		defer delete(elev_lo); defer delete(elev_hi)
		for t := 0; t < nt; t += 1 {
			elev_lo[t] = i32(i_t_prop_int(st, t, "elevation-min"))
			elev_hi[t] = i32(i_t_prop_int(st, t, "elevation-max"))
		}
		for t := 0; t < nt; t += 1 {
			for t2 := 0; t2 < nt; t2 += 1 {
				if i_between(elev_lo[t], elev_lo[t2], elev_hi[t]) ||
					i_between(elev_lo[t], elev_hi[t2], elev_hi[t]) {
					if elev_lo[t2] < elev_lo[t] { elev_lo[t] = elev_lo[t2] }
					if elev_hi[t2] > elev_hi[t] { elev_hi[t] = elev_hi[t2] }
					if raw_lo[t2] < raw_lo[t] { raw_lo[t] = raw_lo[t2] }
					if raw_hi[t2] > raw_hi[t] { raw_hi[t] = raw_hi[t2] }
				}
			}
		}
		raw_range := make([]i32, nt)
		elev_range := make([]i32, nt)
		defer delete(raw_range); defer delete(elev_range)
		for t := 0; t < nt; t += 1 {
			raw_range[t] = raw_hi[t] - raw_lo[t]
			elev_range[t] = i32(i_t_prop_int(st, t, "elevation-max") - i_t_prop_int(st, t, "elevation-min"))
		}
		for y := i32(1); y < st.area.height - 1; y += 1 {
			for x := i32(0); x < st.area.width; x += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				ii := i_f_lidx(st, x, y)
				if ii < 0 { continue }
				ti := int(st.terrain_cells[ii])
				if ti >= nt { continue }
				elev: i32 = 0
				if elev_range[ti] > 0 {
					if raw_range[ti] > 0 {
						raw_elev := i32(st.tmp1[ii])
						elev = ((raw_elev - raw_lo[ti]) * elev_range[ti]) / raw_range[ti]
					} else {
						elev = elev_range[ti] / 2
					}
				}
				lo := i32(i_t_prop_int(st, ti, "elevation-min"))
				hi := i32(i_t_prop_int(st, ti, "elevation-max"))
				elev += lo
				if elev < lo { elev = lo }
				if elev > hi { elev = hi }
				if ii < len(st.elevations) { st.elevations[ii] = i16(elev) }
			}
		}
	}
}


i_any_borders_in_dir :: proc(st: ^Init_State, x, y, dir: i32) -> bool {
	for b := 0; b < len(st.terrain.rows); b += 1 {
		if i_t_is_border(st, b) && b < len(st.aux) && len(st.aux[b]) > 0 &&
			i_aux_at(st, x, y, b) & (1 << uint(dir & 7)) != 0 {
			return true
		}
	}
	return false
}

i_border_at :: proc(st: ^Init_State, x, y, dir: i32, b: int) -> bool {
	if b >= len(st.aux) || len(st.aux[b]) == 0 { return false }
	bit := i32(1) << uint(dir & 7)
	return (i_aux_at(st, x, y, b) & bit) != 0
}

i_connection_at :: proc(st: ^Init_State, x, y, dir: i32, c: int) -> bool {
	if c >= len(st.aux) || len(st.aux[c]) == 0 { return false }
	bit := i32(1) << uint(dir & 7)
	return (i_aux_at(st, x, y, c) & bit) != 0
}

i_set_border_at :: proc(st: ^Init_State, x, y, dir: i32, t: int, onoff: bool) {
	if !i_t_is_border(st, t) { return }
	ox, oy, ok := i_point_in_dir(st, x, y, dir)
	if !ok { return }
	i_ensure_aux(st, t)
	bit := i32(1) << uint(dir & 7)
	old := i_aux_at(st, x, y, t)
	nv := old | bit if onoff else old & ~bit
	i_set_aux_at(st, x, y, t, nv)
	odir := i_dopp(dir)
	obit := i32(1) << uint(odir & 7)
	oold := i_aux_at(st, ox, oy, t)
	onv := oold | obit if onoff else oold & ~obit
	i_set_aux_at(st, ox, oy, t, onv)
}

i_set_connection_at :: proc(st: ^Init_State, x, y, dir: i32, t: int, onoff: bool) {
	if !i_t_is_connection(st, t) { return }
	ox, oy, ok := i_point_in_dir(st, x, y, dir)
	if !ok { return }
	i_ensure_aux(st, t)
	bit := i32(1) << uint(dir & 7)
	old := i_aux_at(st, x, y, t)
	nv := old | bit if onoff else old & ~bit
	i_set_aux_at(st, x, y, t, nv)
	odir := i_dopp(dir)
	obit := i32(1) << uint(odir & 7)
	oold := i_aux_at(st, ox, oy, t)
	onv := oold | obit if onoff else oold & ~obit
	i_set_aux_at(st, ox, oy, t, onv)
}

i_patch_linear_terrain :: proc(st: ^Init_State, t: int) {
	if i_t_is_border(st, t) {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				if i_aux_at(st, x, y, t) != 0 {
					for dir := i32(0); dir < NUMDIRS; dir += 1 {
						ox, oy, ok := i_point_in_dir(st, x, y, dir)
						if i_border_at(st, x, y, dir, t) && ok &&
							!i_border_at(st, ox, oy, i_dopp(dir), t) {
							i_set_border_at(st, x, y, dir, t, true)
						}
					}
				}
			}
		}
	} else if i_t_is_connection(st, t) {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				if i_aux_at(st, x, y, t) != 0 {
					for dir := i32(0); dir < NUMDIRS; dir += 1 {
						ox, oy, ok := i_point_in_dir(st, x, y, dir)
						if i_connection_at(st, x, y, dir, t) && ok &&
							!i_connection_at(st, ox, oy, i_dopp(dir), t) {
							i_set_connection_at(st, x, y, dir, t, true)
						}
					}
				}
			}
		}
	}
}

i_set_edge_elevation :: proc(st: ^Init_State, x, y: i32) {
	sumelev: i32 = 0
	numadj: i32 = 0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_interior_point_in_dir(st, x, y, dir)
		if ok {
			idx := i_f_lidx(st, ox, oy)
			if idx >= 0 && idx < len(st.elevations) { sumelev += i32(st.elevations[idx]) }
			numadj += 1
		}
	}
	if numadj > 0 {
		elev := sumelev / numadj
		if elev < st.minelev { elev = st.minelev }
		if elev > st.maxelev { elev = st.maxelev }
		i_set_elev_at(st, x, y, elev)
	}
}

i_set_edge_values :: proc(st: ^Init_State, x, y, t: i32) {
	if t >= 0 { i_set_terrain_at(st, x, y, t) }
	if st.elev_def { i_set_edge_elevation(st, x, y) }
}

i_add_edge_terrain :: proc(st: ^Init_State) {
	t := i32(init_globals_get_int(st, "edge-terrain"))
	if t < 0 || t >= i32(len(st.terrain.rows)) { t = 0 }
	halfheight := st.area.halfheight
	if !st.area.xwrap {
		for y := i32(0); y < halfheight; y += 1 {
			i_set_edge_values(st, halfheight - y, y, t)
			i_set_edge_values(st, 0, halfheight + y, t)
			i_set_edge_values(st, st.area.width - 1, y, t)
			i_set_edge_values(st, st.area.width - 1 - y, halfheight + y, t)
		}
	}
	for x := i32(0); x < st.area.width; x += 1 {
		i_set_edge_values(st, x, 0, t)
		i_set_edge_values(st, x, st.area.height - 1, t)
	}
}

i_fix_adjacent_terrain :: proc(st: ^Init_State) {
	nt := len(st.terrain.rows)
	can_effect := make([]bool, nt)
	defer delete(can_effect)
	anyadjeffects := false
	anyadjborders := false
	anyadjconnections := false
	for t := 0; t < nt; t += 1 {
		can_effect[t] = false
		for t2 := 0; t2 < nt; t2 += 1 {
			t3 := int(i_tt_adj_border(st, t, t2))
			if t3 >= 0 && i_tt_adj_border_chance(st, t, t2) != 0 {
				if t3 < nt && i_t_is_border(st, t3) { anyadjborders = true }
			}
			t3 = int(i_tt_adj_connection(st, t, t2))
			if t3 >= 0 && i_tt_adj_connection_chance(st, t, t2) != 0 {
				if t3 < nt && i_t_is_connection(st, t3) { anyadjconnections = true }
			}
			t3 = int(i_tt_adj_effect(st, t, t2))
			if t3 >= 0 && i_tt_adj_effect_chance(st, t, t2) != 0 {
				if t3 >= nt || !i_t_is_cell(st, t3) { break }
				anyadjeffects = true
				can_effect[t] = true
				break
			}
		}
	}
	if !anyadjeffects && !anyadjborders && !anyadjconnections { return }
	maxpasses := st.area.height
	passnum: i32 = 0
	for anyadjeffects && maxpasses > 0 {
		maxpasses -= 1
		anychanges := false
		tmp1 := make([]i16, int(st.area.width) * int(st.area.height))
		defer delete(tmp1)
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				idx := i_f_lidx(st, x, y)
				if idx < 0 { continue }
				t := int(st.terrain_cells[idx])
				tmp1[idx] = i16(t)
				if t < nt && can_effect[t] {
					for dir := i32(0); dir < NUMDIRS; dir += 1 {
						ox, oy, ok := i_point_in_dir(st, x, y, dir)
						if ok && i_in_area(st, ox, oy) {
							t2 := int(i_terrain_at(st, ox, oy))
							t3 := int(i_tt_adj_effect(st, t, t2))
							changechance := i_tt_adj_effect_chance(st, t, t2)
							changeagain := i_tt_adj_effect_passes(st, t, t2)
							if changeagain > -1 {
								changeagain = 1 if changeagain > i32(passnum) else 0
							} else {
								changeagain = 1
							}
							if t3 >= 0 && t3 < nt && i_t_is_cell(st, t3) && t3 != t &&
								init_rng_probability(st, changechance) && changeagain != 0 {
								tmp1[idx] = i16(t3)
								anychanges = true
								break
							}
						}
					}
				}
			}
		}
		passnum += 1
		if anychanges {
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					idx := i_f_lidx(st, x, y)
					if idx < 0 { continue }
					tv := i32(tmp1[idx])
					if tv >= 0 && int(tv) < nt { st.terrain_cells[idx] = i8(tv) }
				}
			}
		} else {
			break
		}
	}
	if anyadjborders || anyadjconnections {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				t := int(i_terrain_at(st, x, y))
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok {
						t2 := int(i_terrain_at(st, ox, oy)) if i_in_area(st, ox, oy) else 0
						t3 := int(i_tt_adj_border(st, t, t2))
						changechance := i_tt_adj_border_chance(st, t, t2)
						if t3 >= 0 && t3 < nt && i_t_is_border(st, t3) &&
							init_rng_probability(st, changechance) {
							if i_any_borders_in_dir(st, x, y, dir) {
								for tb := 0; tb < nt; tb += 1 {
									if i_t_is_border(st, tb) && tb < len(st.aux) && len(st.aux[tb]) > 0 {
										i_set_border_at(st, x, y, dir, tb, false)
									}
								}
							}
							i_set_border_at(st, x, y, dir, t3, true)
						}
						t3 = int(i_tt_adj_connection(st, t, t2))
						changechance = i_tt_adj_connection_chance(st, t, t2)
						if t3 >= 0 && t3 < nt && i_t_is_connection(st, t3) &&
							init_rng_probability(st, changechance) {
							for tb := 0; tb < nt; tb += 1 {
								if i_t_is_connection(st, tb) && tb < len(st.aux) && len(st.aux[tb]) > 0 {
									i_set_connection_at(st, x, y, dir, tb, false)
								}
							}
							i_set_connection_at(st, x, y, dir, t3, true)
						}
					}
				}
			}
		}
	}
}

i_flatten_liquid_terrain :: proc(st: ^Init_State) {
	if !st.elev_def || !st.any_elev_variation { return }
	nt := len(st.terrain.rows)
	liquid := make([]bool, nt)
	defer delete(liquid)
	any := false
	for t := 0; t < nt; t += 1 {
		liquid[t] = i_t_liquid(st, t) != 0
		if liquid[t] { any = true }
	}
	if !any { return }
	maxpasses := st.area.height
	for maxpasses > 0 {
		maxpasses -= 1
		anychanges := false
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				idx := i_f_lidx(st, x, y)
				if idx < 0 { continue }
				t1 := int(st.terrain_cells[idx])
				if t1 >= nt || !liquid[t1] { continue }
				highest := i32(st.elevations[idx])
				skip := false
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok {
						ni := i_f_lidx(st, ox, oy)
						if ni >= 0 {
							t2 := int(st.terrain_cells[ni])
							if t2 < nt && liquid[t2] {
								if i32(st.elevations[ni]) > highest { highest = i32(st.elevations[ni]) }
							} else {
								skip = true
								break
							}
						}
					}
				}
				if skip { continue }
				if highest != i32(st.elevations[idx]) {
					st.elevations[idx] = i16(highest)
					anychanges = true
				}
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok {
						ni := i_f_lidx(st, ox, oy)
						if ni >= 0 {
							t2 := int(st.terrain_cells[ni])
							if t2 < nt && liquid[t2] && highest != i32(st.elevations[ni]) {
								st.elevations[ni] = i16(highest)
								anychanges = true
							}
						}
					}
				}
			}
		}
		if !anychanges { break }
	}
	maxpasses = st.area.height
	for maxpasses > 0 {
		maxpasses -= 1
		anychanges := false
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_x_in_area(st, x, y) { continue }
				idx := i_f_lidx(st, x, y)
				if idx < 0 { continue }
				t1 := int(st.terrain_cells[idx])
				if t1 >= nt || !liquid[t1] { continue }
				lowest := i32(st.elevations[idx])
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok {
						ni := i_f_lidx(st, ox, oy)
						if ni >= 0 {
							t2 := int(st.terrain_cells[ni])
							if t2 < nt && liquid[t2] {
								if i32(st.elevations[ni]) < lowest { lowest = i32(st.elevations[ni]) }
							}
						}
					}
				}
				if lowest != i32(st.elevations[idx]) {
					st.elevations[idx] = i16(lowest)
					anychanges = true
				}
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_point_in_dir(st, x, y, dir)
					if ok {
						ni := i_f_lidx(st, ox, oy)
						if ni >= 0 {
							t2 := int(st.terrain_cells[ni])
							if t2 < nt && liquid[t2] && lowest != i32(st.elevations[ni]) {
								st.elevations[ni] = i16(lowest)
								anychanges = true
							}
						}
					}
				}
			}
		}
		if !anychanges { break }
	}
}

i_add_random_changes :: proc(st: ^Init_State) {
	nt := len(st.terrain.rows)
	any := false
	for t1 := 0; t1 < nt && !any; t1 += 1 {
		for t2 := 0; t2 < nt; t2 += 1 {
			if i_tt_density(st, t1, t2) > 0 { any = true; break }
		}
	}
	if !any { return }
	// Historical order: x outer, y inner (for_all_cells).
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			idx := i_f_lidx(st, x, y)
			if idx < 0 { continue }
			cur := int(st.terrain_cells[idx])
			for t2 := 0; t2 < nt; t2 += 1 {
				dens := i_tt_density(st, cur, t2)
				if dens > 0 && dens > init_rng_xrandom(st, 10000) {
					st.terrain_cells[idx] = i8(t2)
					break
				}
			}
		}
	}
}

// ---- Maze terrain synthesis (historical mkerr.c) ----

i_maze_solid_terrain :: proc(st: ^Init_State) -> i32 {
	if st.maze_numsolidtypes == 1 { return st.maze_solidtype }
	nt := len(st.terrain.rows)
	if nt <= 0 { return 0 }
	return init_rng_xrandom(st, i32(nt))
}

i_maze_room_terrain :: proc(st: ^Init_State) -> i32 {
	if st.maze_numroomtypes == 1 { return st.maze_roomtype }
	nt := len(st.terrain.rows)
	if nt <= 0 { return 0 }
	return init_rng_xrandom(st, i32(nt))
}

i_maze_passage_terrain :: proc(st: ^Init_State) -> i32 {
	if st.maze_numpassagetypes == 1 { return st.maze_passagetype }
	nt := len(st.terrain.rows)
	if nt <= 0 { return 0 }
	return init_rng_xrandom(st, i32(nt))
}

i_maze_num_open_adj :: proc(st: ^Init_State, x, y: i32) -> i32 {
	rslt: i32 = 0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		nx, ny, _ := i_point_in_dir(st, x, y, dir)
		tt := i_terrain_at(st, nx, ny)
		if i_t_prop_int(st, int(tt), "maze-room-occurrence") > 0 ||
			i_t_prop_int(st, int(tt), "maze-passage-occurrence") > 0 {
			rslt += 1
		}
	}
	return rslt
}

i_set_room_interior :: proc(st: ^Init_State, x, y: i32) {
	t := i_maze_room_terrain(st)
	i_set_terrain_at(st, x, y, t)
}

i_maze_apply_to_area :: proc(st: ^Init_State, x0, y0, dist_in: i32, room: bool) {
	dist := min(dist_in, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y - y1 if y < y0 else dist)
			x2 := x0 + (y2 - y if y > y0 else dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					wx := i_wrapx(st, x)
					if room {
						i_set_room_interior(st, wx, y)
					}
				}
			}
		}
	}
}

i_maze_test_segment :: proc(st: ^Init_State, x, y, dir: i32) -> bool {
	_, _, ok := i_interior_point_in_dir(st, x, y, dir)
	return ok
}

i_maze_sort_segments :: proc(st: ^Init_State, x, y: i32, dirchoices: []i32, numchoices: i32) -> i32 {
	if numchoices == 2 {
		nx, ny, _ := i_point_in_dir(st, x, y, dirchoices[0])
		t := i_terrain_at(st, nx, ny)
		w0: i32 = 0
		if i_t_prop_int(st, int(t), "maze-room-occurrence") > 0 { w0 = 2 }
		else if i_t_prop_int(st, int(t), "maze-passage-occurrence") > 0 { w0 = 1 }
		nx2, ny2, _ := i_point_in_dir(st, x, y, dirchoices[1])
		t2 := i_terrain_at(st, nx2, ny2)
		w1: i32 = 0
		if i_t_prop_int(st, int(t2), "maze-room-occurrence") > 0 { w1 = 2 }
		else if i_t_prop_int(st, int(t2), "maze-passage-occurrence") > 0 { w1 = 1 }
		if w1 > w0 || (w1 == w0 && init_rng_flip_coin(st)) {
			tmp := dirchoices[0]
			dirchoices[0] = dirchoices[1]
			dirchoices[1] = tmp
		}
	}
	return numchoices
}

i_maze_lay_segment :: proc(st: ^Init_State, x, y, dir: i32) -> i32 {
	_, _, ok := i_interior_point_in_dir(st, x, y, dir)
	if ok {
		t := i_terrain_at(st, x, y)
		if i_t_prop_int(st, int(t), "occurrence") > 0 {
			i_set_terrain_at(st, x, y, i_maze_passage_terrain(st))
			st.maze_numpassagecells += 1
		}
		return 1
	}
	return 0
}

i_maze_apply_to_path :: proc(st: ^Init_State, fx, fy, tx, ty: i32) {
	i := i32(500)
	x := fx
	y := fy
	for !(x == tx && y == ty) && i > 0 {
		i -= 1
		dx := tx - x
		dy := ty - y
		if st.area.xwrap {
			// Historical quirk: wrap adjustments compare against original fx.
			dxa := (tx + st.area.width) - fx
			absdx := dx < 0 ? -dx : dx
			absdxa := dxa < 0 ? -dxa : dxa
			if absdx > absdxa { dx = dxa }
			dxa = (tx - st.area.width) - fx
			absdx = dx < 0 ? -dx : dx
			absdxa = dxa < 0 ? -dxa : dxa
			if absdx > absdxa { dx = dxa }
		}
		axis: i32 = -1
		hextant: i32 = -1
		if dx == 0 {
			axis = 0 if dy > 0 else 3 // NORTHEAST=0, SOUTHWEST=3
		} else if dy == 0 {
			axis = 1 if dx > 0 else 4 // EAST=1, WEST=4
		} else if dx == -dy {
			axis = 5 if dy > 0 else 2 // NORTHWEST=5, SOUTHEAST=2
		} else if dx > 0 {
			adx := dx
			ady := dy < 0 ? -dy : dy
			hextant = 1 if dy > 0 else (2 if adx > ady else 3)
		} else {
			adx := -dx
			ady := dy < 0 ? -dy : dy
			hextant = 4 if dy < 0 else (5 if adx > ady else 0)
		}
		dirchoices: [6]i32
		numchoices: i32 = 0
		d1: i32 = -1
		d2: i32 = -1
		if axis >= 0 {
			d1 = axis; d2 = axis
			if i_maze_test_segment(st, x, y, d1) {
				dirchoices[numchoices] = axis
				numchoices += 1
			}
		}
		if hextant >= 0 {
			d1 = i_dleft(hextant)
			d2 = hextant
			if i_maze_test_segment(st, x, y, d1) {
				dirchoices[numchoices] = d1
				numchoices += 1
			}
			if i_maze_test_segment(st, x, y, d2) {
				dirchoices[numchoices] = d2
				numchoices += 1
			}
		}
		if numchoices > 1 {
			numchoices = i_maze_sort_segments(st, x, y, dirchoices[:], numchoices)
		}
		if !i_inside_area(st, x, y) { return }
		moved := false
		j: i32 = 0
		for j < numchoices {
			sig := i_maze_lay_segment(st, x, y, dirchoices[j])
			if sig > 0 {
				x += DIRX[dirchoices[j]]
				y += DIRY[dirchoices[j]]
				moved = true
				break
			} else if sig < 0 {
				return
			}
			j += 1
		}
		if !moved {
			shortestnumchoices := numchoices
			d3 := i_dleft(d1)
			d4 := i_dright(d2)
			if i_maze_test_segment(st, x, y, d3) {
				dirchoices[numchoices] = d3
				numchoices += 1
			}
			if i_maze_test_segment(st, x, y, d4) {
				dirchoices[numchoices] = d4
				numchoices += 1
			}
			if numchoices > shortestnumchoices + 1 {
				_ = i_maze_sort_segments(st, x, y, dirchoices[shortestnumchoices:], numchoices - shortestnumchoices)
			}
			j = shortestnumchoices
			for j < numchoices {
				sig := i_maze_lay_segment(st, x, y, dirchoices[j])
				if sig > 0 {
					x += DIRX[dirchoices[j]]
					y += DIRY[dirchoices[j]]
					break
				} else if sig < 0 {
					return
				}
				j += 1
			}
		}
	}
}

i_dig_maze_path :: proc(st: ^Init_State, x1_in, y1_in, dir1_in: i32) {
	dir1 := dir1_in
	nx: i32 = 0
	ny: i32 = 0
	ok := false
	guard := 0
	for !ok && guard < 10000 {
		guard += 1
		nx, ny, ok = i_interior_point_in_dir(st, x1_in, y1_in, dir1)
		if !ok { dir1 = init_rng_random_dir(st) }
	}
	x := x1_in
	y := y1_in
	dir := dir1
	for _iter := i32(0); _iter < st.area.maxdim; _iter += 1 {
		nx, ny, ok = i_interior_point_in_dir(st, x, y, dir)
		if !ok { break }
		found := false
		t := i_terrain_at(st, nx, ny)
		if i_t_prop_int(st, int(t), "occurrence") > 0 && i_maze_num_open_adj(st, nx, ny) == 1 {
			found = true
		} else {
			for dir2 := i32(0); dir2 < NUMDIRS; dir2 += 1 {
				nx, ny, _ = i_point_in_dir(st, x, y, dir2)
				if i_inside_area(st, nx, ny) {
					tt := i_terrain_at(st, nx, ny)
					if i_t_prop_int(st, int(tt), "occurrence") > 0 && i_maze_num_open_adj(st, nx, ny) == 1 {
						found = true
						dir = dir2
						break
					}
				}
			}
			if !found {
				for dir2 := i32(0); dir2 < NUMDIRS; dir2 += 1 {
					nx, ny, _ = i_point_in_dir(st, x, y, dir2)
					if i_inside_area(st, nx, ny) {
						tt := i_terrain_at(st, nx, ny)
						if i_t_prop_int(st, int(tt), "occurrence") > 0 && i_maze_num_open_adj(st, nx, ny) == 2 {
							found = true
							dir = dir2
							break
						}
					}
				}
			}
		}
		if found {
			i_set_terrain_at(st, nx, ny, i_maze_passage_terrain(st))
			st.maze_numpassagecells += 1
		} else {
			return
		}
		if init_rng_probability(st, 20) {
			i_dig_maze_path(st, nx, ny, i_dleft(dir))
			i_dig_maze_path(st, nx, ny, i_dright(dir))
		} else {
			x = nx
			y = ny
			if init_rng_probability(st, 50) {
				// keep dir
			} else {
				dir = init_rng_random_dir(st)
			}
		}
	}
}

i_dig_maze_path_between :: proc(st: ^Init_State, x1, y1, x2, y2: i32) {
	i_maze_apply_to_path(st, x1, y1, x2, y2)
}

i_make_maze_terrain :: proc(st: ^Init_State) -> bool {
	if i_terrain_defined(st) { return false }
	nt := len(st.terrain.rows)
	st.maze_numsolidtypes = 0
	st.maze_numroomtypes = 0
	st.maze_numpassagetypes = 0
	st.maze_sumsolidoccur = 0
	st.maze_sumroomoccur = 0
	st.maze_sumpassageoccur = 0
	st.maze_solidtype = -1
	st.maze_roomtype = -1
	st.maze_passagetype = -1
	st.maze_numpassagecells = 0
	for t := 0; t < nt; t += 1 {
		n := i32(i_t_prop_int(st, t, "occurrence"))
		if n > 0 {
			st.maze_sumsolidoccur += n
			st.maze_numsolidtypes += 1
			st.maze_solidtype = i32(t)
		}
		n = i32(i_t_prop_int(st, t, "maze-room-occurrence"))
		if n > 0 {
			st.maze_sumroomoccur += n
			st.maze_numroomtypes += 1
			st.maze_roomtype = i32(t)
		}
		n = i32(i_t_prop_int(st, t, "maze-passage-occurrence"))
		if n > 0 {
			st.maze_sumpassageoccur += n
			st.maze_numpassagetypes += 1
			st.maze_passagetype = i32(t)
		}
	}
	if st.maze_numsolidtypes + st.maze_numroomtypes + st.maze_numpassagetypes < 2 { return false }
	i_ensure_terrain(st)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if i_x_in_area(st, x, y) {
				i_set_terrain_at(st, x, y, i_maze_solid_terrain(st))
			}
		}
	}
	i_add_edge_terrain(st)
	numcells := st.area.numcells
	numrooms: i32 = 0
	roomx := make([dynamic]i32)
	roomy := make([dynamic]i32)
	defer delete(roomx)
	defer delete(roomy)
	room_density := i32(init_globals_get_int(st, "maze-room-density"))
	if room_density > 0 {
		roomcells := i32(7)
		roomradius := i32(1)
		numrooms = ((numcells * room_density) / 10000) / roomcells
		for i := i32(0); i < numrooms; i += 1 {
			x1, y1 := i_random_point_xy(st)
			i_maze_apply_to_area(st, x1, y1, roomradius, true)
			append(&roomx, x1)
			append(&roomy, y1)
		}
	}
	passage_density := i32(init_globals_get_int(st, "maze-passage-density"))
	if passage_density > 0 {
		numpassagecellsneeded := (numcells * passage_density) / 10000
		for i := i32(0); i < numrooms - 1; i += 1 {
			if init_rng_flip_coin(st) {
				i_dig_maze_path_between(st, roomx[i], roomy[i], roomx[i+1], roomy[i+1])
			} else {
				x1, y1 := i_random_point_xy(st)
				i_dig_maze_path_between(st, roomx[i], roomy[i], x1, y1)
				i_dig_maze_path_between(st, x1, y1, roomx[i+1], roomy[i+1])
			}
		}
		for _tries := i32(0); _tries < numcells / 2; _tries += 1 {
			if st.maze_numpassagecells >= numpassagecellsneeded { break }
			x1, y1 := i_random_point_xy(st)
			tt := i_terrain_at(st, x1, y1)
			if i_t_prop_int(st, int(tt), "maze-room-occurrence") > 0 ||
				i_t_prop_int(st, int(tt), "maze-passage-occurrence") > 0 {
				i_dig_maze_path(st, x1, y1, init_rng_random_dir(st))
			}
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				tt := i_terrain_at(st, x, y)
				if i_t_prop_int(st, int(tt), "maze-passage-occurrence") > 0 &&
					i_maze_num_open_adj(st, x, y) >= NUMDIRS - 1 {
					i_set_terrain_at(st, x, y, i_maze_solid_terrain(st))
				}
			}
		}
	}
	i_add_edge_terrain(st)
	return true
}

i_make_fractal_terrain :: proc(st: ^Init_State) -> bool {
	if i_terrain_defined(st) { return false }
	if st.area.width < 9 || st.area.height < 9 { return false }
	n := i_cell_count(st)
	st.tmp1 = make([dynamic]i16); for i := 0; i < n; i += 1 { append(&st.tmp1, 0) }
	st.tmp2 = make([dynamic]i16); for i := 0; i < n; i += 1 { append(&st.tmp2, 0) }
	st.tmp3 = make([dynamic]i16); for i := 0; i < n; i += 1 { append(&st.tmp3, 0) }
	numcells := i64(st.area.numcells)
	alt_density := init_globals_get_int(st, "alt-blob-density")
	alt_size := init_globals_get_int(st, "alt-blob-size")
	alt_height := init_globals_get_int(st, "alt-blob-height")
	wet_density := init_globals_get_int(st, "wet-blob-density")
	wet_size := init_globals_get_int(st, "wet-blob-size")
	wet_height := init_globals_get_int(st, "wet-blob-height")
	if alt_density > 0 {
		actualcells := i32((alt_size * numcells) / 10000)
		alt_radius := i_isqrt((actualcells * 4) / 3) / 2
		alt_numblobs := (alt_density * numcells) / 10000
		i_make_blobs_local(st, 1, i32(alt_numblobs), alt_radius, i32(alt_height))
		i_smooth_layer_local(st, 1, i32(init_globals_get_int(st, "alt-smoothing")))
	}
	if wet_density > 0 {
		actualcells := i32((wet_size * numcells) / 10000)
		wet_radius := i_isqrt((actualcells * 4) / 3) / 2
		wet_numblobs := (wet_density * numcells) / 10000
		i_make_blobs_local(st, 2, i32(wet_numblobs), wet_radius, i32(wet_height))
		i_smooth_layer_local(st, 2, i32(init_globals_get_int(st, "wet-smoothing")))
	}
	alts := i_percentile_local(st, &st.tmp1)
	defer delete(alts)
	wets := i_percentile_local(st, &st.tmp2)
	defer delete(wets)
	i_compose_area_local(st, alts[:], wets[:])
	i_add_random_changes(st)
	i_fix_adjacent_terrain(st)
	i_add_edge_terrain(st)
	i_flatten_liquid_terrain(st)
	return true
}

i_make_random_terrain :: proc(st: ^Init_State) -> bool {
	if i_terrain_defined(st) { return false }
	nt := len(st.terrain.rows)
	cellsum: i32 = 0
	cum := make([]i32, nt)
	defer delete(cum)
	for t := 0; t < nt; t += 1 {
		if i_t_is_cell(st, t) { cellsum += i32(i_t_prop_int(st, t, "occurrence")) }
		cum[t] = cellsum
	}
	n := i_cell_count(st)
	st.terrain_cells = make([dynamic]i8); for i := 0; i < n; i += 1 { append(&st.terrain_cells, 0) }
	if !st.elev_def && st.any_elev_variation { i_ensure_elev(st) }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			nv := init_rng_xrandom(st, cellsum + 1)
			tt := 0
			for t := 0; t < nt; t += 1 {
				if nv <= cum[t] && i_t_is_cell(st, t) { tt = t; break }
			}
			idx := i_f_lidx(st, x, y)
			if idx >= 0 { st.terrain_cells[idx] = i8(tt) }
			if st.elev_def && st.any_elev_variation {
				emin := i_t_prop_int(st, tt, "elevation-min")
				emax := i_t_prop_int(st, tt, "elevation-max")
				elevrange := i32(emax - emin + 1)
				elev := init_rng_xrandom(st, elevrange) + i32(emin)
				if idx >= 0 && idx < len(st.elevations) { st.elevations[idx] = i16(elev) }
			}
		}
	}
	i_add_edge_terrain(st)
	for t := 0; t < nt; t += 1 {
		sub := i_t_prop_int(st, t, "subtype")
		if sub == 1 || sub == 2 {
			occur := i32(i_t_prop_int(st, t, "occurrence"))
			if occur > 0 {
				for x := i32(0); x < st.area.width; x += 1 {
					for y := i32(1); y < st.area.height - 1; y += 1 {
						if !i_x_inside_area(st, x, y) { continue }
						for dir := i32(0); dir < NUMDIRS; dir += 1 {
							if init_rng_xrandom(st, 10000) < occur {
								if sub == 1 {
									i_set_border_at(st, x, y, dir, t, true)
								} else {
									i_set_connection_at(st, x, y, dir, t, true)
								}
							}
						}
					}
				}
			}
		}
	}
	return true
}

// ---- Synthesis: country placement ----

i_side_ensure_counts :: proc(st: ^Init_State, si: int) {
	if si < 0 || si >= len(st.sides) { return }
	nu := len(st.units_def.rows)
	s := &st.sides[si]
	for len(s.numunits) < nu { append(&s.numunits, 0) }
	for len(s.counts) < nu { append(&s.counts, 1) }
	for len(s.unitnamers) < nu { append(&s.unitnamers, strings.clone("")) }
}

i_side_find_by_name :: proc(st: ^Init_State, name: string) -> int {
	if len(name) == 0 { return -1 }
	for s, i in st.sides {
		if s.name == name || s.noun == name || s.pluralnoun == name || s.adjective == name {
			return i
		}
	}
	return -1
}

i_match_possible_item :: proc(st: ^Init_State, v: I_Val, side_idx: int) -> bool {
	side := &st.sides[side_idx]
	side_is_indep := side.id == 0
	#partial switch v.kind {
	case .Text:
		if side_is_indep { return v.text == "independent" }
		return side.sideclass == v.text
	case .Sym:
		// Historical fn_test_side_in_sideclass returns permissive TRUE for
		// non-string/number/list objects (including unquoted symbols).
		return true
	case .Int, .Fixed:
		if side_is_indep { return v.int == 0 }
		return i32(v.int) == side.id
	case .List:
		for it in v.list {
			if i_match_possible_item(st, it, side_idx) { return true }
		}
		return false
	}
	return false
}

i_eval_possible_boolean :: proc(st: ^Init_State, v: I_Val, side_idx: int) -> bool {
	if v.kind == .Nil { return true }
	if v.kind == .List && len(v.list) > 0 && v.list[0].kind == .Sym {
		op := v.list[0].text
		if op == "and" {
			a := i_eval_possible_boolean(st, v.list[1] if len(v.list) > 1 else ival_nil(), side_idx)
			b := i_eval_possible_boolean(st, v.list[2] if len(v.list) > 2 else ival_nil(), side_idx)
			return a && b
		}
		if op == "or" {
			a := i_eval_possible_boolean(st, v.list[1] if len(v.list) > 1 else ival_nil(), side_idx)
			b := i_eval_possible_boolean(st, v.list[2] if len(v.list) > 2 else ival_nil(), side_idx)
			return a || b
		}
		if op == "not" {
			a := i_eval_possible_boolean(st, v.list[1] if len(v.list) > 1 else ival_nil(), side_idx)
			return !a
		}
	}
	if v.kind == .List {
		for it in v.list {
			if i_match_possible_item(st, it, side_idx) { return true }
		}
		return false
	}
	return i_match_possible_item(st, v, side_idx)
}

i_type_allowed_on_side :: proc(st: ^Init_State, u: int, side_idx: int) -> bool {
	if side_idx < 0 || side_idx >= len(st.sides) { return false }
	nu := len(st.units_def.rows)
	s := &st.sides[side_idx]
	if len(s.uavail) == nu {
		return s.uavail[u] if u >= 0 && u < nu else false
	}
	vals := make([dynamic]bool)
	for i := 0; i < nu; i += 1 {
		v := i_u_prop_lisp(st, i, "possible-sides")
		res := i_eval_possible_boolean(st, v, side_idx)
		ival_destroy(&v)
		append(&vals, res)
	}
	// transfer
	delete(s.uavail)
	s.uavail = vals
	return s.uavail[u] if u >= 0 && u < nu else false
}

i_find_unit_by_id :: proc(st: ^Init_State, id: i32) -> int {
	// Historical unitlist prepends new units, so lookups see newest first.
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.id == id { return i }
	}
	return -1
}

i_find_unit_by_name :: proc(st: ^Init_State, name: string) -> int {
	// Historical find_unit_by_name scans unitlist newest-first.
	for i := len(st.units) - 1; i >= 0; i -= 1 {
		u := &st.units[i]
		if u.used && u.name == name { return i }
	}
	return -1
}

i_hu_in_play :: proc(st: ^Init_State, idx: int) -> bool {
	if idx < 0 || idx >= len(st.units) { return false }
	u := &st.units[idx]
	return u.used && u.alive && i_inside_area(st, u.x, u.y)
}

i_hu_completed :: proc(st: ^Init_State, idx: int) -> bool {
	u := &st.units[idx]
	return u.cp >= i32(i_u_prop_int(st, int(u.utype), "cp"))
}

i_actual_advantage :: proc(st: ^Init_State, side_idx: int) -> i32 {
	adv := max(st.sides[side_idx].advantage, 1)
	s := &st.sides[side_idx]
	if s.has_player && s.player_id >= 0 {
		for pl in st.players {
			if pl.id == s.player_id { return pl.advantage }
		}
	}
	return adv
}

i_country_is_complete :: proc(st: ^Init_State, side_idx: int, runs: i32) -> bool {
	if side_idx == 0 { return true }
	if side_idx >= len(st.sides) { return true }
	if !st.sides[side_idx].ingame { return true }
	sideadv := max(st.sides[side_idx].advantage, 1)
	advantage := i_actual_advantage(st, side_idx)
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	totunits: i32 = 0
	if side_idx < len(st.side_lists) {
		for slot in st.side_lists[side_idx] {
			if int(slot) >= 0 && int(slot) < len(st.units) && i_hu_in_play(st, int(slot)) {
				totunits += 1
				ut := int(st.units[slot].utype)
				if ut >= 0 && ut < nu { counts[ut] += 1 }
			}
		}
	}
	if runs > 0 { return totunits > 0 }
	for u := 0; u < nu; u += 1 {
		sw := i32(i_u_prop_int(st, u, "start-with"))
		if counts[u] < (sw * advantage) / sideadv { return false }
	}
	return true
}

i_lisp_remove_from_list :: proc(list: I_Val, element: I_Val) -> I_Val {
	// list is passed owned; returns new owned list
	out := ival_list()
	if list.kind == .List {
		for it in list.list {
			if !init_types_equal(it, element) { append(&out.list, ival_clone(it)) }
		}
	}
	if len(out.list) == 0 { delete(out.list); return ival_nil() }
	return out
}

i_add_preexisting_units :: proc(st: ^Init_State, side_idx: int, runs: i32) {
	any_side_possible := false
	for u in st.units {
		if u.used && u.alive && u.sides_lisp.kind != .Nil { any_side_possible = true; break }
	}
	if i_country_is_complete(st, side_idx, runs) { return }
	possunits := ival_clone(st.sides[side_idx].possible_units)
	if possunits.kind != .Nil && possunits.kind != .List {
		ival_destroy(&possunits)
		possunits = ival_nil()
	}
	if possunits.kind != .Nil || any_side_possible {
		if any_side_possible {
			order := make([dynamic]i32, len(st.unit_order))
			copy(order[:], st.unit_order[:])
			defer delete(order)
			for slot32 in order {
				slot := int(slot32)
				if int(slot) < 0 || int(slot) >= len(st.units) || !st.units[slot].used { continue }
				lis := &st.units[slot].sides_lisp
				if lis.kind == .Nil { continue }
				matched := false
				if lis.kind == .Text || lis.kind == .Sym {
					matched = i_side_find_by_name(st, lis.text) == side_idx
				} else if lis.kind == .List {
					for head in lis.list {
						if head.kind == .Text {
							if i_side_find_by_name(st, head.text) == side_idx {
								matched = true; break
							}
						}
					}
				}
				if matched {
					idv := ival_int(i64(st.units[slot].id))
					if possunits.kind == .Nil {
						possunits = ival_list()
						append(&possunits.list, idv)
					} else {
						newl := ival_list()
						append(&newl.list, idv)
						for it in possunits.list { append(&newl.list, ival_clone(it)) }
						ival_destroy(&possunits)
						possunits = newl
					}
				}
			}
		}
		tries := 1000
		for possunits.kind != .Nil && !i_country_is_complete(st, side_idx, runs) {
			if tries == 0 { break }
			tries -= 1
			cache: i64 = 0
			chosen := init_choose_weighted(st, possunits, &cache, false)
			if chosen.kind == .Nil { ival_destroy(&chosen); break }
			next_poss := i_lisp_remove_from_list(possunits, chosen)
			ival_destroy(&possunits)
			possunits = next_poss
			uidx := -1
			if s, ok := ival_as_text(chosen); ok && chosen.kind == .Text {
				uidx = i_find_unit_by_name(st, s)
			} else if n, ok := ival_as_num(chosen); ok {
				uidx = i_find_unit_by_id(st, i32(n))
			}
			if uidx >= 0 {
				init_unit_set_side(st, uidx, side_idx)
				st.units[uidx].origside = st.sides[side_idx].id
			}
			ival_destroy(&chosen)
		}
	}
	ival_destroy(&possunits)
}

i_country_count_area :: proc(st: ^Init_State, x0, y0: i32) {
	dist := min(st.tmpradius, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y - y1 if y < y0 else dist)
			x2 := x0 + (y2 - y if y > y0 else dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					xx := i_wrapx(st, x)
					t := i_terrain_at(st, xx, y)
					if int(t) < len(st.country_numcells) {
						st.country_numcells[t] += 1
					}
				}
			}
		}
	}
}

i_good_place :: proc(st: ^Init_State, cx, cy: i32) -> bool {
	toofar := true
	notfirst := false
	for s in st.sides {
		px := s.startx; py := s.starty
		if i_inside_area(st, px, py) {
			notfirst = true
			dist := i_distance(st, cx, cy, px, py)
			if dist < st.curmindistance { return false }
			if st.curmaxdistance < 0 || dist < st.curmaxdistance { toofar = false }
		}
	}
	if toofar && notfirst { return false }
	nt := len(st.terrain.rows)
	for len(st.country_numcells) < nt { append(&st.country_numcells, 0) }
	for t := 0; t < nt; t += 1 { st.country_numcells[t] = 0 }
	i_country_count_area(st, cx, cy)
	for t := 0; t < nt; t += 1 {
		mn := i32(i_t_prop_int(st, t, "country-terrain-min"))
		if st.country_numcells[t] < mn { return false }
		mx := i32(i_t_prop_int(st, t, "country-terrain-max"))
		if mx >= 0 && st.country_numcells[t] > mx { return false }
	}
	return true
}

// mode 0: good_place, 1: valid_unit_place, 2: possible_unit_place
i_search_around :: proc(st: ^Init_State, x0, y0, maxdist_in, incr: i32, mode: int, u: int) -> (i32, i32, bool) {
	area := &st.area
	maxdist := max(min(maxdist_in, area.width), min(maxdist_in, area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= maxdist {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := i_dopp(dir + clockwise)
				x := x1 + i * DIRX[dir2] * incr
				y := y1 + i * DIRY[dir2] * incr
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) {
					ok := false
					switch mode {
					case 0: ok = i_good_place(st, xw, y)
					case 1: ok = i_valid_unit_place(st, u, xw, y)
					case 2: ok = i_possible_unit_place(st, xw, y)
					}
					if ok { return xw, y, true }
				}
			}
		}
		dist += incr
	}
	return 0, 0, false
}

i_find_a_place :: proc(st: ^Init_State, side_idx: int) {
	if side_idx < len(st.side_lists) {
		for slot in st.side_lists[side_idx] {
			if int(slot) < 0 || int(slot) >= len(st.units) || !st.units[slot].used { continue }
			if i_hu_in_play(st, int(slot)) {
				x := st.units[slot].x; y := st.units[slot].y
				if i_good_place(st, x, y) {
					st.sides[side_idx].startx = x; st.sides[side_idx].starty = y
					return
				}
			}
		}
	}
	numunits := max(st.total_created, i64(1))
	if len(st.side_lists) > 0 {
		for slot in st.side_lists[0] {
			if int(slot) < 0 || int(slot) >= len(st.units) || !st.units[slot].used { continue }
			if i_hu_in_play(st, int(slot)) {
				x := st.units[slot].x; y := st.units[slot].y
				if i_good_place(st, x, y) &&
					init_rng_probability(st, i32(max(100 / numunits, i64(1)))) {
					st.sides[side_idx].startx = x; st.sides[side_idx].starty = y
					return
				}
			}
		}
	}
	maxtries := st.area.numcells / 5
	for _try := i32(0); _try < maxtries; _try += 1 {
		x, y := i_random_point_xy(st)
		if i_between(2, y, st.area.height - 2) &&
			i_between(2, x, st.area.width - 2) && i_good_place(st, x, y) {
			st.sides[side_idx].startx = x; st.sides[side_idx].starty = y
			return
		}
	}
	cx := st.area.width / 2
	cy := st.area.halfheight
	range := st.area.width / 2 + st.area.halfheight
	if x, y, ok := i_search_around(st, cx, cy, range, 1, 0, 0); ok {
		st.sides[side_idx].startx = x; st.sides[side_idx].starty = y
		return
	}
	x, y := i_random_point_xy(st)
	st.sides[side_idx].startx = x
	st.sides[side_idx].starty = y
	st.badcountryplaces += 1
	st.mungterrain = true
}

i_valid_unit_place :: proc(st: ^Init_State, u: int, x, y: i32) -> bool {
	if !i_inside_area(st, x, y) { return false }
	t := int(i_terrain_at(st, x, y))
	return i_ut_favored(st, u, t) > 0 &&
		i_type_survives_in_cell(st, u, x, y) &&
		i_type_can_occupy_cell(st, u, x, y)
}

i_possible_unit_place :: proc(st: ^Init_State, x, y: i32) -> bool {
	return i_inside_area(st, x, y) && i_stack_at(st, x, y) < 0
}

i_not_too_crowded :: proc(st: ^Init_State, u: int, x, y: i32) -> bool {
	n: i32 = 0
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		n = max(n, max(i_uu_separation_min(st, u, u2), i_uu_separation_min(st, u2, u)))
	}
	for x1 := x - n; x1 <= x + n; x1 += 1 {
		ylo := max(y - n, y - n + x - x1)
		yhi := min(y + n, y + n + x - x1)
		for y1 := ylo; y1 <= yhi; y1 += 1 {
			if !i_inside_area(st, x1, y1) { continue }
			if i_stack_at(st, x1, y1) < 0 { continue }
			dist := i_distance(st, x, y, x1, y1)
			// Traverse top-level stack and transport occupants.
			queue := make([dynamic]int)
			defer delete(queue)
			cur := i_stack_at(st, x1, y1)
			for cur >= 0 {
				append(&queue, cur)
				cur = int(st.units[cur].nexthere)
			}
			qi := 0
			for qi < len(queue) {
				ui := queue[qi]; qi += 1
				for uj := 0; uj < len(st.units); uj += 1 {
					if int(st.units[uj].transport_id) == ui && st.units[uj].used && st.units[uj].alive {
						append(&queue, uj)
					}
				}
			}
			for ui in queue {
				ut := int(st.units[ui].utype)
				if i_uu_separation_min(st, u, ut) > dist || i_uu_separation_min(st, ut, u) > dist {
					return false
				}
			}
		}
	}
	return true
}

i_mung_terrain :: proc(st: ^Init_State, x, y: i32, u: int) {
	fav := int(st.country_favorite[u])
	i_set_terrain_at(st, x, y, i32(fav))
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_interior_point_in_dir(st, x, y, dir)
		if ok {
			if i_stack_at(st, ox, oy) < 0 && init_rng_flip_coin(st) {
				i_set_terrain_at(st, ox, oy, i32(fav))
			}
		}
	}
}

i_find_unit_place :: proc(st: ^Init_State, u: int, cx, cy: i32) -> (i32, i32, bool) {
	maxtries := st.tmpradius * st.tmpradius * 5
	st.tmp_utype = i32(u)
	for _try := i32(0); _try < maxtries; _try += 1 {
		x, y, ok := i_random_point_near_xy(st, cx, cy, st.tmpradius)
		if ok {
			if st.mungterrain && !i_valid_unit_place(st, u, x, y) &&
				i_possible_unit_place(st, x, y) &&
				i_not_too_crowded(st, u, x, y) &&
				st.country_favorite[u] != -1 &&
				init_rng_probability(st, i_ut_favored(st, u, int(st.country_favorite[u]))) {
				i_mung_terrain(st, x, y, u)
			}
			if i_valid_unit_place(st, u, x, y) &&
				i_not_too_crowded(st, u, x, y) &&
				init_rng_probability(st, i_ut_favored(st, u, int(i_terrain_at(st, x, y)))) {
				return x, y, true
			}
		}
	}
	r := st.tmpradius
	if x, y, ok := i_search_around(st, cx, cy, r, 1, 1, u); ok {
		if i_not_too_crowded(st, u, x, y) { return x, y, true }
	}
	if st.country_favorite[u] != -1 {
		if x, y, ok := i_search_around(st, cx, cy, r, 1, 2, u); ok {
			if i_not_too_crowded(st, u, x, y) {
				i_mung_terrain(st, x, y, u)
				return x, y, true
			}
		}
	}
	return 0, 0, false
}

i_u_facility :: proc(st: ^Init_State, u: int) -> bool { return i_u_prop_int(st, u, "facility") != 0 }
i_u_mobile :: proc(st: ^Init_State, u: int) -> bool { return i_u_prop_int(st, u, "speed") > 0 }

i_can_occupy_transport :: proc(st: ^Init_State, u: int, transport: int) -> bool {
	if transport < 0 || transport >= len(st.units) { return false }
	tr := &st.units[transport]
	utrans := int(tr.utype)
	if !i_hu_completed(st, transport) &&
		itable_get(st, "acp-to-build", u, utrans) < 1 &&
		i_u_prop_int(st, utrans, "cp-per-self-build") < 1 {
		return false
	}
	ucap := i_u_capacity(st, utrans)
	uucap := i_uu_capacity_x(st, utrans, u)
	if ucap <= 0 && uucap <= 0 { return false }
	numalltypes: i32 = 0
	numthistype: i32 = 0
	occvolume: i32 = 0
	numfacilities: i32 = 0
	nummobiles: i32 = 0
	nu := len(st.units_def.rows)
	counts := make([]i32, nu)
	defer delete(counts)
	for i := 0; i < len(st.units); i += 1 {
		ui := &st.units[i]
		if !ui.used || !ui.alive { continue }
		if int(ui.transport_id) != transport { continue }
		ot := int(ui.utype)
		numalltypes += 1
		if ot >= 0 && ot < nu { counts[ot] += 1 }
		if ot == u { numthistype += 1 }
		if i_u_facility(st, ot) { numfacilities += 1 }
		if i_u_mobile(st, ot) { nummobiles += 1 }
		if ot >= 0 && ot < nu && counts[ot] > i_uu_capacity_x(st, utrans, ot) {
			occvolume += i_uu_size(st, ot, utrans)
		}
	}
	if numthistype + 1 <= uucap { return true }
	occmax := i_uu_occ_max(st, utrans, u)
	if occmax >= 0 && numthistype + 1 - uucap > occmax { return false }
	fmax := i_u_prop_int(st, utrans, "facility-total-max")
	if fmax >= 0 && i_u_facility(st, u) && numfacilities + 1 > i32(fmax) { return false }
	mmax := i_u_prop_int(st, utrans, "mobile-total-max")
	if mmax >= 0 && i_u_mobile(st, u) && nummobiles + 1 > i32(mmax) { return false }
	totmax := i_u_prop_int(st, utrans, "occupant-total-max")
	if totmax >= 0 && numalltypes + 1 > i32(totmax) { return false }
	return occvolume + i_uu_size(st, u, utrans) <= ucap
}

i_find_occupant_place :: proc(st: ^Init_State, side_idx: int, u: int) -> int {
	if side_idx < 0 || side_idx >= len(st.side_lists) { return -1 }
	order := make([dynamic]i32, len(st.side_lists[side_idx]))
	copy(order[:], st.side_lists[side_idx][:])
	defer delete(order)
	for t32 in order {
		t := int(t32)
		if t < 0 || t >= len(st.units) || !st.units[t].used { continue }
		x := st.units[t].x; y := st.units[t].y
		if i_inside_area(st, x, y) && i_can_occupy_transport(st, u, t) { return t }
	}
	return -1
}

i_prob_fraction :: proc(st: ^Init_State, n: i32) -> i32 {
	base := n / 100
	extra: i32 = 1 if init_rng_probability(st, n % 100) else 0
	return base + extra
}

i_roll_dice1 :: proc(st: ^Init_State, raw: i16) -> i32 {
	n := i32(raw)
	hi := n >> 14
	if hi == 0 || hi == 3 { return n }
	numdice := ((n >> 11) & 0x07) + 1
	spots := ((n >> 7) & 0x0f) + 2
	offset: i32 = 0
	if (n & 0x8000) != 0 { offset = -(n & 0x7f) - 1 } else { offset = n & 0x7f }
	if numdice == 0 { return offset }
	rslt := offset
	for _ in 0 ..< numdice {
		rslt += 1 + init_rng_xrandom(st, spots)
	}
	return rslt
}

i_grant_initial_occs :: proc(st: ^Init_State, uidx: int) {
	if !st.units[uidx].alive { return }
	u := int(st.units[uidx].utype)
	side := st.units[uidx].side
	x := st.units[uidx].x; y := st.units[uidx].y
	nu := len(st.units_def.rows)
	for u2 := 0; u2 < nu; u2 += 1 {
		c1 := itable_get(st, "complete-occs-on-completion", u, u2)
		c2 := itable_get(st, "alt-complete-occs-on-completion", u, u2)
		i1 := itable_get(st, "incomplete-occs-on-completion", u, u2)
		i2 := itable_get(st, "alt-incomplete-occs-on-completion", u, u2)
		if c1 == 0 && c2 == 0 && i1 == 0 && i2 == 0 { continue }
		if !i_can_occupy_transport(st, u2, uidx) { continue }
		imax := i_prob_fraction(st, c1)
		rd := i_roll_dice1(st, i16(c2))
		if rd > 0 { imax += rd }
		for _ in 0 ..< imax {
			if !i_can_occupy_transport(st, u2, uidx) { break }
			i_place_unit(st, u2, int(side), x, y, uidx, true)
		}
		imax = i_prob_fraction(st, i1)
		rd = i_roll_dice1(st, i16(i2))
		if rd > 0 { imax += rd }
		for _ in 0 ..< imax {
			if !i_can_occupy_transport(st, u2, uidx) { break }
			i_place_unit(st, u2, int(side), x, y, uidx, false)
		}
	}
}

i_place_unit :: proc(st: ^Init_State, u: int, side_idx: int, x, y: i32, transport: int, complete: bool) -> int {
	uidx := init_unit_alloc(st, u, true)
	if uidx < 0 { return -1 }
	init_unit_set_side(st, uidx, side_idx)
	st.units[uidx].origside = st.sides[side_idx].id
	if !complete { st.units[uidx].cp = 0 }
	i_init_supply(st, uidx)
	if transport >= 0 {
		_ = i_enter_transport(st, uidx, transport)
	} else {
		_ = i_enter_cell(st, uidx, x, y)
	}
	i_grant_initial_occs(st, uidx)
	return uidx
}


i_set_people_on_side :: proc(st: ^Init_State, x, y: i32) {
	si := int(st.country_tmpside)
	sx := st.sides[si].startx
	sy := st.sides[si].starty
	tr := st.tmpradius
	if (i_distance(st, sx, sy, x, y) <= tr || init_rng_flip_coin(st)) &&
		init_rng_probability(st, i32(i_t_prop_int(st, int(i_terrain_at(st, x, y)), "country-people-chance"))) &&
		(i_people_side_at(st, x, y) == NOBODY || init_rng_flip_coin(st)) {
		i_set_people_side_at(st, x, y, i8(st.sides[si].id))
	}
}

i_at_country_units_max :: proc(st: ^Init_State, side_idx: int, u: int) -> bool {
	themax := i32(i_u_prop_int(st, u, "country-units-max"))
	if themax < 0 { return false }
	n: i32 = 0
	if side_idx >= 0 && side_idx < len(st.sides) && u < len(st.sides[side_idx].numunits) {
		n = st.sides[side_idx].numunits[u]
	}
	return themax <= n
}

i_expand_country :: proc(st: ^Init_State, x, y: i32) {
	tmpside := int(st.country_tmpside)
	t := int(i_terrain_at(st, x, y))
	prob: i32 = 0
	if i_people_side_at(st, x, y) == NOBODY {
		prob = i32(i_t_prop_int(st, t, "country-growth-chance"))
	} else {
		prob = i32(i_t_prop_int(st, t, "country-takeover-chance"))
	}
	if !init_rng_probability(st, prob) { return }
	st.growth += 1
	ours := false
	theirs := false
	nu := len(st.units_def.rows)
	if i_stack_at(st, x, y) < 0 {
		ours = true
		advantage := i_actual_advantage(st, tmpside)
		for u := 0; u < nu; u += 1 {
			st.tmp_utype = i32(u)
			prob2 := advantage * i32(i_u_prop_int(st, u, "unit-growth-chance"))
			if init_rng_xrandom(st, 10000) < prob2 &&
				!i_at_country_units_max(st, tmpside, u) &&
				init_rng_probability(st, i_ut_favored(st, u, t)) &&
				i_valid_unit_place(st, u, x, y) &&
				i_not_too_crowded(st, u, x, y) {
				if unit := init_unit_alloc(st, u, true); unit >= 0 {
					init_unit_set_side(st, unit, tmpside)
					st.units[unit].origside = st.sides[tmpside].id
					i_init_supply(st, unit)
					_ = i_enter_cell(st, unit, x, y)
					break
				}
			}
			prob2 = advantage * i32(i_u_prop_int(st, u, "independent-growth-chance"))
			if init_rng_xrandom(st, 10000) < prob2 &&
				!i_at_country_units_max(st, tmpside, u) &&
				init_rng_probability(st, i_ut_favored(st, u, t)) &&
				i_valid_unit_place(st, u, x, y) &&
				i_not_too_crowded(st, u, x, y) {
				if unit := init_unit_alloc(st, u, true); unit >= 0 {
					i_init_supply(st, unit)
					_ = i_enter_cell(st, unit, x, y)
					break
				}
			}
		}
	} else {
		cur := i_stack_at(st, x, y)
		for cur >= 0 {
			unit := cur
			if int(st.units[unit].side) != tmpside {
				ut := int(st.units[unit].utype)
				if init_rng_xrandom(st, 10000) < i32(i_u_prop_int(st, ut, "unit-takeover-chance")) &&
					!i_at_country_units_max(st, tmpside, ut) {
					init_unit_set_side(st, unit, tmpside)
					st.units[unit].origside = st.sides[tmpside].id
					ours = true
				} else {
					theirs = true
				}
			}
			cur = int(st.units[unit].nexthere)
		}
	}
	if ours && !theirs &&
		init_rng_probability(st, i32(i_t_prop_int(st, t, "country-people-chance"))) {
		i_set_people_side_at(st, x, y, i8(st.sides[tmpside].id))
	}
}

i_apply_to_ring_expand :: proc(st: ^Init_State, x0, y0, distmin, distmax: i32) {
	dist := min(distmax, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y - y1 if y < y0 else dist)
			x2 := x0 + (y2 - y if y > y0 else dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) && i_distance(st, x, y, x0, y0) >= distmin {
					i_expand_country(st, i_wrapx(st, x), y)
				}
			}
		}
	}
}

i_expand_countries :: proc(st: ^Init_State) {
	maxradius := min(st.area.width, i32(init_globals_get_int(st, "country-radius-max")))
	for si := 0; si < len(st.sides); si += 1 { st.sides[si].finalradius = maxradius }
	for i := st.baseradius; i < maxradius; i += 1 {
		for si := 0; si < len(st.sides); si += 1 {
			if st.sides[si].finalradius == maxradius {
				st.country_tmpside = i32(si)
				st.growth = 0
				sx := st.sides[si].startx
				sy := st.sides[si].starty
				i_apply_to_ring_expand(st, sx, sy, i - 2, i)
				if st.growth == 0 &&
					init_rng_probability(st, i32(init_globals_get_int(st, "growth-stop-chance"))) {
					st.sides[si].finalradius = i
				}
			}
		}
	}
	for _i := 0; _i < 2; _i += 1 {
		for si := 0; si < len(st.sides); si += 1 {
			st.country_tmpside = i32(si)
			sx := st.sides[si].startx
			sy := st.sides[si].starty
			fr := st.sides[si].finalradius - 1
			i_apply_to_ring_expand(st, sx, sy, st.baseradius, fr)
		}
	}
	if st.people_def {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				pop := i_people_side_at(st, x, y)
				if pop != NOBODY {
					majoritypop := NOBODY
					broken := false
					for dir := i32(0); dir < NUMDIRS; dir += 1 {
						ox, oy, ok := i_interior_point_in_dir(st, x, y, dir)
						if ok {
							pop2 := i_people_side_at(st, ox, oy)
							if pop2 == pop {
								broken = true
								break
							} else if majoritypop == NOBODY {
								majoritypop = pop2
							} else if pop2 != majoritypop {
								broken = true
								break
							}
						}
					}
					if broken { break }
					if majoritypop != NOBODY { i_set_people_side_at(st, x, y, majoritypop) }
				}
			}
		}
	}
}

i_apply_to_area_people :: proc(st: ^Init_State, x0, y0, dist_in: i32) {
	dist := min(dist_in, st.area.maxdim)
	y1 := y0 - dist
	y2 := y0 + dist
	for y := y1; y <= y2; y += 1 {
		if i_between(1, y, st.area.height - 2) {
			x1 := x0 - (y - y1 if y < y0 else dist)
			x2 := x0 + (y2 - y if y > y0 else dist)
			for x := x1; x <= x2; x += 1 {
				if i_in_area(st, x, y) {
					i_set_people_on_side(st, i_wrapx(st, x), y)
				}
			}
		}
	}
}

i_make_countries :: proc(st: ^Init_State) -> bool {
	if !i_terrain_defined(st) { return false }
	for si := 0; si < len(st.sides); si += 1 {
		i_add_preexisting_units(st, si, 0)
	}
	alldone := true
	for si := 0; si < len(st.sides); si += 1 {
		if !i_country_is_complete(st, si, 0) { alldone = false; break }
	}
	if alldone { return false }
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	canbeinopen := make([]bool, nu)
	favorite := make([]i32, nu)
	defer delete(canbeinopen); defer delete(favorite)
	tot: i64 = 0
	for u := 0; u < nu; u += 1 {
		favorite[u] = -1
		favor: i32 = 0
		for t := 0; t < nt; t += 1 {
			fav := i_ut_favored(st, u, t)
			if fav > 0 { canbeinopen[u] = true }
			if fav > favor { favorite[u] = i32(t); favor = fav }
		}
		if canbeinopen[u] {
			tot += i_u_prop_int(st, u, "start-with") + i_u_prop_int(st, u, "independent-near-start")
		}
	}
	st.country_favorite = make([dynamic]i32)
	for f in favorite { append(&st.country_favorite, f) }
	st.country_numcells = make([dynamic]i32)
	for _ in 0..<nt { append(&st.country_numcells, 0) }
	if !st.people_def { i_ensure_people(st) }
	radius_min := i32(init_globals_get_int(st, "country-radius-min"))
	if radius_min <= 0 {
		st.baseradius = max(i_isqrt(i32(3 * tot)) / 2, 1)
	} else {
		st.baseradius = radius_min
	}
	st.curmindistance = i32(init_globals_get_int(st, "country-separation-min"))
	st.curmaxdistance = i32(init_globals_get_int(st, "country-separation-max"))
	st.badcountryplaces = 0
	numsides := i32(0)
	for s in st.sides { if s.id != 0 { numsides += 1 } }
	if numsides < 1 { numsides = 1 }
	numdone: i32 = 0
	for si := 0; si < len(st.sides); si += 1 {
		st.sideprogress = (100 * numdone) / numsides
		numdone += 1
		st.sidedeltahalf = (100 / numsides) / 2
		if !i_country_is_complete(st, si, 0) {
			sideadvantage := max(st.sides[si].advantage, 1)
			advantage := i_actual_advantage(st, si)
			tmpradius := st.baseradius
			if advantage > 1 {
				tmpradius = (st.baseradius * i_isqrt(advantage * 100) + 9) / 10
			}
			st.tmpradius = tmpradius
			st.mungterrain = false
			i_find_a_place(st, si)
			x0 := st.sides[si].startx
			y0 := st.sides[si].starty
			st.totnumtodo = 0
			st.totnumdone = 0
			numtodo := make([]i32, nu)
			numindeptodo := make([]i32, nu)
			defer delete(numtodo); defer delete(numindeptodo)
			for u := 0; u < nu; u += 1 {
				if i_type_allowed_on_side(st, u, si) {
					sw := i32(i_u_prop_int(st, u, "start-with"))
					numtodo[u] = (sw * advantage) / sideadvantage
					st.totnumtodo += numtodo[u]
				}
				if i_type_allowed_on_side(st, u, 0) {
					ns := i32(i_u_prop_int(st, u, "independent-near-start"))
					numindeptodo[u] = (ns * advantage) / sideadvantage
					st.totnumtodo += numindeptodo[u]
				}
			}
			for u := 0; u < nu; u += 1 {
				if canbeinopen[u] {
					for _i := i32(0); _i < numtodo[u]; _i += 1 {
						if x, y, ok := i_find_unit_place(st, u, x0, y0); ok {
							_ = i_place_unit(st, u, si, x, y, -1, true)
						} else { break }
					}
				}
			}
			for u := 0; u < nu; u += 1 {
				for _i := i32(0); _i < numindeptodo[u]; _i += 1 {
					if x, y, ok := i_find_unit_place(st, u, x0, y0); ok {
						_ = i_place_unit(st, u, 0, x, y, -1, true)
					} else { break }
				}
			}
			for u := 0; u < nu; u += 1 {
				if !canbeinopen[u] {
					for _i := i32(0); _i < numtodo[u]; _i += 1 {
						if tr := i_find_occupant_place(st, si, u); tr >= 0 {
							_ = i_place_unit(st, u, si, x0, y0, tr, true)
						} else { break }
					}
				}
			}
		}
		st.country_tmpside = i32(si)
		tr := st.tmpradius
		sx := st.sides[si].startx
		sy := st.sides[si].starty
		i_apply_to_area_people(st, sx, sy, tr + 1)
		if si < len(st.side_lists) {
			list := make([dynamic]i32, len(st.side_lists[si]))
			copy(list[:], st.side_lists[si][:])
			defer delete(list)
			for slot32 in list {
				slot := int(slot32)
				if int(slot) < 0 || int(slot) >= len(st.units) || !st.units[slot].used { continue }
				x := st.units[slot].x; y := st.units[slot].y
				if i_inside_area(st, x, y) {
					t := int(i_terrain_at(st, x, y))
					if i_t_prop_int(st, t, "country-people-chance") > 0 {
						i_set_people_side_at(st, x, y, i8(st.sides[si].id))
					}
				}
			}
		}
	}
	i_expand_countries(st)
	return true
}

i_make_independent_units :: proc(st: ^Init_State) -> bool {
	if !i_terrain_defined(st) { return false }
	nu := len(st.units_def.rows)
	nt := len(st.terrain.rows)
	active := make([]bool, nu)
	defer delete(active)
	doanytype := false
	doindeppeople := false
	for u := 0; u < nu; u += 1 {
		active[u] = false
		for t := 0; t < nt; t += 1 {
			if i_ut_indep_density(st, u, t) > 0 && i_ut_vanishes_on(st, u, t) == 0 {
				active[u] = true
				doanytype = true
				break
			}
		}
	}
	if !st.people_def {
		for t := 0; t < nt; t += 1 {
			if i_t_prop_int(st, t, "independent-people-chance") > 0 {
				doindeppeople = true
			}
		}
		if doindeppeople { i_ensure_people(st) }
	}
	if !doanytype && !doindeppeople { return false }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			t := int(i_terrain_at(st, x, y))
			for u := 0; u < nu; u += 1 {
				if active[u] {
					dens := i_ut_indep_density(st, u, t)
					roll := init_rng_xrandom(st, 10000)
					if dens > roll {
						if i_type_survives_in_cell(st, u, x, y) &&
							i_type_can_occupy_cell(st, u, x, y) &&
							i_not_too_crowded(st, u, x, y) {
							if unit := init_unit_alloc(st, u, true); unit >= 0 {
								i_init_supply(st, unit)
								_ = i_enter_cell(st, unit, x, y)
							}
						}
					}
				}
			}
			if doindeppeople && i_people_side_at(st, x, y) == NOBODY &&
				init_rng_probability(st, i32(i_t_prop_int(st, t, "independent-people-chance"))) {
				i_set_people_side_at(st, x, y, 0)
			}
		}
	}
	return true
}

i_make_initial_materials :: proc(st: ^Init_State) -> bool {
	didany := false
	nt := len(st.terrain.rows)
	nm := len(st.materials.rows)
	tmp := make([dynamic]i32)
	defer delete(tmp)
	for m := 0; m < nm; m += 1 {
		doany := false
		resize(&tmp, nt)
		for t := 0; t < nt; t += 1 {
			storage := itable_get(st, "terrain-storage-x", t, m)
			initial := itable_get(st, "terrain-initial-supply", t, m)
			v := min(storage, initial)
			tmp[t] = v
			if v > 0 { doany = true }
		}
		if doany {
			i_ensure_material_layer(st, m)
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					t := int(i_terrain_at(st, x, y))
					if t >= 0 && t < nt {
						i_set_material_at(st, x, y, m, i64(tmp[t]))
					}
				}
			}
			didany = true
		}
	}
	return didany
}

i_flush_dead_units :: proc(st: ^Init_State) {
	// Historical flush_dead_units removes dead units from both side lists and
	// the global unit list, then drops their handles. Slots are not reused by
	// the native pool, so clearing used/id is the observable equivalent.
	for &sl in st.side_lists {
		keep := make([dynamic]i32, 0, len(sl))
		for v in sl {
			idx := int(v)
			if idx >= 0 && idx < len(st.units) && st.units[idx].used && st.units[idx].alive {
				append(&keep, v)
			}
		}
		delete(sl)
		sl = keep
	}
	w := 0
	for i := 0; i < len(st.unit_order); i += 1 {
		slot := int(st.unit_order[i])
		if slot >= 0 && slot < len(st.units) {
			u := &st.units[slot]
			if u.used && u.alive {
				st.unit_order[w] = st.unit_order[i]
				w += 1
			} else {
				u.used = false
				u.id = -1
			}
		}
	}
	resize(&st.unit_order, w)
	for &u in st.units {
		if u.used && !u.alive {
			u.used = false
			u.id = -1
		}
	}
}

i_sort_side_lists_by_id :: proc(st: ^Init_State) {
	for &sl in st.side_lists {
		for i := 1; i < len(sl); i += 1 {
			j := i
			for j > 0 && st.units[sl[j - 1]].id > st.units[sl[j]].id {
				tmp := sl[j - 1]; sl[j - 1] = sl[j]; sl[j] = tmp
				j -= 1
			}
		}
	}
}

i_make_up_unit_name :: proc(st: ^Init_State, uid: int) {
	u := &st.units[uid]
	if len(u.name) > 0 { return }
	ut := int(u.utype)
	side_i := int(u.side)
	method := ""
	if side_i >= 0 && side_i < len(st.sides) && ut < len(st.sides[side_i].unitnamers) {
		method = st.sides[side_i].unitnamers[ut]
	}
	if len(method) == 0 { method = i_u_prop_str(st, ut, "namer") }
	if len(method) == 0 { return }
	proposed := ""
	if init_namer_entry_index(st, method) >= 0 {
		ev, bound := init_env_get(st, method)
		ival_destroy(&ev)
		if bound {
			proposed = init_namer_matches(st, method, 0)
		}
	} else if method == "junky" {
		sname := init_side_name_desig(st, side_i)
		utname := i_u_prop_str(st, ut, "name")
		if len(utname) == 0 { utname = itypes_type_name(&st.units_def, i32(ut)) }
		short := utname[:min(3, len(utname))]
		if len(sname) >= 2 {
			c0 := sname[0] if sname[0] < 'a' || sname[0] > 'z' else sname[0] - 32
			c1 := sname[1] if sname[1] < 'a' || sname[1] > 'z' else sname[1] - 32
			proposed = fmt.aprintf("%c%c-%s-%02d", c0, c1, short, u.number)
		} else {
			proposed = fmt.aprintf("%s-%d", short, u.id)
		}
	}
	if len(proposed) > 0 {
		if len(u.name) > 0 { delete(u.name) }
		u.name = proposed
	}
}

i_assign_unit_number :: proc(st: ^Init_State, uid: int) {
	u := &st.units[uid]
	ut := int(u.utype)
	if i_u_prop_int(st, ut, "assign-number") != 0 && u.side != 0 {
		if u.number == 0 {
			si := int(u.side)
			i_side_ensure_counts(st, si)
			n := st.sides[si].counts[ut]
			st.sides[si].counts[ut] = n + 1
			u.number = n
		}
	} else {
		u.number = 0
	}
}

i_name_units_randomly :: proc(st: ^Init_State) -> bool {
	i_sort_side_lists_by_id(st)
	for si := 0; si < len(st.side_lists); si += 1 {
		list := make([dynamic]i32, len(st.side_lists[si]))
		copy(list[:], st.side_lists[si][:])
		defer delete(list)
		for slot32 in list {
			slot := int(slot32)
			i_make_up_unit_name(st, slot)
			i_assign_unit_number(st, slot)
		}
	}
	return true
}

// ---- Weather/date synthesis (init.c) ----

i_make_weather :: proc(st: ^Init_State) -> bool {
	if st.maxclouds > 0 {
		if !st.clouds_def {
			i_ensure_clouds(st)
			for x := i32(0); x < st.area.width; x += 1 {
				for y := i32(0); y < st.area.height; y += 1 {
					if !i_x_in_area(st, x, y) { continue }
					t := int(i_terrain_at(st, x, y))
					lo := i32(i_t_prop_int(st, t, "clouds-min"))
					hi := i32(i_t_prop_int(st, t, "clouds-max"))
					v := hi - lo
					if v > 0 { v = init_rng_xrandom(st, v + 1) }
					i_set_cloud_at(st, x, y, lo + v)
				}
			}
		}
	}
	if st.maxwindforce > 0 {
		if !st.winds_def {
			i_ensure_winds(st)
			if init_globals_get_int(st, "wind-mix-range") > 0 {
				winddir := init_rng_random_dir(st)
				for x := i32(0); x < st.area.width; x += 1 {
					for y := i32(0); y < st.area.height; y += 1 {
						if !i_x_in_area(st, x, y) { continue }
						t := int(i_terrain_at(st, x, y))
						f := i32(i_t_prop_int(st, t, "wind-force-average"))
						i_set_wind_at(st, x, y, winddir, f)
					}
				}
			} else {
				for x := i32(0); x < st.area.width; x += 1 {
					for y := i32(0); y < st.area.height; y += 1 {
						if !i_x_in_area(st, x, y) { continue }
						t := int(i_terrain_at(st, x, y))
						f := i32(i_t_prop_int(st, t, "wind-force-average"))
						i_set_wind_at(st, x, y, init_rng_random_dir(st), f)
					}
				}
			}
		}
	}
	return true
}

i_make_random_date :: proc(st: ^Init_State) -> bool {
	if len(init_globals_get_str(st, "initial-date")) > 0 { return false }
	if len(init_globals_get_str(st, "initial-date-min")) == 0 { return false }
	if len(init_globals_get_str(st, "initial-date-max")) == 0 { return false }
	// Only the date-range randomization itself affects the turn-1 RNG
	// stream. luci: exact usual-date range handling is completed with the
	// calendar subsystem in M8; consume one draw to preserve stream shape.
	_ = init_rng_xrandom(st, 2)
	return true
}

// ---- Road synthesis (mkroads.c) ----

i_road_random_edge_point :: proc(st: ^Init_State) -> (i32, i32, bool) {
	for _t := 0; _t < 500; _t += 1 {
		x: i32 = 0; y: i32 = 0
		if st.area.xwrap {
			x = init_rng_xrandom(st, st.area.width)
			y = 0 if init_rng_flip_coin(st) else st.area.height - 1
		} else {
			adjustedwidth := st.area.width - st.area.halfheight
			ratio := i32((adjustedwidth * 100) / (st.area.width + st.area.halfheight))
			if init_rng_probability(st, ratio) {
				if init_rng_flip_coin(st) {
					x = init_rng_xrandom(st, adjustedwidth) + st.area.halfheight
					y = 0
				} else {
					x = init_rng_xrandom(st, adjustedwidth)
					y = st.area.height - 1
				}
			} else {
				if init_rng_flip_coin(st) {
					if init_rng_flip_coin(st) {
						val := init_rng_xrandom(st, st.area.halfheight)
						x = st.area.width - val
						y = st.area.halfheight + val
					} else {
						x = st.area.width
						y = init_rng_xrandom(st, st.area.halfheight)
					}
				} else {
					if init_rng_flip_coin(st) {
						x = 0
						y = st.area.halfheight + init_rng_xrandom(st, st.area.halfheight)
					} else {
						val := init_rng_xrandom(st, st.area.halfheight)
						x = val
						y = st.area.halfheight - val
					}
				}
			}
		}
		if i_in_area(st, x, y) && !i_inside_area(st, x, y) { return x, y, true }
	}
	return 0, 0, false
}

i_road_find_adj_inside :: proc(st: ^Init_State, x, y: i32) -> (i32, i32, bool) {
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_interior_point_in_dir(st, x, y, dir)
		if ok { return ox, oy, true }
	}
	return 0, 0, false
}

Road_Context :: struct {
	roadtype: int,
	doroads:  []bool,
	ultx:     i32,
	ulty:     i32,
	basex:    i32,
	basey:    i32,
	tmpttype: i32,
	xs:       [NUMDIRS]i32,
	ys:       [NUMDIRS]i32,
	terrs:    [NUMDIRS]i32,
}

i_road_compare :: proc(st: ^Init_State, ctx: ^Road_Context, i0, i1: int) -> i32 {
	t0 := int(ctx.terrs[i0])
	t1 := int(ctx.terrs[i1])
	tmp0 := 1 if i_aux_at(st, ctx.xs[i0], ctx.ys[i0], ctx.roadtype) != 0 else 0
	tmp1 := 1 if i_aux_at(st, ctx.xs[i1], ctx.ys[i1], ctx.roadtype) != 0 else 0
	if tmp0 != tmp1 { return i32(tmp1 - tmp0) }
	tmp0 = 0; tmp1 = 0
	{
		cur := i_stack_at(st, ctx.xs[i0], ctx.ys[i0])
		for cur >= 0 {
			u := &st.units[cur]
			if u.used && int(u.utype) < len(ctx.doroads) && ctx.doroads[int(u.utype)] { tmp0 = 1; break }
			cur = int(u.nexthere)
		}
	}
	{
		cur := i_stack_at(st, ctx.xs[i1], ctx.ys[i1])
		for cur >= 0 {
			u := &st.units[cur]
			if u.used && int(u.utype) < len(ctx.doroads) && ctx.doroads[int(u.utype)] { tmp1 = 1; break }
			cur = int(u.nexthere)
		}
	}
	if tmp0 != tmp1 { return i32(tmp1 - tmp0) }
	dist0 := i_distance(st, ctx.xs[i0], ctx.ys[i0], ctx.ultx, ctx.ulty)
	chance0 := itable_get(st, "road-into-chance", int(ctx.tmpttype), t0)
	sum0 := chance0
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_interior_point_in_dir(st, ctx.xs[i0], ctx.ys[i0], dir)
		if ok {
			dist := i_distance(st, ox, oy, ctx.ultx, ctx.ulty)
			if dist <= dist0 {
				sum0 += chance0
				chance := itable_get(st, "road-into-chance", t0, int(i_terrain_at(st, ox, oy)))
				sum0 += (3 if dist < dist0 else 1) * chance
			}
		}
	}
	dist1 := i_distance(st, ctx.xs[i1], ctx.ys[i1], ctx.ultx, ctx.ulty)
	chance1 := itable_get(st, "road-into-chance", int(ctx.tmpttype), t1)
	sum1 := chance1
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		ox, oy, ok := i_interior_point_in_dir(st, ctx.xs[i1], ctx.ys[i1], dir)
		if ok {
			dist := i_distance(st, ox, oy, ctx.ultx, ctx.ulty)
			if dist <= dist1 {
				sum1 += chance1
				chance := itable_get(st, "road-into-chance", t1, int(i_terrain_at(st, ox, oy)))
				sum1 += (3 if dist < dist1 else 1) * chance
			}
		}
	}
	return sum1 - sum0
}

i_road_sort_segments :: proc(st: ^Init_State, ctx: ^Road_Context, x, y: i32, dirs: []i32, numchoices: int) -> int {
	ctx.basex = x; ctx.basey = y
	if numchoices > 1 {
		ctx.tmpttype = i_terrain_at(st, x, y)
		for i := 0; i < numchoices; i += 1 {
			ox, oy, _ := i_point_in_dir(st, x, y, dirs[i])
			ctx.xs[i] = ox; ctx.ys[i] = oy
			ctx.terrs[i] = i_terrain_at(st, ox, oy)
		}
		if numchoices == 2 {
			cmp := i_road_compare(st, ctx, 0, 1)
			if cmp > 0 || (cmp == 0 && init_rng_flip_coin(st)) {
				tmp := dirs[0]; dirs[0] = dirs[1]; dirs[1] = tmp
			}
		} else if numchoices > 2 {
			// qsort with historical comparison semantics (esp. ties).
			for i := 0; i < numchoices; i += 1 {
				for j := i + 1; j < numchoices; j += 1 {
					if i_road_compare(st, ctx, int(dirs[i]), int(dirs[j])) > 0 {
						tmp := dirs[i]; dirs[i] = dirs[j]; dirs[j] = tmp
					}
				}
			}
			if i_road_compare(st, ctx, 0, 1) == 0 && init_rng_flip_coin(st) {
				tmp := dirs[0]; dirs[0] = dirs[1]; dirs[1] = tmp
			}
		}
	}
	return numchoices
}

i_road_lay_segment :: proc(st: ^Init_State, ctx: ^Road_Context, x, y, d: i32) -> i32 {
	ox, oy, ok := i_interior_point_in_dir(st, x, y, d)
	if ok {
		foundroad := i_aux_at(st, ox, oy, ctx.roadtype) != 0
		foundunit := false
		cur := i_stack_at(st, ox, oy)
		for cur >= 0 {
			u := &st.units[cur]
			if u.used && int(u.utype) < len(ctx.doroads) && ctx.doroads[int(u.utype)] {
				foundunit = true
				break
			}
			cur = int(u.nexthere)
		}
		roadchance := itable_get(st, "road-into-chance",
			int(i_terrain_at(st, x, y)), int(i_terrain_at(st, ox, oy)))
		if roadchance > 0 {
			if init_rng_probability(st, roadchance) || foundroad || foundunit {
				i_set_connection_at(st, x, y, d, ctx.roadtype, true)
				return -1 if foundroad else 1
			}
		}
	}
	return 0
}

i_road_test_segment :: proc(st: ^Init_State, ctx: ^Road_Context, x, y, dir: i32) -> bool {
	ox, oy, ok := i_point_in_dir(st, x, y, dir)
	if ok {
		return itable_get(st, "road-into-chance",
			int(i_terrain_at(st, x, y)), int(i_terrain_at(st, ox, oy))) > 0
	}
	return false
}

i_road_lay_between :: proc(st: ^Init_State, ctx: ^Road_Context, x1, y1, x2, y2: i32) {
	fx := x1; fy := y1
	ctx.ultx = x2; ctx.ulty = y2
	x := x1; y := y1
	iter := 500
	for !(x == x2 && y == y2) && iter > 0 {
		iter -= 1
		dx := x2 - x
		dy := y2 - y
		if st.area.xwrap {
			dxa := (x2 + st.area.width) - fx
			if abs(dx) > abs(dxa) { dx = dxa }
			dxa = (x2 - st.area.width) - fx
			if abs(dx) > abs(dxa) { dx = dxa }
		}
		axis: i32 = -1
		hextant: i32 = -1
		if dx == 0 {
			axis = 0 if dy > 0 else 3
		} else if dy == 0 {
			axis = 1 if dx > 0 else 4
		} else if dx == -dy {
			axis = 5 if dy > 0 else 2
		} else if dx > 0 {
			if dy > 0 { hextant = 1 }
			else {
				if abs(dx) > abs(dy) { hextant = 2 } else { hextant = 3 }
			}
		} else {
			if dy < 0 { hextant = 4 }
			else {
				if abs(dx) > abs(dy) { hextant = 5 } else { hextant = 0 }
			}
		}
		choices: [6]i32
		numchoices := 0
		d1: i32 = -1
		d2: i32 = -1
		if axis >= 0 {
			d1 = axis; d2 = axis
			if i_road_test_segment(st, ctx, x, y, d1) {
				choices[numchoices] = axis; numchoices += 1
			}
		}
		if hextant >= 0 {
			d1 = i_dleft(hextant)
			d2 = hextant
			if i_road_test_segment(st, ctx, x, y, d1) {
				choices[numchoices] = d1; numchoices += 1
			}
			if i_road_test_segment(st, ctx, x, y, d2) {
				choices[numchoices] = d2; numchoices += 1
			}
		}
		if numchoices > 1 {
			numchoices = i_road_sort_segments(st, ctx, x, y, choices[:numchoices], numchoices)
		}
		if !i_inside_area(st, x, y) { return }
		moved := false
		for j := 0; j < numchoices; j += 1 {
			sig := i_road_lay_segment(st, ctx, x, y, choices[j])
			if sig > 0 {
				x += DIRX[choices[j]]
				y += DIRY[choices[j]]
				moved = true
				break
			} else if sig < 0 {
				return
			}
		}
		if !moved {
			shortestnumchoices := numchoices
			// C leaves d1/d2 set if axis/hextant wasn't selected? They are
			// always assigned when choices exist.
			d3 := i_dleft(d1)
			d4 := i_dright(d2)
			if i_road_test_segment(st, ctx, x, y, d3) {
				choices[numchoices] = d3; numchoices += 1
			}
			if i_road_test_segment(st, ctx, x, y, d4) {
				choices[numchoices] = d4; numchoices += 1
			}
			if numchoices > shortestnumchoices + 1 {
				_ = i_road_sort_segments(st, ctx, x, y,
					choices[shortestnumchoices:numchoices], numchoices - shortestnumchoices)
			}
			for j := shortestnumchoices; j < numchoices; j += 1 {
				sig := i_road_lay_segment(st, ctx, x, y, choices[j])
				if sig > 0 {
					x += DIRX[choices[j]]
					y += DIRY[choices[j]]
					break
				} else if sig < 0 {
					return
				}
			}
		}
	}
}

i_road_unit_sees_other :: proc(st: ^Init_State, u1, u2: int) -> bool {
	u := &st.units[u1]
	if st.sides[u.side].id == 0 { return true }
	// During synthesis, side unit views are normally absent.  If preloaded
	// terrain views exist, mirror the historical fallback check.
	side := &st.sides[u.side]
	if side.view_initialized && side.terrview_alloc {
		idx := i_cell_index(st, st.units[u2].x, st.units[u2].y)
		if idx >= 0 && idx < len(side.terrain_view_vals) && side.terrain_view_vals[idx] != 0 {
			u2t := st.units[u2].utype
			if i_u_prop_int(st, int(u2t), "see-always") != 0 { return true }
			// side-level already-seen overrides are not modeled yet; fall
			// through to type-level value below.
			if i_u_prop_int(st, int(u2t), "already-seen") >= 100 { return true }
		}
	}
	if st.people_def && i_people_side_at(st, st.units[u2].x, st.units[u2].y) == i8(side.id) {
		return true
	}
	return false
}

i_road_spur_pred :: proc(st: ^Init_State, x, y: i32, roadtype: int) -> bool {
	return i_aux_at(st, x, y, roadtype) != 0
}

i_road_search_spur :: proc(st: ^Init_State, x0, y0, maxdist_in: i32, roadtype: int) -> (i32, i32, bool) {
	maxdist := max(min(maxdist_in, st.area.width), min(maxdist_in, st.area.height))
	clockwise: i32 = 1 if init_rng_flip_coin(st) else -1
	dist: i32 = 1
	for dist <= maxdist {
		dd := init_rng_random_dir(st)
		for d := i32(0); d < NUMDIRS; d += 1 {
			dir := (d + dd) % NUMDIRS
			x1 := x0 + dist * DIRX[dir]
			y1 := y0 + dist * DIRY[dir]
			for i := i32(0); i < dist; i += 1 {
				dir2 := i_dopp(dir + clockwise)
				x := x1 + i * DIRX[dir2]
				y := y1 + i * DIRY[dir2]
				xw := i_wrapx(st, x)
				if i_inside_area(st, x, y) && i_road_spur_pred(st, xw, y, roadtype) {
					return xw, y, true
				}
			}
		}
		dist += 1
	}
	return 0, 0, false
}

i_make_roads :: proc(st: ^Init_State) -> bool {
	roadtype := -1
	keyval := i32(12) // road-x environment constant
	nt := len(st.terrain.rows)
	for t := 0; t < nt; t += 1 {
		if i_t_is_connection(st, t) &&
			!(t < len(st.aux) && len(st.aux[t]) > 0) &&
			i_t_prop_int(st, t, "subtype-x") == i64(keyval) {
			roadtype = t
			break
		}
	}
	if roadtype < 0 { return false }
	nu := len(st.units_def.rows)
	doroads := make([]bool, nu)
	defer delete(doroads)
	doanyroads := false
	for u := 0; u < nu; u += 1 {
		doroads[u] = false
		for u2 := 0; u2 < nu; u2 += 1 {
			if itable_get(st, "road-chance", u, u2) > 0 {
				doroads[u] = true
				doanyroads = true
				break
			}
		}
		if i_u_prop_int(st, u, "road-to-edge-chance") > 0 {
			doroads[u] = true
			doanyroads = true
		}
	}
	if init_globals_get_int(st, "edge-road-density") > 0 { doanyroads = true }
	if !doanyroads { return false }
	i_ensure_aux(st, roadtype)
	ctx := Road_Context{roadtype = roadtype, doroads = doroads}
	order := make([dynamic]i32, len(st.unit_order))
	copy(order[:], st.unit_order[:])
	defer delete(order)
	// Between units.
	for s1 in order {
		u1 := int(s1)
		if u1 < 0 || u1 >= len(st.units) { continue }
		if !st.units[u1].used || !st.units[u1].alive ||
			!i_inside_area(st, st.units[u1].x, st.units[u1].y) { continue }
		ut1 := int(st.units[u1].utype)
		if ut1 < 0 || ut1 >= nu || !doroads[ut1] { continue }
		for s2 in order {
			u2 := int(s2)
			if u2 < 0 || u2 >= len(st.units) || u1 == u2 { continue }
			if !st.units[u2].used || !st.units[u2].alive ||
				!i_inside_area(st, st.units[u2].x, st.units[u2].y) { continue }
			ut2 := int(st.units[u2].utype)
			if ut2 < 0 || ut2 >= nu { continue }
			visible := init_globals_get_int(st, "see-all") != 0 ||
				st.units[u1].side == st.units[u2].side ||
				(i_road_unit_sees_other(st, u1, u2) && i_road_unit_sees_other(st, u2, u1))
			if visible && init_rng_probability(st, itable_get(st, "road-chance", ut1, ut2)) {
				i_road_lay_between(st, &ctx, st.units[u1].x, st.units[u1].y,
					st.units[u2].x, st.units[u2].y)
			}
		}
	}
	// Units to edges.
	for s1 in order {
		u1 := int(s1)
		if u1 < 0 || u1 >= len(st.units) { continue }
		if !st.units[u1].used || !st.units[u1].alive ||
			!i_inside_area(st, st.units[u1].x, st.units[u1].y) { continue }
		ut1 := int(st.units[u1].utype)
		if ut1 < 0 || ut1 >= nu || !doroads[ut1] { continue }
		if init_rng_probability(st, i32(i_u_prop_int(st, ut1, "road-to-edge-chance"))) {
			ex, ey, ok := i_road_random_edge_point(st)
			if ok {
				i_road_lay_between(st, &ctx, st.units[u1].x, st.units[u1].y, ex, ey)
			}
		}
	}
	// Edge to edge roads.
	erd := init_globals_get_int(st, "edge-road-density")
	if erd > 0 {
		n := i32((erd * i64(2 * (st.area.width + st.area.height))) / 10000)
		n = max(n, 1)
		for _i := i32(0); _i < n; _i += 1 {
			ex1, ey1, ok1 := i_road_random_edge_point(st)
			iex1, iey1, iok1 := i_road_find_adj_inside(st, ex1, ey1)
			ex2, ey2, ok2 := i_road_random_edge_point(st)
			iex2, iey2, iok2 := i_road_find_adj_inside(st, ex2, ey2)
			if ok1 && ok2 && iok1 && iok2 {
				i_road_lay_between(st, &ctx, iex1, iey1, iex2, iey2)
			}
		}
	}
	// Spurs from unroaded units to existing roads.
	for s1 in order {
		u1 := int(s1)
		if u1 < 0 || u1 >= len(st.units) { continue }
		if !st.units[u1].used || !st.units[u1].alive ||
			!i_inside_area(st, st.units[u1].x, st.units[u1].y) { continue }
		ut1 := int(st.units[u1].utype)
		if ut1 < 0 || ut1 >= nu { continue }
		if i_aux_at(st, st.units[u1].x, st.units[u1].y, roadtype) != 0 { continue }
		chance := i32(i_u_prop_int(st, ut1, "spur-chance"))
		srange := i32(i_u_prop_int(st, ut1, "spur-range"))
		if chance > 0 && srange > 0 {
			if init_rng_probability(st, chance) {
				rx, ry, ok := i_road_search_spur(st, st.units[u1].x, st.units[u1].y, srange, roadtype)
				if ok {
					i_road_lay_between(st, &ctx, st.units[u1].x, st.units[u1].y, rx, ry)
				}
			}
		}
	}
	return true
}

// ---- Synthesis: geographical features (mkterr.c) ----

I_Region :: struct {
	ttype: i32,
	size: i32,
	xmin: i32,
	ymin: i32,
	xmax: i32,
	ymax: i32,
	merge: i32,
}

I_Region_Cache :: struct {
	cells:   [dynamic]i32,
	regions: [dynamic]I_Region,
}

i_region_cache_destroy :: proc(c: ^I_Region_Cache) {
	delete(c.cells)
	delete(c.regions)
	c^ = {}
}

i_landsea_regions_cached :: proc(st: ^Init_State) -> ^I_Region_Cache {
	if !st.landsea_regions_valid {
		st.landsea_regions = i_divide_into_regions(st, true)
		st.landsea_regions_valid = true
	}
	return &st.landsea_regions
}

i_region_value :: proc(st: ^Init_State, x, y: i32, landsea: bool) -> i32 {
	t := i_terrain_at(st, x, y)
	if landsea {
		return 0 if i_t_liquid(st, int(t)) != 0 else 1
	}
	return t
}

i_divide_into_regions :: proc(st: ^Init_State, landsea: bool) -> I_Region_Cache {
	c := I_Region_Cache{
		cells = make([dynamic]i32),
		regions = make([dynamic]I_Region),
	}
	n := i_cell_count(st)
	for i := 0; i < n; i += 1 { append(&c.cells, -1) }
	for y := i32(1); y < st.area.height - 1; y += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			val := i_region_value(st, x, y, landsea)
			region: i32 = -1
			dirs := [3]i32{4, 3, 2} // WEST, SOUTHWEST, SOUTHEAST
			for d in dirs {
				ox, oy, ok := i_interior_point_in_dir(st, x, y, d)
				if ok && i_region_value(st, ox, oy, landsea) == val {
					region = c.cells[i_cell_index(st, ox, oy)]
					break
				}
			}
			if region < 0 {
				append(&c.regions, I_Region{
					ttype = val,
					size = 0,
					xmin = 10000, ymin = 10000,
					xmax = -1, ymax = -1,
					merge = -1,
				})
				region = i32(len(c.regions) - 1)
			}
			c.cells[i_cell_index(st, x, y)] = region
			rg := &c.regions[region]
			rg.size += 1
			if x < rg.xmin { rg.xmin = x }
			if y < rg.ymin { rg.ymin = y }
			if x > rg.xmax { rg.xmax = x }
			if y > rg.ymax { rg.ymax = y }
		}
	}
	for _pass := 0; _pass < 10; _pass += 1 {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				val := i_region_value(st, x, y, landsea)
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					ox, oy, ok := i_interior_point_in_dir(st, x, y, dir)
					if !ok || i_region_value(st, ox, oy, landsea) != val { continue }
					r1 := c.cells[i_cell_index(st, x, y)]
					r2 := c.cells[i_cell_index(st, ox, oy)]
					if r1 != r2 {
						// Preserve the historical duplicate comparison.
						if c.regions[r1].size > c.regions[r2].size {
							c.regions[r2].merge = r1
						}
					}
				}
			}
		}
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				ci := i_cell_index(st, x, y)
				r1 := c.cells[ci]
				r2 := c.regions[r1].merge
				if r2 >= 0 {
					c.cells[ci] = r2
					target := &c.regions[r2]
					target.size += 1
					if x < target.xmin { target.xmin = x }
					if y < target.ymin { target.ymin = y }
					if x > target.xmax { target.xmax = x }
					if y > target.ymax { target.ymax = y }
					c.regions[r1].size -= 1
				}
			}
		}
	}
	return c
}

i_name_feature_using :: proc(st: ^Init_State, namerlist: I_Val, feattype: string) -> (string, bool) {
	if namerlist.kind != .List { return "", false }
	for head in namerlist.list {
		if head.kind != .List || len(head.list) < 2 { continue }
		if head.list[0].kind != .Text && head.list[0].kind != .Sym { continue }
		if head.list[0].text != feattype { continue }
		nspec := head.list[1]
		namer := ""
		if s, ok := ival_as_text(nspec); ok { namer = s } else { continue }
		bound := init_namer_entry_index(st, namer) >= 0
		if !bound {
			ev, ok := init_env_get(st, namer)
			if ok && ev.kind == .Namer { bound = true }
			ival_destroy(&ev)
		}
		if bound {
			return init_namer_matches(st, namer, 0), true
		}
	}
	return "", false
}

i_name_feature_at :: proc(st: ^Init_State, x, y: i32, feattype: string) -> (string, bool) {
	if st.people_def {
		for si := 0; si < len(st.sides); si += 1 {
			fn := &st.sides[si].feature_namers
			if fn.kind != .List || len(fn.list) == 0 { continue }
			if i_people_side_at(st, x, y) == i8(st.sides[si].id) {
				res, ok := i_name_feature_using(st, fn^, feattype)
				if ok { return res, true }
			}
		}
	}
	nl := init_globals_get_lisp(st, "feature-namers")
	defer ival_destroy(&nl)
	if nl.kind != .List || len(nl.list) == 0 { return "", false }
	return i_name_feature_using(st, nl, feattype)
}

i_high_point :: proc(st: ^Init_State, x, y: i32) -> bool {
	ev := i_elev_at(st, x, y)
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		nx, ny, _ := i_point_in_dir(st, x, y, dir)
		if i_elev_at(st, nx, ny) >= ev { return false }
	}
	return true
}

i_bay_point :: proc(st: ^Init_State, x, y: i32, lc: ^I_Region_Cache) -> bool {
	if i_t_liquid(st, int(i_terrain_at(st, x, y))) == 0 { return false }
	ci := i_cell_index(st, x, y)
	reg := lc.cells[ci]
	if reg < 0 || lc.regions[reg].size < 6 { return false }
	seacount := 0
	dir1: i32 = -1
	dir2: i32 = -1
	for dir := i32(0); dir < NUMDIRS; dir += 1 {
		nx, ny, ok := i_point_in_dir(st, x, y, dir)
		if !ok || !i_inside_area(st, nx, ny) { return false }
		if i_t_liquid(st, int(i_terrain_at(st, nx, ny))) != 0 {
			seacount += 1
			if seacount == 1 { dir1 = dir }
			if seacount == 2 { dir2 = dir }
		}
	}
	return seacount == 1 || (seacount == 2 && (dir2 == i_dleft(dir1) || dir2 == i_dright(dir1)))
}

i_name_highest_peaks :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	if !st.elev_def || !st.any_elev_variation { return }
	density: i32 = 50
	if len(parms) > 0 {
		if n, ok := ival_as_num(parms[0]); ok { density = i32(n) }
	}
	maxpeaks := max(i32(1), (st.area.numcells * density) / 10000)
	peakx := make([dynamic]i32); peaky := make([dynamic]i32)
	defer delete(peakx); defer delete(peaky)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			if i_high_point(st, x, y) {
				if i32(len(peakx)) < maxpeaks {
					append(&peakx, x); append(&peaky, y)
				} else {
					lo := 0
					for i := 0; i < len(peakx); i += 1 {
						if i_elev_at(st, peakx[i], peaky[i]) < i_elev_at(st, peakx[lo], peaky[lo]) { lo = i }
					}
					if i_elev_at(st, x, y) > i_elev_at(st, peakx[lo], peaky[lo]) {
						peakx[lo] = x; peaky[lo] = y
					}
				}
			}
		}
	}
	for i := 0; i < len(peakx); i += 1 {
		fname, ok := i_name_feature_at(st, st.area.width, st.area.height, "peak")
		if !ok {
			fname = fmt.aprintf("Pk %d", i_elev_at(st, peakx[i], peaky[i]))
		}
		fi := i_create_feature(st, "peak", fname)
		delete(fname)
		st.features[fi].size = 1
		i_set_raw_feature_at(st, peakx[i], peaky[i], st.features[fi].id)
	}
}

i_region_feature_common :: proc(st: ^Init_State, name: string, feattype: string, want_land: i32,
	sizemin: i32, sizemax: i32, max_dim_mode: bool) {
	_ = max_dim_mode
	lc := i_divide_into_regions(st, true)
	defer i_region_cache_destroy(&lc)
	for ri := len(lc.regions) - 1; ri >= 0; ri -= 1 {
		rg := &lc.regions[ri]
		if rg.size <= 0 || rg.size > sizemax || rg.size < sizemin || rg.ttype != want_land { continue }
		fname, ok := i_name_feature_at(st, st.area.width / 2, st.area.height / 2, name)
		if !ok { continue }
		fi := i_create_feature(st, feattype, fname)
		delete(fname)
		st.features[fi].size = 0
		for x := rg.xmin; x <= rg.xmax; x += 1 {
			for y := rg.ymin; y <= rg.ymax; y += 1 {
				if i_in_area(st, x, y) && lc.cells[i_cell_index(st, x, y)] == i32(ri) {
					i_set_raw_feature_at(st, x, y, st.features[fi].id)
					st.features[fi].size += 1
				}
			}
		}
	}
}

i_name_islands :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	sizemin: i32 = 1; sizemax: i32 = 30
	if len(parms) > 0 { if n, ok := ival_as_num(parms[0]); ok { sizemin = i32(n) } }
	if len(parms) > 1 { if n, ok := ival_as_num(parms[1]); ok { sizemax = i32(n) } }
	i_region_feature_common(st, name, "island", 1, sizemin, sizemax, false)
}

i_name_continents :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	sizemin: i32 = 31; sizemax: i32 = st.area.width * st.area.height
	if len(parms) > 0 { if n, ok := ival_as_num(parms[0]); ok { sizemin = i32(n) } }
	if len(parms) > 1 { if n, ok := ival_as_num(parms[1]); ok { sizemax = i32(n) } }
	i_region_feature_common(st, name, "continent", 1, sizemin, sizemax, false)
}

i_name_lakes :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	sizemin: i32 = 1; sizemax: i32 = 30
	if len(parms) > 0 { if n, ok := ival_as_num(parms[0]); ok { sizemin = i32(n) } }
	if len(parms) > 1 { if n, ok := ival_as_num(parms[1]); ok { sizemax = i32(n) } }
	i_region_feature_common(st, name, "lake", 0, sizemin, sizemax, false)
}

i_name_seas :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	sizemin: i32 = 31; sizemax: i32 = st.area.width * st.area.height
	if len(parms) > 0 { if n, ok := ival_as_num(parms[0]); ok { sizemin = i32(n) } }
	if len(parms) > 1 { if n, ok := ival_as_num(parms[1]); ok { sizemax = i32(n) } }
	i_region_feature_common(st, name, "sea", 0, sizemin, sizemax, false)
}

i_name_bays :: proc(st: ^Init_State, name: string, parms: []I_Val) {
	_ = parms
	lc := i_divide_into_regions(st, true)
	defer i_region_cache_destroy(&lc)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			if i_bay_point(st, x, y, &lc) {
				fname, ok := i_name_feature_at(st, x, y, name)
				if !ok { continue }
				fi := i_create_feature(st, "bay", fname)
				delete(fname)
				st.features[fi].size = 1
				i_set_raw_feature_at(st, x, y, st.features[fi].id)
			}
		}
	}
}

i_name_terrain :: proc(st: ^Init_State, t: int, name: string, parms: []I_Val) {
	sizemin: i32 = 1; sizemax: i32 = st.area.width * st.area.height
	if len(parms) > 0 { if n, ok := ival_as_num(parms[0]); ok { sizemin = i32(n) } }
	if len(parms) > 1 { if n, ok := ival_as_num(parms[1]); ok { sizemax = i32(n) } }
	if sizemax > 1 {
		lc := i_divide_into_regions(st, false)
		defer i_region_cache_destroy(&lc)
		for ri := len(lc.regions) - 1; ri >= 0; ri -= 1 {
			rg := &lc.regions[ri]
			if rg.size <= 0 || rg.size < sizemin || rg.size > sizemax || int(rg.ttype) != t { continue }
			x := rg.xmax - rg.xmin
			y := rg.ymax - rg.ymin
			fname, ok := i_name_feature_at(st, x, y, name)
			if !ok { continue }
			fi := i_create_feature(st, name, fname)
			delete(fname)
			st.features[fi].size = 0
			for xx := rg.xmin; xx <= rg.xmax; xx += 1 {
				for yy := rg.ymin; yy <= rg.ymax; yy += 1 {
					if i_in_area(st, xx, yy) && lc.cells[i_cell_index(st, xx, yy)] == i32(ri) {
						i_set_raw_feature_at(st, xx, yy, st.features[fi].id)
						st.features[fi].size += 1
					}
				}
			}
		}
	} else {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(1); y < st.area.height - 1; y += 1 {
				if !i_x_inside_area(st, x, y) { continue }
				if int(i_terrain_at(st, x, y)) == t {
					fname, ok := i_name_feature_at(st, x, y, name)
					if !ok { continue }
					fi := i_create_feature(st, name, fname)
					delete(fname)
					i_set_raw_feature_at(st, x, y, st.features[fi].id)
					st.features[fi].size = 1
				}
			}
		}
	}
}

i_name_geographical_features :: proc(st: ^Init_State) -> bool {
	if i_features_defined(st) { return false }
	if !i_terrain_defined(st) { return false }
	ftypes := init_globals_get_lisp(st, "feature-types")
	defer ival_destroy(&ftypes)
	if ftypes.kind != .List || len(ftypes.list) == 0 { return false }
	i_init_features(st)
	for head in ftypes.list {
		classname := ""
		parms := make([dynamic]I_Val)
		defer { for &v in parms { ival_destroy(&v) }; delete(parms) }
		if head.kind == .Sym {
			classname = head.text
		} else if head.kind == .List && len(head.list) > 0 && head.list[0].kind == .Sym {
			classname = head.list[0].text
			for j := 1; j < len(head.list); j += 1 { append(&parms, ival_clone(head.list[j])) }
		} else {
			continue
		}
		specificname := classname
		if len(parms) > 0 && parms[0].kind == .Sym {
			specificname = parms[0].text
			removed := parms[0]
			ordered_remove(&parms, 0)
			ival_destroy(&removed)
		}
		switch classname {
		case "peaks": i_name_highest_peaks(st, specificname, parms[:])
		case "islands": i_name_islands(st, specificname, parms[:])
		case "continents": i_name_continents(st, specificname, parms[:])
		case "lakes": i_name_lakes(st, specificname, parms[:])
		case "seas": i_name_seas(st, specificname, parms[:])
		case "bays": i_name_bays(st, specificname, parms[:])
		case:
			for t := 0; t < len(st.terrain.rows); t += 1 {
				if st.terrain.rows[t].name == classname {
					i_name_terrain(st, t, specificname, parms[:])
					break
				}
			}
		}
	}
	return true
}

i_compute_all_feature_centroids :: proc(st: ^Init_State) {
	if len(st.features) == 0 || !st.features_def { return }
	for &f in st.features {
		f.size = 0
		f.x = 0; f.y = 0
		f.xmin = st.area.maxdim + 1; f.ymin = st.area.maxdim + 1
		f.xmax = -1; f.ymax = -1
	}
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(0); y < st.area.height; y += 1 {
			if !i_x_in_area(st, x, y) { continue }
			fid := i_raw_feature_at(st, x, y)
			if fid == 0 { continue }
			fi := i_find_feature(st, fid)
			if fi < 0 { continue }
			f := &st.features[fi]
			f.size += 1
			f.x += x; f.y += y
			if x < f.xmin { f.xmin = x }
			if y < f.ymin { f.ymin = y }
			if x > f.xmax { f.xmax = x }
			if y > f.ymax { f.ymax = y }
		}
	}
	for &f in st.features {
		if f.size > 0 {
			f.x = f.x / f.size
			f.y = f.y / f.size
		}
	}
}

init_run_synth_methods :: proc(st: ^Init_State) {
	i_flush_dead_units(st)
	i_sort_side_lists_by_id(st)
	synth := init_globals_get_lisp(st, "synthesis-methods")
	defer ival_destroy(&synth)
	done := ival_list()
	if synth.kind == .List {
		methods := make([dynamic]string)
		defer delete(methods)
		for v in synth.list {
			if v.kind == .Sym { append(&methods, v.text) }
		}
		for m in methods {
			ran := false
			switch m {
			case "make-fractal-percentile-terrain":
				ran = i_make_fractal_terrain(st)
			case "make-random-terrain":
				ran = i_make_random_terrain(st)
			case "make-maze-terrain":
				ran = i_make_maze_terrain(st)
			case "make-rivers":
				ran = i_make_rivers(st)
			case "make-countries":
				ran = i_make_countries(st)
			case "make-independent-units":
				ran = i_make_independent_units(st)
			case "make-initial-materials":
				ran = i_make_initial_materials(st)
			case "name-units-randomly":
				ran = i_name_units_randomly(st)
			case "make-roads":
				ran = i_make_roads(st)
			case "make-weather":
				ran = i_make_weather(st)
			case "make-random-date":
				ran = i_make_random_date(st)
			case "name-geographical-features":
				ran = i_name_geographical_features(st)
			}
			entry := ival_list()
			append(&entry.list, ival_sym(m))
			append(&entry.list, ival_int(1))
			append(&entry.list, ival_int(1 if ran else 0))
			append(&done.list, entry)
		}
	}
	if len(done.list) == 0 { delete(done.list); done = ival_nil() }
	init_globals_set_lisp(st, "synthesis-done", done)
}

// ---- Synthesis: rivers ----

i_aux_defined :: proc(st: ^Init_State, t: int) -> bool {
	return t >= 0 && t < len(st.aux) && len(st.aux[t]) > 0
}

i_elev_in_dir_i :: proc(st: ^Init_State, x, y, dir: i32) -> i32 {
	ox, oy, ok := i_point_in_dir(st, x, y, dir)
	if ok { return i_elev_at(st, ox, oy) }
	return 0
}

i_elev_at_meet :: proc(st: ^Init_State, x, y, dir: i32) -> i32 {
	elev := i_elev_at(st, x, y)
	e1 := i_elev_in_dir_i(st, x, y, dir)
	if e1 < elev { elev = e1 }
	e2 := i_elev_in_dir_i(st, x, y, i_dright(dir))
	if e2 < elev { elev = e2 }
	return elev
}

i_border_is_compatible :: proc(st: ^Init_State, x, y, dir: i32, b: int) -> bool {
	t := i_terrain_at(st, x, y)
	if t < 0 { return false }
	if i_tt_adj_effect(st, int(t), b) >= 0 { return false }
	ox, oy, ok := i_point_in_dir(st, x, y, dir)
	if !ok { return false }
	t2 := i_terrain_at(st, ox, oy)
	return t2 >= 0 && i_tt_adj_effect(st, int(t2), b) < 0
}

i_set_river_at :: proc(st: ^Init_State, x, y, dir: i32, t: int) {
	if !st.touchedwater {
		if i_t_liquid(st, int(i_terrain_at(st, x, y))) != 0 {
			st.touchedwater = true
		} else {
			ox, oy, ok := i_point_in_dir(st, x, y, dir)
			if ok && i_t_liquid(st, int(i_terrain_at(st, ox, oy))) != 0 {
				st.touchedwater = true
			} else {
				i_set_border_at(st, x, y, dir, t, true)
			}
		}
	}
}

i_make_up_river_borders :: proc(st: ^Init_State, rivertype: int) {
	if !st.elev_def { return }
	i_ensure_aux(st, rivertype)
	maxdim := st.area.maxdim
	for x0 := i32(0); x0 < st.area.width; x0 += 1 {
		for y0 := i32(1); y0 < st.area.height - 1; y0 += 1 {
			if !i_x_inside_area(st, x0, y0) { continue }
			ch := i32(i_t_prop_int(st, int(i_terrain_at(st, x0, y0)), "river-chance"))
			if init_rng_xrandom(st, 10000) < ch {
				st.touchedwater = false
				x := x0; y := y0
				lowdir: i32 = 0
				low := i_elev_at_meet(st, x, y, 0)
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					e := i_elev_at_meet(st, x, y, dir)
					if e < low {
						lowdir = dir
						low = i_elev_at_meet(st, x, y, lowdir)
					}
				}
				dir := lowdir
				if !i_border_is_compatible(st, x, y, dir, rivertype) { continue }
				numtouches := 0
				ox, oy, ok := i_point_in_dir(st, x, y, dir)
				if ok {
					x1 := ox; y1 := oy
					if i_border_at(st, x, y, i_dleft(dir), rivertype) ||
						i_border_at(st, x1, y1, i_dright(i_dopp(dir)), rivertype) {
						numtouches += 1
					}
					if i_border_at(st, x, y, i_dright(dir), rivertype) ||
						i_border_at(st, x1, y1, i_dleft(i_dopp(dir)), rivertype) {
						numtouches += 1
					}
				}
				if numtouches == 2 { continue }
				i_set_river_at(st, x, y, dir, rivertype)
				if numtouches == 1 { continue }
				for _j := i32(0); _j < maxdim; _j += 1 {
					if !i_inside_area(st, x, y) { break }
					elev := i_elev_at_meet(st, x, y, dir)
					x1, y1, ok1 := i_point_in_dir(st, x, y, i_dright(dir))
					if !ok1 { break }
					d1 := i_dleft(dir)
					e1 := i_elev_at_meet(st, x1, y1, d1)
					x2 := x; y2 := y
					d2 := i_dright(dir)
					e2 := i_elev_at_meet(st, x2, y2, d2)
					if elev < e1 && elev < e2 { break }
					if e1 < e2 {
						x = x1; y = y1; dir = d1
					} else {
						x = x2; y = y2; dir = d2
					}
					if !i_inside_area(st, x, y) { break }
					if i_border_at(st, x, y, dir, rivertype) { break }
					if i_border_is_compatible(st, x, y, dir, rivertype) {
						i_set_river_at(st, x, y, dir, rivertype)
					}
				}
			}
		}
	}
	sink := i32(init_globals_get_int(st, "river-sink-terrain"))
	if sink != -1 {
		for x := i32(0); x < st.area.width; x += 1 {
			for y := i32(0); y < st.area.height; y += 1 {
				if !i_in_area(st, x, y) || !i_inside_area(st, x, y) { continue }
				if i_stack_at(st, x, y) >= 0 { continue }
				numrivs := 0
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					if i_border_at(st, x, y, dir, rivertype) { numrivs += 1 }
				}
				if i32(numrivs) >= NUMDIRS { i_set_terrain_at(st, x, y, sink) }
			}
		}
	}
	nt := len(st.terrain.rows)
	liquid := make([]bool, nt)
	defer delete(liquid)
	for t := 0; t < nt; t += 1 { liquid[t] = i_t_liquid(st, t) != 0 }
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			ti := int(i_terrain_at(st, x, y))
			if ti < nt && liquid[ti] {
				for dir := i32(0); dir < NUMDIRS; dir += 1 {
					i_set_border_at(st, x, y, dir, rivertype, false)
				}
			}
		}
	}
}

i_select_by_weight :: proc(st: ^Init_State, arr: ^[6]i32) -> i32 {
	total := i32(0)
	for v in arr^ { if v > 0 { total += v } }
	if total == 0 { return -1 }
	n := init_rng_xrandom(st, total)
	sum := i32(0)
	for i := 0; i < 6; i += 1 {
		if arr[i] <= 0 { continue }
		sum += arr[i]
		if sum >= n { return i32(i) }
	}
	return -1
}

i_make_up_river_connections :: proc(st: ^Init_State, rivertype: int) {
	i_ensure_aux(st, rivertype)
	weights: [6]i32
	for x0 := i32(0); x0 < st.area.width; x0 += 1 {
		for y0 := i32(1); y0 < st.area.height - 1; y0 += 1 {
			if !i_x_inside_area(st, x0, y0) { continue }
			tc := int(i_terrain_at(st, x0, y0))
			chance := i32(i_t_prop_int(st, tc, "river-chance")) / 100
			if init_rng_probability(st, chance) {
				x := x0; y := y0
				if !st.elev_def && i_aux_at(st, x, y, rivertype) != 0 { break }
				lastdir: i32 = -1
				stopearly := false
				for _i := 0; _i < 40; _i += 1 {
					lowdir: i32 = -1
					lowx: i32 = 0
					lowy: i32 = 0
					if st.elev_def {
						low := i_elev_at(st, x, y)
						for dir := i32(0); dir < NUMDIRS; dir += 1 {
							ox, oy, ok := i_point_in_dir(st, x, y, dir)
							if ok {
								e := i_elev_at(st, ox, oy)
								if e <= low {
									lowx = ox; lowy = oy; lowdir = dir; low = e
								}
							}
						}
					} else {
						for dir := i32(0); dir < NUMDIRS; dir += 1 {
							weights[dir] = 0
							ox, oy, ok := i_point_in_dir(st, x, y, dir)
							if ok {
								if lastdir >= 0 && dir == i_dopp(lastdir) {
									// Historical `continue` skips the per-direction selection.
									continue
								}
								t := int(i_terrain_at(st, ox, oy))
								if t >= 0 && i_t_liquid(st, t) != 0 {
									weights[dir] = 1000
								} else if i_aux_at(st, ox, oy, rivertype) != 0 {
									weights[dir] = 10
								} else {
									weights[dir] = 100
								}
								if lastdir >= 0 {
									if dir == lastdir {
										weights[dir] *= 5
									} else if dir == i_dleft(lastdir) || dir == i_dright(lastdir) {
										weights[dir] *= 4
									}
								}
							}
							lowdir = i_select_by_weight(st, &weights)
							if lowdir >= 0 {
								ox2, oy2, _ := i_point_in_dir(st, x, y, lowdir)
								lowx = ox2; lowy = oy2
							}
						}
					}
					if lowdir < 0 { break }
					if i_aux_at(st, lowx, lowy, rivertype) != 0 { stopearly = true }
					tl := int(i_terrain_at(st, lowx, lowy))
					if !st.elev_def && tl < len(st.terrain.rows) && i_t_liquid(st, tl) != 0 {
						stopearly = true
					}
					tx := int(i_terrain_at(st, x, y))
					tl_liquid := tl < len(st.terrain.rows) && i_t_liquid(st, tl) != 0
					tx_liquid := tx < len(st.terrain.rows) && i_t_liquid(st, tx) != 0
					if !(tx_liquid && tl_liquid) {
						i_set_connection_at(st, x, y, lowdir, rivertype, true)
					}
					x = lowx; y = lowy; lastdir = lowdir
					if stopearly || !i_inside_area(st, x, y) { break }
				}
			}
		}
	}
}

i_make_rivers :: proc(st: ^Init_State) -> bool {
	nt := len(st.terrain.rows)
	total := i32(0)
	for x := i32(0); x < st.area.width; x += 1 {
		for y := i32(1); y < st.area.height - 1; y += 1 {
			if !i_x_inside_area(st, x, y) { continue }
			ti := int(i_terrain_at(st, x, y))
			if ti < nt { total += i32(i_t_prop_int(st, ti, "river-chance")) }
		}
	}
	if total <= 0 { return false }
	for t := 0; t < nt; t += 1 {
		if i_t_prop_int(st, t, "subtype-x") == 10 && !i_aux_defined(st, t) {
			if i_t_is_border(st, t) {
				i_make_up_river_borders(st, t)
			} else if i_t_is_connection(st, t) {
				i_make_up_river_connections(st, t)
			}
		}
	}
	return true
}
