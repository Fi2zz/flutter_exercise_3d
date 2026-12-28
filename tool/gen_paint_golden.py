#!/usr/bin/env python3
"""Generate golden vectors for MusclePaint (paint.ts port + LBS skin points).

Writes test/fixtures/paint_golden.json (index) and paint_golden.bin (float64
records). Uses pure numpy/Python math only.

Usage:
  python3 tool/gen_paint_golden.py
"""
import json
import math
import os
import struct

import numpy as np

from gen_pose_golden import PySkinPose, read_ttf1

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_glb(path):
    b = open(path, 'rb').read()
    magic, version, length = struct.unpack('<4sII', b[:12])
    assert magic == b'glTF'
    json_len = struct.unpack('<I', b[12:16])[0]
    root = json.loads(b[20:20 + json_len].decode('utf-8'))
    bin_header = 20 + json_len
    bin_start = bin_header + 8
    payload = b[bin_start:bin_start + struct.unpack('<I', b[bin_header:bin_header + 4])[0]]

    accessors = root['accessors']
    bvs = root['bufferViews']

    def read_acc(idx, dtype, comps):
        acc = accessors[idx]
        bv = bvs[acc['bufferView']]
        off = bv.get('byteOffset', 0) + acc.get('byteOffset', 0)
        stride = bv.get('byteStride', np.dtype(dtype).itemsize * comps)
        count = acc['count']
        item = np.dtype(dtype).itemsize * comps
        out = np.zeros((count, comps), dtype=dtype)
        for i in range(count):
            chunk = payload[off + i * stride: off + i * stride + item]
            out[i] = np.frombuffer(chunk, dtype=dtype)
        return out

    prim = root['meshes'][0]['primitives'][0]
    attrs = prim['attributes']
    positions = read_acc(attrs['POSITION'], '<f4', 3).astype(np.float64)
    weights = read_acc(attrs['WEIGHTS_0'], '<f4', 4).astype(np.float64)
    joints_acc = accessors[attrs['JOINTS_0']]
    jdtype = '<u2' if joints_acc['componentType'] == 5123 else 'u1'
    joints = read_acc(attrs['JOINTS_0'], jdtype, 4).astype(np.int64)
    indices = read_acc(prim['indices'], '<u2', 1).reshape(-1).astype(np.int64)
    ibm = read_acc(root['skins'][0]['inverseBindMatrices'], '<f4', 16)
    # Each row of `ibm` is 16 column-major floats -> 4x4 matrix via reshape order F.
    ibms = [np.array(row, dtype=np.float64).reshape(4, 4, order='F') for row in ibm]
    return positions, joints, weights, indices, ibms


def build_topology(clip_header, clip_payload, weld, source_indices):
    n_skin = int(weld.max()) + 1
    faces = np.frombuffer(
        clip_payload[clip_header['layout']['faces'][0]:][:clip_header['layout']['faces'][1]],
        dtype='<u2',
    ).tolist()
    used = set(faces)
    face_count = len(source_indices) // 3
    order = [f for f in range(face_count) if f not in used] + faces
    tri_source = source_indices.reshape(-1, 3)
    reordered = tri_source[order].reshape(-1)
    triangles = weld[reordered]
    return triangles, n_skin


def paint_muscles(triangles, counts, skin_count, opacity, selected=0):
    weights = np.zeros(skin_count, dtype=np.float64)
    share = np.zeros(skin_count, dtype=np.float64)
    start = 0
    for group, size in enumerate(counts):
        visible = group > 0 and (selected == 0 or selected == group)
        raw = opacity[group - 1] if (visible and group - 1 < len(opacity)) else 0.0
        t = min(1.0, max(0.0, raw / 0.8))
        level = 0.0 if t == 0 else 0.5 - math.sin(math.asin(1 - 2 * t) / 3)
        seg = triangles[start:start + size]
        for v in seg:
            weights[v] += level
            share[v] += 1
        start += size
    share = 1.0 / np.maximum(1.0, share)
    weights *= share
    next_w = np.zeros(skin_count, dtype=np.float64)
    tri = triangles.reshape(-1, 3)
    for _ in range(6):
        s = (weights[tri[:, 0]] + weights[tri[:, 1]] + weights[tri[:, 2]]) / 3
        np.add.at(next_w, tri[:, 0], s)
        np.add.at(next_w, tri[:, 1], s)
        np.add.at(next_w, tri[:, 2], s)
        weights = next_w * share
        next_w.fill(0)
    return weights


def compute_skin_points(positions, joints, weights, weld, skin_count, now, ibms):
    skin_mats = []
    for j, ibm in enumerate(ibms):
        m_now = np.eye(4)
        row = now[12 * j:12 * j + 12]
        for r in range(3):
            m_now[r, :4] = row[4 * r:4 * r + 4]
        skin_mats.append(m_now @ ibm)
    skin_mats = np.stack(skin_mats)  # (J, 4, 4)
    out_v = np.zeros((len(positions), 3))
    for c in range(4):
        jj = joints[:, c]
        ww = weights[:, c]
        m = skin_mats[jj, :3, :]  # (V, 3, 4)
        out_v += ww[:, None] * (m[:, :, 0] * positions[:, 0:1] +
                                m[:, :, 1] * positions[:, 1:2] +
                                m[:, :, 2] * positions[:, 2:3] + m[:, :, 3])
    points = np.zeros((skin_count, 3))
    points[weld] = out_v
    return points.reshape(-1)


def paint_spot(clip_header, clip_payload, triangles, points, skin_count, region, radius):
    frontier = []
    for side in ('L', 'R'):
        key = region + side
        if key in clip_header['layout']:
            off, size = clip_header['layout'][key]
            ids = np.frombuffer(clip_payload[off:off + size], dtype='<u2').tolist()
            frontier.extend(ids)
    if not frontier or radius <= 0:
        return None
    distance = np.full(skin_count, np.inf)
    for i in frontier:
        distance[i] = 0.0
    edges = [[] for _ in range(skin_count)]
    tri = triangles.reshape(-1, 3)
    for a, b, c in tri:
        edges[a].append(int(b))
        edges[b].append(int(c))
        edges[c].append(int(a))
    p = points.reshape(-1, 3)
    current = frontier
    while current:
        nxt = []
        for a in current:
            ax, ay, az = p[a]
            da = distance[a]
            for b in edges[a]:
                dx, dy, dz = ax - p[b][0], ay - p[b][1], az - p[b][2]
                d = da + math.sqrt(dx * dx + dy * dy + dz * dz)
                if d < radius and d < distance[b]:
                    distance[b] = d
                    nxt.append(b)
        current = nxt
    return np.maximum(0.0, 1.0 - np.where(np.isinf(distance), np.inf, distance) / radius).astype(np.float64)


def main():
    fixtures = os.path.join(ROOT, 'test', 'fixtures')
    bin_out = bytearray()
    entries = []

    def add_entry(meta, arr):
        offset = len(bin_out)
        data = np.asarray(arr, dtype='<f8').tobytes()
        bin_out.extend(data)
        entries.append({**meta, 'offset': offset, 'length': len(arr)})

    plans = {
        'bodyweight-squat-male': [
            ('muscles', 0, None, [0.8, 0.68, 0.4, 0.28], 0, None, 0.0, {'good': 1}),
            ('muscles', 0, None, [0.8, 0.68, 0.4, 0.28], 1, None, 0.0, {'good': 1}),
            ('muscles', 0, None, [0.8, 0.68, 0.4, 0.28], 4, None, 0.0, {'good': 1}),
            ('muscles', 0, None, [0.2, 0.8, 0.1, 0.5], 2, None, 0.0, {'good': 1}),
            ('spot', 30, None, None, 0, 'knees', 0.1, {'good': 1}),
            ('spot', 60, None, None, 0, 'feet', 0.1, {'heels': 1}),
            ('spot', 42, None, None, 0, 'back', 0.12, {'good': 0.4, 'back': 0.6}),
        ],
        'barbell-squat-male': [
            ('muscles', 0, None, [0.8, 0.72, 0.4, 0.32, 0.28], 0, None, 0.0, {'good': 1}),
            ('muscles', 0, None, [0.8, 0.72, 0.4, 0.32, 0.28], 5, None, 0.0, {'good': 1}),
            ('spot', 30, None, None, 0, 'torso', 0.14, {'lean': 1}),
            ('spot', 55, None, None, 0, 'hips', 0.12, {'half': 1}),
        ],
    }

    region_summary = {}
    for cid, cases in plans.items():
        clip_rel = f'assets/clips/{cid}.bin'
        clip_header, clip_payload = read_ttf1(os.path.join(ROOT, clip_rel))
        rig = clip_header['rig']
        meta = json.load(open(os.path.join(ROOT, f'assets/rigs/{rig}.meta.json')))
        weld = np.frombuffer(
            __import__('base64').b64decode(meta['weld']), dtype='<u2'
        ).astype(np.int64)
        positions, joints, weights, source_indices, ibms = read_glb(
            os.path.join(ROOT, f'assets/rigs/{rig}.glb')
        )
        skin_count = meta['skinCount']
        triangles, _ = build_topology(clip_header, clip_payload, weld, source_indices)

        seeds = {}
        for key in clip_header['layout']:
            for suffix in ('L', 'R'):
                if key.endswith(suffix) and key[:-1] not in seeds:
                    region_name = key[:-1]
                    has_l = region_name + 'L' in clip_header['layout']
                    has_r = region_name + 'R' in clip_header['layout']
                    if has_l or has_r:
                        seeds[region_name] = True
        region_summary[cid] = sorted(seeds.keys())

        skin = PySkinPose(clip_header, clip_payload)
        for idx, (kind, frame, _, opacity, selected, region, radius, weights_map) in enumerate(cases):
            if kind == 'muscles':
                arr = paint_muscles(triangles, clip_header['counts'], skin_count, opacity, selected)
                add_entry({'kind': 'muscles', 'clip': cid, 'opacity': opacity, 'selected': selected}, arr)
            else:
                skin.pose(frame, weights_map)
                points = compute_skin_points(positions, joints, weights, weld, skin_count, skin.now, ibms)
                arr = paint_spot(clip_header, clip_payload, triangles, points, skin_count, region, radius)
                assert arr is not None, f'{cid} region {region} missing seeds'
                add_entry({
                    'kind': 'spot', 'clip': cid, 'frame': frame,
                    'weights': weights_map, 'region': region, 'radius': radius,
                }, arr)

    # Check all bundled mistakes' seed regions.
    for ex_id in sorted(os.listdir(os.path.join(ROOT, 'assets/clips'))):
        if not ex_id.endswith('-male.bin'):
            continue
        h, _ = read_ttf1(os.path.join(ROOT, 'assets/clips', ex_id))
        regs = sorted({k[:-1] for k in h['layout'] if k.endswith('L') and (k[:-1] + 'R') in h['layout']})
        print(ex_id, 'seed regions:', regs)

    with open(os.path.join(fixtures, 'paint_golden.bin'), 'wb') as f:
        f.write(bin_out)
    with open(os.path.join(fixtures, 'paint_golden.json'), 'w') as f:
        json.dump({'entries': entries}, f, separators=(',', ':'))
    print('wrote', len(entries), 'paint golden records,', len(bin_out), 'bytes')


if __name__ == '__main__':
    main()
