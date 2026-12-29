import 'dart:math' as math;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'exercise_catalog.dart';
import 'exercise_3d_controller.dart';
import 'exercise_scene_content.dart';
import 'rig_meta.dart';
import 'skin_paint_renderer.dart';
import 'skin_pose.dart';
import 'ttf_clip.dart';

export 'exercise_3d_controller.dart';

const String _kPackage = 'flutter_exercise_3d';

/// Renders one upstream exercise clip + rig (and its equipment) with
/// flutter_scene, driven by [SkinPose] and an [Exercise3DController].
class Exercise3DPlayer extends StatefulWidget {
  const Exercise3DPlayer({
    super.key,
    this.controller,
    this.exerciseId = 'bodyweight-squat',
    this.sex = 'male',
    this.exerciseInfo,
    this.selectedMuscle = 0,
    this.muscleHighlightEnabled = true,
    this.useSkinTexture = true,
  });

  final Exercise3DController? controller;
  final String exerciseId;

  /// `'male'` or `'female'`.
  final String sex;

  /// Optional catalog metadata used for muscle shares and mistake regions.
  final ExerciseInfo? exerciseInfo;

  /// 0 highlights all target muscles; 1..N highlights that 1-based muscle group.
  final int selectedMuscle;
  final bool muscleHighlightEnabled;

  /// Base body texture: `true` uses normal skin albedo, `false` uses the
  /// upstream anatomical muscle map.
  final bool useSkinTexture;

  @override
  State<Exercise3DPlayer> createState() => _Exercise3DPlayerState();
}

class _Exercise3DPlayerState extends State<Exercise3DPlayer>
    with SingleTickerProviderStateMixin {
  Exercise3DController get _controller =>
      widget.controller ?? (_fallbackController ??= Exercise3DController());
  Exercise3DController? _fallbackController;

  Scene? _scene;
  ExerciseSceneContent? _content;
  SkinPaintRenderer? _skinPaint;
  SkinPose? _pose;
  TtfClip? _clip;
  Ticker? _ticker;
  Object? _error;
  bool _loading = true;
  int _loadToken = 0;

  double _azimuth = 0.73;
  double _polar = 0.18;
  double _distance = 4.6;
  double _homeAzimuth = 0.73;
  double _homePolar = 0.18;
  vm.Vector3 _center = vm.Vector3(0, 0.9, 0);
  double _viewportAspect = 0.55;
  Map<String, dynamic>? _homeFraming;
  String? _appliedMistakeId;
  bool _appliedWrong = true;

  // Camera transition state (upstream `go` over 0.44s).
  vm.Vector3? _camMoveFromCenter;
  vm.Vector3? _camMoveToCenter;
  double _camMoveFromAzimuth = 0;
  double _camMoveToAzimuth = 0;
  double _camMoveFromPolar = 0;
  double _camMoveToPolar = 0;
  double _camMoveFromDistance = 0;
  double _camMoveToDistance = 0;
  double _camMoveTime = 0;
  bool _camMoving = false;
  double _lastTickElapsed = -1;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    _load();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant Exercise3DPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _fallbackController)?.removeListener(_onControllerChanged);
      _controller.addListener(_onControllerChanged);
    }
    if (oldWidget.exerciseId != widget.exerciseId || oldWidget.sex != widget.sex) {
      _teardownScene();
      _loading = true;
      _error = null;
      _load();
    } else if (oldWidget.selectedMuscle != widget.selectedMuscle ||
        oldWidget.muscleHighlightEnabled != widget.muscleHighlightEnabled ||
        oldWidget.useSkinTexture != widget.useSkinTexture ||
        oldWidget.exerciseInfo != widget.exerciseInfo) {
      _syncSkinPaintStyle();
      _applyPose(_controller.frame);
    }
  }

  void _teardownScene() {
    _skinPaint?.dispose();
    _skinPaint = null;
    final scene = _scene;
    if (scene != null) {
      _content?.dispose(scene);
      scene.dispose();
    }
    _scene = null;
    _content = null;
    _pose = null;
    _clip = null;
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    try {
      final clipAsset =
          'packages/$_kPackage/assets/clips/${widget.exerciseId}-${widget.sex}.bin';
      final clipData = await rootBundle.load(clipAsset);
      final clip = TtfClip.parse(clipData.buffer.asUint8List(clipData.offsetInBytes, clipData.lengthInBytes));
      final pose = SkinPose(clip);

      final scene = Scene();
      final content = await ExerciseSceneContent.load(
        scene: scene,
        clip: clip,
        pose: pose,
      );
      if (!mounted || token != _loadToken) {
        scene.dispose();
        return;
      }

      setState(() {
        _scene = scene;
        _content = content;
        _pose = pose;
        _clip = clip;
        _loading = false;
        _error = null;
      });
      _applyCameraHeader(clip.camera);
      _appliedMistakeId = _controller.mistakeId;
      _appliedWrong = _controller.wrong;
      _controller
        ..clearLoop()
        ..seek(0)
        ..configure(frames: pose.frames, fps: clip.fps, rushes: pose.rushes);
      _applyPose(_controller.frame);
      unawaited(_initSkinPaint(content, clip, token));
    } catch (error, stack) {
      debugPrint('Exercise3DPlayer load failed: $error\n$stack');
      if (!mounted || token != _loadToken) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _initSkinPaint(
    ExerciseSceneContent content,
    TtfClip clip,
    int token,
  ) async {
    try {
      final meta = await RigMeta.load(clip.rig);
      if (!mounted || token != _loadToken || _content != content) return;
      final muscleOpacity = [
        for (final m in widget.exerciseInfo?.muscles ?? const <MuscleShare>[])
          0.8 * m.share,
      ];
      final renderer = await SkinPaintRenderer.load(
        content: content,
        clip: clip,
        meta: meta,
        muscleOpacity: muscleOpacity,
        useSkinTexture: widget.useSkinTexture,
      );
      if (!mounted || token != _loadToken || _content != content) {
        renderer.dispose();
        return;
      }
      _skinPaint = renderer;
      _syncSkinPaintStyle();
      _applyPose(_controller.frame);
    } catch (error, stack) {
      // Graceful fallback: keep the GLB's built-in skin material.
      debugPrint('SkinPaint unavailable (using default material): $error\n$stack');
    }
  }

  void _syncSkinPaintStyle() {
    final renderer = _skinPaint;
    if (renderer == null) return;
    final muscleOpacity = [
      for (final m in widget.exerciseInfo?.muscles ?? const <MuscleShare>[])
        0.8 * m.share,
    ];
    renderer.setMuscleStyle(
      opacity: muscleOpacity,
      selected: widget.selectedMuscle,
      enabled: widget.muscleHighlightEnabled,
      useSkinTexture: widget.useSkinTexture,
    );

    final clip = _clip;
    final mistakeId = _controller.mistakeId;
    MistakeInfo? mistake;
    if (mistakeId != null) {
      for (final m in widget.exerciseInfo?.mistakes ?? const <MistakeInfo>[]) {
        if (m.id == mistakeId) {
          mistake = m;
          break;
        }
      }
    }
    final guide = mistakeId != null ? clip?.guides[mistakeId] : null;
    final radius = (guide?['radius'] as num?)?.toDouble();
    if (mistakeId != null && radius != null) {
      renderer.setSpot(
        region: mistake?.region ?? mistakeId,
        radius: radius,
        wrong: _controller.wrong,
      );
    } else {
      renderer.setSpot(region: null, radius: null);
    }
  }

  void _applyCameraHeader(Map<String, dynamic>? cam) {
    if (cam == null) return;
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
    _homeFraming = cam;
    _applyFramingDistance(cam);
    _homeAzimuth = _azimuth;
    _homePolar = _polar;
    _camMoving = false;
  }

  void _applyFramingDistance(Map<String, dynamic> cam) {
    final height = (cam['height'] as num).toDouble();
    final width = (cam['width'] as num).toDouble();
    final tall = math.max(height, width / _viewportAspect);
    _distance = tall / (2 * math.tan(15 * math.pi / 180));
  }

  void _onTick(Duration elapsed) {
    final nowSec = elapsed.inMicroseconds / 1e6;
    final dt = _lastTickElapsed < 0 ? 0.0 : nowSec - _lastTickElapsed;
    _lastTickElapsed = nowSec;

    if (dt > 0 && dt < 0.25) {
      _controller.advance(dt);
      if (_camMoving) {
        _camMoveTime += dt;
        final t = (_camMoveTime / 0.44).clamp(0.0, 1.0);
        final e = t * t * (3 - 2 * t);
        _center = _lerpVec(_camMoveFromCenter!, _camMoveToCenter!, e);
        _azimuth = _camMoveFromAzimuth + (_camMoveToAzimuth - _camMoveFromAzimuth) * e;
        _polar = _camMoveFromPolar + (_camMoveToPolar - _camMoveFromPolar) * e;
        _distance = _camMoveFromDistance + (_camMoveToDistance - _camMoveFromDistance) * e;
        if (t >= 1) _camMoving = false;
      }
    }
    _applyPose(_controller.frame);
  }

  void _onControllerChanged() {
    if (!mounted || _content == null) return;
    final placeChanged = _controller.mistakeId != _appliedMistakeId;
    if (placeChanged || _controller.wrong != _appliedWrong) {
      _appliedMistakeId = _controller.mistakeId;
      _appliedWrong = _controller.wrong;
      // Like upstream `compare`, only fly the camera to a guide when the
      // mistake region changes; toggling red/green keeps user's view.
      if (placeChanged) _updateGuideCamera();
      _syncSkinPaintStyle();
    }
    _applyPose(_controller.frame);
  }

  void _updateGuideCamera() {
    final clip = _clip;
    if (clip == null) return;
    final mistake = _appliedMistakeId;
    final guide = mistake != null ? clip.guides[mistake] : null;
    final framing = guide ?? _homeFraming;
    if (framing == null) return;
    _startCameraMoveTo(framing);
  }

  void _startCameraMoveTo(Map<String, dynamic> framing) {
    final c = framing['center'] as List;
    final from = framing['from'] as List;
    final targetCenter = vm.Vector3(
      (c[0] as num).toDouble(),
      (c[1] as num).toDouble(),
      (c[2] as num).toDouble(),
    );
    final dir = vm.Vector3(
      (from[0] as num).toDouble(),
      (from[1] as num).toDouble(),
      (from[2] as num).toDouble(),
    ).normalized();
    final toAzimuth = math.atan2(dir.x, dir.z);
    final toPolar = math.asin(dir.y.clamp(-1.0, 1.0));
    final height = (framing['height'] as num).toDouble();
    final width = (framing['width'] as num).toDouble();
    final toDistance =
        math.max(height, width / _viewportAspect) / (2 * math.tan(15 * math.pi / 180));

    // Shortest angular path for azimuth.
    var deltaAz = (toAzimuth - _azimuth) % (2 * math.pi);
    if (deltaAz > math.pi) deltaAz -= 2 * math.pi;

    _camMoveFromCenter = _center.clone();
    _camMoveToCenter = targetCenter;
    _camMoveFromAzimuth = _azimuth;
    _camMoveToAzimuth = _azimuth + deltaAz;
    _camMoveFromPolar = _polar;
    _camMoveToPolar = toPolar;
    _camMoveFromDistance = _distance;
    _camMoveToDistance = toDistance;
    _camMoveTime = 0;
    _camMoving = true;
  }

  void _applyPose(double frame) {
    final pose = _pose;
    final content = _content;
    if (pose == null || content == null) return;
    pose.pose(frame.floor(), _controller.weights);
    content.updateJointsAndEquipment();
    _skinPaint?.update(frame.floor(), pose.now);
  }

  @override
  void dispose() {
    _loadToken++;
    _ticker?.dispose();
    _controller.removeListener(_onControllerChanged);
    _teardownScene();
    _fallbackController?.dispose();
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
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 0 && constraints.maxHeight > 0) {
          final aspect = constraints.maxWidth / constraints.maxHeight;
          if ((aspect - _viewportAspect).abs() > 0.02) {
            _viewportAspect = aspect;
            final framing = (_appliedMistakeId != null &&
                    _clip?.guides[_appliedMistakeId] != null)
                ? _clip!.guides[_appliedMistakeId]!
                : _homeFraming;
            if (framing != null) {
              final height = (framing['height'] as num).toDouble();
              final width = (framing['width'] as num).toDouble();
              _distance = math.max(height, width / aspect) /
                  (2 * math.tan(15 * math.pi / 180));
            }
          }
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (details) {
            _camMoving = false;
            _azimuth -= details.delta.dx * 0.012;
            _polar = (_polar + details.delta.dy * 0.012).clamp(-1.2, 1.2);
          },
          onDoubleTap: () {
            _camMoving = false;
            _azimuth = _homeAzimuth;
            _polar = _homePolar;
            _center = _homeFraming != null
                ? vm.Vector3(
                    ((_homeFraming!['center'] as List)[0] as num).toDouble(),
                    ((_homeFraming!['center'] as List)[1] as num).toDouble(),
                    ((_homeFraming!['center'] as List)[2] as num).toDouble(),
                  )
                : _center;
            if (_homeFraming != null) _applyFramingDistance(_homeFraming!);
          },
          child: SceneView(_scene!, cameraBuilder: (_) => _camera()),
        );
      },
    );
  }

  static vm.Vector3 _lerpVec(vm.Vector3 a, vm.Vector3 b, double t) => vm.Vector3(
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.z + (b.z - a.z) * t,
      );
}
