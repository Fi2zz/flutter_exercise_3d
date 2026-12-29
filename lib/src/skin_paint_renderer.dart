import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'equipment_library.dart' show linearFromSrgb;
import 'exercise_scene_content.dart';
import 'glb_mesh_data.dart';
import 'muscle_paint.dart';
import 'rig_meta.dart';
import 'ttf_clip.dart';

/// Applies the custom `.fmat` skin material and updates its `paint` vertex
/// attribute for muscle highlight or mistake-region spot highlight.
class SkinPaintRenderer {
  SkinPaintRenderer._({
    required this.material,
    required this.muscleTexture,
    required this.skinTexture,
    required this.musclePaint,
    required this._geometries,
    required this._originalMaterials,
    required this._primitives,
    required List<double> muscleOpacity,
    required this.useSkinTexture,
  }) : _muscleOpacity = List<double>.of(muscleOpacity);

  final FmatMaterial material;
  final Texture2D muscleTexture;
  final Texture2D skinTexture;
  final MusclePaint musclePaint;
  final List<Geometry> _geometries;
  final List<Material> _originalMaterials;
  final List<MeshPrimitive> _primitives;

  List<double> _muscleOpacity;
  int _selectedMuscle = 0;
  bool _musclesEnabled = true;
  bool useSkinTexture;

  String? _spotRegion;
  double? _spotRadius;
  bool _spotWrong = true;

  String? _appliedUniformKey;
  String? _appliedPaintKey;
  int _lastSpotFrame = -1;

  static const int _goodHex = 0x03D173;
  static const int _badHex = 0xFF2417;
  static const int _accentHex = 0xFFFF5A4E;

  static Future<SkinPaintRenderer> load({
    required ExerciseSceneContent content,
    required TtfClip clip,
    required RigMeta meta,
    List<double> muscleOpacity = const [],
    bool useSkinTexture = true,
    String package = 'flutter_exercise_3d',
  }) async {
    final sex = clip.rig.endsWith('-female') ? 'female' : 'male';
    final results = await Future.wait<Object>([
      loadFmatMaterial(
        'assets/materials/skin_paint.fmat',
        package: package,
        bundleName: 'exercise3d',
      ),
      Texture2D.fromAsset('packages/$package/assets/skins/$sex.jpg'),
      Texture2D.fromAsset('packages/$package/assets/skins/${sex}_skin.jpg'),
    ]);
    final material = results[0] as FmatMaterial;
    final muscleTexture = results[1] as Texture2D;
    final skinTexture = results[2] as Texture2D;
    material.parameters.setTextureSource(
      'skin_texture',
      useSkinTexture ? skinTexture : muscleTexture,
    );

    final meshData = GlbMeshData.parse(content.glbBytes);
    final musclePaint = MusclePaint(clip: clip, meta: meta, mesh: meshData);

    final primitives = content.bodyMeshNode.mesh!.primitives;
    final geometries = <Geometry>[];
    final originalMaterials = <Material>[];
    for (final p in primitives) {
      geometries.add(p.geometry);
      originalMaterials.add(p.material);
      p.material = material;
    }

    return SkinPaintRenderer._(
      material: material,
      muscleTexture: muscleTexture,
      skinTexture: skinTexture,
      musclePaint: musclePaint,
      geometries: geometries,
      originalMaterials: originalMaterials,
      primitives: primitives,
      muscleOpacity: muscleOpacity,
      useSkinTexture: useSkinTexture,
    );
  }

  void setMuscleStyle({
    required List<double> opacity,
    int selected = 0,
    bool enabled = true,
    bool? useSkinTexture,
  }) {
    _muscleOpacity = List<double>.of(opacity);
    _selectedMuscle = selected;
    _musclesEnabled = enabled;
    if (useSkinTexture != null && useSkinTexture != this.useSkinTexture) {
      this.useSkinTexture = useSkinTexture;
      material.parameters.setTextureSource(
        'skin_texture',
        useSkinTexture ? skinTexture : muscleTexture,
      );
    }
  }

  String? _spotSig;

  void setSpot({String? region, double? radius, bool wrong = true}) {
    final sig = '$region|$radius|$wrong';
    _spotRegion = region;
    _spotRadius = radius;
    _spotWrong = wrong;
    if (sig != _spotSig) {
      _spotSig = sig;
      _lastSpotFrame = -1;
      _appliedPaintKey = null;
    }
  }

  /// Call after `SkinPose.pose(...)` with the sampled joint matrices.
  /// Only uploads the `paint` stream when its values changed (or on integer
  /// frame changes while spot highlight is active).
  void update(int frame, List<double> now) {
    final spotActive = _spotRegion != null && _spotRadius != null;
    if (spotActive) {
      final spotUniformKey = _spotWrong ? 'spot-bad' : 'spot-good';
      if (_lastSpotFrame != frame ||
          _appliedUniformKey != spotUniformKey ||
          _appliedPaintKey != 'spot-mode') {
        final spot = musclePaint.paintSpot(
          _spotRegion!,
          _spotRadius!,
          now,
        );
        _lastSpotFrame = frame;
        if (spot != null) {
          _setUniforms(
            modeKey: _spotWrong ? 'spot-bad' : 'spot-good',
            tintHex: _spotWrong ? _badHex : _goodHex,
            most: 0.9,
            gain: 1.2,
          );
          final drawn = musclePaint.toDrawnAttribute(spot);
          _uploadPaint(drawn);
          _appliedPaintKey = 'spot-mode';
          return;
        }
      } else {
        return;
      }
    }

    if (_musclesEnabled) {
      final key = 'muscle-$_selectedMuscle-${_muscleOpacity.join(',')}';
      if (_appliedPaintKey == key) return;
      final weights = musclePaint.paintMuscles(
        _muscleOpacity,
        selected: _selectedMuscle,
      );
      _setUniforms(
        modeKey: 'muscle',
        tintHex: _accentHex,
        most: 0.8,
        gain: 1.0,
      );
      _uploadPaint(musclePaint.toDrawnAttribute(weights));
      _appliedPaintKey = key;
    } else {
      if (_appliedPaintKey == 'none') return;
      _uploadPaint(Float32List(musclePaint.drawnCount));
      _appliedPaintKey = 'none';
    }
  }

  void dispose() {
    // Restore original material on shared primitives before scene teardown.
    for (var i = 0; i < _primitives.length; i++) {
      _primitives[i].material = _originalMaterials[i];
    }
  }

  void _setUniforms({
    required String modeKey,
    required int tintHex,
    required double most,
    required double gain,
  }) {
    if (_appliedUniformKey == modeKey) return;
    _appliedUniformKey = modeKey;
    final r = linearFromSrgb(((tintHex >> 16) & 0xFF) / 255.0);
    final g = linearFromSrgb(((tintHex >> 8) & 0xFF) / 255.0);
    final b = linearFromSrgb((tintHex & 0xFF) / 255.0);
    final params = material.parameters;
    params.setVec4('paint_tint', vm.Vector4(r, g, b, 1));
    params.setFloat('paint_bias', 0.0);
    params.setFloat('paint_gain', gain);
    params.setFloat('paint_most', most);
  }

  void _uploadPaint(Float32List data) {
    for (final g in _geometries) {
      g.setCustomAttribute('paint', data, components: 1);
    }
  }
}
