import 'dart:convert';
import 'dart:typed_data';

/// Reader for the upstream TTF1 exercise clip format.
///
/// See upstream `docs/FORMAT.md`. Arrays live in the binary payload and are
/// addressed by `header.layout[key] = [offsetFromPayload, byteLength]`.
class TtfClip {
  TtfClip._(this.bytes, this.header, this.payloadStart, this.frames);

  factory TtfClip.parse(Uint8List bytes) {
    if (bytes.length < 16 ||
        bytes[0] != 0x54 ||
        bytes[1] != 0x54 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x31) {
      throw const FormatException('Not a TTF1 clip');
    }
    final view = ByteData.sublistView(bytes);
    final payloadStart = view.getUint32(4, Endian.little);
    if (payloadStart < 16 ||
        payloadStart % 16 != 0 ||
        payloadStart >= bytes.length) {
      throw const FormatException('Damaged TTF1 clip');
    }
    final headerBytes = Uint8List.sublistView(bytes, 8, payloadStart);
    final header =
        jsonDecode(utf8.decode(headerBytes).trim()) as Map<String, dynamic>;
    final clip = TtfClip._(bytes, header, payloadStart, 0);
    final frames = clip.floats('depth').length;
    return TtfClip._(bytes, header, payloadStart, frames);
  }

  final Uint8List bytes;
  final Map<String, dynamic> header;
  final int payloadStart;
  final int frames;

  String get rig => header['rig'] as String;
  int get fps => (header['fps'] as int?) ?? 30;

  Map<String, dynamic>? get camera => header['camera'] as Map<String, dynamic>?;

  Map<String, dynamic> get layout =>
      (header['layout'] as Map).cast<String, dynamic>();

  Map<String, String> get paths => (header['paths'] as Map? ?? const {})
      .map((k, v) => MapEntry(k.toString(), v.toString()));

  Map<String, String> get timings => (header['timings'] as Map? ?? const {})
      .map((k, v) => MapEntry(k.toString(), v.toString()));

  List<String> get offsets =>
      (header['offsets'] as List? ?? const []).map((e) => e.toString()).toList();

  String? get overheadSwitch => header['overheadSwitch'] as String?;
  String? get prop => header['prop'] as String?;
  String? get stationary => header['stationary'] as String?;
  double? get water => (header['water'] as num?)?.toDouble();

  List<String> get propJoints => (header['propJoints'] as List? ?? const [])
      .map((e) => e.toString())
      .toList();

  List<String> get rigid => (header['rigid'] as List? ?? const [])
      .map((e) => e.toString())
      .toList();

  /// Machine pieces: `[name, x, y, z, qx, qy, qz, qw]`.
  List<List<Object>> get pieces => [
        for (final p in (header['pieces'] as List? ?? const []))
          List<Object>.from(p as List),
      ];

  /// Primitive parts: 4 numbers (moving) or 10 numbers (fixed endpoints).
  List<List<double>> get parts => [
        for (final p in (header['parts'] as List? ?? const []))
          [for (final v in p as List) (v as num).toDouble()],
      ];

  List<int> get counts =>
      [for (final v in (header['counts'] as List? ?? const [])) (v as num).toInt()];

  List<int> get colors =>
      [for (final v in (header['colors'] as List? ?? const [])) (v as num).toInt()];

  Map<String, Map<String, dynamic>> get guides {
    final raw = header['guides'] as Map?;
    if (raw == null) return const {};
    return {
      for (final e in raw.entries)
        e.key.toString(): (e.value as Map).cast<String, dynamic>(),
    };
  }

  bool has(String key) => layout.containsKey(key);

  ByteData _spanView(String key, int elementBytes) {
    final span = layout[key] as List?;
    if (span == null || span.length != 2) {
      throw FormatException('Missing section "$key"');
    }
    final offset = payloadStart + (span[0] as int);
    final size = span[1] as int;
    if (offset < 0 ||
        size < 0 ||
        offset + size > bytes.length ||
        size % elementBytes != 0) {
      throw FormatException('Damaged section "$key"');
    }
    return ByteData.sublistView(bytes, offset, offset + size);
  }

  Float32List floats(String key) {
    final data = _spanView(key, 4);
    final count = data.lengthInBytes ~/ 4;
    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      out[i] = data.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  Uint16List uint16s(String key) {
    final data = _spanView(key, 2);
    final count = data.lengthInBytes ~/ 2;
    final out = Uint16List(count);
    for (var i = 0; i < count; i++) {
      out[i] = data.getUint16(i * 2, Endian.little);
    }
    return out;
  }

  Uint8List uint8s(String key) {
    final data = _spanView(key, 1);
    return Uint8List.fromList(data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    ));
  }

  Float32List goodPath() => floats(paths['good'] ?? 'good');

  List<String> get pathNames => paths.keys.toList();

  /// Samples the "good" path at integer [frame] into 12 floats per joint.
  ///
  /// Kept for simple callers; [SkinPose] adds pivot slerp blending, mistake
  /// weights, offsets and timings.
  void sampleGood(int frame, int jointCount, Float32List out) {
    if (out.length < 12 * jointCount) {
      throw ArgumentError.value(out.length, 'out', 'Too small for jointCount');
    }
    final depth = floats('depth');
    final path = goodPath();
    final clamped = frame.clamp(0, frames - 1);
    final keys = path.length ~/ (12 * jointCount);
    if (keys < 2) throw const FormatException('Damaged clip path');
    final x = depth[clamped].clamp(0.0, 1.0) * (keys - 1);
    final key = x.floor().clamp(0, keys - 2);
    final t = x - key;
    final stride = 12 * jointCount;
    final a = key * stride;
    final b = a + stride;
    for (var i = 0; i < stride; i++) {
      out[i] = path[a + i] + (path[b + i] - path[a + i]) * t;
    }
  }
}
