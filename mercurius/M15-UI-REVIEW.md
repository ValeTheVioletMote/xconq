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
  hex selection outline, and matching hex center/picking/pan/zoom/clamp math;
  fog/visibility, side/selected-unit/actions/sides/notices panels, and
  status/footer follow classic layout.
- Dialogs dim the scene and keep controls inside their panel.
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
