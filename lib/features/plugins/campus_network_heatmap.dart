import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../core/models/ipgw_dashboard_models.dart';
import 'campus_network_format.dart';

/// 纯 Flutter `CustomPaint` 每日流量日历热力图卡片。
///
/// - PC 宽屏（`!compact`）：自适应铺满最近 24 周网格，无横向滚动裁剪；
/// - 手机窄屏（`compact`）：支持横向滚动并自动滚至最新一周；
/// - 配色动态跟随 `AppColors.campusBlue`（自动适配浅色、深色与壁纸取色）。
class CampusTrafficHeatmapCard extends StatefulWidget {
  const CampusTrafficHeatmapCard({
    super.key,
    required this.records,
    required this.compact,
    this.loading = false,
    this.onOpenLogs,
    this.now,
    this.weeks = 24,
  });

  final List<IpgwDailyTraffic> records;
  final bool compact;
  final bool loading;
  final VoidCallback? onOpenLogs;
  final DateTime Function()? now;
  final int weeks;

  @override
  State<CampusTrafficHeatmapCard> createState() =>
      _CampusTrafficHeatmapCardState();
}

class _CampusTrafficHeatmapCardState extends State<CampusTrafficHeatmapCard> {
  final ScrollController _scroll = ScrollController();
  String? _selectedDate;
  bool _scrolledToEnd = false;

  @override
  void didUpdateWidget(covariant CampusTrafficHeatmapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.records != widget.records && widget.compact) {
      _scrolledToEnd = false;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Map<String, int> _buildMap() {
    final map = <String, int>{};
    for (final r in widget.records) {
      map[r.date] = (map[r.date] ?? 0) + r.trafficBytes;
    }
    return map;
  }

  String _dateKey(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  void _scrollToLatestIfNeeded() {
    if (!widget.compact || _scrolledToEnd) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      _scrolledToEnd = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final byDate = _buildMap();
    final today = (widget.now ?? DateTime.now)();
    final endDay = DateTime(today.year, today.month, today.day);
    final endMonday = endDay.subtract(Duration(days: endDay.weekday - 1));
    final startMonday = endMonday.subtract(
      Duration(days: (widget.weeks - 1) * 7),
    );

    // 统计摘要
    final monthPrefix =
        '${endDay.year}-${endDay.month.toString().padLeft(2, '0')}-';
    var monthTotal = 0;
    for (final entry in byDate.entries) {
      if (entry.key.startsWith(monthPrefix)) {
        monthTotal += entry.value;
      }
    }
    var last7Total = 0;
    for (var i = 0; i < 7; i++) {
      final k = _dateKey(endDay.subtract(Duration(days: i)));
      last7Total += byDate[k] ?? 0;
    }
    final avgDaily = byDate.isEmpty
        ? 0
        : (byDate.values.fold<int>(0, (a, b) => a + b) / byDate.length).round();

    var maxBytes = 0;
    for (var w = 0; w < widget.weeks; w++) {
      for (var d = 0; d < 7; d++) {
        final day = startMonday.add(Duration(days: w * 7 + d));
        final val = byDate[_dateKey(day)] ?? 0;
        if (val > maxBytes) maxBytes = val;
      }
    }

    final selectedBytes = _selectedDate == null ? null : byDate[_selectedDate!];

    return M3SurfaceCard(
      radius: 18,
      color: AppColors.surface,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              M3IconBadge(
                icon: Icons.bar_chart_rounded,
                color: AppColors.campusBlue,
                size: 32,
                iconSize: 17,
                radius: 10,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '每日流量',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    Text(
                      '近 ${widget.weeks} 周日历热力图（十进制计费）',
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
              if (widget.onOpenLogs != null)
                TextButton.icon(
                  onPressed: widget.onOpenLogs,
                  icon: const Icon(Icons.receipt_long_rounded, size: 16),
                  label: const Text('查看明细'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              _SummaryChip(label: '本月累计', value: formatCampusTraffic(monthTotal)),
              _SummaryChip(label: '近 7 日', value: formatCampusTraffic(last7Total)),
              _SummaryChip(label: '日均流量', value: formatCampusTraffic(avgDaily)),
            ],
          ),
          const SizedBox(height: 14),
          if (widget.loading && widget.records.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.campusBlue,
                  ),
                ),
              ),
            )
          else if (widget.records.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  '暂无每日流量统计数据',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              ),
            )
          else ...[
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 3.0;
                const rows = 7;
                final cols = widget.weeks;
                final fitCell =
                    (constraints.maxWidth - gap * (cols - 1)) / cols;
                final cellSize = widget.compact
                    ? 13.0
                    : fitCell.clamp(10.0, 22.0);
                final gridWidth = cols * cellSize + (cols - 1) * gap;
                final gridHeight = rows * cellSize + (rows - 1) * gap;

                final grid = GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final col = (details.localPosition.dx / (cellSize + gap))
                        .floor();
                    final row = (details.localPosition.dy / (cellSize + gap))
                        .floor();
                    if (col < 0 || col >= cols || row < 0 || row >= rows) {
                      return;
                    }
                    final day = startMonday.add(Duration(days: col * 7 + row));
                    if (day.isAfter(endDay)) return;
                    final key = _dateKey(day);
                    setState(() => _selectedDate = key);
                  },
                  child: CustomPaint(
                    size: Size(gridWidth, gridHeight),
                    painter: _HeatmapPainter(
                      startMonday: startMonday,
                      endDay: endDay,
                      weeks: cols,
                      cellSize: cellSize,
                      gap: gap,
                      byDate: byDate,
                      maxBytes: maxBytes,
                      selectedDate: _selectedDate,
                      baseColor: AppColors.campusBlue,
                      emptyColor: AppColors.surfaceAlt,
                      selectedBorder: AppColors.ink,
                    ),
                  ),
                );

                if (widget.compact && gridWidth > constraints.maxWidth) {
                  _scrollToLatestIfNeeded();
                  return SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: grid,
                  );
                }
                return Align(alignment: Alignment.centerLeft, child: grid);
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _selectedDate == null
                        ? '点击任意日期查看当日流量'
                        : '$_selectedDate · ${formatCampusTraffic(selectedBytes ?? 0)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _selectedDate == null
                          ? FontWeight.w400
                          : FontWeight.w600,
                      color: _selectedDate == null
                          ? AppColors.faint
                          : AppColors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('少', style: TextStyle(fontSize: 10.5, color: AppColors.faint)),
                const SizedBox(width: 4),
                for (var level = 0; level < 5; level++) ...[
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(right: 3),
                    decoration: BoxDecoration(
                      color: _levelColor(
                        level,
                        AppColors.campusBlue,
                        AppColors.surfaceAlt,
                      ),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                ],
                Text('多', style: TextStyle(fontSize: 10.5, color: AppColors.faint)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

Color _levelColor(int level, Color baseColor, Color emptyColor) =>
    switch (level) {
      0 => emptyColor,
      1 => baseColor.withValues(alpha: 0.25),
      2 => baseColor.withValues(alpha: 0.48),
      3 => baseColor.withValues(alpha: 0.72),
      _ => baseColor,
    };

class _HeatmapPainter extends CustomPainter {
  _HeatmapPainter({
    required this.startMonday,
    required this.endDay,
    required this.weeks,
    required this.cellSize,
    required this.gap,
    required this.byDate,
    required this.maxBytes,
    required this.selectedDate,
    required this.baseColor,
    required this.emptyColor,
    required this.selectedBorder,
  });

  final DateTime startMonday;
  final DateTime endDay;
  final int weeks;
  final double cellSize;
  final double gap;
  final Map<String, int> byDate;
  final int maxBytes;
  final String? selectedDate;
  final Color baseColor;
  final Color emptyColor;
  final Color selectedBorder;

  String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  int _levelFor(int bytes) {
    if (bytes <= 0 || maxBytes <= 0) return 0;
    final ratio = bytes / maxBytes;
    if (ratio < 0.2) return 1;
    if (ratio < 0.45) return 2;
    if (ratio < 0.72) return 3;
    return 4;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(math.min(3.0, cellSize * 0.22));
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = selectedBorder;

    for (var w = 0; w < weeks; w++) {
      for (var d = 0; d < 7; d++) {
        final day = startMonday.add(Duration(days: w * 7 + d));
        if (day.isAfter(endDay)) continue;
        final key = _key(day);
        final bytes = byDate[key] ?? 0;
        final left = w * (cellSize + gap);
        final top = d * (cellSize + gap);
        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, cellSize, cellSize),
          radius,
        );
        fillPaint.color = _levelColor(_levelFor(bytes), baseColor, emptyColor);
        canvas.drawRRect(rrect, fillPaint);
        if (key == selectedDate) {
          canvas.drawRRect(rrect.deflate(0.75), borderPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapPainter oldDelegate) =>
      oldDelegate.byDate != byDate ||
      oldDelegate.maxBytes != maxBytes ||
      oldDelegate.selectedDate != selectedDate ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.emptyColor != emptyColor ||
      oldDelegate.cellSize != cellSize;
}
