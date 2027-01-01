import '../../core/settings/app_settings.dart';
import 'timetable_models.dart';

/// Pure, UI-free view over a [TimetableData] snapshot.
///
/// 底层逻辑周固定为「周日～周六」（周日是一周的第一天）。
/// [weekStartSetting]（周一 / 周日）只控制课表显示页的起始星期：
/// - 选周日：显示页就是周日～周六（与逻辑周完全重合）；
/// - 选周一：显示页从该逻辑周的周一开始、到下一逻辑周的周日结束，
///   7 列日期连续递增，最后一列周日属于下一逻辑周。
///
/// 每个格子的课程与考试都按该格的真实日期读取；课程数据里
/// [CourseSession.day] 恒为 1=周一 … 7=周日。
class TimetableSchedule {
  TimetableSchedule(this.data, {this.weekStartSetting = WeekStart.sunday});

  final TimetableData data;
  final _weekSessions = <int, List<CourseSession>>{};
  final _dateSessions = <DateTime, List<CourseSession>>{};
  final _dateExams = <DateTime, List<ExamEntry>>{};
  late final List<ExamEntry> allExams = List<ExamEntry>.unmodifiable(
    data.exams.toList()..sort(examOrder),
  );

  /// 显示页的起始星期（周一 / 周日），不改变逻辑周的日期边界。
  final WeekStart weekStartSetting;

  /// [date] 在软件逻辑（周日起算）下所属的 [CourseSession.weeks] 周次。
  int logicWeekOf(DateTime date) => data.weekFor(date);

  /// [date] 所在逻辑周（周日～周六）的周日（逻辑周第一天）。
  static DateTime logicWeekStartOf(DateTime date) =>
      TimetableData.sundayOf(date);

  int nowWeek([DateTime? now]) => data.weekFor(now ?? DateTime.now());

  /// 未截断的原始周次；[data.termStartDate] 缺失时返回 null。
  int? rawWeekOf(DateTime date) => data.termStartDate == null
      ? null
      : TimetableData.weekOfDate(date, data.termStartDate);

  /// [date] 是否落在当前学期的有效教学周（1..[TimetableData.weekLimit]）内。
  bool isDateInTerm(DateTime date) {
    final start = data.termStartDate;
    if (start == null) return data.currentWeek > 0;
    final week = TimetableData.weekOfDate(date, start);
    return week >= 1 && week <= data.weekLimit;
  }

  /// 若 [now] 处于当前学期的教学周内返回周次，寒暑假/非教学周返回 null。
  int? activeNowWeek([DateTime? now]) {
    final d = now ?? DateTime.now();
    final start = data.termStartDate;
    if (start != null) {
      final week = TimetableData.weekOfDate(d, start);
      return (week >= 1 && week <= data.weekLimit) ? week : null;
    }
    return (data.currentWeek >= 1 && data.currentWeek <= data.weekLimit)
        ? data.currentWeek
        : null;
  }

  /// 返回显示页中窗口包含 [date] 的页周（周一显示页的周日归属上一页）。
  ///
  /// 逻辑周固定周日～周六，周日属于逻辑周 N；但周一起始的显示页 N 从该逻辑周
  /// 周一（次日）开始，不包含该周日，包含它的显示页是 N-1（最后一列周日）。
  int displayWeekFor(DateTime date) {
    final logicWeek = data.weekFor(date);
    if (weekStartSetting == WeekStart.monday &&
        date.weekday == DateTime.sunday) {
      return (logicWeek - 1).clamp(1, data.weekLimit);
    }
    return logicWeek;
  }

  DateTime? get _baseSunday {
    final start = data.termStartDate ?? _inferTermStartFromCurrentWeek();
    if (start == null) return null;
    return TimetableData.sundayOf(start);
  }

  /// 逻辑周 [week] 的周日（该逻辑周第一天）日期，或 null（term start 未知）。
  DateTime? logicWeekStartFor(int week) {
    final base = _baseSunday;
    if (base == null) return null;
    return base.add(Duration(days: (week - 1) * 7));
  }

  /// 显示页 [pageWeek] 窗口的第一天日期：
  /// 周日起始为逻辑周周日，周一起始为逻辑周周一（日期向后推 1 天）。
  DateTime? weekStartFor(int pageWeek) {
    final sunday = logicWeekStartFor(pageWeek);
    if (sunday == null) return null;
    return weekStartSetting == WeekStart.sunday
        ? sunday
        : sunday.add(const Duration(days: 1));
  }

  DateTime? get weekStart => weekStartFor(data.currentWeek);

  bool isWeekToday(int week, {DateTime? now}) => nowWeek(now) == week;

  /// 逻辑周 [week] 内星期 [day]（1=周一 … 7=周日）对应的真实日期。
  /// 逻辑周为周日～周六：周日偏移 0（本周第一天），周一偏移 1，…，周六偏移 6。
  DateTime? dateForWeekDay(int week, int day) {
    final start = logicWeekStartFor(week);
    if (start == null || day < 1 || day > 7) return null;
    return start.add(Duration(days: day % 7));
  }

  /// 显示页 [pageWeek] 窗口内的所有日期（连续 7 天，升序）。
  List<DateTime> datesForPage(int pageWeek) {
    final start = weekStartFor(pageWeek);
    if (start == null) return const [];
    return List.unmodifiable([
      for (var i = 0; i < 7; i++) start.add(Duration(days: i)),
    ]);
  }

  List<CourseSession> weekSessions(int week) =>
      _weekSessions.putIfAbsent(week, () => data.forWeek(week));

  /// 具体某一天 [date] 的课程（按这一天所属的逻辑周过滤 `weeks`）。
  ///
  /// 寒暑假/学期外日期（未截断周次 `< 1` 或 `> weekLimit`）直接返回空列表，
  /// 避免把第 1 周或末周课程误显示为假期当天的课程。
  List<CourseSession> sessionsOnDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final start = data.termStartDate;
    int week;
    if (start != null) {
      week = TimetableData.weekOfDate(day, start);
      if (week < 1 || week > data.weekLimit) return const <CourseSession>[];
    } else {
      if (data.currentWeek < 1) return const <CourseSession>[];
      week = data.currentWeek.clamp(1, data.weekLimit);
    }
    return _dateSessions.putIfAbsent(
      day,
      () => List.unmodifiable(data.forDay(day.weekday, week)),
    );
  }

  /// 具体某一天 [date] 的考试。
  List<ExamEntry> examsOnDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return _dateExams.putIfAbsent(
      day,
      () => List.unmodifiable(data.examsOn(day).toList()..sort(examOrder)),
    );
  }

  List<CourseSession> daySessions(int day, int week) =>
      _weekSessions.putIfAbsent(week, () => data.forWeek(week));

  List<ExamEntry> dayExams(int day, int week) {
    final date = dateForWeekDay(week, day);
    if (date == null) return const [];
    return examsOnDate(date);
  }

  /// 逻辑上属于 [week] 这一逻辑周（周日～周六）的全部考试。
  List<ExamEntry> examsForLogicWeek(int week) {
    final start = logicWeekStartFor(week);
    if (start == null) return const [];
    final end = start.add(const Duration(days: 7));
    return List.unmodifiable(
      allExams.where(
        (exam) => !exam.date.isBefore(start) && exam.date.isBefore(end),
      ),
    );
  }

  /// 显示页 [pageWeek] 窗口内出现的全部考试（按日期升序）。
  List<ExamEntry> examsForPage(int pageWeek) {
    final start = weekStartFor(pageWeek);
    if (start == null) return const [];
    final end = start.add(const Duration(days: 7));
    return List.unmodifiable(
      allExams.where(
        (exam) => !exam.date.isBefore(start) && exam.date.isBefore(end),
      ),
    );
  }

  /// The next class after [now]: still upcoming today, later in the current
  /// logic week, or in the next logic week (prefixed with `下`).
  ///
  /// 假期/非教学周自动跳过，不把学期外日期误算作有课。
  (CourseSession, String)? nextSession({DateTime? now}) {
    final start = data.termStartDate;
    if (start == null && data.currentWeek <= 0) return null;
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    final minutesNow = clock.hour * 60 + clock.minute;
    final todayRawWeek = start == null
        ? null
        : TimetableData.weekOfDate(today, start);
    for (var offset = 0; offset < 14; offset++) {
      final date = today.add(Duration(days: offset));
      final int weekForDay;
      if (start != null) {
        final rawWeek = TimetableData.weekOfDate(date, start);
        if (rawWeek < 1 || rawWeek > data.weekLimit) continue;
        weekForDay = rawWeek;
      } else {
        weekForDay = data.currentWeek.clamp(1, data.weekLimit);
      }
      final sessions = data.forDay(date.weekday, weekForDay).toList()
        ..sort((a, b) => a.startPeriod.compareTo(b.startPeriod));
      for (final session in sessions) {
        if (offset > 0 ||
            PeriodTimes.startMinutes(session.startPeriod) > minutesNow) {
          final isNextWeek = todayRawWeek != null && todayRawWeek >= 1
              ? weekForDay > todayRawWeek
              : false;
          return (session, isNextWeek ? '下' : '');
        }
      }
    }
    return null;
  }

  static int sessionOrder(CourseSession a, CourseSession b) {
    final byDay = a.day.compareTo(b.day);
    if (byDay != 0) return byDay;
    return a.startPeriod.compareTo(b.startPeriod);
  }

  static int examOrder(ExamEntry a, ExamEntry b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    final aStart = PeriodTimes.parseTime(a.startTime) ?? 0;
    final bStart = PeriodTimes.parseTime(b.startTime) ?? 0;
    return aStart.compareTo(bStart);
  }

  DateTime? _inferTermStartFromCurrentWeek() {
    final week = data.currentWeek;
    if (week <= 0 || week > 40) return null;
    return TimetableData.sundayOf(DateTime.now())
        .subtract(Duration(days: (week - 1) * 7));
  }
}
