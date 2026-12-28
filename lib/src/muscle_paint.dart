import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' as vm;

import 'glb_mesh_data.dart';
import 'rig_meta.dart';
import 'ttf_clip.dart';

/// Pure-Dart port of upstream `web/src/player/paint.ts` on top of GLB mesh data
/// and `SkinPose` joint matrices.
///
/// Muscle weights (`paintMuscles`) and spot fades (`paintSpot`) are computed per
/// seamless-skin vertex (upstream topology), then mapped to drawn vertices via
/// `weld` for `Geometry.setCustomAttribute('paint', ...)`.
class MusclePaint {
  MusclePaint({
    required TtfClip clip,
    required RigMeta meta,
    required GlbMeshData mesh,
  })  : _clip = clip,
        _counts = clip.counts,
        _weld = meta.weld,
        _skinCount = meta.skinCount,
        _drawnCount = meta.drawnCount,
        _positions = mesh.positions,
        _joints0 = mesh.joints,
        _weights0 = mesh.weights {
    if (_drawnCount != mesh.vertexCount) {
      throw StateError(
        'RigMeta drawnCount ($_drawnCount) != GLB vertexCount (${mesh.vertexCount})',
      );
    }
    if (_weld.length != _drawnCount) {
      throw StateError('weld length mismatch');
    }

    // Inverse bind matrices (column-major 16 floats per joint) -> Matrix4.
    _inverseBinds = [
      for (var j = 0; j < mesh.jointCount; j++)
        _columnMajorMatrix(mesh.inverseBindColumnMajor, j * 16),
    ];

    // Reorder source triangles so non-muscle faces come first, then `faces`
    // groups, and map drawn indices through `weld` (skin.ts lines 189-197).
    final source = mesh.indices;
    final faceCount = source.length ~/ 3;
    final faces = clip.has('faces') ? clip.uint16s('faces') : Uint16List(0);
    final used = Set<int>.of(faces);

    final order = <int>[
      for (var f = 0; f < faceCount; f++)
        if (!used.contains(f)) f,
      ...faces,
    ];
    triangles = Uint16List(source.length);
    for (var i = 0; i < order.length; i++) {
      final f = order[i];
      for (var c = 0; c < 3; c++) {
        final drawnIndex = source[3 * f + c];
        triangles[3 * i + c] = _weld[drawnIndex];
      }
    }
  }

  final TtfClip _clip;
  final Map<String, Uint16List> _regionCache = {};
  final List<int> _counts;
  final Uint16List _weld;
  final int _skinCount;
  final int _drawnCount;
  final Float32List _positions;
  final Uint16List _joints0;
  final Float32List _weights0;
  late final List<vm.Matrix4> _inverseBinds;

  /// Seamless-skin triangle vertex indices, muscle groups together in order.
  late final Uint16List triangles;

  int get skinCount => _skinCount;
  int get drawnCount => _drawnCount;

  /// Per-muscle weights for each seamless-skin vertex (`0..1`).
  ///
  /// Matches `paint.ts` `paintMuscles`: pass [opacity] already scaled by `0.8`
  /// per muscle (`share * 0.8`), and [selected] = 0 for all muscles or the
  /// 1-based group index (`muscleIndex + 1`).
  Float32List paintMuscles(List<double> opacity, {int selected = 0}) {
    final count = _skinCount;
    final weights = Float32List(count);
    final share = Float32List(count);
    var start = 0;
    for (var group = 0; group < _counts.length; group++) {
      final size = _counts[group];
      final visible = group > 0 && (selected == 0 || selected == group);
      final raw = visible
          ? (group - 1 < opacity.length ? opacity[group - 1] : 0.0)
          : 0.0;
      final t = (raw / 0.8).clamp(0.0, 1.0);
      final level = t == 0 ? 0.0 : 0.5 - math.sin(math.asin(1 - 2 * t) / 3);
      final end = math.min(start + size, triangles.length);
      for (var i = start; i < end; i++) {
        final v = triangles[i];
        weights[v] += level;
        share[v]++;
      }
      start += size;
    }
    for (var i = 0; i < count; i++) {
      share[i] = 1 / math.max(1.0, share[i]);
      weights[i] *= share[i];
    }

    final next = Float32List(count);
    final tri = triangles;
    for (var pass = 0; pass < 6; pass++) {
      for (var i = 0; i < tri.length; i += 3) {
        final sum =
            (weights[tri[i]] + weights[tri[i + 1]] + weights[tri[i + 2]]) / 3;
        next[tri[i]] += sum;
        next[tri[i + 1]] += sum;
        next[tri[i + 2]] += sum;
      }
      for (var i = 0; i < count; i++) {
        weights[i] = next[i] * share[i];
      }
      next.fillRange(0, count, 0);
    }
    return weights;
  }

  /// Current world-space positions of seamless-skin vertices (3 per vertex),
  /// computed with linear blend skinning using `now` joint matrices and the
  /// GLB inverse bind matrices (the same transform the GPU applies).
  Float32List computeSkinPoints(List<double> now) {
    final n = _inverseBinds.length;
    // Flat row-major 3x4 skin matrices per joint: skinMat = M_now * IBM.
    final skinMatrices = Float64List(n * 12);
    final mNow = vm.Matrix4.identity();
    for (var j = 0; j < n; j++) {
      final k = 12 * j;
      mNow.setEntry(0, 0, now[k]);
      mNow.setEntry(0, 1, now[k + 1]);
      mNow.setEntry(0, 2, now[k + 2]);
      mNow.setEntry(0, 3, now[k + 3]);
      mNow.setEntry(1, 0, now[k + 4]);
      mNow.setEntry(1, 1, now[k + 5]);
      mNow.setEntry(1, 2, now[k + 6]);
      mNow.setEntry(1, 3, now[k + 7]);
      mNow.setEntry(2, 0, now[k + 8]);
      mNow.setEntry(2, 1, now[k + 9]);
      mNow.setEntry(2, 2, now[k + 10]);
      mNow.setEntry(2, 3, now[k + 11]);
      final mSkin = mNow * _inverseBinds[j];
      final s = mSkin.storage; // column-major
      final base = 12 * j;
      for (var r = 0; r < 3; r++) {
        skinMatrices[base + 4 * r] = s[r];
        skinMatrices[base + 4 * r + 1] = s[4 + r];
        skinMatrices[base + 4 * r + 2] = s[8 + r];
        skinMatrices[base + 4 * r + 3] = s[12 + r];
      }
    }

    final points = Float32List(_skinCount * 3);
    final pos = _positions;
    final joints = _joints0;
    final weights = _weights0;
    final weld = _weld;
    for (var d = 0; d < _drawnCount; d++) {
      final px = pos[3 * d], py = pos[3 * d + 1], pz = pos[3 * d + 2];
      var x = 0.0, y = 0.0, z = 0.0;
      for (var c = 0; c < 4; c++) {
        final w = weights[4 * d + c];
        if (w == 0) continue;
        final m = 12 * joints[4 * d + c];
        x += w * (skinMatrices[m] * px + skinMatrices[m + 1] * py + skinMatrices[m + 2] * pz + skinMatrices[m + 3]);
        y += w * (skinMatrices[m + 4] * px + skinMatrices[m + 5] * py + skinMatrices[m + 6] * pz + skinMatrices[m + 7]);
        z += w * (skinMatrices[m + 8] * px + skinMatrices[m + 9] * py + skinMatrices[m + 10] * pz + skinMatrices[m + 11]);
      }
      final s = 3 * weld[d];
      points[s] = x;
      points[s + 1] = y;
      points[s + 2] = z;
    }
    return points;
  }

  /// Geodesic fade from a mistake's seed vertices along the skin of the current
  /// pose (`paint.ts` `paintSpot`). Returns null when the clip has no seeds for
  /// [region].
  Float32List? paintSpot(String region, double radius, List<double> now) {
    final frontier = <int>[];
    for (final side in const ['L', 'R']) {
      final key = '$region$side';
      if (_clip.has(key)) {
        final ids = _regionCache.putIfAbsent(key, () => _clip.uint16s(key));
        frontier.addAll(ids);
      }
    }
    if (frontier.isEmpty || radius <= 0) return null;

    final p = computeSkinPoints(now);
    final count = _skinCount;
    final distance = Float32List(count)
      ..fillRange(0, count, double.infinity);
    for (final i in frontier) {
      if (i >= 0 && i < count) distance[i] = 0;
    }
    final edges = _adjacency();

    var current = frontier;
    while (current.isNotEmpty) {
      final next = <int>[];
      for (final a in current) {
        final da = distance[a];
        final ax = p[3 * a], ay = p[3 * a + 1], az = p[3 * a + 2];
        for (final b in edges[a]) {
          final dx = ax - p[3 * b], dy = ay - p[3 * b + 1], dz = az - p[3 * b + 2];
          final d = da + math.sqrt(dx * dx + dy * dy + dz * dz);
          if (d < radius && d < distance[b]) {
            distance[b] = d;
            next.add(b);
          }
        }
      }
      current = next;
    }

    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      final d = distance[i];
      out[i] = d.isInfinite ? 0.0 : math.max(0.0, 1 - d / radius);
    }
    return out;
  }

  List<List<int>>? _edges;
  List<List<int>> _adjacency() {
    final existing = _edges;
    if (existing != null) return existing;
    final edges = List<List<int>>.generate(_skinCount, (_) => <int>[]);
    final tri = triangles;
    for (var i = 0; i < tri.length; i += 3) {
      final a = tri[i], b = tri[i + 1], c = tri[i + 2];
      edges[a].add(b);
      edges[b].add(c);
      edges[c].add(a);
    }
    return _edges = edges;
  }

  /// Maps seamless-skin [skinWeights] to per-drawn-vertex values for the GLB
  /// mesh (`paint.setX(i, weights[weld[i]])`).
  Float32List toDrawnAttribute(List<double> skinWeights) {
    final out = Float32List(_drawnCount);
    for (var i = 0; i < _drawnCount; i++) {
      out[i] = skinWeights[_weld[i]];
    }
    return out;
  }

  static vm.Matrix4 _columnMajorMatrix(Float32List raw, int offset) {
    final m = vm.Matrix4.identity();
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        m.setEntry(r, c, raw[offset + c * 4 + r].toDouble());
      }
    }
    return m;
  }
}
