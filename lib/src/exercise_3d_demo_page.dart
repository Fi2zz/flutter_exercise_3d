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
  });

  final String initialExerciseId;
  final String initialSex;

  @override
  State<Exercise3DDemoPage> createState() => _Exercise3DDemoPageState();
}

class _Exercise3DDemoPageState extends State<Exercise3DDemoPage> {
  final Exercise3DController _controller = Exercise3DController();
  ExerciseCatalog? _catalog;
  Object? _catalogError;
  late String _exerciseId = widget.initialExerciseId;
  late String _sex = widget.initialSex;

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
      });
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final catalog = await ExerciseCatalog.load();
      if (!mounted) return;
      setState(() => _catalog = catalog);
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
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '拖动旋转视角，双击复位',
                  style: TextStyle(fontSize: 12, color: Color(0xFF8E8E93)),
                ),
              ),
            ),
            Expanded(
              child: Exercise3DPlayer(
                controller: _controller,
                exerciseId: _exerciseId,
                sex: _sex,
              ),
            ),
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
                setState(() => _exerciseId = e.id);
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
