import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/models/ipgw_dashboard_models.dart';
import '../../core/storage/account_scope.dart';
import '../../core/storage/account_snapshot_cache.dart';

/// 按账号隔离的 `:8800` 自助服务本地持久化存储（不保存 CSRF 令牌）。
class CampusNetworkDashboardCacheStore {
  CampusNetworkDashboardCacheStore({List<File>? candidates, String? studentId})
    : _candidates =
          candidates ?? AccountScope.scopedFiles(_fileName, account: studentId);

  static const _fileName = 'ipgw_dashboard_cache.json';

  final List<File> _candidates;

  Future<IpgwDashboardCacheData?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        return IpgwDashboardCacheData.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      } catch (error) {
        debugPrint('[ipgw_dashboard] cache read failed at ${file.path}: $error');
      }
    }
    return null;
  }

  Future<void> write(IpgwDashboardCacheData data) async {
    final targets = List<File>.from(_candidates);
    final payload = jsonEncode(data.toJson());
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint(
          '[ipgw_dashboard] cache write failed at ${file.path}: $error',
        );
      }
    }
  }

  Future<void> clear() async {
    for (final file in _candidates) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint(
          '[ipgw_dashboard] cache delete failed at ${file.path}: $error',
        );
      }
    }
  }
}

/// 进程级按账号 `:8800` 快照缓存：先秒开上次设备列表与流量热力图，再静默刷新。
class CampusNetworkDashboardCache {
  CampusNetworkDashboardCache({this.persistToDisk = true, this.storeFactory});

  static final CampusNetworkDashboardCache instance =
      CampusNetworkDashboardCache();

  final bool persistToDisk;
  final CampusNetworkDashboardCacheStore Function(String studentId)?
  storeFactory;

  final _snapshots = AccountSnapshotCache<IpgwDashboardCacheData>();

  IpgwDashboardCacheData? dataFor(String studentId) {
    final key = studentId.trim();
    if (key.isEmpty) return null;
    return _snapshots.dataFor(key);
  }

  Future<IpgwDashboardCacheData?> loadFor(String studentId) async {
    final key = studentId.trim();
    if (key.isEmpty) return null;
    if (!persistToDisk) return _snapshots.dataFor(key);
    final store =
        storeFactory?.call(key) ??
        CampusNetworkDashboardCacheStore(studentId: key);
    return _snapshots.load(key, store.read);
  }

  Future<void> save(String studentId, IpgwDashboardCacheData data) async {
    final key = studentId.trim();
    if (key.isEmpty) return;
    final store = persistToDisk
        ? (storeFactory?.call(key) ??
              CampusNetworkDashboardCacheStore(studentId: key))
        : null;
    await _snapshots.save(
      key,
      data,
      store != null ? () => store.write(data) : () async {},
    );
  }

  Future<void> clear(String studentId) async {
    final key = studentId.trim();
    if (key.isEmpty) return;
    final store = persistToDisk
        ? (storeFactory?.call(key) ??
              CampusNetworkDashboardCacheStore(studentId: key))
        : null;
    await _snapshots.clear(key, store != null ? store.clear : () async {});
  }
}
