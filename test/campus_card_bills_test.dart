import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/models/campus_card_bill_models.dart';
import 'package:neu_better_pro/core/network/ecard_bill_client.dart';
import 'package:neu_better_pro/core/network/neu_webvpn_client.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/dorm/campus_card_bill_cache.dart';
import 'package:neu_better_pro/features/dorm/campus_card_bills_page.dart';
import 'package:neu_better_pro/features/dorm/dorm_page.dart';

class _SignedIn extends AuthController {
  @override
  AuthState build() => AuthAuthenticated(
    AuthSession(
      studentId: '20260088',
      displayName: '账单测试',
      cookies: const {
        'pass.neu.edu.cn': 'CASTGC=TGT-test',
        'webvpn.neu.edu.cn': 'wengine_vpn_ticket=abc',
      },
      createdAt: DateTime.utc(2026, 12, 27),
      source: 'cas',
    ),
  );
}

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

ResponseBody _html(String body, {int status = 200, Map<String, List<String>>? headers}) {
  return ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      ...?headers,
    },
  );
}

class _FakeBillsClient extends EcardBillClient {
  _FakeBillsClient(super.session, this.data);

  final CampusCardMonthBills data;

  @override
  Future<CampusCardMonthBills> fetchMonth({
    required int year,
    required int month,
  }) async => data;
}

const _sampleBaseInfoHtml = '''
<html><body>
  <input id="ContentPlaceHolder1_txtOddFare" value="128.50" />
  <input id="ContentPlaceHolder1_txtSpecialOddFare" value="10.00" />
  <input id="ContentPlaceHolder1_txtStatus" value="正常" />
</body></html>
''';

const _samplePage1Html = '''
<html><body>
  <input type="hidden" name="__VIEWSTATE" value="VS1" />
  <input type="hidden" name="__EVENTVALIDATION" value="EV1" />
  <table>
    <tr><td>2026/12/27 08:10:00</td><td>2026/12/27 08:10:00</td><td>0.00</td><td>0.00</td><td>0.00</td><td></td><td></td><td>物联网采集工作站</td></tr>
    <tr><td>2026/12/27 11:45:12</td><td>餐费支出</td><td>16.20</td><td>0.00</td><td>128.50</td><td></td><td></td><td>浑南食堂一楼84#</td></tr>
    <tr><td>2026/12/26 18:20:00</td><td>银行卡充值</td><td>100.00</td><td>0.00</td><td>144.70</td><td></td><td></td><td>支付宝圈存</td></tr>
  </table>
  <div id="ContentPlaceHolder1_AspNetPager1">
    <a href="javascript:__doPostBack('ctl00\$ContentPlaceHolder1\$AspNetPager1','2')">2</a>
  </div>
</body></html>
''';

const _samplePage2Html = '''
<html><body>
  <input type="hidden" name="__VIEWSTATE" value="VS2" />
  <table>
    <tr><td>2026/12/25 20:00:00</td><td>淋浴消费</td><td>3.50</td><td>0.00</td><td>44.70</td><td></td><td></td><td>浑南5舍浴室</td></tr>
    <tr><td>2026/12/27 11:45:12</td><td>餐费支出</td><td>16.20</td><td>0.00</td><td>128.50</td><td></td><td></td><td>浑南食堂一楼84#</td></tr>
  </table>
  <div id="ContentPlaceHolder1_AspNetPager1"></div>
</body></html>
''';

const _sampleSsoFormHtml = '''
<html><body>
  <form action="SSOLogin.aspx">
    <input type="hidden" name="username" value="20260088" />
    <input type="hidden" name="timestamp" value="1700000000" />
    <input type="hidden" name="auid" value="abc123" />
  </form>
</body></html>
''';

void main() {
  group('EcardBillParser', () {
    test('parses baseinfo, skips junk rows, classifies bills, and detects AspNetPager', () {
      final overview = EcardBillParser.parseAccountOverview(
        _sampleBaseInfoHtml,
        viaWebVpn: true,
      );
      expect(overview.balance, 128.50);
      expect(overview.subsidy, 10.00);
      expect(overview.status, '正常');
      expect(overview.viaWebVpn, isTrue);

      final sso = EcardBillParser.extractSsoLoginForm(_sampleSsoFormHtml);
      expect(sso?['username'], '20260088');
      expect(sso?['auid'], 'abc123');

      final p1 = EcardBillParser.parseBillTable(_samplePage1Html);
      expect(p1, hasLength(2));
      expect(p1.first.station, '浑南食堂一楼84#');
      expect(p1.first.amount, closeTo(-16.20, 0.001));
      expect(p1.first.category, CampusCardBillCategory.dining);
      expect(p1.last.amount, closeTo(100.00, 0.001));
      expect(p1.last.category, CampusCardBillCategory.recharge);

      expect(EcardBillParser.hasNextPage(_samplePage1Html, 2), isTrue);
      expect(EcardBillParser.hasNextPage(_samplePage1Html, 3), isFalse);
      expect(EcardBillParser.hasNextPage(_samplePage2Html, 3), isFalse);
    });
  });

  group('EcardBillClient', () {
    test('falls back to WebVPN on direct timeout and merges paginated bills', () async {
      final directDio = Dio(BaseOptions(responseType: ResponseType.plain))
        ..httpClientAdapter = _FakeHttpAdapter((options) async {
          throw DioException.connectionTimeout(
            timeout: const Duration(seconds: 5),
            requestOptions: options,
          );
        });

      final vpnPaths = <String>[];
      final vpnDio = Dio(
        BaseOptions(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          vpnPaths.add(options.uri.toString());
          if (options.uri.host == 'pass.neu.edu.cn') {
            final service = options.uri.queryParameters['service'] ?? '';
            if (service.contains('webvpn.neu.edu.cn/login')) {
              return _html(
                '',
                status: 302,
                headers: {
                  'location': [
                    'https://webvpn.neu.edu.cn/login?cas_login=true&ticket=ST-1',
                  ],
                  'set-cookie': ['wengine_vpn_ticket=abc; Path=/'],
                },
              );
            }
            return _html(_sampleSsoFormHtml);
          }
          if (options.uri.host == 'webvpn.neu.edu.cn' &&
              options.uri.path == '/login') {
            return _html('<html>webvpn ok</html>');
          }
          if (options.uri.path.endsWith('/SSOLogin.aspx')) {
            return _html('<html>ok</html>');
          }
          if (options.uri.path.endsWith('/baseinfo.aspx')) {
            return _html(_sampleBaseInfoHtml);
          }
          if (options.uri.path.endsWith('/ConsumeInfo.aspx')) {
            if (options.method == 'GET') {
              return _html(
                '<input type="hidden" name="__VIEWSTATE" value="VS0" />',
              );
            }
            final body = options.data is Map
                ? (options.data as Map).entries
                      .map((e) => '${e.key}=${e.value}')
                      .join('&')
                : (options.data?.toString() ?? '');
            if (body.contains('__EVENTARGUMENT=2')) {
              return _html(_samplePage2Html);
            }
            return _html(_samplePage1Html);
          }
          return _html('not found', status: 404);
        });

      final session = AuthSession(
        studentId: '20260088',
        displayName: '测试',
        cookies: const {
          'pass.neu.edu.cn': 'CASTGC=TGT-test',
          'webvpn.neu.edu.cn': 'wengine_vpn_ticket=abc',
        },
        createdAt: DateTime.utc(2026, 12, 27),
        source: 'cas',
      );
      final client = EcardBillClient(
        session,
        directDio: directDio,
        vpnDio: vpnDio,
        webVpnSession: NeuWebVpnSession(dio: vpnDio),
        now: () => DateTime(2026, 12, 27, 12),
      );
      final result = await client.fetchMonth(year: 2026, month: 12);
      expect(result.viaWebVpn, isTrue);
      expect(result.accountOverview?.balance, 128.50);
      expect(result.bills, hasLength(3)); // 去重掉重复的 16.20
      expect(result.totalExpense, closeTo(19.70, 0.001));
      expect(result.totalIncome, closeTo(100.00, 0.001));
      expect(
        vpnPaths.any((p) => p.startsWith('https://webvpn.neu.edu.cn/http/')),
        isTrue,
      );
    });
  });

  group('CampusCardBillCache', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('neu_card_bills_test_');
      AccountScope.setStorageRootForTest(tmp.path);
    });

    tearDown(() async {
      AccountScope.setStorageRootForTest(null);
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('persists monthly bills, guards against empty pull, and clears per account', () async {
      final cache = CampusCardBillCache();
      final bills = CampusCardMonthBills(
        year: 2026,
        month: 12,
        fetchedAt: DateTime(2026, 12, 27, 12),
        bills: [
          CampusCardBill(
            id: 'b1',
            time: DateTime(2026, 12, 27, 11, 30),
            subject: '餐费支出',
            amount: -12.5,
            balanceAfter: 100,
            station: '浑南食堂一楼',
            category: CampusCardBillCategory.dining,
          ),
        ],
      );
      expect(await cache.save('20260088', bills), isTrue);

      final emptyIncoming = CampusCardMonthBills(
        year: 2026,
        month: 12,
        fetchedAt: DateTime(2026, 12, 27, 12, 5),
        bills: const [],
      );
      expect(await cache.save('20260088', emptyIncoming), isFalse);

      final reloaded = await CampusCardBillCache().loadFor('20260088', 2026, 12);
      expect(reloaded?.bills, hasLength(1));
      expect(reloaded?.bills.first.station, '浑南食堂一楼');

      expect(await CampusCardBillCache().loadFor('20260099', 2026, 12), isNull);

      await cache.clearForAccount('20260088');
      expect(await CampusCardBillCache().loadFor('20260088', 2026, 12), isNull);
    });
  });

  group('CampusCardBillsPage and DormPowerPage entry', () {
    final sampleMonth = CampusCardMonthBills(
      year: 2026,
      month: 12,
      fetchedAt: DateTime(2026, 12, 27, 12),
      viaWebVpn: true,
      accountOverview: const CampusCardAccountOverview(
        balance: 128.50,
        subsidy: 12.00,
        status: '正常',
        viaWebVpn: true,
      ),
      bills: [
        CampusCardBill(
          id: 'b1',
          time: DateTime(2026, 12, 27, 11, 45),
          subject: '餐费支出',
          amount: -16.20,
          balanceAfter: 128.50,
          station: '浑南食堂一楼84#',
          category: CampusCardBillCategory.dining,
        ),
        CampusCardBill(
          id: 'b2',
          time: DateTime(2026, 12, 26, 20, 10),
          subject: '淋浴消费',
          amount: -3.50,
          balanceAfter: 144.70,
          station: '浑南5舍浴室',
          category: CampusCardBillCategory.utility,
        ),
        CampusCardBill(
          id: 'b3',
          time: DateTime(2026, 12, 26, 10, 00),
          subject: '支付宝充值',
          amount: 100.00,
          balanceAfter: 148.20,
          station: '圈存机',
          category: CampusCardBillCategory.recharge,
        ),
      ],
    );

    testWidgets(
      'renders summary, filters by category and search on desktop and mobile',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);

        AppColors.setDesktop(false);
        final memoryCache = CampusCardBillCache(persistToDisk: false);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [authControllerProvider.overrideWith(_SignedIn.new)],
            child: MaterialApp(
              home: CampusCardBillsPage(
                clientFactory: (session) =>
                    _FakeBillsClient(session, sampleMonth),
                billCache: memoryCache,
                now: () => DateTime(2026, 12, 27, 12),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('校园卡账单'), findsOneWidget);
        expect(find.text('¥ 128.50'), findsOneWidget);
        expect(find.text('补助 ¥12.00'), findsOneWidget);
        expect(find.text('WebVPN'), findsOneWidget);
        expect(find.text('浑南食堂一楼84#'), findsOneWidget);
        expect(find.text('浑南5舍浴室'), findsOneWidget);

        await tester.tap(find.textContaining('淋浴水电'));
        await tester.pumpAndSettle();
        expect(find.text('浑南5舍浴室'), findsOneWidget);
        expect(find.text('浑南食堂一楼84#'), findsNothing);

        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '食堂');
        await tester.pumpAndSettle();
        expect(find.text('浑南食堂一楼84#'), findsOneWidget);
        expect(find.text('浑南5舍浴室'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.windows,
      }),
    );

    testWidgets(
      'DormPowerPage campus card row invokes onOpenCardBills callback',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);

        var opened = false;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [authControllerProvider.overrideWith(_SignedIn.new)],
            child: MaterialApp(
              home: Scaffold(
                body: DormPowerPage(
                  embedded: true,
                  onOpenCardBills: () => opened = true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('校园卡余额'));
        await tester.pump(const Duration(seconds: 1));
        expect(opened, isTrue);
        expect(jsonDecode(jsonEncode(sampleMonth.toJson())), isA<Map>());
      },
    );
  });
}
