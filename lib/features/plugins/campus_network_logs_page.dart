import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/models/ipgw_dashboard_models.dart';
import '../../core/network/ipgw_dashboard_client.dart';
import '../../core/platform/external_url.dart';
import 'campus_network_format.dart';

/// `:8800` 网关明细二级页：上网明细 / 结算账单 / 缴费记录三段切换与分页加载。
class CampusNetworkLogsPage extends StatefulWidget {
  const CampusNetworkLogsPage({
    super.key,
    required this.clientFactory,
    this.initialTab = 0,
  });

  final IpgwDashboardClient Function() clientFactory;
  final int initialTab;

  @override
  State<CampusNetworkLogsPage> createState() => _CampusNetworkLogsPageState();
}

class _CampusNetworkLogsPageState extends State<CampusNetworkLogsPage> {
  static const int _pageSize = 10;

  late int _tab = widget.initialTab.clamp(0, 2);
  late final IpgwDashboardClient _client = widget.clientFactory();
  final ScrollController _scroll = ScrollController();

  final List<IpgwUsageRecord> _usage = <IpgwUsageRecord>[];
  final List<IpgwBillRecord> _bills = <IpgwBillRecord>[];
  final List<IpgwRechargeRecord> _recharges = <IpgwRechargeRecord>[];

  final List<int> _page = <int>[0, 0, 0];
  final List<bool> _hasMore = <bool>[true, true, true];
  final List<bool> _loading = <bool>[false, false, false];
  final List<bool> _loadedOnce = <bool>[false, false, false];
  final List<String?> _errors = <String?>[null, null, null];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_loadTab(_tab, reset: true));
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _client.close();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 160 &&
        !_loading[_tab] &&
        _hasMore[_tab]) {
      unawaited(_loadTab(_tab, reset: false));
    }
  }

  Future<void> _loadTab(int tab, {required bool reset}) async {
    if (_loading[tab]) return;
    if (!reset && !_hasMore[tab]) return;
    final nextPage = reset ? 1 : _page[tab] + 1;
    setState(() {
      _loading[tab] = true;
      if (reset) _errors[tab] = null;
    });
    try {
      switch (tab) {
        case 0:
          final rows = await _client.fetchUsageLog(page: nextPage);
          if (!mounted) return;
          setState(() {
            if (reset) _usage.clear();
            _usage.addAll(rows);
            _page[tab] = nextPage;
            _hasMore[tab] = rows.length >= _pageSize;
            _loadedOnce[tab] = true;
            _errors[tab] = null;
          });
        case 1:
          final rows = await _client.fetchBillLog(page: nextPage);
          if (!mounted) return;
          setState(() {
            if (reset) _bills.clear();
            _bills.addAll(rows);
            _page[tab] = nextPage;
            _hasMore[tab] = rows.length >= _pageSize;
            _loadedOnce[tab] = true;
            _errors[tab] = null;
          });
        case 2:
          final rows = await _client.fetchRechargeLog(page: nextPage);
          if (!mounted) return;
          setState(() {
            if (reset) _recharges.clear();
            _recharges.addAll(rows);
            _page[tab] = nextPage;
            _hasMore[tab] = rows.length >= _pageSize;
            _loadedOnce[tab] = true;
            _errors[tab] = null;
          });
      }
    } on IpgwDashboardException catch (error) {
      if (!mounted) return;
      setState(() {
        _errors[tab] = error.message;
        _loadedOnce[tab] = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errors[tab] = '加载网关明细失败，请稍后重试。';
        _loadedOnce[tab] = true;
      });
    } finally {
      if (mounted) {
        setState(() => _loading[tab] = false);
      }
    }
  }

  void _switchTab(int tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    if (!_loadedOnce[tab] && !_loading[tab]) {
      unawaited(_loadTab(tab, reset: true));
    }
  }

  String _formatDateTime(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 760;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showWindowsTitleBar) const WindowsTitleBar(),
            SecondaryPageHeader(
              title: '网关明细',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                TextButton.icon(
                  onPressed: () =>
                      ExternalUrl.open('https://ipgw.neu.edu.cn:8800/'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('浏览器打开'),
                ),
              ],
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: M3SegmentedPill<int>(
                  compact: true,
                  value: _tab,
                  onChanged: _switchTab,
                  options: const [
                    (0, '上网明细'),
                    (1, '结算账单'),
                    (2, '缴费记录'),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.campusBlue,
                onRefresh: () => _loadTab(_tab, reset: true),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: _buildTabBody(compact),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBody(bool compact) {
    final isLoading = _loading[_tab];
    final error = _errors[_tab];
    final count = switch (_tab) {
      0 => _usage.length,
      1 => _bills.length,
      _ => _recharges.length,
    };

    if (isLoading && count == 0) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: AppColors.campusBlue,
        ),
      );
    }

    if (error != null && count == 0) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: M3SurfaceCard(
                radius: 20,
                color: AppColors.surface,
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    M3IconBadge(
                      icon: Icons.cloud_off_rounded,
                      color: AppColors.danger,
                      size: 46,
                      iconSize: 22,
                      radius: 14,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      error,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13.5, color: AppColors.muted),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonal(
                      onPressed: () => unawaited(_loadTab(_tab, reset: true)),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (count == 0) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: M3SurfaceCard(
                radius: 20,
                color: AppColors.surface,
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    M3IconBadge(
                      icon: Icons.receipt_long_outlined,
                      color: AppColors.campusBlue,
                      size: 46,
                      iconSize: 22,
                      radius: 14,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '暂无记录',
                      style: TextStyle(fontSize: 14, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final pad = compact ? 16.0 : 24.0;
    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        pad,
        4,
        pad,
        28 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: count + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == count) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.campusBlue,
                      ),
                    )
                  : Text(
                      _hasMore[_tab] ? '上拉加载更多' : '已加载全部',
                      style: TextStyle(fontSize: 12, color: AppColors.faint),
                    ),
            ),
          );
        }
        return switch (_tab) {
          0 => _buildUsageTile(_usage[index], compact),
          1 => _buildBillTile(_bills[index], compact),
          _ => _buildRechargeTile(_recharges[index], compact),
        };
      },
    );
  }

  Widget _buildUsageTile(IpgwUsageRecord record, bool compact) {
    final period =
        '${_formatDateTime(record.startedAt)} → ${_formatDateTime(record.endedAt)}';
    return M3SurfaceCard(
      radius: 16,
      color: AppColors.surface,
      padding: const EdgeInsets.all(14),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        record.ip,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      formatCampusTraffic(record.trafficBytes),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.campusBlue,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  period,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '时长 ${formatCampusDuration(record.durationSeconds)}',
                  style: TextStyle(fontSize: 12, color: AppColors.faint),
                ),
              ],
            )
          : Row(
              children: [
                SizedBox(
                  width: 140,
                  child: Text(
                    record.ip,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    period,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: Text(
                    formatCampusDuration(record.durationSeconds),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: Text(
                    formatCampusTraffic(record.trafficBytes),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.campusBlue,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildBillTile(IpgwBillRecord record, bool compact) {
    final cost = '¥${record.costYuan.toStringAsFixed(2)}';
    return M3SurfaceCard(
      radius: 16,
      color: AppColors.surface,
      padding: const EdgeInsets.all(14),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        record.date,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      cost,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.campusBlue,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '流量 ${formatCampusTraffic(record.trafficBytes)} · 时长 ${formatCampusDuration(record.durationSeconds)}',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                const SizedBox(height: 2),
                Text(
                  '单号 ${record.id}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            )
          : Row(
              children: [
                SizedBox(
                  width: 120,
                  child: Text(
                    record.date,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '单号 ${record.id}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: Text(
                    formatCampusTraffic(record.trafficBytes),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: Text(
                    formatCampusDuration(record.durationSeconds),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Text(
                    cost,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.campusBlue,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildRechargeTile(IpgwRechargeRecord record, bool compact) {
    final amount = '+¥${record.amountYuan.toStringAsFixed(2)}';
    final time = _formatDateTime(record.paidAt);
    return M3SurfaceCard(
      radius: 16,
      color: AppColors.surface,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          M3IconBadge(
            icon: Icons.payments_outlined,
            color: AppColors.campusBlue,
            size: 36,
            iconSize: 18,
            radius: 10,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  time,
                  style: TextStyle(
                    fontSize: compact ? 13.5 : 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '单号 ${record.id}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          Text(
            amount,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF16A34A),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
