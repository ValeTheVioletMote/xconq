# M15 Native UI visual/interaction review notes

Date: 2026-12-27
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
  marquee and places its health bar beneath that sprite; nested cargo uses the
  classic grouping box with split transport/occupant grid. Regression coverage:
  `m17_intro_nested_infantry_autostart_selection_and_move`
  (sync/incremental startup, real pointer select/cycle/move); refreshed
  M15/P6 snapshot hashes and M15 flow golden.

## Classic legibility, nested visuals, build commands, auto-next, and damage feedback follow-up

- Replaced fractional stroke text with embedded classic `images/font.bmp`
  7x15 bitmap masks and integer scaling, retuned setup/game/dialog layouts for
  960x600 and 640x480, and removed the extra font edge/shadow pass so glyphs
  render as crisp single-copy pixels with no reflected duplicate underneath.
- Map rendering builds the transport/occupant sprite tree, draws the classic
  grouping box with transport upper-left half and occupant grid (visible at tile
  44 and tile 24), exposes `complete`/`cp`/`cp_max` on `UI_Unit_Sprite`, and
  draws construction border/fill/stipple on incomplete units. Transient combat
  blasts render `blasts.imf` assets with deterministic spatter fallback and TTL
  fade, excluded from saves/dumps/checksums; blasts now play sequentially
  (miss/hit/kill ~0.4s, nuke ~0.8s) so attack and counterattack damage feedback
  read as distinct timed beats.
- Map magnification defaults to classic Tk power 8 (44x48 cells, 32px unit
  icons), with historical best-size asset selection so terrain uses native
  44x48 sprites instead of downscaled 64x64 tile textures; the native preview
  framebuffer is 1280x800 for a higher-resolution overall presentation.
- Sidebar actions/offers now render as a 24px icon grid rather than cramped
  text: build/develop/change/create buttons show original unit sprites,
  orders/offers use compact pictograms, and hover shows full action help text.
  The clickable unit-type list also prefixes each row with its unit sprite, and
  build choices show unit icons.
- Log history merges engine notices and UI statuses in chronological order,
  clears stale lines on new/load games, and fixes compact scroll buttons/thumb
  plus expanded-log wheel direction so scrolling up reveals older lines.
- Intro AI side 2 scheduling was fixed in setup configuration, town Build
  control/menu/unit-type clicks use authoritative engine build APIs, map clicks
  use `runtime_ui_click_cell` (`advance_into_cell` order), and selection
  auto-next uses `runtime_ui_autonext_unit`.
- Regression coverage: `m17_intro_build_control_nested_autonext_and_blast_feedback`
  verifies intro AI setup, nested sprite grouping, authoritative town Build
  ordering, auto-next refresh, chronological log scrolling, and blast TTL
  cleanup; refreshed M15/P6 snapshot hashes and mouse-matrix expectations.
  Remaining manual checks are unchanged: physical desktop IME/DPI/visual/
  hardware-cursor sign-off, Windows package smoke, and internet-facing TLS
  deployment.

## System font, icon controls, build palette, directional cursors, and combat sync follow-up

- Text now renders with the host system TrueType UI face (DejaVu Sans bundled
  into the AppImage, with classic `font.bmp` masks only as a fallback), cached
  and antialiased through a small stb_truetype bridge. Compact log, selected-unit
  card, side list, unit list, and button centering were retuned so glyphs are
  readable instead of cramped/cropped, and duplicate/shadow pixels are gone.
- The entire left control strip is now a vertical icon bar (survey/move,
  build, research, attack, return, sleep, wake, reserve, delay, zoom, iso,
  grid, recenter) with hover tooltips preserved.
- Build mode renders a dedicated palette with each legal unit's sprite, name,
  and authoritative CP/ACP/material cost; clicking a row queues construction at
  the builder cell directly. Raw `create-in`/`create-at` offer clicks route to
  this palette, and structured action dialog titles are human-readable.
- Map panning (drag or edge autoscroll) reports eight directional cursor arrows
  matching the active movement vector instead of a static four-way move cursor.
- Combat/capture blasts now hold a deep-copied pre-action projection while the
  sequential blast queue plays, then swap to the final authoritative projection
  when the queue drains; successful captures emit a timed hit beat. This keeps
  unit removal and town-capture position changes synchronized with blood spray.
- Refreshed M15/P6 golden snapshot hashes; 46 UI tests pass, the full
  M0–M17/P5/P6 lane passes, and the AppImage (including bundled UI font)
  rebuilds/smoke-tests on the glibc 2.31 floor.

## Round-4 legibility, always-visible build list, offer icons, pan/blast, and selection follow-up

- Raised the system TrueType base size from 12px to 14px and retuned the
  right-panel card/side/unit/action/log sections at 960x600 and 1280x800 so the
  selected-unit card, build list (four visible rows at 960x600, seven at
  1280x800 with scroll arrows), material summary (header plus two rows), action
  grid, Offers row, and log stay inside their panels without touching borders.
- The unit-type/build list is always present on the right side: rows show unit
  sprites, names, and authoritative CP/ACP/material costs; legal rows for the
  selected builder are enabled and queue construction directly, while
  non-buildable rows for the selected target are dimmed/disabled.
- Offers now assign a distinct glyph to every GDL action (move, enter, attack,
  overrun, fire-at, fire-into, capture, detonate, produce, extract, transfer,
  develop, toolup, create-in, create-at, build, repair, disband, change-type,
  change-side, alter/add/remove terrain) instead of collapsing construction
  groups onto one Wrench icon.
- Damage blast sprites are bounded to `map_unit_size(tile)` and aligned to the
  actual displayed unit box (including isometric billboard offset); partial
  hits scale from half-unit upward, and kill/nuke events fill the unit's space
  without overflowing into neighboring cells.
- Drag panning now moves the map with the grabbed content; edge/autoscroll and
  keyboard vertical pan signs were corrected and directional cursor roles reuse
  the same vector convention.
- Clicking an already-selected sole unit toggles selection off (multi-unit
  stacks still cycle deterministically). Reserve/Delay labels/tooltips state
  skip-turn behavior and both advance selection to the next ready owned actor
  via `runtime_ui_unit_has_moves` plan-state checks.
- Dialog/layout fixes for 14px text: removed duplicate Actions/page-fraction
  overlap, moved Plan buttons below wrapped prompts, expanded Preferences and
  ActionArgs dialogs with 17px wrapped message spacing, separated file-dialog
  title/Up/Refresh/scroll controls and rows, shortened Design palette prompts,
  and kept submenus open when clicked after hover.
- Regression coverage: `m17_reserve_delay_selection_advance_and_distinct_offer_icons`
  (all 23 action glyphs unique, reserve/delay selection advancement) plus
  updated pointer/click-toggle assertions; 47 UI tests, P5/P6 matrices, full
  M0-M17 lane, refreshed M15/P6 snapshot hashes, and the packaged AppImage
  rebuild/smoke on the glibc 2.31 floor pass.


## Round-5 classic handles, single-attack click, allied stack grid, build counts, and crisp presentation

- Added centered authoritative display-handle helpers shared with classical
  `unit_handle` formatting (`m9_unit_handle_fields`, `m9_unit_handle_slot`,
  fog-safe `m9_unit_handle_from_view`, `runtime_ui_unit_handle`) and carried
  proper names onto `UI_Unit_Sprite`. Selected-unit card, hover tooltips,
  status/load messages, and notices now show faction-aware classic handles
  such as `your town Jinod`, `the independent town Vetpi`, and
  `your 2nd infantry` rather than raw `#id` or type-number text.
- Map unit-name labels are enabled by default and render the unit's proper
  name beside its cell (for example `Jinod`, `Vetpi`, `Lynug`), while unnamed
  units retain classic silent labels. Factions continue to be conveyed by
  emblem/color plus the handle wording in card/hover/status surfaces.
- Direct enemy map clicks now resolve capture-if-legal then a single `attack`
  and leave the actor in its cell with remaining ACP so it can disengage;
  explicit `Overrun` remains available in the action offers. Updated pointer
  and mouse-only matrix expectations to attack/action-done and verified the
  tank can move away after attacking.
- Top-level allied units sharing a non-town/non-transport cell are laid out
  in the historical shrinking stack grid (`map_stack_unit_width` /
  `map_top_level_unit_box`, 2x2 at half unit size, 4x4 at quarter size, etc.)
  rather than stacked invisibly in the same box.
- Unit/build rows show the completed count alongside parenthesized
  in-production counts (`infantry 2 (1)`), matching the classic count and
  incomplete columns in the compact sidebar.
- SDL preview presentation now uses strict `SDL_SCALEMODE_NEAREST` instead of
  PIXELART (which uses linear-filtered sampling on some backends), removing
  the fractional-scale blur/interpolated-colour look from map tiles and text.
- Regression coverage: new fixture `m17_ui_handles_stack.g` and test
  `m17_named_faction_handles_map_names_and_allied_stack_layout` verify own,
  independent, and enemy handles, fog-safe tooltip wording, sprite names, and
  distinct stack boxes; builder label and attack-disengage assertions added to
  existing pointer/intro tests. 48 UI tests, P5/P6 matrices, the full
  M0–M17 lane, refreshed M15/P6 golden hashes, and packaged AppImage
  rebuild/smoke on the glibc 2.31 floor pass.


## Round-6 map-label contrast, ranking score display, and post-game inspection

- Map unit names now use opaque white glyphs with an 8-neighbour black halo
  (`map_draw_unit_label`) instead of low-contrast translucent grey, keeping
  town/unit names readable over bright grass, water, and unit sprites; added a
  pixel contrast assertion to the handle/stack regression test.
- Side scores now follow classic `side_score_desc` semantics through
  authoritative engine helpers (`sc_side_score_desc`, `sc_side_score_summary`,
  `sc_side_primary_score`) surfaced as `UI_Side_Status.score_text`. Ranking
  scorekeepers such as `last-side-wins` report live unit point totals (for
  example `Last: 1`) in the sidebar, Scores dialog, and Game Over report
  instead of showing zero from the unused numeric counter.
- At game end, `projection_build` honors `view_sim.show_all` to reveal all
  terrain and synthesize complete authoritative unit views, matching classic
  `end_the_game` side display behavior. The Game Over dialog now labels its
  primary dismiss action `Continue`, shows the classic look-around hint, and
  allows wheel zooming and right-drag panning of the revealed post-game map.
- Regression coverage: `m17_game_over_reveals_map_and_all_units_for_inspection`,
  extended win/game-over score and Continue/zoom/pan assertions, and refreshed
  M15/P6 snapshot hashes; 49 UI tests, P5/P6 matrices, full M0–M17 lane, and
  packaged AppImage rebuild/smoke on the glibc 2.31 floor pass.


## Round-7 build-row mouse gestures and high-resolution hover preview

- Left-clicking a legal build-list unit row still queues one unit of
  production (`run = 1`); right-clicking now queues continuous production via
  authoritative engine construct-task semantics (`UI_BUILD_CONTINUOUS_RUN`,
  classic 99-unit run). Resuming an incomplete build appends a FIFO construct
  continuation behind the active Build task so production continues after
  completion without UI-side rule duplication.
- Hovering a build-list row now opens a panel with a fitted 48px unit icon
  (chosen through the asset fit path rather than the 13px row sprite), unit
  name, authoritative CP/ACP/material cost, and left-/right-click hints.
- Map left-click now always selects or cycles friendly units present in the
  clicked cell, even when adjacent to the previously selected unit; it no
  longer issues an implicit move/enter onto another own unit or transport.
  Right-click is the definitive always-move/enter/attack gesture onto the
  clicked cell, including friendly units and transports.
- Regression coverage: extended
  `m17_intro_build_control_nested_autonext_and_blast_feedback` verifies the
  single-unit run, real right-button pointer continuous run, status feedback,
  and rendered icon pixels in the hover panel. Pointer/mouse-only transport
  tests now assert left-click selects the adjacent barge while right-click
  enters it.
