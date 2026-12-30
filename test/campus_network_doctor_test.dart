import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/network/campus_network_doctor.dart';
import 'package:neu_better_pro/core/network/srun_portal_client.dart';
import 'package:neu_better_pro/core/platform/campus_wifi.dart';

void main() {
  test('detects Fake-IP range 198.18.0.0/15 and skips TCP/TLS/gateway probes', () async {
    var tcpCalled = false;
    var tlsCalled = false;
    var gatewayCalled = false;

    for (final fake in ['198.18.0.1', '198.19.255.42']) {
      final doctor = CampusNetworkDoctor(
        listLocalIpv4: () async => const ['10.0.0.5'],
        lookupIpv4: (_) async => [InternetAddress(fake)],
        probeTcp: (_, _, _) async {
          tcpCalled = true;
          return 10;
        },
        probeTls: (_, _, _, _) async {
          tlsCalled = true;
          return 20;
        },
        probeGatewayStatus: (_) async {
          gatewayCalled = true;
          return const SrunStatus(online: true);
        },
      );

      final report = await doctor.run(desktop: true, connectionLabel: '有线网络');
      expect(report.suspectedFakeIp, isTrue);
      expect(report.hasFailure, isTrue);
      final dns = report.checks.firstWhere((c) => c.id == 'dns');
      expect(dns.status, DoctorCheckStatus.fail);
      expect(dns.advice, contains('Fake-IP'));
      expect(tcpCalled, isFalse);
      expect(tlsCalled, isFalse);
      expect(gatewayCalled, isFalse);
    }

    expect(SrunPortalClient.isFakeIpV4(InternetAddress('198.17.255.255')), isFalse);
    expect(SrunPortalClient.isFakeIpV4(InternetAddress('198.20.0.0')), isFalse);
    expect(SrunPortalClient.isFakeIpV4(InternetAddress('202.118.1.87')), isFalse);
  });

  test('passes all 5 stages when campus gateway is reachable and online', () async {
    final doctor = CampusNetworkDoctor(
      listLocalIpv4: () async => const ['10.0.0.5'],
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 8,
      probeTls: (_, _, _, _) async => 24,
      probeGatewayStatus: (_) async => const SrunStatus(
        online: true,
        username: '20260001@neu',
        clientIp: '10.0.0.5',
      ),
    );

    final report = await doctor.run(desktop: true, connectionLabel: 'Wi-Fi · NEU');
    expect(report.suspectedFakeIp, isFalse);
    expect(report.hasFailure, isFalse);
    expect(report.checks.map((c) => c.id), [
      'local_network',
      'dns',
      'tcp',
      'tls',
      'gateway',
    ]);
    expect(
      report.checks.every((c) => c.status == DoctorCheckStatus.pass),
      isTrue,
    );
  });

  test('classifies TCP, TLS, and gateway parse failures cleanly', () async {
    final tcpFail = await CampusNetworkDoctor(
      listLocalIpv4: () async => const ['10.0.0.5'],
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => throw const SocketException('timeout'),
    ).run(desktop: true);
    expect(
      tcpFail.checks.firstWhere((c) => c.id == 'tcp').status,
      DoctorCheckStatus.fail,
    );
    expect(
      tcpFail.checks.firstWhere((c) => c.id == 'tls').status,
      DoctorCheckStatus.warn,
    );

    final tlsFail = await CampusNetworkDoctor(
      listLocalIpv4: () async => const ['10.0.0.5'],
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 5,
      probeTls: (_, _, _, _) async => throw const HandshakeException('bad cert'),
    ).run(desktop: true);
    expect(
      tlsFail.checks.firstWhere((c) => c.id == 'tls').status,
      DoctorCheckStatus.fail,
    );

    final parseFail = await CampusNetworkDoctor(
      listLocalIpv4: () async => const ['10.0.0.5'],
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 5,
      probeTls: (_, _, _, _) async => 15,
      probeGatewayStatus: (_) async => throw const FormatException('html'),
    ).run(desktop: true);
    expect(
      parseFail.checks.firstWhere((c) => c.id == 'gateway').status,
      DoctorCheckStatus.fail,
    );
  });

  test('mobile reports permission and campus SSID warnings accurately', () async {
    final permReport = await CampusNetworkDoctor(
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 5,
      probeTls: (_, _, _, _) async => 10,
      probeGatewayStatus: (_) async => const SrunStatus(online: false),
    ).run(desktop: false, needsWifiPermission: true);
    expect(
      permReport.checks.first.status,
      DoctorCheckStatus.warn,
    );
    expect(permReport.checks.first.summary, contains('位置权限'));

    final offCampus = await CampusNetworkDoctor(
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 5,
      probeTls: (_, _, _, _) async => 10,
      probeGatewayStatus: (_) async => const SrunStatus(online: false),
    ).run(desktop: false, campusConnected: false, connectionLabel: 'Wi-Fi · Home');
    expect(offCampus.checks.first.status, DoctorCheckStatus.warn);
    expect(offCampus.checks.first.advice, contains('NEU-mobile'));
  });

  test('wifiBound annotates passing checks and handles missing campus Wi-Fi cleanly', () async {
    final ok = await CampusNetworkDoctor(
      wifiBound: true,
      lookupIpv4: (_) async => [InternetAddress('202.118.1.87')],
      probeTcp: (_, _, _) async => 6,
      probeTls: (_, _, _, _) async => 18,
      probeGatewayStatus: (_) async => const SrunStatus(
        online: true,
        username: '20260001@neu',
        clientIp: '10.10.1.2',
      ),
    ).run(desktop: false, connectionLabel: 'Wi-Fi · NEU');
    expect(ok.hasFailure, isFalse);
    for (final id in ['dns', 'tcp', 'tls', 'gateway']) {
      expect(
        ok.checks.firstWhere((c) => c.id == id).summary,
        contains('Wi-Fi 网卡直连'),
      );
    }

    final unbound = await CampusNetworkDoctor(
      wifiBound: true,
      lookupIpv4: (_) async =>
          throw const CampusWifiException('未连接东北大学校园 Wi-Fi，无法通过 Wi-Fi 网卡执行诊断。'),
    ).run(desktop: false, connectionLabel: 'Wi-Fi · NEU');
    expect(unbound.hasFailure, isTrue);
    final dns = unbound.checks.firstWhere((c) => c.id == 'dns');
    expect(dns.status, DoctorCheckStatus.fail);
    expect(dns.summary, contains('未连接东北大学校园 Wi-Fi'));
    expect(
      unbound.checks.firstWhere((c) => c.id == 'tcp').summary,
      contains('Wi-Fi 网卡绑定'),
    );
  });
}
