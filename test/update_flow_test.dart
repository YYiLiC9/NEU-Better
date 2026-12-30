import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_flow.dart';
import 'package:neu_better_pro/core/update/update_manager.dart';
import 'package:neu_better_pro/core/update/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const updaterChannel = MethodChannel('neu_better/updater');
  const notificationsChannel = MethodChannel('neu_better/notifications');

  PlatformException? installFailure;
  late bool installOk;
  late bool canInstall;
  late bool autoFlag;
  late String installStatus;
  late String downloadState;
  late List<Map<Object?, Object?>?> installArgs;
  late List<MethodCall> startDownloadCalls;
  late List<MethodCall> notificationCalls;

  void resetManager() {
    final manager = UpdateManager.instance;
    manager.info = null;
    manager.readyVersion = null;
    manager.downloading = false;
    manager.background = false;
    manager.automaticReady = false;
    manager.promptedReady = false;
    manager.error = null;
    manager.errorCode = null;
    manager.partialBytes = 0;
    manager.totalBytes = 0;
  }

  setUp(() {
    resetManager();
    debugResetPendingInstallForTesting();
    UpdateManager.debugIsAndroid = true;
    UpdateManager.debugAndroidSourcesOverride = (asset) async => [asset.url];
    notificationCalls = [];
    installFailure = null;
    installOk = false;
    canInstall = true;
    autoFlag = false;
    installStatus = 'need_permission';
    downloadState = 'ready';
    installArgs = [];
    startDownloadCalls = [];
    final manager = UpdateManager.instance;
    manager.info = const UpdateManifest('99.0.0', 99, '', {
      UpdateTarget.android: UpdateAsset(
        'neu-better.apk',
        'https://github.com/YYiLiC9/NEU-Better/releases/download/v99.0.0/neu-better.apk',
        1024,
        '',
      ),
      UpdateTarget.windowsPortable: UpdateAsset(
        'neu-better.zip',
        'https://github.com/YYiLiC9/NEU-Better/releases/download/v99.0.0/neu-better.zip',
        1024,
        '',
      ),
    });
    manager.readyVersion = '99.0.0';

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updaterChannel, (call) async {
      switch (call.method) {
        case 'installUpdate':
          installArgs.add(
            (call.arguments as Map?)?.cast<Object?, Object?>(),
          );
          if (installOk) return 'ok';
          final failure = installFailure;
          if (failure != null) throw failure;
          return installStatus;
        case 'updateDownloadStatus':
          return <String, dynamic>{
            'state': downloadState,
            'version': '99.0.0',
            'size': 1024,
            'received': downloadState == 'ready' ? 1024 : 128,
            'error': null,
            'errorCode': null,
            'auto': autoFlag,
          };
        case 'setAutomaticInstall':
          final args = (call.arguments as Map?)?.cast<Object?, Object?>();
          autoFlag = args?['automatic'] == true;
          return null;
        case 'canInstallPackages':
          return canInstall;
        case 'openInstallPermission':
          return true;
        case 'startUpdateDownload':
          startDownloadCalls.add(call);
          downloadState = 'ready';
          return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(notificationsChannel, (call) async {
      notificationCalls.add(call);
      return true;
    });
  });

  tearDown(() {
    debugResetPendingInstallForTesting();
    UpdateManager.debugIsAndroid = null;
    UpdateManager.debugAndroidSourcesOverride = null;
    resetManager();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updaterChannel, null);
    messenger.setMockMethodCallHandler(notificationsChannel, null);
  });

  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    return hostContext;
  }

  testWidgets('signature_mismatch 弹出卸载引导弹窗与打开发布页按钮', (tester) async {
    installFailure = PlatformException(
      code: 'signature_mismatch',
      message: '安装包签名和已安装应用不匹配',
    );
    final context = await pumpHost(tester);

    final installFuture = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('需要卸载旧版本后安装'), findsOneWidget);
    expect(find.textContaining('卸载会清除本机数据'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '打开发布页'), findsOneWidget);
    expect(find.text('知道了'), findsNothing);
    expect(find.text('重试'), findsNothing);

    // 绝不点击「打开发布页」，避免 ExternalUrl.open 拉起真实浏览器；统一用「稍后」关闭。
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '打开发布页'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await installFuture;
    expect(find.text('需要卸载旧版本后安装'), findsNothing);
  });

  testWidgets('signature_mismatch 优先于文案匹配且兜底文案匹配仍生效', (tester) async {
    // 非中文提示但错误码为 signature_mismatch，同样应弹卸载引导。
    installFailure = PlatformException(
      code: 'signature_mismatch',
      message: 'INSTALL_FAILED_UPDATE_INCOMPATIBLE',
    );
    final context = await pumpHost(tester);

    final installFuture = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('需要卸载旧版本后安装'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '打开发布页'), findsOneWidget);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await installFuture;
    expect(find.text('需要卸载旧版本后安装'), findsNothing);
  });

  testWidgets('version_too_low 显示版本号弹窗且不出现重试循环', (tester) async {
    installFailure = PlatformException(
      code: 'version_too_low',
      message: '安装包版本号(11)不高于当前版本(12)',
    );
    final context = await pumpHost(tester);

    final installFuture = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('安装包版本号不高于当前版本'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '打开发布页'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(find.text('更新包下载未完成'), findsNothing);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await installFuture;
    expect(find.text('安装包版本号不高于当前版本'), findsNothing);
  });

  testWidgets('package_mismatch 显示安装包不匹配弹窗与打开发布页', (tester) async {
    installFailure = PlatformException(
      code: 'package_mismatch',
      message: '安装包应用标识不匹配',
    );
    final context = await pumpHost(tester);

    final installFuture = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('安装包与应用不匹配'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '打开发布页'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await installFuture;
    expect(find.text('安装包与应用不匹配'), findsNothing);
  });

  testWidgets('前台下载遇 signature_mismatch 直接弹卸载引导且不重试下载', (tester) async {
    var startCalls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updaterChannel, (call) async {
      switch (call.method) {
        case 'startUpdateDownload':
          startCalls++;
          return null;
        case 'updateDownloadStatus':
          return <String, dynamic>{
            'state': 'failed',
            'version': '99.0.0',
            'size': 1024,
            'received': 128,
            'error': '安装包签名和已安装应用不匹配',
            'errorCode': 'signature_mismatch',
            'auto': false,
          };
      }
      return null;
    });
    final context = await pumpHost(tester);

    final flow = debugDownloadWithRetryForTesting(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('需要卸载旧版本后安装'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '打开发布页'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(find.text('更新包下载未完成'), findsNothing);
    expect(startCalls, 1);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await flow;
    expect(find.text('需要卸载旧版本后安装'), findsNothing);
    expect(startCalls, 1);
  });

  testWidgets('showWindowsUpdateResult 显示标题与详情并可关闭', (tester) async {
    final hostKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: hostKey,
        home: const Scaffold(body: Text('host')),
      ),
    );
    showWindowsUpdateResult(
      hostKey.currentContext!,
      '上次 Windows 更新未能完成：\n拒绝访问。',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Windows 更新结果'), findsOneWidget);
    expect(find.textContaining('拒绝访问'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Windows 更新结果'), findsNothing);
  });

  testWidgets('发现新版本弹窗渲染 Markdown 更新说明且小屏超长说明不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final longNotes = StringBuffer(
      '## 新增功能\n\n- 支持 **Markdown** 渲染与 `mirrors.json` 镜像。\n\n### 详情\n',
    );
    for (var i = 1; i <= 100; i++) {
      longNotes.writeln('- 第 $i 条更新说明 [详情](https://example.com/$i)');
    }
    final manifest = UpdateManifest(
      '0.5.3',
      10,
      longNotes.toString(),
      const {},
      tag: 'v0.5.3',
    );

    final context = await pumpHost(tester);
    final future = debugShowAvailableForTesting(context, manifest);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.text('发现新版本 v0.5.3'), findsOneWidget);
    expect(find.textContaining('## 新增功能', findRichText: true), findsNothing);
    expect(find.text('新增功能'), findsOneWidget);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.widgetWithText(FilledButton, '立即更新'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '后台下载'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '稍后'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('立即更新')).dy <= 640, isTrue);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;
    expect(tester.takeException(), isNull);
    expect(find.text('发现新版本 v0.5.3'), findsNothing);
  });

  testWidgets('发现新版本空更新说明显示兜底提示', (tester) async {
    final context = await pumpHost(tester);
    final future = debugShowAvailableForTesting(
      context,
      const UpdateManifest('0.5.3', 10, '', {}),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('暂无更新说明'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;
  });

  testWidgets('后台下载以 automatic=false 启动且不自动调起安装器', (tester) async {
    UpdateManager.instance.readyVersion = null;
    downloadState = 'downloading';
    final context = await pumpHost(tester);

    final future = debugShowAvailableForTesting(
      context,
      UpdateManager.instance.info!,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.widgetWithText(TextButton, '后台下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;
    await tester.pump(const Duration(milliseconds: 600));

    expect(startDownloadCalls, hasLength(1));
    final args =
        (startDownloadCalls.single.arguments as Map).cast<Object?, Object?>();
    expect(args['automatic'], isFalse);
    expect(autoFlag, isFalse);
    expect(installArgs, isEmpty);
  });

  testWidgets('need_permission 点「稍后」清除 auto 且回前台不再自动安装', (tester) async {
    autoFlag = true;
    final context = await pumpHost(tester);

    final future = installUpdate(context, automatic: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('需要允许安装应用'), findsOneWidget);
    expect(autoFlag, isFalse);

    await tester.tap(find.text('稍后'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;

    expect(installArgs, hasLength(1));
    expect(find.text('需要允许安装应用'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(installArgs, hasLength(1));
  });

  testWidgets('need_permission 点「去授权」后已授权返回前台自动续装一次', (tester) async {
    canInstall = false;
    final context = await pumpHost(tester);

    final future = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('去授权'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;

    expect(installArgs, hasLength(1));
    expect(find.text('需要允许安装应用'), findsNothing);

    canInstall = true;
    installOk = true;
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(installArgs, hasLength(2));
    expect(installArgs.last?['automatic'], isFalse);
    expect(find.text('需要允许安装应用'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(installArgs, hasLength(2));
  });

  testWidgets('need_permission 去授权返回后仍未授权只提示一次且不循环', (tester) async {
    canInstall = false;
    final context = await pumpHost(tester);

    final future = installUpdate(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('去授权'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await future;

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.paused,
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(installArgs, hasLength(1));
    expect(
      find.textContaining('尚未授予安装应用权限'),
      findsOneWidget,
    );

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(installArgs, hasLength(1));
  });

  testWidgets('not_foreground 返回后仅在切出再切回前台时重试一次', (tester) async {
    var calls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updaterChannel, (call) async {
      if (call.method == 'installUpdate') {
        calls++;
        return calls == 1 ? 'not_foreground' : 'ok';
      }
      if (call.method == 'updateDownloadStatus') {
        return <String, dynamic>{
          'state': 'ready',
          'version': '99.0.0',
          'size': 1024,
          'received': 1024,
          'error': null,
          'errorCode': null,
          'auto': false,
        };
      }
      return null;
    });
    final context = await pumpHost(tester);

    await installUpdate(context);
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, 1);

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, 1);

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, 2);
  });
}
