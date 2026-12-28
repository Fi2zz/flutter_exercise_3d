import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('clip reader rejects non-TTF1 bytes', () {
    expect(
      () => TtfClip.parse(Uint8List.fromList(List.filled(32, 0))),
      throwsFormatException,
    );
  });

  test('bundled demo clip parses and samples the good path', () {
    final bytes = File('assets/clips/bodyweight-squat-male.bin')
        .readAsBytesSync();
    final clip = TtfClip.parse(bytes);
    expect(clip.rig, 'body-palm-male');
    expect(clip.frames, 120);
    expect(clip.fps, 30);
    expect(clip.pathNames, contains('good'));
    final pose = Float32List(12 * 19);
    clip.sampleGood(0, 19, pose);
    expect(pose[0], closeTo(1.0, 1e-5));
    expect(pose[11], closeTo(-0.247768, 1e-4));
  });
}
