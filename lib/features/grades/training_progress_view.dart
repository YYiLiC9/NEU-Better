import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/miuix_widgets.dart';
import '../../core/models/grade_models.dart';

const _successGreen = Color(0xFF1E9E63);
const _warningAmber = Color(0xFFD9822B);

/// 研究生培养进度视图（内嵌于「成绩与培养」页的「培养进度」分段）。
class TrainingProgressView extends StatelessWidget {
  const TrainingProgressView({
    super.key,
    required this.snapshot,
    required this.updatedLabel,
    required this.onSelectCourse,
    required this.onRefresh,
    this.loading = false,
  });

  final GradesSnapshot snapshot;
  final String updatedLabel;
  final ValueChanged<CourseGrade> onSelectCourse;
  final VoidCallback onRefresh;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final summary = snapshot.trainingProgress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OverviewCard(
          summary: summary,
          updatedLabel: updatedLabel,
          onRefresh: onRefresh,
          loading: loading,
        ),
        const SizedBox(height: 16),
        if (summary.sections.isEmpty)
          M3SurfaceCard(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            child: Center(
              child: Text(
                '暂无课程或培养方案记录',
                style: TextStyle(fontSize: 13.5, color: AppColors.muted),
              ),
            ),
          )
        else ...[
          MiuixSectionTitle(
            summary.hasPlan ? '课程类别要求与修读进度' : '按课程类别汇总',
          ),
          for (var i = 0; i < summary.sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _TrainingCategoryCard(
              section: summary.sections[i],
              initiallyExpanded:
                  i < 3 &&
                  (summary.sections[i].passedCourses.isNotEmpty ||
                      summary.sections[i].pendingCourses.isNotEmpty),
              onSelectCourse: onSelectCourse,
            ),
          ],
        ],
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.summary,
    required this.updatedLabel,
    required this.onRefresh,
    required this.loading,
  });

  final TrainingProgressSummary summary;
  final String updatedLabel;
  final VoidCallback onRefresh;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final info = summary.info;
    final title = (summary.hasPlan && info.planName.isNotEmpty)
        ? info.planName
        : (summary.hasPlanTarget ? '培养方案学分进度' : '课程类别学分汇总');
    final metaParts = <String>[
      if (info.college.isNotEmpty) info.college,
      if (info.major.isNotEmpty) info.major,
      if (info.degreeLevel.isNotEmpty) info.degreeLevel,
      if (info.grade.isNotEmpty) info.grade,
    ];
    final hasTarget = summary.hasPlanTarget;
    final percentText = hasTarget
        ? (summary.isFullyCompleted
              ? '已达标'
              : '${(summary.earnedRatio * 100).round()}%')
        : null;

    return M3SurfaceCard(
      radius: 20,
      padding: EdgeInsets.all(AppColors.isDesktop ? 20 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.28,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        if (info.auditStatus.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          _StatusPill(
                            label: info.auditStatus,
                            color: info.auditStatus.contains('通过')
                                ? _successGreen
                                : AppColors.campusBlue,
                          ),
                        ],
                      ],
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        metaParts.join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                updatedLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.faint,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (hasTarget) ...[
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '已获 ${formatCredits(summary.earnedInPlan)}',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  ' / ${formatCredits(summary.requiredTotal)} 学分',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                if (percentText != null)
                  _StatusPill(
                    label: percentText,
                    color: summary.isFullyCompleted
                        ? _successGreen
                        : AppColors.campusBlue,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _LayeredProgressBar(
              earnedRatio: summary.earnedRatio,
              projectedRatio: summary.projectedRatio,
              height: 8,
              isMet: summary.isFullyCompleted,
            ),
            if (summary.pendingInPlan > 0) ...[
              const SizedBox(height: 6),
              Text(
                '浅色进度含修读待出分 ${formatCredits(summary.pendingInPlan)} 学分',
                style: TextStyle(fontSize: 11, color: AppColors.faint),
              ),
            ],
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _OverviewMetric(
                  label: hasTarget ? '方案内已获' : '已获学分',
                  value: formatCredits(summary.earnedInPlan),
                  unit: '分',
                  subtitle: '${summary.passedCourseCount} 门已通过',
                ),
              ),
              _MetricDivider(),
              Expanded(
                child: _OverviewMetric(
                  label: '修读待出',
                  value: formatCredits(summary.pendingInPlan),
                  unit: '分',
                  subtitle: '${summary.pendingCourseCount} 门进行中',
                ),
              ),
              _MetricDivider(),
              Expanded(
                child: hasTarget
                    ? _OverviewMetric(
                        label: '还差学分',
                        value: formatCredits(summary.remainingCredits),
                        unit: '分',
                        subtitle: summary.remainingCredits <= 0
                            ? (summary.isFullyCompleted
                                  ? '总学分已满'
                                  : (summary.deficitSections.isEmpty
                                        ? '已选满待出分'
                                        : '分类待补选'))
                            : '已含修读中',
                      )
                    : _OverviewMetric(
                        label: '课程类别',
                        value: '${summary.sections.length}',
                        unit: '类',
                        subtitle: '本地汇总',
                      ),
              ),
            ],
          ),
          if (hasTarget &&
              summary.remainingCredits <= 0 &&
              summary.deficitSections.isNotEmpty) ...[
            const SizedBox(height: 14),
            _NoticeBox(
              icon: Icons.warning_amber_rounded,
              color: _warningAmber,
              text:
                  '总学分已选满，但以下分类还需选课：'
                  '${summary.deficitSections.map((d) => '${d.title}差 ${formatCredits(d.remainingCredits)} 分').join('、')}',
            ),
          ],
          if (summary.outOfPlanEarned > 0 || summary.outOfPlanPending > 0) ...[
            const SizedBox(height: 12),
            Text(
              '另有方案外已获 ${formatCredits(summary.outOfPlanEarned)} 学分'
              '${summary.outOfPlanPending > 0 ? '、待出分 ${formatCredits(summary.outOfPlanPending)} 学分' : ''}'
              '，不计入培养方案要求。',
              style: TextStyle(fontSize: 11.5, height: 1.35, color: AppColors.muted),
            ),
          ],
          if (!summary.hasPlan) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
              decoration: BoxDecoration(
                color: AppColors.blueWash,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: AppColors.campusBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '暂未获取到培养方案学分要求，当前按课程类别汇总已修学分。',
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                  ),
                  TextButton(
                    onPressed: loading ? null : onRefresh,
                    child: Text(loading ? '同步中' : '重试同步'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OverviewMetric extends StatelessWidget {
  const _OverviewMetric({
    required this.label,
    required this.value,
    required this.unit,
    required this.subtitle,
  });

  final String label;
  final String value;
  final String unit;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 2.5),
              Text(
                unit,
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: AppColors.faint),
        ),
      ],
    );
  }
}

class _MetricDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    width: 0.6,
    height: 44,
    margin: const EdgeInsets.symmetric(horizontal: 10),
    color: AppColors.lineSoft,
  );
}

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: AppColors.isDark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: AppColors.isDark ? Colors.white : color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrainingCategoryCard extends StatefulWidget {
  const _TrainingCategoryCard({
    required this.section,
    required this.initiallyExpanded,
    required this.onSelectCourse,
  });

  final TrainingProgressSection section;
  final bool initiallyExpanded;
  final ValueChanged<CourseGrade> onSelectCourse;

  @override
  State<_TrainingCategoryCard> createState() => _TrainingCategoryCardState();
}

class _TrainingCategoryCardState extends State<_TrainingCategoryCard> {
  late bool _expanded = widget.initiallyExpanded;
  bool _showUnstarted = false;

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final hasRequirement = !section.outOfPlan && section.requiredCredits > 0;
    final creditText = hasRequirement
        ? '${formatCredits(section.earnedCredits)}/${formatCredits(section.requiredCredits)} 学分'
        : '${formatCredits(section.earnedCredits)} 学分';

    final (badgeLabel, badgeColor) = section.outOfPlan
        ? ('方案外', AppColors.muted)
        : (section.isMet
              ? ('已达标', _successGreen)
              : (section.willBeMetWithPending
                    ? ('修读中可满', AppColors.campusBlue)
                    : (hasRequirement
                          ? ('还差 ${formatCredits(section.remainingCredits)} 学分', _warningAmber)
                          : (null, AppColors.muted))));

    final hasCourseRows =
        section.passedCourses.isNotEmpty || section.pendingCourses.isNotEmpty;

    return M3SurfaceCard(
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              section.title,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                            if (badgeLabel != null)
                              _StatusPill(
                                label: badgeLabel,
                                color: badgeColor,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        creditText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: section.isMet ? _successGreen : AppColors.ink,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 20,
                        color: AppColors.muted,
                      ),
                    ],
                  ),
                  if (hasRequirement) ...[
                    const SizedBox(height: 10),
                    _LayeredProgressBar(
                      earnedRatio: section.earnedRatio,
                      projectedRatio: section.projectedRatio,
                      height: 6,
                      isMet: section.isMet,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 0.6, thickness: 0.6, color: AppColors.lineSoft),
            if (!hasCourseRows)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(
                  '暂无已修或修读中课程',
                  style: TextStyle(fontSize: 12.5, color: AppColors.faint),
                ),
              )
            else ...[
              for (var i = 0; i < section.passedCourses.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 42,
                    color: AppColors.lineSoft,
                  ),
                _CourseProgressRow(
                  course: section.passedCourses[i],
                  passed: true,
                  onTap: () => widget.onSelectCourse(section.passedCourses[i]),
                ),
              ],
              for (var i = 0; i < section.pendingCourses.length; i++) ...[
                if (i > 0 || section.passedCourses.isNotEmpty)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 42,
                    color: AppColors.lineSoft,
                  ),
                _CourseProgressRow(
                  course: section.pendingCourses[i],
                  passed: false,
                  onTap: () => widget.onSelectCourse(section.pendingCourses[i]),
                ),
              ],
            ],
            if (section.unstartedPlanCourses.isNotEmpty) ...[
              Divider(height: 0.6, thickness: 0.6, color: AppColors.lineSoft),
              InkWell(
                onTap: () => setState(() => _showUnstarted = !_showUnstarted),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _showUnstarted
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: AppColors.campusBlue,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '方案内未修课程（${section.unstartedPlanCourses.length} 门）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.campusBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showUnstarted)
                for (
                  var i = 0;
                  i < section.unstartedPlanCourses.length;
                  i++
                ) ...[
                  if (i > 0)
                    Divider(
                      height: 0.6,
                      thickness: 0.6,
                      indent: 42,
                      color: AppColors.lineSoft,
                    ),
                  _UnstartedCourseRow(course: section.unstartedPlanCourses[i]),
                ],
            ],
          ],
        ],
      ),
    );
  }
}

class _CourseProgressRow extends StatelessWidget {
  const _CourseProgressRow({
    required this.course,
    required this.passed,
    required this.onTap,
  });

  final CourseGrade course;
  final bool passed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final creditLabel = course.credits != null
        ? '${formatCredits(course.credits!)} 学分'
        : null;
    final subParts = <String>[
      ?creditLabel,
      if (course.shortTermName.isNotEmpty) course.shortTermName,
    ];
    return InkWell(
      onTap: onTap,
      hoverColor: AppColors.isDesktop ? AppColors.blueWash : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Icon(
              passed
                  ? Icons.check_circle_rounded
                  : Icons.schedule_rounded,
              size: 18,
              color: passed ? _successGreen : AppColors.campusBlue,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    course.courseName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.ink,
                    ),
                  ),
                  if (subParts.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subParts.join(' · '),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (passed)
              Text(
                course.scoreText,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.campusBlue,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )
            else
              _StatusPill(label: '修读中', color: AppColors.campusBlue),
          ],
        ),
      ),
    );
  }
}

class _UnstartedCourseRow extends StatelessWidget {
  const _UnstartedCourseRow({required this.course});

  final TrainingPlanCourse course;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (course.courseCode.isNotEmpty) course.courseCode,
      if (course.credits > 0) '${formatCredits(course.credits)} 学分',
      if (course.remark.isNotEmpty) course.remark,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.radio_button_unchecked_rounded,
            size: 16,
            color: AppColors.faint,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.courseName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details.join(' · '),
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.faint,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: AppColors.isDark ? 0.24 : 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: AppColors.isDark ? Colors.white : color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _LayeredProgressBar extends StatelessWidget {
  const _LayeredProgressBar({
    required this.earnedRatio,
    required this.projectedRatio,
    required this.height,
    required this.isMet,
  });

  final double earnedRatio;
  final double projectedRatio;
  final double height;
  final bool isMet;

  @override
  Widget build(BuildContext context) {
    final earned = earnedRatio.clamp(0.0, 1.0);
    final projected = projectedRatio.clamp(earned, 1.0);
    final trackColor = AppColors.isDark
        ? Colors.white.withValues(alpha: 0.12)
        : AppColors.campusBlue.withValues(alpha: 0.10);
    final projectedColor = AppColors.campusBlue.withValues(
      alpha: AppColors.isDark ? 0.35 : 0.28,
    );
    final fillColor = isMet ? _successGreen : AppColors.campusBlue;

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            return Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: trackColor),
                if (projected > earned)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: maxWidth * projected,
                      color: projectedColor,
                    ),
                  ),
                if (earned > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: maxWidth * earned,
                      color: fillColor,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
