import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/plugins/campus_network_plugin.dart';
import '../../plugins/campus_network_format.dart';
import '../../plugins/campus_network_polling.dart';
import '../../plugins/campus_network_provider.dart';
import '../home_card_layout.dart';
import 'plugin_card.dart';

class CampusNetworkCard extends StatelessWidget {
  const CampusNetworkCard({
    super.key,
    required this.size,
    required this.onTap,
    this.visible = true,
  });

  final HomeCardSize size;
  final VoidCallback onTap;
  final bool visible;

  @override
  Widget build(BuildContext context) => PluginCard(
    size: size,
    manifest: campusNetworkPlugin,
    onTap: onTap,
    expandedContent: size == HomeCardSize.s1x1
        ? null
        : CampusNetworkPolling(
            active: visible,
            child: _CampusNetworkDetails(wide: size == HomeCardSize.s2x4),
          ),
  );
}

class _CampusNetworkDetails extends ConsumerWidget {
  const _CampusNetworkDetails({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final network = ref.watch(campusNetworkControllerProvider);
    final online = network.gatewayOnline == true;
    final metrics = [
      ('网费余额', formatCampusBalance(network.balance)),
      ('网关已用', formatCampusTraffic(network.sumBytes)),
      ('已用时长', formatCampusDuration(network.sumSeconds)),
    ];
    final labelStyle = TextStyle(
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: AppColors.muted,
    );
    final valueStyle = TextStyle(
      fontSize: wide ? 16 : 13.5,
      height: 1.15,
      fontWeight: FontWeight.w600,
      color: AppColors.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (!online) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            network.statusLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
          const SizedBox(height: 6),
          Text(
            campusGatewayUsageHint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: AppColors.faint),
          ),
        ],
      );
    }

    if (wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            network.statusLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle.copyWith(color: AppColors.campusBlue),
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (label, value) in metrics)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: labelStyle),
                      const SizedBox(height: 3),
                      Text(value, style: valueStyle),
                    ],
                  ),
                ),
            ],
          ),
          const Spacer(),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          network.statusLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: AppColors.campusBlue,
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    metrics[0].$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(metrics[0].$2, maxLines: 1, style: valueStyle),
              ],
            ),
          ),
        ),
        Divider(height: 0.6, thickness: 0.6, color: AppColors.lineSoft),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    metrics[1].$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(metrics[1].$2, maxLines: 1, style: valueStyle),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
