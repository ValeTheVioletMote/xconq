# Mercurius status

Date: 2026-12-23
Branch: `mercurius`

## Completed (verified by `mercurius/scripts/test.sh`)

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
- **M1 — Linux/toolchain portion:**
  - Pinned Odin `dev-2026-12` Linux archive SHA-256 in `fetch-odin.sh`.
  - Reproducible Ubuntu 26.04 dev container with clang/lld/SDL3/Tcl/Tk.
  - Clean Odin build of headless CLI and SDL3 spike into `out/mercurius/bin`.
  - SDL3 software renderer + CPU RGBA framebuffer upload verified with the dummy
    video driver and under a private Xvfb X11 display.
  - Window creation, event polling, text-input activation, clipboard set/get,
    resize/DPI query, and clean teardown exercised.
  - No writes outside repository output paths (`out/`).

## M1 open items

- **Windows build/package smoke:** not yet verified. The dev container has
  `lld-link` but no Windows SDK root (`-windows-sdk-root` required by the Odin
  cross-linker), and no native Windows runner is available in this
  environment. This is an explicit blocker to record, not a passing lane.
  Next step: pin a Windows SDK root or add a Windows CI runner, cross-build
  `xconq.exe`, and add a launch/action smoke test.
- **Real-display/interactive validation:** headless dummy and Xvfb paths pass;
  real-desktop IME composition, DPI scaling, and multi-window behavior still
  require manual/CI platform validation.
- **UI asset/rendering parity:** not started (M15); only the framebuffer and
  platform spike exist.

## Next chunks

1. Finish M1 Windows build/package smoke or document the chosen CI lane.
2. Begin M2 GDL lexer/parser/evaluator and typed state using the M0 fixtures
   and inventory ledger.
