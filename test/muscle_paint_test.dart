import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final index = jsonDecode(
    File('test/fixtures/paint_golden.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final bin = File('test/fixtures/paint_golden.bin').readAsBytesSync();
  final view = ByteData.sublistView(bin);
  final entries = index['entries'] as List;

  final paints = <String, MusclePaint>{};
  final skins = <String, SkinPose>{};

  MusclePaint getPaint(String cid) {
    return paints.putIfAbsent(cid, () {
      final clipBytes = File('assets/clips/$cid.bin').readAsBytesSync();
      final clip = TtfClip.parse(clipBytes);
      skins[cid] = SkinPose(clip);
      final meta = RigMeta.fromJson(
        jsonDecode(File('assets/rigs/${clip.rig}.meta.json').readAsStringSync())
            as Map<String, dynamic>,
      );
      final glb = File('assets/rigs/${clip.rig}.glb').readAsBytesSync();
      final mesh = GlbMeshData.parse(glb);
      return MusclePaint(clip: clip, meta: meta, mesh: mesh);
    });
  }

  for (final raw in entries) {
    final e = raw as Map<String, dynamic>;
    test('MusclePaint ${e['kind']} ${e['clip']} ${e['region'] ?? e['selected']} frame=${e['frame']}', () {
      final paint = getPaint(e['clip'] as String);
      final offset = (e['offset'] as num).toInt();
      final length = (e['length'] as num).toInt();
      final expected = Float64List(length);
      for (var i = 0; i < length; i++) {
        expected[i] = view.getFloat64(offset + i * 8, Endian.little);
      }

      late final Float32List got;
      if (e['kind'] == 'muscles') {
        final opacity = [
          for (final n in (e['opacity'] as List)) (n as num).toDouble(),
        ];
        got = paint.paintMuscles(
          opacity,
          selected: (e['selected'] as num).toInt(),
        );
      } else {
        final frame = (e['frame'] as num).toInt();
        final weights = {
          for (final en in (e['weights'] as Map<String, dynamic>).entries)
            en.key: (en.value as num).toDouble(),
        };
        final skin = skins[e['clip']]!..pose(frame, weights);
        final spot = paint.paintSpot(
          e['region'] as String,
          (e['radius'] as num).toDouble(),
          skin.now,
        );
        expect(spot, isNotNull);
        got = spot!;
      }

      expect(got.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        expect(got[i], closeTo(expected[i], 1e-4), reason: 'index $i');
      }
    });
  }

  test('all bundled mistakes have spot seed regions in both sexes', () {
    final catalog = jsonDecode(File('assets/catalog.json').readAsStringSync()) as List;
    for (final item in catalog) {
      final exId = (item as Map)['id'] as String;
      final mistakes = (item['mistakes'] as List)
          .map((m) => ((m as Map)['region'] as String))
          .toSet();
      for (final sex in const ['male', 'female']) {
        final clip = TtfClip.parse(
          File('assets/clips/$exId-$sex.bin').readAsBytesSync(),
        );
        for (final region in mistakes) {
          expect(clip.has('${region}L') || clip.has('${region}R'), isTrue,
              reason: '$exId-$sex region $region seeds');
        }
      }
      // guides radius present for all mistakes.
      final clip = TtfClip.parse(
        File('assets/clips/$exId-male.bin').readAsBytesSync(),
      );
      for (final m in (item['mistakes'] as List)) {
        final id = (m as Map)['id'] as String;
        expect(clip.guides[id]?['radius'], isNotNull, reason: '$exId guide $id');
      }
    }
  });

  test('toDrawnAttribute maps weld indices correctly', () {
    final paint = getPaint('bodyweight-squat-male');
    final meta = RigMeta.fromJson(jsonDecode(
      File('assets/rigs/body-palm-male.meta.json').readAsStringSync(),
    ) as Map<String, dynamic>);
    final skinWeights = Float32List(paint.skinCount);
    for (var i = 0; i < skinWeights.length; i++) {
      skinWeights[i] = (i % 97) / 97.0;
    }
    final drawn = paint.toDrawnAttribute(skinWeights);
    expect(drawn.length, paint.drawnCount);
    for (var i = 0; i < paint.drawnCount; i += 137) {
      expect(drawn[i], closeTo(skinWeights[meta.weld[i]], 1e-6));
    }
  });
}
