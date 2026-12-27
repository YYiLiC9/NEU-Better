import 'dart:convert';

export '../../core/network/news_article_html.dart'
    show extractNewsArticleHtml, normalizeNewsUrl;

/// 一段带样式的行内文本。
class NewsSpan {
  const NewsSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.href,
  });

  final String text;
  final bool bold;
  final bool italic;
  final String? href;
}

enum NewsBlockKind { paragraph, heading, image, listItem, pdf, media }

/// 一个内容块：段落 / 标题 / 图片 / 列表项 / PDF / 媒体。
class NewsBlock {
  const NewsBlock({
    required this.kind,
    this.spans = const <NewsSpan>[],
    this.url,
    this.level = 0,
    this.caption,
  });

  final NewsBlockKind kind;
  final List<NewsSpan> spans;
  final String? url;
  final int level;
  final String? caption;

  String get plainText => spans.map((span) => span.text).join();

  bool get isEmpty => url == null && plainText.trim().isEmpty;
}

/// 默认基准地址：详情接口所在站点。
const String defaultNewsBaseUrl = 'https://personal.neu.edu.cn';

/// 无第三方依赖的极简 HTML → 块解析。
///
/// 支持：段落 / 标题(h1-h6) / 图片 / 列表项 / 表格行转文本 / br 换行 /
/// PDF 播放器 / 视频音频与嵌入内容，行内 bold(b/strong)、italic(i/em)、
/// link(a href)，常见实体解码；过滤 script/style、编辑器小图标与空块。
/// 相对 URL 按 [baseUrl] 解析。不做完整 HTML 语义解析。
List<NewsBlock> parseNewsHtml(
  String html, {
  String baseUrl = defaultNewsBaseUrl,
}) {
  if (html.trim().isEmpty) return const <NewsBlock>[];

  var source = html;
  source = source.replaceAll(
    RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false),
    '',
  );

  final tagPattern = RegExp(
    r'<(/?)(p|div|h([1-6])|li|tr|td|th|br|img|table|tbody|thead|ul|ol'
    r'|section|article|main|header|footer|figure|figcaption|blockquote|pre'
    r'|hr|center|dl|dt|dd|caption|video|audio|source|iframe|embed|object)\b([^>]*)>',
    caseSensitive: false,
  );

  final blocks = <NewsBlock>[];
  final buffer = StringBuffer();
  var blockKind = NewsBlockKind.paragraph;
  var headingLevel = 0;
  String? mediaTag;

  void flush() {
    final raw = buffer.toString();
    buffer.clear();
    final spans = _parseInline(raw, baseUrl);
    final text = spans.map((s) => s.text).join().trim();
    if (text.isEmpty) return;
    blocks.add(
      NewsBlock(
        kind: blockKind,
        spans: spans,
        level: headingLevel,
      ),
    );
  }

  void addMedia(String? rawUrl, String caption) {
    if (rawUrl == null) return;
    final resolved = _resolveUrl(rawUrl, baseUrl);
    if (resolved.isEmpty) return;
    final last = blocks.isEmpty ? null : blocks.last;
    if (last != null &&
        last.kind == NewsBlockKind.media &&
        last.url == resolved) {
      return;
    }
    blocks.add(
      NewsBlock(kind: NewsBlockKind.media, url: resolved, caption: caption),
    );
  }

  var cursor = 0;
  for (final match in tagPattern.allMatches(source)) {
    // 标签之前的文本。
    if (match.start > cursor) {
      buffer.write(source.substring(cursor, match.start));
    }
    cursor = match.end;
    final closing = match.group(1) == '/';
    final name = (match.group(2) ?? '').toLowerCase();
    final attrs = match.group(4) ?? '';

    switch (name) {
      case 'br':
        buffer.write('\n');
        break;
      case 'img':
        flush();
        final src =
            _attr(attrs, 'src') ??
            _attr(attrs, 'data-src') ??
            _attr(attrs, 'data-original') ??
            _attr(attrs, 'original-src');
        if (src != null && src.isNotEmpty && !_isEditorIcon(src)) {
          blocks.add(
            NewsBlock(
              kind: NewsBlockKind.image,
              url: _resolveUrl(src, baseUrl),
              caption: _attr(attrs, 'alt'),
            ),
          );
        }
        break;
      case 'video':
        if (closing) {
          flush();
          mediaTag = null;
        } else {
          flush();
          mediaTag = 'video';
          addMedia(_attr(attrs, 'vsburl') ?? _attr(attrs, 'src'), '视频');
        }
        break;
      case 'audio':
        if (closing) {
          flush();
          mediaTag = null;
        } else {
          flush();
          mediaTag = 'audio';
          addMedia(_attr(attrs, 'src'), '音频');
        }
        break;
      case 'source':
        if (!closing) {
          flush();
          addMedia(_attr(attrs, 'src'), mediaTag == 'audio' ? '音频' : '视频');
        }
        break;
      case 'iframe':
      case 'embed':
        if (!closing) {
          flush();
          addMedia(_attr(attrs, 'src'), '嵌入内容');
        }
        break;
      case 'object':
        if (!closing) {
          flush();
          addMedia(_attr(attrs, 'data') ?? _attr(attrs, 'src'), '嵌入内容');
        }
        break;
      case 'table':
      case 'tbody':
      case 'thead':
      case 'ul':
      case 'ol':
        flush();
        blockKind = NewsBlockKind.paragraph;
        break;
      case 'tr':
        if (closing) {
          flush();
        } else {
          flush();
          blockKind = NewsBlockKind.paragraph;
        }
        break;
      case 'td':
      case 'th':
        buffer.write('  ');
        break;
      case 'li':
        if (closing) {
          flush();
        } else {
          flush();
          blockKind = NewsBlockKind.listItem;
        }
        break;
      default:
        if (RegExp(r'^h[1-6]$').hasMatch(name)) {
          if (closing) {
            flush();
            blockKind = NewsBlockKind.paragraph;
            headingLevel = 0;
          } else {
            flush();
            blockKind = NewsBlockKind.heading;
            headingLevel = int.parse(name.substring(1));
          }
        } else if (name == 'div' && !closing) {
          final pdfSrc = _attr(attrs, 'pdfsrc');
          if (pdfSrc != null && pdfSrc.isNotEmpty) {
            flush();
            blocks.add(
              NewsBlock(
                kind: NewsBlockKind.pdf,
                url: _resolveUrl(pdfSrc, baseUrl),
                caption: _pdfCaption(attrs),
              ),
            );
          } else {
            flush();
          }
        } else {
          // p / div / section 等块级标签：开始/结束都作为分段边界。
          flush();
        }
    }
  }
  if (cursor < source.length) buffer.write(source.substring(cursor));
  flush();

  return blocks
      .where((block) => !block.isEmpty)
      .toList(growable: false);
}

String? _pdfCaption(String attrs) {
  final sudyAttr = _attr(attrs, 'sudyfile-attr');
  if (sudyAttr != null && sudyAttr.isNotEmpty) {
    final decoded = _decodeEntities(sudyAttr);
    final match = RegExp(
      r'''title['"]?\s*[:=]\s*['"]([^'"]+)['"]''',
      caseSensitive: false,
    ).firstMatch(decoded);
    final title = match?.group(1)?.trim();
    if (title != null && title.isNotEmpty) return title;
  }
  final title = _attr(attrs, 'title')?.trim();
  return (title == null || title.isEmpty) ? null : title;
}

bool _isEditorIcon(String url) {
  final path = url.split('?').first.split('#').first;
  final lower = path.toLowerCase();
  if (lower.contains('/_ueditor/themes/default/images/')) return true;
  final slash = path.lastIndexOf('/');
  final name = (slash >= 0 ? path.substring(slash + 1) : path).toLowerCase();
  return name.startsWith('icon_');
}

List<NewsSpan> _parseInline(String raw, String baseUrl) {
  if (raw.isEmpty) return const <NewsSpan>[];

  final spans = <NewsSpan>[];
  final tokenPattern = RegExp(
    r'<(/?)(b|strong|i|em|a)\b([^>]*)>',
    caseSensitive: false,
  );
  var bold = 0;
  var italic = 0;
  String? href;
  var cursor = 0;

  void addText(String text) {
    if (text.isEmpty) return;
    // 兜底：清理未单独识别的行内/结构标签（如 <span style>、<font>、<colgroup>、
    // <col>、<o:p> 等），只保留其文本内容，避免原始 HTML 泄漏到正文。
    final withoutTags = text.replaceAll(RegExp(r'<[^>]*>'), '');
    if (withoutTags.isEmpty) return;
    final decoded = _decodeEntities(withoutTags);
    if (decoded.isEmpty) return;
    final last = spans.isEmpty ? null : spans.last;
    // 合并相同样式的相邻片段，减少 TextSpan 数量。
    if (last != null &&
        last.bold == (bold > 0) &&
        last.italic == (italic > 0) &&
        last.href == href) {
      spans[spans.length - 1] = NewsSpan(
        last.text + decoded,
        bold: last.bold,
        italic: last.italic,
        href: last.href,
      );
      return;
    }
    spans.add(
      NewsSpan(decoded, bold: bold > 0, italic: italic > 0, href: href),
    );
  }

  for (final match in tokenPattern.allMatches(raw)) {
    if (match.start > cursor) {
      addText(raw.substring(cursor, match.start));
    }
    cursor = match.end;
    final closing = match.group(1) == '/';
    final name = (match.group(2) ?? '').toLowerCase();
    final attrs = match.group(3) ?? '';
    switch (name) {
      case 'b':
      case 'strong':
        bold += closing ? -1 : 1;
        if (bold < 0) bold = 0;
        break;
      case 'i':
      case 'em':
        italic += closing ? -1 : 1;
        if (italic < 0) italic = 0;
        break;
      case 'a':
        if (closing) {
          href = null;
        } else {
          href = _resolveHref(_attr(attrs, 'href'), baseUrl);
        }
        break;
    }
  }
  if (cursor < raw.length) addText(raw.substring(cursor));

  // 去掉纯空白片段。
  return spans
      .where((span) => span.text.trim().isNotEmpty || span.text == '\n')
      .toList(growable: false);
}

String? _resolveHref(String? rawHref, String baseUrl) {
  if (rawHref == null) return null;
  final decoded = _decodeEntities(rawHref).trim();
  if (decoded.isEmpty) return null;
  final lower = decoded.toLowerCase();
  if (lower.startsWith('javascript:') || lower.startsWith('vbscript:')) {
    return null;
  }
  return _resolveUrl(decoded, baseUrl);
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

String _resolveUrl(String url, String baseUrl) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return trimmed;
  }
  try {
    final resolved = Uri.parse(baseUrl).resolve(trimmed).toString();
    return resolved.isEmpty ? trimmed : resolved;
  } catch (_) {
    return trimmed;
  }
}

/// 常见 HTML 实体与数字实体解码。
String _decodeEntities(String input) {
  if (!input.contains('&')) return input;
  var text = input;
  final named = <String, String>{
    '&nbsp;': ' ',
    '&ensp;': '\u2002',
    '&emsp;': '\u2003',
    '&thinsp;': '\u2009',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&apos;': "'",
    '&middot;': '·',
    '&bull;': '•',
    '&laquo;': '«',
    '&raquo;': '»',
    '&times;': '×',
    '&divide;': '÷',
    '&plusmn;': '±',
    '&deg;': '°',
    '&copy;': '©',
    '&reg;': '®',
    '&rarr;': '→',
    '&larr;': '←',
    '&uarr;': '↑',
    '&darr;': '↓',
    '&harr;': '↔',
    '&ldquo;': '“',
    '&rdquo;': '”',
    '&lsquo;': '‘',
    '&rsquo;': '’',
    '&mdash;': '—',
    '&ndash;': '–',
    '&hellip;': '…',
  };
  named.forEach((key, value) => text = text.replaceAll(key, value));
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
    final code = int.tryParse(match.group(1) ?? '');
    return code == null ? match.group(0) ?? '' : String.fromCharCode(code);
  });
  text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
    final code = int.tryParse(match.group(1) ?? '', radix: 16);
    return code == null ? match.group(0) ?? '' : String.fromCharCode(code);
  });
  return text;
}

/// 供测试/调试：把 HTML 直接转纯文本（段落以换行分隔）。
String newsHtmlToText(String html) => parseNewsHtml(html)
    .map((block) => block.plainText)
    .where((text) => text.trim().isNotEmpty)
    .join('\n');

/// 供调试输出（不会被 UI 使用）。
String debugBlocksJson(List<NewsBlock> blocks) => jsonEncode(<Object?>[
  for (final block in blocks)
    <String, dynamic>{
      'kind': block.kind.name,
      'level': block.level,
      'url': block.url,
      'text': block.plainText,
    },
]);
