import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/widgets/m3_surfaces.dart';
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

DateTime _w1Sunday() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return today.subtract(Duration(days: today.weekday % 7));
}

TimetableData _data() {
  final w1Monday = _w1Sunday().add(const Duration(days: 1));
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
    ],
  );
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required WeekStart weekStart,
  required bool weekView,
  TimetableOverlay overlay = TimetableOverlay.empty,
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
        timetableDataProvider.overrideWith((_) => _data()),
        timetableAccountProvider.overrideWith((_) => owner),
        timetableOverlayProvider.overrideWith((_) => overlay),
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

Color? _optionColor(WidgetTester tester, String label) {
  final container = tester.widget<Container>(
    find
        .ancestor(of: find.text(label), matching: find.byType(Container))
        .first,
  );
  return (container.decoration as BoxDecoration?)?.color;
}

void main() {
  testWidgets('手机端新增课程周次可选到第 20 周', (tester) async {
    await _pumpPage(tester, weekStart: WeekStart.monday, weekView: true);

    final lastSunday = _w1Sunday().add(const Duration(days: 7));
    final dateLabel = '${lastSunday.month}/${lastSunday.day}';
    final lastColX = tester.getCenter(find.text(dateLabel)).dx;
    final period6Y = tester.getCenter(find.text('6')).dy;
    await tester.longPressAt(Offset(lastColX, period6Y));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('新增课程'), findsOneWidget);
    expect(find.text('第20周'), findsOneWidget);
  });

  testWidgets('编辑自建课程周次可选到第 20 周', (tester) async {
    final overlay = TimetableOverlay.empty.addCourse(
      CourseSession(
        id: 'user-1',
        name: '自建课',
        teacher: '',
        room: '',
        className: '',
        day: 1,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {1},
      ),
    );
    await _pumpPage(
      tester,
      weekStart: WeekStart.monday,
      weekView: true,
      overlay: overlay,
    );

    expect(find.text('自建课'), findsOneWidget);
    await tester.tap(find.text('自建课'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();

    expect(find.text('编辑课程'), findsOneWidget);
    expect(find.text('第20周'), findsOneWidget);
  });

  testWidgets('周/日视图切换按钮无延迟过渡，旧选项立即取消选中', (tester) async {
    await _pumpPage(tester, weekStart: WeekStart.monday, weekView: true);

    final pill = find.byType(M3SegmentedPill<bool>);
    expect(pill, findsOneWidget);
    expect(
      find.descendant(of: pill, matching: find.byType(AnimatedContainer)),
      findsNothing,
    );
    expect(_optionColor(tester, '周视图'), Colors.white);
    expect(_optionColor(tester, '日视图'), Colors.transparent);

    await tester.tap(find.text('日视图'));
    await tester.pump();
    expect(_optionColor(tester, '周视图'), Colors.transparent);
    expect(_optionColor(tester, '日视图'), Colors.white);

    await tester.tap(find.text('周视图'));
    await tester.pump();
    expect(_optionColor(tester, '周视图'), Colors.white);
    expect(_optionColor(tester, '日视图'), Colors.transparent);
  });

  testWidgets('M3SegmentedPill 默认仍保留 AnimatedContainer 过渡', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: M3SegmentedPill<String>(
            options: const [('a', '甲'), ('b', '乙')],
            value: 'a',
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(AnimatedContainer), findsNWidgets(2));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: M3SegmentedPill<String>(
            options: const [('a', '甲'), ('b', '乙')],
            value: 'a',
            onChanged: (_) {},
            animate: false,
          ),
        ),
      ),
    );
    expect(find.byType(AnimatedContainer), findsNothing);
    expect(find.byType(Container), findsWidgets);
  });
}
