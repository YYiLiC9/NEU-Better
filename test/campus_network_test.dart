import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_exception.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/network/srun_portal_client.dart';
import 'package:neu_better_pro/core/platform/campus_wifi.dart';
import 'package:neu_better_pro/core/platform/windows_wifi.dart';
import 'package:neu_better_pro/core/platform/windows_window.dart';
import 'package:neu_better_pro/core/plugins/campus_network_plugin.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/home/home_card_layout.dart';
import 'package:neu_better_pro/features/home/widgets/campus_network_card.dart';
import 'package:neu_better_pro/features/plugins/campus_network_controller.dart';
import 'package:neu_better_pro/features/plugins/campus_network_format.dart';
import 'package:neu_better_pro/features/plugins/campus_network_page.dart';
import 'package:neu_better_pro/features/plugins/campus_network_provider.dart';
import 'package:neu_better_pro/features/plugins/campus_network_startup.dart';

const _credentials = SavedCredentials(
  username: '20260001',
  password: 'test-only',
);
const _online = SrunStatus(
  online: true,
  clientIp: '192.0.2.9',
  username: '20260001',
  connectionKey: 'test-session',
  balance: 12.5,
  sumBytes: 1048576,
);
const _offline = SrunStatus(online: false, clientIp: '192.0.2.9');
const _ticket = 'ST-test-ipgw';

class _MemorySettings extends AppSettingsStore {
  Map<String, dynamic> json = {};

  @override
  Future<AppSettings> read() async => AppSettings.fromJson(json);

  @override
  Future<void> save(AppSettings settings) async => json = settings.toJson();
}

class _StartupSettings extends AppSettingsStore {
  late AppSettings settings;

  @override
  Future<AppSettings> readForAccount(String account) async {
    expect(account, _credentials.username);
    return settings;
  }
}

class _Wifi extends WindowsWifi {
  String? current;
  CampusWifiException? ssidError;
  bool unavailable = false;
  Future<void> Function(String)? onConnect;
  int attempts = 0;

  @override
  Future<String?> currentSsid({String? preferred}) async {
    if (ssidError case final error?) throw error;
    if (unavailable) throw const WindowsWifiException('没有可用的 Wi-Fi 网卡');
    return current;
  }

  @override
  Future<String?> ipv4Address(String ssid) async =>
      current == ssid ? '192.0.2.9' : null;

  @override
  Future<void> connect(String ssid) async {
    attempts++;
    await onConnect?.call(ssid);
    current = ssid;
  }
}

class _Gateway extends SrunPortalClient {
  SrunStatus next = _offline;
  SrunStatus? systemStatus;
  Future<SrunStatus> Function()? onStatus;
  Future<void> Function()? onLogin;
  Future<void> Function()? onLogout;
  int reads = 0;
  int systemReads = 0;
  int logins = 0;
  int logouts = 0;
  String? sourceAddress;

  @override
  void useSourceAddress(String? ip) => sourceAddress = ip;

  @override
  Future<SrunStatus> status() async {
    if (sourceAddress == null) {
      systemReads++;
      return systemStatus ?? (throw const SrunUnavailable());
    }
    reads++;
    return onStatus != null ? await onStatus!() : next;
  }

  @override
  Future<void> loginWithTicket(String ticket) async {
    expect(ticket, _ticket);
    logins++;
    await onLogin?.call();
    if (sourceAddress == null) {
      systemStatus = _online;
    } else {
      next = _online;
    }
  }

  @override
  Future<void> logout(SrunStatus session) async {
    expect(session.username, _online.username);
    expect(session.clientIp, _online.clientIp);
    logouts++;
    await onLogout?.call();
    if (sourceAddress == null) {
      systemStatus = _offline;
    } else {
      next = _offline;
    }
  }
}

class _SignedOutAuth extends AuthController {
  @override
  AuthState build() => const AuthUnauthenticated();
}

class _TestNetwork {
  _TestNetwork({
    SavedCredentials? saved = _credentials,
    bool supported = true,
    bool desktop = true,
    AppSettings initial = const AppSettings(),
    Future<String?> Function()? wiredAddress,
    Future<void> Function()? requestWifiPermission,
  }) {
    settings = AppSettingsController(store: store, initial: initial);
    controller = CampusNetworkController(
      readCredentials: () async {
        credentialReads++;
        return saved;
      },
      requestGatewayTicket: ({required username, required password}) async {
        ticketRequests++;
        expect(username, _credentials.username);
        expect(password, _credentials.password);
        await onRequestTicket?.call();
        return _ticket;
      },
      account: _credentials.username,
      supported: supported,
      desktop: desktop,
      wiredAddress: wiredAddress,
      wifi: wifi,
      gateway: gateway,
      connectWifiAtStartup: desktop ? wifi.connect : null,
      requestWifiPermission: requestWifiPermission,
    );
  }

  final _Wifi wifi = _Wifi();
  final _Gateway gateway = _Gateway();
  final store = _MemorySettings();
  late final AppSettingsController settings;
  late final CampusNetworkController controller;
  int credentialReads = 0;
  int ticketRequests = 0;
  Future<void> Function()? onRequestTicket;

  Widget scope(Widget widget) => ProviderScope(
    overrides: [
      authControllerProvider.overrideWith(_SignedOutAuth.new),
      appSettingsProvider.overrideWith((_) => settings),
      campusNetworkControllerProvider.overrideWith((_) => controller),
    ],
    child: widget,
  );

  void dispose() {
    controller.dispose();
    settings.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps the local plugin for Windows and Android', () async {
    final directory = await Directory.systemTemp.createTemp(
      'campus_plugin_test_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final cache = File('${directory.path}/catalog.json');
    await cache.writeAsString('''
      {"version":1,"plugins":[{
        "id":"campus-network","name":"Remote replacement","version":"9.0.0",
        "rendererVersion":1,"startPage":"home","pages":{"home":{"body":[]}}
      }]}
    ''');
    final service = PluginService(
      candidates: [File('${directory.path}/plugins.json')],
      cacheCandidates: [cache],
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final manifest = (await service.fetchCatalog()).byId(campusNetworkPluginId);
    expect(manifest, same(campusNetworkPlugin));
    await service.install(manifest!);
    expect(
      await service.readInstalledManifests(),
      contains(campusNetworkPlugin),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      (await service.fetchCatalog()).byId(campusNetworkPluginId),
      same(campusNetworkPlugin),
    );
    expect(
      await service.readInstalledManifests(),
      contains(campusNetworkPlugin),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect((await service.fetchCatalog()).byId(campusNetworkPluginId), isNull);
    expect(await service.readInstalledManifests(), isEmpty);
  });

  test(
    'manual login uses the current Windows Wi-Fi and confirms billing metrics',
    () async {
      final network = _TestNetwork();
      network.wifi.current = 'Campus bridge';
      addTearDown(network.dispose);
      final controller = network.controller;
      final phases = <CampusConnectPhase>[];
      controller.addListener(() => phases.add(controller.phase));
      await controller.loginGateway();
      expect(phases, [
        CampusConnectPhase.checking,
        CampusConnectPhase.login,
        CampusConnectPhase.confirming,
        CampusConnectPhase.idle,
      ]);
      expect(controller.gatewayOnline, isTrue);
      expect(controller.connectionLabel, 'Wi-Fi · Campus bridge');
      expect(controller.balance, 12.5);
      expect(controller.sumBytes, 1048576);
      expect(network.gateway.logins, 1);

      await controller.loginGateway();
      expect(network.wifi.attempts, 0);
      expect(network.gateway.logins, 1);
      expect(network.credentialReads, 1);
      expect(network.ticketRequests, 1);
    },
  );

  test('startup stops at Wi-Fi failure and never reads credentials', () async {
    final network = _TestNetwork();
    addTearDown(network.dispose);
    network.wifi.onConnect = (_) async =>
        throw const WindowsWifiException('无线电已关闭');
    await network.controller.connectAtStartup('NEU');
    expect(network.controller.error, '无线电已关闭');
    expect(network.gateway.reads, 0);
    expect(network.credentialReads, 0);
  });

  test(
    'reports unreachable gateway and login rejection at the correct stages',
    () async {
      final network = _TestNetwork();
      addTearDown(network.dispose);
      network.wifi.current = 'NEU';
      await network.controller.refresh();
      expect(network.controller.canLogin, isTrue);
      network.gateway.onStatus = () async => throw const SrunUnavailable();
      await network.controller.loginGateway();
      expect(network.controller.error, contains('无法访问学校网关'));
      expect(network.controller.statusLabel, '未连接校园网');
      expect(network.controller.canLogin, isFalse);
      expect(network.controller.connectionLabel, 'Wi-Fi · NEU');
      expect(network.credentialReads, 0);
      expect(network.wifi.attempts, 0);
      network.gateway.onStatus = null;
      network.gateway.onLogin = () async => throw const SrunRejected('账户余额不足');
      await network.controller.loginGateway();
      expect(network.controller.error, contains('账户余额不足'));
      expect(network.controller.gatewayOnline, isFalse);
    },
  );

  for (final saved in [
    null,
    const SavedCredentials(username: 'other', password: 'test'),
  ]) {
    test(
      'will not log in with ${saved == null ? 'missing' : 'another account’s'} credentials',
      () async {
        final network = _TestNetwork(saved: saved);
        addTearDown(network.dispose);
        network.wifi.current = 'NEU';
        await network.controller.loginGateway();
        expect(network.controller.error, contains('保存账号密码'));
        expect(network.ticketRequests, 0);
        expect(network.gateway.logins, 0);
      },
    );
  }

  testWidgets('shows the gateway login stages and school metrics', (
    tester,
  ) async {
    final network = _TestNetwork();
    network.wifi.current = 'Campus bridge';
    final statusGate = Completer<SrunStatus>();
    final loginGate = Completer<void>();
    network.gateway.onLogin = () => loginGate.future;

    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('账号'), findsOneWidget);
    expect(find.text('网关IP'), findsOneWidget);
    expect(find.text('Wi-Fi · Campus bridge'), findsOneWidget);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('联机网关后获取更多信息'), findsOneWidget);
    expect(find.text('网费余额'), findsNothing);
    expect(find.text('查看网关明细'), findsNothing);
    expect(find.text('在浏览器查看明细'), findsNothing);
    final usageAnimation = find.descendant(
      of: find.byType(CampusNetworkPage),
      matching: find.byType(AnimatedSize),
    );
    expect(tester.getSize(usageAnimation).height, 0);
    network.gateway.onStatus = () => statusGate.future;
    await tester.tap(find.text('登录网关'));
    await tester.pump();
    expect(find.text('正在检测学校网关…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    network.gateway.onStatus = null;
    statusGate.complete(_offline);
    await tester.pump();
    expect(find.text('正在进行统一身份认证…'), findsOneWidget);
    loginGate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final midRevealHeight = tester.getSize(usageAnimation).height;
    await tester.pumpAndSettle();
    expect(midRevealHeight, greaterThan(0));
    expect(midRevealHeight, lessThan(tester.getSize(usageAnimation).height));
    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('联机网关后获取更多信息'), findsNothing);
    expect(find.text('网费余额'), findsOneWidget);
    expect(find.text('网关已用'), findsOneWidget);
    expect(find.text('查看网关明细'), findsNothing);
    expect(find.text('在浏览器查看明细'), findsNothing);
    expect(find.text('¥12.50'), findsOneWidget);
    expect(find.text('1.05 MB'), findsOneWidget);
    expect(find.text('已用时长'), findsNothing);
    expect(find.text('计费阶段'), findsOneWidget);
    expect(find.text('登录网关'), findsNothing);
    final logout = find.widgetWithText(FilledButton, '登出网关');
    expect(tester.widget<FilledButton>(logout).onPressed, isNotNull);
    expect(
      tester.widget<FilledButton>(logout).style?.backgroundColor?.resolve({}),
      AppColors.nowRed,
    );

    final logoutGate = Completer<void>();
    network.gateway.onLogout = () => logoutGate.future;
    await tester.tap(logout);
    await tester.pump();
    expect(find.text('正在登出网关…'), findsOneWidget);
    logoutGate.complete();
    await tester.pumpAndSettle();
    expect(network.gateway.logouts, 1);
    expect(network.credentialReads, 1);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('登录网关'), findsOneWidget);
    expect(find.text('联机网关后获取更多信息'), findsOneWidget);
    expect(find.text('网费余额'), findsNothing);
    expect(find.text('¥12.50'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'offers the official browser flow when CAS requires verification',
    (tester) async {
      final network = _TestNetwork(desktop: false);
      network.wifi.current = 'NEU';
      network.onRequestTicket = () async =>
          throw const SecondaryVerificationRequired();
      await tester.pumpWidget(
        network.scope(const MaterialApp(home: CampusNetworkPage())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('登录网关'));
      await tester.pumpAndSettle();
      expect(find.textContaining('设备验证'), findsOneWidget);
      expect(find.text('在浏览器完成统一身份认证'), findsOneWidget);
      expect(network.gateway.logins, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('does not redeem a CAS ticket after the gateway IPv4 changes', () async {
    final network = _TestNetwork(wiredAddress: () async => '192.0.2.9');
    addTearDown(network.dispose);
    network.onRequestTicket = () async {
      network.gateway.next = const SrunStatus(
        online: false,
        clientIp: '192.0.2.10',
      );
    };
    await network.controller.loginGateway();
    expect(network.ticketRequests, 1);
    expect(network.gateway.logins, 0);
    expect(network.controller.error, contains('IPv4 已变化'));
  });

  test('logout will not disconnect a different gateway session', () async {
    final network = _TestNetwork(wiredAddress: () async => '192.0.2.9');
    addTearDown(network.dispose);
    network.gateway.next = _online;
    await network.controller.refresh();
    expect(network.controller.canLogout, isTrue);

    network.gateway.next = const SrunStatus(
      online: true,
      clientIp: '192.0.2.9',
      username: '20260001',
      connectionKey: 'new-session',
    );
    await network.controller.logoutGateway();
    expect(network.gateway.logouts, 0);
    expect(network.credentialReads, 0);
    expect(network.controller.gatewayOnline, isTrue);
    expect(network.controller.error, contains('会话已变化'));
  });

  testWidgets('shows the missing password error and permits retry', (
    tester,
  ) async {
    final network = _TestNetwork(saved: null);
    network.wifi.current = 'NEU';
    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录网关'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存账号密码'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '登录网关'))
          .onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'polls only visible expanded cards and shows school metrics at both sizes',
    (tester) async {
      final network = _TestNetwork();
      network.wifi.current = 'NEU';
      final size = ValueNotifier(HomeCardSize.s1x1);
      addTearDown(size.dispose);
      final navigator = GlobalKey<NavigatorState>();
      var opened = false;
      await tester.pumpWidget(
        network.scope(
          MaterialApp(
            navigatorKey: navigator,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.25)),
              child: child!,
            ),
            home: Scaffold(
              body: Center(
                child: ValueListenableBuilder(
                  valueListenable: size,
                  builder: (context, value, _) {
                    final (rows, columns) = spanOf(value);
                    return SizedBox(
                      height: rows * 88,
                      width: columns * 88,
                      child: CampusNetworkCard(
                        size: value,
                        onTap: () => opened = true,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(network.gateway.reads, 0);
      expect(find.byIcon(Icons.router_rounded), findsOneWidget);
      expect(find.text('网'), findsNothing);
      for (final expanded in [HomeCardSize.s2x2, HomeCardSize.s2x4]) {
        network.gateway.next = _offline;
        size.value = expanded;
        await tester.pumpAndSettle();
        await network.controller.refresh();
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.router_rounded), findsOneWidget);
        expect(find.text('网'), findsNothing);
        expect(find.text('联机网关后获取更多信息'), findsOneWidget);
        expect(find.text('网费余额'), findsNothing);
        expect(find.text('网关已用'), findsNothing);

        network.gateway.next = _online;
        await network.controller.refresh();
        await tester.pumpAndSettle();
        expect(find.text('已连接'), findsOneWidget);
        expect(find.text('联机网关后获取更多信息'), findsNothing);
        expect(find.text('网费余额'), findsOneWidget);
        expect(find.text('网关已用'), findsOneWidget);
        expect(find.text('¥12.50'), findsOneWidget);
        expect(find.text('1.05 MB'), findsOneWidget);
        expect(find.textContaining('本次'), findsNothing);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('网费余额'));
      expect(opened, isTrue);
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(network.gateway.reads, greaterThanOrEqualTo(2));

      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Another page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = network.gateway.reads;
      await tester.pump(const Duration(seconds: 31));
      expect(network.gateway.reads, before);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(network.gateway.reads, greaterThan(before));
      size.value = HomeCardSize.s1x1;
      await tester.pumpAndSettle();
      final collapsed = network.gateway.reads;
      await tester.pump(const Duration(seconds: 16));
      expect(network.gateway.reads, collapsed);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the page cannot log in on other platforms', (tester) async {
    final network = _TestNetwork(supported: false);
    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('仅支持 Windows 和 Android'), findsOneWidget);
    expect(find.text('登录网关'), findsNothing);
    expect(find.widgetWithText(FilledButton, '登录网关'), findsNothing);
    expect(network.wifi.attempts, 0);
    await tester.pumpWidget(const SizedBox());
  });

  test('uses the current Ethernet route before attempting Wi-Fi', () async {
    final network = _TestNetwork(wiredAddress: () async => '192.0.2.10');
    addTearDown(network.dispose);
    await network.controller.loginGateway();
    expect(network.wifi.attempts, 0);
    expect(network.gateway.sourceAddress, '192.0.2.10');
    expect(network.gateway.logins, 1);
    expect(network.controller.connectionLabel, '有线网络');
    expect(network.controller.gatewayOnline, isTrue);
  });

  test(
    'detects a campus session on a virtual Windows route without Wi-Fi',
    () async {
      final network = _TestNetwork(wiredAddress: () async => null);
      addTearDown(network.dispose);
      network.wifi.unavailable = true;
      network.gateway.systemStatus = _online;

      await network.controller.refresh();
      expect(network.controller.connectionLabel, '系统当前线路');
      expect(network.controller.gatewayOnline, isTrue);
      expect(network.controller.balance, 12.5);
      expect(network.controller.sumBytes, 1048576);
      expect(network.controller.error, isNull);

      await network.controller.loginGateway();
      expect(network.wifi.attempts, 0);
      expect(network.credentialReads, 0);
      expect(network.gateway.logins, 0);
      expect(network.gateway.systemReads, 2);
    },
  );

  test(
    'releases the source binding when the selected interface cannot reach SRun',
    () async {
      final network = _TestNetwork(wiredAddress: () async => '192.0.2.10');
      addTearDown(network.dispose);
      network.gateway.onStatus = () async => throw const SrunUnavailable();
      network.gateway.systemStatus = _online;

      await network.controller.refresh();
      expect(network.gateway.sourceAddress, isNull);
      expect(network.controller.gatewayOnline, isTrue);
      expect(network.controller.connectionLabel, '有线网络');

      network.gateway.onStatus = null;
      network.gateway.next = _online;
      await network.controller.refresh();
      expect(network.gateway.sourceAddress, '192.0.2.10');
      expect(network.controller.connectionLabel, '有线网络');
    },
  );

  test(
    'logs in through the current virtual route when its gateway is offline',
    () async {
      final network = _TestNetwork(wiredAddress: () async => null);
      addTearDown(network.dispose);
      network.gateway.systemStatus = _offline;
      await network.controller.refresh();
      expect(network.controller.gatewayOnline, isFalse);

      await network.controller.loginGateway();
      expect(network.wifi.attempts, 0);
      expect(network.gateway.sourceAddress, isNull);
      expect(network.gateway.logins, 1);
      expect(network.controller.connectionLabel, '系统当前线路');
      expect(network.controller.gatewayOnline, isTrue);
    },
  );

  test(
    'startup falls back to the configured Wi-Fi when IPGW is unreachable',
    () async {
      final network = _TestNetwork(wiredAddress: () async => '192.0.2.10');
      addTearDown(network.dispose);
      network.gateway.onStatus = () async {
        if (network.gateway.sourceAddress == '192.0.2.10') {
          throw const SrunUnavailable();
        }
        return network.gateway.next;
      };
      await network.controller.connectAtStartup('NEU');
      expect(network.wifi.attempts, 1);
      expect(network.gateway.sourceAddress, '192.0.2.9');
      expect(network.controller.connectionLabel, 'Wi-Fi · NEU');
      expect(network.controller.gatewayOnline, isTrue);
      await network.controller.refresh();
      expect(network.controller.gatewayOnline, isTrue);
    },
  );

  testWidgets(
    'Android lays out gateway use vertically with reduced motion on a small screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final network = _TestNetwork(desktop: false);
      network.wifi.current = 'NEU-mobile';
      await tester.pumpWidget(
        network.scope(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: const TextScaler.linear(1.45),
              ),
              child: child!,
            ),
            home: const CampusNetworkPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.text('未连接'), findsOneWidget);
      expect(find.text('Wi-Fi · NEU-mobile'), findsOneWidget);
      expect(find.text('联机网关后获取更多信息'), findsOneWidget);
      expect(find.text('网费余额'), findsNothing);
      expect(find.text('本次流量'), findsNothing);
      await tester.tap(find.text('登录网关'));
      await tester.pumpAndSettle();
      expect(network.gateway.logins, 1);
      expect(find.text('已连接'), findsOneWidget);
      expect(network.wifi.attempts, 0);
      expect(find.text('联机网关后获取更多信息'), findsNothing);
      expect(
        tester.getTopLeft(find.text('网费余额')).dy,
        lessThan(tester.getTopLeft(find.text('网关已用')).dy),
      );
      expect(find.byType(AnimatedSize), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'Android checks IPGW only on the recognized campus Wi-Fi names',
    () async {
      final network = _TestNetwork(desktop: false);
      addTearDown(network.dispose);
      for (final ssid in ['NEU', 'neu-mobile', 'NEU－mobile', 'NEU2.4G']) {
        network.wifi.current = ssid;
        await network.controller.refresh();
        expect(network.controller.connectionLabel, 'Wi-Fi · $ssid');
        expect(network.controller.canLogin, isTrue);
      }
      expect(network.gateway.reads, 4);
      for (final ssid in [null, 'Home', 'NEU-Guest', 'NEU2.4G-Guest']) {
        network.wifi.current = ssid;
        await network.controller.refresh();
        expect(network.controller.statusLabel, '未连接校园网');
        expect(network.controller.canLogin, isFalse);
      }
      expect(network.gateway.reads, 4);
      expect(network.gateway.systemReads, 0);
      expect(network.credentialReads, 0);
    },
  );

  test('Android keeps campus Wi-Fi status when IPGW is unreachable', () async {
    final network = _TestNetwork(desktop: false);
    addTearDown(network.dispose);
    network.wifi.current = 'NEU2.4G';
    network.gateway.onStatus = () async => throw const SrunUnavailable();
    await network.controller.refresh();
    expect(network.controller.statusLabel, '已连接校园网 · 网关状态未知');
    expect(network.controller.error, contains('无法访问学校网关'));
    expect(network.controller.canLogin, isFalse);
    expect(network.gateway.systemReads, 0);
  });

  test(
    'Windows distinguishes a gateway error response from no connection',
    () async {
      final network = _TestNetwork();
      addTearDown(network.dispose);
      network.wifi.current = 'NEU';
      network.gateway.onStatus = () async => throw const SrunRejected('系统维护中');
      await network.controller.refresh();
      expect(network.controller.statusLabel, '已连接校园网 · 网关状态未知');
      expect(network.controller.error, '系统维护中');
      expect(network.controller.canLogin, isFalse);
      expect(network.gateway.systemReads, 0);
    },
  );

  testWidgets('Android requests location only after an explicit click', (
    tester,
  ) async {
    late final _TestNetwork network;
    var requests = 0;
    network = _TestNetwork(
      desktop: false,
      requestWifiPermission: () async {
        requests++;
        network.wifi.ssidError = null;
      },
    );
    network.wifi.current = 'NEU';
    network.wifi.ssidError = const CampusWifiPermissionRequired('需要精确位置权限');
    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();
    expect(requests, 0);
    expect(network.gateway.reads, 0);
    expect(find.text('需要精确位置权限'), findsOneWidget);
    await tester.tap(find.text('授权识别 Wi-Fi'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('授权识别 Wi-Fi'), findsNothing);
    expect(find.text('Wi-Fi · NEU'), findsOneWidget);
    expect(network.controller.canLogin, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Windows exposes the boot switch only when app startup is enabled',
    (tester) async {
      for (final autoStart in [false, true]) {
        final network = _TestNetwork(
          initial: AppSettings(autoStart: autoStart),
        );
        await tester.pumpWidget(
          network.scope(const MaterialApp(home: CampusNetworkPage())),
        );
        await tester.pumpAndSettle();
        final tile = tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, '开机自动连接校园网'),
        );
        expect(tile.onChanged != null, autoStart);
        tile.onChanged?.call(true);
        expect(network.settings.campusAutoConnect, autoStart);
        expect(
          network.settings.settings
              .copyWith(autoStart: false)
              .campusAutoConnect,
          isFalse,
        );
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  test(
    'startup only reads the scoped settings and respects both flags',
    () async {
      final store = _StartupSettings();
      var attempts = 0;
      for (final flags in [
        const AppSettings(campusAutoConnect: true),
        const AppSettings(autoStart: true),
        const AppSettings(autoStart: true, campusAutoConnect: true),
      ]) {
        store.settings = AppSettings.fromJson(flags.toJson());
        await connectCampusNetworkAtStartup(
          sessionAccount: _credentials.username,
          readCredentials: () async => _credentials,
          settingsStore: store,
          connect: (settings, account, credentials) async {
            attempts++;
            expect(settings.campusAutoConnect, isTrue);
            expect(account, _credentials.username);
            expect(credentials, same(_credentials));
          },
        );
      }
      expect(attempts, 1);
    },
  );

  testWidgets('does not poll cards outside the scroll viewport', (
    tester,
  ) async {
    final network = _TestNetwork();
    network.wifi.current = 'NEU';
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      network.scope(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  const SizedBox(height: 900),
                  SizedBox(
                    height: 176,
                    width: 176,
                    child: CampusNetworkCard(
                      size: HomeCardSize.s2x2,
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(network.gateway.reads, 0);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(network.gateway.reads, 1);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    expect(network.gateway.reads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  test('decimal traffic and duration formatting match NEU billing', () {
    expect(formatCampusTraffic(1000000000), '1.00 GB');
    expect(formatCampusTraffic(1048576), '1.05 MB');
    expect(formatCampusTraffic(950), '950 B');
    expect(formatCampusTraffic(null), '—');
    expect(formatCampusDuration(45), '45秒');
    expect(formatCampusDuration(1800), '30分');
    expect(formatCampusDuration(9000), '2小时30分');
    expect(formatCampusDuration(90000), '1天1小时');
    expect(formatCampusDuration(null), '—');
  });

  testWidgets('warns and asks confirmation before logging out a different account', (
    tester,
  ) async {
    final network = _TestNetwork();
    network.wifi.current = 'NEU';
    network.gateway.next = const SrunStatus(
      online: true,
      clientIp: '192.0.2.9',
      username: 'other_student@neu',
      connectionKey: 'other-session',
      balance: 8.0,
      sumBytes: 500000000,
    );
    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();
    expect(network.controller.isDifferentAccountOnline, isTrue);
    expect(find.textContaining('other_student@neu'), findsOneWidget);

    await tester.tap(find.text('登出网关'));
    await tester.pumpAndSettle();
    expect(find.text('确认登出其他账号？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(network.gateway.logouts, 0);
    await tester.pumpWidget(const SizedBox());
  });

  test('desktop auto-reconnect backs off and pauses on overdue or manual logout', () async {
    final wifi = _Wifi()..current = 'NEU';
    final gateway = _Gateway()..next = _online;
    var loginsAttempted = 0;
    final ctrl = CampusNetworkController(
      readCredentials: () async => _credentials,
      requestGatewayTicket: ({required username, required password}) async =>
          _ticket,
      account: _credentials.username,
      supported: true,
      desktop: true,
      wifi: wifi,
      gateway: gateway,
      reconnectBackoff: const [
        Duration(milliseconds: 20),
        Duration(milliseconds: 20),
      ],
      initialAutoReconnect: true,
    );
    addTearDown(ctrl.dispose);
    ctrl.attach();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(ctrl.gatewayOnline, isTrue);

    // Drop offline and trigger E2616 overdue circuit-breaker.
    gateway.next = _offline;
    gateway.onLogin = () async {
      loginsAttempted++;
      throw const SrunRejected('校园网账号已欠费。（E2616）', errorCode: 'E2616');
    };
    await ctrl.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      loginsAttempted,
      1,
      reason:
          'online=${ctrl.gatewayOnline} err=${ctrl.error} paused=${ctrl.autoReconnectPausedReason} phase=${ctrl.phase} attempts=${ctrl.reconnectAttempts}',
    );
    expect(ctrl.autoReconnectPausedReason, contains('E2616'));

    // Resume and verify manual logout also pauses auto-reconnect.
    gateway.onLogin = null;
    gateway.next = _online;
    ctrl.resumeAutoReconnect();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.autoReconnectPausedReason, isNull);
    await ctrl.logoutGateway();
    expect(ctrl.autoReconnectPausedReason, contains('手动登出'));
  });

  test('AppSettings persists campusAutoReconnect and validates campusBindIp', () {
    const defaults = AppSettings();
    expect(defaults.campusAutoReconnect, isFalse);
    expect(defaults.campusBindIp, '');

    final saved = defaults.copyWith(
      campusAutoReconnect: true,
      campusBindIp: '10.10.1.5',
    );
    final restored = AppSettings.fromJson(saved.toJson());
    expect(restored.campusAutoReconnect, isTrue);
    expect(restored.campusBindIp, '10.10.1.5');

    final invalid = AppSettings.fromJson(const {
      'campusBindIp': '127.0.0.1',
    });
    expect(invalid.campusBindIp, '');
  });

  test('AppSettings persists campusBackgroundKeepalive with reconnect and tray invariants', () {
    const defaults = AppSettings();
    expect(defaults.campusBackgroundKeepalive, isFalse);

    // Requires both campusAutoReconnect and showTrayIcon.
    expect(
      defaults.copyWith(campusBackgroundKeepalive: true).campusBackgroundKeepalive,
      isFalse,
    );
    expect(
      defaults
          .copyWith(
            campusAutoReconnect: true,
            showTrayIcon: false,
            campusBackgroundKeepalive: true,
          )
          .campusBackgroundKeepalive,
      isFalse,
    );

    final enabled = defaults.copyWith(
      campusAutoReconnect: true,
      showTrayIcon: true,
      campusBackgroundKeepalive: true,
    );
    expect(enabled.campusBackgroundKeepalive, isTrue);
    final restored = AppSettings.fromJson(enabled.toJson());
    expect(restored.campusBackgroundKeepalive, isTrue);

    // Disabling auto-reconnect or tray icon clears keepalive in copyWith and fromJson.
    expect(
      enabled.copyWith(campusAutoReconnect: false).campusBackgroundKeepalive,
      isFalse,
    );
    expect(
      enabled.copyWith(showTrayIcon: false).campusBackgroundKeepalive,
      isFalse,
    );
    expect(
      AppSettings.fromJson(const {
        'campusAutoReconnect': false,
        'showTrayIcon': true,
        'campusBackgroundKeepalive': true,
      }).campusBackgroundKeepalive,
      isFalse,
    );
  });

  test('buildWindowsTrayTooltip and WindowsTrayCampusState format cleanly', () {
    expect(buildWindowsTrayTooltip(), 'NEU Better');
    expect(
      buildWindowsTrayTooltip(
        dormRemain: '49 度',
        campusOnline: true,
        campusTraffic: '12.34 GB',
      ),
      '寝室用电 49 度\n校园网已连 12.34 GB',
    );
    expect(
      buildWindowsTrayTooltip(dormRemain: '49 度', campusOnline: false),
      '寝室用电 49 度\n校园网未登录',
    );
    expect(
      buildWindowsTrayTooltip(
        campusOnline: null,
        campusStatusLabel: '正在检测学校网关…',
        campusKeepalive: true,
      ),
      '正在检测学校网关…',
    );

    const a = WindowsTrayCampusState(
      visible: true,
      statusLabel: '校园网：已连接',
      canLogin: false,
      canLogout: true,
      busy: false,
    );
    const b = WindowsTrayCampusState(
      visible: true,
      statusLabel: '校园网：已连接',
      canLogin: false,
      canLogout: true,
      busy: false,
    );
    expect(a, equals(b));
    expect(a.toMap(), {
      'visible': true,
      'statusLabel': '校园网：已连接',
      'canLogin': false,
      'canLogout': true,
      'busy': false,
    });
  });

  test('desktop background keepalive keeps polling and auto-reconnecting while detached', () async {
    final wifi = _Wifi()..current = 'NEU';
    final gateway = _Gateway()..next = _online;
    var logins = 0;
    final ctrl = CampusNetworkController(
      readCredentials: () async => _credentials,
      requestGatewayTicket: ({required username, required password}) async =>
          _ticket,
      account: _credentials.username,
      supported: true,
      desktop: true,
      wifi: wifi,
      gateway: gateway,
      initialAutoReconnect: true,
      initialBackgroundKeepalive: true,
      backgroundPollInterval: const Duration(milliseconds: 25),
      reconnectBackoff: const [Duration(milliseconds: 15)],
    );
    addTearDown(ctrl.dispose);

    // Wait for initial microtask-started background poll without calling attach().
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ctrl.backgroundKeepaliveEnabled, isTrue);
    expect(ctrl.gatewayOnline, isTrue);

    // Simulate drop while still detached (_viewCount == 0).
    gateway.next = _offline;
    gateway.onLogin = () async {
      logins++;
    };
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(logins, greaterThanOrEqualTo(1));
    expect(ctrl.gatewayOnline, isTrue);

    // Turning off keepalive stops background polling; let any in-flight refresh finish first.
    ctrl.configureBackgroundKeepalive(false);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final readsAfterStop = gateway.reads;
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(gateway.reads, readsAfterStop);
  });

  testWidgets('Windows gates background keepalive switch on auto-reconnect and tray icon', (
    tester,
  ) async {
    final network = _TestNetwork(
      initial: const AppSettings(
        showTrayIcon: true,
        campusAutoReconnect: false,
      ),
    );
    await tester.pumpWidget(
      network.scope(const MaterialApp(home: CampusNetworkPage())),
    );
    await tester.pumpAndSettle();

    final finder = find.widgetWithText(SwitchListTile, '最小化到托盘保持保活');
    await tester.scrollUntilVisible(finder, 300);
    expect(tester.widget<SwitchListTile>(finder).onChanged, isNull);

    network.settings.setCampusAutoReconnect(true);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(finder).onChanged, isNotNull);

    tester.widget<SwitchListTile>(finder).onChanged!(true);
    await tester.pumpAndSettle();
    expect(network.settings.campusBackgroundKeepalive, isTrue);

    network.settings.setShowTrayIcon(false);
    await tester.pumpAndSettle();
    expect(network.settings.campusBackgroundKeepalive, isFalse);
    expect(tester.widget<SwitchListTile>(finder).onChanged, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
