import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

/// 桌面网格的目标单元宽度与间距。
const double homeGridUnit = 88;
const double homeGridGap = 12;

/// 首页网格最少 4 列、最多 12 列。
const int homeGridMinColumns = 4;
const int homeGridMaxColumns = 12;

/// 桌面内容区最大宽度：12 个单位列 + 11 个间距。
const double homeGridMaxContentWidth =
    homeGridUnit * homeGridMaxColumns + homeGridGap * (homeGridMaxColumns - 1);

/// 首页卡片尺寸档（单位：高×宽，基于方形单元网格）。
enum HomeCardSize { s1x1, s2x2, s2x4 }

/// 尺寸档对应的 (rows, cols)。
(int, int) spanOf(HomeCardSize size) {
  switch (size) {
    case HomeCardSize.s1x1:
      return (1, 1);
    case HomeCardSize.s2x2:
      return (2, 2);
    case HomeCardSize.s2x4:
      return (2, 4);
  }
}

/// 循环切换尺寸：1×1 → 2×2 → 2×4 → 1×1。
HomeCardSize nextSizeOf(HomeCardSize size) {
  switch (size) {
    case HomeCardSize.s1x1:
      return HomeCardSize.s2x2;
    case HomeCardSize.s2x2:
      return HomeCardSize.s2x4;
    case HomeCardSize.s2x4:
      return HomeCardSize.s1x1;
  }
}

@immutable
class HomeCardLayout {
  const HomeCardLayout({
    required this.id,
    required this.size,
    this.row,
    this.col,
  }) : assert(
         (row == null) == (col == null),
         'row and col must be provided together',
       );

  final String id;
  final HomeCardSize size;

  /// 用户拖到空白网格后保存的显式落位；为空时按顺序自动 first-fit。
  final int? row;
  final int? col;

  bool get hasPosition => row != null && col != null;

  HomeCardLayout copyWith({HomeCardSize? size}) =>
      HomeCardLayout(id: id, size: size ?? this.size, row: row, col: col);

  HomeCardLayout withPosition(int row, int col) =>
      HomeCardLayout(id: id, size: size, row: row, col: col);

  HomeCardLayout withoutPosition() => HomeCardLayout(id: id, size: size);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'size': size.name,
    if (hasPosition) 'row': row,
    if (hasPosition) 'col': col,
  };

  static HomeCardSize? sizeByName(Object? name) {
    for (final value in HomeCardSize.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static HomeCardLayout? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id']?.toString() ?? '';
    if (id.trim().isEmpty) return null;
    final row = json['row'];
    final col = json['col'];
    final hasPosition = row is num && col is num && row >= 0 && col >= 0;
    return HomeCardLayout(
      id: id,
      size: sizeByName(json['size']) ?? HomeCardSize.s1x1,
      row: hasPosition ? row.toInt() : null,
      col: hasPosition ? col.toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HomeCardLayout &&
      other.id == id &&
      other.size == size &&
      other.row == row &&
      other.col == col;

  @override
  int get hashCode => Object.hash(id, size, row, col);
}

/// 默认首页布局：三张 2×2 信息卡，顺序 [dorm, notify, mail]。
///
/// 1×1 只适合作为图标入口；首页默认用 2×2 让余额、通知和邮件的关键信息
/// 在首屏直接可读。用户仍可长按/右键切换为 1×1 或 2×4。
List<HomeCardLayout> defaultHomeCards() => const <HomeCardLayout>[
  HomeCardLayout(id: 'dorm', size: HomeCardSize.s2x2),
  HomeCardLayout(id: 'notify', size: HomeCardSize.s2x2),
  HomeCardLayout(id: 'mail', size: HomeCardSize.s2x2),
];

/// 一张卡在网格中的落位（像素坐标，相对网格左上角）。
@immutable
class PlacedHomeCard {
  const PlacedHomeCard({
    required this.id,
    required this.index,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.row,
    required this.col,
    required this.rows,
    required this.cols,
  });

  final String id;
  final int index;
  final double left;
  final double top;
  final double width;
  final double height;
  final int row;
  final int col;
  final int rows;
  final int cols;

  Rect get rect => Rect.fromLTWH(left, top, width, height);
}

@immutable
class HomePackResult {
  const HomePackResult({
    required this.cards,
    required this.unit,
    required this.columns,
    required this.usedWidth,
    required this.totalHeight,
  });

  final List<PlacedHomeCard> cards;
  final double unit;
  final int columns;
  final double usedWidth;
  final double totalHeight;
}

@immutable
class _GridSlot {
  const _GridSlot({
    required this.index,
    required this.row,
    required this.col,
    required this.rows,
    required this.cols,
  });

  final int index;
  final int row;
  final int col;
  final int rows;
  final int cols;
}

/// 在给定列数下摆放卡片：显式落位优先，其余按 first-fit 自动补位。
List<_GridSlot> _layoutSlots(List<HomeCardLayout> cards, int columns) {
  final occupied = <List<bool>>[];

  void ensureRows(int count) {
    while (occupied.length < count) {
      occupied.add(List<bool>.filled(columns, false));
    }
  }

  bool canPlace(int row, int col, int rows, int cols) {
    if (col + cols > columns) return false;
    ensureRows(row + rows);
    for (var i = 0; i < rows; i++) {
      for (var j = 0; j < cols; j++) {
        if (occupied[row + i][col + j]) return false;
      }
    }
    return true;
  }

  void fill(int row, int col, int rows, int cols) {
    ensureRows(row + rows);
    for (var i = 0; i < rows; i++) {
      for (var j = 0; j < cols; j++) {
        occupied[row + i][col + j] = true;
      }
    }
  }

  final slots = <_GridSlot>[];
  for (var index = 0; index < cards.length; index++) {
    final card = cards[index];
    final span = spanOf(card.size);
    final rows = span.$1;
    final cols = span.$2;
    int? row;
    var col = 0;
    final explicitRow = card.row;
    final explicitCol = card.col;
    if (explicitRow != null &&
        explicitCol != null &&
        explicitRow >= 0 &&
        explicitRow <= 1024 &&
        explicitCol >= 0 &&
        canPlace(explicitRow, explicitCol, rows, cols)) {
      row = explicitRow;
      col = explicitCol;
    }
    if (row != null) {
      fill(row, col, rows, cols);
      slots.add(
        _GridSlot(index: index, row: row, col: col, rows: rows, cols: cols),
      );
      continue;
    }
    int? bestRow;
    var bestCol = 0;
    for (var row = 0; bestRow == null; row++) {
      if (row > occupied.length + rows) break;
      for (var col = 0; col + cols <= columns; col++) {
        if (canPlace(row, col, rows, cols)) {
          bestRow = row;
          bestCol = col;
          break;
        }
      }
    }
    row = bestRow ?? occupied.length;
    col = bestCol;
    fill(row, bestCol, rows, cols);
    slots.add(
      _GridSlot(index: index, row: row, col: col, rows: rows, cols: cols),
    );
  }
  return slots;
}

/// 纯函数：按顺序 first-fit 打包卡片到方形单元网格。
///
/// - [unit] 非空（桌面目标尺寸）：列数 = ((maxWidth+gap)/(unit+gap)).floor()
///   并夹在 [minColumns]（默认 4）与 [maxColumns]（默认 12）之间；随后把
///   实际单元尺寸均分到可用宽度，使卡片区与顶部信息框始终同宽。
/// - [unit] 为空（手机等比）：使用 [columns] 列，单元 = 可用宽度均分。
///
/// 返回每张卡的像素落位、单元尺寸、实际列数、占用宽度与整块总高。
HomePackResult packHomeCards(
  List<HomeCardLayout> cards,
  double maxWidth, {
  double gap = homeGridGap,
  double? unit,
  int columns = homeGridMinColumns,
  int minColumns = homeGridMinColumns,
  int maxColumns = homeGridMaxColumns,
}) {
  final int effectiveColumns;
  final double resolvedUnit;
  late final List<_GridSlot> slots;
  if (unit != null && unit > 0) {
    final rawColumns = maxWidth.isFinite
        ? ((maxWidth + gap) / (unit + gap)).floor()
        : maxColumns;
    final candidateColumns = rawColumns.clamp(minColumns, maxColumns);
    final candidateSlots = _layoutSlots(cards, candidateColumns);
    final usedColumns = candidateSlots.fold<int>(0, (widest, slot) {
      final right = slot.col + slot.cols;
      return right > widest ? right : widest;
    });
    effectiveColumns = usedColumns.clamp(minColumns, candidateColumns);
    slots = effectiveColumns == candidateColumns
        ? candidateSlots
        : _layoutSlots(cards, effectiveColumns);
    resolvedUnit = maxWidth <= 0
        ? unit
        : (maxWidth - gap * (effectiveColumns - 1)) / effectiveColumns;
  } else {
    effectiveColumns = columns.clamp(minColumns, maxColumns);
    slots = _layoutSlots(cards, effectiveColumns);
    resolvedUnit = maxWidth <= 0
        ? 0.0
        : (maxWidth - gap * (effectiveColumns - 1)) / effectiveColumns;
  }
  final safeColumns = effectiveColumns <= 0 ? 1 : effectiveColumns;
  final safeUnit = resolvedUnit <= 0 ? 0.0 : resolvedUnit;
  final usedWidth = safeUnit * safeColumns + gap * (safeColumns - 1);

  final placed = <PlacedHomeCard>[];
  var totalHeight = 0.0;

  for (final slot in slots) {
    final left = slot.col * safeUnit + slot.col * gap;
    final top = slot.row * safeUnit + slot.row * gap;
    final width = slot.cols * safeUnit + (slot.cols - 1) * gap;
    final height = slot.rows * safeUnit + (slot.rows - 1) * gap;

    placed.add(
      PlacedHomeCard(
        id: cards[slot.index].id,
        index: slot.index,
        left: left,
        top: top,
        width: width,
        height: height,
        row: slot.row,
        col: slot.col,
        rows: slot.rows,
        cols: slot.cols,
      ),
    );
    if (top + height > totalHeight) totalHeight = top + height;
  }

  return HomePackResult(
    cards: placed,
    unit: safeUnit,
    columns: safeColumns,
    usedWidth: usedWidth,
    totalHeight: totalHeight,
  );
}

/// 把拖动中的卡片落点换算成网格行列。
///
/// 仅接受不与其它卡片重叠的空白格；允许在当前内容底部新增一行，
/// 从而能把两个 1×1 卡片纵向叠放。
({int row, int col})? resolveHomeCardDropCell(
  HomePackResult pack,
  String id,
  Offset local, {
  double gap = homeGridGap,
}) {
  if (pack.unit <= 0) return null;
  PlacedHomeCard? moving;
  for (final card in pack.cards) {
    if (card.id == id) {
      moving = card;
      break;
    }
  }
  if (moving == null) return null;

  final step = pack.unit + gap;
  if (step <= 0) return null;
  final maxCol = pack.columns - moving.cols;
  if (maxCol < 0) return null;
  final currentRows = ((pack.totalHeight + gap) / step).round();
  final maxRow = currentRows.clamp(0, 256);
  final col = ((local.dx + gap / 2) / step).floor().clamp(0, maxCol).toInt();
  final row = ((local.dy + gap / 2) / step).floor().clamp(0, maxRow).toInt();
  final target = Rect.fromLTWH(
    col * step,
    row * step,
    moving.width,
    moving.height,
  );
  for (final card in pack.cards) {
    if (card.id != id && card.rect.overlaps(target)) return null;
  }
  if (moving.row == row && moving.col == col) return null;
  return (row: row, col: col);
}
