import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_motion.dart';
import '../../app/theme/app_theme.dart';
import '../../core/auth/credential_store.dart';
import 'auth_controller.dart';

part 'widgets/login_widgets.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _rememberMe = true;
  bool _rememberCredentials = true;
  String? _savedDisplayName;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreCredentials());
  }

  Future<void> _restoreCredentials() async {
    final saved = await ref.read(credentialStoreProvider).read();
    if (!mounted || saved == null) return;
    _savedDisplayName = saved.displayName;
    if (_usernameController.text.isEmpty) {
      _usernameController.text = saved.username;
    }
    if (_passwordController.text.isEmpty && saved.password != null) {
      _passwordController.text = saved.password!;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (ref.read(authControllerProvider) is AuthBusy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await ref
        .read(authControllerProvider.notifier)
        .login(
          username: _usernameController.text,
          password: _passwordController.text,
          saveCredentials: _rememberCredentials,
          keepSignedIn: _rememberMe,
          initialDisplayName: _savedDisplayName,
        );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final busy = authState is AuthBusy;
    final message = authState is AuthUnauthenticated ? authState.message : null;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    final insets = MediaQuery.paddingOf(context);
    final isWideViewport = MediaQuery.sizeOf(context).width >= 900;
    final scaffold = Scaffold(
      backgroundColor: AppColors.canvas,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: AppColors.isDesktop
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.canvas,
                    AppColors.isDark
                        ? const Color(0xFF101A27)
                        : AppColors.surface,
                  ],
                )
              : null,
          color: AppColors.isDesktop ? null : AppColors.canvas,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            if (wide) {
              return SafeArea(
                child: Row(
                  children: [
                    const Expanded(flex: 5, child: _BrandPanel()),
                    Expanded(
                      flex: 7,
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 48,
                            vertical: 40,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 430),
                            child: _buildCard(
                              context,
                              compact: false,
                              busy: busy,
                              message: message,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            if (!AppColors.isDesktop) {
              final topPad = keyboardVisible
                  ? 16.0 + insets.top
                  : 32.0 + insets.top;
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  topPad,
                  20,
                  16 + insets.bottom,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight:
                        (constraints.maxHeight - topPad - 16 - insets.bottom)
                            .clamp(0.0, constraints.maxHeight),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!keyboardVisible) ...[
                                const _MiuixLoginHeader(),
                                const SizedBox(height: 28),
                              ],
                              _buildCard(
                                context,
                                compact: true,
                                busy: busy,
                                message: message,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: Text(
                          '非官方 · 开源 · AGPL-3.0',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.faint,
                            fontSize: 11,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final usableHeight = (constraints.maxHeight - insets.top).clamp(
              0.0,
              constraints.maxHeight,
            );
            final heroHeight = keyboardVisible
                ? 72.0 + insets.top
                : (usableHeight * 0.25).clamp(184.0, 232.0) + insets.top;
            final cardTop = keyboardVisible ? 12.0 + insets.top : heroHeight - 16;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      duration: AppMotion.medium2,
                      curve: AppMotion.emphasizedDecelerate,
                      left: 0,
                      right: 0,
                      top: 0,
                      height: heroHeight,
                      child: _MobileHero(
                        showMotto: !keyboardVisible,
                        topInset: insets.top,
                      ),
                    ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        AnimatedPadding(
                          duration: AppMotion.medium2,
                          curve: AppMotion.emphasizedDecelerate,
                          padding: EdgeInsets.fromLTRB(16, cardTop, 16, 0),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 460),
                              child: _buildCard(
                                context,
                                compact: true,
                                busy: busy,
                                message: message,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            12,
                            14 + insets.bottom,
                          ),
                          child: Text(
                            '非官方 · 开源 · AGPL-3.0',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.faint,
                              fontSize: 10,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    if (isWideViewport || AppColors.isDesktop) return scaffold;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.edgeToEdgeOverlayStyle(
        isDark: AppColors.isDark,
        statusBarDarkIcons: !AppColors.isDark,
      ),
      child: scaffold,
    );
  }

  Widget _buildCard(
    BuildContext context, {
    required bool compact,
    required bool busy,
    required String? message,
  }) {
    final isM3 = !AppColors.isDesktop;
    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 22 : 34,
        compact ? 24 : 34,
        compact ? 22 : 34,
        compact ? 22 : 30,
      ),
      decoration: isM3
          ? BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(22),
            )
          : BoxDecoration(
              color: AppColors.surface.withValues(
                alpha: AppColors.isDark ? 0.98 : 0.96,
              ),
              borderRadius: BorderRadius.circular(compact ? 22 : 24),
              border: Border.all(
                color: AppColors.isDark ? AppColors.line : Colors.white,
              ),
              boxShadow: AppColors.isDark
                  ? null
                  : const [
                      BoxShadow(
                        color: Color(0x1A0B2E5C),
                        blurRadius: 42,
                        offset: Offset(0, 18),
                      ),
                    ],
            ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!compact || AppColors.isDesktop) ...[
              Row(
                children: [
                  Container(
                    width: compact ? 40 : 44,
                    height: compact ? 40 : 44,
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Image.asset(
                      'assets/app_icon.png',
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NEU·Better·Pro',
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: compact ? 13.5 : 14.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '校园统一身份认证',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 22 : 28),
            ],
            Text(
              '登录你的校园账号',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontSize: isM3
                    ? (compact ? 20 : 28)
                    : (compact ? 26 : 30),
                fontWeight: isM3 ? FontWeight.w700 : FontWeight.w800,
                letterSpacing: isM3 ? -0.4 : -0.6,
                color: isM3 ? AppColors.ink : null,
              ),
            ),
            SizedBox(height: isM3 ? 6 : 7),
            Text(
              '登录后查看课表、余额、邮件与校园通知。',
              style: isM3
                  ? TextStyle(
                      color: AppColors.muted,
                      fontSize: compact ? 12.5 : 13,
                    )
                  : Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(fontSize: compact ? 12 : 13),
            ),
            SizedBox(height: isM3 ? (compact ? 20 : 26) : (compact ? 22 : 26)),
            _FieldLabel(label: '学号'),
            const SizedBox(height: 7),
            TextFormField(
              controller: _usernameController,
              enabled: !busy,
              autofillHints: const [AutofillHints.username],
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                hintText: '输入学号',
                prefixIcon: Icon(Icons.badge_outlined, size: 19),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return '请输入学号';
                }
                return null;
              },
            ),
            const SizedBox(height: 15),
            _FieldLabel(label: '密码'),
            const SizedBox(height: 7),
            TextFormField(
              controller: _passwordController,
              enabled: !busy,
              autofillHints: const [AutofillHints.password],
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: '输入统一身份认证密码',
                prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                  onPressed: () {
                    setState(() => _obscurePassword = !_obscurePassword);
                  },
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 19,
                  ),
                ),
              ),
              validator: (value) {
                if (value == null || value.isEmpty) return '请输入密码';
                return null;
              },
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    value: _rememberMe,
                    onChanged: busy
                        ? null
                        : (value) {
                            setState(() => _rememberMe = value ?? true);
                          },
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '保持登录',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    value: _rememberCredentials,
                    onChanged: busy
                        ? null
                        : (value) {
                            setState(
                              () => _rememberCredentials = value ?? true,
                            );
                          },
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '保存账号密码',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
            AnimatedSize(
              duration: AppMotion.short4,
              curve: AppMotion.emphasizedDecelerate,
              alignment: Alignment.topCenter,
              child: (message != null && message.isNotEmpty)
                  ? Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: _ErrorBanner(message: message),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 18),
            M3Pressable(
              enabled: !busy && !AppColors.isDesktop,
              child: SizedBox(
                width: double.infinity,
                height: isM3 ? 50 : 48,
                child: FilledButton(
                  style: isM3
                      ? FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        )
                      : null,
                  onPressed: busy ? null : _submit,
                  child: AnimatedSwitcher(
                    duration: AppMotion.short4,
                    switchInCurve: AppMotion.emphasizedDecelerate,
                    switchOutCurve: AppMotion.emphasizedAccelerate,
                    child: busy
                        ? SizedBox(
                            key: const ValueKey('login-busy'),
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          )
                        : const Text(
                            '登录',
                            key: ValueKey('login-idle'),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.6,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 12,
                  color: AppColors.faint,
                ),
                const SizedBox(width: 5),
                Text(
                  '账号信息仅保存在本机',
                  style: TextStyle(
                    color: AppColors.faint,
                    fontSize: 10,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
