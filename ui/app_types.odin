package ui

import "core:fmt"
import "core:strings"

import "mercurius:engine"
import mnet "mercurius:net"

// Native UI application controller shared by the SDL3 shell, headless UI
// script/snapshot tests, and golden-image render lanes.

UI_Screen :: enum u8 { Setup, Game }

Input_Mode :: enum u8 { Survey, Move }

UI_Cursor_Kind :: enum u8 {
	Default, Text, Move, Attack, Hand, Busy,
	PanN, PanNE, PanE, PanSE, PanS, PanSW, PanW, PanNW,
}

Game_Dyn_Action :: enum i32 {
	Order = 1,
	ResearchTopic,
	AutoResearch,
	ArgAction,
}

Game_Dyn_Order :: enum i32 {
	Return = 1,
	Wake,
	Sleep,
	Reserve,
	Idle,
	Delay,
	Auto,
	ClearPlan,
	Embark,
	Disembark,
	Replan,
}

Game_Control_Action :: enum i32 {
	ModeToggle = 1,
	ZoomIn,
	ZoomOut,
	Iso,
	Grid,
	Recenter,
	Build,
	Research,
	Return,
	Sleep,
	Wake,
	Reserve,
	Delay,
	AttackMode,
}

UI_Dialog :: enum u8 {
	None,
	Help,
	About,
	Scores,
	Research,
	ResearchReport,
	FindUnit,
	SaveAs,
	Open,
	Chat,
	Preferences,
	CommandPrompt,
	Plan,
	Design,
	GameOver,
	ActionArgs,
	SidePrompt,
	SideControls,
	Agreements,
	StandingOrders,
	Confirm,
	NetLobby,
	Log,
}

Design_Tool :: enum u8 {
	Terrain,
	BorderAdd,
	BorderRemove,
	ConnectionAdd,
	ConnectionRemove,
	Coating,
	People,
	Control,
	Feature,
	ElevationSet,
	ElevationAdd,
	Temperature,
	Material,
	Clouds,
	Winds,
	View,
	PlaceUnit,
	TeleportUnit,
}

Design_Param :: enum i32 {
	Tool = 1,
	Terrain,
	Direction,
	Side,
	Material,
	Feature,
	Unit,
	Radius,
	Value,
	Value2,
	Value3,
}

Net_Action :: enum i32 {
	Refresh = 1,
	AssignSide,
	DisplayName,
	CycleAI,
	Start,
	Shutdown,
	Disconnect,
	Reconnect,
	Host,
	Join,
}

Design_Action :: enum i32 {
	Undo = 1,
	WorldSize,
	ExportMap,
	ImportMap,
	CreateFeature,
	DeleteFeature,
	RenameFeature,
	UnitSide,
	UnitHP,
	UnitRemove,
	UnitRename,
	UnitResupply,
	Teleport,
}

Text_Focus :: enum u8 {
	None,
	SetupSearch,
	SetupWorldWidth,
	SetupWorldHeight,
	SetupWorldCircumference,
	DialogInput,
}

Hot_Kind :: enum u8 {
	None,
	MenuBar,
	MenuItem,
	MenuGiveUnit,
	SetupCategory,
	SetupCategoryPrev,
	SetupCategoryNext,
	SetupUnfinished,
	SetupModule,
	SetupVariant,
	SetupWorldWidthDown,
	SetupWorldWidthUp,
	SetupWorldHeightDown,
	SetupWorldHeightUp,
	SetupWorldCircDown,
	SetupWorldCircUp,
	SetupWorldValue,
	SetupWorldStep,
	SetupStart,
	SetupPlayerRow,
	SetupRole,
	SetupExchange,
	SetupRandomName,
	SetupAddSide,
	SetupRemoveSide,
	SetupAdvUp,
	SetupAdvDown,
	SetupLibraryEntry,
	SetupPlayerScrollUp,
	SetupPlayerScrollDown,
	SetupLibraryScrollUp,
	SetupLibraryScrollDown,
	SetupScrollUp,
	SetupScrollDown,
	GameMap,
	GameControl,
	GameMiniMap,
	GameEndTurn,
	GameAction,
	GameDynAction,
	GameActionPagePrev,
	GameActionPageNext,
	GameActionHide,
	GameUnitType,
	GameUnitScrollUp,
	GameUnitScrollDown,
	GameOverNew,
	GameOverSetup,
	GameOverQuit,
	DialogPanel,
	DialogInput,
	DialogStepDown,
	DialogStepUp,
	DialogRest,
	NoticeScrollUp,
	NoticeScrollDown,
	NoticeScrollTrack,
	FileScrollUp,
	FileScrollDown,
	FileUp,
	FileRefresh,
	ChoiceScrollUp,
	ChoiceScrollDown,
	SetupOpen,
	SetupPrefs,
	SetupHost,
	SetupJoin,
	SetupHelp,
	SetupQuit,
	SetupSearch,
	SetupRename,
	HelpTopic,
	ResearchChoose,
	ResearchRest,
	ResearchTopicChoice,
	DialogScrollUp,
	DialogScrollDown,
	PrefGrid,
	PrefCoordinates,
	PrefCoverage,
	PrefElevations,
	PrefLighting,
	PrefPeople,
	PrefControl,
	PrefTemperature,
	PrefWinds,
	PrefClouds,
	GamePanelScrollUp,
	GamePanelScrollDown,
	DialogClose,
	DialogConfirm,
	PlanChoice,
	PlanTask,
	PlanStanding,
	SideRow,
	SideAICycle,
	SideTrust,
	SideSubmit,
	SideRelease,
	SideDraw,
	SideResign,
	SideReplan,
	AgreementRow,
	AgreementNew,
	AgreementTerm,
	AgreementPropose,
	AgreementSign,
	StandingOrderAdd,
	StandingOrderClear,
	DesignAction,
	DesignParam,
	NetAction,
	DesignTerrain,
	DesignUnit,
	DesignPlace,
	DesignPaint,
	ActionChoice,
	FileEntry,
	PrefAI,
	PrefAutosave,
	PrefAudio,
	PrefVolume,
	PrefScale,
	PrefVerbosity,
	NoticeExpand,
	LogScrollUp,
	LogScrollDown,
	LogScrollTrack,
	LogCopy,
	LogSelectAll,
}

Hot_Region :: struct {
	rect:  Rect,
	kind:  Hot_Kind,
	a, b:  int,
	c:     int,
	label: string,
}

Log_Display_Line :: struct {
	src_index: int,
	start_off: int,
	end_off:   int,
}

Icon_Cache_Entry :: struct {
	name:  string, // owned
	img:   Image,
	alive: bool,
}

Game_Session :: struct {
	rt:             engine.Runtime,
	has_rt:         bool,
	proj:           engine.Side_Projection,
	proj_valid:     bool,
	anim_proj:      engine.Side_Projection,
	anim_proj_valid: bool,
	anim_blast_seq: u64,
	viewer_side:    i32,
	selected_unit:  i32,
	selected_unit_type: i32,
	input_mode:     Input_Mode,
	attack_mode:    bool,
	selected_action: int, // index into candidates / armed action kind
	target_kind:     i32, // -1 inactive, else Action_Index
	targets:         []engine.UI_Target,
	action_offers:   []engine.UI_Action_Offer,
	offers_valid:    bool,
	status:         string, // owned
	save_path:      string, // owned
	log_lines:      [dynamic]string, // owned chronological log/status history
	log_notices_seen: int,
	log_notice_side:  i32,
	mapview:        Map_View,
	options:        Map_Options,
	last_x:         i32,
	last_y:         i32,
	design_mode:    bool,
	design_terrain: int,
	design_unit:    int,
	design_place:   bool,
	design_tool:    Design_Tool,
	design_dir:     int,
	design_side:    i32,
	design_material: int,
	design_feature: i32,
	design_radius:  int,
	design_value:   int,
	design_value2:  int,
	design_value3:  int,
	// Cached authoritative list/query summaries for clickable side panels.
	unit_types:        []engine.UI_Unit_Type_Info,
	material_statuses: []engine.UI_Material_Status,
	catalog_valid:     bool,
	unit_list_scroll:  int,
	dynamic_page:      int,
	// AI/claim display helpers
	last_result_success: bool,
}

Net_UI_State :: struct {
	connected:       bool,
	started:         bool,
	client:          mnet.Net_Client,
	host:            string, // owned
	port:            int,
	auth_token:      string, // owned
	host_token:      string, // owned
	display_name:    string, // owned
	resume_token:    string, // owned
	assigned_side:   i32,
	selected_side:   i32,
	player_id:       i32,
	is_host:         bool,
	turn:            i32,
	state_version:   u32,
	snapshot_version: u32,
	server_seq:      u32,
	snapshot_bytes:  []u8,
	snapshot_hash:   u64,
	lobby_text:      string, // owned
	chat_log:        string, // owned
	error:           string, // owned
	status:          string, // owned
	host_handle:     ^mnet.Server_Handle,
	host_rt:         engine.Runtime,
	host_rt_live:    bool,
	host_port:       int,
	poll_enabled:    bool,
	poll_counter:    int,
	net_frames:      int,
}

UI_App :: struct {
	screen:          UI_Screen,
	setup:           Setup_Model,
	assets:          Asset_Library,
	assets_ok:       bool,
	game:            Game_Session,
	save_root:       string, // owned
	lib_root:        string, // owned
	quit_requested:  bool,
	dirty:           bool,
	canvas_w:        int,
	canvas_h:        int,
	hots:            [dynamic]Hot_Region,
	hover_x:         int,
	hover_y:         int,
	mouse_down:       bool,
	mouse_down_x:     int,
	mouse_down_y:     int,
	mouse_down_button: u8,
	drag_candidate:   bool,
	drag_pan:         bool,
	drag_button:      u8,
	drag_last_x:      int,
	drag_last_y:      int,
	pan_dir_x:        int,
	pan_dir_y:        int,
	dynamic_panel_visible: bool,
	design_dragging:  bool,
	last_click_count: u8,
	help_topic:       int,
	notice_max_scroll: int,
	menu_open:       int,
	menu_hover:      int,
	menu_submenu_open: int,
	dialog:          UI_Dialog,
	dialog_command:  string, // owned prefix/name for CommandPrompt
	dialog_title:    string, // owned
	dialog_message:  string, // owned
	text_focus:      Text_Focus,
	text_buf:        [512]u8,
	text_len:        int,
	text_select_all: bool,
	icons:           [dynamic]Icon_Cache_Entry,
	preview_key:     string, // owned
	preview_img:     Image,
	preview_valid:   bool,
	setup_list_scroll: int,
	player_scroll:   int,
	library_scroll:  int,
	notice_scroll:   int,
	log_scroll:      int,
	log_max_scroll:  int,
	log_text_rect:   Rect,
	log_line_h:      int,
	log_scale:       f32,
	log_all_lines:   [dynamic]Log_Display_Line,
	log_sel_valid:   bool,
	log_sel_start_src: int,
	log_sel_start_off: int,
	log_sel_end_src:   int,
	log_sel_end_off:   int,
	log_selecting:   bool,
	clipboard_text:  string, // owned latest clipboard/copy request
	clipboard_seq:   u64,
	marquee_phase:   int,
	incremental_turns: bool,
	pending_active:       bool,
	pending_kind:         i32,
	pending_action:       engine.Action_State,
	pending_slot:         int,
	pending_argtypes:     string,
	pending_cell_slot:    int,
	pending_choices:      []engine.UI_Choice,
	pending_choice_scroll: int,
	pending_doctrine_index: int,
	pending_doctrine_prop:  int,
	pending_task_kind:      i32,
	pending_task_args:      [engine.MAX_TASK_ARGS]i32,
	pending_build_transport: i32,
	pending_so_utype:       i32,
	pending_so_cond:        i32,
	pending_so_a1:          i32,
	pending_so_a2:          i32,
	pending_so_a3:          i32,
	selected_side_target:   i32,
	selected_agreement:     i32,
	pref_window_scale:      int,
	pref_notice_verbosity:  int,
	design_undo:            []u8,
	confirm_text:           string,
	audio_cue:              string, // owned latest cue name
	audio_cue_seq:          u64,
	audio_events:           int,
	net:                    Net_UI_State,
	file_entries: [dynamic]string,
	file_subdir: string, // owned relative path under save_root
	file_scroll: int,
	pref_ai_passes: int,
	pref_autosave: bool,
	pref_audio_enabled: bool,
	pref_volume: int,
	pref_dirty: bool,
	// deterministic event counters for smoke/tests
	events_handled:  int,
	keys_handled:    int,
	text_events:     int,
	render_frames:   int,
}

Icon_Cache_Entry_Dummy :: struct{ _: int }

UI_App_Init_Error :: string

ui_note :: proc(s: string) {}

app_set_status :: proc(app: ^UI_App, msg: string) {
	g := &app.game
	if len(g.status) > 0 { delete(g.status) }
	g.status = strings.clone(msg)
	// Keep a bounded rolling status/log history; quiet preference suppresses
	// routine selection/ok chatter while preserving status-line feedback.
	noisy := strings.has_prefix(msg, "Selected ") || strings.has_prefix(msg, "ok ")
	if app.pref_notice_verbosity > 0 || !noisy {
		append(&g.log_lines, strings.clone(msg))
		if len(g.log_lines) > 200 {
			delete(g.log_lines[0])
			ordered_remove(&g.log_lines, 0)
		}
	}
	// Optional audio cue dispatch mapped to classic sound cue names.
	cue := ""
	if strings.contains(msg, "END OF THE GAME") || strings.contains(msg, "won!") ||
		strings.contains(msg, "lost!") {
		cue = "boom"
	} else if strings.contains(msg, "tries [attack") || strings.contains(msg, "hits") {
		cue = "laser"
	} else if strings.contains(msg, "action-error") || strings.contains(msg, "No legal target") ||
		strings.has_prefix(msg, "reject ") {
		cue = "bonk-metallic"
	} else if strings.contains(msg, "action-done") {
		cue = "pop"
	} else if strings.contains(msg, "Chat") {
		cue = "chirr"
	}
	if len(cue) > 0 && app.pref_audio_enabled && app.pref_volume > 0 {
		if len(app.audio_cue) > 0 { delete(app.audio_cue) }
		app.audio_cue = strings.clone(cue)
		app.audio_cue_seq += 1
		app.audio_events += 1
	}
}

app_list_add_hot :: proc(app: ^UI_App, r: Rect, kind: Hot_Kind, a: int = 0, b: int = 0, label: string = "", c: int = 0) {
	if kind == .None || rect_empty(r) { return }
	append(&app.hots, Hot_Region{rect = r, kind = kind, a = a, b = b, c = c, label = label})
}

app_list_clear :: proc(app: ^UI_App) {
	clear(&app.hots)
}
