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
    this.trainingPlan,
  }) : courses = List<CourseGrade>.unmodifiable(_sortCourses(courses));

  final String studentId;
  final DateTime updatedAt;
  final List<CourseGrade> courses;
  final GraduateTrainingPlan? trainingPlan;

  bool get isEmpty => courses.isEmpty;
  bool get isNotEmpty => courses.isNotEmpty;

  GradeStatistics get stats => GradeStatistics.compute(courses);

  /// 结合培养方案（若有）与成绩记录生成的学分/培养进度汇总。
  TrainingProgressSummary get trainingProgress =>
      TrainingProgressSummary.compute(courses: courses, plan: trainingPlan);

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
    if (trainingPlan != null) 'trainingPlan': trainingPlan!.toJson(),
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
    final rawPlan = json['trainingPlan'];
    final trainingPlan = rawPlan is Map
        ? GraduateTrainingPlan.fromJson(Map<String, dynamic>.from(rawPlan))
        : null;
    return GradesSnapshot(
      studentId: studentId,
      updatedAt: updatedAt,
      courses: courses,
      trainingPlan: trainingPlan != null && trainingPlan.hasData
          ? trainingPlan
          : null,
    );
  }
}

/// 研究生培养方案基础信息（来源：`wdpyjhapp` `wdxx.do`）。
@immutable
class GraduateTrainingPlanInfo {
  const GraduateTrainingPlanInfo({
    this.planName = '',
    this.planCode = '',
    this.major = '',
    this.college = '',
    this.grade = '',
    this.degreeLevel = '',
    this.auditStatus = '',
  });

  final String planName;
  final String planCode;
  final String major;
  final String college;
  final String grade;
  final String degreeLevel;
  final String auditStatus;

  bool get isEmpty =>
      planName.trim().isEmpty &&
      planCode.trim().isEmpty &&
      major.trim().isEmpty &&
      college.trim().isEmpty &&
      grade.trim().isEmpty &&
      degreeLevel.trim().isEmpty &&
      auditStatus.trim().isEmpty;

  bool get isNotEmpty => !isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'planName': planName,
    'planCode': planCode,
    'major': major,
    'college': college,
    'grade': grade,
    'degreeLevel': degreeLevel,
    'auditStatus': auditStatus,
  };

  factory GraduateTrainingPlanInfo.fromJson(Map<String, dynamic> json) =>
      GraduateTrainingPlanInfo(
        planName: _trimOrEmpty(json['planName']),
        planCode: _trimOrEmpty(json['planCode']),
        major: _trimOrEmpty(json['major']),
        college: _trimOrEmpty(json['college']),
        grade: _trimOrEmpty(json['grade']),
        degreeLevel: _trimOrEmpty(json['degreeLevel']),
        auditStatus: _trimOrEmpty(json['auditStatus']),
      );
}

/// 培养方案分类学分要求（来源：`wdkclbtj.do` `reListData[]`）。
@immutable
class TrainingCategoryRequirement {
  const TrainingCategoryRequirement({
    required this.code,
    required this.name,
    required this.requiredCredits,
    this.plannedCredits,
    this.plannedCourseCount,
  });

  final String code;
  final String name;
  final double requiredCredits;
  final double? plannedCredits;
  final int? plannedCourseCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'code': code,
    'name': name,
    'requiredCredits': requiredCredits,
    if (plannedCredits != null) 'plannedCredits': plannedCredits,
    if (plannedCourseCount != null) 'plannedCourseCount': plannedCourseCount,
  };

  factory TrainingCategoryRequirement.fromJson(Map<String, dynamic> json) {
    final req = _parseNonNegativeDouble(json['requiredCredits']);
    final planned = _parseOptionalDouble(json['plannedCredits']);
    final count = _parseOptionalInt(json['plannedCourseCount']);
    return TrainingCategoryRequirement(
      code: _trimOrEmpty(json['code']),
      name: _trimOrEmpty(json['name']),
      requiredCredits: req,
      plannedCredits: planned,
      plannedCourseCount: count,
    );
  }
}

/// 培养方案课程明细（来源：`wdfakcxx.do` `fakcxx[]`）。
@immutable
class TrainingPlanCourse {
  const TrainingPlanCourse({
    required this.courseCode,
    required this.courseName,
    required this.categoryCode,
    this.categoryName = '',
    required this.credits,
    this.outOfPlan = false,
    this.remark = '',
    this.stage = '',
  });

  final String courseCode;
  final String courseName;
  final String categoryCode;
  final String categoryName;
  final double credits;
  final bool outOfPlan;
  final String remark;
  final String stage;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'courseCode': courseCode,
    'courseName': courseName,
    'categoryCode': categoryCode,
    'categoryName': categoryName,
    'credits': credits,
    'outOfPlan': outOfPlan,
    'remark': remark,
    'stage': stage,
  };

  factory TrainingPlanCourse.fromJson(Map<String, dynamic> json) =>
      TrainingPlanCourse(
        courseCode: _trimOrEmpty(json['courseCode']),
        courseName: _trimOrEmpty(json['courseName']),
        categoryCode: _trimOrEmpty(json['categoryCode']),
        categoryName: _trimOrEmpty(json['categoryName']),
        credits: _parseNonNegativeDouble(json['credits']),
        outOfPlan: json['outOfPlan'] == true,
        remark: _trimOrEmpty(json['remark']),
        stage: _trimOrEmpty(json['stage']),
      );
}

/// 研究生培养方案快照（可选；缺失时 UI 自动降级为按课程类别汇总）。
@immutable
class GraduateTrainingPlan {
  GraduateTrainingPlan({
    this.info = const GraduateTrainingPlanInfo(),
    this.requiredTotalCredits = 0,
    List<TrainingCategoryRequirement> categories = const [],
    List<TrainingPlanCourse> courses = const [],
  }) : categories = List<TrainingCategoryRequirement>.unmodifiable(categories),
       courses = List<TrainingPlanCourse>.unmodifiable(courses);

  final GraduateTrainingPlanInfo info;
  final double requiredTotalCredits;
  final List<TrainingCategoryRequirement> categories;
  final List<TrainingPlanCourse> courses;

  /// 有效总要求学分：优先使用接口汇总值，缺失时按各分类要求累加。
  double get effectiveRequiredTotalCredits {
    if (requiredTotalCredits.isFinite && requiredTotalCredits > 0) {
      return requiredTotalCredits;
    }
    var sum = 0.0;
    for (final cat in categories) {
      if (cat.requiredCredits.isFinite && cat.requiredCredits > 0) {
        sum += cat.requiredCredits;
      }
    }
    return sum;
  }

  bool get hasData =>
      info.isNotEmpty ||
      effectiveRequiredTotalCredits > 0 ||
      categories.isNotEmpty ||
      courses.isNotEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'info': info.toJson(),
    'requiredTotalCredits': requiredTotalCredits,
    'categories': [for (final cat in categories) cat.toJson()],
    'courses': [for (final course in courses) course.toJson()],
  };

  factory GraduateTrainingPlan.fromJson(Map<String, dynamic> json) {
    final rawInfo = json['info'];
    final rawCats = json['categories'];
    final rawCourses = json['courses'];
    return GraduateTrainingPlan(
      info: rawInfo is Map
          ? GraduateTrainingPlanInfo.fromJson(
              Map<String, dynamic>.from(rawInfo),
            )
          : const GraduateTrainingPlanInfo(),
      requiredTotalCredits: _parseNonNegativeDouble(
        json['requiredTotalCredits'],
      ),
      categories: [
        if (rawCats is List)
          for (final item in rawCats)
            if (item is Map)
              TrainingCategoryRequirement.fromJson(
                Map<String, dynamic>.from(item),
              ),
      ],
      courses: [
        if (rawCourses is List)
          for (final item in rawCourses)
            if (item is Map)
              TrainingPlanCourse.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

/// 单个课程类别（或方案外）的培养进度区块。
@immutable
class TrainingProgressSection {
  TrainingProgressSection({
    required this.code,
    required this.title,
    required this.requiredCredits,
    required this.earnedCredits,
    required this.pendingCredits,
    List<CourseGrade> passedCourses = const [],
    List<CourseGrade> pendingCourses = const [],
    List<TrainingPlanCourse> unstartedPlanCourses = const [],
    this.outOfPlan = false,
  }) : passedCourses = List<CourseGrade>.unmodifiable(passedCourses),
       pendingCourses = List<CourseGrade>.unmodifiable(pendingCourses),
       unstartedPlanCourses = List<TrainingPlanCourse>.unmodifiable(
         unstartedPlanCourses,
       );

  final String code;
  final String title;
  final double requiredCredits;
  final double earnedCredits;
  final double pendingCredits;
  final List<CourseGrade> passedCourses;
  final List<CourseGrade> pendingCourses;
  final List<TrainingPlanCourse> unstartedPlanCourses;
  final bool outOfPlan;

  /// 已覆盖学分（已通过 + 修读中待出分）。
  double get coveredCredits => earnedCredits + pendingCredits;

  /// 算上已修读课程后，该分类接下来还需选修的学分。
  double get remainingCredits =>
      requiredCredits > coveredCredits ? requiredCredits - coveredCredits : 0;

  bool get isMet => requiredCredits > 0 && earnedCredits >= requiredCredits;

  bool get willBeMetWithPending =>
      requiredCredits > 0 &&
      !isMet &&
      (earnedCredits + pendingCredits) >= requiredCredits;

  double get earnedRatio =>
      requiredCredits > 0 ? (earnedCredits / requiredCredits).clamp(0.0, 1.0) : 0;

  double get projectedRatio => requiredCredits > 0
      ? ((earnedCredits + pendingCredits) / requiredCredits).clamp(0.0, 1.0)
      : 0;
}

/// 培养进度整体汇总（支持有方案目标模式与无方案本地降级模式）。
@immutable
class TrainingProgressSummary {
  TrainingProgressSummary({
    required this.hasPlan,
    this.info = const GraduateTrainingPlanInfo(),
    required this.requiredTotal,
    required this.earnedInPlan,
    required this.pendingInPlan,
    required this.outOfPlanEarned,
    required this.outOfPlanPending,
    List<TrainingProgressSection> sections = const [],
  }) : sections = List<TrainingProgressSection>.unmodifiable(sections);

  final bool hasPlan;
  final GraduateTrainingPlanInfo info;
  final double requiredTotal;
  final double earnedInPlan;
  final double pendingInPlan;
  final double outOfPlanEarned;
  final double outOfPlanPending;
  final List<TrainingProgressSection> sections;

  bool get hasPlanTarget => hasPlan && requiredTotal > 0;

  /// 方案内已覆盖学分（已获 + 修读中待出分）。
  double get coveredInPlan => earnedInPlan + pendingInPlan;

  /// 算上已修读课程后，方案内接下来还需选修的学分。
  double get remainingCredits =>
      requiredTotal > coveredInPlan ? requiredTotal - coveredInPlan : 0;

  double get earnedRatio =>
      requiredTotal > 0 ? (earnedInPlan / requiredTotal).clamp(0.0, 1.0) : 0;

  double get projectedRatio => requiredTotal > 0
      ? ((earnedInPlan + pendingInPlan) / requiredTotal).clamp(0.0, 1.0)
      : 0;

  /// 算上已修读课程后仍需继续选课补齐的分类。
  List<TrainingProgressSection> get deficitSections => [
    for (final s in sections)
      if (!s.outOfPlan && s.requiredCredits > 0 && s.remainingCredits > 0) s,
  ];

  /// 总学分与各分类是否均已选满（含修读中）。
  bool get isSelectionComplete =>
      hasPlanTarget && remainingCredits <= 0 && deficitSections.isEmpty;

  /// 总学分与各分类是否均已真正通过并达标。
  bool get isFullyCompleted =>
      hasPlanTarget &&
      earnedInPlan >= requiredTotal &&
      sections.every((s) => s.outOfPlan || s.requiredCredits <= 0 || s.isMet);

  int get passedCourseCount =>
      sections.fold<int>(0, (sum, s) => sum + s.passedCourses.length);

  int get pendingCourseCount =>
      sections.fold<int>(0, (sum, s) => sum + s.pendingCourses.length);

  static TrainingProgressSummary compute({
    required List<CourseGrade> courses,
    GraduateTrainingPlan? plan,
  }) {
    // 先按课程代码（缺失时按标准化课程名）去重，防止重修/补考重复累计学分。
    final passedByKey = <String, CourseGrade>{};
    final passedNames = <String>{};
    for (final course in courses) {
      if (!course.isGraded || !course.isEffective || !course.isPassed) continue;
      final key = _courseDedupKey(course.courseCode, course.courseName);
      if (passedByKey.containsKey(key)) continue;
      final normName = normalizeCourseKey(course.courseName);
      if (course.courseCode.trim().isEmpty &&
          normName.isNotEmpty &&
          passedNames.contains(normName)) {
        continue;
      }
      passedByKey[key] = course;
      if (normName.isNotEmpty) passedNames.add(normName);
    }

    final pendingByKey = <String, CourseGrade>{};
    final pendingNames = <String>{};
    for (final course in courses) {
      if (course.isGraded) continue;
      final key = _courseDedupKey(course.courseCode, course.courseName);
      final normName = normalizeCourseKey(course.courseName);
      if (passedByKey.containsKey(key) || pendingByKey.containsKey(key)) {
        continue;
      }
      if (normName.isNotEmpty &&
          (passedNames.contains(normName) || pendingNames.contains(normName))) {
        continue;
      }
      pendingByKey[key] = course;
      if (normName.isNotEmpty) pendingNames.add(normName);
    }

    if (plan == null || !plan.hasData) {
      return _computeFallback(
        passedCourses: passedByKey.values,
        pendingCourses: pendingByKey.values,
      );
    }

    // 严格只用方案内课程构建映射，避免方案外学分污染方案内分子。
    final planCodeToCategory = <String, String>{};
    final planNameToCategory = <String, String>{};
    final explicitOutOfPlanCodes = <String>{};
    final explicitOutOfPlanNames = <String>{};
    for (final planCourse in plan.courses) {
      final code = planCourse.courseCode.trim().toLowerCase();
      final normName = normalizeCourseKey(planCourse.courseName);
      final catCode = planCourse.categoryCode.trim();
      if (planCourse.outOfPlan) {
        if (code.isNotEmpty) explicitOutOfPlanCodes.add(code);
        if (normName.isNotEmpty) explicitOutOfPlanNames.add(normName);
        continue;
      }
      if (catCode.isEmpty) continue;
      if (code.isNotEmpty) planCodeToCategory.putIfAbsent(code, () => catCode);
      if (normName.isNotEmpty) {
        planNameToCategory.putIfAbsent(normName, () => catCode);
      }
    }

    final categoryNameToCode = <String, String>{};
    for (final cat in plan.categories) {
      final trimmedName = cat.name.trim();
      if (trimmedName.isNotEmpty && cat.code.trim().isNotEmpty) {
        categoryNameToCode.putIfAbsent(trimmedName, () => cat.code.trim());
      }
    }

    String? matchCategoryCode(CourseGrade course) {
      final code = course.courseCode.trim().toLowerCase();
      final normName = normalizeCourseKey(course.courseName);
      if (code.isNotEmpty) {
        final byCode = planCodeToCategory[code];
        if (byCode != null) return byCode;
        if (explicitOutOfPlanCodes.contains(code)) return null;
      }
      if (normName.isNotEmpty) {
        final byName = planNameToCategory[normName];
        if (byName != null) return byName;
        if (explicitOutOfPlanNames.contains(normName)) return null;
      }
      if (plan.courses.isEmpty && plan.categories.isNotEmpty) {
        final catLabel = course.category.trim();
        if (catLabel.isNotEmpty && categoryNameToCode.containsKey(catLabel)) {
          return categoryNameToCode[catLabel];
        }
        final natureLabel = course.nature.trim();
        if (natureLabel.isNotEmpty &&
            categoryNameToCode.containsKey(natureLabel)) {
          return categoryNameToCode[natureLabel];
        }
      }
      return null;
    }

    final passedByCat = <String, List<CourseGrade>>{};
    final pendingByCat = <String, List<CourseGrade>>{};
    final outOfPlanPassedCourses = <CourseGrade>[];
    final outOfPlanPendingCourses = <CourseGrade>[];

    for (final course in passedByKey.values) {
      final cat = matchCategoryCode(course);
      if (cat == null) {
        outOfPlanPassedCourses.add(course);
      } else {
        passedByCat.putIfAbsent(cat, () => <CourseGrade>[]).add(course);
      }
    }
    for (final course in pendingByKey.values) {
      final cat = matchCategoryCode(course);
      if (cat == null) {
        outOfPlanPendingCourses.add(course);
      } else {
        pendingByCat.putIfAbsent(cat, () => <CourseGrade>[]).add(course);
      }
    }

    final coveredCodes = <String>{
      for (final cat in plan.categories)
        if (cat.code.trim().isNotEmpty) cat.code.trim(),
    };
    final orphanTitles = <String, String>{};
    final unstartedByCat = <String, List<TrainingPlanCourse>>{};
    final seenUnstarted = <String>{};

    for (final planCourse in plan.courses) {
      if (planCourse.outOfPlan) continue;
      final catCode = planCourse.categoryCode.trim();
      if (catCode.isEmpty) continue;
      if (!coveredCodes.contains(catCode)) {
        orphanTitles.putIfAbsent(
          catCode,
          () => planCourse.categoryName.trim().isNotEmpty
              ? planCourse.categoryName.trim()
              : catCode,
        );
      }
      final key = _courseDedupKey(planCourse.courseCode, planCourse.courseName);
      final normName = normalizeCourseKey(planCourse.courseName);
      final alreadyStarted =
          passedByKey.containsKey(key) ||
          pendingByKey.containsKey(key) ||
          (normName.isNotEmpty &&
              (passedNames.contains(normName) ||
                  pendingNames.contains(normName)));
      if (!alreadyStarted && seenUnstarted.add('$catCode|$key')) {
        unstartedByCat
            .putIfAbsent(catCode, () => <TrainingPlanCourse>[])
            .add(planCourse);
      }
    }

    final sections = <TrainingProgressSection>[
      for (final cat in plan.categories)
        TrainingProgressSection(
          code: cat.code.trim(),
          title: cat.name.trim().isNotEmpty ? cat.name.trim() : cat.code.trim(),
          requiredCredits: cat.requiredCredits,
          earnedCredits: _sumCredits(passedByCat[cat.code.trim()] ?? const []),
          pendingCredits: _sumCredits(
            pendingByCat[cat.code.trim()] ?? const [],
          ),
          passedCourses: passedByCat[cat.code.trim()] ?? const [],
          pendingCourses: pendingByCat[cat.code.trim()] ?? const [],
          unstartedPlanCourses: unstartedByCat[cat.code.trim()] ?? const [],
        ),
      for (final entry in orphanTitles.entries)
        TrainingProgressSection(
          code: entry.key,
          title: entry.value,
          requiredCredits: 0,
          earnedCredits: _sumCredits(passedByCat[entry.key] ?? const []),
          pendingCredits: _sumCredits(pendingByCat[entry.key] ?? const []),
          passedCourses: passedByCat[entry.key] ?? const [],
          pendingCourses: pendingByCat[entry.key] ?? const [],
          unstartedPlanCourses: unstartedByCat[entry.key] ?? const [],
        ),
    ];

    final outOfPlanEarned = _sumCredits(outOfPlanPassedCourses);
    final outOfPlanPending = _sumCredits(outOfPlanPendingCourses);
    if (outOfPlanPassedCourses.isNotEmpty || outOfPlanPendingCourses.isNotEmpty) {
      sections.add(
        TrainingProgressSection(
          code: '__out_of_plan__',
          title: '方案外',
          requiredCredits: 0,
          earnedCredits: outOfPlanEarned,
          pendingCredits: outOfPlanPending,
          passedCourses: outOfPlanPassedCourses,
          pendingCourses: outOfPlanPendingCourses,
          outOfPlan: true,
        ),
      );
    }

    var earnedInPlan = 0.0;
    var pendingInPlan = 0.0;
    for (final s in sections) {
      if (s.outOfPlan) continue;
      earnedInPlan += s.earnedCredits;
      pendingInPlan += s.pendingCredits;
    }

    return TrainingProgressSummary(
      hasPlan: true,
      info: plan.info,
      requiredTotal: plan.effectiveRequiredTotalCredits,
      earnedInPlan: earnedInPlan,
      pendingInPlan: pendingInPlan,
      outOfPlanEarned: outOfPlanEarned,
      outOfPlanPending: outOfPlanPending,
      sections: sections,
    );
  }

  static TrainingProgressSummary _computeFallback({
    required Iterable<CourseGrade> passedCourses,
    required Iterable<CourseGrade> pendingCourses,
  }) {
    final passedByCat = <String, List<CourseGrade>>{};
    final pendingByCat = <String, List<CourseGrade>>{};
    final titles = <String>{};

    String labelOf(CourseGrade course) {
      if (course.category.trim().isNotEmpty) return course.category.trim();
      if (course.nature.trim().isNotEmpty) return course.nature.trim();
      return '其他课程';
    }

    for (final course in passedCourses) {
      final label = labelOf(course);
      titles.add(label);
      passedByCat.putIfAbsent(label, () => <CourseGrade>[]).add(course);
    }
    for (final course in pendingCourses) {
      final label = labelOf(course);
      titles.add(label);
      pendingByCat.putIfAbsent(label, () => <CourseGrade>[]).add(course);
    }

    final sections = <TrainingProgressSection>[
      for (final title in titles)
        TrainingProgressSection(
          code: title,
          title: title,
          requiredCredits: 0,
          earnedCredits: _sumCredits(passedByCat[title] ?? const []),
          pendingCredits: _sumCredits(pendingByCat[title] ?? const []),
          passedCourses: passedByCat[title] ?? const [],
          pendingCourses: pendingByCat[title] ?? const [],
        ),
    ];
    sections.sort((a, b) {
      final creditCmp = (b.earnedCredits + b.pendingCredits).compareTo(
        a.earnedCredits + a.pendingCredits,
      );
      if (creditCmp != 0) return creditCmp;
      return a.title.compareTo(b.title);
    });

    final earned = sections.fold<double>(0, (s, sec) => s + sec.earnedCredits);
    final pending = sections.fold<double>(
      0,
      (s, sec) => s + sec.pendingCredits,
    );
    return TrainingProgressSummary(
      hasPlan: false,
      requiredTotal: 0,
      earnedInPlan: earned,
      pendingInPlan: pending,
      outOfPlanEarned: 0,
      outOfPlanPending: 0,
      sections: sections,
    );
  }

  static String _courseDedupKey(String code, String name) {
    final normalizedCode = code.trim().toLowerCase();
    if (normalizedCode.isNotEmpty) return 'code:$normalizedCode';
    return 'name:${normalizeCourseKey(name)}';
  }

  static double _sumCredits(Iterable<CourseGrade> courses) {
    var total = 0.0;
    for (final course in courses) {
      final credit = course.credits;
      if (credit != null && credit.isFinite && credit > 0) {
        total += credit;
      }
    }
    return total;
  }
}

String _trimOrEmpty(Object? raw) => raw == null ? '' : raw.toString().trim();

double? _parseOptionalDouble(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final v = raw.toDouble();
    return v.isFinite ? v : null;
  }
  final parsed = double.tryParse(raw.toString().trim());
  return parsed != null && parsed.isFinite ? parsed : null;
}

double _parseNonNegativeDouble(Object? raw) {
  final value = _parseOptionalDouble(raw);
  if (value == null || value < 0) return 0;
  return value;
}

int? _parseOptionalInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString().trim());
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
