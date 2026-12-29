import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/network/mail_client.dart';
import 'package:neu_better_pro/features/mail/mail_detail_page.dart';
import 'package:neu_better_pro/features/mail/mail_html_body.dart';

class _FakeMailClient extends MailClient {
  _FakeMailClient(this._handler)
    : super(const CoremailSession(sid: 'sid', cookieHeader: ''));

  final Future<MailDetail> Function(String mid) _handler;

  @override
  Future<MailDetail> read(String mid) => _handler(mid);

  @override
  Future<bool> markRead(String mid) async => true;
}

MailSummary _summary({bool read = false}) => MailSummary(
  id: 'mid-1',
  subject: '关于期末考试安排的通知',
  from: '"教务处" <jwc@neu.edu.cn>',
  to: '20240001@stumail.neu.edu.cn',
  receivedDate: DateTime(2026, 12, 29, 10, 30),
  read: read,
  hasAttachment: true,
);

final _session = AuthSession(
  studentId: '20240001',
  cookies: const {},
  createdAt: DateTime(2026, 12, 29),
);

Future<void> _pumpDetail(
  WidgetTester tester,
  MailClient client, {
  Size size = const Size(400, 840),
  void Function(String url)? onOpenUrl,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light,
        home: MailDetailPage(
          client: client,
          session: _session,
          summary: _summary(),
          onBack: () {},
          onOpenUrl: onOpenUrl,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('HTML 邮件正常显示主题、发件人、附件与富文本正文，窄屏不溢出', (tester) async {
    final client = _FakeMailClient((_) async {
      return const MailDetail(
        subject: '关于期末考试安排的通知',
        from: '"教务处" <jwc@neu.edu.cn>',
        to: '20240001@stumail.neu.edu.cn',
        date: null,
        isHtml: true,
        body: '<p>各位同学：</p><p>考试安排如下，请查看<a href="https://neu.edu.cn/notice">详细通知</a>。</p>',
        attachments: [
          MailAttachment(
            name: '2026-2027学年秋季学期期末考试安排表（超长文件名测试版本）.pdf',
            size: 204800,
            partId: 'part-1',
          ),
        ],
      );
    });
    await _pumpDetail(tester, client, size: const Size(360, 800));

    expect(tester.takeException(), isNull);
    expect(find.text('邮件详情'), findsOneWidget);
    expect(find.text('关于期末考试安排的通知'), findsOneWidget);
    expect(find.text('教务处'), findsOneWidget);
    expect(find.text('附件'), findsOneWidget);
    expect(find.byType(MailHtmlBody), findsOneWidget);
    expect(find.textContaining('200.0 KB'), findsOneWidget);
    expect(find.text('邮件详情'), findsOneWidget);
  });

  testWidgets('正文链接可点击回调', (tester) async {
    final client = _FakeMailClient((_) async {
      return const MailDetail(
        subject: '测试',
        from: 'a@neu.edu.cn',
        to: 'b@neu.edu.cn',
        date: null,
        isHtml: true,
        body: '<p><a href="https://example.com/doc">https://example.com/doc</a></p>',
        attachments: [],
      );
    });
    String? opened;
    await _pumpDetail(tester, client, onOpenUrl: (url) => opened = url);
    expect(tester.takeException(), isNull);
    final linkFinder = find.textContaining('example.com', findRichText: true);
    await tester.tapAt(tester.getTopLeft(linkFinder) + const Offset(8, 10));
    expect(opened, 'https://example.com/doc');
  });

  testWidgets('正文加载失败时显示错误卡片并可重试成功', (tester) async {
    var calls = 0;
    final client = _FakeMailClient((_) async {
      calls++;
      if (calls == 1) throw Exception('模拟网络断开');
      return const MailDetail(
        subject: '重试成功主题',
        from: 'a@neu.edu.cn',
        to: 'b@neu.edu.cn',
        date: null,
        body: '纯文本正文第一行\n第二行',
        attachments: [],
      );
    });
    await _pumpDetail(tester, client);
    expect(find.text('正文加载失败'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('正文加载失败'), findsNothing);
    expect(find.text('重试成功主题'), findsOneWidget);
    expect(find.textContaining('纯文本正文第一行'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无正文但有附件时给出明确提示', (tester) async {
    final client = _FakeMailClient((_) async {
      return const MailDetail(
        subject: '仅附件',
        from: 'a@neu.edu.cn',
        to: 'b@neu.edu.cn',
        date: null,
        body: '',
        attachments: [
          MailAttachment(name: 'data.zip', size: 1024, partId: 'p1'),
        ],
      );
    });
    await _pumpDetail(tester, client);
    expect(find.text('这封邮件没有文字正文，请查看上方附件'), findsOneWidget);
    expect(find.text('data.zip'), findsOneWidget);
  });
}
