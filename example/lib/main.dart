import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_exercise_3d/flutter_exercise_3d.dart';

const String _pkgPrefix = 'packages/flutter_exercise_3d/assets/licenses';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final upstream = await rootBundle.loadString('$_pkgPrefix/talktofit-LICENSE.txt');
    yield LicenseEntryWithLineBreaks(['talktofit-3d-exercises'], upstream);
    final gym = await rootBundle.loadString('$_pkgPrefix/gym3d-LICENSE.txt');
    yield LicenseEntryWithLineBreaks(['gym3d'], gym);
  });

  runApp(const DemoApp());
}

class DemoApp extends StatefulWidget {
  const DemoApp({super.key});

  @override
  State<DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends State<DemoApp> {
  static const bool _showcase = bool.fromEnvironment('DEMO_SHOWCASE');
  static const List<String> _showcaseIds = [
    'bodyweight-squat',
    'barbell-squat',
    'push-up',
    'dumbbell-bench-press',
    'barbell-bench-press',
    'pull-ups',
    'lat-pulldown',
    'barbell-overhead-press',
  ];

  int _showcaseIndex = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (_showcase) {
      _timer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
        if (!mounted) return;
        setState(() => _showcaseIndex++);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final exerciseId = _showcaseIds[_showcaseIndex % _showcaseIds.length];
    final sex = (_showcaseIndex ~/ _showcaseIds.length) % 2 == 0
        ? 'male'
        : 'female';
    return CupertinoApp(
      debugShowCheckedModeBanner: false,
      theme: const CupertinoThemeData(
        brightness: Brightness.light,
        primaryColor: Color(0xFF007AFF),
      ),
      home: Exercise3DDemoPage(
        initialExerciseId: exerciseId,
        initialSex: sex,
      ),
    );
  }
}
