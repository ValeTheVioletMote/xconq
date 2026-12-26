package ui

import "core:fmt"
import "core:strings"

import "mercurius:engine"

// Native UI application controller shared by the SDL3 shell, headless UI
// script/snapshot tests, and golden-image render lanes.

UI_Screen :: enum u8 { Setup, Game }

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
	GameEndTurn,
	GameAction,
	GamePanelScrollUp,
	GamePanelScrollDown,
	DialogClose,
	DialogConfirm,
	PlanChoice,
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
}

Hot_Region :: struct {
	rect:  Rect,
	kind:  Hot_Kind,
	a, b:  int,
	label: string,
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
	viewer_side:    i32,
	selected_unit:  i32,
	attack_mode:    bool,
	selected_action: int, // index into candidates / armed action kind
	target_kind:     i32, // -1 inactive, else Action_Index
	targets:         []engine.UI_Target,
	action_offers:   []engine.UI_Action_Offer,
	offers_valid:    bool,
	status:         string, // owned
	save_path:      string, // owned
	log_lines:      [dynamic]string, // owned local log/status history
	mapview:        Map_View,
	options:        Map_Options,
	last_x:         i32,
	last_y:         i32,
	design_mode:    bool,
	design_terrain: int,
	design_unit:    int,
	design_place:   bool,
	// AI/claim display helpers
	last_result_success: bool,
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
	mouse_down:      bool,
	drag_pan:        bool,
	drag_last_x:     int,
	drag_last_y:     int,
	menu_open:       int,
	menu_hover:      int,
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
	file_entries: [dynamic]string,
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
	// Keep a bounded rolling status/log history.
	append(&g.log_lines, strings.clone(msg))
	if len(g.log_lines) > 200 {
		delete(g.log_lines[0])
		ordered_remove(&g.log_lines, 0)
	}
}

app_list_add_hot :: proc(app: ^UI_App, r: Rect, kind: Hot_Kind, a: int = 0, b: int = 0, label: string = "") {
	if kind == .None || rect_empty(r) { return }
	append(&app.hots, Hot_Region{rect = r, kind = kind, a = a, b = b, label = label})
}

app_list_clear :: proc(app: ^UI_App) {
	clear(&app.hots)
}
