import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/auth/session_store.dart';
import 'package:neu_better_pro/core/plugins/plugin_models.dart';
import 'package:neu_better_pro/core/plugins/plugin_registry.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/home/home_page.dart';

class _TestSessionStore implements SessionStore {
  _TestSessionStore(this.session);

  final AuthSession session;

  @override
  Future<AuthSession?> read() async => session;

  @override
  Future<void> save(AuthSession session) async {}

  @override
  Future<void> clear() async {}
}

class _TestCredentialStore implements CredentialStore {
  @override
  Future<SavedCredentials?> read() async => null;

  @override
  Future<void> save(SavedCredentials value) async {}

  @override
  Future<void> clear() async {}
}

class _FakePluginRegistry extends PluginRegistry {
  _FakePluginRegistry(this._versions);

  final Map<String, String> _versions;

  @override
  Map<String, String> get installed => _versions;

  @override
  Future<void> load() async {}
}

class _FakePluginService extends PluginService {
  _FakePluginService({
    this.manifests = const <PluginManifest>[],
    Map<String, String> installed = const <String, String>{},
  }) : super(registry: _FakePluginRegistry(installed), appVersion: 'test');

  final List<PluginManifest> manifests;

  @override
  Future<PluginCatalog> fetchCatalog({bool force = false}) async =>
      PluginCatalog(version: 1, plugins: manifests);

  @override
  Future<List<PluginManifest>> readInstalledManifests() async => manifests;
}

PluginManifest _manifest(String id) => PluginManifest(
  id: id,
  name: '演示插件',
  description: '演示插件',
  version: '1.0.0',
  minAppVersion: '1.0.0',
  rendererVersion: 1,
  startPage: 'home',
  pages: const <String, PluginPageSpec>{
    'home': PluginPageSpec(title: '首页', body: <PluginComponentSpec>[]),
  },
  raw: const <String, Object?>{},
);

AuthSession _session(String studentId) => AuthSession(
  studentId: studentId,
  displayName: '测试同学',
  cookies: const <String, String>{'pass.neu.edu.cn': 'JSESSIONID=abc'},
  createdAt: DateTime.utc(2026, 12, 17, 8),
  source: 'cas',
);

List<File> _scopedFiles(String studentId, String fileName) =>
    AccountScope.scopedFiles(fileName, account: studentId);

void _cleanupAccount(String studentId) {
  for (final name in <String>['home_layout.json', 'plugin_placements.json']) {
    for (final file in _scopedFiles(studentId, name)) {
      if (file.existsSync()) file.deleteSync();
    }
  }
}

void _useMobileViewport(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

void _useDesktopViewport(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(1280, 900);
  addTearDown(tester.view.reset);
}

Finder _card(String id) => find.byKey(ValueKey<String>('card-$id'));

Finder _cardAction(String id, String tooltip) =>
    find.descendant(of: _card(id), matching: find.byTooltip(tooltip));

Future<void> _settleIo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpHomeApp(
  WidgetTester tester, {
  required String studentId,
  required _FakePluginService pluginService,
  String readyCardId = 'dorm',
}) async {
  final session = _session(studentId);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        homePluginServiceProvider.overrideWithValue(pluginService),
        sessionStoreProvider.overrideWithValue(_TestSessionStore(session)),
        credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
      ],
      child: const NeuBetterApp(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  for (var i = 0; i < 30 && _card(readyCardId).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(_card(readyCardId), findsOneWidget);
}

Future<void> _restartHomeApp(
  WidgetTester tester, {
  required String studentId,
  required _FakePluginService pluginService,
  String readyCardId = 'dorm',
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  await _pumpHomeApp(
    tester,
    studentId: studentId,
    pluginService: pluginService,
    readyCardId: readyCardId,
  );
}

void main() {
  final androidOnly = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('mobile deletion of a builtin card survives restart', (
    tester,
  ) async {
    const studentId = 'mobile_delete_persist_test';
    _cleanupAccount(studentId);
    addTearDown(() => _cleanupAccount(studentId));
    _useMobileViewport(tester);
    final service = _FakePluginService();

    await _pumpHomeApp(tester, studentId: studentId, pluginService: service);
    expect(_card('notify'), findsOneWidget);

    await tester.longPress(find.text('通知'));
    await tester.pumpAndSettle();
    await tester.tap(_cardAction('notify', '删除卡片'));
    await tester.pumpAndSettle();
    await _settleIo(tester);
    expect(_card('notify'), findsNothing);
    expect(_card('dorm'), findsOneWidget);
    expect(_card('mail'), findsOneWidget);

    await _restartHomeApp(tester, studentId: studentId, pluginService: service);
    expect(_card('notify'), findsNothing);
    expect(_card('dorm'), findsOneWidget);
    expect(_card('mail'), findsOneWidget);
  }, variant: androidOnly);

  testWidgets('mobile plugin card added from gallery survives restart', (
    tester,
  ) async {
    const studentId = 'mobile_plugin_persist_test';
    _cleanupAccount(studentId);
    addTearDown(() => _cleanupAccount(studentId));
    _useMobileViewport(tester);
    final manifest = _manifest('demo');
    final service = _FakePluginService(
      manifests: <PluginManifest>[manifest],
      installed: const <String, String>{'demo': '1.0.0'},
    );

    await _pumpHomeApp(tester, studentId: studentId, pluginService: service);
    expect(_card('demo'), findsNothing);

    await tester.tap(find.byTooltip('添加卡片'));
    await tester.pumpAndSettle();
    expect(find.text('插件库'), findsOneWidget);
    expect(find.text('已添加'), findsNWidgets(3));
    expect(find.widgetWithText(FilledButton, '添加'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    await _settleIo(tester);
    expect(find.widgetWithText(FilledButton, '添加'), findsNothing);

    await _restartHomeApp(tester, studentId: studentId, pluginService: service);
    expect(_card('demo'), findsOneWidget);
  }, variant: androidOnly);

  testWidgets('mobile card resize survives restart', (tester) async {
    const studentId = 'mobile_resize_persist_test';
    _cleanupAccount(studentId);
    addTearDown(() => _cleanupAccount(studentId));
    _useMobileViewport(tester);
    final service = _FakePluginService();

    await _pumpHomeApp(tester, studentId: studentId, pluginService: service);
    final initialWidth = tester.getSize(_card('dorm')).width;

    await tester.longPress(find.text('余额中心'));
    await tester.pumpAndSettle();
    await tester.tap(_cardAction('dorm', '调整尺寸'));
    await tester.pumpAndSettle();
    await _settleIo(tester);
    final resizedWidth = tester.getSize(_card('dorm')).width;
    expect(resizedWidth, greaterThan(initialWidth));

    await _restartHomeApp(tester, studentId: studentId, pluginService: service);
    expect(tester.getSize(_card('dorm')).width, closeTo(resizedWidth, 0.5));
  }, variant: androidOnly);

  testWidgets(
    'mobile startup keeps an existing saved layout without placement records',
    (tester) async {
      const studentId = 'mobile_legacy_layout_test';
      _cleanupAccount(studentId);
      addTearDown(() => _cleanupAccount(studentId));
      _useMobileViewport(tester);
      final layoutFile = _scopedFiles(studentId, 'home_layout.json').first;
      layoutFile.parent.createSync(recursive: true);
      layoutFile.writeAsStringSync(
        jsonEncode(<String, Object>{
          'version': 3,
          'order': <String>['mail', 'dorm', 'demo'],
          'sizes': <String, String>{
            'mail': 's2x2',
            'dorm': 's2x2',
            'demo': 's2x2',
          },
          'positions': <String, Object>{},
        }),
      );
      final service = _FakePluginService(
        manifests: <PluginManifest>[_manifest('demo')],
        installed: const <String, String>{'demo': '1.0.0'},
      );

      await _pumpHomeApp(tester, studentId: studentId, pluginService: service);
      expect(_card('notify'), findsNothing);
      expect(_card('mail'), findsOneWidget);
      expect(_card('dorm'), findsOneWidget);
      expect(_card('demo'), findsOneWidget);

      final mailTop = tester.getTopLeft(_card('mail')).dy;
      final dormTop = tester.getTopLeft(_card('dorm')).dy;
      final demoTop = tester.getTopLeft(_card('demo')).dy;
      expect(dormTop, closeTo(mailTop, 0.5));
      expect(demoTop, greaterThan(mailTop));
    },
    variant: androidOnly,
  );

  testWidgets(
    'desktop explicit placement records still reconcile the home layout',
    (tester) async {
      const studentId = 'desktop_placement_reconcile_test';
      _cleanupAccount(studentId);
      addTearDown(() => _cleanupAccount(studentId));
      _useDesktopViewport(tester);
      final placementFile = _scopedFiles(
        studentId,
        'plugin_placements.json',
      ).first;
      placementFile.parent.createSync(recursive: true);
      placementFile.writeAsStringSync(
        jsonEncode(<String, Object>{
          'placements': <String, Object>{
            'dorm': <String, bool>{'home': false, 'sidebar': false},
            'demo': <String, bool>{'home': true, 'sidebar': false},
          },
          'sidebarOrder': <String>[],
          'sidebarCustomOrder': false,
        }),
      );
      final service = _FakePluginService(
        manifests: <PluginManifest>[_manifest('demo')],
        installed: const <String, String>{'demo': '1.0.0'},
      );

      await _pumpHomeApp(
        tester,
        studentId: studentId,
        pluginService: service,
        readyCardId: 'notify',
      );
      expect(_card('dorm'), findsNothing);
      expect(_card('notify'), findsOneWidget);
      expect(_card('mail'), findsOneWidget);
      expect(_card('demo'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
