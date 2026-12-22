# Ferrugo Parity Checklist

Baseline: the shipped `remaster` `0.2.5` Tcl/Tk 9 application and its historical
game library/assets. This checklist is the acceptance surface for “same
functionality we have today.” Update status and verification links as slices
land; no item may be marked done without tests or a recorded manual validation
script.

Legend: `[ ]` not implemented/verified, `[~]` in progress/partially verified,
`[x]` verified against the baseline.

| ID | Capability | 0.2.5 reference | Ferrugo slice | Verification | Status |
| --- | --- | --- | --- | --- | --- |
| P01 | Startup/welcome, game library browser, opening saved games | New Game/welcome dialog, `lib/game.dir` | V3 | UI interaction tests + manual checklist | [ ] |
| P02 | Game setup: variants, players/sides, AI type, advantage, side selection | Variants/player setup dialogs | V3, V8 | Interaction tests + oracle setup snapshots | [ ] |
| P03 | Classic map view: original layout/visuals, pan/zoom/13 zoom steps, multiple maps | `tkmap.c`, `tkconq.tcl`, scaled 0.2.5 UI | V1, V7 | Golden renders + manual side-by-side | [ ] |
| P04 | Map display toggles: grid, coverage, elevations/contours, lighting, people, control, weather, names, boundaries, meridians, show-all | View menu | V7 | Golden renders/interaction tests | [ ] |
| P05 | Side panel: flags/emblems, side list, scores, progress/reserved bar, treasury/economy, research, unit info/list | Main map side panel | V2, V7 | Golden renders + component tests | [ ] |
| P06 | Unit orders: move/return/wake/sleep/reserve/idle/delay/build/repair/change-type/attack/overrun/fire/fire-into/detonate/give/take/collect/embark/disembark/disband/terrain/plans/AI/rename/give-unit | Orders/More Orders menus | V2, V4, V5 | Command tests + oracle traces + UI interaction | [ ] |
| P07 | Combat/action resolution, events, notices, remaining rule semantics | `kernel/` actions/combat/events | V4 | Oracle differential + fuzz/regression | [ ] |
| P08 | Economy, materials, supply/backdrop, construction, research/advances, tooling, plans/tasks, doctrines, agreements, scorekeepers | GDL rules and dialogs | V5 | Oracle differential + scripted playthroughs | [ ] |
| P09 | Closeup/city, research, scores, doctrines, agreements, message/chat, find/location/unit/distance dialogs | Tk dialogs/windows | V7 | Interaction tests + golden renders | [ ] |
| P10 | Original preferences, UI scale/DPI behavior and keyboard/mouse shortcuts | 0.2.5 preferences/shortcuts | V6, V7 | Interaction tests + screenshot matrix | [ ] |
| P11 | Save game/save-as/open, atomic writes, historical save compatibility where scoped | File menu/save flow | V6 | Roundtrip + oracle save tests | [ ] |
| P12 | Scores/statistics persistence and compatibility | Scorekeeper/score files | V6 | Fixture tests + path security tests | [ ] |
| P13 | AI opponents, AI side assignment, AI may resign | Tcl/Tk AI controls + mplayer | V8 | Seeded AI trace/golden tests + UI tests | [ ] |
| P14 | Host/join TCP/IP play, side binding, chat, reconnection/error handling | Chat/host/join flow | V9 | Loopback multi-client/security tests | [ ] |
| P15 | Headless hosting via same executable (`--server`), no display/GPU init | New goal (superset of host mode) | V9 | Headless smoke/soak tests on Linux | [ ] |
| P16 | Design mode: terrain/unit editing, properties, add/remove terrain, save design | Edit/Design menu and dialogs | V10 | Interaction tests + oracle design checks | [ ] |
| P17 | New map/world synthesis controls and scenario setup | Map/new map flows | V10 | Oracle/state comparisons + UI tests | [ ] |
| P18 | Help manual access and navigation | Help menu/manual viewer | V7 | Interaction/content tests | [ ] |
| P19 | Auxiliary tools present in current release (e.g. image/IMF tooling, print/export if reachable) | Tk/Tcl auxiliary tools/menus | V10 | Inventory + parity/adapter tests | [ ] |
| P20 | Historical GDL parser/resolver/semantics and every `lib/*.g` module | `lib/game.dir`, `doc/*.texi`, kernel oracle | V1, V3–V5 | Full corpus parse/validation + oracle differential | [ ] |
| P21 | Historical assets: terrain/unit/emblem images, detail preservation at intermediate zoom, palette/fonts/icons/sounds | `lib/*.imf`, `images/`, `sounds/` | V1, V3 | Asset decode tests + golden renders | [ ] |
| P22 | Linux AppImage and Windows x86-64 build/run compatibility | Current Linux releases; Windows goal | V11 | Native CI/package smoke tests | [ ] |
| P23 | Weak-machine usability: CPU/software fallback, bounded memory, responsive large maps | Goal | V11 | Performance/weak-machine benchmark + manual pass | [ ] |
| P24 | Small artifact budget (≤25 MiB compressed target) | ~15 MiB 0.2.5 AppImage reference | V11 | CI size gate + package inspection | [ ] |
| P25 | Secure server-authoritative networking, auth/TLS options, bounded/adversarial handling | New secure replacement for old lockstep | V9 | Security/fuzz/adversarial tests | [ ] |
| P26 | Full visual/interaction parity review against 0.2.5 | Side-by-side validation | V7, V11 | Recorded screenshot/checklist review | [ ] |

## Verification rules

- Each item links to at least one automated test, golden fixture, oracle diff, or
  explicit manual validation script stored under `ferrugo/scripts/` or `tests/`.
- “Done” requires Linux and Windows CI green and the slice validation recorded.
- If a baseline capability is intentionally not carried forward, document it in
  `GOALS.md`/this table with the decision and a compatibility note instead of
  leaving it silently unchecked.
