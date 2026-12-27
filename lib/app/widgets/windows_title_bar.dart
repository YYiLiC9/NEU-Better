import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../core/platform/windows_window.dart';
import '../theme/app_theme.dart';

/// 桌面端一体式标题栏高度（逻辑像素）。
const double kWindowsTitleBarHeight = 36.0;

/// 是否显示桌面端一体式窗口控制栏。
bool get showWindowsTitleBar =>
    defaultTargetPlatform == TargetPlatform.windows;

/// 可拖拽移动窗口并支持双击最大化/还原的区域。
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => unawaited(WindowsWindow.startDrag()),
      onDoubleTap: () => unawaited(WindowsWindow.toggleMaximize()),
      child: child ?? const SizedBox.expand(),
    );
  }
}

/// Windows 沉浸式一体标题栏：背景默认透明以直接融入页面画布，右侧放置
/// 最小化 / 最大化(还原) / 关闭三枚轻量控制按钮。
class WindowsTitleBar extends StatelessWidget {
  const WindowsTitleBar({
    super.key,
    this.backgroundColor,
    this.leading,
  });

  final Color? backgroundColor;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    if (!showWindowsTitleBar) return const SizedBox.shrink();
    final iconColor = AppColors.ink.withValues(alpha: 0.78);
    final subtleHover = AppColors.ink.withValues(
      alpha: AppColors.isDark ? 0.10 : 0.06,
    );
    return Container(
      height: kWindowsTitleBarHeight,
      color: backgroundColor ?? Colors.transparent,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: WindowDragArea(child: leading)),
          _WindowCaptionButton(
            tooltip: '最小化',
            glyph: _CaptionGlyph.minimize,
            iconColor: iconColor,
            hoverColor: subtleHover,
            hoverIconColor: AppColors.ink,
            onPressed: () => unawaited(WindowsWindow.minimize()),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: WindowsWindow.isMaximized,
            builder: (context, maximized, _) => _WindowCaptionButton(
              tooltip: maximized ? '还原窗口' : '最大化',
              glyph: maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
              iconColor: iconColor,
              hoverColor: subtleHover,
              hoverIconColor: AppColors.ink,
              onPressed: () => unawaited(WindowsWindow.toggleMaximize()),
            ),
          ),
          _WindowCaptionButton(
            tooltip: '关闭窗口',
            glyph: _CaptionGlyph.close,
            iconColor: iconColor,
            hoverColor: const Color(0xFFE81123),
            hoverIconColor: Colors.white,
            onPressed: () => unawaited(WindowsWindow.close()),
          ),
        ],
      ),
    );
  }
}

enum _CaptionGlyph { minimize, maximize, restore, close }

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    required this.tooltip,
    required this.glyph,
    required this.iconColor,
    required this.hoverColor,
    required this.hoverIconColor,
    required this.onPressed,
  });

  final String tooltip;
  final _CaptionGlyph glyph;
  final Color iconColor;
  final Color hoverColor;
  final Color hoverIconColor;
  final VoidCallback onPressed;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 550),
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 44,
            height: kWindowsTitleBarHeight,
            color: _hover ? widget.hoverColor : Colors.transparent,
            alignment: Alignment.center,
            child: CustomPaint(
              size: const Size.square(10),
              painter: _CaptionGlyphPainter(
                glyph: widget.glyph,
                color: _hover ? widget.hoverIconColor : widget.iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptionGlyphPainter extends CustomPainter {
  const _CaptionGlyphPainter({required this.glyph, required this.color});

  final _CaptionGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (glyph) {
      case _CaptionGlyph.minimize:
        final y = size.height / 2;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      case _CaptionGlyph.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
            const Radius.circular(1.4),
          ),
          paint,
        );
      case _CaptionGlyph.restore:
        final front = Rect.fromLTWH(0.5, 2.5, size.width - 3, size.height - 3);
        canvas.drawRRect(
          RRect.fromRectAndRadius(front, const Radius.circular(1.2)),
          paint,
        );
        final backPath = Path()
          ..moveTo(2.5, 2.5)
          ..lineTo(2.5, 1.0)
          ..quadraticBezierTo(2.5, 0.5, 3.2, 0.5)
          ..lineTo(size.width - 1.2, 0.5)
          ..quadraticBezierTo(size.width - 0.5, 0.5, size.width - 0.5, 1.2)
          ..lineTo(size.width - 0.5, size.height - 3.2)
          ..quadraticBezierTo(
            size.width - 0.5,
            size.height - 2.5,
            size.width - 1.2,
            size.height - 2.5,
          )
          ..lineTo(size.width - 2.5, size.height - 2.5);
        canvas.drawPath(backPath, paint);
      case _CaptionGlyph.close:
        canvas.drawLine(
          const Offset(0.5, 0.5),
          Offset(size.width - 0.5, size.height - 0.5),
          paint,
        );
        canvas.drawLine(
          Offset(size.width - 0.5, 0.5),
          Offset(0.5, size.height - 0.5),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _CaptionGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
