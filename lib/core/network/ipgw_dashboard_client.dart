import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../auth/saved_credentials.dart';
import '../models/ipgw_dashboard_models.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';

class IpgwDashboardException implements Exception {
  const IpgwDashboardException(
    this.message, {
    this.authRequired = false,
    this.kickRejected = false,
    this.unreachable = false,
  });

  final String message;
  final bool authRequired;
  final bool kickRejected;
  final bool unreachable;

  @override
  String toString() => message;
}

/// 纯 Dart `:8800`（Yii2 自助服务）fail-closed 解析器，契约参考 `UnbalancedCat/ipgw-meta`。
class IpgwDashboardParser {
  const IpgwDashboardParser._();

  static final RegExp _sessionIdRe = RegExp(r'^[0-9]{1,32}$');
  static final RegExp _usernameRe = RegExp(r'^[A-Za-z0-9._@-]{1,128}$');
  static final RegExp _moneyRe = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$');
  static final RegExp _trafficRe = RegExp(
    r'^([0-9]+(?:\.[0-9]+)?)\s*(|b|bytes?|k|kb|kib|m|mb|mib|g|gb|gib|t|tb|tib)$',
    caseSensitive: false,
  );
  static final RegExp _cnDurationRe = RegExp(
    r'^(?:([0-9]+)\s*天)?\s*(?:([0-9]+)\s*(?:小时|时))?\s*(?:([0-9]+)\s*(?:分钟|分))?\s*(?:([0-9]+)\s*秒)?$',
  );
  static final RegExp _enDurationRe = RegExp(
    r'^(?:([0-9]+)\s*d)?\s*(?:([0-9]+)\s*h)?\s*(?:([0-9]+)\s*m)?\s*(?:([0-9]+)\s*s)?$',
    caseSensitive: false,
  );
  static final RegExp _dateOnlyRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static bool looksLikeLoginPage(String html) {
    if (RegExp(r'<form[^>]+id\s*=\s*["\x27]loginForm["\x27]', caseSensitive: false)
        .hasMatch(html)) {
      return true;
    }
    final formActions = RegExp(
      r'<form[^>]+action\s*=\s*["\x27]([^"\x27]+)["\x27]',
      caseSensitive: false,
    ).allMatches(html);
    for (final m in formActions) {
      final action = (m.group(1) ?? '').toLowerCase();
      if (action.contains('/site/login') || action.contains('/tpass/login')) {
        return true;
      }
    }
    final title = _extractTitle(html);
    if (title.contains('统一身份认证') || title.contains('登录')) {
      final hasCsrf = _extractCsrfToken(html) != null;
      final hasPassword = RegExp(
        r'<input[^>]+type\s*=\s*["\x27]password["\x27]',
        caseSensitive: false,
      ).hasMatch(html);
      if (!hasCsrf || hasPassword) return true;
    }
    return false;
  }

  static IpgwHomeSnapshot parseHome(String html, {DateTime? fetchedAt}) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) {
      throw const IpgwDashboardException('自助服务返回为空');
    }
    if (looksLikeLoginPage(trimmed)) {
      throw const IpgwDashboardException('自助服务会话已过期', authRequired: true);
    }
    final csrf = _extractCsrfToken(trimmed);
    if (csrf == null) {
      throw const IpgwDashboardException('无法识别自助服务页面（缺少 CSRF 令牌）');
    }
    final basic = _extractBasicInfo(trimmed);
    final package = _extractPackageInfo(trimmed);
    final devices = _extractOnlineDevices(trimmed);
    return IpgwHomeSnapshot(
      csrfToken: csrf,
      basic: basic,
      package: package,
      devices: devices,
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }

  static void parseKickResponse(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const IpgwDashboardException('下线接口返回为空');
    }
    if (trimmed.contains('下线请求已发出')) {
      return;
    }
    if (looksLikeLoginPage(trimmed)) {
      throw const IpgwDashboardException('自助服务会话已过期', authRequired: true);
    }
    for (final marker in const ['下线失败', '已下线', '不在线', '不存在']) {
      if (trimmed.contains(marker)) {
        throw const IpgwDashboardException(
          '设备下线失败或已不在线，请刷新列表后重试',
          kickRejected: true,
        );
      }
    }
    throw const IpgwDashboardException('无法识别的下线响应');
  }

  static List<IpgwDailyTraffic> parseDailySeries(String html) {
    _assertLogPage(html, '按天流量统计');
    String? rawJson;
    final scripts = RegExp(
      r'<script(?![^>]*\bsrc\s*=)[^>]*>([\s\S]*?)</script>',
      caseSensitive: false,
    ).allMatches(html);
    final assignRe = RegExp(
      r'^[\t ]*var[\t ]+data[\t ]*=[\t ]*([^\r\n;]+);[\t ]*\r?$',
      multiLine: true,
    );
    for (final s in scripts) {
      final content = s.group(1) ?? '';
      for (final m in assignRe.allMatches(content)) {
        final expr = (m.group(1) ?? '').trim();
        if (rawJson != null || !expr.startsWith('{')) {
          throw const IpgwDashboardException('按天流量数据格式无法识别');
        }
        rawJson = expr;
      }
    }
    if (rawJson == null) {
      throw const IpgwDashboardException('未找到按天流量统计数据');
    }
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map || decoded.length != 2) {
      throw const IpgwDashboardException('按天流量统计字段异常');
    }
    final categories = decoded['category'];
    final series = decoded['series'];
    if (categories is! List ||
        series is! List ||
        categories.length != series.length) {
      throw const IpgwDashboardException('按天流量统计数组长度不匹配');
    }
    final seen = <String>{};
    final result = <IpgwDailyTraffic>[];
    for (var i = 0; i < categories.length; i++) {
      final day = categories[i];
      if (day is! String ||
          !_dateOnlyRe.hasMatch(day) ||
          day.startsWith('0000') ||
          !seen.add(day)) {
        throw const IpgwDashboardException('按天流量统计日期格式无效');
      }
      final bytes = _parseDailyKbToBytes(series[i]);
      result.add(IpgwDailyTraffic(date: day, trafficBytes: bytes));
    }
    return result;
  }

  static List<IpgwUsageRecord> parseUsageLog(String html) {
    _assertLogPage(html, '上网明细');
    final records = <IpgwUsageRecord>[];
    for (final row in _extractTableRows(html)) {
      if (row.isEmptyRow || row.hasHeader) continue;
      final startText = row.cells['1'];
      final endText = row.cells['2'];
      final ipText = row.cells['5'];
      final trafficText = row.cells['17'];
      final durationText = row.cells['19'];
      if (startText == null && endText == null && ipText == null) continue;
      if (startText == null ||
          endText == null ||
          ipText == null ||
          trafficText == null ||
          durationText == null) {
        throw const IpgwDashboardException('上网明细列结构已变更');
      }
      final ip = _validateIp(ipText);
      records.add(
        IpgwUsageRecord(
          startedAt: parseDashboardTime(startText),
          endedAt: parseDashboardTime(endText),
          ip: ip,
          trafficBytes: parseTrafficBytes(trafficText),
          durationSeconds: parseDurationSeconds(durationText),
        ),
      );
    }
    return records;
  }

  static List<IpgwBillRecord> parseBillLog(String html) {
    _assertLogPage(html, '结算清单');
    final records = <IpgwBillRecord>[];
    for (final row in _extractTableRows(html)) {
      if (row.isEmptyRow || row.hasHeader) continue;
      final idText = row.cells['0'];
      final fixedText = row.cells['2'];
      final realtimeText = row.cells['3'];
      final trafficText = row.cells['7'];
      final durationText = row.cells['10'];
      final dateText = row.cells['12'];
      if (idText == null && fixedText == null && realtimeText == null) continue;
      if (idText == null ||
          fixedText == null ||
          realtimeText == null ||
          trafficText == null ||
          durationText == null ||
          dateText == null) {
        throw const IpgwDashboardException('结算清单列结构已变更');
      }
      final id = idText.trim();
      final date = dateText.trim();
      if (id.isEmpty || date.isEmpty) {
        throw const IpgwDashboardException('结算清单缺少编号或日期');
      }
      final totalMinor =
          parseMoneyMinor(fixedText) + parseMoneyMinor(realtimeText);
      records.add(
        IpgwBillRecord(
          id: id,
          costYuan: totalMinor / 100.0,
          trafficBytes: parseTrafficBytes(trafficText),
          durationSeconds: parseDurationSeconds(durationText),
          date: date,
        ),
      );
    }
    return records;
  }

  static List<IpgwRechargeRecord> parseRechargeLog(String html) {
    _assertLogPage(html, '缴费清单');
    final records = <IpgwRechargeRecord>[];
    for (final row in _extractTableRows(html)) {
      if (row.isEmptyRow || row.hasHeader) continue;
      final idText = row.cells['0'];
      final amountText = row.cells['2'];
      final timeText = row.cells['6'];
      if (idText == null && amountText == null && timeText == null) continue;
      if (idText == null || amountText == null || timeText == null) {
        throw const IpgwDashboardException('缴费清单列结构已变更');
      }
      final id = idText.trim();
      if (id.isEmpty) {
        throw const IpgwDashboardException('缴费清单缺少编号');
      }
      records.add(
        IpgwRechargeRecord(
          id: id,
          amountYuan: parseMoneyMinor(amountText) / 100.0,
          paidAt: parseDashboardTime(timeText),
        ),
      );
    }
    return records;
  }

  /// 解析十进制或二进制流量字符串为字节数。
  static int parseTrafficBytes(String raw) {
    final normalized = raw.replaceAll(',', '').trim();
    final match = _trafficRe.firstMatch(normalized);
    if (match == null) {
      throw const IpgwDashboardException('无法识别流量格式');
    }
    final number = double.tryParse(match.group(1)!);
    if (number == null || !number.isFinite || number < 0) {
      throw const IpgwDashboardException('流量数值无效');
    }
    final unit = (match.group(2) ?? '').toLowerCase();
    final multiplier = switch (unit) {
      '' || 'b' || 'byte' || 'bytes' => 1.0,
      'k' || 'kb' => 1000.0,
      'kib' => 1024.0,
      'm' || 'mb' => 1000.0 * 1000.0,
      'mib' => 1024.0 * 1024.0,
      'g' || 'gb' => 1000.0 * 1000.0 * 1000.0,
      'gib' => 1024.0 * 1024.0 * 1024.0,
      't' || 'tb' => 1000.0 * 1000.0 * 1000.0 * 1000.0,
      'tib' => 1024.0 * 1024.0 * 1024.0 * 1024.0,
      _ => throw const IpgwDashboardException('未知流量单位'),
    };
    return (number * multiplier).round();
  }

  /// 解析中文 / 英文 / 冒号格式时长为秒数。
  static int parseDurationSeconds(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text == '0' || text == '--' || text == '-') return 0;

    final cn = _cnDurationRe.firstMatch(text);
    if (cn != null &&
        (cn.group(1) != null ||
            cn.group(2) != null ||
            cn.group(3) != null ||
            cn.group(4) != null)) {
      final days = int.tryParse(cn.group(1) ?? '0') ?? 0;
      final hours = int.tryParse(cn.group(2) ?? '0') ?? 0;
      final mins = int.tryParse(cn.group(3) ?? '0') ?? 0;
      final secs = int.tryParse(cn.group(4) ?? '0') ?? 0;
      return days * 86400 + hours * 3600 + mins * 60 + secs;
    }

    final en = _enDurationRe.firstMatch(text);
    if (en != null &&
        (en.group(1) != null ||
            en.group(2) != null ||
            en.group(3) != null ||
            en.group(4) != null)) {
      final days = int.tryParse(en.group(1) ?? '0') ?? 0;
      final hours = int.tryParse(en.group(2) ?? '0') ?? 0;
      final mins = int.tryParse(en.group(3) ?? '0') ?? 0;
      final secs = int.tryParse(en.group(4) ?? '0') ?? 0;
      return days * 86400 + hours * 3600 + mins * 60 + secs;
    }

    final colon = RegExp(r'^(\d+):(\d{1,2}):(\d{1,2})$').firstMatch(text);
    if (colon != null) {
      final hours = int.parse(colon.group(1)!);
      final mins = int.parse(colon.group(2)!);
      final secs = int.parse(colon.group(3)!);
      return hours * 3600 + mins * 60 + secs;
    }

    final plain = int.tryParse(text);
    if (plain != null && plain >= 0) return plain;
    throw const IpgwDashboardException('无法识别时长格式');
  }

  /// 解析金额字符串为整数「分」（避免浮点误差）。
  static int parseMoneyMinor(String raw) {
    final cleaned = raw
        .replaceAll('¥', '')
        .replaceAll('￥', '')
        .replaceAll('元', '')
        .replaceAll(',', '')
        .trim();
    if (!_moneyRe.hasMatch(cleaned)) {
      throw const IpgwDashboardException('无法识别金额格式');
    }
    final negative = cleaned.startsWith('-');
    final unsigned = negative ? cleaned.substring(1) : cleaned;
    final parts = unsigned.split('.');
    final whole = int.parse(parts[0]);
    final fracRaw = parts.length > 1 ? parts[1] : '';
    final padded = '${fracRaw}00'.substring(0, 2);
    var minor = whole * 100 + int.parse(padded);
    if (fracRaw.length > 2 && fracRaw.codeUnitAt(2) >= '5'.codeUnitAt(0)) {
      minor += 1;
    }
    return negative ? -minor : minor;
  }

  static DateTime parseDashboardTime(String raw) {
    final normalized = raw.trim().replaceAll('/', '-').replaceFirst(' ', 'T');
    final parsed = DateTime.tryParse(normalized);
    if (parsed == null) {
      throw const IpgwDashboardException('无法识别时间格式');
    }
    return parsed;
  }

  static void _assertLogPage(String html, String expectedTitle) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) {
      throw const IpgwDashboardException('自助服务返回为空');
    }
    if (looksLikeLoginPage(trimmed)) {
      throw const IpgwDashboardException('自助服务会话已过期', authRequired: true);
    }
    final title = _extractTitle(trimmed);
    if (title != expectedTitle) {
      throw const IpgwDashboardException('自助服务页面结构无法识别');
    }
  }

  static String _extractTitle(String html) {
    final match = RegExp(
      r'<title[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    return match == null ? '' : _stripTags(match.group(1)!).trim();
  }

  static String? _extractCsrfToken(String html) {
    final metaRe = RegExp(
      r'<meta\b[^>]*>',
      caseSensitive: false,
    );
    for (final m in metaRe.allMatches(html)) {
      final tag = m.group(0)!;
      final name = _attr(tag, 'name');
      if (name?.toLowerCase() != 'csrf-token') continue;
      final content = _attr(tag, 'content')?.trim();
      if (content != null &&
          content.isNotEmpty &&
          content.length <= 512 &&
          !RegExp(r'\s').hasMatch(content)) {
        return content;
      }
    }
    return null;
  }

  static IpgwBasicInfo _extractBasicInfo(String html) {
    String? username;
    String? name;
    final liRe = RegExp(r'<li\b[^>]*>([\s\S]*?)</li>', caseSensitive: false);
    for (final m in liRe.allMatches(html)) {
      final inner = m.group(1)!;
      final labelMatch = RegExp(
        r'<label\b[^>]*>([\s\S]*?)</label>',
        caseSensitive: false,
      ).firstMatch(inner);
      if (labelMatch == null) continue;
      final label = _stripTags(labelMatch.group(1)!)
          .trim()
          .replaceFirst(RegExp(r'[:：\s]+$'), '');
      final withoutLabels = inner.replaceAll(
        RegExp(r'<label\b[^>]*>[\s\S]*?</label>', caseSensitive: false),
        '',
      );
      final value = _stripTags(withoutLabels)
          .trim()
          .replaceFirst(RegExp(r'^[:：\s]+'), '');
      if (label == '用户名' && username == null) {
        username = value;
      } else if (label == '姓名' && name == null) {
        name = value;
      }
    }
    if (username == null ||
        name == null ||
        !_usernameRe.hasMatch(username)) {
      throw const IpgwDashboardException('无法解析账户基本信息');
    }
    return IpgwBasicInfo(username: username, name: name);
  }

  static IpgwPackageInfo _extractPackageInfo(String html) {
    for (final row in _extractTableRows(html)) {
      if (row.dataKey != null && row.cells.containsKey('9')) continue;
      if (row.cells.containsKey('3') &&
          row.cells.containsKey('4') &&
          row.cells.containsKey('6') &&
          row.cells.containsKey('7')) {
        final trafficBytes = parseTrafficBytes(row.cells['3']!);
        final durationSeconds = parseDurationSeconds(row.cells['4']!);
        final costMinor = parseMoneyMinor(row.cells['6']!);
        final balanceMinor = parseMoneyMinor(row.cells['7']!);
        return IpgwPackageInfo(
          usedTrafficBytes: trafficBytes,
          usedDurationSeconds: durationSeconds,
          packageCostYuan: costMinor / 100.0,
          balanceYuan: balanceMinor / 100.0,
          overdue: balanceMinor < 0,
        );
      }
    }
    throw const IpgwDashboardException('无法解析套餐与余额信息');
  }

  static List<IpgwOnlineDevice> _extractOnlineDevices(String html) {
    final devices = <IpgwOnlineDevice>[];
    final seen = <String>{};
    for (final row in _extractTableRows(html)) {
      final sid = row.dataKey?.trim();
      if (sid == null) continue;
      if (!row.cells.containsKey('9') ||
          row.cells.containsKey('4') ||
          row.cells.containsKey('6')) {
        continue;
      }
      if (!row.cells.containsKey('1') ||
          !row.cells.containsKey('3') ||
          !row.cells.containsKey('7')) {
        continue;
      }
      if (!_sessionIdRe.hasMatch(sid) || !seen.add(sid)) {
        throw const IpgwDashboardException('在线设备会话 ID 异常');
      }
      final ip = _validateIp(row.cells['1']!);
      final startedAt = parseDashboardTime(row.cells['3']!);
      final location = row.cells['7']!.trim();
      devices.add(
        IpgwOnlineDevice(
          id: sid,
          ip: ip,
          startedAt: startedAt,
          location: location,
        ),
      );
    }
    return devices;
  }

  static int _parseDailyKbToBytes(Object? raw) {
    final text = switch (raw) {
      final num n when n.isFinite && n >= 0 => n.toString(),
      final String s => s.trim(),
      _ => throw const IpgwDashboardException('按天流量值无效'),
    };
    if (text.isEmpty ||
        text.contains('e') ||
        text.contains('E') ||
        text.startsWith('-')) {
      throw const IpgwDashboardException('按天流量值格式异常');
    }
    final dot = text.indexOf('.');
    final whole = dot < 0 ? text : text.substring(0, dot);
    var frac = dot < 0 ? '' : text.substring(dot + 1);
    while (frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    if (frac.length > 3 || !RegExp(r'^[0-9]+$').hasMatch(whole)) {
      throw const IpgwDashboardException('按天流量精度异常');
    }
    if (frac.isNotEmpty && !RegExp(r'^[0-9]+$').hasMatch(frac)) {
      throw const IpgwDashboardException('按天流量小数部分异常');
    }
    final scaled = whole + frac + ('0' * (3 - frac.length));
    return int.parse(scaled);
  }

  static String _validateIp(String raw) {
    final trimmed = raw.trim();
    final parsed = InternetAddress.tryParse(trimmed);
    if (parsed == null ||
        parsed.address == '0.0.0.0' ||
        parsed.address == '::') {
      throw const IpgwDashboardException('IP 地址格式无效');
    }
    return parsed.address;
  }

  static List<_ParsedRow> _extractTableRows(String html) {
    final rows = <_ParsedRow>[];
    final trRe = RegExp(r'<tr\b([^>]*)>([\s\S]*?)</tr>', caseSensitive: false);
    final tdRe = RegExp(r'<td\b([^>]*)>([\s\S]*?)</td>', caseSensitive: false);
    for (final tr in trRe.allMatches(html)) {
      final attrs = tr.group(1) ?? '';
      final body = tr.group(2) ?? '';
      final cls = (_attr(attrs, 'class') ?? '').toLowerCase();
      final isEmptyRow = RegExp(r'\bempty\b').hasMatch(cls);
      final hasHeader = RegExp(r'<th\b', caseSensitive: false).hasMatch(body);
      final dataKey = _attr(attrs, 'data-key');
      final cells = <String, String>{};
      for (final td in tdRe.allMatches(body)) {
        final tdAttrs = td.group(1) ?? '';
        final seq = _attr(tdAttrs, 'data-col-seq')?.trim();
        if (seq == null || seq.isEmpty) continue;
        cells[seq] = _stripTags(td.group(2) ?? '').trim();
      }
      rows.add(
        _ParsedRow(
          dataKey: dataKey,
          isEmptyRow: isEmptyRow,
          hasHeader: hasHeader,
          cells: cells,
        ),
      );
    }
    return rows;
  }

  static String? _attr(String tag, String name) {
    final re = RegExp(
      '\\b${RegExp.escape(name)}\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
      caseSensitive: false,
    );
    final match = re.firstMatch(tag);
    if (match == null) return null;
    final raw = match.group(1) ?? match.group(2) ?? match.group(3);
    return raw == null ? null : _decodeEntities(raw);
  }

  static String _stripTags(String html) {
    final withoutComments = html.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final withoutTags = withoutComments.replaceAll(RegExp(r'<[^>]+>'), '');
    return _decodeEntities(withoutTags).replaceAll(RegExp(r'\s+'), ' ');
  }

  static String _decodeEntities(String text) => text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'");
}

class _ParsedRow {
  const _ParsedRow({
    required this.dataKey,
    required this.isEmptyRow,
    required this.hasHeader,
    required this.cells,
  });

  final String? dataKey;
  final bool isEmptyRow;
  final bool hasHeader;
  final Map<String, String> cells;
}

class _CachedDashboardSession {
  const _CachedDashboardSession({
    required this.cookies,
    required this.savedAt,
  });

  final Map<String, String> cookies;
  final DateTime savedAt;
}

/// 单次 `:8800` 自助服务 HTTP 响应（供 Dio 与 Android Wi-Fi 原生直连传输复用）。
class IpgwDashboardHttpResponse {
  const IpgwDashboardHttpResponse({
    required this.statusCode,
    required this.body,
    this.location,
    this.setCookies = const <String>[],
  });

  final int statusCode;
  final String body;
  final String? location;
  final List<String> setCookies;
}

typedef IpgwDashboardTransport = Future<IpgwDashboardHttpResponse> Function({
  required String method,
  required Uri uri,
  String? cookieHeader,
  String? referer,
  String? body,
});

/// 东北大学校园网自助服务（`https://ipgw.neu.edu.cn:8800`）客户端。
///
/// - 直连 `ipgw.neu.edu.cn:8800`（桌面端强制 IPv4 + `DIRECT` 并支持绑定源 IP；
///   Android 可传入绑定 `TRANSPORT_WIFI` 的原生 [dashboardTransport]）；
/// - 优先复用现有 CAS 会话 Cookie 换取 `:8800` 票据，失败时可选回退保存的账号密码；
/// - 内存缓存 10 分钟会话，失效时自动重登并重试一次；
/// - CSRF 令牌仅驻留内存并在每次下线请求后清空，防止多设备踢下线复用旧令牌。
class IpgwDashboardClient {
  IpgwDashboardClient(
    this.session, {
    this.readCredentials,
    this.sourceIp,
    this.dashboardTransport,
    Dio? dashboardDio,
    Dio? casDio,
    this._ticketRequester,
    DateTime Function()? now,
  }) : _usesOwnDashboardDio = dashboardTransport == null && dashboardDio == null,
       _usesOwnCasDio = casDio == null,
       _dashboardDio = dashboardTransport != null
           ? null
           : (dashboardDio ?? _buildDashboardDio(sourceIp)),
       _casDio = casDio ?? _buildCasDio(),
       _now = now ?? DateTime.now;

  static const String host = 'ipgw.neu.edu.cn';
  static const int port = 8800;
  static const Duration _timeout = Duration(seconds: 10);
  static const Duration _sessionTtl = Duration(minutes: 10);

  // CAS registers the HTTP service URI for :8800 even though the ticket is
  // redeemed over HTTPS.
  static final Uri ssoService = Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/sso/neusoft/index',
  );

  static final Map<String, _CachedDashboardSession> _sessionCache =
      <String, _CachedDashboardSession>{};

  static void clearSessionCache([String? studentId]) {
    if (studentId == null) {
      _sessionCache.clear();
    } else {
      _sessionCache.remove(studentId.trim());
    }
  }

  final AuthSession session;
  final Future<SavedCredentials?> Function()? readCredentials;
  final String? sourceIp;
  final IpgwDashboardTransport? dashboardTransport;
  final bool _usesOwnDashboardDio;
  final bool _usesOwnCasDio;
  final Dio? _dashboardDio;
  final Dio _casDio;
  final Future<String> Function({
    required String username,
    required String password,
  })?
  _ticketRequester;
  final DateTime Function() _now;

  Map<String, String> _cookies = <String, String>{};
  String? _cachedCsrf;

  static Dio _buildDashboardDio(String? sourceIp) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: _timeout,
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final source = (sourceIp == null || sourceIp.trim().isEmpty)
        ? null
        : InternetAddress(sourceIp.trim());
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = (_) => 'DIRECT';
        client.connectionFactory = (uri, _, _) async {
          final addresses = await InternetAddress.lookup(
            uri.host,
            type: InternetAddressType.IPv4,
          );
          final socketTask = await Socket.startConnect(
            addresses.first,
            uri.port,
            sourceAddress: source,
          );
          Socket? rawSocket;
          final secure = socketTask.socket.then((socket) {
            rawSocket = socket;
            return SecureSocket.secure(socket, host: uri.host);
          });
          return ConnectionTask.fromSocket(secure, () {
            socketTask.cancel();
            rawSocket?.destroy();
          });
        };
        return client;
      },
    );
    return dio;
  }

  static Dio _buildCasDio() {
    return Dio(
      BaseOptions(
        connectTimeout: _timeout,
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
  }

  void close() {
    if (_usesOwnDashboardDio) _dashboardDio?.close(force: true);
    if (_usesOwnCasDio) _casDio.close(force: true);
  }

  Future<IpgwHomeSnapshot> fetchHome({bool forceRefresh = false}) =>
      _withAuthRetry(forceFresh: forceRefresh, (retry) async {
        final html = await _getDashboard('/home');
        final snapshot = IpgwDashboardParser.parseHome(
          html,
          fetchedAt: _now(),
        );
        _cachedCsrf = snapshot.csrfToken;
        return snapshot;
      });

  Future<void> kickDevice(String sessionId) async {
    if (!RegExp(r'^[0-9]{1,32}$').hasMatch(sessionId.trim())) {
      throw const IpgwDashboardException('设备会话 ID 无效');
    }
    await _withAuthRetry(forceFresh: false, (_) async {
      var csrf = _cachedCsrf;
      if (csrf == null || csrf.isEmpty) {
        final html = await _getDashboard('/home');
        csrf = IpgwDashboardParser.parseHome(html, fetchedAt: _now()).csrfToken;
      }
      // Always consume CSRF so subsequent kicks fetch a fresh token.
      _cachedCsrf = null;
      if (csrf == null || csrf.isEmpty) {
        throw const IpgwDashboardException('无法获取 CSRF 令牌');
      }
      final body = await _postDashboard(
        '/home/delete',
        query: <String, String>{'id': sessionId.trim()},
        data: '_csrf-8800=${Uri.encodeQueryComponent(csrf)}',
        referer: 'https://$host:$port/home/index',
      );
      IpgwDashboardParser.parseKickResponse(body);
    });
  }

  /// 依次下线除 [keepIp] 外的所有在线设备；每次下线前重新拉取 CSRF 令牌。
  Future<int> kickOtherDevices({String? keepIp}) async {
    final home = await fetchHome(forceRefresh: true);
    final keep = keepIp?.trim();
    final targets = home.devices
        .where((d) => keep == null || keep.isEmpty || d.ip != keep)
        .toList(growable: false);
    var kicked = 0;
    for (final device in targets) {
      await kickDevice(device.id);
      kicked++;
    }
    return kicked;
  }

  Future<List<IpgwDailyTraffic>> fetchDailyTraffic() =>
      _withAuthRetry(forceFresh: false, (_) async {
        final html = await _getDashboard('/statistic/index');
        return IpgwDashboardParser.parseDailySeries(html);
      });

  Future<List<IpgwUsageRecord>> fetchUsageLog({int page = 1}) =>
      _withAuthRetry(forceFresh: false, (_) async {
        final html = await _getDashboard(
          '/log/detail',
          query: <String, String>{'page': '$page', 'per-page': '10'},
        );
        return IpgwDashboardParser.parseUsageLog(html);
      });

  Future<List<IpgwBillRecord>> fetchBillLog({int page = 1}) =>
      _withAuthRetry(forceFresh: false, (_) async {
        final html = await _getDashboard(
          '/log/check-out',
          query: <String, String>{'page': '$page', 'per-page': '10'},
        );
        return IpgwDashboardParser.parseBillLog(html);
      });

  Future<List<IpgwRechargeRecord>> fetchRechargeLog({int page = 1}) =>
      _withAuthRetry(forceFresh: false, (_) async {
        final html = await _getDashboard(
          '/log/pay',
          query: <String, String>{'page': '$page', 'per-page': '10'},
        );
        return IpgwDashboardParser.parseRechargeLog(html);
      });

  Future<T> _withAuthRetry<T>(
    Future<T> Function(bool isRetry) action, {
    required bool forceFresh,
  }) async {
    await _ensureSession(forceFresh: forceFresh);
    try {
      return await action(false);
    } on IpgwDashboardException catch (error) {
      if (!error.authRequired) rethrow;
      _invalidateCachedSession();
      await _ensureSession(forceFresh: true);
      return action(true);
    }
  }

  void _invalidateCachedSession() {
    _cookies = <String, String>{};
    _cachedCsrf = null;
    _sessionCache.remove(session.studentId.trim());
  }

  Future<void> _ensureSession({required bool forceFresh}) async {
    final key = session.studentId.trim();
    if (!forceFresh) {
      if (_cookies.isNotEmpty) return;
      final cached = _sessionCache[key];
      if (cached != null && _now().difference(cached.savedAt) < _sessionTtl) {
        _cookies = Map<String, String>.from(cached.cookies);
        return;
      }
    }

    _cookies = <String, String>{};
    _cachedCsrf = null;

    // 1. Touch :8800/sso/neusoft/index to acquire initial PHPSESSID_8800.
    try {
      await _sendDashboardRequest(
        method: 'GET',
        uri: Uri(
          scheme: 'https',
          host: host,
          port: port,
          path: '/sso/neusoft/index',
        ),
        includeCookies: false,
      );
    } on IpgwDashboardException {
      rethrow;
    } catch (_) {
      throw const IpgwDashboardException(
        '无法连接校园网自助服务（:8800），请确认已连接东北大学校园网',
        unreachable: true,
      );
    }

    // 2. Exchange CAS ticket (prefer saved CASTGC cookies, fallback to saved credentials).
    String? ticket = await _tryTicketFromSessionCookies();
    if (ticket == null || ticket.isEmpty) {
      ticket = await _tryTicketFromCredentials();
    }
    if (ticket == null || ticket.isEmpty) {
      throw const IpgwDashboardException(
        '统一身份认证已过期，请重新登录或勾选「保存账号密码」',
        authRequired: true,
      );
    }

    // 3. Redeem ticket over HTTPS :8800 and follow same-origin redirects.
    var nextUri = Uri(
      scheme: 'https',
      host: host,
      port: port,
      path: '/sso/neusoft/index',
      queryParameters: <String, String>{'ticket': ticket},
    );
    for (var hop = 0; hop < 8; hop++) {
      IpgwDashboardHttpResponse resp;
      try {
        resp = await _sendDashboardRequest(method: 'GET', uri: nextUri);
      } on IpgwDashboardException {
        throw const IpgwDashboardException(
          '无法完成自助服务认证，请确认当前处于校园网内',
          unreachable: true,
        );
      }
      final location = resp.location;
      if (location == null || location.isEmpty) break;
      final resolved = nextUri.resolve(location);
      if (resolved.host != host || resolved.port != port) {
        if (resolved.host == 'pass.neu.edu.cn') {
          throw const IpgwDashboardException('自助服务认证被拒绝', authRequired: true);
        }
        break;
      }
      nextUri = resolved.replace(scheme: 'https');
    }

    if (key.isNotEmpty && _cookies.isNotEmpty) {
      _sessionCache[key] = _CachedDashboardSession(
        cookies: Map<String, String>.from(_cookies),
        savedAt: _now(),
      );
    }
  }

  Future<String?> _tryTicketFromSessionCookies() async {
    final jar = NeuServiceSession.parseCookieJar(session.cookies);
    final header = NeuServiceSession.cookieHeaderFor(jar, 'pass.neu.edu.cn');
    if (header == null || header.isEmpty) return null;

    var uri = Uri.https('pass.neu.edu.cn', '/tpass/login', <String, String>{
      'service': ssoService.toString(),
    });
    for (var hop = 0; hop < 4; hop++) {
      Response<String> resp;
      try {
        resp = await _casDio.getUri<String>(
          uri,
          options: Options(
            followRedirects: false,
            validateStatus: (s) => s != null && s < 400,
            headers: <String, String>{'Cookie': header},
          ),
        );
      } on DioException {
        return null;
      }
      final location = resp.headers.value('location');
      if (location == null || location.isEmpty) return null;
      final target = uri.resolve(location);
      if (target.host == host && target.port == port) {
        return target.queryParameters['ticket'];
      }
      if (target.host == 'pass.neu.edu.cn') {
        uri = target;
        continue;
      }
      return null;
    }
    return null;
  }

  Future<String?> _tryTicketFromCredentials() async {
    final reader = readCredentials;
    if (reader == null) return null;
    final saved = await reader();
    final username = saved?.username.trim();
    final password = saved?.password;
    if (username == null ||
        username.isEmpty ||
        password == null ||
        password.isEmpty) {
      return null;
    }
    if (session.studentId.trim().isNotEmpty &&
        username.split('@').first != session.studentId.trim()) {
      return null;
    }
    final requester = _ticketRequester;
    if (requester != null) {
      return requester(username: username, password: password);
    }
    final cas = NeuCasClient(dio: _usesOwnCasDio ? null : _casDio);
    try {
      return await cas
          .requestServiceTicket(
            username: username,
            password: password,
            service: ssoService,
          )
          .timeout(const Duration(seconds: 20));
    } catch (error) {
      debugPrint('[ipgw_dashboard] CAS credential ticket failed: $error');
      return null;
    } finally {
      if (_usesOwnCasDio) cas.close();
    }
  }

  Future<String> _getDashboard(
    String path, {
    Map<String, String> query = const <String, String>{},
  }) async {
    final uri = Uri(
      scheme: 'https',
      host: host,
      port: port,
      path: path,
      queryParameters: query.isEmpty ? null : query,
    );
    final resp = await _sendDashboardRequest(method: 'GET', uri: uri);
    final location = resp.location;
    if (location != null && location.isNotEmpty) {
      final resolved = uri.resolve(location);
      if (resolved.host == 'pass.neu.edu.cn' ||
          resolved.path.contains('/site/login') ||
          resolved.path.contains('/sso/')) {
        throw const IpgwDashboardException('自助服务会话已过期', authRequired: true);
      }
    }
    return resp.body;
  }

  Future<String> _postDashboard(
    String path, {
    Map<String, String> query = const <String, String>{},
    required String data,
    required String referer,
  }) async {
    final uri = Uri(
      scheme: 'https',
      host: host,
      port: port,
      path: path,
      queryParameters: query.isEmpty ? null : query,
    );
    final resp = await _sendDashboardRequest(
      method: 'POST',
      uri: uri,
      data: data,
      referer: referer,
    );
    final location = resp.location;
    if (location != null && location.isNotEmpty) {
      final resolved = uri.resolve(location);
      if (resolved.host == 'pass.neu.edu.cn' ||
          resolved.path.contains('/site/login')) {
        throw const IpgwDashboardException('自助服务会话已过期', authRequired: true);
      }
      if (resolved.host == host && resolved.port == port) {
        return _getDashboard(resolved.path, query: resolved.queryParameters);
      }
    }
    return resp.body;
  }

  Future<IpgwDashboardHttpResponse> _sendDashboardRequest({
    required String method,
    required Uri uri,
    String? data,
    String? referer,
    bool includeCookies = true,
  }) async {
    final cookieHeader = includeCookies ? _cookieHeaderValue() : null;
    final transport = dashboardTransport;
    if (transport != null) {
      final resp = await transport(
        method: method,
        uri: uri,
        cookieHeader: cookieHeader,
        referer: referer,
        body: data,
      );
      _captureSetCookies(resp.setCookies);
      if (resp.statusCode == 429) {
        throw const IpgwDashboardException('自助服务请求过于频繁，请稍后重试');
      }
      if (resp.statusCode >= 400 || resp.statusCode == 0) {
        throw IpgwDashboardException(
          method == 'POST'
              ? '设备下线请求失败，请检查网络连接'
              : '无法访问校园网自助服务（:8800），请确认已连接校园网',
          unreachable: true,
        );
      }
      return resp;
    }

    final dio = _dashboardDio!;
    Response<String> resp;
    try {
      final headers = <String, String>{
        'Cookie': ?cookieHeader,
        if (method == 'POST')
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'Referer': ?referer,
      };
      resp = method == 'POST'
          ? await dio.postUri<String>(
              uri,
              data: data,
              options: Options(
                followRedirects: false,
                validateStatus: (s) => s != null && s < 400,
                headers: headers,
              ),
            )
          : await dio.getUri<String>(
              uri,
              options: Options(
                followRedirects: false,
                validateStatus: (s) => s != null && s < 400,
                headers: headers.isEmpty ? null : headers,
              ),
            );
    } on DioException catch (error) {
      if (error.response?.statusCode == 429) {
        throw const IpgwDashboardException('自助服务请求过于频繁，请稍后重试');
      }
      throw IpgwDashboardException(
        method == 'POST'
            ? '设备下线请求失败，请检查网络连接'
            : '无法访问校园网自助服务（:8800），请确认已连接校园网',
        unreachable: true,
      );
    }
    final setCookies = resp.headers['set-cookie'] ?? const <String>[];
    _captureSetCookies(setCookies);
    return IpgwDashboardHttpResponse(
      statusCode: resp.statusCode ?? 200,
      body: resp.data ?? '',
      location: resp.headers.value('location'),
      setCookies: setCookies,
    );
  }

  String? _cookieHeaderValue() {
    if (_cookies.isEmpty) return null;
    return _cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }

  void _captureSetCookies(List<String> rawList) {
    if (rawList.isEmpty) return;
    for (final raw in rawList) {
      final parts = raw.split(RegExp(r',(?=[^;]+=)'));
      for (final part in parts) {
        final pair = part.split(';').first.trim();
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final name = pair.substring(0, eq).trim();
        final value = pair.substring(eq + 1).trim();
        if (name.isEmpty || value.isEmpty) continue;
        _cookies[name] = value;
      }
    }
  }
}
