import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// 两段式（先退出、再进入）的水平平移转场（Material Design 3 Shared Axis X）。
///
/// 前 35% 旧页面快速滑出淡出（emphasizedAccelerate），
/// 后 65% 新页面滑入淡入（emphasizedDecelerate），避免文字叠影。
/// `forward=true` 表示进入下一层（旧页向左、新页从右来）；`forward=false` 相反。
class SharedAxisSwitcher extends StatefulWidget {
  const SharedAxisSwitcher({
    super.key,
    required this.child,
    required this.forward,
    this.duration = AppMotion.medium2,
  });

  final Widget child;
  final bool forward;
  final Duration duration;

  @override
  State<SharedAxisSwitcher> createState() => _SharedAxisSwitcherState();
}

class _SharedAxisSwitcherState extends State<SharedAxisSwitcher>
    with SingleTickerProviderStateMixin {
  static const double _slide = 0.05;
  static const double _split = 0.35;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late Widget _current = widget.child;
  Widget? _previous;
  bool _forward = true;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _previous != null) {
        // 动画结束后释放旧页面，避免它继续占用状态或拦截语义。
        setState(() => _previous = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant SharedAxisSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.child, widget.child)) return;

    // 页面数据可以在转场途中更新，仍沿用当前动画的方向和进度。
    _current = widget.child;
    if (oldWidget.child.key != widget.child.key) {
      _forward = widget.forward;
      _previous = oldWidget.child;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        Widget page;
        double opacity;
        double dx;
        final exiting = _previous != null && t < _split;
        if (exiting) {
          final u = AppMotion.emphasizedAccelerate.transform(
            (t / _split).clamp(0.0, 1.0),
          );
          page = _previous!;
          opacity = 1.0 - u;
          dx = (_forward ? -_slide : _slide) * u;
        } else if (_previous != null) {
          final raw = ((t - _split) / (1 - _split)).clamp(0.0, 1.0);
          final u = AppMotion.emphasizedDecelerate.transform(raw);
          page = _current;
          opacity = u;
          dx = (_forward ? _slide : -_slide) * (1.0 - u);
        } else {
          page = _current;
          opacity = 1;
          dx = 0;
        }
        return ClipRect(
          child: Stack(
            fit: StackFit.passthrough,
            alignment: Alignment.topLeft,
            children: [
              FractionalTranslation(
                translation: Offset(dx, 0),
                child: IgnorePointer(
                  ignoring: exiting,
                  child: Opacity(
                    opacity: opacity.clamp(0.0, 1.0),
                    child: RepaintBoundary(child: page),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
