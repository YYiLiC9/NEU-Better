import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/auth/auth_exception.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/saved_credentials.dart';
import '../../core/network/yjs_timetable_client.dart';
import '../../core/storage/account_scope.dart';
import 'timetable_import.dart';
import 'timetable_models.dart';
import 'timetable_store.dart';

/// 后台课表同步：登录成功后自动拉一次并写入本地缓存。
abstract final class TimetableSyncService {
  static final _syncingAccounts = <String>{};

  /// 是否有后台自动同步正在进行。交互式同步页可据此避免与自动同步同时
  /// 走一次 CAS 登录（同一会话的 service ticket 一次性，并发会互相踢掉，
  /// 表现为“有时同步失败”）。
  static bool get isSyncing =>
      _syncingAccounts.contains(AccountScope.scopedName('timetable'));

  /// 用当前登录会话免密同步课表；失败时返回 null，不打断主流程。
  /// 当 [term] 为空时同步当前学期并更新主快照与小部件；否则仅写入对应学期缓存。
  static Future<TimetableData?> syncWithSession(
    AuthSession session, {
    String? term,
  }) async {
    if (!session.hasCookies) return null;
    final account = AccountScope.scopedName(
      'timetable',
      account: session.studentId,
    );
    if (!_syncingAccounts.add(account)) return null;
    final requestedTerm = term?.trim() ?? '';
    final isExplicitTerm = requestedTerm.isNotEmpty;
    try {
      final raw = await YjsTimetableClient()
          .fetchWithSession(
            session: session,
            term: isExplicitTerm ? requestedTerm : null,
          )
          .timeout(const Duration(seconds: 30));
      var data = parseEnvelope(raw, allowEmpty: isExplicitTerm);
      if (data == null) return null;
      // 考试接口偶发失败（返回空）时仅在同一学期下恢复或保留缓存考试，
      // 防止换学期后旧学期考试串台。
      if (data.exams.isEmpty) {
        final recoverTerm = data.effectiveTermCode.isNotEmpty
            ? data.effectiveTermCode
            : (isExplicitTerm ? requestedTerm : null);
        final recovered = await _recoverWithCredentials(
          session,
          term: recoverTerm,
        ).timeout(const Duration(seconds: 12), onTimeout: () => null);
        if (recovered != null) {
          data = data
              .copyWith(
                termStartDate: data.termStartDate ?? recovered.termStartDate,
                exams: recovered.exams,
              )
              .withExamWeeksCovered();
        } else {
          final previous = isExplicitTerm
              ? await const TimetableStore().readTerm(
                  recoverTerm ?? requestedTerm,
                  account: session.studentId,
                )
              : await const TimetableStore().read(account: session.studentId);
          if (previous != null &&
              previous.exams.isNotEmpty &&
              previous.isSameTerm(data)) {
            data = data
                .copyWith(
                  termStartDate: data.termStartDate ?? previous.termStartDate,
                  exams: previous.exams,
                )
                .withExamWeeksCovered();
          }
        }
      }
      if (isExplicitTerm) {
        await const TimetableStore().saveTerm(data, account: session.studentId);
      } else {
        await const TimetableStore().save(data, account: session.studentId);
      }
      return data;
    } catch (error) {
      debugPrint('[timetable] auto sync skipped: $error');
      return null;
    } finally {
      _syncingAccounts.remove(account);
    }
  }

  /// 用保存的账号密码重新登录，直到命中能返回考试的后端节点为止。无密码或
  /// 账号不匹配时返回 null；认证失败立即中止，避免把账号试锁。
  static Future<TimetableData?> _recoverWithCredentials(
    AuthSession? session, {
    String? term,
  }) async {
    SavedCredentials? saved;
    try {
      saved = await const SecureCredentialStore().read().timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
    } catch (error) {
      debugPrint('[timetable] exam recovery: credential read failed $error');
      return null;
    }
    final password = saved?.password;
    if (saved == null || password == null || password.isEmpty) return null;
    final studentId = session?.studentId.trim() ?? '';
    if (studentId.isNotEmpty && saved.username.trim() != studentId) {
      return null;
    }
    final targetTerm = (term != null && AcademicTerm.isValidCode(term))
        ? term.trim()
        : null;
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final raw = await YjsTimetableClient()
            .fetch(
              username: saved.username,
              password: password,
              term: targetTerm,
            )
            .timeout(const Duration(seconds: 12));
        final data = parseEnvelope(raw, allowEmpty: targetTerm != null);
        if (data != null && data.exams.isNotEmpty) {
          debugPrint('[timetable] exams recovered on attempt $attempt');
          return data;
        }
      } on AuthException catch (error) {
        debugPrint('[timetable] exam recovery aborted (auth): $error');
        return null;
      } catch (error) {
        debugPrint('[timetable] exam recovery attempt $attempt failed: $error');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }

  /// 交互式同步页用：返回重新登录后拿到的考试，拿不到则返回空列表。
  static Future<List<ExamEntry>> recoverExams(
    AuthSession? session, {
    String? term,
  }) async {
    final data = await _recoverWithCredentials(session, term: term);
    return data?.exams ?? const [];
  }

  /// 把 [YjsTimetableClient] 返回的 envelope 解析为 [TimetableData]。
  static TimetableData? parseEnvelope(String? raw, {bool allowEmpty = false}) {
    if (raw == null || raw.trim().isEmpty) return null;
    final envelope = jsonDecode(raw);
    if (envelope is! Map) return null;
    final error = envelope['error'];
    if (error is String && error.trim().isNotEmpty) return null;
    final body = envelope['body'];
    if (body is! String || body.trim().isEmpty) return null;
    final availableTerms = ((envelope['availableTerms'] as List?) ?? const [])
        .whereType<Map>()
        .map(
          (item) => AcademicTerm.fromJson(Map<String, dynamic>.from(item)),
        )
        .where((item) => item.code.isNotEmpty)
        .toList();
    return YjsTimetableParser.parse(
      body,
      fallbackTermName: '研究生课程表',
      termCode: envelope['termCode'] as String?,
      availableTerms: availableTerms,
      currentWeek: (envelope['currentWeek'] as num?)?.toInt(),
      examBody: envelope['examBody'] as String?,
      termStartDate: DateTime.tryParse(
        envelope['termStartDate'] as String? ?? '',
      ),
      allowEmpty: allowEmpty,
    );
  }
}
