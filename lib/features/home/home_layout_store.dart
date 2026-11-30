import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/storage/account_scope.dart';
import 'home_card_catalog.dart';
import 'home_card_layout.dart';

/// 首页卡片布局（顺序 + 尺寸 + 可选落位）按账号持久化：
/// `home_layout_<学号>.json`。
///
/// 内容：`{"order":[...],"sizes":{...},"positions":{"id":{"row":1,"col":0}}}`。
/// 空 / 损坏 / 未知 id 一律容错，缺省回落到 [defaultHomeCards] 的顺序与尺寸。
class HomeLayoutStore {
  const HomeLayoutStore({this.candidates});

  /// 测试可注入临时文件；生产用默认候选目录。
  final List<File>? candidates;

  static const _fileName = 'home_layout.json';
  static const _layoutVersion = 3;

  List<File> get _primary => candidates ?? AccountScope.scopedFiles(_fileName);

  List<File> get _legacy =>
      candidates != null ? const <File>[] : AccountScope.legacyFiles(_fileName);

  /// 读取布局。仅保留 [allowedIds] 内的 id（缺省=内置卡片）；
  /// 已卸载插件等未知 id 会被过滤掉。
  Future<List<HomeCardLayout>> read({Set<String>? allowedIds}) async {
    final allowed = allowedIds ?? builtinHomeCardIds;
    for (final file in _primary) {
      final layout = await _tryRead(file, allowed);
      if (layout != null) return layout;
    }
    for (final file in _legacy) {
      final layout = await _tryRead(file, allowed);
      if (layout != null) {
        await save(layout);
        return layout;
      }
    }
    return <HomeCardLayout>[
      for (final card in defaultHomeCards())
        if (allowed.contains(card.id)) card,
    ];
  }

  Future<List<HomeCardLayout>?> _tryRead(File file, Set<String> allowed) async {
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      final migrate = decoded is! Map || decoded['version'] != _layoutVersion;
      final layout = _normalize(decoded, allowed, migrate: migrate);
      if (layout != null && migrate) await save(layout);
      return layout;
    } catch (error) {
      debugPrint('[home_layout] read failed at ${file.path}: $error');
      return null;
    }
  }

  List<HomeCardLayout>? _normalize(
    Object? decoded,
    Set<String> allowed, {
    required bool migrate,
  }) {
    if (decoded is! Map) return null;

    final sizes = <String, HomeCardSize>{};
    var originalSizeCount = 0;
    final sizesRaw = decoded['sizes'];
    if (sizesRaw is Map) {
      sizesRaw.forEach((key, value) {
        originalSizeCount++;
        final id = key?.toString() ?? '';
        final size = HomeCardLayout.sizeByName(value);
        if (allowed.contains(id) && size != null) sizes[id] = size;
      });
    }

    final positions = <String, ({int row, int col})>{};
    final positionsRaw = decoded['positions'];
    if (positionsRaw is Map) {
      positionsRaw.forEach((key, value) {
        final id = key?.toString() ?? '';
        if (!allowed.contains(id) || value is! Map) return;
        final row = value['row'];
        final col = value['col'];
        if (row is num &&
            col is num &&
            row >= 0 &&
            col >= 0 &&
            row <= 1024 &&
            col <= 64) {
          positions[id] = (row: row.toInt(), col: col.toInt());
        }
      });
    }

    // 严格保留文件内的 id：只按 order 顺序重建，不自动补回被删除的卡片。
    final orderRaw = decoded['order'];
    final hasOrder = orderRaw is List;
    final ids = <String>[];
    var originalOrderCount = 0;
    if (hasOrder) {
      for (final entry in orderRaw) {
        originalOrderCount++;
        final id = entry?.toString() ?? '';
        if (allowed.contains(id) && !ids.contains(id)) ids.add(id);
      }
    } else if (sizes.isNotEmpty) {
      // 无 order 但有 sizes：以 sizes 的键顺序作为顺序。
      ids.addAll(sizes.keys);
    } else {
      // 既无 order（数组）也无 sizes：视为损坏，回落默认。
      return null;
    }

    // 旧版本的布局里可能只有已经被移除/未安装的卡片（例如「新闻」曾作为
    // 内置卡，后来改为可选插件）。过滤后一张都不剩时，视为过期布局而
    // 回落到默认布局，避免首屏出现空白；用户主动清空（原 order 为空）仍保留。
    if (ids.isEmpty && (originalOrderCount > 0 || originalSizeCount > 0)) {
      return null;
    }

    // 旧布局只在 sizes 中记录部分卡片；缺失尺寸代表旧版默认的 1×1，
    // 不能借升级机会擅自放大用户已经保存的布局。
    return <HomeCardLayout>[
      for (final id in ids)
        HomeCardLayout(
          id: id,
          size: migrate
              ? _migratedSize(id, sizes[id] ?? HomeCardSize.s1x1)
              : (sizes[id] ?? HomeCardSize.s1x1),
          row: migrate ? null : positions[id]?.row,
          col: migrate ? null : positions[id]?.col,
        ),
    ];
  }

  /// v2 收紧内置卡的首屏尺寸：旧版允许把内置卡拉成 2×4 通栏，实际在
  /// 桌面和手机上都显得过大。仅把内置卡的 2×4 收回 2×2，保留用户选择
  /// 的 1×1 / 2×2，也不改插件卡尺寸。
  HomeCardSize _migratedSize(String id, HomeCardSize size) {
    if (size == HomeCardSize.s2x4 && builtinHomeCardIds.contains(id)) {
      return HomeCardSize.s2x2;
    }
    return size;
  }

  Future<void> save(List<HomeCardLayout> cards) async {
    final payload = jsonEncode(<String, dynamic>{
      'version': _layoutVersion,
      'order': <String>[for (final card in cards) card.id],
      'sizes': <String, String>{
        for (final card in cards) card.id: card.size.name,
      },
      'positions': <String, Map<String, int>>{
        for (final card in cards)
          if (card.hasPosition)
            card.id: <String, int>{'row': card.row!, 'col': card.col!},
      },
    });
    for (final file in _primary) {
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString(payload, flush: true);
        return;
      } catch (error) {
        debugPrint('[home_layout] save failed at ${file.path}: $error');
      }
    }
  }
}
