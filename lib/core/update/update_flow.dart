import 'dart:async';

import 'package:flutter/material.dart';

import '../platform/external_url.dart';
import 'update_manager.dart';
import 'update_manifest.dart';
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
      if (manual) await _showDownloadProgress(context);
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
        if (manager.ready) {
          await showUpdateReadyDialog(context);
        } else {
          await _showAvailable(context, check.manifest!);
        }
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

Future<void> _showDownloadProgress(BuildContext context) => showDialog<void>(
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

Future<void> _showAvailable(BuildContext context, UpdateManifest info) async {
  final manager = UpdateManager.instance;
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('发现新版本 ${info.tagName}'),
      content: SingleChildScrollView(
        child: Text(
          '当前版本 ${UpdateService.currentVersion} → ${info.version}'
          '${info.notes.isEmpty ? '' : '\n\n${info.notes}'}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('稍后'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop('background'),
          child: const Text('后台下载'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop('now'),
          child: const Text('立即更新'),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (choice == 'background') {
    unawaited(_downloadInBackground(context, manager));
    _message(context, '已开始后台下载');
  } else if (choice == 'now') {
    await _downloadWithRetry(context);
  }
}

Future<void> showUpdateReadyDialog(BuildContext context) async {
  final manager = UpdateManager.instance;
  if (!manager.ready || manager.downloading) return;
  manager.promptedReady = true;
  final install = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('更新已下载完成'),
      content: Text('版本 ${manager.readyVersion} 已就绪，是否立即更新？'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('立即更新'),
        ),
      ],
    ),
  );
  if (install == true && context.mounted) await installUpdate(context);
}

Future<void> _downloadInBackground(
  BuildContext context,
  UpdateManager manager,
) async {
  await manager.ensureDownloaded(background: true);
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
      await manager.ensureDownloaded();
    } finally {
      if (navigator.mounted && dialog.isActive) navigator.removeRoute(dialog);
    }
    if (!context.mounted) return;
    if (manager.ready) {
      await installUpdate(context);
      return;
    }
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('更新包下载未完成'),
        content: Text(manager.error ?? '可以重试下载。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('重试'),
          ),
        ],
      ),
    );
    if (retry != true) return;
  }
}

Future<void> installUpdate(
  BuildContext context, {
  bool automatic = false,
}) async {
  final manager = UpdateManager.instance;
  final status = await manager.install(automatic: automatic);
  if (!context.mounted ||
      status == 'ok' ||
      status == 'not_foreground' ||
      status == 'not_ready') {
    return;
  }
  if (status == 'need_permission') {
    final open = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('需要允许安装应用'),
        content: const Text('请在系统设置中允许 NEU Better 安装应用，返回后会继续。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('去授权'),
          ),
        ],
      ),
    );
    if (open == true && context.mounted) {
      try {
        await manager.openInstallPermission();
      } catch (_) {
        if (context.mounted) _message(context, '无法打开系统授权页面');
      }
    }
    return;
  }
  _message(context, '更新失败：$status');
}

void showWindowsUpdateResult(BuildContext context, String message) =>
    _message(context, message);

void _message(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
