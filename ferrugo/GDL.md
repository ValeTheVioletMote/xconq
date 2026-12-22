# GDL Design — Premier Citizen of Ferrugo

GDL (Xconq's Game Description Language) is the reason Xconq is more than one
strategy game. Ferrugo treats GDL as its primary language and compatibility
surface: the engine is driven by GDL, tools are built around GDL, and historical
`.g` modules are the main regression corpus.

## 1. Compatibility contract

### Required for historical modules
- Parse every historical `lib/*.g` and `test/*.g` module that the current
  `0.2.5` engine accepts.
- Resolve includes, base modules, default base modules, variants, conditional
  forms, type definitions, aliases, defaults, tables/forms, actions/events, AI
  parameters, world/map configuration, side/unit setup, and scorekeepers.
- Preserve observable rule semantics for historical modules — including quirks
  and warning/error acceptance behaviour that game files rely on.
- Resolve and render historical `.imf`/GIF/image assets with the same image-name
  and zoom-detail behavior as the current app.

### Explicitly separate decisions
- Legacy save/replay files: support only where covered by an adapter and parity
  corpus; otherwise document the limitation before parity closure.
- The old peer-to-peer network protocol is not required; gameplay over new TCP
  sessions is the replacement.
- New GDL syntax/extensions are versioned extensions, never a forced conversion
  of historical files.

### Source of truth
1. `doc/syntax.texi`, `doc/gdlref.texi`, `doc/design.texi`, and related manuals
   describe intended semantics.
2. Where docs and historical behaviour disagree, the existing engine is the
   characterization oracle. Add a test capturing the exact old behaviour and
   label it as a compatibility rule.
3. Never silently “fix” historical semantics. If a behavior is clearly a bug and
   we want a change, introduce it as an explicit GDL version/feature choice and
   keep the historical dialect working.

## 2. GDL pipeline

```text
source bytes
  -> lexer (symbols, strings, numbers, nested comments, source spans)
  -> S-expression parser + form structure
  -> module resolver (include/base-module/variant search roots)
  -> conditional/module expansion (variants, if/else/end-if, defines, add/set)
  -> typed semantic model (types, properties, tables, forms, worlds, sides)
  -> validation + diagnostics
  -> internal IR / game definition
  -> deterministic runtime + tools
```

### Front end rules
- Every AST node carries path/span; diagnostics are actionable and never panic.
- The parser accepts all historical syntax forms, including nested `#| ... |#`
  comments, escaped symbols, dotted/negative numbers, dice forms, variants, and
  conditional expansions.
- Module loading preserves the historical library search path and include names,
  while rejecting traversal/absolute-path escapes against configured roots.
- Resolution is explicit: missing modules/types/assets are reported with the
  referencing location, and validation mode fails on unresolved references.

### Semantic model / IR
- Model GDL concepts directly as first-class engine data: terrain/unit/material/
  advance types and subtypes, properties, tables/forms, dice, world/area/terrain
  setup, sides/players, units, actions/events, plans/tasks, doctrines,
  agreements, scorekeepers, AI parameters, and image names.
- Keep a versioned GDL dialect marker on loaded modules (historical default, new
  features opt-in). The IR can be optimized/serialized for saves or tests, but
  historical GDL remains readable source and must not require IR conversion.
- Deterministic ordering for declarations, table lookups, iteration, and event
  scheduling. Avoid hash-map iteration order in rule evaluation.

## 3. Authoring and developer tooling

Because LLM and human authors will work on games, provide:

- `xconq --check-gdl <path...>` — parse/resolve/validate with file/line/column
  diagnostics and nonzero exit on failure; usable in CI and module packaging.
- `--dump-gdl` / inspector mode for tests and debugging of resolved properties,
  tables, inheritance, and module dependencies.
- Formatter and linter rules that preserve semantics; never rewrite historical
  files automatically without explicit output selection.
- An LSP/editor-schema document or implementation as a later chunk, reusing the
  same AST/semantic data.
- Documentation of every supported property/form/table: generated inventory from
  `doc/gdlref.texi` and the historical reader/initializer, checked against the
  implementation so nothing is forgotten.

## 4. Compatibility testing strategy

The old engine remains available as an oracle during development:

- Build a corpus runner that executes the historical headless tools with fixed
  seeds, scripted commands, and normalized snapshots/events.
- Cover all library modules listed in `lib/game.dir` plus `test/*.g` modules:
  parse/validation phase first, then initialization, scripted turns, saves.
- Store golden snapshots/corpus seeds in `ferrugo/tests/`; CI fails on unexplained
  diffs. Normalize only fields that are explicitly nondeterministic in the old
  engine (with documented rationale).
- Add fuzz/property tests for lexer/parser/module resolver and malformed modules.
- Triage every module difference into: bug in new implementation, documented
  compatibility quirk, or intentional versioned change approved in docs.

## 5. Security of GDL input

- Bound token/source sizes and nesting depth; no unbounded recursion on hostile
  input.
- Resolve includes/assets only under configured library/asset roots; canonicalize
  paths and reject escapes.
- Do not execute native code or arbitrary shell commands from GDL. If sandboxed
  scenario hooks are ever added, define them as a versioned extension with
  deterministic, capability-limited execution.
- Validation mode is safe on untrusted modules: no file writes or network access.

## 6. Success criterion

> A historical game module and its assets, copied unchanged into the Ferrugo
> library layout, load, validate, initialize, and behave equivalently in Ferrugo
> — and Ferrugo's own engine and tools are driven by the same GDL model.

That is the non-negotiable definition of “still Xconq.”

## 7. Verification

GDL verification follows `TESTING.md`: every historical module is accounted for
in the corpus/parity report; parser/resolver/image/save inputs have fuzz and
property coverage; behavioral differences are caught by deterministic
differential tests against the historical engine; and chunk completion always
requires its stated GDL tests to pass on Linux and Windows.
