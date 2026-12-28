#!/usr/bin/env python3
"""Convert an upstream TTF1 rig into a glTF binary (.glb) for flutter_scene.

Also writes `<stem>.meta.json` next to the GLB with joint names and base64
`weld` indices (drawn vertex -> seamless skin vertex) for muscle painting.

Usage:
  python3 tool/convert_rig.py <upstream>/data/rigs/body-palm-male \
      <upstream>/data/skins/male.jpg assets/rigs/body-palm-male.glb
"""
import base64
import json
import os
import struct
import sys

import numpy as np


def unit(v):
    return v / np.linalg.norm(v)


def joint_rest(name, rig_name):
    female = rig_name.endswith('-female')
    open_hand = '-palm-' in rig_name
    height = 1.71 if female else 1.82
    s = -1.0 if name.endswith('L') else 1.0

    def at(x, y, z):
        return np.array([s * x * height, y * height, z * height], dtype=np.float64)

    rotation = np.eye(3)
    origin = np.zeros(3)
    if name.startswith('grip'):
        along = unit(np.array([
            s * (0.38 if open_hand else (0.43 if female else 0.35)),
            -1.0,
            0.12 if open_hand else 0.1,
        ]))
        f = -1.0 if open_hand else 1.0
        side = unit(np.array([along[1] * f, -along[0] * f, 0.0]))
        face = np.cross(side, along)
        rotation = np.stack([side, along, face], axis=1)
        palm = np.array([0.0, 0.09, 0.0 if open_hand else 0.015])
        wrist = at(0.184, 0.541, 0.0) if female else at(0.212, 0.52, -0.004)
        origin = wrist + rotation @ palm
    return rotation, origin


def affine_to_column_major(rotation, origin):
    m = np.eye(4, dtype=np.float32)
    m[:3, :3] = rotation.astype(np.float32)
    m[:3, 3] = origin.astype(np.float32)
    return m.T.reshape(-1)


def inverse_affine_column_major(rotation, origin):
    rt = rotation.T
    inv = np.eye(4, dtype=np.float32)
    inv[:3, :3] = rt.astype(np.float32)
    inv[:3, 3] = -(rt @ origin).astype(np.float32)
    return inv.T.reshape(-1)


class Builder:
    def __init__(self):
        self.bin = bytearray()
        self.buffer_views = []
        self.accessors = []

    def add_view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        offset = len(self.bin)
        self.bin.extend(data)
        view = {'buffer': 0, 'byteOffset': offset, 'byteLength': len(data)}
        if target is not None:
            view['target'] = target
        self.buffer_views.append(view)
        return len(self.buffer_views) - 1

    def add_accessor(self, view, component_type, count, type_, *, min_=None,
                     max_=None, normalized=False):
        accessor = {
            'bufferView': view,
            'componentType': component_type,
            'count': count,
            'type': type_,
        }
        if normalized:
            accessor['normalized'] = True
        if min_ is not None:
            accessor['min'] = min_
            accessor['max'] = max_
        self.accessors.append(accessor)
        return len(self.accessors) - 1


FLOAT = 5126
UNSIGNED_SHORT = 5123
UNSIGNED_INT = 5125
ARRAY_BUFFER = 34962
ELEMENT_ARRAY_BUFFER = 34963


def convert(rig_prefix, skin_jpg, out_path):
    header = json.load(open(rig_prefix + '.json'))
    raw = open(rig_prefix + '.bin', 'rb').read()

    def array(key, dtype):
        offset, size = header['layout'][key]
        return np.frombuffer(raw[offset:offset + size], dtype)

    joints = header['joints']
    weld = array('weld', np.uint16)
    uv = array('uv', np.uint16).reshape(-1, 2).astype(np.float64) / 65535.0
    indices = array('indices', np.uint16)
    spans = array('spans', np.uint8).astype(np.int32)
    bones = array('bones', np.uint8).astype(np.int32)
    bind = array('bind', np.float32).reshape(-1, 4)

    rig_name = os.path.basename(rig_prefix)
    rest_frames = [joint_rest(name, rig_name) for name in joints]

    skin_count = len(spans)
    drawn_count = len(weld)
    assert len(uv) == drawn_count
    assert len(indices) % 3 == 0

    rest = np.zeros((skin_count, 3), dtype=np.float64)
    influences = [[] for _ in range(skin_count)]
    c = 0
    for i, span in enumerate(spans):
        for _ in range(int(span)):
            j = int(bones[c])
            w = float(bind[c, 3])
            rotation, origin = rest_frames[j]
            rest[i] += rotation @ bind[c, :3].astype(np.float64) + w * origin
            influences[i].append((j, w))
            c += 1
    assert c == len(bones)
    print('rest bounds', rest.min(0), rest.max(0))

    # glTF supports 4 influences per vertex; the upstream rig has 2 vertices
    # with 5. Drop the smallest influence there and renormalize.
    drawn_pos = rest[weld]
    triangles = indices.reshape(-1, 3).astype(np.int64)

    normals = np.zeros_like(rest)
    tri = triangles
    a = drawn_pos[tri[:, 0]]
    b = drawn_pos[tri[:, 1]]
    d = drawn_pos[tri[:, 2]]
    face_normals = np.cross(b - a, d - a)
    for k in range(3):
        np.add.at(normals, weld[tri[:, k]], face_normals)
    lengths = np.linalg.norm(normals, axis=1, keepdims=True)
    lengths[lengths < 1e-12] = 1.0
    normals /= lengths

    drawn_normals = normals[weld]
    joint_ids = np.zeros((drawn_count, 4), dtype=np.uint16)
    joint_weights = np.zeros((drawn_count, 4), dtype=np.float32)
    for i in range(drawn_count):
        items = sorted(influences[weld[i]], key=lambda item: -item[1])[:4]
        total = sum(w for _, w in items)
        for k, (j, w) in enumerate(items):
            joint_ids[i, k] = j
            joint_weights[i, k] = w / total

    builder = Builder()
    pos_view = builder.add_view(drawn_pos.astype('<f4').tobytes(), ARRAY_BUFFER)
    pos_acc = builder.add_accessor(
        pos_view, FLOAT, drawn_count, 'VEC3',
        min_=drawn_pos.min(0).astype(float).tolist(),
        max_=drawn_pos.max(0).astype(float).tolist(),
    )
    normal_view = builder.add_view(drawn_normals.astype('<f4').tobytes(), ARRAY_BUFFER)
    normal_acc = builder.add_accessor(normal_view, FLOAT, drawn_count, 'VEC3')
    uv_view = builder.add_view(uv.astype('<f4').tobytes(), ARRAY_BUFFER)
    uv_acc = builder.add_accessor(uv_view, FLOAT, drawn_count, 'VEC2')
    joints_view = builder.add_view(joint_ids.astype('<u2').tobytes(), ARRAY_BUFFER)
    joints_acc = builder.add_accessor(joints_view, UNSIGNED_SHORT, drawn_count, 'VEC4')
    weights_view = builder.add_view(joint_weights.astype('<f4').tobytes(), ARRAY_BUFFER)
    weights_acc = builder.add_accessor(weights_view, FLOAT, drawn_count, 'VEC4')

    index_view = builder.add_view(indices.astype('<u2').tobytes(), ELEMENT_ARRAY_BUFFER)
    index_acc = builder.add_accessor(index_view, UNSIGNED_SHORT, len(indices), 'SCALAR')

    inverse_binds = []
    for rotation, origin in rest_frames:
        inverse_binds.append(inverse_affine_column_major(rotation, origin))
    ibm = np.concatenate(inverse_binds).astype('<f4')
    ibm_view = builder.add_view(ibm.tobytes())
    ibm_acc = builder.add_accessor(ibm_view, FLOAT, len(joints), 'MAT4')

    image_bytes = open(skin_jpg, 'rb').read()
    image_view = builder.add_view(image_bytes)

    node_list = []
    armature_children = []
    for i, name in enumerate(joints):
        rotation, origin = rest_frames[i]
        node_list.append({
            'name': name,
            'matrix': affine_to_column_major(rotation, origin).tolist(),
        })
        armature_children.append(i + 1)  # +1 for armature root node
    armature_index = 0
    mesh_index = len(node_list) + 1
    node_list = [{
        'name': 'Armature',
        'children': armature_children,
    }] + node_list + [{
        'name': 'Body',
        'mesh': 0,
        'skin': 0,
    }]

    gltf = {
        'asset': {'version': '2.0', 'generator': 'flutter_exercise_3d convert_rig.py'},
        'scene': 0,
        'scenes': [{'nodes': [armature_index, mesh_index]}],
        'nodes': node_list,
        'meshes': [{
            'name': 'BodyMesh',
            'primitives': [{
                'attributes': {
                    'POSITION': pos_acc,
                    'NORMAL': normal_acc,
                    'TEXCOORD_0': uv_acc,
                    'JOINTS_0': joints_acc,
                    'WEIGHTS_0': weights_acc,
                },
                'indices': index_acc,
                'material': 0,
                'mode': 4,
            }],
        }],
        'skins': [{
            'name': 'BodySkin',
            'joints': list(range(1, len(joints) + 1)),
            'inverseBindMatrices': ibm_acc,
            'skeleton': armature_index,
        }],
        'materials': [{
            'name': 'Skin',
            'pbrMetallicRoughness': {
                'baseColorFactor': [1.0, 1.0, 1.0, 1.0],
                'baseColorTexture': {'index': 0},
                'metallicFactor': 0.0,
                'roughnessFactor': 0.65,
            },
            'doubleSided': True,
        }],
        'textures': [{'source': 0, 'sampler': 0}],
        'images': [{
            'bufferView': image_view,
            'mimeType': 'image/jpeg',
            'name': 'skin',
        }],
        'samplers': [{
            'magFilter': 9729,
            'minFilter': 9987,
            'wrapS': 10497,
            'wrapT': 10497,
        }],
        'accessors': builder.accessors,
        'bufferViews': builder.buffer_views,
        'buffers': [{'byteLength': 0}],
    }

    while len(builder.bin) % 4:
        builder.bin.append(0)
    gltf['buffers'][0]['byteLength'] = len(builder.bin)

    json_bytes = json.dumps(gltf, separators=(',', ':')).encode('utf-8')
    while len(json_bytes) % 4:
        json_bytes += b' '
    total = 12 + 8 + len(json_bytes) + 8 + len(builder.bin)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, total))
        f.write(struct.pack('<I4s', len(json_bytes), b'JSON'))
        f.write(json_bytes)
        f.write(struct.pack('<I4s', len(builder.bin), b'BIN\x00'))
        f.write(builder.bin)
    print('wrote', out_path, len(builder.bin), 'bytes bin,', total, 'bytes glb')

    meta_path = os.path.splitext(out_path)[0] + '.meta.json'
    meta = {
        'rig': rig_name,
        'joints': joints,
        'drawnCount': int(drawn_count),
        'skinCount': int(skin_count),
        'weld': base64.b64encode(weld.astype('<u2').tobytes()).decode('ascii'),
    }
    with open(meta_path, 'w') as f:
        json.dump(meta, f, separators=(',', ':'))
    print('wrote', meta_path)


if __name__ == '__main__':
    if len(sys.argv) != 4:
        print(__doc__)
        sys.exit(1)
    convert(sys.argv[1], sys.argv[2], sys.argv[3])
