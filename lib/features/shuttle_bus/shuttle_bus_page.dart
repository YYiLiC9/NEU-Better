import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/auth/auth_session.dart';
import '../../core/models/shuttle_bus_models.dart';
import '../../core/network/shuttle_bus_client.dart';
import '../timetable/campus_schedule_resolver.dart';
import '../timetable/timetable_models.dart';
import 'shuttle_bus_cache.dart';
import 'shuttle_bus_pay_page.dart';

/// 南湖/浑南学生班车时刻倒计时、在线预约与乘车记录页面。
///
/// - [onOpenEcode] 仅在安卓端传入；Windows 桌面端保持 `null`（不显示 e码通入口）。
class ShuttleBusPage extends ConsumerStatefulWidget {
  const ShuttleBusPage({
    super.key,
    required this.session,
    this.onBack,
    this.onOpenEcode,
    this.clientFactory,
    this.cache,
    this.now,
    this.openPayment,
    this.disclaimerDuration = const Duration(seconds: 10),
    this.disclaimerPrefs,
  });

  final AuthSession session;
  final VoidCallback? onBack;
  final VoidCallback? onOpenEcode;
  final ShuttleBusClient Function(AuthSession session)? clientFactory;
  final ShuttleBusCache? cache;
  final DateTime Function()? now;
  final Future<bool> Function(BuildContext context, String payUrl)? openPayment;
  final Duration disclaimerDuration;
  final ShuttleBusDisclaimerPrefs? disclaimerPrefs;

  @override
  ConsumerState<ShuttleBusPage> createState() => _ShuttleBusPageState();
}

class _ShuttleBusPageState extends ConsumerState<ShuttleBusPage> {
  Timer? _countdownTimer;
  ShuttleBusClient? _client;
  ShuttleBusSnapshot? _snapshot;
  bool _loading = false;
  bool _submitting = false;
  String? _error;

  late ShuttleBusDirection _direction;
  String? _selectedDate;
  int? _selectedSlotId;

  DateTime _now() => (widget.now ?? DateTime.now)();

  ShuttleBusCache get _cache => widget.cache ?? ShuttleBusCache.instance;

  ShuttleBusClient get _activeClient =>
      _client ??=
          widget.clientFactory?.call(widget.session) ??
          ShuttleBusClient(widget.session);

  @override
  void initState() {
    super.initState();
    final activeCampus = ref.read(activeCampusScheduleProvider);
    _direction = activeCampus == CampusSchedule.nanhu
        ? ShuttleBusDirection.nanhuToHunnan
        : ShuttleBusDirection.hunnanToNanhu;

    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
    unawaited(_bootstrap());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showDisclaimerDialog());
    });
  }

  Future<void> _showDisclaimerDialog() async {
    final prefs = widget.disclaimerPrefs ?? ShuttleBusDisclaimerPrefs.instance;
    final state = await prefs.loadFor(widget.session.studentId);
    if (!mounted || !state.shouldShow) return;
    final dontRemind = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ShuttleBusDisclaimerDialog(
        countdownSeconds: widget.disclaimerDuration.inSeconds,
        allowDontRemind: state.allowDontRemind,
      ),
    );
    await prefs.recordAck(
      widget.session.studentId,
      dontRemind: state.allowDontRemind && dontRemind == true,
    );
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _client?.close();
    _client = null;
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final cached = await _cache.loadFor(widget.session.studentId);
    if (!mounted) return;
    if (cached != null) {
      setState(() {
        _snapshot = cached;
        _syncSelection();
      });
    }
    await _refresh(silentIfCached: cached != null);
  }

  Future<void> _refresh({bool silentIfCached = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      if (!silentIfCached || _snapshot == null) _error = null;
    });
    try {
      final fresh = await _activeClient.fetchSnapshot();
      await _cache.save(widget.session.studentId, fresh);
      if (!mounted) return;
      setState(() {
        _snapshot = fresh;
        _loading = false;
        _error = null;
        _syncSelection();
      });
    } on ShuttleBusException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '校车预约信息加载失败，请稍后重试';
      });
    }
  }

  void _syncSelection() {
    final schedule = _snapshot?.scheduleFor(_direction);
    final days = schedule?.days ?? const <ShuttleBusDaySlots>[];
    if (days.isEmpty) {
      _selectedDate = null;
      _selectedSlotId = null;
      return;
    }
    var day = days.first;
    for (final d in days) {
      if (d.date == _selectedDate) {
        day = d;
        break;
      }
    }
    _selectedDate = day.date;
    final hasSlot = day.slots.any((s) => s.id == _selectedSlotId);
    if (!hasSlot) {
      _selectedSlotId = day.slots.isNotEmpty ? day.slots.first.id : null;
    }
  }

  ShuttleBusDaySlots? get _currentDay {
    final days = _snapshot?.scheduleFor(_direction)?.days ?? const [];
    for (final day in days) {
      if (day.date == _selectedDate) return day;
    }
    return days.isNotEmpty ? days.first : null;
  }

  ShuttleBusSlot? get _currentSlot {
    final day = _currentDay;
    if (day == null) return null;
    for (final slot in day.slots) {
      if (slot.id == _selectedSlotId) return slot;
    }
    return day.slots.isNotEmpty ? day.slots.first : null;
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmAndBook() async {
    final schedule = _snapshot?.scheduleFor(_direction);
    final day = _currentDay;
    final slot = _currentSlot;
    if (day == null || slot == null) return;
    final requiresPay = schedule?.requiresPay ?? true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _BookingTermsDialog(
        direction: _direction,
        day: day,
        slot: slot,
        requiresPay: requiresPay,
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _submitting = true);
    try {
      final result = await _activeClient.createOrder(
        direction: _direction,
        bookDate: day.date,
        slot: slot,
        requiresPay: requiresPay,
      );
      if (!mounted) return;
      final payParams = result.payParams;
      if (payParams != null) {
        final opener = widget.openPayment ?? openShuttleBusPayment;
        await opener(context, payParams.paymentUrl);
      } else {
        _showToast('预约成功');
      }
      if (mounted) await _refresh(silentIfCached: true);
    } on ShuttleBusException catch (error) {
      _showToast(error.message);
    } catch (_) {
      _showToast('提交预约失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _repayOrder(ShuttleBusOrder order) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final params = await _activeClient.fetchRepayParams(order.id);
      if (!mounted) return;
      final opener = widget.openPayment ?? openShuttleBusPayment;
      await opener(context, params.paymentUrl);
      if (mounted) await _refresh(silentIfCached: true);
    } on ShuttleBusException catch (error) {
      _showToast(error.message);
    } catch (_) {
      _showToast('获取支付链接失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _cancelOrder(ShuttleBusOrder order) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '取消校车预约',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        content: Text(
          '确认取消 ${order.displayDirection}（${order.bookDate} ${order.displayPeriod}）的预约？取消后无法恢复。',
          style: TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('返回'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认取消'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _submitting = true);
    try {
      await _activeClient.cancelOrder(order.id);
      _showToast('预约已取消');
      if (mounted) await _refresh(silentIfCached: true);
    } on ShuttleBusException catch (error) {
      _showToast(error.message);
    } catch (_) {
      _showToast('取消预约失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  bool get _compact => MediaQuery.sizeOf(context).width < 760;

  @override
  Widget build(BuildContext context) {
    final refreshAction = IconButton(
      tooltip: '刷新班次',
      onPressed: _loading ? null : () => _refresh(),
      icon: _loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 20),
      color: AppColors.ink,
    );

    final header = SecondaryPageHeader(
      title: '校车预约',
      onBack: widget.onBack ?? () => Navigator.of(context).maybePop(),
      actions: [refreshAction],
    );

    final now = _now();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onBack == null && showWindowsTitleBar)
          const WindowsTitleBar(),
        header,
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _refresh(silentIfCached: true),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                _compact ? 16 : 36,
                4,
                _compact ? 16 : 36,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildCountdownCard(now),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        _buildErrorBanner(_error!),
                      ],
                      const SizedBox(height: 12),
                      _buildBookingCard(),
                      const SizedBox(height: 12),
                      _buildOrdersCard(now),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (widget.onBack != null) return content;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(bottom: false, child: content),
    );
  }

  Widget _buildCountdownCard(DateTime now) {
    final next = computeNextShuttleBus(_direction, now);
    return M3SurfaceCard(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                for (final dir in ShuttleBusDirection.values)
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() {
                        _direction = dir;
                        _syncSelection();
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _direction == dir
                              ? AppColors.surface
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                          boxShadow: _direction == dir
                              ? [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.06),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Text(
                          dir.shortLabel,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: _direction == dir
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _direction == dir
                                ? AppColors.campusBlue
                                : AppColors.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '下一班发车',
                    style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${next.dayPrefix}${next.timeLabel}',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                      height: 1.05,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.blueWash,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${next.countdownText}后发车',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.campusBlue,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.location_on_outlined, size: 15, color: AppColors.muted),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '${_direction.departureCampus} · ${_direction.boardingPoint}',
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in _direction.regularTimes)
                _ScheduleTimeChip(
                  label: t,
                  highlighted: !next.isTomorrow && next.timeLabel == t,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '常规班次每日发车，发车前 12 小时关闭对应班次的预约和取消。',
            style: TextStyle(fontSize: 11.5, color: AppColors.faint),
          ),
        ],
      ),
    );
  }

  Widget _buildBookingCard() {
    final schedule = _snapshot?.scheduleFor(_direction);
    final days = schedule?.days ?? const <ShuttleBusDaySlots>[];
    final currentDay = _currentDay;
    final currentSlot = _currentSlot;
    final requiresPay = schedule?.requiresPay ?? true;

    return M3SurfaceCard(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '在线预约',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                requiresPay ? '学生 ¥2.00' : '免费预约',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.campusBlue,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_snapshot == null && _loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                '当前方向暂无可预约班次，请稍后刷新查看。',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              ),
            )
          else ...[
            Text(
              '选择日期',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final day in days)
                  _SelectPill(
                    label: '${day.shortDateLabel} ${day.weekdayLabel}',
                    selected: day.date == currentDay?.date,
                    onTap: () => setState(() {
                      _selectedDate = day.date;
                      _selectedSlotId = day.slots.isNotEmpty
                          ? day.slots.first.id
                          : null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '选择时段',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final slot in currentDay?.slots ?? const <ShuttleBusSlot>[])
                  _SelectPill(
                    label: slot.displayTime,
                    selected: slot.id == currentSlot?.id,
                    onTap: () => setState(() => _selectedSlotId = slot.id),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: FilledButton(
                onPressed: (_submitting || currentSlot == null)
                    ? null
                    : _confirmAndBook,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        requiresPay ? '提交预约并去支付' : '提交预约',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOrdersCard(DateTime now) {
    final orders = _snapshot?.orders ?? const <ShuttleBusOrder>[];
    return M3SurfaceCard(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '我的预约',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: 8),
              if (orders.isNotEmpty)
                Text(
                  '${orders.length} 条',
                  style: TextStyle(fontSize: 12, color: AppColors.faint),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_snapshot == null && _loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '暂无班车预约记录',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < orders.length; i++) ...[
                  if (i > 0) ...[
                    const SizedBox(height: 10),
                    Divider(height: 0.6, color: AppColors.lineSoft),
                    const SizedBox(height: 10),
                  ],
                  _OrderItemTile(
                    order: orders[i],
                    now: now,
                    busy: _submitting,
                    onRepay: () => unawaited(_repayOrder(orders[i])),
                    onCancel: () => unawaited(_cancelOrder(orders[i])),
                    onOpenEcode: widget.onOpenEcode,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onErrorContainer;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: fg),
            ),
          ),
          TextButton(
            onPressed: _loading ? null : () => _refresh(),
            style: TextButton.styleFrom(
              foregroundColor: fg,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _ScheduleTimeChip extends StatelessWidget {
  const _ScheduleTimeChip({required this.label, required this.highlighted});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: highlighted ? AppColors.blueWash : AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlighted ? AppColors.campusBlue : Colors.transparent,
          width: 1,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
          color: highlighted ? AppColors.campusBlue : AppColors.ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _SelectPill extends StatelessWidget {
  const _SelectPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.blueWash : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.campusBlue : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppColors.campusBlue : AppColors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _OrderItemTile extends StatelessWidget {
  const _OrderItemTile({
    required this.order,
    required this.now,
    required this.busy,
    required this.onRepay,
    required this.onCancel,
    this.onOpenEcode,
  });

  final ShuttleBusOrder order;
  final DateTime now;
  final bool busy;
  final VoidCallback onRepay;
  final VoidCallback onCancel;
  final VoidCallback? onOpenEcode;

  Color _statusColor() => switch (order.status) {
    ShuttleBusOrderStatus.booked => AppColors.campusBlue,
    ShuttleBusOrderStatus.checkedIn ||
    ShuttleBusOrderStatus.checkedOut ||
    ShuttleBusOrderStatus.completed => const Color(0xFF1E9E63),
    ShuttleBusOrderStatus.unpaid => const Color(0xFFD97706),
    _ => AppColors.muted,
  };

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor();
    final canCancel = order.canCancelNow(now);
    final showEcodeBtn =
        order.status == ShuttleBusOrderStatus.booked && onOpenEcode != null;
    final showRepayBtn = order.status == ShuttleBusOrderStatus.unpaid;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                order.displayDirection,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                order.status.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: statusColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Text(
              '${order.bookDate}  ${order.displayPeriod}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            Text(
              order.priceYuanText,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        if (order.sn.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            '单号：${order.sn}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: AppColors.faint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
        if (showRepayBtn || showEcodeBtn || canCancel) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (showRepayBtn)
                FilledButton.tonal(
                  onPressed: busy ? null : onRepay,
                  child: const Text('继续支付'),
                ),
              if (showEcodeBtn)
                FilledButton.tonalIcon(
                  onPressed: onOpenEcode,
                  icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                  label: const Text('出示 e码通'),
                ),
              if (canCancel)
                OutlinedButton(
                  onPressed: busy ? null : onCancel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                  ),
                  child: const Text('取消预约'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _BookingTermsDialog extends StatefulWidget {
  const _BookingTermsDialog({
    required this.direction,
    required this.day,
    required this.slot,
    required this.requiresPay,
  });

  final ShuttleBusDirection direction;
  final ShuttleBusDaySlots day;
  final ShuttleBusSlot slot;
  final bool requiresPay;

  @override
  State<_BookingTermsDialog> createState() => _BookingTermsDialogState();
}

class _BookingTermsDialogState extends State<_BookingTermsDialog> {
  bool _agreed = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        '学生班车收费标准与须知',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: AppColors.ink,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.blueWash,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.direction.shortLabel} · ${widget.day.shortDateLabel} ${widget.slot.displayTime}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.requiresPay ? '收费标准：学生 ¥2.00' : '收费标准：免费',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.campusBlue,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '南湖校区：图书馆北侧广场（11:30、16:30、21:10）\n'
                '浑南校区：学生第一宿舍东侧马路（08:00、13:30、17:30）\n\n'
                '1. 需在预约后 20 分钟内完成支付，逾期订单自动取消。\n'
                '2. 发车前 12 小时关闭对应班次的预约和取消。\n'
                '3. 支付完成后因已预订座位，费用不予退还，请谨慎操作。\n'
                '4. 乘车时请向工作人员出示“e码通”核验上车。',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.muted,
                  height: 1.55,
                ),
              ),
            ),
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _agreed = !_agreed),
              child: Row(
                children: [
                  Checkbox(
                    value: _agreed,
                    onChanged: (value) =>
                        setState(() => _agreed = value == true),
                  ),
                  Expanded(
                    child: Text(
                      '我同意并遵守上述条款',
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('返回'),
        ),
        FilledButton(
          onPressed: _agreed ? () => Navigator.of(context).pop(true) : null,
          child: Text(widget.requiresPay ? '去支付' : '确认预约'),
        ),
      ],
    );
  }
}

class _ShuttleBusDisclaimerDialog extends StatefulWidget {
  const _ShuttleBusDisclaimerDialog({
    required this.countdownSeconds,
    this.allowDontRemind = false,
  });

  final int countdownSeconds;
  final bool allowDontRemind;

  @override
  State<_ShuttleBusDisclaimerDialog> createState() =>
      _ShuttleBusDisclaimerDialogState();
}

class _ShuttleBusDisclaimerDialogState
    extends State<_ShuttleBusDisclaimerDialog> {
  Timer? _timer;
  late int _remainingSeconds = widget.countdownSeconds > 0
      ? widget.countdownSeconds
      : 0;
  bool _dontRemind = false;

  @override
  void initState() {
    super.initState();
    if (_remainingSeconds > 0) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          _remainingSeconds = _remainingSeconds > 0 ? _remainingSeconds - 1 : 0;
        });
        if (_remainingSeconds <= 0) {
          timer.cancel();
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final locked = _remainingSeconds > 0;
    return PopScope(
      canPop: !locked,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: AppColors.danger,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '校车预约免责声明',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '1. 非官方客户端声明\n'
                  'NEU Better 为第三方开源工具，仅调用学校预约平台（book.neu.edu.cn）与校园统一支付平台（pay.neu.edu.cn）接口，不代表东北大学官方立场。\n\n'
                  '2. 支付与资金安全\n'
                  '所有支付操作均在学校官方支付网关及支付宝、微信、银联、中国银行等官方应用内完成，本软件不接触、不存储您的支付密码或账户资金信息。\n\n'
                  '3. 预约与退改风险\n'
                  '学生班车需至少提前 12 小时填报，下单后需在 20 分钟内完成支付，支付完成后不支持退款。因网络波动、接口变动、支付延迟、错选班次或未按时核销等产生的风险及后果由使用者自行承担；如遇页面或状态异常，请以「智慧东大」或学校官方平台为准。\n\n'
                  '4. 使用确认\n'
                  '继续使用本功能即表示您已充分阅读、理解并同意承担上述相关风险。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.muted,
                    height: 1.55,
                  ),
                ),
              ),
              if (locked) ...[
                const SizedBox(height: 10),
                Text(
                  widget.allowDontRemind
                      ? '请阅读免责声明，$_remainingSeconds 秒后可关闭或选择不再提醒'
                      : '请阅读免责声明，$_remainingSeconds 秒后可关闭',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.campusBlue,
                  ),
                ),
              ],
              if (widget.allowDontRemind) ...[
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: locked
                      ? null
                      : () => setState(() => _dontRemind = !_dontRemind),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _dontRemind,
                        onChanged: locked
                            ? null
                            : (value) =>
                                  setState(() => _dontRemind = value == true),
                      ),
                      Expanded(
                        child: Text(
                          '以后进入不再提醒',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: locked ? AppColors.faint : AppColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: locked
                  ? null
                  : () => Navigator.of(context).pop(_dontRemind),
              child: Text(locked ? '我已知晓（${_remainingSeconds}s）' : '我已知晓并同意'),
            ),
          ),
        ],
      ),
    );
  }
}
