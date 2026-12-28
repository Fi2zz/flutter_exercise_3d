import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('form transition cross-fades over 0.6s even while paused', () {
    final c = Exercise3DController();
    c.configure(frames: 120, fps: 30);
    c.playing = false;

    c.showForm('knees');
    expect(c.transitioning, isTrue);
    expect(c.targetForm, 'knees');

    c.advance(0.3);
    expect(c.weights['good']!, closeTo(0.5, 1e-9));
    expect(c.weights['knees']!, closeTo(0.5, 1e-9));

    c.advance(0.31);
    expect(c.transitioning, isFalse);
    expect(c.weights, {'knees': 1.0});
  });

  test('compare switches mistake/wrong/good modes', () {
    final c = Exercise3DController();
    c.configure(frames: 120, fps: 30);
    const m = MistakeInfo(id: 'lean', region: 'torso', label: 'Chest falls forward');

    c.compare(m, wrong: true);
    expect(c.mistakeId, 'lean');
    expect(c.wrong, isTrue);
    expect(c.targetForm, 'lean');

    c.compare(m, wrong: false);
    expect(c.mistakeId, 'lean');
    expect(c.wrong, isFalse);
    expect(c.targetForm, 'good');

    c.compare(null);
    expect(c.mistakeId, isNull);
    expect(c.targetForm, 'good');
  });

  test('loop range wraps within [loopStart, loopEnd) and counts loops', () {
    final c = Exercise3DController();
    c.configure(frames: 120, fps: 30);
    c.setLoopRange(10, 20);
    c.seek(18);
    expect(c.loopCount, 0);

    // +6 frames: 18 -> 24 wraps into [10, 20) at 14.
    c.advance(0.2);
    expect(c.frame, closeTo(14, 1e-9));
    expect(c.loopCount, 1);

    // +6 frames: 14 -> 20 wraps to 10.
    c.advance(0.2);
    expect(c.frame, closeTo(10, 1e-9));
    expect(c.loopCount, 2);

    c.clearLoop();
    expect(c.hasLoopRange, isFalse);
  });

  test('tempo rush increases playback speed when rushes is true', () {
    final c = Exercise3DController();
    c.configure(frames: 120, fps: 30, rushes: true);
    c.setWeights({'tempo': 1});
    c.advance(0.1);
    expect(c.frame, closeTo(6.0, 1e-9));

    final c2 = Exercise3DController();
    c2.configure(frames: 120, fps: 30, rushes: false);
    c2.setWeights({'tempo': 1});
    c2.advance(0.1);
    expect(c2.frame, closeTo(3.0, 1e-9));
  });
}
