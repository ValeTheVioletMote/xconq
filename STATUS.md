# Mercurius status

Date: 2026-12-27
Branch: `mercurius`

## Completed (verified by `scripts/test.sh` and packaging smoke)

- **M0 — Oracle harness and capability inventory:** complete for the initial
  trace loop.
  - Historical `skelconq` builds untouched in `out/mercurius/oracle/build`.
  - `oracle-init` produces deterministic canonical initialization snapshots.
  - `oracle-trace` executes `.ftrace` oracle commands, canonicalizes
    deterministic events, and canonicalizes full `.xcq` saves while preserving
    unknown fields.
  - `kernel_inventory` generates the 808-entry symbol ledger and assigns each
    symbol to a Mercurius milestone.
  - `.ftrace` parser rejects malformed directives/commands with bounded input.
  - Reviewed goldens exist for inventory, duel initialization, and duel/combat
    trace events.
  - Odin unit tests (including leak-checked test runs) cover inventory, trace
    parsing, framebuffer, and oracle canonicalization.
- **M2 — GDL definitions, parser, resolver/model, and typed state:**
  - Byte-oriented GDL parser supports nested `#|...|#`/`;` comments, escaped
    strings, `|quoted symbols|`, quote/backquote, fixed-point decimals, dice
    atoms (`NdM±K`), and bounded malformed-input diagnostics/fuzzing.
  - Parses all 174 top-level `lib/*.g` files and the historical `test/*.g`
    corpus without unexpected diagnostics.
  - Module resolver validates relative names, resolves base/default-base
    modules and includes in order, suppresses missing optional variant includes,
    detects cycles, and builds metadata/variant descriptors.
  - Structural `Game_Model` expands conditionals/variants and aliases/wildcards
    into typed declarations, property overrides, tables, globals, placements,
    sides, scorekeepers, and diagnostics. Every top-level library module
    resolves/models with zero diagnostics.
  - Odin `gen_defs` tool emits checked-in tables from untouched `kernel/*.def`
    for 336 properties, 115 globals, 321 tables, 24 actions, 17 tasks, 6 plans,
    and 104 commands; `--check` verifies them in the test lane.
  - Typed `Game_State` uses stable IDs, flat deterministic arrays/layers, typed
    value trees, default/override property access, and a deterministic binary
    codec whose malformed/truncated inputs are rejected. Codec roundtrip is
    tested for duel state.

- **M3 — Historical initialization parity:**
  - Ported the historical initialization/synthesis path directly into the live
    Odin state from untouched `kernel/` reference: terrain/aux/elevation/people/
    control/material/temperature/cloud/wind/user layers, features, countries,
    towns/cities/independents, generated names, supplies/tooling, initial
    treasury/research, roads/weather/dates, scorekeeper metadata, AI snapshots,
    plans/opinions/past units, and history.
  - Exact per-side visibility storage and semantics are implemented in typed
    state (`views.odin` + side fields): terrain/aux/material/weather view layers
    and dates, coverage layers, hash-bucket unit-view stacks with historical
    ordering and mistake-type selection, seer/occupant traversal, ranged views,
    sun/lighting coverage refresh, and capture/revolt/kill/type-change/side-change
    view lifecycle tails.
  - Typed `Game_State` now carries side view layers (terrain/aux/material/
    temperature/cloud/wind views and dates), ordered unit-view entries, full
    unit runtime fields, past units, and history events; the deterministic codec
    roundtrips all of them, and leak-checked tests cover initialized classic/
    beirut/voyages state and codec roundtrips.
  - Full-state, hidden-state, layer/feature, and exact-view comparators pass
    across all 77 shipped `fullsave2` modules with zero diffs (only documented
    canonical history trailing-zero normalization).
  - Temporary debug tracing/print output removed.

- **M11 — Historical AI/mplayer parity and controls:**
  - Ported the historical mplayer and AI layers from untouched `kernel/mplayer.c`,
    `kernel/ai.c`, `kernel/plan.c`, `kernel/aioprt.cc`, `kernel/aiunit*.cc`,
    `kernel/aiutil.c`, and `kernel/combat.c`: side strategy/goal/theater/
    operational-role state, initial/current strength estimation, master unit
    view cache, worth caches and action feasibility, construction/exploration/
    offense/defense/colonization/transport/research/repair/resupply planning,
    tactical victim scoring, task reactions, movement finishing, trusts, draw
    willingness, and resignation/asset donation.
  - Preserved historical C quirks required for decision parity: `short`
    truncation/sign-extension in strategy strengths/points, raw-truthy
    `can_survive_on_known` resupply predicate, inclusive running maximums for
    night/occupant ACP tables, one-way trust reciprocity update, capture
    typo/precedence in `attack_can_damage_or_capture`, occupant/stack/cell-wide
    protection evaluation with visibility checks, and stable weight ties.
  - Serialized AI state (`points0`, `alpoints0`, `strengths0`, `alstrengths0`)
    in full-state dumps and wired the read/save paths; full-state comparison now
    checks side AI data in addition to sides/units/views/history.
  - Added 9 M11 differential traces (`m11_duel`, `m11_fantasy`, `m11_galaxy`,
    `m11_lord_rings`, `m11_time`, `m11_short`, `m11_fog`, `m11_defense`,
    `m11_resign`) covering representative modules, short overflow, fog/no-
    cheating, defensive protection helpers, and resignation controls.
  - Added leak-checked M11 engine tests and M11 lane: seeded determinism,
    serialized AI state roundtrip, fog/target safety, legality invariants,
    bounded search/role/turn budgets, setup AI defaults, `ai`/`draw`/`resign`
    controls and notices, draw recommendation vs decision, autonomous resign,
    and allied asset donation (49 engine tests total).
  - Verified 77-module two-turn AI probe: 64 `MATCH` with zero full-state/AI
    diffs and 13 known historical-oracle crash modules (`ORACLE_FAIL` from
    historical save escaping/string limits). No AI behavior deviations found;
    Windows packaging remains deferred by explicit earlier decision, and full
    load/replay of persisted saves is M12.

- **M12 — Persistence, replay, and historical save compatibility:**
  - Added native versioned full-state save codec (`MRCSAVE` v1) covering all
    world layers, types/tables/globals, sides, units, actor/plan/task state,
    scorekeepers, doctrines, agreements, RNG, history, AI snapshots/runtime
    state, command log, and runtime priority/cursor fields, with bounded
    counts/depth, trailing checksum verification, and malformed/trailing-byte
    rejection.
  - Added atomic save writes (temp + fsync + rename), deterministic save/load
    bytes, path canonicalization/symlink containment under `--save-root`, path
    traversal rejection, and CLI `save-state`/`load-state`/`run-script
    --save-out/--load-save`.
  - Added historical `.xcq` importer: parses GDL save forms, normalizes
    compressed table wildcard/type/value tokens and legacy unit-view shapes,
    restores side views/unit views/material/weather layers, AI snapshots, side
    advantages/doctrines/scores, history/past units, and skips synthesis,
    turn-start, and the synthetic `game-saved` event. Oracle save imports match
    full-state dumps for duel/fantasy/fog/defense/resign/forest/event/galaxy.
  - Added native `.xcq` exporter (uncompressed space-separated GDL accepted by
    both native import and historical `read.c`) with CLI `export-xcq`; native
    export→import reproduces exact full-state dumps across duel/fantasy/weather/
    galaxy and oracle reload smoke succeeds with documented reload
    normalizations (view-date refresh, player defaults, log-start/restart
    events).
  - Added 5 leak-checked M12 engine tests (54 engine tests total) covering
    save/load/save byte+dump equality, mid-turn/mid-action checkpoint
    continuation, malformed/truncated/fuzz/checksum rejection, atomic writes,
    path/symlink containment, fog/hidden-side save isolation, and `.xcq`
    import/export parity; added the M12 verification lane to `test.sh`.
  - AppImage packaging and smoke updated for the M12 preview badge; Windows
    packaging remains deferred, and M13 (server-authoritative networking) is
    next.

- **M13 — Server-authoritative networking and headless deployment:**
  - Added `net` with a versioned checksummed `MRCNET13` protocol
    codec covering hello/resume auth, setup side/player assignment, AI type
    assignment, start, all command/action/task/plan/turn operations, fog-filtered
    snapshots, deterministic byte deltas, ping, and host-only shutdown.
  - Added authoritative headless server: client sessions own at most one side;
    server validates side/unit ownership, out-of-turn priority, game-over,
    host-only setup controls, auth/host tokens, max clients/sessions, per-session
    rate limits, max frame sizes, and host/shutdown/max-request/duration exits.
    Commands flow through `engine.runtime_net_execute_command` and the same
    rules/fog/turn pipeline as single-player scripts; client snapshots use
    `projection_build`/`projection_serialize` with hash-verified deltas.
  - Added reconnect/resume with session tokens, bounded sequence replay cache
    (duplicate frames are idempotent; stale sequences reject), and setup controls
    (`AssignSide`, `SetAI`, `Start`, `List`) plus CLI `--server` and `client`.
  - Added 4 leak-checked net engine/package tests (protocol/malformed frames,
    delta tamper rejection, setup/auth/forged/out-of-turn/replay/resume/rate/fog
    server semantics, fog snapshot cross-side denial) and M13 loopback lane:
    trace parity vs `run-script`, reconnect, fog side snapshots matching direct
    projections, cross-side denial, malformed/fuzz/oversize frames, rate limits,
    no-DISPLAY progression, and packed-AppImage server/client smoke. Loopback
    uses token auth plus replay/size/rate/shutdown guards; TLS termination for
    internet-facing deployment remains a deployment note (Odin core server TLS
    is not required for loopback), and Windows packaging remains deferred.

- **M14 — Design mode, authoring, and auxiliary tools:**
  - Implemented exact historical terrain actions `alter-terrain`, `add-terrain`,
    and `remove-terrain`: cell terrain replacement, border/connection/coating
    add/remove, material production/consumption, treasury/takes-from-treasury
    handling, distance/range/ACP/supply/cell-class checks, canonical result
    codes, and historical acp/table lookup ordering. Oracle `m14_terrain` trace
    matches action lines and full state.
  - Added headless design/edit API (`engine/design_api.odin`): area cell and
    border/connection/coating painting, people/control/feature/elevation/
    temperature/material/cloud/wind/view layer editing, feature create/rename/
    delete/recompute, unit create/teleport/side/name/property/supply edits,
    give-unit/give-side/give-supplies helpers, designer disband, world resize
    with layer preservation and stack rebuild, synthesis method controls, and
    elevation repair. All mutations validate inputs and return owned diagnostics.
  - Added map-only GDL export/import with semantic roundtrip across terrain,
    aux layers, features, elevation/people/control/materials/weather/user layers
    and world dimensions; paths use existing canonical containment/atomic-write
    helpers. Added `design-edit` scripted CLI with `--eval`, `--script`,
    map/save/XCQ import/export, dumps, and safe-root handling.
  - Added `gdl-inspect`, `imf-inspect`, and `imf-convert`: GDL structural stats
    and canonical formatter roundtrip; bounded IMF semantic validation (names,
    dimensions, subtype flags, props/subproperties, embed/hexgrid/subimage and
    image-data checks) with canonical output idempotence; malformed/fuzz cases
    reject safely. Verified all shipped `lib/*.imf` files inspect cleanly.
  - Added leak-checked engine/GDL tests, reviewed M14 goldens, oracle full-state
    trace parity, design API/map roundtrip/path-safety CLI lane, tool golden and
    malformed-input lanes, and packed-AppImage design/GDL/IMF smoke. Windows
    packaging remains deferred; full UI and corpus playthrough parity are next.

- **M10 — Per-side visibility, fog, and view projection:**
  - Completed exact historical visibility semantics against untouched
    `kernel/side.c`/`kernel/unit.c`: people-see chance/config branch on visible
    cell materials; `see-chance`/at/adjacent, terrain/aux visibility, night
    effect, LOS/elevation occlusion, mistake/looks-like views, occupant vision,
    `see-occupants`, `see-always`, `already-seen`, initial radius, world-seen/
    see-all, spies/tracking quirks, glimpse-adjacent edge semantics, linear
    border/connection terrain patching, and target/attacker ACP/range/fire
    overwatch reactions with cache/range tables.
  - Added nearby-enemy wake and `react_to_seen_unit` wake paths, historical
    suppress flags around initial view construction, and exact overwatch
    cache/search/firing behavior; sampled full-state oracle traces now cover
    people-see, overwatch, wake, LOS/height, night range, terrain visibility,
    forest occlusion, occupant vision, see-always, initial radius, `already-seen`,
    glimpse, and weather/material fog.
  - Added one deterministic `Side_Projection` (text and versioned binary codec)
    exposing only that side's terrain/aux/material/weather views, coverage,
    unit views, own-unit details, observer-filtered history/notices, and past
    units. Routed `state-projection`, side-filtered `state-snapshot`,
    `query-unit`/`query-cell --viewer-side`, and `run-script --side-projection`
    through it; fog canary tests mutate hidden enemy private fields, unseen
    terrain/material/weather, observer-masked events/notices/past units and
    verify no leak while preserving deterministic projection bytes.
  - Committed 10 M10 fixtures/traces all matching oracle full state and action
    lines, deterministic replay, and leak-checked package tests (45 engine
    tests). M0-M10 verification lane, 77-module probe (63 match, 13 known
    oracle crashes, 1 `lord-rings` M11 delta then closed by M11), and AppImage
    package smoke pass.

- **M9 — Plans, doctrines, agreements, events, scorekeepers, setup, and victory:**
  - Ported scorekeeper expression/list evaluator quirks, side-class masks,
    initial score setup, applicable/known-to masks, scorekeeper persistence,
    trigger gating, after-action/after-event/after-turn evaluation,
    `last-side-wins`, `last-alliance-wins`, controlled-side loss transfer,
    draw/elimination, victory/loss notices, and game-end flow.
  - Implemented canonical goal/task/plan parsing and serialization (all 6 plan
    types, 6 goal forms, 17 task types), standing-order parse/add-at-front/
    condition matching/cancel runtime behavior (including historical always
    branch omission), formation runtime movement, unit naming events, and
    command paths for `name`, `formation`, `trust`, `distrust`, `submit`,
    `release`, `draw`, `resign`, `ai`, `research`, `doctrine`, `run`,
    `replan`, `c-rate`, `if` standing orders, and additional-side players.
  - Implemented doctrines (`resupply/rearm/repair/construction-run/locked`),
    per-side/unit-type doctrine overrides and command mutation rules, setup
    classes/possible-sides/start-with/advantage clamping, players/side
    assignment parity, and trust/trade list handling.
  - Implemented agreement model/lifecycle where historical `cmd.c`/`read.c`
    agreement code is dormant under `#if 0` (draft/propose/sign/terms/masks),
    with native lifecycle tests and clean rejection for malformed commands.
  - Ported historical `evt`/`exu` setup/save forms, event notice/narrative
    capture and printing, generic side/unit event notices, historical
    side-desig/past-unit-handle aliasing quirks, `event-notices`/
    `event-narratives` pattern matching (`unit-starved`/`unit-vanished`),
    `action-notices`, combat reports, and revolt/surrender/capture notices;
    oracle stdout notice parity verified for victory/draw/event fixtures.
  - Added 16 M9 fixtures/traces covering plans/formations, standing orders,
    doctrines, advantages, possible-sides/classes, player assignment, score
    evaluation/masks/triggers, victory/alliance/loss/draw, notices/narratives,
    and loaded `evt`/`exu` history. All 16 full-state oracle comparisons and the
    notice golden checks match, as do deterministic replay checks and
    leak-checked package tests (41 engine tests). The M0-M9 lane and AppImage
    package smoke pass.

- **M8 — Turn lifecycle, world simulation, environment, and unit fates:**
  - Ported historical turn-start/turn-end phase ordering, ACP/schedule/reserve/
    sleep reset paths, annual temperature modulation/elevation moderation,
    clouds/winds/coatings updates, environment temperature attrition, accidents/
    attrition/detonation accidents, spies/tech leakage/tooling/CP attrition,
    people side changes and limits, appearances/disappearances, revolts/
    surrenders/lost fates/wrecks/type changes, side loss, game end, extra turn,
    draw handling, score/event ordering, and deferred additional-side requests.
  - Dynamic side addition creates sides/players/doctrines/priorities/self-units
    and view/coverage state with historical behavior; player-spec parsing
    (names/config/display/AI/advantage, malformed/empty `*` cases), side limits,
    pending-request capacity, and game-over rejection are covered by leak-checked
    native lifecycle tests.
  - Hardened `i_flush_dead_units` to compact `unit_order` and clear dead slots in
    addition to side lists, matching historical `flush_dead_units` at each call
    site without reusing native pool slots.
  - Committed 10 M8 fixtures/traces (including a 14-turn weather/year-cycle soak
    plus separate draw, extra-turn, environment-effect, hazard, people, spy,
    fate, and end-turn cases) that all compare full state against the untouched
    oracle. The M0-M8 lane, deterministic replay checks, 77-module two-turn probe
    (63 MATCH, 13 known historical-oracle crashes, 1 `lord-rings` AI-plan delta
    deferred to M11), and AppImage package smoke pass.

- **M7 — Economy, production, construction, research, and supply:**
  - Ported `produce`, `extract`, `transfer`, `create-at`/`create-in`, `build`,
    `repair`, `disband`, `change-type`, `change-side`, `toolup`, and `develop`
    checks/effects, incomplete-unit CP/TP/cxp/occupant handling, storage/
    capacity/cell materials/treasury accounting, and action/task rejection and
    retry behavior.
  - Implemented model-0 and model-1 material distribution, terrain/people/unit
    production and consumption, starvation damage/death, people limits,
    advanced-unit size/used-cell/conversion/growth tracking, supply-system
    turns, auto-repair, self-builds, tooling/CP attrition, and research
    prerequisites/preclusion/cycles, weighted goal selection, RP treasuries,
    completion, and next-goal selection.
  - Committed 15 M7 fixtures and 69 seeded traces covering every economy action,
    task/retry/reserve/resupply/collect branch, model-0/model-1 turns, supply
    turns (`test/supply.g` plus model-1 fixture), starvation/death/game-end,
    people limits, advanced units, research across four seeds, intro/standard
    turn integration, and rejection/overflow cases. Every trace compares full
    state against the untouched oracle via `scripts/compare_full_state.py`;
    all 69 match, and the `m7_actions.txt` golden matches action lines.
  - Added leak-checked `economy_test.odin` coverage for prerequisites, direct
    action effects, task retries, retry-reserve/sync snapshots, resupply/collect,
    typed `Game_State` serialize/deserialize mid-construction roundtrip,
    model-1 distribution/consumption and overflow, starvation/people/advanced/
    supply/phase effects, research graph/goal/treasury/display selection, and
    deterministic multi-turn state.
  - Full M0-M7 lane passes, including storage/list normalization fixes and a
    leak in extra-module loading cleanup.

- **M6 — Combat and combat actions:**
  - Ported `attack`, `overrun`, `fire-at`, `fire-into`, `capture`, and
    `detonate` check/do paths, model-0/model-1 combat, hit/fire/damage/LOS/
    range/ammo/material checks, protection/stack/occupant/cellwide modifiers,
    counterattack/countercapture, withdraw/retreat/surrender, capture/occupant
    consequences, changed/captured types, garrison, wreck/vanished rules,
    detonation unit/terrain damage, morale/cxp/treasury/stats/events, self-unit
    resurrection/side-loss handling, and exact legacy RNG draw order.
  - Combat task handlers for `capture`, `hit-pos`, and `hit-unit` follow
    historical priority/retry behavior, including capture-vs-attack-vs-fire
    precedence and hit-pos fire/move fallback. Minimal last-side-wins side-loss/
    victory/game-end events are emitted for combat eliminations; full scorekeeper
    expression semantics remain M9.
  - Committed 26 seeded M6 fixtures/traces cover hit/miss/counterattack/retreat/
    capture/kill/wreck/garrison/surrender/self-unit loss, detonation unit/terrain
    chains, stack/occupant/protection modifiers, model-1 combat and encounter
    results, LOS/fog state, invalid range/ammo/ACP/target rejections, and combat
    tasks. All oracle action lines, events, past units, stats, and selected full
    state fields match; leak-checked tests cover these branches and deterministic
    replay, and `m6_actions.txt` golden plus the full M0-M6 lane pass.

- **M5 — Movement, occupancy, transport, terrain, ZOC, and movement tasks:**
  - Ported historical movement rules directly from untouched
    `kernel/move.c`, `kernel/unit.c`, and movement portions of
    `kernel/task.c` (`engine/movement.odin`), using parsed tables and
    layers with no coarse BFS/path shortcut.
  - Hex geometry/wrap helpers, speed modifiers (occupant/damage/wind/night),
    MP/ACP/free-MP checks, terrain/border/connection/coating traversal costs,
    world-exit costs, ZOC range/cost/blocking branches (range 0/1/2, friendly
    destination exception), and connection/bridge survival are implemented.
  - Capacity/stack ordering, transport occupancy links, carried-coordinate
    updates, enter/move/disembark/destination-full behavior, lock/vanishes/
    wrecks-on hazards, wrecked-type conversion, supply consumption, low-supply
    alarms, starvation damage/death, tracking RNG draws, people-surrender, and
    control-side updates follow historical ordering.
  - Action checks/effects for `move` and `enter` produce oracle-identical
    action lines, including pre-action actor type/location/transport snapshots
    for lines printed before execution. Named movement commands and pending
    task/action settling are wired into the headless runtime.
  - Movement task handlers `move-dir`, `move-to`, `occupy`, and `pickup` are
    implemented and settle to oracle states; move-to includes resupply
    cancellation bookkeeping. (`construct`/`resupply` handlers remain with M7
    economy actions; 0.2.5 has no `return` task.)
  - Committed M5 fixtures/traces cover terrain/connection/border/coating costs,
    transport capacity/stacking/carried movement, ZOC blocking/costs across
    ranges, supply/starvation, vanish/wreck hazards, task paths/occupancy/
    pickup, people/control changes, fog view maintenance, and module traces
    `test/transport.g`, `test/buildtransp.g`, `test/around.g`,
    `test/obstacle.g`, `test/routing.g`, and `duel`.
  - Leak-checked engine tests cover costs, paths, ACP/MP, tasks, transport
    capacity, ZOC, hazards, supply, people/control, fog view updates, and
    deterministic replay; all three M3 parity comparators remain 77/77 green.

- **M4 — Command/action/task/plan framework and headless API:**
  - Typed registries and deterministic codecs cover all 24 historical actions,
    17 tasks, 6 plan types, and 104 commands; action result/history codes are
    generated from `kernel/history.def` and exposed as the rejection/result
    taxonomy (`action-ok`, `action-error`, `cannot-do`, `insufficient-acp`,
    `insufficient-material`, `too-far`, `action-done`, etc.).
  - Every command is explicitly classified (core action/task, unit/plan control,
    query, setup/diplomacy, UI-only, system-only, debug/design); unclassified
    names fail the inventory test and UI/system-only commands return an explicit
    classified outcome rather than silently no-oping.
  - Canonical script text, internal binary/save payloads, and versioned protocol
    frames round-trip every command envelope for all 104 commands, 24 actions,
    and 17 tasks; `Game_State` now carries per-unit actor/plan/task state and a
    command log through the deterministic save codec.
  - The action pipeline mirrors historical framework validation and plan
    bookkeeping; M4-owned `none` and disband/change-side checks produce oracle
    action lines, while later-milestone action semantics return explicit
    results instead of silent success. Plan lifecycle functions mirror
    `kernel/plan.c` (init, type changes, replan, reserve/asleep/delay,
    wake/wake-after, task queue add/pop/clear) and task execution mirrors
    `kernel/task.c` outcome/retry handling with M4-owned `none`/`sentry` tasks.
  - Headless runtime APIs expose command execution, plan stepping, action
    legality queries, and unit/plan/cell queries without a display; CLI adds
    `run-script`, `query-action`, `query-unit`, `query-plan`, and `query-cell`.
  - Differential `m4_framework.ftrace` action/result lines match the untouched
    oracle; malformed, unknown-unit, foreign-unit, out-of-turn, invalid-arg, and
    classified-only cases are covered by leak-checked tests.

- **M1 — toolchain, platform preview, packaging, and portability gate:**
  - Pinned Odin `dev-2026-12` Linux archive SHA-256 in `fetch-odin.sh`.
  - Reproducible Ubuntu 26.04 dev container with clang/lld/SDL3/Tcl/Tk and
    appimagetool.
  - Clean Odin build of headless CLI, SDL3 spike, and launchable progress
    preview GUI into `out/mercurius/bin`.
  - SDL3 software renderer + CPU RGBA framebuffer upload verified with the dummy
    video driver and under a private Xvfb X11 display.
  - Built-in stroke text renderer (no system font dependency) and 960x600
    progress preview screen that stays live on demand and exits cleanly.
  - Window creation, event polling, text-input activation, clipboard set/get,
    resize/DPI query, and clean teardown exercised.
  - Launchable `out/Xconq-mercurius.AppImage` built and smoke-tested from the
    packed artifact, including bundled SDL3 runtime closure and classic assets.
  - `check-portability.sh` rejects OS-specific imports/conditionals and
    Unix-only code paths in Mercurius Odin sources, preserving Windows as a
    target without requiring a Windows build right now.

## Deferred M1 items (by explicit user decision)

- **Windows build/package smoke:** deferred for now. Do not add OS-excluding
  code; later add a Windows CI runner/SDK root, cross-build `xconq.exe`, and a
  launch/action smoke test.
- **Real-display/interactive validation:** headless dummy and Xvfb paths pass;
  real-desktop IME composition, DPI scaling, and manual visual sign-off still
  remain.
- **UI/game asset rendering parity:** implemented in M15 (native setup/game UI,
  classic IMF/GIF asset rendering, menus/dialogs/panels/input and snapshots);
  physical desktop manual sign-off and Windows packaging remain release-gate
  follow-ups.

- **M15 — Native UI migration and visual/UX parity:**
  - Added bounded historical IMF/GIF asset pipeline (`ui/gif.odin`,
    `ui/image.odin`, `ui/assets.odin`): GIF87a/89a LZW/global/local palettes/
    transparency/interlace decoding, IMF inline palette/mono/mask/file forms,
    std atlas offsets, historical first-row transparency masking, opaque-icon
    trimming, deterministic LRU image/GIF caches, coverage validation, and
    malformed-input rejection. All shipped indexed assets validate cleanly.
  - Added the native CPU-framebuffer UI and SDL3 shell (`ui/app.odin`,
    `ui/setup_screen.odin`, `ui/game_screen.odin`, `ui/map_render.odin`,
    `preview/main.odin`): responsive setup/new-game ledger with selectable GDL
    genre categories, genre group headers layered over historical
    base-module -> submodule ordering (base module first, child modules
    indented), unfinished-game toggle, variants and map-size controls with
    directly editable numeric values adjacent to fine/coarse step buttons,
    complete module side/player list with flag icons and flags, scrollable
    two-column side/faction library, side identity select list, random Add
    Side, clipped classic preview, and configured runtime start. Left-list
    selection preserves the module scroll position. All non-world-size variants
    (custom named and system alike) render as labeled checkboxes using parsed
    historical display labels/defaults, with toggles synced to runtime
    overrides and `selected_variants`; world-size remains in the adjacent
    numeric controls. Fixed symbol-map borrowed-key frees when selecting
    `ww2s-42` and related modules. The SDL shell presents the
    framebuffer with pixel-art/nearest texture scaling to keep text crisp at
    fractional DPI/window scales.
  - Added playable game screen with classic top-down hex-grid terrain/unit
    rendering from original assets (historical pointy-top hex cell geometry,
    scanline hex clipping, hex outline grid/selection/feature boundaries, and
    matching hex center/picking/pan/zoom/clamp/click mapping), fog/visibility
    projection, grid/coordinates/power/
    coverage/elevations/lighting/people/control/temperature/winds/clouds/unit/
    feature/meridian/AI overlays, unit selection/movement/attack targeting,
    legal action list, plan/design controls, side/score/research/notice panels,
    classic menus/shortcuts, help/about/scores/research/find/save/open/chat/
    command dialogs, safe-path save/load, and status/notification presentation.
    Asset loading also includes inline GDL `(imf ...)` definitions from library
    modules (for example stdunit `ko-town`/`ko-city`/`ko-airbase`, ancient-days
    terrain forms), historical unit `image-name` lisp properties feed unit
    sprites, and IMF `embed`/`embed-at`/`embed-size` metadata composites side
    emblem flags onto unit icons without double-marking shared emblems.
    Added optional isometric billboard presentation (upright classic sprites,
    classic top-down default) with pan/zoom/click mapping.
  - Added logical input/window mapping (`ui/input.odin`) with letterbox DPI
    coordinate conversion, UTF-8 text input/backspace, clipboard paste, IME
    text-edit event handling, focus/DPI resize handling, and verified clipping
    via a clipped Canvas API (`ui/canvas.odin`).
  - Added deterministic headless UI driver commands `ui-script`/`ui-snapshot`,
    reviewed golden UI flow output and setup/game/dialog/isometric PPM hashes,
    leak-checked UI/engine tests covering catalog/setup ledger, random Add Side,
    variant labels/defaults/unified checkbox behavior, ww2s-42 selection,
    inline IMF asset resolution, unit image-name properties/embedded emblem
    metadata, hex geometry/picking/render roundtrips, configured side roles,
    asset decoding/cache, clipping/responsive layouts, input/DPI edge cases,
    mouse hot regions/menu/
    dialog clicks, action/move/save/load flows, plan/design flows, and
    isometric/classic rendering distinction.
  - Updated AppImage packaging/smoke for setup and game UI launch from the
    packed artifact plus headless UI script/snapshot smoke. Packaging now uses
    a dedicated Ubuntu 20.04/glibc 2.31 image (`containers/package.Containerfile`)
    that builds a minimal pinned SDL3 3.4.2 (dynamic X11/Wayland/OpenGL/GLES,
    no audio backends) and verifies a <= 2.31 GLIBC symbol floor; the AppImage
    bundles only `libSDL3.so.0` (max required GLIBC 2.29; runtime floor 2.14)
    and passes launch/game/headless smoke on Ubuntu 20.04 as well as real
    headless Wayland and X11 window-backend smoke, fixing both Steam Deck
    GLIBC_2.43 failures from the previous dev-container SDL bundle and the
    Wayland "Window framebuffer support not available" software-renderer error.
    Windows packaging remains deferred, and M16 corpus/release validation is
    next.
  - Manual visual review/sign-off notes: see `M15-UI-REVIEW.md`
    (setup 960x600/640x480, duel game map with fog/grid/coordinates, scores
    dialog, isometric view; classic assets/palette preserved; desktop IME/DPI
    physical checks and Windows package smoke remain M16 release-gate items).

- **M16 — Full corpus playthrough parity, performance, and release gate:**
  - Added `scripts/m16_corpus.py` / `m16-corpus.sh` full corpus lane
    covering all 77 `lib/game.dir` modules and all 32 `test/*.g` cases:
    every module and non-error test initialization snapshot matches the
    untouched historical oracle; 64 modules and 23 tests match oracle two-turn
    scripted full-state saves; native replay is byte-deterministic for every
    case. Eight `error1`–`error8` tests fail cleanly with historical-style
    diagnostics (rc=1) and `error9` matches full state.
  - Classified 13 historical oracle-save limitations explicitly: 10 modules
    crash in historical save escaping (`battle-test`, `battles`, `conquest`,
    `kob-maru`, `korea-2006`, `opal`, `opal-heroes`, `valhalla`,
    `valhalla-beach`, `wrath-khan`) and 3 terminate in the historical C++ path
    (`anc-near-east`, `cil`, `civ2`); native initialization/playthrough
    succeeds deterministically. Documented `test/all.g` historical reshape-OOB
    nondeterminism (oracle applies default world-size 60x30 after smaller
    allocation); native resizes safely and all non-OOB fields match via bounded
    comparator.
  - Added `PARITY.md` per-capability evidence and
    `PERF.md` budgets/measurements; added
    `m16_perf_check.py` guarding weak-machine performance (`ww2s-42` two-turn
    AI 0.54 s / 16.9 MiB budget ≤5 s / ≤128 MiB; `opal` init 1.97 s budget
    ≤5 s; UI 960x600 avg 7.85–9.16 ms, p95 8.08–9.68 ms, max 9.14–10.02 ms
    budget avg ≤33 ms / p95 ≤45 ms / max ≤100 ms; M16 corpus lane 18.6 s).
  - Optimized initialization hotspots in `ai_init_shared`/economy helpers
    (`i_type_max_speed`, `econ_type_max_acp`, create/carry/support matrices,
    dense UU worth cache storage): `opal` >180 s → <2 s and `korea-2006`
    ~26 s → ~0.6 s while preserving oracle full-state parity.
  - Integrated M16 corpus/performance checks into `scripts/test.sh`
    (M0–M16 lane) and added packed AppImage headless action (`run-script` move)
    and large-module (`opal`) deterministic snapshot smoke plus docs shipment.
    `out/Xconq-mercurius.AppImage` rebuilt and verified on the glibc 2.31
    floor; `PARITY.md` records remaining manual UI/IME/DPI desktop sign-off,
    Windows package smoke deferral, and internet-facing TLS deployment notes.

- **Post-M16 playable roadmap (P0–P6 complete):**
  - Added `PLAYABLE-PLAN.md`; all P0–P5 playable-game slices are
    implemented and verified through `scripts/test.sh` plus the P5
    playable matrix lane. M0–M16 historical parity, corpus, performance, and
    packaging guardrails remain green.
  - **Structured UI/action core (P0/P1):** engine UI action offers/targets/
    structured execution/end-turn APIs share the authoritative command/turn
    pipeline; UI uses structured offers, legal-target highlighting (classic and
    isometric), target-mode cancel, stack/unit cycling, active-side reset,
    game-over dialog, deferred incremental AI turn stepping with busy UI, unit/
    side/notice panels, and scripted semantic `assert-*`/structured actions.
  - **Orders/economy/plans/agreements (P2):** `engine/ui_commands_api.odin`
    wraps unit orders, plans/tasks, side AI/trust/submit/draw/resign, standing
    orders, agreements, cell tooltip, and unit search. Structured wizards cover
    produce/extract/transfer/toolup/repair/change-type/change-side/terrain
    actions, transport enter/disembark, research topic selection, doctrine
    editing, and safe agreement/side controls; parity tests prove scripted and
    UI paths match.
  - **Setup/files/preferences/design (P3):** safe save-root file browser with
    overwrite confirmation and load-error preservation, persisted preferences
    (AI pacing, autosave, audio flag/volume, window scale, notice verbosity),
    setup AI role cycling, find-unit by id/name/type with centering, hover cell
    tooltip, and full M14 design palette (terrain/layer/feature/population/
    control/elevation/weather/material/place/teleport, unit edits, confirmed
    world resize/map import/export, undo).
  - **Network UI (P4):** async loopback server host/client UI with host/join
    prompts and token/session prefs, lobby side/AI controls, server-authoritative
    command submission, fog-filtered full/delta snapshot decoding,
    projection-rendered game screen, server chat transcript/messages, reconnect/
    shutdown, and loopback tests for two clients plus side-filtered fog views.
    Fixed `net_delta_encode` progress and allocator-safe async worker contexts.
  - **P5 acceptance/polish:** representative-module matrix (`duel`, `fantasy`,
    `galaxy`, `ww2s-42`) plus combat/transport/economy/research/terrain/design/
    fog-weather/network flows; deterministic dual-run UI script replay with no
    raw command syntax; AI-active incremental frame/leak test; classic asset
    audio playback decoding `sounds/*.aif` AIFF/MACE 3:1 to mono S16 with
    mute/volume prefs and optional SDL device init; headless `audio-probe`;
    packaged-AppImage structured UI/audio smoke; updated `PARITY.md`, `PERF.md`,
    `README.md`, `MERCURIUS-PLAN.md`, and `PLAYABLE-PLAN.md`.
  - Latest verified full `test.sh` run passed M0–M17 + P5 playable matrix, and
    the Linux AppImage was rebuilt/smoke-tested on the glibc 2.31 floor (final
    artifact size/SHA recorded in packaging output).
  - **P6 mouse-driven GUI parity:** implemented real pointer pipeline
    (`.GameMap` hot region, click-vs-drag pan threshold, own-unit select/move,
    enemy/transport target clicks, Survey/Move modes), visible control strip,
    clickable projected minimap with viewport outline, edge autoscroll, cursor
    roles and hover/disabled-reason tooltips, paged dynamic action panel,
    unit-type/material pane through authoritative engine UI queries, explicit
    Research topic/Rest/Research/Close controls, menu check/radio/disabled and
    submenu states, non-modal docked design palette with drag-paint/right-click
    erase, setup header actions/double-click start/rename, clickable file
    browser navigation/scrollbars, Preferences map-view checkboxes, Help topic
    links, GameOver buttons, and genuine pointer-event tests. Added
    `scripts/p6-mouse-matrix.sh` dual-run mouse-only replay over duel/fantasy/
    galaxy/ww2s-42 plus combat/transport/economy/research fixtures, refreshed
    P6 snapshot goldens, panel/minimap/autoscroll frame budget test, and
    packaged AppImage pointer/menu/zoom/build smoke.
  - **Intro startup/selection regression fix:** interactive UI starts now keep
    classic Tk autofinish enabled for human sides and auto-select the engine's
    next ready actor (`runtime_ui_next_own_unit`/`runtime_ui_set_side_autofinish`),
    so a fresh `intro` game resolves to the completed 1st infantry at turn 4
    with it selected and movable. Stack clicks prioritize ready occupants via
    the authoritative auto-next result, redundant Enter orders into the current
    transport are skipped, and classic map selection/health visuals frame only
    the selected sprite. Added
    `m17_intro_nested_infantry_autostart_selection_and_move` covering sync and
    incremental startup plus real pointer selection/movement; refreshed M15/P6
    snapshot hashes.
  - **Classic legibility, nested visuals, build commands, auto-next, and damage
    feedback follow-up:** replaced fractional stroke text with embedded classic
    `images/font.bmp` 7x15 bitmap masks and integer scaling, and retuned
    setup/game layouts for 960x600 and 640x480; added classic grouping-box
    nested transport/occupant rendering at tile 24 plus incomplete-unit
    construction border/fill/stipple; added bounded transient combat blast
    events rendered from `blasts.imf` (excluded from saves/dumps/checksums);
    wired town Build control/menu/unit-type clicks to authoritative
    `runtime_ui_build_choices`/`runtime_ui_build_order` APIs; routed map clicks
    through `runtime_ui_click_cell` (`advance_into_cell` order); switched
    selection auto-next to `runtime_ui_autonext_unit` with out-of-moves
    advancement; fixed intro AI side 2 mplayer scheduling. Added regression
    coverage in `m17_intro_build_control_nested_autonext_and_blast_feedback`
    and refreshed M15/P6 snapshot hashes and mouse-matrix overrun expectations.
  - **High-resolution/icon/log/combat-timing follow-up:** removed the duplicate
    font shadow pass; restored classic Tk power-8 map resolution (44x48
    terrain, 32px unit icon cells) with best-size asset selection; raised the
    native preview framebuffer to 1280x800; replaced text action/offer buttons
    with a 24px hover-described icon grid and added unit icons to build choices
    and the clickable unit-type list; unified chronological log history with
    corrected compact/expanded scroll directions; and made combat blast
    feedback sequential/timed for attack vs counterattack readability.
    Regression coverage includes log scroll direction; 46 UI tests pass and the
    full M0-M17/P5/P6 lane remains green.
  - **System-font legibility, icon control strip, build palette, directional
    pan cursors, and synchronized combat follow-up:** replaced the embedded
    bitmap-only text path with system TrueType rasterization via a bundled
    stb_truetype bridge (antialiased cached glyphs, AppImage-bundled DejaVu Sans,
    classic bitmap fallback), restored readable line spacing for log/card/list
    layouts, converted the left control strip to hover-described icons, turned
    the build menu into a unit-icon/name/cost palette that queues construction
    directly through engine build APIs, replaced raw `create-in` offer dialogs
    with the build flow, added eight directional pan cursors tied to drag and
    edge-scroll vectors, and froze the pre-action projection during queued
    blast beats (with a capture hit beat) so removal/capture transitions align
    with blood spray. Refreshed M15/P6 golden hashes; 46 UI tests and the full
    M0-M17/P5/P6 lane pass.
  - **Legibility, always-visible build list, offer icons, pan/blast, and
    selection follow-up:** raised the system TTF base size to 14px and retuned
    right-panel, card, unit-list, actions/offers, menu, and dialog geometry.
    The right-side unit/build list is always shown with sprites, names, and
    authoritative costs; buildable rows queue construction directly while rows
    not legal for the selected target are dimmed/disabled. Every GDL offer
    action now has a distinct pictogram (including toolup/create-at/create-in/
    repair/retype/terrain variants), eliminating repeated Offer icons. Damage
    blasts are capped to the unit's map box and scale from partial hits to a
    full-unit max-damage/kill fill. Drag, edge/autoscroll, and keyboard panning
    follow the grabbed map content (vertical inversion corrected), with
    directional cursors matching. Clicking a sole selected unit toggles it off
    while multi-unit stacks continue cycling. Reserve/Delay tooltips and labels
    state skip-turn behavior, and `runtime_ui_unit_has_moves` excludes
    reserve/asleep/delayed plans so accepting either order auto-advances to the
    next ready unit. Fixed overlapping Actions headings, Plan/Preferences/Open/
    Design/ActionArgs dialog text, and submenu click toggling. Added
    `m17_reserve_delay_selection_advance_and_distinct_offer_icons`; 47 UI tests
    and the full M0-M17/P5/P6 lane pass with refreshed M15/P6 golden hashes;
    packaged AppImage rebuilt/smoke-tested on the glibc 2.31 floor.
  - **Classic unit handles, faction names, single-attack click, allied stack
    grid, build counts, and crisp presentation follow-up:** added fog-safe
    authoritative handle APIs (`m9_unit_handle_fields`/
    `m9_unit_handle_from_view`/`runtime_ui_unit_handle`) and exposed unit names
    on `UI_Unit_Sprite` so selected-unit card, hover tooltip, status lines, and
    map labels show classic faction-aware names (`your town Jinod`, `the
    independent town Vetpi`, `your 2nd infantry`) instead of raw ids/numbers;
    map unit names now default on and render named units beside their cell.
    Direct enemy clicks resolve one `attack` action and leave the actor in
    place with remaining ACP for disengagement, while explicit `overrun` stays
    available in the offer list. Multiple allied units in the same
    non-town/non-transport cell use the classic shrinking grid layout
    (`map_stack_unit_width`/`map_top_level_unit_box`) so all are visible. The
    build list renders completed counts alongside parenthesized in-production
    counts (`game_build_row_label`). The SDL preview now forces strict
    nearest-neighbour texture sampling instead of linear-filtering PIXELART
    mode to eliminate map/text blur under fractional scaling. Added fixture
    `m17_ui_handles_stack.g` and regression test
    `m17_named_faction_handles_map_names_and_allied_stack_layout`; updated
    pointer/mouse-matrix/package smoke expectations; 48 UI tests, P5/P6
    matrices, full M0-M17 lane, refreshed M15/P6 golden hashes, and packaged
    AppImage rebuild/smoke on the glibc 2.31 floor pass.
  - **Map-label contrast, ranking scores, and post-game map inspection
    follow-up:** map unit names now render as opaque white glyphs with an
    eight-neighbour black halo (`map_draw_unit_label`) instead of translucent
    grey text, verified by a pixel contrast regression. Side score displays
    now mirror classic `side_score_desc` via authoritative
    `sc_side_score_desc`/`sc_side_score_summary`/`sc_side_primary_score`
    (`UI_Side_Status.score_text`), so `last-side-wins`/`last-alliance-wins`
    report unit/alliance point values (e.g. `Last: 1`) rather than a raw zero
    score counter in the sidebar, Scores dialog, and Game Over report. At game
    end `projection_build` honors classic `show_all` to reveal all terrain and
    every live unit view, and the Game Over dialog's primary action is now
    `Continue` with a hint that dismisses the modal so the revealed map can be
    zoomed, panned, and inspected. Added
    `m17_game_over_reveals_map_and_all_units_for_inspection` and extended
    game-over/win tests; 49 UI tests, P5/P6 matrices, full M0-M17 lane,
    refreshed M15/P6 golden hashes, and packaged AppImage rebuild/smoke pass.
  - **Build-row mouse gestures and high-resolution hover preview follow-up:**
    left-clicking a legal build-list unit row keeps single-unit production
    (`run = 1`) while right-clicking queues authoritative continuous production
    through the classic 99-unit construct task (`UI_BUILD_CONTINUOUS_RUN`), with
    resumed incomplete builds appending a queued continuation after the active
    Build task. Build-row hover now renders a fitted 48px unit sprite beside
    the name, authoritative cost, and left/right click hints instead of only a
    small row icon/text tooltip. Extended the intro build regression with
    real pointer-event left/right assertions and a rendered hover-icon pixel
    check. Map left-click handling now selects/cycles friendly units whenever
    the clicked cell contains them, rather than issuing an implicit adjacent
    move/enter; right-click remains the definitive move/enter/attack gesture,
    including onto friendly units/transports. Updated pointer tests and the P6
    mouse-only transport sequence; 49 UI tests pass.
  - **Root-level Odin layout and classic-data-only tree:** moved all Odin
    packages, scripts, tests, containers, and project docs from `mercurius/`
    to the repository root and updated build/test/package paths accordingly.
    Removed the historical C/X11/Tk/SDL/autotools source, old docs/auxiliary
    trees, and non-data build files while retaining classic game data/assets
    (`lib/*.g`/`*.dir`/`*.imf`, `news.txt`, `images/`, `sounds/`, `test/*.g`,
    `test/test.imf`, `kernel/*.def`) plus license/icon files. Oracle builds now
    extract the persisted `remaster` branch read-only via `git archive`
    (`MERCURIUS_ORACLE_REF` override), and CI checks out full refs. The complete
    M0–M17/P5/P6 lane and rebuilt AppImage smoke pass from the new layout.

## Release notes and remaining manual checks

- M0–M17 + P5/P6 automated verification passes (`scripts/test.sh`),
  M16 corpus parity lane passes with classified oracle limitations,
  performance/frame budgets pass, and Linux AppImage launch/UI/network/design/
  audio/pointer/headless smoke passes on the glibc 2.31 floor
  (`out/Xconq-mercurius.AppImage`, follow-up build 9,286,848 bytes,
  sha256 `e6e3f3e203818530764b2fd488ff236fb2f3d2c8bd465432ee581f411c9e39e8`).
- Manual physical-desktop IME/DPI/visual sign-off remains tracked in
  `PARITY.md` and `M15-UI-REVIEW.md`.
- Windows packaging remains deferred by explicit user decision; portability
  guard confirms Odin sources retain Windows target and avoid OS-excluding
  constructs.
- Historical oracle-save crash modules and `test/all.g` reshape-OOB remain
  classified oracle limitations; internet-facing TLS termination remains a
  deployment note.
