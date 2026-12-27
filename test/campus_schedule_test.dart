import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/settings/settings_page.dart';
import 'package:neu_better_pro/features/timetable/campus_schedule_resolver.dart';
import 'package:neu_better_pro/features/timetable/timetable_import.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_page.dart';

class _MemorySettingsStore extends AppSettingsStore {
  Map<String, dynamic> data = {'autoUpdate': false};

  @override
  Future<AppSettings> read() async => AppSettings.fromJson(data);

  @override
  Future<void> save(AppSettings settings) async {
    data = settings.toJson();
  }
}

class _SignedIn extends AuthController {
  @override
  AuthState build() => AuthAuthenticated(
    AuthSession(
      studentId: 'campus-schedule-test',
      displayName: '作息测试',
      cookies: const {},
      createdAt: DateTime.utc(2026, 12, 27),
      source: 'cas',
    ),
  );
}

CourseSession _session({
  required String id,
  String name = '测试课程',
  String room = '',
  String campus = '',
  int day = 1,
  int start = 1,
  int end = 2,
}) => CourseSession(
  id: id,
  name: name,
  teacher: '张老师',
  room: room,
  className: '测试班',
  campus: campus,
  day: day,
  startPeriod: start,
  endPeriod: end,
  weeks: const {1, 2, 3, 4},
);

void main() {
  tearDown(() {
    PeriodTimes.setActiveCampus(CampusSchedule.hunnan);
    AppColors.setDesktop(false);
    AppColors.setDark(false);
  });

  group('PeriodTimes campus schedules', () {
    test('Nanhu starts morning 30 minutes earlier and matches afternoon/evening', () {
      expect(PeriodTimes.startLabel(1, campus: CampusSchedule.nanhu), '08:00');
      expect(PeriodTimes.endLabel(1, campus: CampusSchedule.nanhu), '08:45');
      expect(PeriodTimes.startLabel(2, campus: CampusSchedule.nanhu), '08:55');
      expect(PeriodTimes.endLabel(2, campus: CampusSchedule.nanhu), '09:40');
      expect(PeriodTimes.startLabel(3, campus: CampusSchedule.nanhu), '10:00');
      expect(PeriodTimes.endLabel(3, campus: CampusSchedule.nanhu), '10:45');
      expect(PeriodTimes.startLabel(4, campus: CampusSchedule.nanhu), '10:55');
      expect(PeriodTimes.endLabel(4, campus: CampusSchedule.nanhu), '11:40');

      for (var period = 5; period <= 12; period++) {
        expect(
          PeriodTimes.startMinutes(period, campus: CampusSchedule.nanhu),
          PeriodTimes.startMinutes(period, campus: CampusSchedule.hunnan),
        );
      }
      expect(PeriodTimes.startLabel(1, campus: CampusSchedule.hunnan), '08:30');
      expect(PeriodTimes.endLabel(4, campus: CampusSchedule.hunnan), '12:10');
      expect(PeriodTimes.slotOffset(8 * 60, campus: CampusSchedule.nanhu), 0);
      expect(PeriodTimes.slotOffset(10 * 60, campus: CampusSchedule.nanhu), 2);
      expect(
        PeriodTimes.slotOffset(8 * 60 + 30, campus: CampusSchedule.hunnan),
        0,
      );
      expect(
        PeriodTimes.slotOffset(10 * 60 + 30, campus: CampusSchedule.hunnan),
        2,
      );

      PeriodTimes.setActiveCampus(CampusSchedule.nanhu);
      expect(PeriodTimes.startLabel(1), '08:00');
      expect(PeriodTimes.firstStartMinutesFor(), 8 * 60);
    });
  });

  group('Campus auto-detection', () {
    test('detects explicit campus, Nanhu/Hunnan buildings, dorm hint, and majority vote', () {
      final explicitNanhu = TimetableData(
        termName: 't',
        totalWeeks: 16,
        sessions: [_session(id: '1', campus: '南湖校区', room: '信息学馆')],
      );
      final r1 = detectCampusForTimetable(explicitNanhu);
      expect(r1.campus, CampusSchedule.nanhu);
      expect(r1.matched, isTrue);
      expect(r1.source, '课表教室');

      final nanhuBuildings = TimetableData(
        termName: 't',
        totalWeeks: 16,
        sessions: [
          _session(id: '1', room: '何世礼201'),
          _session(id: '2', room: '大成101'),
          _session(id: '3', room: '冶金馆302'),
        ],
      );
      expect(detectCampusForTimetable(nanhuBuildings).campus, CampusSchedule.nanhu);

      final hunnanBuildings = TimetableData(
        termName: 't',
        totalWeeks: 16,
        sessions: [
          _session(id: '1', room: '1号A307'),
          _session(id: '2', room: '信息A113'),
          _session(id: '3', room: '文管B201'),
          _session(id: '4', room: '生命A102'),
        ],
      );
      expect(detectCampusForTimetable(hunnanBuildings).campus, CampusSchedule.hunnan);

      // 纯「信息学馆」存在两校区歧义，应回退寝室校区提示。
      final ambiguous = TimetableData(
        termName: 't',
        totalWeeks: 16,
        sessions: [_session(id: '1', room: '信息学馆301')],
      );
      expect(detectCampusFromDorm(roomCode: '2600116'), CampusSchedule.nanhu);
      expect(detectCampusFromDorm(roomCode: '3510409'), CampusSchedule.hunnan);
      expect(detectCampusFromDorm(roomCode: '31110101'), CampusSchedule.hunnan);

      final viaNanhuDorm = detectCampusForTimetable(
        ambiguous,
        dormHint: detectCampusFromDorm(roomCode: '2600116'),
      );
      expect(viaNanhuDorm.campus, CampusSchedule.nanhu);
      expect(viaNanhuDorm.matched, isTrue);
      expect(viaNanhuDorm.source, '寝室校区');

      final viaHunnanDorm = detectCampusForTimetable(
        ambiguous,
        dormHint: detectCampusFromDorm(roomCode: '3510409'),
      );
      expect(viaHunnanDorm.campus, CampusSchedule.hunnan);
      expect(viaHunnanDorm.source, '寝室校区');

      // 跨校区按多数投票决定。
      final mixed = TimetableData(
        termName: 't',
        totalWeeks: 16,
        sessions: [
          _session(id: '1', room: '何世礼201'),
          _session(id: '2', room: '大成301'),
          _session(id: '3', room: '1号A201'),
        ],
      );
      expect(detectCampusForTimetable(mixed).campus, CampusSchedule.nanhu);

      // 无任何线索时默认浑南且 matched == false。
      final unknown = detectCampusForTimetable(ambiguous);
      expect(unknown.campus, CampusSchedule.hunnan);
      expect(unknown.matched, isFalse);

      // 区分老建筑馆（南湖）与建筑学馆（浑南）。
      expect(detectCampusFromText('老建筑馆202'), CampusSchedule.nanhu);
      expect(detectCampusFromText('建筑学馆A101'), CampusSchedule.hunnan);
    });

    test('YjsTimetableParser parses XQMC and XQDM campus code', () {
      const payload = '''
{
  "datas": {
    "xspkjgcx": {
      "rows": [
        {
          "WID": "c1",
          "KCMC": "算法分析",
          "SKJS": "王老师",
          "SKDD": "大成101",
          "XQJ": 1,
          "KSJC": 1,
          "JSJC": 2,
          "ZCMC": "1-16周",
          "XQDM": "00"
        },
        {
          "WID": "c2",
          "KCMC": "机器学习",
          "SKJS": "李老师",
          "SKDD": "信息A113",
          "XQJ": 2,
          "KSJC": 3,
          "JSJC": 4,
          "ZCMC": "1-16周",
          "XQMC": "浑南校区"
        }
      ]
    }
  }
}
''';
      final parsed = YjsTimetableParser.parse(payload);
      expect(parsed.sessions[0].campus, '南湖校区');
      expect(parsed.sessions[1].campus, '浑南校区');
      final roundTrip = TimetableData.fromJson(parsed.toJson());
      expect(roundTrip.sessions[0].campus, '南湖校区');
      expect(roundTrip.sessions[1].campus, '浑南校区');
    });

    test('AppSettings persists campusScheduleMode cleanly', () {
      for (final mode in CampusScheduleMode.values) {
        final json = AppSettings(campusScheduleMode: mode).toJson();
        expect(json['campusScheduleMode'], mode.name);
        expect(AppSettings.fromJson(json).campusScheduleMode, mode);
      }
      expect(
        AppSettings.fromJson({'campusScheduleMode': 'invalid'}).campusScheduleMode,
        CampusScheduleMode.auto,
      );
      expect(const AppSettings().campusScheduleMode, CampusScheduleMode.auto);
    });
  });

  group('UI centering and Settings campus schedule switcher', () {
    testWidgets(
      'PC timetable course card centers course name and room text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 820);
        addTearDown(tester.view.reset);

        AppColors.setDesktop(true);
        AppColors.setDark(false);
        final today = DateTime.now();
        final data = TimetableData(
          termName: '2026–2027 秋季学期',
          totalWeeks: 16,
          currentWeek: 1,
          termStartDate: DateTime(today.year, today.month, today.day)
              .subtract(Duration(days: today.weekday - 1)),
          sessions: [
            _session(
              id: 'pc-center',
              name: '高级算法设计',
              room: '何世礼201',
              day: today.weekday,
              start: 1,
              end: 2,
            ),
          ],
        );
        final store = _MemorySettingsStore();
        final controller = AppSettingsController(
          store: store,
          initial: const AppSettings(autoUpdate: false),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith((_) => controller),
              timetableDataProvider.overrideWith((ref) => data),
            ],
            child: const MaterialApp(
              home: Scaffold(body: TimetablePage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final nameFinder = find.text('高级算法设计');
        final roomFinder = find.text('何世礼201');
        expect(nameFinder, findsOneWidget);
        expect(roomFinder, findsOneWidget);

        final nameText = tester.widget<Text>(nameFinder);
        final roomText = tester.widget<Text>(roomFinder);
        expect(nameText.textAlign, TextAlign.center);
        expect(roomText.textAlign, TextAlign.center);

        final column = tester.widget<Column>(
          find.ancestor(of: nameFinder, matching: find.byType(Column)).first,
        );
        expect(column.crossAxisAlignment, CrossAxisAlignment.center);

        final fitted = tester.widget<FittedBox>(
          find.ancestor(of: nameFinder, matching: find.byType(FittedBox)).first,
        );
        expect(fitted.alignment, Alignment.center);
        expect(PeriodTimes.startLabel(1), '08:00');
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets(
      'PC settings timetable tab switches campus schedule between auto/nanhu/hunnan',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1180, 780);
        addTearDown(tester.view.reset);

        final store = _MemorySettingsStore();
        final controller = AppSettingsController(
          store: store,
          initial: const AppSettings(autoUpdate: false),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith((_) => controller),
              authControllerProvider.overrideWith(_SignedIn.new),
              timetableDataProvider.overrideWith(
                (ref) => TimetableData(
                  termName: 't',
                  totalWeeks: 16,
                  sessions: [_session(id: '1', room: '何世礼201')],
                ),
              ),
            ],
            child: const NeuBetterApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('设置'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('课表').last);
        await tester.pumpAndSettle();

        expect(find.text('校区作息时间'), findsOneWidget);
        expect(find.textContaining('已自动识别为南湖校区'), findsOneWidget);
        expect(PeriodTimes.startLabel(1), '08:00');

        await tester.tap(find.text('浑南校区'));
        await tester.pumpAndSettle();
        expect(controller.campusScheduleMode, CampusScheduleMode.hunnan);
        expect(PeriodTimes.startLabel(1), '08:30');

        await tester.tap(find.text('南湖校区'));
        await tester.pumpAndSettle();
        expect(controller.campusScheduleMode, CampusScheduleMode.nanhu);
        expect(PeriodTimes.startLabel(1), '08:00');

        await tester.tap(find.text('自动识别'));
        await tester.pumpAndSettle();
        expect(controller.campusScheduleMode, CampusScheduleMode.auto);
        expect(PeriodTimes.startLabel(1), '08:00');
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets(
      'Mobile settings timetable tab renders and switches campus schedule',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);

        AppColors.setDesktop(false);
        final store = _MemorySettingsStore();
        final controller = AppSettingsController(
          store: store,
          initial: const AppSettings(autoUpdate: false),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith((_) => controller),
              timetableDataProvider.overrideWith(
                (ref) => TimetableData(
                  termName: 't',
                  totalWeeks: 16,
                  sessions: [_session(id: '1', room: '1号A307')],
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(body: MobileSettingsPage(onLogout: () {})),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('课表'));
        await tester.pumpAndSettle();

        expect(find.text('校区作息时间'), findsOneWidget);
        expect(find.textContaining('已自动识别为浑南校区'), findsOneWidget);

        await tester.tap(find.text('南湖校区'));
        await tester.pumpAndSettle();
        expect(controller.campusScheduleMode, CampusScheduleMode.nanhu);
        expect(find.textContaining('当前使用南湖校区作息'), findsOneWidget);

        await tester.tap(find.text('浑南校区'));
        await tester.pumpAndSettle();
        expect(controller.campusScheduleMode, CampusScheduleMode.hunnan);
        expect(find.textContaining('当前使用浑南校区作息'), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  });
}
