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
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(390, 844);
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
      child: const MaterialApp(
        home: Scaffold(body: TimetablePage(compact: true, mobile: true)),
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
      find.descendant(
        of: sheet,
        matching: find.textContaining('08:30–10:00'),
      ),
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

    await tester.tap(
      find.descendant(of: sheet, matching: find.text('工程伦理')),
    );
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
