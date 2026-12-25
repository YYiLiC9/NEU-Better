import 'package:flutter/material.dart';

/// Material Design 3 统一动效规范（时长、曲线与通用转场组件）。
abstract final class AppMotion {
  // M3 标准时长档位
  static const Duration short2 = Duration(milliseconds: 100);
  static const Duration short4 = Duration(milliseconds: 200);
  static const Duration medium2 = Duration(milliseconds: 300);
  static const Duration medium4 = Duration(milliseconds: 400);

  // M3 官方缓动曲线
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);
  static const Curve standard = Curves.easeInOutCubic;
}

/// Material Design 3 Fade-Through 转场：
/// 前 35% 旧内容快速淡出（emphasizedAccelerate），
/// 后 65% 新内容淡入并轻缩放 0.94 → 1.0（emphasizedDecelerate），
/// 避免新旧文本叠影，且在动画结束后立即释放旧子树。
class M3FadeThroughSwitcher extends StatefulWidget {
  const M3FadeThroughSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.medium2,
    this.alignment = Alignment.topLeft,
  });

  final Widget child;
  final Duration duration;
  final AlignmentGeometry alignment;

  @override
  State<M3FadeThroughSwitcher> createState() => _M3FadeThroughSwitcherState();
}

class _M3FadeThroughSwitcherState extends State<M3FadeThroughSwitcher>
    with SingleTickerProviderStateMixin {
  static const double _split = 0.35;
  static const double _beginScale = 0.94;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late Widget _current = widget.child;
  Widget? _previous;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _previous != null) {
        setState(() => _previous = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant M3FadeThroughSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.child, widget.child)) return;

    _current = widget.child;
    if (oldWidget.child.key != widget.child.key) {
      _previous = oldWidget.child;
      _controller
        ..duration = widget.duration
        ..forward(from: 0);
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
        final exiting = _previous != null && t < _split;
        final Widget child;
        final double opacity;
        final double scale;
        if (exiting) {
          final u = AppMotion.emphasizedAccelerate.transform(
            (t / _split).clamp(0.0, 1.0),
          );
          child = _previous!;
          opacity = 1.0 - u;
          scale = 1.0;
        } else if (_previous != null) {
          final u = AppMotion.emphasizedDecelerate.transform(
            ((t - _split) / (1.0 - _split)).clamp(0.0, 1.0),
          );
          child = _current;
          opacity = u;
          scale = _beginScale + (1.0 - _beginScale) * u;
        } else {
          child = _current;
          opacity = 1.0;
          scale = 1.0;
        }

        return IgnorePointer(
          ignoring: exiting,
          child: Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: scale,
              alignment: widget.alignment,
              child: RepaintBoundary(child: child),
            ),
          ),
        );
      },
    );
  }
}

/// 轻量按压微缩放反馈：仅通过 [Listener] 感知指针状态，
/// 绝不参与手势竞技场，不干扰 InkWell、ScrollView 或长按拖拽。
class M3Pressable extends StatefulWidget {
  const M3Pressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.975,
  });

  final Widget child;
  final bool enabled;
  final double pressedScale;

  @override
  State<M3Pressable> createState() => _M3PressableState();
}

class _M3PressableState extends State<M3Pressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: AppMotion.short2,
        curve: AppMotion.emphasizedDecelerate,
        child: widget.child,
      ),
    );
  }
}

/// 统一的 Material Design 3 模态弹窗转场（300ms 进 / 200ms 出，缩放 + 淡入淡出）。
Future<T?> showM3Dialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
}) {
  final materialLocalizations = MaterialLocalizations.of(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel ?? materialLocalizations.modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: AppMotion.medium2,
    pageBuilder: (dialogContext, _, _) => builder(dialogContext),
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final isReversing = animation.status == AnimationStatus.reverse;
      final curve = isReversing
          ? AppMotion.emphasizedAccelerate
          : AppMotion.emphasizedDecelerate;
      final curved = CurvedAnimation(parent: animation, curve: curve);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}
