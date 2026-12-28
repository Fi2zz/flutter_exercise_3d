#!/usr/bin/env python3
"""Generate golden SkinPose vectors from a Python port of upstream skin.ts.

Also builds synthetic TTF1 clips exercising offsets, ramps, timings,
overheadSwitch, parts, rigid and propJoints (fields unused by current clips).

Usage:
  python3 tool/gen_pose_golden.py [<upstream>/data/clips]
"""
import json
import math
import os
import struct
import sys

import numpy as np

UPSTREAM_CLIPS = sys.argv[1] if len(sys.argv) > 1 else (
    '/private/var/folders/6_/sw1k0sy54mg3zv7jhysvrl000000gn/T/'
    'opencode/repos/talktofit-3d-exercises/data/clips'
)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


# --- three.js Quaternion math (float64) --------------------------------------

def rotation(m, k):
    m11, m12, m13 = m[k], m[k + 1], m[k + 2]
    m21, m22, m23 = m[k + 4], m[k + 5], m[k + 6]
    m31, m32, m33 = m[k + 8], m[k + 9], m[k + 10]
    trace = m11 + m22 + m33
    if trace > 0:
        s = 0.5 / math.sqrt(trace + 1.0)
        w = 0.25 / s
        x = (m32 - m23) * s
        y = (m13 - m31) * s
        z = (m21 - m12) * s
    elif m11 > m22 and m11 > m33:
        s = 0.5 / math.sqrt(1.0 + m11 - m22 - m33)
        w = (m32 - m23) * s
        x = 0.25 / s
        y = (m12 + m21) * s
        z = (m13 + m31) * s
    elif m22 > m33:
        s = 0.5 / math.sqrt(1.0 + m22 - m11 - m33)
        w = (m13 - m31) * s
        x = (m12 + m21) * s
        y = 0.25 / s
        z = (m23 + m32) * s
    else:
        s = 0.5 / math.sqrt(1.0 + m33 - m11 - m22)
        w = (m21 - m12) * s
        x = (m13 + m31) * s
        y = (m23 + m32) * s
        z = 0.25 / s
    l = math.sqrt(x * x + y * y + z * z + w * w)
    return (x / l, y / l, z / l, w / l)


def slerp(qa, qb, t):
    ax, ay, az, aw = qa
    if t == 0:
        return qa
    if t == 1:
        return qb
    bx, by, bz, bw = qb
    cos_half = aw * bw + ax * bx + ay * by + az * bz
    if cos_half < 0:
        tw, tx, ty, tz = -bw, -bx, -by, -bz
        cos_half = -cos_half
    else:
        tw, tx, ty, tz = bw, bx, by, bz
    if cos_half >= 1.0:
        return (ax, ay, az, aw)
    sqr_sin = 1.0 - cos_half * cos_half
    if sqr_sin <= 2.220446049250313e-16:
        s = 1 - t
        x, y, z, w = s * ax + t * tx, s * ay + t * ty, s * az + t * tz, s * aw + t * tw
        l = math.sqrt(x * x + y * y + z * z + w * w)
        return (x / l, y / l, z / l, w / l)
    sin_half = math.sqrt(sqr_sin)
    half_theta = math.atan2(sin_half, cos_half)
    ra = math.sin((1 - t) * half_theta) / sin_half
    rb = math.sin(t * half_theta) / sin_half
    return (ax * ra + tx * rb, ay * ra + ty * rb, az * ra + tz * rb, aw * ra + tw * rb)


def apply_quat(q, p):
    qx, qy, qz, qw = q
    x, y, z = p
    ix = qw * x + qy * z - qz * y
    iy = qw * y + qz * x - qx * z
    iz = qw * z + qx * y - qy * x
    iw = -qx * x - qy * y - qz * z
    return (
        ix * qw + iw * -qx + iy * -qz - iz * -qy,
        iy * qw + iw * -qy + iz * -qx - ix * -qz,
        iz * qw + iw * -qz + ix * -qy - iy * -qx,
    )


def blend(a, i, b, j, t, pivot, out, k):
    if t <= 0 or t >= 1:
        src, at = (a, i) if t <= 0 else (b, j)
        for c in range(12):
            out[k + c] = src[at + c]
        return
    qa = slerp(rotation(a, i), rotation(b, j), t)
    vax = a[i] * pivot[0] + a[i + 1] * pivot[1] + a[i + 2] * pivot[2] + a[i + 3]
    vay = a[i + 4] * pivot[0] + a[i + 5] * pivot[1] + a[i + 6] * pivot[2] + a[i + 7]
    vaz = a[i + 8] * pivot[0] + a[i + 9] * pivot[1] + a[i + 10] * pivot[2] + a[i + 11]
    vbx = b[j] * pivot[0] + b[j + 1] * pivot[1] + b[j + 2] * pivot[2] + b[j + 3]
    vby = b[j + 4] * pivot[0] + b[j + 5] * pivot[1] + b[j + 6] * pivot[2] + b[j + 7]
    vbz = b[j + 8] * pivot[0] + b[j + 9] * pivot[1] + b[j + 10] * pivot[2] + b[j + 11]
    px = vax + (vbx - vax) * t
    py = vay + (vby - vay) * t
    pz = vaz + (vbz - vaz) * t
    rx, ry, rz = apply_quat(qa, pivot)
    ox, oy, oz = px - rx, py - ry, pz - rz
    x, y, z, w = qa
    x2, y2, z2 = x + x, y + y, z + z
    xx, xy, xz = x * x2, x * y2, x * z2
    yy, yz, zz = y * y2, y * z2, z * z2
    wx, wy, wz = w * x2, w * y2, w * z2
    out[k:k + 12] = [
        1 - (yy + zz), xy - wz, xz + wy, ox,
        xy + wz, 1 - (xx + zz), yz - wx, oy,
        xz - wy, yz + wx, 1 - (xx + yy), oz,
    ]


def joint_pivot(name, rig):
    female = rig.endswith('-female')
    height = 1.71 if female else 1.82
    s = -1.0 if name.endswith('L') else 1.0
    at = lambda x, y, z: (s * x * height, y * height, z * height)
    if name.startswith('upper'):
        return at(0.081, 0.795, -0.039) if female else at(0.106, 0.782, -0.029)
    if name.startswith('fore'):
        return at(0.132, 0.646, -0.035) if female else at(0.162, 0.641, -0.032)
    if name.startswith('grip'):
        return (0.0, 0.0, 0.0)
    return None


JOINT_NAMES = [
    'pelvis', 'chest', 'head', 'thighL', 'shinL', 'footL',
    'upperL', 'fore0L', 'fore1L', 'fore2L', 'gripL',
    'thighR', 'shinR', 'footR', 'upperR', 'fore0R', 'fore1R', 'fore2R', 'gripR',
]


class PySkinPose:
    def __init__(self, header, arrays):
        self.header = header
        self.arrays = arrays
        n = len(JOINT_NAMES)
        self.n = n
        self.pivots = [joint_pivot(name, header['rig']) for name in JOINT_NAMES]
        self.prop_joints = []
        for name in header.get('propJoints', []):
            idx = JOINT_NAMES.index(name)
            if self.pivots[idx] is None:
                self.pivots[idx] = (0.0, 0.0, 0.0)
            self.prop_joints.append(idx)
        self.depth = self.floats('depth')
        self.frames = len(self.depth)
        self.timings = {m: self.floats(k) for m, k in header.get('timings', {}).items()}
        parts = header.get('parts', [])
        self.ends = [0.0] * (sum(1 for p in parts if len(p) == 4) * 6)
        self.places = [0.0] * (len(header.get('rigid', [])) * 7)
        self.paths = {}
        for mode, key in header['paths'].items():
            samples = self.floats(key).tolist()
            keys = len(samples) // (12 * n)
            bar = self.floats(key + 'Bar').tolist() if header.get('prop') and not header.get('propJoints') else None
            parts_arr = self.floats(key + 'Parts').tolist() if self.ends else None
            rigid_arr = self.floats(key + 'Rigid').tolist() if self.places else None
            self.paths[mode] = (samples, keys, bar, parts_arr, rigid_arr)
        self.ramps = {}
        for mode in header.get('offsets', []):
            end = self.floats(mode).tolist()
            middle = self.floats(mode + 'Ramp').tolist() if mode + 'Ramp' in header['layout'] else []
            self.ramps[mode] = [0.0] * len(end) + middle + end

    def floats(self, key):
        off, size = self.header['layout'][key]
        return np.frombuffer(self.arrays[off:off + size], dtype='<f4')

    def modes(self):
        out = []
        for m in list(self.paths.keys()) + list(self.header.get('offsets', [])) + list(self.timings.keys()):
            if m != 'good' and m not in out:
                out.append(m)
        return out

    def rushes(self):
        return 'tempo' in self.paths and 'tempo' not in self.timings

    def depth_at(self, mode, frame, weights):
        value = (self.timings.get(mode, self.depth))[frame]
        amount = weights.get(self.header.get('overheadSwitch', ''), 0)
        if amount <= 0 or amount >= 1:
            return value
        t = min(1.0, min(amount, 1 - amount) / 0.29)
        return value * (1 - t * t * (3 - 2 * t))

    def pose(self, frame, weights):
        n = self.n
        now = [0.0] * (12 * n)
        ends = [0.0] * len(self.ends)
        places = [0.0] * len(self.places)
        bar = [0.0, 0.0, 0.0]
        total = 0.0
        for mode, weight in weights.items():
            if not weight > 0:
                continue
            samples, keys, bar_t, parts_t, rigid_t = self.paths.get(mode, self.paths['good'])
            x = self.depth_at(mode, frame, weights) * (keys - 1)
            key = min(int(math.floor(x)), keys - 2)
            t = x - key
            for i in range(n):
                a = 12 * (n * key + i)
                b = a + 12 * n
                k = 12 * i
                pivot = self.pivots[i]
                if pivot is not None and total == 0:
                    blend(samples, a, samples, b, t, pivot, now, k)
                elif pivot is not None:
                    scratch = [0.0] * 12
                    blend(samples, a, samples, b, t, pivot, scratch, 0)
                    blend(now, k, scratch, 0, weight / (total + weight), pivot, now, k)
                else:
                    for c in range(12):
                        now[k + c] += weight * (samples[a + c] + t * (samples[b + c] - samples[a + c]))
            total += weight
            if bar_t is not None:
                for c in range(3):
                    a0 = bar_t[3 * key + c]
                    bar[c] += weight * (a0 + t * (bar_t[3 * key + 3 + c] - a0))
            if parts_t is not None:
                start = len(ends) * key
                for c in range(len(ends)):
                    a0 = parts_t[start + c]
                    ends[c] += weight * (a0 + t * (parts_t[start + len(ends) + c] - a0))
            if rigid_t is not None:
                start = len(places) * key
                for c in range(len(places)):
                    a0 = rigid_t[start + c]
                    places[c] += weight * (a0 + t * (rigid_t[start + len(places) + c] - a0))
            if mode in self.ramps:
                ramp = self.ramps[mode]
                size = 12 * n
                progress = weight * (len(ramp) // size - 1)
                step = min(int(math.floor(progress)), len(ramp) // size - 2)
                for c in range(size):
                    a0 = ramp[step * size + c]
                    now[c] += a0 + (progress - step) * (ramp[(step + 1) * size + c] - a0)
        self.now = now
        self.out_ends = ends
        self.out_places = places
        self.out_bar = bar

    def hold(self, joint):
        k = 12 * joint
        q = rotation(self.now, k)
        return [self.now[k + 3], self.now[k + 7], self.now[k + 11], *q]


def read_ttf1(path):
    b = open(path, 'rb').read()
    start = struct.unpack('<I', b[4:8])[0]
    header = json.loads(b[8:start].decode('utf-8').strip())
    return header, b[start:]


def write_ttf1(path, header, arrays):
    # 16-byte align layout section offsets and payload start.
    layout = {}
    payload = bytearray()
    for key, arr in arrays.items():
        data = np.asarray(arr).tobytes()
        while len(payload) % 4:
            payload.append(0)
        offset = len(payload)
        payload.extend(data)
        layout[key] = [offset, len(data)]
    header = dict(header, layout=layout)
    hb = json.dumps(header, separators=(',', ':')).encode('utf-8')
    pad = (16 - ((8 + len(hb)) % 16)) % 16
    hb = hb + b' ' * pad
    start = 8 + len(hb)
    total = start + len(payload)
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sI', b'TTF1', start))
        f.write(hb)
        f.write(payload)


def rot_matrix(rx, ry, rz):
    # Euler XYZ -> 3x3
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    Rx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
    return Rz @ Ry @ Rx


def make_synthetic_a():
    rng = np.random.default_rng(42)
    n, keys, frames = 19, 6, 30

    def path_arr(scale=1.0):
        clean = np.zeros((keys, n, 3, 4), dtype=np.float32)
        for k in range(keys):
            for j in range(n):
                r = rot_matrix(*rng.normal(0, 0.8 * scale, 3))
                clean[k, j, :3, :3] = r
                clean[k, j, :, 3] = rng.normal(0, 0.4, 3)
        return clean.reshape(keys, n, 12).astype('<f4')

    good = path_arr()
    over = path_arr(scale=1.4)
    tempo = path_arr(scale=0.8)
    parts_shape = (keys, 6)
    rigid_shape = (keys, 14)
    arrays = {
        'depth': (np.arange(frames) / frames).astype('<f4'),
        'good': good, 'goodBar': rng.normal(0, 0.3, (keys, 3)).astype('<f4'),
        'goodParts': rng.normal(0, 0.4, parts_shape).astype('<f4'),
        'goodRigid': rng.normal(0, 0.3, rigid_shape).astype('<f4'),
        'over': over, 'overBar': rng.normal(0, 0.3, (keys, 3)).astype('<f4'),
        'overParts': rng.normal(0, 0.4, parts_shape).astype('<f4'),
        'overRigid': rng.normal(0, 0.3, rigid_shape).astype('<f4'),
        'tempo': tempo, 'tempoBar': rng.normal(0, 0.3, (keys, 3)).astype('<f4'),
        'tempoParts': rng.normal(0, 0.4, parts_shape).astype('<f4'),
        'tempoRigid': rng.normal(0, 0.3, rigid_shape).astype('<f4'),
        'timedTrack': ((np.arange(frames) / frames) ** 0.6).astype('<f4'),
        'overTrack': ((np.arange(frames) / frames) ** 1.5).astype('<f4'),
        'leanOff': (rng.normal(0, 0.05, 12 * n)).astype('<f4'),
        'leanOffRamp': (rng.normal(0, 0.05, 2 * 12 * n)).astype('<f4'),
    }
    header = {
        'rig': 'body-palm-male',
        'fps': 30,
        'paths': {'good': 'good', 'over': 'over', 'tempo': 'tempo'},
        'timings': {'over': 'overTrack', 'timed': 'timedTrack'},
        'offsets': ['leanOff'],
        'overheadSwitch': 'over',
        'prop': 'bar-test',
        'rigid': ['partA', 'partB'],
        'parts': [[0, 0.02, 0.02, 12345], [1, 0.4, 0.4, 67890, 0, 0, 0, 0, 1, 0]],
        'camera': {'center': [0, 1, 0], 'from': [1, 0.2, 1], 'height': 2, 'width': 2},
    }
    return header, arrays


def make_synthetic_b():
    rng = np.random.default_rng(7)
    n, keys, frames = 19, 5, 20
    arrays = {'depth': (np.arange(frames) / frames).astype('<f4')}
    for name in ('good', 'alt'):
        m = np.zeros((keys, n, 3, 4), dtype=np.float32)
        for k in range(keys):
            for j in range(n):
                m[k, j, :3, :3] = rot_matrix(*rng.normal(0, 1.2, 3))
                m[k, j, :, 3] = rng.normal(0, 0.3, 3)
        arrays[name] = m.reshape(keys, n, 12).astype('<f4')
    header = {
        'rig': 'body-palm-female',
        'fps': 30,
        'paths': {'good': 'good', 'alt': 'alt'},
        'prop': 'db-test',
        'propJoints': ['chest', 'gripL'],
    }
    return header, arrays


def main():
    fixtures_dir = os.path.join(ROOT, 'test', 'fixtures')
    os.makedirs(fixtures_dir, exist_ok=True)

    clip_sources = {}

    # Real bundled clips.
    clip_sources['bodyweight-squat-male'] = 'assets/clips/bodyweight-squat-male.bin'
    clip_sources['barbell-squat-male'] = 'assets/clips/barbell-squat-male.bin'

    # Synthetic fixtures written into test/fixtures/.
    ha, aa = make_synthetic_a()
    write_ttf1(os.path.join(fixtures_dir, 'synthetic_a.bin'), ha, aa)
    clip_sources['synthetic_a'] = 'test/fixtures/synthetic_a.bin'

    hb, ab = make_synthetic_b()
    write_ttf1(os.path.join(fixtures_dir, 'synthetic_b.bin'), hb, ab)
    clip_sources['synthetic_b'] = 'test/fixtures/synthetic_b.bin'

    cases_plan = {
        'bodyweight-squat-male': [
            (0, {'good': 1}),
            (17, {'good': 1}),
            (42, {'knees': 1}),
            (59, {'heels': 1}),
            (60, {'back': 1}),
            (119, {'good': 1}),
            (42, {'good': 0.4, 'knees': 0.6}),
            (23, {'good': 0.25, 'back': 0.75}),
            (77, {'knees': 0.3, 'heels': 0.3, 'back': 0.4}),
            (90, {'good': 0.15, 'knees': 0.55, 'back': 0.3}),
        ],
        'barbell-squat-male': [
            (0, {'good': 1}),
            (31, {'lean': 1}),
            (58, {'knees': 1}),
            (101, {'half': 1}),
            (44, {'good': 0.5, 'half': 0.5}),
            (70, {'knees': 0.3, 'lean': 0.4, 'good': 0.3}),
            (12, {'good': 0.8, 'lean': 0.2}),
            (110, {'lean': 0.5, 'knees': 0.5}),
        ],
        'synthetic_a': [
            (0, {'good': 1}),
            (7, {'over': 1}),
            (13, {'leanOff': 1}),
            (19, {'leanOff': 0.3, 'good': 0.7}),
            (22, {'leanOff': 0.75, 'timed': 0.25}),
            (11, {'over': 0.1, 'good': 0.9}),
            (15, {'over': 0.5, 'timed': 0.5}),
            (29, {'over': 0.8, 'tempo': 0.2, 'leanOff': 0.6}),
        ],
        'synthetic_b': [
            (0, {'good': 1}),
            (5, {'alt': 1}),
            (9, {'good': 0.5, 'alt': 0.5}),
            (13, {'good': 0.2, 'alt': 0.8}),
            (19, {'alt': 0.7, 'good': 0.3}),
        ],
    }

    golden_cases = []
    clip_meta = {}
    for cid, rel in clip_sources.items():
        full = os.path.join(ROOT, rel)
        if cid in ('barbell-squat-male', 'bodyweight-squat-male'):
            # Verify bytes equal upstream for provenance.
            up_name = os.path.basename(full)
            up_path = os.path.join(UPSTREAM_CLIPS, up_name)
            assert open(full, 'rb').read() == open(up_path, 'rb').read(), f'mismatch {up_name}'
        header, payload = read_ttf1(full)
        skin = PySkinPose(header, payload)
        clip_meta[cid] = {
            'file': rel,
            'frames': skin.frames,
            'modes': skin.modes(),
            'rushes': skin.rushes(),
            'propJoints': skin.prop_joints,
            'endsLength': len(skin.ends),
            'placesLength': len(skin.places),
        }
        for idx, (frame, weights) in enumerate(cases_plan[cid]):
            skin.pose(frame, weights)
            holds = {}
            for j in ([skin.prop_joints[0], 10, 18] if cid == 'synthetic_b' else [0, 6, 10, 18]):
                holds[str(j)] = skin.hold(j)
            golden_cases.append({
                'name': f'{cid}#{idx} frame={frame} weights={weights}',
                'clip': cid,
                'frame': frame,
                'weights': weights,
                'now': skin.now,
                'bar': skin.out_bar,
                'ends': skin.out_ends,
                'places': skin.out_places,
                'holds': holds,
            })

    out = {'clips': clip_meta, 'cases': golden_cases}
    out_path = os.path.join(fixtures_dir, 'pose_golden.json')
    with open(out_path, 'w') as f:
        json.dump(out, f, separators=(',', ':'))
    print('wrote', out_path, len(golden_cases), 'cases')


if __name__ == '__main__':
    main()
