package ui

// Classic top-level menu structure and shortcut action model. Menu entries are
// presentation metadata; enabled state and actions are resolved by the
// headless app/engine controller.

Menu_Action :: enum u8 {
	None,
	NewGame,
	Open,
	Chat,
	Save,
	SaveAs,
	Preferences,
	NetHost,
	NetJoin,
	NetLobby,
	NetReconnect,
	NetDisconnect,
	DesignMode,
	DesignPalette,
	DesignUndo,
	Quit,
	FindUnit,
	Closeup,
	Return,
	Wake,
	Sleep,
	Reserve,
	Idle,
	Delay,
	AttackMode,
	Embark,
	Disembark,
	Produce,
	Develop,
	Toolup,
	Build,
	Repair,
	ChangeType,
	Plan,
	Doctrine,
	Agreement,
	Tasks,
	StandingOrders,
	SideControls,
	Agreements,
	Research,
	MoveMode,
	SurveyMode,
	Scores,
	ResearchReport,
	Recenter,
	Closer,
	Farther,
	Grid,
	Coordinates,
	ShowAll,
	ZoomIn,
	ZoomOut,
	ResetZoom,
	Power,
	Coverage,
	Elevations,
	Lighting,
	People,
	Control,
	Temperature,
	Winds,
	Clouds,
	UnitNames,
	FeatureNames,
	FeatureBoundaries,
	Meridians,
	MeridianInterval,
	ContourInterval,
	AiInfo,
	Isometric,
	HelpKeys,
	HelpMouse,
	HelpSetup,
	HelpDesign,
	HelpKeyboard,
	About,
	WeatherSubmenu,
	MeridianIntervalSubmenu,
	PlanTypeSubmenu,
	GiveUnitSubmenu,
	Meridian15,
	Meridian30,
	Meridian60,
	Meridian120,
	Meridian300,
	Meridian600,
	PlanNone,
	PlanPassive,
	PlanDefensive,
	PlanExploratory,
	PlanOffensive,
	PlanImproving,
}

MenuItem :: struct {
	label:    string,
	action:   Menu_Action,
	shortcut: string,
}

CLASSIC_MENU_TITLES := [9]string{
	"File", "Edit", "Find", "Orders", "More Orders", "Side", "Windows", "View", "Help",
}

MENU_FILE := [12]MenuItem{
	{"New Game", .NewGame, ""},
	{"Open...", .Open, "Ctrl+O"},
	{"Chat...", .Chat, ""},
	{"Host Game...", .NetHost, ""},
	{"Join Game...", .NetJoin, ""},
	{"Network Lobby...", .NetLobby, ""},
	{"Reconnect", .NetReconnect, ""},
	{"Disconnect", .NetDisconnect, ""},
	{"Save", .Save, "Ctrl+S"},
	{"Save As...", .SaveAs, "Ctrl+Shift+S"},
	{"Preferences...", .Preferences, ""},
	{"Quit", .Quit, "Ctrl+Q"},
}
MENU_EDIT := [4]MenuItem{
	{"Preferences...", .Preferences, ""},
	{"Design Mode", .DesignMode, ""},
	{"Design Palette", .DesignPalette, ""},
	{"Undo Design Edit", .DesignUndo, ""},
}
MENU_FIND := [2]MenuItem{
	{"Find Unit...", .FindUnit, ""},
	{"Closeup", .Closeup, ""},
}
MENU_ORDERS := [10]MenuItem{
	{"Return", .Return, ""},
	{"Wake", .Wake, ""},
	{"Sleep", .Sleep, ""},
	{"Reserve", .Reserve, ""},
	{"Idle", .Idle, ""},
	{"Delay", .Delay, ""},
	{"Attack Mode", .AttackMode, ""},
	{"Embark", .Embark, ""},
	{"Disembark", .Disembark, ""},
	{"Tasks...", .Tasks, ""},
}
MENU_MORE_ORDERS := [13]MenuItem{
	{"Produce", .Produce, ""},
	{"Develop", .Develop, ""},
	{"Toolup", .Toolup, ""},
	{"Build", .Build, ""},
	{"Repair", .Repair, ""},
	{"Change Type", .ChangeType, ""},
	{"Plan", .Plan, ""},
	{"Plan Type", .PlanTypeSubmenu, ""},
	{"Tasks", .Tasks, ""},
	{"Standing Orders", .StandingOrders, ""},
	{"Doctrine", .Doctrine, ""},
	{"Agreement", .Agreement, ""},
	{"Give Unit", .GiveUnitSubmenu, ""},
}
MENU_SIDE := [7]MenuItem{
	{"Research...", .Research, ""},
	{"Move Mode", .MoveMode, "Z"},
	{"Survey Mode", .SurveyMode, "Z"},
	{"Scores...", .Scores, ""},
	{"Research Summary", .ResearchReport, ""},
	{"Side Controls...", .SideControls, ""},
	{"Agreements...", .Agreements, ""},
}
MENU_WINDOWS := [3]MenuItem{
	{"Closeup", .Closeup, ""},
	{"Scores", .Scores, ""},
	{"Research", .ResearchReport, ""},
}
MENU_VIEW := [22]MenuItem{
	{"Recenter", .Recenter, ""},
	{"Closer", .Closer, "+"},
	{"Farther", .Farther, "-"},
	{"Reset Zoom", .ResetZoom, "0"},
	{"Show All", .ShowAll, ""},
	{"Grid", .Grid, "G"},
	{"Coordinates", .Coordinates, "C"},
	{"Power", .Power, ""},
	{"Coverage", .Coverage, ""},
	{"Elevations", .Elevations, ""},
	{"Day/Night", .Lighting, ""},
	{"People", .People, ""},
	{"Control", .Control, ""},
	{"Weather", .WeatherSubmenu, ""},
	{"Unit Names", .UnitNames, ""},
	{"Feature Names", .FeatureNames, ""},
	{"Feature Boundaries", .FeatureBoundaries, ""},
	{"Meridians", .Meridians, ""},
	{"Meridian Interval", .MeridianIntervalSubmenu, ""},
	{"Contour Interval", .ContourInterval, ""},
	{"AI Info", .AiInfo, ""},
	{"Isometric View", .Isometric, ""},
}
MENU_HELP := [6]MenuItem{
	{"Quick Help", .HelpKeys, "F1"},
	{"Mouse Controls", .HelpMouse, ""},
	{"Setup & Files", .HelpSetup, ""},
	{"Design Mode", .HelpDesign, ""},
	{"Keyboard", .HelpKeyboard, ""},
	{"About", .About, ""},
}

MENU_WEATHER := [3]MenuItem{
	{"Temperature", .Temperature, ""},
	{"Winds", .Winds, ""},
	{"Clouds", .Clouds, ""},
}
MENU_MERIDIAN := [6]MenuItem{
	{"15 min", .Meridian15, ""},
	{"30 min", .Meridian30, ""},
	{"1 deg", .Meridian60, ""},
	{"2 deg", .Meridian120, ""},
	{"5 deg", .Meridian300, ""},
	{"10 deg", .Meridian600, ""},
}
MENU_PLAN_TYPES := [6]MenuItem{
	{"None", .PlanNone, ""},
	{"Passive", .PlanPassive, ""},
	{"Defensive", .PlanDefensive, ""},
	{"Exploratory", .PlanExploratory, ""},
	{"Offensive", .PlanOffensive, ""},
	{"Improving", .PlanImproving, ""},
}

Menu_Item_Kind :: enum u8 { Command, Check, Radio, Submenu }

menu_item_kind :: proc(action: Menu_Action) -> Menu_Item_Kind {
	#partial switch action {
	case .WeatherSubmenu, .MeridianIntervalSubmenu, .PlanTypeSubmenu, .GiveUnitSubmenu:
		return .Submenu
	case .ShowAll, .Grid, .Coordinates, .Power, .Coverage, .Elevations, .Lighting,
	     .People, .Control, .Temperature, .Winds, .Clouds, .UnitNames,
	     .FeatureNames, .FeatureBoundaries, .Meridians, .AiInfo, .Isometric,
	     .DesignMode, .AttackMode:
		return .Check
	case .MoveMode, .SurveyMode, .Meridian15, .Meridian30, .Meridian60, .Meridian120,
	     .Meridian300, .Meridian600, .PlanNone, .PlanPassive, .PlanDefensive,
	     .PlanExploratory, .PlanOffensive, .PlanImproving:
		return .Radio
	}
	return .Command
}

menu_submenu_items :: proc(action: Menu_Action) -> []MenuItem {
	#partial switch action {
	case .WeatherSubmenu: return MENU_WEATHER[:]
	case .MeridianIntervalSubmenu: return MENU_MERIDIAN[:]
	case .PlanTypeSubmenu: return MENU_PLAN_TYPES[:]
	}
	return nil
}

menu_items :: proc(menu_idx: int) -> []MenuItem {
	switch menu_idx {
	case 0: return MENU_FILE[:]
	case 1: return MENU_EDIT[:]
	case 2: return MENU_FIND[:]
	case 3: return MENU_ORDERS[:]
	case 4: return MENU_MORE_ORDERS[:]
	case 5: return MENU_SIDE[:]
	case 6: return MENU_WINDOWS[:]
	case 7: return MENU_VIEW[:]
	case 8: return MENU_HELP[:]
	}
	return nil
}

menu_index_for_action :: proc(action: Menu_Action) -> (int, int) {
	for mi := 0; mi < len(CLASSIC_MENU_TITLES); mi += 1 {
		items := menu_items(mi)
		for ii := 0; ii < len(items); ii += 1 {
			if items[ii].action == action { return mi, ii }
		}
	}
	return -1, -1
}

// Shortcut lookup for printable lowercase keys and special keys.
Shortcut_Result :: struct {
	action: Menu_Action,
	ok:     bool,
}

shortcut_action_for_key :: proc(key: Key_Code, ctrl, shift: bool) -> Shortcut_Result {
	if ctrl {
		#partial switch key {
		case .S:
			if shift { return Shortcut_Result{.SaveAs, true} }
			return Shortcut_Result{.Save, true}
		case .O: return {.Open, true}
		case .Q: return {.Quit, true}
		}
		return {.None, false}
	}
	if shift { return {.None, false} }
	#partial switch key {
	case .Plus, .Equal: return {.ZoomIn, true}
	case .Minus: return {.ZoomOut, true}
	case .Digit0: return {.ResetZoom, true}
	case .G: return {.Grid, true}
	case .C: return {.Coordinates, true}
	case .F1: return {.HelpKeys, true}
	}
	return {.None, false}
}
