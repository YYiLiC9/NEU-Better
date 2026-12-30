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

  late PlatformException installFailure;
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
    UpdateManager.debugIsAndroid = true;
    UpdateManager.debugAndroidSourcesOverride = (asset) async => [asset.url];
    notificationCalls = [];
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
          throw installFailure;
        case 'updateDownloadStatus':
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
    messenger.setMockMethodCallHandler(notificationsChannel, (call) async {
      notificationCalls.add(call);
      return true;
    });
  });

  tearDown(() {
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
}
