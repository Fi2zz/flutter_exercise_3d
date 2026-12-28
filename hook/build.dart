import 'package:flutter_scene/build_hooks.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Only compile our .fmat custom skin material; rigs load via Node.fromGlbBytes
    // and must not also be duplicated into .fsceneb files.
    await buildMaterials(
      buildInput: input,
      buildOutput: output,
      bundleName: 'exercise3d',
    );
  });
}
