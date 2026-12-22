import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 通知条目来源类型：门户消息中心 / 一号通我的待办。
enum NotificationCategory { message, todo }

/// 一条校园通知（来自 personal.neu.edu.cn 消息中心或一号通我的待办）。
@immutable
class AppNotification {
  const AppNotification({
    required this.logId,
    required this.read,
    this.time,
    required this.title,
    required this.content,
    required this.sourceName,
    this.url = '',
    this.typeName = '',
    this.category = NotificationCategory.message,
    this.progress,
  });

  final int logId;
  final bool read;
  final DateTime? time;
  final String title;
  final String content;
  final String sourceName;
  final String url;
  final String typeName;
  final NotificationCategory category;
  final int? progress;

  bool get isTodo => category == NotificationCategory.todo;

  String get preview => content.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 一号通待办 / 在办事项分页结果。
@immutable
class PortalTodoPage {
  const PortalTodoPage({required this.items, required this.total});

  final List<AppNotification> items;
  final int total;

  static const empty = PortalTodoPage(items: <AppNotification>[], total: 0);
}

/// 未读 / 总数统计。
@immutable
class NotificationCounts {
  const NotificationCounts({required this.noRead, required this.total});

  final int noRead;
  final int total;

  static const empty = NotificationCounts(noRead: 0, total: 0);
}

/// 解析 `/portal/ucs/frontend/msg/countData`。
NotificationCounts parseCounts(Object? payload) {
  final root = _asMap(payload);
  final data = _asMap(root['d']);
  final noRead = _asInt(data['noReadCount']);
  final total = _asInt(data['count']) ?? _asInt(data['total']);
  return NotificationCounts(
    noRead: noRead ?? 0,
    total: total ?? noRead ?? 0,
  );
}

/// 解析 `/portal/ucs/frontend/msg/index` 的返回。
List<AppNotification> parseIndex(Object? payload) {
  final root = _asMap(payload);
  final data = _asMap(root['d']);
  final rawList = data['list'];
  if (rawList is! List) return const <AppNotification>[];
  final result = <AppNotification>[];
  for (final item in rawList) {
    final map = _asMap(item);
    final logId = _asInt(map['log_id']);
    if (logId == null) continue;
    final sourceName = (map['source_name'] ?? map['ucs_type_name'] ?? '')
        .toString()
        .trim();
    result.add(
      AppNotification(
        logId: logId,
        read: map['has_read'] == true || _asInt(map['has_read']) == 1,
        time: _parseDate(map['time']),
        title: (map['title'] ?? '').toString().trim(),
        content: (map['content'] ?? '').toString(),
        sourceName: sourceName,
        url: (map['url'] ?? '').toString().trim(),
        typeName: (map['ucs_type_name'] ?? '').toString().trim(),
      ),
    );
  }
  return result;
}

/// 解析一号通 `/portal/personal/frontend/task` 或 `/task/apply` 返回的待办列表。
PortalTodoPage parseTodos(Object? payload, {bool isApply = false}) {
  final root = _asMap(payload);
  final rawD = root['d'];
  final data = _asMap(rawD);
  final rawList = rawD is List
      ? rawD
      : (data['list'] ?? data['data'] ?? data['rows']);
  if (rawList is! List) return PortalTodoPage.empty;

  const finishedKeywords = <String>['已办结', '已完成', '已结束', '已撤回', '已驳回', '已取消'];
  final items = <AppNotification>[];

  for (final raw in rawList) {
    final map = _asMap(raw);
    if (map.isEmpty) continue;

    final title = _firstNonEmpty(map, const [
      'third_app_name',
      'title',
      'task_name',
      'app_name',
      'flow_name',
      'name',
    ], fallback: '待办事项');

    final instance = _firstNonEmpty(map, const [
      'third_inst_name',
      'inst_name',
      'instance_name',
      'subject',
      'content',
      'desc',
      'remark',
    ]);

    final node = _parseNodeName(map, isApply: isApply);
    final percent = _asInt(map['percent']);

    if (isApply) {
      if (percent != null && percent >= 100) continue;
      if (finishedKeywords.any((kw) => node.contains(kw))) continue;
    }

    final time = _parseDate(
      map['inst_created'] ??
          map['created_at'] ??
          map['create_time'] ??
          map['start_time'] ??
          map['receive_time'] ??
          map['time'] ??
          map['update_time'],
    );

    final url = _resolveTodoUrl(map);
    final rawId = _firstNonEmpty(map, const [
      'task_id',
      'inst_id',
      'third_inst_id',
      'id',
      'log_id',
    ]);
    final idSeed = rawId.isNotEmpty
        ? '$rawId|${isApply ? 'apply' : 'todo'}'
        : '$title|$instance|${time?.millisecondsSinceEpoch ?? ''}|$node';
    // 待办使用稳定负值 logId，避免与门户消息中心正整数 log_id 冲突或误调 markRead。
    final logId = -(_fnv1a32(idSeed) & 0x3FFFFFFF) - 1;

    final lines = <String>[
      if (instance.isNotEmpty && instance != title) instance,
      '当前节点：$node',
      if (percent != null) '办理进度：$percent%',
    ];

    items.add(
      AppNotification(
        logId: logId,
        read: false,
        time: time,
        title: title,
        content: lines.join('\n'),
        sourceName: isApply ? '一号通 · 在办事项' : '一号通 · 我的待办',
        url: url,
        typeName: node,
        category: NotificationCategory.todo,
        progress: percent,
      ),
    );
  }

  final total = isApply
      ? items.length
      : (_asInt(data['total']) ?? _asInt(data['count']) ?? items.length);
  return PortalTodoPage(items: items, total: total);
}

String _firstNonEmpty(
  Map<String, dynamic> map,
  List<String> keys, {
  String fallback = '',
}) {
  for (final key in keys) {
    final value = map[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty && text != 'null') return text;
  }
  return fallback;
}

String _parseNodeName(Map<String, dynamic> map, {required bool isApply}) {
  final rawNode = map['node_name'];
  if (rawNode is List) {
    for (var i = rawNode.length - 1; i >= 0; i--) {
      final text = rawNode[i]?.toString().trim() ?? '';
      if (text.isNotEmpty) return text;
    }
  } else if (rawNode is String && rawNode.trim().isNotEmpty) {
    return rawNode.trim();
  }
  return _firstNonEmpty(map, const [
    'cur_node_name',
    'status_name',
    'node',
    'status',
  ], fallback: isApply ? '办理中' : '待办理');
}

String _resolveTodoUrl(Map<String, dynamic> map) {
  final raw = _firstNonEmpty(map, const [
    'form_mobile_url_view',
    'form_url_view',
    'mobile_url',
    'form_url',
    'url',
    'link',
  ]);
  if (raw.isNotEmpty) {
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    if (raw.startsWith('/portal')) return 'https://personal.neu.edu.cn$raw';
    if (raw.startsWith('/')) return 'https://personal.neu.edu.cn/portal$raw';
    return 'https://$raw';
  }
  final appId = _firstNonEmpty(map, const ['third_app_id', 'app_id']);
  if (appId.isNotEmpty) {
    return 'https://personal.neu.edu.cn/portal/pages/mimipath/mimipath?appId=$appId';
  }
  return 'https://personal.neu.edu.cn/portal/';
}

int _fnv1a32(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  if (value is num) {
    final v = value.toInt();
    if (v <= 0) return null;
    // 秒级时间戳小于 1e11，毫秒级时间戳 >= 1e11。
    return DateTime.fromMillisecondsSinceEpoch(v < 100000000000 ? v * 1000 : v);
  }
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  final asInt = int.tryParse(text);
  if (asInt != null && asInt > 0) {
    return DateTime.fromMillisecondsSinceEpoch(
      asInt < 100000000000 ? asInt * 1000 : asInt,
    );
  }
  final normalized = text.replaceFirst(' ', 'T');
  return DateTime.tryParse(normalized) ??
      DateTime.tryParse(normalized.split('.').first);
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

/// 便于测试/调试：把动态 payload 归一化为 JSON 文本。
String debugJson(Object? payload) {
  try {
    return jsonEncode(payload);
  } catch (_) {
    return '$payload';
  }
}
