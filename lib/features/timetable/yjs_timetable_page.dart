import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_theme.dart';
import '../../core/auth/auth_exception.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/network/neu_service_session.dart';
import '../../core/network/yjs_timetable_client.dart';
import '../auth/auth_controller.dart';
import 'timetable_import.dart';
import 'timetable_models.dart';
import 'timetable_sync.dart';

/// Fetches the real timetable from the new graduate platform's
/// "培养 — 学生课程表" application (`wdkbapp/xskcb`).
///
/// The preferred path reuses the current [AuthSession] and performs a
/// passwordless CAS service login, so users who signed in through the webview
/// can sync without ever storing a password. A saved account/password is kept
/// as a fallback for expired sessions.
class YjsTimetablePage extends ConsumerStatefulWidget {
  const YjsTimetablePage({super.key});

  @override
  ConsumerState<YjsTimetablePage> createState() => _YjsTimetablePageState();
}

class _YjsTimetablePageState extends ConsumerState<YjsTimetablePage> {
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 等待可能正在进行的后台自动同步结束：同一会话的 CAS service ticket
      // 是一次性的，自动同步与手动同步并发会互相踢掉，表现为“有时同步失败”。
      for (var i = 0; i < 60 && TimetableSyncService.isSyncing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      final raw = await _fetchRawWithRetry().timeout(
        const Duration(seconds: 45),
        onTimeout: () => throw TimeoutException('同步超时'),
      );
      if (raw == null) {
        throw const FormatException('研究生系统没有返回响应');
      }
      final envelope = jsonDecode(raw);
      if (envelope is! Map) {
        throw const FormatException('研究生系统返回格式不正确');
      }
      final error = envelope['error'];
      if (error is String && error.trim().isNotEmpty) {
        throw FormatException(error);
      }
      final body = envelope['body'];
      if (body is! String || body.trim().isEmpty) {
        throw const FormatException('研究生系统没有返回课表数据');
      }
      var data = YjsTimetableParser.parse(
        body,
        fallbackTermName: '研究生课程表',
        currentWeek: (envelope['currentWeek'] as num?)?.toInt(),
        examBody: envelope['examBody'] as String?,
        termStartDate: DateTime.tryParse(
          envelope['termStartDate'] as String? ?? '',
        ),
      );
      // 考试接口偶发 404（部分后端节点未部署）。重新登录几次拿考试，
      // 避免「课表有了但考试没有」。
      if (data.exams.isEmpty) {
        final auth = ref.read(authControllerProvider);
        final recovered = await TimetableSyncService.recoverExams(
          auth is AuthAuthenticated ? auth.session : null,
        ).timeout(
          const Duration(seconds: 20),
          onTimeout: () => const <ExamEntry>[],
        );
        if (recovered.isNotEmpty) {
          data = TimetableData(
            termName: data.termName,
            totalWeeks: data.totalWeeks,
            sessions: data.sessions,
            isSample: data.isSample,
            currentWeek: data.currentWeek,
            termStartDate: data.termStartDate,
            exams: recovered,
          ).withExamWeeksCovered();
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop<TimetableData>(data);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _shortError(error);
      });
    }
  }

  /// 对网络抖动做有限重试；认证类错误（会话过期/账号异常）不重试。
  Future<String?> _fetchRawWithRetry() async {
    Object? lastError;
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        return await _fetchRaw().timeout(const Duration(seconds: 25));
      } catch (error) {
        lastError = error;
        if (error is SessionExpiredException ||
            error is AuthException ||
            error is SecondaryVerificationRequired) {
          rethrow;
        }
        final text = error.toString();
        final transient =
            text.contains('SocketException') ||
            text.contains('Connection') ||
            text.contains('TimeoutException') ||
            text.contains('receive timeout') ||
            text.contains('DioException') ||
            text.contains('超时');
        if (!transient || attempt == 3) rethrow;
        debugPrint('[timetable] sync attempt $attempt failed, retry: $error');
        await Future<void>.delayed(Duration(milliseconds: 700 * attempt));
      }
    }
    throw lastError ?? const FormatException('同步失败');
  }

  Future<String?> _fetchRaw() async {
    final client = YjsTimetableClient();
    Object? sessionError;

    final auth = ref.read(authControllerProvider);
    final AuthSession? session = auth is AuthAuthenticated
        ? auth.session
        : null;
    if (session != null && session.hasCookies) {
      try {
        return await client.fetchWithSession(session: session);
      } catch (error) {
        sessionError = error;
        // 只有“会话过期”才值得用保存的密码再整轮登录一次；网络超时/连接
        // 失败若再走一遍完整 CAS 登录，会让同步页成倍卡住仍失败。
        if (error is! SessionExpiredException) rethrow;
      }
    }

    final credentials = await const SecureCredentialStore().read();
    if (credentials != null &&
        credentials.username.trim().isNotEmpty &&
        credentials.password != null &&
        credentials.password!.isNotEmpty) {
      return client.fetch(
        username: credentials.username,
        password: credentials.password!,
      );
    }

    if (sessionError is SessionExpiredException) {
      throw const FormatException('登录状态已过期，请重新登录后再同步');
    }
    if (sessionError != null) {
      throw sessionError;
    }
    throw const FormatException('未找到登录会话，请重新登录后再同步');
  }

  String _shortError(Object error) {
    final text = error.toString();
    if (text.contains('receive timeout') ||
        text.contains('TimeoutException') ||
        text.contains('DioException') ||
        text.contains('Connection') ||
        text.contains('SocketException') ||
        text.contains('超时')) {
      return '同步超时或连接失败：请确认已连接校园网 / 学校 VPN 后重试。';
    }
    if (text.contains('grouplist 为空') || text.contains('研究生系统身份')) {
      return '当前账号没有研究生系统身份，请先确认学校已开通“研究生系统（新）”。';
    }
    if (text.contains('登录状态已过期') || text.contains('未找到登录会话')) {
      return '登录状态已过期，请退出后重新登录，再回到课表同步。';
    }
    if (text.contains('保存账号密码')) {
      return '未找到可用的登录会话，请重新登录后再同步。';
    }
    if (text.length > 180) return '${text.substring(0, 180)}…';
    return text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(title: const Text('同步研究生课表')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: _busy
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 18),
                      Text(
                        '正在读取“培养 — 学生课程表”…',
                        style: TextStyle(color: AppColors.muted),
                      ),
                      SizedBox(height: 6),
                      Text(
                        '首次同步需要启动学校网页会话，约 10–30 秒',
                        style: TextStyle(color: AppColors.faint, fontSize: 11),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        color: AppColors.danger,
                        size: 36,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        _error ?? '同步失败',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.ink, height: 1.5),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: _sync,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
