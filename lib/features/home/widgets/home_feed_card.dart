import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';

typedef HomeFeedItem = ({String title, String meta, bool unread});

/// 首页列表型卡片（邮件 / 通知 / 新闻）的统一外壳：
/// 1×1 为图标徽标入口，2×2 / 2×4 为标题 + 最多两条列表项。
class HomeFeedCard extends StatelessWidget {
  const HomeFeedCard({
    super.key,
    required this.size,
    this.icon,
    this.glyphText,
    required this.title,
    this.badgeText,
    this.showUnreadDot = false,
    required this.emptyText,
    required this.items,
    this.onOpen,
  }) : assert(icon != null || glyphText != null);

  final HomeCardSize size;
  final IconData? icon;
  final String? glyphText;
  final String title;
  final String? badgeText;
  final bool showUnreadDot;
  final String emptyText;
  final List<HomeFeedItem> items;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final compact = size == HomeCardSize.s1x1;
    if (compact) {
      return HomeCardSurface(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: HomeCompactCardBody(
            icon: icon,
            glyphText: glyphText,
            title: title,
          ),
        ),
      );
    }

    return HomeCardSurface(
      onTap: onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pad = homeCardPadding(size, constraints.maxWidth);
          final visible = items.take(2).toList(growable: false);
          return Padding(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HomeCardHeader(
                  icon: icon,
                  glyphText: glyphText,
                  title: title,
                  badgeText: badgeText,
                  showUnreadDot: showUnreadDot,
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            emptyText,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.muted,
                            ),
                          ),
                        )
                      : visible.length == 1
                      ? Align(
                          alignment: Alignment.topLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: HomeFeedRow(item: visible.first),
                          ),
                        )
                      : Column(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: HomeFeedRow(item: visible[0]),
                              ),
                            ),
                            Divider(
                              height: 0.6,
                              thickness: 0.6,
                              color: AppColors.lineSoft,
                            ),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: HomeFeedRow(item: visible[1]),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 邮件 / 通知卡片未读角标文案：2×2 用紧凑数字，2×4 用完整文案。
String? homeFeedBadgeText(HomeCardSize size, int unread, String fullText) {
  if (unread <= 0) return null;
  if (size == HomeCardSize.s2x2) {
    return unread > 99 ? '99+' : '$unread';
  }
  return fullText;
}

/// 列表型卡片的一行：未读圆点 + 单行标题 + 可选单行小字。
class HomeFeedRow extends StatelessWidget {
  const HomeFeedRow({super.key, required this.item});

  final HomeFeedItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasMeta = item.meta.trim().isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.unread)
          Container(
            key: ValueKey<String>('feed-unread-${item.title}'),
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(top: 5.5, right: 7),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.primary,
            ),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              if (hasMeta) ...[
                const SizedBox(height: 3),
                Text(
                  item.meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.25,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
