import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/auth/auth_exception.dart';
import '../../core/auth/saved_credentials.dart';
import '../../core/network/neu_cas_client.dart';
import '../../core/network/srun_portal_client.dart';
import '../../core/platform/android_campus_wifi.dart';
import '../../core/platform/campus_wifi.dart';

enum CampusConnectPhase { idle, checking, login, logout, confirming }

class _CampusConnection {
  const _CampusConnection({
    this.label = '—',
    this.campusConnected,
    this.status,
    this.address,
    this.error,
  });

  final String label;
  final bool? campusConnected;
  final SrunStatus? status;
  final String? address;
  final String? error;
}

class CampusNetworkController extends ChangeNotifier {
  CampusNetworkController({
    required this._readCredentials,
    required this._requestGatewayTicket,
    required this._account,
    required this.supported,
    CampusWifi? wifi,
    SrunPortalClient? gateway,
    this._requestWifiPermission,
  }) : _wifi = wifi ?? const AndroidCampusWifi(),
       _gateway = gateway ?? SrunPortalClient();

  factory CampusNetworkController.forAndroid({
    required Future<SavedCredentials?> Function() readCredentials,
    required String? account,
    bool supported = true,
  }) {
    const android = AndroidCampusWifi();
    return CampusNetworkController(
      readCredentials: readCredentials,
      requestGatewayTicket: _requestNativeGatewayTicket,
      account: account,
      supported: supported,
      wifi: android,
      gateway: SrunPortalClient(readResponse: android.readGateway),
      requestWifiPermission: android.requestLocationPermission,
    );
  }

  static Future<String> _requestNativeGatewayTicket({
    required String username,
    required String password,
  }) async {
    final cas = NeuCasClient();
    try {
      return await cas
          .requestServiceTicket(
            username: username,
            password: password,
            service: SrunPortalClient.ssoService,
          )
          .timeout(
            const Duration(seconds: 35),
            onTimeout: () => throw const AuthException('统一身份认证超时，请检查网络后重试。'),
          );
    } finally {
      cas.close();
    }
  }

  final Future<SavedCredentials?> Function() _readCredentials;
  final Future<String> Function({
    required String username,
    required String password,
  })
  _requestGatewayTicket;
  final String? _account;
  final CampusWifi _wifi;
  final SrunPortalClient _gateway;
  final Future<void> Function()? _requestWifiPermission;
  final bool supported;

  Timer? _poll;
  int _viewCount = 0;
  bool _disposed = false;
  bool _refreshing = false;
  bool _wifiPermissionRequired = false;
  _CampusConnection _connection = const _CampusConnection();
  CampusConnectPhase _phase = CampusConnectPhase.idle;
  String? _connectError;

  String get connectionLabel => _connection.label;
  String? get account => _account;
  String? get gatewayAddress => _connection.address;
  bool? get gatewayOnline => _connection.status?.online;
  double? get balance => _connection.status?.balance;
  int? get sumBytes => _connection.status?.sumBytes;
  CampusConnectPhase get phase => _phase;
  bool get busy => _phase != CampusConnectPhase.idle;
  bool get refreshing => _refreshing;
  bool get canLogin =>
      supported && !busy && !refreshing && gatewayOnline == false;
  bool get canLogout =>
      supported && !busy && !refreshing && gatewayOnline == true;
  bool get canOpenPortal =>
      supported && !busy && gatewayOnline != true && _connectError != null;
  bool get needsWifiPermission =>
      _wifiPermissionRequired && _requestWifiPermission != null;
  String? get error => _connectError ?? _connection.error;

  String get statusLabel => switch (_phase) {
    CampusConnectPhase.checking => '正在检测学校网关…',
    CampusConnectPhase.login => '正在进行统一身份认证…',
    CampusConnectPhase.logout => '正在登出网关…',
    CampusConnectPhase.confirming => '正在确认网关状态…',
    CampusConnectPhase.idle when !supported => '仅支持 Android',
    CampusConnectPhase.idle when gatewayOnline == true => '已连接',
    CampusConnectPhase.idle when gatewayOnline == false => '已连接校园网 · 未登录网关',
    CampusConnectPhase.idle when _connection.campusConnected == true =>
      '已连接校园网 · 网关状态未知',
    CampusConnectPhase.idle when _connection.campusConnected == false =>
      '未连接校园网',
    CampusConnectPhase.idle when refreshing => '正在检测网络…',
    CampusConnectPhase.idle => '网络状态待检测',
  };

  void attach() {
    if (_disposed || !supported) return;
    _viewCount++;
    if (_viewCount != 1) return;
    _poll = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(refresh()),
    );
    unawaited(refresh());
  }

  void detach() {
    if (_viewCount == 0 || --_viewCount != 0) return;
    _poll?.cancel();
    _poll = null;
  }

  Future<void> refresh() => _refresh();

  Future<void> requestWifiPermission() =>
      _refresh(requestPermission: _requestWifiPermission);

  Future<void> _refresh({Future<void> Function()? requestPermission}) async {
    if (_disposed || !supported || busy || refreshing) return;
    _refreshing = true;
    notifyListeners();
    try {
      await requestPermission?.call();
      if (_disposed) return;
      final connection = await _detectConnection();
      if (_disposed) return;
      _connection = connection;
      if (connection.status?.online != false) _connectError = null;
    } on CampusWifiException catch (failure) {
      _connectError = null;
      _connection = _CampusConnection(error: failure.message);
    } on Exception {
      _connectError = null;
      _connection = const _CampusConnection(error: '无法检测网络状态，请稍后刷新。');
    } finally {
      if (!_disposed) {
        _refreshing = false;
        notifyListeners();
      }
    }
  }

  Future<void> loginGateway() async {
    if (_disposed || !supported || busy || refreshing) return;
    _connectError = null;
    _updatePhase(CampusConnectPhase.checking);
    try {
      final connection = await _detectConnection();
      if (_disposed) return;
      _connection = connection;

      final initial = connection.status;
      if (initial == null || initial.online) return;
      _updatePhase(CampusConnectPhase.login);
      final saved = await _readCredentials().timeout(
        const Duration(seconds: 4),
        onTimeout: () => null,
      );
      if (_disposed) return;
      final password = saved?.password;
      final username = saved?.username.trim();
      if (username == null ||
          username.split('@').first != _account ||
          password == null ||
          password.isEmpty) {
        _connectError = '请先在应用中用当前账号登录，并勾选「保存账号密码」。';
        return;
      }
      final ticket = await _requestGatewayTicket(
        username: username,
        password: password,
      );
      if (_disposed) return;
      final current = await _probeGateway(connection.label, connection.address);
      if (_disposed) return;
      _connection = current;
      final status = current.status;
      if (status == null || status.online) return;
      if (initial.clientIp != null &&
          status.clientIp != null &&
          initial.clientIp != status.clientIp) {
        _connectError = '校园网 IPv4 已变化，请刷新状态后重新登录。';
        return;
      }
      await _gateway.loginWithTicket(ticket);
      await _confirmGateway(connection, online: true);
    } on CampusWifiException catch (failure) {
      _connectError = failure.message;
    } on AuthException catch (failure) {
      _connectError = failure.message;
    } on SrunRejected catch (failure) {
      _connectError = '网关登录失败。${failure.message}';
    } on SrunUnavailable {
      _connection = _gatewayUnavailable(_connection.label);
    } on FormatException {
      _connectError = '学校网关返回了无法识别的统一认证响应。';
    } catch (_) {
      _connectError = switch (phase) {
        CampusConnectPhase.login => '无法完成统一身份认证，请重新登录后再试。',
        _ => _gatewayUnavailable(_connection.label).error,
      };
    } finally {
      if (!_disposed) _updatePhase(CampusConnectPhase.idle);
    }
  }

  Future<void> logoutGateway() async {
    if (_disposed || !canLogout) return;
    final displayed = _connection;
    _connectError = null;
    _updatePhase(CampusConnectPhase.logout);
    try {
      final current = await _probeGateway(displayed.label, displayed.address);
      if (_disposed) return;
      _connection = current;
      final session = current.status;
      if (session == null || !session.online) return;
      if (session.connectionKey != displayed.status?.connectionKey) {
        _connectError = '网关在线会话已变化，请确认当前线路后再登出。';
        return;
      }
      await _gateway.logout(session);
      await _confirmGateway(current, online: false);
    } on SrunRejected catch (failure) {
      _connectError = '网关登出失败。${failure.message}';
    } on Exception {
      _connectError = '暂无法确认网关登出结果，请刷新状态。';
    } finally {
      if (!_disposed) _updatePhase(CampusConnectPhase.idle);
    }
  }

  Future<void> _confirmGateway(
    _CampusConnection connection, {
    required bool online,
  }) async {
    if (_disposed) return;
    _updatePhase(CampusConnectPhase.confirming);
    var confirmed = await _probeGateway(connection.label, connection.address);
    if (_disposed) return;
    if (confirmed.status?.online == !online) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (_disposed) return;
      confirmed = await _probeGateway(connection.label, connection.address);
      if (_disposed) return;
    }
    _connection = confirmed;
    if (confirmed.status?.online != online) {
      _connectError = online ? '网关尚未确认上线，请刷新状态。' : '网关尚未确认下线，请刷新状态。';
    }
  }

  Future<_CampusConnection> _detectConnection() async {
    _wifiPermissionRequired = false;
    String? ssid;
    String? address;
    try {
      ssid = await _wifi.currentSsid();
      if (_disposed) return const _CampusConnection();
      if (ssid != null && AndroidCampusWifi.isCampusSsid(ssid)) {
        address = await _wifi.ipv4Address(ssid);
      }
    } on CampusWifiException catch (failure) {
      _wifiPermissionRequired = failure is CampusWifiPermissionRequired;
      return _CampusConnection(
        label: ssid == null ? '—' : 'Wi-Fi · $ssid',
        campusConnected: ssid == null ? null : true,
        error: failure.message,
      );
    }
    if (_disposed) return const _CampusConnection();

    if (!AndroidCampusWifi.isCampusSsid(ssid)) {
      return _CampusConnection(
        label: ssid == null ? '—' : 'Wi-Fi · $ssid',
        campusConnected: false,
        error: '请在系统 Wi-Fi 设置中连接 NEU、NEU-mobile 或 NEU2.4G。',
      );
    }

    final wifiLabel = 'Wi-Fi · $ssid';
    if (address != null) {
      return _probeGateway(wifiLabel, address);
    }
    return _CampusConnection(
      label: wifiLabel,
      campusConnected: true,
      error: '校园 Wi-Fi 尚未获取 IPv4 地址，请稍后刷新。',
    );
  }

  Future<_CampusConnection> _probeGateway(String label, String? address) async {
    _gateway.useSourceAddress(address);
    try {
      return _CampusConnection(
        label: label,
        campusConnected: true,
        address: address,
        status: await _gateway.status(),
      );
    } on SrunUnavailable {
      return _gatewayUnavailable(label);
    } on SrunRejected catch (failure) {
      return _CampusConnection(
        label: label,
        campusConnected: true,
        error: failure.message,
      );
    } on FormatException {
      return _CampusConnection(
        label: label,
        campusConnected: true,
        error: '学校网关返回了无法识别的状态，请稍后刷新。',
      );
    }
  }

  _CampusConnection _gatewayUnavailable(String label) => _CampusConnection(
    label: label,
    campusConnected: true,
    error: '无法访问学校网关，请确认当前校园 Wi-Fi 可用后刷新。',
  );

  void _updatePhase(CampusConnectPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _gateway.close();
    super.dispose();
  }
}
