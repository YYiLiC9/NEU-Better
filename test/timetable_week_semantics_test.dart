import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_schedule.dart';

void main() {
  final termStart = DateTime(2026, 8, 30);
  final sundayCourse = CourseSession(
    id: 'sunday-w18',
    name: '第18周周日课',
    teacher: '老师',
    room: 'A101',
    className: '测试班',
    day: 7,
    startPeriod: 1,
    endPeriod: 2,
    weeks: const {18},
  );
  final data = TimetableData(
    termName: '2026-2027秋季学期',
    totalWeeks: 18,
    currentWeek: 18,
    termStartDate: termStart,
    sessions: [sundayCourse],
  );

  group('课表逻辑周（周日～周六）', () {
    test('2026-12-27 周日属于第 18 周，12/28 周一仍属第 18 周', () {
      expect(data.weekFor(DateTime(2026, 12, 26)), 17);
      expect(data.weekFor(DateTime(2026, 12, 27)), 18);
      expect(data.weekFor(DateTime(2026, 12, 28)), 18);
      expect(data.weekFor(DateTime(2027, 1, 2)), 18);
      expect(data.weekFor(DateTime(2027, 1, 3)), 19);
    });

    test('dateForWeekDay 按逻辑周映射：周日为第 1 天，周一为第 2 天', () {
      final schedule = TimetableSchedule(data);
      expect(schedule.dateForWeekDay(18, 7), DateTime(2026, 12, 27));
      expect(schedule.dateForWeekDay(18, 1), DateTime(2026, 12, 28));
    });
  });

  group('周一显示页', () {
    final schedule = TimetableSchedule(
      data,
      weekStartSetting: WeekStart.monday,
    );

    test('周日逻辑周为 18，显示页归属上一页 17', () {
      expect(schedule.logicWeekOf(DateTime(2026, 12, 27)), 18);
      expect(schedule.displayWeekFor(DateTime(2026, 12, 27)), 17);
      expect(schedule.weekStartFor(17), DateTime(2026, 12, 21));
    });

    test('第 17 页为 12/21～12/27，最后一天周日属于逻辑周 18', () {
      final dates = schedule.datesForPage(17);
      expect(dates.first, DateTime(2026, 12, 21));
      expect(dates.last, DateTime(2026, 12, 27));
      expect(dates.length, 7);
      for (var i = 1; i < dates.length; i++) {
        expect(dates[i].difference(dates[i - 1]).inDays, 1);
      }
      expect(schedule.logicWeekOf(dates.first), 17);
      expect(schedule.logicWeekOf(dates.last), 18);
    });
  });

  group('周日显示页', () {
    final schedule = TimetableSchedule(
      data,
      weekStartSetting: WeekStart.sunday,
    );

    test('周日显示页为第 18 页，12/27～1/2', () {
      expect(schedule.displayWeekFor(DateTime(2026, 12, 27)), 18);
      expect(schedule.weekStartFor(18), DateTime(2026, 12, 27));
      final dates = schedule.datesForPage(18);
      expect(dates.first, DateTime(2026, 12, 27));
      expect(dates.last, DateTime(2027, 1, 2));
      expect(dates.length, 7);
    });
  });

  group('sessionsOnDate 按逻辑周取数，不受显示设置影响', () {
    test('2026-12-27 在周一/周日显示设置下都命中第 18 周周日课程', () {
      final monday = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.monday,
      );
      final sunday = TimetableSchedule(
        data,
        weekStartSetting: WeekStart.sunday,
      );
      final target = DateTime(2026, 12, 27);

      expect(monday.sessionsOnDate(target).map((s) => s.id), ['sunday-w18']);
      expect(sunday.sessionsOnDate(target).map((s) => s.id), ['sunday-w18']);
      // 同一显示页 17 内的周一（12/21）属于逻辑周 17，不应命中第 18 周课程。
      expect(
        monday.sessionsOnDate(DateTime(2026, 12, 21)),
        isEmpty,
      );
    });
  });
}
