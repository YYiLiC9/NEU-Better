import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// 底部导航项定义（HyperOS / MIUIX 风格）。
@immutable
class MiuixBottomNavDestination {
  const MiuixBottomNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// HyperOS / MIUIX 底部导航栏：
/// 浅色纯白 / 深色近黑底 + 顶部 0.5px 细分隔线，无宽胶囊选中背景，
/// 仅以主色实心图标与半粗文字表达选中态。
class MiuixBottomNavBar extends StatelessWidget {
  const MiuixBottomNavBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<MiuixBottomNavDestination> destinations;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF101012) : Colors.white;
    final activeColor = scheme.primary;
    final inactiveColor = scheme.onSurfaceVariant;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant, width: 0.5),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: [
              for (var i = 0; i < destinations.length; i++)
                Expanded(
                  child: _MiuixNavTab(
                    destination: destinations[i],
                    selected: i == selectedIndex,
                    activeColor: activeColor,
                    inactiveColor: inactiveColor,
                    index: i,
                    count: destinations.length,
                    onTap: () => onDestinationSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiuixNavTab extends StatelessWidget {
  const _MiuixNavTab({
    required this.destination,
    required this.selected,
    required this.activeColor,
    required this.inactiveColor,
    required this.index,
    required this.count,
    required this.onTap,
  });

  final MiuixBottomNavDestination destination;
  final bool selected;
  final Color activeColor;
  final Color inactiveColor;
  final int index;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? activeColor : inactiveColor;
    return Semantics(
      button: true,
      selected: selected,
      label: '${destination.label}\nTab ${index + 1} of $count',
      excludeSemantics: true,
      child: M3Pressable(
        pressedScale: 0.94,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected ? destination.selectedIcon : destination.icon,
                size: 23,
                color: color,
              ),
              const SizedBox(height: 3),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// HyperOS / MIUIX 大标题页头：直接排布于画布之上，粗体 28sp 大标题。
class MiuixLargeHeader extends StatelessWidget {
  const MiuixLargeHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 10),
  });

  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 28,
                    height: 1.18,
                    letterSpacing: -0.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 6),
                  subtitle!,
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// HyperOS / MIUIX 卡片分组小标题。
class MiuixSectionTitle extends StatelessWidget {
  const MiuixSectionTitle(this.label, {super.key, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13.5, color: scheme.onSurfaceVariant),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
