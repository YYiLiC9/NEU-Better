import 'dart:async';

import 'package:flutter/material.dart';

import '../platform/external_url.dart';
import 'release_notes_view.dart';
import 'update_installer.dart';
import 'update_manager.dart';
import 'update_service.dart';

bool _showingUpdate = false;

Future<void> checkForUpdates(
  BuildContext context, {
  bool manual = false,
}) async {
  if (_showingUpdate) return;
  _showingUpdate = true;
  final manager = UpdateManager.instance;
  try {
    await manager.refreshAndroid();
    if (!context.mounted) return;
    if (manager.downloading) {
      if (manual) await _showProgressDialog(context);
      return;
    }
    if (manager.ready) {
      if (manual || (!manager.automaticReady && !manager.promptedReady)) {
        await showUpdateReadyDialog(context);
      }
      return;
    }
    final check = await manager.check();
    if (!context.mounted) return;
    switch (check.status) {
      case UpdateCheckStatus.available:
        await _showAvailable(context, check.manifest!);
      case UpdateCheckStatus.noPackage:
        if (manual) await _showMissingPackage(context, check.manifest!);
      case UpdateCheckStatus.failed:
        if (manual) _message(context, '无法验证更新，请稍后重试');
      case UpdateCheckStatus.upToDate:
        if (manual) _message(context, '当前已是最新版本');
    }
  } catch (_) {
    if (manual && context.mounted) _message(context, '检查更新失败，请稍后重试');
  } finally {
    _showingUpdate = false;
  }
}

Future<String?> _ask(
  BuildContext context, {
  required String title,
  String? message,
  Widget? contentWidget,
  required String confirmText,
  String? secondaryText,
}) => showDialog<String>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: Text(title),
    content: contentWidget ?? SingleChildScrollView(child: Text(message ?? '')),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(dialogContext).pop(),
        child: const Text('稍后'),
      ),
      if (secondaryText != null)
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop('secondary'),
          child: Text(secondaryText),
        ),
      FilledButton(
        onPressed: () => Navigator.of(dialogContext).pop('primary'),
        child: Text(confirmText),
      ),
    ],
  ),
);

Future<void> _showProgressDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: const Text('更新下载进度'),
    content: _DownloadProgress(manager: UpdateManager.instance),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(dialogContext).pop(),
        child: const Text('关闭'),
      ),
    ],
  ),
);

class _DownloadProgress extends StatelessWidget {
  const _DownloadProgress({required this.manager});

  final UpdateManager manager;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: manager,
    builder: (_, _) {
      final progress = manager.totalBytes > 0
          ? (manager.partialBytes / manager.totalBytes).clamp(0.0, 1.0)
          : null;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 10),
          Text(
            manager.error ??
                (progress == null ? '连接中…' : '${(progress * 100).round()}%'),
          ),
        ],
      );
    },
  );
}

Future<void> _showMissingPackage(BuildContext context, UpdateManifest info) =>
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('发现新版本 ${info.tagName}'),
        content: const Text('此版本没有适用于当前系统和安装方式的更新包。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(ExternalUrl.open(info.pageUrl));
            },
            child: const Text('打开发布页'),
          ),
        ],
      ),
    );

Future<void> _showAvailable(
  BuildContext context,
  UpdateManifest info, {
  Future<void> Function(String url)? onOpenUrl,
}) async {
  final manager = UpdateManager.instance;
  final choice = await _ask(
    context,
    title: '发现新版本 ${info.tagName}',
    contentWidget: _AvailableUpdateContent(info: info, onOpenUrl: onOpenUrl),
    confirmText: '立即更新',
    secondaryText: '后台下载',
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'secondary') {
    unawaited(_downloadInBackground(context, manager));
    _message(context, '已开始后台下载');
  } else {
    await _downloadWithRetry(context);
  }
}

/// 仅供测试直接驱动「发现新版本」弹窗，避免真实网络检查更新。
@visibleForTesting
Future<void> debugShowAvailableForTesting(
  BuildContext context,
  UpdateManifest info, {
  Future<void> Function(String url)? onOpenUrl,
}) => _showAvailable(context, info, onOpenUrl: onOpenUrl);

class _AvailableUpdateContent extends StatelessWidget {
  const _AvailableUpdateContent({required this.info, this.onOpenUrl});

  final UpdateManifest info;
  final Future<void> Function(String url)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.5,
        minWidth: 260,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '当前版本 ${UpdateService.currentVersion}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Icon(
                  Icons.arrow_forward,
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    info.tagName,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: colorScheme.outlineVariant),
            ),
            ReleaseNotesView(notes: info.notes, onOpenUrl: onOpenUrl),
          ],
        ),
      ),
    );
  }
}

Future<void> showUpdateReadyDialog(BuildContext context) async {
  final manager = UpdateManager.instance;
  if (!manager.ready || manager.downloading) return;
  manager.promptedReady = true;
  final confirmed = await _ask(
    context,
    title: '更新已下载完成',
    message: '版本 ${manager.readyVersion} 已就绪，是否立即更新？',
    confirmText: '立即更新',
  );
  if (confirmed == 'primary' && context.mounted) await installUpdate(context);
}

Future<void> _downloadInBackground(
  BuildContext context,
  UpdateManager manager,
) async {
  await manager.ensureDownloaded(background: true, automatic: false);
  if (!context.mounted || manager.error == null) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: const Text('更新包下载未完成'),
      action: SnackBarAction(
        label: '重试',
        onPressed: () => unawaited(_downloadInBackground(context, manager)),
      ),
    ),
  );
}

Future<void> _downloadWithRetry(BuildContext context) async {
  final manager = UpdateManager.instance;
  while (true) {
    if (!context.mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('正在下载更新'),
          content: _DownloadProgress(manager: manager),
        ),
      ),
    );
    unawaited(navigator.push(dialog));
    try {
      await manager.ensureDownloaded(background: false, automatic: false);
    } finally {
      if (navigator.mounted && dialog.isActive) navigator.removeRoute(dialog);
    }
    if (!context.mounted) return;
    if (manager.ready) {
      await installUpdate(context);
      return;
    }
    final code = manager.errorCode;
    if (code == 'signature_mismatch' ||
        code == 'version_too_low' ||
        code == 'package_mismatch') {
      if (context.mounted) await _showValidationIssue(context, code!);
      return;
    }
    final retry = await _ask(
      context,
      title: '更新包下载未完成',
      message: manager.error ?? '可以重试下载。',
      confirmText: '重试',
    );
    if (retry != 'primary') return;
  }
}

Future<void> installUpdate(
  BuildContext context, {
  bool automatic = false,
}) async {
  final manager = UpdateManager.instance;
  final status = await manager.install(automatic: automatic);
  if (status == 'not_foreground') {
    if (context.mounted && !automatic) {
      _PendingInstallResume.instance.scheduleForegroundRetry(
        context: context,
        automatic: automatic,
      );
    }
    return;
  }
  if (!context.mounted || status == 'ok' || status == 'not_ready') {
    return;
  }
  if (status == 'need_permission') {
    _PendingInstallResume.instance.clear();
    manager.promptedReady = true;
    try {
      await UpdateInstaller.setAndroidAutoInstall(automatic: false);
      await manager.refreshAndroid();
    } catch (_) {}
    if (!context.mounted) return;
    final open = await _ask(
      context,
      title: '需要允许安装应用',
      message: '请在系统设置中允许 NEU Better 安装应用，返回后会继续。',
      confirmText: '去授权',
    );
    if (open == 'primary' && context.mounted) {
      _PendingInstallResume.instance.schedulePermission(
        context: context,
        automatic: automatic,
      );
      try {
        await manager.openInstallPermission();
      } catch (_) {
        _PendingInstallResume.instance.clear();
        if (context.mounted) _message(context, '无法打开系统授权页面');
      }
    }
    return;
  }
  if (manager.errorCode == 'signature_mismatch' ||
      (status.contains('签名') && status.contains('不匹配'))) {
    await _showSignatureMismatch(context);
    return;
  }
  final code = manager.errorCode;
  if (code == 'version_too_low' || code == 'package_mismatch') {
    await _showValidationIssue(context, code!);
    return;
  }
  _message(context, '更新失败：$status');
}

/// 仅供测试直接驱动前台下载重试流程，避免依赖真实网络检查更新。
@visibleForTesting
Future<void> debugDownloadWithRetryForTesting(BuildContext context) =>
    _downloadWithRetry(context);

@visibleForTesting
void debugResetPendingInstallForTesting() =>
    _PendingInstallResume.instance.clear();

class _PendingInstallResume with WidgetsBindingObserver {
  _PendingInstallResume._();

  static final instance = _PendingInstallResume._();

  bool _observing = false;
  bool _sawNonResumed = false;
  bool _running = false;
  bool _waitingPermission = false;
  bool _automatic = false;
  BuildContext? _context;

  void schedulePermission({
    required BuildContext context,
    required bool automatic,
  }) {
    _context = Navigator.of(context, rootNavigator: true).context;
    _waitingPermission = true;
    _automatic = automatic;
    _startObserving();
  }

  void scheduleForegroundRetry({
    required BuildContext context,
    required bool automatic,
  }) {
    _context = Navigator.of(context, rootNavigator: true).context;
    _waitingPermission = false;
    _automatic = automatic;
    _startObserving();
  }

  void _startObserving() {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _sawNonResumed = false;
  }

  void clear() {
    _waitingPermission = false;
    _automatic = false;
    _context = null;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _sawNonResumed = true;
      return;
    }
    if (!_sawNonResumed || _running) return;
    final context = _context;
    final automatic = _automatic;
    final waitingPermission = _waitingPermission;
    _running = true;
    clear();
    unawaited(
      _runResume(
        context,
        automatic: automatic,
        waitingPermission: waitingPermission,
      ).whenComplete(() => _running = false),
    );
  }

  Future<void> _runResume(
    BuildContext? context, {
    required bool automatic,
    required bool waitingPermission,
  }) async {
    if (context == null || !context.mounted) return;
    if (!waitingPermission) {
      await installUpdate(context, automatic: automatic);
      return;
    }
    var granted = false;
    try {
      granted = await UpdateInstaller.canInstallPackages();
    } catch (_) {
      granted = false;
    }
    if (!context.mounted) return;
    if (granted) {
      await installUpdate(context, automatic: automatic);
    } else {
      _message(context, '尚未授予安装应用权限，请在系统设置中开启后重试');
    }
  }
}

Future<void> _showSignatureMismatch(BuildContext context) =>
    _showValidationIssue(context, 'signature_mismatch');

Future<void> _showValidationIssue(BuildContext context, String code) {
  final releaseUrl = UpdateManager.instance.info?.pageUrl ?? updateReleasePage;
  final (title, message) = switch (code) {
    'version_too_low' => (
      '安装包版本号不高于当前版本',
      '下载的安装包版本号不高于当前已安装版本，可能是同版本号重新发布，'
          '或本机已安装更高构建版本。\n\n建议前往发布页确认最新版本后再下载安装。',
    ),
    'package_mismatch' => (
      '安装包与应用不匹配',
      '下载到的安装包不是本应用的官方安装包，无法用于更新当前应用。\n\n'
          '建议前往发布页重新下载官方安装包。',
    ),
    _ => (
      '需要卸载旧版本后安装',
      '新版本启用了正式签名证书，Android 不允许覆盖安装旧签名的应用。\n\n'
          '卸载会清除本机数据（登录状态、个人设置等），请先确认已备份或记住需要重新配置的内容。\n\n'
          '然后点击「打开发布页」下载安装新版本。',
    ),
  };
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(message)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            unawaited(ExternalUrl.open(releaseUrl));
          },
          child: const Text('打开发布页'),
        ),
      ],
    ),
  );
}

void showWindowsUpdateResult(BuildContext context, String message) {
  unawaited(
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Windows 更新结果'),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    ),
  );
}

void _message(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
