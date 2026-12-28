import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/models/shuttle_bus_models.dart';
import '../../core/storage/account_scope.dart';
import '../../core/storage/account_snapshot_cache.dart';

/// 校车预约快照变化通知，供首页卡片与二级页同步缓存。
final ValueNotifier<int> shuttleBusCacheChanged = ValueNotifier<int>(0);

/// 校车预约本地持久化存储（按账号隔离）。
class ShuttleBusCacheStore {
  ShuttleBusCacheStore({List<File>? candidates, String? studentId})
    : _candidates =
          candidates ?? AccountScope.scopedFiles(_fileName, account: studentId);

  static const _fileName = 'shuttle_bus_cache.json';

  final List<File> _candidates;

  Future<ShuttleBusSnapshot?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        return ShuttleBusSnapshot.fromJson(Map<String, dynamic>.from(decoded));
      } catch (error) {
        debugPrint('[shuttle_bus] cache read failed at ${file.path}: $error');
      }
    }
    return null;
  }

  Future<void> write(ShuttleBusSnapshot snapshot) async {
    final targets = List<File>.from(_candidates);
    final payload = jsonEncode(snapshot.toJson());
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint('[shuttle_bus] cache write failed at ${file.path}: $error');
      }
    }
  }

  Future<void> clear() async {
    for (final file in _candidates) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('[shuttle_bus] cache delete failed at ${file.path}: $error');
      }
    }
  }
}

/// 进程级按账号校车快照缓存：先用内存/磁盘秒开，再静默刷新最新余票与订单。
class ShuttleBusCache {
  ShuttleBusCache({
    this.persistToDisk = true,
    this.storeFactory,
  });

  static final ShuttleBusCache instance = ShuttleBusCache();

  final bool persistToDisk;
  final ShuttleBusCacheStore Function(String studentId)? storeFactory;

  final _snapshots = AccountSnapshotCache<ShuttleBusSnapshot>();

  ShuttleBusSnapshot? snapshotFor(String studentId) {
    final key = studentId.trim();
    if (key.isEmpty) return null;
    return _snapshots.dataFor(key);
  }

  Future<ShuttleBusSnapshot?> loadFor(String studentId) async {
    final key = studentId.trim();
    if (key.isEmpty) return null;
    if (!persistToDisk) return _snapshots.dataFor(key);
    final store =
        storeFactory?.call(key) ?? ShuttleBusCacheStore(studentId: key);
    return _snapshots.load(key, store.read);
  }

  Future<void> save(String studentId, ShuttleBusSnapshot snapshot) async {
    final key = studentId.trim();
    if (key.isEmpty) return;
    final store = persistToDisk
        ? (storeFactory?.call(key) ?? ShuttleBusCacheStore(studentId: key))
        : null;
    await _snapshots.save(
      key,
      snapshot,
      store != null ? () => store.write(snapshot) : () async {},
    );
    shuttleBusCacheChanged.value++;
  }

  Future<void> clear(String studentId) async {
    final key = studentId.trim();
    if (key.isEmpty) return;
    final store = persistToDisk
        ? (storeFactory?.call(key) ?? ShuttleBusCacheStore(studentId: key))
        : null;
    await _snapshots.clear(
      key,
      store != null ? store.clear : () async {},
    );
    shuttleBusCacheChanged.value++;
  }
}

/// 校车预约免责声明阅读状态：前两次强制展示（无不再提醒），第三次起倒计时结束后可选不再提醒。
class ShuttleBusDisclaimerState {
  const ShuttleBusDisclaimerState({
    this.ackCount = 0,
    this.dismissedForever = false,
  });

  final int ackCount;
  final bool dismissedForever;

  bool get shouldShow => !dismissedForever;
  bool get allowDontRemind => ackCount >= 2;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ackCount': ackCount,
    'dismissedForever': dismissedForever,
  };

  factory ShuttleBusDisclaimerState.fromJson(Map<String, dynamic> json) {
    final rawCount = json['ackCount'];
    final ackCount = rawCount is num ? rawCount.toInt() : 0;
    return ShuttleBusDisclaimerState(
      ackCount: ackCount < 0 ? 0 : ackCount,
      dismissedForever: json['dismissedForever'] == true,
    );
  }
}

/// 校车免责声明偏好本地存储（独立于快照缓存，`ShuttleBusCache.clear` 不删除）。
class ShuttleBusDisclaimerStore {
  ShuttleBusDisclaimerStore({List<File>? candidates, String? studentId})
    : _candidates =
          candidates ?? AccountScope.scopedFiles(_fileName, account: studentId);

  static const _fileName = 'shuttle_bus_disclaimer.json';

  final List<File> _candidates;

  Future<ShuttleBusDisclaimerState?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        return ShuttleBusDisclaimerState.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      } catch (error) {
        debugPrint(
          '[shuttle_bus] disclaimer read failed at ${file.path}: $error',
        );
      }
    }
    return null;
  }

  Future<void> write(ShuttleBusDisclaimerState state) async {
    final targets = List<File>.from(_candidates);
    final payload = jsonEncode(state.toJson());
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint(
          '[shuttle_bus] disclaimer write failed at ${file.path}: $error',
        );
      }
    }
  }
}

/// 按账号持久化维护校车免责声明确认次数与「不再提醒」标志。
class ShuttleBusDisclaimerPrefs {
  ShuttleBusDisclaimerPrefs({
    this.persistToDisk = true,
    this.storeFactory,
  });

  static final ShuttleBusDisclaimerPrefs instance = ShuttleBusDisclaimerPrefs();

  final bool persistToDisk;
  final ShuttleBusDisclaimerStore Function(String studentId)? storeFactory;

  final Map<String, ShuttleBusDisclaimerState> _states =
      <String, ShuttleBusDisclaimerState>{};

  String _key(String studentId) {
    final trimmed = studentId.trim();
    return trimmed.isEmpty ? 'guest' : trimmed;
  }

  ShuttleBusDisclaimerStore _storeFor(String key) =>
      storeFactory?.call(key) ?? ShuttleBusDisclaimerStore(studentId: key);

  Future<ShuttleBusDisclaimerState> loadFor(String studentId) async {
    final key = _key(studentId);
    final cached = _states[key];
    if (cached != null) return cached;
    ShuttleBusDisclaimerState loaded = const ShuttleBusDisclaimerState();
    if (persistToDisk) {
      loaded = await _storeFor(key).read() ?? const ShuttleBusDisclaimerState();
    }
    _states[key] = loaded;
    return loaded;
  }

  Future<ShuttleBusDisclaimerState> recordAck(
    String studentId, {
    required bool dontRemind,
  }) async {
    final key = _key(studentId);
    final current = await loadFor(key);
    final next = ShuttleBusDisclaimerState(
      ackCount: current.ackCount + 1,
      dismissedForever:
          current.dismissedForever || (current.allowDontRemind && dontRemind),
    );
    _states[key] = next;
    if (persistToDisk) {
      await _storeFor(key).write(next);
    }
    return next;
  }
}
