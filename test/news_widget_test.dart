import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/models/news_models.dart';
import 'package:neu_better_pro/core/network/news_client.dart';
import 'package:neu_better_pro/features/home/home_card_layout.dart';
import 'package:neu_better_pro/features/home/widgets/home_feed_card.dart';
import 'package:neu_better_pro/features/home/widgets/news_card.dart';
import 'package:neu_better_pro/features/news/news_detail_page.dart';
import 'package:neu_better_pro/features/news/news_sections_page.dart';

void main() {
  testWidgets('板块选择：校内通知必选且不可关闭，选板块后返回', (tester) async {
    const sections = <NewsSection>[
      NewsSection(
        id: NewsPrefs.internalNoticeId,
        name: '校内通知',
        group: '新闻资讯',
      ),
      NewsSection(id: 'c1', name: '东大要闻', group: '新闻资讯'),
      NewsSection(id: 'c2', name: '媒体东大', group: '新闻资讯'),
      NewsSection(id: 'c3', name: '通知公告', group: '通知公告'),
    ];
    List<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<List<String>>(
                    MaterialPageRoute<List<String>>(
                      builder: (_) => const NewsSectionsPage(
                        sections: sections,
                        initialSelected: <String>[NewsPrefs.internalNoticeId],
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 校内通知与其它板块同列表，默认选中且不可取消。
    expect(find.text('校内通知'), findsOneWidget);
    final lockedTile = tester.widget<CheckboxListTile>(
      find.byKey(
        ValueKey('news-section-${NewsPrefs.internalNoticeId}'),
      ),
    );
    expect(lockedTile.value, isTrue);
    expect(lockedTile.onChanged, isNull);

    // 选中一个板块。
    await tester.tap(find.byKey(const ValueKey('news-section-c1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('news-sections-done')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result, contains(NewsPrefs.internalNoticeId));
    expect(result, contains('c1'));
    expect(result, isNot(contains('c2')));
  });

  testWidgets('新闻详情渲染标题与正文段落', (tester) async {
    const item = NewsItem(
      id: 'n1',
      title: '列表标题',
      desc: '',
      picurls: <String>[],
      publishTime: '2026-11-16',
      cname: '校内通知',
      author: '办公室',
      reader: 3,
      hasRead: false,
      url: '',
      cid: 'c1',
    );
    const detail = NewsDetail(
      id: 'n1',
      title: '详情大标题',
      contentHtml: '<p>正文第一段</p><p>第二段</p>',
      publishTime: '2026-11-16 10:10',
      author: '办公室',
      cname: '校内通知',
      picurls: <String>[],
      url: '',
      attachments: <String>[],
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: NewsDetailPage(item: item, initialDetail: detail),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('详情大标题'), findsOneWidget);
    expect(find.text('正文第一段'), findsOneWidget);
    expect(find.text('第二段'), findsOneWidget);
  });

  testWidgets('首页新闻卡：2×2 显示两条标题与摘要，不显示来源小字', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 150,
              height: 150,
              child: NewsCard(
                size: HomeCardSize.s2x2,
                unread: 8,
                latest: _sampleNewsItems,
                onOpen: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未读 8 条'), findsNothing);
    expect(find.text('新闻标题一'), findsOneWidget);
    expect(find.text('新闻标题二'), findsOneWidget);
    expect(find.text('摘要一'), findsOneWidget);
    expect(find.text('摘要二'), findsOneWidget);
    expect(find.textContaining('校内通知'), findsNothing);
    expect(find.textContaining('东大要闻'), findsNothing);
    expect(find.byKey(const ValueKey('feed-unread-新闻标题一')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-unread-新闻标题二')), findsNothing);
  });

  testWidgets('首页新闻卡：2×4 显示两条标题与摘要，空态显示暂无新闻', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 160,
              child: NewsCard(
                size: HomeCardSize.s2x4,
                unread: 1,
                latest: _sampleNewsItems,
                onOpen: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新闻标题一'), findsOneWidget);
    expect(find.text('新闻标题二'), findsOneWidget);
    expect(find.text('摘要一'), findsOneWidget);
    expect(find.text('摘要二'), findsOneWidget);
    expect(find.textContaining('校内通知'), findsNothing);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 150,
              height: 150,
              child: NewsCard(
                size: HomeCardSize.s2x2,
                unread: 0,
                latest: <NewsItem>[],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无新闻'), findsOneWidget);
  });

  testWidgets('首页新闻卡：摘要压成单行，空摘要不显示第二行且不回退来源', (tester) async {
    const items = <NewsItem>[
      NewsItem(
        id: 'e1',
        title: '无摘要新闻',
        desc: ' \n\t ',
        picurls: <String>[],
        publishTime: '2026-11-16',
        cname: '校内通知',
        author: '',
        reader: 0,
        hasRead: false,
        url: '',
        cid: 'c1',
      ),
      NewsItem(
        id: 'e2',
        title: '有摘要新闻',
        desc: '  摘要\n  内容\t续写  ',
        picurls: <String>[],
        publishTime: '2026-11-15',
        cname: '东大要闻',
        author: '',
        reader: 0,
        hasRead: false,
        url: '',
        cid: 'c1',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 150,
              height: 150,
              child: NewsCard(
                size: HomeCardSize.s2x2,
                unread: 0,
                latest: items,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无摘要新闻'), findsOneWidget);
    expect(find.text('有摘要新闻'), findsOneWidget);
    expect(find.text('摘要 内容 续写'), findsOneWidget);
    expect(find.textContaining('校内通知'), findsNothing);
    expect(find.textContaining('东大要闻'), findsNothing);
    final rows = find.byType(HomeFeedRow);
    expect(rows, findsNWidgets(2));
    expect(
      find.descendant(of: rows.at(0), matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rows.at(1), matching: find.byType(Text)),
      findsNWidgets(2),
    );
  });

  testWidgets('新闻详情渲染 PDF 与视频卡片并可点击打开', (tester) async {
    final opened = <String>[];
    final client = _FakeNewsClient();
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(id: 'n2', url: 'https://aao.neu.edu.cn/x'),
          initialDetail: _detail(
            id: 'n2',
            title: 'PDF 新闻',
            contentHtml:
                '<p><div pdfsrc="/_upload/article/files/a.pdf" '
                'class="wp_pdf_player"></div></p>'
                '<p class="vsbcontent_video"><video '
                'vsburl="https://neunews.neu.edu.cn/v.mp4" '
                'src="https://neunews.neu.edu.cn/v.mp4"></video></p>',
            url: 'https://aao.neu.edu.cn/x',
          ),
          client: client,
          openUrl: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('news-pdf-card')), findsOneWidget);
    expect(find.byKey(const Key('news-media-card')), findsOneWidget);
    expect(find.text('a.pdf'), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);

    await tester.tap(find.byKey(const Key('news-pdf-card')));
    await tester.pumpAndSettle();
    expect(opened, <String>[
      'https://aao.neu.edu.cn/_upload/article/files/a.pdf',
    ]);

    await tester.tap(find.byKey(const Key('news-media-card')));
    await tester.pumpAndSettle();
    expect(opened.last, 'https://neunews.neu.edu.cn/v.mp4');
  });

  testWidgets('新闻详情正文链接可点击打开解析后的绝对地址', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(url: 'https://cos.neu.edu.cn/2026/0301/page.htm'),
          initialDetail: _detail(
            contentHtml: '<p>详见<a href="/_upload/a.pdf">附件链接</a></p>',
            url: 'https://cos.neu.edu.cn/2026/0301/page.htm',
          ),
          client: _FakeNewsClient(),
          openUrl: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('详见附件链接'), findsOneWidget);

    await tester.tapOnText(find.textRange.ofSubstring('附件链接'));
    await tester.pumpAndSettle();
    expect(opened, <String>['https://cos.neu.edu.cn/_upload/a.pdf']);
  });

  testWidgets('正文为空时自动抓取外部原文并渲染', (tester) async {
    final client = _FakeNewsClient(
      article: const NewsExternalArticle(
        html: '<p>外部正文内容</p>',
        finalUrl: 'https://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(url: 'http://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm'),
          initialDetail: _detail(
            url: 'http://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm',
          ),
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('外部正文内容'), findsOneWidget);
    expect(client.fetchedUrls, <String>[
      'https://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm',
    ]);
  });

  testWidgets('外部原文抓取失败显示兜底，可打开原文与重试', (tester) async {
    final opened = <String>[];
    final client = _FakeNewsClient();
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(url: 'http://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm'),
          initialDetail: _detail(
            url: 'http://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm',
          ),
          client: client,
          openUrl: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('该新闻正文需在原网页查看'), findsOneWidget);
    expect(find.byKey(const Key('news-open-external')), findsOneWidget);
    expect(find.byKey(const Key('news-retry-external')), findsOneWidget);
    expect(client.fetchedUrls, hasLength(1));

    await tester.tap(find.byKey(const Key('news-open-external')));
    await tester.pumpAndSettle();
    expect(opened, <String>[
      'https://xsc.neu.edu.cn/2026/0423/c9288a452951/page.htm',
    ]);

    await tester.tap(find.byKey(const Key('news-retry-external')));
    await tester.pumpAndSettle();
    expect(client.fetchedUrls, hasLength(2));
  });

  testWidgets('新闻详情图片全宽展示并可点击进入全屏缩放查看', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(url: 'https://aao.neu.edu.cn/x'),
          initialDetail: _detail(
            contentHtml: '<p><img src="/_upload/a.jpg"></p>',
            url: 'https://aao.neu.edu.cn/x',
          ),
          client: _FakeNewsClient(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final imageFinder = find.byKey(const Key('news-image'));
    expect(imageFinder, findsOneWidget);
    final image = tester.widget<Image>(
      find.descendant(of: imageFinder, matching: find.byType(Image)),
    );
    expect(image.fit, BoxFit.fitWidth);
    expect(image.width, double.infinity);

    await tester.tap(imageFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('news-image-viewer')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('详情加载失败且存在原文地址时仍可打开原文', (tester) async {
    final opened = <String>[];
    final client = _FakeNewsClient(detailError: const NewsException('boom'));
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(url: 'https://aao.neu.edu.cn/x'),
          client: client,
          openUrl: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('详情加载失败'), findsOneWidget);
    expect(find.byKey(const Key('news-open-original-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('news-open-original-error')));
    await tester.pumpAndSettle();
    expect(opened, <String>['https://aao.neu.edu.cn/x']);
  });

  testWidgets('相对 detail.url 按栏目 baseUrl 解析原文地址', (tester) async {
    final opened = <String>[];
    final client = _FakeNewsClient();
    await tester.pumpWidget(
      MaterialApp(
        home: NewsDetailPage(
          item: _item(cid: 'graduate'),
          initialDetail: _detail(
            contentHtml: '<p>已有正文</p>',
            url: '/_s238/2026/0301/c9469a450457/page.psp',
          ),
          client: client,
          baseUrl: 'http://www.graduate.neu.edu.cn',
          openUrl: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('news-open-original')));
    await tester.pumpAndSettle();
    expect(opened, <String>[
      'http://www.graduate.neu.edu.cn/_s238/2026/0301/c9469a450457/page.psp',
    ]);
  });
}

const List<NewsItem> _sampleNewsItems = <NewsItem>[
  NewsItem(
    id: 'n1',
    title: '新闻标题一',
    desc: '摘要一',
    picurls: <String>[],
    publishTime: '2026-11-16',
    cname: '东大要闻',
    author: '',
    reader: 0,
    hasRead: false,
    url: '',
    cid: 'c1',
  ),
  NewsItem(
    id: 'n2',
    title: '新闻标题二',
    desc: '摘要二',
    picurls: <String>[],
    publishTime: '2026-11-15',
    cname: '东大要闻',
    author: '',
    reader: 0,
    hasRead: true,
    url: '',
    cid: 'c1',
  ),
];

NewsItem _item({String id = 'n1', String url = '', String cid = 'c1'}) =>
    NewsItem(
      id: id,
      title: '列表标题',
      desc: '',
      picurls: const <String>[],
      publishTime: '2026-11-16',
      cname: '校内通知',
      author: '',
      reader: 0,
      hasRead: false,
      url: url,
      cid: cid,
    );

NewsDetail _detail({
  String id = 'n1',
  String title = '详情大标题',
  String contentHtml = '',
  String url = '',
  List<String> attachments = const <String>[],
}) => NewsDetail(
  id: id,
  title: title,
  contentHtml: contentHtml,
  publishTime: '2026-11-16 10:10',
  author: '',
  cname: '校内通知',
  picurls: const <String>[],
  url: url,
  attachments: attachments,
);

class _FakeNewsClient extends NewsClient {
  _FakeNewsClient({this.article, this.detailError});

  final NewsExternalArticle? article;
  final Object? detailError;
  final List<String> fetchedUrls = <String>[];

  @override
  Future<NewsDetail> detail(String id) async {
    final error = detailError;
    if (error != null) throw error;
    throw const NewsException('未配置详情');
  }

  @override
  Future<NewsExternalArticle?> fetchExternalArticle(String url) async {
    fetchedUrls.add(url);
    return article;
  }

  @override
  Future<void> markRead(String id) async {}
}
