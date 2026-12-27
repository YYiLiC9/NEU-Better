import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/electricity/electricity_models.dart';
import '../../core/settings/app_settings.dart';
import 'timetable_models.dart';
import 'timetable_overlay.dart';
import 'timetable_page.dart';

/// 校区作息自动识别结果。
class CampusDetectionResult {
  const CampusDetectionResult({
    required this.campus,
    required this.matched,
    this.source = '',
  });

  final CampusSchedule campus;
  final bool matched;
  final String source;
}

final RegExp _hunnanBuildingNo1Pattern = RegExp(r'(^|[^0-9])(1|一)号');
final RegExp _hunnanBuildingCodePattern = RegExp(r'(信息|建筑)[A-Za-z]');

/// 依据单个地点/校区文本判断所属校区；存在歧义（如纯「信息学馆」）时返回 null。
CampusSchedule? detectCampusFromText(String text) {
  final value = text.trim();
  if (value.isEmpty) return null;
  if (value.contains('南湖')) return CampusSchedule.nanhu;
  if (value.contains('浑南')) return CampusSchedule.hunnan;

  // 南湖独有教学楼/场馆（先判「老建筑馆」，避免命中「建筑学馆」）。
  const nanhuKeywords = <String>[
    '老建筑馆',
    '何世礼',
    '大成',
    '逸夫',
    '冶金',
    '机电',
    '采矿',
    '汉卿',
    '科学馆',
    '综合楼',
    '理学楼',
    '宁恩承',
    '主楼',
    '知行楼',
    '计算中心',
  ];
  for (final keyword in nanhuKeywords) {
    if (value.contains(keyword)) return CampusSchedule.nanhu;
  }

  // 浑南独有教学楼/场馆（A/B 座命名及 1 号教学楼等）。
  if (_hunnanBuildingNo1Pattern.hasMatch(value) ||
      value.contains('文管') ||
      value.contains('生命') ||
      value.contains('建筑学馆') ||
      value.contains('工程学馆') ||
      _hunnanBuildingCodePattern.hasMatch(value)) {
    return CampusSchedule.hunnan;
  }

  return null;
}

/// 依据寝室电费查询信息或楼栋前缀推断校区（最长前缀优先，避免 311 抢先匹配 3111）。
CampusSchedule? detectCampusFromDorm({String? roomInfo, String? roomCode}) {
  if (roomInfo != null && roomInfo.trim().isNotEmpty) {
    if (roomInfo.contains('南湖')) return CampusSchedule.nanhu;
    if (roomInfo.contains('浑南')) return CampusSchedule.hunnan;
  }
  final code = roomCode?.trim() ?? '';
  if (code.isEmpty) return null;
  final candidates = <({String prefix, CampusSchedule campus})>[
    for (final entry in dormCampusNames.entries)
      for (final building in entry.value)
        (
          prefix: building.code,
          campus: entry.key == '南湖校区'
              ? CampusSchedule.nanhu
              : CampusSchedule.hunnan,
        ),
  ]..sort((a, b) => b.prefix.length.compareTo(a.prefix.length));
  for (final candidate in candidates) {
    if (code.startsWith(candidate.prefix)) {
      return candidate.campus;
    }
  }
  return null;
}

/// 根据课表与可选寝室校区提示，加权投票识别校区作息。
CampusDetectionResult detectCampusForTimetable(
  TimetableData? data, {
  CampusSchedule? dormHint,
}) {
  if (data != null) {
    var nanhuScore = 0;
    var hunnanScore = 0;

    void vote(CampusSchedule? campus, int weight) {
      if (campus == CampusSchedule.nanhu) {
        nanhuScore += weight;
      } else if (campus == CampusSchedule.hunnan) {
        hunnanScore += weight;
      }
    }

    for (final session in data.sessions) {
      vote(detectCampusFromText(session.campus), 3);
      vote(detectCampusFromText(session.room), 2);
    }

    if (nanhuScore == hunnanScore) {
      for (final exam in data.exams) {
        vote(detectCampusFromText(exam.room), 1);
      }
    }

    if (nanhuScore != hunnanScore) {
      return CampusDetectionResult(
        campus: nanhuScore > hunnanScore
            ? CampusSchedule.nanhu
            : CampusSchedule.hunnan,
        matched: true,
        source: '课表教室',
      );
    }
  }

  if (dormHint != null) {
    return CampusDetectionResult(
      campus: dormHint,
      matched: true,
      source: '寝室校区',
    );
  }

  return const CampusDetectionResult(
    campus: CampusSchedule.hunnan,
    matched: false,
  );
}

final dormCampusHintProvider = StateProvider<CampusSchedule?>((ref) => null);

final detectedCampusScheduleProvider = Provider<CampusDetectionResult>((ref) {
  final official = ref.watch(timetableDataProvider);
  final overlay = ref.watch(timetableOverlayProvider);
  final dormHint = ref.watch(dormCampusHintProvider);
  final effective = official == null
      ? null
      : (overlay == null ? official : applyOverlay(official, overlay));
  return detectCampusForTimetable(effective, dormHint: dormHint);
});

final activeCampusScheduleProvider = Provider<CampusSchedule>((ref) {
  final mode = ref.watch(
    appSettingsProvider.select((settings) => settings.campusScheduleMode),
  );
  final detected = ref.watch(detectedCampusScheduleProvider);
  return switch (mode) {
    CampusScheduleMode.auto => detected.campus,
    CampusScheduleMode.nanhu => CampusSchedule.nanhu,
    CampusScheduleMode.hunnan => CampusSchedule.hunnan,
  };
});
