# Mercurius — Odin migration plan

Date: 2026-12-23
Branch: `mercurius` (created from `remaster` at `2a6674d`)
Status: **M0–M16 complete and verified on branch `mercurius`, plus post-M16 playable roadmap P0–P5 complete and verified (`PLAYABLE-PLAN.md`: Linux package smoke; Windows packaging deferred per explicit decision; physical desktop manual IME/DPI/visual sign-off and internet TLS deployment note tracked in `PARITY.md`)**

## 1. Goal and constraints

Mercurius is a fresh native implementation of the shipped `remaster`/`0.2.5`
application in **Odin**. It replaces the paused Rust `ferrugo` line. The
`mercurius` branch holds the Odin implementation at repository root plus the
retained classic game data/assets; the historical C implementation remains on
the `remaster` branch as the current-state behavior oracle and is never edited.

Hard constraints:

- Keep GDL central. Game rules, tables, properties, actions, tasks, plans,
  save data, and initialization semantics come from the historical GDL
  definitions and modules, not hard-coded substitutes.
- Keep the retained classic data/assets (`lib/`, `images/`, `sounds/`,
  `test/*.g`, `kernel/*.def`) unchanged, and never edit the historical C
  sources on the `remaster` branch while porting.
- Preserve the original look, feel, assets, classic module behavior, small
  package size, and weak-machine usability.
- One native monolith: Odin engine + native UI + server-authoritative network
  server, with a headless core API and CLI.
- Support Linux and Windows. Treat any unverified platform lane as open work,
  not as passing.
- All build outputs, downloads, caches, and packaged artifacts stay inside the
  repository (`out/`, `bin/`, `target/`) rather than
  `/home/cozin/oc` or global temp locations.
- Every chunk has deterministic fixtures/traces and honest reporting of
  remaining manual UI/network/platform validation.

## 2. Why Odin, and the guardrails

Odin is a reasonable fit for this codebase: it is a compiled systems language
with straightforward mutable data structures, slices/arrays, explicit
allocators, C ABI interoperability, built-in vector/matrix types, and much less
ownership ceremony than Rust for a graph-heavy game state (units, stacks,
transports, occupants, sides, history references).

This is not a free reduction in effort. Odin-specific risks to manage:

- **Smaller ecosystem:** the standard library covers core language/OS pieces,
  but GUI, window/input, TLS, audio, and cross-platform packaging are less
  turnkey than Rust's crate ecosystem. Use a small, pinned C ABI surface
  (prefer SDL3 for window/input and a CPU framebuffer blit) rather than
  collecting unstable Odin vendor packages.
- **No borrow checker:** mutable global/state graphs are easy to get wrong.
  Use stable integer IDs/handles, component pools, explicit arenas, no raw
  pointers in serializable state, debug bounds checks, and allocation-leak
  tests.
- **Toolchain/CI maturity:** pin an exact Odin compiler revision and CI image.
  Verify Linux and Windows native builds, debug info, crash diagnostics, and
  package launch early (M1), not at the end. Cross-compilation is useful but
  does not replace native Windows smoke tests.
- **C++ oracle interop:** link only through a narrow C ABI where needed; do not
  attempt to bind the historical C++ ABI directly. Port semantics; keep the
  historical binary as an external test oracle.
- **Context savings are plausible, not guaranteed:** Odin's simpler procedural
  shape may reduce type/borrow-checker churn, but the 113k-line historical
  codebase and oracle test workload still dominate. Budget from measurements,
  not from the expected percentage.

Decision: proceed with Odin only under the M0/M1 guardrails below. If native
Windows package/debugging or UI event/IME behavior proves unworkable in the
pinned toolchain, record the blocker and choose a fallback UI/backend rather
than mixing two engine languages.

## 3. Architecture

Repository layout (Odin at root; classic data/assets retained alongside it):

```
  app/          # unified headless CLI
  engine/       # authoritative state, RNG, rules, actions, tasks, plans
  gdl/          # lexer/parser/evaluator, generated definitions, init/save/export
  ui/           # native UI; software map/screen framebuffer + platform backend
  net/          # server-authoritative protocol and headless server
  oracle/       # remaster skelconq runner and canonicalization
  preview/      # native SDL3 preview shell
  tools/        # definition generator
  tests/        # fixtures, .ftrace traces, goldens, fuzz/invariant checks
  scripts/      # build/test/package wrappers
  containers/   # pinned dev/package container definitions
  lib/ images/ sounds/ test/*.g kernel/*.def  # retained classic data/assets
  out/          # build output (ignored)
```

Engine conventions:

- **State model:** value structs with stable integer IDs for units/sides/etc.;
  world layers stored as flat cell arrays; stacks/occupants are indexed links,
  not pointer webs. All state is serializable without reconstructing pointers.
- **Allocators:** `context.allocator` at package boundaries; long-lived state
  in dedicated arenas/pools; resource lifetimes explicit with `defer`; no
  hidden global state. One mutable `GameState` per game/server instance.
- **Definitions:** an Odin generator reads historical `kernel/*.def` files at
  development time and emits checked-in Odin constants/tables. A test proves
  generated definitions match the `.def` inventory; historical files stay
  untouched.
- **GDL runtime:** one authoritative parser/evaluator and initializer. No
  parallel “runtime subset” reader. Typed property/table access includes
  defaults, aliases, dice encodings, and invalid-input diagnostics.
- **Determinism:** legacy LCG-compatible RNG stream retained where historical
  behavior depends on draw order; all rules use explicit `Rng` values and
  deterministic iteration order. No wall-clock or hash-map iteration in rules.
- **Headless API:** every rule/task/UI query is callable without a window:
  action legality/reasons, unit/side/cell queries, structured results, and
  deterministic snapshots filtered by side visibility.
- **UI:** render the map and chrome into a CPU RGBA framebuffer for pixel
  fidelity and weak-machine support; present via a pinned platform layer.
  The platform layer owns windows, input, clipboard, and optional file dialogs;
  rules never live in UI widgets. A second backend can be added behind the
  same interface without touching gameplay.
- **Network:** server-authoritative commands go through the same validation
  pipeline as single-player; snapshots/deltas are fog-filtered and deterministic.
  Protocol transport is independent of the historical `tp.c` implementation.

## 4. Verification model

Every chunk uses the same four-layer evidence standard:

1. **Deterministic fixtures** under `tests/fixtures/` for each rule,
   branch, boundary, and rejection.
2. **Differential oracle traces** under `tests/traces/`:
   - `.ftrace` records seed, module/fixture, variants, and scripted commands.
   - Historical side runs the untouched `skelconq` oracle in an isolated
     `XCONQHOME`, records stdout result/event lines and full `.xcq` save.
   - Mercurius side runs the equivalent commands through the headless API and
     emits the same canonical model/result trace.
   - Normalize only documented nondeterministic fields; never normalize rule
     state. Goldens live under `tests/golden/` and are reviewed.
3. **Invariants/fuzz/security:** resource/HP conservation, non-negative ACP/cost
   arithmetic, deterministic RNG sequences, save/replay equality, fog canaries,
   malformed GDL/save/network inputs, bounds and leak checks.
4. **Performance/platform gate:** weak-machine frame/CPU/memory budgets,
   headless large-map performance, Linux/Windows package launch, native Windows
   smoke where available, and explicit manual UI/network sign-off.

No chunk closes with ignored tests, silently accepted unsupported actions, or
an unexplained oracle mismatch. Surprises become new bounded work items.

## 5. Migration chunks

Statuses start unchecked. Dependencies are intended to keep the oracle loop
alive before rules grow sideways.

### M0 — Oracle harness and capability inventory
- **Status:** `[x]` **Depends:** none
- **Work:** Create `scripts` and an Odin oracle tool that runs the
  untouched remaster `skelconq`, canonicalizes save state/events, parses
  `.ftrace` scripts, and generates the action/task/plan/table/property/command
  inventory. Port the proven trace ideas from `ferrugo` as reference, not its
  Rust implementation.
- **Verify:** deterministic duel move/combat trace; malformed trace rejection;
  unknown save fields preserved; inventory accounts for all
  `action.def`/`task.def`/`plan.def`/`table.def`/`cmd.def`/property symbols.
- **Exit:** every later chunk can compare headless state and results against the
  historical oracle without touching oracle files.

### M1 — Odin toolchain, build, and platform spike
- **Status:** `[x]` (Linux lane, preview AppImage, and portability gate verified; Windows packaging deferred by explicit user decision) **Depends:** none
- **Work:** Pin Odin compiler revision and document Linux/Windows toolchains;
  scaffold Odin packages, build/test scripts, artifact directory rules,
  and portable-code checks + CI. Spike a minimal SDL3/platform window with a
  CPU framebuffer, keyboard/mouse events, text input hook, clipboard,
  resize/DPI, and clean teardown. Ship a launchable progress-preview AppImage
  plus a static portability gate so no Odin code excludes Windows as a target.
  Windows package smoke is deferred for now; do not use OS-specific
  APIs/conditionals in Mercurius Odin code. Pin/vendor only the minimal C ABI
  bindings actually used.
- **Verify:** clean build and test on Linux; preview AppImage packages, launches,
  and passes headless/X11 smoke; `check-portability.sh` passes; no writes
  outside project output paths; crash/leak diagnostics and debug bounds checks
  work. Windows compile/package smoke remains a future explicit lane.
- **Exit:** toolchain/UI platform risk is measured before game rules depend on
  it. If blocked, record the fallback platform decision here.

### M2 — GDL definitions, parser, evaluator, and typed state
- **Status:** `[x]` **Depends:** M0, M1
- **Work:** Implement Odin GDL lexer/parser for the historical forms, typed
  state model (world/area layers, units, sides/players, materials, advances,
  doctrines, agreements, scorekeepers, history), and generated definitions.
  Port semantic evaluation needed by modules: properties, tables (including
  dice/fixed defaults), aliases/wildcards, forms, and initialization rules.
- **Verify:** parser/evaluator fixtures and malformed-input fuzzing; definition
  inventory parity; typed state roundtrip and stable ordering; no duplicate
  snapshot/side-channel state.
- **Exit:** a single authoritative GDL/state path exists for initialization and
  upcoming rules.

### M3 — Historical initialization parity
- **Status:** `[x]` **Depends:** M2
- **Work:** Complete GDL initialization and synthesis (terrain/aux/elevation/
  people/control/material layers, countries/towns/cities/independents, names,
  supplies/tooling, initial treasury/research, roads/weather/date/features,
  scorekeeper metadata) directly into the live runtime state. Remove any
  shortcut/fallback initializer.
- **Verify:** full-state canonical parity across `lib/game.dir` modules (all 77
  shipped modules plus `standard`, `classic`, `intro`, `duel`, `civ2`,
  `anc-near-east`, `bitrot/battle-test`); unit counts and generated layers match
  oracle; deterministic repeated runs.
- **Exit:** the live engine starts with the same world the oracle starts with.

### M4 — Command/action/task/plan framework and headless API
- **Status:** `[x]` **Depends:** M3
- **Work:** Implement typed registries and codecs for all actions, tasks, plan
  types, and playable commands; result/rejection taxonomy; actor state and
  action pipeline; task queue execution; plan lifecycle; headless query API and
  UI-facing legality/reason queries. UI/system-only commands are explicitly
  classified, not silently dropped.
- **Verify:** inventory equality; every command round-trips through script,
  save, and protocol codecs; accepted/rejected results match oracle lines;
  malformed/out-of-turn/foreign-unit rejection; no silent no-op actions.
- **Exit:** one command/action/task/plan pipeline with complete inventory
  coverage.

### M5 — Movement, occupancy, transport, terrain, and ZOC
- **Status:** `[x]` **Depends:** M4
- **Work:** Port historical movement rules: hex geometry/wrap, terrain/border/
  connection/coating/road/river costs, `mp-to-*`/`acp-to-*`/free MP, supply
  material and consumption, capacity/size/stack ordering, transport/occupant
  links and ejection/ferry/bridge, `vanishes-on`/`wrecks-on`, ZOC, night/wind/
  occupant modifiers, move/enter/pickup/occupy/move-to/dir/return/construct
  movement tasks, check/prep/do legality and costs.
- **Verify:** paired traces for `test/transport.g`, `test/buildtransp.g`,
  `test/around.g`, `test/obstacle.g`, `test/routing.g`, `duel`, and dedicated
  fixtures; cost/path/turn-continuation/capacity/ferry/ZOC/fog interaction tests;
  deterministic replay.
- **Exit:** movement/occupancy/terrain actions and tasks match oracle traces;
  no coarse BFS shortcut remains.
- **Note:** 0.2.5 has no `return` task; `construct`/`resupply` economic task
  handlers are implemented with the M7 economy/action set, while all movement
  tasks (`move-dir`, `move-to`, `occupy`, `pickup`) match oracle traces here.

### M6 — Combat and combat actions
- **Status:** `[x]` **Depends:** M5
- **Work:** Port `attack`, `overrun`, `fire-at`, `fire-into`, `capture`,
  `detonate`, model-0/model-1 combat semantics, hit/fire/damage tables, terrain/
  aux/height/LOS/range/min-range/ammo/material checks, protection/stack/
  occupant/cellwide modifiers, counterattack/countercapture, withdraw/surrender/
  retreat, capture/occupant consequences, changed/captured types, garrison,
  destruction/wreck/vanished rules, detonation unit/terrain damage, morale/cxp/
  treasury/stats/events, and exact legacy RNG draw order.
- **Verify:** seeded oracle traces covering hit/miss/counter/retreat/capture/
  kill/wreck/garrison/detonate branches; invalid range/ammo/ACP/target
  rejections; model-1 fixture; deterministic repeated runs; fog-safe views.
- **Exit:** all combat action classes match oracle traces with no simplified
  damage/hit path.

### M7 — Economy, production, construction, research, and supply
- **Status:** `[x]` **Depends:** M5, M6
- **Work:** Port `produce`, `extract`, `transfer`, `create-in`/`create-at`,
  `build`, `repair`, `disband`, `change-type`, `change-side`, `toolup`,
  `develop`, incomplete-unit CP/TP/cxp/occupant models, storage/capacity/cell
  materials/treasury, costs/consumption, turn supply/backdrop/production/
  consumption, auto-repair/self-build/attrition/tooling/cp attrition, advances/
  prerequisites/crossover/leakage, research goal selection.
- **Verify:** oracle traces for `economy.g`, `test/supply.g`,
  `test/buildtransp.g`, seeded `standard`/`intro` turns, construction/transfer/
  retire fixtures, conservation/overflow/rejection tests, mid-construction
  save/reload, deterministic multi-turn state/RNG diffs.
- **Exit:** economy and construction/research behavior matches oracle state.

### M8 — Turn lifecycle, world simulation, environment, and unit fates
- **Status:** `[x]` **Depends:** M6, M7
- **Work:** Port exact side ordering/turn phases from `run.c`/`run2.c`: game
  start/end checks, sequential/simultaneous priority, auto-finish, turn-start
  and turn-end phases, ACP reset/schedule/reserve/sleep, research timing,
  sun/season/weather/temperature/cloud/wind, people/control/overcrowding,
  appearances/disappearances, accidents/attrition/revolts/surrenders/spies/
  tech leakage/fates/detonation accidents, extra-turn/end conditions, and side
  addition requests.
- **Verify:** phase-by-phase seeded traces and ordering tests on
  environment/weather/people-heavy modules; long deterministic soak; no
  wall-clock rules; large-map performance budget.
- **Exit:** complete turn execution matches oracle state/events.

### M9 — Plans, doctrines, agreements, events, scorekeepers, setup, and victory
- **Status:** `[x]` **Depends:** M6–M8
- **Work:** Implement plan selection/execution, standing orders/auto-plan/
  auto-finish, doctrine constraints/crossover, agreement lifecycle, event/notice
  forms/narratives, scorekeeper evaluation/scoping/victory/loss/draw/elimination,
  setup rules (classes, possible sides, advantage, trust/trade, start-with,
  additional sides, resignation, validation), and the expression evaluator
  surface they require.
- **Verify:** oracle plan/doctrine/agreement/scorekeeper/setup traces; scope/
  secrecy/fog tests; transition and malformed-expression tests; deterministic
  setup/victory assertions.
- **Exit:** these systems are functional and covered by oracle-backed tests.

### M10 — Per-side visibility, fog, and view projection
- **Status:** `[x]` **Depends:** M3, M5–M9
- **Work:** Replace approximate radius visibility with historical see-chance/
  adjacent/at/mistake rules, terrain/height/occupant/weapon effects, `see-always`,
  `lose-track`, spies, capture knowledge, `already-seen`, initial radius,
  world-seen/see-all, coverage/view-history layers, and per-side unit/terrain/
  material visibility. Make UI, AI, saves, snapshots, and network use one side
  projection.
- **Verify:** visibility matrix vs oracle; fog canaries across UI/save/network/
  AI/events; deterministic view-history tests; malformed/edge maps; no hidden
  enemy private data leak.
- **Exit:** fog semantics match oracle and all consumers use filtered views.

### M11 — Historical AI/mplayer parity and controls
- **Status:** `[x]` **Depends:** M9, M10
- **Work:** Implement deterministic AI/mplayer behavior and controls: AI types/
  goals/controls, auto toggles, standing orders, exploration/offense/defense/
  colonization/transport/research/build/repair/resource distribution from GDL
  parameters, fog-safe queries, bounded work, serialized AI state. Document
  approved deviations if any.
- **Verify:** seeded AI traces/state summaries on representative modules and
  `aitest`-style scenarios; determinism; legality/fog/no-cheating tests;
  command/turn/AI budgets; setup AI controls.
- **Exit:** AI sides play legal, deterministic, bounded games with observable
  parity.

### M12 — Persistence, replay, and historical save compatibility
- **Status:** `[x]` **Depends:** M3, M9, M10
- **Work:** Version full-state Odin saves for all world/unit/side/action/task/
  plan/scorekeeper/RNG/history state; deterministic checkpoints/replay through
  one command pipeline; historical `.xcq` GDL import/export adapter matching
  `write.c`/`test-save.sh` with only documented normalization; score/statistics
  persistence; atomic malformed-save rejection; path containment.
- **Verify:** save→load→save equality across modules and mid-turn/mid-action;
  oracle save roundtrip equivalence; replay determinism; malformed/truncated/
  fuzz saves; hidden-side save isolation.
- **Exit:** gameplay state survives save/load/replay and in-scope legacy saves
  interchange with documented normalization.

### M13 — Server-authoritative networking and headless deployment
- **Status:** `[x]` **Depends:** M4–M12
- **Work:** Versioned protocol/codec for all commands/actions/tasks/plans/setup/
  turn operations; server-side validation through the same rules/fog pipeline;
  setup side/player assignment, auto-finish/AI integration, reconnect/resume,
  deterministic snapshots/deltas; headless `--server` for all phases; TLS/auth/
  rate/size/shutdown guarantees as applicable; Linux/Windows loopback smoke.
- **Verify:** loopback multi-client traces against oracle scripted scenarios;
  forged/out-of-turn/unauthorized/illegal commands; fog canaries over network;
  reconnect/replay; malformed/fuzz frames; no-DISPLAY headless progression;
  platform packaging smoke.
- **Exit:** multiplayer uses the full authoritative engine with no client trust.

### M14 — Design mode, authoring, and auxiliary tools
- **Status:** `[x]` **Depends:** M3, M4, M12
- **Work:** Complete reachable design/authoring surface: terrain/feature/layer
  editing, unit placement/removal/property editing/renaming/give-unit/give-side,
  world-size/synthesis controls, map save/load and GDL roundtrip, plus remaining
  inventory tools (GDL/IMF inspection/format conversion). Preserve safe path
  handling.
- **Verify:** oracle design-edit comparisons; GDL/design semantic roundtrip;
  malformed/edge/property/fuzz tests; tool golden tests; headless edit API tests.
- **Exit:** functional design/authoring/tool parity for the inventoried surface.

### M15 — Native UI migration and visual/UX parity
- **Status:** `[x]` **Depends:** M4–M6, M10, M14 (incremental UI work may run in parallel after M4)
- **Work:** Build the native UI on the pinned platform backend and CPU
  framebuffer: map renderer/assets/IMF/GIF support, menus, cursors, movement/
  combat/action presentation, side panels, save/load dialogs, setup flow,
  notifications, and keyboard/mouse/DPI/IME behavior. Preserve look/feel and
  classic assets; keep all legality/queries in the headless API.
  Ledger requirements remain mandatory: selectable module categories, GDL
  genre tags, unfinished-game toggle, full module side list with flags, random
  Add Side, responsive setup layout, and preview clipping.
- **Verify:** UI script/snapshot tests for setup/data panels and action flows;
  manual visual review vs remaster screenshots; Linux/Windows smoke; DPI and
  input edge cases; no rule logic duplicated in UI code.
- **Exit:** playable native UI covers remaster interactions and passes manual
  sign-off notes.
- **Later optional graphical mode (post-playable backlog, user request):** an
  alternate isometric map rendering mode in the Civilization V style, keeping
  the original sprites/unit/town pictures as upright billboards that always
  face the camera (Doom-style vertical sprites, without tilting toward the
  camera). This is a presentation layer over the same framebuffer/headless
  APIs; classic rendering remains the default and its parity scope is
  unchanged.

### M16 — Full corpus playthrough parity, performance, and release gate
- **Status:** `[x]` **Depends:** M0–M15
- **Work:** Extend traces from initialization to scripted playthroughs across
  all `lib/game.dir` modules and `test/*.g`; close/review residual mismatches;
  update `PARITY.md` with per-capability evidence; record performance/memory/
  frame budgets on weak machines; verify Linux/Windows packages, assets,
  licenses, and launch smoke; record remaining manual UI/network/platform checks.
- **Verify:** full oracle matrix green (init/actions/turns/save/replay/network/
  UI query), invariant/fuzz/security lanes green, packaged binaries pass headless
  action smoke and platform launch checks, docs/goldens reviewed, user signoff
  recorded.
- **Exit:** Mercurius reproduces `remaster` behavior through the live Odin
  runtime, not a snapshot or a C++ fallback.

**Post-M16 playable follow-up:** `PLAYABLE-PLAN.md` records the
completed P0–P5 playable interaction roadmap (structured engine UI APIs,
orders/economy/plans/agreements, design/preferences/file browser, network UI,
playable matrix/audio/package checks) layered over the unchanged M0–M16 oracle
baseline.

## 6. Immediate sequence

1. Execute M0 and M1 first: prove the Odin toolchain, platform window/framebuffer,
   artifact rules, and oracle trace loop before writing game rules.
2. Land M2+M3 together: authoritative GDL/state/initialization parity is the
   foundation every later rule needs.
3. Then follow M4 → M5/M6 (movement and combat) while keeping the oracle lane
   green; keep M15 UI wiring incremental against headless APIs.
4. Do not repeat the stalled pattern of simplified runtime rules on top of an
   incomplete state model.
