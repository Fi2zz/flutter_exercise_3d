import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Pure-CPU geometry and material data of one upstream equipment asset.
///
/// Files are `<name>.json` (layout/counts/colors) and `<name>.bin`
/// (`positions`, `normals`, `indices`). Parsing does no GPU calls so it can be
/// unit tested without a GPU context.
class EquipmentData {
  EquipmentData({
    required this.positions,
    required this.normals,
    required this.indices,
    required this.vertexColors,
  });

  factory EquipmentData.fromBytes(Uint8List jsonBytes, Uint8List bin) {
    final header = jsonDecode(utf8.decode(jsonBytes)) as Map<String, dynamic>;
    final layout = (header['layout'] as Map).cast<String, dynamic>();

    Float32List readFloats(String key, int components) {
      final span = layout[key] as List?;
      if (span == null || span.length != 2) {
        throw FormatException('Equipment missing section "$key"');
      }
      final offset = (span[0] as num).toInt();
      final size = (span[1] as num).toInt();
      if (offset < 0 ||
          size < 0 ||
          size % 4 != 0 ||
          offset + size > bin.length) {
        throw FormatException('Equipment damaged section "$key"');
      }
      final view = ByteData.sublistView(bin, offset, offset + size);
      final count = size ~/ 4;
      if (count % components != 0) {
        throw FormatException('Equipment bad component count in "$key"');
      }
      final out = Float32List(count);
      for (var i = 0; i < count; i++) {
        out[i] = view.getFloat32(i * 4, Endian.little);
      }
      return out;
    }

    final positions = readFloats('positions', 3);
    final normals = readFloats('normals', 3);
    final indexSpan = layout['indices'] as List?;
    if (indexSpan == null || indexSpan.length != 2) {
      throw const FormatException('Equipment missing section "indices"');
    }
    final indexOffset = (indexSpan[0] as num).toInt();
    final indexSize = (indexSpan[1] as num).toInt();
    if (indexOffset < 0 ||
        indexSize % 2 != 0 ||
        indexOffset + indexSize > bin.length) {
      throw const FormatException('Equipment damaged section "indices"');
    }
    final indexView = ByteData.sublistView(bin, indexOffset, indexOffset + indexSize);
    final indices = Uint16List(indexSize ~/ 2);
    for (var i = 0; i < indices.length; i++) {
      final v = indexView.getUint16(i * 2, Endian.little);
      if (v >= positions.length ~/ 3) {
        throw const FormatException('Equipment index out of range');
      }
      indices[i] = v;
    }

    final vertexCount = positions.length ~/ 3;
    if (normals.length != positions.length) {
      throw const FormatException('Equipment normals length mismatch');
    }

    // Upstream groups indices by material color; expand to per-vertex linear
    // RGBA so the whole piece draws in one primitive with one PBR material.
    final vertexColors = Float32List(vertexCount * 4);
    for (var i = 0; i < vertexCount; i++) {
      vertexColors[4 * i + 3] = 1;
    }
    final counts = header['counts'] as List? ?? const [];
    final colors = header['colors'] as List? ?? const [];
    var start = 0;
    for (var g = 0; g < counts.length; g++) {
      final count = (counts[g] as num).toInt();
      final hex = g < colors.length ? (colors[g] as num).toInt() : 0xFFFFFF;
      final r = linearFromSrgb(((hex >> 16) & 0xFF) / 255.0);
      final gg = linearFromSrgb(((hex >> 8) & 0xFF) / 255.0);
      final b = linearFromSrgb((hex & 0xFF) / 255.0);
      final end = (start + count).clamp(0, indices.length);
      for (var i = start.clamp(0, indices.length); i < end; i++) {
        final v = indices[i];
        vertexColors[4 * v] = r;
        vertexColors[4 * v + 1] = gg;
        vertexColors[4 * v + 2] = b;
        vertexColors[4 * v + 3] = 1;
      }
      start += count;
    }

    return EquipmentData(
      positions: positions,
      normals: normals,
      indices: indices,
      vertexColors: vertexColors,
    );
  }

  final Float32List positions;
  final Float32List normals;
  final Uint16List indices;

  /// Linear RGBA per vertex.
  final Float32List vertexColors;

  int get vertexCount => positions.length ~/ 3;

  MeshGeometry? _geometry;
  PhysicallyBasedMaterial? _material;

  /// Shared GPU geometry; created lazily on first call (needs GPU context).
  ///
  /// Upstream equipment renders double-sided with authored normals and mixes
  /// triangle winding on some gym meshes, so skip winding audit for it.
  MeshGeometry get geometry {
    final existing = _geometry;
    if (existing != null) return existing;
    final prev = MeshGeometry.debugCheckWinding;
    MeshGeometry.debugCheckWinding = false;
    try {
      return _geometry = MeshGeometry.fromArrays(
        positions: positions,
        normals: normals,
        indices: indices,
        colors: vertexColors,
      );
    } finally {
      MeshGeometry.debugCheckWinding = prev;
    }
  }

  /// Shared double-sided PBR material (upstream uses `DoubleSide`, roughness
  /// 0.6; metals in upstream also use metalness 0 with roughness 0.6).
  PhysicallyBasedMaterial get material => _material ??= (PhysicallyBasedMaterial()
        ..baseColorFactor = vm.Vector4(1, 1, 1, 1)
        ..metallicFactor = 0.0
        ..roughnessFactor = 0.6
        ..doubleSided = true);

  Node createNode({String name = ''}) =>
      Node(name: name, mesh: Mesh(geometry, material));
}

double linearFromSrgb(double c) => c <= 0.04045
    ? c / 12.92
    : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// Loads and caches upstream equipment meshes from package assets.
class EquipmentLibrary {
  EquipmentLibrary({AssetBundle? bundle, this.package = 'flutter_exercise_3d'})
      : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final String package;
  final Map<String, Future<EquipmentData>> _cache = {};

  String _assetPath(String name, String ext) =>
      'packages/$package/assets/equipment/$name$ext';

  Future<EquipmentData> load(String name) {
    return _cache.putIfAbsent(name, () async {
      try {
        final jsonData = await _bundle.load(_assetPath(name, '.json'));
        final binData = await _bundle.load(_assetPath(name, '.bin'));
        return EquipmentData.fromBytes(
          jsonData.buffer.asUint8List(),
          binData.buffer.asUint8List(),
        );
      } catch (_) {
        _cache.remove(name);
        rethrow;
      }
    });
  }
}
