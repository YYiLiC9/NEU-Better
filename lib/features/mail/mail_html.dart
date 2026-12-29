enum MailBlockKind { paragraph, heading, listItem, quote, pre, divider, image }

class MailSpan {
  const MailSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.href,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final String? href;

  bool sameStyle(MailSpan other) =>
      bold == other.bold &&
      italic == other.italic &&
      underline == other.underline &&
      strike == other.strike &&
      href == other.href;
}

class MailBlock {
  const MailBlock({
    required this.kind,
    this.spans = const <MailSpan>[],
    this.url,
    this.caption,
    this.level = 0,
    this.marker,
  });

  final MailBlockKind kind;
  final List<MailSpan> spans;
  final String? url;
  final String? caption;

  /// 标题级别（h1-h6）或列表缩进层级（0 起）。
  final int level;

  /// 列表项前缀（`•` 或 `1.`）。
  final String? marker;

  String get plainText => spans.map((s) => s.text).join();

  bool get isEmpty {
    if (kind == MailBlockKind.divider || kind == MailBlockKind.image) {
      return false;
    }
    return plainText.trim().isEmpty;
  }
}

const String _mailBaseUrl = 'https://mails.neu.edu.cn/';

/// 邮件 HTML 轻量块解析：保留段落、标题、列表、引用、表格行、图片、链接与行内粗斜体等，
/// 忽略外部 CSS/内联字号颜色以统一排版；仅输出安全的 http(s)/mailto 链接。
List<MailBlock> parseMailHtml(String html) {
  if (html.trim().isEmpty) return const <MailBlock>[];

  var source = html
      .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
      .replaceAll(
        RegExp(
          r'<(script|style|head|title|noscript)\b[^>]*>[\s\S]*?</\1\s*>',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(
        RegExp(r'<(head|meta|link)\b[^>]*/?>', caseSensitive: false),
        '',
      );

  final tagPattern = RegExp(r'<\s*(/?)\s*([a-zA-Z][a-zA-Z0-9:-]*)([^>]*)>');
  final blocks = <MailBlock>[];
  var spans = <MailSpan>[];

  var kind = MailBlockKind.paragraph;
  var headingLevel = 0;
  var listDepth = 0;
  var quoteDepth = 0;
  var inPre = false;
  final listIsOrdered = <bool>[];
  final listCounters = <int>[];
  final hrefStack = <String?>[];
  var bold = 0;
  var italic = 0;
  var underline = 0;
  var strike = 0;
  String? currentMarker;

  var inCell = false;
  var cellFromTh = false;
  final rowCells = <String>[];
  var rowAllTh = true;

  void pushText(String text) {
    if (text.isEmpty) return;
    final decoded = inPre
        ? decodeMailEntities(text).replaceAll('\r\n', '\n')
        : decodeMailEntities(text)
              .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
              .replaceAll(RegExp(r' {2,}'), ' ');
    if (decoded.isEmpty) return;
    final currentHref = hrefStack.isEmpty ? null : hrefStack.last;
    final candidate = MailSpan(
      decoded,
      bold: bold > 0,
      italic: italic > 0,
      underline: underline > 0,
      strike: strike > 0,
      href: currentHref,
    );
    if (spans.isNotEmpty && spans.last.sameStyle(candidate)) {
      final last = spans.removeLast();
      spans.add(
        MailSpan(
          last.text + candidate.text,
          bold: last.bold,
          italic: last.italic,
          underline: last.underline,
          strike: last.strike,
          href: last.href,
        ),
      );
    } else {
      spans.add(candidate);
    }
  }

  List<MailSpan> takeTrimmedSpans() {
    final out = List<MailSpan>.from(spans);
    spans = <MailSpan>[];
    while (out.isNotEmpty && out.first.text.trim().isEmpty) {
      out.removeAt(0);
    }
    while (out.isNotEmpty && out.last.text.trim().isEmpty) {
      out.removeLast();
    }
    if (out.isEmpty) return const <MailSpan>[];
    final first = out.first;
    final firstTrimmed = first.text.replaceFirst(RegExp(r'^\s+'), '');
    out[0] = MailSpan(
      firstTrimmed,
      bold: first.bold,
      italic: first.italic,
      underline: first.underline,
      strike: first.strike,
      href: first.href,
    );
    final last = out.last;
    final lastTrimmed = last.text.replaceFirst(RegExp(r'\s+$'), '');
    out[out.length - 1] = MailSpan(
      lastTrimmed,
      bold: last.bold,
      italic: last.italic,
      underline: last.underline,
      strike: last.strike,
      href: last.href,
    );
    return out;
  }

  void flushBlock() {
    final cleaned = takeTrimmedSpans();
    if (cleaned.isNotEmpty) {
      blocks.add(
        MailBlock(
          kind: kind,
          spans: cleaned,
          level: kind == MailBlockKind.heading
              ? headingLevel
              : (kind == MailBlockKind.listItem ? listDepth - 1 : listDepth),
          marker: currentMarker,
        ),
      );
    }
    kind = quoteDepth > 0 ? MailBlockKind.quote : MailBlockKind.paragraph;
    headingLevel = 0;
    currentMarker = null;
  }

  void flushRow() {
    flushBlock();
    if (rowCells.isNotEmpty) {
      blocks.add(
        MailBlock(
          kind: MailBlockKind.paragraph,
          spans: [MailSpan(rowCells.join('  |  '), bold: rowAllTh)],
        ),
      );
      rowCells.clear();
    }
    rowAllTh = true;
  }

  var cursor = 0;
  for (final match in tagPattern.allMatches(source)) {
    if (match.start > cursor) {
      pushText(source.substring(cursor, match.start));
    }
    cursor = match.end;

    final closing = match.group(1) == '/';
    final name = (match.group(2) ?? '').toLowerCase();
    final attrs = match.group(3) ?? '';

    if (inCell && name != 'td' && name != 'th' && name != 'tr') {
      // 单元格内只提取纯文本，避免嵌套块标签切碎表格行。
      if (name == 'br' && !closing) pushText(' ');
      continue;
    }

    switch (name) {
      case 'br':
        if (!closing) pushText('\n');
        break;
      case 'p':
        flushBlock();
        if (!closing) {
          kind = quoteDepth > 0 ? MailBlockKind.quote : MailBlockKind.paragraph;
        }
        break;
      case 'div':
      case 'section':
      case 'article':
      case 'header':
      case 'footer':
      case 'main':
      case 'aside':
      case 'nav':
      case 'center':
      case 'figure':
      case 'figcaption':
        flushBlock();
        break;
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        flushBlock();
        if (!closing) {
          kind = MailBlockKind.heading;
          headingLevel = int.parse(name.substring(1));
        }
        break;
      case 'blockquote':
        flushBlock();
        quoteDepth = closing
            ? (quoteDepth > 0 ? quoteDepth - 1 : 0)
            : quoteDepth + 1;
        kind = quoteDepth > 0 ? MailBlockKind.quote : MailBlockKind.paragraph;
        break;
      case 'pre':
        flushBlock();
        inPre = !closing;
        if (!closing) kind = MailBlockKind.pre;
        break;
      case 'hr':
        flushBlock();
        if (blocks.isEmpty || blocks.last.kind != MailBlockKind.divider) {
          blocks.add(const MailBlock(kind: MailBlockKind.divider));
        }
        break;
      case 'ul':
      case 'ol':
        flushBlock();
        if (closing) {
          if (listIsOrdered.isNotEmpty) {
            listIsOrdered.removeLast();
            listCounters.removeLast();
          }
        } else {
          listIsOrdered.add(name == 'ol');
          listCounters.add(1);
        }
        break;
      case 'li':
        flushBlock();
        if (!closing) {
          kind = quoteDepth > 0 ? MailBlockKind.quote : MailBlockKind.listItem;
          if (listIsOrdered.isEmpty) {
            currentMarker = '•';
            listDepth = listDepth < 1 ? 1 : listDepth;
          } else {
            final idx = listIsOrdered.length - 1;
            final ordered = listIsOrdered[idx];
            final number = listCounters[idx];
            if (ordered) listCounters[idx] = number + 1;
            currentMarker = ordered ? '$number.' : '•';
            listDepth = idx + 1;
          }
        }
        break;
      case 'table':
      case 'tbody':
      case 'thead':
      case 'tfoot':
        if (closing && inCell) {
          rowCells.add(takeTrimmedSpans().map((s) => s.text).join().trim());
          rowCells.removeWhere((cell) => cell.isEmpty);
          inCell = false;
        }
        flushRow();
        break;
      case 'tr':
        if (closing) {
          if (inCell) {
            final cell = takeTrimmedSpans().map((s) => s.text).join().trim();
            if (cell.isNotEmpty) rowCells.add(cell);
            inCell = false;
          }
          flushRow();
        } else {
          flushRow();
        }
        break;
      case 'td':
      case 'th':
        if (closing) {
          if (inCell) {
            final cell = takeTrimmedSpans().map((s) => s.text).join().trim();
            if (cell.isNotEmpty) rowCells.add(cell);
            if (!cellFromTh) rowAllTh = false;
            inCell = false;
          }
        } else {
          if (inCell) {
            final cell = takeTrimmedSpans().map((s) => s.text).join().trim();
            if (cell.isNotEmpty) rowCells.add(cell);
          }
          inCell = true;
          cellFromTh = name == 'th';
          if (!cellFromTh) rowAllTh = false;
          spans = <MailSpan>[];
        }
        break;
      case 'img':
        if (closing) break;
        flushBlock();
        final src = _attr(attrs, 'src') ?? _attr(attrs, 'data-src');
        final url = _resolveUrl(src, _mailBaseUrl);
        if (url != null && url.startsWith(RegExp(r'^https?://'))) {
          final alt = decodeMailEntities(_attr(attrs, 'alt') ?? '').trim();
          blocks.add(
            MailBlock(
              kind: MailBlockKind.image,
              url: url,
              caption: alt.isEmpty ? null : alt,
            ),
          );
        }
        break;
      case 'a':
        if (closing) {
          if (hrefStack.isNotEmpty) hrefStack.removeLast();
        } else {
          hrefStack.add(_cleanHref(_attr(attrs, 'href')));
        }
        break;
      case 'b':
      case 'strong':
        bold = closing ? (bold > 0 ? bold - 1 : 0) : bold + 1;
        break;
      case 'i':
      case 'em':
        italic = closing ? (italic > 0 ? italic - 1 : 0) : italic + 1;
        break;
      case 'u':
      case 'ins':
        underline = closing
            ? (underline > 0 ? underline - 1 : 0)
            : underline + 1;
        break;
      case 's':
      case 'del':
      case 'strike':
        strike = closing ? (strike > 0 ? strike - 1 : 0) : strike + 1;
        break;
    }
  }
  if (cursor < source.length) pushText(source.substring(cursor));
  if (inCell) {
    final cell = takeTrimmedSpans().map((s) => s.text).join().trim();
    if (cell.isNotEmpty) rowCells.add(cell);
  }
  flushRow();

  final result = <MailBlock>[];
  for (final block in blocks) {
    if (block.isEmpty) continue;
    if (block.kind == MailBlockKind.divider &&
        result.isNotEmpty &&
        result.last.kind == MailBlockKind.divider) {
      continue;
    }
    result.add(block);
  }
  return result;
}

String? _attr(String attrs, String name) {
  final match = RegExp(
    '(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    caseSensitive: false,
  ).firstMatch(attrs);
  return match?.group(2) ?? match?.group(3) ?? match?.group(4);
}

String? _cleanHref(String? rawHref) {
  if (rawHref == null) return null;
  final decoded = decodeMailEntities(rawHref).trim();
  if (decoded.isEmpty) return null;
  final resolved = decoded.startsWith('mailto:')
      ? decoded
      : _resolveUrl(decoded, _mailBaseUrl);
  if (resolved == null) return null;
  final lower = resolved.toLowerCase();
  if (lower.startsWith('https://') ||
      lower.startsWith('http://') ||
      lower.startsWith('mailto:')) {
    return resolved;
  }
  return null;
}

String? _resolveUrl(String? url, String baseUrl) {
  if (url == null) return null;
  final trimmed = url.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  if (trimmed.startsWith('/')) {
    return Uri.parse(baseUrl).resolve(trimmed).toString();
  }
  if (trimmed.startsWith(RegExp(r'^https?://', caseSensitive: false))) {
    return trimmed;
  }
  try {
    final resolved = Uri.parse(baseUrl).resolve(trimmed).toString();
    final lower = resolved.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return resolved;
    }
    return null;
  } catch (_) {
    return null;
  }
}

String decodeMailEntities(String input) {
  if (!input.contains('&')) return input;
  var text = input;
  const named = <String, String>{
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
    if (code == null || code <= 0 || code > 0x10FFFF) {
      return match.group(0) ?? '';
    }
    return String.fromCharCode(code);
  });
  text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
    final code = int.tryParse(match.group(1) ?? '', radix: 16);
    if (code == null || code <= 0 || code > 0x10FFFF) {
      return match.group(0) ?? '';
    }
    return String.fromCharCode(code);
  });
  return text;
}
