# Ferrugo Architecture

## 1. Shape

Ferrugo is a native Rust workspace under `ferrugo/` (the historical source tree
remains untouched as the oracle/reference corpus until parity). It builds one
GUI executable that also contains a headless server mode.

```text
ferrugo/
  Cargo.toml
  crates/
    ferrugo-gdl/       GDL lexer, parser, AST, resolver, validator, semantics, IR
    ferrugo-core/      deterministic world/engine, commands/events, AI, saves
    ferrugo-assets/    imf/GIF/image decoding, tile selection, asset cache/pack
    ferrugo-net/       TCP framing, protocol, sessions, TLS, server/client
    ferrugo-render/    map/texture rendering abstraction + CPU/GPU backends
    ferrugo-ui/        native desktop shell, panels, dialogs, input, menus
    ferrugo-app/       xconq binary: GUI mode, --server, GDL tools
    ferrugo-testkit/   shared test fixtures, scripted sessions, snapshot helpers
  docs/                design documents (this branch)
  scripts/             oracle, packaging, size/CI/test lanes
  tests/               conformance corpus, golden snapshots, fuzz seeds
```

The final executable is `xconq` (platform naming may add `.exe`/AppImage).
Optional minimal server deployments can build the same workspace with UI features
disabled; this is still the same implementation, not a second project.

## 2. Core boundaries

### Engine (`ferrugo-core`)
- Owns all game state, turn/action scheduling, rule evaluation, AI, saves/replays.
- No windowing, widgets, sockets, or filesystem UI policy.
- State uses stable integer IDs and arena/slot storage; avoid global mutable
  singletons and graph-reference cycles.
- Commands are explicit types; mutations produce events and deltas. Single-player,
  save/replay, and server sessions all execute the same command/event pipeline.
- Determinism: fixed-point/integer rule arithmetic, stable ordering, explicit RNG
  streams seeded per game/side, bounded iteration, no wall-clock rule decisions.
- Per-side views/fog filtering are an engine concept, not a UI afterthought.

### GDL (`ferrugo-gdl`)
- The only game-definition front end. Historical GDL is never “converted away”;
  it is parsed/resolved with compatibility semantics and compiled to internal IR.
- Module loading handles `game.dir`, `imf.dir`, includes, base modules, variants,
  and conditional forms.
- The same parser powers runtime loading, `--check-gdl`, tooling, and tests.
- Every diagnostic carries source path/line/column; no silent skip of a failed
  module in validation/tests.

See `GDL.md`.

### Assets (`ferrugo-assets`)
- Resolves image names from historical `.imf` files and asset search paths.
- Decodes supported legacy formats (GIF/embedded IMF pixel data) and modern image
  inputs; implements the same terrain-detail/zoom-selection policy as the current
  app so intermediate zoom levels do not collapse to flat colour.
- Produces GPU textures or CPU tile surfaces; caches scaled tiles with bounded
  memory. Asset errors are diagnostics, never panics or path escapes.
- Asset validation/import tools live here; packaging copies the historical
  library, images, and sounds.

### Native UI (`ferrugo-ui` + `ferrugo-render`)
- Rust native desktop UI using `egui`/`eframe` (or the chosen retained Rust UI
  alternative after the UI spike) on `winit`.
- Map is a dedicated custom widget backed by a render abstraction:
  - GPU path (`wgpu`/OpenGL-class backend) for normal systems.
  - CPU/software fallback for weak machines or unavailable GPU drivers.
  - Integer cell/tile compositing, texture atlases, dirty-region/demand redraw.
- Menus, side panels, dialogs, tables, text fields, scrollbars, file dialogs use
  native widgets (`rfd` for OS file pickers). Preserve the classic layout and
  visual hierarchy rather than inventing a new visual language.
- Resolution/DPI scaling follows the remastered 0.2.5 policy with an optional
  explicit scale override. No UI thread may block on network or AI work.

### Networking (`ferrugo-net`)
- New server-authoritative TCP protocol; codec is versioned and length-prefixed
  with hard size/connection/rate limits. Initial text/JSON or compact binary
  encoding is an implementation decision recorded in the protocol doc; the wire
  format is not the old Xconq lockstep protocol.
- One game-server instance per game. Sessions bind connections to sides; server
  validates commands and emits side-filtered snapshots/deltas.
- TLS is available via `rustls` for untrusted networks; authentication/session
  tokens are required for joins as appropriate. Plain local loopback/LAN is
  explicit, not an accidental default for internet exposure.
- GUI Host starts the same server core in-process on a worker/event loop and
  connects through the normal client path via loopback, so hosted play exercises
  the protocol. `xconq --server` runs the same server library without UI init.
- Headless mode must not open a display, create textures, or require X11/Wayland.

### App/CLI (`ferrugo-app`)
- `xconq`: native GUI.
- `xconq --server <module> [--port ...] [--bind ...] [--seed ...]`: headless server.
- `xconq --check-gdl <paths...>`: parse/validate modules and emit diagnostics.
- Optional dev commands for state dumps/replays are test-oriented and not exposed
  as gameplay surface.
- No web server, browser engine, or external runtime interpreter is embedded.

## 3. Runtime modes and data flow

```text
GDL module(s) ──parse──► AST ──resolve/validate──► IR/semantics
                                             │
                                      engine initialization
                                             │
             ┌───────────────────────────────┼───────────────────────────┐
             ▼                               ▼                           ▼
       native UI client <──commands/events──> engine <──commands/deltas── TCP server
       (single-player)                          │                         ▲
                                                └── saves/replays/AI ─────┘
```

- Single-player/hotseat: GUI owns an engine session directly through the core API.
- Hosted/networked: server owns engine state; UI clients render snapshots and send
  commands; fog filtering happens before serialization.
- Saves/replays use the same state/command/event model; compatibility with legacy
  save files is handled by an explicit adapter tested against the oracle.

## 4. Persistence and configuration

- Per-user data follows XDG conventions on Linux and `%APPDATA%`/appropriate
  Windows paths; `XCONQHOME`/legacy override behaviour is preserved where tested.
- Preferences and scores are plain structured files with atomic writes; no
  database runtime dependency is required for a small native app.
- Saves are atomic and versioned; save/load roundtrips and legacy save cases are
  covered by parity tests. Scores/statistics paths are contained against traversal.

## 5. Security model

- Treat GDL modules, saves, image files, and network bytes as untrusted input:
  bounded parsers, checked arithmetic, fuzzing/property tests, no panics from
  malformed data.
- Module/image include paths are restricted to configured library roots; reject
  absolute paths, `..`, and escapes while preserving legitimate historical
  subdirectories.
- Network commands are validated server-side against side ownership, action
  legality, and visibility; never trust a client to send ground truth or arbitrary
  filesystem paths.
- Bound message sizes, connection counts, rate limits, and per-turn work.
- TLS/auth are available for internet play; local LAN/loopback is documented so
  users understand the threat model.

## 6. Build and packaging

- Rust stable toolchain, reproducible cargo lockfile, pinned dependencies.
- Linux: containerised build with a documented glibc floor (keep 2.27-like
  AppImage baseline unless intentionally changed), `appimagetool` packaging, size
  gate, smoke test under Xvfb/headless.
- Windows: x86-64 MSVC CI build (native runner preferred; cross-build support via
  cargo-xwin/MinGW documented as a convenience, not the release gate).
- Artifacts ship the native executable, historical library/images/sounds, license
  notices, and desktop metadata; no debug symbols in release packages.
- Performance/weak-machine checks include CPU/software rendering fallback and
  large-map redraw tests.

## 7. Deliberate exclusions

No web client, Electron/Tauri/webview, Python/Java runtime, embedded database,
mandatory GPU, mandatory Qt/Tcl/Tk, or preservation of the old peer-to-peer
protocol. The classic UI look and the complete GDL game model are preserved.

## 8. Verification architecture

Testing is designed into the crate boundaries rather than bolted on:

- `ferrugo-gdl`, `ferrugo-core`, `ferrugo-assets`, and `ferrugo-net` expose
  deterministic test APIs and headless entry points; no display, network, or
  global process state is needed for rule/command/save tests.
- `ferrugo-render` has a CPU/software path that renders scenes to RGBA for
  golden-image tests without a window or GPU.
- `ferrugo-testkit` provides hermetic temp homes, fixed seeds, scripted command
  sessions, snapshot normalizers, and protocol test clients.
- `scripts/oracle/` builds/runs the historical headless engine as a differential
  oracle; the old source tree stays untouched.
- The robust testing engine — its layers, gates, fuzzing, performance/budget
  checks, and LLM guardrails — is specified in `TESTING.md`. It is a hard release
  gate, not optional tooling.
