import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/storage/account_scope.dart';
import 'course_override_store.dart';
import 'timetable_models.dart';
import 'timetable_overlay.dart';
import 'timetable_schedule.dart';

/// 把课表数据导出到 Android 桌面小部件（原生侧计算并渲染今日课程）。
class TimetableWidgetService {
  static const MethodChannel _channel = MethodChannel('neu_better/widget');

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static Future<void> syncOfficial(
    TimetableData official, {
    String? account,
    CampusSchedule? campus,
  }) async {
    if (!Platform.isAndroid) return;
    final key = AccountScope.scopedName('timetable', account: account);
    final overlay = await CourseOverrideStore(
      account: account,
      termCode: official.effectiveTermCode.isEmpty
          ? null
          : official.effectiveTermCode,
      migrateLegacy: true,
    ).read();
    if (key == AccountScope.scopedName('timetable')) {
      await sync(applyOverlay(official, overlay), campus: campus);
    }
  }

  static Future<void> sync(
    TimetableData data, {
    CampusSchedule? campus,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final resolvedCampus = campus ?? PeriodTimes.activeCampus;
      final schedule = TimetableSchedule(data);
      final week = schedule.nowWeek();
      final anchorDate = data.termStartDate != null
          ? TimetableData.sundayOf(data.termStartDate!)
          : (schedule.logicWeekStartFor(week) ??
                TimetableData.sundayOf(DateTime.now()));
      final anchorWeek = data.termStartDate != null ? 1 : week;
      final courses = data.sessions
          .map(
            (s) => <String, dynamic>{
              'name': s.name,
              'room': s.room,
              'teacher': s.teacher,
              'day': s.day,
              'startTime': PeriodTimes.startLabel(
                s.startPeriod,
                campus: resolvedCampus,
              ),
              'endTime': PeriodTimes.endLabel(
                s.endPeriod,
                campus: resolvedCampus,
              ),
              'weeks': (s.weeks.toList()..sort()),
            },
          )
          .toList();
      final exams = data.exams
          .map(
            (e) => <String, dynamic>{
              'name': e.name,
              'room': e.room,
              'teacher': '',
              'date': _date(e.date),
              'startTime': e.startTime ?? '',
              'endTime': e.endTime ?? '',
            },
          )
          .toList();
      final payload = jsonEncode(<String, dynamic>{
        'anchorDate': _date(anchorDate),
        'anchorWeek': anchorWeek,
        'totalWeeks': data.weekLimit,
        'courses': courses,
        'exams': exams,
      });
      await _channel.invokeMethod<void>('update', {'payload': payload});
    } catch (error) {
      debugPrint('[widget] sync failed: $error');
    }
  }

}
