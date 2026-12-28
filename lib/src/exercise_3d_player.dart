import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'ttf_clip.dart';

const _rigAsset = 'packages/flutter_exercise_3d/assets/rigs/body-palm-male.glb';
const _clipAsset =
    'packages/flutter_exercise_3d/assets/clips/bodyweight-squat-male.bin';

/// Playback state shared between the 3D view and the demo controls.
class Exercise3DController extends ChangeNotifier {
  bool _playing = true;
  double _frame = 0;
  double _speed = 1;
  int frames = 0;
  int fps = 30;

  bool get playing => _playing;
  double get frame => _frame;
  double get speed => _speed;
  double get progress => frames <= 1 ? 0 : (_frame % frames) / (frames - 1);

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

  void configure({required int frames, required int fps}) {
    this.frames = frames;
    this.fps = fps;
    notifyListeners();
  }

  void seek(double frame) {
    _frame = frames <= 0 ? 0 : frame.clamp(0, frames - 1).toDouble();
    notifyListeners();
  }

  void advance(double dt) {
    if (frames <= 0 || !_playing) return;
    _frame = (_frame + dt * fps * _speed) % frames;
    notifyListeners();
  }
}

/// Loads the single bundled rig + clip and renders it with flutter_scene.
class Exercise3DPlayer extends StatefulWidget {
  const Exercise3DPlayer({super.key, this.controller});

  final Exercise3DController? controller;

  @override
  State<Exercise3DPlayer> createState() => _Exercise3DPlayerState();
}

class _Exercise3DPlayerState extends State<Exercise3DPlayer>
    with SingleTickerProviderStateMixin {
  Exercise3DController get _controller =>
      widget.controller ?? (_fallbackController ??= Exercise3DController());
  Exercise3DController? _fallbackController;

  Scene? _scene;
  TtfClip? _clip;
  List<Node> _joints = const [];
  final Float32List _pose = Float32List(12 * 19);
  final vm.Matrix4 _scratch = vm.Matrix4.identity();
  Ticker? _ticker;
  Object? _error;
  bool _loading = true;
  double _azimuth = 0.73;
  double _polar = 0.18;
  double _distance = 4.6;
  vm.Vector3 _center = vm.Vector3(0, 0.9, 0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rigData = await rootBundle.load(_rigAsset);
      final clipData = await rootBundle.load(_clipAsset);
      final clip = TtfClip.parse(clipData.buffer.asUint8List());
      if (clip.rig != 'body-palm-male') {
        throw FormatException('Unexpected rig ${clip.rig}');
      }
      final rig = await Node.fromGlbBytes(rigData.buffer.asUint8List());
      final joints = <Node>[];
      for (final name in [
        'pelvis',
        'chest',
        'head',
        'thighL',
        'shinL',
        'footL',
        'upperL',
        'fore0L',
        'fore1L',
        'fore2L',
        'gripL',
        'thighR',
        'shinR',
        'footR',
        'upperR',
        'fore0R',
        'fore1R',
        'fore2R',
        'gripR',
      ]) {
        final node = rig.getChildByName(name);
        if (node == null) throw StateError('Missing joint $name');
        joints.add(node);
      }
      final scene = Scene();
      scene.add(rig);
      final cam = clip.camera;
      if (cam != null) {
        final c = cam['center'] as List;
        final from = cam['from'] as List;
        _center = vm.Vector3(
          (c[0] as num).toDouble(),
          (c[1] as num).toDouble(),
          (c[2] as num).toDouble(),
        );
        final dir = vm.Vector3(
          (from[0] as num).toDouble(),
          (from[1] as num).toDouble(),
          (from[2] as num).toDouble(),
        ).normalized();
        _azimuth = math.atan2(dir.x, dir.z);
        _polar = math.asin(dir.y.clamp(-1.0, 1.0));
        final height = (cam['height'] as num).toDouble();
        final width = (cam['width'] as num).toDouble();
        _distance =
            math.max(height, width / 0.55) / (2 * math.tan(15 * math.pi / 180));
      }
      if (!mounted) return;
      setState(() {
        _scene = scene;
        _clip = clip;
        _joints = joints;
        _loading = false;
      });
      _controller.configure(frames: clip.frames, fps: clip.fps);
      _controller.addListener(_onControllerChanged);
      _applyPose(0);
      _ticker = createTicker((elapsed) {
        final dt = elapsed.inMicroseconds / 1e6;
        final delta = dt - (_lastElapsed);
        _lastElapsed = dt;
        if (delta > 0 && delta < 0.25) {
          final before = _controller.frame;
          _controller.advance(delta);
          if (before != _controller.frame) _applyPose(_controller.frame);
        }
      })..start();
    } catch (error, stack) {
      debugPrint('load failed: $error\n$stack');
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  double _lastElapsed = 0;

  void _onControllerChanged() {
    if (_clip != null) {
      _applyPose(_controller.frame);
      setState(() {});
    }
  }

  void _applyPose(double frame) {
    final clip = _clip;
    if (clip == null) return;
    final n = _joints.length;
    clip.sampleGood(frame.floor(), n, _pose);
    for (var i = 0; i < n; i++) {
      final k = 12 * i;
      _scratch.setEntry(0, 0, _pose[k]);
      _scratch.setEntry(0, 1, _pose[k + 1]);
      _scratch.setEntry(0, 2, _pose[k + 2]);
      _scratch.setEntry(0, 3, _pose[k + 3]);
      _scratch.setEntry(1, 0, _pose[k + 4]);
      _scratch.setEntry(1, 1, _pose[k + 5]);
      _scratch.setEntry(1, 2, _pose[k + 6]);
      _scratch.setEntry(1, 3, _pose[k + 7]);
      _scratch.setEntry(2, 0, _pose[k + 8]);
      _scratch.setEntry(2, 1, _pose[k + 9]);
      _scratch.setEntry(2, 2, _pose[k + 10]);
      _scratch.setEntry(2, 3, _pose[k + 11]);
      _scratch.setEntry(3, 0, 0);
      _scratch.setEntry(3, 1, 0);
      _scratch.setEntry(3, 2, 0);
      _scratch.setEntry(3, 3, 1);
      _joints[i].localTransform = _scratch.clone();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _controller.removeListener(_onControllerChanged);
    _scene?.dispose();
    super.dispose();
  }

  PerspectiveCamera _camera() {
    final dir = vm.Vector3(
      math.sin(_azimuth) * math.cos(_polar),
      math.sin(_polar),
      math.cos(_azimuth) * math.cos(_polar),
    );
    return PerspectiveCamera(
      fovRadiansY: 30 * math.pi / 180,
      position: _center + dir * _distance,
      target: _center,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('加载失败：$_error', textAlign: TextAlign.center),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) {
        setState(() {
          _azimuth -= details.delta.dx * 0.012;
          _polar = (_polar + details.delta.dy * 0.012).clamp(-1.2, 1.2);
        });
      },
      onDoubleTap: () {
        setState(() {
          _azimuth = 0.73;
          _polar = 0.18;
        });
      },
      child: SceneView(_scene!, cameraBuilder: (_) => _camera()),
    );
  }
}
