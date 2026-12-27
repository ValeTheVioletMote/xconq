# M15 Native UI visual/interaction review notes

Date: 2026-12-26
Branch: `mercurius`

## Reviewed artifacts

- Setup screen at 960x600 and responsive 640x480:
  `out/mercurius/tmp/m15_gold_setup.ppm`,
  `out/mercurius/tmp/m15_gold_setup_640.ppm`.
- Classic top-down hex-grid duel game screen after select/move with grid and
  coordinates: `out/mercurius/tmp/m15_gold_game.ppm`.
- Scores data dialog: `out/mercurius/tmp/m15_gold_scores.ppm`.
- Optional isometric billboard view: `out/mercurius/tmp/m15_gold_iso.ppm`.
- Golden hashes: `mercurius/tests/golden/m15_ui_snapshots.sha256`.
- Scripted setup/action/save/load flow:
  `mercurius/tests/ui/m15_flow.ui` and
  `mercurius/tests/golden/m15_ui_flow.txt`.

## Visual checklist

- Classic dark blue-grey/amber palette and original IMF/GIF terrain, unit,
  flag and preview assets are used, including inline GDL `(imf ...)`
  definitions (for example stdunit `ko-town`/`ko-city`/`ko-airbase` and module
  terrain families). Unit sprites use historical `embed-at`/`embed-size`/
  `embed` metadata to composite side emblem flags (for example `s1`/`s2`) in
  the same upper-right/embedded positions as classic Xconq; sprites already
  embedding the matching emblem are not double-marked. Unknown/malformed assets
  still fall back safely without blacking out the map.
- Setup search, category selector, GDL genre group headers over historical
  base-module -> submodule ordering (base entry first, children indented),
  unfinished toggle, clipped preview, variants and map-size controls (value
  fields directly editable and adjacent to fine +/-1 and coarse +/-10 buttons),
  complete side/player rows with flags, scrollable multi-column faction/side
  library with per-panel scroll arrows, random Add Side,
  remove/exchange/role/advantage controls and Start Game fit within the canvas
  at 960x600 and 640x480; preview content is clipped to its panel. Selecting a
  module in the left list preserves that list's scroll position. Every
  non-world-size variant (custom named and system variants alike, including
  real-time) is rendered as a checkbox with its display label (for example
  `World Seen`, `Mostly Land`, `Last Side Wins`, `Galaxy Seen`, `Real Time`);
  world-size stays in the adjacent numeric controls. Defaults parse from the
  historical optional default atom (including `true` defaults) and toggling
  syncs runtime variant overrides/`selected_variants`; `ww2s-42` and the
  library corpus select without symbol-map ownership crashes.
- The CPU framebuffer texture uses pixel-art/nearest scaling in the SDL shell
  so bitmap text stays crisp instead of being blurred by linear filtering at
  fractional DPI/window scales.
- Game screen shows menu bar, clipped map viewport using historical pointy-top
  hex cells (width/height/chord spacing from the kernel cell tables) with
  hex-shaped terrain/overlay clipping, hex outline grid, hex feature boundaries,
  selected-sprite marquee/health bar, and matching hex center/picking/pan/zoom/
  clamp math;
  fog/visibility, side/selected-unit/actions/sides/notices panels, and
  status/footer follow classic layout.
- Modal dialogs dim the scene and keep controls inside their panel; the P6 design palette is intentionally non-modal and docked at the right edge so map painting remains clickable.
- Isometric mode uses diamond terrain tiles and upright (unskewed) billboard
  unit sprites; classic top-down hex remains the default and the classic/iso
  snapshot distinction is verified.

## Interaction/input checklist

- Mouse clicks dispatch through rendered hot regions for setup controls,
  menus/popups, dialogs, map units/cells, actions and End Turn.
- Keyboard shortcuts cover zoom/grid/coordinates/help/save/open/quit and
  setup navigation; text fields handle UTF-8 input, backspace/delete, IME
  edit/commit events and clipboard paste.
- DPI/pixel-size and letterbox mapping are covered by tests; out-of-bounds
  points are rejected.
- Save/open use the shared safe-root/atomic path helpers; traversal fails
  cleanly.
- Linux AppImage launch/game/headless UI smoke is automated on the dedicated
  glibc 2.31 packaging floor (Steam Deck compatible; bundled libSDL3 max
  GLIBC 2.29, AppImage runtime 2.14), including real headless Wayland
  (OpenGL/GLES presentation) and X11 software-framebuffer smoke. Physical
  desktop manual IME/DPI review and Windows package smoke remain explicitly
  tracked for the M16 release gate (Windows packaging remains deferred).

## Post-M16 playable UI additions (P0–P5)

- Added structured engine action offers/target mode, incremental AI busy state,
  action-argument pickers, research/doctrine/agreements/side/standing-orders
  dialogs, safe file browser and overwrite/load-error handling, persisted
  preferences, find/tooltip, full design palette/undo, and network host/join/
  lobby/chat/reconnect UI. Mouse clicks and keyboard shortcuts (F/A/G/C/Tab/
  Escape/F1/zoom) exercise the same controller paths; the structured replay
  lane requires no raw command syntax or path typing for core flows.
- Classic `sounds/*.aif` assets are decoded for optional cue playback with
  mute/volume preferences; physical speaker playback, real-desktop IME/DPI
  composition, and Windows package smoke remain manual/deferred review items.


## P6 mouse-driven GUI parity review

- Reviewed new P6 goldens under `mercurius/tests/golden/m15_ui_snapshots.sha256`:
  `p6_gold_panel_hover.ppm`, `p6_gold_menu_submenu.ppm`,
  `p6_gold_help.ppm`, `p6_gold_design_palette.ppm` plus refreshed classic
  setup/game/scores/iso hashes.
- Native game surface now includes the visible left control strip (mode, build,
  research, attack, return, sleep/wake, reserve, delay, zoom +/-, iso, grid,
  recenter), projected minimap with viewport outline, unit-type/material pane,
  paged dynamic action panel with Hide/Prev/Next, hover/disabled-reason
  tooltips, edge autoscroll and SDL cursor roles.
- Menu model/rendering supports check/radio indicators, engine-derived disabled
  states, hover highlight, and Weather/Meridian Interval/Plan Type/Give Unit/
  Help topic submenus. All dialogs/menus/setup/file-browser paths were exercised
  through synthesized pointer events, including double-click module start,
  manual rename, file directory/up/refresh, scrollbar arrows, steppers, Help
  topic links, Research/Rest/Close, and GameOver actions.
- Design palette is docked/non-modal and supports left-drag painting and
  right-click erase/alternate tools. Packaged AppImage smoke now includes
  pointer menu/zoom/build events alongside X11/Wayland headless presentation.
- Remaining manual checks: physical desktop IME/DPI/visual/hardware-cursor
  sign-off, Windows package smoke (deferred), and internet-facing TLS
  deployment. All M0–M16 historical parity/corpus budgets remain unchanged and
  green; P6 adds deterministic dual-run mouse replay and frame/leak guardrails.


## Log, nesting, marquee, and health-bar follow-up

- Notice/log lines now word-wrap in the compact panel and in an expanded modal
  viewer (`Expand`, scrollbar/wheel, Copy/Select All, mouse drag selection,
  Ctrl+C/Ctrl+A; copy output reaches the SDL clipboard in the native shell).
- Map rendering and selected-unit details distinguish units inside transports
  (`IN` badge/inset sprite plus `inside #id` details) from transports carrying
  cargo (`+N` badge/cargo details), including network projection snapshots.
- Selection now uses the classic animated black-background/white-dashed
  marquee, and the selected unit displays a color-coded health bar both in the
  unit card and beneath its map sprite.

## Intro startup/selection regression follow-up

- Interactive UI starts keep classic Tk autofinish on human sides and auto-
  select the authoritative next ready actor through engine UI APIs. A fresh
  `intro` game therefore advances setup turns to turn 4 with the completed 1st
  infantry selected inside Jinod, moves on the first destination click, and
  auto-ends the turn once its ACP is spent.
- Stack clicks prioritize the engine's ready actor (the nested infantry)
  instead of the immobile town, cycle deterministically on repeated clicks,
  and no longer issue a redundant Enter order into the transport already
  carrying the selected unit.
- Classic map selection frames only the selected sprite with the animated
  marquee and places its health bar beneath that sprite; nested cargo keeps a
  muted IN badge/inset sprite so town and occupant no longer read as jointly
  selected. Regression coverage: `m17_intro_nested_infantry_autostart_selection_and_move`
  (sync/incremental startup, real pointer select/cycle/move); refreshed
  M15/P6 snapshot hashes and M15 flow golden.
