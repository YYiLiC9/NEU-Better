/// 从外部新闻网页 HTML 中提取正文容器内的 HTML。
///
/// 依次尝试：`class="wp_articlecontent"`（单/双引号，支持嵌套 div）、
/// `id="vsb_content"`、`class="v_news_content"`、`<article>`。
/// 找不到返回 null。
String? extractNewsArticleHtml(String html) {
  if (html.trim().isEmpty) return null;
  final divOpen = RegExp(r'<div\b([^>]*)>', caseSensitive: false);
  final divs = divOpen.allMatches(html).toList(growable: false);

  for (final match in divs) {
    final attrs = match.group(1) ?? '';
    if (_classContains(attrs, 'wp_articlecontent')) {
      return _extractBalancedDivInner(html, match);
    }
  }
  for (final match in divs) {
    final attrs = match.group(1) ?? '';
    final id = _attr(attrs, 'id')?.trim() ?? '';
    if (id == 'vsb_content' || id.startsWith('vsb_content_')) {
      return _extractBalancedDivInner(html, match);
    }
  }
  for (final match in divs) {
    final attrs = match.group(1) ?? '';
    if (_classContains(attrs, 'v_news_content')) {
      return _extractBalancedDivInner(html, match);
    }
  }
  final article = RegExp(
    r'<article\b[^>]*>([\s\S]*?)</article\s*>',
    caseSensitive: false,
  ).firstMatch(html);
  return article?.group(1);
}

/// 把支持 HTTPS 的 `neu.edu.cn` 主机从 http 升为 https；
/// `www.graduate.neu.edu.cn` 证书主机名不匹配，保持 http。
String normalizeNewsUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return trimmed;
  if (uri.scheme.toLowerCase() != 'http') return trimmed;
  final host = uri.host.toLowerCase();
  if (host == 'www.graduate.neu.edu.cn') return trimmed;
  if (host != 'neu.edu.cn' && !host.endsWith('.neu.edu.cn')) return trimmed;
  return uri.replace(scheme: 'https').toString();
}

bool _classContains(String attrs, String className) {
  final raw = _attr(attrs, 'class');
  if (raw == null || raw.isEmpty) return false;
  return raw
      .split(RegExp(r'\s+'))
      .any((token) => token.toLowerCase() == className.toLowerCase());
}

String? _extractBalancedDivInner(String source, RegExpMatch openMatch) {
  final tagPattern = RegExp(
    r'<div\b[^>]*>|</div\s*>',
    caseSensitive: false,
  );
  var depth = 1;
  for (final match in tagPattern.allMatches(source, openMatch.end)) {
    final text = match.group(0) ?? '';
    if (text.startsWith('</')) {
      depth--;
      if (depth == 0) {
        return source.substring(openMatch.end, match.start);
      }
    } else if (!text.endsWith('/>')) {
      depth++;
    }
  }
  return null;
}

String? _attr(String attrs, String name) {
  final escaped = RegExp.escape(name);
  final match = RegExp(
    '(?:^|\\s)$escaped\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    caseSensitive: false,
  ).firstMatch(attrs);
  if (match == null) return null;
  return match.group(2) ?? match.group(3) ?? match.group(4);
}
