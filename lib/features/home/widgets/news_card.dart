import 'package:flutter/material.dart';

import '../../../core/models/news_models.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';
import 'home_feed_card.dart';

/// 首页「新闻」内置插件卡：1×1 显示「闻」字徽标 + 名称；
/// 2×2 / 2×4 展示最近两条新闻标题（单行省略 + 分隔线），
/// 有未读时右上角显示小红点，每条未读新闻标题前显示圆点。
class NewsCard extends StatelessWidget {
  const NewsCard({
    super.key,
    required this.size,
    required this.unread,
    required this.latest,
    this.onOpen,
  });

  final HomeCardSize size;
  final int unread;
  final List<NewsItem> latest;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (size == HomeCardSize.s1x1) {
      return HomeCardSurface(
        onTap: onOpen,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: HomeCompactCardBody(glyphText: '闻', title: '新闻'),
        ),
      );
    }

    return HomeFeedCard(
      size: size,
      glyphText: '闻',
      title: '新闻',
      showUnreadDot: unread > 0,
      emptyText: '暂无新闻',
      onOpen: onOpen,
      items: [
        for (final item in latest.take(2))
          (
            title: item.title.isEmpty ? '(无标题)' : item.title,
            meta: '',
            unread: unread > 0 && !item.hasRead,
          ),
      ],
    );
  }
}
