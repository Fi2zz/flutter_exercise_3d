import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// Sidecar metadata emitted next to each converted rig GLB by
/// `tool/convert_rig.py`.
class RigMeta {
  RigMeta({
    required this.rig,
    required this.joints,
    required this.drawnCount,
    required this.skinCount,
    required this.weld,
  });

  factory RigMeta.fromJson(Map<String, dynamic> json) {
    final weldBytes = base64Decode(json['weld'] as String);
    final view = ByteData.sublistView(weldBytes);
    final weld = Uint16List(weldBytes.length ~/ 2);
    for (var i = 0; i < weld.length; i++) {
      weld[i] = view.getUint16(i * 2, Endian.little);
    }
    return RigMeta(
      rig: json['rig'] as String,
      joints: [for (final j in json['joints'] as List) j.toString()],
      drawnCount: (json['drawnCount'] as num).toInt(),
      skinCount: (json['skinCount'] as num).toInt(),
      weld: weld,
    );
  }

  static Future<RigMeta> load(
    String rig, {
    AssetBundle? bundle,
    String package = 'flutter_exercise_3d',
  }) async {
    final b = bundle ?? rootBundle;
    final data = await b.load(
      'packages/$package/assets/rigs/$rig.meta.json',
    );
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    return RigMeta.fromJson(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
  }

  final String rig;
  final List<String> joints;
  final int drawnCount;
  final int skinCount;

  /// For every drawn vertex, the seamless-skin vertex below it.
  final Uint16List weld;
}
