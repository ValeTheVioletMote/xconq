# Ferrugo Design Goals

Ferrugo rebuilds Xconq as a native, monolithic, cross-platform application whose
premier feature is the Game Description Language (GDL). The target is not a
generic strategy engine with a similar library: it must be recognizably the same
game, able to load and play the historical Xconq modules, with the classic
interface and assets.

## Hard product goals

### G1. GDL is the centre of the system

- Historical GDL modules (`lib/*.g` and their `.imf`/image dependencies) are the
  primary input format and the primary compatibility contract.
- GDL parsing, validation, semantics, module loading, saves, AI parameters, and
  authoring tools are first-class subsystems — not a compatibility shim.
- New syntax/extensions are versioned additions to GDL; historical modules must
  load directly without a conversion step.
- Everything GDL supports in the current `0.2.5` application is covered by the
  parity corpus and differential tests.

See `GDL.md`.

### G2. Original look and feel

- Preserve the classic Xconq desktop presentation: map-first layout, side panel,
  score/research/unit windows, classic menus and keyboard shortcuts, original
  colour palette, fonts/icons, flags/emblems, and image families.
- The interface may be implemented natively (no Tcl/Tk runtime), but it should
  reproduce the existing visual hierarchy and interaction model rather than
  redesigning the game.
- Scaling behaviour should match the remastered app's resolution-aware UI
  (reference 1920x1080, desktop DPI respected, optional override), without
  distorting the original proportions.
- Validate with side-by-side screenshots and interaction checklists against
  `0.2.5`, not subjective redesign.

### G3. Small game size

- One native executable plus data/assets; no browser runtime, Electron, Java,
  Python, Tcl/Tk, or Qt runtime dependency.
- Target compressed release package: **≤ 25 MiB per platform** (Linux AppImage,
  Windows package), aiming to remain near the current ~15 MiB AppImage scale.
- CI reports artifact sizes and fails above a documented budget. Release builds
  use stripping/LTO/size optimisation and avoid unnecessary assets/backends.
- Keep game data editable as normal library/module files where practical; pack
  only what is needed for a release image.

### G4. Functionality on weaker machines

- The app must remain usable on low-end x86-64 machines without a strong GPU or
  modern graphics stack.
- Rendering is turn-based and demand-driven; avoid continuous animation loops,
  wasteful full-map redraws, unbounded caches, and unnecessary background work.
- Provide a renderer abstraction with a low-dependency/CPU fallback path for
  systems where GPU/accelerated backends are unavailable or unreliable.
- Keep startup fast, memory bounded, and gameplay responsive on large historical
  maps (including the largest library worlds). Performance budgets are checked in
  CI and with a manual weak-machine validation pass.

### G5. Secure TCP/IP play, hosting, and optional headless hosting

- Multiplayer uses a new **server-authoritative TCP/IP protocol** with explicit
  versioning and bounded messages; do not preserve the old peer-to-peer lockstep
  wire format.
- The server validates every command, side ownership, rule legality, and
  per-side visibility. Clients receive only what their side may see.
- The GUI can host a game for LAN/Internet play and join an existing host.
- The **same executable** supports a headless server mode (`--server`), running
  without initialising any window/renderer; a feature-stripped server artifact may
  be built from the same workspace for minimal deployments.
- Secure defaults: explicit join/host flow, session tokens, authentication,
  optional/available TLS for untrusted networks, rate limits, size limits,
  malformed-input handling, and safe module/asset paths. No remote peer may
  trigger arbitrary file access or execute code.

### G6. Linux and Windows compatibility

- Primary targets: x86-64 Linux (AppImage/portable binary) and x86-64 Windows
  (portable executable/package).
- The source tree builds from the same workspace on both targets; CI has native
  Linux and Windows jobs. Cross-compilation support from Linux to Windows is
  maintained where practical, but a native Windows build is the release gate.
- Keep a Linux glibc floor comparable to the current remastered AppImage
  (2.27 unless a later documented decision changes it). No OS-specific feature
  may be required for core gameplay, saving, or headless hosting.
- Windows paths, case handling, file dialogs, fonts, and socket lifecycle are
  tested as first-class targets.

### G7. Parity with current `0.2.5`

- The parity target is the shipped `remaster` Tcl/Tk 9 application: all reachable
  gameplay, setup, UI, save/load, AI, networking, design-mode, help, and tool
  behaviour listed in `PARITY.md`.
- Parity must include the historical game library and assets, not merely a small
  demo module.
- Each vertical slice has an explicit user validation gate; no slice is closed on
  engine-only tests if the user-facing capability is part of the slice.

### G8. Native monolithic application

- Deliverable is a native desktop application, not a web app, server-only suite,
  or collection of microservices.
- Single workspace/executable architecture: GUI, engine, tools, and server mode
  share crates and deterministic semantics. No network service is required for
  single-player play.

### G9. Determinism, safety, and maintainability

- Simulation is reproducible: fixed-point/integer rule math where historical
  behaviour requires it, stable iteration order, explicit RNG streams, replayable
  command logs.
- Untrusted input (GDL modules, saves, network messages, image files) is parsed
  with bounds, fuzz/property tests, and clear diagnostics.
- Memory safety is preferred where it does not conflict with GDL compatibility;
  no hidden global mutable state, no unsafe UI/network shortcuts.
- Every compatibility quirk is named, tested, and documented.

### G10. Robust automated verification engine

- Testing is a first-class, release-blocking subsystem designed specifically to
  catch LLM-generated slips and prevent regressions.
- Maintain layered automated verification: unit/integration/property tests,
  historical-engine differential oracle tests, deterministic game/save/replay
  tests, headless golden-image UI tests, network/security adversarial tests,
  fuzzing, performance/resource/size budgets, and parity-inventory checks.
- Every chunk (`PLAN.md`) and parity item (`PARITY.md`) has explicit verification
  criteria and test coverage. No chunk is complete with failing, skipped, or
  silently normalized tests; every bug fix adds a regression test.
- CI runs the fast lane on every change and the full lane at each vertical-slice
  gate on both Linux and Windows. Tests are hermetic and deterministic.
- See `TESTING.md` for the detailed verification architecture and LLM guardrails.

## Non-goals and explicit boundaries

- No web UI, browser client, WebSocket requirement, Electron/Tauri webview, or
  HTTP static-asset server as the primary architecture.
- No redesign of Xconq's visual identity or replacement of GDL with a different
  configuration format.
- No requirement to keep the old peer-to-peer network protocol or its security
  model; “TCP/IP play” means reliable TCP sockets with the new secure protocol.
- No dependence on the `master` branch's decisions (including its removal of the
  Tcl/Tk UI).
- No mandatory support for Classic Mac OS, 32-bit targets, or mobile platforms in
  the initial parity target; document any additional platform as a later add-on.

## Budgets to verify in CI

| Budget | Target |
| --- | --- |
| Compressed package size | ≤ 25 MiB per platform; compare to 0.2.5 baseline (~15 MiB AppImage) |
| Cold start | Fast enough for the native hello/map slice; track regressions |
| Idle/play memory | Bounded and measured on large historical maps; no leaks on repeated load/unload |
| Turn/AI latency | Deterministic budgets; responsive on a weak-machine profile |
| Network limits | Explicit max frame/message size, connection limits, rate limits |
| Build constraints | Linux + Windows CI green; no unsupported runtime dependencies |
