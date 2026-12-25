part of '../timetable_page.dart';

class _DayAgenda extends StatefulWidget {
  const _DayAgenda({
    required this.weekStart,
    required this.selectedDate,
    required this.sessions,
    required this.exams,
    required this.days,
    required this.onDateChanged,
    this.onOpenCourse,
    this.onOpenExam,
    this.onEditCourse,
    this.notedCourseIds = const <String>{},
  });

  final DateTime? weekStart;
  final DateTime selectedDate;
  final List<CourseSession> sessions;
  final List<ExamEntry> exams;

  /// 7 个星期标签的显示顺序（1=周一 … 7=周日），由「每周起始日」决定。
  final List<int> days;
  final ValueChanged<DateTime> onDateChanged;
  final void Function(CourseSession session, DateTime date)? onOpenCourse;
  final void Function(ExamEntry exam)? onOpenExam;

  final void Function(CourseSession session, DateTime date)? onEditCourse;
  final Set<String> notedCourseIds;

  @override
  State<_DayAgenda> createState() => _DayAgendaState();
}

class _DayAgendaState extends State<_DayAgenda> {
  bool _forward = true;

  @override
  void didUpdateWidget(covariant _DayAgenda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.selectedDate.isAtSameMomentAs(widget.selectedDate)) {
      _forward = widget.selectedDate.isAfter(oldWidget.selectedDate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isM3 = !AppColors.isDesktop;
    final weekStart = widget.weekStart;
    final selectedDate = widget.selectedDate;
    final sessions = widget.sessions;
    final exams = widget.exams;
    final days = widget.days;
    final onDateChanged = widget.onDateChanged;
    final onOpenCourse = widget.onOpenCourse;
    final onOpenExam = widget.onOpenExam;
    final onEditCourse = widget.onEditCourse;
    final notedCourseIds = widget.notedCourseIds;

    final body = Column(
      key: ValueKey<String>(
        'agenda-${selectedDate.year}-${selectedDate.month}-${selectedDate.day}',
      ),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (exams.isNotEmpty) ...[
          for (final exam in exams) ...[
            _ExamCard(
              exam: exam,
              onTap: onOpenExam == null ? null : () => onOpenExam(exam),
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 4),
        ],
        if (sessions.isEmpty && exams.isEmpty)
          isM3
              ? M3SurfaceCard(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(vertical: 46),
                  child: Center(
                    child: Column(
                      children: [
                        const M3IconBadge(
                          icon: Icons.coffee_outlined,
                          size: 46,
                          iconSize: 22,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '这一天没有安排',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.coffee_outlined,
                        color: AppColors.faint,
                        size: 26,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '这一天没有安排',
                        style: TextStyle(color: AppColors.muted, fontSize: 11),
                      ),
                    ],
                  ),
                )
        else
          for (final session in sessions) ...[
            _AgendaCard(
              session: session,
              hasNote:
                  notedCourseIds.contains(courseNameKey(session)) ||
                  notedCourseIds.contains(session.id),
              onTap: onOpenCourse == null
                  ? null
                  : () => onOpenCourse(session, selectedDate),
              onLongPress:
                  onEditCourse == null
                      ? null
                      : () => onEditCourse(session, selectedDate),
              onSecondaryTap:
                  onEditCourse == null
                      ? null
                      : () => onEditCourse(session, selectedDate),
            ),
            const SizedBox(height: 8),
          ],
        const SizedBox(height: 4),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var index = 0; index < days.length; index++) ...[
                _DayChip(
                  label: _weekdays[days[index] - 1],
                  date: weekStart?.add(Duration(days: index)),
                  active: weekStart != null &&
                      _sameDay(weekStart.add(Duration(days: index)), selectedDate),
                  onTap: weekStart == null
                      ? () {}
                      : () => onDateChanged(
                          weekStart.add(Duration(days: index)),
                        ),
                ),
                if (index != days.length - 1) SizedBox(width: isM3 ? 8 : 6),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (isM3)
          SharedAxisSwitcher(forward: _forward, child: body)
        else
          body,
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

class _DayChip extends StatelessWidget {
  const _DayChip({
    required this.label,
    required this.date,
    required this.active,
    required this.onTap,
  });

  final String label;
  final DateTime? date;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!AppColors.isDesktop) {
      final scheme = Theme.of(context).colorScheme;
      return M3Pressable(
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.short4,
            curve: AppMotion.emphasized,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: ShapeDecoration(
              color: active
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: active ? Colors.transparent : scheme.outlineVariant,
                ),
              ),
            ),
            child: Column(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: active
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (date != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _dateLabel(date!),
                    style: TextStyle(
                      color: active
                          ? scheme.onPrimaryContainer.withValues(alpha: 0.85)
                          : scheme.onSurfaceVariant,
                      fontSize: 10,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.campusBlue : AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? AppColors.campusBlue : AppColors.line,
          ),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : AppColors.muted,
                fontSize: 10,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            if (date != null)
              Text(
                _dateLabel(date!),
                style: TextStyle(
                  color: active
                      ? Colors.white.withValues(alpha: 0.8)
                      : AppColors.faint,
                  fontSize: 8,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AgendaCard extends StatelessWidget {
  const _AgendaCard({
    required this.session,
    this.hasNote = false,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final CourseSession session;
  final bool hasNote;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final (_, inkColor) = AppColors.pigmentFor(session.name);
    final card = !AppColors.isDesktop
        ? M3SurfaceCard(
            radius: 16,
            onTap: onTap,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 64,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        PeriodTimes.startLabel(session.startPeriod),
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        PeriodTimes.endLabel(session.endPeriod),
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 4,
                  height: 38,
                  decoration: ShapeDecoration(
                    color: inkColor,
                    shape: const StadiumBorder(),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.name,
                        softWrap: true,
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 15,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          '第${session.startPeriod}-${session.endPeriod}节',
                          if (session.room.trim().isNotEmpty)
                            session.room.trim(),
                          if (session.teacher.trim().isNotEmpty)
                            session.teacher.trim(),
                        ].join(' · '),
                        softWrap: true,
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 11.5,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        : Container(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 开始 / 结束时间分两行，去掉中间的横杠，避免 78 宽里
                // 折成「08:30-」/「09:15」的难读断行。
                Text(
                  PeriodTimes.startLabel(session.startPeriod),
                  style: TextStyle(
                    color: inkColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  PeriodTimes.endLabel(session.endPeriod),
                  style: TextStyle(
                    color: inkColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${session.startPeriod}-${session.endPeriod} 节',
                  style: TextStyle(color: AppColors.faint, fontSize: 8),
                ),
              ],
            ),
          ),
          Container(
            width: 2,
            height: 38,
            color: inkColor.withValues(alpha: 0.28),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.name,
                  softWrap: true,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 14.5,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (session.room.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    session.room,
                    softWrap: true,
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: 10,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        children: [
          card,
          if (hasNote)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: inkColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
