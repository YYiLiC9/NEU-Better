import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flex_seed_scheme/flex_seed_scheme.dart' show FlexSchemeVariant;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../platform/windows_startup.dart';
import '../platform/windows_wifi.dart';
import '../storage/account_scope.dart';
import 'app_font.dart';

/// 主题偏好：跟随系统 / 固定浅色 / 固定深色。
enum ThemePreference { system, light, dark }

enum FontSizePreference {
  small(0.9),
  medium(1.0),
  large(1.1),
  extraLarge(1.25);

  const FontSizePreference(this.scale);

  final double scale;
}

/// 每周起始日：周一 / 周日。
///
/// 仅影响课表显示页的起始星期（列顺序及日期窗口起点）；软件逻辑周固定为
/// 「周日～周六」，数据里 [CourseSession.day] 的语义恒为 1=周一 … 7=周日，
/// 不随此设置改变。
enum WeekStart { monday, sunday }

/// 校区作息模式：自动识别（依据课表教室/寝室信息）/ 固定南湖 / 固定浑南。
enum CampusScheduleMode { auto, nanhu, hunnan }

/// 应用设置模型。所有字段都有安全的默认值，读取损坏的 JSON 时逐字段回退。
@immutable
class AppSettings {
  static const defaultCampusWifiSsid = 'NEU';

  const AppSettings({
    this.themePreference = ThemePreference.system,
    this.dynamicColor = false,
    this.paletteVariant = FlexSchemeVariant.tonalSpot,
    this.themeColorValue = 0,
    this.fontPreference = AppFontPreference.bundled,
    this.importedFont,
    this.fontSizePreference = FontSizePreference.medium,
    this.scheduledTheme = false,
    this.darkStart = const TimeOfDay(hour: 19, minute: 0),
    this.lightStart = const TimeOfDay(hour: 7, minute: 0),
    this.minimizeOnClose = true,
    this.showTrayIcon = true,
    this.weekStart = WeekStart.sunday,
    this.campusScheduleMode = CampusScheduleMode.auto,
    this.timetableWeekView = true,
    this.autoUpdate = true,
    this.autoStart = false,
    this.startMinimizedToTray = false,
    this.campusWifiSsid = defaultCampusWifiSsid,
    this.campusAutoConnect = false,
    this.campusAutoReconnect = false,
    this.campusBackgroundKeepalive = false,
    this.campusBindIp = '',
    this.notifySources = const <String, bool>{},
  });

  final ThemePreference themePreference;

  /// 移动端是否启用 Android 12+ 系统动态取色（默认关闭，使用东大蓝强调色）。
  final bool dynamicColor;

  /// 移动端调色板生成风格（与 PiliPlus 一致的 [FlexSchemeVariant]）。
  final FlexSchemeVariant paletteVariant;

  /// 移动端种子色值：`0..kThemeColorPresets.length-1` 为内置预设索引，
  /// 其余值表示自定义 ARGB 整数。
  final int themeColorValue;

  final AppFontPreference fontPreference;
  final ImportedAppFont? importedFont;
  final FontSizePreference fontSizePreference;
  final bool scheduledTheme;
  final TimeOfDay darkStart;
  final TimeOfDay lightStart;
  final bool minimizeOnClose;
  final bool showTrayIcon;
  final WeekStart weekStart;
  final CampusScheduleMode campusScheduleMode;
  final bool timetableWeekView;

  /// 是否自动检查并从 GitHub 更新。
  final bool autoUpdate;

  /// Windows 开机自启动（仅 Windows 生效，注册表 HKCU Run 项）。
  final bool autoStart;

  /// 开机启动时自动隐藏窗口到托盘（仅 Windows 且 autoStart 生效时有意义）。
  final bool startMinimizedToTray;
  final String campusWifiSsid;
  final bool campusAutoConnect;

  /// Windows 运行期间断线自动重连（默认关闭，遇业务/账号错误自动熔断暂停）。
  final bool campusAutoReconnect;

  /// Windows 最小化到托盘或切离页面时继续保持后台轮询与自动重连。
  final bool campusBackgroundKeepalive;

  /// Windows 网关探测与登录绑定的出口 IPv4（空字符串表示自动优选）。
  final String campusBindIp;

  /// 系统通知来源开关：`campus` / `dorm` / `mail` / `plugin:<id>`。
  /// 缺省未写入时：内置来源（campus/dorm/mail）默认开，插件来源默认关。
  final Map<String, bool> notifySources;

  AppSettings copyWith({
    ThemePreference? themePreference,
    bool? dynamicColor,
    FlexSchemeVariant? paletteVariant,
    int? themeColorValue,
    AppFontPreference? fontPreference,
    ImportedAppFont? importedFont,
    FontSizePreference? fontSizePreference,
    bool? scheduledTheme,
    TimeOfDay? darkStart,
    TimeOfDay? lightStart,
    bool? minimizeOnClose,
    bool? showTrayIcon,
    WeekStart? weekStart,
    CampusScheduleMode? campusScheduleMode,
    bool? timetableWeekView,
    bool? autoUpdate,
    bool? autoStart,
    bool? startMinimizedToTray,
    String? campusWifiSsid,
    bool? campusAutoConnect,
    bool? campusAutoReconnect,
    bool? campusBackgroundKeepalive,
    String? campusBindIp,
    Map<String, bool>? notifySources,
  }) {
    return AppSettings(
      themePreference: themePreference ?? this.themePreference,
      dynamicColor: dynamicColor ?? this.dynamicColor,
      paletteVariant: paletteVariant ?? this.paletteVariant,
      themeColorValue: themeColorValue ?? this.themeColorValue,
      fontPreference: fontPreference ?? this.fontPreference,
      importedFont: importedFont ?? this.importedFont,
      fontSizePreference: fontSizePreference ?? this.fontSizePreference,
      scheduledTheme: scheduledTheme ?? this.scheduledTheme,
      darkStart: darkStart ?? this.darkStart,
      lightStart: lightStart ?? this.lightStart,
      minimizeOnClose: minimizeOnClose ?? this.minimizeOnClose,
      showTrayIcon: showTrayIcon ?? this.showTrayIcon,
      weekStart: weekStart ?? this.weekStart,
      campusScheduleMode: campusScheduleMode ?? this.campusScheduleMode,
      timetableWeekView: timetableWeekView ?? this.timetableWeekView,
      autoUpdate: autoUpdate ?? this.autoUpdate,
      autoStart: autoStart ?? this.autoStart,
      startMinimizedToTray: startMinimizedToTray ?? this.startMinimizedToTray,
      campusWifiSsid: campusWifiSsid ?? this.campusWifiSsid,
      campusAutoConnect:
          (autoStart ?? this.autoStart) &&
          (campusAutoConnect ?? this.campusAutoConnect),
      campusAutoReconnect: campusAutoReconnect ?? this.campusAutoReconnect,
      campusBackgroundKeepalive:
          (campusAutoReconnect ?? this.campusAutoReconnect) &&
          (showTrayIcon ?? this.showTrayIcon) &&
          (campusBackgroundKeepalive ?? this.campusBackgroundKeepalive),
      campusBindIp: campusBindIp ?? this.campusBindIp,
      notifySources: notifySources ?? this.notifySources,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'themePreference': themePreference.name,
      'dynamicColor': dynamicColor,
      'paletteVariant': paletteVariant.name,
      'themeColorValue': themeColorValue,
      'fontPreference': fontPreference.name,
      if (importedFont != null) 'importedFont': importedFont!.toJson(),
      'fontSizePreference': fontSizePreference.name,
      'scheduledTheme': scheduledTheme,
      'darkStart': _timeToJson(darkStart),
      'lightStart': _timeToJson(lightStart),
      'minimizeOnClose': minimizeOnClose,
      'showTrayIcon': showTrayIcon,
      'weekStart': weekStart.name,
      'campusScheduleMode': campusScheduleMode.name,
      'timetableWeekView': timetableWeekView,
      'autoUpdate': autoUpdate,
      'autoStart': autoStart,
      'startMinimizedToTray': startMinimizedToTray,
      'campusWifiSsid': campusWifiSsid,
      'campusAutoConnect': autoStart && campusAutoConnect,
      'campusAutoReconnect': campusAutoReconnect,
      'campusBackgroundKeepalive':
          campusAutoReconnect && showTrayIcon && campusBackgroundKeepalive,
      'campusBindIp': campusBindIp,
      'notifySources': notifySources,
    };
  }

  /// 容错解析：任何字段缺失或类型错误都回退到默认值，绝不抛出。
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    const defaults = AppSettings();
    final importedFont = ImportedAppFont.fromJson(json['importedFont']);
    final campusSsid = json['campusWifiSsid'];
    final autoStart = _parseBool(json['autoStart'], defaults.autoStart);
    final showTrayIcon = _parseBool(json['showTrayIcon'], defaults.showTrayIcon);
    final campusAutoReconnect = _parseBool(json['campusAutoReconnect'], false);
    return AppSettings(
      themePreference: _parseThemePreference(json['themePreference']),
      dynamicColor: _parseBool(json['dynamicColor'], defaults.dynamicColor),
      paletteVariant: _parsePaletteVariant(json['paletteVariant']),
      themeColorValue: _parseThemeColorValue(json['themeColorValue']),
      fontPreference: switch (json['fontPreference']) {
        'system' => AppFontPreference.system,
        'imported' when importedFont != null => AppFontPreference.imported,
        _ => AppFontPreference.bundled,
      },
      importedFont: importedFont,
      fontSizePreference: _parseFontSizePreference(json['fontSizePreference']),
      scheduledTheme: _parseBool(
        json['scheduledTheme'],
        defaults.scheduledTheme,
      ),
      darkStart: _parseTime(json['darkStart'], defaults.darkStart),
      lightStart: _parseTime(json['lightStart'], defaults.lightStart),
      minimizeOnClose: _parseBool(
        json['minimizeOnClose'],
        defaults.minimizeOnClose,
      ),
      showTrayIcon: showTrayIcon,
      weekStart: _parseWeekStart(json['weekStart']),
      campusScheduleMode: _parseCampusScheduleMode(json['campusScheduleMode']),
      timetableWeekView: _parseBool(
        json['timetableWeekView'],
        defaults.timetableWeekView,
      ),
      autoUpdate: _parseBool(json['autoUpdate'], defaults.autoUpdate),
      autoStart: autoStart,
      campusAutoConnect:
          autoStart && _parseBool(json['campusAutoConnect'], false),
      campusAutoReconnect: campusAutoReconnect,
      campusBackgroundKeepalive:
          campusAutoReconnect &&
          showTrayIcon &&
          _parseBool(json['campusBackgroundKeepalive'], false),
      campusBindIp: _parseCampusBindIp(json['campusBindIp']),
      startMinimizedToTray: _parseBool(
        json['startMinimizedToTray'],
        defaults.startMinimizedToTray,
      ),
      notifySources: _parseNotifySources(json['notifySources']),
      campusWifiSsid:
          campusSsid is String && WindowsWifi.isValidSsid(campusSsid.trim())
          ? campusSsid.trim()
          : defaultCampusWifiSsid,
    );
  }

  static Map<String, bool> _parseNotifySources(Object? value) {
    if (value is! Map) return const <String, bool>{};
    final result = <String, bool>{};
    for (final entry in value.entries) {
      final key = entry.key.toString().trim();
      if (key.isEmpty) continue;
      if (entry.value is bool) result[key] = entry.value as bool;
    }
    return result;
  }

  static WeekStart _parseWeekStart(Object? value) {
    if (value is String) {
      for (final weekStart in WeekStart.values) {
        if (weekStart.name == value) return weekStart;
      }
    }
    return WeekStart.sunday;
  }

  static CampusScheduleMode _parseCampusScheduleMode(Object? value) {
    if (value is String) {
      for (final mode in CampusScheduleMode.values) {
        if (mode.name == value) return mode;
      }
    }
    return CampusScheduleMode.auto;
  }

  static ThemePreference _parseThemePreference(Object? value) {
    if (value is String) {
      for (final preference in ThemePreference.values) {
        if (preference.name == value) return preference;
      }
    }
    return ThemePreference.system;
  }

  static FlexSchemeVariant _parsePaletteVariant(Object? value) {
    if (value is String) {
      for (final variant in FlexSchemeVariant.values) {
        if (variant.name == value) return variant;
      }
    }
    return FlexSchemeVariant.tonalSpot;
  }

  static int _parseThemeColorValue(Object? value) {
    if (value is int && value >= 0) {
      if (value == 20) return 19;
      if (value > 20 && value < 256) return 0;
      return value;
    }
    return 0;
  }

  static String _parseCampusBindIp(Object? value) {
    if (value is! String) return '';
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final addr = InternetAddress.tryParse(trimmed);
    if (addr == null ||
        addr.type != InternetAddressType.IPv4 ||
        addr.isLoopback ||
        addr.isLinkLocal ||
        addr.address == '0.0.0.0') {
      return '';
    }
    return addr.address;
  }

  static FontSizePreference _parseFontSizePreference(Object? value) {
    for (final preference in FontSizePreference.values) {
      if (preference.name == value) return preference;
    }
    return FontSizePreference.medium;
  }

  static bool _parseBool(Object? value, bool fallback) {
    return value is bool ? value : fallback;
  }

  static Map<String, dynamic> _timeToJson(TimeOfDay time) {
    return <String, dynamic>{'hour': time.hour, 'minute': time.minute};
  }

  static TimeOfDay _parseTime(Object? value, TimeOfDay fallback) {
    if (value is Map) {
      final hour = value['hour'];
      final minute = value['minute'];
      if (hour is int && minute is int && _isValidTime(hour, minute)) {
        return TimeOfDay(hour: hour, minute: minute);
      }
      return fallback;
    }
    if (value is String) {
      final parts = value.split(':');
      if (parts.length == 2) {
        final hour = int.tryParse(parts[0]);
        final minute = int.tryParse(parts[1]);
        if (hour != null && minute != null && _isValidTime(hour, minute)) {
          return TimeOfDay(hour: hour, minute: minute);
        }
      }
    }
    return fallback;
  }

  static bool _isValidTime(int hour, int minute) {
    return hour >= 0 && hour < 24 && minute >= 0 && minute < 60;
  }
}

/// settings.json 持久化。路径策略与 [AccountScope] 一致：
/// - Windows：`%LOCALAPPDATA%\NEU Better` 优先；
/// - Android：原生 `context.filesDir/NEU Better` 优先（回退 `systemTemp.parent/files/NEU Better`）。
class AppSettingsStore {
  const AppSettingsStore({this.candidates});

  final List<File>? candidates;

  static const _fileName = 'settings.json';

  List<File> _scopedFor(String? account) =>
      candidates ?? AccountScope.scopedFiles(_fileName, account: account);

  Future<AppSettings> read() {
    if (candidates != null) {
      return _readFromFiles(candidates!);
    }
    return readForAccount(AccountScope.id);
  }

  /// Startup can read the saved account before the home page sets its scope.
  Future<AppSettings> readForAccount(String account) {
    if (candidates != null) {
      return _readFromFiles(candidates!);
    }
    final scope = AccountScope.normalize(account);
    final primary = AccountScope.scopedFiles(_fileName, account: scope);
    final search = <File>[
      ...primary,
      ...AccountScope.legacyFiles(_fileName),
      if (scope == 'guest') ...AccountScope.emptyScopeLegacyFiles(_fileName),
    ];
    return _readFromFiles(search, migrateTo: primary);
  }

  Future<AppSettings> _readFromFiles(
    Iterable<File> files, {
    List<File>? migrateTo,
  }) async {
    final seen = <String>{};
    for (final file in files) {
      final key = Platform.isWindows ? file.path.toLowerCase() : file.path;
      if (!seen.add(key)) continue;
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          final parsed = AppSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          if (migrateTo != null && migrateTo.isNotEmpty) {
            final primaryKey = Platform.isWindows
                ? migrateTo.first.path.toLowerCase()
                : migrateTo.first.path;
            if (key != primaryKey) {
              await _writeToFiles(parsed, migrateTo);
            }
          }
          return parsed;
        }
      } catch (error) {
        debugPrint('[settings] read failed at ${file.path}: $error');
      }
    }
    return const AppSettings();
  }

  Future<void> save(AppSettings settings) =>
      _writeToFiles(settings, _scopedFor(null));

  Future<void> saveForAccount(AppSettings settings, String account) =>
      _writeToFiles(settings, _scopedFor(account));

  Future<void> _writeToFiles(AppSettings settings, List<File> targets) async {
    final payload = jsonEncode(settings.toJson());
    Object? lastError;
    for (final file in targets) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        debugPrint('[settings] saved to ${file.path}');
        return;
      } catch (error) {
        lastError = error;
        debugPrint('[settings] save failed at ${file.path}: $error');
      }
    }
    if (lastError != null) {
      debugPrint('[settings] no writable path: $lastError');
    }
  }
}

/// 设置状态：修改即通知 UI，并异步写回 settings.json（串行写避免顺序错乱）。
class AppSettingsController extends ChangeNotifier {
  AppSettingsController({
    AppSettingsStore? store,
    AppSettings initial = const AppSettings(),
    Brightness? platformBrightness,
    String? initialAccount,
    bool initialLoaded = false,
  }) : _store = store ?? const AppSettingsStore(),
       _settings = initial,
       _platformBrightness =
           platformBrightness ??
           PlatformDispatcher.instance.platformBrightness,
       _account = AccountScope.normalize(initialAccount ?? AccountScope.id),
       _loaded = initialLoaded {
    _usesScopedStore = _store.runtimeType == AppSettingsStore;
    _loadedAccount = initialLoaded ? _account : null;
    _lastResolvedDark = isDarkNow;
  }

  final AppSettingsStore _store;
  late final bool _usesScopedStore;
  AppSettings _settings;
  Brightness _platformBrightness;
  late bool _lastResolvedDark;
  String _account;
  String? _loadedAccount;
  Future<void> _pendingSave = Future<void>.value();
  Future<void>? _inFlightLoad;
  bool _loaded;
  int _loadGeneration = 0;
  int _mutationVersion = 0;
  final Map<String, bool?> _pendingNotifySourceOps = <String, bool?>{};

  AppSettings get settings => _settings;
  bool get isLoaded => _loaded;
  String get account => _account;
  ThemePreference get themePreference => _settings.themePreference;
  bool get dynamicColor => _settings.dynamicColor;
  FlexSchemeVariant get paletteVariant => _settings.paletteVariant;
  int get themeColorValue => _settings.themeColorValue;
  AppFontPreference get fontPreference => _settings.fontPreference;
  ImportedAppFont? get importedFont => _settings.importedFont;
  FontSizePreference get fontSizePreference => _settings.fontSizePreference;
  bool get scheduledTheme => _settings.scheduledTheme;
  TimeOfDay get darkStart => _settings.darkStart;
  TimeOfDay get lightStart => _settings.lightStart;
  bool get minimizeOnClose => _settings.minimizeOnClose;
  bool get showTrayIcon => _settings.showTrayIcon;
  WeekStart get weekStart => _settings.weekStart;
  CampusScheduleMode get campusScheduleMode => _settings.campusScheduleMode;
  bool get timetableWeekView => _settings.timetableWeekView;
  bool get autoStart => _settings.autoStart;
  bool get autoUpdate => _settings.autoUpdate;
  bool get startMinimizedToTray => _settings.startMinimizedToTray;
  String get campusWifiSsid => _settings.campusWifiSsid;
  bool get campusAutoConnect => autoStart && _settings.campusAutoConnect;
  bool get campusAutoReconnect => _settings.campusAutoReconnect;
  bool get campusBackgroundKeepalive => _settings.campusBackgroundKeepalive;
  String get campusBindIp => _settings.campusBindIp;
  Brightness get platformBrightness => _platformBrightness;

  Map<String, bool> get notifySources => _settings.notifySources;

  /// 指定来源的系统通知是否开启（内置来源默认开、插件来源默认关）。
  bool notifyEnabled(String key) {
    return _settings.notifySources[key] ?? !key.startsWith('plugin:');
  }

  void setNotifyEnabled(String key, bool value) {
    if (notifyEnabled(key) == value) return;
    final next = Map<String, bool>.from(_settings.notifySources);
    next[key] = value;
    _settings = _settings.copyWith(notifySources: next);
    _commit();
  }

  /// 确保某来源在设置里有一项（插件安装后使用；默认关闭，避免新插件默认打扰）。
  void ensureNotifySource(String key, {bool enabled = false}) {
    if (_inFlightLoad != null) {
      _pendingNotifySourceOps.putIfAbsent(key, () => enabled);
      return;
    }
    if (_settings.notifySources.containsKey(key)) return;
    final next = Map<String, bool>.from(_settings.notifySources);
    next[key] = enabled;
    _settings = _settings.copyWith(notifySources: next);
    _commit();
  }

  /// 移除某来源（插件卸载后使用）。
  void removeNotifySource(String key) {
    if (_inFlightLoad != null) {
      _pendingNotifySourceOps[key] = null;
      return;
    }
    if (!_settings.notifySources.containsKey(key)) return;
    final next = Map<String, bool>.from(_settings.notifySources);
    next.remove(key);
    _settings = _settings.copyWith(notifySources: next);
    _commit();
  }

  /// 当前实际应使用的明暗状态（跟随系统 / 浅色 / 深色三选一）。
  bool get isDarkNow => isDarkNowAt(DateTime.now());

  bool isDarkNowAt(DateTime time) {
    return switch (_settings.themePreference) {
      ThemePreference.system => _platformBrightness == Brightness.dark,
      ThemePreference.light => false,
      ThemePreference.dark => true,
    };
  }

  /// 应用启动时加载持久化设置。重复调用安全。
  Future<void> load({String? account}) {
    final target = AccountScope.normalize(account ?? AccountScope.id);
    if (_loaded && _loadedAccount == target && _inFlightLoad == null) {
      return Future<void>.value();
    }
    if (_inFlightLoad != null && _account == target) {
      return _inFlightLoad!;
    }
    return _loadForAccount(target);
  }

  /// 已开启自启动时，每次启动都按当前 exe 路径重写一次 Run 项，
  /// 避免安装目录变化后仍指向旧路径。
  void syncStartupSideEffects() {
    if (_settings.autoStart &&
        Platform.isWindows &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(WindowsStartup.setEnabled(true));
    }
  }

  void setThemePreference(ThemePreference preference) {
    if (_settings.themePreference == preference) return;
    _settings = _settings.copyWith(themePreference: preference);
    _commit();
  }

  void setDynamicColor(bool value) {
    if (_settings.dynamicColor == value) return;
    _settings = _settings.copyWith(dynamicColor: value);
    _commit();
  }

  void setPaletteVariant(FlexSchemeVariant value) {
    if (_settings.paletteVariant == value) return;
    _settings = _settings.copyWith(paletteVariant: value);
    _commit();
  }

  void setThemeColorValue(int value) {
    if (value < 0 || _settings.themeColorValue == value) return;
    _settings = _settings.copyWith(themeColorValue: value);
    _commit();
  }

  void setFontPreference(AppFontPreference preference) {
    if (_settings.fontPreference == preference ||
        (preference == AppFontPreference.imported && importedFont == null)) {
      return;
    }
    _settings = _settings.copyWith(fontPreference: preference);
    _commit();
  }

  void setImportedFont(ImportedAppFont font) {
    _settings = _settings.copyWith(
      fontPreference: AppFontPreference.imported,
      importedFont: font,
    );
    _commit();
  }

  void setFontSizePreference(FontSizePreference preference) {
    if (_settings.fontSizePreference == preference) return;
    _settings = _settings.copyWith(fontSizePreference: preference);
    _commit();
  }

  void setScheduledTheme(bool value) {
    if (_settings.scheduledTheme == value) return;
    _settings = _settings.copyWith(scheduledTheme: value);
    _commit();
  }

  void setDarkStart(TimeOfDay time) {
    if (_settings.darkStart == time) return;
    _settings = _settings.copyWith(darkStart: time);
    _commit();
  }

  void setLightStart(TimeOfDay time) {
    if (_settings.lightStart == time) return;
    _settings = _settings.copyWith(lightStart: time);
    _commit();
  }

  void setMinimizeOnClose(bool value) {
    if (_settings.minimizeOnClose == value) return;
    _settings = _settings.copyWith(minimizeOnClose: value);
    _commit();
  }

  void setShowTrayIcon(bool value) {
    if (_settings.showTrayIcon == value) return;
    _settings = _settings.copyWith(showTrayIcon: value);
    _commit();
  }

  void setWeekStart(WeekStart value) {
    if (_settings.weekStart == value) return;
    _settings = _settings.copyWith(weekStart: value);
    _commit();
  }

  void setCampusScheduleMode(CampusScheduleMode value) {
    if (_settings.campusScheduleMode == value) return;
    _settings = _settings.copyWith(campusScheduleMode: value);
    _commit();
  }

  void setTimetableWeekView(bool value) {
    if (_settings.timetableWeekView == value) return;
    _settings = _settings.copyWith(timetableWeekView: value);
    _commit();
  }

  void setAutoStart(bool value) {
    if (_settings.autoStart == value) return;
    _settings = _settings.copyWith(autoStart: value);
    _commit();
    if (Platform.isWindows) {
      unawaited(WindowsStartup.setEnabled(value));
    }
  }

  void setAutoUpdate(bool value) {
    if (_settings.autoUpdate == value) return;
    _settings = _settings.copyWith(autoUpdate: value);
    _commit();
  }

  void setStartMinimizedToTray(bool value) {
    if (_settings.startMinimizedToTray == value) return;
    _settings = _settings.copyWith(startMinimizedToTray: value);
    _commit();
  }

  void setCampusWifiSsid(String value) {
    final ssid = value.trim();
    if (campusWifiSsid == ssid || !WindowsWifi.isValidSsid(ssid)) return;
    _settings = _settings.copyWith(campusWifiSsid: ssid);
    _commit();
  }

  void setCampusAutoConnect(bool value) {
    if (!autoStart || campusAutoConnect == value) return;
    _settings = _settings.copyWith(campusAutoConnect: value);
    _commit();
  }

  void setCampusAutoReconnect(bool value) {
    if (campusAutoReconnect == value) return;
    _settings = _settings.copyWith(campusAutoReconnect: value);
    _commit();
  }

  void setCampusBackgroundKeepalive(bool value) {
    if (value && (!campusAutoReconnect || !showTrayIcon)) return;
    if (campusBackgroundKeepalive == value) return;
    _settings = _settings.copyWith(campusBackgroundKeepalive: value);
    _commit();
  }

  void setCampusBindIp(String ip) {
    final normalized = AppSettings._parseCampusBindIp(ip);
    if (campusBindIp == normalized) return;
    _settings = _settings.copyWith(campusBindIp: normalized);
    _commit();
  }

  /// 账号切换后重新读取该账号的持久化设置。
  Future<void> reload({String? account, bool force = false}) {
    final target = AccountScope.normalize(account ?? AccountScope.id);
    if (!force &&
        _loaded &&
        _loadedAccount == target &&
        _inFlightLoad == null) {
      return Future<void>.value();
    }
    if (!force && _inFlightLoad != null && _account == target) {
      return _inFlightLoad!;
    }
    return _loadForAccount(target);
  }

  Future<void> _loadForAccount(String target) {
    if (_account != target) {
      _pendingNotifySourceOps.clear();
    }
    final gen = ++_loadGeneration;
    _account = target;
    final mutAtStart = _mutationVersion;
    final waitSave = _pendingSave;
    late final Future<void> future;
    future = () async {
      try {
        await waitSave;
        if (gen != _loadGeneration) return;
        final loaded = _usesScopedStore
            ? await _store.readForAccount(target)
            : await _store.read();
        if (gen != _loadGeneration) return;
        final pendingOps = Map<String, bool?>.from(_pendingNotifySourceOps);
        _pendingNotifySourceOps.clear();
        var pendingChanged = false;
        AppSettings applyPending(AppSettings base) {
          if (pendingOps.isEmpty) return base;
          final nextSources = Map<String, bool>.from(base.notifySources);
          for (final entry in pendingOps.entries) {
            final value = entry.value;
            if (value == null) {
              if (nextSources.remove(entry.key) != null) {
                pendingChanged = true;
              }
            } else if (!nextSources.containsKey(entry.key)) {
              nextSources[entry.key] = value;
              pendingChanged = true;
            }
          }
          return pendingChanged ? base.copyWith(notifySources: nextSources) : base;
        }

        if (_mutationVersion == mutAtStart) {
          _settings = applyPending(loaded);
          _loaded = true;
          _loadedAccount = target;
          _lastResolvedDark = isDarkNow;
          notifyListeners();
        } else {
          _settings = applyPending(_settings);
          _loaded = true;
          _loadedAccount = target;
        }
        if (pendingChanged) {
          _commit(bumpMutation: false);
        }
        syncStartupSideEffects();
      } finally {
        if (identical(_inFlightLoad, future)) {
          _inFlightLoad = null;
        }
      }
    }();
    _inFlightLoad = future;
    return future;
  }

  /// 系统亮度变化时由根组件调用。
  void updatePlatformBrightness(Brightness brightness) {
    if (_platformBrightness == brightness) return;
    _platformBrightness = brightness;
    _lastResolvedDark = isDarkNow;
    notifyListeners();
  }

  /// 每分钟由根组件调用：只有实际明暗状态变化时才通知重建。
  void refreshSchedule() {
    final resolved = isDarkNow;
    if (resolved == _lastResolvedDark) return;
    _lastResolvedDark = resolved;
    notifyListeners();
  }

  void _commit({bool bumpMutation = true}) {
    if (bumpMutation) _mutationVersion++;
    _lastResolvedDark = isDarkNow;
    notifyListeners();
    final snapshot = _settings;
    final targetAccount = _account;
    _pendingSave = _pendingSave
        .catchError((Object error, StackTrace stack) {
          debugPrint('[settings] previous save error ignored: $error');
        })
        .then((_) => _writeSnapshot(snapshot, targetAccount))
        .catchError((Object error, StackTrace stack) {
          debugPrint('[settings] save failed: $error');
        });
  }

  Future<void> _writeSnapshot(AppSettings snapshot, String targetAccount) {
    return _usesScopedStore
        ? _store.saveForAccount(snapshot, targetAccount)
        : _store.save(snapshot);
  }

  /// 等待所有排队中的写盘完成（测试 / 退出前可用）。
  Future<void> flush() => _pendingSave;
}

final appSettingsProvider = ChangeNotifierProvider<AppSettingsController>((
  ref,
) {
  final controller = AppSettingsController();
  unawaited(controller.load());
  return controller;
});
