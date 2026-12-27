import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// HyperOS / MIUIX 无描边卡片：以纯净白/深灰面区分于 #F7F7F7 / #000000 画布。
class M3SurfaceCard extends StatelessWidget {
  const M3SurfaceCard({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding,
    this.color,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: borderColor == null
          ? BorderSide.none
          : BorderSide(color: borderColor!, width: 0.6),
    );
    final body = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    final card = Material(
      color: color ?? scheme.surfaceContainerLow,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? body
          : InkWell(onTap: onTap, customBorder: shape, child: body),
    );
    return M3Pressable(enabled: onTap != null, child: card);
  }
}

/// HyperOS / MIUIX 分段切换器：无描边浅灰凹槽轨道 + 悬浮白/深灰选中块。
class M3SegmentedPill<T> extends StatelessWidget {
  const M3SegmentedPill({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.height = 36,
    this.compact = false,
    this.animate = true,
  });

  final List<(T value, String label)> options;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;
  final bool compact;

  /// 为 false 时选中块颜色/阴影立即切换，不做 200ms 过渡。
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final trackRadius = compact ? 10.0 : 12.0;
    final thumbRadius = compact ? 8.0 : 9.5;
    final thumbColor = isDark ? const Color(0xFF3A3A3E) : Colors.white;
    return Container(
      height: height,
      padding: EdgeInsets.all(compact ? 2 : 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(trackRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (option, label) in options)
            GestureDetector(
              onTap: () => onChanged(option),
              behavior: HitTestBehavior.opaque,
              child: _buildOption(
                option == value,
                label,
                scheme,
                isDark,
                thumbColor,
                thumbRadius,
                compact,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOption(
    bool selected,
    String label,
    ColorScheme scheme,
    bool isDark,
    Color thumbColor,
    double thumbRadius,
    bool compact,
  ) {
    final padding = EdgeInsets.symmetric(horizontal: compact ? 10 : 14);
    final decoration = BoxDecoration(
      color: selected ? thumbColor : Colors.transparent,
      borderRadius: BorderRadius.circular(thumbRadius),
      boxShadow: selected && !isDark
          ? const [
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 5,
                offset: Offset(0, 1),
              ),
            ]
          : null,
    );
    final child = Text(
      label,
      style: TextStyle(
        color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        fontSize: compact ? 11.5 : 12.5,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
    );
    if (!animate) {
      return Container(
        alignment: Alignment.center,
        padding: padding,
        decoration: decoration,
        child: child,
      );
    }
    return AnimatedContainer(
      duration: AppMotion.short4,
      curve: AppMotion.emphasized,
      alignment: Alignment.center,
      padding: padding,
      decoration: decoration,
      child: child,
    );
  }
}

/// HyperOS / MIUIX 柔和圆角矩形图标徽章。
class M3IconBadge extends StatelessWidget {
  const M3IconBadge({
    super.key,
    required this.icon,
    this.color,
    this.size = 36,
    this.iconSize = 18,
    this.radius = 12,
  });

  final IconData icon;
  final Color? color;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final tint = color ?? scheme.primary;
    final bg = tint.withValues(alpha: isDark ? 0.20 : 0.11);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: tint),
    );
  }
}
