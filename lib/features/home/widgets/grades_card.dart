import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/grade_models.dart';
import '../home_card_layout.dart';
import 'home_card_surface.dart';

/// 首页「课程成绩」可选插件卡片，支持 1×1、2×2、2×4 三种尺寸。
class GradesCard extends StatelessWidget {
  const GradesCard({
    super.key,
    required this.size,
    required this.snapshot,
    this.loading = false,
    this.onOpen,
  });

  final HomeCardSize size;
  final GradesSnapshot? snapshot;
  final bool loading;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (size == HomeCardSize.s1x1) {
      return HomeCardSurface(
        onTap: onOpen,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: HomeCompactCardBody(icon: Icons.school_outlined, title: '成绩'),
        ),
      );
    }

    return HomeCardSurface(
      onTap: onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: homeCardPadding(size, constraints.maxWidth),
          child: size == HomeCardSize.s2x4
              ? _buildWideBody()
              : _buildMediumBody(showBadge: constraints.maxWidth >= 175),
        ),
      ),
    );
  }

  String? get _badgeText {
    final data = snapshot;
    if (data == null || data.isEmpty) return null;
    final progress = data.trainingProgress;
    if (size == HomeCardSize.s2x4 && progress.hasPlanTarget) {
      return '${formatCredits(progress.earnedInPlan)}/${formatCredits(progress.requiredTotal)}分';
    }
    final stats = data.stats;
    if (stats.gradedCount > 0 && stats.pendingCount > 0) {
      return '${stats.gradedCount}/${stats.totalCount}门';
    }
    if (stats.gradedCount > 0) {
      return '${stats.gradedCount}门';
    }
    if (stats.pendingCount > 0) {
      return '待出${stats.pendingCount}';
    }
    return null;
  }

  Widget _buildHeader({bool showBadge = true}) => HomeCardHeader(
    icon: Icons.school_outlined,
    title: '成绩',
    badgeText: showBadge ? _badgeText : null,
  );

  Widget _buildEmptyBody({required bool wide, bool showBadge = true}) {
    final message = loading
        ? (wide ? '正在同步成绩…' : '正在同步…')
        : (wide ? '点击同步研究生课程成绩' : '点击查看成绩');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(showBadge: showBadge),
        Expanded(
          child: Center(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMediumBody({bool showBadge = true}) {
    final data = snapshot;
    if (data == null || data.isEmpty) {
      return _buildEmptyBody(wide: false, showBadge: showBadge);
    }
    final stats = data.stats;
    final progress = data.trainingProgress;

    if (stats.gradedCount == 0 && stats.pendingCount > 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(showBadge: showBadge),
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
                      '已选 ${stats.pendingCount} 门课程',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      progress.hasPlanTarget
                          ? '培养要求 ${formatCredits(progress.requiredTotal)} 学分'
                          : '暂未公布成绩',
                      maxLines: 1,
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final avgText = formatScoreAverage(stats.weightedAverage);
    final creditsText = formatCredits(stats.earnedCredits);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(showBadge: showBadge),
        const SizedBox(height: 8),
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: _MetricRow(
                  label: '加权均分',
                  value: avgText,
                  unit: stats.weightedAverage != null ? '分' : null,
                ),
              ),
              Divider(height: 0.6, thickness: 0.6, color: AppColors.lineSoft),
              Expanded(
                child: progress.hasPlanTarget
                    ? _MetricRow(
                        label: '培养学分',
                        value:
                            '${formatCredits(progress.earnedInPlan)}/${formatCredits(progress.requiredTotal)}',
                        unit: '分',
                      )
                    : _MetricRow(
                        label: '已获学分',
                        value: creditsText,
                        unit: '学分',
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWideBody() {
    final data = snapshot;
    if (data == null || data.isEmpty) return _buildEmptyBody(wide: true);
    final stats = data.stats;
    final progress = data.trainingProgress;
    final recent = data.recentForCard(limit: 2);
    final onlyPending = stats.gradedCount == 0 && stats.pendingCount > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(),
        const SizedBox(height: 10),
        Expanded(
          child: Row(
            children: [
              Expanded(
                flex: 4,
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
                          onlyPending ? '修读待出分' : '加权均分',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          onlyPending
                              ? '${stats.pendingCount} 门'
                              : formatScoreAverage(stats.weightedAverage),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 20,
                            height: 1.1,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          progress.hasPlanTarget
                              ? '培养 ${formatCredits(progress.earnedInPlan)}/${formatCredits(progress.requiredTotal)} 学分'
                              : (onlyPending
                                    ? '暂未公布成绩'
                                    : '已获 ${formatCredits(stats.earnedCredits)} 学分'),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.faint,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (progress.hasPlanTarget) ...[
                          const SizedBox(height: 5),
                          SizedBox(
                            width: 96,
                            height: 4,
                            child: _CardProgressBar(
                              earnedRatio: progress.earnedRatio,
                              projectedRatio: progress.projectedRatio,
                              isMet: progress.isFullyCompleted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                width: 0.6,
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                color: AppColors.lineSoft,
              ),
              Expanded(
                flex: 6,
                child: Column(
                  children: [
                    for (var i = 0; i < recent.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 0.6,
                          thickness: 0.6,
                          color: AppColors.lineSoft,
                        ),
                      Expanded(child: _CoursePreviewRow(course: recent[i])),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    required this.label,
    required this.value,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.muted,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (unit != null) ...[
                    const SizedBox(width: 2.5),
                    Text(
                      unit!,
                      maxLines: 1,
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CardProgressBar extends StatelessWidget {
  const _CardProgressBar({
    required this.earnedRatio,
    required this.projectedRatio,
    required this.isMet,
  });

  final double earnedRatio;
  final double projectedRatio;
  final bool isMet;

  @override
  Widget build(BuildContext context) {
    final earned = earnedRatio.clamp(0.0, 1.0);
    final projected = projectedRatio.clamp(earned, 1.0);
    final trackColor = AppColors.isDark
        ? Colors.white.withValues(alpha: 0.14)
        : AppColors.campusBlue.withValues(alpha: 0.12);
    final projectedColor = AppColors.campusBlue.withValues(
      alpha: AppColors.isDark ? 0.35 : 0.28,
    );
    final fillColor = isMet ? const Color(0xFF1E9E63) : AppColors.campusBlue;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: trackColor),
          if (projected > earned)
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: projected,
              child: ColoredBox(color: projectedColor),
            ),
          if (earned > 0)
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: earned,
              child: ColoredBox(color: fillColor),
            ),
        ],
      ),
    );
  }
}

class _CoursePreviewRow extends StatelessWidget {
  const _CoursePreviewRow({required this.course});

  final CourseGrade course;

  @override
  Widget build(BuildContext context) {
    final scoreColor = !course.isGraded
        ? AppColors.faint
        : (course.isPassed ? AppColors.campusBlue : AppColors.nowRed);
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Expanded(
            child: Text(
              course.courseName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            course.isGraded ? course.scoreText : '待出分',
            maxLines: 1,
            style: TextStyle(
              fontSize: course.isGraded ? 13 : 11.5,
              height: 1.2,
              fontWeight: course.isGraded ? FontWeight.w600 : FontWeight.w500,
              color: scoreColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
