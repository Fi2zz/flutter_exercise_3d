import 'package:flutter/cupertino.dart';
import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';

void main() {
  runApp(const DemoApp());
}

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const CupertinoApp(
      debugShowCheckedModeBanner: false,
      theme: CupertinoThemeData(
        brightness: Brightness.light,
        primaryColor: Color(0xFF007AFF),
      ),
      home: Exercise3DDemoPage(),
    );
  }
}
