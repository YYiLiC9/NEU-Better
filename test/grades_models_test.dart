import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/models/grade_models.dart';

void main() {
  test('formatGradeTermName and shortenGradeTermName handle 5-digit codes', () {
    expect(formatGradeTermName('20261'), '2026-2027学年秋季学期');
    expect(formatGradeTermName('20252'), '2025-2026学年春季学期');
    expect(formatGradeTermName('20253'), '2025-2026学年夏季学期');
    expect(shortenGradeTermName('2026-2027学年秋季学期', '20261'), '2026-2027秋');
    expect(shortenGradeTermName('2025-2026学年春季学期', '20252'), '2025-2026春');
    expect(shortenGradeTermName('2025–2026 春季学期'), '2025-2026春');
  });

  test('GradeStatistics computes credits, weighted average, and GPA accurately', () {
    final courses = <CourseGrade>[
      // 百分制通过：3 学分，90 分，绩点 3.8
      const CourseGrade(
        id: '1',
        courseName: '矩阵分析',
        termCode: '20261',
        credits: 3,
        status: CourseGradeStatus.graded,
        scoreText: '90',
        numericScore: 90,
        gradePoint: 3.8,
        isPassed: true,
        isEffective: true,
      ),
      // 等级制字典折算：2 学分，优秀 -> 折算 95 分，绩点 4.0
      const CourseGrade(
        id: '2',
        courseName: '学术英语',
        termCode: '20261',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '优秀',
        equivalentScore: 95,
        gradePoint: 4.0,
        isPassed: true,
        isEffective: true,
      ),
      // 免修：2 学分，计入已获学分，不计入均分与绩点
      const CourseGrade(
        id: '3',
        courseName: '英语免修',
        termCode: '20261',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '免修通过',
        equivalentScore: 85,
        gradePoint: 3.5,
        isPassed: true,
        isEffective: true,
      ),
      // 不及格：2 学分，50 分，不计入已获学分，但计入加权均分与绩点分母
      const CourseGrade(
        id: '4',
        courseName: '数值计算',
        termCode: '20252',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '50',
        numericScore: 50,
        gradePoint: 0,
        isPassed: false,
        isEffective: true,
      ),
      // 无效成绩：2 学分，不计入任何统计分母
      const CourseGrade(
        id: '5',
        courseName: '已覆盖重修前记录',
        termCode: '20252',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '40',
        numericScore: 40,
        gradePoint: 0,
        isPassed: false,
        isEffective: false,
      ),
      // 已选待出分：2 学分，仅计入已选学分与待出分门数
      const CourseGrade(
        id: '6',
        courseName: '机器学习',
        termCode: '20261',
        credits: 2,
        status: CourseGradeStatus.pending,
      ),
    ];

    final stats = GradeStatistics.compute(courses);
    expect(stats.totalCount, 6);
    expect(stats.gradedCount, 5);
    expect(stats.pendingCount, 1);
    expect(stats.failedCount, 1);
    expect(stats.selectedCredits, 13);
    expect(stats.earnedCredits, 7); // 3 + 2 + 2
    // (90*3 + 95*2 + 50*2) / (3+2+2) = 560 / 7 = 80.0
    expect(stats.weightedAverage, closeTo(80.0, 0.0001));
    // (3.8*3 + 4.0*2 + 0*2) / 7 = 19.4 / 7
    expect(stats.weightedGpa, closeTo(19.4 / 7, 0.0001));
  });

  test('GradesSnapshot groups by term, filters, and round-trips JSON', () {
    final snapshot = GradesSnapshot(
      studentId: '20260001',
      updatedAt: DateTime(2026, 12, 26, 20, 30),
      courses: const [
        CourseGrade(
          id: 'c1',
          courseCode: 'CS101',
          courseName: '高级算法设计',
          termCode: '20261',
          credits: 3,
          status: CourseGradeStatus.graded,
          scoreText: '92',
          numericScore: 92,
          publishedAt: '2026-12-20',
          teacher: '张老师',
          category: '学位必修',
        ),
        CourseGrade(
          id: 'c2',
          courseCode: 'CS102',
          courseName: '分布式系统',
          termCode: '20261',
          credits: 2,
          status: CourseGradeStatus.pending,
          teacher: '李老师',
        ),
        CourseGrade(
          id: 'c3',
          courseCode: 'MA101',
          courseName: '数理统计',
          termCode: '20252',
          credits: 2.5,
          status: CourseGradeStatus.graded,
          scoreText: '86',
          numericScore: 86,
          publishedAt: '2026-07-02',
        ),
      ],
    );

    final groups = snapshot.termGroups;
    expect(groups.map((g) => g.termCode), ['20261', '20252']);
    expect(snapshot.statsForTerm('20261').gradedCount, 1);
    expect(snapshot.statsForTerm('20261').pendingCount, 1);
    expect(
      snapshot.coursesFor(termCode: '20261', status: CourseGradeStatus.pending),
      hasLength(1),
    );
    expect(snapshot.coursesFor(query: '张老师').single.id, 'c1');
    expect(snapshot.coursesFor(query: 'ma101').single.id, 'c3');

    final restored = GradesSnapshot.fromJson(snapshot.toJson());
    expect(restored.studentId, '20260001');
    expect(restored.courses, hasLength(3));
    expect(restored.stats.earnedCredits, closeTo(5.5, 0.001));
    expect(formatCredits(5.5), '5.5');
    expect(formatCredits(5.0), '5');
    expect(formatScoreAverage(null), '--');

    // Legacy snapshot without trainingPlan stays compatible.
    expect(restored.trainingPlan, isNull);
    expect(restored.trainingProgress.hasPlan, isFalse);
  });

  test('TrainingProgressSummary deduplicates retakes, isolates out-of-plan, detects category deficits, and round-trips JSON', () {
    final plan = GraduateTrainingPlan(
      info: const GraduateTrainingPlanInfo(
        planName: '2026级计算机硕士培养方案',
        planCode: 'P2026CS',
        major: '计算机技术',
        college: '计算机学院',
        grade: '2026级',
        degreeLevel: '硕士',
        auditStatus: '审核通过',
      ),
      requiredTotalCredits: 6,
      categories: const [
        TrainingCategoryRequirement(
          code: '1',
          name: '必修课',
          requiredCredits: 4,
        ),
        TrainingCategoryRequirement(
          code: '2',
          name: '选修课',
          requiredCredits: 2,
        ),
      ],
      courses: const [
        TrainingPlanCourse(
          courseCode: 'C001',
          courseName: '矩阵分析',
          categoryCode: '1',
          categoryName: '必修课',
          credits: 2,
        ),
        TrainingPlanCourse(
          courseCode: 'C002',
          courseName: '算法设计',
          categoryCode: '1',
          categoryName: '必修课',
          credits: 2,
        ),
        TrainingPlanCourse(
          courseCode: 'C003',
          courseName: '自然语言处理',
          categoryCode: '2',
          categoryName: '选修课',
          credits: 2,
        ),
        TrainingPlanCourse(
          courseCode: 'C004',
          courseName: '未修课程',
          categoryCode: '1',
          categoryName: '必修课',
          credits: 2,
        ),
        TrainingPlanCourse(
          courseCode: 'EXT1',
          courseName: '导师指定课',
          categoryCode: '2',
          categoryName: '选修课',
          credits: 3,
          outOfPlan: true,
        ),
      ],
    );

    final courses = <CourseGrade>[
      // Retake/duplicate passed record for C001 should count only once.
      const CourseGrade(
        id: 'r1',
        courseCode: 'C001',
        courseName: '矩阵分析',
        termCode: '20261',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '90',
        numericScore: 90,
      ),
      const CourseGrade(
        id: 'r2',
        courseCode: 'C001',
        courseName: '矩阵分析',
        termCode: '20252',
        credits: 2,
        status: CourseGradeStatus.graded,
        scoreText: '78',
        numericScore: 78,
      ),
      // Pending course in category 1 -> projected meets category 1.
      const CourseGrade(
        id: 'p1',
        courseCode: 'C002',
        courseName: '算法设计',
        termCode: '20261',
        credits: 2,
        status: CourseGradeStatus.pending,
      ),
      // Passed course in category 2 (4 credits > required 2, to test total met with cat 1 deficit).
      const CourseGrade(
        id: 'r3',
        courseCode: 'C003',
        courseName: '自然语言处理',
        termCode: '20261',
        credits: 4,
        status: CourseGradeStatus.graded,
        scoreText: '88',
        numericScore: 88,
      ),
      // Explicit out-of-plan course must NOT count into in-plan numerator.
      const CourseGrade(
        id: 'ext1',
        courseCode: 'EXT1',
        courseName: '导师指定课',
        termCode: '20261',
        credits: 3,
        status: CourseGradeStatus.graded,
        scoreText: '92',
        numericScore: 92,
      ),
    ];

    final snapshot = GradesSnapshot(
      studentId: '20260001',
      updatedAt: DateTime(2026, 12, 27),
      courses: courses,
      trainingPlan: plan,
    );
    final restored = GradesSnapshot.fromJson(snapshot.toJson());
    expect(restored.trainingPlan?.info.planCode, 'P2026CS');

    final summary = restored.trainingProgress;
    expect(summary.hasPlanTarget, isTrue);
    expect(summary.earnedInPlan, closeTo(6, 0.001)); // C001(2) + C003(4)
    expect(summary.pendingInPlan, closeTo(2, 0.001)); // C002(2)
    expect(summary.coveredInPlan, closeTo(8, 0.001));
    expect(summary.outOfPlanEarned, closeTo(3, 0.001)); // EXT1(3)
    expect(summary.remainingCredits, 0);
    // Category 1 has earned 2 + pending 2 == required 4 -> selection complete,
    // remainingCredits is 0, yet earned is still 2 < 4 so not fully completed.
    final requiredSection = summary.sections.firstWhere((s) => s.code == '1');
    expect(requiredSection.remainingCredits, 0);
    expect(requiredSection.willBeMetWithPending, isTrue);
    expect(requiredSection.isMet, isFalse);
    expect(requiredSection.unstartedPlanCourses.single.courseCode, 'C004');
    expect(summary.deficitSections, isEmpty);
    expect(summary.isSelectionComplete, isTrue);
    expect(summary.isFullyCompleted, isFalse);

    final outSection = summary.sections.firstWhere((s) => s.outOfPlan);
    expect(outSection.passedCourses.single.courseCode, 'EXT1');
  });

  test('TrainingProgressSummary counts pending courses toward remaining credits and reports remaining category deficits', () {
    final plan = GraduateTrainingPlan(
      info: const GraduateTrainingPlanInfo(planName: '测试培养方案'),
      requiredTotalCredits: 6,
      categories: const [
        TrainingCategoryRequirement(code: '1', name: '必修课', requiredCredits: 4),
        TrainingCategoryRequirement(code: '2', name: '选修课', requiredCredits: 2),
      ],
      courses: const [
        TrainingPlanCourse(
          courseCode: 'A1',
          courseName: '必修一',
          categoryCode: '1',
          categoryName: '必修课',
          credits: 1,
        ),
        TrainingPlanCourse(
          courseCode: 'A2',
          courseName: '必修二',
          categoryCode: '1',
          categoryName: '必修课',
          credits: 1,
        ),
        TrainingPlanCourse(
          courseCode: 'B1',
          courseName: '选修一',
          categoryCode: '2',
          categoryName: '选修课',
          credits: 4,
        ),
      ],
    );
    final summary = TrainingProgressSummary.compute(
      plan: plan,
      courses: const [
        CourseGrade(
          id: '1',
          courseCode: 'A1',
          courseName: '必修一',
          credits: 1,
          status: CourseGradeStatus.graded,
          scoreText: '85',
          numericScore: 85,
        ),
        CourseGrade(
          id: '2',
          courseCode: 'A2',
          courseName: '必修二',
          credits: 1,
          status: CourseGradeStatus.pending,
        ),
        CourseGrade(
          id: '3',
          courseCode: 'B1',
          courseName: '选修一',
          credits: 4,
          status: CourseGradeStatus.graded,
          scoreText: '90',
          numericScore: 90,
        ),
      ],
    );
    // Total covered = 1 + 1 + 4 = 6 == requiredTotal, yet category 1 still lacks 2 credits to select.
    expect(summary.remainingCredits, 0);
    expect(summary.deficitSections, hasLength(1));
    expect(summary.deficitSections.single.title, '必修课');
    expect(summary.deficitSections.single.remainingCredits, closeTo(2, 0.001));
    expect(summary.isSelectionComplete, isFalse);
    expect(summary.isFullyCompleted, isFalse);
  });
}
