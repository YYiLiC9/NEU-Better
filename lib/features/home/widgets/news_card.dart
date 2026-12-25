import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/news_models.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';

/// 首页「新闻」内置插件卡：1×1 显示「闻」字徽标 + 名称；
/// 2×2 / 2×4 只展示最近的一条新闻（标题多行 + 摘要 + 来源日期），
/// 有未读时仅在右上角显示一个小红点。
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

    return HomeCardSurface(
      onTap: onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: homeCardPadding(size, constraints.maxWidth),
          child: _buildDetailedBody(size == HomeCardSize.s2x4),
        ),
      ),
    );
  }

  Widget _buildDetailedBody(bool wide) {
    final header = HomeCardHeader(
      glyphText: '闻',
      title: '新闻',
      showUnreadDot: unread > 0,
    );

    final items = latest.take(1).toList(growable: false);
    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          Expanded(
            child: Center(
              child: Text(
                '暂无新闻',
                style: TextStyle(fontSize: 12.5, color: AppColors.muted),
              ),
            ),
          ),
        ],
      );
    }

    final item = items.first;
    final meta =
        '${item.cname.isEmpty ? '新闻' : item.cname} · ${item.shortDate}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        const SizedBox(height: 10),
        Text(
          item.title.isEmpty ? '(无标题)' : item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            height: 1.32,
            fontWeight: FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
        if (item.desc.isNotEmpty) ...[
          const SizedBox(height: 5),
          Flexible(
            child: Text(
              item.desc,
              maxLines: wide ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
        const Spacer(),
        Text(
          meta,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: AppColors.faint),
        ),
      ],
    );
  }
}
