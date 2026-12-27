// ignore_for_file: prefer_initializing_formals

import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/models/grade_models.dart';
import '../../core/network/in_flight_request.dart';
import '../../core/network/neu_service_session.dart';
import '../../core/network/yjs_grades_client.dart';
import '../timetable/timetable_models.dart';
import 'grades_cache.dart';

/// 成绩数据拉取与缓存协调器：
/// - 合并并发刷新请求（避免首页卡片和详情页同时发起 CAS SSO）；
/// - 会话过期时自动读取已保存同账号凭据重试一次；
/// - 若远端未返回已选待出分课程，则使用本地课表快照 best-effort 补充待出分课程。
class GradesFeed {
  GradesFeed(
    this._session, {
    YjsGradesClient? client,
    CredentialStore? credentials,
    this.timetableSnapshot,
    bool Function()? isCurrent,
  }) : _client = client ?? YjsGradesClient(),
       _credentials = credentials,
       _isCurrent = isCurrent;

  final AuthSession _session;
  final YjsGradesClient _client;
  final CredentialStore? _credentials;
  final TimetableData? Function()? timetableSnapshot;
  final bool Function()? _isCurrent;
  final _inFlight = InFlightRequest<GradesSnapshot>();

  String get studentId => _session.studentId.trim();

  bool get _stillCurrent => _isCurrent == null || _isCurrent();

  /// 读取当前账号缓存快照。
  Future<GradesSnapshot?> readCached() {
    return GradesCache.instance.loadFor(studentId);
  }

  /// 刷新成绩并写入缓存；并发调用共用同一次远端请求。
  Future<GradesSnapshot> refresh() {
    return _inFlight.run(_doRefresh);
  }

  Future<GradesSnapshot> _doRefresh() async {
    GradesSnapshot snapshot;
    try {
      snapshot = await _client.fetchWithSession(session: _session);
    } on SessionExpiredException {
      snapshot = await _recoverWithCredentials();
    }

    var trainingPlan = snapshot.trainingPlan;
    if (trainingPlan == null) {
      final cached =
          GradesCache.instance.snapshotFor(studentId) ??
          await GradesCache.instance.loadFor(studentId);
      trainingPlan = cached?.trainingPlan;
    }

    final mergedCourses = _mergeLocalTimetableIfNeeded(snapshot.courses);
    final result =
        (mergedCourses.length == snapshot.courses.length &&
            identical(trainingPlan, snapshot.trainingPlan))
        ? snapshot
        : GradesSnapshot(
            studentId: studentId,
            updatedAt: snapshot.updatedAt,
            courses: mergedCourses,
            trainingPlan: trainingPlan,
          );

    if (_stillCurrent) {
      await GradesCache.instance.save(studentId, result);
    }
    return result;
  }

  Future<GradesSnapshot> _recoverWithCredentials() async {
    final store = _credentials;
    if (store == null) {
      throw const GradesQueryException('登录状态已过期，请重新登录');
    }
    final saved = await store.read();
    final password = saved?.password;
    if (saved == null ||
        password == null ||
        password.isEmpty ||
        saved.username.trim() != studentId) {
      throw const GradesQueryException('登录状态已过期，请重新登录');
    }
    return _client.fetchWithCredentials(
      username: saved.username,
      password: password,
      studentId: studentId,
    );
  }

  List<CourseGrade> _mergeLocalTimetableIfNeeded(List<CourseGrade> courses) {
    final timetable = timetableSnapshot?.call();
    if (timetable == null || timetable.isSample || timetable.sessions.isEmpty) {
      return courses;
    }
    final termCode = _extractTermCodeFromTimetable(timetable);
    final termName = timetable.termName.trim().isNotEmpty
        ? timetable.termName.trim()
        : formatGradeTermName(termCode);
    final seen = <String>{};
    final localSelected = <CourseGrade>[];
    for (final session in timetable.sessions) {
      final name = session.name.trim();
      if (name.isEmpty) continue;
      final key = normalizeCourseKey(name);
      if (!seen.add(key)) continue;
      localSelected.add(
        CourseGrade(
          id: 'local_pending_${termCode}_$key',
          courseName: name,
          termCode: termCode,
          termName: termName,
          status: CourseGradeStatus.pending,
          teacher: session.teacher.trim(),
        ),
      );
    }
    if (localSelected.isEmpty) return courses;
    return YjsGradesParser.mergeCourses(
      graded: courses,
      selected: localSelected,
    );
  }

  String _extractTermCodeFromTimetable(TimetableData timetable) {
    final match = RegExp(r'(\d{4})\s*[-–]\s*\d{4}\s*(秋|春|夏)')
        .firstMatch(timetable.termName);
    if (match != null) {
      final year = match.group(1)!;
      final suffix = switch (match.group(2)) {
        '秋' => '1',
        '春' => '2',
        '夏' => '3',
        _ => '1',
      };
      return '$year$suffix';
    }
    final now = timetable.termStartDate ?? DateTime.now();
    if (now.month >= 8) return '${now.year}1';
    if (now.month == 1) return '${now.year - 1}1';
    return '${now.year - 1}2';
  }
}
