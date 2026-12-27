import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/network/yjs_timetable_client.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';

void main() {
  test('welcomeWords 周日第18周反推第1周周日为 2026-08-30', () {
    final start = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是12月27日 星期日,2026-2027秋季学期 第18周'},
      '20261',
    );
    expect(start, DateTime(2026, 8, 30));
  });

  test('同一教学周的周一与周六反推得到相同第1周周日', () {
    final monday = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是12月21日 星期一,2026-2027秋季学期 第17周'},
      '20261',
    );
    final saturday = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是12月26日 星期六,2026-2027秋季学期 第17周'},
      '20261',
    );
    expect(monday, DateTime(2026, 8, 30));
    expect(saturday, DateTime(2026, 8, 30));
  });

  test('第1周周日为 2026-08-30 时第18周覆盖 12/27 至 1/2', () {
    final data = TimetableData(
      termName: '2026-2027秋季学期',
      totalWeeks: 18,
      currentWeek: 18,
      termStartDate: DateTime(2026, 8, 30),
      sessions: const [],
    );
    expect(data.weekFor(DateTime(2026, 12, 27)), 18);
    expect(data.weekFor(DateTime(2026, 12, 28)), 18);
    expect(data.weekFor(DateTime(2027, 1, 2)), 18);
    expect(data.weekFor(DateTime(2027, 1, 3)), 19);
  });

  test('缺少日期时按当前时间反推且结果为周日', () {
    final start = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '2026-2027秋季学期 第18周'},
      '20261',
    );
    expect(start, isNotNull);
    expect(start!.weekday, DateTime.sunday);
  });

  test('缺少有效周次或数据时返回 null', () {
    expect(YjsTimetableClient.termStartDateFromWelcome(null, '20261'), isNull);
    expect(
      YjsTimetableClient.termStartDateFromWelcome(
        {'welcomeWords': '今天是12月27日 星期日,2026-2027秋季学期'},
        '20261',
      ),
      isNull,
    );
  });
}
