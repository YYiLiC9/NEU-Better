import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

/// 当前账号作用域：所有「用户数据」持久化文件都带上当前学号，
/// 避免同机多账号（如本科/研究生账号）互相串数据。
///
/// 账号 id 由登录态维护；未登录时退化为 `guest`。
/// 注意：登录凭据 / 会话等「用于恢复登录身份」的文件不使用本作用域。
class AccountScope {
  AccountScope._();

  static const MethodChannel _storageChannel = MethodChannel(
    'neu_better/storage',
  );

  static String _id = 'guest';
  static String? _androidFilesDir;
  static String? _testStorageRoot;
  static bool _platformStorageInitialized = false;
  static int _tmpCounter = 0;

  static String get id => _id;

  /// 设置当前账号（学号或任一稳定学生 id）。传入空则视为 guest。
  static void setAccount(String? studentId) {
    _id = _sanitize(studentId);
  }

  static void clear() {
    _id = 'guest';
  }

  static String normalize(String? studentId) => _sanitize(studentId);

  static String _sanitize(String? studentId) {
    final text = (studentId ?? '').trim().replaceAll(
      RegExp(r'[^0-9A-Za-z_-]'),
      '_',
    );
    return text.isEmpty ? 'guest' : text;
  }

  /// 初始化平台稳定存储目录（Android 通过原生 `context.filesDir` 获取真实私有目录，
  /// 避免某些 ROM 上 `Directory.systemTemp` 指向 `cache` 或 `/data/local/tmp`）。
  static Future<void> initPlatformStorage() async {
    if (!Platform.isAndroid || _platformStorageInitialized) return;
    _platformStorageInitialized = true;
    try {
      final path = await _storageChannel.invokeMethod<String>('getAppFilesDir');
      final trimmed = path?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        _androidFilesDir = trimmed;
      }
    } on MissingPluginException {
      // 测试环境或未注册原生通道时回退到 Dart 目录推导。
    } on PlatformException catch (error) {
      debugPrint('[storage] getAppFilesDir failed: $error');
    } catch (error) {
      debugPrint('[storage] getAppFilesDir error: $error');
    }
  }

  @visibleForTesting
  static void setStorageRootForTest(String? path) {
    final trimmed = path?.trim();
    _testStorageRoot = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    if (_testStorageRoot == null) {
      _androidFilesDir = null;
      _platformStorageInitialized = false;
    }
  }

  @visibleForTesting
  static void setAndroidFilesDirForTest(String? path) {
    final trimmed = path?.trim();
    _androidFilesDir = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    _platformStorageInitialized = _androidFilesDir != null;
  }

  /// 把 `timetable.json` 变成 `timetable_<id>.json`。
  static String scopedName(String fileName, {String? account}) {
    final scope = account == null ? _id : _sanitize(account);
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return '${fileName}_$scope';
    }
    return '${fileName.substring(0, dot)}_$scope${fileName.substring(dot)}';
  }

  static String _emptyScopeLegacyName(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return '${fileName}_';
    }
    return '${fileName.substring(0, dot)}_${fileName.substring(dot)}';
  }

  /// 数据目录候选顺序（写时逐个尝试；读时同样顺序）。
  ///
  /// 稳定目录优先，保证应用更新/覆盖安装后数据仍在：
  /// - Windows：`%LOCALAPPDATA%\NEU Better`（与安装目录无关）；
  /// - Android：原生 `context.filesDir/NEU Better`（回退 `systemTemp.parent/files/NEU Better`）。
  /// 其余为历史位置，仅用于读取迁移。
  static List<String> get _dirs {
    final testRoot = _testStorageRoot;
    if (testRoot != null && testRoot.isNotEmpty) {
      return <String>[testRoot];
    }
    final sep = Platform.pathSeparator;
    final dirs = <String>[];
    final seen = <String>{};
    void addUnique(String raw) {
      var normalized = raw.trim();
      while (normalized.length > 1 &&
          (normalized.endsWith('/') || normalized.endsWith('\\'))) {
        normalized = normalized.substring(0, normalized.length - 1);
      }
      if (normalized.isEmpty) return;
      final key = Platform.isWindows ? normalized.toLowerCase() : normalized;
      if (seen.add(key)) {
        dirs.add(normalized);
      }
    }

    if (Platform.isAndroid) {
      final androidFiles = _androidFilesDir;
      if (androidFiles != null && androidFiles.isNotEmpty) {
        addUnique('$androidFiles${sep}NEU Better');
      }
      addUnique(
        '${Directory.systemTemp.parent.path}$sep'
        'files$sep'
        'NEU Better',
      );
      addUnique(
        '${Directory.systemTemp.path}$sep'
        'NEU Better',
      );
      addUnique(
        '${File(Platform.resolvedExecutable).parent.path}$sep'
        'data',
      );
      addUnique(
        '${Directory.current.path}$sep'
        'data',
      );
    } else {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local != null && local.isNotEmpty) {
        addUnique(
          '$local$sep'
          'NEU Better',
        );
      }
      addUnique(
        '${File(Platform.resolvedExecutable).parent.path}$sep'
        'data',
      );
      addUnique(
        '${Directory.current.path}$sep'
        'data',
      );
      addUnique(
        '${Directory.systemTemp.path}$sep'
        'NEU Better',
      );
    }
    return dirs;
  }

  static List<File> scopedFiles(String fileName, {String? account}) {
    final sep = Platform.pathSeparator;
    final name = scopedName(fileName, account: account);
    return [for (final dir in _dirs) File('$dir$sep$name')];
  }

  static List<File> legacyFiles(String fileName) {
    final sep = Platform.pathSeparator;
    return [for (final dir in _dirs) File('$dir$sep$fileName')];
  }

  /// 兼容旧版本未登录时 `_id == ''` 产生的 `settings_.json` 文件。
  static List<File> emptyScopeLegacyFiles(String fileName) {
    final sep = Platform.pathSeparator;
    final name = _emptyScopeLegacyName(fileName);
    return [for (final dir in _dirs) File('$dir$sep$name')];
  }

  /// 原子写文本：先写同目录临时文件并 flush，再重命名覆盖目标文件，
  /// 避免进程在写入中途被系统杀掉导致 JSON 被截断成 0 字节而丢失设置。
  static Future<void> writeStringAtomic(File file, String content) async {
    await file.parent.create(recursive: true);
    final suffix =
        '${pid}_${DateTime.now().microsecondsSinceEpoch}_${_tmpCounter++}';
    final tmp = File('${file.path}.$suffix.tmp');
    try {
      await tmp.writeAsString(content, flush: true);
      try {
        await tmp.rename(file.path);
        return;
      } catch (renameError) {
        // Windows 偶发杀软/句柄短时占用时回退直接 flush 写入，并清理临时文件。
        debugPrint(
          '[storage] atomic rename failed for ${file.path}, fallback: $renameError',
        );
        await file.writeAsString(content, flush: true);
      }
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }
}
