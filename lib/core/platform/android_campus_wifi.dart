import 'dart:io';

import 'package:flutter/services.dart';

import '../network/ipgw_dashboard_client.dart';
import '../network/srun_portal_client.dart';
import 'campus_wifi.dart';

class AndroidCampusWifi implements CampusWifi {
  const AndroidCampusWifi();

  static const _channel = MethodChannel('neu_better/campus_wifi');

  static bool isCampusSsid(String? ssid) => const {
    'neu',
    'neu-mobile',
    'neu2.4g',
  }.contains(ssid?.trim().toLowerCase().replaceAll('－', '-'));

  @override
  Future<String?> currentSsid() => _invoke<String>('currentSsid');

  @override
  Future<String?> ipv4Address(String ssid) =>
      _invoke<String>('ipv4Address', ssid);

  Future<void> requestLocationPermission() =>
      _invoke<void>('requestLocationPermission');

  Future<String> readGateway(Uri uri) async {
    try {
      final body = await _channel.invokeMethod<String>(
        'readGateway',
        uri.toString(),
      );
      if (body != null) return body;
    } on PlatformException catch (error) {
      if (error.code == 'gateway_http_error') {
        throw const SrunRejected('学校网关返回了 HTTP 错误。');
      }
      // Suppress transport diagnostics that may contain the signed URL.
    } on MissingPluginException {
      // The platform bridge is unavailable.
    }
    throw const SrunUnavailable();
  }

  Future<IpgwDashboardHttpResponse> dashboardRequest({
    required String method,
    required Uri uri,
    String? cookieHeader,
    String? referer,
    String? body,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'dashboardRequest',
        <String, dynamic>{
          'method': method,
          'url': uri.toString(),
          if (cookieHeader != null && cookieHeader.isNotEmpty)
            'cookie': cookieHeader,
          if (referer != null && referer.isNotEmpty) 'referer': referer,
          'body': ?body,
        },
      );
      if (raw != null) {
        final statusCode = (raw['statusCode'] as num?)?.toInt() ?? 0;
        final responseBody = raw['body'] as String? ?? '';
        final location = raw['location'] as String?;
        final rawCookies = raw['setCookies'];
        final setCookies = rawCookies is List
            ? rawCookies.whereType<String>().toList(growable: false)
            : const <String>[];
        return IpgwDashboardHttpResponse(
          statusCode: statusCode,
          body: responseBody,
          location: location,
          setCookies: setCookies,
        );
      }
    } on PlatformException catch (error) {
      if (error.code == 'no_campus_wifi') {
        throw const IpgwDashboardException(
          '未连接东北大学校园 Wi-Fi，请切换至校园网后重试',
          unreachable: true,
        );
      }
      throw IpgwDashboardException(
        error.message ?? '无法访问校园网自助服务（:8800），请确认已连接校园网',
        unreachable: true,
      );
    } on MissingPluginException {
      // Fall through to unified unreachable error.
    }
    throw const IpgwDashboardException(
      '无法访问校园网自助服务（:8800），请确认已连接校园网',
      unreachable: true,
    );
  }

  Future<List<InternetAddress>> lookupIpv4(String host) async {
    try {
      final raw = await _channel.invokeListMethod<String>(
        'wifiLookupIpv4',
        host,
      );
      if (raw == null) return const <InternetAddress>[];
      return raw
          .map(InternetAddress.tryParse)
          .whereType<InternetAddress>()
          .toList(growable: false);
    } on PlatformException catch (error) {
      if (error.code == 'no_campus_wifi') {
        throw const CampusWifiException('未连接东北大学校园 Wi-Fi，无法通过 Wi-Fi 网卡执行诊断。');
      }
      return const <InternetAddress>[];
    } on MissingPluginException {
      throw const CampusWifiException('Android Wi-Fi 诊断服务暂不可用。');
    }
  }

  Future<int> probeTcp(InternetAddress address, int port) async {
    try {
      final ms = await _channel.invokeMethod<int>('wifiProbeTcp', <String, Object>{
        'address': address.address,
        'port': port,
      });
      if (ms != null) return ms;
    } on PlatformException catch (error) {
      throw CampusWifiException(error.message ?? 'TCP 直连探测失败。');
    } on MissingPluginException {
      throw const CampusWifiException('Android Wi-Fi 诊断服务暂不可用。');
    }
    throw const CampusWifiException('TCP 直连探测失败。');
  }

  Future<int> probeTls(String host, InternetAddress address, int port) async {
    try {
      final ms = await _channel.invokeMethod<int>('wifiProbeTls', <String, Object>{
        'host': host,
        'address': address.address,
        'port': port,
      });
      if (ms != null) return ms;
    } on PlatformException catch (error) {
      throw CampusWifiException(error.message ?? 'TLS 握手探测失败。');
    } on MissingPluginException {
      throw const CampusWifiException('Android Wi-Fi 诊断服务暂不可用。');
    }
    throw const CampusWifiException('TLS 握手探测失败。');
  }

  Future<T?> _invoke<T>(String method, [String? argument]) async {
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on PlatformException catch (error) {
      if (error.code == 'location_required') {
        throw const CampusWifiPermissionRequired('请允许精确位置权限，以识别当前 Wi-Fi。');
      }
      throw CampusWifiException(error.message ?? '无法读取 Android Wi-Fi 状态。');
    } on MissingPluginException {
      throw const CampusWifiException('Android Wi-Fi 服务暂不可用。');
    }
  }
}
