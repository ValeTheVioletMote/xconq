# Mercurius status

Date: 2026-12-24
Branch: `mercurius`

## Completed (verified by `mercurius/scripts/test.sh` and packaging smoke)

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

- **M5 — Movement, occupancy, transport, terrain, ZOC, and movement tasks:**
  - Ported historical movement rules directly from untouched
    `kernel/move.c`, `kernel/unit.c`, and movement portions of
    `kernel/task.c` (`mercurius/engine/movement.odin`), using parsed tables and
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
- **UI/game asset rendering parity:** not started (M15); preview currently shows
  milestone progress rather than the playable map.

## Next chunk

Begin M6 combat and combat actions: port `attack`, `overrun`, `fire-at`,
`fire-into`, `capture`, and `detonate`, model-0/model-1 combat semantics,
hit/fire/damage/LOS/ammo/material checks, protection/counter/withdraw/
surrender/retreat/capture consequences, destruction/wreck/detonation rules,
morale/cxp/treasury/stats/events, and exact legacy RNG draw order with seeded
oracle traces.
