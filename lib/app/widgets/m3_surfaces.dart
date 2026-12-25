import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// Material Design 3 移动端色调卡片：无投影，以 surfaceContainerLow 与描边区分层级。
class M3SurfaceCard extends StatelessWidget {
  const M3SurfaceCard({
    super.key,
    required this.child,
    this.radius = 16,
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
      side: BorderSide(
        color: borderColor ?? scheme.outlineVariant.withValues(alpha: 0.65),
      ),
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

/// Material Design 3 移动端胶囊分段切换器。
class M3SegmentedPill<T> extends StatelessWidget {
  const M3SegmentedPill({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.height = 36,
    this.compact = false,
  });

  final List<(T value, String label)> options;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: height,
      padding: EdgeInsets.all(compact ? 2 : 3),
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerLowest,
        shape: StadiumBorder(side: BorderSide(color: scheme.outline)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (option, label) in options)
            GestureDetector(
              onTap: () => onChanged(option),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: AppMotion.short4,
                curve: AppMotion.emphasized,
                alignment: Alignment.center,
                padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
                decoration: ShapeDecoration(
                  color: option == value
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: option == value
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                    fontSize: compact ? 11 : 12.5,
                    fontWeight: option == value
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Material Design 3 移动端色调图标徽章。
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = color == null
        ? scheme.primaryContainer
        : color!.withValues(alpha: isDark ? 0.24 : 0.14);
    final fg = color ?? scheme.onPrimaryContainer;
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: fg),
    );
  }
}
