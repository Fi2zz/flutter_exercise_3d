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

/// Demo shell; `--dart-define=DEMO_SHOWCASE=true` cycles through exercises,
/// muscle highlight and mistake spot modes for screenshot regression.
class DemoApp extends StatefulWidget {
  const DemoApp({super.key});

  @override
  State<DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends State<DemoApp> {
  static const bool _showcase = bool.fromEnvironment('DEMO_SHOWCASE');

  static const List<(String, String?, String, bool)> _showcaseSteps = [
    ('bodyweight-squat', null, 'male', true),
    ('bodyweight-squat', 'knees', 'male', true),
    ('bodyweight-squat', 'knees', 'male', false), // green correct comparison
    ('barbell-squat', null, 'male', true),
    ('barbell-squat', 'lean', 'male', true),
    ('dumbbell-bench-press', null, 'male', true),
    ('lat-pulldown', null, 'male', true),
    ('push-up', null, 'female', true),
    ('pull-ups', null, 'female', true),
    ('barbell-overhead-press', 'arch', 'female', true),
  ];

  int _showcaseIndex = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (_showcase) {
      _timer = Timer.periodic(const Duration(milliseconds: 2800), (_) {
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
    final step = _showcaseSteps[_showcaseIndex % _showcaseSteps.length];
    return CupertinoApp(
      debugShowCheckedModeBanner: false,
      theme: const CupertinoThemeData(
        brightness: Brightness.light,
        primaryColor: Color(0xFF007AFF),
      ),
      home: Exercise3DDemoPage(
        initialExerciseId: step.$1,
        initialSex: step.$3,
        initialMistakeId: step.$2,
        initialMistakeWrong: step.$4,
      ),
    );
  }
}
