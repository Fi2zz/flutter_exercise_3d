import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

class MuscleShare {
  const MuscleShare(this.name, this.share);

  factory MuscleShare.fromJson(Map<String, dynamic> json) => MuscleShare(
        json['name'] as String,
        (json['share'] as num).toDouble(),
      );

  final String name;
  final double share;
}

class MistakeInfo {
  const MistakeInfo({
    required this.id,
    required this.region,
    required this.label,
    this.labelZh,
  });

  factory MistakeInfo.fromJson(Map<String, dynamic> json) => MistakeInfo(
        id: json['id'] as String,
        region: json['region'] as String,
        label: json['label'] as String,
        labelZh: json['labelZh'] as String?,
      );

  final String id;
  final String region;
  final String label;
  final String? labelZh;

  String get displayLabel => labelZh ?? label;
}

/// Chinese display names for upstream muscle group names (English kept in tooltip/original field).
String muscleNameZh(String name) => _muscleZh[name] ?? name;

const Map<String, String> _muscleZh = {
  'Quads': '股四头肌',
  'Glutes': '臀肌',
  'Adductors': '内收肌',
  'Hamstrings': '腘绳肌',
  'Lower Back': '下背部',
  'Chest': '胸部',
  'Triceps': '肱三头肌',
  'Front Delts': '前三角',
  'Side Delts': '中三角',
  'Rear Delts': '后三角',
  'Core': '核心',
  'Lats': '背阔肌',
  'Upper Back': '上背部',
  'Biceps': '肱二头肌',
  'Forearms': '前臂',
  'Traps': '斜方肌',
  'Calves': '小腿',
  'Abductors': '外展肌',
  'Hip Flexors': '髋屈肌',
  'Tibialis': '胫骨前肌',
  'Obliques': '腹斜肌',
  'Neck': '颈部',
};

class ExerciseInfo {
  const ExerciseInfo({
    required this.id,
    required this.name,
    this.nameZh,
    required this.muscles,
    required this.mistakes,
    required this.frames,
    required this.fps,
    required this.set,
  });

  factory ExerciseInfo.fromJson(Map<String, dynamic> json) => ExerciseInfo(
        id: json['id'] as String,
        name: json['name'] as String,
        nameZh: json['nameZh'] as String?,
        muscles: [
          for (final m in (json['muscles'] as List? ?? const []))
            MuscleShare.fromJson((m as Map).cast<String, dynamic>()),
        ],
        mistakes: [
          for (final m in (json['mistakes'] as List? ?? const []))
            MistakeInfo.fromJson((m as Map).cast<String, dynamic>()),
        ],
        frames: (json['frames'] as num).toInt(),
        fps: (json['fps'] as num).toInt(),
        set: (json['set'] as String?) ?? '',
      );

  final String id;
  final String name;
  final String? nameZh;

  String get displayName => nameZh ?? name;

  final List<MuscleShare> muscles;
  final List<MistakeInfo> mistakes;
  final int frames;
  final int fps;
  final String set;
}

/// One movement phase (`hold` or `move`) over `[start, end)` rendered frames.
class PhaseStep {
  const PhaseStep({
    required this.start,
    required this.end,
    required this.kind,
    required this.fromKey,
    required this.toKey,
    this.key,
  });

  factory PhaseStep.fromJson(Map<String, dynamic> json) => PhaseStep(
        start: (json['start'] as num).toInt(),
        end: (json['end'] as num).toInt(),
        kind: json['kind'] as String,
        fromKey: (json['fromKey'] as num).toInt(),
        toKey: (json['toKey'] as num).toInt(),
        key: (json['key'] as num?)?.toInt(),
      );

  final int start;
  final int end;
  final String kind;
  final int fromKey;
  final int toKey;
  final int? key;

  bool get isHold => kind == 'hold';

  int get durationFrames => end - start;

  bool containsFrame(double frame) => frame >= start && frame < end;
}

class ExerciseSteps {
  const ExerciseSteps({
    required this.frames,
    required this.fps,
    required this.phases,
  });

  factory ExerciseSteps.fromJson(Map<String, dynamic> json) => ExerciseSteps(
        frames: (json['frames'] as num).toInt(),
        fps: (json['fps'] as num).toInt(),
        phases: [
          for (final p in (json['phases'] as List? ?? const []))
            PhaseStep.fromJson((p as Map).cast<String, dynamic>()),
        ],
      );

  final int frames;
  final int fps;
  final List<PhaseStep> phases;

  PhaseStep? phaseAt(double frame) {
    for (final p in phases) {
      if (p.containsFrame(frame)) return p;
    }
    return phases.isEmpty ? null : phases.last;
  }

  int phaseIndexAt(double frame) {
    final idx = phases.indexWhere((p) => p.containsFrame(frame));
    return idx < 0 ? (phases.isEmpty ? -1 : phases.length - 1) : idx;
  }
}

/// Bundled subset of upstream `catalog.json` plus exported phase steps.
class ExerciseCatalog {
  ExerciseCatalog({required this.exercises, required this.steps});

  factory ExerciseCatalog.fromJsonStrings(String catalogJson, String stepsJson) {
    final list = jsonDecode(catalogJson) as List;
    final stepsRaw = jsonDecode(stepsJson) as Map<String, dynamic>;
    return ExerciseCatalog(
      exercises: [
        for (final item in list)
          ExerciseInfo.fromJson((item as Map).cast<String, dynamic>()),
      ],
      steps: {
        for (final e in stepsRaw.entries)
          e.key: ExerciseSteps.fromJson((e.value as Map).cast<String, dynamic>()),
      },
    );
  }

  static Future<ExerciseCatalog> load({
    AssetBundle? bundle,
    String package = 'flutter_exercise_3d',
  }) async {
    final b = bundle ?? rootBundle;
    Future<String> read(String rel) async {
      final data = await b.load('packages/$package/$rel');
      return utf8.decode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    }

    final results = await Future.wait([
      read('assets/catalog.json'),
      read('assets/steps.json'),
    ]);
    return ExerciseCatalog.fromJsonStrings(results[0], results[1]);
  }

  final List<ExerciseInfo> exercises;
  final Map<String, ExerciseSteps> steps;

  ExerciseInfo? byId(String id) {
    for (final e in exercises) {
      if (e.id == id) return e;
    }
    return null;
  }

  ExerciseSteps? stepsFor(String id) => steps[id];
}
