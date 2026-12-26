#!/usr/bin/env python3
"""M16 full corpus parity lane.

Runs every shipped lib/game.dir module and test/*.g through:
  * historical/native initialization snapshot parity (fast, all modules),
  * scripted two-turn playthrough full-state parity where historical save works,
  * deterministic native replay checks on every case,
  * explicit classification of historical oracle save limitations and error cases.
"""
import concurrent.futures
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / 'out/mercurius/bin/xconq'
OUT = ROOT / 'out/mercurius/tmp/m16_corpus'
CMP = ROOT / 'mercurius/scripts/compare_full_state.py'

# Historical skelconq truly cannot save a two-turn state for these modules:
# 10 hit its fixed-string escaper, 3 throw from the C++ AI/state path after a
# turn while retaining a valid initialization snapshot.
KNOWN_ORACLE_SAVE_FAILURES = {
    'anc-near-east': 'terminate called',
    'battle-test': 'String too long to escape',
    'battles': 'String too long to escape',
    'cil': 'terminate called',
    'civ2': 'terminate called',
    'conquest': 'String too long to escape',
    'kob-maru': 'String too long to escape',
    'korea-2006': 'String too long to escape',
    'opal': 'String too long to escape',
    'opal-heroes': 'String too long to escape',
    'valhalla': 'String too long to escape',
    'valhalla-beach': 'String too long to escape',
    'wrath-khan': 'String too long to escape',
}

EXPECTED_ERRORS = {
    'error1': 'no unit types defined',
    'error2': 'no unit types defined',
    'error3': 'no terrain types defined',
    'error4': 'nonpositive cp',
    'error5': 'nonpositive hp',
    'error6': 'no terrain type has been allowed for cells',
    'error7': 'no unit types defined',
    'error8': 'Cannot have more than 2 sides total!',
}


def run(args, timeout=120):
    p = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=timeout)
    return p.returncode, p.stdout, p.stderr.decode('utf-8', 'replace')


def make_trace(kind, identity):
    header = f'# @{kind} {identity}\n# @seed 12345\n'
    body = 'O| (1 1 finall)\nF| (1 1 finall)\nO| (1 1 finall)\nF| (1 1 finall)\n'
    return header + body


def native_playthrough(kind, identity, script_path, out_a, out_b):
    base = ['run-script', f'--{kind}', identity, '--seed', '12345',
            '--script', str(script_path), '--dump-full']
    rc, out, err = run([str(BIN)] + base)
    if rc != 0:
        return False, f'run-script rc={rc}: {err.strip()}'
    out_a.write_bytes(out)
    rc2, out2, err2 = run([str(BIN)] + base)
    if rc2 != 0:
        return False, f'run-script replay rc={rc2}: {err2.strip()}'
    out_b.write_bytes(out2)
    if out != out2:
        return False, 'native two-turn replay was not byte-identical'
    return True, ''


def oracle_init_matches(kind, identity, d):
    rc_o, out_o, err_o = run([str(BIN), 'oracle-init', f'--{kind}', identity,
                              '--seed', '12345'])
    if rc_o != 0:
        return False, f'oracle-init rc={rc_o}: {err_o.strip()}'
    rc_n, out_n, err_n = run([str(BIN), 'state-snapshot', f'--{kind}', identity,
                              '--seed', '12345'])
    if rc_n != 0:
        return False, f'state-snapshot rc={rc_n}: {err_n.strip()}'
    (d / 'init.oracle').write_bytes(out_o)
    (d / 'init.native').write_bytes(out_n)
    if out_o != out_n:
        return False, 'initialization snapshot differs'
    return True, ''


def compare_full(oracle_path, native_path, ignore_oob=False):
    args = [sys.executable, str(CMP), str(oracle_path), str(native_path)]
    if ignore_oob:
        args.append('--ignore-oracle-reshape-oob')
    rc, out, err = run(args)
    return rc == 0 and out.decode().strip() == 'MATCH', out.decode().strip()


def all_oob_diffs_bounded(oracle_path, native_path):
    rc, out, err = run([sys.executable, str(CMP), str(oracle_path),
                        str(native_path)])
    text = out.decode().splitlines()
    if rc == 0:
        return True, []
    diffs = [line for line in text if not re.match(r'^\d+ diffs$', line)]
    allowed = re.compile(r'^(layer |features:|side [0-9]+ view )')
    bad = [line for line in diffs if not allowed.match(line)]
    return not bad, bad


def check_module(mod):
    d = OUT / 'modules' / mod
    d.mkdir(parents=True, exist_ok=True)
    ok, err = oracle_init_matches('module', mod, d)
    if not ok:
        return mod, 'FAIL_INIT', err
    script = d / 'script.s'
    script.write_text('(1 1 finall)\n(1 1 finall)\n')
    ftrace = d / 'trace.ftrace'
    ftrace.write_text(make_trace('module', mod))
    ok, err = native_playthrough('module', mod, script, d / 'full1.native',
                                 d / 'full2.native')
    if not ok:
        return mod, 'FAIL_NATIVE', err
    rc_o, out_o, err_o = run([str(BIN), 'oracle-trace', str(ftrace)])
    if rc_o == 0:
        (d / 'full.oracle').write_bytes(out_o)
        ok, cmpout = compare_full(d / 'full.oracle', d / 'full1.native')
        if not ok:
            (d / 'compare.txt').write_text(cmpout + '\n')
            return mod, 'FAIL_DIFF', cmpout.splitlines()[-1] if cmpout else 'compare failed'
        return mod, 'MATCH', ''
    expected = KNOWN_ORACLE_SAVE_FAILURES.get(mod)
    if expected is None:
        return mod, 'FAIL_ORACLE', f'oracle-trace rc={rc_o}: {err_o.strip()}'
    if expected not in err_o:
        return mod, 'FAIL_ORACLE_CLASS', f'expected {expected!r}, got: {err_o.strip()}'
    (d / 'oracle_error.txt').write_text(err_o)
    return mod, 'ORACLE_SAVE_LIMITATION', expected


def check_test_case(path):
    name = path.stem
    d = OUT / 'tests' / name
    d.mkdir(parents=True, exist_ok=True)
    identity = str(path.relative_to(ROOT))
    if name in EXPECTED_ERRORS:
        script = d / 'empty.s'
        script.write_text('')
        rc, out, err = run([str(BIN), 'run-script', '--game', identity,
                            '--seed', '12345', '--script', str(script)])
        if rc != 1:
            return name, 'FAIL_ERROR', f'native rc={rc}, expected 1; stderr={err.strip()}'
        if 'runtime init error:' not in err or EXPECTED_ERRORS[name] not in err:
            return name, 'FAIL_ERROR_MSG', f'stderr={err.strip()}'
        rc_o, out_o, err_o = run([str(BIN), 'oracle-init', '--game', identity,
                                  '--seed', '12345'])
        if rc_o == 0:
            return name, 'FAIL_ORACLE_ERROR', 'oracle-init unexpectedly succeeded'
        (d / 'oracle_init_error.txt').write_text(err_o)
        (d / 'native_init_error.txt').write_text(err)
        return name, 'ERROR_EXPECTED', EXPECTED_ERRORS[name]

    ok, err = oracle_init_matches('game', identity, d)
    if not ok:
        return name, 'FAIL_INIT', err
    script = d / 'script.s'
    script.write_text('(1 1 finall)\n(1 1 finall)\n')
    ftrace = d / 'trace.ftrace'
    ftrace.write_text(make_trace('game', identity))
    ok, err = native_playthrough('game', identity, script, d / 'full1.native',
                                 d / 'full2.native')
    if not ok:
        return name, 'FAIL_NATIVE', err
    rc_o, out_o, err_o = run([str(BIN), 'oracle-trace', str(ftrace)])
    if rc_o != 0:
        return name, 'FAIL_ORACLE', f'oracle-trace rc={rc_o}: {err_o.strip()}'
    (d / 'full.oracle').write_bytes(out_o)
    if name == 'all':
        bounded, bad = all_oob_diffs_bounded(d / 'full.oracle', d / 'full1.native')
        if not bounded:
            return name, 'FAIL_DIFF', 'unexpected non-OOB diff: ' + '; '.join(bad[:3])
        ok, cmpout = compare_full(d / 'full.oracle', d / 'full1.native',
                                  ignore_oob=True)
        if not ok:
            return name, 'FAIL_DIFF', cmpout
        (d / 'oob_note.txt').write_text(
            'Historical remaster applies default world-size after layer allocation; '
            'test/all.g declares layers shorter than 60x30, so oracle layer/view reads '
            'are heap-OOB and nondeterministic. Native resizes deterministically; '
            'all non-OOB fields match.\n')
        return name, 'MATCH_OOB_EXCEPTION', ''
    ok, cmpout = compare_full(d / 'full.oracle', d / 'full1.native')
    if not ok:
        (d / 'compare.txt').write_text(cmpout + '\n')
        return name, 'FAIL_DIFF', cmpout.splitlines()[-1] if cmpout else 'compare failed'
    return name, 'MATCH', ''


def main():
    global BIN, OUT
    jobs = 4
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == '--bin':
            BIN = Path(args[i + 1]).resolve(); i += 2
        elif args[i] == '--out':
            OUT = Path(args[i + 1]).resolve(); i += 2
        elif args[i] == '--jobs':
            jobs = max(1, int(args[i + 1])); i += 2
        else:
            print(f'unknown option {args[i]}', file=sys.stderr)
            return 2
    if OUT.exists():
        shutil.rmtree(OUT)
    (OUT / 'modules').mkdir(parents=True, exist_ok=True)
    (OUT / 'tests').mkdir(parents=True, exist_ok=True)

    modules = []
    for line in (ROOT / 'lib/game.dir').read_text().splitlines():
        m = re.match(r'^\s*"([^"]+)"', line)
        if m:
            modules.append(m.group(1))
    modules = sorted(set(modules))

    failures = []
    mod_rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        for mod, status, detail in ex.map(check_module, modules):
            mod_rows.append((mod, status, detail))
    for mod, status, detail in sorted(mod_rows):
        if status.startswith('FAIL'):
            failures.append(f'module {mod}: {status}: {detail}')
    mod_counts = {}
    for _, status, _ in mod_rows:
        mod_counts[status] = mod_counts.get(status, 0) + 1

    test_paths = sorted((ROOT / 'test').glob('*.g'))
    test_rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        for name, status, detail in ex.map(check_test_case, test_paths):
            test_rows.append((name, status, detail))
    for name, status, detail in sorted(test_rows):
        if status.startswith('FAIL'):
            failures.append(f'test {name}: {status}: {detail}')
    test_counts = {}
    for _, status, _ in test_rows:
        test_counts[status] = test_counts.get(status, 0) + 1

    with (OUT / 'summary.tsv').open('w') as f:
        for mod, status, detail in sorted(mod_rows):
            f.write(f'module\t{mod}\t{status}\t{detail}\n')
        for name, status, detail in sorted(test_rows):
            f.write(f'test\t{name}\t{status}\t{detail}\n')

    print('M16 modules: '
          f'{len(modules)} total, init MATCH all, '
          f'{mod_counts.get("MATCH",0)} full-state MATCH, '
          f'{mod_counts.get("ORACLE_SAVE_LIMITATION",0)} known oracle-save limitations')
    print('M16 tests: '
          f'{len(test_paths)} total, '
          f'{test_counts.get("MATCH",0)} full-state MATCH, '
          f'{test_counts.get("MATCH_OOB_EXCEPTION",0)} documented reshape-OOB exception, '
          f'{test_counts.get("ERROR_EXPECTED",0)} expected init errors')
    if failures:
        for msg in failures:
            print('FAIL:', msg, file=sys.stderr)
        return 1
    expected_statuses = {'MATCH', 'ORACLE_SAVE_LIMITATION'}
    if any(s not in expected_statuses for _, s, _ in mod_rows):
        print('FAIL: unexpected module statuses', file=sys.stderr)
        return 1
    expected_test_statuses = {'MATCH', 'MATCH_OOB_EXCEPTION', 'ERROR_EXPECTED'}
    if any(s not in expected_test_statuses for _, s, _ in test_rows):
        print('FAIL: unexpected test statuses', file=sys.stderr)
        return 1
    print('OK: M16 corpus parity lane passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
