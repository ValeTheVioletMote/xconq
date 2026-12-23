# Mercurius status

Date: 2026-12-23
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

Begin M2 GDL lexer/parser/evaluator and typed state using the M0 fixtures and
inventory ledger, then wire live game initialization/rules behind the existing
headless API and preview shell.
