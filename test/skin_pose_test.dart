import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;

void main() {
  final golden = jsonDecode(
    File('test/fixtures/pose_golden.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final clipsJson = golden['clips'] as Map<String, dynamic>;
  final cases = golden['cases'] as List;

  final clips = <String, TtfClip>{};
  final skins = <String, SkinPose>{};
  for (final e in clipsJson.entries) {
    final meta = e.value as Map<String, dynamic>;
    final bytes = File(meta['file'] as String).readAsBytesSync();
    final clip = TtfClip.parse(bytes);
    final skin = SkinPose(clip);
    clips[e.key] = clip;
    skins[e.key] = skin;

    test('${e.key} metadata matches upstream pose model', () {
      expect(skin.frames, meta['frames']);
      expect(skin.modes, meta['modes']);
      expect(skin.rushes, meta['rushes']);
      expect(skin.propJoints, meta['propJoints']);
      expect(skin.ends.length, meta['endsLength']);
      expect(skin.places.length, meta['placesLength']);
    });
  }

  for (final c in cases) {
    final map = c as Map<String, dynamic>;
    test('pose matches Python skin.ts reference: ${map['name']}', () {
      final skin = skins[map['clip']]!;
      final weights = {
        for (final e in (map['weights'] as Map<String, dynamic>).entries)
          e.key: (e.value as num).toDouble(),
      };
      skin.pose(map['frame'] as int, weights);

      final expectedNow = (map['now'] as List).cast<num>();
      expect(skin.now.length, expectedNow.length);
      for (var i = 0; i < expectedNow.length; i++) {
        expect(
          skin.now[i],
          closeTo(expectedNow[i].toDouble(), 1e-4),
          reason: 'now[$i]',
        );
      }

      final expectedBar = (map['bar'] as List).cast<num>();
      for (var i = 0; i < 3; i++) {
        expect(skin.bar[i], closeTo(expectedBar[i].toDouble(), 1e-5), reason: 'bar[$i]');
      }

      for (final pair in [('ends', skin.ends), ('places', skin.places)]) {
        final exp = (map[pair.$1] as List).cast<num>();
        final got = pair.$2;
        expect(got.length, exp.length, reason: pair.$1);
        for (var i = 0; i < exp.length; i++) {
          expect(got[i], closeTo(exp[i].toDouble(), 1e-5), reason: '${pair.$1}[$i]');
        }
      }

      final holds = map['holds'] as Map<String, dynamic>;
      holds.forEach((jointStr, value) {
        final j = int.parse(jointStr);
        final exp = (value as List).cast<num>();
        final h = skin.hold(j);
        final got = [h.px, h.py, h.pz, h.qx, h.qy, h.qz, h.qw];
        for (var i = 0; i < 7; i++) {
          expect(got[i], closeTo(exp[i].toDouble(), 1e-4), reason: 'hold($j)[$i]');
        }
      });
    });
  }

  test('writeJointMatrix writes row-major 3x4 into 4x4 matrix', () {
    final skin = skins['bodyweight-squat-male']!;
    skin.pose(30, {'good': 1});
    final m = vm.Matrix4.zero();
    skin.writeJointMatrix(6, m);
    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 4; c++) {
        expect(m.entry(r, c), closeTo(skin.now[12 * 6 + 4 * r + c], 1e-12));
      }
    }
    expect(m.entry(3, 3), 1.0);
    expect(m.entry(3, 0), 0.0);
  });

  test('offsets-only modes blend onto good path', () {
    // synthetic_a has leanOff in offsets, not in paths.
    final clip = clips['synthetic_a']!;
    expect(clip.offsets, contains('leanOff'));
    expect(clip.paths.containsKey('leanOff'), isFalse);
  });

  test('TtfClip uint16s / uint8s / has validate bounds', () {
    final bytes = File('assets/clips/bodyweight-squat-male.bin').readAsBytesSync();
    final clip = TtfClip.parse(bytes);
    expect(clip.has('faces'), isTrue);
    expect(clip.has('missing'), isFalse);
    expect(clip.uint16s('faces').length * 2, clip.layout['faces'][1]);
    expect(clip.uint8s('depth'), isNotEmpty);
    expect(() => clip.floats('missing'), throwsFormatException);
    // Alignment rule from upstream asset.ts: payload must start at multiple of 16.
    final bad = Uint8List.fromList(bytes);
    ByteData.sublistView(bad).setUint32(4, 21, Endian.little);
    expect(() => TtfClip.parse(bad), throwsFormatException);
  });
}
