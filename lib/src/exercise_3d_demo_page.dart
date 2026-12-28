import 'package:flutter/cupertino.dart';

import 'exercise_3d_player.dart';

/// Minimal demo page: 3D viewport + play/pause/speed/frame controls.
class Exercise3DDemoPage extends StatefulWidget {
  const Exercise3DDemoPage({super.key});

  @override
  State<Exercise3DDemoPage> createState() => _Exercise3DDemoPageState();
}

class _Exercise3DDemoPageState extends State<Exercise3DDemoPage> {
  final Exercise3DController _controller = Exercise3DController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFFF2F4F7),
      navigationBar: const CupertinoNavigationBar(middle: Text('3D 动作 Demo')),
      child: SafeArea(
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                children: [
                  Text(
                    '自重深蹲 · Bodyweight Squat',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '拖动旋转视角，双击复位',
                  style: TextStyle(fontSize: 13, color: Color(0xFF8E8E93)),
                ),
              ),
            ),
            Expanded(child: Exercise3DPlayer(controller: _controller)),
            _controls(),
          ],
        ),
      ),
    );
  }

  Widget _controls() {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final frames = _controller.frames;
        final frame = frames <= 0
            ? 0.0
            : _controller.frame.clamp(0, frames - 1).toDouble();
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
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
