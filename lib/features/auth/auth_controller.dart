import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_exception.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/saved_credentials.dart';
import '../../core/auth/session_store.dart';
import '../../core/auth/student_identity.dart';
import '../../core/network/cas_identity_client.dart';
import '../../core/network/neu_cas_client.dart';
import '../../core/network/portal_identity_client.dart';
import '../../core/platform/app_launch.dart';
import '../../core/settings/app_settings.dart';
import '../../core/storage/account_scope.dart';
import '../plugins/campus_network_startup.dart';

sealed class AuthState {
  const AuthState();
}

final class AuthInitial extends AuthState {
  const AuthInitial();
}

final class AuthBusy extends AuthState {
  const AuthBusy();
}

final class AuthUnauthenticated extends AuthState {
  const AuthUnauthenticated({this.message});

  final String? message;
}

final class AuthAuthenticated extends AuthState {
  const AuthAuthenticated(this.session);

  final AuthSession session;
}

final sessionStoreProvider = Provider<SessionStore>((ref) {
  return const SecureSessionStore();
});

final initialSessionReadProvider = Provider<Future<AuthSession?>?>(
  (ref) => null,
);

Future<AuthSession?> readStartupSession(SessionStore store) async {
  final task = developer.TimelineTask()..start('Restore saved session');
  try {
    return await store.read().timeout(
      const Duration(seconds: 4),
      onTimeout: () => null,
    );
  } catch (error) {
    debugPrint('[auth] session read failed: $error');
    return null;
  } finally {
    task.finish();
  }
}

final casClientProvider = Provider<CasClient>((ref) {
  return NeuCasClient();
});

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  /// Only the first cold start of this controller may auto-login. A manual
  /// logout must not immediately sign the user back in.
  bool _autoLoginAllowed = true;

  @override
  AuthState build() {
    _restore();
    return const AuthInitial();
  }

  Future<void> _restore() async {
    final session =
        await (ref.read(initialSessionReadProvider) ??
            readStartupSession(ref.read(sessionStoreProvider)));

    if (!ref.mounted || state is! AuthInitial) return;
    if (session != null && session.hasCookies) {
      AccountScope.setAccount(session.studentId);
      state = AuthAuthenticated(session);
      unawaited(_finishSessionRestore(session));
      return;
    }

    if (_autoLoginAllowed) {
      SavedCredentials? saved;
      try {
        saved = await ref
            .read(credentialStoreProvider)
            .read()
            .timeout(const Duration(seconds: 4), onTimeout: () => null);
      } catch (error) {
        debugPrint('[auth] credential read failed: $error');
      }
      if (!ref.mounted || state is! AuthInitial) return;
      if (saved != null &&
          saved.username.trim().isNotEmpty &&
          saved.password != null &&
          saved.password!.isNotEmpty) {
        _autoLoginAllowed = false;
        await _connectCampusOnBoot(saved: saved);
        if (!ref.mounted || state is! AuthInitial) return;
        await login(
          username: saved.username,
          password: saved.password!,
          saveCredentials: true,
          initialDisplayName: saved.displayName,
        );
        // An expired saved password must not leave a scary "登录失败" banner
        // on the login page before the user has typed anything.
        if (ref.mounted && state is AuthUnauthenticated) {
          state = const AuthUnauthenticated();
        }
        return;
      }
    }

    if (!ref.mounted || state is! AuthInitial) return;
    state = const AuthUnauthenticated();
  }

  Future<void> _finishSessionRestore(AuthSession session) async {
    await _connectCampusOnBoot(account: session.studentId);
    if (!ref.mounted) return;
    final restored = state;
    if (restored is AuthAuthenticated &&
        restored.session.studentId == session.studentId &&
        restored.session.createdAt == session.createdAt) {
      await _refreshRestoredIdentity(session);
    }
  }

  Future<void> _connectCampusOnBoot({
    String? account,
    SavedCredentials? saved,
  }) async {
    if (!Platform.isWindows || !launchedFromWindowsStartup) return;
    try {
      await connectCampusNetworkAtStartup(
        sessionAccount: account,
        readCredentials: () async {
          if (saved != null || !ref.mounted) return saved;
          return ref
              .read(credentialStoreProvider)
              .read()
              .timeout(const Duration(seconds: 4), onTimeout: () => null);
        },
      );
    } catch (_) {
      // Startup network errors must not prevent the normal login flow.
    }
  }

  Future<void> _refreshRestoredIdentity(AuthSession session) async {
    SavedCredentials? saved;
    try {
      saved = await ref
          .read(credentialStoreProvider)
          .read()
          .timeout(const Duration(seconds: 4));
    } catch (error) {
      debugPrint('[auth] credential read for refresh failed: $error');
    }
    final cachedName = saved?.displayName?.trim();
    if (cachedName != null && cachedName.isNotEmpty) {
      final updated = session.copyWith(displayName: cachedName);
      if (ref.mounted) {
        final current = state;
        if (current is AuthAuthenticated &&
            current.session.createdAt == session.createdAt) {
          state = AuthAuthenticated(updated);
        }
      }
      session = updated;
    }
    if (saved == null || saved.password == null || saved.password!.isEmpty) {
      return;
    }
    // 恢复的会话可能来自另一个账号（例如旧本科账号的密码还留在文件里，
    // 而当前是研究生账号的网页会话）。学号不一致时绝不能用旧密码刷新
    // 新账号；否则会把旧密码写到新学号下，导致下次自动登录失败。
    final savedUsername = saved.username.trim();
    final sessionStudentId = session.studentId.trim();
    if (savedUsername.isNotEmpty &&
        sessionStudentId.isNotEmpty &&
        savedUsername != sessionStudentId) {
      debugPrint(
        '[auth] skip restoring credentials for mismatched account '
        '($savedUsername -> $sessionStudentId)',
      );
      return;
    }
    // The user opted into saving credentials at login; the restore-time
    // identity refresh must keep that choice, otherwise the password file is
    // wiped on every launch and daily jobs (电费查询) lose the password.
    await _resolveAndPersistIdentity(
      session,
      saveCredentials: true,
      typedPassword: saved.password,
    );
  }

  Future<void> login({
    required String username,
    required String password,
    bool saveCredentials = false,
    bool keepSignedIn = true,
    String? initialDisplayName,
  }) async {
    if (state is AuthBusy) return;
    state = const AuthBusy();

    try {
      debugPrint('[auth] native login start');
      final result = await ref
          .read(casClientProvider)
          .login(username: username, password: password)
          .timeout(
            const Duration(seconds: 35),
            onTimeout: () =>
                throw TimeoutException('CAS login timed out after 35 seconds'),
          );
      debugPrint('[auth] native login response: ${result.finalUri.host}');
      final trimmed = username.trim();
      StudentIdentity? casIdentity;
      try {
        casIdentity = await ref
            .read(casIdentityClientProvider)
            .fetch(result)
            .timeout(const Duration(seconds: 4));
      } catch (error) {
        debugPrint('[auth] CAS identity lookup failed: $error');
      }
      final session = AuthSession(
        studentId: casIdentity?.studentId ?? trimmed,
        displayName: casIdentity?.displayName ?? initialDisplayName,
        cookies: result.cookies,
        createdAt: DateTime.now(),
        source: 'cas',
      );

      if (!ref.mounted) return;
      // Show the home page first. Secure-storage persistence is deliberately
      // fire-and-forget so a broken Windows plugin cannot hold the login
      // button in a spinner.
      AccountScope.setAccount(session.studentId);
      state = AuthAuthenticated(session);
      if (keepSignedIn) {
        unawaited(_persistSession(session));
      } else {
        unawaited(_clearSession());
      }
      unawaited(
        _persistCredentials(
          enabled: saveCredentials,
          clearWhenDisabled: true,
          username: trimmed,
          password: password,
          displayName: casIdentity?.displayName ?? initialDisplayName,
        ),
      );
      // The CAS redirect usually establishes a portal session too. Resolve
      // the real name in the background.
      unawaited(
        _resolveAndPersistIdentity(
          session,
          saveCredentials: saveCredentials,
          keepSignedIn: keepSignedIn,
          typedPassword: password,
        ),
      );
    } on SecondaryVerificationRequired catch (error) {
      if (!ref.mounted) return;
      state = AuthUnauthenticated(message: error.message);
    } on AuthException catch (error) {
      if (!ref.mounted) return;
      state = AuthUnauthenticated(message: error.message);
    } on TimeoutException {
      if (!ref.mounted) return;
      state = const AuthUnauthenticated(message: '连接学校服务器超时，请检查网络后重试。');
    } catch (error) {
      if (!ref.mounted) return;
      state = AuthUnauthenticated(message: _friendlyError(error));
    }
  }

  Future<void> _resolveAndPersistIdentity(
    AuthSession initial, {
    required bool saveCredentials,
    bool keepSignedIn = true,
    String? typedPassword,
  }) async {
    var session = initial;
    try {
      StudentIdentity? identity;
      final passCookie = initial.cookies['pass.neu.edu.cn'];
      if (passCookie != null && passCookie.isNotEmpty) {
        identity = await ref
            .read(casIdentityClientProvider)
            .fetchFromCookieHeader(passCookie)
            .timeout(const Duration(seconds: 4));
      }
      if (identity == null) {
        final client = ref.read(portalIdentityClientProvider);
        final PortalLoginIdentityClient? loginClient =
            client is PortalLoginIdentityClient
            ? client as PortalLoginIdentityClient
            : null;
        if (typedPassword != null &&
            typedPassword.isNotEmpty &&
            loginClient != null) {
          identity = await loginClient
              .fetchWithCredentials(
                username: initial.studentId,
                password: typedPassword,
              )
              .timeout(const Duration(seconds: 25));
        } else {
          identity = await client.fetch(initial.cookies);
        }
      }
      if (identity != null &&
          (identity.hasStudentId || identity.hasDisplayName)) {
        session = initial.copyWith(
          studentId: identity.hasStudentId ? identity.studentId : null,
          displayName:
              identity.displayName ??
              (identity.hasStudentId ? identity.studentId : null),
        );
        if (identity.hasStudentId) {
          unawaited(
            _persistCredentials(
              enabled: saveCredentials,
              username: identity.studentId!,
              password: typedPassword,
              displayName: identity.displayName,
            ),
          );
        }
        if (ref.mounted) {
          final current = state;
          if (current is AuthAuthenticated &&
              current.session.createdAt == initial.createdAt) {
            AccountScope.setAccount(session.studentId);
      state = AuthAuthenticated(session);
          }
        }
      }
    } catch (error) {
      debugPrint('[auth] identity refresh failed: $error');
    }

    if (!ref.mounted) return;
    final current = state;
    if (current is! AuthAuthenticated ||
        current.session.createdAt != initial.createdAt) {
      return;
    }
    if (keepSignedIn) {
      await _persistSession(session);
    }
  }

  Future<void> _persistSession(AuthSession session) async {
    try {
      await ref
          .read(sessionStoreProvider)
          .save(session)
          .timeout(const Duration(seconds: 4));
      debugPrint('[auth] session saved');
    } on TimeoutException {
      debugPrint('[auth] session save timed out; using memory session');
    } catch (error) {
      debugPrint('[auth] session save failed: $error');
    }
  }

  Future<void> _clearSession() async {
    try {
      await ref
          .read(sessionStoreProvider)
          .clear()
          .timeout(const Duration(seconds: 3));
      debugPrint('[auth] stale session cleared');
    } on TimeoutException {
      debugPrint('[auth] stale session clear timed out');
    } catch (error) {
      debugPrint('[auth] stale session clear failed: $error');
    }
  }

  Future<void> _persistCredentials({
    required bool enabled,
    bool clearWhenDisabled = false,
    required String username,
    String? password,
    String? displayName,
  }) async {
    try {
      final store = ref.read(credentialStoreProvider);
      // Background identity refreshes run with saveCredentials=false and must
      // never delete an existing credential file. Only an explicit login with
      // "保存账号密码" unchecked is allowed to clear it.
      if (!enabled) {
        if (clearWhenDisabled) await store.clear();
        return;
      }
      final trimmed = username.trim();
      if (trimmed.isEmpty) return;
      final existing = await store.read().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
      final newPassword = password == null || password.isEmpty
          ? null
          : password;
      // Keep a previously saved password only when the login id is exactly
      // the same account; a shared display name is not enough (different
      // accounts may belong to the same person).
      final sameAccount = existing != null && existing.username == trimmed;
      final mergedPassword =
          newPassword ?? (sameAccount ? existing.password : null);
      final mergedDisplayName = (displayName == null || displayName.isEmpty)
          ? (sameAccount ? existing.displayName : null)
          : displayName;
      await store.save(
        SavedCredentials(
          username: trimmed,
          password: mergedPassword,
          displayName: mergedDisplayName,
        ),
      );
    } catch (error) {
      debugPrint('[auth] credential update failed: $error');
    }
  }

  Future<void> logout() async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .flush()
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    AccountScope.clear();
    // Show the login screen immediately; secure-storage deletion can block on
    // some Windows ACL setups and must not make the logout button feel dead.
    _autoLoginAllowed = false;
    state = const AuthUnauthenticated();
    // The CAS client keeps the single-sign-on ticket in memory. Without this
    // reset the next login skips the CAS form (stale TGT) and native login
    // fails with "学校登录页格式已更新".
    final casClient = ref.read(casClientProvider);
    if (casClient is NeuCasClient) {
      casClient.reset();
    }
    try {
      await ref
          .read(sessionStoreProvider)
          .clear()
          .timeout(const Duration(seconds: 3));
      debugPrint('[auth] session cleared');
    } on TimeoutException {
      debugPrint('[auth] session clear timed out');
    } catch (error) {
      debugPrint('[auth] session clear failed: $error');
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('SocketException') || text.contains('Connection')) {
      return '网络连接失败，请检查网络后重试。';
    }
    if (text.contains('HandshakeException') || text.contains('certificate')) {
      return '无法建立安全连接，请稍后重试。';
    }
    if (text.contains('TimeoutException')) {
      return '连接学校服务器超时，请稍后重试。';
    }
    return '登录失败，请稍后重试。';
  }
}
