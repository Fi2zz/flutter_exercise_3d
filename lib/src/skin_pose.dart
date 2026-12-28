import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' as vm;

import 'ttf_clip.dart';

/// Joint names of every upstream 19-joint rig, in rig order.
const List<String> defaultJointNames = [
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
];

class _Joint {
  _Joint(this.pivot);

  /// Turning point for blends; null for joints that blend as plain matrices.
  vm.Vector3? pivot;
}

class _Path {
  _Path(this.samples, this.keys, this.bar, this.parts, this.rigid);

  final Float32List samples;
  final int keys;
  final Float32List? bar;
  final Float32List? parts;
  final Float32List? rigid;
}

/// Pure-Dart port of upstream `web/src/player/skin.ts` pose sampling.
///
/// Computes 3x4 joint matrices (`now`) in world/armature space (row-major,
/// translation at `[3, 7, 11]`), plus moving bar position, moving part
/// endpoints and rigid machine part placements. Does no scene or GPU work.
class SkinPose {
  SkinPose(this.clip, {List<String>? jointNames})
      : jointNames = jointNames ?? defaultJointNames {
    final n = this.jointNames.length;
    final names = this.jointNames;
    _joints = [
      for (final name in names)
        _Joint(_makeJointPivot(name, clip.rig)),
    ];
    propJoints = [
      for (final name in clip.propJoints)
        () {
          final index = names.indexOf(name);
          if (index < 0) {
            throw FormatException('Unknown prop joint "$name"');
          }
          _joints[index].pivot ??= vm.Vector3.zero();
          return index;
        }(),
    ];

    now = Float64List(n * 12);
    _scratch = Float64List(12);
    ends = Float64List(
      clip.parts.where((p) => p.length == 4).length * 6,
    );
    places = Float64List(clip.rigid.length * 7);

    _depth = clip.floats('depth');
    frames = _depth.length;
    for (final e in clip.timings.entries) {
      _timings[e.key] = clip.floats(e.value);
    }

    final movingCount = clip.parts.where((p) => p.length == 4).length;
    final rigidCount = clip.rigid.length;
    final hasProp = clip.prop != null;
    final hasPropJoints = clip.propJoints.isNotEmpty;

    clip.paths.forEach((mode, key) {
      final samples = clip.floats(key);
      final perKey = 12 * n;
      if (samples.length % perKey != 0 ||
          samples.length ~/ perKey < 2) {
        throw FormatException('Damaged path "$key"');
      }
      final keys = samples.length ~/ perKey;
      Float32List? bar;
      Float32List? parts;
      Float32List? rigid;
      if (hasProp && !hasPropJoints) bar = clip.floats('${key}Bar');
      if (movingCount > 0) parts = clip.floats('${key}Parts');
      if (rigidCount > 0) rigid = clip.floats('${key}Rigid');
      if ((bar != null && bar.length != 3 * keys) ||
          (parts != null && parts.length != ends.length * keys) ||
          (rigid != null && rigid.length != places.length * keys)) {
        throw FormatException('Damaged equipment of "$key"');
      }
      _paths[mode] = _Path(samples, keys, bar, parts, rigid);
    });
    _good = _paths['good'] ??
        (throw const FormatException('The clip has no good form'));

    for (final mode in clip.offsets) {
      // From no offset, over the steps in between, to the whole offset.
      final end = clip.floats(mode);
      final middle = clip.has('${mode}Ramp')
          ? clip.floats('${mode}Ramp')
          : Float32List(0);
      if (end.length != n * 12 || middle.length % (n * 12) != 0) {
        throw FormatException('Damaged offset "$mode"');
      }
      final ramp = Float64List(end.length + middle.length + end.length);
      ramp.setRange(end.length, end.length + middle.length, middle);
      ramp.setRange(end.length + middle.length, ramp.length, end);
      _ramps[mode] = ramp;
    }
  }

  final TtfClip clip;
  final List<String> jointNames;

  late final List<_Joint> _joints;
  late final Float64List now;
  late final Float64List _scratch;
  late final Float64List ends;
  late final Float64List places;
  final vm.Vector3 bar = vm.Vector3.zero();

  late final List<int> propJoints;

  late final Float32List _depth;
  final Map<String, Float32List> _timings = {};
  final Map<String, _Path> _paths = {};
  late final _Path _good;
  final Map<String, Float64List> _ramps = {};

  late final int frames;

  /// Forms this clip can show besides `"good"`.
  List<String> get modes {
    final out = <String>[];
    for (final m in [
      ..._paths.keys,
      ...clip.offsets,
      ..._timings.keys,
    ]) {
      if (m != 'good' && !out.contains(m)) out.add(m);
    }
    return out;
  }

  /// A "tempo" mistake without its own timing is the good form at double speed.
  bool get rushes => _paths.containsKey('tempo') && !_timings.containsKey('tempo');

  double _depthAt(String mode, int frame, Map<String, double> weights) {
    final track = _timings[mode] ?? _depth;
    final value = track[frame.clamp(0, track.length - 1)];
    final amount = weights[clip.overheadSwitch ?? ''] ?? 0;
    if (amount <= 0 || amount >= 1) return value;
    final t = math.min(1.0, math.min(amount, 1 - amount) / 0.29);
    return value * (1 - t * t * (3 - 2 * t));
  }

  /// Samples joint and equipment transforms at integer [frame] (clamped to
  /// `[0, frames - 1]`) blended by [weights] (`mode -> weight`).
  void pose(int frame, [Map<String, double> weights = const {'good': 1}]) {
    final n = _joints.length;
    final stride = 12 * n;
    now.fillRange(0, stride, 0);
    ends.fillRange(0, ends.length, 0);
    places.fillRange(0, places.length, 0);
    bar.setValues(0, 0, 0);

    final f = frame.clamp(0, frames - 1);
    var total = 0.0;

    for (final entry in weights.entries) {
      final mode = entry.key;
      final weight = entry.value;
      if (!(weight > 0)) continue;
      final path = _paths[mode] ?? _good;
      final x = _depthAt(mode, f, weights) * (path.keys - 1);
      final key = math.min(x.floor(), path.keys - 2).clamp(0, path.keys - 2);
      final t = (x - key).clamp(0.0, 1.0);
      for (var i = 0; i < n; i++) {
        final a = stride * key + 12 * i;
        final b = a + stride;
        final k = 12 * i;
        final pivot = _joints[i].pivot;
        if (pivot != null && total == 0) {
          _blend(path.samples, a, path.samples, b, t, pivot, now, k);
        } else if (pivot != null) {
          _blend(path.samples, a, path.samples, b, t, pivot, _scratch, 0);
          _blend(now, k, _scratch, 0, weight / (total + weight), pivot, now, k);
        } else {
          for (var c = 0; c < 12; c++) {
            now[k + c] +=
                weight * (path.samples[a + c] + t * (path.samples[b + c] - path.samples[a + c]));
          }
        }
      }
      total += weight;

      final barTrack = path.bar;
      if (barTrack != null) {
        for (var c = 0; c < 3; c++) {
          final a0 = barTrack[3 * key + c];
          bar[c] = bar[c] +
              weight * (a0 + t * (barTrack[3 * key + 3 + c] - a0));
        }
      }
      final partsTrack = path.parts;
      if (partsTrack != null) {
        final start = ends.length * key;
        for (var c = 0; c < ends.length; c++) {
          final a0 = partsTrack[start + c];
          ends[c] += weight *
              (a0 + t * (partsTrack[start + ends.length + c] - a0));
        }
      }
      final rigidTrack = path.rigid;
      if (rigidTrack != null) {
        final start = places.length * key;
        for (var c = 0; c < places.length; c++) {
          final a0 = rigidTrack[start + c];
          places[c] += weight *
              (a0 + t * (rigidTrack[start + places.length + c] - a0));
        }
      }
      final ramp = _ramps[mode];
      if (ramp != null) {
        final size = 12 * n;
        final rampSteps = ramp.length ~/ size - 1;
        final progress = weight * rampSteps;
        final step = math.min(progress.floor(), rampSteps - 1).clamp(0, rampSteps - 1);
        final frac = progress - step;
        for (var c = 0; c < size; c++) {
          final a0 = ramp[step * size + c];
          now[c] += a0 + frac * (ramp[(step + 1) * size + c] - a0);
        }
      }
    }
  }

  /// Writes the current 3x4 matrix of [joint] as a 4x4 [Matrix4] into [out].
  void writeJointMatrix(int joint, vm.Matrix4 out) {
    final k = 12 * joint;
    out.setEntry(0, 0, now[k]);
    out.setEntry(0, 1, now[k + 1]);
    out.setEntry(0, 2, now[k + 2]);
    out.setEntry(0, 3, now[k + 3]);
    out.setEntry(1, 0, now[k + 4]);
    out.setEntry(1, 1, now[k + 5]);
    out.setEntry(1, 2, now[k + 6]);
    out.setEntry(1, 3, now[k + 7]);
    out.setEntry(2, 0, now[k + 8]);
    out.setEntry(2, 1, now[k + 9]);
    out.setEntry(2, 2, now[k + 10]);
    out.setEntry(2, 3, now[k + 11]);
    out.setEntry(3, 0, 0);
    out.setEntry(3, 1, 0);
    out.setEntry(3, 2, 0);
    out.setEntry(3, 3, 1);
  }

  /// Where a hand holds its dumbbell: world position and orientation.
  ({double px, double py, double pz, double qx, double qy, double qz, double qw})
      hold(int joint) {
    final k = 12 * joint;
    final q = _rotationAt(now, k);
    return (
      px: now[k + 3],
      py: now[k + 7],
      pz: now[k + 11],
      qx: q[0],
      qy: q[1],
      qz: q[2],
      qw: q[3],
    );
  }
}

List<double> _rotationAt(List<double> m, int k) {
  final m11 = m[k], m12 = m[k + 1], m13 = m[k + 2];
  final m21 = m[k + 4], m22 = m[k + 5], m23 = m[k + 6];
  final m31 = m[k + 8], m32 = m[k + 9], m33 = m[k + 10];
  double x, y, z, w;
  final trace = m11 + m22 + m33;
  if (trace > 0) {
    final s = 0.5 / math.sqrt(trace + 1.0);
    w = 0.25 / s;
    x = (m32 - m23) * s;
    y = (m13 - m31) * s;
    z = (m21 - m12) * s;
  } else if (m11 > m22 && m11 > m33) {
    final s = 0.5 / math.sqrt(1.0 + m11 - m22 - m33);
    w = (m32 - m23) * s;
    x = 0.25 / s;
    y = (m12 + m21) * s;
    z = (m13 + m31) * s;
  } else if (m22 > m33) {
    final s = 0.5 / math.sqrt(1.0 + m22 - m11 - m33);
    w = (m13 - m31) * s;
    x = (m12 + m21) * s;
    y = 0.25 / s;
    z = (m23 + m32) * s;
  } else {
    final s = 0.5 / math.sqrt(1.0 + m33 - m11 - m22);
    w = (m21 - m12) * s;
    x = (m13 + m31) * s;
    y = (m23 + m32) * s;
    z = 0.25 / s;
  }
  return _normalize4(x, y, z, w);
}

List<double> _normalize4(double x, double y, double z, double w) {
  final len = math.sqrt(x * x + y * y + z * z + w * w);
  if (len == 0) return [0, 0, 0, 1];
  return [x / len, y / len, z / len, w / len];
}

/// three.js `Quaternion.slerp`: rotates `[ax,ay,az,aw]` toward `[bx,by,bz,bw]`.
List<double> _slerp(
    double ax, double ay, double az, double aw, double bx, double by, double bz,
    double bw, double t) {
  if (t == 0) return [ax, ay, az, aw];
  if (t == 1) return [bx, by, bz, bw];
  var cosHalfTheta = aw * bw + ax * bx + ay * by + az * bz;
  double tx, ty, tz, tw;
  if (cosHalfTheta < 0) {
    tw = -bw;
    tx = -bx;
    ty = -by;
    tz = -bz;
    cosHalfTheta = -cosHalfTheta;
  } else {
    tw = bw;
    tx = bx;
    ty = by;
    tz = bz;
  }
  if (cosHalfTheta >= 1.0) return [ax, ay, az, aw];
  final sqrSinHalfTheta = 1.0 - cosHalfTheta * cosHalfTheta;
  if (sqrSinHalfTheta <= 2.220446049250313e-16) {
    final s = 1 - t;
    return _normalize4(
      s * ax + t * tx,
      s * ay + t * ty,
      s * az + t * tz,
      s * aw + t * tw,
    );
  }
  final sinHalfTheta = math.sqrt(sqrSinHalfTheta);
  final halfTheta = math.atan2(sinHalfTheta, cosHalfTheta);
  final ratioA = math.sin((1 - t) * halfTheta) / sinHalfTheta;
  final ratioB = math.sin(t * halfTheta) / sinHalfTheta;
  return [
    ax * ratioA + tx * ratioB,
    ay * ratioA + ty * ratioB,
    az * ratioA + tz * ratioB,
    aw * ratioA + tw * ratioB,
  ];
}

/// three.js `Vector3.applyQuaternion`.
(double, double, double) _applyQuat(List<double> q, double x, double y, double z) {
  final qx = q[0], qy = q[1], qz = q[2], qw = q[3];
  final ix = qw * x + qy * z - qz * y;
  final iy = qw * y + qz * x - qx * z;
  final iz = qw * z + qx * y - qy * x;
  final iw = -qx * x - qy * y - qz * z;
  return (
    ix * qw + iw * -qx + iy * -qz - iz * -qy,
    iy * qw + iw * -qy + iz * -qx - ix * -qz,
    iz * qw + iw * -qz + ix * -qy - iy * -qx,
  );
}

/// Blend two row-major 3x4 matrices around [pivot] (`skin.ts` `blend`).
///
/// Safe when [out] aliases [a] or [b]: all source values are read first.
void _blend(List<double> a, int i, List<double> b, int j, double t,
    vm.Vector3 pivot, List<double> out, int k) {
  if (t <= 0 || t >= 1) {
    final from = t <= 0 ? a : b;
    final at = t <= 0 ? i : j;
    for (var c = 0; c < 12; c++) {
      out[k + c] = from[at + c];
    }
    return;
  }
  final qa0 = _rotationAt(a, i);
  final qb0 = _rotationAt(b, j);
  final vax = a[i] * pivot.x + a[i + 1] * pivot.y + a[i + 2] * pivot.z + a[i + 3];
  final vay = a[i + 4] * pivot.x + a[i + 5] * pivot.y + a[i + 6] * pivot.z + a[i + 7];
  final vaz = a[i + 8] * pivot.x + a[i + 9] * pivot.y + a[i + 10] * pivot.z + a[i + 11];
  final vbx = b[j] * pivot.x + b[j + 1] * pivot.y + b[j + 2] * pivot.z + b[j + 3];
  final vby = b[j + 4] * pivot.x + b[j + 5] * pivot.y + b[j + 6] * pivot.z + b[j + 7];
  final vbz = b[j + 8] * pivot.x + b[j + 9] * pivot.y + b[j + 10] * pivot.z + b[j + 11];

  final qa = _slerp(qa0[0], qa0[1], qa0[2], qa0[3], qb0[0], qb0[1], qb0[2], qb0[3], t);
  final px = vax + (vbx - vax) * t;
  final py = vay + (vby - vay) * t;
  final pz = vaz + (vbz - vaz) * t;
  final (rx, ry, rz) = _applyQuat(qa, pivot.x, pivot.y, pivot.z);
  final ox = px - rx, oy = py - ry, oz = pz - rz;

  final x = qa[0], y = qa[1], z = qa[2], w = qa[3];
  final x2 = x + x, y2 = y + y, z2 = z + z;
  final xx = x * x2, xy = x * y2, xz = x * z2;
  final yy = y * y2, yz = y * z2, zz = z * z2;
  final wx = w * x2, wy = w * y2, wz = w * z2;

  out[k] = 1 - (yy + zz);
  out[k + 1] = xy - wz;
  out[k + 2] = xz + wy;
  out[k + 3] = ox;
  out[k + 4] = xy + wz;
  out[k + 5] = 1 - (xx + zz);
  out[k + 6] = yz - wx;
  out[k + 7] = oy;
  out[k + 8] = xz - wy;
  out[k + 9] = yz + wx;
  out[k + 10] = 1 - (xx + yy);
  out[k + 11] = oz;
}

vm.Vector3? _makeJointPivot(String name, String rig) {
  final female = rig.endsWith('-female');
  final height = female ? 1.71 : 1.82;
  final s = name.endsWith('L') ? -1.0 : 1.0;

  vm.Vector3 at(double x, double y, double z) =>
      vm.Vector3(s * x * height, y * height, z * height);

  vm.Vector3? pivot;
  if (name.startsWith('upper')) {
    pivot = female
        ? at(0.081, 0.795, -0.039)
        : at(0.106, 0.782, -0.029);
  }
  if (name.startsWith('fore')) {
    pivot = female
        ? at(0.132, 0.646, -0.035)
        : at(0.162, 0.641, -0.032);
  }
  if (name.startsWith('grip')) {
    // Hands are sculpted in their own axes, so they turn about their own origin.
    pivot = vm.Vector3.zero();
  }
  return pivot;
}
