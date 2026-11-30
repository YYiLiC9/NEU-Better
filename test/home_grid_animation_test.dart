import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/auth/session_store.dart';
import 'package:neu_better_pro/core/plugins/plugin_models.dart';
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

class _DelayedPluginService extends PluginService {
  final _installedGate = Completer<void>();

  void releaseInstalled() {
    if (!_installedGate.isCompleted) _installedGate.complete();
  }

  @override
  Future<PluginCatalog> fetchCatalog({bool force = false}) async =>
      const PluginCatalog(version: 1, plugins: []);

  @override
  Future<List<PluginManifest>> readInstalledManifests() async {
    await _installedGate.future;
    return const [];
  }
}

void main() {
  testWidgets('persisted home cards mount at their final positions', (
    tester,
  ) async {
    const studentId = 'home_drift_test';
    final layoutFile = AccountScope.scopedFiles(
      'home_layout.json',
      account: studentId,
    ).first;
    final previousLayout = layoutFile.existsSync()
        ? layoutFile.readAsStringSync()
        : null;
    addTearDown(() {
      if (previousLayout == null) {
        if (layoutFile.existsSync()) layoutFile.deleteSync();
      } else {
        layoutFile.writeAsStringSync(previousLayout);
      }
    });
    layoutFile.parent.createSync(recursive: true);
    layoutFile.writeAsStringSync(
      jsonEncode(<String, Object>{
        'version': 3,
        'order': <String>['notify', 'mail', 'dorm'],
        'sizes': <String, String>{
          'notify': 's2x2',
          'mail': 's2x2',
          'dorm': 's2x2',
        },
        'positions': <String, Object>{},
      }),
    );

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);

    final session = AuthSession(
      studentId: studentId,
      displayName: '测试同学',
      cookies: const {'pass.neu.edu.cn': 'JSESSIONID=abc'},
      createdAt: DateTime.utc(2026, 11, 30, 8),
      source: 'cas',
    );
    final pluginService = _DelayedPluginService();
    await tester.pumpWidget(
      ProviderScope(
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
    expect(find.text('首页'), findsWidgets);

    final notifyTitle = find.text('通知');
    final initialPosition = notifyTitle.evaluate().isEmpty
        ? null
        : tester.getTopLeft(notifyTitle);

    pluginService.releaseInstalled();
    await tester.pump();
    for (var i = 0; i < 20 && notifyTitle.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(notifyTitle, findsOneWidget);

    final mountedPosition = tester.getTopLeft(notifyTitle);
    if (initialPosition != null) {
      expect(mountedPosition, initialPosition);
    }
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getTopLeft(notifyTitle), mountedPosition);
  });
}
