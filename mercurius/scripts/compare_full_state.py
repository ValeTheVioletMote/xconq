#!/usr/bin/env python3
"""Compare canonical oracle full-state save text with Mercurius full dump.

This is a test-only canonicalizer/comparator. It checks sides, units,
plan/task state, world layers, features, past units, events and globals
while ignoring documented runtime-only/formatting conveniences.
"""
import json
import re
import sys


def parse_sexprs(text):
    i = 0
    n = len(text)

    def skip():
        nonlocal i
        while i < n:
            c = text[i]
            if c in ' \t\r\n':
                i += 1
            elif c == ';':
                while i < n and text[i] != '\n':
                    i += 1
            else:
                break

    def parse():
        nonlocal i
        skip()
        if i >= n:
            raise ValueError('eof')
        c = text[i]
        if c == '(':
            i += 1
            out = []
            while True:
                skip()
                if i >= n:
                    raise ValueError('unbalanced')
                if text[i] == ')':
                    i += 1
                    return out
                out.append(parse())
        if c == ')':
            raise ValueError('unexpected )')
        if c == '"':
            i += 1
            s = []
            while i < n and text[i] != '"':
                if text[i] == '\\' and i + 1 < n:
                    i += 1
                    ch = text[i]
                    s.append({'n': '\n', 'r': '\r', 't': '\t', '"': '"', '\\': '\\'}.get(ch, ch))
                else:
                    s.append(text[i])
                i += 1
            if i < n:
                i += 1
            return ('str', ''.join(s))
        if c == "'":
            i += 1
            return parse()
        if c == '|':
            i += 1
            start = i
            while i < n and text[i] != '|':
                i += 1
            tok = text[start:i]
            if i < n:
                i += 1
            return tok
        j = i
        while i < n and text[i] not in ' \t\r\n()"':
            i += 1
        tok = text[j:i]
        try:
            return int(tok)
        except ValueError:
            return tok

    out = []
    while True:
        skip()
        if i >= n:
            break
        out.append(parse())
    return out


def sval(x):
    if isinstance(x, tuple) and len(x) == 2 and x[0] == 'str':
        return x[1]
    return x


def is_list(x):
    return isinstance(x, list)


def norm_lisp(x):
    """Canonicalize parsed Lisp values so string atoms compare as plain str."""
    if isinstance(x, tuple) and len(x) == 2 and x[0] == 'str':
        return x[1]
    if isinstance(x, list):
        return [norm_lisp(v) for v in x]
    return x


def decode_rle_row2(s):
    """Decode historical write_run RLE rows (including signed numerics)."""
    out = []
    i = 0
    n = len(s)

    def read_signed(pos):
        sign = 1
        if pos < n and s[pos] == '-':
            sign = -1
            pos += 1
        j = pos
        while j < n and s[j].isdigit():
            j += 1
        if j == pos:
            return None, pos
        return sign * int(s[pos:j]), j

    def char_value(c):
        if 'a' <= c <= '~':
            return ord(c) - ord('a')
        if ':' <= c <= '[':
            return ord(c) - ord(':') + 30
        return 0

    while i < n:
        start = i
        num, j = read_signed(i)
        if num is not None:
            if j < n and s[j] == ',':
                out.append(num)
                i = j + 1
                continue
            run = num if num > 0 else 1
            i = j
            if i < n and s[i] == '*':
                i += 1
                val, k = read_signed(i)
                if val is not None:
                    i = k
                    if i < n and s[i] == ',':
                        i += 1
                elif i < n:
                    val = char_value(s[i])
                    i += 1
                else:
                    val = 0
            elif i < n:
                val = char_value(s[i])
                i += 1
            else:
                break
            out.extend([val] * run)
        else:
            if i >= n:
                break
            c = s[i]
            i += 1
            out.append(char_value(c))
    return out

def read_oracle_forms(path):
    txt = open(path, encoding='latin1').read()
    idx = txt.find('[state]\n')
    if idx >= 0:
        txt = txt[idx + len('[state]\n'):]
    return parse_sexprs(txt)


def norm_oracle_ai_data(val):
    # val is list of one binding list: [["mplayer", ["points0",...], ...]]
    if not val or not is_list(val[0]):
        return None
    binds = val[0]
    out = {}
    for b in binds[1:]:
        if not is_list(b) or len(b) < 2:
            continue
        k = sval(b[0])
        if k in ('points0', 'alpoints0'):
            out[k] = [int(sval(x)) for x in b[1:]]
        elif k in ('strengths0', 'alstrengths0'):
            rows = []
            for pair in b[1:]:
                if is_list(pair) and len(pair) >= 2:
                    sid = int(sval(pair[0]))
                    vals = [int(sval(x)) for x in pair[1]]
                    rows.append((sid, vals))
            out[k] = [vals for sid, vals in sorted(rows, key=lambda x: x[0])]
    return out or None


def parse_oracle(path):
    forms = read_oracle_forms(path)
    types = {}
    materials = []
    advances = []
    for f in forms:
        if not is_list(f) or not f:
            continue
        h = f[0]
        if h == 'unit-type':
            types[sval(f[1])] = {}
        elif h == 'material-type':
            materials.append(sval(f[1]))
        elif h == 'advance-type':
            advances.append(sval(f[1]))
    for f in forms:
        if not is_list(f) or not f or f[0] != 'unit-type':
            continue
        d = {}
        for p in f[2:]:
            if is_list(p) and len(p) >= 2:
                d[sval(p[0])] = sval(p[1])
        types[sval(f[1])] = d
    nu = len(types)
    nm = len(materials)
    na = len(advances)
    sides = {}
    units = {}
    players = {}
    side_symbols = {}
    view_forms = {}
    for f in forms:
        if is_list(f) and len(f) >= 2 and f[0] == 'player':
            try:
                pid = int(sval(f[1]))
            except (TypeError, ValueError):
                continue
            pd = {'name': '', 'config-name': '', 'display-name': '', 'ai-type-name': ''}
            for p in f[2:]:
                if is_list(p) and p:
                    k = sval(p[0])
                    if k in pd:
                        v = sval(p[1]) if len(p) > 1 else ''
                        pd[k] = '' if v is None else str(v)
            players[pid] = pd
    for f in forms:
        if is_list(f) and len(f) >= 3 and f[0] == 'side':
            sid = sval(f[1])
            sym = sval(f[2])
            if isinstance(sid, int) and isinstance(sym, str):
                side_symbols[sym] = sid
    evts = []
    past = []
    features = []
    scorekeepers = {}
    doctrines = []
    side_ai = {}
    for f in forms:
        if is_list(f) and len(f) >= 2 and f[0] == 'scorekeeper':
            try:
                skid = int(sval(f[1]))
            except (TypeError, ValueError):
                continue
            sk = {
                'id': skid, 'title': '', 'when': None, 'applies-to': None,
                'known-to': None, 'trigger': None, 'do': None,
                'triggered': 0, 'keep-score': 0, 'initial-score': 0,
                'notes': None,
            }
            for q in f[2:]:
                if is_list(q) and len(q) >= 1:
                    k = sval(q[0])
                    v = q[1] if len(q) > 1 else None
                    if k in ('title', 'notes'):
                        sk[k] = '' if v is None else sval(v)
                    elif k in ('when', 'applies-to', 'known-to', 'trigger', 'do'):
                        sk[k] = norm_lisp(v)
                    elif k == 'triggered':
                        sk[k] = int(sval(v))
                    elif k == 'keep-score':
                        sk[k] = int(sval(v))
                    elif k == 'initial-score':
                        sk[k] = int(sval(v))
            scorekeepers[skid] = sk
        elif is_list(f) and len(f) >= 2 and f[0] == 'doctrine':
            ident = f[1]
            dkey = None
            dname = ''
            if isinstance(ident, int):
                dkey = ('id', ident)
            else:
                dname = str(sval(ident))
                dkey = ('name', dname)
            d = {
                'key': dkey, 'name': dname,
                'resupply-percent': 50, 'rearm-percent': 20,
                'repair-percent': 35, 'locked': 0,
                'construction-run': [0] * nu,
            }
            for q in f[2:]:
                if is_list(q) and len(q) >= 1:
                    k = sval(q[0])
                    if k in ('resupply-percent', 'rearm-percent', 'repair-percent', 'locked'):
                        d[k] = int(sval(q[1]))
                    elif k == 'construction-run':
                        vals = [int(sval(x)) for x in q[1:]]
                        d[k] = vals[:nu] + [0] * max(0, nu - len(vals))
            doctrines.append(d)
        if not is_list(f) or not f:
            continue
        h = f[0]
        if h == 'side':
            sid = sval(f[1])
            props = {}
            for p in f[2:]:
                if is_list(p) and p:
                    if sval(p[0]) == 'standing-order':
                        props.setdefault('standing-orders', []).append(p[1:])
                    else:
                        props[sval(p[0])] = [sval(v) for v in p[1:]]
            viewkeys = {
                'terrain-view', 'terrain-view-dates', 'aux-terrain-view',
                'material-view', 'material-view-dates', 'temperature-view',
                'temperature-view-dates', 'cloud-view', 'cloud-view-dates',
                'cloud-bottom-view', 'cloud-height-view',
                'wind-view', 'wind-view-dates', 'unit-views',
            }
            if set(props.keys()).issubset(viewkeys) and sid in sides:
                vf = view_forms.setdefault(sid, {})
                for p in f[2:]:
                    if not is_list(p) or not p:
                        continue
                    vn = sval(p[0])
                    if vn == 'unit-views':
                        entries = vf.setdefault('unit-views', [])
                        for ent in p[1:]:
                            if is_list(ent) and len(ent) >= 9:
                                def fixnull(x):
                                    v = sval(x)
                                    if is_list(v) and len(v) == 1 and v[0] == 'null':
                                        return ''
                                    if v is None:
                                        return ''
                                    return str(v)
                                tname = sval(ent[0])
                                # Layout: type, siden, variable-length name,
                                # size, x, y, complete, date, id, image.
                                # Historical write omits a trailing null image
                                # token in some views, yielding 9 tokens.
                                has_image = len(ent) >= 10
                                name_end = len(ent) - 7 if has_image else len(ent) - 6
                                name_toks = ent[2:name_end]
                                name_parts = []
                                for tok in name_toks:
                                    if is_list(tok) and len(tok) == 1 and tok[0] == 'null':
                                        name_parts.append('')
                                    else:
                                        name_parts.append(str(sval(tok)))
                                name = ' '.join(name_parts).rstrip()
                                nums = [int(sval(x)) for x in ent[name_end:name_end + 6]]
                                entries.append((
                                    str(tname), int(sval(ent[1])), name,
                                    nums[0], nums[1], nums[2], nums[3], nums[4], nums[5],
                                    fixnull(ent[-1]) if has_image else '',
                                ))
                    else:
                        rows = []
                        for row in p[1:]:
                            txt = sval(row)
                            if isinstance(txt, str):
                                rows.append(decode_rle_row2(txt))
                        vf.setdefault(vn, []).append(rows)
                continue
            if 'ai-data' in props:
                side_ai[sid] = norm_oracle_ai_data(props.get('ai-data'))
            sides[sid] = props
        elif h == 'independent-units':
            props = {}
            for p in f[1:]:
                if is_list(p) and p:
                    props[sval(p[0])] = [sval(v) for v in p[1:]]
            if 'ai-data' in props:
                side_ai[0] = norm_oracle_ai_data(props.get('ai-data'))
            sides[0] = props
        elif h in types:
            x = f[1]
            y = f[2]
            side = sval(f[3])
            if isinstance(side, str) and side in side_symbols:
                side = side_symbols[side]
            props = {}
            uid = None
            for p in f[4:]:
                if is_list(p) and p:
                    k = sval(p[0])
                    vals = [sval(v) for v in p[1:]]
                    if k == '#':
                        uid = vals[0]
                    elif k == 'plan':
                        props['plan'] = p
                    else:
                        props[k] = vals
            if uid is None:
                uid = -1
            units[uid] = {'type': h, 'x': x, 'y': y, 'side': side, 'props': props, 'raw': f}
        elif h == 'evt':
            evts.append(f)
        elif h == 'exu':
            past.append(f)
        elif h == 'area' and len(f) > 1 and is_list(f[1]) and f[1] and f[1][0] == 'features':
            entries = []
            for arg in f[1][1:]:
                if is_list(arg):
                    if arg and is_list(arg[0]):
                        entries.extend(arg)
                    elif len(arg) >= 3:
                        entries.append(arg)
            for entry in entries:
                if is_list(entry) and len(entry) >= 3:
                    features.append((int(entry[0]), sval(entry[1]), sval(entry[2])))
    return {
        'types': types, 'materials': materials, 'advances': advances,
        'sides': sides, 'units': units, 'players': players,
        'evts': evts, 'past': past,
        'features': features, 'nu': nu, 'nm': nm, 'na': na,
        'scorekeepers': scorekeepers, 'doctrines': doctrines,
        'side_views': view_forms, 'side_ai': side_ai,
    }


def parse_ival_text(text):
    forms = parse_sexprs(text)
    v = forms[0] if forms else None
    if isinstance(v, str) and v == 'nil':
        return None
    return v


def parse_native(path):
    sides = {}
    units = {}
    evts = []
    past = []
    globals_ = {}
    features = []
    players = {}
    scorekeepers = {}
    doctrines = {}
    side_layers = {}
    side_uviews = {}
    side_ai = {}
    cur_unit = None
    cur_side = None
    cur_sk = None
    layer_remaining = 0
    layer_kind = ''
    layer_sid = 0
    layer_param = 0
    layer_rows = []
    for line in open(path, encoding='latin1'):
        line = line.rstrip('\n')
        if layer_remaining > 0:
            vals = [int(x) for x in line.split()] if line.strip() else []
            layer_rows.append(vals)
            layer_remaining -= 1
            if layer_remaining == 0:
                side_layers.setdefault(layer_sid, {}).setdefault(layer_kind, []).append((layer_param, layer_rows))
            continue
        if line.startswith('side-layer '):
            parts = line.split()
            layer_kind = parts[1]
            layer_sid = int(parts[2])
            layer_param = int(parts[3])
            w = int(parts[4]); h = int(parts[5])
            layer_rows = []
            layer_remaining = h
            if layer_remaining == 0:
                side_layers.setdefault(layer_sid, {}).setdefault(layer_kind, []).append((layer_param, layer_rows))
            continue
        if line.startswith('side-unit-view '):
            m = re.match(r'^side-unit-view (-?\d+) ("(?:[^"\\]|\\.)*") ((?:-?\d+ ){7})("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*")$', line)
            if m:
                sid = int(m.group(1))
                tname = json.loads(m.group(2))
                nums = [int(x) for x in m.group(3).split()]
                name = json.loads(m.group(4))
                image = json.loads(m.group(5))
                # native nums: siden,size,x,y,complete,date,uid
                if len(nums) == 7:
                    side_uviews.setdefault(sid, []).append((
                        tname, nums[0], name.rstrip(), nums[1], nums[2], nums[3],
                        nums[4], nums[5], nums[6], image,
                    ))
            continue
        if line.startswith('scorekeeper '):
            parts = line.split()
            sid = int(parts[1])
            cur_sk = {
                'id': sid, 'title': '', 'when': None, 'applies-to': None,
                'known-to': None, 'trigger': None, 'do': None,
                'triggered': 0, 'keep-score': 0, 'initial-score': 0,
                'notes': None,
            }
            scorekeepers[sid] = cur_sk
            continue
        if line.startswith('scorekeeper-str title '):
            cur_sk['title'] = json.loads(line[len('scorekeeper-str title '):])
            continue
        if line.startswith('scorekeeper-lisp '):
            rest = line[len('scorekeeper-lisp '):]
            key, _, txt = rest.partition(' ')
            cur_sk[key] = norm_lisp(parse_ival_text(txt.strip()))
            continue
        if line.startswith('scorekeeper-int '):
            parts = line.split()
            cur_sk[parts[1]] = int(parts[2])
            continue
        if line.startswith('scorekeeper-mask '):
            continue
        if line.startswith('doctrine '):
            m = re.match(r'^doctrine (-?\d+) ("(?:[^"\\]|\\.)*") (-?\d+) (-?\d+) (-?\d+) (-?\d+)$', line)
            if m:
                did = int(m.group(1))
                doctrines[did] = {
                    'id': did, 'name': json.loads(m.group(2)),
                    'resupply-percent': int(m.group(3)),
                    'rearm-percent': int(m.group(4)),
                    'repair-percent': int(m.group(5)),
                    'locked': int(m.group(6)),
                    'construction-run': [0] * 64,
                }
            continue
        if line.startswith('doctrine-construction-run '):
            parts = line.split()
            did = int(parts[1])
            if did in doctrines:
                doctrines[did]['construction-run'] = [int(x) for x in parts[2:]]
            continue
        if line.startswith('player '):
            m = re.match(r'^player (-?\d+) ("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*")(?: -?\d+ -?\d+)?$', line)
            if m:
                players[int(m.group(1))] = {
                    'name': json.loads(m.group(2)),
                    'config-name': json.loads(m.group(3)),
                    'display-name': json.loads(m.group(4)),
                    'ai-type-name': json.loads(m.group(5)),
                }
            continue
        if line.startswith('side '):
            cur_side = int(line.split()[1])
            sides[cur_side] = {}
            cur_unit = None
        elif line.startswith('unit ') and len(line.split()) > 1 and line.split()[1].isdigit():
            parts = line.split()
            uid = int(parts[1])
            cur_unit = uid
            cur_side = None
            units[uid] = {'type': ' '.join(parts[3:]), 'props': {}}
        elif line.startswith('unit-int '):
            parts = line.split()
            units[cur_unit]['props'][parts[1]] = int(parts[2])
        elif line.startswith('unit-str '):
            m = re.match(r'unit-str (\S+) (.*)', line)
            s = json.loads(m.group(2)) if m.group(2).startswith('"') else m.group(2)
            units[cur_unit]['props'][m.group(1)] = s
        elif line.startswith('unit-list '):
            parts = line.split()
            units[cur_unit]['props'][parts[1]] = [int(x) for x in parts[2:]]
        elif line.startswith('unit-plan-tasks '):
            txt = line[len('unit-plan-tasks '):].strip()
            units[cur_unit]['props']['plan-tasks'] = parse_ival_text(txt) if txt else None
        elif line.startswith('unit-plan-goal '):
            txt = line[len('unit-plan-goal '):].strip()
            units[cur_unit]['props']['plan-goal'] = parse_ival_text(txt)
        elif line.startswith('unit-plan-formation '):
            txt = line[len('unit-plan-formation '):].strip()
            units[cur_unit]['props']['plan-formation'] = parse_ival_text(txt)
        elif line.startswith('side-int '):
            parts = line.split()
            sides[cur_side][parts[1]] = int(parts[2])
        elif line.startswith('side-str '):
            m = re.match(r'side-str (\S+) (.*)', line)
            s = json.loads(m.group(2)) if m.group(2).startswith('"') else m.group(2)
            sides[cur_side][m.group(1)] = s
        elif line.startswith('side-list '):
            parts = line.split()
            k = parts[1]
            cnt = int(parts[2])
            sides[cur_side][k] = [int(x) for x in parts[3:3 + cnt]]
        elif line.startswith('side-i64-list '):
            parts = line.split()
            k = parts[1]
            cnt = int(parts[2])
            sides[cur_side][k] = [int(x) for x in parts[3:3 + cnt]]
        elif line.startswith('side-standing-order '):
            txt = line[len('side-standing-order '):].strip()
            sides[cur_side].setdefault('standing-orders', []).append(parse_ival_text(txt))
        elif line.startswith('side-udoctrine'):
            parts = line.split()
            sides[cur_side]['__udoctrine'] = [int(x) for x in parts[1:]]
        elif line.startswith('side-default-doctrine'):
            pass
        elif line.startswith('side-namers '):
            sides[cur_side]['unit-namers'] = [json.loads(x) for x in re.findall(r'"(?:[^"\\]|\\.)*"', line)]
        elif line.startswith('side-ai-data-mplayer '):
            parts = line.split()
            k = parts[1]
            ai = side_ai.setdefault(cur_side, {})
            if k in ('points0', 'alpoints0'):
                ai[k] = [int(x) for x in parts[2:]]
            elif k in ('strengths0', 'alstrengths0'):
                rows = ai.setdefault(k, [])
                if len(parts) >= 2:
                    sid = int(parts[2])
                    rows.append((sid, [int(x) for x in parts[3:]]))
        elif line.startswith('side-ai-data-mplayer'):
            pass
        elif line.startswith('hist-event '):
            evts.append(line)
        elif line.startswith('past-unit\t'):
            past.append(line)
        elif line.startswith('feature '):
            parts = line[len('feature '):].split('\t')
            if len(parts) >= 3:
                fid = int(parts[0])
                ftype = parts[1]
                fname = parts[2]
                nums = [int(x) for x in parts[3].split()] if len(parts) > 3 and parts[3].strip() else []
                features.append((fid, ftype, fname, nums))
        elif line.startswith('global '):
            globals_[line] = None
    return {
        'sides': sides, 'units': units, 'players': players,
        'evts': evts, 'past': past,
        'globals': globals_, 'features': features,
        'scorekeepers': scorekeepers, 'doctrines': doctrines,
        'side_layers': side_layers, 'side_uviews': side_uviews,
        'side_ai': {sid: {
            k: ([vals for _, vals in sorted(v, key=lambda x: x[0])] if k in ('strengths0', 'alstrengths0') else v)
            for k, v in ai.items()
        } or None for sid, ai in side_ai.items()},
    }


def norm_oracle_side(o, sid, nu, na, nsides):
    p = o['sides'].get(sid, {})
    d = {}
    strings = {
        'name': '', 'long-name': '', 'short-name': '', 'noun': '',
        'plural-noun': '', 'adjective': '', 'color': '', 'emblem-name': '',
        'class': '',
    }
    for k, v in strings.items():
        vals = p.get(k, [])
        d[k] = str(vals[0]) if vals else v

    def getint(k, default):
        v = p.get(k, [])
        if not v:
            return default
        x = v[0]
        if x == 'true':
            return 1
        if x == 'false':
            return 0
        return int(x)

    d['active'] = getint('active', 1)
    d['priority'] = getint('priority', -1)
    d['status'] = getint('status', 0)
    d['finished-turn'] = getint('finished-turn', 0)
    d['willing-to-draw'] = getint('willing-to-draw', 0)
    d['advantage'] = getint('advantage', 1)
    d['advantage-min'] = getint('advantage-min', 1)
    d['advantage-max'] = getint('advantage-max', 1)
    d['controlled-by'] = getint('controlled-by', -1)
    d['self-unit'] = getint('self-unit', 0)
    d['player'] = getint('player', -1)
    d['default-doctrine'] = getint('default-doctrine', 0)
    d['current-advance'] = getint('current-advance', -3 if na > 0 else 0)
    d['advance-goal'] = getint('advance-goal', -1 if na > 0 else 0)

    def getarr(k, default, length):
        v = p.get(k)
        if v is None:
            return [default] * length
        return [int(x) for x in v[:length]] + [default] * max(0, length - len(v))

    d['next-numbers'] = getarr('next-numbers', 0, nu)
    d['advances-done'] = getarr('advances-done', 0, na)
    d['treasury'] = getarr('treasury', 0, o['nm'])
    d['scores'] = [int(x) for x in (p.get('scores') or [])]
    d['gain-counts'] = getarr('gain-counts', 0, nu * 4)
    d['loss-counts'] = getarr('loss-counts', 0, nu * 7)
    d['could-act-with'] = getarr('could-act-with', 257 if sid != 0 else 0, nu)
    d['could-construct'] = getarr('could-construct', 257, nu)
    d['could-develop'] = getarr('could-develop', 257, nu)
    d['could-research'] = getarr('could-research', 257, na)
    d['start-with'] = getarr('start-with', 0, nu)
    d['tech'] = getarr('tech', 0, nu)
    d['init-tech'] = getarr('init-tech', 0, nu)
    d['already-seen'] = getarr('already-seen', -1, nu)
    d['already-seen-independent'] = getarr('already-seen-independent', -1, nu)
    d['trusts'] = getarr('trusts', 0, nsides)
    d['trades'] = getarr('trades', 0, nsides)
    d['unit-namers'] = p.get('unit-namers', [''] * nu)
    return d


def norm_oracle_task(task):
    out = [sval(x) for x in task]
    # Keep task names as strings and numeric args as ints.
    if out and isinstance(out[0], str):
        return tuple(out)
    return None


def norm_oracle_plan_tasks(plan):
    if plan is None:
        return None
    for q in plan[3:]:
        if is_list(q) and q and q[0] == 'tasks':
            return [norm_oracle_task(t) for t in q[1:] if is_list(t)]
    return None


def norm_native_task(task):
    if not is_list(task) or not task:
        return None
    return tuple(sval(x) for x in task)


def norm_native_plan_tasks(tasks):
    if tasks is None:
        return None
    if not is_list(tasks):
        return ['invalid']
    return [norm_native_task(t) for t in tasks]


def norm_unit(o, uid, uform, nsides=None):
    if nsides is None:
        nsides = len(o['sides'])
    typ = uform['type']
    td = o['types'][typ]
    p = uform['props']

    def getp(k, default):
        v = p.get(k)
        if v is None:
            return default
        if isinstance(v, list) and v:
            x = v[0]
            if x == 'true':
                return 1
            if x == 'false':
                return 0
            return x
        return v

    def getarr(k, default, length):
        v = p.get(k)
        if v is None:
            return [default] * length
        return [int(x) for x in v[:length]] + [default] * max(0, length - len(v))

    d = {}
    d['x'] = int(uform['x'])
    d['y'] = int(uform['y'])
    d['z'] = getp('z', 0)
    d['side'] = int(uform['side'])
    d['origside'] = getp('os', int(uform['side']))
    d['hp'] = getp('hp', int(td.get('hp-max', 1)))
    d['cp'] = getp('cp', int(td.get('cp', 1)))
    d['cxp'] = getp('cxp', 0)
    d['morale'] = getp('mo', 0)
    d['number'] = getp('nb', 0)
    d['tracking'] = getp('trk', 0)
    d['point-value'] = getp('point-value', -1)
    d['appear'] = getp('appear', -1)
    d['disappear'] = getp('disappear', -1)
    d['size'] = getp('size', 0)
    d['reach'] = getp('reach', int(td.get('reach', 0)))
    d['usedcells'] = getp('usedcells', 0)
    d['maxcells'] = getp('maxcells', 1)
    base_acp = int(td.get('acp-per-turn', 0))
    d['acp'] = getp('acp', base_acp)
    d['acp0'] = getp('acp0', base_acp)
    d['curadvance'] = getp('curadvance', -1)
    d['population'] = getp('population', 1)
    d['cp-stash'] = getp('cp-stash', 0)
    d['creation-id'] = getp('creation-id', 0)
    d['transport'] = getp('in', 0)
    d['name'] = str(getp('n', ''))
    d['image-name'] = str(getp('image-name', ''))
    d['supply'] = getarr('m', -1, o['nm'])
    d['prod'] = getarr('prod', 0, o['nm'])
    d['tooling'] = getarr('tp', 0, o['nu'])
    d['opinions'] = getarr('opinions', 0, nsides)
    plan = None
    for q in uform['raw'][4:]:
        if is_list(q) and q and q[0] == 'plan':
            plan = q
    if plan is None:
        d['plan-present'] = 0
    else:
        d['plan-present'] = 1
        pt = plan[1]
        names = ['None', 'Passive', 'Defensive', 'Exploratory', 'Offensive', 'Improving']
        d['plan-type'] = names.index(pt) if isinstance(pt, str) and pt in names else -1
        d['plan-creation-turn'] = int(plan[2])
        pd = {}
        for q in plan[3:]:
            if is_list(q) and len(q) >= 2:
                pd[q[0]] = q[1]

        def pb(k, df):
            v = pd.get(k)
            if v is None:
                return df
            return 1 if v == 'true' else (0 if v == 'false' else int(v))

        d['plan-initial-turn'] = pb('initial-turn', 0)
        d['plan-final-turn'] = pb('final-turn', 0)
        d['plan-asleep'] = pb('asleep', 0)
        d['plan-reserve'] = pb('reserve', 0)
        d['plan-delayed'] = pb('delayed', 0)
        d['plan-wait'] = pb('wait', 0)
        d['plan-aicontrol'] = pb('ai-control', 1)
        d['plan-supply-alarm'] = pb('supply-alarm', 1)
        d['plan-supply-is-low'] = pb('supply-is-low', 0)
        d['plan-wait-transport'] = pb('wait-transport', 0)
        d['plan-tasks'] = norm_oracle_plan_tasks(plan)
        d['plan-goal'] = None
        d['plan-formation'] = None
        for q in plan[3:]:
            if is_list(q) and len(q) >= 2:
                if q[0] == 'goal':
                    d['plan-goal'] = q[1:]
                elif q[0] == 'formation':
                    d['plan-formation'] = q[1:]
    return d


def norm_oracle_past(form):
    vals = [sval(x) for x in form[1:]]
    while len(vals) < 5:
        vals.append(0)
    pid = int(vals[0])
    typ = vals[1]
    x = int(vals[2])
    y = int(vals[3])
    side = int(vals[4])
    z = 0
    name = ''
    number = 0
    for q in form[5:]:
        if is_list(q) and q:
            k = q[0]
            v = sval(q[1]) if len(q) > 1 else None
            if k == 'z':
                z = int(v)
            elif k == 'n':
                name = str(v)
            elif k == 'nb':
                number = int(v)
    return (pid, typ, x, y, z, side, name, number)


def norm_native_past(line):
    p = line.split('\t')
    name = json.loads(p[7]) if p[7].startswith('"') else p[7]
    return (int(p[1]), p[2], int(p[3]), int(p[4]), int(p[5]), int(p[6]), name, int(p[8]))


def fmt_val(v):
    if isinstance(v, tuple) and v[0] == 'str':
        return json.dumps(v[1])
    if isinstance(v, list):
        return '(' + ' '.join(fmt_val(x) for x in v) + ')'
    return str(v)


def norm_globals_oracle(forms):
    g = {}
    for f in forms:
        if isinstance(f, list) and f and f[0] == 'set':
            k = sval(f[1])
            v = f[2] if len(f) > 2 else None
            g[k] = v
    return g


def norm_globals_native(lines):
    g = {}
    for line in lines:
        if line.startswith('global int '):
            p = line.split()
            g[p[2]] = int(p[3])
        elif line.startswith('global str '):
            m = re.match(r'global str (\S+) (.*)', line)
            g[m.group(1)] = json.loads(m.group(2))
        elif line.startswith('global lisp '):
            m = re.match(r'global lisp (\S+) (.*)', line)
            g[m.group(1)] = m.group(2)
    return g


def parse_oracle_layers(forms):
    layers = {}

    def add(kind, idv, args):
        strings = [a[1] for a in args if isinstance(a, tuple) and a[0] == 'str']
        if strings:
            rows = [decode_rle_row2(s) for s in strings]
            mult, adder = 1, 0
            for a in args:
                if is_list(a) and a and a[0] == 'xform' and len(a) >= 3:
                    mult = int(a[1])
                    adder = int(a[2])
            if mult != 1 or adder != 0:
                rows = [[v * mult + adder for v in row] for row in rows]
            layers[(kind, idv)] = rows

    for f in forms:
        if not isinstance(f, list) or not f or f[0] != 'area':
            continue
        if len(f) < 2 or not isinstance(f[1], list) or not f[1]:
            continue
        kind = f[1][0]
        args = f[1][1:]
        if kind == 'terrain':
            add('terrain', 0, args)
        elif kind == 'aux-terrain':
            add('aux', args[0], args[1:])
        elif kind == 'material':
            add('material', args[0], args[1:])
        elif kind == 'people-sides':
            add('people-sides', 0, args)
        elif kind == 'control-sides':
            add('control-sides', 0, args)
        elif kind == 'elevations':
            add('elevations', 0, args)
        elif kind == 'temperatures':
            add('temperatures', 0, args)
        elif kind == 'clouds':
            add('clouds', 0, args)
        elif kind == 'winds':
            add('winds', 0, args)
        elif kind == 'user':
            add('user', 0, args)
        elif kind == 'features':
            # Feature metadata list entries are skipped by add(); rows follow.
            add('features-map', 0, args)
    return layers


def parse_native_layers(lines):
    layers = {}
    i = 0
    while i < len(lines):
        line = lines[i]
        parts = line.split()
        if line.startswith('layer '):
            kind = parts[1]
            idv = int(parts[2])
            w = int(parts[3])
            h = int(parts[4])
            rows = []
            for _ in range(h):
                i += 1
                vals = [int(x) for x in lines[i].split()] if lines[i].strip() else []
                rows.append(vals)
            layers[(kind, idv)] = rows
        i += 1
    return layers


def parse_oracle_events(forms):
    out = []
    for f in forms:
        if isinstance(f, list) and f and f[0] == 'evt':
            date = f[1]
            name = f[2]
            obs = f[3]
            data = f[4:]
            out.append((date, name, obs, data))
    return out


def parse_native_events(lines):
    out = []
    for line in lines:
        if line.startswith('hist-event '):
            parts = line.split()
            date = int(parts[1])
            name = parts[2]
            obs = parts[3]
            data = parts[4:]
            out.append((date, name, obs, data))
    return out


def compare(oracle_path, native_path):
    oforms = read_oracle_forms(oracle_path)
    nlines = open(native_path, encoding='latin1').read().splitlines()
    o = parse_oracle(oracle_path)
    n = parse_native(native_path)
    nsides = len(o['sides'])
    nu = o['nu']
    na = o['na']
    diffs = []

    if set(o['sides'].keys()) != set(n['sides'].keys()):
        diffs.append(f"side ids oracle={sorted(o['sides'])} native={sorted(n['sides'])}")
    for sid in sorted(o['sides'].keys() & n['sides'].keys()):
        od = norm_oracle_side(o, sid, nu, na, nsides)
        nd = n['sides'][sid]
        for k, v in od.items():
            if k == 'unit-namers':
                continue
            nv = nd.get(k)
            if isinstance(v, list):
                if nv is None:
                    nv = []
                if isinstance(nv, list) and len(nv) != len(v) and k in (
                    'trusts', 'trades', 'advances-done', 'could-research', 'scores'
                ):
                    if len(nv) > len(v) and any(x != 0 for x in nv[len(v):]):
                        diffs.append(f"side {sid} {k}: oracle len{len(v)} {v} native len{len(nv)} {nv}")
                        continue
                    nv = nv[:len(v)] + [0] * max(0, len(v) - len(nv))
                if nv != v:
                    diffs.append(f"side {sid} {k}: oracle={v} native={nv}")
            else:
                if nv is None:
                    nv = '' if isinstance(v, str) else 0
                if nv != v:
                    diffs.append(f"side {sid} {k}: oracle={v} native={nv}")
        oorders = o['sides'].get(sid, {}).get('standing-orders', [])
        norders = n['sides'].get(sid, {}).get('standing-orders', [])
        if oorders != norders:
            diffs.append(f"side {sid} standing-orders: oracle={oorders} native={norders}")
        oai = o.get('side_ai', {}).get(sid)
        nai = n.get('side_ai', {}).get(sid)
        if oai != nai:
            diffs.append(f"side {sid} ai-state: oracle={oai} native={nai}")

    # Side view layers and unit views (fog/secrecy projection storage).
    ovs = o.get('side_views', {})
    nvs = n.get('side_layers', {})
    nuv = n.get('side_uviews', {})
    all_vsids = sorted(set(ovs.keys()) | set(nvs.keys()) | set(nuv.keys()))
    for sid in all_vsids:
        ov = ovs.get(sid, {})
        nl = nvs.get(sid, {})
        for kind in sorted(set(ov.keys()) | set(nl.keys())):
            if kind == 'unit-views':
                continue
            orows = ov.get(kind, [])
            nrows = [rows for _param, rows in sorted(nl.get(kind, []), key=lambda x: x[0])]
            if orows != nrows:
                diffs.append(f"side {sid} view {kind}: oracle={orows[:2]} native={nrows[:2]}")
        ouviews = ov.get('unit-views', [])
        nuviews = nuv.get(sid, [])
        if ouviews != nuviews:
            diffs.append(f"side {sid} unit-views: oracle={ouviews[:4]} native={nuviews[:4]}")

    # Scorekeepers (oracle's write_scorekeepers mistakenly writes who into known-to).
    if set(o['scorekeepers'].keys()) != set(n['scorekeepers'].keys()):
        diffs.append(f"scorekeeper ids oracle={sorted(o['scorekeepers'])} native={sorted(n['scorekeepers'])}")
    for skid in sorted(o['scorekeepers'].keys() & n['scorekeepers'].keys()):
        od = o['scorekeepers'][skid]
        nd = n['scorekeepers'][skid]
        for k in ('title', 'when', 'applies-to', 'trigger', 'do', 'notes',
                  'triggered', 'keep-score', 'initial-score'):
            if od.get(k) != nd.get(k):
                diffs.append(f"scorekeeper {skid} {k}: oracle={od.get(k)!r} native={nd.get(k)!r}")
        if od.get('known-to') != nd.get('applies-to'):
            diffs.append(
                f"scorekeeper {skid} known-to(write-quirk): oracle={od.get('known-to')!r} native={nd.get('applies-to')!r}"
            )

    # Doctrines.
    o_docs = o['doctrines']
    n_by_id = n['doctrines']
    n_by_name = {d['name']: d for d in n_by_id.values() if d.get('name')}
    matched_native = set()
    for od in o_docs:
        if od['key'][0] == 'name':
            nd = n_by_name.get(od['key'][1])
        else:
            nd = n_by_id.get(od['key'][1])
        if nd is None:
            diffs.append(f"doctrine {od['key']}: missing in native")
            continue
        matched_native.add(nd['id'])
        for k in ('name', 'resupply-percent', 'rearm-percent', 'repair-percent', 'locked'):
            if od.get(k) != nd.get(k):
                diffs.append(f"doctrine {od['key']} {k}: oracle={od.get(k)!r} native={nd.get(k)!r}")
        ocr = od.get('construction-run', [])
        ncr = nd.get('construction-run', [])[:nu]
        ncr = ncr + [0] * max(0, nu - len(ncr))
        if ocr != ncr:
            diffs.append(f"doctrine {od['key']} construction-run: oracle={ocr} native={ncr}")
    for did in sorted(set(n_by_id) - matched_native):
        diffs.append(f"doctrine native {did}: unmatched oracle doctrine")

    # Per-side unit-type doctrine overrides (oracle writes only non-defaults).
    utype_names = list(o['types'].keys())
    for sid in sorted(o['sides'].keys() & n['sides'].keys()):
        opairs = {}
        for item in o['sides'].get(sid, {}).get('doctrines', []):
            if isinstance(item, list) and len(item) >= 2:
                uname = str(sval(item[0]))
                dval = sval(item[1])
                opairs[uname] = dval
        ndef = n['sides'][sid].get('default-doctrine', 0)
        nlist = n['sides'][sid].get('__udoctrine', [])
        nover = {}
        for i, did in enumerate(nlist):
            if did == ndef:
                continue
            if i < len(utype_names):
                ndoc = n_by_id.get(did, {})
                nm = ndoc.get('name', '')
                nover[utype_names[i]] = nm if nm else did
        if set(opairs.keys()) != set(nover.keys()):
            diffs.append(f"side {sid} doctrine overrides: oracle={opairs} native={nover}")
            continue
        for uname, oval in opairs.items():
            nval = nover.get(uname)
            if isinstance(oval, int):
                nid = nval
                if isinstance(nval, str):
                    # Resolve native name back to id for comparison with numeric oracle id.
                    for did, nd in n_by_id.items():
                        if nd.get('name') == nval:
                            nid = did
                            break
                if nid != oval:
                    diffs.append(f"side {sid} doctrine override {uname}: oracle={oval!r} native={nval!r}")
            elif str(oval) != str(nval):
                diffs.append(f"side {sid} doctrine override {uname}: oracle={oval!r} native={nval!r}")

    for pid, pd in sorted(o['players'].items()):
        nd = n['players'].get(pid)
        if nd is None:
            diffs.append(f"player {pid}: missing in native (oracle={pd})")
            continue
        for k, v in pd.items():
            if nd.get(k, '') != v:
                diffs.append(f"player {pid} {k}: oracle={v!r} native={nd.get(k, '')!r}")
    if set(o['units'].keys()) != set(n['units'].keys()):
        diffs.append(f"unit ids oracle={sorted(o['units'])} native={sorted(n['units'])}")
    for uid in sorted(o['units'].keys() & n['units'].keys()):
        od = norm_unit(o, uid, o['units'][uid], nsides)
        nd = n['units'][uid]['props']
        if o['units'][uid]['type'] != n['units'][uid]['type']:
            diffs.append(f"unit {uid} type: oracle={o['units'][uid]['type']} native={n['units'][uid]['type']}")
        td = o['types'][o['units'][uid]['type']]
        is_adv = bool(int(td.get('advanced', 0)) if td.get('advanced') is not None else 0)
        advkeys = {'size', 'reach', 'usedcells', 'maxcells', 'curadvance', 'population', 'cp-stash', 'creation-id'}
        native_act = nd.get('act-present', 1)
        oracle_has_act = any(k in o['units'][uid]['props'] for k in ('acp', 'acp0', 'am')) or any(
            is_list(q) and q and q[0] == 'a' for q in o['units'][uid]['raw'][4:]
        )
        for k, v in od.items():
            if not is_adv and k in advkeys:
                continue
            if k in ('acp', 'acp0') and native_act == 0 and not oracle_has_act:
                continue
            nv = nd.get(k)
            if k in ('supply', 'prod', 'tooling', 'opinions'):
                if nv is None:
                    if k == 'prod':
                        nv = [0] * o['nm']
                    elif k == 'tooling':
                        nv = [0] * o['nu']
                    elif k == 'opinions':
                        nv = [0] * nsides
                    else:
                        nv = ['MISSING']
                if k == 'prod' and nv == []:
                    nv = [0] * o['nm']
                if k == 'tooling' and nv == []:
                    nv = [0] * o['nu']
                if v != nv:
                    diffs.append(f"unit {uid} {k}: oracle={v} native={nv}")
            elif k == 'plan-tasks':
                if od.get('plan-present', 0) == 0:
                    continue
                oracle_tasks = v if v is not None else []
                native_tasks = norm_native_plan_tasks(nv)
                if native_tasks is None:
                    native_tasks = []
                if oracle_tasks != native_tasks:
                    diffs.append(f"unit {uid} plan-tasks: oracle={oracle_tasks} native={native_tasks}")
            elif k.startswith('plan'):
                if od.get('plan-present', 0) == 0:
                    if nd.get('plan-present', 0) != 0:
                        diffs.append(f"unit {uid} plan-present: oracle=0 native={nd.get('plan-present')}")
                    continue
                if nv != v:
                    diffs.append(f"unit {uid} {k}: oracle={v} native={nv}")
            else:
                if nv != v:
                    diffs.append(f"unit {uid} {k}: oracle={v} native={nv}")

    # Features metadata (oracle only stores id/type/name).
    oracle_features = [(fid, ftype, fname) for fid, ftype, fname in o['features']]
    native_features = [(fid, ftype, fname) for fid, ftype, fname, _nums in n['features']]
    if oracle_features != native_features:
        diffs.append(f"features: oracle={oracle_features[:8]} native={native_features[:8]}")

    # Past units.
    opast = [norm_oracle_past(f) for f in o['past']]
    npast = [norm_native_past(line) for line in n['past']]
    if opast != npast:
        diffs.append(f"past units: oracle={opast[:8]} native={npast[:8]}")

    # Events (oracle writes game-saved at save time; native has no save event).
    # Drop only the final oracle game-saved event so source-authored game-saved
    # events (e.g. test/all.g) still compare.
    oe = parse_oracle_events(oforms)
    for i in range(len(oe) - 1, -1, -1):
        if oe[i][1] == 'game-saved':
            del oe[i]
            break
    ne = parse_native_events(nlines)

    def evnorm_o(e):
        return (e[0], e[1], 'all' if e[2] in ('all', -1) else str(e[2]), [str(x) for x in e[3]])

    def evnorm_n(e):
        return (e[0], e[1], e[2], [str(x) for x in e[3]])

    oen = [evnorm_o(e) for e in oe]
    nen = [evnorm_n(e) for e in ne]
    if oen != nen:
        diffs.append(f"events:\n  oracle={oen[:12]}\n  native={nen[:12]}")

    # Globals.
    og = norm_globals_oracle(oforms)
    ng = norm_globals_native(nlines)
    for k in sorted(set(og) | set(ng)):
        if k in ('filename', 'elapsed-real-time'):
            continue
        ov = og.get(k)
        nv = ng.get(k)
        if isinstance(ov, list):
            ov = fmt_val(ov)
        elif isinstance(ov, tuple):
            ov = ov[1]
        elif isinstance(ov, int):
            pass
        if k.startswith('zz-run-serial'):
            continue
        if ov != nv:
            diffs.append(f"global {k}: oracle={ov!r} native={nv!r}")

    # Layers.
    ol = parse_oracle_layers(oforms)
    nl = parse_native_layers(nlines)
    geom = None
    for line in nlines:
        if line.startswith('geometry '):
            p = line.split()
            geom = (int(p[1]), int(p[2]), p[3].split('=')[1] == 'true')
    if geom:
        w, h, xwrap = geom
        hh = h // 2
        if not xwrap:
            layer_keys = (
                'terrain', 'aux', 'material', 'elevations', 'people-sides',
                'control-sides', 'temperatures', 'clouds', 'winds', 'user',
                'features-map',
            )
            for layers in (ol, nl):
                for key, rows in list(layers.items()):
                    if key[0] in layer_keys:
                        for yi in range(len(rows)):
                            for x in range(len(rows[yi])):
                                y = h - 1 - yi
                                if not (0 <= x <= w - 1 and hh <= x + y <= w + hh - 1):
                                    rows[yi][x] = 0
    mats = []
    terr = []
    for f in oforms:
        if isinstance(f, list) and f and f[0] == 'material-type':
            mats.append(sval(f[1]))
        elif isinstance(f, list) and f and f[0] == 'terrain-type':
            terr.append(sval(f[1]))
    ol2 = {}
    for (k, idv), rows in ol.items():
        if k == 'material' and isinstance(idv, str) and idv in mats:
            idv = mats.index(idv)
        if k == 'aux' and isinstance(idv, str) and idv in terr:
            idv = terr.index(idv)
        ol2[(k, idv)] = rows
    for key in sorted(set(ol2) | set(nl), key=lambda x: (str(x[0]), str(x[1]))):
        if key not in nl:
            diffs.append(f"layer {key} missing in native")
        elif key not in ol2:
            diffs.append(f"layer {key} extra in native")
        else:
            if ol2[key] != nl[key]:
                done = False
                for y, (a, b) in enumerate(zip(ol2[key], nl[key])):
                    if a != b:
                        idx = next((i for i, (x, z) in enumerate(zip(a, b)) if x != z), min(len(a), len(b)))
                        diffs.append(
                            f"layer {key} row {y} len {len(a)}/{len(b)} idx {idx} "
                            f"oracle={a[max(0, idx - 3):idx + 8]} native={b[max(0, idx - 3):idx + 8]}"
                        )
                        done = True
                        break
                if not done:
                    diffs.append(f"layer {key} shape oracle={len(ol2[key])} native={len(nl[key])}")
    return diffs


def main():
    args = sys.argv[1:]
    ignore_oob = False
    if '--ignore-oracle-reshape-oob' in args:
        ignore_oob = True
        args = [a for a in args if a != '--ignore-oracle-reshape-oob']
    if len(args) != 2:
        print('usage: compare_full_state.py ORACLE_TRACE NATIVE_DUMP [--ignore-oracle-reshape-oob]', file=sys.stderr)
        return 2
    diffs = compare(args[0], args[1])
    if ignore_oob:
        # Historical remaster applies the default world-size variant after
        # area-layer allocation.  test/all.g declares layers shorter than the
        # reshaped 60x30 world, so the oracle save reads stale heap data in
        # layers and side view layers (and a dangling feature-type pointer).
        # Ignore exactly those nondeterministic/OOB categories; all other state
        # still has to match byte-for-byte after canonicalization.
        def is_reshape_oob(d):
            if d.startswith('layer '):
                return True
            if d.startswith('features:'):
                return True
            return bool(re.match(r'^side [0-9]+ view ', d))
        diffs = [d for d in diffs if not is_reshape_oob(d)]
    if not diffs:
        print('MATCH')
        return 0
    for d in diffs[:120]:
        print(d)
    print(f"{len(diffs)} diffs")
    return 1


if __name__ == '__main__':
    sys.exit(main())
