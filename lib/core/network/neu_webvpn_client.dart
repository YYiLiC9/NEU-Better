import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import '../auth/auth_session.dart';
import '../auth/credential_store.dart';
import '../storage/account_scope.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';

/// 东北大学 WebVPN（Wengine）域名与密钥常量。
///
/// 密钥 `b0A58a69394ce73@` 来自学校 WebVPN 前端脚本，仅用于把内网域名编码为
/// 网关路径（非用户密码或认证密钥）。
const String webVpnHost = 'webvpn.neu.edu.cn';
const String webVpnOrigin = 'https://webvpn.neu.edu.cn';
const String webVpnCasService = 'https://webvpn.neu.edu.cn/login?cas_login=true';
const String _wrdKey = 'b0A58a69394ce73@';

const Set<String> _intranetHosts = <String>{
  'ecard.neu.edu.cn',
  'jwxt.neu.edu.cn',
  '219.216.96.4',
};

/// 判断主机名是否属于必须经 WebVPN 访问的校内网主机。
bool isIntranetHost(String host) {
  var normalized = host.trim().toLowerCase();
  if (normalized.isEmpty) return false;
  final colon = normalized.indexOf(':');
  if (colon > 0) normalized = normalized.substring(0, colon);
  return _intranetHosts.contains(normalized);
}

/// 判断原始 URL 是否指向校内网主机。
bool isIntranetUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.host.isEmpty) return false;
  return isIntranetHost(uri.host);
}

/// 将校内网 URL 编码为 Wengine WebVPN 访问地址。
///
/// 已经处于 `webvpn.neu.edu.cn` 下的地址原样返回（幂等）。
String encryptUrlToWebVpn(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return trimmed;
  final lower = trimmed.toLowerCase();
  if (lower.contains(webVpnHost)) {
    return trimmed;
  }

  String protocol;
  String rest;
  if (lower.startsWith('https://')) {
    protocol = 'https';
    rest = trimmed.substring(8);
  } else if (lower.startsWith('http://')) {
    protocol = 'http';
    rest = trimmed.substring(7);
  } else if (trimmed.startsWith('//')) {
    protocol = 'http';
    rest = trimmed.substring(2);
  } else {
    protocol = 'http';
    rest = trimmed;
  }

  String hostPortPath;
  String? query;
  final qIdx = rest.indexOf('?');
  if (qIdx >= 0) {
    hostPortPath = rest.substring(0, qIdx);
    query = rest.substring(qIdx + 1);
  } else {
    hostPortPath = rest;
  }

  String hostPort;
  String path;
  final slashIdx = hostPortPath.indexOf('/');
  if (slashIdx >= 0) {
    hostPort = hostPortPath.substring(0, slashIdx);
    path = hostPortPath.substring(slashIdx);
  } else {
    hostPort = hostPortPath;
    path = '';
  }

  String host;
  String? port;
  final colonIdx = hostPort.lastIndexOf(':');
  if (colonIdx > 0) {
    final maybePort = hostPort.substring(colonIdx + 1);
    if (maybePort.isNotEmpty && RegExp(r'^\d+$').hasMatch(maybePort)) {
      host = hostPort.substring(0, colonIdx);
      port = maybePort;
    } else {
      host = hostPort;
    }
  } else {
    host = hostPort;
  }

  final encHost = encryptWebVpnHost(host);
  final proto = port == null ? protocol : '$protocol-$port';
  final buffer = StringBuffer('$webVpnOrigin/$proto/$encHost$path');
  if (query != null) {
    buffer
      ..write('?')
      ..write(query);
  }
  return buffer.toString();
}

/// 按 Wengine AES-128-CFB-128 规则加密主机名（IV = KEY）。
String encryptWebVpnHost(String host) {
  final keyBytes = Uint8List.fromList(utf8.encode(_wrdKey));
  final data = Uint8List.fromList(utf8.encode(host));
  final cipher = AESEngine()..init(true, KeyParameter(keyBytes));
  final prev = Uint8List.fromList(keyBytes);
  final keystream = Uint8List(16);
  final out = BytesBuilder(copy: false);

  for (var offset = 0; offset < data.length; offset += 16) {
    final end = (offset + 16 < data.length) ? offset + 16 : data.length;
    final len = end - offset;
    cipher.processBlock(prev, 0, keystream, 0);
    final chunk = Uint8List(len);
    for (var i = 0; i < len; i++) {
      chunk[i] = data[offset + i] ^ keystream[i];
    }
    if (len == 16) {
      prev.setAll(0, chunk);
    }
    out.add(chunk);
  }

  return '${_bytesToHex(keyBytes)}${_bytesToHex(out.takeBytes())}';
}

/// 按是否走 WebVPN 解析内网 URL。
Uri resolveIntranetUri(String rawUrl, {required bool viaWebVpn}) {
  return Uri.parse(viaWebVpn ? encryptUrlToWebVpn(rawUrl) : rawUrl.trim());
}

String _bytesToHex(Uint8List bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

class _CachedWebVpnSession {
  const _CachedWebVpnSession({
    required this.jar,
    required this.sessionCreatedAt,
    required this.cachedAt,
  });

  final Map<String, Map<String, String>> jar;
  final DateTime sessionCreatedAt;
  final DateTime cachedAt;
}

/// 东北大学 WebVPN 统一认证会话管理器（供校园卡流水、空教室等校内接口复用）。
class NeuWebVpnSession {
  NeuWebVpnSession({
    Dio? dio,
    CredentialStore? credentials,
    DateTime Function()? now,
    bool useCache = true,
  }) : _dio = dio, // ignore: prefer_initializing_formals
       _credentials = credentials ?? const SecureCredentialStore(),
       _now = now ?? DateTime.now,
       _useCache = useCache; // ignore: prefer_initializing_formals

  static const Duration cacheTtl = Duration(minutes: 15);
  static final Map<String, _CachedWebVpnSession> _cache =
      <String, _CachedWebVpnSession>{};

  final Dio? _dio;
  final CredentialStore _credentials;
  final DateTime Function() _now;
  final bool _useCache;

  /// 使指定账号（或全部账号）的内存 WebVPN 会话缓存失效。
  static void invalidate([String? studentId]) {
    if (studentId == null) {
      _cache.clear();
    } else {
      _cache.remove(AccountScope.normalize(studentId));
    }
  }

  /// 清空全部内存 WebVPN 会话缓存。
  static void clearAll() => _cache.clear();

  /// 使用已登录会话建立 WebVPN Cookie jar（过期时自动尝试已保存凭据兜底）。
  Future<Map<String, Map<String, String>>> establish({
    required AuthSession session,
    bool forceRefresh = false,
  }) async {
    final key = AccountScope.normalize(session.studentId);
    if (_useCache && !forceRefresh) {
      final cached = _cache[key];
      if (cached != null && cached.sessionCreatedAt == session.createdAt) {
        final age = _now().difference(cached.cachedAt);
        if (!age.isNegative && age < cacheTtl) {
          debugPrint('[webvpn] session cache hit ($key)');
          return _copyJar(cached.jar);
        }
        _cache.remove(key);
      }
    }

    try {
      final result = await NeuServiceSession(dio: _dio).establish(
        sessionCookies: session.cookies,
        service: webVpnCasService,
        targetHost: webVpnHost,
      );
      final jar = NeuServiceSession.parseCookieJar(result.cookies);
      if (_hasWebVpnCookie(jar)) {
        _storeCache(key, jar, session.createdAt);
        return _copyJar(jar);
      }
    } on SessionExpiredException catch (error) {
      debugPrint('[webvpn] sso establish failed: $error');
    }

    final saved = await _credentials.read();
    final password = saved?.password;
    final studentId = session.studentId.trim();
    if (saved == null ||
        password == null ||
        password.isEmpty ||
        (studentId.isNotEmpty && saved.username.trim() != studentId)) {
      throw const SessionExpiredException('WebVPN 登录状态已过期，请重新登录');
    }

    final cas = await NeuCasClient().login(
      username: saved.username,
      password: password,
      service: webVpnCasService,
    );
    final jar = NeuServiceSession.parseCookieJar(cas.cookies);
    if (!_hasWebVpnCookie(jar)) {
      throw const SessionExpiredException('WebVPN 登录未返回有效会话');
    }
    _storeCache(key, jar, session.createdAt);
    return _copyJar(jar);
  }

  void _storeCache(
    String key,
    Map<String, Map<String, String>> jar,
    DateTime sessionCreatedAt,
  ) {
    if (!_useCache) return;
    _cache[key] = _CachedWebVpnSession(
      jar: _copyJar(jar),
      sessionCreatedAt: sessionCreatedAt,
      cachedAt: _now(),
    );
  }

  static Map<String, Map<String, String>> _copyJar(
    Map<String, Map<String, String>> jar,
  ) => <String, Map<String, String>>{
    for (final entry in jar.entries)
      entry.key: Map<String, String>.from(entry.value),
  };

  static bool _hasWebVpnCookie(Map<String, Map<String, String>> jar) {
    final header = NeuServiceSession.cookieHeaderFor(jar, webVpnHost);
    return header != null && header.trim().isNotEmpty;
  }
}
