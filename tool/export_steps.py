#!/usr/bin/env python3
"""Export movement phase intervals (in rendered frame indices) per exercise.

Reads `times` from upstream `motions/sets/*.py` (pure declarations; the heavy
motion solver is never run). Mapping from loop-time `t` to rendered frame:
`solve` produces `count // 2 + 1` path samples (`Ms[i]` at `t = i / (count // 2)`
plus a closing copy at `t = 1`), and `pose` samples `Ms` at
`depth[frame] * (keys - 1)` with `depth[frame] = frame / count`. Therefore
`Ms` position `t * (count // 2)` occurs at `frame = t * count`.

Usage:
  python3 tool/export_steps.py <upstream_repo_root> [exercise_id ...]
"""
import importlib
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load_exercise_specs(up, wanted_ids):
    motions = os.path.join(up, 'motions')
    sets_dir = os.path.join(motions, 'sets')
    sys.path.insert(0, sets_dir)
    sys.path.insert(0, motions)

    with open(os.path.join(up, 'data', 'catalog.json')) as f:
        catalog = {item['id']: item for item in json.load(f)}

    import lib  # noqa: E402  (upstream module)

    specs = {}
    # Import in module order, tracking which `lib.ALL` entries each module owns.
    mods = sorted(
        f[:-3] for f in os.listdir(sets_dir)
        if f.endswith('.py') and not f.startswith('_')
    )
    for mod_name in mods:
        start = len(lib.ALL)
        importlib.import_module(mod_name)
        end = len(lib.ALL)
        for e in lib.ALL[start:end]:
            e.setdefault('set', mod_name)
        for e in lib.ALL[start:end]:
            cid = e.get('id')
            if cid not in wanted_ids:
                continue
            # Prefer the definition coming from the catalog's own `set` module.
            if catalog[cid].get('set') == mod_name or cid not in specs:
                specs[cid] = e
    return specs, catalog


def phases_for(spec, frames):
    times = spec['times']
    raw = []
    if spec.get('flow'):
        m = len(spec['keys'])
        t_list = [float(t) for t in times] if times else [j / m for j in range(m)]
        if not t_list or t_list[0] > 0:
            t_list.insert(0, 0.0)
        t_list.append(1.0)
        for q in range(len(t_list) - 1):
            t0, t1 = t_list[q], t_list[q + 1]
            if t1 - t0 > 1e-6:
                raw.append((t0, t1, 'move', q % m, (q + 1) % m))
    else:
        for (t0, k0), (t1, k1) in zip(times, times[1:]):
            t0, t1 = float(t0), float(t1)
            if t1 - t0 <= 1e-6:
                continue
            kind = 'hold' if k0 == k1 else 'move'
            raw.append((t0, t1, kind, int(k0), int(k1)))

    out = []
    for t0, t1, kind, k0, k1 in raw:
        s = max(0, min(frames, int(round(t0 * frames))))
        e = max(0, min(frames, int(round(t1 * frames))))
        if e <= s:
            continue
        entry = {
            'start': s,
            'end': e,
            'kind': kind,
            'fromKey': k0,
            'toKey': k1,
        }
        if kind == 'hold':
            entry['key'] = k0
        if out and out[-1]['end'] == s and all(
            out[-1][k] == entry[k] for k in ('kind', 'fromKey', 'toKey')
        ):
            out[-1]['end'] = e
        else:
            out.append(entry)
    return out


def main():
    up = sys.argv[1]
    assets = os.path.join(ROOT, 'assets')
    with open(os.path.join(assets, 'catalog.json')) as f:
        bundled = json.load(f)
    ids = [a for a in sys.argv[2:]] or [item['id'] for item in bundled]
    specs, catalog = load_exercise_specs(up, set(ids))
    out = {}
    missing = []
    for cid in ids:
        if cid not in specs:
            missing.append(cid)
            continue
        frames = catalog[cid]['frames']
        fps = catalog[cid]['fps']
        out[cid] = {
            'frames': frames,
            'fps': fps,
            'phases': phases_for(specs[cid]['spec'], frames),
        }
    with open(os.path.join(assets, 'steps.json'), 'w') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))
    for cid in ids:
        if cid in out:
            print(cid, [(p['start'], p['end'], p['kind']) for p in out[cid]['phases']])
    if missing:
        print('No spec found for:', ', '.join(missing))


if __name__ == '__main__':
    main()
