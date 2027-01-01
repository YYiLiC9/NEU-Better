import 'dart:collection';

/// 校区作息：南湖校区上午 08:00 起，浑南校区上午 08:30 起；
/// 下午与晚上两校区完全一致。
enum CampusSchedule {
  nanhu('南湖校区'),
  hunnan('浑南校区');

  const CampusSchedule(this.label);

  final String label;
}

/// Teaching period clock matching the real graduate timetable grid.
///
/// Periods last 45 minutes. The morning has a 20-minute break after period 2
/// and the afternoon after period 6. Lunch sits between periods 4–5 and dinner
/// between 8–9; all other gaps are 10 minutes.
abstract final class PeriodTimes {
  static const firstStartMinutes = 8 * 60 + 30;
  static const periodMinutes = 45;
  static const periodsPerDay = 12;

  /// 南湖校区（上午提前 30 分钟）：
  /// 08:00, 08:55, 10:00, 10:55, 14:00, 14:55, 16:00, 16:55, 18:30,
  /// 19:25, 20:20, 21:15.
  static const List<int> _nanhuStarts = [
    8 * 60,
    8 * 60 + 55,
    10 * 60,
    10 * 60 + 55,
    14 * 60,
    14 * 60 + 55,
    16 * 60,
    16 * 60 + 55,
    18 * 60 + 30,
    19 * 60 + 25,
    20 * 60 + 20,
    21 * 60 + 15,
  ];

  /// 浑南校区：
  /// 08:30, 09:25, 10:30, 11:25, 14:00, 14:55, 16:00, 16:55, 18:30,
  /// 19:25, 20:20, 21:15.
  static const List<int> _hunnanStarts = [
    8 * 60 + 30,
    9 * 60 + 25,
    10 * 60 + 30,
    11 * 60 + 25,
    14 * 60,
    14 * 60 + 55,
    16 * 60,
    16 * 60 + 55,
    18 * 60 + 30,
    19 * 60 + 25,
    20 * 60 + 20,
    21 * 60 + 15,
  ];

  static CampusSchedule _activeCampus = CampusSchedule.hunnan;

  static CampusSchedule get activeCampus => _activeCampus;

  static void setActiveCampus(CampusSchedule campus) {
    _activeCampus = campus;
  }

  static List<int> startsFor(CampusSchedule campus) =>
      campus == CampusSchedule.nanhu ? _nanhuStarts : _hunnanStarts;

  static int firstStartMinutesFor([CampusSchedule? campus]) =>
      startMinutes(1, campus: campus);

  static int startMinutes(int period, {CampusSchedule? campus}) =>
      startsFor(campus ?? _activeCampus)[(period - 1).clamp(0, periodsPerDay - 1)];

  static int endMinutes(int period, {CampusSchedule? campus}) =>
      startMinutes(period, campus: campus) + periodMinutes;

  static String format(int minutes) {
    final normalized = ((minutes % 1440) + 1440) % 1440;
    final h = normalized ~/ 60;
    final m = normalized % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  static String startLabel(int period, {CampusSchedule? campus}) =>
      format(startMinutes(period, campus: campus));

  static String endLabel(int period, {CampusSchedule? campus}) =>
      format(endMinutes(period, campus: campus));

  static String rangeLabel(
    int startPeriod,
    int endPeriod, {
    CampusSchedule? campus,
  }) =>
      '${startLabel(startPeriod, campus: campus)}–'
      '${endLabel(endPeriod, campus: campus)}';

  /// Parses `HH:MM` (or `HHMM`) into minutes since midnight.
  static int? parseTime(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^\s*(\d{1,2})\s*[:：]?\s*(\d{2})?\s*$')
        .firstMatch(raw);
    if (match == null) return null;
    final h = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2) ?? '0') ?? 0;
    if (h == null || h > 24 || m > 59) return null;
    return h * 60 + m;
  }

  /// Vertical offset (in slot units) for a wall-clock minute. Each period is
  /// one slot tall; breaks collapse to the boundary between two slots, so
  /// 10:10 (end of period 2) and 10:30 (start of period 3) both land on 2.0.
  /// This keeps exam cards aligned with the real period grid even though the
  /// breaks are not proportional.
  static double slotOffset(int minutes, {CampusSchedule? campus}) {
    final starts = startsFor(campus ?? _activeCampus);
    if (minutes <= starts.first) {
      return (minutes - starts.first) / periodMinutes;
    }
    for (var index = periodsPerDay - 1; index >= 0; index--) {
      final start = starts[index];
      if (minutes < start) continue;
      final elapsed = minutes - start;
      if (elapsed >= periodMinutes) return (index + 1).toDouble();
      return index + elapsed / periodMinutes;
    }
    return 0;
  }
}

/// One scheduled exam. Exams differ from course sessions: they happen on a
/// concrete date with a wall-clock time, so they are stored separately and
/// rendered with a distinct card style.
class ExamEntry {
  const ExamEntry({
    required this.id,
    required this.name,
    required this.date,
    this.startTime,
    this.endTime,
    this.room = '',
    this.seat = '',
    this.type = '',
  });

  final String id;
  final String name;

  /// The exam date at 00:00 local time.
  final DateTime date;
  final String? startTime;
  final String? endTime;
  final String room;
  final String seat;
  final String type;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'date': _dateKey(date),
    if (startTime != null) 'startTime': startTime,
    if (endTime != null) 'endTime': endTime,
    'room': room,
    'seat': seat,
    'type': type,
  };

  factory ExamEntry.fromJson(Map<String, dynamic> json) {
    return ExamEntry(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名考试',
      date: parseDate(json['date'] as String?) ?? DateTime(1970, 1, 1),
      startTime: json['startTime'] as String?,
      endTime: json['endTime'] as String?,
      room: json['room'] as String? ?? '',
      seat: json['seat'] as String? ?? '',
      type: json['type'] as String? ?? '',
    );
  }

  static String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Parses `yyyy-MM-dd` (with optional trailing time) and anything
  /// [DateTime.tryParse] understands. Public because the import parser uses it.
  static DateTime? parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final value = raw.trim();
    final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(value);
    if (match != null) {
      return DateTime(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
    }
    // The exam list uses display text such as `2026年10月25日 13:50-15:50`.
    final chinese = RegExp(r'^(\d{4})年(\d{1,2})月(\d{1,2})日').firstMatch(value);
    if (chinese != null) {
      return DateTime(
        int.parse(chinese.group(1)!),
        int.parse(chinese.group(2)!),
        int.parse(chinese.group(3)!),
      );
    }
    return DateTime.tryParse(value);
  }
}

/// One scheduled meeting of a course. The source system exposes course
/// arrangements as rows, so a single course may appear in several sessions.
class CourseSession {
  const CourseSession({
    required this.id,
    required this.name,
    required this.teacher,
    required this.room,
    required this.className,
    required this.day,
    required this.startPeriod,
    required this.endPeriod,
    required this.weeks,
    this.campus = '',
  });

  final String id;
  final String name;
  final String teacher;
  final String room;
  final String className;
  final String campus;

  /// ISO weekday: 1 = Monday, 7 = Sunday.
  final int day;
  final int startPeriod;
  final int endPeriod;
  final Set<int> weeks;

  bool isActive(int week) => weeks.contains(week);
  int get span => endPeriod - startPeriod + 1;

  CourseSession copyWith({
    String? id,
    String? name,
    String? teacher,
    String? room,
    String? className,
    String? campus,
    int? day,
    int? startPeriod,
    int? endPeriod,
    Set<int>? weeks,
  }) {
    return CourseSession(
      id: id ?? this.id,
      name: name ?? this.name,
      teacher: teacher ?? this.teacher,
      room: room ?? this.room,
      className: className ?? this.className,
      campus: campus ?? this.campus,
      day: day ?? this.day,
      startPeriod: startPeriod ?? this.startPeriod,
      endPeriod: endPeriod ?? this.endPeriod,
      weeks: weeks ?? this.weeks,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'teacher': teacher,
    'room': room,
    'className': className,
    if (campus.isNotEmpty) 'campus': campus,
    'day': day,
    'startPeriod': startPeriod,
    'endPeriod': endPeriod,
    'weeks': weeks.toList()..sort(),
  };

  factory CourseSession.fromJson(Map<String, dynamic> json) {
    return CourseSession(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名课程',
      teacher: json['teacher'] as String? ?? '',
      room: json['room'] as String? ?? '',
      className: json['className'] as String? ?? '',
      campus: json['campus'] as String? ?? '',
      day: (json['day'] as num?)?.toInt() ?? 1,
      startPeriod: (json['startPeriod'] as num?)?.toInt() ?? 1,
      endPeriod: (json['endPeriod'] as num?)?.toInt() ?? 1,
      weeks: ((json['weeks'] as List?) ?? const [])
          .map((value) => (value as num).toInt())
          .toSet(),
    );
  }
}

/// 学期元数据（来自学校 `kfdxnxqcx.do` 或学期码推算）。
class AcademicTerm {
  const AcademicTerm({
    required this.code,
    required this.name,
    this.isCurrent = false,
  });

  final String code;
  final String name;
  final bool isCurrent;

  static final RegExp _bareCodeRe = RegExp(r'^\d{4}[123]$');
  static final RegExp _seasonTextRe = RegExp(
    r'(\d{4})\s*[-–—]\s*\d{4}\s*(?:学年)?\s*(秋|春|夏)',
  );
  static final RegExp _ordinalTextRe = RegExp(
    r'(\d{4})\s*[-–—]\s*\d{4}\s*(?:学年)?\s*第?\s*([123一二三])\s*学期',
  );
  static final RegExp _dashCodeRe = RegExp(
    r'(\d{4})\s*[-–—]\s*\d{4}\s*[-–—]\s*([123])',
  );

  static bool isValidCode(String raw) => _bareCodeRe.hasMatch(raw.trim());

  /// 将 5 位学期码（如 `'20261'`）格式化为统一展示名（如 `'2026–2027 秋季学期'`）。
  static String formatName(String code) {
    final trimmed = code.trim();
    if (!isValidCode(trimmed)) {
      return trimmed.isEmpty ? '研究生课程表' : trimmed;
    }
    final year = int.parse(trimmed.substring(0, 4));
    final season = switch (trimmed[4]) {
      '1' => '秋季学期',
      '2' => '春季学期',
      '3' => '夏季学期',
      _ => '第${trimmed[4]}学期',
    };
    return '$year–${year + 1} $season';
  }

  /// 从学期码或中文描述文本中提取 5 位学期码（如 `'2026-2027秋季学期'` → `'20261'`）。
  static String? codeFromText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (isValidCode(trimmed)) return trimmed;
    final seasonMatch = _seasonTextRe.firstMatch(trimmed);
    if (seasonMatch != null) {
      final year = seasonMatch.group(1)!;
      final suffix = switch (seasonMatch.group(2)) {
        '秋' => '1',
        '春' => '2',
        '夏' => '3',
        _ => null,
      };
      if (suffix != null) return '$year$suffix';
    }
    final ordinalMatch = _ordinalTextRe.firstMatch(trimmed);
    if (ordinalMatch != null) {
      final year = ordinalMatch.group(1)!;
      final suffix = switch (ordinalMatch.group(2)) {
        '1' || '一' => '1',
        '2' || '二' => '2',
        '3' || '三' => '3',
        _ => null,
      };
      if (suffix != null) return '$year$suffix';
    }
    final dashMatch = _dashCodeRe.firstMatch(trimmed);
    if (dashMatch != null) {
      return '${dashMatch.group(1)!}${dashMatch.group(2)!}';
    }
    return null;
  }

  /// 无法从接口取得当前学期时，按本地自然月兜底推算学期码。
  static String defaultCodeForDate(DateTime date) {
    if (date.month >= 8) return '${date.year}1';
    if (date.month == 1) return '${date.year - 1}1';
    return '${date.year - 1}2';
  }

  /// 从欢迎语（如 `星期五` / `周五`）解析 ISO 星期（1=周一 … 7=周日）。
  static int? weekdayFromWelcome(String words) {
    final match = RegExp(r'(?:星期|周)([一二三四五六日天])').firstMatch(words);
    if (match == null) return null;
    return switch (match.group(1)) {
      '一' => DateTime.monday,
      '二' => DateTime.tuesday,
      '三' => DateTime.wednesday,
      '四' => DateTime.thursday,
      '五' => DateTime.friday,
      '六' => DateTime.saturday,
      '日' || '天' => DateTime.sunday,
      _ => null,
    };
  }

  /// 按学期语义（及可选本地参考日期/星期校验）推算 `M月D日` 所属公历年份。
  ///
  /// 规则：
  /// - 若提供有效 [termCode]：
  ///   - 秋季（`YYYY1`）：7–12 月属 `YYYY`，1–6 月属 `YYYY + 1`（修复元旦跨年早一年 Bug）；
  ///   - 春/夏季（`YYYY2`/`YYYY3`）：全年均属 `YYYY + 1`。
  /// - 否则在 `ref.year - 1 .. ref.year + 1` 中优先匹配 [expectedWeekday]，再选距 [referenceNow] 最近者。
  static int calendarYearForTermMonth({
    required int month,
    int? day,
    String? termCode,
    DateTime? referenceNow,
    int? expectedWeekday,
  }) {
    final code = termCode?.trim() ?? '';
    if (isValidCode(code)) {
      final startYear = int.parse(code.substring(0, 4));
      final season = code[4];
      if (season == '1') {
        return month >= 7 ? startYear : startYear + 1;
      }
      return startYear + 1;
    }

    final ref = referenceNow ?? DateTime.now();
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final safeDay = day ?? 1;
    final candidates = <DateTime>[];
    for (var y = ref.year - 1; y <= ref.year + 1; y++) {
      final candidate = DateTime(y, month, safeDay);
      if (candidate.month == month && candidate.day == safeDay) {
        candidates.add(candidate);
      }
    }
    if (candidates.isEmpty) return ref.year;

    List<DateTime> pool = candidates;
    if (expectedWeekday != null) {
      final matched = candidates
          .where((c) => c.weekday == expectedWeekday)
          .toList();
      if (matched.isNotEmpty) pool = matched;
    }
    pool.sort(
      (a, b) => a
          .difference(refDay)
          .inDays
          .abs()
          .compareTo(b.difference(refDay).inDays.abs()),
    );
    return pool.first.year;
  }

  /// 校对第 1 周起点是否落在该学期的合理开课窗口内。
  static bool isStartDatePlausibleForCode(DateTime startDate, String termCode) {
    final code = termCode.trim();
    if (!isValidCode(code)) return true;
    final y = int.parse(code.substring(0, 4));
    final season = code[4];
    final d = DateTime(startDate.year, startDate.month, startDate.day);
    return switch (season) {
      '1' => !d.isBefore(DateTime(y, 7, 1)) && !d.isAfter(DateTime(y, 11, 30)),
      '2' =>
        !d.isBefore(DateTime(y + 1, 1, 15)) &&
            !d.isAfter(DateTime(y + 1, 5, 31)),
      '3' =>
        !d.isBefore(DateTime(y + 1, 5, 1)) &&
            !d.isAfter(DateTime(y + 1, 9, 30)),
      _ => true,
    };
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    if (isCurrent) 'isCurrent': true,
  };

  factory AcademicTerm.fromJson(Map<String, dynamic> json) {
    final code = '${json['code'] ?? ''}'.trim();
    final rawName = '${json['name'] ?? ''}'.trim();
    return AcademicTerm(
      code: code,
      name: rawName.isEmpty ? formatName(code) : rawName,
      isCurrent: json['isCurrent'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is AcademicTerm && other.code == code);

  @override
  int get hashCode => code.hashCode;
}

class TimetableData {
  const TimetableData({
    required this.termName,
    this.termCode = '',
    required this.totalWeeks,
    required this.sessions,
    this.isSample = false,
    this.currentWeek = 8,
    this.termStartDate,
    this.exams = const [],
    this.availableTerms = const [],
  });

  final String termName;
  final String termCode;
  final int totalWeeks;
  final List<CourseSession> sessions;
  final bool isSample;
  final int currentWeek;

  /// 课表支持的最大周次：课程/考试/手动增删改查均允许到第 20 周。
  static const int maxWeeks = 20;

  /// 合理学期总周次上限：避免异常开学日/跨年考试把总周次撑爆（如 67 周）。
  static const int maxSaneWeeks = 26;

  /// 实际可浏览/可编辑的周次上限，至少覆盖到 [maxWeeks]，不超过 [maxSaneWeeks]。
  int get weekLimit => totalWeeks < maxWeeks
      ? maxWeeks
      : (totalWeeks > maxSaneWeeks ? maxSaneWeeks : totalWeeks);

  /// 可靠学期码：优先使用显式 [termCode]，缺失时从 [termName] 推断。
  String get effectiveTermCode {
    final trimmed = termCode.trim();
    if (AcademicTerm.isValidCode(trimmed)) return trimmed;
    return AcademicTerm.codeFromText(termName) ?? '';
  }

  /// 是否与 [other] 属于同一学期（防止换学期后误沿用旧学期考试）。
  bool isSameTerm(TimetableData other) {
    final a = effectiveTermCode;
    final b = other.effectiveTermCode;
    if (a.isNotEmpty && b.isNotEmpty) return a == b;
    return termName.trim() == other.termName.trim();
  }

  /// 空课表占位：首启动/无缓存时用它，避免显示示例课表。
  static const TimetableData empty = TimetableData(
    termName: '',
    totalWeeks: 16,
    sessions: <CourseSession>[],
    currentWeek: 1,
  );

  /// Sunday (or legacy Monday) of teaching week 1. Used to derive the current
  /// week from the calendar; null keeps the stored [currentWeek] fallback.
  final DateTime? termStartDate;

  final List<ExamEntry> exams;

  /// 学校开放的学期列表（按学期码降序）。
  final List<AcademicTerm> availableTerms;

  TimetableData copyWith({
    String? termName,
    String? termCode,
    int? totalWeeks,
    List<CourseSession>? sessions,
    bool? isSample,
    int? currentWeek,
    DateTime? termStartDate,
    bool clearTermStartDate = false,
    List<ExamEntry>? exams,
    List<AcademicTerm>? availableTerms,
  }) {
    return TimetableData(
      termName: termName ?? this.termName,
      termCode: termCode ?? this.termCode,
      totalWeeks: totalWeeks ?? this.totalWeeks,
      sessions: sessions ?? this.sessions,
      isSample: isSample ?? this.isSample,
      currentWeek: currentWeek ?? this.currentWeek,
      termStartDate: clearTermStartDate
          ? null
          : (termStartDate ?? this.termStartDate),
      exams: exams ?? this.exams,
      availableTerms: availableTerms ?? this.availableTerms,
    );
  }

  /// 判断缓存是否存在已知异常（旧周一开学日、总周次爆表、开学日与学期不符、
  /// 或缓存学期落后于当前自然学期），供启动时自动重同步自愈。
  bool needsSyncHeal({DateTime? now}) {
    if (isSample || sessions.isEmpty) return false;
    if (termStartDate?.weekday == DateTime.monday) return true;
    if (totalWeeks > maxSaneWeeks) return true;
    final code = effectiveTermCode;
    if (termStartDate != null &&
        code.isNotEmpty &&
        !AcademicTerm.isStartDatePlausibleForCode(termStartDate!, code)) {
      return true;
    }
    final expected = AcademicTerm.defaultCodeForDate(now ?? DateTime.now());
    if (code.isNotEmpty && code.compareTo(expected) < 0) return true;
    return false;
  }

  Set<String> get courseIds => sessions.map((session) => session.id).toSet();

  int get courseCount => courseIds.length;

  /// Monday of the week containing [date].
  static DateTime mondayOf(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: date.weekday - 1));
  }

  /// Sunday of the logic week containing [date].
  ///
  /// 软件逻辑上的一周固定为「周日～周六」（周日为一周第一天）。
  static DateTime sundayOf(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: date.weekday % 7));
  }

  /// The unclamped teaching week [date] falls into, using the same logic as
  /// [weekFor]. Returns 0 when [termStartDate] is unknown.
  static int weekOfDate(DateTime date, DateTime? termStartDate) {
    if (termStartDate == null) return 0;
    final diff = sundayOf(date).difference(sundayOf(termStartDate)).inDays;
    return diff ~/ 7 + 1;
  }

  /// Total weeks needed to cover both the course weeks and any exam dates.
  ///
  /// 课程周次可能只到 18 周，而考试排在第 19/20 周；把周次扩到考试/课程
  /// 所在周，才能翻到对应周并参与冲突检测。
  static int effectiveTotalWeeks(
    int baseTotalWeeks,
    Iterable<ExamEntry> exams,
    DateTime? termStartDate, {
    Iterable<CourseSession> sessions = const [],
    int currentWeek = 0,
  }) {
    var total = baseTotalWeeks.clamp(16, maxSaneWeeks);
    for (final session in sessions) {
      for (final week in session.weeks) {
        if (week > total && week <= maxSaneWeeks) total = week;
      }
    }
    if (termStartDate != null) {
      for (final exam in exams) {
        final week = weekOfDate(exam.date, termStartDate);
        if (week >= 1 && week > total && week <= maxSaneWeeks) total = week;
      }
    }
    if (currentWeek >= 1 &&
        currentWeek > total &&
        currentWeek <= maxSaneWeeks) {
      total = currentWeek;
    }
    return total;
  }

  /// Returns a copy whose [totalWeeks] also covers exams, sessions and
  /// [currentWeek], or `this` when the existing value is already sufficient.
  TimetableData withExamWeeksCovered() {
    final effective = effectiveTotalWeeks(
      totalWeeks,
      exams,
      termStartDate,
      sessions: sessions,
      currentWeek: currentWeek,
    );
    if (effective == totalWeeks) return this;
    return copyWith(totalWeeks: effective);
  }

  /// The teaching week [date] falls into, clamped to 1..[weekLimit].
  ///
  /// 固定按周日起算，与界面「每周起始日」的显示顺序无关。
  int weekFor(DateTime date) {
    final start = termStartDate;
    if (start == null) return currentWeek.clamp(1, weekLimit);
    final diff = sundayOf(date).difference(sundayOf(start)).inDays;
    final week = diff ~/ 7 + 1;
    return week.clamp(1, weekLimit);
  }

  List<ExamEntry> examsForWeek(int week) {
    final start = termStartDate;
    if (start == null) return const [];
    final first = sundayOf(start).add(Duration(days: (week - 1) * 7));
    final last = first.add(const Duration(days: 6));
    return UnmodifiableListView(
      exams
          .where(
            (exam) => !exam.date.isBefore(first) && !exam.date.isAfter(last),
          )
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date)),
    );
  }

  List<ExamEntry> examsOn(DateTime date) {
    final key = DateTime(date.year, date.month, date.day);
    return UnmodifiableListView(
      exams.where((exam) {
        final d = exam.date;
        return d.year == key.year && d.month == key.month && d.day == key.day;
      }).toList(),
    );
  }

  List<CourseSession> forWeek(int week) {
    return UnmodifiableListView(
      sessions.where((session) => session.isActive(week)).toList()
        ..sort((a, b) {
          if (a.day != b.day) return a.day.compareTo(b.day);
          return a.startPeriod.compareTo(b.startPeriod);
        }),
    );
  }

  List<CourseSession> forDay(int day, int week) {
    return UnmodifiableListView(
      sessions
          .where((session) => session.day == day && session.isActive(week))
          .toList()
        ..sort((a, b) => a.startPeriod.compareTo(b.startPeriod)),
    );
  }

  Map<String, dynamic> toJson() => {
    'termName': termName,
    if (termCode.trim().isNotEmpty) 'termCode': termCode.trim(),
    'totalWeeks': totalWeeks,
    'currentWeek': currentWeek,
    'isSample': isSample,
    if (termStartDate != null) 'termStartDate': _dateKey(termStartDate!),
    'sessions': sessions.map((session) => session.toJson()).toList(),
    'exams': exams.map((exam) => exam.toJson()).toList(),
    if (availableTerms.isNotEmpty)
      'availableTerms': availableTerms.map((term) => term.toJson()).toList(),
  };

  factory TimetableData.fromJson(Map<String, dynamic> json) {
    final termName = json['termName'] as String? ?? '研究生课程表';
    final rawCode = (json['termCode'] as String? ?? '').trim();
    final inferredCode = AcademicTerm.isValidCode(rawCode)
        ? rawCode
        : (AcademicTerm.codeFromText(termName) ?? '');
    final data = TimetableData(
      termName: termName,
      termCode: inferredCode,
      totalWeeks: (json['totalWeeks'] as num?)?.toInt() ?? 18,
      currentWeek: (json['currentWeek'] as num?)?.toInt() ?? 1,
      isSample: json['isSample'] as bool? ?? false,
      termStartDate: ExamEntry.parseDate(json['termStartDate'] as String?),
      sessions: ((json['sessions'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (value) => CourseSession.fromJson(Map<String, dynamic>.from(value)),
          )
          .toList(),
      exams: ((json['exams'] as List?) ?? const [])
          .whereType<Map>()
          .map((value) => ExamEntry.fromJson(Map<String, dynamic>.from(value)))
          .toList(),
      availableTerms: ((json['availableTerms'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (value) => AcademicTerm.fromJson(Map<String, dynamic>.from(value)),
          )
          .where((term) => term.code.isNotEmpty)
          .toList(),
    );
    // 旧缓存可能把 totalWeeks 停在课程周次（如 18），加载时按合理范围自动补足或封顶。
    return data.withExamWeeksCovered();
  }

  static String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

abstract final class SampleTimetable {
  /// Week 1 Monday of the 2026–2027 fall term. The sample mirrors the real
  /// graduate term so the current-week indicator matches the platform.
  static final DateTime sampleTermStart = DateTime(2026, 8, 31);

  static final data = TimetableData(
    termName: '2026–2027 秋季学期',
    totalWeeks: 16,
    isSample: true,
    termStartDate: sampleTermStart,
    sessions: [
      CourseSession(
        id: 'algorithms',
        name: '高级算法',
        teacher: '王老师',
        room: '浑南 1-101',
        className: '计算机 2026 级',
        day: 1,
        startPeriod: 1,
        endPeriod: 2,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'ml',
        name: '机器学习',
        teacher: '李老师',
        room: '浑南 2-305',
        className: '计算机 2026 级',
        day: 1,
        startPeriod: 5,
        endPeriod: 6,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'english',
        name: '学术英语',
        teacher: '刘老师',
        room: '浑南 4-211',
        className: '研究生公共课',
        day: 2,
        startPeriod: 3,
        endPeriod: 4,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'matrix',
        name: '矩阵论',
        teacher: '周老师',
        room: '浑南 3-108',
        className: '研究生公共课',
        day: 2,
        startPeriod: 7,
        endPeriod: 8,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'vision',
        name: '计算机视觉',
        teacher: '赵老师',
        room: '浑南 2-402',
        className: '计算机 2026 级',
        day: 3,
        startPeriod: 1,
        endPeriod: 2,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'stochastic',
        name: '随机过程',
        teacher: '孙老师',
        room: '浑南 3-205',
        className: '研究生公共课',
        day: 4,
        startPeriod: 3,
        endPeriod: 4,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
      ),
      CourseSession(
        id: 'seminar',
        name: '学术前沿讲座',
        teacher: '学院',
        room: '浑南 学术报告厅',
        className: '计算机 2026 级',
        day: 4,
        startPeriod: 9,
        endPeriod: 10,
        weeks: {2, 4, 6, 8, 10, 12, 14, 16},
      ),
      CourseSession(
        id: 'sports',
        name: '研究生体育',
        teacher: '陈老师',
        room: '浑南 体育馆',
        className: '研究生公共课',
        day: 5,
        startPeriod: 7,
        endPeriod: 8,
        weeks: {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12},
      ),
    ],
  );
}
