import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/models/campus_card_bill_models.dart';
import '../../core/storage/account_scope.dart';

/// 校园卡消费流水变更通知（账单刷新完成后同步余额中心摘要）。
final ValueNotifier<int> campusCardBillsChanged = ValueNotifier<int>(0);

/// 单月校园卡消费流水本地缓存（按账号与年月隔离）。
class CampusCardBillCacheStore {
  CampusCardBillCacheStore({
    List<File>? candidates,
    required this.studentId,
    required this.year,
    required this.month,
  }) : _candidates =
           candidates ??
           AccountScope.scopedFiles(
             fileNameFor(year, month),
             account: studentId,
           );

  final String studentId;
  final int year;
  final int month;
  final List<File> _candidates;

  static String fileNameFor(int year, int month) =>
      'card_bills_${year.toString().padLeft(4, '0')}_'
      '${month.toString().padLeft(2, '0')}.json';

  Future<CampusCardMonthBills?> read() async {
    for (final file in _candidates) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        final bills = CampusCardMonthBills.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (bills != null) return bills;
      } catch (error) {
        debugPrint('[card_bills] read failed at ${file.path}: $error');
      }
    }
    return null;
  }

  Future<void> write(CampusCardMonthBills bills) async {
    final targets = List<File>.from(_candidates);
    final payload = jsonEncode(bills.toJson());
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint('[card_bills] save failed at ${file.path}: $error');
      }
    }
  }

  Future<void> clear() async {
    for (final file in _candidates) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('[card_bills] clear failed at ${file.path}: $error');
      }
    }
  }
}

/// 校园卡消费流水内存 + 磁盘缓存管理器。
class CampusCardBillCache {
  CampusCardBillCache({this.persistToDisk = true});

  static final CampusCardBillCache instance = CampusCardBillCache();

  final bool persistToDisk;
  final Map<String, CampusCardMonthBills> _memory =
      <String, CampusCardMonthBills>{};

  static String _key(String studentId, int year, int month) =>
      '${AccountScope.normalize(studentId)}:'
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';

  /// 防止异常空拉取覆盖已有历史月份账单。
  static bool shouldAcceptPull({
    required CampusCardMonthBills? existing,
    required CampusCardMonthBills incoming,
  }) {
    if (existing != null &&
        existing.bills.isNotEmpty &&
        incoming.bills.isEmpty) {
      return false;
    }
    return true;
  }

  /// 判断缓存的账单是否属于已结束且在月末后拉取完成的历史月份（可直接秒开免自动刷新）。
  static bool isHistoricalMonthComplete(
    CampusCardMonthBills cached,
    DateTime today,
  ) {
    final nextMonthStart = DateTime(cached.year, cached.month + 1, 1);
    final currentMonthStart = DateTime(today.year, today.month, 1);
    return !nextMonthStart.isAfter(currentMonthStart) &&
        !cached.fetchedAt.isBefore(nextMonthStart);
  }

  CampusCardMonthBills? peek(String studentId, int year, int month) =>
      _memory[_key(studentId, year, month)];

  Future<CampusCardMonthBills?> loadFor(
    String studentId,
    int year,
    int month,
  ) async {
    final key = _key(studentId, year, month);
    final cached = _memory[key];
    if (cached != null) return cached;
    if (!persistToDisk) return null;
    final loaded = await CampusCardBillCacheStore(
      studentId: studentId,
      year: year,
      month: month,
    ).read();
    if (loaded != null) {
      _memory[key] = loaded;
    }
    return loaded;
  }

  Future<bool> save(String studentId, CampusCardMonthBills bills) async {
    final key = _key(studentId, bills.year, bills.month);
    final existing = _memory[key] ??
        (persistToDisk
            ? await CampusCardBillCacheStore(
                studentId: studentId,
                year: bills.year,
                month: bills.month,
              ).read()
            : null);
    if (!shouldAcceptPull(existing: existing, incoming: bills)) {
      return false;
    }
    _memory[key] = bills;
    if (persistToDisk) {
      await CampusCardBillCacheStore(
        studentId: studentId,
        year: bills.year,
        month: bills.month,
      ).write(bills);
    }
    campusCardBillsChanged.value++;
    return true;
  }

  /// 退出登录时清空该账号的内存与磁盘月度流水缓存。
  Future<void> clearForAccount(String studentId) async {
    final scope = AccountScope.normalize(studentId);
    final prefix = '$scope:';
    _memory.removeWhere((k, _) => k.startsWith(prefix));
    final filePattern = RegExp(
      '^card_bills_\\d{4}_\\d{2}_${RegExp.escape(scope)}\\.json\$',
    );
    final probe = AccountScope.scopedFiles('card_bills.json', account: scope);
    final visited = <String>{};
    for (final file in probe) {
      final dir = file.parent;
      final key = Platform.isWindows ? dir.path.toLowerCase() : dir.path;
      if (!visited.add(key)) continue;
      try {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.isEmpty
              ? ''
              : entity.uri.pathSegments.last;
          if (filePattern.hasMatch(name)) {
            await entity.delete();
          }
        }
      } catch (error) {
        debugPrint('[card_bills] clear dir failed at ${dir.path}: $error');
      }
    }
  }
}
