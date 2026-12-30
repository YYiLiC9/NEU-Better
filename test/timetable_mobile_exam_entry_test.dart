import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_overlay.dart';
import 'package:neu_better_pro/features/timetable/timetable_page.dart';

class _MemoryStore extends AppSettingsStore {
  _MemoryStore(this.settings);

  AppSettings settings;

  @override
  Future<AppSettings> read() async => settings;

  @override
  Future<void> save(AppSettings next) async {
    settings = next;
  }
}

TimetableData _data({List<ExamEntry> exams = const []}) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final w1Monday = today
      .subtract(Duration(days: today.weekday % 7))
      .add(const Duration(days: 1));
  return TimetableData(
    termName: '测试学期',
    totalWeeks: 16,
    currentWeek: 1,
    termStartDate: w1Monday,
    sessions: [
      CourseSession(
        id: 's1',
        name: '高级算法',
        teacher: '',
        room: '',
        className: '',
        day: 1,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {1},
      ),
    ],
    exams: exams,
  );
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required TimetableData data,
  Size size = const Size(390, 844),
  double textScale = 1.0,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final store = _MemoryStore(const AppSettings());
  final controller = AppSettingsController(
    store: store,
    initial: store.settings,
  );
  final owner = AccountScope.scopedName('timetable');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsProvider.overrideWith((_) => controller),
        timetableDataProvider.overrideWith((_) => data),
        timetableAccountProvider.overrideWith((_) => owner),
        timetableOverlayProvider.overrideWith((_) => TimetableOverlay.empty),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: const Scaffold(
              body: TimetablePage(compact: true, mobile: true),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pumpAndSettle();
}

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final endedDate = today.subtract(const Duration(days: 1));
  final tomorrow = today.add(const Duration(days: 1));
  final dayAfter = today.add(const Duration(days: 2));

  testWidgets('手机端考试入口角标仅统计未考并可打开考试安排列表与详情', (tester) async {
    final data = _data(
      exams: [
        ExamEntry(
          id: 'e1',
          name: '工程伦理',
          date: endedDate,
          startTime: '08:30',
          endTime: '10:00',
          room: '1号A307',
          seat: '49',
          type: '闭卷',
        ),
        ExamEntry(
          id: 'e2',
          name: '机器学习',
          date: tomorrow,
          startTime: '14:00',
          endTime: '16:00',
          room: '信息A113',
        ),
        ExamEntry(
          id: 'e3',
          name: '高级算法',
          date: dayAfter,
          startTime: '09:00',
          endTime: '11:00',
        ),
      ],
    );
    await _pumpPage(tester, data: data);

    expect(find.byIcon(Icons.event_note_outlined), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    final entryButton = find.ancestor(
      of: find.text('考试'),
      matching: find.byType(InkWell),
    );
    expect(
      find.descendant(of: entryButton, matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entryButton, matching: find.text('3')),
      findsNothing,
    );

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);

    expect(
      find.descendant(of: sheet, matching: find.text('考试安排')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('共 3 场')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('工程伦理')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('机器学习')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('高级算法')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('${endedDate.month}/${endedDate.day}'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('${tomorrow.month}/${tomorrow.day}'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.textContaining('08:30–10:00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.textContaining('1号A307')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('全部')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('未考')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: sheet, matching: find.text('未考')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheet, matching: find.text('共 2 场')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('工程伦理')),
      findsNothing,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('机器学习')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('高级算法')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: sheet, matching: find.text('全部')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheet, matching: find.text('工程伦理')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: sheet, matching: find.text('工程伦理')));
    await tester.pumpAndSettle();

    final detailDialog = find.byType(Dialog);
    expect(detailDialog, findsOneWidget);
    expect(
      find.descendant(
        of: detailDialog,
        matching: find.text(
          '${endedDate.year}年${endedDate.month}月${endedDate.day}日',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detailDialog, matching: find.text('08:30–10:00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detailDialog, matching: find.text('1号A307')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detailDialog, matching: find.text('49')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detailDialog, matching: find.text('完成')),
      findsOneWidget,
    );
  });

  testWidgets('手机端无考试数据时仍可打开入口并显示空态', (tester) async {
    await _pumpPage(tester, data: _data());

    expect(find.text('考试'), findsOneWidget);
    expect(find.text('0'), findsNothing);

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();

    expect(find.text('考试安排'), findsOneWidget);
    expect(find.text('本学期暂无考试安排'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
  });

  testWidgets('手机端考试安排弹窗可关闭', (tester) async {
    await _pumpPage(
      tester,
      data: _data(
        exams: [
          ExamEntry(
            id: 'e1',
            name: '工程伦理',
            date: tomorrow,
            startTime: '08:30',
            endTime: '10:00',
          ),
        ],
      ),
    );

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();
    expect(find.text('考试安排'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('考试安排'), findsNothing);
  });

  testWidgets('手机端考试全部已考时按钮仍存在且不显示角标', (tester) async {
    await _pumpPage(
      tester,
      data: _data(
        exams: [
          ExamEntry(
            id: 'e1',
            name: '工程伦理',
            date: endedDate,
            startTime: '08:30',
            endTime: '10:00',
          ),
          ExamEntry(
            id: 'e2',
            name: '机器学习',
            date: today.subtract(const Duration(days: 2)),
            startTime: '14:00',
            endTime: '16:00',
          ),
        ],
      ),
    );

    expect(find.byIcon(Icons.event_note_outlined), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    final entryButton = find.ancestor(
      of: find.text('考试'),
      matching: find.byType(InkWell),
    );
    expect(
      find.descendant(of: entryButton, matching: find.text('0')),
      findsNothing,
    );
    expect(
      find.descendant(of: entryButton, matching: find.text('2')),
      findsNothing,
    );

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('考试安排')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('共 2 场')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('工程伦理')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('机器学习')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: sheet, matching: find.text('未考')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheet, matching: find.text('暂无未考考试')),
      findsOneWidget,
    );
  });

  testWidgets('手机端考试弹窗字号放大且少量考试时自适应收缩', (tester) async {
    await _pumpPage(
      tester,
      data: _data(
        exams: [
          ExamEntry(
            id: 'e1',
            name: '机器学习',
            date: tomorrow,
            startTime: '14:00',
            endTime: '16:00',
            room: '信息A113',
            seat: '12',
            type: '闭卷',
          ),
        ],
      ),
    );

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));

    final sheetSize = tester.getSize(sheet);
    expect(sheetSize.height, lessThan(844 * 0.55));

    final titleStyle = tester.widget<Text>(inSheet('机器学习')).style;
    expect(titleStyle?.fontSize, greaterThanOrEqualTo(15));
    final timeStyle = tester
        .widget<Text>(
          find.descendant(
            of: sheet,
            matching: find.textContaining('14:00–16:00'),
          ),
        )
        .style;
    expect(timeStyle?.fontSize, greaterThanOrEqualTo(13));
    final dateStyle = tester
        .widget<Text>(inSheet('${tomorrow.month}/${tomorrow.day}'))
        .style;
    expect(dateStyle?.fontSize, greaterThanOrEqualTo(17));
    final filterStyle = tester.widget<Text>(inSheet('全部')).style;
    expect(filterStyle?.fontSize, greaterThanOrEqualTo(12));
  });

  testWidgets('手机端考试弹窗多场考试时限制高度且标题与筛选吸顶', (tester) async {
    await _pumpPage(
      tester,
      data: _data(
        exams: [
          for (var i = 1; i <= 20; i++)
            ExamEntry(
              id: 'e$i',
              name: '考试科目 $i',
              date: tomorrow.add(Duration(days: i)),
              startTime: '09:00',
              endTime: '11:00',
              room: '综合教学馆 A${100 + i}',
            ),
        ],
      ),
    );

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    final sheetRect = tester.getRect(sheet);
    expect(sheetRect.height, lessThanOrEqualTo(844 * 0.82 + 1));
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    final headerTopBefore = tester.getTopLeft(inSheet('考试安排')).dy;
    final filterTopBefore = tester.getTopLeft(inSheet('未考')).dy;
    final firstRowTopBefore = tester.getTopLeft(inSheet('考试科目 1')).dy;
    expect(inSheet('考试科目 18'), findsNothing);

    await tester.drag(inSheet('考试科目 2'), const Offset(0, -1500));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(inSheet('考试安排')).dy,
      closeTo(headerTopBefore, 0.5),
    );
    expect(tester.getTopLeft(inSheet('未考')).dy, closeTo(filterTopBefore, 0.5));
    expect(inSheet('考试科目 18'), findsOneWidget);
    expect(inSheet('考试科目 1'), findsNothing);
    expect(firstRowTopBefore, greaterThan(0));
  });

  testWidgets('窄屏大字体与超长考试信息下考试弹窗无溢出', (tester) async {
    await _pumpPage(
      size: const Size(360, 800),
      textScale: 1.3,
      tester,
      data: _data(
        exams: [
          ExamEntry(
            id: 'e1',
            name: '面向对象程序设计与系统架构原理（双语创新实验班期末闭卷统考）',
            date: today,
            startTime: '14:00',
            endTime: '16:00',
            room: '浑南校区综合教学楼地下一层超级特长阶梯教室 B1-108',
            seat: 'B108-056',
            type: '闭卷笔试含机考综合考核',
          ),
        ],
      ),
    );

    // 课表页头部按钮行在 360px+1.3x 下存在既有溢出，先排空再单独校验弹窗自身布局。
    expect(tester.takeException(), isNotNull);

    await tester.tap(find.text('考试'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('考试安排'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  test('isExamEnded 按结束时间与缺省时间规则判定', () {
    final day = DateTime(2026, 1, 10);
    final timed = ExamEntry(
      id: 'timed',
      name: '定时考试',
      date: day,
      startTime: '08:30',
      endTime: '10:00',
    );
    expect(isExamEnded(timed, DateTime(2026, 1, 10, 9, 59)), isFalse);
    expect(isExamEnded(timed, DateTime(2026, 1, 10, 10)), isTrue);

    final startOnly = ExamEntry(
      id: 'start-only',
      name: '仅开始时间',
      date: day,
      startTime: '08:30',
    );
    expect(isExamEnded(startOnly, DateTime(2026, 1, 10, 9, 14)), isFalse);
    expect(isExamEnded(startOnly, DateTime(2026, 1, 10, 9, 15)), isTrue);

    final dateOnly = ExamEntry(id: 'date-only', name: '仅日期', date: day);
    expect(isExamEnded(dateOnly, DateTime(2026, 1, 10, 23, 59)), isFalse);
    expect(isExamEnded(dateOnly, DateTime(2026, 1, 11)), isTrue);
  });
}
