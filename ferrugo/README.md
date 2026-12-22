# Ferrugo — Xconq rebuilt around GDL

Ferrugo is the design branch for a clean-slate, native rebuild of Xconq.
**GDL is the central feature of the project**, not a compatibility add-on:
the engine, tools, UI, saves, and networking are built around loading, validating,
running, and authoring Xconq game descriptions.

This branch currently contains design documents only. No Ferrugo implementation
code exists yet.

## Reference baseline

- The behavioural reference is the `remaster` branch at the `0.2.5` release
  (the maintained Tcl/Tk 9 desktop application and its shipped game library/assets).
- Ignore the `master` branch for this design. The modernization plan copied into
  this branch was written from the 2024 baseline; Ferrugo's target is parity with
  the current `remaster` application and its historical GDL modules.
- Historical source (`kernel/`, `tcltk/`, `lib/`, `images/`, `doc/`, `test/`) stays
  intact as the compatibility oracle and asset corpus until Ferrugo reaches parity.

## Documents

| File | Purpose |
| --- | --- |
| `GOALS.md` | Product goals, hard requirements, quality bars, non-goals |
| `ARCHITECTURE.md` | Architecture, crate boundaries, native runtime, networking, packaging |
| `GDL.md` | GDL-first design, compatibility policy, versioning, tooling, tests |
| `TESTING.md` | Automated verification engine, oracle/fuzz/render/security gates, LLM guardrails |
| `PARITY.md` | Functional parity checklist measured against the current `0.2.5` app |
| `PLAN.md` | Phased vertical slices and self-contained LLM work chunks |

## Working rules for implementation agents

1. Read `README.md`, `GOALS.md`, `ARCHITECTURE.md`, `GDL.md`, and `PARITY.md`
   before starting a chunk.
2. Pick exactly one chunk from `PLAN.md`. Do not silently fold in another chunk;
   add follow-up chunks to `PLAN.md` instead.
3. Treat the existing historical implementation as the **oracle** where GDL
   behaviour is ambiguous. Characterize old behaviour with a test before
   implementing a new rule; never “clean up” legacy semantics for historical
   modules without an explicit version/compatibility decision.
4. Keep changes inside the crates/paths named by the chunk. Do not modify the
   historical build tree unless the chunk explicitly says so.
5. Testing is a core subsystem: every chunk must add or update automated tests
   (including oracle/characterization tests where relevant) and leave Linux and
   Windows builds green. Run the chunk's stated verification commands before
   committing; never weaken or silently skip a failing test.
6. Update the chunk status/notes in `PLAN.md` and, when relevant, `PARITY.md`
   in the same commit. Record surprises and newly discovered work as new chunks.
7. Preserve the licence and notices of copied assets/data. No credential,
   telemetry, or network-service assumptions.

## Chunk pickup contract

When starting a chunk, prepend this context to the work:

> Implement Ferrugo chunk `<ID>` from `ferrugo/PLAN.md`. Read the Ferrugo design
> documents first. Keep the change limited to this chunk's scope, make it
> deterministic and cross-platform, run the stated verification, update
> `PLAN.md`/`PARITY.md`, and commit. If the chunk conflicts with a design doc,
> stop and update the doc as part of the chunk rather than silently diverging.
