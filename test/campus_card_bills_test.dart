import 'dart:async';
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
    bool forceOverview = false,
  }) async => data;
}

class _CountingBillsClient extends EcardBillClient {
  _CountingBillsClient(super.session, this.handler);

  final Future<CampusCardMonthBills> Function(int year, int month, bool forceOverview)
  handler;
  final List<String> calls = <String>[];

  @override
  Future<CampusCardMonthBills> fetchMonth({
    required int year,
    required int month,
    bool forceOverview = false,
  }) {
    calls.add('$year-$month');
    return handler(year, month, forceOverview);
  }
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
    <input type="hidden" name="__VIEWSTATE" value="LEAKED_VS" />
    <input type="hidden" name="__EVENTVALIDATION" value="LEAKED_EV" />
    <input type="hidden" name="username" value="20260088" />
    <input type="hidden" value="1700000000" name="timestamp" />
    <input type="hidden" name="auid" value="abc123" />
  </form>
</body></html>
''';

const _sampleSpanBaseInfoHtml = '''
<html><body>
  <span id="ContentPlaceHolder1_txtOddFare">128.50</span>
  <span id="ContentPlaceHolder1_txtSpecialOddFare">8.00</span>
  <span id="ContentPlaceHolder1_txtStatus">正常</span>
</body></html>
''';

const _gbkSampleBytes = <int>[
  0xB2, 0xCD, 0xB7, 0xD1, 0xD6, 0xA7, 0xB3, 0xF6, 0x20,
  0xBB, 0xEB, 0xC4, 0xCF, 0xCA, 0xB3, 0xCC, 0xC3, 0x20,
  0xD5, 0xFD, 0xB3, 0xA3,
];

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

      final spanOverview = EcardBillParser.parseAccountOverview(
        _sampleSpanBaseInfoHtml,
        viaWebVpn: false,
      );
      expect(spanOverview.balance, 128.50);
      expect(spanOverview.subsidy, 8.00);
      expect(spanOverview.status, '正常');

      final sso = EcardBillParser.extractSsoLoginForm(_sampleSsoFormHtml);
      expect(sso, {
        'username': '20260088',
        'timestamp': '1700000000',
        'auid': 'abc123',
      });
      expect(sso?.containsKey('__VIEWSTATE'), isFalse);

      expect(
        EcardBillParser.decodeHtmlBytes(
          _gbkSampleBytes,
          contentType: 'text/html; charset=gb2312',
        ),
        '餐费支出 浑南食堂 正常',
      );
      expect(
        EcardBillParser.decodeHtmlBytes(_gbkSampleBytes),
        '餐费支出 浑南食堂 正常',
      );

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
    test('falls back to WebVPN on direct HTTP 500, keeps raw CAS service, strips VIEWSTATE on SSOLogin, follows 302, and merges bills', () async {
      final directDio = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          return _html('Internal Server Error', status: 500);
        });

      final vpnPaths = <String>[];
      var ssoPostBody = '';
      var followedHomeAfterSso = false;
      String? seenCardCasService;
      final vpnDio = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          vpnPaths.add('${options.method} ${options.uri}');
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
            seenCardCasService = service;
            return _html(
              '',
              status: 302,
              headers: {
                'location': [
                  'http://ecard.neu.edu.cn/selflogin/login.aspx?ticket=ST-ecard',
                ],
              },
            );
          }
          if (options.uri.host == 'webvpn.neu.edu.cn' &&
              options.uri.path == '/login') {
            return _html('<html>webvpn ok</html>');
          }
          if (options.uri.path.endsWith('/selflogin/login.aspx')) {
            return _html(_sampleSsoFormHtml);
          }
          if (options.uri.path.endsWith('/SSOLogin.aspx')) {
            ssoPostBody = options.data is Map
                ? (options.data as Map).entries
                      .map((e) => '${e.key}=${e.value}')
                      .join('&')
                : (options.data?.toString() ?? '');
            return _html(
              '',
              status: 302,
              headers: {
                'location': ['User/Home.aspx'],
              },
            );
          }
          if (options.uri.path.endsWith('/User/Home.aspx')) {
            followedHomeAfterSso = true;
            return _html('<html>home ok</html>');
          }
          if (options.uri.path.endsWith('/baseinfo.aspx')) {
            return _html(_sampleSpanBaseInfoHtml);
          }
          if (options.uri.path.endsWith('/ConsumeInfo.aspx')) {
            if (options.method == 'GET') {
              return _html(
                '<input type="hidden" name="__VIEWSTATE" value="VS0" />'
                '<input type="submit" name="ctl00\$ContentPlaceHolder1\$btnSearch" value="查询账单" />',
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
      expect(seenCardCasService, EcardBillClient.serviceCard);
      expect(ssoPostBody, isNot(contains('__VIEWSTATE')));
      expect(ssoPostBody, contains('username=20260088'));
      expect(ssoPostBody, contains('timestamp=1700000000'));
      expect(ssoPostBody, contains('auid=abc123'));
      expect(followedHomeAfterSso, isTrue);
      expect(result.viaWebVpn, isTrue);
      expect(result.accountOverview?.balance, 128.50);
      expect(result.accountOverview?.subsidy, 8.00);
      expect(result.bills, hasLength(3)); // 去重掉重复的 16.20
      expect(result.totalExpense, closeTo(19.70, 0.001));
      expect(result.totalIncome, closeTo(100.00, 0.001));
      expect(
        vpnPaths.any((p) => p.contains('https://webvpn.neu.edu.cn/http/') && p.contains('ticket=ST-ecard')),
        isTrue,
      );
    });

    test('wraps dual HTTP 500 failure in concise Chinese error without raw DioException', () async {
      final failingDirect = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          return _html('boom', status: 500);
        });
      final failingVpn = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          if (options.uri.host == 'pass.neu.edu.cn') {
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
          if (options.uri.host == 'webvpn.neu.edu.cn' &&
              options.uri.path == '/login') {
            return _html('<html>webvpn ok</html>');
          }
          return _html('boom', status: 500);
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
        directDio: failingDirect,
        vpnDio: failingVpn,
        webVpnSession: NeuWebVpnSession(dio: failingVpn),
        now: () => DateTime(2026, 12, 27, 12),
      );
      await expectLater(
        () => client.fetchMonth(year: 2026, month: 12),
        throwsA(
          isA<EcardBillQueryException>()
              .having((e) => e.message, 'message', contains('500'))
              .having((e) => e.message, 'message', isNot(contains('DioException'))),
        ),
      );
    });

    test('skips direct SSO when probe is false, remembers route, and reuses warm session with single POST', () async {
      var probeCalls = 0;
      var directCalls = 0;
      final vpnCalls = <String>[];
      var lastPostedViewState = '';
      var expireNextPost = false;

      final directDio = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          directCalls++;
          return _html('should not be called', status: 500);
        });

      final vpnDio = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 600,
        ),
      )..httpClientAdapter = _FakeHttpAdapter((options) async {
          vpnCalls.add('${options.method} ${options.uri.path}');
          if (options.uri.host == 'pass.neu.edu.cn') {
            final service = options.uri.queryParameters['service'] ?? '';
            if (service.contains('webvpn.neu.edu.cn/login')) {
              return _html(
                '',
                status: 302,
                headers: {
                  'location': [
                    'https://webvpn.neu.edu.cn/login?cas_login=true&ticket=ST-w',
                  ],
                  'set-cookie': ['wengine_vpn_ticket=abc; Path=/'],
                },
              );
            }
            return _html(
              '',
              status: 302,
              headers: {
                'location': [
                  'http://ecard.neu.edu.cn/selflogin/login.aspx?ticket=ST-e',
                ],
              },
            );
          }
          if (options.uri.host == 'webvpn.neu.edu.cn' &&
              options.uri.path == '/login') {
            return _html(
              '<html>ok</html>',
              headers: {
                'set-cookie': ['wengine_vpn_ticket=abc; Path=/'],
              },
            );
          }
          if (options.uri.path.endsWith('/selflogin/login.aspx')) {
            return _html(_sampleSsoFormHtml);
          }
          if (options.uri.path.endsWith('/SSOLogin.aspx')) {
            return _html('', status: 302, headers: {'location': ['User/Home.aspx']});
          }
          if (options.uri.path.endsWith('/User/Home.aspx')) {
            return _html('<html>home</html>');
          }
          if (options.uri.path.endsWith('/baseinfo.aspx')) {
            return _html(_sampleSpanBaseInfoHtml);
          }
          if (options.uri.path.endsWith('/ConsumeInfo.aspx')) {
            if (options.method == 'GET') {
              return _html(
                '<input type="hidden" name="__VIEWSTATE" value="VS_INITIAL" />'
                '<input type="submit" name="ctl00\$ContentPlaceHolder1\$btnSearch" value="查询账单" />',
              );
            }
            if (expireNextPost) {
              expireNextPost = false;
              return _html('<html>请重新登录 id="loginForm"</html>');
            }
            final data = options.data;
            if (data is Map) {
              lastPostedViewState = '${data['__VIEWSTATE'] ?? ''}';
            }
            return _html('''
              <html><body>
                <input type="hidden" name="__VIEWSTATE" value="VS_NEXT" />
                <table>
                  <tr><td>2026/11/15 12:00:00</td><td>餐费支出</td><td>12.00</td><td>0.00</td><td>100.00</td><td></td><td></td><td>南湖食堂</td></tr>
                </table>
              </body></html>
            ''');
          }
          return _html('not found', status: 404);
        });

      var now = DateTime(2026, 12, 27, 20, 0);
      final session = AuthSession(
        studentId: '20260088',
        displayName: '测试',
        cookies: const {'pass.neu.edu.cn': 'CASTGC=TGT-test'},
        createdAt: DateTime.utc(2026, 12, 27),
        source: 'cas',
      );
      final client = EcardBillClient(
        session,
        directDio: directDio,
        vpnDio: vpnDio,
        directReachableProbe: () async {
          probeCalls++;
          return false;
        },
        now: () => now,
      );

      // Call 1: probe returns false -> skips direct, runs cold WebVPN flow.
      final m12 = await client.fetchMonth(year: 2026, month: 12);
      expect(probeCalls, 1);
      expect(directCalls, 0);
      expect(m12.viaWebVpn, isTrue);
      expect(lastPostedViewState, 'VS_INITIAL');

      // Call 2: route remembered + warm session -> ONLY 1 POST ConsumeInfo.aspx!
      vpnCalls.clear();
      now = now.add(const Duration(seconds: 20));
      final m11 = await client.fetchMonth(year: 2026, month: 11);
      expect(probeCalls, 1);
      expect(directCalls, 0);
      expect(m11.viaWebVpn, isTrue);
      expect(m11.accountOverview?.balance, 128.50);
      expect(lastPostedViewState, 'VS_NEXT');
      expect(vpnCalls, hasLength(1));
      expect(vpnCalls.single, startsWith('POST '));
      expect(vpnCalls.single, endsWith('/ConsumeInfo.aspx'));

      // Call 3: warm session expires on POST -> self-heals via full fresh SSO!
      vpnCalls.clear();
      expireNextPost = true;
      final m10 = await client.fetchMonth(year: 2026, month: 10);
      expect(m10.viaWebVpn, isTrue);
      expect(vpnCalls.any((c) => c.endsWith('/baseinfo.aspx')), isTrue);
      expect(vpnCalls.any((c) => c.startsWith('GET ') && c.endsWith('/ConsumeInfo.aspx')), isTrue);
      expect(lastPostedViewState, 'VS_INITIAL');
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

    test('isHistoricalMonthComplete respects month boundary and fetch timestamp', () {
      final today = DateTime(2026, 12, 27);
      final current = CampusCardMonthBills(
        year: 2026,
        month: 12,
        bills: const [],
        fetchedAt: DateTime(2026, 12, 27, 20),
      );
      expect(
        CampusCardBillCache.isHistoricalMonthComplete(current, today),
        isFalse,
      );

      final partialPrev = CampusCardMonthBills(
        year: 2026,
        month: 11,
        bills: const [],
        fetchedAt: DateTime(2026, 11, 20, 12),
      );
      expect(
        CampusCardBillCache.isHistoricalMonthComplete(partialPrev, today),
        isFalse,
      );

      final completePrev = CampusCardMonthBills(
        year: 2026,
        month: 11,
        bills: const [],
        fetchedAt: DateTime(2026, 12, 1, 0),
      );
      expect(
        CampusCardBillCache.isHistoricalMonthComplete(completePrev, today),
        isTrue,
      );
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

    testWidgets(
      'skips network for complete historical cache, forces on refresh, and deduplicates prefetch',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);

        AppColors.setDesktop(false);
        final memoryCache = CampusCardBillCache(persistToDisk: false);
        final novComplete = CampusCardMonthBills(
          year: 2026,
          month: 11,
          fetchedAt: DateTime(2026, 12, 2, 10),
          viaWebVpn: true,
          accountOverview: sampleMonth.accountOverview,
          bills: [
            CampusCardBill(
              id: 'nov-1',
              time: DateTime(2026, 11, 18, 12, 0),
              subject: '餐费支出',
              amount: -15.0,
              balanceAfter: 100.0,
              station: '南湖一食堂',
              category: CampusCardBillCategory.dining,
            ),
          ],
        );
        await memoryCache.save('20260088', novComplete);

        final octGate = Completer<CampusCardMonthBills>();
        late _CountingBillsClient countingClient;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [authControllerProvider.overrideWith(_SignedIn.new)],
            child: MaterialApp(
              home: CampusCardBillsPage(
                clientFactory: (session) {
                  countingClient = _CountingBillsClient(session, (y, m, _) async {
                    if (y == 2026 && m == 10) return octGate.future;
                    return CampusCardMonthBills(
                      year: y,
                      month: m,
                      fetchedAt: DateTime(2026, 12, 27, 12),
                      viaWebVpn: true,
                      accountOverview: sampleMonth.accountOverview,
                      bills: sampleMonth.bills,
                    );
                  });
                  return countingClient;
                },
                billCache: memoryCache,
                now: () => DateTime(2026, 12, 27, 12),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(countingClient.calls, ['2026-12']);

        // Switch to Nov (complete historical cache) -> 0 new fetch for Nov;
        // starts background prefetch for Oct.
        await tester.tap(find.byTooltip('上个月'));
        await tester.pumpAndSettle();
        expect(find.text('南湖一食堂'), findsOneWidget);
        expect(countingClient.calls.where((c) => c == '2026-11'), isEmpty);
        expect(countingClient.calls.where((c) => c == '2026-10'), hasLength(1));

        // Switch to Oct while Oct prefetch is in-flight -> joins same Future!
        await tester.tap(find.byTooltip('上个月'));
        await tester.pump();
        expect(countingClient.calls.where((c) => c == '2026-10'), hasLength(1));

        octGate.complete(
          CampusCardMonthBills(
            year: 2026,
            month: 10,
            fetchedAt: DateTime(2026, 12, 27, 12),
            viaWebVpn: true,
            bills: [
              CampusCardBill(
                id: 'oct-1',
                time: DateTime(2026, 10, 5, 18, 0),
                subject: '餐费支出',
                amount: -11.0,
                balanceAfter: 88.0,
                station: '浑南二食堂',
                category: CampusCardBillCategory.dining,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('浑南二食堂'), findsOneWidget);

        // Return to Nov and tap manual refresh -> forces network fetch for Nov.
        await tester.tap(find.byTooltip('下个月'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('刷新账单'));
        await tester.pumpAndSettle();
        expect(countingClient.calls.where((c) => c == '2026-11'), hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
