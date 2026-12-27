import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/features/news/news_html.dart';

void main() {
  group('parseNewsHtml', () {
    test('解析段落、头条标题、图片与列表项', () {
      const html = '''
      <style>.x{color:red}</style>
      <h1>大标题</h1>
      <p>第一段<strong>加粗</strong>与<a href="https://x">链接</a></p>
      <img src="//neunews.example.com/a.jpg" alt="配图">
      <ul><li>条目一</li><li>条目二</li></ul>
      <script>alert(1)</script>
      ''';
      final blocks = parseNewsHtml(html);
      expect(
        blocks.map((b) => b.kind).toList(),
        <NewsBlockKind>[
          NewsBlockKind.heading,
          NewsBlockKind.paragraph,
          NewsBlockKind.image,
          NewsBlockKind.listItem,
          NewsBlockKind.listItem,
        ],
      );
      final heading = blocks.first;
      expect(heading.plainText, '大标题');
      expect(heading.level, 1);
      final paragraph = blocks[1];
      expect(paragraph.plainText, '第一段加粗与链接');
      expect(paragraph.spans.any((s) => s.bold), isTrue);
      expect(
        paragraph.spans.any((s) => s.href == 'https://x'),
        isTrue,
      );
      final image = blocks[2];
      expect(image.url, 'https://neunews.example.com/a.jpg');
      expect(image.caption, '配图');
    });

    test('解码实体并过滤空块', () {
      const html = '<p>&nbsp;</p><p>A&amp;B &lt;C&gt; &hellip;</p>';
      final blocks = parseNewsHtml(html);
      expect(blocks, hasLength(1));
      expect(blocks.single.plainText, 'A&B <C> …');
    });

    test('空输入返回空列表', () {
      expect(parseNewsHtml('   '), isEmpty);
    });

    test('剥离未识别的行内/结构标签（span / colgroup / col）', () {
      const html =
          '<p><span style="font-size:16px">中文</span>'
          '<span style="font-size:16px">正文</span></p>'
          '<colgroup><col data-offset-left="1" style="width: 26%;"></colgroup>'
          '<p>第二段</p>';
      final blocks = parseNewsHtml(html);
      expect(blocks, hasLength(2));
      expect(blocks[0].plainText, '中文正文');
      expect(blocks[1].plainText, '第二段');
      // 不应残留任何尖括号标签文本。
      for (final block in blocks) {
        expect(block.plainText.contains('<'), isFalse);
      }
    });

    test('解析 PDF 播放器 div 为 pdf 块', () {
      const html =
          '<p>&nbsp;<div pdfsrc="/_upload/article/files/ab/12.pdf" '
          'swsrc="/x" id="p1" class="wp_pdf_player" '
          'sudyplayer="wp_pdf_player" contenteditable="false"></div>&nbsp;</p>';
      final blocks = parseNewsHtml(html, baseUrl: 'https://aao.neu.edu.cn');
      expect(blocks, hasLength(1));
      expect(blocks.single.kind, NewsBlockKind.pdf);
      expect(
        blocks.single.url,
        'https://aao.neu.edu.cn/_upload/article/files/ab/12.pdf',
      );
      expect(blocks.single.caption, isNull);
    });

    test('PDF 标题从 sudyfile-attr / title 提取', () {
      const html =
          '<div pdfsrc="/files/a.pdf" '
          'sudyfile-attr="{\'title\':\'通知.pdf\'}"></div>'
          '<div pdfsrc="/files/b.pdf" title="附件B"></div>';
      final blocks = parseNewsHtml(html);
      expect(blocks, hasLength(2));
      expect(blocks[0].kind, NewsBlockKind.pdf);
      expect(blocks[0].caption, '通知.pdf');
      expect(blocks[1].caption, '附件B');
    });

    test('解析视频与嵌入内容为 media 块', () {
      const html =
          '<p class="vsbcontent_video"><video class="edui-upload-video" '
          'vsburl="https://neunews.neu.edu.cn/a.mp4" '
          'src="https://neunews.neu.edu.cn/a.mp4"></video></p>'
          '<iframe src="//player.example.com/embed/1"></iframe>';
      final blocks = parseNewsHtml(html);
      expect(
        blocks.map((b) => b.kind).toList(),
        <NewsBlockKind>[NewsBlockKind.media, NewsBlockKind.media],
      );
      expect(blocks[0].url, 'https://neunews.neu.edu.cn/a.mp4');
      expect(blocks[0].caption, '视频');
      expect(blocks[1].url, 'https://player.example.com/embed/1');
      expect(blocks[1].caption, '嵌入内容');
    });

    test('按 baseUrl 解析根相对 / 相对 / 协议相对 URL', () {
      const html =
          '<img src="/_upload/a.jpg">'
          '<img src="images/b.jpg">'
          '<img src="//cdn.neu.edu.cn/c.jpg">';
      final blocks = parseNewsHtml(
        html,
        baseUrl: 'https://cos.neu.edu.cn/news/2026/page.htm',
      );
      expect(blocks[0].url, 'https://cos.neu.edu.cn/_upload/a.jpg');
      expect(blocks[1].url, 'https://cos.neu.edu.cn/news/2026/images/b.jpg');
      expect(blocks[2].url, 'https://cdn.neu.edu.cn/c.jpg');
    });

    test('默认 baseUrl 保持 personal.neu.edu.cn', () {
      final blocks = parseNewsHtml('<img src="/_upload/a.jpg">');
      expect(blocks.single.url, 'https://personal.neu.edu.cn/_upload/a.jpg');
    });

    test('img 回退 data-src / original-src 并过滤编辑器小图标', () {
      const html =
          '<img data-src="/upload/a.jpg">'
          '<img original-src="/upload/b.jpg">'
          '<img src="/_ueditor/themes/default/images/icon_a.png">'
          '<img src="/_ueditor/themes/default/images/divider.gif">'
          '<img src="/upload/icon_logo.png">';
      final blocks = parseNewsHtml(html, baseUrl: 'https://aao.neu.edu.cn');
      expect(blocks, hasLength(2));
      expect(blocks[0].url, 'https://aao.neu.edu.cn/upload/a.jpg');
      expect(blocks[1].url, 'https://aao.neu.edu.cn/upload/b.jpg');
    });

    test('行内链接 href 解析为绝对地址并过滤 javascript', () {
      const html =
          '<p><a href="/_s1/a.pdf">附件</a>'
          '<a href="detail.html?x=1&amp;y=2">详情</a>'
          '<a href="javascript:alert(1)">坏链接</a></p>';
      final blocks = parseNewsHtml(
        html,
        baseUrl: 'https://www.graduate.neu.edu.cn/2026/0301/page.psp',
      );
      final spans = blocks.single.spans;
      final links = spans.where((s) => s.href != null).toList();
      expect(links, hasLength(2));
      expect(links[0].text, '附件');
      expect(links[0].href, 'https://www.graduate.neu.edu.cn/_s1/a.pdf');
      expect(
        links[1].href,
        'https://www.graduate.neu.edu.cn/2026/0301/detail.html?x=1&y=2',
      );
      expect(
        spans.any((s) => s.text.contains('坏链接') && s.href != null),
        isFalse,
      );
    });

    test('解码常见命名实体', () {
      const html =
          '<p>A&ensp;&emsp;&thinsp;&middot;&bull;&laquo;&raquo;&times;'
          '&divide;&plusmn;&deg;&copy;&reg;&rarr;&larr;&uarr;&darr;&harr;</p>';
      final text = parseNewsHtml(html).single.plainText;
      expect(text, 'A\u2002\u2003\u2009·•«»×÷±°©®→←↑↓↔');
    });
  });

  group('extractNewsArticleHtml', () {
    test('提取 wp_articlecontent 正文（单引号与嵌套 div 平衡）', () {
      const html =
          "<html><body><div class='wp_articlecontent'>"
          '<p>甲</p><div><p>乙</p></div></div>'
          '<div class="other">外部</div></body></html>';
      final extracted = extractNewsArticleHtml(html);
      expect(extracted, isNotNull);
      expect(extracted, contains('<p>甲</p>'));
      expect(extracted, contains('<p>乙</p>'));
      expect(extracted, isNot(contains('外部')));
      final blocks = parseNewsHtml(extracted!);
      expect(blocks.map((b) => b.plainText).toList(), <String>['甲', '乙']);
    });

    test('支持双引号、vsb_content、v_news_content 与 article', () {
      expect(
        extractNewsArticleHtml(
          '<div class="wp_articlecontent"><div><p>D</p></div></div>',
        ),
        '<div><p>D</p></div>',
      );
      expect(
        extractNewsArticleHtml('<div id="vsb_content"><p>A</p></div>'),
        '<p>A</p>',
      );
      expect(
        extractNewsArticleHtml(
          '<div class="x v_news_content"><p>B</p></div>',
        ),
        '<p>B</p>',
      );
      expect(
        extractNewsArticleHtml('<article><p>C</p></article>'),
        '<p>C</p>',
      );
    });

    test('无正文容器返回 null', () {
      expect(
        extractNewsArticleHtml('<html><body><p>No Permission</p></body></html>'),
        isNull,
      );
      expect(extractNewsArticleHtml(''), isNull);
    });
  });

  group('normalizeNewsUrl', () {
    test('neu.edu.cn 主机 http 升级 https，graduate 保持 http', () {
      expect(
        normalizeNewsUrl('http://aao.neu.edu.cn/a'),
        'https://aao.neu.edu.cn/a',
      );
      expect(
        normalizeNewsUrl('http://xsc.neu.edu.cn:8080/a?b=1'),
        'https://xsc.neu.edu.cn:8080/a?b=1',
      );
      expect(
        normalizeNewsUrl('http://www.graduate.neu.edu.cn/a'),
        'http://www.graduate.neu.edu.cn/a',
      );
      expect(
        normalizeNewsUrl('https://cos.neu.edu.cn/a'),
        'https://cos.neu.edu.cn/a',
      );
      expect(
        normalizeNewsUrl('http://example.com/a'),
        'http://example.com/a',
      );
      expect(
        normalizeNewsUrl('http://neu.edu.cn/a'),
        'https://neu.edu.cn/a',
      );
      expect(normalizeNewsUrl(''), '');
    });
  });

  group('newsHtmlToText', () {
    test('按段落换行拼接纯文本', () {
      const html = '<p>甲</p><div>乙</div><li>丙</li>';
      expect(newsHtmlToText(html), '甲\n乙\n丙');
    });
  });
}
