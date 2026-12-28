import 'dart:convert';
import 'dart:typed_data';

/// Skinning-relevant buffers read directly from a GLB binary (no GPU calls).
class GlbMeshData {
  GlbMeshData({
    required this.positions,
    required this.joints,
    required this.weights,
    required this.indices,
    required this.inverseBindColumnMajor,
    required this.jointCount,
  });

  factory GlbMeshData.parse(Uint8List glb) {
    final view = ByteData.sublistView(glb);
    if (glb.length < 20 || view.getUint32(0, Endian.little) != 0x46546C67) {
      throw const FormatException('Not a GLB file');
    }
    final jsonLen = view.getUint32(12, Endian.little);
    final jsonStart = 20;
    final jsonEnd = jsonStart + jsonLen;
    if (jsonEnd + 8 > glb.length) {
      throw const FormatException('Damaged GLB JSON chunk');
    }
    final root = jsonDecode(
      utf8.decode(Uint8List.sublistView(glb, jsonStart, jsonEnd)).trim(),
    ) as Map<String, dynamic>;

    final binHeader = jsonEnd;
    final binLen = view.getUint32(binHeader, Endian.little);
    final binStart = binHeader + 8;
    if (binStart + binLen > glb.length) {
      throw const FormatException('Damaged GLB BIN chunk');
    }

    final accessors = root['accessors'] as List;
    final bufferViews = root['bufferViews'] as List;

    _AccessorInfo info(int accessorIndex) {
      final acc = (accessors[accessorIndex] as Map).cast<String, dynamic>();
      final bvIndex = acc['bufferView'] as int?;
      if (bvIndex == null) {
        throw FormatException('Accessor $accessorIndex has no bufferView');
      }
      final bv = (bufferViews[bvIndex] as Map).cast<String, dynamic>();
      final componentType = (acc['componentType'] as num).toInt();
      final componentBytes = switch (componentType) {
        5121 || 5120 => 1,
        5123 || 5122 => 2,
        5126 || 5125 || 5124 => 4,
        _ => throw FormatException('Unsupported GLB componentType $componentType'),
      };
      final numComponents = switch (acc['type'] as String) {
        'SCALAR' => 1,
        'VEC2' => 2,
        'VEC3' => 3,
        'VEC4' => 4,
        'MAT4' => 16,
        final t => throw FormatException('Unsupported accessor type $t'),
      };
      final stride = (bv['byteStride'] as num?)?.toInt() ??
          componentBytes * numComponents;
      final byteOffset = ((bv['byteOffset'] as num?)?.toInt() ?? 0) +
          ((acc['byteOffset'] as num?)?.toInt() ?? 0);
      return _AccessorInfo(
        componentType: componentType,
        componentBytes: componentBytes,
        numComponents: numComponents,
        stride: stride,
        count: (acc['count'] as num).toInt(),
        start: binStart + byteOffset,
      );
    }

    ByteData slice(int start, int byteLength) {
      if (start < binStart ||
          byteLength < 0 ||
          start + byteLength > binStart + binLen) {
        throw const FormatException('GLB accessor out of BIN bounds');
      }
      return ByteData.sublistView(glb, start, start + byteLength);
    }

    Float32List readFloats(int accessorIndex, int expectedComponents) {
      final a = info(accessorIndex);
      if (a.componentType != 5126 || a.numComponents != expectedComponents) {
        throw const FormatException('Expected float accessor with wrong arity');
      }
      final out = Float32List(a.count * expectedComponents);
      final data = slice(a.start, (a.count - 1) * a.stride + a.componentBytes * expectedComponents);
      for (var i = 0; i < a.count; i++) {
        for (var c = 0; c < expectedComponents; c++) {
          out[i * expectedComponents + c] =
              data.getFloat32(i * a.stride + c * 4, Endian.little);
        }
      }
      return out;
    }

    final primitives = (root['meshes'] as List)[0]['primitives'] as List;
    final prim = (primitives[0] as Map).cast<String, dynamic>();
    final attrs = (prim['attributes'] as Map).cast<String, dynamic>();
    final positions = readFloats(attrs['POSITION'] as int, 3);
    final weights = readFloats(attrs['WEIGHTS_0'] as int, 4);

    final jointsInfo = info(attrs['JOINTS_0'] as int);
    final joints = Uint16List(jointsInfo.count * 4);
    final jointData = slice(
      jointsInfo.start,
      (jointsInfo.count - 1) * jointsInfo.stride + jointsInfo.componentBytes * 4,
    );
    for (var i = 0; i < jointsInfo.count; i++) {
      for (var c = 0; c < 4; c++) {
        final at = i * jointsInfo.stride + c * jointsInfo.componentBytes;
        joints[i * 4 + c] = jointsInfo.componentType == 5121
            ? jointData.getUint8(at)
            : jointData.getUint16(at, Endian.little);
      }
    }

    final indexInfo = info(prim['indices'] as int);
    final indices = Uint32List(indexInfo.count);
    final indexData = slice(
      indexInfo.start,
      (indexInfo.count - 1) * indexInfo.stride + indexInfo.componentBytes,
    );
    for (var i = 0; i < indexInfo.count; i++) {
      final at = i * indexInfo.stride;
      indices[i] = indexInfo.componentType == 5123
          ? indexData.getUint16(at, Endian.little)
          : indexData.getUint32(at, Endian.little);
    }

    final skins = root['skins'] as List?;
    if (skins == null || skins.isEmpty) {
      throw const FormatException('GLB has no skin');
    }
    final ibmAcc = (skins[0] as Map)['inverseBindMatrices'] as int?;
    final Float32List ibm;
    final int jointCount;
    if (ibmAcc != null) {
      ibm = readFloats(ibmAcc, 16);
      jointCount = ibm.length ~/ 16;
    } else {
      ibm = Float32List(0);
      jointCount = 0;
    }

    return GlbMeshData(
      positions: positions,
      joints: joints,
      weights: weights,
      indices: indices,
      inverseBindColumnMajor: ibm,
      jointCount: jointCount,
    );
  }

  final Float32List positions;
  final Uint16List joints;
  final Float32List weights;

  /// Flat triangle list indices (drawn vertex indices).
  final Uint32List indices;

  /// Column-major 4x4 inverse bind matrices, 16 floats per joint.
  final Float32List inverseBindColumnMajor;
  final int jointCount;

  int get vertexCount => positions.length ~/ 3;
}

class _AccessorInfo {
  _AccessorInfo({
    required this.componentType,
    required this.componentBytes,
    required this.numComponents,
    required this.stride,
    required this.count,
    required this.start,
  });

  final int componentType;
  final int componentBytes;
  final int numComponents;
  final int stride;
  final int count;
  final int start;
}
