import 'package:flutter/foundation.dart';

/// 课程成绩状态：已出分或已选待出分。
enum CourseGradeStatus { graded, pending }

/// 单门研究生课程的成绩记录（或已选但尚未出分的课程）。
@immutable
class CourseGrade {
  const CourseGrade({
    required this.id,
    this.courseCode = '',
    required this.courseName,
    this.termCode = '',
    this.termName = '',
    this.credits,
    this.hours,
    required this.status,
    this.scoreText = '',
    this.numericScore,
    this.equivalentScore,
    this.gradePoint,
    this.scoreSystem = '',
    this.isPassed = true,
    this.isEffective = true,
    this.category = '',
    this.nature = '',
    this.studyMode = '',
    this.examType = '',
    this.teacher = '',
    this.publishedAt = '',
    this.remark = '',
  });

  final String id;
  final String courseCode;
  final String courseName;
  final String termCode;
  final String termName;
  final double? credits;
  final double? hours;
  final CourseGradeStatus status;
  final String scoreText;
  final double? numericScore;
  final double? equivalentScore;
  final double? gradePoint;
  final String scoreSystem;
  final bool isPassed;
  final bool isEffective;
  final String category;
  final String nature;
  final String studyMode;
  final String examType;
  final String teacher;
  final String publishedAt;
  final String remark;

  /// 是否已公布成绩。
  bool get isGraded =>
      status == CourseGradeStatus.graded && scoreText.trim().isNotEmpty;

  /// 是否为免修 / 免听等豁免类成绩（计入已获学分，不计入加权均分/绩点）。
  bool get isExemption {
    final trimmed = scoreText.trim().toUpperCase();
    return scoreText.contains('免修') ||
        studyMode.contains('免修') ||
        trimmed == 'EX' ||
        trimmed == 'T';
  }

  /// 参与百分制加权均分计算的有效分值（0..100）。
  double? get effectiveHundredScore {
    if (!isGraded || !isEffective || isExemption) return null;
    final raw = numericScore ?? equivalentScore;
    if (raw == null || !raw.isFinite || raw < 0 || raw > 100) return null;
    return raw;
  }

  /// 参与加权绩点计算的有效绩点。
  double? get effectiveGradePoint {
    if (!isGraded || !isEffective || isExemption) return null;
    final raw = gradePoint;
    if (raw == null || !raw.isFinite || raw < 0 || raw > 5.0) return null;
    return raw;
  }

  /// 完整展示学期名（若缺失则从 5 位学期码推算）。
  String get displayTermName {
    final cleaned = termName.trim();
    if (cleaned.isNotEmpty && cleaned != termCode.trim()) return cleaned;
    return formatGradeTermName(termCode);
  }

  /// 紧凑学期名（如 `'2026-2027秋'`）。
  String get shortTermName => shortenGradeTermName(displayTermName, termCode);

  CourseGrade copyWith({
    String? id,
    String? courseCode,
    String? courseName,
    String? termCode,
    String? termName,
    double? credits,
    double? hours,
    CourseGradeStatus? status,
    String? scoreText,
    double? numericScore,
    double? equivalentScore,
    double? gradePoint,
    String? scoreSystem,
    bool? isPassed,
    bool? isEffective,
    String? category,
    String? nature,
    String? studyMode,
    String? examType,
    String? teacher,
    String? publishedAt,
    String? remark,
  }) => CourseGrade(
    id: id ?? this.id,
    courseCode: courseCode ?? this.courseCode,
    courseName: courseName ?? this.courseName,
    termCode: termCode ?? this.termCode,
    termName: termName ?? this.termName,
    credits: credits ?? this.credits,
    hours: hours ?? this.hours,
    status: status ?? this.status,
    scoreText: scoreText ?? this.scoreText,
    numericScore: numericScore ?? this.numericScore,
    equivalentScore: equivalentScore ?? this.equivalentScore,
    gradePoint: gradePoint ?? this.gradePoint,
    scoreSystem: scoreSystem ?? this.scoreSystem,
    isPassed: isPassed ?? this.isPassed,
    isEffective: isEffective ?? this.isEffective,
    category: category ?? this.category,
    nature: nature ?? this.nature,
    studyMode: studyMode ?? this.studyMode,
    examType: examType ?? this.examType,
    teacher: teacher ?? this.teacher,
    publishedAt: publishedAt ?? this.publishedAt,
    remark: remark ?? this.remark,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'courseCode': courseCode,
    'courseName': courseName,
    'termCode': termCode,
    'termName': termName,
    'credits': credits,
    'hours': hours,
    'status': status.name,
    'scoreText': scoreText,
    'numericScore': numericScore,
    'equivalentScore': equivalentScore,
    'gradePoint': gradePoint,
    'scoreSystem': scoreSystem,
    'isPassed': isPassed,
    'isEffective': isEffective,
    'category': category,
    'nature': nature,
    'studyMode': studyMode,
    'examType': examType,
    'teacher': teacher,
    'publishedAt': publishedAt,
    'remark': remark,
  };

  factory CourseGrade.fromJson(Map<String, dynamic> json) {
    final statusName = '${json['status'] ?? ''}'.trim();
    final status = statusName == CourseGradeStatus.pending.name
        ? CourseGradeStatus.pending
        : CourseGradeStatus.graded;
    return CourseGrade(
      id: '${json['id'] ?? ''}'.trim(),
      courseCode: '${json['courseCode'] ?? ''}'.trim(),
      courseName: '${json['courseName'] ?? ''}'.trim(),
      termCode: '${json['termCode'] ?? ''}'.trim(),
      termName: '${json['termName'] ?? ''}'.trim(),
      credits: _asDouble(json['credits']),
      hours: _asDouble(json['hours']),
      status: status,
      scoreText: '${json['scoreText'] ?? ''}'.trim(),
      numericScore: _asDouble(json['numericScore']),
      equivalentScore: _asDouble(json['equivalentScore']),
      gradePoint: _asDouble(json['gradePoint']),
      scoreSystem: '${json['scoreSystem'] ?? ''}'.trim(),
      isPassed: json['isPassed'] is bool ? json['isPassed'] as bool : true,
      isEffective: json['isEffective'] is bool
          ? json['isEffective'] as bool
          : true,
      category: '${json['category'] ?? ''}'.trim(),
      nature: '${json['nature'] ?? ''}'.trim(),
      studyMode: '${json['studyMode'] ?? ''}'.trim(),
      examType: '${json['examType'] ?? ''}'.trim(),
      teacher: '${json['teacher'] ?? ''}'.trim(),
      publishedAt: '${json['publishedAt'] ?? ''}'.trim(),
      remark: '${json['remark'] ?? ''}'.trim(),
    );
  }

  static double? _asDouble(Object? raw) {
    if (raw is num) {
      final value = raw.toDouble();
      return value.isFinite ? value : null;
    }
    if (raw is String) {
      final value = double.tryParse(raw.trim());
      return value != null && value.isFinite ? value : null;
    }
    return null;
  }
}

/// 成绩统计汇总（支持全部学期与单学期口径）。
@immutable
class GradeStatistics {
  const GradeStatistics({
    this.totalCount = 0,
    this.gradedCount = 0,
    this.pendingCount = 0,
    this.failedCount = 0,
    this.selectedCredits = 0,
    this.earnedCredits = 0,
    this.weightedAverage,
    this.weightedGpa,
  });

  final int totalCount;
  final int gradedCount;
  final int pendingCount;
  final int failedCount;
  final double selectedCredits;
  final double earnedCredits;
  final double? weightedAverage;
  final double? weightedGpa;

  static const empty = GradeStatistics();

  /// 根据课程列表计算统计指标：
  /// - 已获学分：仅累加 `isGraded && isEffective && isPassed` 的正学分；
  /// - 加权均分：仅对 `effectiveHundredScore != null && credits > 0` 计算；
  /// - 平均绩点：仅对 `effectiveGradePoint != null && credits > 0` 计算；
  /// - 未通过门数：`isGraded && isEffective && !isPassed`。
  static GradeStatistics compute(Iterable<CourseGrade> courses) {
    var totalCount = 0;
    var gradedCount = 0;
    var pendingCount = 0;
    var failedCount = 0;
    var selectedCredits = 0.0;
    var earnedCredits = 0.0;
    var weightedScoreSum = 0.0;
    var weightedScoreCredits = 0.0;
    var weightedGpaSum = 0.0;
    var weightedGpaCredits = 0.0;

    for (final course in courses) {
      totalCount++;
      final credit = (course.credits != null &&
              course.credits!.isFinite &&
              course.credits! > 0)
          ? course.credits!
          : 0.0;
      selectedCredits += credit;

      if (!course.isGraded) {
        pendingCount++;
        continue;
      }
      gradedCount++;

      if (!course.isEffective) continue;

      if (course.isPassed) {
        earnedCredits += credit;
      } else {
        failedCount++;
      }

      if (credit > 0) {
        final hundred = course.effectiveHundredScore;
        if (hundred != null) {
          weightedScoreSum += hundred * credit;
          weightedScoreCredits += credit;
        }
        final point = course.effectiveGradePoint;
        if (point != null) {
          weightedGpaSum += point * credit;
          weightedGpaCredits += credit;
        }
      }
    }

    return GradeStatistics(
      totalCount: totalCount,
      gradedCount: gradedCount,
      pendingCount: pendingCount,
      failedCount: failedCount,
      selectedCredits: selectedCredits,
      earnedCredits: earnedCredits,
      weightedAverage: weightedScoreCredits > 0
          ? weightedScoreSum / weightedScoreCredits
          : null,
      weightedGpa:
          weightedGpaCredits > 0 ? weightedGpaSum / weightedGpaCredits : null,
    );
  }
}

/// 学期分组视图模型。
@immutable
class GradeTermGroup {
  const GradeTermGroup({
    required this.termCode,
    required this.termName,
    required this.shortTermName,
    required this.courses,
    required this.stats,
  });

  final String termCode;
  final String termName;
  final String shortTermName;
  final List<CourseGrade> courses;
  final GradeStatistics stats;
}

/// 某账号的完整课程成绩快照（用于内存与本地持久化缓存）。
@immutable
class GradesSnapshot {
  GradesSnapshot({
    required this.studentId,
    required this.updatedAt,
    required List<CourseGrade> courses,
  }) : courses = List<CourseGrade>.unmodifiable(_sortCourses(courses));

  final String studentId;
  final DateTime updatedAt;
  final List<CourseGrade> courses;

  bool get isEmpty => courses.isEmpty;
  bool get isNotEmpty => courses.isNotEmpty;

  GradeStatistics get stats => GradeStatistics.compute(courses);

  /// 按学期码降序分组。
  List<GradeTermGroup> get termGroups {
    final grouped = <String, List<CourseGrade>>{};
    for (final course in courses) {
      final key = course.termCode.trim().isNotEmpty
          ? course.termCode.trim()
          : course.displayTermName;
      grouped.putIfAbsent(key, () => <CourseGrade>[]).add(course);
    }
    final keys = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final key in keys)
        GradeTermGroup(
          termCode: grouped[key]!.first.termCode.trim().isNotEmpty
              ? grouped[key]!.first.termCode.trim()
              : key,
          termName: grouped[key]!.first.displayTermName,
          shortTermName: grouped[key]!.first.shortTermName,
          courses: List<CourseGrade>.unmodifiable(grouped[key]!),
          stats: GradeStatistics.compute(grouped[key]!),
        ),
    ];
  }

  /// 返回指定学期（或 null 表示全部学期）的统计指标。
  GradeStatistics statsForTerm(String? termCode) {
    if (termCode == null || termCode.isEmpty) return stats;
    return GradeStatistics.compute(
      courses.where((course) => _matchesTerm(course, termCode)),
    );
  }

  /// 按学期、状态与搜索词过滤课程。
  List<CourseGrade> coursesFor({
    String? termCode,
    CourseGradeStatus? status,
    String query = '',
  }) {
    final trimmed = query.trim().toLowerCase();
    return [
      for (final course in courses)
        if ((termCode == null ||
                termCode.isEmpty ||
                _matchesTerm(course, termCode)) &&
            (status == null || course.status == status) &&
            (trimmed.isEmpty ||
                course.courseName.toLowerCase().contains(trimmed) ||
                course.courseCode.toLowerCase().contains(trimmed) ||
                course.category.toLowerCase().contains(trimmed) ||
                course.nature.toLowerCase().contains(trimmed) ||
                course.teacher.toLowerCase().contains(trimmed)))
          course,
    ];
  }

  /// 用于首页 2×4 卡片展示的最近 2 门课程：优先已出分课程，不足时用待出分课程补足。
  List<CourseGrade> recentForCard({int limit = 2}) {
    final graded = courses.where((c) => c.isGraded).toList();
    graded.sort((a, b) {
      final dateCmp = b.publishedAt.compareTo(a.publishedAt);
      if (dateCmp != 0) return dateCmp;
      final termCmp = b.termCode.compareTo(a.termCode);
      if (termCmp != 0) return termCmp;
      return a.courseName.compareTo(b.courseName);
    });
    if (graded.length >= limit) return graded.take(limit).toList();
    final pending = courses.where((c) => !c.isGraded);
    return [...graded, ...pending].take(limit).toList();
  }

  static bool _matchesTerm(CourseGrade course, String termCode) {
    final key = course.termCode.trim().isNotEmpty
        ? course.termCode.trim()
        : course.displayTermName;
    return key == termCode;
  }

  static List<CourseGrade> _sortCourses(Iterable<CourseGrade> input) {
    final list = input.toList();
    list.sort((a, b) {
      final termCmp = b.termCode.compareTo(a.termCode);
      if (termCmp != 0) return termCmp;
      if (a.isGraded != b.isGraded) return a.isGraded ? -1 : 1;
      final dateCmp = b.publishedAt.compareTo(a.publishedAt);
      if (dateCmp != 0) return dateCmp;
      final codeCmp = a.courseCode.compareTo(b.courseCode);
      if (codeCmp != 0) return codeCmp;
      return a.courseName.compareTo(b.courseName);
    });
    return list;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'studentId': studentId,
    'updatedAt': updatedAt.toIso8601String(),
    'courses': [for (final course in courses) course.toJson()],
  };

  factory GradesSnapshot.fromJson(Map<String, dynamic> json) {
    final studentId = '${json['studentId'] ?? ''}'.trim();
    final updatedAt =
        DateTime.tryParse('${json['updatedAt'] ?? ''}') ?? DateTime.now();
    final rawCourses = json['courses'];
    final courses = <CourseGrade>[];
    if (rawCourses is List) {
      for (final entry in rawCourses) {
        if (entry is! Map) continue;
        final grade = CourseGrade.fromJson(Map<String, dynamic>.from(entry));
        if (grade.courseName.isNotEmpty) courses.add(grade);
      }
    }
    return GradesSnapshot(
      studentId: studentId,
      updatedAt: updatedAt,
      courses: courses,
    );
  }
}

/// 将 5 位学期码（如 `'20261'`、`'20252'`）格式化为可读学期名。
String formatGradeTermName(String termCode) {
  final code = termCode.trim();
  final match = RegExp(r'^(\d{4})(\d)$').firstMatch(code);
  if (match != null) {
    final year = int.parse(match.group(1)!);
    final season = switch (match.group(2)) {
      '1' => '秋季学期',
      '2' => '春季学期',
      '3' => '夏季学期',
      _ => '第${match.group(2)}学期',
    };
    return '$year-${year + 1}学年$season';
  }
  return code.isEmpty ? '未分学期' : code;
}

/// 将完整学期名精简为适合芯片和卡片展示的短名称（如 `'2026-2027秋'`）。
String shortenGradeTermName(String termName, [String termCode = '']) {
  final codeMatch = RegExp(r'^(\d{4})(\d)$').firstMatch(termCode.trim());
  if (codeMatch != null) {
    final year = int.parse(codeMatch.group(1)!);
    final season = switch (codeMatch.group(2)) {
      '1' => '秋',
      '2' => '春',
      '3' => '夏',
      _ => codeMatch.group(2)!,
    };
    return '$year-${year + 1}$season';
  }
  final cleaned = termName.trim();
  if (cleaned.isEmpty) return '未分学期';
  return cleaned
      .replaceAll('–', '-')
      .replaceAll('学年', '')
      .replaceAll('秋季学期', '秋')
      .replaceAll('春季学期', '春')
      .replaceAll('夏季学期', '夏')
      .replaceAll('学期', '')
      .replaceAll(RegExp(r'\s+'), '');
}

/// 格式化数字学分或折算分（整数去小数点，小数保留最多 1 位有效小数）。
String formatCredits(double value) {
  if (!value.isFinite) return '0';
  final rounded = (value * 10).round() / 10;
  if (rounded == rounded.truncateToDouble()) {
    return rounded.truncate().toString();
  }
  return rounded.toStringAsFixed(1);
}

/// 格式化加权均分（无有效分值时返回 `'--'`）。
String formatScoreAverage(double? value) {
  if (value == null || !value.isFinite) return '--';
  return value.toStringAsFixed(1);
}

/// 格式化加权绩点（无有效绩点时返回 `'--'`）。
String formatGpa(double? value) {
  if (value == null || !value.isFinite) return '--';
  return value.toStringAsFixed(2);
}

/// 标准化课程名（去首尾空白并统一全角括号），用于去重匹配已选与已出分课程。
String normalizeCourseKey(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll('（', '(')
    .replaceAll('）', ')')
    .replaceAll(RegExp(r'\s+'), '');
