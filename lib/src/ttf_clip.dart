import 'dart:convert';
import 'dart:typed_data';

/// Minimal reader for the upstream TTF1 exercise clip format.
///
/// Only reads what the demo needs: header, frame depth, path matrices and
/// camera framing. Equipment, mistakes and muscle groups come later.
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
    if (payloadStart < 16 || payloadStart >= bytes.length) {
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

  Float32List floats(String key) {
    final span = layout[key] as List?;
    if (span == null || span.length != 2) {
      throw FormatException('Missing section "$key"');
    }
    final offset = payloadStart + (span[0] as int);
    final size = span[1] as int;
    if (offset < 0 || offset + size > bytes.length || size % 4 != 0) {
      throw FormatException('Damaged section "$key"');
    }
    final data = ByteData.sublistView(bytes, offset, offset + size);
    final out = Float32List(size ~/ 4);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  Float32List goodPath() => floats((header['paths'] as Map)['good'] as String);

  List<String> get pathNames =>
      (header['paths'] as Map).keys.map((key) => key.toString()).toList();

  /// Samples the "good" path at [frame] and writes 12 floats per joint.
  void sampleGood(int frame, int jointCount, Float32List out) {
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
