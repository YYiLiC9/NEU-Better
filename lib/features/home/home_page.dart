import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../app/theme/app_motion.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/miuix_widgets.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/secondary_page_title.dart';
import '../../app/widgets/shared_axis_switcher.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/app_labels.dart';
import '../../core/plugins/plugin_icon_resolver.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/platform/windows_window.dart';
import '../../core/settings/app_settings.dart';
import '../../core/storage/account_scope.dart';
import '../auth/auth_controller.dart';
import '../dorm/campus_card_bill_cache.dart';
import '../dorm/campus_card_bills_page.dart';
import '../dorm/dorm_page.dart';
import '../dorm/electricity_alert.dart';
import '../../core/electricity/electricity_models.dart';
import '../../core/network/campus_card_client.dart';
import '../../core/network/ecard_bill_client.dart';
import '../../core/network/mail_client.dart';
import '../../core/plugins/campus_network_plugin.dart';
import '../../core/plugins/grades_plugin.dart';
import '../../core/plugins/shuttle_bus_plugin.dart';
import '../../core/models/grade_models.dart';
import '../../core/models/shuttle_bus_models.dart';
import '../../core/network/neu_service_session.dart';
import '../../core/network/shuttle_bus_client.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/plugins/plugin_placement_store.dart';
import '../../core/plugins/plugin_service.dart';
import '../dorm/electricity_service.dart';
import '../ecode/ecode_feed.dart';
import '../ecode/ecode_page.dart';
import '../../core/network/notification_client.dart';
import '../mail/mail_format.dart';
import '../mail/mail_feed.dart';
import '../mail/mail_cache.dart';
import '../mail/mail_page.dart';
import '../mail/mail_poll_state.dart';
import '../mail/mail_poller.dart';
import '../plugins/campus_network_format.dart';
import '../plugins/campus_network_page.dart';
import '../plugins/campus_network_provider.dart';
import '../notifications/notification_cache.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_dispatch.dart';
import '../notifications/notification_page.dart';
import '../notifications/notification_poller.dart';
import '../notifications/notification_store.dart';
import '../../core/models/news_models.dart';
import '../../core/network/news_client.dart';
import '../news/news_page.dart';
import '../news/news_store.dart';
import '../grades/grades_cache.dart';
import '../grades/grades_feed.dart';
import '../grades/grades_page.dart';
import '../shuttle_bus/shuttle_bus_cache.dart';
import '../shuttle_bus/shuttle_bus_page.dart';
import '../../core/network/ipgw_dashboard_client.dart';
import '../plugins/campus_network_dashboard_cache.dart';
import '../plugins/plugin_runtime_page.dart';
import '../settings/settings_page.dart';
import '../timetable/campus_schedule_resolver.dart';
import '../timetable/timetable_models.dart';
import '../timetable/timetable_page.dart';
import '../timetable/timetable_store.dart';
import '../timetable/timetable_sync.dart';
import '../timetable/timetable_widget_service.dart';
import '../timetable/timetable_schedule.dart';
import 'home_card_catalog.dart';
import 'home_card_layout.dart';
import 'home_layout_store.dart';
import '../../core/update/update_service.dart';
import 'widgets/campus_network_card.dart';
import 'widgets/grades_card.dart';
import 'widgets/home_card_surface.dart';
import 'widgets/home_feed_card.dart';
import 'widgets/news_card.dart';
import 'widgets/plugin_card.dart';
import 'widgets/shuttle_bus_card.dart';

part 'widgets/home_card_gallery.dart';
part 'widgets/home_chrome.dart';
part 'widgets/home_grid.dart';

/// 当前选中一级页（0 = 首页, 1 = 课表, 2 = e码通, 3 = 设置）。
/// 放在 ProviderScope 层：主题切换会重挂载根子树，重建后仍停留原页面。
final homeTabProvider = StateProvider<int>((ref) => 0);
final homePluginServiceProvider = Provider<PluginService>(
  (ref) => PluginService(appVersion: UpdateService.currentVersion),
);

enum _HomeSection {
  overview,
  dorm,
  gallery,
  mail,
  notifications,
  network,
  news,
  grades,
  shuttleBus,
  library,
}

/// 主题切换重建时保留首页二级页，以及图书馆的插件清单。
final _homeDestinationProvider =
    StateProvider<({_HomeSection section, PluginManifest? plugin})>(
      (ref) => (section: _HomeSection.overview, plugin: null),
    );

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key, required this.session});

  final AuthSession session;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _elecService = DormElectricityService();
  final _homeLayoutStore = const HomeLayoutStore();
  late final _pluginService = ref.read(homePluginServiceProvider);

  /// 已安装的远程插件（完整清单）与已安装版本登记。
  List<PluginManifest> _installedPlugins = const <PluginManifest>[];
  Map<String, String> _installedPluginVersions = const <String, String>{};

  /// 远程插件目录（卡片库「可选插件」列表）。
  List<PluginManifest> _catalogPlugins = const <PluginManifest>[];
  bool _catalogLoading = false;
  bool _catalogLoaded = false;
  String? _catalogError;

  /// 下载/安装进度（0..1）与失败标记，key 为插件 id。
  final Map<String, double> _downloadProgress = <String, double>{};
  final Set<String> _downloadFailed = <String>{};

  /// 0 = 首页, 1 = 课表, 2 = e码通, 3 = 设置。
  int get _tab => ref.watch(homeTabProvider);

  /// 首页卡片布局（顺序 + 尺寸），按账号持久化。
  List<HomeCardLayout> _homeCards = defaultHomeCards();
  bool _layoutLoaded = false;

  /// 插件外观（首页 / 侧栏，可同时）与侧栏顺序，按账号持久化。
  final _placementStore = PluginPlacementStore();
  Map<String, PluginAppearance> _appearances =
      const <String, PluginAppearance>{};
  List<String> _sidebarPluginIds = const <String>[];
  bool _sidebarDragging = false;
  Timer? _sidebarHintTimer;

  List<String> get _visibleSidebarIds => <String>[
    for (final id in _sidebarPluginIds)
      if (_sidebarMeta(id) != null) id,
  ];

  /// 侧栏当前打开的插件内容（null = 显示一级 IndexedStack）。
  String? _displayedPluginId;

  /// 是否允许「添加到侧栏」（仅 Windows 桌面）。
  bool get _allowSidebar =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// 安卓「设计模式」：长按进入后可拖动/删除/改尺寸；桌面无此状态。
  bool _designMode = false;

  final _statusPrefs = ValueNotifier<DormPrefs?>(null);
  String? _lastTrayTooltip;
  WindowsTrayCampusState? _lastTrayCampusState;

  /// 首页「余额中心」校园卡余额（best-effort 拉取，失败不影响首页）。
  final _campusCard = ValueNotifier<CampusCardReading?>(null);

  /// 首页「邮件」卡片展示用（best-effort 拉取，失败不影响首页）。
  final _mailSummary = ValueNotifier<(int, List<MailSummary>)>((0, const []));

  /// 首页「通知」卡片展示用（best-effort 拉取，失败不影响首页）。
  final _notifySummary = ValueNotifier<(int, List<AppNotification>)>((
    0,
    const [],
  ));
  NotificationPoller? _notifyPoller;
  bool _notifyPollerStarted = false;
  bool _endingSession = false;
  late final _notifications = NotificationClient.fromSession(widget.session);
  late final _notificationState = _loadNotificationState();
  late final MailFeed _mailFeed;
  EcodeFeed? _ecodeFeed;

  bool _isSessionActive() {
    if (!mounted || _endingSession) return false;
    final current = ref.read(authControllerProvider);
    return current is AuthAuthenticated &&
        current.session.studentId == widget.session.studentId &&
        current.session.createdAt == widget.session.createdAt;
  }

  Future<NotificationStore> _loadNotificationState() async {
    final store = NotificationStore(studentId: widget.session.studentId);
    await store.load();
    return store;
  }

  /// 新邮件轮询（App 进程存活时每 3 分钟一次，不做后台/被杀推送）。
  MailPoller? _mailPoller;

  /// 首页「新闻」卡片展示用（best-effort 拉取，失败不影响首页）。
  final _newsSummary = ValueNotifier<(int, List<NewsItem>)>((0, const []));

  /// 首页「成绩」卡片展示用（按账号缓存秒开，仅在插件启用时拉取）。
  final _gradesSummary = ValueNotifier<GradesSnapshot?>(null);
  bool _gradesLoading = false;
  late final GradesFeed _gradesFeed;

  /// 首页「校车」卡片展示用（按账号缓存秒开，仅在插件启用时拉取）。
  final _shuttleBusSummary = ValueNotifier<ShuttleBusSnapshot?>(null);
  bool _shuttleBusLoading = false;

  final _visitedTabs = <int>{0};

  /// 一级标签「淡入淡出」转场（Material 3 Fade Through）：旧页淡出→换页→新页
  /// 淡入并轻微放大。用独立 _displayedTab 驱动 IndexedStack，保证子页状态不丢。
  late final AnimationController _tabFade;
  late int _displayedTab;
  int? _pendingTab;

  @override
  void initState() {
    super.initState();
    _tabFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
    _displayedTab = ref.read(homeTabProvider);
    _visitedTabs.add(_displayedTab);
    // 所有用户数据（课表 / 修改 / 备注 / 寝室号）都按当前账号隔离存储。
    AccountScope.setAccount(widget.session.studentId);
    _mailFeed = MailFeed(
      widget.session,
      credentials: ref.read(credentialStoreProvider),
      isCurrent: _isSessionActive,
    );
    _gradesFeed = GradesFeed(
      widget.session,
      credentials: ref.read(credentialStoreProvider),
      timetableSnapshot: () => ref.read(timetableDataProvider),
      isCurrent: _isSessionActive,
    );
    gradesCacheChanged.addListener(_syncGradesFromCache);
    shuttleBusCacheChanged.addListener(_syncShuttleBusFromCache);
    WidgetsBinding.instance.addObserver(this);
    // 预热邮件本地缓存：首页卡片与邮件页可先用上次结果秒开。
    final account = widget.session.studentId;
    unawaited(
      MailCache.instance.loadFor(account).then((items) {
        if (_isSessionActive()) _showMailSummary(items);
      }),
    );
    final settingsReady = ref
        .read(appSettingsProvider.notifier)
        .reload(account: widget.session.studentId);
    final layout = _bootstrapPlugins(settingsReady: settingsReady);
    // 监听「点击用电提醒通知 → 打开寝室用电页」：先装 MethodChannel 回调，
    // 再查询冷启动时原生是否已有待处理请求。
    NotificationRouter.ensureHandlerInstalled();
    NotificationRouter.openDormSignal.addListener(_handleOpenDorm);
    NotificationRouter.openTabSignal.addListener(_handleOpenTab);
    NotificationRouter.openMailSignal.addListener(_handleOpenMail);
    unawaited(NotificationRouter.consumePending());
    if (Platform.isWindows) {
      WindowsWindow.addTrayActionListener(_handleWindowsTrayAction);
      ref.listenManual(
        campusNetworkControllerProvider,
        (_, _) => _syncWindowsTray(),
      );
    }
    _loadStatus();
    dormPrefsChanged.addListener(_loadStatus);
    campusCardBalanceChanged.addListener(_syncCampusCardFromCache);
    unawaited(
      CampusCardCache.instance.loadFor(account).then((reading) {
        if (_isSessionActive() && reading != null) {
          _campusCard.value = reading;
        }
      }),
    );
    unawaited(
      GradesCache.instance.loadFor(account).then((snapshot) {
        if (_isSessionActive() && snapshot != null) {
          _gradesSummary.value = snapshot;
        }
      }),
    );
    unawaited(
      ShuttleBusCache.instance.loadFor(account).then((snapshot) {
        if (_isSessionActive() && snapshot != null) {
          _shuttleBusSummary.value = snapshot;
        }
      }),
    );
    // 预热通知缓存：进入通知页时可同步命中内存缓存，冷启动也尽量首帧直出。
    unawaited(
      NotificationCache.instance.loadFor(account).then((snapshot) {
        if (_isSessionActive() && snapshot != null) {
          _showNotifySummary(
            [...snapshot.todos, ...snapshot.items],
            snapshot.noRead + snapshot.todoTotal,
          );
        }
      }),
    );
    unawaited(
      settingsReady.then((_) {
        if (!mounted) return;
        final settings = ref.read(appSettingsProvider);
        unawaited(
          WindowsWindow.setCloseBehavior(
            minimizeToTaskbar:
                settings.minimizeOnClose && settings.showTrayIcon,
          ),
        );
        _syncWindowsTray();
      }),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        settingsReady.then((_) {
          if (!_isSessionActive()) return;
          unawaited(_runDailyElectricityCheck());
          unawaited(_syncNotificationBackground());
          _syncMailPoller();
        }),
      );
      unawaited(_loadCampusCardSummary());
      unawaited(_loadMailSummary());
      unawaited(_loadNotifySummary());
      unawaited(
        layout.then((_) {
          if (!_isSessionActive()) return;
          if (_homeCards.any((card) => card.id == 'news')) {
            unawaited(_loadNewsSummary());
          }
          if (_homeCards.any((card) => card.id == gradesPluginId)) {
            unawaited(_loadGradesSummary());
          }
          if (_homeCards.any((card) => card.id == shuttleBusPluginId)) {
            unawaited(_loadShuttleBusSummary());
          }
        }),
      );
      unawaited(_startNotificationPoller());
      unawaited(_ensureTimetable());
      if (Platform.isAndroid &&
          !Platform.environment.containsKey('FLUTTER_TEST')) {
        final feed = _ecodeFeed ??= EcodeFeed(
          widget.session,
          credentials: ref.read(credentialStoreProvider),
        );
        unawaited(
          feed
              .fetch(preferCached: true)
              .then<void>((_) {}, onError: (Object _) {}),
        );
      }
      if (ref.read(_homeDestinationProvider).section == _HomeSection.gallery) {
        unawaited(_fetchCatalog());
      }
    });
  }

  /// 可见插件列表：在线目录 + 当前已下载插件。已下载插件无需等在线目录即可显示。
  List<PluginManifest> _catalogWithInstalled(List<PluginManifest> catalog) {
    final merged = <String, PluginManifest>{
      for (final plugin in catalog) plugin.id: plugin,
    };
    for (final plugin in _installedPlugins) {
      merged.putIfAbsent(plugin.id, () => plugin);
    }
    return merged.values.toList(growable: false);
  }

  /// 允许出现在首页的卡片 id：内置 + 已安装插件。
  Set<String> get _allowedCardIds => <String>{
    ...builtinHomeCardIds,
    for (final plugin in _installedPlugins) plugin.id,
  };

  Future<void> _bootstrapPlugins({required Future<void> settingsReady}) async {
    final placements = _placementStore.load();
    try {
      final installed = await _pluginService.readInstalledManifests();
      if (!_isSessionActive()) return;
      _installedPlugins = installed;
      _installedPluginVersions = _pluginService.registry.installed;
      await settingsReady;
      if (!_isSessionActive()) return;
      _syncPluginNotifySources(installed);
    } catch (error) {
      debugPrint('[plugins] load installed failed: $error');
    }
    final cards = await _homeLayoutStore.read(allowedIds: _allowedCardIds);
    await placements;
    if (!_isSessionActive()) return;
    await _applyPlacements(cards);
  }

  /// 读取插件外观，并与首页布局对齐：
  /// - 内置三项默认 home，远程已装默认 none（由 store 默认值给出）；
  /// - `home || sidebar` 保证首页有一张兜底卡；none 则移除卡片；
  /// - 侧栏成员 = sidebar==true 的插件，默认顺序为内置在前、远程按安装顺序。
  Future<void> _applyPlacements(List<HomeCardLayout> cards) async {
    final allowed = _allowedCardIds;
    final nextCards = <HomeCardLayout>[...cards];
    var layoutChanged = false;
    final recorded = _placementStore.appearances;
    for (final id in <String>{
      ...homeCardCatalog.map((e) => e.id),
      ..._installedPlugins.map((e) => e.id),
    }) {
      if (!allowed.contains(id)) continue;
      // 只有明确记录过外观的卡片才按记录校正首页布局。没有记录时以已保存
      // 的首页布局为准，避免手机端只写布局后重启又被默认外观覆盖。
      final appearance = recorded[id];
      if (appearance == null) continue;
      final hasCard = nextCards.any((card) => card.id == id);
      if (appearance.none && hasCard) {
        nextCards.removeWhere((card) => card.id == id);
        layoutChanged = true;
      } else if (!appearance.none && !hasCard) {
        nextCards.add(HomeCardLayout(id: id, size: HomeCardSize.s1x1));
        layoutChanged = true;
      }
    }
    // 旧版手机端在首页添加插件时只保存了 home_layout；非内置卡的默认外观
    // 是“不添加”，这里把仍在首页的远程插件补登记为仅首页，保持状态一致。
    final unrecordedHomeIds = <String>[
      for (final card in nextCards)
        if (allowed.contains(card.id) &&
            !recorded.containsKey(card.id) &&
            !defaultPluginAppearance(card.id).home)
          card.id,
    ];
    if (unrecordedHomeIds.isNotEmpty) {
      await _placementStore.recordHomeFor(unrecordedHomeIds);
    }
    if (!mounted) return;
    setState(() {
      _homeCards = nextCards;
      _layoutLoaded = true;
      _appearances = Map<String, PluginAppearance>.from(
        _placementStore.appearances,
      );
      _sidebarPluginIds = _computeSidebarIds();
    });
    if (layoutChanged) await _saveHomeLayout();
  }

  /// 有效外观：优先本次会话缓存，缺省回落到 store 默认。
  PluginAppearance _appearanceOf(String id) =>
      _appearances[id] ?? _placementStore.appearanceOf(id);

  /// 计算侧栏插件顺序。
  /// 默认：内置固定 [dorm, notify, mail]，再远程按安装顺序；
  /// 用户拖动过后使用持久化的自定义顺序，新增项追加末尾。
  List<String> _computeSidebarIds() {
    final allowed = _allowedCardIds;
    final candidates = <String>[
      for (final id in <String>[
        ...kDefaultHomePluginIds,
        ..._installedPlugins.map((e) => e.id),
      ])
        if (allowed.contains(id) && _appearanceOf(id).sidebar) id,
    ];
    final unique = <String>[];
    for (final id in candidates) {
      if (!unique.contains(id)) unique.add(id);
    }
    if (!_placementStore.sidebarCustomOrder) return unique;
    final custom = <String>[
      for (final id in _placementStore.sidebarIds)
        if (unique.contains(id)) id,
    ];
    for (final id in unique) {
      if (!custom.contains(id)) custom.add(id);
    }
    return custom;
  }

  /// 让「设置 → 通知」里为每个已安装插件出现一个通知开关（默认关）。
  void _syncPluginNotifySources(Iterable<PluginManifest> plugins) {
    final controller = ref.read(appSettingsProvider.notifier);
    for (final plugin in plugins) {
      controller.ensureNotifySource('plugin:${plugin.id}');
    }
  }

  Future<void> _fetchCatalog({bool force = false}) async {
    if (!mounted || _catalogLoading || (_catalogLoaded && !force)) return;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    try {
      final catalog = await _pluginService.fetchCatalog(force: force);
      if (!mounted) return;
      setState(() {
        _catalogPlugins = catalog.plugins;
        _catalogLoaded = true;
        _catalogLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _catalogError = error.toString();
        _catalogLoading = false;
      });
    }
  }

  Future<void> _refreshCatalog() async {
    await _fetchCatalog(force: true);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (_catalogError == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('插件列表已更新')));
    } else {
      messenger?.showSnackBar(
        const SnackBar(content: Text('无法获取在线插件目录，请检查网络后重试')),
      );
    }
  }

  /// 下载/安装（或更新）远程插件。用分步进度反馈写入过程。
  Future<void> _downloadPlugin(PluginManifest manifest) async {
    if (!manifest.isEnabled) return;
    setState(() {
      _downloadProgress[manifest.id] = 0.05;
      _downloadFailed.remove(manifest.id);
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (mounted) setState(() => _downloadProgress[manifest.id] = 0.4);
      await _pluginService.install(manifest);
      if (mounted) setState(() => _downloadProgress[manifest.id] = 0.9);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final installed = await _pluginService.readInstalledManifests();
      final versions = _pluginService.registry.installed;
      if (!mounted) return;
      setState(() {
        _downloadProgress.remove(manifest.id);
        _installedPlugins = installed;
        _installedPluginVersions = versions;
      });
      ref
          .read(appSettingsProvider.notifier)
          .ensureNotifySource('plugin:${manifest.id}');
      // Windows：下载完成默认「不添加」，由用户在插件库显式选择首页/侧栏。
      if (_allowSidebar) {
        await _placementStore.setAppearance(
          manifest.id,
          const PluginAppearance(),
        );
        if (!mounted) return;
        setState(() {
          _appearances = Map<String, PluginAppearance>.from(
            _placementStore.appearances,
          );
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloadProgress.remove(manifest.id);
        _downloadFailed.add(manifest.id);
      });
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('安装失败：$error')));
    }
  }

  /// 卸载插件：删插件文件 + registry 登记 + 首页卡片。
  Future<void> _uninstallPlugin(String id) async {
    try {
      await _pluginService.uninstall(id);
      final installed = await _pluginService.readInstalledManifests();
      final versions = _pluginService.registry.installed;
      if (!mounted) return;
      setState(() {
        _installedPlugins = installed;
        _installedPluginVersions = versions;
        _downloadProgress.remove(id);
        _downloadFailed.remove(id);
        _homeCards = <HomeCardLayout>[
          for (final card in _homeCards)
            if (card.id != id) card,
        ];
        _appearances = <String, PluginAppearance>{
          for (final entry in _appearances.entries)
            if (entry.key != id) entry.key: entry.value,
        };
        _sidebarPluginIds = <String>[
          for (final existing in _sidebarPluginIds)
            if (existing != id) existing,
        ];
        if (_displayedPluginId == id) _displayedPluginId = null;
      });
      await _placementStore.remove(id);
      if (id == gradesPluginId) {
        _gradesSummary.value = null;
        unawaited(GradesCache.instance.clear(widget.session.studentId));
      }
      if (id == shuttleBusPluginId) {
        _shuttleBusSummary.value = null;
        ShuttleBusClient.clearSessionCache(widget.session.studentId);
        unawaited(ShuttleBusCache.instance.clear(widget.session.studentId));
      }
      ref.read(appSettingsProvider.notifier).removeNotifySource('plugin:$id');
      await _saveHomeLayout();
    } catch (error) {
      debugPrint('[plugins] uninstall failed: $error');
    }
  }

  void _openPlugin(PluginManifest manifest) {
    if (_visibleSidebarIds.contains(manifest.id)) {
      _openSidebarPlugin(manifest.id);
      return;
    }
    switch (manifest.id) {
      case campusNetworkPluginId:
        _showHomeSection(_HomeSection.network);
        return;
      case gradesPluginId:
        _showHomeSection(_HomeSection.grades);
        return;
      case shuttleBusPluginId:
        _showHomeSection(_HomeSection.shuttleBus);
        return;
      case 'library':
        _showHomeSection(_HomeSection.library, plugin: manifest);
        return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PluginRuntimePage(manifest: manifest, session: widget.session),
      ),
    );
  }

  Future<void> _saveHomeLayout() async {
    await _homeLayoutStore.save(_homeCards);
  }

  void _enterDesign() {
    if (!_designMode) setState(() => _designMode = true);
  }

  void _exitDesign() {
    if (_designMode) setState(() => _designMode = false);
  }

  void _addCard(String id) {
    if (_homeCards.any((card) => card.id == id)) return;
    final appearance = _appearanceOf(id).copyWith(home: true);
    unawaited(_placementStore.setAppearance(id, appearance));
    setState(() {
      _homeCards = <HomeCardLayout>[
        ..._homeCards,
        HomeCardLayout(id: id, size: HomeCardSize.s1x1),
      ];
      _appearances = Map<String, PluginAppearance>.from(
        _placementStore.appearances,
      );
    });
    unawaited(_saveHomeLayout());
    if (id == gradesPluginId) unawaited(_loadGradesSummary());
    if (id == shuttleBusPluginId) unawaited(_loadShuttleBusSummary());
  }

  void _deleteCard(String id) {
    if (!_homeCards.any((card) => card.id == id)) return;
    final appearance = _appearanceOf(id);
    final nextAppearance = PluginAppearance(
      home: false,
      sidebar: _allowSidebar && appearance.sidebar,
    );
    unawaited(_placementStore.setAppearance(id, nextAppearance));
    setState(() {
      _homeCards = <HomeCardLayout>[
        for (final card in _homeCards)
          if (card.id != id) card,
      ];
      _appearances = Map<String, PluginAppearance>.from(
        _placementStore.appearances,
      );
    });
    unawaited(_saveHomeLayout());
  }

  void _setSize(String id, HomeCardSize size) {
    setState(() {
      _homeCards = <HomeCardLayout>[
        for (final card in _homeCards)
          card.id == id ? card.copyWith(size: size) : card,
      ];
    });
    unawaited(_saveHomeLayout());
  }

  void _reorder(List<String> order, String movedId) {
    final byId = <String, HomeCardLayout>{
      for (final card in _homeCards) card.id: card,
    };
    final next = <HomeCardLayout>[
      for (final id in order)
        if (byId[id] != null)
          id == movedId ? byId[id]!.withoutPosition() : byId[id]!,
    ];
    setState(() => _homeCards = next);
    unawaited(_saveHomeLayout());
  }

  void _placeCard(String id, int row, int col) {
    final index = _homeCards.indexWhere((card) => card.id == id);
    if (index < 0 || row < 0 || col < 0) return;
    final next = _homeCards[index].withPosition(row, col);
    if (next == _homeCards[index]) return;
    setState(() {
      _homeCards = <HomeCardLayout>[
        for (var i = 0; i < _homeCards.length; i++)
          i == index ? next : _homeCards[i],
      ];
    });
    unawaited(_saveHomeLayout());
  }

  /// 侧栏点击插件：把内容区切换为该插件（复用一级淡入过渡）。
  void _openSidebarPlugin(String id) {
    if (_displayedPluginId == id) return;
    setState(() => _displayedPluginId = id);
    _tabFade.value = 0.0;
    unawaited(
      _tabFade.animateTo(
        1.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// 首页卡片点击：若该功能也在侧栏中，则从侧栏进入（侧栏同步高亮）；
  /// 否则走各自的内嵌二级页。
  void _openCardFeature(String id, VoidCallback fallback) {
    if (_visibleSidebarIds.contains(id)) {
      _openSidebarPlugin(id);
    } else {
      fallback();
    }
  }

  /// 从侧栏插件内容返回：回到首页根（并清除侧栏选中）。
  void _returnFromSidebarPlugin() => _goToTab(0);

  /// 侧栏内容区渲染：内置（余额/通知/邮件）与远程插件各自打开内嵌页。
  Widget _buildPluginContent(String id) {
    switch (id) {
      case 'dorm':
        return _HomeDormDetail(onBack: _returnFromSidebarPlugin);
      case 'notify':
        return NotificationPage(
          session: widget.session,
          client: _notifications,
          localState: _notificationState,
          isCurrent: _isSessionActive,
          onBack: _returnFromSidebarPlugin,
        );
      case 'mail':
        return MailPage(
          session: widget.session,
          feed: _mailFeed,
          onBack: _returnFromSidebarPlugin,
        );
      case campusNetworkPluginId:
        return CampusNetworkPage(
          onBack: _returnFromSidebarPlugin,
          visible: true,
        );
      case gradesPluginId:
        return GradesPage(
          session: widget.session,
          feed: _gradesFeed,
          onBack: _returnFromSidebarPlugin,
        );
      case shuttleBusPluginId:
        return ShuttleBusPage(
          session: widget.session,
          onBack: _returnFromSidebarPlugin,
          onOpenEcode: (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              ? () {
                  _returnFromSidebarPlugin();
                  _selectTab(2);
                }
              : null,
        );
      case 'news':
        return NewsPage(onBack: _returnFromSidebarPlugin);
    }
    for (final plugin in _installedPlugins) {
      if (plugin.id == id) {
        return PluginRuntimePage(
          manifest: plugin,
          session: widget.session,
          onBack: _returnFromSidebarPlugin,
        );
      }
    }
    return const SizedBox.shrink();
  }

  void _startSidebarHint() {
    _sidebarHintTimer?.cancel();
    _sidebarHintTimer = Timer(const Duration(milliseconds: 260), () {
      if (mounted && !_sidebarDragging) {
        setState(() => _sidebarDragging = true);
      }
    });
  }

  void _cancelSidebarHint() {
    _sidebarHintTimer?.cancel();
    _sidebarHintTimer = null;
    if (mounted && _sidebarDragging) {
      setState(() => _sidebarDragging = false);
    }
  }

  /// 侧栏拖动排序：移动 id 后写入自定义顺序并持久化。
  /// 使用 [onReorderItem]（newIndex 已按移除后的列表调整）。
  void _reorderSidebarItems(int oldIndex, int newIndex) {
    final visible = _visibleSidebarIds;
    if (oldIndex < 0 || oldIndex >= visible.length) return;
    final moved = visible.removeAt(oldIndex);
    visible.insert(newIndex.clamp(0, visible.length), moved);
    final hidden = <String>[
      for (final id in _sidebarPluginIds)
        if (!visible.contains(id)) id,
    ];
    final next = <String>[...visible, ...hidden];
    setState(() {
      _sidebarPluginIds = next;
      _sidebarDragging = false;
    });
    unawaited(_placementStore.reorderSidebar(next));
  }

  /// 设置插件外观，并同步首页布局 / 侧栏 / 持久化。
  Future<void> _setPluginAppearance(
    String id,
    PluginAppearance appearance,
  ) async {
    await _placementStore.setAppearance(id, appearance);
    var cards = <HomeCardLayout>[..._homeCards];
    if (appearance.none) {
      cards = <HomeCardLayout>[
        for (final card in cards)
          if (card.id != id) card,
      ];
    } else if (!cards.any((card) => card.id == id)) {
      cards.add(HomeCardLayout(id: id, size: HomeCardSize.s1x1));
    }
    if (!mounted) return;
    setState(() {
      _homeCards = cards;
      _appearances = Map<String, PluginAppearance>.from(
        _placementStore.appearances,
      );
      _sidebarPluginIds = _computeSidebarIds();
      if (appearance.none && _displayedPluginId == id) {
        _displayedPluginId = null;
      }
    });
    if (id == 'news' && !appearance.none) unawaited(_loadNewsSummary());
    if (id == gradesPluginId && !appearance.none) {
      unawaited(_loadGradesSummary());
    }
    if (id == shuttleBusPluginId && !appearance.none) {
      unawaited(_loadShuttleBusSummary());
    }
    await _saveHomeLayout();
  }

  Future<void> _ensureTimetable() async {
    // 测试环境不联网同步（无校园网、且会悬挂网络等待）。
    try {
      final account = widget.session.studentId;
      if (!_isSessionActive()) return;
      final owner = AccountScope.scopedName('timetable', account: account);
      final previousOwner = ref.read(timetableAccountProvider);
      if (previousOwner != owner) {
        ref.read(timetableOverlayProvider.notifier).state = null;
        ref.read(timetableAccountProvider.notifier).state = owner;
        if (previousOwner != null) {
          ref.read(timetableDataProvider.notifier).state = null;
        }
      }
      final snapshot = ref.read(timetableDataProvider);
      final cached =
          snapshot ?? await const TimetableStore().read(account: account);
      if (!_isSessionActive()) return;
      if (cached != null && ref.read(timetableDataProvider) == null) {
        ref.read(timetableDataProvider.notifier).state = cached;
        unawaited(
          TimetableWidgetService.syncOfficial(cached, account: account),
        );
      }
      if (Platform.environment.containsKey('FLUTTER_TEST')) return;
      final cacheEmpty = cached == null || cached.sessions.isEmpty;
      final sinceLogin = DateTime.now().difference(widget.session.createdAt);
      final justLoggedIn =
          !sinceLogin.isNegative && sinceLogin < const Duration(minutes: 3);
      // 旧版用周一反推第 1 周起点，周日会整体提前一周；周一缓存视为旧数据，
      // 触发一次后台重同步以自愈，新结果固定为周日，不会反复触发。
      final legacyMondayStart =
          cached?.termStartDate?.weekday == DateTime.monday;
      if (cacheEmpty || justLoggedIn || legacyMondayStart) {
        await _autoSyncTimetable();
      }
    } catch (error) {
      debugPrint('[timetable] ensure failed: $error');
    }
  }

  Future<void> _autoSyncTimetable() async {
    final data = await TimetableSyncService.syncWithSession(widget.session);
    if (data != null && _isSessionActive()) {
      // 同步到的最新课表（含考试）写入共享 Provider，主题切换重挂载时可直接恢复。
      ref.read(timetableDataProvider.notifier).state = data;
      debugPrint('[timetable] auto synced ${data.sessions.length} sessions');
    }
  }

  @override
  void dispose() {
    NotificationRouter.openDormSignal.removeListener(_handleOpenDorm);
    NotificationRouter.openTabSignal.removeListener(_handleOpenTab);
    NotificationRouter.openMailSignal.removeListener(_handleOpenMail);
    if (Platform.isWindows) {
      WindowsWindow.removeTrayActionListener(_handleWindowsTrayAction);
    }
    WidgetsBinding.instance.removeObserver(this);
    dormPrefsChanged.removeListener(_loadStatus);
    campusCardBalanceChanged.removeListener(_syncCampusCardFromCache);
    gradesCacheChanged.removeListener(_syncGradesFromCache);
    shuttleBusCacheChanged.removeListener(_syncShuttleBusFromCache);
    _notifyPoller?.stop();
    _mailPoller?.stop();
    _mailFeed.dispose();
    _notifications.close();
    _ecodeFeed?.dispose();
    _sidebarHintTimer?.cancel();
    _statusPrefs.dispose();
    _campusCard.dispose();
    _mailSummary.dispose();
    _notifySummary.dispose();
    _newsSummary.dispose();
    _gradesSummary.dispose();
    _shuttleBusSummary.dispose();
    _tabFade.dispose();
    super.dispose();
  }

  /// 应用回到前台时补一次邮件检查（≥30s 节流，避免频繁切页重复拉取）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) return;
    final poller = _mailPoller;
    if (poller == null) return;
    final last = poller.state.lastCheckAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    unawaited(poller.checkOnce());
    unawaited(_loadMailSummary());
  }

  /// 收到桌面小部件点击请求：切到「课表」一级页。
  void _handleOpenTab() {
    if (!mounted) return;
    final tab = NotificationRouter.requestedTab;
    debugPrint('[notify] openTab -> $tab');
    _selectTab(tab);
  }

  /// 收到通知点击请求：切到「首页 · 寝室用电」二级页。
  void _handleOpenDorm() {
    if (!mounted) return;
    debugPrint('[notify] openDorm -> home dorm detail');
    _openDormDetail();
  }

  /// 收到新邮件通知点击请求：切到「首页 · 邮件」二级页。
  void _handleOpenMail() {
    if (!mounted) return;
    NotificationRouter.requestedOpenMail = false;
    debugPrint('[notify] openMail -> home mail section');
    _openMail();
  }

  /// 打开邮件二级页（保留底部导航，不破坏内嵌 onBack 与详情逻辑）。
  void _openMail() {
    _goToTab(0, keepHomeSection: true);
    _showHomeSection(_HomeSection.mail);
  }

  Future<void> _loadStatus() async {
    final prefs = await _elecService.loadPrefs();
    if (!mounted) return;
    _statusPrefs.value = prefs;
    final reading = prefs.lastReading;
    ref.read(dormCampusHintProvider.notifier).state = detectCampusFromDorm(
      roomInfo: reading?.roomInfo,
      roomCode: prefs.roomCode,
    );
    _syncWindowsTray();
  }

  void _syncWindowsTray() {
    if (!mounted || _endingSession || !Platform.isWindows) return;
    final network = ref.read(campusNetworkControllerProvider);
    final reading = _statusPrefs.value?.lastReading;
    final tooltip = buildWindowsTrayTooltip(
      dormRemain: reading?.rawRemain,
      campusOnline: network.gatewayOnline,
      campusTraffic: formatCampusTraffic(network.sumBytes),
      campusStatusLabel: network.statusLabel,
      campusKeepalive: network.backgroundKeepaliveEnabled,
    );
    if (tooltip != _lastTrayTooltip) {
      _lastTrayTooltip = tooltip;
      unawaited(WindowsWindow.setTrayTooltip(tooltip));
    }
    final state = WindowsTrayCampusState(
      visible: network.supported,
      statusLabel: '校园网：${network.statusLabel}',
      canLogin: network.canLogin,
      canLogout: network.canLogout,
      busy: network.busy || network.refreshing,
    );
    if (state != _lastTrayCampusState) {
      _lastTrayCampusState = state;
      unawaited(WindowsWindow.setTrayCampusNetworkState(state));
    }
  }

  void _openCampusNetwork() {
    if (_allowSidebar && _visibleSidebarIds.contains(campusNetworkPluginId)) {
      _openSidebarPlugin(campusNetworkPluginId);
      return;
    }
    _goToTab(0, keepHomeSection: true);
    _showHomeSection(_HomeSection.network);
  }

  void _handleWindowsTrayAction(String action) {
    if (!mounted || _endingSession || !Platform.isWindows) return;
    final network = ref.read(campusNetworkControllerProvider);
    switch (action) {
      case 'campus_login':
        unawaited(network.loginGateway());
      case 'campus_logout':
        if (network.isDifferentAccountOnline) {
          unawaited(WindowsWindow.setWindowVisible(true));
          _openCampusNetwork();
        } else {
          unawaited(network.logoutGateway());
        }
      case 'campus_refresh':
        unawaited(network.refresh());
      case 'campus_open':
        _openCampusNetwork();
    }
  }

  /// 每日一次：打开软件时若今天还没查过电量就查一次；
  /// 结果低于提醒线时弹窗 + Windows 通知。
  Future<void> _runDailyElectricityCheck() async {
    final reading = await _elecService.dailyCheck(session: widget.session);
    if (!mounted || reading == null) return;
    final prefs = await _elecService.loadPrefs();
    if (!DormElectricityService.isLow(reading, prefs.alertThreshold)) return;
    if (!mounted) return;
    // 设置 → 通知：用电提醒总开关（关闭后不再弹系统/应用内提醒）。
    if (!ref.read(appSettingsProvider.notifier).notifyEnabled('dorm')) return;
    await DormAlertPresenter.present(
      context,
      reading: reading,
      prefs: prefs,
      onView: _openDormDetail,
    );
  }

  final GlobalKey _dormCardKey = GlobalKey();

  void _showHomeSection(_HomeSection section, {PluginManifest? plugin}) {
    // 插件库默认读取本地缓存/随包清单，只有用户点刷新按钮才在线联网。
    if (section == _HomeSection.gallery) {
      unawaited(_fetchCatalog());
    }
    ref.read(_homeDestinationProvider.notifier).state = (
      section: section,
      plugin: plugin,
    );
  }

  void _returnHome() => _showHomeSection(_HomeSection.overview);

  /// 打开「首页 · 余额中心」二级页。
  void _openDormDetail() {
    _goToTab(0, keepHomeSection: true);
    _showHomeSection(_HomeSection.dorm);
  }

  /// 一级标签切换的唯一入口：同步 homeTabProvider 与 _displayedTab，并清理
  /// 当前侧栏插件内容，避免「点首页却仍显示课表 / 插件」的不一致。
  void _goToTab(int target, {bool keepHomeSection = false}) {
    final hadPlugin = _displayedPluginId != null;
    if (hadPlugin) {
      setState(() => _displayedPluginId = null);
    }
    ref.read(homeTabProvider.notifier).state = target;
    if (hadPlugin && target == _displayedTab) {
      // 当前 IndexedStack 已停在目标 tab，只是被插件内容盖住：做一次
      // 单段淡入切换到该 tab，不重复触发 _animateToTab 的排队逻辑。
      _tabFade.value = 0.0;
      unawaited(
        _tabFade.animateTo(
          1.0,
          duration: AppMotion.medium2,
          curve: AppMotion.emphasizedDecelerate,
        ),
      );
    } else {
      unawaited(_animateToTab(target));
    }
    if (target == 0 && !keepHomeSection) {
      _returnHome();
    }
  }

  /// 一级标签切换，并实现「首页」标签的返回语义：
  /// 从别的标签点「首页」→ 回到上次的二级页；已在首页根再点「首页」→ 回根。
  void _selectTab(int value) {
    if (value == 0) {
      final onHomeRoot =
          _tab == 0 && _displayedTab == 0 && _displayedPluginId == null;
      _goToTab(0, keepHomeSection: !onHomeRoot);
      return;
    }
    _goToTab(value);
  }

  /// 系统返回（侧滑/返回键）在二级界面时先回一级根，而不是退出应用。
  /// 优先退出设计模式，其次把首页 section 复位到根卡片。
  void _handleSystemBack() {
    if (_designMode) {
      setState(() => _designMode = false);
      return;
    }
    if (_displayedPluginId != null) {
      setState(() => _displayedPluginId = null);
      _tabFade.value = 0.0;
      unawaited(
        _tabFade.animateTo(
          1.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
      return;
    }
    _returnHome();
  }

  /// 主标签切换：直接换到目标页，再整体淡入 + 0.96→1 轻放大（220ms）。
  /// 不做「先淡出到全黑再进」的两段式，避免出现卡顿/闪白。
  Future<void> _animateToTab(int target) async {
    _pendingTab = target;
    if (_tabFade.isAnimating) return;
    while (_pendingTab != null) {
      final next = _pendingTab!;
      _pendingTab = null;
      if (next == _displayedTab) continue;
      setState(() {
        _displayedTab = next;
        _visitedTabs.add(next);
      });
      _tabFade.value = 0.0;
      await _tabFade.animateTo(
        1.0,
        duration: AppMotion.medium2,
        curve: AppMotion.emphasizedDecelerate,
      );
      if (!mounted) return;
    }
  }

  Widget _wrapTabFade(Widget child) => FadeTransition(
    opacity: CurvedAnimation(
      parent: _tabFade,
      curve: AppMotion.emphasizedDecelerate,
    ),
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.96, end: 1.0).animate(
        CurvedAnimation(
          parent: _tabFade,
          curve: AppMotion.emphasizedDecelerate,
        ),
      ),
      child: child,
    ),
  );

  /// 宽窗口（桌面/平板）用左侧栏；窄窗口（手机）用底部导航。
  /// 断点按「可用窗口宽度」判断，而非硬件平台或屏幕方向
  /// （见 flutter-build-responsive-layout skill）。
  static const double _wideLayoutMinWidth = 760;

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= _wideLayoutMinWidth;
    // 主题切换时让 HomePage 及其 IndexedStack 子页面一起重建。
    ref.watch(appSettingsProvider.select((settings) => settings.isDarkNow));
    final activeCampus = ref.watch(activeCampusScheduleProvider);
    PeriodTimes.setActiveCampus(activeCampus);
    ref.listen<CampusSchedule>(activeCampusScheduleProvider, (previous, next) {
      PeriodTimes.setActiveCampus(next);
      if (Platform.isAndroid && previous != null && previous != next) {
        final data = ref.read(timetableDataProvider);
        if (data != null) {
          unawaited(
            TimetableWidgetService.syncOfficial(
              data,
              account: widget.session.studentId,
              campus: next,
            ),
          );
        }
      }
    });
    ref.listen<AppSettingsController>(appSettingsProvider, (previous, next) {
      unawaited(
        WindowsWindow.setCloseBehavior(
          minimizeToTaskbar: next.minimizeOnClose && next.showTrayIcon,
        ),
      );
      // 通知开关变化时同步启停邮件轮询（关闭后不再 fetch/通知）。
      _syncMailPoller();
    });
    ref.listen<int>(homeTabProvider, (previous, next) {
      unawaited(_animateToTab(next));
    });
    final homeSection = _homeDestinationProvider.select(
      (value) => value.section,
    );
    ref.listen(homeSection, (previous, _) {
      switch (previous) {
        case _HomeSection.mail:
          unawaited(_loadMailSummary());
        case _HomeSection.notifications:
          unawaited(_loadNotifySummary());
        case _HomeSection.news:
          unawaited(_loadNewsSummary());
        case _HomeSection.grades:
          _syncGradesFromCache();
        default:
          break;
      }
    });
    final atHomeRoot =
        ref.watch(homeSection) == _HomeSection.overview && !_designMode;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlayStyle = AppColors.isDesktop
        ? SystemUiOverlayStyle(
            statusBarColor: AppColors.canvas,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: AppColors.surface,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          )
        : AppTheme.edgeToEdgeOverlayStyle(isDark: isDark);
    return PopScope(
      canPop: atHomeRoot,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: Scaffold(
          backgroundColor: AppColors.canvas,
          body: SafeArea(
            bottom: isWide,
            child: isWide
                ? Column(
                    children: [
                      Expanded(child: _buildDesktop(context)),
                      _buildStatusBar(context),
                    ],
                  )
                : showWindowsTitleBar
                ? Column(
                    children: [
                      const WindowsTitleBar(),
                      Expanded(child: _buildMobile(context)),
                    ],
                  )
                : _buildMobile(context),
          ),
          bottomNavigationBar: isWide ? null : _buildMobileNav(context),
        ),
      ),
    );
  }

  /// 手机端布局：底部导航（首页 / 课表 / e码通 / 设置），设置以内嵌页呈现。
  Widget _buildMobile(BuildContext context) {
    return _wrapTabFade(
      IndexedStack(
        key: const ValueKey('home-tab-stack-mobile'),
        index: _displayedTab,
        children: [
          _buildHomeTab(),
          _visitedTabs.contains(1)
              ? TimetablePage(
                  compact: true,
                  mobile: true,
                  visible: _displayedTab == 1,
                  account: widget.session.studentId,
                )
              : const SizedBox.shrink(),
          _visitedTabs.contains(2) ? _buildEcode() : const SizedBox.shrink(),
          _visitedTabs.contains(3)
              ? MobileSettingsPage(onLogout: _logout)
              : const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _buildEcode() => EcodePage(
    session: widget.session,
    active: _displayedTab == 2 && _displayedPluginId == null,
    feed: _ecodeFeed ??= EcodeFeed(
      widget.session,
      credentials: ref.read(credentialStoreProvider),
    ),
  );

  /// 底部导航栏：移动端遵循 HyperOS / MIUIX 极简底栏。
  Widget _buildMobileNav(BuildContext context) {
    if (!AppColors.isDesktop) {
      return MiuixBottomNavBar(
        selectedIndex: _tab,
        onDestinationSelected: _selectTab,
        destinations: const [
          MiuixBottomNavDestination(
            icon: Icons.home_outlined,
            selectedIcon: Icons.home_rounded,
            label: '首页',
          ),
          MiuixBottomNavDestination(
            icon: Icons.calendar_month_outlined,
            selectedIcon: Icons.calendar_month_rounded,
            label: '课表',
          ),
          MiuixBottomNavDestination(
            icon: Icons.qr_code_2_outlined,
            selectedIcon: Icons.qr_code_2_rounded,
            label: 'e码通',
          ),
          MiuixBottomNavDestination(
            icon: Icons.settings_outlined,
            selectedIcon: Icons.settings_rounded,
            label: '设置',
          ),
        ],
      );
    }
    const items = <(IconData, IconData, String)>[
      (Icons.home_outlined, Icons.home_rounded, '首页'),
      (Icons.calendar_month_outlined, Icons.calendar_month, '课表'),
      (Icons.qr_code_2_outlined, Icons.qr_code_2, 'e码通'),
      (Icons.settings_outlined, Icons.settings, '设置'),
    ];
    // 底部系统手势条（小白条）安全区：图标行下方补足系统手势高度，
    // 背景与上分隔线覆盖整块（含底部内边距），总高 = 62 + bottomInset。
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: _tab == i,
                  label: items[i].$3,
                  child: InkWell(
                    onTap: () => _selectTab(i),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          width: 38,
                          height: 26,
                          decoration: BoxDecoration(
                            color: _tab == i
                                ? AppColors.blueWash
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            _tab == i ? items[i].$2 : items[i].$1,
                            size: 21,
                            color: _tab == i
                                ? AppColors.campusBlue
                                : AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          items[i].$3,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: _tab == i
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _tab == i
                                ? AppColors.campusBlue
                                : AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    await showSettingsDialog(context);
  }

  Widget _buildStatusBar(BuildContext context) => ValueListenableBuilder(
    valueListenable: _statusPrefs,
    builder: (context, prefs, _) => _buildStatusBarContent(prefs),
  );

  Widget _buildStatusBarContent(DormPrefs? prefs) {
    final reading = prefs?.lastReading;
    final remaining = reading?.rawRemain.trim() ?? '';
    final text = remaining.isEmpty ? '--' : remaining;
    final barBg = AppColors.isDark ? const Color(0xFF101012) : Colors.white;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: barBg,
        border: Border(
          top: BorderSide(color: AppColors.lineSoft, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          const Spacer(),
          Icon(
            Icons.electric_bolt_rounded,
            size: 13,
            color: remaining.isEmpty ? AppColors.faint : AppColors.campusBlue,
          ),
          const SizedBox(width: 4),
          Text(
            text,
            maxLines: 1,
            style: TextStyle(
              color: remaining.isEmpty ? AppColors.faint : AppColors.ink,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  /// 侧栏项的展示信息：内置来自卡片目录，远程来自插件清单。
  ({String label, IconData icon, String? badge})? _sidebarMeta(String id) {
    if (builtinHomeCardIds.contains(id)) {
      final info = homeCardInfo(id);
      if (info == null) return null;
      return (
        label: info.name,
        icon: info.icon,
        badge: id == 'news' ? '闻' : null,
      );
    }
    for (final plugin in _installedPlugins) {
      if (plugin.id != id) continue;
      final icon = plugin.icon;
      return (
        label: plugin.name,
        icon: resolvePluginIcon(icon),
        badge: icon?.type == 'text' ? icon!.value : null,
      );
    }
    return null;
  }

  Widget _buildDesktop(BuildContext context) {
    final showEcode = defaultTargetPlatform == TargetPlatform.android;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 232,
          decoration: BoxDecoration(
            color: AppColors.isDark ? const Color(0xFF101012) : Colors.white,
            border: Border(
              right: BorderSide(color: AppColors.lineSoft, width: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const WindowDragArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(22, 18, 10, 14),
                  child: SizedBox(height: 48, child: _Brand()),
                ),
              ),
              const _SidebarCaption('校园'),
              _NavItem(
                icon: Icons.home_outlined,
                label: '首页',
                active: _displayedPluginId == null && _tab == 0,
                onTap: () => _selectTab(0),
              ),
              _NavItem(
                icon: Icons.calendar_month_outlined,
                label: '课表',
                active: _displayedPluginId == null && _tab == 1,
                onTap: () => _selectTab(1),
              ),
              if (_visibleSidebarIds.isNotEmpty) ...[
                const SizedBox(height: 6),
                const _SidebarCaption('我的插件'),
                Listener(
                  onPointerDown: (_) => _startSidebarHint(),
                  onPointerUp: (_) => _cancelSidebarHint(),
                  onPointerCancel: (_) => _cancelSidebarHint(),
                  child: SizedBox(
                    // 固定为条数高度：让下方 Spacer 继续把账号块压到底部，
                    // 同时 ReorderableListView 不再吞掉剩余空间。
                    height: _visibleSidebarIds.length * 46.0,
                    child: ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorderItem: _reorderSidebarItems,
                      onReorderStart: (_) {
                        _sidebarHintTimer?.cancel();
                        if (!_sidebarDragging) {
                          setState(() => _sidebarDragging = true);
                        }
                      },
                      onReorderEnd: (_) => _cancelSidebarHint(),
                      children: [
                        for (var i = 0; i < _visibleSidebarIds.length; i++)
                          if (_sidebarMeta(_visibleSidebarIds[i])
                              case final meta?)
                            ReorderableDelayedDragStartListener(
                              key: ValueKey('sidebar-${_visibleSidebarIds[i]}'),
                              index: i,
                              child: _PluginNavItem(
                                label: meta.label,
                                icon: meta.icon,
                                badge: meta.badge,
                                active:
                                    _displayedPluginId == _visibleSidebarIds[i],
                                showDragHandle: _sidebarDragging,
                                onTap: () =>
                                    _openSidebarPlugin(_visibleSidebarIds[i]),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
              if (showEcode)
                _NavItem(
                  icon: Icons.qr_code_2_outlined,
                  label: 'e码通',
                  active: _tab == 2,
                  onTap: () => _selectTab(2),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.all(14),
                child: _AccountTile(
                  session: widget.session,
                  onLogout: _logout,
                  onSettings: _openSettings,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showWindowsTitleBar) const WindowsTitleBar(),
              Expanded(
                child: _wrapTabFade(
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(
                        offstage: _displayedPluginId != null,
                        child: IndexedStack(
                          key: const ValueKey('home-tab-stack'),
                          index: !showEcode && _displayedTab > 1
                              ? 0
                              : _displayedTab,
                          children: [
                            _buildHomeTab(),
                            _visitedTabs.contains(1)
                                ? TimetablePage(
                                    visible:
                                        _displayedTab == 1 &&
                                        _displayedPluginId == null,
                                    account: widget.session.studentId,
                                  )
                                : const SizedBox.shrink(),
                            if (showEcode) ...[
                              _visitedTabs.contains(2)
                                  ? _buildEcode()
                                  : const SizedBox.shrink(),
                              const SizedBox.shrink(),
                            ],
                          ],
                        ),
                      ),
                      if (_displayedPluginId case final pluginId?)
                        _buildPluginContent(pluginId),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────── 首页 ───────────────────────────

  Widget _buildHomeTab() {
    final (:section, :plugin) = ref.watch(_homeDestinationProvider);
    final content = switch (section) {
      _HomeSection.overview => _buildHomeOverview(),
      _HomeSection.dorm => _HomeDormDetail(onBack: _returnHome),
      _HomeSection.gallery => HomeCardGallery(
        cards: _homeCards,
        builtins: homeCardCatalog,
        plugins: _catalogWithInstalled(_catalogPlugins),
        installedVersions: _installedPluginVersions,
        downloading: _downloadProgress,
        failed: _downloadFailed,
        catalogLoading: _catalogLoading,
        catalogError: _catalogError,
        appearances: _appearances,
        onSetAppearance: (id, appearance) =>
            unawaited(_setPluginAppearance(id, appearance)),
        allowPlacementOptions: _allowSidebar,
        onBack: _returnHome,
        onAdd: _addCard,
        onDeleteBuiltin: _deleteCard,
        onDownload: _downloadPlugin,
        onDeletePlugin: (id) => unawaited(_uninstallPlugin(id)),
        onUpdate: _downloadPlugin,
        onRetryCatalog: () => unawaited(_fetchCatalog(force: true)),
        onRefreshCatalog: () => unawaited(_refreshCatalog()),
      ),
      _HomeSection.mail => MailPage(
        session: widget.session,
        feed: _mailFeed,
        onBack: _returnHome,
      ),
      _HomeSection.notifications => NotificationPage(
        session: widget.session,
        client: _notifications,
        localState: _notificationState,
        isCurrent: _isSessionActive,
        onBack: _returnHome,
      ),
      _HomeSection.network => CampusNetworkPage(
        onBack: _returnHome,
        visible: _displayedTab == 0,
      ),
      _HomeSection.news => NewsPage(onBack: _returnHome),
      _HomeSection.grades => GradesPage(
        session: widget.session,
        feed: _gradesFeed,
        onBack: _returnHome,
      ),
      _HomeSection.shuttleBus => ShuttleBusPage(
        session: widget.session,
        onBack: _returnHome,
        onOpenEcode: (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? () {
                _returnHome();
                _selectTab(2);
              }
            : null,
      ),
      _HomeSection.library => PluginRuntimePage(
        manifest: plugin!,
        session: widget.session,
        onBack: _returnHome,
      ),
    };
    return SharedAxisSwitcher(
      forward: section != _HomeSection.overview,
      child: KeyedSubtree(key: ValueKey(section), child: content),
    );
  }

  Widget _buildHomeOverview() {
    final isWide = MediaQuery.sizeOf(context).width >= _wideLayoutMinWidth;
    final owner = AccountScope.scopedName(
      'timetable',
      account: widget.session.studentId,
    );
    final data = ref.watch(timetableAccountProvider) == owner
        ? ref.watch(timetableDataProvider)
        : null;
    int? week;
    if (data != null) {
      try {
        week = TimetableSchedule(data).nowWeek();
      } catch (_) {
        week = null;
      }
    }
    // 侧栏专属插件（sidebar 且未同时放首页）的卡片只在「有侧栏的桌面布局」里隐藏；
    // 同时放首页+侧栏、安卓或窄窗仍显示卡片。
    final cards = (isWide && _allowSidebar)
        ? <HomeCardLayout>[
            for (final card in _homeCards)
              if (!(_appearanceOf(card.id).sidebar &&
                  !_appearanceOf(card.id).home))
                card,
          ]
        : _homeCards;
    return SingleChildScrollView(
      key: const PageStorageKey('home-overview-scroll'),
      padding: EdgeInsets.fromLTRB(
        isWide ? 48 : 18,
        isWide ? (showWindowsTitleBar ? 12 : 32) : 16,
        isWide ? 48 : 18,
        32,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: homeGridMaxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isWide ? 4 : 2,
                  isWide ? 4 : 4,
                  isWide ? 4 : 2,
                  0,
                ),
                child: _HomeMasthead(
                  accountLabel: widget.session.accountLabel,
                  week: week,
                  designMode: _designMode,
                  onAdd: () => _showHomeSection(_HomeSection.gallery),
                  onDone: _exitDesign,
                ),
              ),
              const SizedBox(height: 20),
              AnimatedOpacity(
                opacity: _layoutLoaded ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: _layoutLoaded
                    ? _HomeGrid(
                        cards: cards,
                        unit: homeGridUnit,
                        wideBreakpoint: _wideLayoutMinWidth,
                        columns: homeGridMinColumns,
                        designMode: _designMode,
                        buildCard: _buildHomeCard,
                        onReorder: _reorder,
                        onPlace: _placeCard,
                        onResize: _setSize,
                        onDelete: _deleteCard,
                        onRequestEnterDesign: _enterDesign,
                        onExitDesign: _exitDesign,
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHomeCard(String id) {
    final size = _homeCards
        .firstWhere(
          (c) => c.id == id,
          orElse: () => HomeCardLayout(id: id, size: HomeCardSize.s1x1),
        )
        .size;
    if (id == 'dorm') {
      return KeyedSubtree(
        key: _dormCardKey,
        child: ListenableBuilder(
          listenable: Listenable.merge([_statusPrefs, _campusCard]),
          builder: (context, _) => _DormCard(
            size: size,
            prefs: _statusPrefs.value,
            cardReading: _campusCard.value,
            onOpen: () => _openCardFeature('dorm', _openDormDetail),
          ),
        ),
      );
    }
    // 内置卡片优先于远程插件：远程目录里可能存在同名（如 id=news）的旧插件，
    // 内置原生新闻卡必须优先渲染，避免被旧插件占位页覆盖。
    if (id == 'mail') {
      return ValueListenableBuilder(
        valueListenable: _mailSummary,
        builder: (context, summary, _) => _MailCard(
          size: size,
          unread: summary.$1,
          recent: summary.$2,
          onOpen: () => _openCardFeature(
            'mail',
            () => _showHomeSection(_HomeSection.mail),
          ),
        ),
      );
    }
    if (id == 'notify') {
      return ValueListenableBuilder(
        valueListenable: _notifySummary,
        builder: (context, summary, _) => _NotifyCard(
          size: size,
          unread: summary.$1,
          recent: summary.$2,
          onOpen: () => _openCardFeature(
            'notify',
            () => _showHomeSection(_HomeSection.notifications),
          ),
        ),
      );
    }
    if (id == 'news') {
      return Consumer(
        builder: (context, ref, _) {
          final notifyOn = ref.watch(
            appSettingsProvider.select(
              (settings) => settings.notifyEnabled('plugin:news'),
            ),
          );
          return ValueListenableBuilder(
            valueListenable: _newsSummary,
            builder: (context, summary, _) => NewsCard(
              size: size,
              unread: notifyOn ? summary.$1 : 0,
              latest: summary.$2,
              onOpen: () => _openCardFeature(
                'news',
                () => _showHomeSection(_HomeSection.news),
              ),
            ),
          );
        },
      );
    }
    for (final plugin in _installedPlugins) {
      if (plugin.id == id) {
        if (id == campusNetworkPluginId) {
          return CampusNetworkCard(
            size: size,
            visible: _displayedTab == 0,
            onTap: () => _openCardFeature(plugin.id, () => _openPlugin(plugin)),
          );
        }
        if (id == gradesPluginId) {
          return ValueListenableBuilder<GradesSnapshot?>(
            valueListenable: _gradesSummary,
            builder: (context, snapshot, _) => GradesCard(
              size: size,
              snapshot: snapshot,
              loading: _gradesLoading && snapshot == null,
              onOpen: () =>
                  _openCardFeature(plugin.id, () => _openPlugin(plugin)),
            ),
          );
        }
        if (id == shuttleBusPluginId) {
          final activeCampus = ref.watch(activeCampusScheduleProvider);
          final defaultDirection = activeCampus == CampusSchedule.nanhu
              ? ShuttleBusDirection.nanhuToHunnan
              : ShuttleBusDirection.hunnanToNanhu;
          return ValueListenableBuilder<ShuttleBusSnapshot?>(
            valueListenable: _shuttleBusSummary,
            builder: (context, snapshot, _) => ShuttleBusCard(
              size: size,
              defaultDirection: defaultDirection,
              snapshot: snapshot,
              loading: _shuttleBusLoading && snapshot == null,
              onOpen: () =>
                  _openCardFeature(plugin.id, () => _openPlugin(plugin)),
            ),
          );
        }
        return PluginCard(
          size: size,
          manifest: plugin,
          onTap: () => _openCardFeature(plugin.id, () => _openPlugin(plugin)),
        );
      }
    }
    return _PlaceholderCard(id: id, size: size);
  }

  void _syncCampusCardFromCache() {
    if (!_isSessionActive()) return;
    final latest = CampusCardCache.instance.readingFor(
      widget.session.studentId,
    );
    if (latest != null) _campusCard.value = latest;
  }

  void _syncGradesFromCache() {
    if (!_isSessionActive()) return;
    final latest = GradesCache.instance.snapshotFor(widget.session.studentId);
    if (latest != null) _gradesSummary.value = latest;
  }

  Future<void> _loadGradesSummary() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (_gradesLoading || !_isSessionActive()) return;
    _gradesLoading = true;
    try {
      final snapshot = await _gradesFeed.refresh();
      if (_isSessionActive()) _gradesSummary.value = snapshot;
    } catch (_) {
      // 保留本地缓存结果，不影响首页其它卡片。
    } finally {
      _gradesLoading = false;
    }
  }

  void _syncShuttleBusFromCache() {
    if (!_isSessionActive()) return;
    final latest = ShuttleBusCache.instance.snapshotFor(
      widget.session.studentId,
    );
    if (latest != null) _shuttleBusSummary.value = latest;
  }

  Future<void> _loadShuttleBusSummary() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (_shuttleBusLoading || !_isSessionActive()) return;
    _shuttleBusLoading = true;
    final client = ShuttleBusClient(widget.session);
    try {
      final snapshot = await client.fetchSnapshot();
      await ShuttleBusCache.instance.save(widget.session.studentId, snapshot);
      if (_isSessionActive()) _shuttleBusSummary.value = snapshot;
    } catch (_) {
      // 保留本地缓存与常规发车倒计时，不影响首页其它卡片。
    } finally {
      client.close();
      _shuttleBusLoading = false;
    }
  }

  Future<void> _loadCampusCardSummary() async {
    final client = CampusCardClient(widget.session);
    try {
      final reading = await client.fetchBalance();
      await CampusCardCache.instance.save(widget.session.studentId, reading);
      if (_isSessionActive()) _campusCard.value = reading;
    } catch (_) {
      // Leave cached campus card balance visible when portal is unavailable.
    } finally {
      client.close();
    }
  }

  void _showMailSummary(List<MailSummary> items) {
    _mailSummary.value = (
      items.take(30).where((item) => !item.read).length,
      items.take(2).toList(growable: false),
    );
  }

  Future<void> _loadMailSummary() async {
    try {
      final (_, items) = await _mailFeed.refresh();
      if (_isSessionActive()) _showMailSummary(items);
    } catch (_) {
      // Leave the cached summary visible when the mailbox is unavailable.
    }
  }

  void _showNotifySummary(List<AppNotification> items, int unread) {
    _notifySummary.value = (unread, items.take(2).toList(growable: false));
  }

  Future<void> _loadNotifySummary() async {
    try {
      final counts = await _notifications.counts();
      final items = await _notifications.list();
      PortalTodoPage todoPage = PortalTodoPage.empty;
      try {
        todoPage = await _notifications.allTodos();
      } catch (_) {
        // 一号通待办接口异常不影响门户消息摘要展示。
      }
      final state = await _notificationState;
      if (!_isSessionActive()) return;
      final visible = [
        for (final item in items) applyLocalNotificationRead(item, state),
      ];
      // A local read can complete while an older server response is in flight.
      final locallyRead =
          visible.where((item) => item.read).length -
          items.where((item) => item.read).length;
      final unread = (counts.noRead - locallyRead).clamp(0, counts.noRead);
      _showNotifySummary(
        [...todoPage.items, ...visible],
        unread + todoPage.total,
      );
      unawaited(
        NotificationCache.instance.save(
          widget.session.studentId,
          visible,
          counts.total,
          unread,
          todos: todoPage.items,
          todoTotal: todoPage.total,
        ),
      );
    } catch (_) {
      // Leave the cached summary visible when the message center is unavailable.
    }
  }

  /// best-effort 拉取新闻摘要供首页卡片展示；失败静默。
  Future<void> _loadNewsSummary() async {
    try {
      final store = const NewsStore();
      final prefs = await store.readPrefs();
      final cid = prefs.selectedCids.isEmpty
          ? NewsPrefs.internalNoticeId
          : prefs.selectedCids.first;
      final client = NewsClient();
      final result = await client.list(cid, page: 1, pageSize: 20);
      final readIds = await store.readReadIds();
      if (!mounted) return;
      final unread = result.items
          .where((item) => !item.hasRead && !readIds.contains(item.id))
          .length;
      final latest = result.items
          .take(2)
          .map(
            (item) => readIds.contains(item.id)
                ? item.copyWith(hasRead: true)
                : item,
          )
          .toList(growable: false);
      _newsSummary.value = (unread, latest);
    } catch (_) {
      // 静默失败：新闻卡显示「点开查看新闻」，不影响其它功能。
    }
  }

  /// 根据设置启动/停止「新邮件轮询」。
  ///
  /// 仅在 App 进程存活时用 [Timer.periodic] 每 3 分钟检查一次，不做后台任务、
  /// 不做应用被杀后的推送。设置里关闭邮件通知时不拉取、不通知。
  void _syncMailPoller() {
    // 组件测试环境不启动定时器，避免 "A Timer is still pending"。
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (!mounted) return;
    final settings = ref.read(appSettingsProvider.notifier);
    final enabled = settings.notifyEnabled('mail');
    if (!enabled) {
      _mailPoller?.stop();
      _mailPoller = null;
      return;
    }
    if (_mailPoller != null) return;
    final poller = MailPoller(
      fetch: _fetchMailForPoll,
      notify: (title, body) =>
          unawaited(SystemNotification.show(title, body, route: 'mail')),
      state: MailPollState(),
      enabled: () => _isSessionActive() && settings.notifyEnabled('mail'),
    );
    _mailPoller = poller;
    unawaited(() async {
      await poller.state.load();
      if (!mounted || _mailPoller != poller) return;
      poller.start();
      // 首次检查只建立基线；恢复上次 knownIds，避免把历史邮件当新邮件刷屏。
      await poller.checkOnce();
    }());
  }

  Future<List<MailSummary>> _fetchMailForPoll() async {
    final (_, items) = await _mailFeed.refresh();
    if (_isSessionActive()) _showMailSummary(items);
    return items.take(40).toList(growable: false);
  }

  Future<void> _startNotificationPoller() async {
    if (_notifyPollerStarted) return;
    _notifyPollerStarted = true;
    try {
      final store = await _notificationState;
      if (!_isSessionActive()) return;
      final poller = NotificationPoller(
        client: _notifications,
        store: store,
        isCurrent: _isSessionActive,
        notifyEnabled: (key) =>
            ref.read(appSettingsProvider.notifier).notifyEnabled(key),
      );
      _notifyPoller = poller;
      poller.startForegroundPolling();
    } catch (error) {
      debugPrint('[notify] start poller failed: $error');
      _notifyPollerStarted = false;
    }
  }

  /// 同步 Android 后台轮询配置：把 personal.neu.edu.cn 的 cookie 与当前基线交给原生，
  /// 由原生 15 分钟闹钟在应用退出后继续检查「校园通知」。
  Future<void> _syncNotificationBackground() async {
    if (!Platform.isAndroid) return;
    try {
      final enabled = ref
          .read(appSettingsProvider.notifier)
          .notifyEnabled('campus');
      final cookie = NeuServiceSession.cookieHeaderFor(
        NeuServiceSession.parseCookieJar(widget.session.cookies),
        'personal.neu.edu.cn',
      );
      final store = await _notificationState;
      if (!_isSessionActive()) return;
      await NotificationBackground.sync(
        enabled: enabled,
        cookie: cookie,
        last: store.lastNoRead,
      );
    } catch (error) {
      debugPrint('[notify] sync background failed: $error');
    }
  }

  Future<void> _logout() async {
    _endingSession = true;
    ref.read(timetableAccountProvider.notifier).state = null;
    ref.read(timetableDataProvider.notifier).state = null;
    ref.read(timetableOverlayProvider.notifier).state = null;
    ref.read(dormCampusHintProvider.notifier).state = null;
    ref.invalidate(timetableViewProvider);
    _notifyPoller?.stop();
    _mailFeed.dispose();
    _ecodeFeed?.dispose();
    _notifications.close();
    _mailPoller?.stop();
    _mailPoller = null;
    if (Platform.isWindows) {
      _lastTrayTooltip = 'NEU Better';
      _lastTrayCampusState = const WindowsTrayCampusState.hidden();
      unawaited(
        WindowsWindow.setTrayCampusNetworkState(
          const WindowsTrayCampusState.hidden(),
        ),
      );
      unawaited(WindowsWindow.setTrayTooltip('NEU Better'));
    }
    // 清空本地邮件/通知缓存（无需阻塞退出导航）。
    unawaited(MailCache.instance.clear(widget.session.studentId));
    unawaited(NotificationCache.instance.clear(widget.session.studentId));
    unawaited(CampusCardCache.instance.clear(widget.session.studentId));
    unawaited(
      CampusCardBillCache.instance.clearForAccount(widget.session.studentId),
    );
    EcardBillClient.clearSessionCache(widget.session.studentId);
    IpgwDashboardClient.clearSessionCache(widget.session.studentId);
    unawaited(
      CampusNetworkDashboardCache.instance.clear(widget.session.studentId),
    );
    unawaited(GradesCache.instance.clear(widget.session.studentId));
    ShuttleBusClient.clearSessionCache(widget.session.studentId);
    unawaited(ShuttleBusCache.instance.clear(widget.session.studentId));
    await ref.read(authControllerProvider.notifier).logout();
  }
}
