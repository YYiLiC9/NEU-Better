import 'dart:async';
import 'dart:io';

import '../platform/campus_wifi.dart';
import 'srun_portal_client.dart';

enum DoctorCheckStatus { pass, warn, fail }

class DoctorCheckItem {
  const DoctorCheckItem({
    required this.id,
    required this.title,
    required this.status,
    required this.summary,
    this.advice,
  });

  final String id;
  final String title;
  final DoctorCheckStatus status;
  final String summary;
  final String? advice;
}

class CampusDoctorReport {
  const CampusDoctorReport({
    required this.checkedAt,
    required this.checks,
    required this.suspectedFakeIp,
  });

  final DateTime checkedAt;
  final List<DoctorCheckItem> checks;
  final bool suspectedFakeIp;

  bool get hasFailure =>
      checks.any((item) => item.status == DoctorCheckStatus.fail);
}

/// 分阶段校园网关诊断器：本机线路 -> DNS/Fake-IP 识别 -> TCP -> TLS -> 网关状态解析。
///
/// 参考 `UnbalancedCat/ipgw-meta` 的 `doctor --probe` 阶段化思路，
/// 重点识别 Clash/Mihomo/sing-box TUN 模式常见的 `198.18.0.0/15` Fake-IP 劫持。
class CampusNetworkDoctor {
  CampusNetworkDoctor({
    this.lookupIpv4,
    this.probeTcp,
    this.probeTls,
    this.probeGatewayStatus,
    this.listLocalIpv4,
    this.now,
    this.wifiBound = false,
  });

  final Future<List<InternetAddress>> Function(String host)? lookupIpv4;
  final Future<int> Function(InternetAddress address, int port, String? bindIp)?
  probeTcp;
  final Future<int> Function(
    String host,
    InternetAddress address,
    int port,
    String? bindIp,
  )?
  probeTls;
  final Future<SrunStatus> Function(String? bindIp)? probeGatewayStatus;
  final Future<List<String>> Function()? listLocalIpv4;
  final DateTime Function()? now;
  final bool wifiBound;

  Future<CampusDoctorReport> run({
    required bool desktop,
    String? connectionLabel,
    String? bindIp,
    bool? campusConnected,
    bool needsWifiPermission = false,
  }) async {
    final checks = <DoctorCheckItem>[];
    final effectiveBindIp = bindIp != null && bindIp.trim().isNotEmpty
        ? bindIp.trim()
        : null;
    var suspectedFakeIp = false;

    // 1. 本机线路检测
    if (desktop) {
      List<String> localIps = const <String>[];
      try {
        localIps = await (listLocalIpv4 ?? _defaultListLocalIpv4)();
      } catch (_) {
        localIps = const <String>[];
      }
      if (localIps.isEmpty) {
        checks.add(
          const DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.warn,
            summary: '未检测到活跃的非回环 IPv4 网卡地址。',
            advice: '请检查网线或 Wi-Fi 是否已连接并获取 IPv4 地址。',
          ),
        );
      } else if (effectiveBindIp != null &&
          !localIps.contains(effectiveBindIp)) {
        checks.add(
          DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.warn,
            summary: '检测到 ${localIps.length} 个活跃 IPv4，但手动绑定的 $effectiveBindIp 不在线。',
            advice: '请将出口网卡切回「自动优选」或重新选择当前活跃网卡。',
          ),
        );
      } else {
        final label = connectionLabel == null || connectionLabel == '—'
            ? '${localIps.length} 个活跃 IPv4'
            : connectionLabel;
        final boundNote = effectiveBindIp == null
            ? ''
            : '（已绑定 $effectiveBindIp）';
        checks.add(
          DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.pass,
            summary: '已就绪：$label$boundNote。',
          ),
        );
      }
    } else {
      if (needsWifiPermission) {
        checks.add(
          const DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.warn,
            summary: '尚未授予精确位置权限，无法识别当前 Wi-Fi。',
            advice: '请在网络连接页点击「授权识别 Wi-Fi」并允许精确位置权限。',
          ),
        );
      } else if (campusConnected == false) {
        checks.add(
          DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.warn,
            summary: '当前未连接东北大学校园 Wi-Fi（${connectionLabel ?? '未连接'}）。',
            advice: '请在系统设置中连接 NEU、NEU-mobile 或 NEU2.4G。',
          ),
        );
      } else {
        checks.add(
          DoctorCheckItem(
            id: 'local_network',
            title: '本机线路',
            status: DoctorCheckStatus.pass,
            summary: '已连接校园 Wi-Fi：${connectionLabel ?? '—'}。',
          ),
        );
      }
    }

    // 2. DNS 解析与 Fake-IP 检测（198.18.0.0/15）
    List<InternetAddress> resolved = const <InternetAddress>[];
    String? wifiBindError;
    try {
      resolved = await (lookupIpv4 ?? _defaultLookupIpv4)(SrunPortalClient.host);
    } on CampusWifiException catch (error) {
      if (wifiBound) {
        wifiBindError = error.message;
      }
      resolved = const <InternetAddress>[];
    } catch (_) {
      resolved = const <InternetAddress>[];
    }

    if (wifiBindError != null) {
      checks.add(
        DoctorCheckItem(
          id: 'dns',
          title: 'DNS 解析与 Fake-IP 检测',
          status: DoctorCheckStatus.fail,
          summary: wifiBindError,
          advice: '请连接 NEU、NEU-mobile 或 NEU2.4G 并授予位置权限后重新诊断。',
        ),
      );
      checks.add(_skipped('tcp', 'TCP 443 直连', '未获取到校园 Wi-Fi 网卡绑定，已跳过。'));
      checks.add(_skipped('tls', 'TLS 握手校验', '未获取到校园 Wi-Fi 网卡绑定，已跳过。'));
      checks.add(_skipped('gateway', '网关接口解析', '未获取到校园 Wi-Fi 网卡绑定，已跳过。'));
      return CampusDoctorReport(
        checkedAt: (now ?? DateTime.now)(),
        checks: checks,
        suspectedFakeIp: false,
      );
    }

    if (resolved.isEmpty) {
      checks.add(
        const DoctorCheckItem(
          id: 'dns',
          title: 'DNS 解析与 Fake-IP 检测',
          status: DoctorCheckStatus.fail,
          summary: '无法将 ${SrunPortalClient.host} 解析为 IPv4 地址。',
          advice: '请确认已接入校园网，并检查系统 DNS 或代理软件分流配置。',
        ),
      );
      checks.add(_skipped('tcp', 'TCP 443 直连', '前置 DNS 解析失败，已跳过。'));
      checks.add(_skipped('tls', 'TLS 握手校验', '前置 DNS 解析失败，已跳过。'));
      checks.add(_skipped('gateway', '网关接口解析', '前置 DNS 解析失败，已跳过。'));
      return CampusDoctorReport(
        checkedAt: (now ?? DateTime.now)(),
        checks: checks,
        suspectedFakeIp: false,
      );
    }

    final fakeIps = resolved
        .where(SrunPortalClient.isFakeIpV4)
        .map((a) => a.address)
        .toList(growable: false);
    if (fakeIps.isNotEmpty) {
      suspectedFakeIp = true;
      checks.add(
        DoctorCheckItem(
          id: 'dns',
          title: 'DNS 解析与 Fake-IP 检测',
          status: DoctorCheckStatus.fail,
          summary: '解析返回 ${fakeIps.join(', ')}，疑似 Clash/代理 TUN Fake-IP。',
          advice:
              '检测到疑似 Clash/代理 TUN Fake-IP（198.18.x.x），请将 ipgw.neu.edu.cn 与 *.neu.edu.cn 加入直连/Fake-IP 过滤规则。',
        ),
      );
      checks.add(_skipped('tcp', 'TCP 443 直连', '检测到 Fake-IP，已跳过真实建连。'));
      checks.add(_skipped('tls', 'TLS 握手校验', '检测到 Fake-IP，已跳过 TLS 校验。'));
      checks.add(_skipped('gateway', '网关接口解析', '请先解决 Fake-IP 劫持后重新诊断。'));
      return CampusDoctorReport(
        checkedAt: (now ?? DateTime.now)(),
        checks: checks,
        suspectedFakeIp: true,
      );
    }

    final target = resolved.first;
    final wifiNote = wifiBound ? ' · Wi-Fi 网卡直连' : '';
    checks.add(
      DoctorCheckItem(
        id: 'dns',
        title: 'DNS 解析与 Fake-IP 检测',
        status: DoctorCheckStatus.pass,
        summary: '${SrunPortalClient.host} → ${target.address}（未见 Fake-IP$wifiNote）。',
      ),
    );

    // 3. TCP 直连检测
    try {
      final ms = await (probeTcp ?? _defaultProbeTcp)(
        target,
        SrunPortalClient.port,
        effectiveBindIp,
      );
      checks.add(
        DoctorCheckItem(
          id: 'tcp',
          title: 'TCP 443 直连',
          status: DoctorCheckStatus.pass,
          summary: '连接 ${target.address}:443 成功（$ms ms$wifiNote）。',
        ),
      );
    } catch (_) {
      checks.add(
        DoctorCheckItem(
          id: 'tcp',
          title: 'TCP 443 直连',
          status: DoctorCheckStatus.fail,
          summary: '连接 ${target.address}:443 失败或超时。',
          advice: '请确认当前网络可直连校园网网关，或关闭全局代理/防火墙拦截。',
        ),
      );
      checks.add(_skipped('tls', 'TLS 握手校验', 'TCP 连接未建立，已跳过。'));
      checks.add(_skipped('gateway', '网关接口解析', 'TCP 连接未建立，已跳过。'));
      return CampusDoctorReport(
        checkedAt: (now ?? DateTime.now)(),
        checks: checks,
        suspectedFakeIp: false,
      );
    }

    // 4. TLS 握手检测
    try {
      final ms = await (probeTls ?? _defaultProbeTls)(
        SrunPortalClient.host,
        target,
        SrunPortalClient.port,
        effectiveBindIp,
      );
      checks.add(
        DoctorCheckItem(
          id: 'tls',
          title: 'TLS 握手校验',
          status: DoctorCheckStatus.pass,
          summary: 'HTTPS 证书校验与 TLS 握手成功（$ms ms$wifiNote）。',
        ),
      );
    } catch (_) {
      checks.add(
        const DoctorCheckItem(
          id: 'tls',
          title: 'TLS 握手校验',
          status: DoctorCheckStatus.fail,
          summary: 'TLS 握手或证书校验失败。',
          advice: '请检查系统时间是否准确，以及是否存在中间人代理或抓包证书拦截。',
        ),
      );
      checks.add(_skipped('gateway', '网关接口解析', 'TLS 握手失败，已跳过。'));
      return CampusDoctorReport(
        checkedAt: (now ?? DateTime.now)(),
        checks: checks,
        suspectedFakeIp: false,
      );
    }

    // 5. 网关状态接口解析
    try {
      final status = await (probeGatewayStatus ?? _defaultProbeGateway)(
        effectiveBindIp,
      );
      if (status.online) {
        final who = status.username ?? '未知账号';
        final ip = status.clientIp ?? '未知 IP';
        checks.add(
          DoctorCheckItem(
            id: 'gateway',
            title: '网关接口解析',
            status: DoctorCheckStatus.pass,
            summary: '接口正常：当前已在线（$who · $ip$wifiNote）。',
          ),
        );
      } else {
        final ip = status.clientIp == null ? '' : '（${status.clientIp}$wifiNote）';
        checks.add(
          DoctorCheckItem(
            id: 'gateway',
            title: '网关接口解析',
            status: DoctorCheckStatus.pass,
            summary: '接口正常：当前未登录网关$ip，可点击「登录网关」。',
          ),
        );
      }
    } on SrunRejected catch (error) {
      checks.add(
        DoctorCheckItem(
          id: 'gateway',
          title: '网关接口解析',
          status: DoctorCheckStatus.fail,
          summary: '网关返回异常：${error.message}',
          advice: '若提示维护或异常状态码，请稍后重试或用浏览器打开官方门户。',
        ),
      );
    } on FormatException {
      checks.add(
        const DoctorCheckItem(
          id: 'gateway',
          title: '网关接口解析',
          status: DoctorCheckStatus.fail,
          summary: '网关返回了无法识别的响应格式（可能被劫持或重定向）。',
          advice: '请确认当前 Wi-Fi 不是公共热点或拦截门户页面。',
        ),
      );
    } catch (_) {
      checks.add(
        const DoctorCheckItem(
          id: 'gateway',
          title: '网关接口解析',
          status: DoctorCheckStatus.fail,
          summary: '读取 /cgi-bin/rad_user_info 失败。',
          advice: '请检查当前线路是否稳定后重新诊断。',
        ),
      );
    }

    return CampusDoctorReport(
      checkedAt: (now ?? DateTime.now)(),
      checks: checks,
      suspectedFakeIp: suspectedFakeIp,
    );
  }

  DoctorCheckItem _skipped(String id, String title, String summary) =>
      DoctorCheckItem(
        id: id,
        title: title,
        status: DoctorCheckStatus.warn,
        summary: summary,
      );

  static Future<List<InternetAddress>> _defaultLookupIpv4(String host) =>
      InternetAddress.lookup(
        host,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 4));

  static Future<int> _defaultProbeTcp(
    InternetAddress address,
    int port,
    String? bindIp,
  ) async {
    final watch = Stopwatch()..start();
    final socket = await Socket.connect(
      address,
      port,
      sourceAddress: bindIp == null ? null : InternetAddress(bindIp),
      timeout: const Duration(seconds: 4),
    );
    socket.destroy();
    return watch.elapsedMilliseconds;
  }

  static Future<int> _defaultProbeTls(
    String host,
    InternetAddress address,
    int port,
    String? bindIp,
  ) async {
    final watch = Stopwatch()..start();
    final raw = await Socket.connect(
      address,
      port,
      sourceAddress: bindIp == null ? null : InternetAddress(bindIp),
      timeout: const Duration(seconds: 4),
    );
    try {
      final secure = await SecureSocket.secure(
        raw,
        host: host,
      ).timeout(const Duration(seconds: 4));
      secure.destroy();
      return watch.elapsedMilliseconds;
    } catch (_) {
      raw.destroy();
      rethrow;
    }
  }

  static Future<SrunStatus> _defaultProbeGateway(String? bindIp) async {
    final client = SrunPortalClient();
    client.useSourceAddress(bindIp);
    try {
      return await client.status();
    } finally {
      client.close();
    }
  }

  static Future<List<String>> _defaultListLocalIpv4() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final result = <String>[];
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!addr.isLoopback &&
            !addr.isLinkLocal &&
            addr.address != '0.0.0.0' &&
            !result.contains(addr.address)) {
          result.add(addr.address);
        }
      }
    }
    return result;
  }
}
