import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/shuttle_bus_models.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';

/// 首页「校车预约」可选插件卡片，支持 1×1、2×2、2×4 三种尺寸。
class ShuttleBusCard extends StatefulWidget {
  const ShuttleBusCard({
    super.key,
    required this.size,
    required this.defaultDirection,
    this.snapshot,
    this.loading = false,
    this.onOpen,
    this.now,
  });

  final HomeCardSize size;
  final ShuttleBusDirection defaultDirection;
  final ShuttleBusSnapshot? snapshot;
  final bool loading;
  final VoidCallback? onOpen;
  final DateTime Function()? now;

  @override
  State<ShuttleBusCard> createState() => _ShuttleBusCardState();
}

class _ShuttleBusCardState extends State<ShuttleBusCard> {
  Timer? _timer;

  DateTime _currentTime() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String? _badgeText(DateTime now) {
    final snap = widget.snapshot;
    if (snap != null) {
      if (snap.unpaidOrders.isNotEmpty) return '待支付';
      if (snap.upcomingBookedOrder(now) != null) return '已预约';
    }
    if (widget.size == HomeCardSize.s2x4) {
      return '学生班车';
    }
    return widget.defaultDirection == ShuttleBusDirection.nanhuToHunnan
        ? '南湖发'
        : '浑南发';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.size == HomeCardSize.s1x1) {
      return HomeCardSurface(
        onTap: widget.onOpen,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: HomeCompactCardBody(
            icon: Icons.directions_bus_outlined,
            title: '校车',
          ),
        ),
      );
    }

    final now = _currentTime();
    return HomeCardSurface(
      onTap: widget.onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: homeCardPadding(widget.size, constraints.maxWidth),
          child: widget.size == HomeCardSize.s2x4
              ? _buildWideBody(now, showBadge: constraints.maxWidth >= 220)
              : _buildMediumBody(now, showBadge: constraints.maxWidth >= 165),
        ),
      ),
    );
  }

  Widget _buildMediumBody(DateTime now, {required bool showBadge}) {
    final next = computeNextShuttleBus(widget.defaultDirection, now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeCardHeader(
          icon: Icons.directions_bus_outlined,
          title: '校车',
          badgeText: showBadge ? _badgeText(now) : null,
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${next.dayPrefix}${next.timeLabel}',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                      height: 1.08,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${next.countdownText}后发车',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.campusBlue,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.defaultDirection.boardingPoint,
                    style: TextStyle(fontSize: 10.5, color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWideBody(DateTime now, {required bool showBadge}) {
    final nanhu = computeNextShuttleBus(ShuttleBusDirection.nanhuToHunnan, now);
    final hunnan = computeNextShuttleBus(
      ShuttleBusDirection.hunnanToNanhu,
      now,
    );
    final upcoming = widget.snapshot?.upcomingBookedOrder(now);
    final unpaidCount = widget.snapshot?.unpaidOrders.length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeCardHeader(
          icon: Icons.directions_bus_outlined,
          title: '校车',
          badgeText: showBadge ? _badgeText(now) : null,
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _DirectionMiniTile(next: nanhu)),
              Container(
                width: 0.6,
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                color: AppColors.lineSoft,
              ),
              Expanded(child: _DirectionMiniTile(next: hunnan)),
            ],
          ),
        ),
        if (unpaidCount > 0 || upcoming != null) ...[
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: unpaidCount > 0
                  ? AppColors.danger.withValues(alpha: 0.1)
                  : AppColors.blueWash,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              unpaidCount > 0
                  ? '有 $unpaidCount 笔校车订单待支付，点击继续'
                  : '已约：${upcoming!.displayDirection} · ${upcoming.bookDate} ${upcoming.displayPeriod}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: unpaidCount > 0
                    ? AppColors.danger
                    : AppColors.campusBlue,
              ),
            ),
          ),
        ] else if (widget.loading) ...[
          const SizedBox(height: 4),
          Text(
            '正在同步可预约班次…',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: AppColors.faint),
          ),
        ],
      ],
    );
  }
}

class _DirectionMiniTile extends StatelessWidget {
  const _DirectionMiniTile({required this.next});

  final ShuttleBusNextDeparture next;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            next.direction.shortLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${next.dayPrefix}${next.timeLabel}',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
              height: 1.05,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${next.countdownText}后发车',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: AppColors.campusBlue,
            ),
          ),
        ],
      ),
    );
  }
}
