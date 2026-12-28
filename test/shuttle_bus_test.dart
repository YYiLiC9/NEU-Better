import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/models/shuttle_bus_models.dart';
import 'package:neu_better_pro/core/network/shuttle_bus_client.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/core/plugins/shuttle_bus_plugin.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/home/home_card_layout.dart';
import 'package:neu_better_pro/features/home/widgets/shuttle_bus_card.dart';
import 'package:neu_better_pro/features/shuttle_bus/shuttle_bus_cache.dart';
import 'package:neu_better_pro/features/shuttle_bus/shuttle_bus_page.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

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

ResponseBody _text(
  String body, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    ...?headers,
  },
);

class _FakeShuttleBusClient extends ShuttleBusClient {
  _FakeShuttleBusClient(
    super.session, {
    required this.snapshot,
  });

  final ShuttleBusSnapshot snapshot;

  @override
  Future<ShuttleBusSnapshot> fetchSnapshot() async => snapshot;

  @override
  Future<({ShuttleBusPayParams? payParams, String? orderId})> createOrder({
    required ShuttleBusDirection direction,
    required String bookDate,
    required ShuttleBusSlot slot,
    bool requiresPay = true,
  }) async {
    return (
      payParams: const ShuttleBusPayParams(
        sign: 'SIG123',
        jsonData: 'DATA%2BXYZ',
        partnerid: 'PID1',
        orderId: 'ord-new',
      ),
      orderId: 'ord-new',
    );
  }

  @override
  Future<ShuttleBusPayParams> fetchRepayParams(String orderId) async =>
      const ShuttleBusPayParams(
        sign: 'RESIG',
        jsonData: 'REDATA%3D1',
        partnerid: 'PID1',
        orderId: 'ord-unpaid',
      );

  @override
  Future<void> cancelOrder(String orderId) async {}
}

const _sampleRule56Html = '''
<script>
  var resource = [{"date":"2026-12-29","busTimeList":[{"id":368,"value":"11:30:00"},{"id":369,"value":"16:30:00"}]},{"date":"2026-12-30","busTimeList":[{"id":370,"value":"21:10:00"}]}];
  var rule = {"id":56,"description":"<p>说明;带分号和}括号</p>"};
  var bookRule = {"id":40,"option":"{\\"canBookDay\\":3,\\"pay\\":true}"};
</script>
''';

const _sampleRule57Html = '''
<script>
  var resource = [{"date":"2026-12-29","busTimeList":[{"id":378,"value":"13:30:00"},{"id":379,"value":"17:30:00"}]}];
  var bookRule = {"id":40,"option":"{\\"canBookDay\\":3,\\"pay\\":true}"};
</script>
''';

const _sampleOrderListHtml = '''
<script>
  var orderList = [
    {"id":"o-hidden","sn":"HIDE1","ruleId":56,"ruleName":"学生班车-南湖","ruleSn":"stu_bus","status":8,"bookDate":"2026-12-29T00:00:00.000+08:00","bookPeriodName":"11:30:00","canCancel":0,"totalPrice":"200"},
    {"id":"o-other","sn":"OTH1","ruleId":10,"ruleName":"体育馆","ruleSn":"gym","status":0,"bookDate":"2026-12-29T00:00:00.000+08:00","bookPeriodName":"10:00:00","canCancel":1},
    {"id":"o-cancel","sn":"SN20261228","ruleId":57,"ruleName":"学生班车-浑南","ruleSn":"stu_bus","status":4,"bookDate":"2026-12-28T00:00:00.000+08:00","bookPeriodName":"17:30:00","bookPeriodStartTime":"2026-12-28T17:30:00.000+08:00","canCancel":0,"totalPrice":"200","createTime":"2026-12-27T12:04:23.000+08:00"}
  ];
</script>
''';

void main() {
  final session = AuthSession(
    studentId: '20260088',
    displayName: '测试同学',
    cookies: const {'pass.neu.edu.cn': 'CASTGC=TGT-bus'},
    createdAt: DateTime.utc(2026, 12, 28),
    source: 'cas',
  );

  group('ShuttleBus models and countdown', () {
    test('computes next departure and wraps to tomorrow after last bus', () {
      final morning = computeNextShuttleBus(
        ShuttleBusDirection.nanhuToHunnan,
        DateTime(2026, 12, 28, 9, 15),
      );
      expect(morning.isTomorrow, isFalse);
      expect(morning.timeLabel, '11:30');
      expect(morning.countdownText, '2小时15分');
      expect(morning.canStillBook, isFalse);

      final night = computeNextShuttleBus(
        ShuttleBusDirection.hunnanToNanhu,
        DateTime(2026, 12, 28, 22, 0),
      );
      expect(night.isTomorrow, isTrue);
      expect(night.timeLabel, '08:00');
      expect(night.dayPrefix, '明日 ');
      expect(night.countdownText, '10小时');
    });

    test('parses rule resource, bookRule option, orders, and pay URL safely', () {
      final days = ShuttleBusParser.parseDaySlots(_sampleRule56Html);
      expect(days, hasLength(2));
      expect(days.first.date, '2026-12-29');
      expect(days.first.slots.first.displayTime, '11:30');

      final opt = ShuttleBusParser.parseBookRuleOption(_sampleRule56Html);
      expect(opt.requiresPay, isTrue);
      expect(opt.canBookDay, 3);

      final orders = ShuttleBusParser.parseOrders(_sampleOrderListHtml);
      expect(orders, hasLength(1));
      expect(orders.first.sn, 'SN20261228');
      expect(orders.first.status, ShuttleBusOrderStatus.cancelled);
      expect(orders.first.priceYuanText, '¥2.00');

      final pay = ShuttleBusParser.parsePayResponse({
        'code': 0,
        'data': {
          'sign': 'ABC',
          'jsonData': 'RAW%2BENCODED%3D1',
          'partnerid': 'P01',
        },
      });
      expect(
        pay.payParams!.paymentUrl,
        'https://pay.neu.edu.cn/PayPreService/showselect'
        '?sign=ABC&jsonData=RAW%2BENCODED%3D1&partnerid=P01',
      );

      expect(
        () => ShuttleBusParser.parsePayResponse({'code': 1, 'msg': '名额已满'}),
        throwsA(isA<ShuttleBusException>().having((e) => e.message, 'msg', '名额已满')),
      );
      expect(ShuttleBusParser.looksSessionLost('<input name="execution" />'), isTrue);
    });
  });

  group('ShuttleBusClient', () {
    test('uses http CAS service, captures JSESSIONID, caches session, and self-heals', () async {
      final calls = <String>[];
      var seenService = '';
      var expireNext = false;

      final dio = Dio(
        BaseOptions(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
        ),
      )..httpClientAdapter = _StubAdapter((options) async {
          calls.add('${options.method} ${options.uri.host}${options.uri.path}');
          if (options.uri.host == 'pass.neu.edu.cn') {
            seenService = options.uri.queryParameters['service'] ?? '';
            return _text(
              '',
              status: 302,
              headers: {
                'location': [
                  'http://book.neu.edu.cn/booking/page/nine_grid?ticket=ST-bus',
                ],
              },
            );
          }
          if (options.uri.path.startsWith('/booking/page/nine_grid')) {
            if (options.uri.queryParameters.containsKey('ticket')) {
              return _text(
                '',
                status: 302,
                headers: {
                  'location': [
                    'http://book.neu.edu.cn/booking/page/nine_grid;jsessionid=JSID123',
                  ],
                },
              );
            }
            return _text('<html>预约平台列表</html>');
          }
          if (options.uri.path == '/booking/page/rule/56') {
            if (expireNext) {
              expireNext = false;
              return _text('<html><input name="lt" /></html>');
            }
            return _text(_sampleRule56Html);
          }
          if (options.uri.path == '/booking/page/rule/57') {
            return _text(_sampleRule57Html);
          }
          if (options.uri.path == '/booking/page/orderList') {
            return _text(_sampleOrderListHtml);
          }
          if (options.uri.path == '/booking/v2/order/create') {
            return _text(
              jsonEncode({
                'code': 0,
                'data': {
                  'sign': 'S1',
                  'jsonData': 'J%2B1',
                  'partnerid': 'P1',
                },
              }),
            );
          }
          if (options.uri.path == '/booking/order/orderRepay') {
            return _text(
              jsonEncode({
                'code': 0,
                'data': {
                  'sign': 'S2',
                  'jsonData': 'J%2B2',
                  'partnerid': 'P2',
                },
              }),
            );
          }
          if (options.uri.path == '/booking/order/cancel') {
            return _text(jsonEncode({'code': 0, 'msg': 'ok'}));
          }
          return _text('not found', status: 404);
        });

      final client = ShuttleBusClient(
        session,
        dio: dio,
        useSharedCache: false,
        now: () => DateTime(2026, 12, 28, 20, 0),
      );

      final snap1 = await client.fetchSnapshot();
      expect(seenService, ShuttleBusClient.casService);
      expect(seenService, startsWith('http://'));
      expect(snap1.scheduleFor(ShuttleBusDirection.nanhuToHunnan)?.days, hasLength(2));
      expect(snap1.scheduleFor(ShuttleBusDirection.hunnanToNanhu)?.days, hasLength(1));
      expect(snap1.orders, hasLength(1));

      // Second fetch reuses warm JSESSIONID without touching CAS.
      calls.clear();
      await client.fetchSnapshot();
      expect(calls.any((c) => c.contains('pass.neu.edu.cn')), isFalse);

      // Expired session triggers one transparent re-login.
      calls.clear();
      expireNext = true;
      await client.fetchSnapshot();
      expect(calls.any((c) => c.contains('pass.neu.edu.cn')), isTrue);

      final created = await client.createOrder(
        direction: ShuttleBusDirection.nanhuToHunnan,
        bookDate: '2026-12-29',
        slot: const ShuttleBusSlot(id: 368, value: '11:30:00'),
      );
      expect(created.payParams?.paymentUrl, contains('jsonData=J%2B1'));

      final repay = await client.fetchRepayParams('ord-1');
      expect(repay.partnerid, 'P2');

      await client.cancelOrder('ord-1');
    });
  });

  group('ShuttleBusPlugin, card, and page UI', () {
    final sampleSnapshot = ShuttleBusSnapshot(
      fetchedAt: DateTime(2026, 12, 28, 10, 0),
      schedules: {
        ShuttleBusDirection.nanhuToHunnan: const ShuttleBusRouteSchedule(
          direction: ShuttleBusDirection.nanhuToHunnan,
          days: [
            ShuttleBusDaySlots(
              date: '2026-12-29',
              slots: [
                ShuttleBusSlot(id: 368, value: '11:30:00'),
                ShuttleBusSlot(id: 369, value: '16:30:00'),
              ],
            ),
          ],
        ),
        ShuttleBusDirection.hunnanToNanhu: const ShuttleBusRouteSchedule(
          direction: ShuttleBusDirection.hunnanToNanhu,
          days: [
            ShuttleBusDaySlots(
              date: '2026-12-29',
              slots: [ShuttleBusSlot(id: 378, value: '13:30:00')],
            ),
          ],
        ),
      },
      orders: [
        ShuttleBusOrder(
          id: 'ord-booked',
          sn: 'SN-BOOKED',
          ruleId: 56,
          ruleName: '学生班车-南湖',
          bookDate: '2026-12-29',
          periodName: '16:30:00',
          periodStartTime: DateTime(2026, 12, 29, 16, 30),
          status: ShuttleBusOrderStatus.booked,
          canCancel: true,
          cancelCloseTime: DateTime(2026, 12, 29, 4, 30),
          totalPriceFen: 200,
        ),
      ],
    );

    test('PluginService exposes shuttle_bus optional plugin', () async {
      final catalog = await PluginService().fetchCatalog();
      expect(catalog.plugins.any((p) => p.id == shuttleBusPluginId), isTrue);
    });

    testWidgets(
      'ShuttleBusCard renders 1x1, 2x2, 2x4 without overflow',
      (tester) async {
        AppColors.setDesktop(false);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 100,
                    height: 100,
                    child: ShuttleBusCard(
                      size: HomeCardSize.s1x1,
                      defaultDirection: ShuttleBusDirection.nanhuToHunnan,
                      snapshot: sampleSnapshot,
                      now: () => DateTime(2026, 12, 28, 10, 0),
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    height: 190,
                    child: ShuttleBusCard(
                      size: HomeCardSize.s2x2,
                      defaultDirection: ShuttleBusDirection.nanhuToHunnan,
                      snapshot: sampleSnapshot,
                      now: () => DateTime(2026, 12, 28, 10, 0),
                    ),
                  ),
                  SizedBox(
                    width: 380,
                    height: 165,
                    child: ShuttleBusCard(
                      size: HomeCardSize.s2x4,
                      defaultDirection: ShuttleBusDirection.nanhuToHunnan,
                      snapshot: sampleSnapshot,
                      now: () => DateTime(2026, 12, 28, 10, 0),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('校车'), findsWidgets);
        expect(find.text('已预约'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.windows,
      }),
    );

    test('ShuttleBusDisclaimerPrefs persists ackCount and dismissedForever', () async {
      final tmpDir = await Directory.systemTemp.createTemp('shuttle_disclaimer_');
      AccountScope.setStorageRootForTest(tmpDir.path);
      addTearDown(() async {
        AccountScope.setStorageRootForTest(null);
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final prefs1 = ShuttleBusDisclaimerPrefs();
      var state = await prefs1.loadFor('2600001');
      expect(state.ackCount, 0);
      expect(state.shouldShow, isTrue);
      expect(state.allowDontRemind, isFalse);

      // Even if caller passes dontRemind=true on entries 1 & 2, it must be ignored.
      state = await prefs1.recordAck('2600001', dontRemind: true);
      expect(state.ackCount, 1);
      expect(state.dismissedForever, isFalse);
      expect(state.allowDontRemind, isFalse);

      state = await prefs1.recordAck('2600001', dontRemind: true);
      expect(state.ackCount, 2);
      expect(state.dismissedForever, isFalse);
      expect(state.allowDontRemind, isTrue);

      // Clearing snapshot cache must not delete disclaimer preferences.
      await ShuttleBusCache().clear('2600001');

      // Fresh instance reloads persisted count from disk and allows opt-out on 3rd ack.
      final prefs2 = ShuttleBusDisclaimerPrefs();
      state = await prefs2.loadFor('2600001');
      expect(state.ackCount, 2);
      expect(state.allowDontRemind, isTrue);
      expect(state.shouldShow, isTrue);

      state = await prefs2.recordAck('2600001', dontRemind: true);
      expect(state.ackCount, 3);
      expect(state.dismissedForever, isTrue);
      expect(state.shouldShow, isFalse);

      // Separate fresh instance confirms dismissedForever persisted.
      final prefs3 = ShuttleBusDisclaimerPrefs();
      final reloaded = await prefs3.loadFor('2600001');
      expect(reloaded.ackCount, 3);
      expect(reloaded.dismissedForever, isTrue);
      expect(reloaded.shouldShow, isFalse);

      // Other account remains unaffected.
      final other = await prefs3.loadFor('2600002');
      expect(other.ackCount, 0);
      expect(other.shouldShow, isTrue);
    });

    testWidgets(
      'ShuttleBusPage shows mandatory disclaimer twice and allows opt-out on 3rd entry',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);

        AppColors.setDesktop(false);
        final sharedPrefs = ShuttleBusDisclaimerPrefs(persistToDisk: false);

        Future<void> pumpEntry(int index) async {
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                home: ShuttleBusPage(
                  key: ValueKey<String>('shuttle-entry-$index'),
                  session: session,
                  cache: ShuttleBusCache(persistToDisk: false),
                  disclaimerPrefs: sharedPrefs,
                  clientFactory: (s) =>
                      _FakeShuttleBusClient(s, snapshot: sampleSnapshot),
                  now: () => DateTime(2026, 12, 28, 10, 0),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // Entry 1: mandatory, no opt-out checkbox, locked for 10s.
        await pumpEntry(1);
        expect(find.text('校车预约免责声明'), findsOneWidget);
        expect(find.text('以后进入不再提醒'), findsNothing);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, '我已知晓（10s）'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('我已知晓（10s）'));
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        expect(find.text('校车预约免责声明'), findsOneWidget);

        await tester.pump(const Duration(seconds: 5));
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, '我已知晓（5s）'),
              )
              .onPressed,
          isNull,
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, '我已知晓并同意'));
        await tester.pumpAndSettle();
        expect(find.text('校车预约免责声明'), findsNothing);

        // Entry 2: still mandatory with no opt-out checkbox.
        await pumpEntry(2);
        expect(find.text('校车预约免责声明'), findsOneWidget);
        expect(find.text('以后进入不再提醒'), findsNothing);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, '我已知晓并同意'));
        await tester.pumpAndSettle();
        expect(find.text('校车预约免责声明'), findsNothing);

        // Entry 3: checkbox shown but disabled until 10s elapses.
        await pumpEntry(3);
        expect(find.text('校车预约免责声明'), findsOneWidget);
        expect(find.text('以后进入不再提醒'), findsOneWidget);
        final checkboxBefore = tester.widget<Checkbox>(find.byType(Checkbox));
        expect(checkboxBefore.onChanged, isNull);
        expect(checkboxBefore.value, isFalse);

        // Tapping before 10s does not toggle checkbox.
        await tester.tap(find.text('以后进入不再提醒'));
        await tester.pump();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

        // After 10s, checkbox and confirm button unlock.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        final checkboxAfter = tester.widget<Checkbox>(find.byType(Checkbox));
        expect(checkboxAfter.onChanged, isNotNull);

        await tester.tap(find.text('以后进入不再提醒'));
        await tester.pump();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);

        await tester.tap(find.widgetWithText(FilledButton, '我已知晓并同意'));
        await tester.pumpAndSettle();
        expect(find.text('校车预约免责声明'), findsNothing);

        // Entry 4: dismissed forever, dialog no longer appears.
        await pumpEntry(4);
        expect(find.text('校车预约免责声明'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('ShuttleBusPage terms gating, payment launch, and e码通 visibility', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);

      AppColors.setDesktop(false);
      String? launchedPayUrl;
      var ecodeTapped = false;

      // Mobile: onOpenEcode provided -> 出示 e码通 button visible.
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ShuttleBusPage(
              session: session,
              cache: ShuttleBusCache(persistToDisk: false),
              disclaimerPrefs: ShuttleBusDisclaimerPrefs(persistToDisk: false),
              clientFactory: (s) =>
                  _FakeShuttleBusClient(s, snapshot: sampleSnapshot),
              onOpenEcode: () => ecodeTapped = true,
              openPayment: (_, url) async {
                launchedPayUrl = url;
                return false;
              },
              now: () => DateTime(2026, 12, 28, 10, 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Dismiss mandatory 10s disclaimer before interacting with the page.
      expect(find.text('校车预约免责声明'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '我已知晓并同意'));
      await tester.pumpAndSettle();

      expect(find.text('校车预约'), findsOneWidget);
      expect(find.text('出示 e码通'), findsOneWidget);
      await tester.tap(find.text('出示 e码通'));
      expect(ecodeTapped, isTrue);

      await tester.tap(find.text('提交预约并去支付'));
      await tester.pumpAndSettle();
      expect(find.text('学生班车收费标准与须知'), findsOneWidget);

      // 去支付 disabled until checkbox is ticked.
      final payBtnBefore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '去支付'),
      );
      expect(payBtnBefore.onPressed, isNull);

      await tester.tap(find.text('我同意并遵守上述条款'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '去支付'));
      await tester.pumpAndSettle();
      expect(launchedPayUrl, contains('pay.neu.edu.cn/PayPreService/showselect'));
      expect(tester.takeException(), isNull);

      // Desktop: onOpenEcode is null -> 出示 e码通 button hidden.
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ShuttleBusPage(
              session: session,
              cache: ShuttleBusCache(persistToDisk: false),
              clientFactory: (s) =>
                  _FakeShuttleBusClient(s, snapshot: sampleSnapshot),
              now: () => DateTime(2026, 12, 28, 10, 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('出示 e码通'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
