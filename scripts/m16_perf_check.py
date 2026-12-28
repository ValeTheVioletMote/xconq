#!/usr/bin/env python3
"""M16 weak-machine time/memory/frame budget checks.

Budgets are deliberately conservative guardrails, not benchmark targets:
  * ww2s-42 headless two-turn AI: <= 5000 ms wall, <= 128 MiB max RSS
  * opal initialization snapshot: <= 5000 ms wall (largest type corpus)
  * 960x600 CPU framebuffer UI draw: avg <= 33 ms, p95 <= 45 ms, max <= 100 ms
"""
import re
import resource
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / 'out/mercurius/bin/xconq'
TMP = ROOT / 'out/mercurius/tmp'

WW2_WALL_BUDGET_MS = 5000.0
WW2_RSS_BUDGET_MIB = 128.0
OPAL_WALL_BUDGET_MS = 5000.0
UI_AVG_BUDGET_MS = 33.0
UI_P95_BUDGET_MS = 45.0
UI_MAX_BUDGET_MS = 100.0


def run(args, timeout=30):
    return subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=timeout)


def child_maxrss_mib():
    return resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024.0


def check_ui(label, args, timeout=30):
    p = run([str(BIN)] + args, timeout=timeout)
    out = p.stdout.decode('utf-8', 'replace')
    err = p.stderr.decode('utf-8', 'replace')
    if p.returncode != 0:
        raise RuntimeError(f'UI benchmark {label} failed rc={p.returncode}: {err.strip()}')
    m = re.search(r'avg_ms=([0-9.]+) p95_ms=([0-9.]+) max_ms=([0-9.]+)', out)
    if not m:
        raise RuntimeError(f'UI benchmark {label} output not recognized: {out.strip()}')
    avg, p95, mx = (float(m.group(1)), float(m.group(2)), float(m.group(3)))
    print(f'M16 perf UI {label}: avg={avg:.2f}ms p95={p95:.2f}ms max={mx:.2f}ms')
    if avg > UI_AVG_BUDGET_MS or p95 > UI_P95_BUDGET_MS or mx > UI_MAX_BUDGET_MS:
        raise RuntimeError(
            f'UI {label} exceeded budget: avg<={UI_AVG_BUDGET_MS} '
            f'p95<={UI_P95_BUDGET_MS} max<={UI_MAX_BUDGET_MS}')


def main():
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == '--bin' and i + 1 < len(args):
            globals()['BIN'] = Path(args[i + 1]).resolve()
            i += 2
        else:
            print(f'unknown option {args[i]}', file=sys.stderr)
            return 2
    TMP.mkdir(parents=True, exist_ok=True)
    script = TMP / 'm16_perf_ww2s42.s'
    script.write_text('(1 1 finall)\n(1 1 finall)\n')

    # Run ww2s-42 first so RUSAGE_CHILDREN max RSS reflects this child.
    t0 = time.perf_counter()
    p = run([str(BIN), 'run-script', '--module', 'ww2s-42', '--seed', '12345',
             '--ai', '--script', str(script), '--dump-full'], timeout=30)
    wall_ms = (time.perf_counter() - t0) * 1000.0
    rss_mib = child_maxrss_mib()
    if p.returncode != 0:
        raise RuntimeError(f'ww2s-42 headless AI failed rc={p.returncode}: '
                           f'{p.stderr.decode("utf-8", "replace").strip()}')
    print(f'M16 perf ww2s-42 two-turn AI: wall={wall_ms:.1f}ms rss={rss_mib:.1f}MiB')
    if wall_ms > WW2_WALL_BUDGET_MS or rss_mib > WW2_RSS_BUDGET_MIB:
        raise RuntimeError(
            f'ww2s-42 exceeded budget: wall<={WW2_WALL_BUDGET_MS}ms '
            f'rss<={WW2_RSS_BUDGET_MIB}MiB')

    t0 = time.perf_counter()
    p = run([str(BIN), 'state-snapshot', '--module', 'opal', '--seed', '12345'],
            timeout=30)
    opal_ms = (time.perf_counter() - t0) * 1000.0
    if p.returncode != 0:
        raise RuntimeError(f'opal snapshot failed rc={p.returncode}: '
                           f'{p.stderr.decode("utf-8", "replace").strip()}')
    print(f'M16 perf opal init snapshot: wall={opal_ms:.1f}ms')
    if opal_ms > OPAL_WALL_BUDGET_MS:
        raise RuntimeError(f'opal init exceeded wall budget {OPAL_WALL_BUDGET_MS}ms')

    check_ui('setup', ['ui-benchmark', '--module', 'duel', '--frames', '60'])
    check_ui('game', ['ui-benchmark', '--module', 'duel', '--start', '--frames', '60'])
    print('OK: M16 performance/memory/frame budgets passed')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as exc:
        print(f'FAIL: {exc}', file=sys.stderr)
        sys.exit(1)
