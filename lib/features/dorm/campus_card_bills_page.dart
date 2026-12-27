import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/auth/auth_session.dart';
import '../../core/models/campus_card_bill_models.dart';
import '../../core/network/campus_card_client.dart';
import '../../core/network/ecard_bill_client.dart';
import '../auth/auth_controller.dart';
import 'campus_card_bill_cache.dart';

/// 校园卡消费流水与月度账单页面（支持嵌入「余额中心」或独立路由打开）。
class CampusCardBillsPage extends ConsumerStatefulWidget {
  const CampusCardBillsPage({
    super.key,
    this.embedded = false,
    this.onBack,
    this.initialBalance,
    this.clientFactory,
    this.billCache,
    this.now,
  });

  final bool embedded;
  final VoidCallback? onBack;
  final CampusCardReading? initialBalance;
  final EcardBillClient Function(AuthSession session)? clientFactory;
  final CampusCardBillCache? billCache;
  final DateTime Function()? now;

  @override
  ConsumerState<CampusCardBillsPage> createState() =>
      _CampusCardBillsPageState();
}

class _CampusCardBillsPageState extends ConsumerState<CampusCardBillsPage> {
  static const int _maxMonthsBack = 12;
  static const Duration _currentMonthReuseWindow = Duration(seconds: 30);

  DateTime _now() => (widget.now ?? DateTime.now)();
  late final DateTime _today = _now();
  late int _year = _today.year;
  late int _month = _today.month;

  CampusCardMonthBills? _monthBills;
  CampusCardAccountOverview? _latestOverview;
  late CampusCardReading? _fallbackBalance = widget.initialBalance;
  bool _loading = false;
  bool _hasCompletedInitialFetch = false;
  bool _disposed = false;
  String? _error;
  CampusCardBillCategory? _selectedCategory;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int _loadEpoch = 0;

  EcardBillClient? _client;
  String? _clientStudentId;
  final Map<String, Future<CampusCardMonthBills>> _inFlight =
      <String, Future<CampusCardMonthBills>>{};

  EcardBillClient _ensureClient(AuthSession session) {
    if (_client != null && _clientStudentId == session.studentId) {
      return _client!;
    }
    _client?.close();
    _clientStudentId = session.studentId;
    _client = widget.clientFactory?.call(session) ?? EcardBillClient(session);
    return _client!;
  }

  @override
  void initState() {
    super.initState();
    _loadFallbackBalance();
    _loadMonth(refresh: true);
  }

  Future<void> _loadFallbackBalance() async {
    if (widget.initialBalance != null || widget.billCache != null) return;
    final auth = ref.read(authControllerProvider);
    final session = auth is AuthAuthenticated ? auth.session : null;
    if (session == null) return;
    final cached = await CampusCardCache.instance.loadFor(session.studentId);
    if (!mounted || cached == null || _fallbackBalance != null) return;
    setState(() => _fallbackBalance = cached);
  }

  @override
  void dispose() {
    _disposed = true;
    _client?.close();
    _client = null;
    _searchController.dispose();
    super.dispose();
  }

  bool get _isCurrentMonth => _year == _today.year && _month == _today.month;

  int get _monthsAgo =>
      (_today.year - _year) * 12 + (_today.month - _month);

  static String _monthKey(String studentId, int year, int month) =>
      '$studentId:$year-${month.toString().padLeft(2, '0')}';

  void _shiftMonth(int delta) {
    final next = DateTime(_year, _month + delta, 1);
    final nextAgo = (_today.year - next.year) * 12 + (_today.month - next.month);
    if (nextAgo < 0 || nextAgo > _maxMonthsBack) return;
    setState(() {
      _year = next.year;
      _month = next.month;
      _selectedCategory = null;
      _error = null;
      _monthBills = null;
    });
    _loadMonth(refresh: true, forceNetwork: false);
  }

  Future<CampusCardMonthBills> _fetchOrJoin(
    EcardBillClient client,
    AuthSession session,
    int year,
    int month, {
    required bool forceOverview,
  }) {
    final key = _monthKey(session.studentId, year, month);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    late final Future<CampusCardMonthBills> future;
    future = () async {
      try {
        return await client.fetchMonth(
          year: year,
          month: month,
          forceOverview: forceOverview,
        );
      } finally {
        if (identical(_inFlight[key], future)) {
          _inFlight.remove(key);
        }
      }
    }();
    _inFlight[key] = future;
    return future;
  }

  Future<void> _loadMonth({
    required bool refresh,
    bool forceNetwork = false,
  }) async {
    final auth = ref.read(authControllerProvider);
    final session = auth is AuthAuthenticated ? auth.session : null;
    if (session == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '请先登录后查看校园卡消费流水';
        });
      }
      return;
    }

    final epoch = ++_loadEpoch;
    final year = _year;
    final month = _month;
    final cache = widget.billCache ?? CampusCardBillCache.instance;
    final cached = await cache.loadFor(session.studentId, year, month);
    if (!mounted || epoch != _loadEpoch) return;
    if (cached != null) {
      setState(() {
        _monthBills = cached;
        _latestOverview ??= cached.accountOverview;
      });
    }

    if (!refresh) return;

    if (!forceNetwork && cached != null) {
      if (CampusCardBillCache.isHistoricalMonthComplete(cached, _today)) {
        setState(() {
          _loading = false;
          _error = null;
        });
        unawaited(_schedulePrefetchPrevious(session, year, month));
        return;
      }
      final isCurrent = year == _today.year && month == _today.month;
      if (isCurrent &&
          _hasCompletedInitialFetch &&
          _now().difference(cached.fetchedAt).abs() <
              _currentMonthReuseWindow) {
        setState(() {
          _loading = false;
          _error = null;
        });
        unawaited(_schedulePrefetchPrevious(session, year, month));
        return;
      }
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    final client = _ensureClient(session);
    try {
      final fresh = await _fetchOrJoin(
        client,
        session,
        year,
        month,
        forceOverview: forceNetwork || _latestOverview == null,
      );
      if (_disposed || !mounted || epoch != _loadEpoch) return;
      final saved = await cache.save(session.studentId, fresh);
      final overviewBalance = fresh.accountOverview?.balance;
      if (overviewBalance != null && widget.billCache == null) {
        unawaited(
          CampusCardCache.instance.save(
            session.studentId,
            CampusCardReading(
              balance: overviewBalance,
              rawValue: overviewBalance.toStringAsFixed(2),
              unit: '元',
              isMasked: false,
              fetchedAt: fresh.fetchedAt,
            ),
          ),
        );
      }
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _loading = false;
        _hasCompletedInitialFetch = true;
        if (fresh.accountOverview != null) {
          _latestOverview = fresh.accountOverview;
        }
        if (saved || _monthBills == null) {
          _monthBills = fresh;
        }
      });
      unawaited(_schedulePrefetchPrevious(session, year, month));
    } on EcardBillQueryException catch (error) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _loading = false;
        _error = '校园卡流水加载失败，请确认校园网连接后重试';
      });
    }
  }

  Future<void> _schedulePrefetchPrevious(
    AuthSession session,
    int year,
    int month,
  ) async {
    if (_disposed || !mounted) return;
    final prev = DateTime(year, month - 1, 1);
    final prevAgo = (_today.year - prev.year) * 12 + (_today.month - prev.month);
    if (prevAgo < 0 || prevAgo > _maxMonthsBack) return;

    final key = _monthKey(session.studentId, prev.year, prev.month);
    if (_inFlight.containsKey(key)) return;

    final cache = widget.billCache ?? CampusCardBillCache.instance;
    final existing = await cache.loadFor(
      session.studentId,
      prev.year,
      prev.month,
    );
    if (_disposed || !mounted) return;
    if (existing != null &&
        CampusCardBillCache.isHistoricalMonthComplete(existing, _today)) {
      return;
    }

    final client = _ensureClient(session);
    try {
      final fresh = await _fetchOrJoin(
        client,
        session,
        prev.year,
        prev.month,
        forceOverview: false,
      );
      if (fresh.year == prev.year && fresh.month == prev.month) {
        await cache.save(session.studentId, fresh);
        if (!_disposed && mounted && fresh.accountOverview != null) {
          setState(() => _latestOverview = fresh.accountOverview);
        }
      }
    } catch (error) {
      debugPrint(
        '[card_bills] prefetch ${prev.year}-${prev.month} skipped: $error',
      );
    }
  }

  List<CampusCardBill> get _filteredBills {
    final source = _monthBills?.bills ?? const <CampusCardBill>[];
    final query = _searchQuery.trim().toLowerCase();
    return <CampusCardBill>[
      for (final bill in source)
        if ((_selectedCategory == null || bill.category == _selectedCategory) &&
            (query.isEmpty ||
                bill.station.toLowerCase().contains(query) ||
                bill.subject.toLowerCase().contains(query) ||
                bill.category.label.contains(query)))
          bill,
    ];
  }

  bool get _compact => MediaQuery.sizeOf(context).width < 760;

  @override
  Widget build(BuildContext context) {
    final refreshAction = IconButton(
      tooltip: '刷新账单',
      onPressed: _loading ? null : () => _loadMonth(refresh: true, forceNetwork: true),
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
      title: '校园卡账单',
      onBack: widget.onBack ??
          (widget.embedded ? null : () => Navigator.of(context).maybePop()),
      actions: [refreshAction],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded && showWindowsTitleBar) const WindowsTitleBar(),
        header,
        Expanded(
          child: SingleChildScrollView(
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
                    _buildMonthSelector(),
                    const SizedBox(height: 12),
                    _buildSummaryCard(),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      _buildErrorBanner(_error!),
                    ],
                    if ((_monthBills?.categoryExpenses ?? const {}).isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _buildCategoryCard(_monthBills!.categoryExpenses),
                    ],
                    const SizedBox(height: 12),
                    _buildSearchField(),
                    const SizedBox(height: 14),
                    _buildBillList(),
                    if (_monthBills?.truncated == true) ...[
                      const SizedBox(height: 12),
                      Text(
                        '本月流水较多，已展示前 ${EcardBillClient.maxBillPages} 页记录',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: AppColors.faint),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (widget.embedded) return body;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(bottom: false, child: body),
    );
  }

  Widget _buildMonthSelector() {
    final canPrev = _monthsAgo < _maxMonthsBack;
    final canNext = _monthsAgo > 0;
    final viaWebVpn = _monthBills?.viaWebVpn == true;

    return M3SurfaceCard(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: '上个月',
            onPressed: canPrev ? () => _shiftMonth(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 22),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$_year 年 $_month 月',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (viaWebVpn) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.blueWash,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'WebVPN',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppColors.campusBlue,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: '下个月',
            onPressed: canNext ? () => _shiftMonth(1) : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 22),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard() {
    final overview = _monthBills?.accountOverview ?? _latestOverview;
    final fallback = _fallbackBalance;
    final balance = overview?.balance ?? fallback?.balance;
    final subsidy = overview?.subsidy;
    final status = overview?.status;
    final totalExpense = _monthBills?.totalExpense ?? 0;
    final totalIncome = _monthBills?.totalIncome ?? 0;
    final middleLabel = _isCurrentMonth ? '今日支出' : '消费笔数';
    final middleValue = _isCurrentMonth
        ? '¥ ${(_monthBills?.todayExpense(_today) ?? 0).toStringAsFixed(2)}'
        : '${_monthBills?.expenseCount ?? 0} 笔';

    return M3SurfaceCard(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const M3IconBadge(
                icon: Icons.credit_card_rounded,
                size: 38,
                iconSize: 19,
                radius: 12,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '卡内余额',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      balance != null
                          ? '¥ ${balance.toStringAsFixed(2)}'
                          : (fallback?.isMasked == true
                                ? fallback!.rawValue
                                : '—'),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (status != null && status.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: status == '正常'
                            ? const Color(0xFF1E9E63).withValues(alpha: 0.12)
                            : AppColors.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        status,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: status == '正常'
                              ? const Color(0xFF1E9E63)
                              : AppColors.danger,
                        ),
                      ),
                    ),
                  if (subsidy != null && subsidy > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      '补助 ¥${subsidy.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 0.6, thickness: 0.6, color: AppColors.lineSoft),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: '本月支出',
                  value: '¥ ${totalExpense.toStringAsFixed(2)}',
                  valueColor: AppColors.ink,
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: middleLabel,
                  value: middleValue,
                  valueColor: AppColors.ink,
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: '本月充值',
                  value: '¥ ${totalIncome.toStringAsFixed(2)}',
                  valueColor: const Color(0xFF1E9E63),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryCard(Map<CampusCardBillCategory, double> totals) {
    final grandTotal = totals.values.fold<double>(0, (sum, v) => sum + v);
    return M3SurfaceCard(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '支出构成',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          if (grandTotal > 0)
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    for (final entry in totals.entries)
                      Expanded(
                        flex: (entry.value * 100 / grandTotal)
                            .round()
                            .clamp(1, 100),
                        child: Container(color: _categoryColor(entry.key)),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChipItem(
                label: '全部',
                selected: _selectedCategory == null,
                color: AppColors.campusBlue,
                onTap: () => setState(() => _selectedCategory = null),
              ),
              for (final entry in totals.entries)
                _FilterChipItem(
                  label: '${entry.key.label} ¥${entry.value.toStringAsFixed(0)}',
                  selected: _selectedCategory == entry.key,
                  color: _categoryColor(entry.key),
                  onTap: () => setState(() {
                    _selectedCategory = _selectedCategory == entry.key
                        ? null
                        : entry.key;
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      onChanged: (value) => setState(() => _searchQuery = value),
      style: TextStyle(fontSize: 13, color: AppColors.ink),
      decoration: InputDecoration(
        hintText: '搜索商户、食堂或摘要',
        hintStyle: TextStyle(fontSize: 12.5, color: AppColors.faint),
        prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppColors.muted),
        suffixIcon: _searchQuery.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
                icon: Icon(Icons.close_rounded, size: 16, color: AppColors.muted),
              ),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildBillList() {
    if (_monthBills == null && _loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final filtered = _filteredBills;
    if (filtered.isEmpty) {
      final hasAny = (_monthBills?.bills.isNotEmpty ?? false);
      return M3SurfaceCard(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
        child: Column(
          children: [
            Icon(
              hasAny ? Icons.filter_alt_off_outlined : Icons.receipt_long_outlined,
              size: 30,
              color: AppColors.faint,
            ),
            const SizedBox(height: 10),
            Text(
              hasAny
                  ? '没有符合筛选条件的记录'
                  : (_error != null ? '暂未获取到本月流水' : '本月暂无消费记录'),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
      );
    }

    final groups = CampusCardMonthBills.groupBillsByDate(filtered);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < groups.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _buildDayGroup(groups[i]),
        ],
      ],
    );
  }

  Widget _buildDayGroup(CampusCardDayGroup group) {
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final dateText =
        '${group.date.month}月${group.date.day}日 ${weekdays[group.date.weekday - 1]}';
    final parts = <String>[
      if (group.dayExpense > 0) '支 ¥${group.dayExpense.toStringAsFixed(2)}',
      if (group.dayIncome > 0) '收 ¥${group.dayIncome.toStringAsFixed(2)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Row(
            children: [
              Text(
                dateText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.muted,
                ),
              ),
              const Spacer(),
              Text(
                parts.join(' · '),
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.faint,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        M3SurfaceCard(
          radius: 18,
          child: Column(
            children: [
              for (var i = 0; i < group.items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: 58,
                    color: AppColors.lineSoft,
                  ),
                _BillRow(bill: group.items[i]),
              ],
            ],
          ),
        ),
      ],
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
            onPressed: _loading
                ? null
                : () => _loadMonth(refresh: true, forceNetwork: true),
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

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _FilterChipItem extends StatelessWidget {
  const _FilterChipItem({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: AppColors.isDark ? 0.28 : 0.14)
              : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? color : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? (AppColors.isDark ? Colors.white : color) : AppColors.muted,
          ),
        ),
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow({required this.bill});

  final CampusCardBill bill;

  @override
  Widget build(BuildContext context) {
    final color = _categoryColor(bill.category);
    final sign = bill.isIncome ? '+' : '-';
    final amountColor = bill.isIncome
        ? const Color(0xFF1E9E63)
        : AppColors.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: AppColors.isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(_categoryIcon(bill.category), size: 17, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  bill.subject.isNotEmpty && bill.subject != bill.displayTitle
                      ? '${bill.timeLabel} · ${bill.subject}'
                      : '${bill.timeLabel} · ${bill.category.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$sign${bill.absAmount.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: amountColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (bill.balanceAfter != null) ...[
                const SizedBox(height: 2),
                Text(
                  '余 ¥${bill.balanceAfter!.toStringAsFixed(2)}',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

Color _categoryColor(CampusCardBillCategory category) => switch (category) {
  CampusCardBillCategory.dining => const Color(0xFFEA7A34),
  CampusCardBillCategory.market => const Color(0xFF3482FF),
  CampusCardBillCategory.utility => const Color(0xFF2AA39B),
  CampusCardBillCategory.bus => const Color(0xFF7B61FF),
  CampusCardBillCategory.recharge => const Color(0xFF1E9E63),
  CampusCardBillCategory.other => const Color(0xFF8C96A6),
};

IconData _categoryIcon(CampusCardBillCategory category) => switch (category) {
  CampusCardBillCategory.dining => Icons.restaurant_rounded,
  CampusCardBillCategory.market => Icons.shopping_bag_outlined,
  CampusCardBillCategory.utility => Icons.water_drop_outlined,
  CampusCardBillCategory.bus => Icons.directions_bus_outlined,
  CampusCardBillCategory.recharge => Icons.account_balance_wallet_outlined,
  CampusCardBillCategory.other => Icons.receipt_outlined,
};
