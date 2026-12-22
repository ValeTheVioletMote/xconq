# Ferrugo Phased Vertical-Slice Plan

This plan is written for **LLM-driven development**. Each chunk below is a
self-contained work package: a later agent can pick up one chunk, read the
design docs plus that entry, implement the bounded change, run its verification,
and update status.

## Execution protocol

- Prefix every chunk task with the pickup contract from `README.md`.
- `Status: [ ]` = not started; `[~]` = in progress; `[x]` = complete with notes.
- **Depends** lists chunks that must be complete first. **Work** is the bounded
  scope; do not pull future chunks forward. **Verify** lists mandatory checks;
  every chunk also runs `scripts/test-fast.sh` and adds/update tests per
  `TESTING.md`.
- Read design docs before coding: `GOALS.md`, `ARCHITECTURE.md`, `GDL.md`,
  `TESTING.md`, `PARITY.md`.
- Historical source (`kernel/`, `tcltk/`, `lib/`, `images/`, `doc/`, `test/`) is
  the oracle/reference. Never edit it to make Ferrugo tests pass. Characterize
  old behaviour in tests before changing new code.
- When a chunk discovers extra work, add a new chunk/note in this file rather than
  expanding scope silently. When a chunk finishes, record what actually happened
  and update `PARITY.md` status/verification links.
- A vertical slice closes only when its **User validation** is performed and
  recorded in addition to automated gates green on Linux and Windows.

## Slice map

| Slice | Outcome to validate | Chunks |
| --- | --- | --- |
| V1 | Native window shows a historical GDL module (`lib/duel.g`) with original assets; oracle state matches | V1.1–V1.7 |
| V2 | Select/move a unit, see side/turn progress, end turn on `duel.g` | V2.1–V2.5 |
| V3 | New-game UI lists/searches historical modules; variants/player setup; full GDL corpus parses/validates and assets resolve | V3.1–V3.6 |
| V4 | Play movement/transport/combat/visibility slice with fog integrity | V4.1–V4.5 |
| V5 | Play production/repair/research/economy/plans/doctrines with oracle parity on representative modules | V5.1–V5.5 |
| V6 | Preferences, save/load, historical save scope, scores persist and roundtrip | V6.1–V6.4 |
| V7 | Complete classic UI parity (menus, panels, dialogs, help, shortcuts, look/feel) | V7.1–V7.6 |
| V8 | AI sides play deterministically under budgets | V8.1–V8.4 |
| V9 | Secure TCP/IP host/join/chat and headless `--server` acceptance | V9.1–V9.6 |
| V10 | Design mode, map/world authoring, GDL/asset tooling parity | V10.1–V10.5 |
| V11 | Full corpus parity, weak-machine/performance pass, packaging and release acceptance | V11.1–V11.4 |

---

## V1 — Native shell + GDL-to-map vertical slice

**User validation:** run `xconq` and see the `duel` module rendering the classic
map with two tanks; `xconq --check-gdl lib/duel.g` succeeds; state dump matches
the historical oracle for the initialized module.

### V1.1 — Workspace, build, CI, and test lanes
- **Status:** `[ ]` **Depends:** none
- **Work:** Create `ferrugo/Cargo.toml` workspace with placeholder crates from
  `ARCHITECTURE.md`; establish formatting/lint policy, pinned lockfile, licence
  notices, Linux/Windows CI workflows; add `scripts/test-fast.sh`,
  `scripts/test-full.sh` skeleton, `scripts/check-size.sh`, and hermetic test
  environment helpers; make an empty `xconq --help` target build on both OSes.
- **Verify:** `cargo fmt --check`, `cargo clippy --workspace -- -D warnings`,
  `cargo test --workspace`; CI Linux + Windows green; size script reports baseline.

### V1.2 — Historical oracle harness
- **Status:** `[ ]` **Depends:** V1.1
- **Work:** Add `scripts/oracle/` to configure/build the historical headless
  engine/tools without modifying historical sources; implement hermetic seeded
  scripted execution (`XCONQHOME` temp dir) and a normalized snapshot format
  (state/events/errors) with documented normalization rules; capture `lib/duel.g`
  initialization as the first golden fixture and add runner tests.
- **Verify:** `scripts/test-oracle.sh duel` reproduces the golden snapshot;
  timeout/cleanup tests pass; no writes outside temp dirs.

### V1.3 — GDL lexer, parser, AST, diagnostics
- **Status:** `[ ]` **Depends:** V1.1
- **Work:** Implement full historical syntax lexing/parsing from
  `doc/syntax.texi`: symbols, quoted/escaped symbols, strings, numbers/dice,
  nested `#|...|#` comments, source spans, error recovery/diagnostics; expose
  parse-only library API and `xconq --check-gdl` skeleton; add property tests and
  fuzz target seeds for malformed input.
- **Verify:** all historical `.g` files parse in a corpus test that records
  parser-only failures with file/line diagnostics; fuzz seeds pass; no panics.

### V1.4 — Module resolution, includes, base modules, paths
- **Status:** `[ ]` **Depends:** V1.3
- **Work:** Resolve `game.dir`/`imf.dir`, include paths, `base-module` /
  `default-base-module`, module metadata, cycles/missing-module diagnostics, and
  path containment; implement module graph API usable by CLI/tests. Preserve
  legitimate historical subpaths while rejecting traversal/absolute paths.
- **Verify:** `lib/duel.g` resolves `tank` and its assets in the configured
  library; corpus resolver report runs over all historical modules; path-security
  tests reject traversal.

### V1.5 — Core state model + V1 GDL initialization
- **Status:** `[ ]` **Depends:** V1.2, V1.4
- **Work:** Implement deterministic arena/stable-ID state model, IDs, RNG
  streams, and the V1 GDL initialization subset needed by `lib/duel.g`: game
  metadata, terrain/unit definitions, `define`, `add`, `set`, `world`, `area`
  terrain grid, sides, unit placement, image names, scorekeeper placeholder;
  expose CLI state dump.
- **Verify:** `scripts/test-oracle.sh duel` normalized dump equals Ferrugo's
  `xconq-cli --dump-state lib/duel.g`; unit/property tests for IDs/order/RNG.

### V1.6 — Asset pipeline + headless renderer golden
- **Status:** `[ ]` **Depends:** V1.5
- **Work:** Implement IMF directory/definition parsing, embedded pixel data and
  historical GIF/image decoding via safe crates, image-name lookup, color palette
  handling, and `ferrugo-render` CPU RGBA scene renderer; add bounded caches and
  asset diagnostics. Resolve `green`, `brown`, `tank` from `colors.imf`/`standard.imf`.
- **Verify:** asset decode tests and malformed-image tests; headless renderer
  golden PNG for initialized `duel.g` matches expected image within documented
  tolerance; memory/cache bounds tests.

### V1.7 — Native window + map integration
- **Status:** `[ ]` **Depends:** V1.6
- **Work:** Build `ferrugo-app` GUI shell with `ferrugo-ui`/`ferrugo-render`
  window, classic map viewport, pan/zoom support for the module, and original
  layout/background/palette. Wire module load → initialization → render; ensure
  no display work occurs in `--check-gdl` CLI paths.
- **Verify:** headless smoke launch under Xvfb/synthetic display; `duel.g` golden
  render + manual side-by-side look/feel check; Windows build/launch smoke;
  slice validation recorded.

---

## V2 — Playable movement and turn-loop slice

**User validation:** select a tank in `duel.g`, issue move/return/wake/sleep/
reserve/idle/delay, see ACP/progress state, end turn, and see deterministic
state parity with the oracle.

### V2.1 — Input, camera, hit testing, selection
- **Status:** `[ ]` **Depends:** V1.7
- **Work:** Mouse/keyboard input mapping for map navigation/selection,
  stack/occupant selection, recenter, zoom/clamp behavior, focus/cursor rules;
  preserve classic shortcuts where introduced. No game-state mutation except
  selection/view state.
- **Verify:** UI interaction tests via testkit for selection/pan/zoom; headless
  event-injection tests; no cursor/scroll out-of-bounds.

### V2.2 — Side panel core
- **Status:** `[ ]` **Depends:** V1.7
- **Work:** Implement classic left/right panel skeleton for turn/date, side list
  with emblems/flags, active-side highlighting, side progress/reserved bar,
  current unit info, and scaling/layout behavior matching 0.2.5. Data comes via
  engine query APIs/events, not direct UI state hacks.
- **Verify:** golden renders at reference/4K scales; component tests for progress
  bar geometry/values; no hard-coded unscaled offsets.

### V2.3 — Command/event framework + scripted session testkit
- **Status:** `[ ]` **Depends:** V1.5
- **Work:** Formalize `Command`/`Event`/rejection types, command log, deterministic
  session runner, and snapshot helpers in `ferrugo-testkit`; wire GUI/CLI and
  oracle comparisons through the same pipeline.
- **Verify:** sequence/replay determinism tests; malformed/illegal command tests;
  golden state after scripted commands; property tests for encode/decode/roundtrip.

### V2.4 — Movement, ACP, basic tasks
- **Status:** `[ ]` **Depends:** V2.3
- **Work:** Characterize and implement movement costs, pathfinding, ACP/action
  accounting, move-to/return/wake/sleep/reserve/idle/delay tasks, turn-start
  resets, and movement-related events from historical GDL/oracle; expose command
  variants for UI.
- **Verify:** oracle differential scripted moves on `duel.g`/`tiny` fixtures;
  path/cost/property tests; determinism across repeated runs.

### V2.5 — Turn lifecycle integration gate
- **Status:** `[ ]` **Depends:** V2.1, V2.2, V2.4
- **Work:** Wire end-turn action through engine/UI, side transitions, event flush,
  progress refresh, and error/notification display; add slice integration tests
  and manual validation checklist. No AI/net implementation yet.
- **Verify:** full V2 automated lane; manual user validation of selecting/moving/
  ending turn in `duel.g`; screenshots + oracle state compared.

---

## V3 — Game setup, full GDL corpus, asset coverage

**User validation:** New Game UI lists historical modules with metadata/variants;
selecting modules and configuring sides/players works; `--check-gdl` reports all
historical modules and assets with no silent skips.

### V3.1 — Library catalog and module metadata UI
- **Status:** `[ ]` **Depends:** V1.4
- **Work:** Parse `game.dir`, enumerate module titles/blurbs/versions/variants,
  dependencies/asset needs; build catalog API and startup/welcome selection layout
  matching classic flow; cache only where safe.
- **Verify:** catalog snapshot tests over historical `lib/`; UI selection tests;
  malformed catalog/path tests.

### V3.2 — GDL module/expansion semantics I
- **Status:** `[ ]` **Depends:** V1.4, V3.1
- **Work:** Implement full module expansion: includes with conditional forms,
  variants/variant clauses, `if`/`else`/`end-if`, `define`/`undefine`/`add`/`set`,
  type inheritance/subtypes, masks/collections, defaults; characterize edge cases
  against historical oracle; preserve source-order semantics and diagnostics.
- **Verify:** corpus resolver/expansion tests over `lib/` and `test/`; oracle
  comparisons for representative modules; property/fuzz parser/expansion tests.

### V3.3 — GDL semantic model II: declarations/tables/forms
- **Status:** `[ ]` **Depends:** V3.2
- **Work:** Complete typed model for world/area/terrain, unit/material/advance/
  side declarations, tables/forms/dice, actions/events/scorekeepers, AI
  parameters, properties/defaults, and validation rules; compile to versioned IR
  without forcing historical files to change syntax.
- **Verify:** generated GDL symbol/property inventory against `doc/gdlref.texi`
  and historical initializer; corpus model validation; differential init tests.

### V3.4 — Historical corpus compatibility runner/report
- **Status:** `[ ]` **Depends:** V3.3
- **Work:** Extend oracle harness/corpus to all `lib/*.g` (game.dir entries) and
  `test/*.g`; generate parse/resolve/init compatibility report with explicit
  pass/gap rows tied to chunks; add CI gate; include fuzz seeds for real modules.
- **Verify:** report committed as test artifact/summary; CI fails on unexplained
  regressions; no module silently skipped; known gaps have owners/chunks.

### V3.5 — Asset coverage and detail zoom
- **Status:** `[ ]` **Depends:** V1.6, V3.3
- **Work:** Cover all historical IMF/GIF/image references, missing-asset
  diagnostics, palette/indexed formats, and the 0.2.5 zoom-detail selection
  policy (13 zoom levels, intermediate magnification detail). Add bounded tile
  cache and headless render tests across assets/zoom.
- **Verify:** all `lib/imf.dir` image names resolve or report tracked gap; golden
  renders across zoom levels (especially previously flat intermediate level);
  malformed-image fuzz/security tests.

### V3.6 — Setup/variants/player UI integration
- **Status:** `[ ]` **Depends:** V2.5, V3.1, V3.4
- **Work:** Implement classic New Game, Variants, player/side/AI assignment,
  advantage, side selection, and start-game flow; connect to setup commands and
  preserve keyboard/mouse/scaling behavior; allow module launch from UI.
- **Verify:** interaction tests for variants/player limits/edge cases; start
  several historical modules and dump oracle-comparable initial state; manual
  slice validation recorded.

---

## V4 — World, movement, transport, combat, visibility slice

**User validation:** play a historical skirmish module through movement,
transport/occupancy actions, combat/orders and turn events; hidden side state
does not leak; seeded traces match the oracle.

### V4.1 — World/map/terrain/weather/elevation semantics
- **Status:** `[ ]` **Depends:** V3.3
- **Work:** Implement world shape/size/wrap, area/terrain layers, elevation/
  weather/cloud/wind/visibility models, map synthesis directives, and coverage/
  view layers. Use oracle characterization for each property/table.
- **Verify:** seeded world-generation/snapshot diffs against oracle on representative
  modules; view-layer/fog tests; large-map memory/time bounds.

### V4.2 — Movement, occupancy, transport, borders, zones
- **Status:** `[ ]` **Depends:** V4.1, V2.4
- **Work:** Implement remaining movement/occupancy rules: stacking, embark/
  disembark, give/take/collect, border slides/exit, free moves, zones of control,
  terrain/road/river interactions, and associated commands/UI actions.
- **Verify:** oracle command-trace diffs on modules exercising each rule; illegal/
  edge-case property tests; UI command wiring tests.

### V4.3 — Combat and action resolution
- **Status:** `[ ]` **Depends:** V4.2
- **Work:** Implement attack/overrun/fire/fire-into/detonate/repair/capture/damage/
  destruction and action-result events/notices from GDL tables; preserve RNG draw
  order and event ordering; add UI integration for combat orders.
- **Verify:** seeded combat oracle diffs (hit/damage/dice/capture/retreat);
  regression tests for each discovered quirk; UI action tests.

### V4.4 — Per-side view and fog integrity
- **Status:** `[ ]` **Depends:** V4.1
- **Work:** Formalize side-view projection (terrain/unit views, visibility,
  history/events, scores) and ensure commands/snapshots/UI only read side-visible
  state. Prepare view APIs shared with networking.
- **Verify:** fog-integrity canary tests (hidden units never leaked in state,
  snapshots, events, saves for other side); property tests for view determinism.

### V4.5 — V4 UI integration and validation gate
- **Status:** `[ ]` **Depends:** V4.2, V4.3, V4.4
- **Work:** Wire V4 orders/modes/status/notifications into native UI and
  scripted testkit; add slice integration scenarios; record manual validation.
- **Verify:** full V4 lane, oracle trace diffs, manual playthrough validation;
  Windows/Linux CI green.

---

## V5 — Economy, production, research, plans, doctrines, events

**User validation:** play `intro`/representative historical modules through a
full economic/research/build cycle with deterministic oracle parity.

### V5.1 — Materials, supply, economy, scores
- **Status:** `[ ]` **Depends:** V4.1
- **Work:** Implement side economy/backdrop/material accounting, supply/consumption,
  reserves, treasury, score/statistics calculations, and side progress display
  data; characterize legacy defaults and constraints.
- **Verify:** oracle state snapshots on economy fixtures; conservation/limit
  property tests; score calculation differential tests.

### V5.2 — Construction, repair, change-type, tooling, research
- **Status:** `[ ]` **Depends:** V5.1
- **Work:** Implement build/repair/change-type/toolup/advance/research/synthesis
  rules and commands, including ACP/material costs and UI actions/dialogs data.
- **Verify:** seeded oracle diffs for each action class; invalid-action tests;
  UI integration tests; determinism tests.

### V5.3 — Plans, tasks, doctrines, agreements, events, scorekeepers
- **Status:** `[ ]` **Depends:** V5.2
- **Work:** Implement plan/task lifecycle, doctrines, agreements, message/event
  tables, event forms, scorekeeper/win-condition evaluation, and side/AI control
  settings exposed by historical GDL.
- **Verify:** oracle diffs for plan/doctrine/event fixtures; scorekeeper tests;
  malformed/edge-case tables; UI dialog data tests.

### V5.4 — Remaining GDL semantics sweep
- **Status:** `[ ]` **Depends:** V5.3
- **Work:** Generate and compare complete property/table/form/action inventory
  against historical docs/reader; close remaining semantic gaps for corpus modules;
  ensure warnings/errors and defaults match compatibility contract.
- **Verify:** inventory report accounts for every symbol; full corpus init test
  passes or lists owned gaps; fuzz/property tests green.

### V5.5 — Core historical playthrough parity gate
- **Status:** `[ ]` **Depends:** V5.4
- **Work:** Add scripted multi-turn scenarios on representative historical modules
  (e.g. `intro`, `standard`-family, a combat-heavy module) comparing state/events
  to oracle; fix divergences in bounded chunks; record manual validation.
- **Verify:** V5 full lane + oracle diffs; no unexplained normalization; manual
  validation of economic/research playthrough.

---

## V6 — Preferences, saves, scores, persistence

**User validation:** change preferences and restart; save/load a game including
legacy save cases in scope; scores persist; paths work on Linux/Windows.

### V6.1 — Preferences, UI scale, XDG/Windows paths
- **Status:** `[ ]` **Depends:** V2.2
- **Work:** Implement preference model/storage with atomic writes, legacy
  fallback/override behaviour, resolution/DPI scale policy and `XCONQ_UI_SCALE`,
  fonts/colors/options; Windows equivalents; security path containment.
- **Verify:** preference roundtrip/isolation tests; scale/screenshot matrix;
  path traversal/permission tests.

### V6.2 — Save/load and legacy save scope
- **Status:** `[ ]` **Depends:** V5.5, V6.1
- **Work:** Implement versioned atomic save format/read-write, UI Save/Save As/
  Open flows, historical save adapter where in scope, save diagnostics; compare
  normalized save/restore snapshots with oracle; no partial/corrupt file writes.
- **Verify:** save→load→save equality tests; oracle save fixtures; malformed/
  truncated save fuzz tests; UI file-dialog integration tests.

### V6.3 — Scores, statistics, replay/checkpoint
- **Status:** `[ ]` **Depends:** V6.2
- **Work:** Implement score/statistics file compatibility and UI windows; replay/
  command-log checkpoints required by parity; ensure per-user locations and
  security.
- **Verify:** fixture compatibility tests; path containment; replay determinism
  and malformed-file tests.

### V6.4 — V6 integration validation
- **Status:** `[ ]` **Depends:** V6.1–V6.3
- **Work:** Wire all persistence UI flows; run cross-platform save/prefs tests
  and manual validation; update parity links.
- **Verify:** Linux + Windows full lane; manual save/load/reopen/restart check.

---

## V7 — Classic UI parity slice

**User validation:** the classic Tcl/Tk-era interface is reproduced in native
form — menus, panels, dialogs, map toggles, help, shortcuts, and visual style —
verified side by side with `0.2.5`.

### V7.1 — Menu system, multi-map windows, shortcuts
- **Status:** `[ ]` **Depends:** V3.6, V4.5, V5.5
- **Work:** Implement complete menu structure and dynamic enable/disable logic
  from tkconq (`File`, `Edit`, `Find`, `Orders`, `More Orders`, `Side`, `Windows`,
  `View`, `Help`), accelerators/shortcuts, multiple map windows, close/resign
  flows, About/quit.
- **Verify:** menu action interaction tests; shortcut matrix tests; no dead menu
  entries except parity-documented disabled ones.

### V7.2 — Complete side panel and information windows
- **Status:** `[ ]` **Depends:** V2.2, V5.1
- **Work:** Finish side panel: side flags/emblems/names/colors, scores, progress,
  treasury/economy, research summary, unit info/list, scroll regions, layout
  reflow/resizing; preserve original density and scale.
- **Verify:** golden renders at reference/4K/long-text scales; unit list/info
  interaction tests; geometry assertions.

### V7.3 — Dialogs and secondary windows
- **Status:** `[ ]` **Depends:** V5.3, V6.1
- **Work:** Implement closeup/city, research, scores, doctrines, agreements,
  message/chat, find location/unit by name/distance/current unit, preferences,
  about/help dialogs with classic layout and keyboard behavior.
- **Verify:** per-dialog interaction/golden tests; invalid-input tests; parity
  screenshot review.

### V7.4 — Map display/view options and zoom parity
- **Status:** `[ ]` **Depends:** V1.7, V3.5
- **Work:** Implement all view toggles (grid, coverage, elevations/contours,
  lighting, people, control, weather/meridians, unit/feature names/boundaries,
  show-all), zoom steps/clamping, and original rendering policies including
  terrain detail.
- **Verify:** golden renders per toggle/zoom; large-map redraw/performance tests;
  manual side-by-side check.

### V7.5 — Help and manual integration
- **Status:** `[ ]` **Depends:** V7.3
- **Work:** Render/navigate historical help content and manual pages within the
  classic help window/menu; preserve search/index/key behavior where offline
  content allows; no stale external URLs required for core help.
- **Verify:** content load/navigation tests; malformed/missing help fixture tests;
  manual validation.

### V7.6 — Visual/interaction parity review
- **Status:** `[ ]` **Depends:** V7.1–V7.5
- **Work:** Build screenshot/interaction comparison matrix against 0.2.5 at
  1920x1080, 4K, narrow dialogs, long names; fix divergences within chunk scope
  or file follow-ups; update `PARITY.md`.
- **Verify:** recorded checklist/goldens; Linux + Windows CI; manual user review.

---

## V8 — AI slice

**User validation:** assign AI sides and observe deterministic, legal, budgeted
AI turns comparable to the historical engine; AI may resign/controls work.

### V8.1 — AI legal-action/value API
- **Status:** `[ ]` **Depends:** V4.5, V5.3
- **Work:** Implement AI-facing API from GDL tables/forms/parameters, per-side
  filtered views, action legality/utility queries, deterministic evaluation order;
  no cheating/fog leaks.
- **Verify:** fog/visibility tests for AI; legal-action property tests; oracle
  table/value characterization.

### V8.2 — mplayer parity
- **Status:** `[ ]` **Depends:** V8.1
- **Work:** Port generic AI planning/execution behaviour (exploration, offense,
  defense, research, retreat/rescue, unit management) from historical oracle,
  preserving seeded decisions and event ordering; wire into server/engine.
- **Verify:** seeded AI trace/golden state diffs across representative modules;
  long-game regression; no divergence unexplained.

### V8.3 — AI controls and setup integration
- **Status:** `[ ]` **Depends:** V8.2, V3.6
- **Work:** Wire side AI assignment/types, AI control toggle, AI may resign,
  doctrines/plan selections into UI/setup; implement iplayer only if `0.2.5`
  surface exposes it (inventory first).
- **Verify:** UI/setup interaction tests; AI-control command validation tests.

### V8.4 — AI performance and determinism gate
- **Status:** `[ ]` **Depends:** V8.3
- **Work:** Add bounded time/ACP budgets, stress/long-game tests, memory/CPU
  budgets for weak machines; ensure deterministic seeds across Linux/Windows.
- **Verify:** benchmark thresholds; multi-AI soak; cross-platform trace equality.

---

## V9 — Secure TCP/IP multiplayer + headless hosting

**User validation:** two native clients host/join/chat/play over TCP; a headless
`xconq --server` hosts with no display; malformed/hostile peers are rejected;
fog never leaks; same executable modes work on Linux/Windows.

### V9.1 — Protocol specification and codec
- **Status:** `[ ]` **Depends:** V2.3, V4.4
- **Work:** Write `ferrugo/docs/NET-PROTOCOL.md` (handshake, version, auth/tokens,
  snapshots/deltas, commands/errors, chat, limits); implement length-prefixed
  codec, message validation, capability/version negotiation; add property/fuzz
  tests for frame/message parsing.
- **Verify:** protocol doc reviewed; codec roundtrip/fuzz/malformed-frame tests;
  max-size/rate-limit tests.

### V9.2 — Server core and headless mode
- **Status:** `[ ]` **Depends:** V9.1
- **Work:** Implement single-game authoritative server core (event loop, sessions,
  side binding, lobby/chat, command validation, snapshots/deltas from side views,
  clean shutdown/SIGTERM); expose `xconq --server` without initializing UI;
  optional server-only feature build from same workspace.
- **Verify:** headless no-DISPLAY smoke/soak; session/auth/error tests; invalid
  command tests; server process exits cleanly.

### V9.3 — Client model, sync, reconnect
- **Status:** `[ ]` **Depends:** V9.2
- **Work:** Implement client session/model applying snapshots/deltas, side-view
  rendering data, reconnect/resume tokens, error/backoff handling; ensure UI
  renders network state without direct engine access assumptions.
- **Verify:** loopback multi-client integration tests; reconnect/resume tests;
  ordering/fragment/large-state tests; fog-integrity tests.

### V9.4 — GUI host/join/chat integration
- **Status:** `[ ]` **Depends:** V9.3, V3.6
- **Work:** Implement classic host/join flow and chat window, local host starting
  embedded server thread on loopback (normal client path), port/status/errors,
  side/player assignment for remote players; preserve classic appearance.
- **Verify:** two-instance loopback game test; UI interaction/golden tests; host
  lifecycle/port-conflict tests; manual validation.

### V9.5 — Security hardening, TLS/auth, headless deployment
- **Status:** `[ ]` **Depends:** V9.4
- **Work:** Add rustls TLS option/configuration, token auth/session hygiene, rate/
  connection/work limits, hostile-input handling, path containment, deployment
  docs for headless hosting (bind/firewall/systemd example); test certificate
  flows. Ensure no remote arbitrary file access.
- **Verify:** adversarial security suite, fuzz seeds, TLS integration tests,
  headless hosting docs smoke; no secrets logged.

### V9.6 — Multiplayer acceptance gate
- **Status:** `[ ]` **Depends:** V9.5
- **Work:** End-to-end Linux/Windows client+server acceptance, reconnect/soak,
  headless server on minimal Linux image without display/GPU; record validation.
- **Verify:** full network lane, cross-platform package test, manual user host/
  join/chat validation; `PARITY.md` networking rows updated.

---

## V10 — Design mode, authoring, auxiliary tools

**User validation:** enter design mode, edit terrain/units/world, save design,
and use GDL/asset authoring tools with parity to existing capabilities.

### V10.1 — Design mode editing
- **Status:** `[ ]` **Depends:** V7.6
- **Work:** Implement Edit→Design toggle, map brush/terrain add/remove, unit
  placement/property editing, rename/give-unit, design dialogs, save-design flow;
  preserve classic interaction semantics.
- **Verify:** oracle design command/state comparisons; UI interaction tests;
  save-design roundtrip; malformed GDL/design tests.

### V10.2 — New map/world synthesis controls
- **Status:** `[ ]` **Depends:** V4.1, V7.6
- **Work:** Implement New Map/world synthesis UI and controls represented in the
  current app; ensure deterministic seeded generation and oracle comparisons.
- **Verify:** seeded synthesis state comparisons; UI tests; bounds/performance
  tests on large maps.

### V10.3 — GDL authoring tools
- **Status:** `[ ]` **Depends:** V3.4
- **Work:** Finish `--check-gdl`, inspector/dump, linter, formatter, documentation
  inventory, and editor/LSP/schema data as scoped in `GDL.md`; integrate with
  module packaging and CI.
- **Verify:** tool golden/invalid-input tests; formatter idempotence/semantic
  preservation; full corpus validation; docs generated/checked.

### V10.4 — IMF/image tooling parity
- **Status:** `[ ]` **Depends:** V3.5
- **Work:** Inventory 0.2.5 auxiliary image/IMF tools that are part of the
  deliverable; implement native equivalents or documented adapters for
  creating/inspecting image families; preserve licenses/formats.
- **Verify:** fixture roundtrip/decode/encode tests; malformed-image fuzz; manual
  workflow check.

### V10.5 — Remaining tools/print/export parity
- **Status:** `[ ]` **Depends:** V7.6, V10.1
- **Work:** Inventory and implement remaining reachable 0.2.5 tools/menus (print/
  export if supported, scores/help edge flows, preferences extras); document
  anything intentionally changed.
- **Verify:** inventory checklist closed; tests/manual validation recorded.

---

## V11 — Parity closure, performance, packaging, release

**User validation:** all `PARITY.md` rows checked; historical corpus parity
passes; release artifacts for Linux AppImage and Windows run on clean/weak
machines within size/performance/security goals.

### V11.1 — Full historical module parity sweep
- **Status:** `[ ]` **Depends:** V3.4, V5.5, V8.4, V10.5
- **Work:** Run full differential suite over all historical `lib/game.dir`
  modules + `test/` corpus, long seeded games, saves, and assets; fix all
  divergences or document approved compatibility waivers in `PARITY.md`.
- **Verify:** full oracle/fuzz/perf lane green; no silently skipped module; parity
  report signed off.

### V11.2 — Weak-machine/performance/resource pass
- **Status:** `[ ]` **Depends:** V11.1
- **Work:** Profile startup, load, redraw, large-map, AI, memory, save/load; tune
  caches/render fallback/CPU path; enforce budgets from `GOALS.md`; test on
  low-end profile hardware/VM.
- **Verify:** benchmark thresholds, leak/stress tests, software-renderer smoke;
  recorded performance validation.

### V11.3 — Linux/Windows packaging and release engineering
- **Status:** `[ ]` **Depends:** V11.2
- **Work:** Containerised Linux AppImage build with glibc floor verification;
  Windows x86-64 package/zip/installer decision; strip/LTO/size gate; license
  notices, desktop metadata/icon, asset bundling, reproducible build, artifact
  smoke verification (`scripts/verify-artifact.sh`).
- **Verify:** clean-machine/container launch tests, size budget, dependency/glibc
  checks, headless server smoke from packaged artifact; artifact hashes recorded.

### V11.4 — Final acceptance and release
- **Status:** `[ ]` **Depends:** V11.3
- **Work:** Execute full visual/interaction/save/network/headless acceptance
  checklist; update all docs/status; write release notes; decide version/tag
  with maintainer; no unresolved high-severity security findings.
- **Verify:** all parity rows `[x]` or approved documented deviation; full CI
  green on Linux + Windows; manual user signoff recorded.
