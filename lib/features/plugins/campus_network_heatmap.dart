import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../core/models/ipgw_dashboard_models.dart';
import 'campus_network_format.dart';

/// 当月每日流量热力图卡片（适配学校 `:8800/statistic/index` 按自然月重置）。
///
/// - PC 宽屏（`!compact` 且卡片宽 `>= 560`）：左图右数双栏（左侧紧凑月历热力图 + 图例，
///   右侧活跃日期详情框 + 本月累计 / 单日峰值 / 日均流量）；
/// - Android 窄屏（`compact` 或较窄窗口）：顶部三列统计，中间居中紧凑热力图，
///   底部合并当日读数与色阶图例；
/// - 配色动态跟随 `AppColors.campusBlue`（自动适配浅色、深色与壁纸取色）。
class CampusTrafficHeatmapCard extends StatefulWidget {
  const CampusTrafficHeatmapCard({
    super.key,
    required this.records,
    required this.compact,
    this.loading = false,
    this.onOpenLogs,
    this.now,
  });

  final List<IpgwDailyTraffic> records;
  final bool compact;
  final bool loading;
  final VoidCallback? onOpenLogs;
  final DateTime Function()? now;

  @override
  State<CampusTrafficHeatmapCard> createState() =>
      _CampusTrafficHeatmapCardState();
}

class _CampusTrafficHeatmapCardState extends State<CampusTrafficHeatmapCard> {
  static const List<String> _weekdayLabels = [
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];
  static const List<String> _weekdayNames = [
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  String? _selectedDate;
  String? _hoveredDate;

  String _two(int v) => v.toString().padLeft(2, '0');

  String _dateKey(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

  int? _hitTestDay(
    Offset localPos, {
    required double cellSize,
    required double gap,
    required int rowCount,
    required int leadingBlanks,
    required int daysInMonth,
    required int todayDay,
  }) {
    final step = cellSize + gap;
    final col = (localPos.dx / step).floor();
    final row = (localPos.dy / step).floor();
    if (col < 0 || col >= 7 || row < 0 || row >= rowCount) return null;
    final offsetX = localPos.dx - col * step;
    final offsetY = localPos.dy - row * step;
    if (offsetX < 0 || offsetX > cellSize || offsetY < 0 || offsetY > cellSize) {
      return null;
    }
    final dayNum = row * 7 + col - leadingBlanks + 1;
    if (dayNum < 1 || dayNum > daysInMonth || dayNum > todayDay) return null;
    return dayNum;
  }

  @override
  Widget build(BuildContext context) {
    final today = (widget.now ?? DateTime.now)();
    final endDay = DateTime(today.year, today.month, today.day);
    final todayKey = _dateKey(endDay);
    final monthStart = DateTime(endDay.year, endDay.month, 1);
    final daysInMonth = DateTime(endDay.year, endDay.month + 1, 0).day;
    final leadingBlanks = monthStart.weekday - 1;
    final rowCount = (leadingBlanks + daysInMonth + 6) ~/ 7;
    final monthPrefix = '${endDay.year}-${_two(endDay.month)}-';

    // 严格只统计当月记录，避免跨月残留数据干扰累计、峰值与日均。
    final monthByDate = <String, int>{};
    for (final r in widget.records) {
      if (r.date.startsWith(monthPrefix)) {
        monthByDate[r.date] = (monthByDate[r.date] ?? 0) + r.trafficBytes;
      }
    }

    var monthTotal = 0;
    var monthPeak = 0;
    for (var dayNum = 1; dayNum <= endDay.day; dayNum++) {
      final k = _dateKey(DateTime(endDay.year, endDay.month, dayNum));
      final val = monthByDate[k] ?? 0;
      monthTotal += val;
      if (val > monthPeak) monthPeak = val;
    }
    final avgDaily = (monthTotal / endDay.day).round();

    final hoveredKey = _hoveredDate != null && _hoveredDate!.startsWith(monthPrefix)
        ? _hoveredDate
        : null;
    final selectedKey =
        _selectedDate != null && _selectedDate!.startsWith(monthPrefix)
        ? _selectedDate
        : null;
    final activeKey = hoveredKey ?? selectedKey ?? todayKey;
    final activeDate = DateTime.tryParse(activeKey) ?? endDay;
    final activeWeekday = _weekdayNames[activeDate.weekday - 1];
    final activeTag = hoveredKey != null
        ? '预览'
        : (selectedKey != null ? '已选中' : '今日');
    final activeBytes = monthByDate[activeKey] ?? 0;

    return M3SurfaceCard(
      radius: 18,
      color: AppColors.surface,
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = !widget.compact && constraints.maxWidth >= 560;

          return Column(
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
                          '本月每日流量',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        Text(
                          '${endDay.year} 年 ${endDay.month} 月热力图（十进制计费）',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.muted,
                          ),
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
              const SizedBox(height: 16),
              if (widget.loading && monthByDate.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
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
              else if (monthByDate.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '暂无本月每日流量统计数据',
                      style: TextStyle(fontSize: 13, color: AppColors.muted),
                    ),
                  ),
                )
              else if (wide)
                _buildWideBody(
                  endDay: endDay,
                  daysInMonth: daysInMonth,
                  leadingBlanks: leadingBlanks,
                  rowCount: rowCount,
                  monthByDate: monthByDate,
                  monthTotal: monthTotal,
                  monthPeak: monthPeak,
                  avgDaily: avgDaily,
                  selectedKey: selectedKey,
                  hoveredKey: hoveredKey,
                  activeKey: activeKey,
                  activeWeekday: activeWeekday,
                  activeTag: activeTag,
                  activeBytes: activeBytes,
                )
              else
                _buildNarrowBody(
                  maxWidth: constraints.maxWidth,
                  endDay: endDay,
                  daysInMonth: daysInMonth,
                  leadingBlanks: leadingBlanks,
                  rowCount: rowCount,
                  monthByDate: monthByDate,
                  monthTotal: monthTotal,
                  monthPeak: monthPeak,
                  avgDaily: avgDaily,
                  selectedKey: selectedKey,
                  hoveredKey: hoveredKey,
                  activeKey: activeKey,
                  activeWeekday: activeWeekday,
                  activeBytes: activeBytes,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildWideBody({
    required DateTime endDay,
    required int daysInMonth,
    required int leadingBlanks,
    required int rowCount,
    required Map<String, int> monthByDate,
    required int monthTotal,
    required int monthPeak,
    required int avgDaily,
    required String? selectedKey,
    required String? hoveredKey,
    required String activeKey,
    required String activeWeekday,
    required String activeTag,
    required int activeBytes,
  }) {
    const cellSize = 28.0;
    const gap = 5.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeatmapGrid(
              endDay: endDay,
              daysInMonth: daysInMonth,
              leadingBlanks: leadingBlanks,
              rowCount: rowCount,
              monthByDate: monthByDate,
              monthPeak: monthPeak,
              selectedKey: selectedKey,
              hoveredKey: hoveredKey,
              cellSize: cellSize,
              gap: gap,
            ),
            const SizedBox(height: 10),
            _buildLegend(),
          ],
        ),
        Container(
          width: 1,
          height: 196,
          margin: const EdgeInsets.symmetric(horizontal: 24),
          color: AppColors.lineSoft,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                activeKey,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              Text(
                                activeWeekday,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.muted,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.campusBlue.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  activeTag,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.campusBlue,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '当日网关流量',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      formatCampusTraffic(activeBytes),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildSummaryRow(
                monthTotal: monthTotal,
                monthPeak: monthPeak,
                avgDaily: avgDaily,
                dividerHeight: 32,
              ),
              const SizedBox(height: 14),
              Text(
                '学校网关按自然月重置每日统计，悬停或点击日期可查看单日用量。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.faint,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowBody({
    required double maxWidth,
    required DateTime endDay,
    required int daysInMonth,
    required int leadingBlanks,
    required int rowCount,
    required Map<String, int> monthByDate,
    required int monthTotal,
    required int monthPeak,
    required int avgDaily,
    required String? selectedKey,
    required String? hoveredKey,
    required String activeKey,
    required String activeWeekday,
    required int activeBytes,
  }) {
    const gap = 6.0;
    final cellSize = ((maxWidth - 6 * gap) / 7).clamp(24.0, 34.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSummaryRow(
          monthTotal: monthTotal,
          monthPeak: monthPeak,
          avgDaily: avgDaily,
          dividerHeight: 28,
        ),
        const SizedBox(height: 16),
        Center(
          child: _buildHeatmapGrid(
            endDay: endDay,
            daysInMonth: daysInMonth,
            leadingBlanks: leadingBlanks,
            rowCount: rowCount,
            monthByDate: monthByDate,
            monthPeak: monthPeak,
            selectedKey: selectedKey,
            hoveredKey: hoveredKey,
            cellSize: cellSize,
            gap: gap,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$activeKey $activeWeekday · ${formatCampusTraffic(activeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _buildLegend(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryRow({
    required int monthTotal,
    required int monthPeak,
    required int avgDaily,
    required double dividerHeight,
  }) {
    return Row(
      children: [
        Expanded(
          child: _SummaryChip(
            label: '本月累计',
            value: formatCampusTraffic(monthTotal),
          ),
        ),
        Container(
          width: 1,
          height: dividerHeight,
          color: AppColors.lineSoft,
          margin: const EdgeInsets.symmetric(horizontal: 10),
        ),
        Expanded(
          child: _SummaryChip(
            label: '单日峰值',
            value: formatCampusTraffic(monthPeak),
          ),
        ),
        Container(
          width: 1,
          height: dividerHeight,
          color: AppColors.lineSoft,
          margin: const EdgeInsets.symmetric(horizontal: 10),
        ),
        Expanded(
          child: _SummaryChip(
            label: '日均流量',
            value: formatCampusTraffic(avgDaily),
          ),
        ),
      ],
    );
  }

  Widget _buildHeatmapGrid({
    required DateTime endDay,
    required int daysInMonth,
    required int leadingBlanks,
    required int rowCount,
    required Map<String, int> monthByDate,
    required int monthPeak,
    required String? selectedKey,
    required String? hoveredKey,
    required double cellSize,
    required double gap,
  }) {
    final gridWidth = 7 * cellSize + 6 * gap;
    final gridHeight = rowCount * cellSize + (rowCount - 1) * gap;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: gridWidth,
          child: Row(
            children: [
              for (var i = 0; i < 7; i++) ...[
                if (i > 0) SizedBox(width: gap),
                SizedBox(
                  width: cellSize,
                  child: Text(
                    _weekdayLabels[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: AppColors.faint,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 5),
        MouseRegion(
          cursor: hoveredKey != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onHover: (event) {
            final dayNum = _hitTestDay(
              event.localPosition,
              cellSize: cellSize,
              gap: gap,
              rowCount: rowCount,
              leadingBlanks: leadingBlanks,
              daysInMonth: daysInMonth,
              todayDay: endDay.day,
            );
            final nextHover = dayNum == null
                ? null
                : _dateKey(DateTime(endDay.year, endDay.month, dayNum));
            if (nextHover != _hoveredDate) {
              setState(() => _hoveredDate = nextHover);
            }
          },
          onExit: (_) {
            if (_hoveredDate != null) {
              setState(() => _hoveredDate = null);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final dayNum = _hitTestDay(
                details.localPosition,
                cellSize: cellSize,
                gap: gap,
                rowCount: rowCount,
                leadingBlanks: leadingBlanks,
                daysInMonth: daysInMonth,
                todayDay: endDay.day,
              );
              if (dayNum == null) return;
              final key = _dateKey(
                DateTime(endDay.year, endDay.month, dayNum),
              );
              setState(() {
                _selectedDate = _selectedDate == key ? null : key;
              });
            },
            child: CustomPaint(
              key: const ValueKey('campus-month-heatmap-grid'),
              size: Size(gridWidth, gridHeight),
              painter: _MonthHeatmapPainter(
                year: endDay.year,
                month: endDay.month,
                todayDay: endDay.day,
                daysInMonth: daysInMonth,
                leadingBlanks: leadingBlanks,
                rowCount: rowCount,
                cellSize: cellSize,
                gap: gap,
                byDate: monthByDate,
                maxBytes: monthPeak,
                selectedDate: selectedKey,
                hoveredDate: hoveredKey,
                baseColor: AppColors.campusBlue,
                emptyColor: AppColors.surfaceAlt,
                surfaceColor: AppColors.surface,
                inkColor: AppColors.ink,
                mutedColor: AppColors.muted,
                faintColor: AppColors.faint,
                selectedBorder: AppColors.ink,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLegend() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('少', style: TextStyle(fontSize: 10.5, color: AppColors.faint)),
        const SizedBox(width: 4),
        for (var level = 0; level < 5; level++)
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
        const SizedBox(width: 1),
        Text('多', style: TextStyle(fontSize: 10.5, color: AppColors.faint)),
      ],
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
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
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

class _MonthHeatmapPainter extends CustomPainter {
  _MonthHeatmapPainter({
    required this.year,
    required this.month,
    required this.todayDay,
    required this.daysInMonth,
    required this.leadingBlanks,
    required this.rowCount,
    required this.cellSize,
    required this.gap,
    required this.byDate,
    required this.maxBytes,
    required this.selectedDate,
    required this.hoveredDate,
    required this.baseColor,
    required this.emptyColor,
    required this.surfaceColor,
    required this.inkColor,
    required this.mutedColor,
    required this.faintColor,
    required this.selectedBorder,
  });

  final int year;
  final int month;
  final int todayDay;
  final int daysInMonth;
  final int leadingBlanks;
  final int rowCount;
  final double cellSize;
  final double gap;
  final Map<String, int> byDate;
  final int maxBytes;
  final String? selectedDate;
  final String? hoveredDate;
  final Color baseColor;
  final Color emptyColor;
  final Color surfaceColor;
  final Color inkColor;
  final Color mutedColor;
  final Color faintColor;
  final Color selectedBorder;

  String _key(int dayNum) =>
      '$year-${month.toString().padLeft(2, '0')}-${dayNum.toString().padLeft(2, '0')}';

  int _levelFor(int bytes) {
    if (bytes <= 0 || maxBytes <= 0) return 0;
    final ratio = bytes / maxBytes;
    if (ratio < 0.2) return 1;
    if (ratio < 0.45) return 2;
    if (ratio < 0.72) return 3;
    return 4;
  }

  void _drawDayNumber(
    Canvas canvas,
    Rect rect,
    int dayNum,
    Color textColor, {
    FontWeight fontWeight = FontWeight.w500,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: '$dayNum',
        style: TextStyle(
          fontSize: math.max(9.5, cellSize * 0.36),
          fontWeight: fontWeight,
          color: textColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(
        rect.left + (rect.width - tp.width) / 2,
        rect.top + (rect.height - tp.height) / 2,
      ),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(math.min(6.0, cellSize * 0.24));
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final todayPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = baseColor.withValues(alpha: 0.72);
    final hoverPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = baseColor;
    final selectedPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = selectedBorder;

    for (var row = 0; row < rowCount; row++) {
      for (var col = 0; col < 7; col++) {
        final dayNum = row * 7 + col - leadingBlanks + 1;
        if (dayNum < 1 || dayNum > daysInMonth) continue;
        final left = col * (cellSize + gap);
        final top = row * (cellSize + gap);
        final rect = Rect.fromLTWH(left, top, cellSize, cellSize);
        final rrect = RRect.fromRectAndRadius(rect, radius);

        if (dayNum > todayDay) {
          fillPaint.color = emptyColor.withValues(alpha: 0.40);
          canvas.drawRRect(rrect, fillPaint);
          _drawDayNumber(
            canvas,
            rect,
            dayNum,
            faintColor.withValues(alpha: 0.55),
          );
          continue;
        }

        final key = _key(dayNum);
        final bytes = byDate[key] ?? 0;
        final level = _levelFor(bytes);
        final fillColor = _levelColor(level, baseColor, emptyColor);
        fillPaint.color = fillColor;
        canvas.drawRRect(rrect, fillPaint);

        final textColor = level == 0
            ? mutedColor
            : (Color.alphaBlend(fillColor, surfaceColor).computeLuminance() <
                      0.42
                  ? Colors.white
                  : inkColor);
        final isSelected = key == selectedDate;
        final isHovered = key == hoveredDate;
        final isToday = dayNum == todayDay;
        _drawDayNumber(
          canvas,
          rect,
          dayNum,
          textColor,
          fontWeight: isSelected || isToday ? FontWeight.w700 : FontWeight.w500,
        );

        if (isSelected) {
          canvas.drawRRect(rrect.deflate(0.9), selectedPaint);
        } else if (isHovered) {
          canvas.drawRRect(rrect.deflate(0.7), hoverPaint);
        } else if (isToday) {
          canvas.drawRRect(rrect.deflate(0.7), todayPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MonthHeatmapPainter oldDelegate) =>
      oldDelegate.year != year ||
      oldDelegate.month != month ||
      oldDelegate.todayDay != todayDay ||
      oldDelegate.byDate != byDate ||
      oldDelegate.maxBytes != maxBytes ||
      oldDelegate.selectedDate != selectedDate ||
      oldDelegate.hoveredDate != hoveredDate ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.emptyColor != emptyColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.inkColor != inkColor ||
      oldDelegate.mutedColor != mutedColor ||
      oldDelegate.faintColor != faintColor ||
      oldDelegate.cellSize != cellSize;
}
