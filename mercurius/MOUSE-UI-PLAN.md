# Mouse-driven GUI parity plan

Date: 2026-12-26
Branch: `mercurius`
Status: complete (P6.0–P6.4 implemented and verified; manual desktop/IME/DPI/cursor and deferred Windows/TLS notes remain).

## Why this plan is needed

The structured UI/engine surface is present, but real mouse interaction in the
native window is still far below the historical Tcl/Tk, SDL, and X11 interfaces.
The immediate symptom is concrete and reproducible from code inspection:

- `mercurius/ui/game_screen.odin::game_screen_draw` draws the map but never adds
  a `.GameMap` hot region. `mercurius/ui/app.odin::app_handle_click` only calls
  `app_game_map_click` from a `.GameMap` hot region, so a real SDL mouse click on
  the map hits nothing. Existing tests hide this because they call
  `ui_app_click_cell` directly, bypassing the event/hot-region path.
- `app_handle_event` treats every button-2/3 press as the start of a drag pan
  and returns before click handling; there is no click-vs-drag threshold, so
  right-click-to-move/attack (a core classic gesture) can never fire.
- Map selection currently treats any visible unit as selectable, including
  enemy views, instead of the classic “current unit is one you control” rule;
  clicking an enemy while owning a selected unit should resolve attack/enter/
  overrun/etc. through the engine.
- The game screen has no on-screen control panel for survey/move mode, zoom
  buttons, build/research/unit-action buttons, isometric toggle, map-view
  toggles, minimap/world map, unit-type list, or scrollbars. Only the menu bar,
  End Turn, a text action list, and a small design strip are clickable.
- The design palette is modal, so clicking the map to paint while the palette is
  open is blocked by the dialog hit-test path.

## Historical mouse surface (audited)

Sources inspected (read-only historical trees):

- `doc/xconq.texi` — Modes, Map Windows, Map Panes, Scrolling Maps, Game
  Window, Construction Window, Preferences, Help.
- `tcltk/tkconq.tcl` — `fill_in_button_box`, `create_map_menus`,
  `make_normal_bindings`, `select_unit_type`, setup/player/network/preferences/
  research/find/scores/help/design dialogs.
- `tcltk/tkmap.c` — `handle_mouse_down`, `move_look`,
  `move_the_selected_unit`, `handle_designer_mouse_down`, autoscroll.
- `sdl/sdlmain.cc`, `sdl/sdlscreen.cc`, `sdl/sdluact.cc` — panel clicks,
  clickable minimap, mouseover pane, cursor changes, dynamic unit-action
  buttons, side-research buttons, action-panel paging/hiding, panel grips.
- `x11/xmap.c` — control panel toggles, zoom buttons, map view flags, unit-list
  buttons, panning/minimap controls.

Original player-visible mouse capabilities to preserve or deliberately adapt:

| Area | Original mouse behavior |
|---|---|
| Map selection/movement | Survey mode: left-click selects your unit / clears otherwise; right-click moves selected unit. Move mode: left-click selects/cycles friendly units on the clicked cell and otherwise resolves move/attack/enter through engine rules; right-click always resolves move/enter/attack on the clicked cell, including friendly units/transports. Clicks also set view focus. |
| Map feedback | Mouseover pane describes cell/unit/terrain; cursor changes to attack/build/move cursors when applicable; map auto-scrolls when pointer nears edges. |
| World map | Clicking the minimap/world-map pane recenters the main map; outline shows current viewport. |
| Map control buttons | Survey/Move toggle, Build (`produce-unit`), Return, Sleep, Reserve/Skip, Delay, Zoom In/Closer, Zoom Out/Farther, Isometric/Overhead toggle (and disabled rotate buttons). X11 also exposes map-view toggles: terrain/grid/names/people/control/elevation/temperature/clouds/winds/coverage/all/meridians. |
| Dynamic unit actions | SDL bottom panel generates clickable buttons for Delay, Skip/Reserve, Sleep, Wake, R&D topics, Auto R&D, Construct type buttons, Develop types, Change Type types, with Prev/Next/Hide paging; side research panel has topic buttons. |
| Unit type list | Right-side list of available unit types with counts/material supply/prod/capacity; clicking a type selects it for construction/change-type (Tcl/Tk `select_unit_type`). |
| Menus | Original menu bars are mouse navigable with command/check/radio states, disabled entries, and submenus: File, Edit, Find, Orders, More Orders (Plan Type/Give Unit submenus), Side (AI submenu), Windows, View (Weather/Meridian Interval submenus and view checkmarks), Help (topic entries). |
| Dialogs/windows | Clickable research topic list plus Research/Rest/Close; preferences tabs/checkboxes/menus; file open/save browser; help topic list and clickable cross-links; scores/history text; construction window unit/type lists and Construct/Research; game-over dialog; design palette/tool palette with click/drag painting on map. |
| Setup | Single-click module/side/variant controls, double-click module to start, category/world-size/real-time dialogs, side name/emblem selection and rename, Add/Remove/Exchange/AI buttons, Open/Connect/Host/Join/Quit/Help actions. |
| Scrolling/input | List/text scrollbars and wheel scrolling, text-field click focus/caret, wheel zoom over map in our implementation. |

## Current gaps and mapping to our code

| Capability | Current state in Mercurius | Gap / work |
|---|---|---|
| Layer1 map click | `game_screen_draw` lacks `.GameMap` hot region; tests bypass real event path | Register map hot region, validate real `Mouse_Down/Up` path, keep dialog/menu/panel precedence |
| Right-click move/attack | Button 2/3 always starts drag pan | Distinguish click vs drag threshold; implement classic click semantics and retain middle/right drag pan as an extra |
| Survey/Move modes | No mode state; hybrid click behavior; enemy views selectable | Add `Game_Input_Mode` (Survey/Move), default Move matching SDL; own-unit selection; enemy click resolves target action |
| On-screen buttons | Only End Turn + text action list; no zoom/build/mode/iso buttons | Add classic button strip/control panel with legal-state disabling and engine dispatch |
| Minimap/world map | Absent | Render projected world overview + viewport outline; click/drag recenter |
| Dynamic unit actions | Text action list only | Add generated action buttons for build/develop/change-type/research/delay/skip/sleep/wake with paging/hide |
| Unit type list / side list | Absent or static text | Add clickable unit-type list with counts/material columns via engine query APIs; enrich side progress display |
| Menus | Flat command lists, no check/radio/disabled/submenus | Extend menu model/rendering/input with states, submenus, weather/plan/give/help submenus |
| Hover/cursor | Map cell tooltip only; no button hover help or cursor changes | Add mouseover help line for every control/cell/unit; attack/move/build cursor feedback where platform allows |
| Autoscroll | Drag pan only | Add edge autoscroll while in map area, respecting settings/weak machines |
| Design painting | Modal palette blocks map clicks; no drag-paint | Make palette non-modal/docked or pass map clicks through; support click-drag painting/erase like original |
| Setup mouse | Inline buttons work; no setup Open/Host/Help/Quit/double-click; rename is random only | Add setup menu/buttons, double-click module start (Event needs `clicks`), manual side rename/emblem flows |
| Dialogs | Many list/button dialogs clickable; numeric inputs keyboard-oriented; no dialog scrollbars | Add click focus/caret, steppers for numeric entry, scrollbar thumbs/arrows, research Rest/Close buttons, preference tabbed controls, file browser navigation, help link clicks |
| Scrolling | Wheel works for notices/files/ActionArgs/setup; no visible draggable scrollbars | Add clickable scrollbar tracks/thumbs/pages to notices, file lists, choice lists, setup lists, help/scores |
| Tests | `ui_app_click_cell` direct helpers mask hit-test bugs | Add real pointer-event tests at screen coordinates, hover/click matrix, mouse-only script replay, golden snapshot review |

## Implementation plan

### P6.0 — Real pointer pipeline and core map interaction (first slice)

1. Register `.GameMap` hot region for the visible map rect in
   `game_screen_draw`, clipped/ordered so panel and modal controls still win.
2. Extend `ui.Event` with click count (from SDL `MouseButtonEvent.clicks`) and
   preserve single-click API compatibility. Track press position/button and
   apply a small drag threshold before panning; middle/right drag pans only
   after threshold, while a click without drag dispatches map interaction.
3. Add `Game_Input_Mode` (`Survey`, `Move`, default `Move`) to game state and a
   visible toggle button/menu item/key `z`. Define click rules:
   - left click on a friendly-occupied cell selects/cycles own stack (no enemy
     selection by default) and never implicitly moves/enters;
   - move mode: left click on a non-friendly cell resolves move/attack/enter/etc.
     for selected own unit through engine `runtime_ui_resolve_target` /
     structured action execution; right click always resolves move/enter/attack
     on any clicked cell/unit, including friendly transports;
   - survey mode: left click selects own unit or clears selection; right click
     resolves move/attack/enter etc.;
   - clicking visible enemy/transport with a selected own unit prefers engine
     target resolution over selecting the enemy view;
   - empty click with no selection reports cell/status without mutating state.
4. Preserve `ui_app_click_cell` for script/tests but make it route through the
   same map-click function and add tests that compute canvas pixel coordinates
   with `map_view_cell_screen`/iso mapping and send real `Mouse_Move`,
   `Mouse_Down`, `Mouse_Up` events (asserting selection, move, attack, right
   click, cancelled drag, and target previews).
5. Acceptance: player can select a unit by clicking it in the native window,
   left/right-click a destination to move, click an enemy to attack, and drag
   middle/right to pan without firing an accidental move.

### P6.1 — Visible map controls, zoom/build buttons, minimap

1. Add a classic control strip/button box (reusing `bitmaps/*.b` icon shapes
   where practical, with text fallback) containing Survey/Move, Zoom Out,
   Zoom In, Iso/Overhead, Grid, Recenter, and End Turn; expose the remaining map
   view toggles from a compact View popup/panel matching X11/Tcl/Tk flags
   (Coverage, Elevations, Lighting, People, Control, Temperature, Winds,
   Clouds, Unit Names, Feature Names/Boundaries, Meridians, Show All, AI Info).
2. Add Build, Research, Return, Sleep/Wake, Reserve/Skip, Delay, Attack/More
   actions as mouse buttons wired to the existing structured engine APIs and
   wizards; disable buttons when the selected unit/action is illegal. Do not
   duplicate rule checks in UI code.
3. Add a world-map/minimap pane rendering the projected world and viewport
   outline; click (and drag) recenters/clamps the main map. Keep it clipped and
   hidden/optional in small windows.
4. Add edge autoscroll and hover feedback for map cells/units; expose cursor
   role (survey/move/attack/build) to the SDL shell using SDL3 system cursors
   or classic bitmap cursors.
5. Acceptance: zoom/build/research/mode/iso/grid/recenter buttons are clickable
   and update authoritative UI/engine state; minimap click recenters; no
   dead/incorrectly enabled buttons.

### P6.2 — Dynamic unit action panel, unit-type list, and build/research menus

1. Add paged dynamic action buttons derived from engine offers/choice APIs:
   Delay, Skip/Reserve, Sleep, Wake, research topics, Auto R&D if supported,
   Construct type buttons, Develop types, Change Type types, Prev/Next/Hide.
2. Add clickable unit-type list pane with owned counts and material/supply/
   production columns from engine queries; clicking a type performs the
   original `select_unit_type` behavior (choose build/change-type subject to
   engine legality), or opens the structured picker when a cell/extra argument
   is needed.
3. Add explicit Research dialog buttons (Research, Rest/None, Close) and topic
   list selection; ensure all existing action wizards have mouse-selectable
   choices and numeric steppers so no keyboard-only step is required.
4. Extend `ui-script` with pointer commands (`mouse-click`, `mouse-move`,
   `mouse-down/up`, `mouse-drag`, `mouse-wheel`) so a mouse-only playthrough
   can be replayed deterministically without `click-cell` shortcuts.
5. Acceptance: a mouse-only player can select a builder, open Build, choose a
   unit type from a list/icon button, place/execute it, choose research, and
   page/hide action buttons; parity tests assert engine state matches scripted
   commands.

### P6.3 — Menus, dialogs, setup, and scrolling mouse completeness

1. Upgrade menu model/rendering/input: check/radio indicators, disabled states
   derived from engine/UI state, hover highlighting, submenus for Weather,
   Meridian Interval, Plan Type, Give Unit, and Help topics; ensure every menu
   action is clickable and mouse paths mirror keyboard shortcuts.
2. Make design palette non-modal or docked so map clicks/drags paint terrain/
   layers/features/units while the palette is open; support click-drag painting
   and right-click erase/alternate tool where the classic interface did.
3. Setup: add clickable Open/Preferences/Host/Join/Help/Quit actions (menu or
   top buttons), double-click module start using Event click count, manual
   side-name entry alongside Random/emblem selection, and clear disabled/
   hover feedback for all side/world/variant controls.
4. Dialogs: clickable text-field focus/caret/selection; scrollbar thumbs/pages
   for notices, file browser, action choices, help/scores, setup lists; file
   browser parent/refresh navigation; tabbed/checkbox Preferences (map view
   options, fonts/files/imagery/network) persisted safely; Help topic list and
   clickable cross-links; GameOver New Game/Setup/Quit buttons.
5. Mouseover/help: general hover description for every button/menu item/map
   object in a dedicated mouseover/status area, with tooltip fallback; show
   disabled reasons.
6. Acceptance: all dialogs and menus are operable by mouse alone; setup can be
   completed and a saved game opened without typing a path; no modal surface
   traps the map when design mode is active.

### P6.4 — Verification, snapshots, and package gate

1. Add real pointer-event tests (not `ui_app_click_cell`) for every map action,
   drag threshold, minimap, buttons, menus/submenus, double-click setup,
   scrollbars, text focus, design click-drag, and mouse-only playthrough over
   duel/fantasy/galaxy/ww2s-42 plus combat/transport/economy/research fixtures.
2. Add hit-test matrix tests: render framebuffer, find each visible clickable
   `Hot_Region`, synthesize pointer clicks at its center, assert the intended
   action/status changes; assert disabled buttons are inert.
3. Extend deterministic `ui-script` mouse replay and compare dual-run outputs;
   add pointer/hover/button snapshots in the UI snapshot golden set after
   visual review.
4. Extend leak/frame checks for the new panels/minimap/autoscroll and keep weak-
   machine budgets; run packaged AppImage pointer/menu/zoom/build smoke under
   Xvfb/Wayland dummy.
5. Update `STATUS.md`, `PARITY.md`, `PERF.md`, `README.md`, `PLAYABLE-PLAN.md`,
   and `M15-UI-REVIEW.md` with the new mouse surface and remaining manual
   desktop/IME/DPI/cursor sign-off notes.

## Suggested first implementation chunk

Implement **P6.0** plus the minimal visible controls from **P6.1** first:
`.GameMap` hot region, click-vs-drag right/middle gesture handling, own-unit
selection/attack targeting, survey/move mode toggle, zoom +/- buttons, Build and
Research buttons, and real pointer-event regression tests. This directly fixes
the reported inability to click-select/move units and gives immediate parity
for the most-used original mouse controls before adding minimap/panels/menus.


## P6 completion notes (2026-12-27)

- **P6.0/P6.1 complete:** real `.GameMap` hot region and pointer click-vs-drag
  threshold, own-unit click selection/cycling, enemy/transport target
  resolution, Survey/Move modes (`Z` and visible button), left control strip,
  clickable minimap + viewport outline, edge autoscroll, hover tooltips/disabled
  reasons, and SDL cursor roles. Real pointer tests cover select/move/attack/
  right-click/drag-cancel.
- **P6.2 complete:** paged engine-derived dynamic action panel (orders, R&D,
  Auto R&D, Develop/Change Type/Make buttons, Hide/Prev/Next), clickable
  unit-type/material pane from new authoritative engine UI queries, explicit
  Research dialog topic/Rest/Research/Close controls, numeric steppers, and
  `ui-script` pointer commands including click counts and deterministic
  `mouse-hot`/`mouse-cell` helpers.
- **P6.3 complete:** menu check/radio/disabled states, Weather/Meridian/Plan
  Type/Give Unit/Help submenus, non-modal docked design palette with left-drag
  paint and right-click erase/alternate tools, setup Open/Prefs/Host/Join/Help/
  Quit header buttons, double-click module start, manual side rename, clickable
  file-browser directory/up/refresh + scroll arrows, Preferences map-view
  checkboxes, Help topic buttons/links, GameOver New Game/Setup/Quit buttons,
  and general mouseover descriptions.
- **P6.4 complete:** pointer hit-test matrix/disabled inertness tests,
  mouse-only deterministic playthrough over duel/fantasy/galaxy/ww2s-42 plus
  combat/transport/economy/research fixtures, dual-run `p6-mouse-matrix.sh`
  replay, refreshed M15/P6 snapshot hashes, P6 panel/minimap/autoscroll frame
  budget test, and packaged AppImage pointer/menu/zoom/build smoke.
- **Remaining manual/deferred notes:** physical desktop IME/DPI/visual/cursor
  sign-off, Windows package smoke (deferred by prior decision), and
  internet-facing TLS termination remain deployment/manual release notes.
