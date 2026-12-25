import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../auth/credential_store.dart';
import '../storage/account_scope.dart';
import '../storage/account_snapshot_cache.dart';
import 'in_flight_request.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';

/// 校园卡余额变更通知（余额中心或首页刷新后触发同步）。
final campusCardBalanceChanged = ValueNotifier<int>(0);

/// 校园卡余额查询异常。
class CampusCardQueryException implements Exception {
  const CampusCardQueryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 校园卡余额读数（来源：一号通 `personal.neu.edu.cn/portal/personal/frontend/data`）。
@immutable
class CampusCardReading {
  const CampusCardReading({
    required this.balance,
    required this.rawValue,
    required this.unit,
    required this.isMasked,
    required this.fetchedAt,
  });

  final double? balance;
  final String rawValue;
  final String unit;
  final bool isMasked;
  final DateTime fetchedAt;

  String get formattedAmount {
    if (balance != null) return balance!.toStringAsFixed(2);
    if (isMasked && rawValue.isNotEmpty) return rawValue;
    return '--';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'balance': balance,
    'rawValue': rawValue,
    'unit': unit,
    'isMasked': isMasked,
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  static CampusCardReading? fromJson(Map<String, dynamic> json) {
    final rawValue = (json['rawValue'] ?? '').toString();
    final rawBalance = json['balance'];
    final balance = rawBalance is num
        ? rawBalance.toDouble()
        : double.tryParse(rawBalance?.toString().trim() ?? '');
    final isMasked = json['isMasked'] == true;
    if (balance == null && (!isMasked || rawValue.isEmpty)) return null;
    final unit = (json['unit'] ?? '元').toString().trim();
    final fetched =
        DateTime.tryParse((json['fetchedAt'] ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return CampusCardReading(
      balance: balance,
      rawValue: rawValue,
      unit: unit.isEmpty ? '元' : unit,
      isMasked: isMasked,
      fetchedAt: fetched,
    );
  }
}

/// 从 `/portal/personal/frontend/data/items?type=personal_data` 中查找校园卡余额项目 ID。
({String id, String unit})? parseCampusCardItemRef(Object? payload) {
  final root = _asMap(payload);
  final rawD = root['d'];
  final data = _asMap(rawD);
  final rawList = rawD is List ? rawD : (data['data'] ?? data['list']);
  if (rawList is! List) return null;

  final maps = <Map<String, dynamic>>[
    for (final item in rawList)
      if (item is Map) Map<String, dynamic>.from(item),
  ];

  Map<String, dynamic>? match;
  for (final item in maps) {
    if ((item['key'] ?? '').toString().trim() == 'card.balance') {
      match = item;
      break;
    }
  }
  match ??= _findByName(
    maps,
    (name) => name.contains('校园卡') && name.contains('余额'),
  );
  match ??= _findByName(
    maps,
    (name) => name.contains('一卡通') && name.contains('余额'),
  );
  if (match == null) return null;

  final id = (match['id'] ?? '').toString().trim();
  if (id.isEmpty) return null;
  final unit = (match['unit'] ?? '').toString().trim();
  return (id: id, unit: unit.isEmpty ? '元' : unit);
}

Map<String, dynamic>? _findByName(
  List<Map<String, dynamic>> maps,
  bool Function(String name) predicate,
) {
  for (final item in maps) {
    final name = (item['name'] ?? '').toString().trim();
    if (predicate(name)) return item;
  }
  return null;
}

/// 解析 `/portal/personal/frontend/data/detail?id=<id>` 的余额值。
CampusCardReading parseCampusCardDetail(
  Object? payload, {
  String defaultUnit = '元',
  DateTime? now,
}) {
  final root = _asMap(payload);
  final d = _asMap(root['d']);
  final data = d['data'] is Map ? _asMap(d['data']) : d;
  final raw = data['value'];
  final rawText = raw?.toString().trim() ?? '';
  final unitText = (data['unit'] ?? '').toString().trim();
  final unit = unitText.isEmpty ? defaultUnit : unitText;
  final timestamp = now ?? DateTime.now();

  if (rawText.isEmpty) {
    throw const CampusCardQueryException('校园卡余额格式无法识别');
  }

  final cleaned = rawText
      .replaceAll(',', '')
      .replaceAll(RegExp(r'^[¥￥]\s*'), '')
      .replaceAll(RegExp(r'\s*元$'), '')
      .trim();
  final numeric = double.tryParse(cleaned);
  if (numeric != null) {
    return CampusCardReading(
      balance: numeric,
      rawValue: numeric.toStringAsFixed(2),
      unit: unit,
      isMasked: false,
      fetchedAt: timestamp,
    );
  }

  if (RegExp(r'[*＊•●]').hasMatch(rawText)) {
    return CampusCardReading(
      balance: null,
      rawValue: rawText,
      unit: unit,
      isMasked: true,
      fetchedAt: timestamp,
    );
  }

  throw const CampusCardQueryException('校园卡余额格式无法识别');
}

/// 一号通校园卡余额只读客户端（复用 `personal.neu.edu.cn` 会话）。
class CampusCardClient {
  CampusCardClient(this._session, {Dio? dio, CredentialStore? credentials})
    : _dio = dio ?? _buildDio(),
      _credentials = credentials ?? const SecureCredentialStore();

  final AuthSession _session;
  final Dio _dio;
  final CredentialStore _credentials;

  static const _host = 'personal.neu.edu.cn';
  static const _portalBase = 'https://personal.neu.edu.cn/portal';
  static const _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/157.0.0.0 Safari/537.36 Edg/157.0.0.0';

  String? _cookieHeader;
  final _sessionRefresh = InFlightRequest<void>();

  static Dio _buildDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 15),
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': _browserUa,
          'Accept': 'application/json, text/plain, */*',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );
  }

  void close() => _dio.close(force: true);

  String get _cookie {
    return _cookieHeader ??=
        NeuServiceSession.cookieHeaderFor(
          NeuServiceSession.parseCookieJar(_session.cookies),
          _host,
        ) ??
        '';
  }

  Map<String, String> get _headers => {
    if (_cookie.isNotEmpty) 'Cookie': _cookie,
    'X-Requested-With': 'XMLHttpRequest',
    'Referer': 'https://personal.neu.edu.cn/portal/',
  };

  Future<CampusCardReading> fetchBalance() async {
    final itemsRoot = _asMap(
      await _getJson(
        '/personal/frontend/data/items',
        query: {'type': 'personal_data'},
      ),
    );
    _ensureBusinessOk(itemsRoot);
    final ref = parseCampusCardItemRef(itemsRoot);
    if (ref == null) {
      throw const CampusCardQueryException('门户未返回校园卡余额项目');
    }

    final detailRoot = _asMap(
      await _getJson(
        '/personal/frontend/data/detail',
        query: {'id': ref.id},
      ),
    );
    _ensureBusinessOk(detailRoot);
    return parseCampusCardDetail(detailRoot, defaultUnit: ref.unit);
  }

  Future<Object?> _getJson(String path, {Map<String, String>? query}) async {
    final uri = Uri.parse('$_portalBase$path').replace(queryParameters: query);
    var response = await _dio.get<String>(
      uri.toString(),
      options: Options(headers: _headers),
    );
    if (_looksExpired(response)) {
      await _refreshSession();
      response = await _dio.get<String>(
        uri.toString(),
        options: Options(headers: _headers),
      );
      if (_looksExpired(response)) {
        throw const CampusCardQueryException('一号通会话已过期，请重新登录');
      }
    }
    final status = response.statusCode ?? 0;
    if (status >= 400) {
      throw CampusCardQueryException('校园卡接口返回 HTTP $status');
    }
    return _decode(response.data);
  }

  bool _looksExpired(Response<String> response) {
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403) return true;
    final body = (response.data ?? '').trimLeft();
    if (body.startsWith('<')) return true;
    if (body.contains('pass.neu.edu.cn') || body.contains('/tpass/login')) {
      return true;
    }
    final root = _asMap(_decode(body));
    if (root['hasLogin'] == false) return true;
    final message = (root['m'] ?? root['message'] ?? '').toString();
    if (message.contains('未登录') || message.contains('登录超时')) return true;
    final businessCode = _asInt(root['e']);
    if (businessCode != null &&
        businessCode != 0 &&
        (message.contains('登录') || message.contains('失效'))) {
      return true;
    }
    return false;
  }

  Future<void> _refreshSession() => _sessionRefresh.run(_renewSession);

  Future<void> _renewSession() async {
    try {
      final result = await NeuServiceSession().establish(
        sessionCookies: _session.cookies,
        service: NeuCasClient.service,
        targetHost: _host,
      );
      final header = NeuServiceSession.cookieHeaderFor(
        NeuServiceSession.parseCookieJar(result.cookies),
        _host,
      );
      if (header != null && header.isNotEmpty) {
        _cookieHeader = header;
        return;
      }
    } catch (error) {
      debugPrint('[campus_card] sso refresh failed: $error');
    }
    final credentials = await _credentials.read();
    final password = credentials?.password;
    if (credentials == null || password == null || password.isEmpty) {
      throw const CampusCardQueryException('会话已过期，请重新登录');
    }
    final result = await NeuCasClient().login(
      username: credentials.username,
      password: password,
    );
    final header = NeuServiceSession.cookieHeaderFor(
      NeuServiceSession.parseCookieJar(result.cookies),
      _host,
    );
    if (header == null || header.isEmpty) {
      throw const CampusCardQueryException('刷新一号通会话失败');
    }
    _cookieHeader = header;
  }

  void _ensureBusinessOk(Map<String, dynamic> root) {
    final code = _asInt(root['e']);
    if (code != null && code != 0) {
      throw CampusCardQueryException(
        (root['m'] ?? '校园卡接口返回错误 $code').toString(),
      );
    }
  }
}

/// 校园卡余额本地缓存（按账号隔离）。
class CampusCardCacheStore {
  CampusCardCacheStore({List<File>? candidates, String? studentId})
    : _candidates =
          candidates ?? AccountScope.scopedFiles(_fileName, account: studentId);

  static const _fileName = 'campus_card_cache.json';

  final List<File> _candidates;

  Future<CampusCardReading?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        final reading = CampusCardReading.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (reading != null) return reading;
      } catch (error) {
        debugPrint('[campus_card] cache read failed at ${file.path}: $error');
      }
    }
    return null;
  }

  Future<void> write(CampusCardReading reading) async {
    final payload = jsonEncode(reading.toJson());
    for (final file in _candidates) {
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString(payload, flush: true);
        return;
      } catch (error) {
        debugPrint('[campus_card] cache save failed at ${file.path}: $error');
      }
    }
  }

  Future<void> clear() async {
    for (final file in _candidates) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('[campus_card] cache clear failed at ${file.path}: $error');
      }
    }
  }
}

class CampusCardCache {
  CampusCardCache({CampusCardCacheStore? store}) : _testStore = store;

  static final CampusCardCache instance = CampusCardCache();

  final CampusCardCacheStore? _testStore;
  final _snapshots = AccountSnapshotCache<CampusCardReading>();
  String? _lastSavedAccount;

  CampusCardCacheStore _store(String studentId) =>
      _testStore ?? CampusCardCacheStore(studentId: studentId);

  CampusCardReading? readingFor(String studentId) =>
      _snapshots.dataFor(studentId);

  Future<CampusCardReading?> loadFor(String studentId) =>
      _snapshots.load(studentId, () => _store(studentId).read());

  Future<void> save(String studentId, CampusCardReading reading) async {
    _lastSavedAccount = studentId;
    await _snapshots.save(
      studentId,
      reading,
      () => _store(studentId).write(reading),
    );
    campusCardBalanceChanged.value++;
  }

  Future<void> clear([String? studentId]) async {
    final account = studentId ?? _lastSavedAccount;
    if (account == null) {
      await _testStore?.clear();
      return;
    }
    await _snapshots.clear(account, () => _store(account).clear());
  }
}

Object? _decode(Object? payload) {
  if (payload == null) return null;
  if (payload is! String) return payload;
  final text = payload.trim();
  if (text.isEmpty) return null;
  try {
    return jsonDecode(text);
  } catch (_) {
    return text;
  }
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
