# Ferrugo Testing and Verification Engine

Ferrugo is intended to be developed heavily by LLMs. The project therefore
treats automated verification as a **core product subsystem**, not a cleanup
activity: tests, oracle comparisons, fuzzing, rendering checks, budgets, and
release-blocking CI exist to catch model slips and prevent regressions.

## 1. Design principle

- Every chunk in `PLAN.md` must add or update tests and must pass the required
  verification commands before it is complete.
- No chunk may weaken, skip, delete, or normalize away a failing test without
  recording the reason in the chunk notes and adding a follow-up chunk.
- Every fixed bug gets a regression test. Every historical compatibility quirk
  gets a characterization test. Every PARITY item has an automated or explicitly
  scripted validation tied to a slice.
- Tests must be deterministic and hermetic: fixed seeds, temporary
  `XCONQHOME`/config/data directories, ephemeral loopback ports, no internet
  access, explicit timeouts, and cleanup even on failure.
- Never rely solely on “it looked right on my machine.” UI, packaging, headless
  server, and Windows behaviour are verified in CI or a recorded validation
  script.

## 2. Verification layers

### A. Rust correctness tests
- `cargo test --workspace` unit and integration tests for every crate.
- `proptest` property tests for parsers, arithmetic, dice/tables, serialization,
  snapshots/deltas, path containment, and protocol codecs.
- `cargo-fuzz` targets for GDL lexer/parser/resolver, save importer, image
  decoding (IMF/GIF), and network frame/message decoder. Seed regression corpus
  from fixed bugs.
- Sanitizer/valgrind-equivalent checks where applicable; bounds-checked safe Rust
  is preferred but unsafe blocks require targeted tests.

### B. Historical oracle differential tests
- Build the historical headless engine/tools as an oracle in
  `scripts/oracle/`, without modifying historical source.
- Inputs: every historical `lib/*.g` module listed in `lib/game.dir`, all
  `test/*.g` fixtures, associated `.imf`/images, and legacy saves where in scope.
- Oracle runner executes deterministic seed + command scripts and emits a
  normalized state/event/save snapshot.
- Ferrugo runs the same script and diffs. Normalizations are explicit, minimal,
  documented, and covered by tests; unexplained diffs fail CI.
- Corpus grows with every compatibility bug found; all modules must be accounted
  for (pass or explicitly listed gap owned by a chunk).

### C. Engine semantics and determinism tests
- Command → event → state-transition tests for movement, combat, economy,
  research, transport, visibility/fog, turn lifecycle, scorekeepers, AI budgets.
- Save → load → save equality and replay determinism across repeated runs and
  across Linux/Windows where supported.
- Per-side view tests proving hidden/fogged state never leaks through engine
  views, snapshots, deltas, saves for that side, or UI panels.
- Fixed-seed AI trace/golden tests; no wall-clock-dependent rule outcomes.

### D. Native UI and rendering tests
- Render abstractions expose a headless/software path that renders a scene to an
  RGBA buffer without opening a window; compare against golden PNGs with an
  explicit pixel tolerance policy.
- Test the classic map/panel/platform geometry at reference resolutions
  (1920x1080, 4K scale, narrow/large dialogs), scaling overrides, and all zoom
  levels including terrain-detail preservation.
- Scripted UI interaction tests: invoke menus/orders/dialogs through UI actions
  and assert resulting commands/state (not brittle coordinate-only tests where
  avoidable).
- Side-by-side screenshot checklist against `0.2.5` for each UI slice; golden
  updates require explicit command/review, never silent overwrite.
- Accessibility/keyboard shortcut/accelerator regression checks for preserved
  behaviour.

### E. Network and security tests
- Loopback integration tests: one process/server and multiple clients; host/join,
  chat, side binding, snapshots/deltas, turns, reconnect, shutdown.
- Server-authority tests: invalid/out-of-turn/unauthorized commands rejected;
  fog-integrity canary; no client-trusted ground truth.
- Adversarial tests: oversized/fragmented/malformed frames, slowloris, connection
  floods, malformed GDL/saves/images, path traversal, session token misuse;
  rate/size limits enforced.
- TLS/auth tests with ephemeral test certificates if TLS is enabled; headless
  server smoke test with no DISPLAY/GPU/window initialisation.
- Fuzz/importer soak tests run in CI and extended locally.

### F. Performance, resource, and size gates
- Benchmarks for large-map load/redraw/zoom, image cache behavior, turn/AI
  latency, startup time, memory use, and save/load on representative heavy
  modules.
- Weak-machine profile: CPU/software renderer fallback, bounded caches, no
  unbounded redraw, test under constrained resources where practical.
- Artifact size gate: compressed Linux AppImage and Windows package must report
  size and fail if above the documented budget (`GOALS.md`).
- Package smoke tests: run extracted/packed artifact headlessly and verify
  bundled assets, libraries, glibc floor, and absence of external runtime
  dependencies.

### G. Coverage and inventory tests
- GDL property/form/table inventory generated from historical docs/reader and
  checked against the implementation; missing handlers fail or appear in a
  tracked TODO list tied to chunks.
- PARITY checklist items link to automated tests or recorded manual validation
  scripts; parity is not declared from memory.
- `cargo llvm-cov`/similar coverage reports track critical crates (`gdl`, `core`,
  `net`, `render`) and gate regressions on critical paths, without chasing a
  meaningless global percentage.

## 3. Test commands and lanes

Planned workspace scripts (created in the first implementation chunk):

```sh
scripts/test-fast.sh      # fmt, clippy, unit/integration/property tests, size/check
scripts/test-full.sh      # oracle corpus, rendering goldens, network soak, budgets
scripts/test-oracle.sh    # historical oracle build/run/diff
scripts/test-network.sh   # loopback multi-client/security/soak tests
scripts/test-ui.sh        # headless golden renders and interaction tests
scripts/check-size.sh     # artifact size reporting/gate
scripts/verify-artifact.sh# unpack/pack smoke, dependency/glibc checks
```

- **Every chunk:** fast lane + the chunk's explicit verification steps (and any
  targeted full-lane tests).
- **Every vertical slice exit:** full lane green on Linux and Windows, plus the
  slice's user-validation checklist.
- **Periodic/nightly:** fuzz corpus runs, extended soak/performance runs, and
  mutation testing (`cargo-mutants`) on critical crates to detect tests that fail
  to notice broken code.

## 4. LLM guardrails

- Chunks specify concrete acceptance assertions and commands; “implement
  feature” without verification is incomplete.
- Tests are authored/updated alongside code; snapshot/golden updates use an
  explicit environment switch and include semantic assertions around the golden.
- A passing local test without running the required lane does not close a chunk.
- Prefer small deterministic fixtures and explicit expected values over vague
  smoke checks; keep at least one end-to-end test per vertical slice.
- Record newly discovered edge cases as new chunks instead of hiding them behind
  ignored tests.
- CI is the source of truth: red on either Linux or Windows blocks completion.
