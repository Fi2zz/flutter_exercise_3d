#!/usr/bin/env python3
"""Copy the MVP demo clips, equipment and catalog slice from upstream.

Usage:
  python3 tool/sync_assets.py <upstream_repo_root>
"""
import json
import os
import shutil
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Core lifts covering bodyweight, bar path, hand-held props, benches/pieces,
# stationary rigs, moving machine parts and cable parts, in 4 rig families.
DEMO_EXERCISES = [
    'bodyweight-squat',
    'barbell-squat',
    'push-up',
    'dumbbell-bench-press',
    'barbell-bench-press',
    'pull-ups',
    'lat-pulldown',
    'barbell-overhead-press',
]

NAMES_ZH = {
    'bodyweight-squat': '自重深蹲',
    'barbell-squat': '杠铃深蹲',
    'push-up': '俯卧撑',
    'dumbbell-bench-press': '哑铃卧推',
    'barbell-bench-press': '杠铃卧推',
    'pull-ups': '引体向上',
    'lat-pulldown': '高位下拉',
    'barbell-overhead-press': '杠铃推举',
}

MISTAKE_LABELS_ZH = {
    'Knees cave in': '膝盖内扣',
    'Heels come off the floor': '脚跟离地',
    'Back rounds': '弓背圆背',
    'Chest falls forward': '身体过度前倾',
    'Squat is too shallow': '下蹲过浅',
    'Hips sag': '腰部下塌',
    'Hips are too high': '臀部过高',
    'Only half of the way down': '下放不到位',
    'Elbows flare out': '手肘外展',
    'Hips come off the bench': '臀部离凳',
    'Chin stays below the bar': '下巴不过杠',
    'Legs kick to help': '蹬腿借力',
    'Chin reaches for the bar': '伸脖子够杠',
    'Leaning far back': '过度后仰',
    'Bar stops too high': '拉杆过高',
    'Shoulders creep up to the ears': '耸肩借力',
    'Lower back arches': '下背反弓',
    'Arms stop short': '推起不到位',
    'Weight drifts forward': '杠铃偏前',
}


def clip_header(path):
    with open(path, 'rb') as f:
        b = f.read()
    start = struct.unpack('<I', b[4:8])[0]
    return json.loads(b[8:start].decode('utf-8').strip())


def main():
    up = sys.argv[1]
    data = os.path.join(up, 'data')
    assets = os.path.join(ROOT, 'assets')
    for sub in ('clips', 'equipment', 'licenses'):
        os.makedirs(os.path.join(assets, sub), exist_ok=True)

    eq_names = set()
    copied_clips = []
    for ex_id in DEMO_EXERCISES:
        for sex in ('male', 'female'):
            name = f'{ex_id}-{sex}.bin'
            src = os.path.join(data, 'clips', name)
            dst = os.path.join(assets, 'clips', name)
            shutil.copyfile(src, dst)
            copied_clips.append(name)
            h = clip_header(dst)
            if h.get('prop'):
                eq_names.add(h['prop'])
            if h.get('stationary'):
                eq_names.add(h['stationary'])
            for piece in h.get('pieces') or []:
                eq_names.add(piece[0])
            for r in h.get('rigid') or []:
                eq_names.add(r)

    for name in sorted(eq_names):
        for ext in ('.json', '.bin'):
            src = os.path.join(data, 'equipment', name + ext)
            dst = os.path.join(assets, 'equipment', name + ext)
            if not os.path.exists(src):
                raise SystemExit(f'Missing equipment file: {src}')
            shutil.copyfile(src, dst)

    with open(os.path.join(data, 'catalog.json')) as f:
        catalog = json.load(f)
    by_id = {item['id']: item for item in catalog}
    subset = []
    for i in DEMO_EXERCISES:
        item = dict(by_id[i])
        item['nameZh'] = NAMES_ZH.get(i, item['name'])
        item['mistakes'] = [
            {**m, 'labelZh': MISTAKE_LABELS_ZH.get(m['label'], m['label'])}
            for m in item.get('mistakes', [])
        ]
        subset.append(item)
    with open(os.path.join(assets, 'catalog.json'), 'w') as f:
        json.dump(subset, f, ensure_ascii=False, separators=(',', ':'))

    shutil.copyfile(
        os.path.join(data, 'equipment', 'gym3d-LICENSE.txt'),
        os.path.join(assets, 'licenses', 'gym3d-LICENSE.txt'),
    )
    shutil.copyfile(
        os.path.join(up, 'LICENSE'),
        os.path.join(assets, 'licenses', 'talktofit-LICENSE.txt'),
    )
    shutil.copyfile(
        os.path.join(data, 'equipment', 'gym3d-LICENSE.txt'),
        os.path.join(ROOT, 'THIRD_PARTY_LICENSE_gym3d.txt'),
    )
    print(
        f'Synced {len(copied_clips)} clips, {len(eq_names)} equipment meshes, '
        f'{len(subset)} catalog entries.'
    )
    print('Equipment:', ', '.join(sorted(eq_names)))


if __name__ == '__main__':
    main()
