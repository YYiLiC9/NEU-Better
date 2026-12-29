import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/network/mail_client.dart';
import 'package:neu_better_pro/features/mail/mail_feed.dart';
import 'package:neu_better_pro/features/mail/mail_page.dart';

final _session = AuthSession(
  studentId: '20240001',
  cookies: const {},
  createdAt: DateTime(2026, 12, 29),
);

MailSummary _item(
  String id,
  String subject, {
  bool read = false,
  bool att = false,
}) {
  return MailSummary(
    id: id,
    subject: subject,
    from: '"信息化建设办公室" <support@neu.edu.cn>',
    to: '20240001@stumail.neu.edu.cn',
    receivedDate: DateTime(2026, 12, 29, 9, 15),
    read: read,
    hasAttachment: att,
  );
}

class _FakeMailFeed extends MailFeed {
  _FakeMailFeed(this.onRefresh)
    : super(_session, credentials: const SecureCredentialStore());

  final Future<List<MailSummary>> Function() onRefresh;
  final Set<String> marked = <String>{};

  @override
  Future<(MailClient, List<MailSummary>)> refresh() async {
    final items = await onRefresh();
    return (_DummyClient(), items);
  }

  @override
  void markRead(String id) => marked.add(id);

  @override
  bool get active => true;
}

class _DummyClient extends MailClient {
  _DummyClient() : super(const CoremailSession(sid: 's', cookieHeader: ''));

  @override
  Future<bool> markRead(String mid) async => true;

  @override
  Future<MailDetail> read(String mid) async => const MailDetail(
    subject: '测试详情',
    from: 'a@neu.edu.cn',
    to: 'b@neu.edu.cn',
    date: null,
    body: '正文',
    attachments: [],
  );
}

Future<void> _pumpMailPage(WidgetTester tester, MailFeed feed) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light,
        home: MailPage(session: _session, feed: feed, onBack: () {}),
      ),
    ),
  );
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 80)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('邮件主页窄屏不溢出，支持全部/未读筛选与本地置已读', (tester) async {
    final feed = _FakeMailFeed(() async {
      return [
        _item('1', '关于 2026 年寒假安排及值班值守工作的通知'),
        _item('2', '您的校园网流量账单已出（本月详单附后请查收）', att: true),
        _item('3', '已读邮件：图书馆借阅提醒', read: true),
      ];
    });
    await _pumpMailPage(tester, feed);

    expect(tester.takeException(), isNull);
    expect(find.text('邮件'), findsOneWidget);

    expect(find.text('未读 2'), findsOneWidget);

    await tester.tap(find.text('未读 2'));
    await tester.pump();
    expect(find.text('已读邮件：图书馆借阅提醒'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('全部 3'));
    await tester.pump();
    expect(find.text('已读邮件：图书馆借阅提醒'), findsOneWidget);

    await tester.tap(find.text('关于 2026 年寒假安排及值班值守工作的通知'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(feed.marked, contains('1'));
  });

  testWidgets('有缓存列表时刷新失败显示轻提示而不清屏', (tester) async {
    var shouldFail = false;
    final feed = _FakeMailFeed(() async {
      if (shouldFail) throw Exception('网络超时');
      return [_item('1', '缓存邮件标题', read: true)];
    });
    await _pumpMailPage(tester, feed);
    expect(find.text('缓存邮件标题'), findsOneWidget);

    shouldFail = true;
    await tester.tap(find.byTooltip('刷新收件箱'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('缓存邮件标题'), findsOneWidget);
    expect(find.text('刷新失败，当前显示缓存邮件 · 点击重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
