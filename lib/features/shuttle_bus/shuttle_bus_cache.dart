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
