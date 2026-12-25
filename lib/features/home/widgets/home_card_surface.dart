import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/widgets/m3_surfaces.dart';
import '../home_card_layout.dart';

/// 首页卡片的统一交互面：桌面端保留描边/悬浮反馈，移动端采用 HyperOS / MIUIX 无描边卡片。
class HomeCardSurface extends StatelessWidget {
  const HomeCardSurface({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  static const double _desktopRadius = 16;
  static const double _mobileRadius = 20;

  @override
  Widget build(BuildContext context) {
    if (!AppColors.isDesktop) {
      return M3SurfaceCard(radius: _mobileRadius, onTap: onTap, child: child);
    }
    final borderRadius = BorderRadius.circular(_desktopRadius);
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

/// 首页卡片统一内边距（所有 2×2 / 2×4 卡片在同一屏宽下保持一致）。
EdgeInsets homeCardPadding(HomeCardSize size, double maxWidth) {
  if (size == HomeCardSize.s1x1) return const EdgeInsets.all(10);
  return EdgeInsets.all(maxWidth < 175 ? 14 : 16);
}

/// 首页卡片统一头部：固定 32×32（radius 10）主题色图标徽章 + 14sp 粗体标题
/// + 可选未读胶囊 / 红点 + 16px 右箭头。
class HomeCardHeader extends StatelessWidget {
  const HomeCardHeader({
    super.key,
    this.icon,
    this.glyphText,
    required this.title,
    this.badgeText,
    this.showUnreadDot = false,
    this.showChevron = true,
  }) : assert(icon != null || glyphText != null);

  final IconData? icon;
  final String? glyphText;
  final String title;
  final String? badgeText;
  final bool showUnreadDot;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        _HomeIconBadge(icon: icon, glyphText: glyphText),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ),
        if (badgeText != null) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: AppColors.isDesktop
                  ? AppColors.blueWash
                  : scheme.primaryContainer,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Text(
              badgeText!,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: AppColors.campusBlue,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
        if (showUnreadDot) ...[
          const SizedBox(width: 6),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: AppColors.nowRed,
              shape: BoxShape.circle,
            ),
          ),
        ],
        if (showChevron) ...[
          const SizedBox(width: 2),
          Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: AppColors.faint,
          ),
        ],
      ],
    );
  }
}

/// 首页 1×1 卡片统一内容：与 2×2 / 2×4 头部完全同款的 32×32 图标徽章 + 标题。
class HomeCompactCardBody extends StatelessWidget {
  const HomeCompactCardBody({
    super.key,
    this.icon,
    this.glyphText,
    required this.title,
  }) : assert(icon != null || glyphText != null);

  final IconData? icon;
  final String? glyphText;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _HomeIconBadge(icon: icon, glyphText: glyphText),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeIconBadge extends StatelessWidget {
  const _HomeIconBadge({this.icon, this.glyphText});

  final IconData? icon;
  final String? glyphText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = AppColors.isDesktop
        ? AppColors.campusBlue.withValues(alpha: 0.12)
        : scheme.primaryContainer;
    final fg = AppColors.isDesktop ? AppColors.campusBlue : scheme.primary;
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: glyphText != null
          ? Text(
              glyphText!,
              style: TextStyle(
                fontSize: 16,
                height: 1,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            )
          : Icon(icon, size: 18, color: fg),
    );
  }
}
