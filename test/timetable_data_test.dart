import 'dart:convert';
import 'dart:io';

import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/features/timetable/course_override_store.dart';
import 'package:neu_better_pro/features/timetable/timetable_import.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_overlay.dart';
import 'package:neu_better_pro/features/timetable/timetable_schedule.dart';

void main() {
  group('PeriodTimes', () {
    test('matches the real graduate timetable clock', () {
      expect(PeriodTimes.startMinutes(1), 8 * 60 + 30);
      expect(PeriodTimes.startMinutes(2), 9 * 60 + 25);
      expect(PeriodTimes.startMinutes(3), 10 * 60 + 30);
      expect(PeriodTimes.startMinutes(4), 11 * 60 + 25);
      expect(PeriodTimes.startMinutes(5), 14 * 60);
      expect(PeriodTimes.startMinutes(6), 14 * 60 + 55);
      expect(PeriodTimes.startMinutes(7), 16 * 60);
      expect(PeriodTimes.startMinutes(8), 16 * 60 + 55);
      expect(PeriodTimes.startMinutes(9), 18 * 60 + 30);
      expect(PeriodTimes.startMinutes(10), 19 * 60 + 25);
      expect(PeriodTimes.startMinutes(11), 20 * 60 + 20);
      expect(PeriodTimes.startMinutes(12), 21 * 60 + 15);

      expect(PeriodTimes.startLabel(1), '08:30');
      expect(PeriodTimes.endLabel(1), '09:15');
      expect(PeriodTimes.startLabel(3), '10:30');
      expect(PeriodTimes.startLabel(7), '16:00');
      expect(PeriodTimes.startLabel(11), '20:20');
      expect(PeriodTimes.endLabel(12), '22:00');
    });

    test('matches the real break pattern', () {
      // 09:15 -> 09:25 (10 min), 10:10 -> 10:30 (20 min)
      expect(PeriodTimes.endMinutes(1), PeriodTimes.startMinutes(2) - 10);
      expect(PeriodTimes.endMinutes(2), PeriodTimes.startMinutes(3) - 20);
      expect(PeriodTimes.endMinutes(3), PeriodTimes.startMinutes(4) - 10);
      expect(PeriodTimes.endMinutes(5), PeriodTimes.startMinutes(6) - 10);
      expect(PeriodTimes.endMinutes(6), PeriodTimes.startMinutes(7) - 20);
      expect(PeriodTimes.endMinutes(7), PeriodTimes.startMinutes(8) - 10);
      // Dinner break before the 18:30 evening start.
      expect(PeriodTimes.endMinutes(8), 17 * 60 + 40);
    });

    test('slotOffset aligns exam starts with the period grid', () {
      expect(PeriodTimes.slotOffset(8 * 60 + 30), 0);
      expect(PeriodTimes.slotOffset(10 * 60 + 30), 2);
      expect(PeriodTimes.slotOffset(14 * 60), 4);
      expect(PeriodTimes.slotOffset(16 * 60), 6);
      expect(PeriodTimes.slotOffset(18 * 60 + 30), 8);
      expect(PeriodTimes.slotOffset(19 * 60 + 25), 9);
      expect(PeriodTimes.slotOffset(20 * 60 + 20), 10);
      expect(PeriodTimes.slotOffset(21 * 60 + 15), 11);
      // Break time collapses to the boundary of the next slot.
      expect(PeriodTimes.slotOffset(10 * 60 + 10), 2);
      expect(PeriodTimes.slotOffset(10 * 60 + 20), 2);
    });
  });

  group('parseExams', () {
    const response = '''
{
  "code": "0",
  "datas": {
    "queryMyExamArrangeMent": {
      "stuInfo": {"XH": "2672281", "XM": "测试同学"},
      "arranged": [
        {
          "WID": "exam-1",
          "KCM": "工程伦理",
          "KSRQ": "2026-10-25",
          "KSSJ": "13:50",
          "JSSJ": "15:50",
          "KSSJMS": "2026年10月25日 13:50-15:50(星期日第3场)",
          "JASMC": "1号A307",
          "ZWH": 49,
          "KSLXDM_DISPLAY": "01"
        },
        {
          "WID": "exam-2",
          "KCM": "中国式现代化的理论与实践",
          "KSRQ": "2026-11-11",
          "KSSJ": "13:50",
          "JSSJ": "15:50",
          "JASMC": "信息A113",
          "ZWH": 42
        }
      ],
      "showkeys": ["KCM", "KCH", "KSSJMS", "JASMC", "ZWH"],
      "notArranged": [
        {"KCM": "马克思主义与当代科技", "KSRQ": "2026-12-01"}
      ]
    }
  }
}
''';

    test('parses real arranged fields and skips notArranged', () {
      final exams = YjsTimetableParser.parseExams(response);
      expect(exams, hasLength(2));

      final first = exams.first;
      expect(first.name, '工程伦理');
      expect(first.date, DateTime(2026, 10, 25));
      expect(first.startTime, '13:50');
      expect(first.endTime, '15:50');
      expect(first.room, '1号A307');
      expect(first.seat, '49');
      expect(first.type, '01');

      final second = exams[1];
      expect(second.name, '中国式现代化的理论与实践');
      expect(second.date, DateTime(2026, 11, 11));
      expect(second.room, '信息A113');
      expect(second.seat, '42');
    });

    test('falls back to KSSJMS when KSRQ/KSSJ are absent', () {
      const body = '''
{"datas":{"queryMyExamArrangeMent":{"arranged":[
  {"KCM":"工程管理","KSSJMS":"2026年11月15日 10:20-12:20","JASMC":"1号B101","ZWH":8}
]}}}
''';
      final exams = YjsTimetableParser.parseExams(body);
      expect(exams, hasLength(1));
      expect(exams.single.date, DateTime(2026, 11, 15));
      expect(exams.single.startTime, '10:20');
      expect(exams.single.endTime, '12:20');
      expect(exams.single.room, '1号B101');
      expect(exams.single.seat, '8');
    });

    test('tolerates empty optional values and empty arranged list', () {
      const body = '''
{"datas":{"queryMyExamArrangeMent":{"arranged":[
  {"KCM":"仅课程","KSRQ":"2026-12-01"}
],"notArranged":[{"KCM":"不排考","KSRQ":"2026-12-02"}]}}}
''';
      final exams = YjsTimetableParser.parseExams(body);
      expect(exams, hasLength(1));
      expect(exams.single.name, '仅课程');
      expect(exams.single.startTime, isNull);
      expect(exams.single.endTime, isNull);
      expect(exams.single.room, isEmpty);
      expect(exams.single.seat, isEmpty);

      const empty = '''
{"datas":{"queryMyExamArrangeMent":{"arranged":[],"notArranged":[{"KCM":"不排考"}]}}}
''';
      expect(YjsTimetableParser.parseExams(empty), isEmpty);
    });

    test('shows notArranged exams (with date) when arranged is empty', () {
      const body = '''
{"datas":{"queryMyExamArrangeMent":{"arranged":[],"notArranged":[
  {"KCM":"待排考","KSRQ":"2026-12-02"}
]}}}
''';
      final exams = YjsTimetableParser.parseExams(body);
      expect(exams, hasLength(1));
      expect(exams.single.name, '待排考');
      expect(exams.single.date, DateTime(2026, 12, 2));
      expect(exams.single.startTime, isNull);
    });

    test('returns empty for malformed JSON', () {
      expect(YjsTimetableParser.parseExams('<html>403</html>'), isEmpty);
    });
  });

  group('TimetableData.examsForWeek', () {
    test('logic weeks run from Sunday through Saturday', () {
      final data = TimetableData(
        termName: '2026-2027秋季学期',
        totalWeeks: 16,
        termStartDate: DateTime(2026, 8, 31),
        sessions: const [],
        exams: [
          ExamEntry(id: 'sun1', name: '第1周周日考试', date: DateTime(2026, 8, 30)),
          ExamEntry(id: 'mon1', name: '第1周周一考试', date: DateTime(2026, 8, 31)),
          ExamEntry(id: 'sat1', name: '第1周周六考试', date: DateTime(2026, 9, 5)),
          ExamEntry(id: 'sun2', name: '第2周周日考试', date: DateTime(2026, 9, 6)),
        ],
      );

      expect(data.examsForWeek(1).map((exam) => exam.id), [
        'sun1',
        'mon1',
        'sat1',
      ]);
      expect(data.examsForWeek(2).map((exam) => exam.id), ['sun2']);
      expect(data.weekFor(DateTime(2026, 8, 30)), 1);
      expect(data.weekFor(DateTime(2026, 9, 5)), 1);
      expect(data.weekFor(DateTime(2026, 9, 6)), 2);
    });

    test('returns empty when term start is unknown', () {
      final data = TimetableData(
        termName: '未知',
        totalWeeks: 16,
        sessions: const [],
        exams: [ExamEntry(id: 'a', name: '考试', date: DateTime(2026, 9, 1))],
      );
      expect(data.examsForWeek(1), isEmpty);
    });
  });

  group('考试周覆盖总周次', () {
    final termStart = DateTime(2026, 8, 31); // 第 1 周周一
    final week19Date = DateTime(2027, 1, 4); // 第 19 周周一
    final week20Date = DateTime(2027, 1, 11); // 第 20 周周一

    String timetablePayload(String weekRange) => jsonEncode({
      'datas': {
        'xspkjgcx': {
          'rows': [
            {
              'WID': 'c1',
              'KCMC': '高级算法',
              'SKJS': '王老师',
              'SKDD': '浑南 1-101',
              'XQJ': 1,
              'KSJC': 1,
              'JSJC': 2,
              'ZCMC': weekRange,
              'XNXQMC': '2026–2027 秋季学期',
            },
          ],
        },
      },
    });

    String examPayload(String date) => jsonEncode({
      'datas': {
        'queryMyExamArrangeMent': {
          'arranged': [
            {
              'WID': 'exam-1',
              'KCM': '工程伦理',
              'KSRQ': date,
              'KSSJ': '08:30',
              'JSSJ': '10:00',
            },
          ],
        },
      },
    });

    ExamEntry examOn(DateTime date) => ExamEntry(
      id: 'exam-1',
      name: '工程伦理',
      date: date,
      startTime: '08:30',
      endTime: '10:00',
    );

    test('weekOfDate 与 weekFor 同算法且不截断', () {
      expect(TimetableData.weekOfDate(termStart, termStart), 1);
      expect(TimetableData.weekOfDate(week19Date, termStart), 19);
      expect(TimetableData.weekOfDate(week20Date, termStart), 20);
      expect(TimetableData.weekOfDate(week20Date, null), 0);
    });

    test('effectiveTotalWeeks 取课程周、考试周与当前周的最大值', () {
      expect(TimetableData.effectiveTotalWeeks(18, const [], termStart), 18);
      expect(TimetableData.effectiveTotalWeeks(10, const [], null), 16);
      expect(
        TimetableData.effectiveTotalWeeks(18, [examOn(week20Date)], termStart),
        20,
      );
      // 学期开始前的考试（周次 ≤ 0）被忽略。
      expect(
        TimetableData.effectiveTotalWeeks(
          18,
          [examOn(DateTime(2026, 8, 1))],
          termStart,
        ),
        18,
      );
      // 无学期起点时无法换算考试周，只看基础周次与当前周。
      expect(
        TimetableData.effectiveTotalWeeks(18, [examOn(week20Date)], null),
        18,
      );
      expect(
        TimetableData.effectiveTotalWeeks(18, const [], termStart, currentWeek: 20),
        20,
      );
    });

    test('withExamWeeksCovered 无需扩展返回自身，扩展时保留全部字段', () {
      final base = TimetableData(
        termName: '测试学期',
        totalWeeks: 18,
        currentWeek: 12,
        isSample: true,
        termStartDate: termStart,
        sessions: [
          CourseSession(
            id: 'c1',
            name: '高级算法',
            teacher: '王老师',
            room: '浑南 1-101',
            className: '计算机 2026 级',
            day: 1,
            startPeriod: 1,
            endPeriod: 2,
            weeks: {1, 18},
          ),
        ],
        exams: [examOn(DateTime(2026, 9, 1))],
      );
      expect(base.withExamWeeksCovered(), same(base));

      final withWeek20 = TimetableData(
        termName: base.termName,
        totalWeeks: base.totalWeeks,
        currentWeek: base.currentWeek,
        isSample: base.isSample,
        termStartDate: base.termStartDate,
        sessions: base.sessions,
        exams: [examOn(week20Date)],
      ).withExamWeeksCovered();
      expect(withWeek20.totalWeeks, 20);
      expect(withWeek20.termName, '测试学期');
      expect(withWeek20.currentWeek, 12);
      expect(withWeek20.isSample, isTrue);
      expect(withWeek20.termStartDate, termStart);
      expect(withWeek20.sessions, same(base.sessions));
      expect(withWeek20.exams.single.date, week20Date);
    });

    test('YjsTimetableParser.parse 课程 18 周 + 第 20 周考试 → 20 周', () {
      final data = YjsTimetableParser.parse(
        timetablePayload('1-18周'),
        examBody: examPayload('2027-01-11'),
        termStartDate: termStart,
      );
      expect(data.totalWeeks, 20);
      expect(data.sessions.single.weeks.last, 18);
      expect(data.exams.single.date, week20Date);
    });

    test('YjsTimetableParser.parse 考试第 19 周 → 19 周', () {
      final data = YjsTimetableParser.parse(
        timetablePayload('1-18周'),
        examBody: examPayload('2027-01-04'),
        termStartDate: termStart,
      );
      expect(data.totalWeeks, 19);
    });

    test('YjsTimetableParser.parse 无考试保持课程周次 18', () {
      final data = YjsTimetableParser.parse(
        timetablePayload('1-18周'),
        termStartDate: termStart,
      );
      expect(data.totalWeeks, 18);
    });

    test('YjsTimetableParser.parse 课程 16 周 + 第 20 周考试 → 20 周', () {
      final data = YjsTimetableParser.parse(
        timetablePayload('1-16周'),
        examBody: examPayload('2027-01-11'),
        termStartDate: termStart,
      );
      expect(data.totalWeeks, 20);
    });

    test('YjsTimetableParser.parse 缺少学期起点保持课程周次', () {
      final eighteen = YjsTimetableParser.parse(
        timetablePayload('1-18周'),
        examBody: examPayload('2027-01-11'),
      );
      expect(eighteen.totalWeeks, 18);
      final sixteen = YjsTimetableParser.parse(
        timetablePayload('1-16周'),
        examBody: examPayload('2027-01-11'),
      );
      expect(sixteen.totalWeeks, 16);
    });

    test('YjsTimetableParser.parse currentWeek=20 时总周次至少 20', () {
      final data = YjsTimetableParser.parse(
        timetablePayload('1-18周'),
        currentWeek: 20,
        termStartDate: termStart,
      );
      expect(data.totalWeeks, 20);
      expect(data.currentWeek, 20);
    });

    test('fromJson 旧缓存 totalWeeks=18 按考试日期自动修复为 20', () {
      final restored = TimetableData.fromJson({
        'termName': '2026–2027 秋季学期',
        'totalWeeks': 18,
        'currentWeek': 12,
        'isSample': false,
        'termStartDate': '2026-08-31',
        'sessions': <dynamic>[],
        'exams': [
          {
            'id': 'exam-1',
            'name': '工程伦理',
            'date': '2027-01-11',
            'startTime': '08:30',
            'endTime': '10:00',
            'room': '',
            'seat': '',
            'type': '',
          },
        ],
      });
      expect(restored.totalWeeks, 20);
      expect(restored.exams.single.date, week20Date);
      expect(restored.termStartDate, termStart);
    });

    test('fromJson 无学期起点保持 totalWeeks=18', () {
      final restored = TimetableData.fromJson({
        'termName': '未知学期',
        'totalWeeks': 18,
        'sessions': <dynamic>[],
        'exams': [
          {
            'id': 'exam-1',
            'name': '工程伦理',
            'date': '2027-01-11',
          },
        ],
      });
      expect(restored.totalWeeks, 18);
      expect(restored.termStartDate, isNull);
    });

    test('toJson/fromJson 往返保留扩展后的 totalWeeks 与考试', () {
      final original = TimetableData(
        termName: '2026–2027 秋季学期',
        totalWeeks: 18,
        currentWeek: 12,
        termStartDate: termStart,
        sessions: const [],
        exams: [examOn(week20Date)],
      ).withExamWeeksCovered();
      final roundTrip = TimetableData.fromJson(original.toJson());
      expect(roundTrip.totalWeeks, 20);
      expect(roundTrip.termName, original.termName);
      expect(roundTrip.currentWeek, 12);
      expect(roundTrip.termStartDate, termStart);
      expect(roundTrip.exams.single.id, 'exam-1');
      expect(roundTrip.exams.single.date, week20Date);
      expect(roundTrip.exams.single.startTime, '08:30');
    });

    test('weekFor 与 TimetableSchedule.nowWeek 第 20 周返回 20', () {
      final data = TimetableData(
        termName: '2026–2027 秋季学期',
        totalWeeks: 18,
        currentWeek: 1,
        termStartDate: termStart,
        sessions: const [],
        exams: [examOn(week20Date)],
      ).withExamWeeksCovered();
      expect(data.totalWeeks, 20);
      expect(data.weekFor(week20Date), 20);
      expect(TimetableSchedule(data).nowWeek(week20Date), 20);
      expect(data.examsForWeek(20).single.id, 'exam-1');
    });
  });

  group('课表最大 20 周上限', () {
    final termStart = DateTime(2026, 8, 31); // 第 1 周周一
    final week20Date = DateTime(2027, 1, 11); // 第 20 周周一
    final week18Date = DateTime(2026, 12, 28); // 第 18 周周一

    CourseSession course(String id, Set<int> weeks) => CourseSession(
      id: id,
      name: id,
      teacher: '',
      room: '',
      className: '',
      day: 1,
      startPeriod: 1,
      endPeriod: 2,
      weeks: weeks,
    );

    test('weekLimit 至少为 20，超出时跟随 totalWeeks', () {
      expect(
        TimetableData(
          termName: '',
          totalWeeks: 16,
          sessions: const [],
        ).weekLimit,
        20,
      );
      expect(
        TimetableData(
          termName: '',
          totalWeeks: 18,
          sessions: const [],
        ).weekLimit,
        20,
      );
      expect(
        TimetableData(
          termName: '',
          totalWeeks: 22,
          sessions: const [],
        ).weekLimit,
        22,
      );
    });

    test('totalWeeks=18 无考试时 weekFor/nowWeek 第 20 周仍返回 20', () {
      final data = TimetableData(
        termName: '2026–2027 秋季学期',
        totalWeeks: 18,
        currentWeek: 1,
        termStartDate: termStart,
        sessions: const [],
      );
      expect(data.weekFor(week20Date), 20);
      expect(TimetableSchedule(data).nowWeek(week20Date), 20);
    });

    test('effectiveTotalWeeks 与 withExamWeeksCovered 计入 sessions 第 20 周', () {
      final sessions = [course('c20', {1, 20})];
      expect(
        TimetableData.effectiveTotalWeeks(
          18,
          const [],
          null,
          sessions: sessions,
        ),
        20,
      );
      final base = TimetableData(
        termName: '测试学期',
        totalWeeks: 18,
        currentWeek: 5,
        termStartDate: termStart,
        sessions: sessions,
      );
      final covered = base.withExamWeeksCovered();
      expect(covered.totalWeeks, 20);
      expect(covered.sessions, same(sessions));
      expect(covered.currentWeek, 5);
    });

    test('fromJson 旧缓存 totalWeeks=18 含第 20 周课程 → 20', () {
      final restored = TimetableData.fromJson({
        'termName': '2026–2027 秋季学期',
        'totalWeeks': 18,
        'currentWeek': 1,
        'sessions': [
          {
            'id': 'c20',
            'name': '第20周课',
            'teacher': '',
            'room': '',
            'className': '',
            'day': 1,
            'startPeriod': 1,
            'endPeriod': 2,
            'weeks': [1, 20],
          },
        ],
      });
      expect(restored.totalWeeks, 20);
    });

    test('sessionsOnDate 第 20 周只匹配第 20 周课程，不回退到第 18 周', () {
      final data = TimetableData(
        termName: '2026–2027 秋季学期',
        totalWeeks: 18,
        currentWeek: 1,
        termStartDate: termStart,
        sessions: [course('week18', {18}), course('week20', {20})],
      );
      final schedule = TimetableSchedule(data);
      expect(schedule.sessionsOnDate(week20Date).map((s) => s.id), ['week20']);
      expect(schedule.sessionsOnDate(week18Date).map((s) => s.id), ['week18']);
    });
  });

  group('TimetableSchedule', () {
    final data = TimetableData(
      termName: '2026-2027秋季学期',
      totalWeeks: 16,
      currentWeek: 11,
      termStartDate: DateTime(2026, 8, 31),
      sessions: [
        CourseSession(
          id: 'a',
          name: '测试课程',
          teacher: '老师',
          room: 'A101',
          className: '测试班',
          day: 3,
          startPeriod: 5,
          endPeriod: 6,
          weeks: {11},
        ),
      ],
      exams: [
        ExamEntry(
          id: 'e1',
          name: '本周考试',
          date: DateTime(2026, 11, 11),
          startTime: '13:50',
          endTime: '15:50',
        ),
        ExamEntry(id: 'e2', name: '下周考试', date: DateTime(2026, 11, 18)),
      ],
    );

    test('computes week starts and current week from the calendar', () {
      final schedule = TimetableSchedule(data);
      expect(schedule.weekStartFor(1), DateTime(2026, 8, 30));
      expect(schedule.weekStartFor(11), DateTime(2026, 11, 8));
      expect(schedule.logicWeekStartFor(1), DateTime(2026, 8, 30));
      expect(schedule.logicWeekStartFor(11), DateTime(2026, 11, 8));
      expect(schedule.nowWeek(DateTime(2026, 11, 11)), 11);
      expect(schedule.nowWeek(DateTime(2026, 11, 8)), 11);
      expect(schedule.nowWeek(DateTime(2026, 11, 7)), 10);
      expect(schedule.isWeekToday(11, now: DateTime(2026, 11, 11)), isTrue);
      expect(schedule.isWeekToday(10, now: DateTime(2026, 11, 11)), isFalse);

      final mondayDisplay = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      );
      expect(mondayDisplay.weekStartFor(1), DateTime(2026, 8, 31));
      expect(mondayDisplay.weekStartFor(11), DateTime(2026, 11, 9));
    });

    test('logic week exams and page window exams are consistent', () {
      final mondaySchedule = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      );
      expect(mondaySchedule.examsForLogicWeek(11).map((e) => e.id), ['e1']);
      expect(mondaySchedule.examsForLogicWeek(12).map((e) => e.id), ['e2']);
      // 周一起始显示页：第 11 周窗口为 11/9（周一）～11/15（周日），e1(11/11) 在内。
      expect(mondaySchedule.examsForPage(11).map((e) => e.id), ['e1']);
      expect(mondaySchedule.allExams.map((e) => e.id), ['e1', 'e2']);
    });

    test('last Sunday column in Monday display belongs to next logic week', () {
      final schedule = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      );
      final dates = schedule.datesForPage(11);
      expect(dates.first, DateTime(2026, 11, 9)); // 周一
      expect(dates.last, DateTime(2026, 11, 15)); // 周日（下一逻辑周第一天）
      for (var i = 1; i < dates.length; i++) {
        expect(dates[i].difference(dates[i - 1]).inDays, 1);
      }
      expect(schedule.logicWeekOf(dates.first), 11);
      expect(schedule.logicWeekOf(dates.last), 12);
      expect(schedule.dateForWeekDay(12, 7), DateTime(2026, 11, 15));
      expect(schedule.dateForWeekDay(11, 7), DateTime(2026, 11, 8));
    });

    test('displayWeekFor maps Sunday to the page containing it', () {
      final monday = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      );
      final sunday = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.sunday,
      );
      // 2026-08-31 是周一；2026-09-06 是逻辑周 2 的周日。
      final logicWeek2Sunday = DateTime(2026, 9, 6);
      expect(monday.logicWeekOf(logicWeek2Sunday), 2);
      expect(monday.displayWeekFor(logicWeek2Sunday), 1);
      final pageDates = monday.datesForPage(1);
      expect(pageDates.first, DateTime(2026, 8, 31));
      expect(pageDates.last, logicWeek2Sunday);
      expect(pageDates.contains(logicWeek2Sunday), isTrue);

      // 周一～周六日期仍停留在逻辑周本身。
      expect(monday.displayWeekFor(DateTime(2026, 9, 7)), 2);
      expect(monday.displayWeekFor(DateTime(2026, 9, 12)), 2);

      // 周日起始时显示页与逻辑周一致，不回溯。
      expect(sunday.displayWeekFor(logicWeek2Sunday), 2);

      // 第 1 逻辑周周日不会回退到第 0 页。
      expect(monday.logicWeekOf(DateTime(2026, 8, 30)), 1);
      expect(monday.displayWeekFor(DateTime(2026, 8, 30)), 1);
    });

    test('selects the next session by logic week boundary', () {
      final schedule = TimetableSchedule(data);
      final next = schedule.nextSession(now: DateTime(2026, 11, 11, 9));
      expect(next?.$1.name, '测试课程');
      expect(next?.$2, '');
      // 周四课后，第 11 逻辑周（周日 11/8～周六 11/14）已无其它课，返回 null。
      expect(schedule.nextSession(now: DateTime(2026, 11, 12, 9)), isNull);
    });

    test('假期或非教学周不误显示第 1 周或末周课程', () {
      final schedule = TimetableSchedule(data);
      // 2026-08-30 为第 1 周周日，2026-08-29 为开学前；2027-02-01 为结课后。
      expect(schedule.isDateInTerm(DateTime(2026, 11, 11)), isTrue);
      expect(schedule.activeNowWeek(DateTime(2026, 11, 11)), 11);
      expect(schedule.isDateInTerm(DateTime(2026, 8, 29)), isFalse);
      expect(schedule.activeNowWeek(DateTime(2026, 8, 29)), isNull);
      expect(schedule.sessionsOnDate(DateTime(2026, 8, 29)), isEmpty);
      expect(schedule.isDateInTerm(DateTime(2027, 2, 1)), isFalse);
      expect(schedule.activeNowWeek(DateTime(2027, 2, 1)), isNull);
      expect(schedule.sessionsOnDate(DateTime(2027, 2, 1)), isEmpty);
      expect(schedule.nextSession(now: DateTime(2027, 2, 1, 8)), isNull);
    });

    test('isSameTerm 与 availableTerms JSON 往返', () {
      final a = TimetableData(
        termName: '2026–2027 秋季学期',
        termCode: '20261',
        totalWeeks: 18,
        sessions: const [],
        availableTerms: const [
          AcademicTerm(code: '20262', name: '2026–2027 春季学期'),
          AcademicTerm(code: '20261', name: '2026–2027 秋季学期', isCurrent: true),
        ],
      );
      final b = TimetableData.fromJson(a.toJson());
      final c = TimetableData(
        termName: '2026–2027 春季学期',
        termCode: '20262',
        totalWeeks: 18,
        sessions: const [],
      );
      expect(a.isSameTerm(b), isTrue);
      expect(a.isSameTerm(c), isFalse);
      expect(b.availableTerms.map((t) => t.code), ['20262', '20261']);
      expect(b.availableTerms.last.isCurrent, isTrue);
    });

    test('YjsTimetableParser 支持任意学期名格式化与空未来学期 allowEmpty', () {
      final emptyPayload = jsonEncode({
        'datas': {
          'xspkjgcx': {'rows': []},
        },
      });
      final parsed = YjsTimetableParser.parse(
        emptyPayload,
        termCode: '20262',
        allowEmpty: true,
      );
      expect(parsed.termCode, '20262');
      expect(parsed.termName, '2026–2027 春季学期');
      expect(parsed.sessions, isEmpty);
    });

    test('CourseOverrideStore 按学期隔离并仅迁移旧文件一次', () async {
      final dir = await Directory.systemTemp.createTemp('override_term_test_');
      AccountScope.setStorageRootForTest(dir.path);
      addTearDown(() async {
        AccountScope.setStorageRootForTest(null);
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final legacy = const CourseOverrideStore(account: '20260001');
      final overlay = TimetableOverlay.empty.addCourse(
        const CourseSession(
          id: 'user-1',
          name: '自定义课',
          teacher: '',
          room: '',
          className: '',
          day: 1,
          startPeriod: 1,
          endPeriod: 2,
          weeks: {1},
        ),
      );
      await legacy.save(overlay);

      final fall = const CourseOverrideStore(
        account: '20260001',
        termCode: '20261',
        migrateLegacy: true,
      );
      final spring = const CourseOverrideStore(
        account: '20260001',
        termCode: '20262',
        migrateLegacy: true,
      );
      expect((await fall.read()).added.map((s) => s.id), ['user-1']);
      expect((await spring.read()).isEmpty, isTrue);
      await fall.clear();
      expect((await fall.read()).isEmpty, isTrue);
    });
  });
}
