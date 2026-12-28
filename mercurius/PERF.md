# Mercurius M16 performance and weak-machine budgets

Date: 2026-12-27
Branch: `mercurius`

## Measurement environment

- Host CPU: Intel Core i5-9500T @ 2.20 GHz (6 logical CPUs visible)
- Host memory: 15,251 MiB total
- Kernel: Linux 7.0.0-48-generic x86_64
- Build: pinned Odin `dev-2026-12`, `-o:speed` (optimized native binary)
- UI framebuffer: 960x600 CPU RGBA surface for automated benchmarks (native
  preview framebuffer 1280x800), headless (`ui-benchmark`, no DISPLAY/Wayland
  required)
- Package: Linux AppImage built in the pinned glibc 2.31 packaging image

All builds, temporary files, and artifacts stay under repository `out/` or the
session's approved temporary directory. Repeated measurements vary slightly
with host load; the enforced budgets leave substantial headroom.

## Budgets and measured results

| Check | Budget | Measured (M16) | Command / evidence |
|---|---:|---:|---|
| `ww2s-42` headless two-turn AI | ≤ 5000 ms wall, ≤ 128 MiB max RSS | 0.52 s wall, 17.1 MiB RSS | `/usr/bin/time -v out/mercurius/bin/xconq run-script --module ww2s-42 --seed 12345 --ai --script <two finall lines> --dump-full` |
| `opal` initialization snapshot (largest type corpus: 274 unit types) | ≤ 5000 ms wall, ≤ 512 MiB max RSS | 1.77 s wall, 468.7 MiB RSS | `/usr/bin/time -v out/mercurius/bin/xconq state-snapshot --module opal --seed 12345` |
| UI draw, 960x600 setup screen | avg ≤ 33 ms, p95 ≤ 45 ms, max ≤ 100 ms | avg 6.61 ms, p95 6.78 ms, max 8.68 ms | `out/mercurius/bin/xconq ui-benchmark --module duel --frames 60` |
| UI draw, 960x600 duel game screen | avg ≤ 33 ms, p95 ≤ 45 ms, max ≤ 100 ms | avg 7.36 ms, p95 7.66 ms, max 10.10 ms | `out/mercurius/bin/xconq ui-benchmark --module duel --start --frames 60` |
| M16 full corpus parity lane | ≤ 120 s wall on 4 workers | 19.5 s wall | `mercurius/scripts/m16-corpus.sh` |
| Linux AppImage size | ≤ 45 MiB | 8.86 MiB (9,286,848 bytes observed for build-row mouse-gesture/hover-icon follow-up build; sha256 `00907cf0e7c68dbbadab83e8415bbe96b258296c500231594abc2dda40e9bd65`) | `mercurius/scripts/package-appimage.sh` (rebuilt artifact verified on glibc 2.31 floor; UI/pointer/menu/zoom/build/network/design/audio smoke included) |
| P5 `fantasy` game screen draw with AI present | avg ≤ 33 ms, p95 ≤ 45 ms, max ≤ 100 ms | avg 10.01 ms, p95 10.52 ms, max 21.46 ms (30 frames) | `out/mercurius/bin/xconq ui-benchmark --module fantasy --start --frames 30` via `playable-matrix.sh` |
| P5 AI-active incremental turn + frame/leak check | test completes without leaks; each drawn frame < 250 ms | pass (~0.66 s including setup/draw) | `odin test mercurius/ui` test `m17_ai_turn_incremental_draw_frames_and_leak_check` |
| P6 duel game draw with controls/minimap/panel | avg ≤ 33 ms, p95 ≤ 45 ms, max ≤ 100 ms | avg 7.36 ms, p95 7.66 ms, max 10.10 ms (60 frames) | `out/mercurius/bin/xconq ui-benchmark --module duel --start --frames 60` |
| P6 `fantasy` draw with panels/minimap overlay | avg ≤ 33 ms, p95 ≤ 45 ms, max ≤ 100 ms | avg 10.01 ms, p95 10.52 ms, max 21.46 ms (30 frames) | `out/mercurius/bin/xconq ui-benchmark --module fantasy --start --frames 30` |
| P6 panel/minimap/autoscroll frame/leak guard | no leaks; avg < 80 ms, max < 250 ms | pass (16 frames, hover/edge-autoscroll cycling) | `odin test mercurius/ui` test `m17_p6_panel_minimap_autoscroll_frame_budget` |
| P6 log wrap/selection/copy + transport indicators/marquee/health bar | leak-checked test pass | pass | `odin test mercurius/ui` test `m17_log_wrap_expand_select_copy_and_transport_visibility` |
| P6 intro autostart/autonext, nested infantry selection/move regression | leak-checked test pass | pass | `odin test mercurius/ui` test `m17_intro_nested_infantry_autostart_selection_and_move` |
| System TTF text/layout, nested groups, town Build palette costs/direct queue, auto-next, chronological log scroll, directional cursors, and synchronized blast regression | leak-checked test pass | pass | `odin test mercurius/ui` test `m17_intro_build_control_nested_autonext_and_blast_feedback` |
| 14px text layout, always-visible build rows, unique offer glyphs, click-deselect, Reserve/Delay advancement, and dialog overlap regression | leak-checked test pass | pass | `odin test mercurius/ui` test `m17_reserve_delay_selection_advance_and_distinct_offer_icons` |
| Classic handles/faction names, named map labels, single-attack disengage, allied stack grid, and build completed/in-progress counts regression | leak-checked test pass | pass | `odin test mercurius/ui` test `m17_named_faction_handles_map_names_and_allied_stack_layout` |
| High-contrast outlined map labels, authoritative ranking score display, and post-game reveal/Continue map inspection regression | leak-checked test pass | pass | `odin test mercurius/ui` tests `m17_named_faction_handles_map_names_and_allied_stack_layout`, `m17_playable_matrix_representative_modules_save_load_and_game_over`, `m17_game_over_reveals_map_and_all_units_for_inspection` |

`mercurius/scripts/m16_perf_check.py` enforces the headless `ww2s-42`, `opal`
wall-time, and UI frame budgets in the M16 verification lane. Memory RSS for
`ww2s-42` is measured with `resource.getrusage(RUSAGE_CHILDREN)` while it is the
first child process; `opal` RSS is measured on the host with `/usr/bin/time -v`.

## Initialization optimization notes

The M16 corpus exposed `opal`/`opal-heroes` (274 unit types) at over three
minutes of initialization time. Profiling showed repeated O(nu³) work in
`ai_init_shared` from invoking `i_type_max_speed`, `economy_type_max_acp`, and
`econ_could_create`/`econ_u_can_carry` inside per-type/per-pair loops. The
optimized implementation computes per-type speed and max ACP once, caches
create/carry matrices and support predicates, uses the same values in the worth
functions, and stores the four UU worth tables in dense scratch arrays before
bulk insertion. Results remain identical against the oracle full-state corpus;
`opal` initialization dropped from >180 s to under 2 s, and `korea-2006` from
~26 s to ~0.6 s.

## Weak-machine guidance

- Minimum practical runtime footprint is dominated by the largest module's
  type tables (`opal`: ~469 MiB peak in this build); ordinary modules such as
  `ww2s-42` stay below 20 MiB.
- Headless CLI startup and small-module snapshots are in the low-millisecond
  range (`galaxy` ~17 ms, `ww2s-42` snapshot ~0.2 s).
- UI frame budgets assume the CPU framebuffer path with no GPU acceleration;
  measured frame times, including the P6 control strip/minimap/dynamic panel and
  unit-type/material pane, remain well below a 30 Hz frame budget.
- Audio is optional and never initialized on headless/smoke/benchmark paths;
  classic asset decode is lightweight and only invoked for actual cues when
  audio is enabled. The packaged assets ship as part of the existing `sounds/`
  tree rather than large embedded blobs.
- Windows packaging remains deferred; packet/runtime code stays portable and
  the portability guard checks all Odin sources for OS-excluding constructs.
