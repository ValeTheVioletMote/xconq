# Mercurius parity evidence and release-gate review

Date: 2026-12-27
Branch: `mercurius`

This document records per-capability evidence for the live Odin runtime against
the untouched historical `remaster`/Xconq `0.2.5` oracle. All oracle trees
(`kernel/`, `lib/`, `images/`, `doc/`, `test/`) remain unmodified.

## Verification entry points

| Check | Command | Latest result |
|---|---|---|
| Portability guard (no OS-excluding Odin code; Windows target retained) | `mercurius/scripts/check-portability.sh` | pass |
| Generated definition drift | `mercurius/scripts/gen-defs.sh --check` | pass |
| Odin package tests (leak-checked) | `mercurius/scripts/test.sh` package lane | pass |
| Historical oracle traces/goldens, M0–M15 lanes | `mercurius/scripts/test.sh` | pass |
| M16 full corpus playthrough lane | `mercurius/scripts/m16_corpus.py` (via `m16-corpus.sh` or `test.sh`) | 77 modules: init MATCH all, 64 two-turn full-state MATCH, 13 classified oracle-save limitations; 32 `test/*.g`: 23 full-state MATCH, 1 documented reshape-OOB exception, 8 expected init errors |
| M16 performance/memory/frame budgets | `mercurius/scripts/m16_perf_check.py` | pass (`ww2s-42` 0.52 s / 17.1 MiB; UI avg 6.61–7.36 ms; opal init 1.77 s) |
| M17/P5 playable UI matrix, deterministic replay, audio decode, AI-active frames | `mercurius/scripts/playable-matrix.sh` + Odin `mercurius/ui` tests | pass (structured module/fixture flows, dual-run replay/snapshot identity, `audio-probe` classic AIFF/MACE assets, incremental AI frames/leak tracking) |
| P6 mouse-driven GUI parity, pointer hit matrix, mouse-only replay/snapshots | `mercurius/scripts/p6-mouse-matrix.sh` + Odin `mercurius/ui` tests + P6 golden snapshots | pass (real pointer map/select/move/attack/drag, controls/minimap/dynamic panel/unit list/menus/submenus/dialogs/setup/design drag-paint, dual-run mouse-only module/fixture replay, pointer/panel/menu/help snapshots, pointer frame budget) |
| Packaged AppImage launch/headless/structured/pointer UI/network/design/audio smoke + GLIBC floor | `mercurius/scripts/package-appimage.sh` | pass (Linux glibc 2.31 floor; final hash in `out/Xconq-mercurius.AppImage`) |

## Per-capability evidence

| Capability | Evidence |
|---|---|
| GDL parsing, module resolution, model/state expansion | M2 parser/model goldens and `gdl-check`/`gdl-model` lane; all shipped `lib/*.g` parse and resolve with zero diagnostics; `gen-defs.sh --check` validates generated definitions. |
| Historical initialization/synthesis | M3 initialization snapshot parity across all 77 `lib/game.dir` modules (`m16_corpus.py`): every module's `oracle-init` canonical snapshot equals native `state-snapshot`. M16 also verified `test/*.g` initialization. |
| State model, layers, features, visibility, fog | M3/M10 full-state oracle parity lanes plus M10 projection fog canaries; native hidden-state mutations do not leak through snapshots/queries, and saved/loaded side projections match direct projections. |
| Movement, transport, occupancy, terrain, ZOC, hazards | M5 oracle traces (`m5_*`) with matching action lines and full-state dumps for applicable fixtures; deterministic replay checks. |
| Combat, task reactions, capture, model semantics | M6 oracle traces (`m6_*`) action lines and full-state parity; deterministic replay for miss/state effects. |
| Economy, supply, production, construction, research, turn lifecycle | M7 and M8 oracle full-state lanes across module/fixture traces; deterministic replay. |
| Plans, doctrines, agreements, events, scorekeepers, setup, victory | M9 oracle full-state traces and notice parity (`m9_*`), plus native lifecycle tests. |
| Historical AI/mplayer parity and controls | M11 9 differential traces (`m11_*`) matching full AI/state dumps; M16 corpus runs two-turn AI/scripted playthrough for every module and compares full state where the historical oracle save succeeds. |
| Persistence, replay, legacy `.xcq` interoperability | M12 native save/load/save byte equality, checkpoint continuation, malformed/fuzz/checksum rejection, atomic path containment, oracle save import/export parity traces, and native save/dump parity on loaded states. |
| Server-authoritative networking | M13 loopback trace parity vs `run-script`, auth/host/side/out-of-turn/rate/size/malformed-frame/reconnect/replay tests, fog side-snapshot denial, no-DISPLAY headless run, and packed AppImage server/client smoke. |
| Design mode and authoring tools | M14 terrain oracle trace parity, design edit API/map roundtrip/safe-root tests, GDL/IMF inspect/convert goldens and malformed input checks, and packed AppImage design/GDL/IMF smoke. |
| Native UI, assets, setup ledger, menus/dialogs/input | M15 UI flow golden, setup/game/dialog/isometric PPM golden hashes, leak-checked UI tests for catalog/setup/variants/ww2s-42/asset embedding/hex geometry/input/DPI/IME paths, and packed AppImage UI script/snapshot + X11/Wayland launch smoke. |
| Full corpus playthrough parity | `m16_corpus.py` runs all 77 modules and all 32 `test/*.g` cases: init snapshots compared to oracle, two-turn scripted playthrough with `--ai`/`--dump-full` compared to oracle full state where oracle save succeeds, two-run native replay byte-identity checked for every case, and historical failure cases explicitly classified. |
| Performance/memory/frame budgets | `PERF.md` records host environment, measured results, budgets, and profiling/optimization notes; `m16_perf_check.py` enforces them in the test lane; P5 AI-active incremental frame/leak test runs in the UI package suite. |
| Playable UI interaction surface (P0–P3) | Structured engine action offers/targets/execution, turn stepping, action-argument wizards, orders/plans/tasks/standing orders/agreements/doctrine, research picker, file browser/overwrite confirm, persisted preferences, setup AI roles, find/tooltip, and full design palette/undo are exercised by `mercurius/ui/m17_test.odin` and the scripted matrix; no rule logic is duplicated in UI. |
| Playable network UI (P4) | `mercurius/ui/net_ui.odin` loopback host/join/lobby/chat/reconnect/shutdown and fog-filtered side snapshot/delta tests; shares server-authoritative engine command dispatch and projection renderer. |
| Classic audio assets and optional playback (P5) | `mercurius/ui/audio_assets.odin` decodes the existing `sounds/*.aif` uncompressed AIFF and AIFC MACE 3:1 assets to mono S16/22050 Hz with mute/volume prefs; preview opens SDL audio only for interactive runs, and `audio-probe` exercises decode headlessly (including packed AppImage). |
| P5 automated playable matrix | `mercurius/scripts/playable-matrix.sh` runs structured UI flows over `duel`, `fantasy`, `galaxy`, `ww2s-42`, combat/transport/economy/research/terrain/design/weather fixtures, deterministic dual-run replay, projection invariants, audio probe, and AI-active frame benchmark. |
| P6 mouse-driven GUI parity | `mercurius/ui/m17_test.odin` pointer/hit-test/leak tests, `mercurius/scripts/p6-mouse-matrix.sh` dual-run mouse-only replay, P6 snapshot goldens (`p6_gold_*`), and packaged AppImage pointer/menu/zoom/build smoke cover map clicks/drag, control strip, minimap, dynamic actions/unit types/materials, menus/submenus/check/disabled states, setup/double-click/rename, file-browser navigation, dialogs/steppers/help/game-over, and non-modal design drag painting. `m17_intro_nested_infantry_autostart_selection_and_move` additionally verifies classic human autofinish/autonext intro startup, nested stack selection, and pointer movement in sync and incremental sessions through engine UI APIs. |
| System-font legibility, icon strip/build palette, nested groups, authoritative build/click/auto-next, directional cursors, synchronized damage blasts | `m17_intro_build_control_nested_autonext_and_blast_feedback`, refreshed M15/P6 snapshot hashes, and `p6_mouse_matrix` mouse-only replay verify system TrueType text rendering (bundled DejaVu Sans in AppImage with classic bitmap fallback), hover-described left control icons, unit-icon/name/cost build palette with direct engine build queueing, grouping-box/split nested sprites with completeness fields, `runtime_ui_click_cell` single-attack-first click order with explicit overrun offers, `runtime_ui_autonext_unit` selection advancement, directional pan cursor roles, intro side-2 AI setup, and pre-action projection snapshots held during sequenced blast/capture beats (excluded from persistence). |
| 14px system text/layout, always-visible right-side build list with disabled rows, unique offer pictograms, bounded unit-box blasts, corrected pan signs, click-to-deselect, Reserve/Delay skip-turn advancement, and dialog overlap fixes | `m17_reserve_delay_selection_advance_and_distinct_offer_icons`, updated pointer/click tests, refreshed M15/P6 goldens, 960x600/1280x800 snapshot review, and full M0-M17/P5/P6 lane | pass (49 UI tests; all 23 GDL offer glyphs distinct; reserve/delay auto-advance; pan vectors/drag signs corrected; right-side build rows disabled for non-builders; no panel/dialog overlap at reviewed sizes) |
| Classic fog-safe unit handles/faction names, map name labels, single-attack click disengagement, allied stack grid layout, build completed+in-progress counts, and strict nearest-neighbour presentation | `m17_named_faction_handles_map_names_and_allied_stack_layout`, new `m17_ui_handles_stack.g` fixture, updated attack/disengage pointer and mouse-matrix tests, refreshed M15/P6 goldens, and full M0-M17/P5/P6 lane | pass (49 UI tests; handles like `your town Jinod`/`the independent town Vetpi` in card/tooltip/status; named map labels default on; direct enemy click attacks once and can disengage while Overrun stays offered; two allied same-cell units get distinct classic stack boxes; builder rows show `2 (1)`; SDL texture sampling is strict NEAREST) |
| High-contrast map labels, authoritative ranking scores, and post-game reveal/Continue inspection | `m17_game_over_reveals_map_and_all_units_for_inspection`, extended game-over/win assertions, refreshed M15/P6 goldens, and full M0-M17/P5/P6 lane | pass (opaque white labels with black halo; `last-side-wins` reports point-value score like `Last: 1`; game-over `show_all` reveals full terrain/unit views; Continue dismisses modal and zoom/pan work on revealed map) |
| Build-row left-click single vs right-click continuous production and 48px hover unit icon | Extended `m17_intro_build_control_nested_autonext_and_blast_feedback` real pointer-event assertions, hover-icon pixel check, and full UI lane | pass (left-click queues run 1; right-click queues authoritative continuous construct run and status feedback; hover panel renders fitted 48px sprite with name/cost/hints) |
| Left-click friendly-unit selection vs right-click always-move/enter | Updated real-pointer and P6 mouse-only transport assertions plus full UI lane | pass (left-click on a cell containing friendly units selects/cycles without moving; right-click onto friendly barge enters/loads through authoritative click resolution) |

## M16 corpus matrix summary

Latest `m16-corpus.sh` output:

```text
M16 modules: 77 total, init MATCH all, 64 full-state MATCH, 13 known oracle-save limitations
M16 tests: 32 total, 23 full-state MATCH, 1 documented reshape-OOB exception, 8 expected init errors
OK: M16 corpus parity lane passed
```

### Module classification

- **64 modules:** initialization snapshot MATCH and two-turn scripted full-state
  MATCH vs the historical oracle save, with native replay determinism verified.
- **13 historical oracle-save limitations** (native initialization snapshot
  MATCH; native two-turn playthrough succeeds deterministically; full-state
  comparison is not available because the untouched historical oracle crashes
  while saving):
  - `Error: String too long to escape!!`: `battle-test`, `battles`, `conquest`,
    `kob-maru`, `korea-2006`, `opal`, `opal-heroes`, `valhalla`,
    `valhalla-beach`, `wrath-khan`.
  - `terminate called after throwing an instance of 'char const*'`:
    `anc-near-east`, `cil`, `civ2`.
  - Artifacts under `out/mercurius/tmp/m16_corpus/modules/<name>/` record the
    oracle stderr (`oracle_error.txt`), native outputs, and init snapshots.

### `test/*.g` classification

- **23 full-state MATCH:** all non-error tests whose oracle saves work,
  including `error9`, plus initialization parity for all non-error tests.
- **8 expected init errors:** `error1`–`error8` fail cleanly with rc=1 and
  historical-style diagnostics (`no unit types defined`, `no terrain types
  defined`, `nonpositive cp`, `nonpositive hp`, `no terrain type has been
  allowed for cells`, `Cannot have more than 2 sides total!`); oracle-init also
  fails as expected.
- **1 documented reshape-OOB exception — `test/all.g`:** historical `remaster`
  applies default `world-size 60x30` after allocating smaller layers, making
  its layer/view/feature-type save output heap-OOB and nondeterministic. Native
  resizes safely and deterministically; every non-OOB field matches the oracle
  check with `--ignore-oracle-reshape-oob`, and the comparator enforces that no
  unexpected fields differ.

## Residual mismatches, limitations, and manual checks

- **Historical oracle save crashes (13 modules):** cannot obtain a full-state
  oracle comparison beyond initialization/event availability without editing
  the historical oracle; native behavior is deterministic and succeeds. This is
  an oracle limitation, not a native failure, and is explicitly classified in
  `m16_corpus.py`.
- **`test/all.g` reshape-OOB:** exact full-state oracle byte parity is
  impossible because the historical save output depends on nondeterministic
  out-of-bounds heap reads after resize. Native output is deterministic and
  all non-OOB fields match.
- **Physical desktop manual UI sign-off:** headless dummy, real headless
  Wayland (OpenGL/GLES presentation), and Xvfb X11 software-framebuffer smoke
  pass; real-desktop IME composition, fractional DPI/visual review, hardware
  cursor appearance, and manual pointer interaction sign-off remain manual
  release-gate checks (notes in `M15-UI-REVIEW.md`).
- **Windows packaging:** deferred by explicit earlier user decision; Odin
  sources avoid OS-excluding constructs and portability guard passes. Native
  Windows executable/package launch smoke remains an open follow-up.
- **Internet-facing networking:** loopback server/client with token auth,
  replay/rate/size guards, fog snapshots, reconnect, and the native network UI
  lobby/game/chat flow pass; TLS termination for internet-facing deployment
  remains a deployment note.
- **Audio hardware:** classic asset decode/resampling/volume/mute and packaged
  asset presence are automated; audible physical-device playback remains part
  of the manual desktop review, while SDL initialization is skipped for
  headless/smoke paths.
- **Memory profile:** `opal` initialization peaks around 469 MiB RSS due to its
  274 unit types/tables; ordinary modules such as `ww2s-42` stay under 20 MiB.
  This is recorded in `PERF.md` and accepted for weak-machine budgets.
