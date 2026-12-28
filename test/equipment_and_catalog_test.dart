import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('EquipmentData parses bar-heavy positions, normals, indices and colors', () {
    final jsonBytes = File('assets/equipment/bar-heavy.json').readAsBytesSync();
    final bin = File('assets/equipment/bar-heavy.bin').readAsBytesSync();
    final data = EquipmentData.fromBytes(jsonBytes, bin);

    expect(data.vertexCount, greaterThan(100));
    expect(data.normals.length, data.positions.length);
    expect(data.indices, isNotEmpty);
    expect(data.vertexColors.length, data.vertexCount * 4);

    // Every vertex color channel stays in [0, 1] linear range with alpha 1.
    for (var i = 0; i < data.vertexColors.length; i += 4) {
      expect(data.vertexColors[i], inInclusiveRange(0, 1));
      expect(data.vertexColors[i + 3], 1.0);
    }
    // bar-heavy first color is chrome-like (0xd4dcde-ish); distinct from plate color.
    final distinctColors = <String>{};
    for (var i = 0; i < data.vertexColors.length; i += 4) {
      distinctColors.add(
        '${data.vertexColors[i].toStringAsFixed(3)},${data.vertexColors[i + 1].toStringAsFixed(3)}',
      );
    }
    expect(distinctColors.length, greaterThanOrEqualTo(3));
  });

  test('EquipmentData rejects out-of-range indices', () {
    final json = {
      'layout': {
        'positions': [0, 12],
        'normals': [12, 12],
        'indices': [24, 6],
      },
      'counts': [3],
      'colors': [0xFFFFFF],
    };
    final bin = List<int>.filled(36, 0);
    // index 5 >= vertexCount (1)
    bin[24] = 5;
    bin[25] = 0;
    expect(
      () => EquipmentData.fromBytes(
        Uint8List.fromList(utf8.encode(jsonEncode(json))),
        Uint8List.fromList(bin),
      ),
      throwsFormatException,
    );
  });

  test('bundled catalog, steps, clips, rigs and equipment are complete', () {
    final catalogJson = File('assets/catalog.json').readAsStringSync();
    final stepsJson = File('assets/steps.json').readAsStringSync();
    final catalog = ExerciseCatalog.fromJsonStrings(catalogJson, stepsJson);
    expect(catalog.exercises.length, 8);

    for (final e in catalog.exercises) {
      expect(e.displayName, isNotEmpty);
      final steps = catalog.stepsFor(e.id);
      expect(steps, isNotNull, reason: 'steps for ${e.id}');
      expect(steps!.phases, isNotEmpty);
      expect(steps.phases.first.start, 0);
      expect(steps.phases.last.end, steps.frames);
      for (final p in steps.phases) {
        expect(p.durationFrames, greaterThan(0));
      }

      for (final sex in ['male', 'female']) {
        final clipFile = File('assets/clips/${e.id}-$sex.bin');
        expect(clipFile.existsSync(), isTrue, reason: clipFile.path);
        final clip = TtfClip.parse(clipFile.readAsBytesSync());
        final pose = SkinPose(clip);
        expect(pose.frames, greaterThan(0));
        expect(clip.rig.endsWith('-$sex'), isTrue, reason: 'rig ${clip.rig} for $sex');

        final glb = File('assets/rigs/${clip.rig}.glb');
        final metaFile = File('assets/rigs/${clip.rig}.meta.json');
        expect(glb.existsSync(), isTrue, reason: glb.path);
        expect(metaFile.existsSync(), isTrue, reason: metaFile.path);
        final meta = RigMeta.fromJson(
          jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>,
        );
        expect(meta.weld.length, meta.drawnCount);
        expect(meta.joints, hasLength(pose.jointNames.length));

        final eqNames = <String>{
          if (clip.prop != null) clip.prop!,
          if (clip.stationary != null) clip.stationary!,
          for (final p in clip.pieces) p[0].toString(),
          ...clip.rigid,
        };
        for (final name in eqNames) {
          expect(
            File('assets/equipment/$name.json').existsSync(),
            isTrue,
            reason: '$name.json missing for ${e.id}-$sex',
          );
          expect(
            File('assets/equipment/$name.bin').existsSync(),
            isTrue,
            reason: '$name.bin missing for ${e.id}-$sex',
          );
        }
      }
    }
  });

  test('bundled phase intervals align with upstream times for squat', () {
    final catalog = ExerciseCatalog.fromJsonStrings(
      File('assets/catalog.json').readAsStringSync(),
      File('assets/steps.json').readAsStringSync(),
    );
    final squat = catalog.stepsFor('bodyweight-squat')!;
    expect(squat.phases.map((p) => (p.start, p.end, p.kind)).toList(), [
      (0, 6, 'hold'),
      (6, 60, 'move'),
      (60, 66, 'hold'),
      (66, 110, 'move'),
      (110, 120, 'hold'),
    ]);
    expect(squat.phaseIndexAt(0), 0);
    expect(squat.phaseIndexAt(60), 2);
    expect(squat.phaseIndexAt(119.9), 4);
  });
}
