import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../platform/external_url.dart';

/// GitHub Release Notes 轻量 Markdown 展示组件（不新增第三方依赖）。
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({
    super.key,
    required this.notes,
    this.textStyle,
    this.onOpenUrl,
  });

  final String notes;
  final TextStyle? textStyle;

  /// 点击链接时调用；未提供时默认使用 [ExternalUrl.open]。
  final Future<void> Function(String url)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final baseStyle =
        textStyle ??
        theme.textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurface,
          height: 1.45,
        ) ??
        TextStyle(color: colorScheme.onSurface, fontSize: 14, height: 1.45);

    if (notes.trim().isEmpty) {
      return Text(
        '暂无更新说明',
        style: baseStyle.copyWith(color: colorScheme.onSurfaceVariant),
      );
    }

    final blocks = parseReleaseNoteBlocks(notes);
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final isFirst = i == 0;
      final isLast = i == blocks.length - 1;
      final child = _buildBlock(context, block, baseStyle, colorScheme);
      if (child == null) continue;
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: isFirst ? 0 : _topSpacing(block),
            bottom: isLast ? 0 : _bottomSpacing(block),
          ),
          child: child,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  double _topSpacing(ReleaseNoteBlock block) => switch (block) {
    ReleaseNoteHeading(:final level) => level <= 2 ? 10 : 8,
    ReleaseNoteDivider() => 2,
    _ => 4,
  };

  double _bottomSpacing(ReleaseNoteBlock block) => switch (block) {
    ReleaseNoteHeading() => 4,
    ReleaseNoteDivider() => 2,
    _ => 4,
  };

  Widget? _buildBlock(
    BuildContext context,
    ReleaseNoteBlock block,
    TextStyle baseStyle,
    ColorScheme colorScheme,
  ) {
    Future<void> open(String url) async {
      final opener = onOpenUrl;
      if (opener != null) {
        await opener(url);
      } else {
        await ExternalUrl.open(url);
      }
    }

    List<InlineSpan> inline(String text, [TextStyle? style]) =>
        buildReleaseNoteSpans(
          text,
          style ?? baseStyle,
          codeBackground: colorScheme.surfaceContainerHighest,
          linkColor: colorScheme.primary,
          onOpenUrl: open,
        );

    switch (block) {
      case ReleaseNoteHeading(:final level, :final text):
        final fontSize = baseStyle.fontSize ?? 14;
        final headingStyle = baseStyle.copyWith(
          fontSize:
              fontSize +
              switch (level) {
                1 => 4,
                2 => 3,
                3 => 2,
                _ => 1,
              },
          fontWeight: FontWeight.bold,
          color: level <= 2 ? colorScheme.primary : colorScheme.onSurface,
          height: 1.3,
        );
        return Text.rich(TextSpan(children: inline(text, headingStyle)));
      case ReleaseNoteParagraph(:final text):
        return Text.rich(TextSpan(children: inline(text)));
      case ReleaseNoteListItem(
        :final marker,
        :final text,
        :final indentLevel,
        :final ordered,
      ):
        final bulletStyle = baseStyle.copyWith(
          color: colorScheme.primary,
          fontWeight: ordered ? FontWeight.w600 : FontWeight.bold,
        );
        final label = ordered
            ? '${marker!}. '
            : (indentLevel > 0 ? '◦  ' : '•  ');
        return Padding(
          padding: EdgeInsets.only(left: indentLevel * 16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: ordered ? baseStyle : bulletStyle),
              Expanded(child: Text.rich(TextSpan(children: inline(text)))),
            ],
          ),
        );
      case ReleaseNoteQuote(:final text):
        return Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: colorScheme.outlineVariant, width: 3),
            ),
          ),
          padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
          child: Text.rich(
            TextSpan(
              children: inline(
                text,
                baseStyle.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        );
      case ReleaseNoteDivider():
        return Divider(height: 16, color: colorScheme.outlineVariant);
      case ReleaseNoteCodeBlock(:final code):
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (baseStyle.fontSize ?? 14) - 1,
              height: 1.4,
              color: colorScheme.onSurface,
            ),
          ),
        );
    }
  }
}

sealed class ReleaseNoteBlock {
  const ReleaseNoteBlock();
}

class ReleaseNoteHeading extends ReleaseNoteBlock {
  const ReleaseNoteHeading(this.level, this.text);
  final int level;
  final String text;
}

class ReleaseNoteParagraph extends ReleaseNoteBlock {
  const ReleaseNoteParagraph(this.text);
  final String text;
}

class ReleaseNoteListItem extends ReleaseNoteBlock {
  const ReleaseNoteListItem({
    required this.marker,
    required this.text,
    required this.ordered,
    required this.indentLevel,
  });
  final String? marker;
  final String text;
  final bool ordered;
  final int indentLevel;
}

class ReleaseNoteQuote extends ReleaseNoteBlock {
  const ReleaseNoteQuote(this.text);
  final String text;
}

class ReleaseNoteCodeBlock extends ReleaseNoteBlock {
  const ReleaseNoteCodeBlock(this.code, {this.language});
  final String code;
  final String? language;
}

class ReleaseNoteDivider extends ReleaseNoteBlock {
  const ReleaseNoteDivider();
}

String _preprocessHtml(String input) {
  var text = input.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  text = text.replaceAll(
    RegExp(r'<\/?details[^>]*>', caseSensitive: false),
    '',
  );
  text = text.replaceAll(
    RegExp(r'<\/?summary[^>]*>', caseSensitive: false),
    '',
  );
  text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'</?p\b[^>]*>', caseSensitive: false), '\n\n');
  text = text.replaceAll(RegExp(r'<li\b[^>]*>', caseSensitive: false), '- ');
  text = text.replaceAll(RegExp(r'</li>', caseSensitive: false), '\n');
  text = text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&');
  return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

final _headingRe = RegExp(r'^(#{1,6})\s+(.+?)\s*#*$');
final _dividerRe = RegExp(r'^\s*(?:-{3,}|\*{3,}|_{3,})\s*$');
final _ulRe = RegExp(r'^(\s*)([-*+])\s+(.+)$');
final _olRe = RegExp(r'^(\s*)(\d+)[.)]\s+(.+)$');
final _quoteRe = RegExp(r'^\s*> ?(.*)$');
final _fenceRe = RegExp(r'^\s*(```|~~~)\s*([\w+-]*)\s*$');

int _indentLevel(String spaces) {
  final count = spaces.replaceAll('\t', '    ').length;
  return count >= 2 ? 1 : 0;
}

/// 将 Markdown 文本解析为块列表（公开以便单元测试）。
List<ReleaseNoteBlock> parseReleaseNoteBlocks(String input) {
  final lines = _preprocessHtml(input).split('\n');
  final blocks = <ReleaseNoteBlock>[];
  final paragraphLines = <String>[];

  void flushParagraph() {
    if (paragraphLines.isEmpty) return;
    final text = paragraphLines.join(' ').trim();
    if (text.isNotEmpty) blocks.add(ReleaseNoteParagraph(text));
    paragraphLines.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final fence = _fenceRe.firstMatch(line);
    if (fence != null) {
      flushParagraph();
      final lang = fence.group(2);
      final codeLines = <String>[];
      i++;
      while (i < lines.length && !_fenceRe.hasMatch(lines[i])) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++; // 跳过闭合围栏
      blocks.add(ReleaseNoteCodeBlock(codeLines.join('\n'), language: lang));
      continue;
    }
    if (line.trim().isEmpty) {
      flushParagraph();
      i++;
      continue;
    }
    final heading = _headingRe.firstMatch(line);
    if (heading != null) {
      flushParagraph();
      blocks.add(
        ReleaseNoteHeading(heading.group(1)!.length, heading.group(2)!),
      );
      i++;
      continue;
    }
    if (_dividerRe.hasMatch(line)) {
      flushParagraph();
      blocks.add(const ReleaseNoteDivider());
      i++;
      continue;
    }
    final ul = _ulRe.firstMatch(line);
    if (ul != null) {
      flushParagraph();
      blocks.add(
        ReleaseNoteListItem(
          marker: null,
          text: ul.group(3)!,
          ordered: false,
          indentLevel: _indentLevel(ul.group(1)!),
        ),
      );
      i++;
      continue;
    }
    final ol = _olRe.firstMatch(line);
    if (ol != null) {
      flushParagraph();
      blocks.add(
        ReleaseNoteListItem(
          marker: ol.group(2),
          text: ol.group(3)!,
          ordered: true,
          indentLevel: _indentLevel(ol.group(1)!),
        ),
      );
      i++;
      continue;
    }
    final quote = _quoteRe.firstMatch(line);
    if (quote != null) {
      flushParagraph();
      final quoteLines = <String>[quote.group(1)!];
      i++;
      while (i < lines.length && _quoteRe.hasMatch(lines[i])) {
        quoteLines.add(_quoteRe.firstMatch(lines[i])!.group(1)!);
        i++;
      }
      blocks.add(ReleaseNoteQuote(quoteLines.join('\n').trim()));
      continue;
    }
    paragraphLines.add(line.trim());
    i++;
  }
  flushParagraph();
  return blocks;
}

final _codeRe = RegExp(r'`+([^`\n]+?)`+');
final _linkRe = RegExp(r'\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)');
final _boldRe = RegExp(r'(\*\*[^*\n]+?\*\*|__[^_\n]+?__)');
final _strikeRe = RegExp(r'~~[^~\n]+?~~');
final _italicRe = RegExp(
  r'(?<!\w)\*([^*\n]+?)\*(?!\w)|(?<!\w)_([^_\n]+?)_(?!\w)',
);
final _urlRe = RegExp(r'https?://[^\s<>()]+');

String _trimUrlTrailingPunctuation(String url) {
  var end = url.length;
  while (end > 0 && '.,;:!?，。；：！？、'.contains(url[end - 1])) {
    end--;
  }
  return url.substring(0, end);
}

/// 解析行内富文本为 [InlineSpan] 列表（公开以便单元测试）。
List<InlineSpan> buildReleaseNoteSpans(
  String text,
  TextStyle baseStyle, {
  Color? codeBackground,
  Color? linkColor,
  Future<void> Function(String url)? onOpenUrl,
}) {
  final spans = <InlineSpan>[];
  final rules = <(RegExp, List<InlineSpan> Function(RegExpMatch))>[
    (
      _codeRe,
      (m) => [
        TextSpan(
          text: m.group(1),
          style: baseStyle.copyWith(
            fontFamily: 'monospace',
            fontSize: (baseStyle.fontSize ?? 14) - 1,
            backgroundColor: codeBackground,
          ),
        ),
      ],
    ),
    (
      _linkRe,
      (m) =>
          _linkSpans(m.group(1)!, m.group(2)!, baseStyle, linkColor, onOpenUrl),
    ),
    (
      _boldRe,
      (m) {
        final raw = m.group(0)!;
        final inner = raw.substring(2, raw.length - 2);
        return buildReleaseNoteSpans(
          inner,
          baseStyle.copyWith(fontWeight: FontWeight.bold),
          codeBackground: codeBackground,
          linkColor: linkColor,
          onOpenUrl: onOpenUrl,
        );
      },
    ),
    (
      _strikeRe,
      (m) {
        final raw = m.group(0)!;
        return buildReleaseNoteSpans(
          raw.substring(2, raw.length - 2),
          baseStyle.copyWith(decoration: TextDecoration.lineThrough),
          codeBackground: codeBackground,
          linkColor: linkColor,
          onOpenUrl: onOpenUrl,
        );
      },
    ),
    (
      _italicRe,
      (m) => [
        TextSpan(
          text: m.group(1) ?? m.group(2) ?? '',
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ),
      ],
    ),
    (
      _urlRe,
      (m) {
        final raw = m.group(0)!;
        final url = _trimUrlTrailingPunctuation(raw);
        final trailing = raw.substring(url.length);
        return [
          TextSpan(
            text: url,
            style: baseStyle.copyWith(
              color: linkColor,
              decoration: TextDecoration.underline,
            ),
            recognizer: TapGestureRecognizer()
              ..onTap = () => onOpenUrl?.call(url),
          ),
          if (trailing.isNotEmpty) TextSpan(text: trailing, style: baseStyle),
        ];
      },
    ),
  ];

  var pos = 0;
  while (pos < text.length) {
    RegExpMatch? bestMatch;
    List<InlineSpan> Function(RegExpMatch)? bestBuilder;
    for (final rule in rules) {
      RegExpMatch? m;
      for (final candidate in rule.$1.allMatches(text, pos)) {
        m = candidate;
        break;
      }
      if (m == null) continue;
      if (bestMatch == null ||
          m.start < bestMatch.start ||
          (m.start == bestMatch.start &&
              m.end - m.start > bestMatch.end - bestMatch.start)) {
        bestMatch = m;
        bestBuilder = rule.$2;
      }
    }
    if (bestMatch == null || bestBuilder == null) {
      spans.add(TextSpan(text: text.substring(pos), style: baseStyle));
      break;
    }
    if (bestMatch.start > pos) {
      spans.add(
        TextSpan(text: text.substring(pos, bestMatch.start), style: baseStyle),
      );
    }
    spans.addAll(bestBuilder(bestMatch));
    pos = bestMatch.end > bestMatch.start ? bestMatch.end : bestMatch.end + 1;
  }
  return spans;
}

List<InlineSpan> _linkSpans(
  String label,
  String url,
  TextStyle baseStyle,
  Color? linkColor,
  Future<void> Function(String url)? onOpenUrl,
) {
  final linkStyle = baseStyle.copyWith(
    color: linkColor,
    decoration: TextDecoration.underline,
  );
  return [
    TextSpan(
      text: label,
      style: linkStyle,
      recognizer: TapGestureRecognizer()..onTap = () => onOpenUrl?.call(url),
    ),
  ];
}
