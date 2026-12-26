import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/miuix_widgets.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/secondary_page_title.dart';
import '../../core/auth/auth_session.dart';
import '../../core/models/grade_models.dart';
import '../../core/network/yjs_grades_client.dart';
import 'grades_feed.dart';

enum _GradeStatusFilter { all, graded, pending }

/// 研究生课程成绩页。
///
/// [onBack] 非空时作为首页或桌面侧栏内嵌二级页渲染；
/// 为空时作为独立 `Scaffold` 页面渲染（方便独立路由与测试）。
class GradesPage extends StatefulWidget {
  const GradesPage({
    super.key,
    required this.session,
    this.feed,
    this.initialSnapshot,
    this.autoRefresh = true,
    this.onBack,
  });

  final AuthSession session;
  final GradesFeed? feed;
  final GradesSnapshot? initialSnapshot;
  final bool autoRefresh;
  final VoidCallback? onBack;

  @override
  State<GradesPage> createState() => _GradesPageState();
}

class _GradesPageState extends State<GradesPage> {
  late final GradesFeed _feed = widget.feed ?? GradesFeed(widget.session);
  final _searchController = TextEditingController();

  GradesSnapshot? _snapshot;
  bool _loading = false;
  bool _hydrated = false;
  String? _error;

  String? _selectedTermCode;
  _GradeStatusFilter _statusFilter = _GradeStatusFilter.all;
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialSnapshot != null) {
      _snapshot = widget.initialSnapshot;
      _hydrated = true;
    } else {
      unawaited(_bootstrap());
    }
    if (widget.autoRefresh) {
      unawaited(_refresh(silentIfCached: true));
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final cached = await _feed.readCached();
    if (!mounted) return;
    setState(() {
      _snapshot ??= cached;
      _hydrated = true;
    });
  }

  Future<void> _refresh({bool silentIfCached = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      if (!silentIfCached || _snapshot == null) _error = null;
    });
    try {
      final latest = await _feed.refresh();
      if (!mounted) return;
      setState(() {
        _snapshot = latest;
        _hydrated = true;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _hydrated = true;
        _error = _friendlyError(error);
      });
    }
  }

  String _friendlyError(Object error) {
    if (error is GradesQueryException) return error.message;
    final text = error.toString().trim();
    if (text.contains('SocketException') ||
        text.contains('Connection') ||
        text.contains('timeout') ||
        text.contains('timed out')) {
      return '无法连接研究生教务系统，请检查校园网或 VPN';
    }
    return text.isEmpty ? '成绩刷新失败，请稍后重试' : text;
  }

  String _formatUpdatedAt(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  CourseGradeStatus? get _statusFilterValue => switch (_statusFilter) {
    _GradeStatusFilter.all => null,
    _GradeStatusFilter.graded => CourseGradeStatus.graded,
    _GradeStatusFilter.pending => CourseGradeStatus.pending,
  };

  void _openDetail(CourseGrade course) {
    if (AppColors.isDesktop) {
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => _GradeDetailDialog(course: course),
        ),
      );
      return;
    }
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => _GradeDetailSheet(course: course),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final refreshButton = SizedBox(
      width: 40,
      height: 40,
      child: _loading
          ? const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : IconButton(
              tooltip: '刷新成绩',
              onPressed: () => unawaited(_refresh()),
              icon: const Icon(Icons.refresh_rounded),
            ),
    );

    final body = _buildBody(context);

    if (widget.onBack != null) {
      return Column(
        children: [
          SecondaryPageHeader(
            title: '课程成绩',
            onBack: widget.onBack,
            actions: [refreshButton],
          ),
          if (AppColors.isDesktop) Divider(height: 1, color: AppColors.line),
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: AppColors.ink,
        title: const SecondaryPageTitle('课程成绩'),
        actions: [Padding(padding: const EdgeInsets.only(right: 8), child: refreshButton)],
      ),
      body: body,
    );
  }

  Widget _buildBody(BuildContext context) {
    final snapshot = _snapshot;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    if (!_hydrated && snapshot == null && _loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (snapshot == null) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 48, 20, 24 + bottomInset),
          children: [
            _EmptyStateCard(
              loading: _loading,
              error: _error,
              onRetry: () => unawaited(_refresh()),
            ),
          ],
        ),
      );
    }

    final termGroups = snapshot.termGroups;
    final activeTerm = termGroups.any((g) => g.termCode == _selectedTermCode)
        ? _selectedTermCode
        : null;
    final activeStats = snapshot.statsForTerm(activeTerm);
    final filteredCourses = snapshot.coursesFor(
      termCode: activeTerm,
      status: _statusFilterValue,
      query: _query,
    );

    final visibleGroups = <GradeTermGroup>[];
    final groupedMap = <String, List<CourseGrade>>{};
    for (final course in filteredCourses) {
      final key = course.termCode.trim().isNotEmpty
          ? course.termCode.trim()
          : course.displayTermName;
      groupedMap.putIfAbsent(key, () => <CourseGrade>[]).add(course);
    }
    final groupKeys = groupedMap.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final key in groupKeys) {
      final list = groupedMap[key]!;
      visibleGroups.add(
        GradeTermGroup(
          termCode: list.first.termCode.trim().isNotEmpty
              ? list.first.termCode.trim()
              : key,
          termName: list.first.displayTermName,
          shortTermName: list.first.shortTermName,
          courses: list,
          stats: GradeStatistics.compute(list),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + bottomInset),
            children: [
              if (_error != null) ...[
                _ErrorBanner(
                  message: _error!,
                  onRetry: () => unawaited(_refresh()),
                ),
                const SizedBox(height: 12),
              ],
              _SummaryCard(
                stats: activeStats,
                updatedLabel: '更新于 ${_formatUpdatedAt(snapshot.updatedAt)}',
                termLabel: activeTerm == null
                    ? '全部学期'
                    : termGroups
                          .firstWhere((g) => g.termCode == activeTerm)
                          .shortTermName,
              ),
              if (termGroups.isNotEmpty) ...[
                const SizedBox(height: 14),
                _TermChipBar(
                  groups: termGroups,
                  selectedTermCode: activeTerm,
                  onSelected: (code) =>
                      setState(() => _selectedTermCode = code),
                ),
              ],
              const SizedBox(height: 12),
              _FilterToolbar(
                status: _statusFilter,
                onStatusChanged: (next) =>
                    setState(() => _statusFilter = next),
                controller: _searchController,
                onQueryChanged: (text) => setState(() => _query = text),
              ),
              const SizedBox(height: 14),
              if (visibleGroups.isEmpty)
                _NoMatchCard(
                  hasFilter:
                      _query.trim().isNotEmpty ||
                      _statusFilter != _GradeStatusFilter.all,
                  isEmptySnapshot: snapshot.isEmpty,
                  onClearFilter: () {
                    _searchController.clear();
                    setState(() {
                      _query = '';
                      _statusFilter = _GradeStatusFilter.all;
                    });
                  },
                )
              else
                for (var i = 0; i < visibleGroups.length; i++) ...[
                  if (i > 0) const SizedBox(height: 16),
                  _TermSection(
                    group: visibleGroups[i],
                    onSelectCourse: _openDetail,
                  ),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.stats,
    required this.updatedLabel,
    required this.termLabel,
  });

  final GradeStatistics stats;
  final String updatedLabel;
  final String termLabel;

  @override
  Widget build(BuildContext context) {
    final isDesktop = AppColors.isDesktop;
    final avgSub = stats.weightedGpa != null
        ? '平均绩点 ${formatGpa(stats.weightedGpa)}'
        : '百分制加权';
    final creditSub = stats.selectedCredits > stats.earnedCredits
        ? '已选 ${formatCredits(stats.selectedCredits)} 学分'
        : '已全部取得';
    final countSub = stats.failedCount > 0
        ? '未通过 ${stats.failedCount} 门'
        : (stats.pendingCount > 0 ? '待出分 ${stats.pendingCount} 门' : '均已出分');
    final countSubColor = stats.failedCount > 0
        ? AppColors.nowRed
        : AppColors.muted;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$termLabel · 学业统计',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.muted,
                ),
              ),
            ),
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
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _SummaryMetric(
                label: '加权均分',
                value: formatScoreAverage(stats.weightedAverage),
                unit: stats.weightedAverage != null ? '分' : null,
                subtitle: avgSub,
              ),
            ),
            _VerticalDivider(height: 46),
            Expanded(
              child: _SummaryMetric(
                label: '已获学分',
                value: formatCredits(stats.earnedCredits),
                subtitle: creditSub,
              ),
            ),
            _VerticalDivider(height: 46),
            Expanded(
              child: _SummaryMetric(
                label: '已出成绩',
                value: '${stats.gradedCount}',
                unit: '门',
                subtitle: countSub,
                subtitleColor: countSubColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '仅有效且已出分课程计入均分与已获学分；免修课程仅计入已获学分。',
          style: TextStyle(fontSize: 11, height: 1.35, color: AppColors.faint),
        ),
      ],
    );

    if (!isDesktop) {
      return M3SurfaceCard(
        radius: 20,
        padding: const EdgeInsets.all(18),
        child: content,
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: content,
    );
  }
}

class _VerticalDivider extends StatelessWidget {
  const _VerticalDivider({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: 0.6,
    height: height,
    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    color: AppColors.lineSoft,
  );
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    this.unit,
    required this.subtitle,
    this.subtitleColor,
  });

  final String label;
  final String value;
  final String? unit;
  final String subtitle;
  final Color? subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 22,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (unit != null) ...[
                const SizedBox(width: 3),
                Text(
                  unit!,
                  style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            color: subtitleColor ?? AppColors.faint,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _TermChipBar extends StatelessWidget {
  const _TermChipBar({
    required this.groups,
    required this.selectedTermCode,
    required this.onSelected,
  });

  final List<GradeTermGroup> groups;
  final String? selectedTermCode;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _TermChip(
            label: '全部学期',
            selected: selectedTermCode == null,
            onTap: () => onSelected(null),
          ),
          for (final group in groups) ...[
            const SizedBox(width: 8),
            _TermChip(
              label: group.shortTermName,
              selected: selectedTermCode == group.termCode,
              onTap: () => onSelected(group.termCode),
            ),
          ],
        ],
      ),
    );
  }
}

class _TermChip extends StatelessWidget {
  const _TermChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDesktop = AppColors.isDesktop;
    final scheme = Theme.of(context).colorScheme;
    final bg = isDesktop
        ? (selected ? AppColors.blueWash : AppColors.surface)
        : (selected ? scheme.primaryContainer : AppColors.surface);
    final fg = isDesktop
        ? (selected ? AppColors.campusBlue : AppColors.muted)
        : (selected ? scheme.primary : AppColors.muted);
    final border = isDesktop
        ? Border.all(color: selected ? AppColors.campusBlue : AppColors.line)
        : null;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: border,
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterToolbar extends StatelessWidget {
  const _FilterToolbar({
    required this.status,
    required this.onStatusChanged,
    required this.controller,
    required this.onQueryChanged,
  });

  final _GradeStatusFilter status;
  final ValueChanged<_GradeStatusFilter> onStatusChanged;
  final TextEditingController controller;
  final ValueChanged<String> onQueryChanged;

  @override
  Widget build(BuildContext context) {
    final isDesktop = AppColors.isDesktop;
    final segmented = M3SegmentedPill<_GradeStatusFilter>(
      compact: true,
      height: 34,
      value: status,
      onChanged: onStatusChanged,
      options: const [
        (_GradeStatusFilter.all, '全部'),
        (_GradeStatusFilter.graded, '已出分'),
        (_GradeStatusFilter.pending, '待出分'),
      ],
    );

    final searchField = Container(
      height: 36,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(isDesktop ? 10 : 12),
        border: isDesktop ? Border.all(color: AppColors.line) : null,
      ),
      child: TextField(
        controller: controller,
        onChanged: onQueryChanged,
        style: TextStyle(fontSize: 13, color: AppColors.ink),
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          hintText: '搜索课程 / 教师 / 类别',
          hintStyle: TextStyle(fontSize: 12.5, color: AppColors.faint),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 17,
            color: AppColors.faint,
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空',
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AppColors.faint,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    controller.clear();
                    onQueryChanged('');
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 9,
          ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 520) {
          return Row(
            children: [
              segmented,
              const SizedBox(width: 12),
              Expanded(child: searchField),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            segmented,
            const SizedBox(height: 10),
            searchField,
          ],
        );
      },
    );
  }
}

class _TermSection extends StatelessWidget {
  const _TermSection({
    required this.group,
    required this.onSelectCourse,
  });

  final GradeTermGroup group;
  final ValueChanged<CourseGrade> onSelectCourse;

  @override
  Widget build(BuildContext context) {
    final headerText = group.stats.gradedCount > 0
        ? '${group.termName} · 已获 ${formatCredits(group.stats.earnedCredits)} 学分'
        : '${group.termName} · ${group.stats.totalCount} 门课程';

    final rows = Column(
      children: [
        for (var i = 0; i < group.courses.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Divider(
                height: 0.6,
                thickness: 0.6,
                color: AppColors.lineSoft,
              ),
            ),
          _CourseGradeRow(
            course: group.courses[i],
            onTap: () => onSelectCourse(group.courses[i]),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MiuixSectionTitle(headerText),
        if (!AppColors.isDesktop)
          M3SurfaceCard(radius: 18, child: rows)
        else
          Material(
            color: AppColors.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: AppColors.line),
            ),
            child: rows,
          ),
      ],
    );
  }
}

class _CourseGradeRow extends StatelessWidget {
  const _CourseGradeRow({required this.course, required this.onTap});

  final CourseGrade course;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tags = <(String, Color, Color)>[];
    final labelTag = course.category.isNotEmpty
        ? course.category
        : course.nature;
    if (labelTag.isNotEmpty) {
      tags.add((
        labelTag,
        AppColors.isDesktop ? AppColors.blueWash : scheme.primaryContainer,
        AppColors.campusBlue,
      ));
    }
    if (course.studyMode.contains('重修')) {
      tags.add((
        '重修',
        AppColors.nowRed.withValues(alpha: 0.12),
        AppColors.nowRed,
      ));
    }
    if (course.isExemption) {
      tags.add((
        '免修',
        scheme.surfaceContainerHigh,
        AppColors.muted,
      ));
    }
    if (!course.isEffective) {
      tags.add((
        '无效',
        scheme.surfaceContainerHigh,
        AppColors.faint,
      ));
    }

    final metaParts = <String>[
      if (course.credits != null) '${formatCredits(course.credits!)} 学分',
      if (course.teacher.isNotEmpty) course.teacher,
    ];

    final scoreColor = !course.isGraded
        ? AppColors.muted
        : (!course.isEffective
              ? AppColors.faint
              : (course.isPassed ? AppColors.campusBlue : AppColors.nowRed));

    String? subScore;
    if (course.isGraded) {
      if (course.gradePoint != null && !course.isExemption) {
        subScore = '绩点 ${formatGpa(course.gradePoint)}';
      } else if (course.numericScore == null &&
          course.equivalentScore != null &&
          !course.isExemption) {
        subScore = '折算 ${formatCredits(course.equivalentScore!)}';
      } else if (!course.isPassed) {
        subScore = '未通过';
      }
    }

    return InkWell(
      onTap: onTap,
      hoverColor: AppColors.isDesktop ? AppColors.blueWash : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    course.courseName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  if (tags.isNotEmpty || metaParts.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final (label, bg, fg) in tags)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: bg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.1,
                                fontWeight: FontWeight.w600,
                                color: fg,
                              ),
                            ),
                          ),
                        if (metaParts.isNotEmpty)
                          Text(
                            metaParts.join(' · '),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (course.isGraded)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    course.scoreText,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 18,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      color: scoreColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (subScore != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subScore,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11,
                        color: course.isPassed
                            ? AppColors.muted
                            : AppColors.nowRed,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  '待出分',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.muted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(AppColors.isDesktop ? 12 : 14),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: AppColors.nowRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onErrorContainer,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          error != null ? Icons.wifi_off_rounded : Icons.school_outlined,
          size: 36,
          color: AppColors.faint,
        ),
        const SizedBox(height: 12),
        Text(
          loading ? '正在从研究生教务系统同步成绩…' : (error ?? '暂无课程成绩记录'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '需连接校园网或 VPN 后同步新研究生教务系统数据',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: loading ? null : onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(loading ? '同步中…' : '立即同步'),
        ),
      ],
    );

    if (!AppColors.isDesktop) {
      return M3SurfaceCard(
        radius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: child,
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: child,
    );
  }
}

class _NoMatchCard extends StatelessWidget {
  const _NoMatchCard({
    required this.hasFilter,
    required this.isEmptySnapshot,
    required this.onClearFilter,
  });

  final bool hasFilter;
  final bool isEmptySnapshot;
  final VoidCallback onClearFilter;

  @override
  Widget build(BuildContext context) {
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isEmptySnapshot ? '当前暂无已出分或已选课程记录' : '没有符合筛选条件的课程',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: AppColors.muted,
          ),
        ),
        if (hasFilter) ...[
          const SizedBox(height: 8),
          TextButton(onPressed: onClearFilter, child: const Text('重置筛选')),
        ],
      ],
    );
    if (!AppColors.isDesktop) {
      return M3SurfaceCard(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Center(child: child),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Center(child: child),
    );
  }
}

List<(String, String)> _detailFields(CourseGrade course) => [
  if (course.courseCode.isNotEmpty) ('课程代码', course.courseCode),
  ('学年学期', course.displayTermName),
  ('成绩状态', course.isGraded ? '已出分' : '已选待出分'),
  if (course.isGraded) ('总成绩', course.scoreText),
  if (course.isGraded &&
      course.numericScore == null &&
      course.equivalentScore != null)
    ('折算百分制', formatCredits(course.equivalentScore!)),
  if (course.isGraded && course.gradePoint != null)
    ('课程绩点', formatGpa(course.gradePoint)),
  if (course.isGraded) ('是否及格', course.isPassed ? '及格' : '未通过'),
  if (course.isGraded) ('成绩有效性', course.isEffective ? '有效' : '无效'),
  if (course.scoreSystem.isNotEmpty) ('成绩分制', course.scoreSystem),
  if (course.credits != null) ('学分', formatCredits(course.credits!)),
  if (course.hours != null) ('学时', formatCredits(course.hours!)),
  if (course.category.isNotEmpty) ('课程类别', course.category),
  if (course.nature.isNotEmpty) ('课程性质', course.nature),
  if (course.studyMode.isNotEmpty) ('修读方式', course.studyMode),
  if (course.examType.isNotEmpty) ('考核方式', course.examType),
  if (course.teacher.isNotEmpty) ('任课教师', course.teacher),
  if (course.publishedAt.isNotEmpty) ('发布日期', course.publishedAt),
  if (course.remark.isNotEmpty) ('备注', course.remark),
];

class _GradeDetailSheet extends StatelessWidget {
  const _GradeDetailSheet({required this.course});

  final CourseGrade course;

  @override
  Widget build(BuildContext context) {
    final fields = _detailFields(course);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                course.courseName,
                style: TextStyle(
                  fontSize: 18,
                  height: 1.28,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < fields.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 0.6,
                            thickness: 0.6,
                            color: AppColors.lineSoft,
                          ),
                        _DetailRow(label: fields[i].$1, value: fields[i].$2),
                      ],
                    ],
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

class _GradeDetailDialog extends StatelessWidget {
  const _GradeDetailDialog({required this.course});

  final CourseGrade course;

  @override
  Widget build(BuildContext context) {
    final fields = _detailFields(course);
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      course.courseName,
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Divider(height: 1, color: AppColors.lineSoft),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < fields.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 0.6,
                            thickness: 0.6,
                            color: AppColors.lineSoft,
                          ),
                        _DetailRow(label: fields[i].$1, value: fields[i].$2),
                      ],
                    ],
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

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.muted,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
