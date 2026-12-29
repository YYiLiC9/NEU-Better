/// 邮件列表/详情的时间展示：今天显示「HH:mm」，今年显示「MM-dd HH:mm」，
/// 更早显示「yyyy-MM-dd」。无值时返回空串。
String formatMailDate(DateTime? date, {DateTime? now}) {
  if (date == null) return '';
  final local = date.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final sameDay =
      local.year == current.year &&
      local.month == current.month &&
      local.day == current.day;
  String two(int value) => value.toString().padLeft(2, '0');
  if (sameDay) {
    return '${two(local.hour)}:${two(local.minute)}';
  }
  if (local.year == current.year) {
    return '${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}

/// 附件大小展示。
String formatMailSize(int? size) {
  if (size == null || size <= 0) return '';
  if (size < 1024) return '$size B';
  if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
  return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 从 `"名字" <addr@x>` 形式的地址串提取展示名；无名字时回退邮箱地址。
String formatMailSenderName(String raw, {String fallback = '未知发件人'}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return fallback;
  final match = RegExp(r'^(.*)<[^<>]*>\s*$').firstMatch(trimmed);
  if (match != null) {
    var name = (match.group(1) ?? '').trim();
    if ((name.startsWith('"') && name.endsWith('"') && name.length >= 2) ||
        (name.startsWith("'") && name.endsWith("'") && name.length >= 2)) {
      name = name.substring(1, name.length - 1).trim();
    }
    if (name.isNotEmpty) return name;
  }
  return trimmed;
}

/// 提取 `<addr>` 中的邮箱地址；本身像邮箱则直接返回，否则为 null。
String? extractMailAddress(String raw) {
  final match = RegExp(r'<([^<>\s]+@[^<>\s]+)>').firstMatch(raw);
  if (match != null) return match.group(1);
  final trimmed = raw.trim();
  if (trimmed.contains('@') && !trimmed.contains(RegExp(r'\s'))) {
    return trimmed;
  }
  return null;
}

/// 发件人头像文字：取展示名第一个字符（英文字母大写）。
String mailSenderAvatarLabel(String raw) {
  final name = formatMailSenderName(raw);
  if (name.isEmpty) return '邮';
  final runes = name.runes.toList(growable: false);
  final first = String.fromCharCode(runes.first);
  return first.toUpperCase();
}

/// 把可能包含多个地址的收件人字段拆成干净列表（按逗号/分号分隔，忽略引号内分隔符）。
List<String> splitMailAddresses(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  final parts = <String>[];
  var depth = 0;
  var quote = '';
  final buffer = StringBuffer();
  for (var i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];
    if (quote.isNotEmpty) {
      buffer.write(ch);
      if (ch == quote) quote = '';
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      buffer.write(ch);
    } else if (ch == '<' || ch == '(') {
      depth++;
      buffer.write(ch);
    } else if (ch == '>' || ch == ')') {
      if (depth > 0) depth--;
      buffer.write(ch);
    } else if (depth == 0 && (ch == ',' || ch == ';' || ch == '，')) {
      final part = buffer.toString().trim();
      if (part.isNotEmpty) parts.add(part);
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  final tail = buffer.toString().trim();
  if (tail.isNotEmpty) parts.add(tail);
  return parts;
}
