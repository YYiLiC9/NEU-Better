import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/plugins/plugin_icon_resolver.dart';
import '../../../core/plugins/plugin_models.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';

/// 首页上的「可选插件」卡片（原生渲染，无 WebView）。
/// 1×1 显示图标和名称；2×2/2×4 可显示详情，默认呈现简述。
class PluginCard extends StatelessWidget {
  const PluginCard({
    super.key,
    required this.size,
    required this.manifest,
    this.expandedContent,
    this.onTap,
  });

  final HomeCardSize size;
  final PluginManifest manifest;
  final Widget? expandedContent;
  final VoidCallback? onTap;

  IconData get _icon => resolvePluginIcon(manifest.icon);

  String? get _badge =>
      manifest.icon?.type == 'text' ? manifest.icon!.value : null;

  @override
  Widget build(BuildContext context) {
    final compact = size == HomeCardSize.s1x1;
    final title = manifest.cardTitle?.trim().isNotEmpty == true
        ? manifest.cardTitle!.trim()
        : manifest.name;
    final subtitle = manifest.cardSubtitle?.trim().isNotEmpty == true
        ? manifest.cardSubtitle!.trim()
        : manifest.description;
    final badge = _badge;
    if (compact) {
      return HomeCardSurface(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: HomeCompactCardBody(
            icon: badge == null ? _icon : null,
            glyphText: badge,
            title: title,
          ),
        ),
      );
    }
    return HomeCardSurface(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: homeCardPadding(size, constraints.maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HomeCardHeader(
                icon: badge == null ? _icon : null,
                glyphText: badge,
                title: title,
              ),
              const SizedBox(height: 10),
              Expanded(
                child: expandedContent ??
                    Align(
                      alignment: Alignment.topLeft,
                      child: subtitle.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              subtitle,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.4,
                                color: AppColors.muted,
                              ),
                            ),
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
