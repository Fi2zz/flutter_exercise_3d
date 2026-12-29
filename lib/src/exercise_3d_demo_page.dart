import 'package:flutter/cupertino.dart';

import 'exercise_catalog.dart';
import 'exercise_3d_player.dart';

/// Demo page: exercise & sex picker, 3D viewport, movement phase timeline and
/// playback / step-loop controls.
class Exercise3DDemoPage extends StatefulWidget {
  const Exercise3DDemoPage({
    super.key,
    this.initialExerciseId = 'bodyweight-squat',
    this.initialSex = 'male',
    this.initialMistakeId,
    this.initialMistakeWrong = true,
  });

  final String initialExerciseId;
  final String initialSex;
  final String? initialMistakeId;
  final bool initialMistakeWrong;

  @override
  State<Exercise3DDemoPage> createState() => _Exercise3DDemoPageState();
}

class _Exercise3DDemoPageState extends State<Exercise3DDemoPage> {
  final Exercise3DController _controller = Exercise3DController();
  ExerciseCatalog? _catalog;
  Object? _catalogError;
  late String _exerciseId = widget.initialExerciseId;
  late String _sex = widget.initialSex;
  int _selectedMuscle = 0;
  bool _muscleHighlightEnabled = true;
  bool _useSkinTexture = true;

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  @override
  void didUpdateWidget(covariant Exercise3DDemoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialExerciseId != widget.initialExerciseId ||
        oldWidget.initialSex != widget.initialSex) {
      setState(() {
        _exerciseId = widget.initialExerciseId;
        _sex = widget.initialSex;
        _selectedMuscle = 0;
        _muscleHighlightEnabled = true;
      });
    }
    if (oldWidget.initialMistakeId != widget.initialMistakeId ||
        oldWidget.initialMistakeWrong != widget.initialMistakeWrong) {
      _applyInitialMistake();
    }
  }

  void _applyInitialMistake() {
    final ex = _currentExercise;
    final id = widget.initialMistakeId;
    if (ex == null || id == null) {
      _controller.compare(null);
      return;
    }
    for (final m in ex.mistakes) {
      if (m.id == id) {
        _controller.compare(m, wrong: widget.initialMistakeWrong);
        return;
      }
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final catalog = await ExerciseCatalog.load();
      if (!mounted) return;
      setState(() => _catalog = catalog);
      if (widget.initialMistakeId != null) _applyInitialMistake();
    } catch (e) {
      if (!mounted) return;
      setState(() => _catalogError = e);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  ExerciseInfo? get _currentExercise =>
      _catalog?.byId(_exerciseId) ?? (_catalog?.exercises.firstOrNull);

  @override
  Widget build(BuildContext context) {
    final current = _currentExercise;
    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFFF2F4F7),
      navigationBar: CupertinoNavigationBar(
        middle: const Text('3D 动作 Demo'),
        trailing: SizedBox(
          width: 112,
          child: CupertinoSlidingSegmentedControl<String>(
            groupValue: _sex,
            padding: const EdgeInsets.all(2),
            onValueChanged: (v) {
              if (v != null) setState(() => _sex = v);
            },
            children: const {
              'male': Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('男模', style: TextStyle(fontSize: 13)),
              ),
              'female': Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('女模', style: TextStyle(fontSize: 13)),
              ),
            },
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(10),
                      onPressed: _catalog == null ? null : _pickExercise,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              current == null
                                  ? (_catalogError != null
                                      ? '目录加载失败'
                                      : '加载动作目录…')
                                  : '${current.displayName} · ${current.name}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1C1C1E),
                              ),
                            ),
                          ),
                          const Icon(
                            CupertinoIcons.chevron_down,
                            size: 16,
                            color: Color(0xFF8E8E93),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '拖动旋转视角，双击复位',
                      style: TextStyle(fontSize: 12, color: Color(0xFF8E8E93)),
                    ),
                  ),
                  SizedBox(
                    width: 112,
                    child: CupertinoSlidingSegmentedControl<bool>(
                      groupValue: _useSkinTexture,
                      padding: const EdgeInsets.all(2),
                      onValueChanged: (value) {
                        if (value != null) {
                          setState(() => _useSkinTexture = value);
                        }
                      },
                      children: const {
                        true: Padding(
                          padding: EdgeInsets.symmetric(vertical: 2),
                          child: Text('皮肤', style: TextStyle(fontSize: 12)),
                        ),
                        false: Padding(
                          padding: EdgeInsets.symmetric(vertical: 2),
                          child: Text('肌肉', style: TextStyle(fontSize: 12)),
                        ),
                      },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Exercise3DPlayer(
                controller: _controller,
                exerciseId: _exerciseId,
                sex: _sex,
                exerciseInfo: current,
                selectedMuscle: _selectedMuscle,
                muscleHighlightEnabled: _muscleHighlightEnabled,
                useSkinTexture: _useSkinTexture,
              ),
            ),
            if (current != null) _mistakeRow(current),
            if (current != null) _muscleRow(current),
            if (_catalog != null) _phaseTimeline(),
            _controls(),
          ],
        ),
      ),
    );
  }

  void _pickExercise() {
    final catalog = _catalog;
    if (catalog == null) return;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: const Text('选择动作'),
        actions: [
          for (final e in catalog.exercises)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(context).pop();
                _controller.compare(null);
                setState(() {
                  _exerciseId = e.id;
                  _selectedMuscle = 0;
                  _muscleHighlightEnabled = true;
                });
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('${e.displayName} · ${e.name}'),
                  if (e.id == _exerciseId) ...[
                    const SizedBox(width: 8),
                    const Icon(CupertinoIcons.check_mark,
                        size: 16, color: Color(0xFF007AFF)),
                  ],
                ],
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ),
    );
  }

  Widget _mistakeRow(ExerciseInfo exercise) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final selectedId = _controller.mistakeId;
        MistakeInfo? selectedMistake;
        for (final m in exercise.mistakes) {
          if (m.id == selectedId) selectedMistake = m;
        }
        return SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            children: [
              _chip(
                label: '正确动作',
                selected: selectedId == null,
                selectedColor: const Color(0xFF03A66C),
                onTap: () => _controller.compare(null),
              ),
              for (final m in exercise.mistakes) ...[
                const SizedBox(width: 6),
                _chip(
                  label: m.displayLabel,
                  selected: selectedId == m.id,
                  selectedColor: selectedId == m.id && !_controller.wrong
                      ? const Color(0xFF03A66C)
                      : const Color(0xFFE5342A),
                  onTap: () {
                    if (selectedId == m.id) {
                      _controller.compare(m, wrong: !_controller.wrong);
                    } else {
                      _controller.compare(m, wrong: true);
                    }
                  },
                ),
              ],
              if (selectedMistake != null) ...[
                const SizedBox(width: 6),
                _chip(
                  label: _controller.wrong ? '切换看正确(绿)' : '切换看错误(红)',
                  selected: false,
                  onTap: () => _controller.compare(
                    selectedMistake,
                    wrong: !_controller.wrong,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _muscleRow(ExerciseInfo exercise) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // While a mistake is shown, spot highlight takes precedence over muscles.
        final spotShowing = _controller.mistakeId != null;
        return SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            children: [
              _chip(
                label: '全部肌群',
                selected:
                    !spotShowing && _muscleHighlightEnabled && _selectedMuscle == 0,
                onTap: () => setState(() {
                  _controller.compare(null);
                  _muscleHighlightEnabled = true;
                  _selectedMuscle = 0;
                }),
              ),
              for (var i = 0; i < exercise.muscles.length; i++) ...[
                const SizedBox(width: 6),
                _chip(
                  label: muscleNameZh(exercise.muscles[i].name),
                  selected: !spotShowing &&
                      _muscleHighlightEnabled &&
                      _selectedMuscle == i + 1,
                  onTap: () => setState(() {
                    _controller.compare(null);
                    _muscleHighlightEnabled = true;
                    _selectedMuscle = i + 1;
                  }),
                ),
              ],
              const SizedBox(width: 6),
              _chip(
                label: '关闭高亮',
                selected: !spotShowing && !_muscleHighlightEnabled,
                onTap: () => setState(() {
                  _controller.compare(null);
                  _muscleHighlightEnabled = false;
                }),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color selectedColor = const Color(0xFF007AFF),
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? selectedColor : const Color(0xFFFFFFFF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? selectedColor : const Color(0xFFD8DCE3),
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            color: selected ? const Color(0xFFFFFFFF) : const Color(0xFF3C3C43),
          ),
        ),
      ),
    );
  }

  Widget _phaseTimeline() {
    final steps = _catalog?.stepsFor(_exerciseId);
    if (steps == null || steps.phases.isEmpty) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final activeIdx = steps.phaseIndexAt(_controller.frame);
        final active = activeIdx >= 0 && activeIdx < steps.phases.length
            ? steps.phases[activeIdx]
            : null;
        final phaseLooping = _controller.hasLoopRange;
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  for (var i = 0; i < steps.phases.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      flex: steps.phases[i].durationFrames < 1
                          ? 1
                          : steps.phases[i].durationFrames,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          final p = steps.phases[i];
                          _controller.seek(p.start.toDouble());
                          if (phaseLooping) {
                            _controller.setLoopRange(p.start, p.end);
                          }
                        },
                        child: Container(
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i == activeIdx
                                ? const Color(0xFF007AFF)
                                : const Color(0xFFEFF1F5),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${i + 1}',
                            textAlign: TextAlign.center,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: i == activeIdx
                                  ? const Color(0xFFFFFFFF)
                                  : const Color(0xFF3C3C43),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      active == null
                          ? ''
                          : '阶段 ${activeIdx + 1}/${steps.phases.length} · ${active.isHold ? '保持' : '转换'} · 帧 ${active.start}-${active.end}'
                              '${phaseLooping ? ' · 循环第 ${_controller.loopCount + 1} 次' : ''}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF8E8E93),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      if (phaseLooping) {
                        _controller.clearLoop();
                      } else if (active != null) {
                        _controller.setLoopRange(active.start, active.end);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      child: Text(
                        phaseLooping ? '取消循环' : '单段循环',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: phaseLooping
                              ? const Color(0xFF007AFF)
                              : const Color(0xFF8E8E93),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _controls() {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final frames = _controller.frames;
        final frame = frames <= 0
            ? 0.0
            : _controller.frame.clamp(0, (frames - 1).toDouble());
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: Color(0xFFFFFFFF),
            border: Border(
              top: BorderSide(color: Color(0xFFE5E5EA), width: 0.5),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 44),
                    onPressed: frames == 0 ? null : _controller.toggle,
                    child: Icon(
                      _controller.playing
                          ? CupertinoIcons.pause_circle_fill
                          : CupertinoIcons.play_circle_fill,
                      size: 44,
                      color: const Color(0xFF007AFF),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: CupertinoSlider(
                      value: frames <= 1 ? 0 : frame / (frames - 1),
                      onChanged: frames == 0
                          ? null
                          : (value) => _controller.seek(value * (frames - 1)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    frames == 0 ? '0 / 0' : '${frame.round() + 1} / $frames',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF636366),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text(
                    '速度',
                    style: TextStyle(fontSize: 13, color: Color(0xFF8E8E93)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CupertinoSlidingSegmentedControl<double>(
                      groupValue: _controller.speed,
                      onValueChanged: (value) {
                        if (value != null) _controller.speed = value;
                      },
                      children: {
                        0.25: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('0.25×'),
                        ),
                        0.5: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('0.5×'),
                        ),
                        1.0: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('1×'),
                        ),
                        2.0: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('2×'),
                        ),
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
