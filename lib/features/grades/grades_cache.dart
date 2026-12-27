import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/models/grade_models.dart';
import '../../core/storage/account_scope.dart';
import '../../core/storage/account_snapshot_cache.dart';

/// 成绩快照发生变化时递增，供首页卡片与二级页同步最新缓存。
final ValueNotifier<int> gradesCacheChanged = ValueNotifier<int>(0);

/// 课程成绩本地持久化存储（按账号隔离）。
class GradesCacheStore {
  GradesCacheStore({List<File>? candidates, String? studentId})
    : _candidates =
          candidates ?? AccountScope.scopedFiles(_fileName, account: studentId);

  static const _fileName = 'grades_cache.json';

  final List<File> _candidates;

  /// 读取本地缓存；缺失或损坏时返回 null（不抛异常）。
  Future<GradesSnapshot?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        return GradesSnapshot.fromJson(Map<String, dynamic>.from(decoded));
      } catch (error) {
        debugPrint('[grades] cache read failed at ${file.path}: $error');
      }
    }
    return null;
  }

  /// 写入本地缓存：按候选目录顺序逐个尝试。
  Future<void> write(GradesSnapshot snapshot) async {
    final targets = List<File>.from(_candidates);
    final payload = jsonEncode(snapshot.toJson());
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint('[grades] cache write failed at ${file.path}: $error');
      }
    }
  }

  /// 清理候选目录下的成绩缓存文件。
  Future<void> clear() async {
    for (final file in _candidates) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('[grades] cache delete failed at ${file.path}: $error');
      }
    }
  }
}

/// 进程级按账号成绩快照缓存：先用内存/磁盘秒开，再在后台静默刷新。
class GradesCache {
  GradesCache._();

  static final GradesCache instance = GradesCache._();

  final _snapshots = AccountSnapshotCache<GradesSnapshot>();

  GradesSnapshot? snapshotFor(String account) {
    final key = account.trim();
    if (key.isEmpty) return null;
    return _snapshots.dataFor(key);
  }

  Future<GradesSnapshot?> loadFor(String account) async {
    final key = account.trim();
    if (key.isEmpty) return null;
    final store = GradesCacheStore(studentId: key);
    return _snapshots.load(key, () async {
      final data = await store.read();
      if (data == null) return null;
      if (data.studentId.isNotEmpty && data.studentId != key) return null;
      return data;
    });
  }

  Future<void> save(String account, GradesSnapshot snapshot) async {
    final key = account.trim();
    if (key.isEmpty) return;
    final normalized = snapshot.studentId == key
        ? snapshot
        : GradesSnapshot(
            studentId: key,
            updatedAt: snapshot.updatedAt,
            courses: snapshot.courses,
            trainingPlan: snapshot.trainingPlan,
          );
    final store = GradesCacheStore(studentId: key);
    await _snapshots.save(key, normalized, () => store.write(normalized));
    gradesCacheChanged.value++;
  }

  Future<void> clear(String account) async {
    final key = account.trim();
    if (key.isEmpty) return;
    final store = GradesCacheStore(studentId: key);
    await _snapshots.clear(key, store.clear);
    gradesCacheChanged.value++;
  }
}
