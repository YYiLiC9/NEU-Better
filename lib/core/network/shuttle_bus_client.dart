import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../auth/credential_store.dart';
import '../models/shuttle_bus_models.dart';
import '../storage/account_scope.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';

/// 校车预约接口异常。
class ShuttleBusException implements Exception {
  const ShuttleBusException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// `book.neu.edu.cn` 页面内嵌 JS 数据与接口响应解析器（纯函数，便于单测）。
abstract final class ShuttleBusParser {
  /// 从 HTML 内嵌脚本中提取 `var <varName> = [...] / {...}` 的 JSON 字面量。
  ///
  /// 按字符串引号与转义符扫描配对括号，避免 HTML 描述里的 `;` 或 `}` 截断结果。
  static Object? extractJsVarJson(String html, String varName) {
    final pattern = RegExp('var\\s+${RegExp.escape(varName)}\\s*=');
    final match = pattern.firstMatch(html);
    if (match == null) return null;

    var i = match.end;
    while (i < html.length && html.codeUnitAt(i) <= 0x20) {
      i++;
    }
    if (i >= html.length) return null;

    final open = html[i];
    if (open != '[' && open != '{') return null;
    final close = open == '[' ? ']' : '}';

    var depth = 0;
    var inString = false;
    var stringQuote = '';
    var escaped = false;

    for (var pos = i; pos < html.length; pos++) {
      final ch = html[pos];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == stringQuote) {
          inString = false;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        inString = true;
        stringQuote = ch;
        continue;
      }
      if (ch == open) {
        depth++;
      } else if (ch == close) {
        depth--;
        if (depth == 0) {
          final slice = html.substring(i, pos + 1);
          try {
            return jsonDecode(slice);
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  /// 解析 `rule/56`、`rule/57` 中的 `var resource = [...]` 可预约日期与班次。
  static List<ShuttleBusDaySlots> parseDaySlots(String html) {
    final raw = extractJsVarJson(html, 'resource');
    if (raw is! List) return const <ShuttleBusDaySlots>[];
    final result = <ShuttleBusDaySlots>[];
    for (final item in raw) {
      if (item is Map) {
        final parsed = ShuttleBusDaySlots.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (parsed != null) result.add(parsed);
      }
    }
    return List.unmodifiable(result);
  }

  /// 解析 `var bookRule = {...}` 中的 `option`（是否收费 `pay` 与可提前天数 `canBookDay`）。
  static ({bool requiresPay, int canBookDay}) parseBookRuleOption(String html) {
    final raw = extractJsVarJson(html, 'bookRule');
    if (raw is! Map) return (requiresPay: true, canBookDay: 3);
    final optionRaw = raw['option'];
    if (optionRaw is String && optionRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(optionRaw);
        if (decoded is Map) {
          final pay = decoded['pay'] != false;
          final rawDays = decoded['canBookDay'];
          final canBookDay = rawDays is int
              ? rawDays
              : int.tryParse(rawDays?.toString() ?? '') ?? 3;
          return (requiresPay: pay, canBookDay: canBookDay);
        }
      } catch (_) {}
    }
    return (requiresPay: true, canBookDay: 3);
  }

  /// 解析 `orderList` 页面中的学生班车订单（过滤 `stu_bus` / 56 / 57，剔除 `status == 8`）。
  static List<ShuttleBusOrder> parseOrders(String html) {
    final raw = extractJsVarJson(html, 'orderList');
    if (raw is! List) return const <ShuttleBusOrder>[];
    final orders = <ShuttleBusOrder>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final ruleSn = (map['ruleSn'] ?? '').toString().trim();
      final rawRuleId = map['ruleId'];
      final ruleId = rawRuleId is int
          ? rawRuleId
          : int.tryParse(rawRuleId?.toString() ?? '');
      if (ruleSn != 'stu_bus' && ruleId != 56 && ruleId != 57) continue;
      final parsed = ShuttleBusOrder.fromJson(map);
      if (parsed == null || parsed.status.code == 8) continue;
      // 显式跳过原始状态码为 8 的隐藏/废弃记录。
      if (map['status'] == 8 || map['status'] == '8') continue;
      orders.add(parsed);
    }
    orders.sort((a, b) {
      final dateCmp = b.bookDate.compareTo(a.bookDate);
      if (dateCmp != 0) return dateCmp;
      final bCreated = b.createTime ?? DateTime.fromMillisecondsSinceEpoch(0);
      final aCreated = a.createTime ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bCreated.compareTo(aCreated);
    });
    return List.unmodifiable(orders);
  }

  /// 解析下单/重新支付接口返回的 JSON。
  static ({ShuttleBusPayParams? payParams, String? orderId}) parsePayResponse(
    Object? body,
  ) {
    final map = _decodeJsonMap(body);
    if (map == null) {
      throw const ShuttleBusException('校车预约接口返回格式异常');
    }
    final rawCode = map['code'];
    final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
    if (code != 0) {
      final msg = (map['msg'] ?? '预约失败，请稍后重试').toString().trim();
      throw ShuttleBusException(msg.isEmpty ? '预约失败，请稍后重试' : msg);
    }
    final data = map['data'];
    if (data is Map) {
      final dataMap = Map<String, dynamic>.from(data);
      final sign = (dataMap['sign'] ?? '').toString().trim();
      final jsonData = (dataMap['jsonData'] ?? '').toString().trim();
      final partnerid = (dataMap['partnerid'] ?? '').toString().trim();
      final orderId = (dataMap['id'] ?? dataMap['orderId'])?.toString().trim();
      if (sign.isNotEmpty && jsonData.isNotEmpty && partnerid.isNotEmpty) {
        return (
          payParams: ShuttleBusPayParams(
            sign: sign,
            jsonData: jsonData,
            partnerid: partnerid,
            orderId: (orderId != null && orderId.isNotEmpty) ? orderId : null,
          ),
          orderId: (orderId != null && orderId.isNotEmpty) ? orderId : null,
        );
      }
      if (orderId != null && orderId.isNotEmpty) {
        return (payParams: null, orderId: orderId);
      }
    }
    if (data is String && data.trim().isNotEmpty) {
      return (payParams: null, orderId: data.trim());
    }
    throw const ShuttleBusException('校车预约未返回支付参数');
  }

  /// 校验取消订单响应。
  static void assertActionOk(Object? body, {String fallbackError = '操作失败'}) {
    final map = _decodeJsonMap(body);
    if (map == null) {
      throw ShuttleBusException(fallbackError);
    }
    final rawCode = map['code'];
    final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
    if (code != 0) {
      final msg = (map['msg'] ?? fallbackError).toString().trim();
      throw ShuttleBusException(msg.isEmpty ? fallbackError : msg);
    }
  }

  /// 判断返回 HTML 是否回落到统一身份认证登录页。
  static bool looksSessionLost(String html) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) return true;
    return trimmed.contains('pass.neu.edu.cn/tpass/login') ||
        trimmed.contains('id="loginForm"') ||
        trimmed.contains("id='loginForm'") ||
        trimmed.contains('name="lt"') ||
        trimmed.contains("name='lt'") ||
        trimmed.contains('name="execution"') ||
        trimmed.contains('统一身份认证');
  }

  static Map<String, dynamic>? _decodeJsonMap(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }
}

class _CachedBookingSession {
  const _CachedBookingSession({
    required this.jar,
    required this.sessionCreatedAt,
    required this.cachedAt,
  });

  final Map<String, Map<String, String>> jar;
  final DateTime sessionCreatedAt;
  final DateTime cachedAt;
}

/// 东北大学校车预约客户端（直连 `book.neu.edu.cn`，无需 WebVPN）。
///
/// 注意：Spring CAS 校验要求 `service` 必须是 `http://book.neu.edu.cn/booking/page/nine_grid`；
/// 拿到 `JSESSIONID` 后，后续所有页面与 JSON 接口均通过 HTTPS 调用。
class ShuttleBusClient {
  ShuttleBusClient(
    this._session, {
    Dio? dio,
    CredentialStore? credentials,
    bool? useSharedCache,
    DateTime Function()? now,
  }) : _useSharedCache = useSharedCache ?? (dio == null),
       _dio = dio ?? _buildDio(),
       _ownsDio = dio == null,
       _credentials = credentials ?? const SecureCredentialStore(),
       _now = now ?? DateTime.now;

  static const String bookingHost = 'book.neu.edu.cn';
  static const String casService =
      'http://book.neu.edu.cn/booking/page/nine_grid';
  static const String baseOrigin = 'https://book.neu.edu.cn/booking';
  static const Duration sessionTtl = Duration(minutes: 15);

  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 15) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/130.0.0.0 Mobile Safari/537.36';

  static final Map<String, _CachedBookingSession> _sharedCache =
      <String, _CachedBookingSession>{};

  final AuthSession _session;
  final bool _useSharedCache;
  final Dio _dio;
  final bool _ownsDio;
  final CredentialStore _credentials;
  final DateTime Function() _now;

  _CachedBookingSession? _localCache;

  static Dio _buildDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 12),
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
        headers: const <String, String>{
          'User-Agent': _mobileUa,
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
        },
      ),
    );
  }

  /// 清空指定账号（或全部账号）的校车预约内存会话缓存。
  static void clearSessionCache([String? studentId]) {
    if (studentId == null) {
      _sharedCache.clear();
    } else {
      _sharedCache.remove(AccountScope.normalize(studentId));
    }
  }

  void close() {
    if (_ownsDio) _dio.close(force: true);
  }

  String get _accountKey => AccountScope.normalize(_session.studentId);

  _CachedBookingSession? _getValidCached() {
    final entry = _useSharedCache ? _sharedCache[_accountKey] : _localCache;
    if (entry == null) return null;
    final age = _now().difference(entry.cachedAt);
    if (entry.sessionCreatedAt != _session.createdAt ||
        age.isNegative ||
        age >= sessionTtl) {
      _clearCached();
      return null;
    }
    return entry;
  }

  void _storeCached(Map<String, Map<String, String>> jar) {
    final entry = _CachedBookingSession(
      jar: _copyJar(jar),
      sessionCreatedAt: _session.createdAt,
      cachedAt: _now(),
    );
    if (_useSharedCache) {
      _sharedCache[_accountKey] = entry;
    } else {
      _localCache = entry;
    }
  }

  void _clearCached() {
    if (_useSharedCache) {
      _sharedCache.remove(_accountKey);
    } else {
      _localCache = null;
    }
  }

  /// 并行拉取南湖→浑南、浑南→南湖的可预约班次及「我的预约」记录。
  Future<ShuttleBusSnapshot> fetchSnapshot() => _withSelfHeal((jar) async {
    final results = await Future.wait<String>(<Future<String>>[
      _getPage(
        '$baseOrigin/page/rule/${ShuttleBusDirection.nanhuToHunnan.ruleId}',
        jar,
      ),
      _getPage(
        '$baseOrigin/page/rule/${ShuttleBusDirection.hunnanToNanhu.ruleId}',
        jar,
      ),
      _getPage('$baseOrigin/page/orderList', jar),
    ]);

    for (final html in results) {
      if (ShuttleBusParser.looksSessionLost(html)) {
        throw const SessionExpiredException('预约平台会话已失效');
      }
    }

    final nanhuOpt = ShuttleBusParser.parseBookRuleOption(results[0]);
    final hunnanOpt = ShuttleBusParser.parseBookRuleOption(results[1]);
    final schedules = <ShuttleBusDirection, ShuttleBusRouteSchedule>{
      ShuttleBusDirection.nanhuToHunnan: ShuttleBusRouteSchedule(
        direction: ShuttleBusDirection.nanhuToHunnan,
        requiresPay: nanhuOpt.requiresPay,
        canBookDay: nanhuOpt.canBookDay,
        days: ShuttleBusParser.parseDaySlots(results[0]),
      ),
      ShuttleBusDirection.hunnanToNanhu: ShuttleBusRouteSchedule(
        direction: ShuttleBusDirection.hunnanToNanhu,
        requiresPay: hunnanOpt.requiresPay,
        canBookDay: hunnanOpt.canBookDay,
        days: ShuttleBusParser.parseDaySlots(results[1]),
      ),
    };
    final orders = ShuttleBusParser.parseOrders(results[2]);
    return ShuttleBusSnapshot(
      schedules: Map.unmodifiable(schedules),
      orders: orders,
      fetchedAt: _now(),
    );
  });

  /// 创建学生班车预约订单；收费班次返回 `payParams` 供跳转支付页。
  Future<({ShuttleBusPayParams? payParams, String? orderId})> createOrder({
    required ShuttleBusDirection direction,
    required String bookDate,
    required ShuttleBusSlot slot,
    bool requiresPay = true,
  }) => _withSelfHeal((jar) async {
    final path = requiresPay ? '/v2/order/create' : '/order/create_bus';
    final payload = <String, dynamic>{
      'ruleId': direction.ruleId,
      'bookDate': bookDate,
      'periodName': slot.value,
      if (requiresPay) 'periodId': slot.id,
      'bookCount': 1,
      'busDateTime': '$bookDate ${slot.value}',
    };
    final data = await _postJson('$baseOrigin$path', payload, jar);
    return ShuttleBusParser.parsePayResponse(data);
  });

  /// 为待支付订单重新获取支付参数。
  Future<ShuttleBusPayParams> fetchRepayParams(String orderId) =>
      _withSelfHeal((jar) async {
        final data = await _getJson(
          '$baseOrigin/order/orderRepay?id=${Uri.encodeQueryComponent(orderId)}',
          jar,
        );
        final parsed = ShuttleBusParser.parsePayResponse(data);
        final params = parsed.payParams;
        if (params == null) {
          throw const ShuttleBusException('未能获取支付参数，请稍后重试');
        }
        return params;
      });

  /// 取消允许取消的已预约订单。
  Future<void> cancelOrder(String orderId) => _withSelfHeal((jar) async {
    final data = await _postJson(
      '$baseOrigin/order/cancel',
      <String, dynamic>{'orderId': orderId},
      jar,
    );
    ShuttleBusParser.assertActionOk(data, fallbackError: '取消预约失败，请稍后重试');
  });

  Future<T> _withSelfHeal<T>(
    Future<T> Function(Map<String, Map<String, String>> jar) action,
  ) async {
    final hadCache = _getValidCached() != null;
    final jar = await _ensureBookingJar(forceRefresh: false);
    try {
      return await action(jar);
    } on SessionExpiredException {
      if (!hadCache) rethrow;
      debugPrint('[shuttle_bus] cached session expired, refreshing once');
      _clearCached();
      final freshJar = await _ensureBookingJar(forceRefresh: true);
      return action(freshJar);
    } on ShuttleBusException {
      rethrow;
    } on DioException catch (error) {
      throw ShuttleBusException(_friendlyDioError(error));
    }
  }

  Future<Map<String, Map<String, String>>> _ensureBookingJar({
    required bool forceRefresh,
  }) async {
    if (!forceRefresh) {
      final cached = _getValidCached();
      if (cached != null) {
        return _copyJar(cached.jar);
      }
    }

    try {
      final result = await NeuServiceSession(dio: _dio).establish(
        sessionCookies: _session.cookies,
        service: casService,
        targetHost: bookingHost,
      );
      final jar = NeuServiceSession.parseCookieJar(result.cookies);
      _captureJSessionFromUri(jar, result.finalUri);
      if (_hasBookingCookie(jar)) {
        _storeCached(jar);
        return _copyJar(jar);
      }
    } on SessionExpiredException catch (error) {
      debugPrint('[shuttle_bus] sso establish failed: $error');
    }

    final saved = await _credentials.read();
    final password = saved?.password;
    final studentId = _session.studentId.trim();
    if (saved == null ||
        password == null ||
        password.isEmpty ||
        (studentId.isNotEmpty && saved.username.trim() != studentId)) {
      throw const ShuttleBusException('登录状态已过期，请重新登录后使用校车预约');
    }

    final cas = await NeuCasClient(dio: _dio).login(
      username: saved.username,
      password: password,
      service: casService,
    );
    final jar = NeuServiceSession.parseCookieJar(cas.cookies);
    _captureJSessionFromUri(jar, cas.finalUri);
    if (!_hasBookingCookie(jar)) {
      throw const ShuttleBusException('未能进入校车预约平台，请稍后重试');
    }
    _storeCached(jar);
    return _copyJar(jar);
  }

  Future<String> _getPage(
    String url,
    Map<String, Map<String, String>> jar,
  ) async {
    final uri = Uri.parse(url);
    final cookie = NeuServiceSession.cookieHeaderFor(jar, bookingHost);
    final response = await _dio.getUri<String>(
      uri,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
        headers: <String, String>{
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
      ),
    );
    _captureSetCookies(jar, uri.host, response.headers);
    final status = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    if (status >= 300 && status < 400) {
      if (location.contains('tpass') || location.contains('login')) {
        throw const SessionExpiredException('预约平台会话已失效');
      }
      throw ShuttleBusException('校车预约页面异常跳转（HTTP $status）');
    }
    if (status >= 400) {
      throw ShuttleBusException('校车预约服务暂不可用（HTTP $status）');
    }
    return response.data ?? '';
  }

  Future<Object?> _getJson(
    String url,
    Map<String, Map<String, String>> jar,
  ) async {
    final uri = Uri.parse(url);
    final cookie = NeuServiceSession.cookieHeaderFor(jar, bookingHost);
    final response = await _dio.getUri<String>(
      uri,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
        headers: <String, String>{
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
          'Accept': 'application/json, text/plain, */*',
          'X-Requested-With': 'XMLHttpRequest',
        },
      ),
    );
    _captureSetCookies(jar, uri.host, response.headers);
    final status = response.statusCode ?? 0;
    if (status >= 300 && status < 400) {
      throw const SessionExpiredException('预约平台会话已失效');
    }
    final text = response.data ?? '';
    if (ShuttleBusParser.looksSessionLost(text)) {
      throw const SessionExpiredException('预约平台会话已失效');
    }
    if (status >= 400) {
      throw ShuttleBusException('校车预约服务暂不可用（HTTP $status）');
    }
    return text;
  }

  Future<Object?> _postJson(
    String url,
    Map<String, dynamic> body,
    Map<String, Map<String, String>> jar,
  ) async {
    final uri = Uri.parse(url);
    final cookie = NeuServiceSession.cookieHeaderFor(jar, bookingHost);
    final response = await _dio.postUri<String>(
      uri,
      data: jsonEncode(body),
      options: Options(
        responseType: ResponseType.plain,
        contentType: 'application/json;charset=UTF-8',
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
        headers: <String, String>{
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
          'Accept': 'application/json, text/plain, */*',
          'X-Requested-With': 'XMLHttpRequest',
        },
      ),
    );
    _captureSetCookies(jar, uri.host, response.headers);
    final status = response.statusCode ?? 0;
    if (status >= 300 && status < 400) {
      throw const SessionExpiredException('预约平台会话已失效');
    }
    final text = response.data ?? '';
    if (ShuttleBusParser.looksSessionLost(text)) {
      throw const SessionExpiredException('预约平台会话已失效');
    }
    if (status >= 400) {
      throw ShuttleBusException('校车预约服务暂不可用（HTTP $status）');
    }
    return text;
  }

  static void _captureJSessionFromUri(
    Map<String, Map<String, String>> jar,
    Uri uri,
  ) {
    final match = RegExp(
      r';jsessionid=([^;/?#]+)',
      caseSensitive: false,
    ).firstMatch(uri.toString());
    if (match == null) return;
    final id = match.group(1)?.trim();
    if (id == null || id.isEmpty) return;
    final hostJar = jar.putIfAbsent(bookingHost, () => <String, String>{});
    hostJar.putIfAbsent('JSESSIONID', () => id);
  }

  static void _captureSetCookies(
    Map<String, Map<String, String>> jar,
    String host,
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
        jar.putIfAbsent(host, () => <String, String>{})[name] = value;
      }
    }
  }

  static bool _hasBookingCookie(Map<String, Map<String, String>> jar) {
    final header = NeuServiceSession.cookieHeaderFor(jar, bookingHost);
    return header != null && header.trim().isNotEmpty;
  }

  static Map<String, Map<String, String>> _copyJar(
    Map<String, Map<String, String>> jar,
  ) => <String, Map<String, String>>{
    for (final entry in jar.entries)
      entry.key: Map<String, String>.from(entry.value),
  };

  static String _friendlyDioError(DioException error) {
    final status = error.response?.statusCode;
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '连接校车预约平台超时，请稍后重试',
      DioExceptionType.badResponse =>
        status != null ? '校车预约服务暂不可用（HTTP $status）' : '校车预约服务返回异常',
      DioExceptionType.connectionError => '无法连接校车预约平台，请检查网络',
      _ => '校车预约请求失败，请稍后重试',
    };
  }
}
