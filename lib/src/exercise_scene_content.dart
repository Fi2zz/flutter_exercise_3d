import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'equipment_library.dart';
import 'skin_pose.dart';
import 'ttf_clip.dart';

/// Scene graph for one loaded exercise: rig joints, moving bar/props,
/// stationary equipment, placed machine pieces, moving rigid parts and
/// stretched primitive parts.
///
/// All transforms come from [SkinPose]; call [update] after each `pose.pose`.
class ExerciseSceneContent {
  ExerciseSceneContent._({
    required this.root,
    required this.bodyRoot,
    required this.bodyMeshNode,
    required this.glbBytes,
    required this.pose,
    required this.joints,
    required this.barProps,
    required this.jointProps,
    required this.rigidNodes,
    required this.movingParts,
  });

  final Node root;
  final Node bodyRoot;

  /// Node carrying the skinned body mesh (used for custom materials/attributes).
  final Node bodyMeshNode;

  /// Original rig GLB bytes (used for CPU skin topology/positions).
  final Uint8List glbBytes;

  final SkinPose pose;
  final List<Node> joints;
  final List<Node> barProps;
  final List<({int joint, Node node})> jointProps;
  final List<Node> rigidNodes;
  final List<({Node node, double width, double depth})> movingParts;

  static const String _package = 'flutter_exercise_3d';

  static Future<ExerciseSceneContent> load({
    required Scene scene,
    required TtfClip clip,
    required SkinPose pose,
    AssetBundle? bundle,
    EquipmentLibrary? equipmentLibrary,
    String package = _package,
  }) async {
    final b = bundle ?? rootBundle;
    final eqLib = equipmentLibrary ?? EquipmentLibrary(bundle: b, package: package);

    final glbFuture = _loadRigGlb(clip.rig, b, package);

    // Collect equipment names up front and load them concurrently.
    final eqNames = <String>{
      if (clip.prop != null) clip.prop!,
      if (clip.stationary != null) clip.stationary!,
      for (final p in clip.pieces) p[0].toString(),
      ...clip.rigid,
    };
    final eqFutures = Future.wait([
      for (final name in eqNames) eqLib.load(name).then((data) => MapEntry(name, data)),
    ]);

    final glbBytes = await glbFuture;
    final bodyRoot = await Node.fromGlbBytes(glbBytes);
    final eqList = await eqFutures;
    final eqMap = {for (final e in eqList) e.key: e.value};

    final group = Node(name: 'ExerciseRoot')..add(bodyRoot);
    final meshNode = _findMeshNode(bodyRoot);
    if (meshNode == null) {
      throw StateError('Rig GLB for ${clip.rig} has no mesh node');
    }

    final joints = <Node>[];
    for (final name in pose.jointNames) {
      final node = bodyRoot.getChildByName(name);
      if (node == null) {
        throw StateError('Missing joint "$name" in rig ${clip.rig}');
      }
      joints.add(node);
    }

    if (clip.stationary != null) {
      group.add(eqMap[clip.stationary]!.createNode(name: 'stationary'));
    }

    for (final piece in clip.pieces) {
      final name = piece[0].toString();
      final data = eqMap[name];
      if (data == null) throw StateError('Missing piece equipment $name');
      final node = data.createNode(name: 'piece-$name');
      node.localTransform = _trs(
        (piece[4] as num).toDouble(),
        (piece[5] as num).toDouble(),
        (piece[6] as num).toDouble(),
        (piece[7] as num).toDouble(),
        (piece[1] as num).toDouble(),
        (piece[2] as num).toDouble(),
        (piece[3] as num).toDouble(),
      );
      group.add(node);
    }

    final barProps = <Node>[];
    final jointProps = <({int joint, Node node})>[];
    if (clip.prop != null) {
      final data = eqMap[clip.prop]!;
      if (pose.propJoints.isNotEmpty) {
        for (final j in pose.propJoints) {
          final node = data.createNode(name: 'prop-j$j');
          group.add(node);
          jointProps.add((joint: j, node: node));
        }
      } else {
        final node = data.createNode(name: 'bar');
        group.add(node);
        barProps.add(node);
      }
    }

    final rigidNodes = <Node>[];
    for (final name in clip.rigid) {
      final data = eqMap[name];
      if (data == null) throw StateError('Missing rigid equipment $name');
      final node = data.createNode(name: 'rigid-$name');
      group.add(node);
      rigidNodes.add(node);
    }

    final movingParts = <({Node node, double width, double depth})>[];
    final primGeometries = <int, MeshGeometry>{};
    final primMaterials = <int, PhysicallyBasedMaterial>{};
    for (final part in clip.parts) {
      final shape = part[0].round();
      final width = part[1];
      final depth = part[2];
      final color = part[3].round();
      final geometry = primGeometries.putIfAbsent(shape, () => _primitiveGeometry(shape));
      final material = primMaterials.putIfAbsent(color, () => _primitiveMaterial(color));
      final node = Node(name: 'part', mesh: Mesh(geometry, material));
      group.add(node);
      if (part.length == 4) {
        movingParts.add((node: node, width: width, depth: depth));
      } else if (part.length >= 10) {
        _stretch(node, part, 4, width, depth);
      }
    }

    scene.add(group);

    final content = ExerciseSceneContent._(
      root: group,
      bodyRoot: bodyRoot,
      bodyMeshNode: meshNode,
      glbBytes: glbBytes,
      pose: pose,
      joints: joints,
      barProps: barProps,
      jointProps: jointProps,
      rigidNodes: rigidNodes,
      movingParts: movingParts,
    );
    content.updateJointsAndEquipment();
    return content;
  }

  static Future<Uint8List> _loadRigGlb(
    String rig,
    AssetBundle bundle,
    String package,
  ) async {
    final data = await bundle.load('packages/$package/assets/rigs/$rig.glb');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  final vm.Matrix4 _scratch = vm.Matrix4.identity();

  /// Writes joint matrices and equipment placements from `pose` into nodes.
  void updateJointsAndEquipment() {
    for (var i = 0; i < joints.length; i++) {
      pose.writeJointMatrix(i, _scratch);
      // Assign a fresh matrix: flutter_scene forbids in-place mutation.
      joints[i].localTransform = _scratch.clone();
    }

    for (final node in barProps) {
      _scratch
        ..setIdentity()
        ..setTranslationRaw(pose.bar.x, pose.bar.y, pose.bar.z);
      node.localTransform = _scratch.clone();
    }

    for (final entry in jointProps) {
      final h = pose.hold(entry.joint);
      entry.node.localTransform =
          _trs(h.qx, h.qy, h.qz, h.qw, h.px, h.py, h.pz);
    }

    for (var i = 0; i < rigidNodes.length; i++) {
      final k = 7 * i;
      final p = pose.places;
      rigidNodes[i].localTransform = _trs(
        p[k + 3],
        p[k + 4],
        p[k + 5],
        p[k + 6],
        p[k],
        p[k + 1],
        p[k + 2],
      );
    }

    for (var i = 0; i < movingParts.length; i++) {
      final mp = movingParts[i];
      _stretch(mp.node, pose.ends, 6 * i, mp.width, mp.depth);
    }
  }

  void dispose(Scene scene) {
    scene.remove(root);
  }

  static Node? _findMeshNode(Node node) {
    if (node.mesh != null) return node;
    for (final child in node.children) {
      final found = _findMeshNode(child);
      if (found != null) return found;
    }
    return null;
  }

  static MeshGeometry _primitiveGeometry(int shape) {
    switch (shape) {
      case 0:
        return CylinderGeometry(
          bottomRadius: 0.5,
          topRadius: 0.5,
          height: 1,
          radialSegments: 24,
        );
      case 1:
        return CuboidGeometry(vm.Vector3(1, 1, 1));
      default:
        return SphereGeometry(radius: 0.5, segments: 24, rings: 16);
    }
  }

  static PhysicallyBasedMaterial _primitiveMaterial(int color) {
    final r = linearFromSrgb(((color >> 16) & 0xFF) / 255.0);
    final g = linearFromSrgb(((color >> 8) & 0xFF) / 255.0);
    final b = linearFromSrgb((color & 0xFF) / 255.0);
    final steel = color == 0xd4dcde || color == 0xbac1c2;
    return PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(r, g, b, 1)
      ..metallicFactor = 0.0
      ..roughnessFactor = steel ? 0.35 : 0.72;
  }

  static final vm.Matrix4 _stretchScratch = vm.Matrix4.identity();

  /// Matches upstream `index.ts` `stretch`: unit primitive along Y scaled by
  /// `(width, length, depth)`, centered between `ends[at..at+6]`.
  static void _stretch(Node node, List<double> ends, int at, double width, double depth) {
    final tx = ends[at], ty = ends[at + 1], tz = ends[at + 2];
    final hx = ends[at + 3], hy = ends[at + 4], hz = ends[at + 5];
    final dx = hx - tx, dy = hy - ty, dz = hz - tz;
    final length = math.sqrt(dx * dx + dy * dy + dz * dz);
    final visible = length > 0.0001;
    node.visible = visible;
    if (!visible) return;

    final ux = dx / length, uy = dy / length, uz = dz / length;
    // Quaternion taking +Y to (ux, uy, uz), matching three.js setFromUnitVectors.
    double qx, qy, qz, qw = uy + 1;
    if (qw < 2.220446049250313e-16) {
      qw = 0;
      qx = 0;
      qy = 0;
      qz = 1;
    } else {
      qx = uz;
      qy = 0;
      qz = -ux;
    }
    final ql = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    _stretchScratch.setFromTranslationRotationScale(
      vm.Vector3((tx + hx) * 0.5, (ty + hy) * 0.5, (tz + hz) * 0.5),
      vm.Quaternion(qx / ql, qy / ql, qz / ql, qw / ql),
      vm.Vector3(width, length, depth),
    );
    node.localTransform = _stretchScratch.clone();
  }

  static vm.Matrix4 _trs(
    double qx,
    double qy,
    double qz,
    double qw,
    double px,
    double py,
    double pz,
  ) {
    final l = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    final s = l > 0 ? l : 1.0;
    final q = vm.Quaternion(qx / s, qy / s, qz / s, qw / s);
    return vm.Matrix4.compose(
      vm.Vector3(px, py, pz),
      q,
      vm.Vector3(1, 1, 1),
    );
  }
}
