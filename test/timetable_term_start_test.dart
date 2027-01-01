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

  test('元旦跨年：秋季学期 1月1日 第18周应归属 2027-01-01，反推第1周周日为 2026-08-30', () {
    final start = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是1月1日 星期五,2026-2027秋季学期 第18周'},
      '20261',
      now: DateTime(2027, 1, 1),
    );
    expect(start, DateTime(2026, 8, 30));
  });

  test('春季学期 20262 全年在 2027 年上课，第1周周日应为 2027-02-28', () {
    final start = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是3月2日 星期二,2026-2027春季学期 第1周'},
      '20262',
      now: DateTime(2027, 3, 2),
    );
    expect(start, DateTime(2027, 2, 28));
  });

  test('欢迎语学期与请求学期不一致时返回 null（防止非当前学期误用当前开学日）', () {
    final start = YjsTimetableClient.termStartDateFromWelcome(
      {'welcomeWords': '今天是1月1日 星期五,2026-2027秋季学期 第18周'},
      '20262',
      now: DateTime(2027, 1, 1),
    );
    expect(start, isNull);
  });

  test('AcademicTerm 工具与默认学期推算', () {
    expect(AcademicTerm.formatName('20261'), '2026–2027 秋季学期');
    expect(AcademicTerm.formatName('20262'), '2026–2027 春季学期');
    expect(AcademicTerm.formatName('20263'), '2026–2027 夏季学期');
    expect(AcademicTerm.codeFromText('2026-2027秋季学期'), '20261');
    expect(AcademicTerm.codeFromText('2026–2027 春季学期'), '20262');
    expect(AcademicTerm.codeFromText('2026-2027学年第二学期'), '20262');
    expect(AcademicTerm.defaultCodeForDate(DateTime(2026, 8, 20)), '20261');
    expect(AcademicTerm.defaultCodeForDate(DateTime(2026, 12, 31)), '20261');
    expect(AcademicTerm.defaultCodeForDate(DateTime(2027, 1, 1)), '20261');
    expect(AcademicTerm.defaultCodeForDate(DateTime(2027, 2, 15)), '20262');
    expect(AcademicTerm.defaultCodeForDate(DateTime(2027, 7, 1)), '20262');
    expect(
      AcademicTerm.isStartDatePlausibleForCode(DateTime(2026, 8, 30), '20261'),
      isTrue,
    );
    expect(
      AcademicTerm.isStartDatePlausibleForCode(DateTime(2025, 8, 31), '20261'),
      isFalse,
    );
  });

  test('needsSyncHeal 识别跨年坏缓存、爆表周次与过期学期，且 effectiveTotalWeeks 封顶 26', () {
    const sampleSession = CourseSession(
      id: 'c1',
      name: '高等工程数学',
      teacher: '张老师',
      room: 'A101',
      className: '研26',
      day: 1,
      startPeriod: 1,
      endPeriod: 2,
      weeks: {1, 2, 3},
    );
    final corrupted = TimetableData(
      termName: '2026–2027 秋季学期',
      totalWeeks: 67,
      currentWeek: 18,
      termStartDate: DateTime(2025, 8, 31),
      sessions: const [sampleSession],
    );
    expect(corrupted.needsSyncHeal(now: DateTime(2027, 1, 1)), isTrue);
    expect(corrupted.weekLimit, TimetableData.maxSaneWeeks);

    final healedFromJson = TimetableData.fromJson({
      'termName': '2026–2027 秋季学期',
      'totalWeeks': 67,
      'currentWeek': 18,
      'termStartDate': '2025-08-31',
      'sessions': [sampleSession.toJson()],
      'exams': [
        {'id': 'e1', 'name': '期末', 'date': '2026-12-20'},
      ],
    });
    expect(healedFromJson.totalWeeks, TimetableData.maxSaneWeeks);
    expect(healedFromJson.needsSyncHeal(now: DateTime(2027, 1, 1)), isTrue);

    final healthy = TimetableData(
      termName: '2026–2027 秋季学期',
      termCode: '20261',
      totalWeeks: 18,
      currentWeek: 18,
      termStartDate: DateTime(2026, 8, 30),
      sessions: const [sampleSession],
    );
    expect(healthy.needsSyncHeal(now: DateTime(2027, 1, 1)), isFalse);
    expect(healthy.needsSyncHeal(now: DateTime(2027, 3, 10)), isTrue);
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
