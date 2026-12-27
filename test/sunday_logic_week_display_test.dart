import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/settings/settings_page.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_overlay.dart';
import 'package:neu_better_pro/features/timetable/timetable_page.dart';
import 'package:neu_better_pro/features/timetable/timetable_schedule.dart';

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

TimetableData _data() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final w1Sunday = today.subtract(Duration(days: today.weekday % 7));
  final w1Monday = w1Sunday.add(const Duration(days: 1));
  final w2Sunday = w1Sunday.add(const Duration(days: 7));
  return TimetableData(
    termName: '测试学期',
    totalWeeks: 16,
    currentWeek: 1,
    termStartDate: w1Monday,
    sessions: [
      CourseSession(
        id: 'w1-sun',
        name: 'W1周日课',
        teacher: '',
        room: '',
        className: '',
        day: 7,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {1},
      ),
      CourseSession(
        id: 'w2-sun',
        name: 'W2周日课',
        teacher: '',
        room: '',
        className: '',
        day: 7,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {2},
      ),
    ],
    exams: [
      ExamEntry(
        id: 'exam-w1',
        name: 'W1周日考',
        date: w1Sunday.add(const Duration(hours: 8)),
      ),
      ExamEntry(
        id: 'exam-w2',
        name: 'W2周日考',
        date: w2Sunday.add(const Duration(hours: 8)),
      ),
    ],
  );
}

TimetableData _dataWithTodayInWeek2() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final termStartMonday = _w1Sunday()
      .add(const Duration(days: 1))
      .subtract(const Duration(days: 7));
  return TimetableData(
    termName: '测试学期',
    totalWeeks: 16,
    currentWeek: 2,
    termStartDate: termStartMonday,
    sessions: [
      CourseSession(
        id: 'today-course',
        name: '今日课程',
        teacher: '',
        room: '',
        className: '',
        day: today.weekday,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {2},
      ),
    ],
  );
}

Future<_MemoryStore> _pumpPage(
  WidgetTester tester, {
  required WeekStart weekStart,
  required bool weekView,
  TimetableData? data,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final store = _MemoryStore(
    AppSettings(weekStart: weekStart, timetableWeekView: weekView),
  );
  final controller = AppSettingsController(
    store: store,
    initial: store.settings,
  );
  final owner = AccountScope.scopedName('timetable');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsProvider.overrideWith((_) => controller),
        timetableDataProvider.overrideWith((_) => data ?? _data()),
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
  return store;
}

DateTime _w1Sunday() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return today.subtract(Duration(days: today.weekday % 7));
}

void main() {
  testWidgets(
    'Monday display page shows consecutive dates with next logic week Sunday last',
    (tester) async {
      await _pumpPage(tester, weekStart: WeekStart.monday, weekView: true);

      final monday = _w1Sunday().add(const Duration(days: 1));
      final lastSunday = _w1Sunday().add(const Duration(days: 7));
      final mondayLabel = '${monday.month}/${monday.day}';
      final lastSundayLabel = '${lastSunday.month}/${lastSunday.day}';
      expect(find.text(mondayLabel), findsOneWidget);
      expect(find.text(lastSundayLabel), findsOneWidget);
      expect(
        tester.getCenter(find.text(mondayLabel)).dx,
        lessThan(tester.getCenter(find.text(lastSundayLabel)).dx),
      );

      // 第 1 周窗口最后一列是下一逻辑周的周日，所以显示 W2 的课与考试。
      expect(find.text('W2周日课'), findsOneWidget);
      expect(find.text('W1周日课'), findsNothing);
      expect(find.text('W2周日考'), findsOneWidget);
      expect(find.text('W1周日考'), findsNothing);
    },
  );

  testWidgets('Sunday display page matches logic week Sunday through Saturday', (
    tester,
  ) async {
    await _pumpPage(tester, weekStart: WeekStart.sunday, weekView: true);
    expect(find.text('W1周日课'), findsOneWidget);
    expect(find.text('W2周日课'), findsNothing);
    expect(find.text('W1周日考'), findsOneWidget);
  });

  testWidgets('今天 button highlights only on current week or current day', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      weekStart: WeekStart.monday,
      weekView: true,
    );
    Material todayMaterial() => tester.widget<Material>(
      find.ancestor(of: find.text('今天'), matching: find.byType(Material)).first,
    );
    final highlighted = todayMaterial().color;
    // 当前周应为高亮（primaryContainer）。
    expect(highlighted, isNotNull);

    // 切到下一周：取消高亮。
    await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(todayMaterial().color, isNot(highlighted));

    // 点「今天」回到本周：重新高亮。
    await tester.tap(find.text('今天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(todayMaterial().color, highlighted);
  });

  testWidgets('今天 button in day view highlights only on today', (tester) async {
    await _pumpPage(
      tester,
      weekStart: WeekStart.monday,
      weekView: false,
    );
    Material todayMaterial() => tester.widget<Material>(
      find.ancestor(of: find.text('今天'), matching: find.byType(Material)).first,
    );
    // 周日时今天可能不在初始显示页内，先点「今天」确保处于高亮态。
    await tester.tap(find.text('今天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final highlighted = todayMaterial().color;
    expect(highlighted, isNotNull);

    // 在日视图中切到别的日期（点周二的标签，若今天就是周二则点周三）。
    final otherDayLabel = DateTime.now().weekday == 2 ? '周三' : '周二';
    await tester.tap(find.text(otherDayLabel).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(todayMaterial().color, isNot(highlighted));

    await tester.tap(find.text('今天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(todayMaterial().color, highlighted);
  });

  testWidgets(
    'long-pressing last Sunday column defaults to next logic week and labels date',
    (tester) async {
      final lastSunday = _w1Sunday().add(const Duration(days: 7));
      final dateLabel = '${lastSunday.month}/${lastSunday.day}';

      await _pumpPage(tester, weekStart: WeekStart.monday, weekView: true);
      expect(find.text(dateLabel), findsOneWidget);

      final lastColX = tester.getCenter(find.text(dateLabel)).dx;
      final period6Y = tester.getCenter(find.text('6')).dy;
      final blankSpot = Offset(lastColX, period6Y);
      await tester.longPressAt(blankSpot);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text('新增课程'), findsOneWidget);
      expect(find.text('星期（软件按周日～周六为一周）'), findsOneWidget);
      // 默认第 2 周 chip 显示最后一列周日的日期标签，说明默认落在下一逻辑周。
      expect(find.text('第2周'), findsOneWidget);
      expect(find.text(dateLabel), findsWidgets);
    },
  );

  testWidgets('day view uses the exact calendar date on Monday display boundary', (
    tester,
  ) async {
    await _pumpPage(tester, weekStart: WeekStart.monday, weekView: false);
    final lastSunday = _w1Sunday().add(const Duration(days: 7));
    final dateLabel = '${lastSunday.month}/${lastSunday.day}';

    await tester.ensureVisible(find.text(dateLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(dateLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('W2周日课'), findsOneWidget);
    expect(find.text('W1周日课'), findsNothing);
    expect(find.text('W2周日考'), findsOneWidget);
  });

  testWidgets(
    '周一显示页周视图点今天停在包含今天的页并显示今天日期',
    (tester) async {
      final data = _dataWithTodayInWeek2();
      await _pumpPage(
        tester,
        weekStart: WeekStart.monday,
        weekView: true,
        data: data,
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expectedWeek = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      ).displayWeekFor(now);
      final todayLabel = '${today.month}/${today.day}';

      expect(find.text('第 $expectedWeek 周'), findsOneWidget);
      expect(find.text(todayLabel), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('第 $expectedWeek 周'), findsNothing);

      await tester.tap(find.text('今天'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('第 $expectedWeek 周'), findsOneWidget);
      expect(find.text(todayLabel), findsOneWidget);
    },
  );

  testWidgets(
    '周一显示页日视图点今天选中今天并高亮日期标签',
    (tester) async {
      final data = _dataWithTodayInWeek2();
      await _pumpPage(
        tester,
        weekStart: WeekStart.monday,
        weekView: false,
        data: data,
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expectedWeek = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      ).displayWeekFor(now);
      final todayLabel = '${today.month}/${today.day}';

      bool chipIsActive() {
        final scheme = Theme.of(tester.element(find.text(todayLabel))).colorScheme;
        final chips = tester.widgetList<AnimatedContainer>(
          find.ancestor(
            of: find.text(todayLabel),
            matching: find.byType(AnimatedContainer),
          ),
        );
        return chips.any((chip) {
          final decoration = chip.decoration;
          return decoration is BoxDecoration &&
              decoration.color == scheme.primary;
        });
      }

      expect(find.text('第 $expectedWeek 周'), findsOneWidget);
      expect(find.text(todayLabel), findsOneWidget);
      expect(find.text('今日课程'), findsOneWidget);
      expect(chipIsActive(), isTrue);

      await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('第 $expectedWeek 周'), findsNothing);

      await tester.tap(find.text('今天'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('第 $expectedWeek 周'), findsOneWidget);
      expect(find.text(todayLabel), findsOneWidget);
      expect(find.text('今日课程'), findsOneWidget);
      expect(chipIsActive(), isTrue);
    },
  );

  testWidgets('mobile settings page shows the required week start reminder', (
    tester,
  ) async {
    final store = _MemoryStore(const AppSettings());
    final controller = AppSettingsController(
      store: store,
      initial: store.settings,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => controller)],
        child: MaterialApp(
          home: MobileSettingsPage(onLogout: () {}),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('课表').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(
      find.text('学校默认周日为起始日，此处只修改课表显示逻辑'),
      findsOneWidget,
    );
  });
}
