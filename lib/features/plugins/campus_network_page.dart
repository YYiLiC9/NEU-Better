import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/secondary_page_title.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/models/ipgw_dashboard_models.dart';
import '../../core/network/campus_network_doctor.dart';
import '../../core/network/ipgw_dashboard_client.dart';
import '../../core/network/srun_portal_client.dart';
import '../../core/platform/android_campus_wifi.dart';
import '../../core/platform/external_url.dart';
import '../../core/settings/app_settings.dart';
import '../auth/auth_controller.dart';
import 'campus_network_controller.dart';
import 'campus_network_dashboard_cache.dart';
import 'campus_network_format.dart';
import 'campus_network_heatmap.dart';
import 'campus_network_logs_page.dart';
import 'campus_network_polling.dart';
import 'campus_network_provider.dart';

/// 网络连接页（P0–P3 完整版，Windows 桌面端与 Android 移动端差异化设计）。
///
/// - 共享核心：网关登录/登出、十进制流量与已用时长、异账号冲突保护、一键网关诊断（含 Fake-IP 检测）、
///   `:8800` 在线设备管理与远程踢下线、当月每日流量热力图、网关明细二级页；
/// - 桌面端专属：宽屏多列排版、开机自动连接、运行期间断线自动重连（指数退避 + 业务错误熔断）、多网卡出口选择；
/// - 移动端专属：单列卡片堆叠排版、隐藏桌面专属开关，保留零配置 Wi-Fi 绑定。
class CampusNetworkPage extends ConsumerStatefulWidget {
  const CampusNetworkPage({
    super.key,
    this.onBack,
    this.visible = true,
    this.dashboardClientFactory,
    this.dashboardCache,
  });

  final VoidCallback? onBack;
  final bool visible;
  final IpgwDashboardClient Function(AuthSession? session)?
  dashboardClientFactory;
  final CampusNetworkDashboardCache? dashboardCache;

  @override
  ConsumerState<CampusNetworkPage> createState() => _CampusNetworkPageState();
}

class _CampusNetworkPageState extends ConsumerState<CampusNetworkPage> {
  IpgwHomeSnapshot? _home;
  List<IpgwDailyTraffic> _dailyTraffic = const <IpgwDailyTraffic>[];
  bool _dashLoading = false;
  bool _dashInitialized = false;
  String? _dashError;
  final Set<String> _kickingIds = <String>{};
  bool _kickingOthers = false;

  CampusNetworkDashboardCache get _cache =>
      widget.dashboardCache ?? CampusNetworkDashboardCache.instance;

  bool get _hasSelfService {
    if (widget.dashboardClientFactory != null) return true;
    final auth = ref.read(authControllerProvider);
    return auth is AuthAuthenticated;
  }

  AuthSession? get _currentSession {
    if (widget.dashboardClientFactory != null) return null;
    final auth = ref.read(authControllerProvider);
    return auth is AuthAuthenticated ? auth.session : null;
  }

  String get _accountKey =>
      _currentSession?.studentId ??
      ref.read(campusNetworkControllerProvider).account ??
      '';

  IpgwDashboardClient _createDashboardClient() {
    final session = _currentSession;
    final factory = widget.dashboardClientFactory;
    if (factory != null) return factory(session);
    final network = ref.read(campusNetworkControllerProvider);
    final readCredentials = ref.read(credentialStoreProvider).read;
    return IpgwDashboardClient(
      session!,
      readCredentials: readCredentials,
      sourceIp: network.bindIp.isEmpty ? null : network.bindIp,
      dashboardTransport: network.desktop
          ? null
          : const AndroidCampusWifi().dashboardRequest,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bootstrapDashboardIfNeeded();
    });
  }

  @override
  void didUpdateWidget(covariant CampusNetworkPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _bootstrapDashboardIfNeeded();
    }
  }

  void _bootstrapDashboardIfNeeded() {
    if (_dashInitialized || !_hasSelfService) return;
    _dashInitialized = true;
    unawaited(_bootstrapDashboard());
  }

  Future<void> _bootstrapDashboard() async {
    final key = _accountKey;
    if (key.isNotEmpty) {
      final cached = await _cache.loadFor(key);
      if (!mounted) return;
      if (cached != null) {
        setState(() {
          _home = cached.home;
          _dailyTraffic = cached.dailyTraffic;
        });
      }
    }
    await _refreshDashboard();
  }

  Future<void> _refreshDashboard() async {
    if (_dashLoading || !_hasSelfService) return;
    setState(() {
      _dashLoading = true;
      if (_home == null) _dashError = null;
    });
    final client = _createDashboardClient();
    try {
      IpgwHomeSnapshot? nextHome = _home;
      List<IpgwDailyTraffic> nextDaily = _dailyTraffic;
      String? err;

      try {
        nextHome = await client.fetchHome(forceRefresh: true);
      } on IpgwDashboardException catch (error) {
        err = error.message;
      } catch (_) {
        err = '无法访问校园网自助服务（:8800），请确认处于校园网内。';
      }

      if (nextHome != null || err == null) {
        try {
          nextDaily = await client.fetchDailyTraffic();
        } catch (_) {
          // 每日流量统计失败不影响在线设备管理展示。
        }
      }

      if (!mounted) return;
      setState(() {
        _home = nextHome;
        _dailyTraffic = nextDaily;
        _dashError = err;
        _dashLoading = false;
      });
      final key = _accountKey;
      if (key.isNotEmpty && (nextHome != null || nextDaily.isNotEmpty)) {
        unawaited(
          _cache.save(
            key,
            IpgwDashboardCacheData(
              home: nextHome,
              dailyTraffic: nextDaily,
              updatedAt: DateTime.now(),
            ),
          ),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> _confirmAndLogout(CampusNetworkController network) async {
    if (network.isDifferentAccountOnline) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            '确认登出其他账号？',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          content: Text(
            '当前线路在线账号为 ${network.onlineUsername ?? '未知账号'}，'
            '与当前应用登录账号 ${network.account ?? '—'} 不一致。继续登出将断开该账号的网络连接。',
            style: TextStyle(
              fontSize: 13.5,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.nowRed),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认登出'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await network.logoutGateway();
  }

  Future<void> _kickSingleDevice(
    IpgwOnlineDevice device, {
    required bool isLocal,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isLocal ? '确认下线本机？' : '确认下线该设备？',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        content: Text(
          isLocal
              ? 'IP ${device.ip} 疑似为本机，下线后会立即断开当前网络连接。'
              : '将请求校园网自助服务下线设备 ${device.ip}（ID：${device.id}）。',
          style: TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.nowRed),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认下线'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _kickingIds.add(device.id));
    final client = _createDashboardClient();
    try {
      await client.kickDevice(device.id);
      if (!mounted) return;
      _showToast('已发出下线请求（${device.ip}）');
      await _refreshDashboard();
    } on IpgwDashboardException catch (error) {
      if (mounted) _showToast(error.message);
    } catch (_) {
      if (mounted) _showToast('设备下线失败，请稍后重试');
    } finally {
      client.close();
      if (mounted) setState(() => _kickingIds.remove(device.id));
    }
  }

  Future<void> _kickOtherDevices(String? localIp) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '下线其他全部设备？',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        content: Text(
          localIp == null || localIp.isEmpty
              ? '未识别到本机 IP，此操作可能会断开当前设备，确定继续吗？'
              : '将下线除本机（$localIp）以外的所有在线设备。',
          style: TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.nowRed),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认下线'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _kickingOthers = true);
    final client = _createDashboardClient();
    try {
      final count = await client.kickOtherDevices(keepIp: localIp);
      if (!mounted) return;
      _showToast('已请求下线 $count 台其他设备');
      await _refreshDashboard();
    } on IpgwDashboardException catch (error) {
      if (mounted) _showToast(error.message);
    } catch (_) {
      if (mounted) _showToast('批量下线失败，请稍后重试');
    } finally {
      client.close();
      if (mounted) setState(() => _kickingOthers = false);
    }
  }

  void _openLogsPage() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            CampusNetworkLogsPage(clientFactory: _createDashboardClient),
      ),
    );
  }

  void _showDoctorDialog(CampusNetworkController network) {
    showDialog<void>(
      context: context,
      builder: (_) => _NetworkDoctorDialog(runProbe: network.runDiagnostics),
    );
  }

  String _resolveBillingStage(String? localIp) {
    final devices = _home?.devices ?? const <IpgwOnlineDevice>[];
    if (localIp != null && localIp.isNotEmpty) {
      for (final device in devices) {
        if (device.ip == localIp && device.location.trim().isNotEmpty) {
          return device.location.trim();
        }
      }
    }
    for (final device in devices) {
      if (device.location.trim().isNotEmpty) {
        return device.location.trim();
      }
    }
    return '—';
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final network = ref.watch(campusNetworkControllerProvider);
    final settings = ref.watch(appSettingsProvider);
    final showSelfService =
        widget.dashboardClientFactory != null ||
        ref.watch(authControllerProvider) is AuthAuthenticated;

    if (showSelfService && !_dashInitialized) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _bootstrapDashboardIfNeeded();
      });
    }

    final compact = MediaQuery.sizeOf(context).width < 760;
    final canRefresh =
        network.supported && !network.busy && !network.refreshing;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    const duration = Duration(milliseconds: 280);

    final online = network.gatewayOnline == true;
    final usage = online
        ? Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _GatewayUsage(
              balance: formatCampusBalance(network.balance),
              traffic: formatCampusTraffic(network.sumBytes),
              billingStage: _resolveBillingStage(network.gatewayAddress),
            ),
          )
        : null;
    final usageArea = reduceMotion
        ? usage
        : AnimatedSize(
            alignment: Alignment.topCenter,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: usage == null
                ? const SizedBox.shrink()
                : TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    child: usage,
                    builder: (context, opacity, child) =>
                        Opacity(opacity: opacity, child: child),
                  ),
          );

    final actions = <Widget>[
      IconButton(
        tooltip: '网络诊断',
        onPressed: network.supported ? () => _showDoctorDialog(network) : null,
        icon: const Icon(Icons.troubleshoot_rounded),
      ),
      IconButton(
        tooltip: '刷新网络状态',
        onPressed: canRefresh
            ? () {
                unawaited(network.refresh());
                if (showSelfService) unawaited(_refreshDashboard());
              }
            : null,
        icon: const Icon(Icons.refresh_rounded),
      ),
    ];

    const pad = 20.0;
    final content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            pad,
            14,
            pad,
            28 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _StatusCard(
              network: network,
              canRefresh: canRefresh,
              onLogout: () => unawaited(_confirmAndLogout(network)),
              onRunDoctor: () => _showDoctorDialog(network),
            ),
            ?usageArea,
            if (showSelfService) ...[
              const SizedBox(height: 16),
              _OnlineDevicesCard(
                home: _home,
                compact: compact,
                loading: _dashLoading,
                error: _dashError,
                localIp: network.gatewayAddress,
                kickingIds: _kickingIds,
                kickingOthers: _kickingOthers,
                onRefresh: _refreshDashboard,
                onKickDevice: _kickSingleDevice,
                onKickOthers: () => _kickOtherDevices(network.gatewayAddress),
              ),
              const SizedBox(height: 16),
              CampusTrafficHeatmapCard(
                records: _dailyTraffic,
                compact: compact,
                loading: _dashLoading,
                onOpenLogs: _openLogsPage,
              ),
            ],
            if (network.desktop && network.supported) ...[
              const SizedBox(height: 16),
              _DesktopNetworkSettingsCard(network: network, settings: settings),
            ],
          ],
        ),
      ),
    );

    return CampusNetworkPolling(
      active: widget.visible,
      child: widget.onBack != null
          ? Column(
              children: [
                SecondaryPageHeader(
                  title: '网络连接',
                  onBack: widget.onBack,
                  actions: actions,
                ),
                Expanded(child: content),
              ],
            )
          : Scaffold(
              backgroundColor: AppColors.canvas,
              body: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    if (showWindowsTitleBar) const WindowsTitleBar(),
                    if (showWindowsTitleBar)
                      SecondaryPageHeader(
                        title: '网络连接',
                        onBack: null,
                        actions: actions,
                      )
                    else
                      AppBar(
                        backgroundColor: AppColors.surface,
                        surfaceTintColor: Colors.transparent,
                        elevation: 0,
                        foregroundColor: AppColors.ink,
                        title: const SecondaryPageTitle('网络连接'),
                        actions: actions,
                      ),
                    Expanded(child: content),
                  ],
                ),
              ),
            ),
    );
  }
}

/// 统一的无描边圆角卡片容器（MIUIX 风格）。
class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({required this.child, this.padding = 24});

  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(18),
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    );
  }
}

/// 状态卡：状态点 + 状态文字 + 账号/网关 IP + 异账号/熔断提示 + 单一主按钮。
class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.network,
    required this.canRefresh,
    required this.onLogout,
    required this.onRunDoctor,
  });

  final CampusNetworkController network;
  final bool canRefresh;
  final VoidCallback onLogout;
  final VoidCallback onRunDoctor;

  @override
  Widget build(BuildContext context) {
    final online = network.gatewayOnline == true;
    final busy = network.busy;
    final hasGatewayStatus = !busy && network.gatewayOnline != null;
    final error = network.error;
    final diffAccount = network.isDifferentAccountOnline;
    final pausedReason = network.desktop
        ? network.autoReconnectPausedReason
        : null;

    final Widget statusText;
    if (busy) {
      statusText = Text(network.statusLabel);
    } else if (hasGatewayStatus) {
      statusText = Text(online ? '已连接' : '未连接');
    } else {
      statusText = Text(network.statusLabel);
    }

    final dotColor = diffAccount
        ? const Color(0xFFD97706)
        : (online
              ? AppColors.campusBlue
              : (error != null ? AppColors.nowRed : AppColors.muted));

    final status = Row(
      children: [
        if (busy)
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
              child: statusText,
            ),
          ),
        ),
      ],
    );

    final primaryLabel = online ? '登出网关' : '登录网关';
    final action = network.supported
        ? FilledButton.icon(
            onPressed: online
                ? (network.canLogout ? onLogout : null)
                : (network.canLogin ? network.loginGateway : null),
            style: online
                ? FilledButton.styleFrom(backgroundColor: AppColors.nowRed)
                : null,
            icon: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(online ? Icons.logout_rounded : Icons.login_rounded),
            label: Text(primaryLabel),
          )
        : const SizedBox.shrink();

    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(16) * 26) {
                return Row(
                  children: [
                    Expanded(child: status),
                    const SizedBox(width: 16),
                    action,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [status, const SizedBox(height: 16), action],
              );
            },
          ),
          Divider(height: 24, color: AppColors.line),
          Wrap(
            spacing: 24,
            runSpacing: 8,
            children: [
              _MetaItem(label: '账号', value: network.account ?? '—'),
              _MetaItem(label: '网关IP', value: network.gatewayAddress ?? '—'),
              _MetaItem(label: '网络', value: network.connectionLabel),
            ],
          ),
          if (diffAccount) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFD97706).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: Color(0xFFD97706),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '当前线路已登录其他账号 ${network.onlineUsername ?? ''}，登出将断开该账号连接。',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.ink,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (pausedReason != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.pause_circle_outline_rounded,
                    size: 18,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      pausedReason,
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                  ),
                  TextButton(
                    onPressed: network.resumeAutoReconnect,
                    child: const Text('恢复自动重连'),
                  ),
                ],
              ),
            ),
          ],
          if (!online) ...[
            const SizedBox(height: 10),
            Text(
              campusGatewayUsageHint,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(fontSize: 13, color: AppColors.nowRed),
              ),
            ),
          ],
          if (network.needsWifiPermission ||
              network.canOpenPortal ||
              error != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              children: [
                if (network.needsWifiPermission)
                  TextButton(
                    onPressed: canRefresh
                        ? network.requestWifiPermission
                        : null,
                    child: const Text('授权识别 Wi-Fi'),
                  ),
                if (network.canOpenPortal)
                  TextButton(
                    onPressed: () =>
                        ExternalUrl.open(SrunPortalClient.ssoPageUrl),
                    child: const Text('在浏览器完成统一身份认证'),
                  ),
                if (error != null)
                  TextButton(
                    onPressed: onRunDoctor,
                    child: const Text('运行网络诊断'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: AppColors.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// 数据三列：网费余额 / 网关已用 / 计费阶段。宽屏三列（计费阶段加宽），中屏 2+1，窄屏竖向堆叠。
class _GatewayUsage extends StatelessWidget {
  const _GatewayUsage({
    required this.balance,
    required this.traffic,
    required this.billingStage,
  });

  final String balance;
  final String traffic;
  final String billingStage;

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final unit = MediaQuery.textScalerOf(context).scale(16) * 6;
              final threeCol = constraints.maxWidth >= unit * 3;
              final twoCol = constraints.maxWidth >= unit * 2;
              if (threeCol) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: _Metric(label: '网费余额', value: balance),
                    ),
                    Container(
                      width: 1,
                      height: 36,
                      color: AppColors.line,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    Expanded(
                      flex: 2,
                      child: _Metric(label: '网关已用', value: traffic),
                    ),
                    Container(
                      width: 1,
                      height: 36,
                      color: AppColors.line,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    Expanded(
                      flex: 3,
                      child: _Metric(
                        label: '计费阶段',
                        value: billingStage,
                        compactValue: true,
                      ),
                    ),
                  ],
                );
              }
              const gap = 16.0;
              if (twoCol) {
                final itemWidth = (constraints.maxWidth - gap) / 2;
                return Wrap(
                  spacing: gap,
                  runSpacing: 16,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: _Metric(label: '网费余额', value: balance),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: _Metric(label: '网关已用', value: traffic),
                    ),
                    SizedBox(
                      width: constraints.maxWidth,
                      child: _Metric(
                        label: '计费阶段',
                        value: billingStage,
                        compactValue: true,
                      ),
                    ),
                  ],
                );
              }
              return Wrap(
                spacing: gap,
                runSpacing: 16,
                children: [
                  SizedBox(
                    width: constraints.maxWidth,
                    child: _Metric(label: '网费余额', value: balance),
                  ),
                  SizedBox(
                    width: constraints.maxWidth,
                    child: _Metric(label: '网关已用', value: traffic),
                  ),
                  SizedBox(
                    width: constraints.maxWidth,
                    child: _Metric(
                      label: '计费阶段',
                      value: billingStage,
                      compactValue: true,
                    ),
                  ),
                ],
              );
            },
          ),
          Divider(height: 24, color: AppColors.line),
          Text(
            '流量为学校网关统计（仅校外 IPv4，十进制 1 GB = 1000 MB），以学校账单为准。',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.compactValue = false,
  });

  final String label;
  final String value;
  final bool compactValue;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: compactValue ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compactValue ? 15.5 : 20,
            height: compactValue ? 1.35 : null,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// `:8800` 在线设备管理与套餐卡：PC 表格行排布 / 手机堆叠卡片排布。
class _OnlineDevicesCard extends StatelessWidget {
  const _OnlineDevicesCard({
    required this.home,
    required this.compact,
    required this.loading,
    required this.error,
    required this.localIp,
    required this.kickingIds,
    required this.kickingOthers,
    required this.onRefresh,
    required this.onKickDevice,
    required this.onKickOthers,
  });

  final IpgwHomeSnapshot? home;
  final bool compact;
  final bool loading;
  final String? error;
  final String? localIp;
  final Set<String> kickingIds;
  final bool kickingOthers;
  final Future<void> Function() onRefresh;
  final void Function(IpgwOnlineDevice device, {required bool isLocal})
  onKickDevice;
  final VoidCallback onKickOthers;

  String _formatStarted(DateTime time) {
    if (time.millisecondsSinceEpoch <= 0) return '—';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final devices = home?.devices ?? const <IpgwOnlineDevice>[];
    final pkg = home?.package;
    final hasOtherDevices = devices.any(
      (d) => localIp == null || localIp!.isEmpty || d.ip != localIp,
    );

    return M3SurfaceCard(
      radius: 18,
      color: AppColors.surface,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              M3IconBadge(
                icon: Icons.devices_rounded,
                color: AppColors.campusBlue,
                size: 32,
                iconSize: 17,
                radius: 10,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '在线设备',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    if (home != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1.5,
                        ),
                        decoration: ShapeDecoration(
                          color: AppColors.blueWash,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          '${devices.length} 台',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.campusBlueDeep,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (hasOtherDevices && devices.length > 1)
                TextButton(
                  onPressed: (loading || kickingOthers) ? null : onKickOthers,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.nowRed,
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('下线其他设备'),
                ),
              IconButton(
                tooltip: '刷新在线设备',
                onPressed: loading ? null : onRefresh,
                icon: loading
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.campusBlue,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded, size: 20),
                color: AppColors.muted,
              ),
            ],
          ),
          if (pkg != null) ...[
            if (pkg.overdue) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '账户已欠费（余额 ¥${pkg.balanceYuan.toStringAsFixed(2)}），请及时充值。',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _PkgChip(label: '月费 ¥${pkg.packageCostYuan.toStringAsFixed(2)}'),
                _PkgChip(
                  label: '套餐流量 ${formatCampusTraffic(pkg.usedTrafficBytes)}',
                ),
                _PkgChip(
                  label: '套餐时长 ${formatCampusDuration(pkg.usedDurationSeconds)}',
                ),
              ],
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 10),
            Text(
              error!,
              style: TextStyle(fontSize: 12.5, color: AppColors.muted),
            ),
          ],
          const SizedBox(height: 12),
          if (loading && home == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.campusBlue,
                  ),
                ),
              ),
            )
          else if (home == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '自助服务仅限校园网内访问，连接校园网后点击右上角刷新。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
              ),
            )
          else if (devices.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '当前暂无在线设备',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              ),
            )
          else if (compact)
            Column(
              children: [
                for (var i = 0; i < devices.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _buildMobileDeviceCard(devices[i]),
                ],
              ],
            )
          else
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          'IP 地址',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.faint,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(
                          '上线时间',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.faint,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          '会话 ID',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.faint,
                          ),
                        ),
                      ),
                      const SizedBox(width: 72),
                    ],
                  ),
                ),
                Divider(height: 1, color: AppColors.lineSoft),
                for (var i = 0; i < devices.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.lineSoft),
                  _buildDesktopDeviceRow(devices[i]),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildMobileDeviceCard(IpgwOnlineDevice device) {
    final isLocal = localIp != null && localIp!.isNotEmpty && device.ip == localIp;
    final busy = kickingIds.contains(device.id) || kickingOthers;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      device.ip,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (isLocal) _localBadge(),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => onKickDevice(device, isLocal: isLocal),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.nowRed,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: busy
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Text('下线', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                '上线：${_formatStarted(device.startedAt)}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                'ID：${device.id}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.faint,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopDeviceRow(IpgwOnlineDevice device) {
    final isLocal = localIp != null && localIp!.isNotEmpty && device.ip == localIp;
    final busy = kickingIds.contains(device.id) || kickingOthers;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  device.ip,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isLocal) _localBadge(),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              _formatStarted(device.startedAt),
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              device.id,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.faint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: busy
                    ? null
                    : () => onKickDevice(device, isLocal: isLocal),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.nowRed,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: busy
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Text('下线', style: TextStyle(fontSize: 12.5)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _localBadge() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
    decoration: ShapeDecoration(
      color: AppColors.blueWash,
      shape: const StadiumBorder(),
    ),
    child: Text(
      '本机',
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: AppColors.campusBlueDeep,
      ),
    ),
  );
}

class _PkgChip extends StatelessWidget {
  const _PkgChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: AppColors.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Windows 桌面端专属设置卡：开机自连 + 断线自动重连（防风控熔断）+ 多网卡出口选择。
class _DesktopNetworkSettingsCard extends StatelessWidget {
  const _DesktopNetworkSettingsCard({
    required this.network,
    required this.settings,
  });

  final CampusNetworkController network;
  final AppSettingsController settings;

  @override
  Widget build(BuildContext context) {
    final exits = network.localExits;
    final currentBind = settings.campusBindIp;
    final bindStillListed =
        currentBind.isEmpty || exits.any((e) => e.ip == currentBind);

    return _SurfaceCard(
      padding: 8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('开机自动连接校园网'),
            subtitle: Text(
              settings.autoStart
                  ? '应用随 Windows 启动时，自动检测线路并登录网关。'
                  : '请先在应用设置中开启「开机自启」。',
            ),
            value: settings.campusAutoConnect,
            onChanged: settings.autoStart
                ? settings.setCampusAutoConnect
                : null,
          ),
          Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.lineSoft),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('运行期间断线自动重连'),
            subtitle: const Text('掉线后按 10s → 30s → 60s 退避重试；遇欠费、密码错或手动登出自动暂停。'),
            value: settings.campusAutoReconnect,
            onChanged: settings.setCampusAutoReconnect,
          ),
          Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.lineSoft),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('最小化到托盘保持保活'),
            subtitle: Text(
              !settings.showTrayIcon
                  ? '请先在应用设置中开启「显示系统托盘图标」。'
                  : !settings.campusAutoReconnect
                  ? '请先开启上方的「运行期间断线自动重连」。'
                  : '切离页面或隐藏到系统托盘后继续监测并自动重连（每 30 秒）。',
            ),
            value: settings.campusBackgroundKeepalive,
            onChanged: (settings.campusAutoReconnect && settings.showTrayIcon)
                ? settings.setCampusBackgroundKeepalive
                : null,
          ),
          Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.lineSoft),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '出口网卡',
                        style: TextStyle(fontSize: 15, color: AppColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '指定探测与登录网关时使用的本机 IPv4 出口。',
                        style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: currentBind,
                    borderRadius: BorderRadius.circular(12),
                    dropdownColor: AppColors.surface,
                    items: [
                      const DropdownMenuItem<String>(
                        value: '',
                        child: Text('自动优选'),
                      ),
                      for (final exit in exits)
                        DropdownMenuItem<String>(
                          value: exit.ip,
                          child: Text(exit.displayLabel),
                        ),
                      if (!bindStillListed)
                        DropdownMenuItem<String>(
                          value: currentBind,
                          child: Text('离线绑定 ($currentBind)'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) settings.setCampusBindIp(value);
                    },
                  ),
                ),
                IconButton(
                  tooltip: '刷新网卡列表',
                  onPressed: network.refreshLocalExits,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  color: AppColors.muted,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 一键分阶段网络诊断弹窗（本机线路 / DNS 与 Fake-IP / TCP / TLS / 网关解析）。
class _NetworkDoctorDialog extends StatefulWidget {
  const _NetworkDoctorDialog({required this.runProbe});

  final Future<CampusDoctorReport> Function() runProbe;

  @override
  State<_NetworkDoctorDialog> createState() => _NetworkDoctorDialogState();
}

class _NetworkDoctorDialogState extends State<_NetworkDoctorDialog> {
  CampusDoctorReport? _report;
  bool _running = true;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    setState(() => _running = true);
    final report = await widget.runProbe();
    if (!mounted) return;
    setState(() {
      _report = report;
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Icon(Icons.troubleshoot_rounded, color: AppColors.campusBlue, size: 22),
          const SizedBox(width: 8),
          Text(
            '校园网诊断',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: _running
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.campusBlue,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '正在检测线路、DNS/Fake-IP、TCP、TLS 与网关响应…',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: AppColors.muted),
                    ),
                  ],
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (report?.suspectedFakeIp == true) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '检测到疑似 Fake-IP（198.18.0.0/15）！若正在使用 Clash/Mihomo/sing-box TUN，请将 ipgw.neu.edu.cn 与 *.neu.edu.cn 加入直连/Fake-IP 过滤规则。',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.danger,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    for (final item in report?.checks ?? const <DoctorCheckItem>[])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _statusIcon(item.status),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.summary,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.muted,
                                      height: 1.4,
                                    ),
                                  ),
                                  if (item.advice != null) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      item.advice!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: item.status ==
                                                DoctorCheckStatus.fail
                                            ? AppColors.danger
                                            : AppColors.campusBlue,
                                        height: 1.4,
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
      actions: [
        TextButton(
          onPressed: _running ? null : _run,
          child: const Text('重新诊断'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _statusIcon(DoctorCheckStatus status) => switch (status) {
    DoctorCheckStatus.pass => const M3IconBadge(
      icon: Icons.check_rounded,
      color: Color(0xFF16A34A),
      size: 26,
      iconSize: 15,
      radius: 8,
    ),
    DoctorCheckStatus.warn => const M3IconBadge(
      icon: Icons.priority_high_rounded,
      color: Color(0xFFD97706),
      size: 26,
      iconSize: 15,
      radius: 8,
    ),
    DoctorCheckStatus.fail => M3IconBadge(
      icon: Icons.close_rounded,
      color: AppColors.danger,
      size: 26,
      iconSize: 15,
      radius: 8,
    ),
  };
}
