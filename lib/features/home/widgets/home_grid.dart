part of '../home_page.dart';

// ─────────────────────────── 首页问候条 ───────────────────────────

class _HomeMasthead extends StatelessWidget {
  const _HomeMasthead({
    required this.accountLabel,
    required this.week,
    required this.designMode,
    required this.onAdd,
    required this.onDone,
  });

  final String accountLabel;
  final int? week;
  final bool designMode;
  final VoidCallback onAdd;
  final VoidCallback onDone;

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 6) return '夜深了';
    if (hour < 9) return '早上好';
    if (hour < 12) return '上午好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  String _dateLine(DateTime now) {
    const weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
    return '${now.month}月${now.day}日 周${weekdays[now.weekday - 1]}';
  }

  Widget _buildTitle(BuildContext context, String greeting, String date) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greeting,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compact ? 28 : 30,
            height: 1.18,
            letterSpacing: -0.5,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              date,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.muted,
              ),
            ),
            if (week != null && week! > 0)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2.5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.blueWash,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '第 $week 周',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.campusBlue,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final name = accountLabel.trim();
    final who = name.isEmpty ? '同学' : name;
    final date = _dateLine(now);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: _buildTitle(context, '$_greeting，$who', date)),
        const SizedBox(width: 10),
        if (designMode)
          M3Pressable(
            enabled: !AppColors.isDesktop,
            child: FilledButton(
              onPressed: onDone,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                shape: const StadiumBorder(),
              ),
              child: const Text('完成'),
            ),
          )
        else
          M3Pressable(
            enabled: !AppColors.isDesktop,
            child: Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: IconButton(
                tooltip: '添加卡片',
                onPressed: onAdd,
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                icon: Icon(Icons.add_rounded, size: 24, color: AppColors.ink),
              ),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────── 卡片网格 ───────────────────────────

class _HomeGrid extends StatefulWidget {
  const _HomeGrid({
    required this.cards,
    required this.unit,
    required this.columns,
    required this.designMode,
    required this.buildCard,
    required this.onReorder,
    required this.onPlace,
    required this.onResize,
    required this.onDelete,
    required this.onRequestEnterDesign,
    required this.onExitDesign,
    this.wideBreakpoint = 760,
  });

  final List<HomeCardLayout> cards;

  /// 桌面目标像素单元；实际宽度小于 [wideBreakpoint] 时自动改用手机等比列。
  final double? unit;
  final double wideBreakpoint;
  final int columns;
  final bool designMode;
  final Widget Function(String id) buildCard;
  final void Function(List<String> newOrder, String movedId) onReorder;
  final void Function(String id, int row, int col) onPlace;
  final void Function(String id, HomeCardSize size) onResize;
  final void Function(String id) onDelete;
  final VoidCallback onRequestEnterDesign;
  final VoidCallback onExitDesign;

  @override
  State<_HomeGrid> createState() => _HomeGridState();
}

class _HomeGridState extends State<_HomeGrid> {
  final _gridKey = GlobalKey();

  ({List<HomeCardLayout> cards, double width, double? unit, int columns})?
  _packedLayout;
  HomePackResult? _packed;
  double? _lastUsedWidth;

  HomePackResult _pack(double width) {
    final layout = (
      cards: widget.cards,
      width: width,
      unit: width >= widget.wideBreakpoint ? widget.unit : null,
      columns: widget.columns,
    );
    if (layout == _packedLayout) return _packed!;
    _packedLayout = layout;
    return _packed = packHomeCards(
      layout.cards,
      width,
      unit: layout.unit,
      columns: layout.columns,
    );
  }

  /// 实时拖动重排：手指移到某张卡范围内即把它插到该卡位置（顺序变化才回调）。
  bool _reorderAt(String id, Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return false;
    final local = box.globalToLocal(globalPosition);
    final pack = _packed;
    if (pack == null) return false;
    int? targetIndex;
    for (final placed in pack.cards) {
      if (placed.id == id) continue;
      if (placed.rect.contains(local)) {
        targetIndex = placed.index;
        break;
      }
    }
    if (targetIndex == null) return false;
    final ids = <String>[for (final card in widget.cards) card.id];
    final from = ids.indexOf(id);
    if (from < 0 || from == targetIndex) return false;
    ids.removeAt(from);
    final to = targetIndex.clamp(0, ids.length);
    ids.insert(to, id);
    if (listEquals(ids, [for (final card in widget.cards) card.id])) {
      return false;
    }
    widget.onReorder(ids, id);
    return true;
  }

  void _handleDragMove(String id, Offset globalPosition) {
    _reorderAt(id, globalPosition);
  }

  ({int row, int col})? _emptyCellAt(String id, Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    final pack = _packed;
    if (box == null || pack == null) return null;
    final local = box.globalToLocal(globalPosition);
    return resolveHomeCardDropCell(pack, id, local);
  }

  void _handleDrop(String id, Offset globalPosition) {
    _reorderAt(id, globalPosition);
    final cell = _emptyCellAt(id, globalPosition);
    if (cell != null) widget.onPlace(id, cell.row, cell.col);
  }

  final Map<String, HomeCardSize> _lastSizes = <String, HomeCardSize>{};

  /// 尺寸发生变化的那一帧不做位置/尺寸补间（否则大卡内容在 1×1 的小框里
  /// 被裁切会闪出「奇怪的东西」）；普通拖动重排仍保留 200ms 平滑动画。
  Widget _cardWidget(PlacedHomeCard placed, {required bool animate}) {
    final size = widget.cards[placed.index].size;
    final prev = _lastSizes[placed.id];
    final changedSize = prev != null && prev != size;
    final duration = !animate || changedSize
        ? Duration.zero
        : const Duration(milliseconds: 200);
    _lastSizes[placed.id] = size;
    return AnimatedPositioned(
      key: ValueKey<String>('card-${placed.id}'),
      duration: duration,
      curve: Curves.easeOutCubic,
      left: placed.left,
      top: placed.top,
      width: placed.width,
      height: placed.height,
      child: _DraggableCard(
        id: placed.id,
        size: size,
        designMode: widget.designMode,
        onMove: (global) => _handleDragMove(placed.id, global),
        onDrop: (global) => _handleDrop(placed.id, global),
        onResize: widget.onResize,
        onDelete: widget.onDelete,
        onRequestEnterDesign: widget.onRequestEnterDesign,
        child: widget.buildCard(placed.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cards.isEmpty) return const _HomeEmpty();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1120.0;
        final pack = _pack(width);
        final widthChanged =
            _lastUsedWidth != null && _lastUsedWidth != pack.usedWidth;
        _lastUsedWidth = pack.usedWidth;
        return Center(
          child: SizedBox(
            width: pack.usedWidth,
            height: pack.totalHeight,
            child: Stack(
              key: _gridKey,
              children: [
                if (widget.designMode)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onExitDesign,
                    ),
                  ),
                for (final placed in pack.cards)
                  _cardWidget(placed, animate: !widthChanged),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DraggableCard extends StatefulWidget {
  const _DraggableCard({
    required this.id,
    required this.size,
    required this.designMode,
    required this.child,
    required this.onMove,
    required this.onDrop,
    required this.onResize,
    required this.onDelete,
    required this.onRequestEnterDesign,
  });

  final String id;
  final HomeCardSize size;
  final bool designMode;
  final Widget child;
  final ValueChanged<Offset> onMove;
  final ValueChanged<Offset> onDrop;
  final void Function(String id, HomeCardSize size) onResize;
  final ValueChanged<String> onDelete;
  final VoidCallback onRequestEnterDesign;

  @override
  State<_DraggableCard> createState() => _DraggableCardState();
}

class _DraggableCardState extends State<_DraggableCard> {
  Offset _dragDelta = Offset.zero;
  Offset _startBase = Offset.zero;
  bool _dragging = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 桌面临时（非安卓）始终可长按拖动；安卓仅在设计模式内可拖。
  bool get _canDrag => !_isAndroid || widget.designMode;

  Future<void> _showSizeMenu(TapDownDetails details) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final origin = box.localToGlobal(details.localPosition);
    final rect = RelativeRect.fromRect(
      Rect.fromPoints(origin, origin),
      Offset.zero & overlay.size,
    );
    final result = await showMenu<String>(
      context: context,
      position: rect,
      items: const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(value: 'small', child: Text('小 · 1×1')),
        PopupMenuItem<String>(value: 'medium', child: Text('中 · 2×2')),
        PopupMenuItem<String>(value: 'large', child: Text('大 · 2×4')),
        PopupMenuDivider(),
        PopupMenuItem<String>(value: 'delete', child: Text('删除卡片')),
      ],
    );
    if (result == null) return;
    if (result == 'delete') {
      widget.onDelete(widget.id);
      return;
    }
    final size = switch (result) {
      'small' => HomeCardSize.s1x1,
      'medium' => HomeCardSize.s2x2,
      _ => HomeCardSize.s2x4,
    };
    widget.onResize(widget.id, size);
  }

  @override
  Widget build(BuildContext context) {
    final showDesignAffordances = _isAndroid && widget.designMode;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: _isAndroid ? null : _showSizeMenu,
      onLongPressStart: (_) {
        if (_canDrag) {
          final rb = context.findRenderObject() as RenderBox?;
          _startBase = rb?.localToGlobal(Offset.zero) ?? Offset.zero;
          setState(() => _dragging = true);
        } else if (_isAndroid) {
          widget.onRequestEnterDesign();
        }
      },
      onLongPressMoveUpdate: (details) {
        if (!_dragging) return;
        // 手指总位移 = offsetFromOrigin。卡片网格在重排时自身也会移动到新格子
        // （base 位移）。漂浮位移必须扣掉这段 base 位移，否则卡片会“漂过头”。
        final rb = context.findRenderObject() as RenderBox?;
        final shift = rb == null
            ? Offset.zero
            : rb.localToGlobal(Offset.zero) - _startBase;
        setState(() => _dragDelta = details.offsetFromOrigin - shift);
        widget.onMove(details.globalPosition);
      },
      onLongPressEnd: (details) {
        if (!_dragging) return;
        setState(() {
          _dragging = false;
          _dragDelta = Offset.zero;
        });
        widget.onDrop(details.globalPosition);
      },
      child: Transform.translate(
        offset: _dragDelta,
        child: Transform.scale(
          scale: _dragging ? 1.03 : 1.0,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            elevation: _dragging ? 10 : 0,
            shadowColor: AppColors.ink.withValues(alpha: 0.18),
            child: Stack(
              children: [
                Positioned.fill(
                  child: ClipRect(
                    child: AbsorbPointer(
                      // 设计模式下屏蔽卡片自身的点击（不得进入详情/二级页），
                      // 但外层的长按拖动、右下尺寸、右上删除仍可用。
                      absorbing: showDesignAffordances,
                      child: widget.child,
                    ),
                  ),
                ),
                // 设计态提示边框（可拖动暗示），随设计模式淡入淡出。
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: showDesignAffordances ? 1 : 0,
                      duration: AppMotion.short4,
                      curve: AppMotion.emphasized,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppColors.campusBlue.withValues(alpha: 0.55),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 设计模式控件：用透明度 + 缩放平滑出现/消失，避免硬切。
                Positioned(
                  right: 2,
                  top: 2,
                  child: _DesignAffordance(
                    visible: showDesignAffordances,
                    child: _CornerButton(
                      icon: Icons.close_rounded,
                      color: AppColors.nowRed,
                      tooltip: '删除卡片',
                      onTap: () => widget.onDelete(widget.id),
                    ),
                  ),
                ),
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: _DesignAffordance(
                    visible: showDesignAffordances,
                    child: _CornerButton(
                      icon: Icons.aspect_ratio_rounded,
                      color: AppColors.muted,
                      tooltip: '调整尺寸',
                      onTap: () =>
                          widget.onResize(widget.id, nextSizeOf(widget.size)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesignAffordance extends StatelessWidget {
  const _DesignAffordance({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        child: AnimatedScale(
          scale: visible ? 1 : 0.8,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: child,
        ),
      ),
    );
  }
}

class _CornerButton extends StatelessWidget {
  const _CornerButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          margin: const EdgeInsets.all(4),
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: AppColors.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppColors.line),
          ),
          child: Icon(icon, size: 14, color: color),
        ),
      ),
    );
  }
}

// ─────────────────────────── 卡片内容 ───────────────────────────

BoxDecoration _homeCardDecoration() => BoxDecoration(
  color: AppColors.surface,
  borderRadius: BorderRadius.circular(20),
);

String _formatKwh(double? value) {
  if (value == null) return '--';
  if (value == value.truncateToDouble()) return value.truncate().toString();
  return value.toStringAsFixed(1);
}

class _DormCard extends StatelessWidget {
  const _DormCard({
    required this.size,
    required this.prefs,
    this.cardReading,
    required this.onOpen,
  });

  final HomeCardSize size;
  final DormPrefs? prefs;
  final CampusCardReading? cardReading;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final reading = prefs?.lastReading;
    final low =
        reading != null &&
        prefs != null &&
        DormElectricityService.isLow(reading, prefs!.alertThreshold);
    final remain = _formatKwh(reading?.remainKwh);
    final cardText = cardReading?.formattedAmount ?? '--';
    final showCardUnit = cardReading == null || !cardReading!.isMasked;
    final cardColor = cardReading != null ? AppColors.ink : AppColors.muted;
    final accent = low ? AppColors.nowRed : AppColors.campusBlue;
    final powerColor = low
        ? AppColors.nowRed
        : (reading != null ? AppColors.ink : AppColors.muted);

    Widget metricRow({
      required IconData icon,
      required Color iconColor,
      required String label,
      required String value,
      required Color valueColor,
      required String? unit,
    }) {
      return Row(
        children: [
          Icon(icon, size: 15, color: iconColor),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        color: valueColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (unit != null) ...[
                      const SizedBox(width: 3),
                      Text(
                        unit,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (size == HomeCardSize.s1x1) {
      return HomeCardSurface(
        onTap: onOpen,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: HomeCompactCardBody(
            icon: Icons.account_balance_wallet_outlined,
            title: kBalanceFeatureName,
          ),
        ),
      );
    }

    return HomeCardSurface(
      onTap: onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pad = homeCardPadding(size, constraints.maxWidth);
          final body = size == HomeCardSize.s2x2
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const HomeCardHeader(
                      icon: Icons.account_balance_wallet_outlined,
                      title: kBalanceFeatureName,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: metricRow(
                                icon: Icons.bolt_rounded,
                                iconColor: accent,
                                label: '电费',
                                value: remain,
                                valueColor: powerColor,
                                unit: '度',
                              ),
                            ),
                          ),
                          Divider(
                            height: 0.6,
                            thickness: 0.6,
                            color: AppColors.lineSoft,
                          ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: metricRow(
                                icon: Icons.credit_card_rounded,
                                iconColor: AppColors.campusBlue,
                                label: '校园卡',
                                value: cardText,
                                valueColor: cardColor,
                                unit: showCardUnit ? '元' : null,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const HomeCardHeader(
                      icon: Icons.account_balance_wallet_outlined,
                      title: kBalanceFeatureName,
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Center(
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.bolt_rounded,
                                          size: 15,
                                          color: accent,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '电费',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.muted,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.baseline,
                                        textBaseline: TextBaseline.alphabetic,
                                        children: [
                                          Text(
                                            remain,
                                            style: TextStyle(
                                              fontSize: 20,
                                              height: 1.1,
                                              fontWeight: FontWeight.w600,
                                              color: powerColor,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '度',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppColors.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                width: 0.6,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 2,
                                ),
                                color: AppColors.lineSoft,
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.credit_card_rounded,
                                          size: 15,
                                          color: AppColors.campusBlue,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '校园卡',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.muted,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.baseline,
                                        textBaseline: TextBaseline.alphabetic,
                                        children: [
                                          Text(
                                            cardText,
                                            style: TextStyle(
                                              fontSize: 20,
                                              height: 1.1,
                                              fontWeight: FontWeight.w600,
                                              color: cardColor,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          if (showCardUnit) ...[
                                            const SizedBox(width: 4),
                                            Text(
                                              '元',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: AppColors.muted,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (low) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '电量偏低，建议尽快充值',
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(
                              context,
                            ).colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
          return Padding(padding: pad, child: body);
        },
      ),
    );
  }
}

class _MailCard extends StatelessWidget {
  const _MailCard({
    required this.size,
    required this.unread,
    required this.recent,
    this.onOpen,
  });

  final HomeCardSize size;
  final int unread;
  final List<MailSummary> recent;
  final VoidCallback? onOpen;

  String get _unreadText => '未读 $unread 封';

  @override
  Widget build(BuildContext context) {
    return _HomeFeedCard(
      size: size,
      icon: Icons.mail_outline_rounded,
      title: '邮件',
      unreadText: _unreadText,
      unreadCount: unread,
      emptyText: '暂无邮件',
      onOpen: onOpen,
      items: [
        for (final mail in recent.take(2))
          (
            title: mail.subject.isEmpty ? '(无主题)' : mail.subject,
            meta: _fromLine(mail),
            unread: !mail.read,
          ),
      ],
    );
  }

  String _fromLine(MailSummary mail) {
    final who = mail.from.isEmpty ? '未知发件人' : mail.from;
    final when = formatMailDate(mail.receivedDate);
    return when.isEmpty ? who : '$who · $when';
  }
}

class _NotifyCard extends StatelessWidget {
  const _NotifyCard({
    required this.size,
    required this.unread,
    required this.recent,
    this.onOpen,
  });

  final HomeCardSize size;
  final int unread;
  final List<AppNotification> recent;
  final VoidCallback? onOpen;

  String get _unreadText => '未读 $unread 条';

  @override
  Widget build(BuildContext context) {
    return _HomeFeedCard(
      size: size,
      icon: Icons.notifications_none_rounded,
      title: '通知',
      unreadText: _unreadText,
      unreadCount: unread,
      emptyText: '暂无通知',
      onOpen: onOpen,
      items: [
        for (final note in recent.take(2))
          (
            title: note.title.isEmpty ? '(无标题)' : note.title,
            meta: _sourceLine(note),
            unread: !note.read,
          ),
      ],
    );
  }

  String _sourceLine(AppNotification note) {
    final source = note.sourceName.isEmpty ? '通知' : note.sourceName;
    final when = _time(note.time);
    return when.isEmpty ? source : '$source · $when';
  }

  static String _time(DateTime? time) {
    if (time == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }
}

typedef _HomeFeedItem = ({String title, String meta, bool unread});

class _HomeFeedCard extends StatelessWidget {
  const _HomeFeedCard({
    required this.size,
    required this.icon,
    required this.title,
    required this.unreadText,
    required this.unreadCount,
    required this.emptyText,
    required this.items,
    required this.onOpen,
  });

  final HomeCardSize size;
  final IconData icon;
  final String title;
  final String unreadText;
  final int unreadCount;
  final String emptyText;
  final List<_HomeFeedItem> items;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final compact = size == HomeCardSize.s1x1;
    if (compact) {
      return HomeCardSurface(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: HomeCompactCardBody(icon: icon, title: title),
        ),
      );
    }

    return HomeCardSurface(
      onTap: onOpen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pad = homeCardPadding(size, constraints.maxWidth);
          final visible = items.take(2).toList(growable: false);
          final compactBadge = unreadCount > 99 ? '99+' : '$unreadCount';
          final badge = unreadCount > 0
              ? (size == HomeCardSize.s2x2 ? compactBadge : unreadText)
              : null;
          return Padding(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HomeCardHeader(icon: icon, title: title, badgeText: badge),
                const SizedBox(height: 10),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            emptyText,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.muted,
                            ),
                          ),
                        )
                      : visible.length == 1
                      ? Align(
                          alignment: Alignment.topLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _FeedRow(item: visible.first),
                          ),
                        )
                      : Column(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _FeedRow(item: visible[0]),
                              ),
                            ),
                            Divider(
                              height: 0.6,
                              thickness: 0.6,
                              color: AppColors.lineSoft,
                            ),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _FeedRow(item: visible[1]),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FeedRow extends StatelessWidget {
  const _FeedRow({required this.item});

  final _HomeFeedItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.unread)
          Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(top: 5.5, right: 7),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.primary,
            ),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                item.meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.25,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlaceholderCard extends StatelessWidget {
  const _PlaceholderCard({required this.id, required this.size});

  final String id;
  final HomeCardSize size;

  HomeCardInfo? get _info => homeCardInfo(id);

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final name = info?.name ?? id;
    final icon = info?.icon ?? Icons.widgets_outlined;
    final compact = size == HomeCardSize.s1x1;
    const subtitle = '功能开发中，敬请期待';
    return HomeCardSurface(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (compact) {
            return Padding(
              padding: const EdgeInsets.all(10),
              child: HomeCompactCardBody(
                icon: id == 'news' ? null : icon,
                glyphText: id == 'news' ? '闻' : null,
                title: name,
              ),
            );
          }
          return Padding(
            padding: homeCardPadding(size, constraints.maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HomeCardHeader(
                  icon: id == 'news' ? null : icon,
                  glyphText: id == 'news' ? '闻' : null,
                  title: name,
                  showChevron: false,
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      subtitle,
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────── 二级：余额中心 ───────────────────────────

class _HomeDormDetail extends StatefulWidget {
  const _HomeDormDetail({required this.onBack});

  final VoidCallback onBack;

  @override
  State<_HomeDormDetail> createState() => _HomeDormDetailState();
}

class _HomeDormDetailState extends State<_HomeDormDetail> {
  bool _showCardBills = false;

  @override
  Widget build(BuildContext context) {
    final isDesktop = AppColors.isDesktop;
    final overview = Column(
      key: const ValueKey('dorm-overview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: isDesktop
              ? const EdgeInsets.fromLTRB(8, 8, 12, 8)
              : const EdgeInsets.fromLTRB(8, 10, 16, 6),
          child: Row(
            children: [
              IconButton(
                onPressed: widget.onBack,
                icon: Icon(
                  isDesktop
                      ? Icons.arrow_back_rounded
                      : Icons.arrow_back_ios_new_rounded,
                  size: isDesktop ? 20 : 19,
                ),
                color: AppColors.ink,
                tooltip: '返回首页',
              ),
              const SizedBox(width: 2),
              const SecondaryPageTitle(kBalanceFeatureName),
            ],
          ),
        ),
        Expanded(
          child: DormPowerPage(
            embedded: true,
            onOpenCardBills: () => setState(() => _showCardBills = true),
          ),
        ),
      ],
    );

    final bills = CampusCardBillsPage(
      key: const ValueKey('dorm-card-bills'),
      embedded: true,
      onBack: () => setState(() => _showCardBills = false),
    );

    return PopScope(
      canPop: !_showCardBills,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showCardBills) {
          setState(() => _showCardBills = false);
        }
      },
      child: SharedAxisSwitcher(
        forward: _showCardBills,
        child: _showCardBills ? bills : overview,
      ),
    );
  }
}

class _HomeEmpty extends StatelessWidget {
  const _HomeEmpty();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      decoration: _homeCardDecoration(),
      child: Column(
        children: [
          Icon(
            Icons.dashboard_customize_outlined,
            size: 30,
            color: AppColors.faint,
          ),
          const SizedBox(height: 8),
          Text(
            '首页卡片准备中',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
