import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'exercise_catalog.dart';

/// Playback state shared between the 3D view, controls and step timeline.
///
/// Mirrors upstream `ExercisePlayer` transitions: form weights cross-fade over
/// 0.6s (even while paused), `tempo` mistakes without their own timing play
/// faster via [rushes], and an optional `[loopStart, loopEnd)` frame range loops
/// a single step.
class Exercise3DController extends ChangeNotifier {
  static const double transitionSeconds = 0.6;

  bool _playing = true;
  double _frame = 0;
  double _speed = 1;
  Map<String, double> _weights = const {'good': 1};
  String _targetForm = 'good';
  Map<String, double>? _transitionFrom;
  String? _transitionTo;
  double _transitionTime = 0;

  String? _mistakeId;
  bool _wrong = true;

  int? _loopStart;
  int? _loopEnd;
  int loopCount = 0;

  int frames = 0;
  int fps = 30;
  bool rushes = false;

  bool get playing => _playing;
  double get frame => _frame;
  double get speed => _speed;
  Map<String, double> get weights => _weights;
  String get targetForm => _targetForm;
  String? get mistakeId => _mistakeId;
  bool get wrong => _wrong;

  int? get loopStart => _loopStart;
  int? get loopEnd => _loopEnd;
  bool get hasLoopRange => _loopStart != null && _loopEnd != null;

  double get progress => frames <= 1 ? 0 : _frame / (frames - 1);

  bool get transitioning => _transitionFrom != null;

  set playing(bool value) {
    if (_playing == value) return;
    _playing = value;
    notifyListeners();
  }

  set speed(double value) {
    if (_speed == value) return;
    _speed = value;
    notifyListeners();
  }

  void toggle() => playing = !playing;

  void configure({required int frames, required int fps, bool rushes = false}) {
    this.frames = frames;
    this.fps = fps;
    this.rushes = rushes;
    if (_frame > math.max(0, frames - 1)) _frame = math.max(0, frames - 1).toDouble();
    notifyListeners();
  }

  void resetForm() {
    _transitionFrom = null;
    _transitionTo = null;
    _transitionTime = 0;
    _weights = const {'good': 1};
    _targetForm = 'good';
    _mistakeId = null;
    _wrong = true;
    notifyListeners();
  }

  /// Selects a mistake (or `null` to return to good form). `wrong` picks the
  /// mistake form (`true`) or the good form (`false`) for comparison.
  void compare(MistakeInfo? mistake, {bool wrong = true}) {
    _mistakeId = mistake?.id;
    _wrong = mistake != null && wrong;
    _applyForm(_wrong ? mistake!.id : 'good');
    notifyListeners();
  }

  void showForm(String mode, {bool animate = true}) {
    _applyForm(mode, animate: animate);
    notifyListeners();
  }

  void _applyForm(String mode, {bool animate = true}) {
    _targetForm = mode;
    final already = _weights.length == 1 && (_weights[mode] ?? 0) == 1.0;
    if (!animate || already) {
      _transitionFrom = null;
      _transitionTo = null;
      _transitionTime = 0;
      _weights = {mode: 1.0};
    } else {
      _transitionFrom = Map<String, double>.of(_weights);
      _transitionTo = mode;
      _transitionTime = 0;
    }
  }

  void setWeights(Map<String, double> weights) {
    _transitionFrom = null;
    _transitionTo = null;
    _weights = Map.unmodifiable(weights);
    notifyListeners();
  }

  void setLoopRange(int? start, int? end) {
    if (start == null || end == null || frames <= 0) {
      if (!hasLoopRange) return;
      _loopStart = null;
      _loopEnd = null;
      loopCount = 0;
      notifyListeners();
      return;
    }
    final s = start.clamp(0, math.max(0, frames - 1)).toInt();
    final e = end.clamp(s + 1, frames).toInt();
    _loopStart = s;
    _loopEnd = e;
    loopCount = 0;
    if (_frame < s || _frame >= e) _frame = s.toDouble();
    notifyListeners();
  }

  void clearLoop() => setLoopRange(null, null);

  void seek(double frame) {
    _frame = frames <= 0
        ? 0
        : frame.clamp(0, (frames - 1).toDouble()).toDouble();
    notifyListeners();
  }

  void advance(double dt) {
    if (dt <= 0) return;
    var changed = false;

    final from = _transitionFrom;
    final to = _transitionTo;
    if (from != null && to != null) {
      _transitionTime += dt;
      final t = math.min(1.0, _transitionTime / transitionSeconds);
      final e = _ease(t);
      final next = <String, double>{
        for (final entry in from.entries) entry.key: entry.value * (1 - e),
      };
      next[to] = (next[to] ?? 0) + e;
      if (t >= 1) {
        _weights = {to: 1.0};
        _transitionFrom = null;
        _transitionTo = null;
      } else {
        _weights = next;
      }
      changed = true;
    }

    if (frames > 0 && _playing) {
      final rush = rushes ? (_weights['tempo'] ?? 0) : 0.0;
      final lo = (_loopStart ?? 0).clamp(0, frames - 1);
      final hi = (_loopEnd ?? frames).clamp(lo + 1, frames);
      var next = _frame + dt * fps * _speed * (1 + rush);
      if (next >= hi) {
        final span = (hi - lo).toDouble();
        final wraps = math.max(1, ((next - lo) / span).floor());
        loopCount += wraps;
        next = lo + ((next - lo) % span);
      } else if (next < lo) {
        next = lo.toDouble();
      }
      if (next != _frame) {
        _frame = next;
        changed = true;
      }
    }

    if (changed) notifyListeners();
  }

  static double _ease(double t) => t * t * (3 - 2 * t);
}
