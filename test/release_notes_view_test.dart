import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/release_notes_view.dart';

void main() {
  Future<void> pumpNotes(
    WidgetTester tester,
    String notes, {
    Future<void> Function(String url)? onOpenUrl,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReleaseNotesView(notes: notes, onOpenUrl: onOpenUrl),
          ),
        ),
      ),
    );
  }

  List<TextSpan> collectSpans(WidgetTester tester) {
    final result = <TextSpan>[];
    void visit(InlineSpan span) {
      if (span is TextSpan) {
        result.add(span);
        final children = span.children;
        if (children != null) {
          for (final child in children) {
            visit(child);
          }
        }
      }
    }

    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      visit(rich.text);
    }
    return result;
  }

  TextSpan findSpan(WidgetTester tester, String text) =>
      collectSpans(tester).firstWhere((s) => (s.text ?? '').contains(text));

  String allRichText(WidgetTester tester) => tester
      .widgetList<RichText>(find.byType(RichText))
      .map((r) => r.text.toPlainText())
      .join('\n');

  test('块解析：标题、列表、引用、分割线、代码块与普通段落', () {
    final blocks = parseReleaseNoteBlocks(
      '## 标题 **加粗**\n\n- 无序一\n  - 嵌套项\n* 星号项\n1. 第一\n3) 第三\n\n'
      '> 引用第一行\n> 引用第二行\n\n---\n\n```dart\nfinal a = **1**;\n```\n\n普通段落\n第二行',
    );
    expect(blocks[0], isA<ReleaseNoteHeading>());
    expect((blocks[0] as ReleaseNoteHeading).level, 2);
    expect((blocks[0] as ReleaseNoteHeading).text, '标题 **加粗**');
    expect(blocks.whereType<ReleaseNoteListItem>().length, 5);
    final nested = blocks.whereType<ReleaseNoteListItem>().elementAt(1);
    expect(nested.indentLevel, 1);
    final ol = blocks.whereType<ReleaseNoteListItem>().elementAt(3);
    expect(ol.ordered, isTrue);
    expect(ol.marker, '1');
    expect(blocks.whereType<ReleaseNoteQuote>().single.text, '引用第一行\n引用第二行');
    expect(blocks.whereType<ReleaseNoteDivider>(), hasLength(1));
    expect(
      blocks.whereType<ReleaseNoteCodeBlock>().single.code,
      'final a = **1**;',
    );
    expect(blocks.last, isA<ReleaseNoteParagraph>());
    expect((blocks.last as ReleaseNoteParagraph).text, '普通段落 第二行');
  });

  testWidgets('标题渲染加粗且不显示原始 ##', (tester) async {
    await pumpNotes(tester, '## NEU Better 0.5.3\n### 新增功能');
    expect(allRichText(tester), isNot(contains('##')));
    expect(allRichText(tester), contains('NEU Better 0.5.3'));
    final span = findSpan(tester, 'NEU Better 0.5.3');
    expect(span.style?.fontWeight, FontWeight.bold);
    expect(span.style?.fontSize, greaterThan(14));
  });

  testWidgets('无序与有序列表显示圆点/序号并悬挂缩进对齐', (tester) async {
    await pumpNotes(tester, '- 列表项一\n  - 子项\n3. 有序三');
    expect(find.text('•  '), findsNWidgets(1));
    expect(find.text('◦  '), findsOneWidget);
    expect(find.text('3. '), findsOneWidget);
    expect(allRichText(tester), contains('列表项一'));
    expect(allRichText(tester), isNot(contains('3. 有序三')));
  });

  testWidgets('粗体、斜体、删除线、行内代码样式与原文符号去除', (tester) async {
    await pumpNotes(
      tester,
      '这是 **粗体** 和 *斜体* 与 ~~删除~~ 以及 `code()`，文件 foo_bar_baz 不变。',
    );
    final text = allRichText(tester);
    for (final sym in ['**', '~~', '`']) {
      expect(text, isNot(contains(sym)));
    }
    expect(findSpan(tester, '粗体').style?.fontWeight, FontWeight.bold);
    expect(findSpan(tester, '斜体').style?.fontStyle, FontStyle.italic);
    expect(
      findSpan(tester, '删除').style?.decoration,
      TextDecoration.lineThrough,
    );
    final code = findSpan(tester, 'code()');
    expect(code.style?.fontFamily, 'monospace');
    expect(code.style?.backgroundColor, isNotNull);
    expect(text, contains('foo_bar_baz'));
  });

  testWidgets('代码块原样保留 ** 与反引号外符号且不解析行内格式', (tester) async {
    await pumpNotes(
      tester,
      '```dart\nconst s = "**not bold**";\nif (a < b) {}\n```',
    );
    final codeFinder = find.byWidgetPredicate(
      (w) => w is SelectableText && (w.data ?? '').contains('**not bold**'),
    );
    expect(codeFinder, findsOneWidget);
    final selectable = tester.widget<SelectableText>(codeFinder);
    expect(selectable.style?.fontFamily, 'monospace');
    expect(selectable.style?.fontWeight, isNot(FontWeight.bold));
    expect(selectable.data, contains('if (a < b) {}'));
  });

  testWidgets('引用块与分割线渲染', (tester) async {
    await pumpNotes(tester, '> 这是一条引用 **重点**\n\n---');
    expect(find.byType(Divider), findsOneWidget);
    expect(allRichText(tester), isNot(contains('>')));
    expect(findSpan(tester, '重点').style?.fontWeight, FontWeight.bold);
  });

  testWidgets('Markdown 链接与裸链接点击调用注入的 onOpenUrl，不显示括号语法', (tester) async {
    final opened = <String>[];
    await pumpNotes(
      tester,
      '查看 [官网](https://example.com "标题") 或 https://github.com/a/b。',
      onOpenUrl: (url) async => opened.add(url),
    );
    expect(allRichText(tester), isNot(contains('https://example.com')));
    expect(allRichText(tester), isNot(contains('](')));
    expect(allRichText(tester), contains('官网'));
    final linkSpan = findSpan(tester, '官网');
    expect(linkSpan.style?.decoration, TextDecoration.underline);
    final recognizer = linkSpan.recognizer as TapGestureRecognizer;
    recognizer.onTap!();
    expect(opened, ['https://example.com']);

    final bareSpan = collectSpans(tester)
        .firstWhere((s) => (s.text ?? '').startsWith('https://github.com'));
    (bareSpan.recognizer as TapGestureRecognizer).onTap!();
    expect(opened.last, 'https://github.com/a/b');
  });

  testWidgets('HTML <br> <p> </li> 注释 实体 与 details 标签预处理', (tester) async {
    await pumpNotes(
      tester,
      '<!-- 隐藏注释 -->\n<details><summary>详情</summary><p>第一行<br/>第二行</p>'
      '<ul><li>项目A &amp; 项目B</li></ul></details>&lt;标签&gt;',
    );
    final text = allRichText(tester);
    expect(text, isNot(contains('隐藏注释')));
    expect(text, isNot(contains('details')));
    expect(text, isNot(contains('<p>')));
    expect(text, isNot(contains('br')));
    expect(text, contains('第一行'));
    expect(text, contains('第二行'));
    expect(text, contains('项目A & 项目B'));
    expect(text, contains('<标签>'));
  });

  testWidgets('空 notes 显示兜底文案，异常特殊字符原样保留不崩溃', (tester) async {
    await pumpNotes(tester, '   \n ');
    expect(find.text('暂无更新说明'), findsOneWidget);

    await pumpNotes(tester, '**未闭合 ` 反引号 ~~ 删除 [坏链接]( *单星 __ 双下');
    expect(tester.takeException(), isNull);
    expect(allRichText(tester), isNotEmpty);
  });

  testWidgets('线上 v0.5.3 真实说明格式完整渲染且无原始 Markdown 标记', (tester) async {
    const notes = '''## NEU Better 0.5.3

### 新增功能
- 课表支持最大 20 周增删改查并去除视图切换按钮延迟过渡。
- 软件内更新与插件目录切换国内多镜像竞速：新增 `mirrors.json` 动态镜像清单。

### 安装说明
- Android：`NEU-Better-0.5.3-android.apk`（versionName 0.5.3 / versionCode 10）。''';
    await pumpNotes(tester, notes);
    final text = allRichText(tester);
    expect(text, isNot(contains('##')));
    expect(text, isNot(contains('**')));
    expect(find.text('•  '), findsNWidgets(3));
    expect(find.text('mirrors.json'), findsNothing); // 合并进 Text.rich span
    expect(findSpan(tester, 'mirrors.json').style?.fontFamily, 'monospace');
  });
}
