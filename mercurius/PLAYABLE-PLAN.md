# Post-M16 playable-game roadmap

Date: 2026-12-26
Branch: `mercurius`
Status: complete — P0–P6 roadmaps implemented and verified by the
M0–M17 + P5/P6 lanes; M0–M16 remain the verified historical-parity baseline.
Manual physical-desktop sign-off, Windows packaging smoke, and internet-facing
TLS deployment remain explicitly tracked release notes. The post-P5 mouse-driven
GUI parity follow-up is complete and recorded in `mercurius/MOUSE-UI-PLAN.md`.

## Progress log

- **P0/P1 first slice complete (2026-12-26):**
  - Added structured engine UI APIs in `mercurius/engine/ui_api.odin`:
    `UI_Action_Offer`, structured action execution (`runtime_ui_execute_action`,
    `runtime_ui_execute_target_action`, `runtime_ui_end_turn`), target
    enumeration/resolution (`runtime_ui_action_targets`,
    `runtime_ui_resolve_target`) for Move/Enter/Attack/Capture/Overrun/Detonate,
    turn state (`runtime_ui_turn_state`), stack-at-cell/own-unit enumeration, and
    offer generation using visibility-filtered targets and authoritative
    action validation.
  - Refactored network command dispatch to share an authoritative parsed-command
    state executor, so UI structured actions and scripted commands use the same
    validation, logging, display lines, and post-action turn loop.
  - UI controller now caches action offers, arms target mode for unit/cell
    actions, highlights legal targets on classic/isometric maps, executes
    structured targets, supports Escape cancellation, end-turn through the
    structured API, game-over dialog detection, stack cycling on repeated cell
    clicks, Tab/Shift+Tab own-unit cycling with centering, and prevents stale
    selection when active side changes.
  - UI script grammar now supports semantic playability checks:
    `choose-action`, `target-cell`, `target-unit`, `assert-dialog`,
    `assert-status`, and structured `end-turn`; M17 CLI lane exercises move +
    end-turn.
  - Added leak-checked UI tests in `mercurius/ui/m17_test.odin` proving
    structured move parity with the legacy scripted command path, target-mode
    cancellation, structured end-turn progression, visible enemy attack target
    resolution/execution, transport-enter target resolution/execution, and
    unit cycling. M15 golden game/scores/iso hashes updated intentionally for
    the new action-list and help-footer text.

- **P1/P2/P3 interaction, pacing, and shell slice (2026-12-26):**
  - Refactored turn execution into bounded `runtime_run_turn_begin` /
    `runtime_turn_loop_step` stepping while preserving synchronous script/oracle
    parity; interactive UI can defer and tick the loop with a busy overlay and
    blocked input, and AI pacing is configurable.
  - Added generic engine action-argument choice/availability APIs plus a
    player-facing wizard (material/type/terrain/direction/side/unit lists,
    numeric input, cell collection) and wired order-menu build/economy actions
    through it.
  - Added research topic picker/summary, doctrine property editor, safe
    agreement title prompt, selected-unit supply/tooling/cargo/vision summary,
    and wheel-scrolling notice panel.
  - Added safe save-root file browser selection, functional persisted
    preferences (AI steps, autosave, audio flag, volume), autosave hook, and
    setup AI role cycling (mplayer/ai/none-CPU/human).
  - UI tests now cover incremental parity, economy wizards, research, file
    browser/preferences persistence, and setup AI roles; full M0–M17 lane and
    golden snapshots are green.

- **P1 follow-ups completed in the P2/P3 slices:** incremental/paced AI turn
  stepping with busy UI/resume, parameter pickers for materials/types/terrain/
  directions/sides/units/numbers, selected-unit supply/tooling/cargo/vision
  details, notice verbosity controls, game-over/new-game handoff, and safe
  save-root file browser all landed.

- **P2 structured orders/economy/plans/tasks/standing orders/agreements/doctrine
  slice complete (2026-12-26):**
  - Added `mercurius/engine/ui_commands_api.odin` wrapping unit orders,
    plans/tasks acquisition/release, side AI/trust/submit/draw/resign controls,
    standing orders, agreements, cell tooltip, and unit search through
    authoritative engine APIs.
  - UI order menu, Plan/Task picker, Standing Orders dialog/flow, Side Controls,
    Agreements editor, Doctrine editor, and scripted/UI tests cover
    extract/transfer/toolup/repair/change-type/change-side/terrain wizards,
    transport disembark, save-overwrite confirmation, and load-error state
    preservation. Added `mercurius/tests/fixtures/m17_terrain.g`.

- **P3 design/shell slice complete (2026-12-26):**
  - Expanded M14 design palette (`.Design`) with terrain/layer/feature/
    population/control/elevation/weather/material/place/teleport tools, unit
    edit actions, world resize confirm, map import/export confirm, and design
    undo.
  - Added save-browser overwrite confirmation, persisted preferences (AI pacing,
    autosave, audio flag/volume, window scale, notice verbosity), find-unit by
    id/name/type with centering, and hover cell tooltip rendered in the game
    screen.
  - Preview honors persisted window scale and enables network polling in
    interactive mode.

- **P4 playable network UI slice complete (2026-12-26):**
  - Added `mnet.Server_Handle`, `server_start_async`/`server_stop_async`, async
    accept, server chat transcript/header, and fixed `net_delta_encode`
    literal-scan progress plus allocator-safe async worker contexts.
  - Added `mercurius/ui/net_ui.odin` with host/join prompts, token/session
    prefs and resume-token persistence (`out/mercurius/ui_net.cfg`), lobby/side/
    AI controls, reconnect, shutdown, server-authoritative command submission,
    fog-filtered full/delta snapshot decoding, projection-based selection/move/
    tooltips, network chat, and `.NetLobby` dialog/menu actions.
  - UI loopback tests cover two-client host/join/lobby/play/chat/reconnect/
    shutdown and side-filtered fog snapshots with differing side views/deltas.

- **P5 playability acceptance and polish slice complete (2026-12-26):**
  - Added `m17_playable_matrix_representative_modules_save_load_and_game_over`
    covering `duel`, `fantasy`, `galaxy`, and `ww2s-42` structured move,
    save/load, end-turn, victory/game-over, and new-game handoff, plus targeted
    combat, transport, economy, research, terrain, doctrine, design, network,
    and audio tests.
  - Added `mercurius/scripts/playable-matrix.sh` and
    `mercurius/tests/ui/m17_playable_matrix.ui`: deterministic dual-run UI
    replay using only structured player commands (no raw `command` lines),
    fixture flows for combat/transport/economy/research/terrain/design/fog-
    weather, deterministic projection/weather snapshot comparison, audio asset
    decode smoke, and AI-active frame/leak checks.
  - Added classic audio asset playback: preview decodes the existing
    `sounds/*.aif` assets (uncompressed AIFF and AIFC MACE 3:1 "MAC3") to mono
    S16 at 22050 Hz with persisted mute/volume preferences, optional SDL audio
    initialization, and a headless `audio-probe` command; embedded audio work
    stays optional and headless/weak-machine paths skip device setup.
  - Updated `scripts/test.sh` and `scripts/package-inner.sh` with P5 matrix,
    audio-probe, and structured packaged UI smoke; docs updated in `PARITY.md`,
    `PERF.md`, `STATUS.md`, `MERCURIUS-PLAN.md`, and `README.md`.

### P5 remaining manual/deferred notes

- Windows package/launch/action smoke remains deferred by explicit decision;
  Odin sources stay portable and pass `check-portability.sh`.
- Physical desktop IME/DPI/visual manual sign-off remains manual; headless
  dummy, Xvfb X11, headless Wayland, and packaged Linux smoke pass.
- Internet-facing TLS termination remains a deployment note for loopback-proven
  server networking.

## Goal

Bridge the gap from the current verified engine + prototype UI to a game that a
new player can actually play end to end without a command-line prompt or hidden
command syntax.

The engine already owns the rules, AI, saves, networking, and design APIs.
The gap is primarily **interaction architecture, structured action offers,
turn/AI presentation, and player-facing dialogs**. This roadmap does not change
the historical oracle trees and does not duplicate rules in UI code.

## Playable definition of done

A player can launch the packaged application and complete a normal game loop:

1. Choose a module/scenario, configure sides and roles, and start.
2. See the map, active side/turn, readable unit/side/status information, and
   clear visibility/fog state.
3. Select own units (including stacks/transports), inspect details, and see
   legal actions with argument choices/target highlights.
4. Move, attack, capture, produce/build/develop, research, transport, change
   orders/plans, and alter terrain through UI controls rather than raw command
   strings.
5. End turn, see AI turns progress without freezing the window, and advance to
   the next human side.
6. Save/load through a file browser, see victory/loss/game-over state, and
   restart or return to setup.
7. Optionally host/join and play a synchronized network game from the UI.
8. Every state mutation still goes through the headless engine API; existing
   M0–M16 deterministic/oracle lanes remain green.

## Current gap audit

| Area | Current state | Gap blocking playability |
|---|---|---|
| Action discovery | `runtime_ui_action_candidates` in `mercurius/engine/ui_api.odin` calls `runtime_query_action` with zero-valued arguments and lists action names. | Parameterized actions are not offered with legal target/argument choices; legality and costs are not presented as player choices. |
| Action execution | `app_game_action_click` in `mercurius/ui/app.odin` directly handles only `none` and `disband`, arms attack mode for `attack`, and opens a raw `CommandPrompt` for every other action. | Players must know command names, argument order, unit IDs, material/terrain/type IDs, and syntax; most gameplay is still CLI-only. |
| Targeting | `app_game_map_click` supports select/move/attack plus minimal design paint/place. | No legal-move/path/range preview, no target highlighting, no cancel/back staging, no cell/unit tooltip, no overrun/fire/capture/detonate targeting flow, no multi-step battlefield actions. |
| Stacks/transports | `runtime_ui_unit_at_cell` returns one unit (own preferred). | No stack list/cycling, occupant/cargo inspection, boarding/unloading/transfer UI, or transport capacity/tooling presentation. |
| Turn/AI | `runtime_run_turn` runs a full synchronous loop and is invoked after every command through `runtime_net_execute_command`. | Large AI turns can block the UI; no busy/progress state, no per-turn pacing, no incremental turn stepping API, no active-side handoff/phase presentation. |
| Endgame | Engine tracks `endofgame`, victory, and scores. | No victory/loss/game-over modal, post-game summary, restart/new-game flow, or disabled-input state in UI. |
| Economy/research | Engine implements produce/extract/transfer/develop/toolup/create/build/repair/change-type and research. | Mostly raw command prompts; no legal material/type/unit choice lists, cost/shortfall display, research topic selector, or build queue/plan presentation. |
| Plans/doctrines/agreements | Plan picker dialog exists; orders menu maps to commands; doctrines/agreements open raw command prompts. | No structured plan/task/standing-order editor, doctrine editor, or agreement/side-management UI. |
| Save/load/preferences | Save/Open dialogs accept raw paths under save root; Preferences dialog is informational only. | No file browser/recent saves/autosave confirmation, no persisted settings (scale, pacing, notices, key bindings), and no recovery UX. |
| Setup | Setup ledger covers module/category/search/variants/world size/sides/roles/start. | Side roles are only human vs default mplayer; no AI type choice, scenario/map option refinements, or network lobby integration. |
| Network | Headless `xconq --server`/`client` fully implemented and tested. | UI has no connect/host/join/lobby/token/auth assignment, snapshot/delta rendering, chat, reconnect, or host controls. |
| Design mode | Only minimal terrain paint and unit placement palette in game screen. | M14 design API exposes full editing surface, but UI does not expose features/layers/resize/unit edits/import/export. |
| Presentation | Classic assets/hex rendering/menus/panels exist; notices/log show raw lines. | No context tooltips, minimap/overview, readable grouped notices, score/victory summary, audio (classic sound assets exist), or accessible keyboard focus model. |
| Tests | M15 UI flow/snapshot tests cover setup, clicks, save/open, dialogs, input edge cases. | No automated complete playthrough assertions (move/attack/turn/AI/build/victory) across representative modules, nor UI-level network/playability regression suite. |

Key implementation facts to build on:

- Engine-owned rule/action/query APIs already exist and should remain the
  single source of truth (`action_query`, `runtime_query_*`,
  `runtime_net_execute_command`, `design_api.odin`).
- `runtime_run_turn` is deterministic and oracle-matching; any incremental
  runner must wrap the same pass logic and preserve script/headless behavior.
- M15 UI has a bounded hot-region renderer and deterministic UI event/script
  harness, which can be extended for playable-flow regression tests.

## Milestones

Dependencies: P0 must land first; P1/P2 are the critical single-player path.
P3/P4 can proceed in parallel after P0 once core interaction contracts exist.

### P0 — Structured interaction and UI API foundation

- Define UI input modes/state machine (`Select`, `Target`, `Choose_Argument`,
  `Confirm`) and a single command executor boundary; remove raw CLI prompt as
  the normal path for core actions.
- Add engine UI offer API in `ui_api.odin`:
  - action offers with display label, argument slots, target mode, legality,
    result/reason, and relevant costs/requirements;
  - candidate enumerators for units, sides, materials, terrain/features,
    advances, and buildable/developable/toolup types filtered by legality;
  - unit tile/stack details, occupants/cargo, supply/tooling, visibility, and
    movement reachability/path previews.
- Extend deterministic UI script grammar with semantic operations
  (`select-unit`, `choose-action`, `choose-argument`, `target-cell`,
  `target-unit`, `end-turn`, `wait-ai`, `assert-dialog`, `assert-status`) while
  preserving existing M15 script syntax.
- Add UI automation assertions for action offers and mode transitions.

Exit: core actions (`move`, `enter`, `attack`, `overrun`, `capture`,
`disband`, `end turn`) can be chosen and targeted structurally; no player
needs to type command syntax for them; engine tests and oracle lanes stay green.

### P1 — Playable single-player core loop

- Implement in-game selection model: own-unit selection, visible foreign-unit
  inspection, stack cycling, next/previous unit, center/closeup, cancel/back.
- Show move reachability/range, path preview, attack/capture/overrun/detonate
  target highlights, and legal/illegal target feedback.
- Replace raw prompt flows for core actions and add turn HUD:
  active side/turn/phase, end-turn confirmation/automatic next human handoff,
  AI busy/progress state, endgame/victory/loss modal, restart/new game.
- Add incremental bounded turn stepping for responsive UI while preserving
  deterministic full-turn results for scripts/oracle and saving a stable
  checkpoint between steps.
- Surface selected-unit details (supply, tooling, occupants, plan/tasks,
  visibility, transport/cargo) and a readable event/notice log with grouping,
  scrolling, and dismissal/retention.
- Ensure keyboard and mouse operate the same action modes; Esc cancels one
  stage at a time.

Exit: a complete duel/fantasy-style match can be played using setup, select,
move, attack, end turn, AI resolution, victory/defeat, and save/load without
opening the raw command prompt.

### P2 — Economy, transport, plans, and full action surface

- Add structured pickers/dialogs for:
  - produce/extract/transfer, develop/toolup, create-in/create-at, build,
    repair, change-type/change-side;
  - material/type/unit lists filtered by legality with cost/shortfall and
    expected result previews;
  - research topic selection and current research progress;
  - transport loading/unloading and stack occupancy;
  - terrain actions (`alter-terrain`, `add-terrain`, `remove-terrain`) with
    direction/terrain pickers.
- Add plan/task/standing-order and doctrine editors plus side/AI role controls
  (using existing engine commands/APIs); expose order menu entries through the
  same structured action path.
- Add bulk/confirm ergonomics where useful, but keep every executed action
  engine-validated and deterministic.

Exit: representative production/build/research/transport scenarios can be
played from UI only, with state parity assertions against scripted runs.

### P3 — Setup, files, preferences, and design mode

- Extend setup with AI type/role selection, scenario/world validation, and
  clear side/hotseat assignment.
- Replace raw Save/Open path dialogs with a safe save-root file browser,
  recent/quick-save list, overwrite/autosave confirmation, and load errors that
  do not lose the current game.
- Make Preferences functional and persist settings (window scale,
  notification/event verbosity, AI pacing, key bindings/accessibility options).
- Expose M14 design APIs in a complete design palette: terrain/layer/feature/
  population/control/elevation/weather edits, unit placement/edit/side/supply,
  world resize, map import/export, and undo-safe confirmations.
- Add tooltips/context help and find-unit by name/type with map centering.

Exit: normal single-player setup, save/load, preferences, and authoring no
longer require hidden paths or commands.

### P4 — Playable network UI

- Add host/join/connect dialog with server address, port, auth/host tokens,
  session/reconnect token persistence, and clear error states.
- Add network lobby: list/assign sides, set AI, choose name/role, host start/
  shutdown controls, readiness state.
- Drive in-game snapshots/deltas through the same projection renderer; send
  player commands through the server-authoritative protocol; surface rejected/
  stale/out-of-turn/rate-limited states.
- Wire chat to server/network messages rather than local status text.
- Add reconnection UI and deterministic loopback UI tests with two clients and
  fog-side snapshot checks.

Exit: two UI clients can connect, configure, start, play turns, chat, reconnect,
and shut down over loopback without using the headless CLI.

### P5 — Playability acceptance, polish, and platform gate

- Build an automated playable matrix over representative modules/genres
  (`duel`, `fantasy`, `galaxy`/transport, `ww2s-42`, fog/weather, production/
  research modules) covering move, combat, transport, economy, research,
  turn/AI, save/load, victory, and design-edit flows.
- Add UI-level anti-regression checks: no hidden command syntax required for
  core actions, no raw path typing, keyboard/mouse parity, deterministic UI
  script replay, leak/memory/frame checks with AI turns active.
- Add audio asset playback if in scope for classic look/feel, with mute/volume
  preferences; keep audio optional so headless/weak-machine paths stay fast.
- Complete Windows package/launch/action smoke (deferred from M16), physical
  desktop IME/DPI/visual manual sign-off, and Linux AppImage release checks.
- Update `PARITY.md`, `PERF.md`, `STATUS.md`, and user help/tutorial content.

Exit: packaged Linux and Windows builds pass the complete single-player and
networked playable smoke matrix; all remaining manual checks are signed off or
explicitly tracked.

## Recommended execution order and first slice

1. **P0 first** — formalize action offers and the UI mode state machine; this
   removes the raw-command bottleneck for every later milestone.
2. **P1 immediately after** — get one genre (duel then fantasy) fully playable
   with end-turn/AI/endgame/save/load. This proves the architecture before
   expanding to every action.
3. **P2 then P3** — fill out economy/transport/orders and the non-gameplay
   shell. Reuse existing engine commands and M14 APIs instead of duplicating
   rule logic.
4. **P4 after P1** on a parallel track if network is required for release; it
   can share the same action-offer contract and projection renderer.
5. **P5 continuously** — add playable-flow assertions during each phase, not
   only at the end; freeze performance and oracle-parity lanes as guardrails.

## Suggested immediate sprint (P0/P1 proof)

- Add `ui_api` offer structs + enumerators and UI state machine.
- Wire `duel` and one build/transport fixture end to end.
- Add deterministic tests that assert the click/keyboard path produces the
  same engine state as equivalent `.ftrace` script commands.
- Capture reviewed setup/game/endgame snapshots so later UI polish has fixed
  visual baselines.


## P6 — Mouse-driven GUI parity (complete)

- **P6.0/P6.1:** real `.GameMap` hot region, click-vs-drag pointer pan threshold,
  own-unit select/move/attack/enter clicks, Survey/Move modes, visible control
  strip, clickable minimap/viewport outline, edge autoscroll, cursor roles and
  hover/disabled tooltips.
- **P6.2:** paged dynamic action buttons from engine offers/choices, clickable
  unit-type/material pane from engine queries, Research topic/Rest/Close
  controls, numeric steppers, pointer script commands/replay helpers.
- **P6.3:** menu check/radio/disabled states and Weather/Meridian/Plan
  Type/Give Unit/Help submenus; non-modal docked design palette with drag-paint
  and right-click erase; setup Open/Prefs/Host/Join/Help/Quit header actions,
  double-click start and manual rename; file-browser directory/up/refresh and
  scroll arrows; Preferences map checkboxes, Help topic links, GameOver buttons.
- **P6.4:** pointer hit-test/disabled-inertness tests, mouse-only deterministic
  playthrough over duel/fantasy/galaxy/ww2s-42 plus combat/transport/economy/
  research fixtures, `scripts/p6-mouse-matrix.sh` dual-run replay, refreshed P6
  snapshot goldens, panel/minimap/autoscroll frame budget test, and packaged
  AppImage pointer/menu/zoom/build smoke.
- **Remaining manual/deferred notes:** physical desktop IME/DPI/visual/hardware
  cursor sign-off, Windows package smoke, and internet-facing TLS termination.
