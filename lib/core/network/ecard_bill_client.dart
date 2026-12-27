import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../auth/credential_store.dart';
import '../models/campus_card_bill_models.dart';
import '../storage/account_scope.dart';
import 'mail_client.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';
import 'neu_webvpn_client.dart';

/// 校园卡消费流水查询异常。
class EcardBillQueryException implements Exception {
  const EcardBillQueryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 校园卡自助服务（`ecard.neu.edu.cn`）HTML 解析器（纯函数，便于单测）。
abstract final class EcardBillParser {
  static final RegExp _inputTagPattern = RegExp(
    r'<input\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _attrPattern = RegExp(
    r'''([a-zA-Z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
    caseSensitive: false,
  );
  static final RegExp _rowPattern = RegExp(
    r'<tr\b[^>]*>(.*?)</tr>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _cellPattern = RegExp(
    r'<t[dh]\b[^>]*>(.*?)</t[dh]>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _tagPattern = RegExp(r'<[^>]+>');
  static final RegExp _junkDateSubjectPattern = RegExp(
    r'^\d{4}[-/]\d{1,2}[-/]\d{1,2}',
  );
  static final RegExp _dateTimePattern = RegExp(
    r'(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T]+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?)?',
  );
  static final RegExp _moneyPattern = RegExp(r'-?[\d,]+(?:\.\d+)?');

  /// 提取页面所有 `<input type="hidden">` 隐藏字段（如 `__VIEWSTATE`）。
  static Map<String, String> extractHiddenFields(String html) {
    final result = <String, String>{};
    for (final match in _inputTagPattern.allMatches(html)) {
      final attrs = _parseAttrs(match.group(0)!);
      final type = (attrs['type'] ?? '').toLowerCase();
      if (type != 'hidden') continue;
      final name = attrs['name'];
      if (name == null || name.isEmpty) continue;
      result[name] = attrs['value'] ?? '';
    }
    return result;
  }

  /// 按 `id` 或 `name` 候选列表提取 `<input>` 的 `value`。
  static String? extractInputValue(String html, List<String> candidates) {
    final wanted = {for (final c in candidates) c.toLowerCase()};
    for (final match in _inputTagPattern.allMatches(html)) {
      final attrs = _parseAttrs(match.group(0)!);
      final id = (attrs['id'] ?? '').toLowerCase();
      final name = (attrs['name'] ?? '').toLowerCase();
      if (wanted.contains(id) || wanted.contains(name)) {
        final value = attrs['value'];
        if (value != null && value.trim().isNotEmpty) {
          return value.trim();
        }
      }
    }
    return null;
  }

  /// 将服务端字节流解码为 HTML 字符串（优先识别 GBK/GB2312/GB18030，否则 UTF-8 失败回退 GBK）。
  static String decodeHtmlBytes(List<int> bytes, {String? contentType}) {
    if (bytes.isEmpty) return '';
    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('gbk') || ct.contains('gb2312') || ct.contains('gb18030')) {
      return decodeGbkBytes(bytes);
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return decodeGbkBytes(bytes);
    }
  }

  /// 按 `id` 或 `name` 候选列表提取 `<input>` 的 `value`，或常见展示标签的文本内容。
  static String? extractElementValue(String html, List<String> candidates) {
    final inputValue = extractInputValue(html, candidates);
    if (inputValue != null) return inputValue;

    for (final candidate in candidates) {
      final escaped = RegExp.escape(candidate);
      final pattern = RegExp(
        '<(span|td|label|div|p|font|strong|b)\\b[^>]*\\b(?:id|name)\\s*=\\s*'
        '(?:"$escaped"|\'$escaped\'|$escaped(?=\\s|>))[^>]*>(.*?)</\\1>',
        caseSensitive: false,
        dotAll: true,
      );
      final match = pattern.firstMatch(html);
      if (match != null) {
        final text = _cleanText(match.group(2) ?? '');
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  /// 解析 `SSOLogin.aspx` 自动跳转表单字段（仅保留 `username` / `timestamp` / `auid`，避免泄漏 `__VIEWSTATE`）。
  static Map<String, String>? extractSsoLoginForm(String html) {
    final form = <String, String>{};
    for (final key in const ['username', 'timestamp', 'auid']) {
      final value = extractInputValue(html, [key]);
      if (value != null && value.isNotEmpty) {
        form[key] = value;
      }
    }
    if (!form.containsKey('username') || !form.containsKey('auid')) {
      return null;
    }
    return form;
  }

  /// 解析 `baseinfo.aspx` 中的主钱包余额、过渡/补助余额与卡状态。
  static CampusCardAccountOverview parseAccountOverview(
    String html, {
    required bool viaWebVpn,
  }) {
    final oddText = extractElementValue(html, const [
      'ContentPlaceHolder1_txtOddFare',
      r'ctl00$ContentPlaceHolder1$txtOddFare',
    ]);
    final subsidyText = extractElementValue(html, const [
      'ContentPlaceHolder1_txtSpecialOddFare',
      'ContentPlaceHolder1_txtSpecialOddfare',
      'ContentPlaceHolder1_txtSubsidy',
      r'ctl00$ContentPlaceHolder1$txtSpecialOddFare',
    ]);
    final statusText = extractElementValue(html, const [
      'ContentPlaceHolder1_txtStatus',
      r'ctl00$ContentPlaceHolder1$txtStatus',
    ]);
    return CampusCardAccountOverview(
      balance: oddText == null ? null : _parseMoney(oddText),
      subsidy: subsidyText == null ? null : _parseMoney(subsidyText),
      status: (statusText != null && statusText.isNotEmpty)
          ? statusText
          : '正常',
      viaWebVpn: viaWebVpn,
    );
  }

  /// 解析 `ConsumeInfo.aspx` 的交易表格，过滤无效采集行并按时间倒序去重。
  static List<CampusCardBill> parseBillTable(String html) {
    final seen = <String>{};
    final bills = <CampusCardBill>[];
    for (final rowMatch in _rowPattern.allMatches(html)) {
      final rowHtml = rowMatch.group(1) ?? '';
      final cells = <String>[
        for (final cellMatch in _cellPattern.allMatches(rowHtml))
          _cleanText(cellMatch.group(1) ?? ''),
      ];
      if (cells.length < 5) continue;

      final time = _parseDateTime(cells[0]);
      if (time == null) continue;

      final subject = cells[1];
      final rawAmountText = cells[2];
      final rawAmount = _parseMoney(rawAmountText);
      if (rawAmount == null) continue;

      final fee = cells.length > 3 ? _parseMoney(cells[3]) : null;
      final balanceAfter = cells.length > 4 ? _parseMoney(cells[4]) : null;
      final station = cells.length >= 8
          ? cells[7]
          : cells
                .skip(5)
                .lastWhere((c) => c.isNotEmpty, orElse: () => '');

      // 过滤无效/采集站占位行。
      if (_junkDateSubjectPattern.hasMatch(subject)) continue;
      if (subject.contains('物联网采集工作站')) continue;
      if (rawAmount == 0 && station.contains('物联网采集工作站')) continue;
      if (rawAmount == 0 && subject.isEmpty) continue;

      final signedAmount = rawAmountText.trim().startsWith('-')
          ? -rawAmount.abs()
          : (isCampusCardIncomeSubject(subject)
                ? rawAmount.abs()
                : -rawAmount.abs());

      final id =
          '${time.toIso8601String()}|$subject|${signedAmount.toStringAsFixed(2)}|'
          '${balanceAfter?.toStringAsFixed(2) ?? ''}|$station';
      if (!seen.add(id)) continue;

      bills.add(
        CampusCardBill(
          id: id,
          time: time,
          subject: subject,
          amount: signedAmount,
          fee: fee,
          balanceAfter: balanceAfter,
          station: station,
          category: classifyCampusCardBill(
            subject: subject,
            station: station,
            amount: signedAmount,
          ),
        ),
      );
    }

    bills.sort((a, b) => b.time.compareTo(a.time));
    return bills;
  }

  /// 判断 `AspNetPager` 是否包含目标页码 `nextPage` 的回传链接。
  static bool hasNextPage(String html, int nextPage) {
    if (!html.contains('AspNetPager')) return false;
    final escaped = RegExp.escape('$nextPage');
    final pattern = RegExp(
      r'''__doPostBack\s*\(\s*(?:'|&#39;|"|&quot;)ctl00\$ContentPlaceHolder1\$AspNetPager1(?:'|&#39;|"|&quot;)\s*,\s*(?:'|&#39;|"|&quot;)''' +
          escaped +
          r'''(?:'|&#39;|"|&quot;)\s*\)''',
      caseSensitive: false,
    );
    if (pattern.hasMatch(html)) return true;
    return html.contains("'$nextPage'") ||
        html.contains('&#39;$nextPage&#39;') ||
        html.contains('>$nextPage<');
  }

  /// 判断页面是否落回登录态丢失 / 统一认证登录页。
  static bool looksSessionLost(String html) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) return true;
    return trimmed.contains('pass.neu.edu.cn/tpass/login') ||
        trimmed.contains('id="loginForm"') ||
        trimmed.contains("id='loginForm'") ||
        trimmed.contains('name="lt"') ||
        trimmed.contains("name='lt'") ||
        trimmed.contains('name="execution"') ||
        trimmed.contains('会话已失效') ||
        trimmed.contains('请重新登录');
  }

  static Map<String, String> _parseAttrs(String tag) {
    final attrs = <String, String>{};
    for (final match in _attrPattern.allMatches(tag)) {
      final key = match.group(1)!.toLowerCase();
      final value =
          match.group(2) ?? match.group(3) ?? match.group(4) ?? '';
      attrs[key] = _unescapeHtml(value);
    }
    return attrs;
  }

  static String _cleanText(String raw) {
    return _unescapeHtml(raw.replaceAll(_tagPattern, ' '))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _unescapeHtml(String input) {
    return input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }

  static double? _parseMoney(String raw) {
    final match = _moneyPattern.firstMatch(raw.replaceAll(',', '').trim());
    if (match == null) return null;
    return double.tryParse(match.group(0)!);
  }

  static DateTime? _parseDateTime(String raw) {
    final match = _dateTimePattern.firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final hour = int.tryParse(match.group(4) ?? '0') ?? 0;
    final minute = int.tryParse(match.group(5) ?? '0') ?? 0;
    final second = int.tryParse(match.group(6) ?? '0') ?? 0;
    return DateTime(year, month, day, hour, minute, second);
  }
}

class _EcardWarmSession {
  _EcardWarmSession({
    required this.viaWebVpn,
    required this.sessionCreatedAt,
    required this.establishedAt,
    required this.jar,
    this.overview,
    this.overviewAt,
    this.consumeHiddenFields,
    this.searchButtonValue,
  });

  final bool viaWebVpn;
  final DateTime sessionCreatedAt;
  final DateTime establishedAt;
  Map<String, Map<String, String>> jar;
  CampusCardAccountOverview? overview;
  DateTime? overviewAt;
  Map<String, String>? consumeHiddenFields;
  String? searchButtonValue;
}

/// 校园卡自助服务消费流水客户端：优先校内直连，不可达时自动无感切换 WebVPN。
///
/// 内置快探直连、外网路由记忆、按账号热会话复用（含 `__VIEWSTATE` 与余额短缓存）
/// 以及按账号串行锁，避免多月切换时反复重跑双层 SSO 与 ASP.NET Session 并发冲突。
class EcardBillClient {
  EcardBillClient(
    this._session, {
    Dio? directDio,
    Dio? vpnDio,
    CredentialStore? credentials,
    NeuWebVpnSession? webVpnSession,
    Future<bool> Function()? directReachableProbe,
    bool? useSharedCache,
    DateTime Function()? now,
  }) : _useSharedCache =
           useSharedCache ?? (directDio == null && vpnDio == null),
       _directDio =
           directDio ??
           ((useSharedCache ?? (directDio == null && vpnDio == null))
               ? (_sharedDirectDio ??= _buildDio(const Duration(seconds: 3)))
               : _buildDio(const Duration(seconds: 3))),
       _ownsDirectDio =
           directDio == null &&
           !(useSharedCache ?? (directDio == null && vpnDio == null)),
       _vpnDio =
           vpnDio ??
           ((useSharedCache ?? (directDio == null && vpnDio == null))
               ? (_sharedVpnDio ??= _buildDio(const Duration(seconds: 15)))
               : _buildDio(const Duration(seconds: 15))),
       _ownsVpnDio =
           vpnDio == null &&
           !(useSharedCache ?? (directDio == null && vpnDio == null)),
       _credentials = credentials ?? const SecureCredentialStore(),
       _webVpnSession = webVpnSession, // ignore: prefer_initializing_formals
       _directReachableProbe =
           directReachableProbe ??
           (directDio == null ? _defaultDirectProbe : null),
       _now = now ?? DateTime.now;

  static const serviceCard = 'http://ecard.neu.edu.cn/selflogin/login.aspx';
  static const ssoLoginUrl = 'http://ecard.neu.edu.cn/selfsearch/SSOLogin.aspx';
  static const baseInfoUrl =
      'http://ecard.neu.edu.cn/selfsearch/User/baseinfo.aspx';
  static const consumeInfoUrl =
      'http://ecard.neu.edu.cn/selfsearch/User/ConsumeInfo.aspx';
  static const maxBillPages = 10;

  static const Duration warmSessionTtl = Duration(minutes: 15);
  static const Duration overviewCacheTtl = Duration(minutes: 3);
  static const Duration routeMemoryTtl = Duration(minutes: 10);
  static const Duration directProbeTimeout = Duration(milliseconds: 1200);

  static const _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/157.0.0.0 Safari/537.36 Edg/157.0.0.0';

  static final Map<String, _EcardWarmSession> _warmSessions =
      <String, _EcardWarmSession>{};
  static final Map<String, Future<void>> _accountLocks =
      <String, Future<void>>{};
  static DateTime? _preferWebVpnUntil;
  static Dio? _sharedDirectDio;
  static Dio? _sharedVpnDio;

  final AuthSession _session;
  final bool _useSharedCache;
  final Dio _directDio;
  final bool _ownsDirectDio;
  final Dio _vpnDio;
  final bool _ownsVpnDio;
  final CredentialStore _credentials;
  final NeuWebVpnSession? _webVpnSession;
  final Future<bool> Function()? _directReachableProbe;
  final DateTime Function() _now;

  _EcardWarmSession? _localWarmSession;
  DateTime? _localPreferWebVpnUntil;
  Future<void>? _localLock;

  /// 清空指定账号（或全部账号）的校园卡与 WebVPN 热会话缓存及路由记忆。
  static void clearSessionCache([String? studentId]) {
    if (studentId == null) {
      _warmSessions.clear();
      _preferWebVpnUntil = null;
      NeuWebVpnSession.clearAll();
    } else {
      _warmSessions.remove(AccountScope.normalize(studentId));
      _preferWebVpnUntil = null;
      NeuWebVpnSession.invalidate(studentId);
    }
  }

  static Future<bool> _defaultDirectProbe() async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        'ecard.neu.edu.cn',
        80,
        timeout: directProbeTimeout,
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  static Dio _buildDio(Duration connectTimeout) {
    return Dio(
      BaseOptions(
        connectTimeout: connectTimeout,
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 15),
        responseType: ResponseType.bytes,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 600,
        headers: {
          'User-Agent': _browserUa,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
        },
      ),
    );
  }

  void close() {
    if (_ownsDirectDio) _directDio.close(force: true);
    if (_ownsVpnDio) _vpnDio.close(force: true);
  }

  String get _accountKey => AccountScope.normalize(_session.studentId);

  _EcardWarmSession? _getValidWarmSession() {
    final stored = _useSharedCache
        ? _warmSessions[_accountKey]
        : _localWarmSession;
    if (stored == null) return null;
    final age = _now().difference(stored.establishedAt);
    if (stored.sessionCreatedAt != _session.createdAt ||
        age.isNegative ||
        age >= warmSessionTtl) {
      _clearWarmSession();
      return null;
    }
    return stored;
  }

  void _setWarmSession(_EcardWarmSession warm) {
    if (_useSharedCache) {
      _warmSessions[_accountKey] = warm;
    } else {
      _localWarmSession = warm;
    }
  }

  void _clearWarmSession() {
    if (_useSharedCache) {
      _warmSessions.remove(_accountKey);
    } else {
      _localWarmSession = null;
    }
  }

  bool _isPreferWebVpnActive() {
    final until = _useSharedCache ? _preferWebVpnUntil : _localPreferWebVpnUntil;
    if (until == null) return false;
    if (_now().isBefore(until)) return true;
    _clearPreferWebVpn();
    return false;
  }

  void _markPreferWebVpn() {
    final until = _now().add(routeMemoryTtl);
    if (_useSharedCache) {
      _preferWebVpnUntil = until;
    } else {
      _localPreferWebVpnUntil = until;
    }
  }

  void _clearPreferWebVpn() {
    if (_useSharedCache) {
      _preferWebVpnUntil = null;
    } else {
      _localPreferWebVpnUntil = null;
    }
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final prev = _useSharedCache ? _accountLocks[_accountKey] : _localLock;
    final gate = Completer<void>();
    if (_useSharedCache) {
      _accountLocks[_accountKey] = gate.future;
    } else {
      _localLock = gate.future;
    }
    if (prev != null) {
      await prev.catchError((Object _) {});
    }
    try {
      return await action();
    } finally {
      gate.complete();
      if (_useSharedCache && identical(_accountLocks[_accountKey], gate.future)) {
        _accountLocks.remove(_accountKey);
      } else if (!_useSharedCache && identical(_localLock, gate.future)) {
        _localLock = null;
      }
    }
  }

  /// 查询指定年月的校园卡流水；校内直连不可达或失败时自动切换 WebVPN。
  Future<CampusCardMonthBills> fetchMonth({
    required int year,
    required int month,
    bool forceOverview = false,
  }) => _runSerialized(
    () => _fetchMonthUnlocked(
      year: year,
      month: month,
      forceOverview: forceOverview,
    ),
  );

  Future<CampusCardMonthBills> _fetchMonthUnlocked({
    required int year,
    required int month,
    required bool forceOverview,
  }) async {
    final activeWarm = _getValidWarmSession();
    final skipDirect =
        _isPreferWebVpnActive() || (activeWarm?.viaWebVpn == true);

    if (!skipDirect) {
      var shouldTryDirect = activeWarm != null && !activeWarm.viaWebVpn;
      if (!shouldTryDirect) {
        if (_directReachableProbe != null) {
          shouldTryDirect = await _directReachableProbe();
          if (!shouldTryDirect) {
            debugPrint('[ecard] direct probe unreachable, routing via WebVPN');
          }
        } else {
          shouldTryDirect = true;
        }
      }

      if (shouldTryDirect) {
        try {
          return await _fetchMonthWithSelfHeal(
            year: year,
            month: month,
            viaWebVpn: false,
            forceOverview: forceOverview,
          );
        } on SessionExpiredException {
          rethrow;
        } catch (error) {
          debugPrint('[ecard] direct failed, falling back to WebVPN: $error');
          _clearWarmSession();
        }
      }
    }

    try {
      final result = await _fetchMonthWithSelfHeal(
        year: year,
        month: month,
        viaWebVpn: true,
        forceOverview: forceOverview,
      );
      _markPreferWebVpn();
      return result;
    } on EcardBillQueryException {
      rethrow;
    } on SessionExpiredException catch (error) {
      throw EcardBillQueryException(error.message);
    } catch (error) {
      if (error is DioException &&
          error.type == DioExceptionType.connectionError) {
        _clearPreferWebVpn();
      }
      debugPrint('[ecard] WebVPN failed: $error');
      throw EcardBillQueryException(_friendlyErrorMessage(error));
    }
  }

  Future<CampusCardMonthBills> _fetchMonthWithSelfHeal({
    required int year,
    required int month,
    required bool viaWebVpn,
    required bool forceOverview,
  }) async {
    final warm = _getValidWarmSession();
    final canUseWarm = warm != null && warm.viaWebVpn == viaWebVpn;
    if (canUseWarm) {
      try {
        return await _fetchMonthWithMode(
          year: year,
          month: month,
          viaWebVpn: viaWebVpn,
          forceOverview: forceOverview,
          warm: warm,
        );
      } on SessionExpiredException {
        _clearWarmSession();
        if (viaWebVpn && _useSharedCache) {
          NeuWebVpnSession.invalidate(_accountKey);
        }
        rethrow;
      } catch (error) {
        debugPrint('[ecard] warm session retry needed ($error), re-establishing');
        _clearWarmSession();
        if (viaWebVpn && _useSharedCache) {
          NeuWebVpnSession.invalidate(_accountKey);
        }
      }
    }
    return _fetchMonthWithMode(
      year: year,
      month: month,
      viaWebVpn: viaWebVpn,
      forceOverview: forceOverview,
      warm: null,
    );
  }

  static String _friendlyErrorMessage(Object error) {
    if (error is EcardBillQueryException) return error.message;
    if (error is DioException) {
      final status = error.response?.statusCode;
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '校园卡服务连接超时，请稍后重试',
        DioExceptionType.badResponse =>
          status != null ? '校园卡服务暂不可用（HTTP $status）' : '校园卡服务返回异常，请稍后重试',
        DioExceptionType.connectionError => '无法连接校园卡服务，请检查网络',
        _ => '校园卡流水查询失败，请稍后重试',
      };
    }
    return '校园卡流水查询失败，请稍后重试';
  }

  Future<CampusCardMonthBills> _fetchMonthWithMode({
    required int year,
    required int month,
    required bool viaWebVpn,
    required bool forceOverview,
    required _EcardWarmSession? warm,
  }) async {
    final sw = Stopwatch()..start();
    final dio = viaWebVpn ? _vpnDio : _directDio;
    final usedWarm = warm != null;
    final Map<String, Map<String, String>> jar;
    if (warm != null) {
      jar = _copyJar(warm.jar);
    } else if (viaWebVpn) {
      jar = await (_webVpnSession ??
              NeuWebVpnSession(
                dio: _vpnDio,
                credentials: _credentials,
                now: _now,
                useCache: _useSharedCache,
              ))
          .establish(session: _session);
      await _establishEcardSso(dio: dio, jar: jar, viaWebVpn: true);
    } else {
      jar = NeuServiceSession.parseCookieJar(_session.cookies);
      await _establishEcardSso(dio: dio, jar: jar, viaWebVpn: false);
    }

    CampusCardAccountOverview? overview;
    DateTime? overviewAt;
    var overviewCached = false;
    if (warm != null &&
        !forceOverview &&
        warm.overview != null &&
        warm.overviewAt != null) {
      final overviewAge = _now().difference(warm.overviewAt!);
      if (!overviewAge.isNegative && overviewAge < overviewCacheTtl) {
        overview = warm.overview;
        overviewAt = warm.overviewAt;
        overviewCached = true;
      }
    }
    if (overview == null) {
      final baseHtml = await _getWithRedirects(
        dio: dio,
        jar: jar,
        uri: resolveIntranetUri(baseInfoUrl, viaWebVpn: viaWebVpn),
        viaWebVpn: viaWebVpn,
      );
      if (EcardBillParser.looksSessionLost(baseHtml)) {
        throw const EcardBillQueryException('未能进入校园卡账户页，请检查校园网连接或重新登录');
      }
      final parsedOverview = EcardBillParser.parseAccountOverview(
        baseHtml,
        viaWebVpn: viaWebVpn,
      );
      if (parsedOverview.balance == null) {
        throw const EcardBillQueryException('未能进入校园卡账户页，请检查校园网连接或重新登录');
      }
      overview = parsedOverview;
      overviewAt = _now();
    }

    final consumeUri = resolveIntranetUri(consumeInfoUrl, viaWebVpn: viaWebVpn);
    Map<String, String>? hiddenFields;
    String? searchButtonValue;
    final canReuseHidden =
        warm != null &&
        warm.consumeHiddenFields != null &&
        warm.consumeHiddenFields!.containsKey('__VIEWSTATE');
    if (canReuseHidden) {
      hiddenFields = Map<String, String>.from(warm.consumeHiddenFields!);
      searchButtonValue = warm.searchButtonValue;
    } else {
      final page0 = await _getWithRedirects(
        dio: dio,
        jar: jar,
        uri: consumeUri,
        viaWebVpn: viaWebVpn,
      );
      if (EcardBillParser.looksSessionLost(page0)) {
        throw const EcardBillQueryException('消费查询页面已过期，请稍后重试');
      }
      hiddenFields = EcardBillParser.extractHiddenFields(page0);
      searchButtonValue = EcardBillParser.extractInputValue(page0, const [
        r'ctl00$ContentPlaceHolder1$btnSearch',
        'ContentPlaceHolder1_btnSearch',
      ]);
    }

    final start =
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-01';
    final lastDay = DateTime(year, month + 1, 0).day;
    final today = _now();
    final isCurrentMonth = today.year == year && today.month == month;
    final endDay = isCurrentMonth && today.day < lastDay ? today.day : lastDay;
    final end =
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-'
        '${endDay.toString().padLeft(2, '0')}';

    final effectiveSearchBtn = searchButtonValue ?? '查  询';

    final initialForm = <String, String>{
      ...hiddenFields,
      r'ctl00$ContentPlaceHolder1$rbtnType': '0',
      r'ctl00$ContentPlaceHolder1$txtStartDate': start,
      r'ctl00$ContentPlaceHolder1$txtEndDate': end,
      r'ctl00$ContentPlaceHolder1$btnSearch': effectiveSearchBtn,
    };

    var html = await _postForm(
      dio: dio,
      jar: jar,
      uri: consumeUri,
      form: initialForm,
      referer: consumeUri.toString(),
      viaWebVpn: viaWebVpn,
    );
    if (EcardBillParser.looksSessionLost(html)) {
      throw const EcardBillQueryException('消费查询页面已过期，请稍后重试');
    }

    var pagesFetched = 1;
    final collected = <CampusCardBill>[];
    final seen = <String>{};
    void append(List<CampusCardBill> pageBills) {
      for (final bill in pageBills) {
        if (seen.add(bill.id)) collected.add(bill);
      }
    }

    append(EcardBillParser.parseBillTable(html));
    var truncated = false;
    for (var page = 2; page <= maxBillPages; page++) {
      if (!EcardBillParser.hasNextPage(html, page)) break;
      final pageForm = <String, String>{
        ...EcardBillParser.extractHiddenFields(html),
        r'ctl00$ContentPlaceHolder1$rbtnType': '0',
        r'ctl00$ContentPlaceHolder1$txtStartDate': start,
        r'ctl00$ContentPlaceHolder1$txtEndDate': end,
        '__EVENTTARGET': r'ctl00$ContentPlaceHolder1$AspNetPager1',
        '__EVENTARGUMENT': '$page',
      };
      html = await _postForm(
        dio: dio,
        jar: jar,
        uri: consumeUri,
        form: pageForm,
        referer: consumeUri.toString(),
        viaWebVpn: viaWebVpn,
      );
      if (EcardBillParser.looksSessionLost(html)) break;
      pagesFetched++;
      final more = EcardBillParser.parseBillTable(html);
      if (more.isEmpty) break;
      final prevCount = collected.length;
      append(more);
      if (collected.length == prevCount) break;
      if (page == maxBillPages && EcardBillParser.hasNextPage(html, page + 1)) {
        truncated = true;
      }
    }

    final latestHidden = EcardBillParser.extractHiddenFields(html);
    _setWarmSession(
      _EcardWarmSession(
        viaWebVpn: viaWebVpn,
        sessionCreatedAt: _session.createdAt,
        establishedAt: warm?.establishedAt ?? _now(),
        jar: _copyJar(jar),
        overview: overview,
        overviewAt: overviewAt,
        consumeHiddenFields: latestHidden.containsKey('__VIEWSTATE')
            ? latestHidden
            : null,
        searchButtonValue:
            EcardBillParser.extractInputValue(html, const [
              r'ctl00$ContentPlaceHolder1$btnSearch',
              'ContentPlaceHolder1_btnSearch',
            ]) ??
            effectiveSearchBtn,
      ),
    );

    collected.sort((a, b) => b.time.compareTo(a.time));
    debugPrint(
      '[ecard] fetch $year-${month.toString().padLeft(2, '0')} '
      'via=${viaWebVpn ? 'webvpn' : 'direct'} '
      'warm=$usedWarm overviewCached=$overviewCached '
      'pages=$pagesFetched bills=${collected.length} '
      'ms=${sw.elapsedMilliseconds}',
    );
    return CampusCardMonthBills(
      year: year,
      month: month,
      bills: collected,
      truncated: truncated,
      fetchedAt: _now(),
      viaWebVpn: viaWebVpn,
      accountOverview: overview,
    );
  }

  static Map<String, Map<String, String>> _copyJar(
    Map<String, Map<String, String>> jar,
  ) => <String, Map<String, String>>{
    for (final entry in jar.entries)
      entry.key: Map<String, String>.from(entry.value),
  };

  Future<void> _establishEcardSso({
    required Dio dio,
    required Map<String, Map<String, String>> jar,
    required bool viaWebVpn,
  }) async {
    // CAS 必须接收原始 serviceCard URL；仅在拿到 ticket 重定向后再包装为 WebVPN URL。
    final entryUri = Uri.https('pass.neu.edu.cn', '/tpass/login', {
      'service': serviceCard,
    });

    var casResp = await _getSingleBytes(dio: dio, jar: jar, uri: entryUri);
    var location = casResp.headers.value('location');

    if (location == null || !location.contains('ticket=')) {
      final refreshed = await _refreshCasJarWithCredentials();
      for (final entry in refreshed.entries) {
        jar.putIfAbsent(entry.key, () => <String, String>{}).addAll(entry.value);
      }
      casResp = await _getSingleBytes(dio: dio, jar: jar, uri: entryUri);
      location = casResp.headers.value('location');
    }

    String html;
    String referer;
    if (location != null && location.isNotEmpty && location.contains('ticket=')) {
      var callbackUri = entryUri.resolve(location);
      if (viaWebVpn && isIntranetUrl(callbackUri.toString())) {
        callbackUri = Uri.parse(encryptUrlToWebVpn(callbackUri.toString()));
      }
      html = await _getWithRedirects(
        dio: dio,
        jar: jar,
        uri: callbackUri,
        viaWebVpn: viaWebVpn,
      );
      referer = callbackUri.toString();
    } else {
      html = _decodeResponse(casResp);
      referer = casResp.realUri.toString();
    }

    final ssoForm = EcardBillParser.extractSsoLoginForm(html);
    if (ssoForm != null) {
      await _postForm(
        dio: dio,
        jar: jar,
        uri: resolveIntranetUri(ssoLoginUrl, viaWebVpn: viaWebVpn),
        form: ssoForm,
        referer: referer,
        viaWebVpn: viaWebVpn,
      );
    }
  }

  Future<Map<String, Map<String, String>>> _refreshCasJarWithCredentials() async {
    final saved = await _credentials.read();
    final password = saved?.password;
    final studentId = _session.studentId.trim();
    if (saved == null ||
        password == null ||
        password.isEmpty ||
        (studentId.isNotEmpty && saved.username.trim() != studentId)) {
      throw const SessionExpiredException('登录状态已过期，请重新登录');
    }
    final cas = await NeuCasClient().login(
      username: saved.username,
      password: password,
    );
    return NeuServiceSession.parseCookieJar(cas.cookies);
  }

  Future<Response<List<int>>> _getSingleBytes({
    required Dio dio,
    required Map<String, Map<String, String>> jar,
    required Uri uri,
  }) async {
    final cookie = NeuServiceSession.cookieHeaderFor(jar, uri.host);
    final response = await dio.getUri<List<int>>(
      uri,
      options: Options(
        responseType: ResponseType.bytes,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 600,
        headers: {
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
      ),
    );
    _captureCookies(jar, uri, response.headers);
    final status = response.statusCode ?? 0;
    if (status >= 500) {
      throw EcardBillQueryException('校园卡服务暂不可用（HTTP $status）');
    }
    if (status >= 400) {
      throw EcardBillQueryException('校园卡接口返回 HTTP $status');
    }
    return response;
  }

  Future<String> _getWithRedirects({
    required Dio dio,
    required Map<String, Map<String, String>> jar,
    required Uri uri,
    required bool viaWebVpn,
  }) async {
    var current = uri;
    for (var hop = 0; hop < 12; hop++) {
      final response = await _getSingleBytes(dio: dio, jar: jar, uri: current);
      final status = response.statusCode ?? 0;
      final location = response.headers.value('location');
      if (status >= 300 &&
          status < 400 &&
          location != null &&
          location.isNotEmpty) {
        var next = current.resolve(location);
        if (viaWebVpn && isIntranetHost(next.host)) {
          next = Uri.parse(encryptUrlToWebVpn(next.toString()));
        }
        current = next;
        continue;
      }
      return _decodeResponse(response);
    }
    throw const EcardBillQueryException('校园卡重定向次数过多');
  }

  Future<String> _postForm({
    required Dio dio,
    required Map<String, Map<String, String>> jar,
    required Uri uri,
    required Map<String, String> form,
    required String referer,
    required bool viaWebVpn,
  }) async {
    final cookie = NeuServiceSession.cookieHeaderFor(jar, uri.host);
    final response = await dio.postUri<List<int>>(
      uri,
      data: form,
      options: Options(
        responseType: ResponseType.bytes,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 600,
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
          'Referer': referer,
        },
      ),
    );
    _captureCookies(jar, uri, response.headers);
    final status = response.statusCode ?? 0;
    final location = response.headers.value('location');
    if ((status == 301 ||
            status == 302 ||
            status == 303 ||
            status == 307 ||
            status == 308) &&
        location != null &&
        location.isNotEmpty) {
      var next = uri.resolve(location);
      if (viaWebVpn && isIntranetHost(next.host)) {
        next = Uri.parse(encryptUrlToWebVpn(next.toString()));
      }
      return _getWithRedirects(
        dio: dio,
        jar: jar,
        uri: next,
        viaWebVpn: viaWebVpn,
      );
    }
    if (status >= 500) {
      throw EcardBillQueryException('校园卡服务暂不可用（HTTP $status）');
    }
    if (status >= 400) {
      throw EcardBillQueryException('校园卡接口返回 HTTP $status');
    }
    return _decodeResponse(response);
  }

  static String _decodeResponse(Response<List<int>> response) {
    final bytes = response.data ?? const <int>[];
    final contentType = response.headers.value(Headers.contentTypeHeader);
    return EcardBillParser.decodeHtmlBytes(bytes, contentType: contentType);
  }

  static void _captureCookies(
    Map<String, Map<String, String>> jar,
    Uri uri,
    Headers headers,
  ) {
    final rawHeaders = headers['set-cookie'];
    if (rawHeaders == null || rawHeaders.isEmpty) return;
    for (final raw in rawHeaders) {
      final parts = raw.split(RegExp(r',(?=[^;]+=)'));
      for (final part in parts) {
        final first = part.split(';').first.trim();
        final equals = first.indexOf('=');
        if (equals <= 0) continue;
        final name = first.substring(0, equals).trim();
        final value = first.substring(equals + 1).trim();
        if (name.isEmpty || value.isEmpty) continue;
        jar.putIfAbsent(uri.host, () => <String, String>{})[name] = value;
      }
    }
  }
}
