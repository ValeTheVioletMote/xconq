# Mercurius

Fresh native Odin implementation of classic `remaster`/Xconq `0.2.5`.
The historical `kernel/`, `lib/`, `images/`, `doc/`, and `test/` trees remain
untouched and are the behavior/asset oracle. See `../MERCURIUS-PLAN.md` for the
milestone plan and `STATUS.md` for current verified progress.

## Layout

```
mercurius/
  app/         Unified headless CLI (`xconq`)
  engine/      Core version/RNG + typed runtime state and deterministic codec
  gdl/         GDL lexer/parser, module resolver, structural model, generated defs
  net/         Versioned server-authoritative protocol, headless server, client
  oracle/      Untouched skelconq runner, trace/save/event canonicalization
  trace/       `.ftrace` parser with malformed-input rejection
  ui/          CPU RGBA framebuffer (no window/GPU dependency)
  spikes/sdl3/ M1 SDL3 window/software-renderer/input/clipboard spike
  preview/     Native UI shell (CPU framebuffer + SDL3)
  tools/       Development-time definition generator (`gen_defs`)
  tests/       Fixtures, traces, reviewed goldens
  scripts/     Reproducible build/test/oracle/package/portability helpers
  containers/  Pinned development container
```

## Build and verify

The Odin compiler is pinned to `dev-2026-12` and fetched into ignored
`out/odin` (Linux SHA-256 pinned in `scripts/fetch-odin.sh`). All outputs stay
under ignored `out/`:

```sh
mercurius/scripts/build-oracle.sh     # copy historical tree to out, build skelconq
mercurius/scripts/build.sh            # build CLI + SDL3 spike + preview GUI
mercurius/scripts/test.sh             # portability, Odin tests, goldens, oracle, SDL3, P5/P6 matrices
mercurius/scripts/playable-matrix.sh  # P5 structured playable matrix + audio/fog smoke
mercurius/scripts/p6-mouse-matrix.sh  # P6 mouse-only deterministic pointer/menu/action matrix
mercurius/scripts/gen-defs.sh            # regenerate/check generated kernel defs
mercurius/scripts/package-appimage.sh   # package out/Xconq-mercurius.AppImage
```

## Launch the native UI

```sh
./out/Xconq-mercurius.AppImage
```

The AppImage opens the Mercurius responsive new-game setup UI (Esc closes
dialogs/clears selection or quits; F1 opens help; pass `--module duel` to launch
a game directly). `--cli` dispatches the bundled headless CLI:

```sh
./out/Xconq-mercurius.AppImage --cli version
```

`scripts/test.sh` uses `podman` with `localhost/mercurius-dev:latest` when
present (building the committed `containers/dev.Containerfile` on demand),
because Odin requires clang/lld and the SDL3 development libraries. The
AppImage packaging lane uses the separate `containers/package.Containerfile`
(Ubuntu 20.04/glibc 2.31 floor, minimal pinned SDL3 built with dynamic
X11/Wayland/OpenGL/GLES presentation dependencies) so the artifact runs out of
the box on Steam Deck and other modern distributions. Set `MERCURIUS_NATIVE=1`
to run tests directly on a prepared host.

## Current CLI

```sh
out/mercurius/bin/xconq version
out/mercurius/bin/xconq inventory [--repo DIR] [--out FILE]
out/mercurius/bin/xconq trace-check FILE
out/mercurius/bin/xconq oracle-init --module duel
out/mercurius/bin/xconq oracle-trace mercurius/tests/traces/combat.ftrace
out/mercurius/bin/xconq gdl-parse lib/duel.g
out/mercurius/bin/xconq gdl-check --lib lib
out/mercurius/bin/xconq gdl-model --module duel --state
out/mercurius/bin/xconq run-script --module duel --script FILE [--dump-units] [--ai] [--save-out FILE] [--load-save FILE]
out/mercurius/bin/xconq run-script --game mercurius/tests/fixtures/m5_path.g --script FILE [--dump-units] [--ai] [--side-projection SIDE]
out/mercurius/bin/xconq save-state --module duel --out FILE [--script FILE] [--save-root DIR]
out/mercurius/bin/xconq load-state FILE [--dump-full] [--dump-units] [--side-projection SIDE] [--save-root DIR]
out/mercurius/bin/xconq import-xcq historical_file.xcq [--dump-full] [--side-projection SIDE] [--save-root DIR]
out/mercurius/bin/xconq export-xcq --module duel --out FILE [--load-save FILE] [--save-root DIR]
out/mercurius/bin/xconq design-edit (--module M | --game FILE | --load-save FILE) [--script FILE] [--eval FORM] [--import-map FILE] [--export-map FILE] [--save-out FILE] [--save-root DIR] [--dump-full]
out/mercurius/bin/xconq ui-script [--lib DIR] [--save-root DIR] [--script FILE | --eval LINE]
out/mercurius/bin/xconq ui-snapshot [--lib DIR] --module NAME --out FILE.ppm [--size WxH] [--start] [--menu ACTION ...]
out/mercurius/bin/xconq ui-benchmark [--lib DIR] --module NAME [--start] [--frames N]
out/mercurius/bin/xconq audio-probe [--sounds DIR] [--cue NAME] [--volume N]
out/mercurius/bin/xconq gdl-inspect FILE [--canonical] [--out FILE] [--root DIR]
out/mercurius/bin/xconq imf-inspect FILE [--canonical] [--out FILE] [--root DIR]
out/mercurius/bin/xconq imf-convert FILE [--out FILE] [--root DIR]
out/mercurius/bin/xconq --server --module duel --port N [--bind HOST] [--auth-token T] [--host-token T] [--max-frame N] [--rate-limit N] [--max-clients N] [--max-requests N]
out/mercurius/bin/xconq client --host HOST --port N [--auth-token T] [--host-token T] [--name NAME] [--side ID] [--resume TOKEN] [--script FILE] [--command LINE] [--snapshot] [--delta-since N --base-snapshot FILE] [--shutdown]
out/mercurius/bin/xconq state-projection --game mercurius/tests/fixtures/m10_vis_matrix.g --side 1
out/mercurius/bin/xconq state-snapshot (--module NAME | --game PATH) [--seed N] [--side SIDE]
out/mercurius/bin/xconq query-action --module duel --actor 1 --action none
out/mercurius/bin/xconq query-unit --module duel --unit 1 [--viewer-side SIDE]
out/mercurius/bin/xconq query-plan --module duel --unit 1
out/mercurius/bin/xconq query-cell --module duel --x 10 --y 7 [--viewer-side SIDE]
```

`inventory` accounts for all 808 unique symbols in the historical `kernel/*.def`
files (24 actions, 17 tasks, 6 plans, 104 unique command names, 321 tables, 336
properties, 115 globals) and assigns each to a Mercurius milestone.

## Oracle rules

- Never edit `kernel/`, `lib/`, `images/`, `doc/`, or `test/` for migration work.
- The oracle is copied into `out/mercurius/oracle/build` and built unmodified.
- `oracle-init`/`oracle-trace` run `skelconq` in an isolated
  `out/mercurius/tmp/run-*` `HOME`/`XCONQHOME` with a 30 s timeout.
- Canonicalization removes only documented runtime-only fields
  (`elapsed-real-time`, `zz-run-serial-number`, `run-serial-number`), the
  historical temp save `filename`, host paths, and banners/progress output.
  Unknown save fields are preserved. Full canonical GDL formatting arrives with
  the M2 parser.

## Persistence and historical saves

`save-state`/`load-state` and `run-script --save-out`/`--load-save` use the
versioned deterministic native `MRCSAVE` v1 container (full world/side/unit/
actor/plan/task/scorekeeper/RNG/history/AI state plus runtime cursors, trailing
checksum, bounded decoding, atomic temp+fsync+rename writes, and canonical
path/symlink containment under `--save-root`).

`import-xcq` accepts historical `.xcq` GDL saves, including compressed table
tokens and legacy unit-view shapes, without re-running synthesis or turn-start.
`export-xcq` emits uncompressed space-separated `.xcq` GDL accepted by both the
native importer and historical `read.c`. Documented normalizations: transient
fields (`elapsed-real-time`, `zz-run-serial-number`, `run-serial-number`,
`filename`), the synthetic `game-saved` event, and historical writer
concatenated-token quirks. Historical oracle reload additionally refreshes some
view dates, default players, and log-start/restart events; native `.xcq`
export/reimport is exact.

## Playing from the UI (no command prompt required)

Players can launch the UI, choose a module/category/scenario/variant, configure
sides and AI roles (mplayer/ai/none-CPU/human), and start. Select own units by
clicking the map or with Tab/Shift+Tab; the action panel lists legal actions
from the engine, and parameterized actions (produce/extract/transfer/toolup/
repair/build/change-type/change-side/terrain/research/plans/tasks/standing
orders/agreements/doctrine) open structured pickers or target mode instead of a
raw command field. Click a highlighted target cell/unit or press Escape to
cancel. End Turn resolves turns (and AI turns incrementally with a busy state
and deterministic resume); F ends turn, A arms attack mode, G toggles grid, C
toggles coordinates, +/-/0 zoom, F1 opens help. Victory/defeat raises a
game-over dialog with return-to-setup/new-game.

The File menu provides a safe save-root file browser (save overwrite
confirmation; failed loads preserve the running game), Preferences (AI pacing,
autosave, audio on/off, volume, window scale, notice verbosity), Design Mode
(full palette: terrain/border/connection/coating/people/control/feature/
elevation/temperature/material/clouds/winds/view/place-unit/teleport, unit
edits, confirmed world resize, map import/export, undo), Find Unit by
id/name/type with centering, and the Network menu (Host/Join host prompts,
tokens/session resume persistence, lobby side/AI assignment, start/shutdown,
reconnect/disconnect, network chat). A hover cell tooltip shows terrain/owner
and visible unit details. Classic `sounds/*.aif` assets are decoded on demand
for optional cue playback (AIFF and AIFC MACE 3:1) and honour mute/volume;
headless paths do not initialize SDL audio. Manual physical-desktop IME/DPI/
visual review, Windows package smoke, and TLS edge deployment remain tracked
release notes.

## Native UI, assets, and snapshots

The native UI runs on the CPU RGBA framebuffer with an SDL3 presentation/input
shell. It includes the responsive new-game setup ledger (selectable GDL genre
categories, genre tags, unfinished-game toggle, variants/world size, complete
module side lists with flags/emblems, random Add Side, clipped classic preview),
a classic top-down map renderer using IMF/GIF assets with fog/overlay options,
menus/shortcuts/dialogs, side/unit/notice panels, selection/movement/combat/
action flows, save/load dialogs, command prompt, and an optional isometric
billboard view (upright classic sprites; classic top-down remains default).
`ui-script` drives deterministic headless UI events/actions and `ui-snapshot`
writes reviewed PPM screenshots; the same UI controller is used by the SDL3
shell. `mercurius/tests/ui/m17_playable_matrix.ui` plus
`mercurius/scripts/playable-matrix.sh` replay the P5 playable matrix headlessly,
and `mercurius/tests/ui/m17_mouse_only_matrix.ui` plus
`mercurius/scripts/p6-mouse-matrix.sh` replay the P6 mouse-only pointer matrix.
The native game surface includes the classic left control strip, clickable
projected minimap, paged engine-derived action panel, clickable unit-type/
material pane, menu check/radio/submenus, docked non-modal design palette, and
mouse-complete setup/dialogs/file browser; `ui-script` supports pointer events
(`mouse-click`/`mouse-move`/`mouse-down`/`mouse-up`/`mouse-drag`/`mouse-wheel`)
plus deterministic `mouse-hot`/`mouse-cell` helpers for replay. Long notices
wrap in the side log; clicking Expand opens a larger modal viewer with mouse
drag text selection, Ctrl+A/Ctrl+C and Copy/Select All clipboard actions.
Selected units use an animated black/white dashed marquee and health bar
anchored to the selected sprite; units inside transports show a muted IN
badge/inset and containing transports show a cargo count badge, with
inside/cargo details repeated in the selected unit card. Starting an
interactive UI game keeps classic autofinish enabled and auto-selects the next
ready actor, so the introductory game resolves to the completed 1st infantry
on turn 4, selected and movable.
`mercurius/M15-UI-REVIEW.md` records the visual/interaction review notes;
`mercurius/PARITY.md` records per-capability evidence and `mercurius/PERF.md`
records measured weak-machine budgets.

## Design/authoring API and GDL/IMF tools

`design-edit` applies validated scripted edits (or `--eval` forms) through the
headless engine API: terrain/border/connection/coating/people/control/feature/
elevation/temperature/material/cloud/wind/view painting, feature lifecycle,
unit create/teleport/remove/rename/property/supply/side edits, give-unit/
give-side/give-supplies, world resize, synthesis controls, and map GDL
export/import. Map import/export round-trips semantic map state through the
existing GDL parser/formatter with canonical safe-path handling and atomic
writes. `gdl-inspect` reports structural parser statistics and canonical GDL;
`imf-inspect` validates IMF family/image structure and reports counts; and
`imf-convert` emits canonical IMF GDL accepted by the same validator.

## Authoritative networking and headless server

`--server` starts a headless server with no display requirement. It uses the
full authoritative engine/rule/fog pipeline for every command; clients send
typed `MRCNET13` frames (checksummed, size/rate bounded) and never supply trusted
world state. Sessions authenticate with optional auth/host tokens, own at most
one side, expose host-only setup (side/player assignment, AI type, start), and
receive deterministic fog-filtered snapshots and byte deltas with base/target
hashes. Reconnect uses the session token and preserves side/identity; request
sequence numbers are idempotent via a bounded reply cache. Shutdown is host-only
or bounded by `--max-requests`/`--duration-ms`/`--once`; malformed/fuzz frames
are rejected safely. Loopback deployment uses token auth and these guards;
internet-facing deployments should add TLS termination at the transport edge.
