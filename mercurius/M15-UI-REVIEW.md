# M15 Native UI visual/interaction review notes

Date: 2026-12-26
Branch: `mercurius`

## Reviewed artifacts

- Setup screen at 960x600 and responsive 640x480:
  `out/mercurius/tmp/m15_gold_setup.ppm`,
  `out/mercurius/tmp/m15_gold_setup_640.ppm`.
- Classic top-down duel game screen after select/move with grid and coordinates:
  `out/mercurius/tmp/m15_gold_game.ppm`.
- Scores data dialog: `out/mercurius/tmp/m15_gold_scores.ppm`.
- Optional isometric billboard view: `out/mercurius/tmp/m15_gold_iso.ppm`.
- Golden hashes: `mercurius/tests/golden/m15_ui_snapshots.sha256`.
- Scripted setup/action/save/load flow:
  `mercurius/tests/ui/m15_flow.ui` and
  `mercurius/tests/golden/m15_ui_flow.txt`.

## Visual checklist

- Classic dark blue-grey/amber palette and original IMF/GIF terrain, unit,
  flag and preview assets are used; all unknown/malformed assets fall back
  safely without blacking out the map.
- Setup search, category selector, GDL genre group headers over historical
  base-module -> submodule ordering (base entry first, children indented),
  unfinished toggle, clipped preview, variants and map-size controls (value
  fields directly editable and adjacent to fine +/-1 and coarse +/-10 buttons),
  complete side/player rows with flags, scrollable multi-column faction/side
  library with per-panel scroll arrows, random Add Side,
  remove/exchange/role/advantage controls and Start Game fit within the canvas
  at 960x600 and 640x480; preview content is clipped to its panel. Selecting a
  module in the left list preserves that list's scroll position.
- The CPU framebuffer texture uses pixel-art/nearest scaling in the SDL shell
  so bitmap text stays crisp instead of being blurred by linear filtering at
  fractional DPI/window scales.
- Game screen shows menu bar, clipped map viewport, fog/visibility, selection
  outline, side/selected-unit/actions/sides/notices panels, and status/footer.
- Dialogs dim the scene and keep controls inside their panel.
- Isometric mode uses diamond terrain tiles and upright (unskewed) billboard
  unit sprites; classic top-down remains the default and its snapshots are
  unchanged.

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
