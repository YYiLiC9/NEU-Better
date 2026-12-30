import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/models/grade_models.dart';
import 'package:neu_better_pro/core/plugins/grades_plugin.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/features/grades/grades_page.dart';
import 'package:neu_better_pro/features/home/home_card_layout.dart';
import 'package:neu_better_pro/features/home/widgets/grades_card.dart';

GradesSnapshot _sampleSnapshot() => GradesSnapshot(
  studentId: '20260001',
  updatedAt: DateTime(2026, 12, 26, 18, 30),
  courses: const [
    CourseGrade(
      id: '1',
      courseCode: 'CS501',
      courseName: '高级计算机网络与分布式系统',
      termCode: '20261',
      credits: 3,
      hours: 48,
      status: CourseGradeStatus.graded,
      scoreText: '93',
      numericScore: 93,
      gradePoint: 3.9,
      isPassed: true,
      category: '学位必修',
      teacher: '张教授',
      publishedAt: '2026-12-22',
    ),
    CourseGrade(
      id: '2',
      courseCode: 'MA502',
      courseName: '矩阵分析',
      termCode: '20261',
      credits: 2,
      status: CourseGradeStatus.graded,
      scoreText: '56',
      numericScore: 56,
      gradePoint: 0,
      isPassed: false,
      category: '公共必修',
      publishedAt: '2026-12-20',
    ),
    CourseGrade(
      id: '3',
      courseCode: 'CS509',
      courseName: '自然语言处理',
      termCode: '20261',
      credits: 2,
      status: CourseGradeStatus.pending,
      category: '专业选修',
      teacher: '李教授',
    ),
    CourseGrade(
      id: '4',
      courseCode: 'EN501',
      courseName: '学术英语',
      termCode: '20252',
      credits: 2,
      status: CourseGradeStatus.graded,
      scoreText: '优秀',
      equivalentScore: 95,
      gradePoint: 4.0,
      isPassed: true,
      category: '公共必修',
      publishedAt: '2026-07-01',
    ),
  ],
  trainingPlan: GraduateTrainingPlan(
    info: const GraduateTrainingPlanInfo(
      planName: '2026级计算机技术硕士培养方案',
      planCode: 'P2026CS',
      major: '计算机技术',
      college: '计算机学院',
      grade: '2026级',
      degreeLevel: '硕士',
      auditStatus: '审核通过',
    ),
    requiredTotalCredits: 24,
    categories: const [
      TrainingCategoryRequirement(code: '1', name: '学位必修', requiredCredits: 12),
      TrainingCategoryRequirement(code: '2', name: '公共必修', requiredCredits: 6),
      TrainingCategoryRequirement(code: '3', name: '专业选修', requiredCredits: 6),
    ],
    courses: const [
      TrainingPlanCourse(
        courseCode: 'CS501',
        courseName: '高级计算机网络与分布式系统',
        categoryCode: '1',
        categoryName: '学位必修',
        credits: 3,
      ),
      TrainingPlanCourse(
        courseCode: 'CS511',
        courseName: '高级编译原理',
        categoryCode: '1',
        categoryName: '学位必修',
        credits: 2,
        remark: '必选',
      ),
      TrainingPlanCourse(
        courseCode: 'EN501',
        courseName: '学术英语',
        categoryCode: '2',
        categoryName: '公共必修',
        credits: 2,
      ),
      TrainingPlanCourse(
        courseCode: 'CS509',
        courseName: '自然语言处理',
        categoryCode: '3',
        categoryName: '专业选修',
        credits: 2,
      ),
    ],
  ),
);

GradesSnapshot _pendingOnlySnapshot() => GradesSnapshot(
  studentId: '20260001',
  updatedAt: DateTime(2026, 12, 26),
  courses: const [
    CourseGrade(
      id: 'p1',
      courseName: '操作系统原理',
      termCode: '20261',
      credits: 2,
      status: CourseGradeStatus.pending,
    ),
    CourseGrade(
      id: 'p2',
      courseName: '体系结构',
      termCode: '20261',
      credits: 2,
      status: CourseGradeStatus.pending,
    ),
  ],
);

AuthSession _session() => AuthSession(
  studentId: '20260001',
  displayName: '测试研究生',
  cookies: const {},
  createdAt: DateTime.utc(2026, 12, 26),
  source: 'cas',
);

Widget _themed(Widget child, {required bool desktop}) {
  AppColors.setDesktop(desktop);
  return MaterialApp(
    theme: AppTheme.forBrightness(Brightness.light),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PluginService exposes grades optional plugin on Windows and Android', () async {
    final dir = await Directory.systemTemp.createTemp('grades_plugin_test_');
    addTearDown(() => dir.delete(recursive: true));
    final cache = File('${dir.path}/catalog.json');
    await cache.writeAsString('''
      {"version":1,"plugins":[{
        "id":"grades","name":"Remote replacement","version":"9.0.0",
        "rendererVersion":1,"startPage":"home","pages":{"home":{"body":[]}}
      }]}
    ''');
    final service = PluginService(
      candidates: [File('${dir.path}/plugins.json')],
      cacheCandidates: [cache],
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final winManifest = (await service.fetchCatalog()).byId(gradesPluginId);
    expect(winManifest, same(gradesPlugin));
    await service.install(winManifest!);
    expect(await service.readInstalledManifests(), contains(gradesPlugin));

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect((await service.fetchCatalog()).byId(gradesPluginId), same(gradesPlugin));
    expect(await service.readInstalledManifests(), contains(gradesPlugin));

    await service.uninstall(gradesPluginId);
    expect(await service.readInstalledManifests(), isNot(contains(gradesPlugin)));
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    final isDesktop = platform == TargetPlatform.windows;

    testWidgets(
      'GradesCard renders 1x1, 2x2, 2x4 without overflow on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize =
            isDesktop ? const Size(1080, 760) : const Size(360, 780);
        if (!isDesktop) {
          tester.platformDispatcher.textScaleFactorTestValue = 1.25;
        }
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(() => AppColors.setDesktop(false));

        final cases = <(HomeCardSize, Size, GradesSnapshot?, bool)>[
          (HomeCardSize.s1x1, const Size(74, 74), null, false),
          (HomeCardSize.s2x2, const Size(156, 156), _sampleSnapshot(), false),
          (HomeCardSize.s2x2, const Size(156, 156), _pendingOnlySnapshot(), false),
          (HomeCardSize.s2x2, const Size(156, 156), null, true),
          (HomeCardSize.s2x4, const Size(324, 156), _sampleSnapshot(), false),
          (HomeCardSize.s2x4, const Size(324, 156), _pendingOnlySnapshot(), false),
          (HomeCardSize.s2x4, const Size(324, 156), null, false),
        ];

        for (final (cardSize, box, snapshot, loading) in cases) {
          await tester.pumpWidget(
            _themed(
              Center(
                child: SizedBox(
                  width: box.width,
                  height: box.height,
                  child: GradesCard(
                    size: cardSize,
                    snapshot: snapshot,
                    loading: loading,
                    onOpen: () {},
                  ),
                ),
              ),
              desktop: isDesktop,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow on $platform size=$cardSize loading=$loading',
          );
        }
      },
      variant: TargetPlatformVariant({platform}),
    );

    testWidgets(
      'GradesPage supports term switching, status filtering, and detail view on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize =
            isDesktop ? const Size(1080, 760) : const Size(360, 780);
        addTearDown(tester.view.reset);
        addTearDown(() => AppColors.setDesktop(false));

        await tester.pumpWidget(
          _themed(
            GradesPage(
              session: _session(),
              initialSnapshot: _sampleSnapshot(),
              autoRefresh: false,
              onBack: () {},
            ),
            desktop: isDesktop,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('课程成绩'), findsOneWidget);
        expect(find.text('加权均分'), findsOneWidget);
        expect(find.text('自然语言处理'), findsOneWidget);
        expect(find.text('学术英语'), findsOneWidget);

        // 切到单学期：只保留 2025-2026春 的「学术英语」
        final springChip = find.text('2025-2026春');
        await tester.ensureVisible(springChip);
        await tester.pumpAndSettle();
        await tester.tap(springChip);
        await tester.pumpAndSettle();
        expect(find.text('学术英语'), findsOneWidget);
        expect(find.text('自然语言处理'), findsNothing);
        expect(find.text('95.0'), findsOneWidget);

        // 切回全部学期 + 待出分筛选
        final allTermsChip = find.text('全部学期');
        await tester.ensureVisible(allTermsChip);
        await tester.pumpAndSettle();
        await tester.tap(allTermsChip);
        await tester.pumpAndSettle();
        await tester.tap(find.text('待出分').first);
        await tester.pumpAndSettle();
        expect(find.text('自然语言处理'), findsOneWidget);
        expect(find.text('学术英语'), findsNothing);

        // 点击课程打开详情（Android 为 BottomSheet，Windows 为 Dialog）
        await tester.tap(find.text('自然语言处理'));
        await tester.pumpAndSettle();
        expect(find.text('CS509'), findsOneWidget);
        expect(find.text('李教授'), findsOneWidget);
        Navigator.of(tester.element(find.text('CS509'))).pop();
        await tester.pumpAndSettle();

        // 切换到「培养进度」分段，验证方案概览、扣除修读中后的缺口、未修课程展开
        await tester.tap(find.text('培养进度'));
        await tester.pumpAndSettle();
        expect(find.text('2026级计算机技术硕士培养方案'), findsOneWidget);
        expect(find.text('审核通过'), findsOneWidget);
        expect(find.textContaining('已获 5'), findsWidgets);
        expect(find.text('已含修读中'), findsOneWidget);
        expect(find.text('17'), findsOneWidget); // 24 - (5 earned + 2 pending) = 17
        expect(find.text('还差 4 学分'), findsWidgets); // 专业选修 6 - 2 pending = 4; 公共必修 6 - 2 earned = 4

        final unstartedToggle = find.text('方案内未修课程（1 门）');
        await tester.ensureVisible(unstartedToggle);
        await tester.pumpAndSettle();
        await tester.tap(unstartedToggle);
        await tester.pumpAndSettle();
        expect(find.text('高级编译原理'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({platform}),
    );

    testWidgets(
      'GradesPage search field uses transparent flat input inside rounded container on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize =
            isDesktop ? const Size(1080, 760) : const Size(360, 780);
        addTearDown(tester.view.reset);
        addTearDown(() => AppColors.setDesktop(false));

        await tester.pumpWidget(
          _themed(
            GradesPage(
              session: _session(),
              initialSnapshot: _sampleSnapshot(),
              autoRefresh: false,
              onBack: () {},
            ),
            desktop: isDesktop,
          ),
        );
        await tester.pumpAndSettle();

        final fieldFinder = find.widgetWithText(TextField, '搜索课程 / 教师 / 类别');
        expect(fieldFinder, findsOneWidget);
        final field = tester.widget<TextField>(fieldFinder);
        final decoration = field.decoration!;
        expect(decoration.filled, isFalse);
        expect(decoration.fillColor, Colors.transparent);
        expect(decoration.border, InputBorder.none);
        expect(decoration.enabledBorder, InputBorder.none);
        expect(decoration.focusedBorder, InputBorder.none);

        final containerFinder = find.ancestor(
          of: fieldFinder,
          matching: find.byType(Container),
        ).first;
        expect(
          tester.getRect(containerFinder).width,
          tester.getRect(fieldFinder).width,
        );
        expect(tester.getRect(containerFinder).height, 36);

        await tester.tap(fieldFinder);
        await tester.pumpAndSettle();
        await tester.enterText(fieldFinder, '矩阵');
        await tester.pumpAndSettle();
        final clearButton = find.ancestor(
          of: find.byIcon(Icons.close_rounded),
          matching: find.byType(IconButton),
        );
        expect(tester.getSize(clearButton).height, lessThanOrEqualTo(32));
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({platform}),
    );

    testWidgets(
      'GradesPage renders fallback summary cleanly when trainingPlan is null on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize =
            isDesktop ? const Size(1080, 760) : const Size(360, 780);
        addTearDown(tester.view.reset);
        addTearDown(() => AppColors.setDesktop(false));

        final noPlan = GradesSnapshot(
          studentId: '20260001',
          updatedAt: DateTime(2026, 12, 27),
          courses: _sampleSnapshot().courses,
        );

        await tester.pumpWidget(
          _themed(
            GradesPage(
              session: _session(),
              initialSnapshot: noPlan,
              autoRefresh: false,
              onBack: () {},
            ),
            desktop: isDesktop,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('培养进度'));
        await tester.pumpAndSettle();
        expect(find.text('课程类别学分汇总'), findsOneWidget);
        expect(find.text('重试同步'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({platform}),
    );
  }
}
