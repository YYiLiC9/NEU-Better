import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/models/ipgw_dashboard_models.dart';
import 'package:neu_better_pro/core/network/ipgw_dashboard_client.dart';
import 'package:neu_better_pro/core/network/srun_portal_client.dart';
import 'package:neu_better_pro/core/platform/windows_wifi.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/plugins/campus_network_controller.dart';
import 'package:neu_better_pro/features/plugins/campus_network_dashboard_cache.dart';
import 'package:neu_better_pro/features/plugins/campus_network_heatmap.dart';
import 'package:neu_better_pro/features/plugins/campus_network_logs_page.dart';
import 'package:neu_better_pro/features/plugins/campus_network_page.dart';
import 'package:neu_better_pro/features/plugins/campus_network_provider.dart';

const _homeHtml = '''
<!DOCTYPE html>
<html>
<head>
  <title>自助服务</title>
  <meta name="csrf-token" content="CSRF_TOKEN_ABC">
</head>
<body>
  <ul>
    <li><label>用户名:</label>20260001</li>
    <li><label>姓名:</label>测试同学</li>
  </ul>
  <table>
    <tr data-key="0">
      <td data-col-seq="0">1</td>
      <td data-col-seq="3">12.34 GB</td>
      <td data-col-seq="4">2小时30分</td>
      <td data-col-seq="6">20.00</td>
      <td data-col-seq="7">-1.50</td>
    </tr>
  </table>
  <table>
    <tr data-key="1001">
      <td data-col-seq="1">10.10.1.2</td>
      <td data-col-seq="3">2026-12-30 09:00:00</td>
      <td data-col-seq="7">南湖校区图书馆</td>
      <td data-col-seq="9"><button>下线</button></td>
    </tr>
    <tr data-key="1002">
      <td data-col-seq="1">10.10.1.9</td>
      <td data-col-seq="3">2026-12-30 10:15:00</td>
      <td data-col-seq="7">浑南一舍</td>
      <td data-col-seq="9"><button>下线</button></td>
    </tr>
  </table>
</body>
</html>
''';

const _dailyHtml = '''
<!DOCTYPE html>
<html>
<head><title>按天流量统计</title></head>
<body>
  <script>
    var data = {"category":["2026-12-28","2026-12-29"],"series":[1500.25,2000000]};
  </script>
</body>
</html>
''';

const _usageHtml = '''
<!DOCTYPE html>
<html>
<head><title>上网明细</title></head>
<body>
  <table>
    <tr><th></th></tr>
    <tr>
      <td data-col-seq="1">2026-12-29 10:00:00</td>
      <td data-col-seq="2">2026-12-29 11:30:00</td>
      <td data-col-seq="5">10.10.1.2</td>
      <td data-col-seq="17">512 MB</td>
      <td data-col-seq="19">1小时30分</td>
    </tr>
  </table>
</body>
</html>
''';

const _billHtml = '''
<!DOCTYPE html>
<html>
<head><title>结算清单</title></head>
<body>
  <table>
    <tr>
      <td data-col-seq="0">B202612</td>
      <td data-col-seq="2">20.00</td>
      <td data-col-seq="3">1.25</td>
      <td data-col-seq="7">45.5 GB</td>
      <td data-col-seq="10">12小时0分</td>
      <td data-col-seq="12">2026-12</td>
    </tr>
  </table>
</body>
</html>
''';

const _payHtml = '''
<!DOCTYPE html>
<html>
<head><title>缴费清单</title></head>
<body>
  <table>
    <tr>
      <td data-col-seq="0">P9001</td>
      <td data-col-seq="2">50.00</td>
      <td data-col-seq="6">2026-12-01 08:30:00</td>
    </tr>
  </table>
</body>
</html>
''';

AuthSession _session() => AuthSession(
  studentId: '20260001',
  displayName: '测试同学',
  cookies: const {'pass.neu.edu.cn': 'CASTGC=TGT-test'},
  createdAt: DateTime.utc(2026, 12, 30),
  source: 'cas',
);

class _FakeDashboardClient extends IpgwDashboardClient {
  _FakeDashboardClient({
    required this.home,
    this.daily = const <IpgwDailyTraffic>[],
    this.usage = const <IpgwUsageRecord>[],
    this.bills = const <IpgwBillRecord>[],
    this.recharges = const <IpgwRechargeRecord>[],
  }) : super(_session());

  final IpgwHomeSnapshot home;
  final List<IpgwDailyTraffic> daily;
  final List<IpgwUsageRecord> usage;
  final List<IpgwBillRecord> bills;
  final List<IpgwRechargeRecord> recharges;
  final List<String> kicked = <String>[];
  String? kickedOthersKeepIp;

  @override
  Future<IpgwHomeSnapshot> fetchHome({bool forceRefresh = false}) async => home;

  @override
  Future<void> kickDevice(String sessionId) async {
    kicked.add(sessionId);
  }

  @override
  Future<int> kickOtherDevices({String? keepIp}) async {
    kickedOthersKeepIp = keepIp;
    return 1;
  }

  @override
  Future<List<IpgwDailyTraffic>> fetchDailyTraffic() async => daily;

  @override
  Future<List<IpgwUsageRecord>> fetchUsageLog({int page = 1}) async =>
      page == 1 ? usage : const <IpgwUsageRecord>[];

  @override
  Future<List<IpgwBillRecord>> fetchBillLog({int page = 1}) async =>
      page == 1 ? bills : const <IpgwBillRecord>[];

  @override
  Future<List<IpgwRechargeRecord>> fetchRechargeLog({int page = 1}) async =>
      page == 1 ? recharges : const <IpgwRechargeRecord>[];
}

class _StubWifi extends WindowsWifi {
  @override
  Future<String?> currentSsid({String? preferred}) async => 'NEU';

  @override
  Future<String?> ipv4Address(String ssid) async => '10.10.1.2';
}

class _StubGateway extends SrunPortalClient {
  @override
  void useSourceAddress(String? ip) {}

  @override
  Future<SrunStatus> status() async => const SrunStatus(
    online: true,
    clientIp: '10.10.1.2',
    username: '20260001@neu',
    connectionKey: 'k1',
    balance: -1.5,
    sumBytes: 12340000000,
    sumSeconds: 9000,
  );
}

class _MemSettings extends AppSettingsStore {
  @override
  Future<AppSettings> read() async => const AppSettings();

  @override
  Future<void> save(AppSettings settings) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => IpgwDashboardClient.clearSessionCache());

  group('IpgwDashboardParser', () {
    test('parses home snapshot, overdue package, and online devices', () {
      final home = IpgwDashboardParser.parseHome(_homeHtml);
      expect(home.csrfToken, 'CSRF_TOKEN_ABC');
      expect(home.basic.username, '20260001');
      expect(home.basic.name, '测试同学');
      expect(home.package.usedTrafficBytes, 12340000000);
      expect(home.package.usedDurationSeconds, 9000);
      expect(home.package.packageCostYuan, 20.0);
      expect(home.package.balanceYuan, -1.5);
      expect(home.package.overdue, isTrue);
      expect(home.devices, hasLength(2));
      expect(home.devices[0].id, '1001');
      expect(home.devices[0].ip, '10.10.1.2');
      expect(home.devices[0].location, '南湖校区图书馆');
      expect(home.devices[1].id, '1002');
      // CSRF must never be serialized to disk cache.
      expect(home.toJson().containsKey('csrfToken'), isFalse);
    });

    test('fails closed on login pages and malformed kick responses', () {
      expect(
        () => IpgwDashboardParser.parseHome(
          '<html><title>统一身份认证</title><form id="loginForm"></form></html>',
        ),
        throwsA(
          isA<IpgwDashboardException>().having(
            (e) => e.authRequired,
            'authRequired',
            isTrue,
          ),
        ),
      );

      expect(
        () => IpgwDashboardParser.parseKickResponse('<div>下线请求已发出</div>'),
        returnsNormally,
      );
      expect(
        () => IpgwDashboardParser.parseKickResponse('<div>设备已下线</div>'),
        throwsA(
          isA<IpgwDashboardException>().having(
            (e) => e.kickRejected,
            'kickRejected',
            isTrue,
          ),
        ),
      );
      expect(
        () => IpgwDashboardParser.parseKickResponse('<div>unknown</div>'),
        throwsA(isA<IpgwDashboardException>()),
      );
    });

    test('parses daily series with exact decimal kB to bytes and all logs', () {
      final daily = IpgwDashboardParser.parseDailySeries(_dailyHtml);
      expect(daily, hasLength(2));
      expect(daily[0].date, '2026-12-28');
      expect(daily[0].trafficBytes, 1500250);
      expect(daily[1].trafficBytes, 2000000000);

      final usage = IpgwDashboardParser.parseUsageLog(_usageHtml);
      expect(usage.single.ip, '10.10.1.2');
      expect(usage.single.trafficBytes, 512000000);
      expect(usage.single.durationSeconds, 5400);

      final bills = IpgwDashboardParser.parseBillLog(_billHtml);
      expect(bills.single.id, 'B202612');
      expect(bills.single.costYuan, 21.25);
      expect(bills.single.trafficBytes, 45500000000);

      final pays = IpgwDashboardParser.parseRechargeLog(_payHtml);
      expect(pays.single.id, 'P9001');
      expect(pays.single.amountYuan, 50.0);
    });
  });

  test('IpgwDashboardClient exchanges CAS cookie, caches session, and fetches fresh CSRF per kick', () async {
    var homeReads = 0;
    var kickCount = 0;
    final usedCsrfs = <String>[];
    final casDio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': [
                    'http://ipgw.neu.edu.cn:8800/sso/neusoft/index?ticket=ST-8800',
                  ],
                }),
              ),
            );
          },
        ),
      );
    final dashDio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final path = options.uri.path;
            if (path == '/sso/neusoft/index') {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 302,
                  headers: Headers.fromMap({
                    'set-cookie': ['PHPSESSID_8800=sid123; path=/'],
                    if (options.uri.queryParameters.containsKey('ticket'))
                      'location': ['/home'],
                  }),
                ),
              );
              return;
            }
            if (path == '/home') {
              homeReads++;
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: _homeHtml.replaceAll(
                    'CSRF_TOKEN_ABC',
                    'CSRF_$homeReads',
                  ),
                ),
              );
              return;
            }
            if (path == '/home/delete') {
              kickCount++;
              final body = options.data.toString();
              usedCsrfs.add(body);
              expect(body, contains('_csrf-8800=CSRF_$homeReads'));
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '<div>下线请求已发出</div>',
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final client = IpgwDashboardClient(
      _session(),
      dashboardDio: dashDio,
      casDio: casDio,
    );
    addTearDown(client.close);

    final kicked = await client.kickOtherDevices(keepIp: '10.10.1.2');
    expect(kicked, 1);
    expect(homeReads, 2); // 1 during SSO redirect + 1 from fetchHome
    expect(kickCount, 1);
    expect(usedCsrfs, ['_csrf-8800=CSRF_2']);

    // Subsequent kick fetches a fresh CSRF token rather than reusing the consumed one.
    await client.kickDevice('1002');
    expect(homeReads, 3);
    expect(kickCount, 2);
    expect(usedCsrfs, ['_csrf-8800=CSRF_2', '_csrf-8800=CSRF_3']);

    // Second client reuses cached session cookie without calling CAS again.
    final client2 = IpgwDashboardClient(
      _session(),
      dashboardDio: dashDio,
      casDio: casDio,
    );
    addTearDown(client2.close);
    final home = await client2.fetchHome();
    expect(home.devices, hasLength(2));
  });

  test('CampusNetworkDashboardCache persists home and daily traffic without CSRF', () async {
    final dir = await Directory.systemTemp.createTemp('ipgw_dash_cache_');
    AccountScope.setStorageRootForTest(dir.path);
    addTearDown(() async {
      AccountScope.setStorageRootForTest(null);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final cache = CampusNetworkDashboardCache();
    final home = IpgwDashboardParser.parseHome(_homeHtml);
    final data = IpgwDashboardCacheData(
      home: home,
      dailyTraffic: const [
        IpgwDailyTraffic(date: '2026-12-29', trafficBytes: 500000000),
      ],
      updatedAt: DateTime(2026, 12, 30),
    );
    await cache.save('20260001', data);

    final freshCache = CampusNetworkDashboardCache();
    final loaded = await freshCache.loadFor('20260001');
    expect(loaded, isNotNull);
    expect(loaded!.home!.csrfToken, isNull);
    expect(loaded.home!.devices, hasLength(2));
    expect(loaded.dailyTraffic.single.trafficBytes, 500000000);
  });

  testWidgets('CampusTrafficHeatmapCard and CampusNetworkLogsPage render cleanly', (
    tester,
  ) async {
    // PC wide dual-column layout: strictly filters out prior-month stale records.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);

    final daily = const [
      IpgwDailyTraffic(date: '2026-11-30', trafficBytes: 99000000000),
      IpgwDailyTraffic(date: '2026-12-05', trafficBytes: 1000000000),
      IpgwDailyTraffic(date: '2026-12-28', trafficBytes: 1500000000),
      IpgwDailyTraffic(date: '2026-12-29', trafficBytes: 500000000),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: CampusTrafficHeatmapCard(
              records: daily,
              compact: false,
              now: () => DateTime(2026, 12, 30),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本月每日流量'), findsOneWidget);
    expect(find.text('本月累计'), findsOneWidget);
    expect(find.text('3.00 GB'), findsOneWidget);
    expect(find.text('单日峰值'), findsOneWidget);
    expect(find.text('1.50 GB'), findsOneWidget);
    expect(find.text('日均流量'), findsOneWidget);
    expect(find.text('100.00 MB'), findsOneWidget);
    expect(find.text('99.00 GB'), findsNothing);
    expect(find.text('今日'), findsOneWidget);
    expect(find.text('2026-12-30'), findsOneWidget);

    // 2026-12-01 is Tuesday (leadingBlanks=1), so day 28 is row=4, col=0.
    // cellSize=28, gap=5 -> step=33 -> center of (0,4) is (14, 146).
    final grid = find.byKey(const ValueKey('campus-month-heatmap-grid'));
    await tester.tapAt(tester.getTopLeft(grid) + const Offset(14, 146));
    await tester.pumpAndSettle();
    expect(find.text('已选中'), findsOneWidget);
    expect(find.text('2026-12-28'), findsOneWidget);
    expect(find.text('1.50 GB'), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    // Android narrow layout on Jan 1 reset day.
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('mobile-heatmap'),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: CampusTrafficHeatmapCard(
              records: const [
                IpgwDailyTraffic(date: '2027-01-01', trafficBytes: 0),
              ],
              compact: true,
              now: () => DateTime(2027, 1, 1),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本月每日流量'), findsOneWidget);
    expect(find.text('本月累计'), findsOneWidget);
    expect(find.text('单日峰值'), findsOneWidget);
    expect(find.text('日均流量'), findsOneWidget);
    expect(find.textContaining('2027-01-01'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final home = IpgwDashboardParser.parseHome(_homeHtml);
    final logsClient = _FakeDashboardClient(
      home: home,
      usage: IpgwDashboardParser.parseUsageLog(_usageHtml),
      bills: IpgwDashboardParser.parseBillLog(_billHtml),
      recharges: IpgwDashboardParser.parseRechargeLog(_payHtml),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CampusNetworkLogsPage(clientFactory: () => logsClient),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('10.10.1.2'), findsOneWidget);
    await tester.tap(find.text('结算账单'));
    await tester.pumpAndSettle();
    expect(find.text('¥21.25'), findsOneWidget);
    await tester.tap(find.text('缴费记录'));
    await tester.pumpAndSettle();
    expect(find.text('+¥50.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CampusNetworkPage shows online devices table on PC and stacked cards on mobile with kick confirmation', (
    tester,
  ) async {
    final home = IpgwDashboardParser.parseHome(_homeHtml);
    final fakeDash = _FakeDashboardClient(
      home: home,
      daily: const [
        IpgwDailyTraffic(date: '2026-12-29', trafficBytes: 1200000000),
      ],
    );

    for (final (size, desktop) in [
      (const Size(1180, 900), true),
      (const Size(390, 900), false),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      final settings = AppSettingsController(
        store: _MemSettings(),
        initial: const AppSettings(),
      );
      final ctrl = CampusNetworkController(
        readCredentials: () async => null,
        requestGatewayTicket: ({required username, required password}) async =>
            'ST',
        account: '20260001',
        supported: true,
        desktop: desktop,
        wifi: _StubWifi(),
        gateway: _StubGateway(),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey('campus-scope-$desktop'),
          overrides: [
            appSettingsProvider.overrideWith((_) => settings),
            campusNetworkControllerProvider.overrideWith((_) => ctrl),
          ],
          child: MaterialApp(
            home: CampusNetworkPage(
              dashboardClientFactory: (_) => fakeDash,
              dashboardCache: CampusNetworkDashboardCache(persistToDisk: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('在线设备'), findsOneWidget);
      expect(find.text('本机'), findsOneWidget);
      expect(find.textContaining('账户已欠费'), findsOneWidget);
      expect(find.text('已用时长'), findsNothing);
      expect(find.text('查看网关明细'), findsNothing);
      expect(find.text('在浏览器查看明细'), findsNothing);
      expect(find.text('接入位置'), findsNothing);
      expect(find.textContaining('计费：'), findsNothing);
      if (desktop) {
        expect(find.text('计费阶段'), findsOneWidget);
        expect(find.text('会话 ID'), findsOneWidget);
        expect(find.text('1001'), findsOneWidget);
        expect(find.text('1002'), findsOneWidget);
        expect(find.text('下线其他设备'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('本月每日流量'), 200);
        expect(find.text('本月每日流量'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('运行期间断线自动重连'), 300);
        expect(find.text('运行期间断线自动重连'), findsOneWidget);
        expect(find.text('出口网卡'), findsOneWidget);
      } else {
        expect(find.text('ID：1001'), findsOneWidget);
        expect(find.text('ID：1002'), findsOneWidget);
        expect(find.text('下线其他设备'), findsOneWidget);
        expect(find.text('运行期间断线自动重连'), findsNothing);
        expect(find.text('出口网卡'), findsNothing);
        await tester.scrollUntilVisible(find.text('本月每日流量'), 200);
        expect(find.text('本月每日流量'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('下线其他设备'), -200);
      }
      expect(tester.takeException(), isNull);
    }

    // Trigger kick confirmation on non-local device.
    await tester.tap(find.text('下线其他设备'));
    await tester.pumpAndSettle();
    expect(find.text('下线其他全部设备？'), findsOneWidget);
    await tester.tap(find.text('确认下线'));
    await tester.pumpAndSettle();
    expect(fakeDash.kickedOthersKeepIp, '10.10.1.2');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('IpgwDashboardClient uses custom Wi-Fi-bound dashboardTransport for SSO, kick, logs, and errors', () async {
    var homeReads = 0;
    final usedCsrfs = <String>[];
    final seenCookies = <String?>[];
    final casDio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': [
                    'http://ipgw.neu.edu.cn:8800/sso/neusoft/index?ticket=ST-WIFI',
                  ],
                }),
              ),
            );
          },
        ),
      );

    Future<IpgwDashboardHttpResponse> transport({
      required String method,
      required Uri uri,
      String? cookieHeader,
      String? referer,
      String? body,
    }) async {
      seenCookies.add(cookieHeader);
      if (uri.path == '/sso/neusoft/index') {
        return IpgwDashboardHttpResponse(
          statusCode: 302,
          body: '',
          location: uri.queryParameters.containsKey('ticket') ? '/home' : null,
          setCookies: const ['PHPSESSID_8800=wifi_sid; path=/'],
        );
      }
      if (uri.path == '/home') {
        homeReads++;
        return IpgwDashboardHttpResponse(
          statusCode: 200,
          body: _homeHtml.replaceAll('CSRF_TOKEN_ABC', 'WIFI_CSRF_$homeReads'),
        );
      }
      if (uri.path == '/home/delete') {
        expect(method, 'POST');
        expect(referer, 'https://ipgw.neu.edu.cn:8800/home/index');
        usedCsrfs.add(body ?? '');
        return const IpgwDashboardHttpResponse(
          statusCode: 200,
          body: '<div>下线请求已发出</div>',
        );
      }
      if (uri.path == '/log/detail') {
        return const IpgwDashboardHttpResponse(
          statusCode: 200,
          body: _usageHtml,
        );
      }
      throw StateError('Unexpected path: ${uri.path}');
    }

    final client = IpgwDashboardClient(
      _session(),
      dashboardTransport: transport,
      casDio: casDio,
    );
    addTearDown(client.close);

    final home = await client.fetchHome();
    expect(home.devices, hasLength(2));
    await client.kickDevice('1002');
    expect(usedCsrfs, ['_csrf-8800=WIFI_CSRF_2']);
    final logs = await client.fetchUsageLog();
    expect(logs.single.ip, '10.10.1.2');
    expect(seenCookies.skip(1), everyElement(contains('PHPSESSID_8800=wifi_sid')));

    IpgwDashboardClient.clearSessionCache();
    final offlineClient = IpgwDashboardClient(
      _session(),
      casDio: casDio,
      dashboardTransport: ({
        required method,
        required uri,
        cookieHeader,
        referer,
        body,
      }) async => throw const IpgwDashboardException(
        '未连接东北大学校园 Wi-Fi，请切换至校园网后重试',
        unreachable: true,
      ),
    );
    addTearDown(offlineClient.close);
    expect(
      () => offlineClient.fetchHome(),
      throwsA(
        isA<IpgwDashboardException>()
            .having((e) => e.unreachable, 'unreachable', isTrue)
            .having((e) => e.message, 'message', contains('校园 Wi-Fi')),
      ),
    );
  });
}
