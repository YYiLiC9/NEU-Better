part of '../timetable_page.dart';

class _DayAgenda extends StatefulWidget {
  const _DayAgenda({
    required this.weekStart,
    required this.selectedDate,
    this.selectedDay = 1,
    required this.sessions,
    required this.exams,
    required this.days,
    required this.onDateChanged,
    this.onDayChanged,
    this.onOpenCourse,
    this.onOpenExam,
    this.onEditCourse,
    this.notedCourseIds = const <String>{},
  });

  final DateTime? weekStart;
  final DateTime selectedDate;
  final int selectedDay;
  final List<CourseSession> sessions;
  final List<ExamEntry> exams;

  /// 7 个星期标签的显示顺序（1=周一 … 7=周日），由「每周起始日」决定。
  final List<int> days;
  final ValueChanged<DateTime> onDateChanged;
  final ValueChanged<int>? onDayChanged;
  final void Function(CourseSession session, DateTime? date)? onOpenCourse;
  final void Function(ExamEntry exam)? onOpenExam;

  final void Function(CourseSession session, DateTime? date)? onEditCourse;
  final Set<String> notedCourseIds;

  @override
  State<_DayAgenda> createState() => _DayAgendaState();
}

class _DayAgendaState extends State<_DayAgenda> {
  bool _forward = true;

  @override
  void didUpdateWidget(covariant _DayAgenda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.weekStart == null && oldWidget.selectedDay != widget.selectedDay) {
      final oldIdx = widget.days.indexOf(oldWidget.selectedDay);
      final newIdx = widget.days.indexOf(widget.selectedDay);
      _forward = newIdx >= oldIdx;
    } else if (!oldWidget.selectedDate.isAtSameMomentAs(widget.selectedDate)) {
      _forward = widget.selectedDate.isAfter(oldWidget.selectedDate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final weekStart = widget.weekStart;
    final selectedDate = widget.selectedDate;
    final selectedDay = widget.selectedDay;
    final sessions = widget.sessions;
    final exams = widget.exams;
    final days = widget.days;
    final onDateChanged = widget.onDateChanged;
    final onDayChanged = widget.onDayChanged;
    final onOpenCourse = widget.onOpenCourse;
    final onOpenExam = widget.onOpenExam;
    final onEditCourse = widget.onEditCourse;
    final notedCourseIds = widget.notedCourseIds;

    final body = Column(
      key: ValueKey<String>(
        weekStart == null
            ? 'agenda-day-$selectedDay'
            : 'agenda-${selectedDate.year}-${selectedDate.month}-${selectedDate.day}',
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
          M3SurfaceCard(
            radius: 18,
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
        else
          for (final session in sessions) ...[
            _AgendaCard(
              session: session,
              hasNote:
                  notedCourseIds.contains(courseNameKey(session)) ||
                  notedCourseIds.contains(session.id),
              onTap: onOpenCourse == null
                  ? null
                  : () => onOpenCourse(
                      session,
                      weekStart == null ? null : selectedDate,
                    ),
              onLongPress: onEditCourse == null
                  ? null
                  : () => onEditCourse(
                      session,
                      weekStart == null ? null : selectedDate,
                    ),
              onSecondaryTap: onEditCourse == null
                  ? null
                  : () => onEditCourse(
                      session,
                      weekStart == null ? null : selectedDate,
                    ),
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
                  active: weekStart == null
                      ? days[index] == selectedDay
                      : _sameDay(
                          weekStart.add(Duration(days: index)),
                          selectedDate,
                        ),
                  onTap: weekStart == null
                      ? () => onDayChanged?.call(days[index])
                      : () => onDateChanged(
                          weekStart.add(Duration(days: index)),
                        ),
                ),
                if (index != days.length - 1) const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        SharedAxisSwitcher(forward: _forward, child: body),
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
    final scheme = Theme.of(context).colorScheme;
    return M3Pressable(
      enabled: !AppColors.isDesktop,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.short4,
          curve: AppMotion.emphasized,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: active ? scheme.primary : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: TextStyle(
                  color: active ? scheme.onPrimary : scheme.onSurface,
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
                        ? scheme.onPrimary.withValues(alpha: 0.85)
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
    final card = M3SurfaceCard(
      radius: 18,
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
                    if (session.room.trim().isNotEmpty) session.room.trim(),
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
