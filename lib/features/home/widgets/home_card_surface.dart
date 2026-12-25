import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/widgets/m3_surfaces.dart';

/// 首页卡片的统一交互面：同一套描边、悬浮、聚焦与按压反馈。
class HomeCardSurface extends StatelessWidget {
  const HomeCardSurface({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  static const double _radius = 16;

  @override
  Widget build(BuildContext context) {
    if (!AppColors.isDesktop) {
      return M3SurfaceCard(radius: _radius, onTap: onTap, child: child);
    }
    final borderRadius = BorderRadius.circular(_radius);
    final interactive = onTap != null;
    return Material(
      color: Colors.transparent,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: borderRadius,
          border: Border.all(color: AppColors.line),
        ),
        child: InkWell(
          onTap: onTap,
          mouseCursor: interactive
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          hoverColor: AppColors.blueWash,
          focusColor: AppColors.blueWash,
          highlightColor: AppColors.blueWash,
          splashColor: AppColors.campusBlue.withValues(alpha: 0.10),
          child: child,
        ),
      ),
    );
  }
}
