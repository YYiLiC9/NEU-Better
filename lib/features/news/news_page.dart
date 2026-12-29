import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../core/models/news_models.dart';
import '../../core/network/news_client.dart';
import 'news_detail_page.dart';
import 'news_sections_page.dart';
import 'news_store.dart';

/// 新闻主页面：杂志式刊头 + 封面头条 + 开放式资讯流。
///
/// 页面底色跟随应用画布，头条用大图渐变遮罩承载，其余新闻按时间流排布，
/// 以粉彩分类色、无衬线粗标题和留白建立层次；支持下拉刷新与上拉分页。
Image _newsThumbnail(
  BuildContext context,
  String url,
  double width,
  double height, {
  ImageFrameBuilder? frameBuilder,
  required ImageErrorWidgetBuilder errorBuilder,
}) {
  final scale = MediaQuery.devicePixelRatioOf(context);
  return Image(
    image: ResizeImage(
      NetworkImage(url),
      width: (width * scale).ceil().clamp(1, 4096),
      height: (height * scale).ceil().clamp(1, 4096),
      policy: ResizeImagePolicy.fit,
    ),
    width: width,
    height: height,
    fit: BoxFit.cover,
    frameBuilder: frameBuilder,
    errorBuilder: errorBuilder,
  );
}

String? _originOfUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) return null;
  final isDefaultPort =
      (scheme == 'http' && uri.port == 80) ||
      (scheme == 'https' && uri.port == 443);
  if (uri.hasPort && !isDefaultPort) {
    return '${uri.scheme}://${uri.host}:${uri.port}';
  }
  return '${uri.scheme}://${uri.host}';
}

class _NewsTag extends StatelessWidget {
  const _NewsTag({required this.label, this.background, this.foreground});

  final String label;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background ?? AppColors.blueWash,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: foreground ?? AppColors.campusBlueDeep,
        ),
      ),
    );
  }
}

class _UnreadPill extends StatelessWidget {
  const _UnreadPill({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0x7A000000),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: const Color(0x33FFFFFF), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          const Text(
            '未读',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class NewsPage extends StatefulWidget {
  const NewsPage({super.key, this.client, this.store, this.onBack});

  final NewsClient? client;
  final NewsStore? store;
  final VoidCallback? onBack;

  @override
  State<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends State<NewsPage> {
  static const String _allTab = '__all__';
  static const double _maxContentWidth = 820;

  late final NewsClient _client;
  late final NewsStore _store;
  final ScrollController _scroll = ScrollController();

  List<NewsSection> _sections = const <NewsSection>[];
  List<String> _selected = const <String>[NewsPrefs.internalNoticeId];
  String _activeTab = _allTab;

  /// 本地已读集合：服务端未必回写，刷新后仍按本地记录显示已读。
  Set<String> _readIds = <String>{};

  final Map<String, List<NewsItem>> _itemsByCid = <String, List<NewsItem>>{};
  final Map<String, String> _sectionOrigins = <String, String>{};
  final Map<String, int> _pageByCid = <String, int>{};
  final Set<String> _exhaustedCid = <String>{};

  bool _bootstrapping = true;
  bool _loading = false;
  bool _sectionsDirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? NewsClient();
    _store = widget.store ?? const NewsStore();
    _scroll.addListener(_onScroll);
    _bootstrap();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    setState(() {
      _bootstrapping = true;
      _error = null;
    });
    final prefs = await _store.readPrefs();
    final readIds = await _store.readReadIds();
    List<NewsSection> sections = const <NewsSection>[];
    String? sectionsError;
    final cache = await _store.readSectionsCache();
    if (cache != null && cache.isFresh) {
      sections = cache.sections;
    } else {
      try {
        sections = await _client.sections();
        await _store.saveSectionsCache(sections);
      } catch (error) {
        sectionsError = error.toString();
        if (cache != null) sections = cache.sections;
      }
    }
    final validIds = sections.map((s) => s.id).toList(growable: false);
    final selected = prefs.normalized(validIds);
    if (!_sameList(selected, prefs.selectedCids)) {
      await _store.savePrefs(NewsPrefs(selectedCids: selected));
    }
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _selected = selected;
      _readIds = readIds;
      _bootstrapping = false;
      if (sections.isEmpty && sectionsError != null) {
        _error = sectionsError;
      }
    });
    await _loadActive(reset: true);
  }

  bool _isRead(NewsItem item) => item.hasRead || _readIds.contains(item.id);

  bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  List<String> get _activeCids =>
      _activeTab == _allTab ? _selected : <String>[_activeTab];

  Future<void> _loadActive({required bool reset}) async {
    final cids = _activeCids;
    if (reset) {
      _itemsByCid.clear();
      _pageByCid.clear();
      _exhaustedCid.clear();
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      for (final cid in cids) {
        if (_exhaustedCid.contains(cid)) continue;
        final page = (_pageByCid[cid] ?? 0) + 1;
        final result = await _client.list(cid, page: page);
        final existing = _itemsByCid.putIfAbsent(cid, () => <NewsItem>[]);
        if (!_sectionOrigins.containsKey(cid)) {
          for (final item in result.items) {
            final origin = _originOfUrl(item.url);
            if (origin != null) {
              _sectionOrigins[cid] = origin;
              break;
            }
          }
        }
        final known = existing.map((item) => item.id).toSet();
        for (final item in result.items) {
          if (known.add(item.id)) existing.add(item);
        }
        _pageByCid[cid] = page;
        if (result.items.isEmpty || existing.length >= result.total) {
          _exhaustedCid.add(cid);
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _sort();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  void _sort() {
    for (final list in _itemsByCid.values) {
      list.sort((a, b) {
        final da = DateTime.tryParse(a.publishTime.replaceFirst(' ', 'T'));
        final db = DateTime.tryParse(b.publishTime.replaceFirst(' ', 'T'));
        if (da != null && db != null) return db.compareTo(da);
        return b.publishTime.compareTo(a.publishTime);
      });
    }
  }

  List<NewsItem> get _visibleItems {
    if (_activeTab == _allTab) {
      final merged = <NewsItem>[];
      final seen = <String>{};
      for (final cid in _selected) {
        for (final item in _itemsByCid[cid] ?? const <NewsItem>[]) {
          if (seen.add(item.id)) merged.add(item);
        }
      }
      merged.sort((a, b) {
        final da = DateTime.tryParse(a.publishTime.replaceFirst(' ', 'T'));
        final db = DateTime.tryParse(b.publishTime.replaceFirst(' ', 'T'));
        if (da != null && db != null) return db.compareTo(da);
        return b.publishTime.compareTo(a.publishTime);
      });
      return merged;
    }
    return _itemsByCid[_activeTab] ?? const <NewsItem>[];
  }

  void _onScroll() {
    if (!_scroll.hasClients || _loading) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 240) {
      final anyMore = _activeCids.any((cid) => !_exhaustedCid.contains(cid));
      if (anyMore) _loadActive(reset: false);
    }
  }

  Future<void> _clearUnread() async {
    final ids = <String>{..._readIds};
    for (final list in _itemsByCid.values) {
      for (final item in list) {
        ids.add(item.id);
      }
    }
    setState(() => _readIds = ids);
    await _store.saveReadIds(ids);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('已清除未读')));
  }

  Future<void> _openSections() async {
    _sectionsDirty = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NewsSectionsPage(
          sections: _sections,
          initialSelected: _selected,
          onChanged: _onSectionsChanged,
        ),
      ),
    );
    if (!mounted || !_sectionsDirty) return;
    _sectionsDirty = false;
    await _loadActive(reset: true);
  }

  void _onSectionsChanged(List<String> ids) {
    final normalized = NewsPrefs(
      selectedCids: ids,
    ).normalized(_sections.map((s) => s.id));
    setState(() {
      _selected = normalized;
      _sectionsDirty = true;
      if (_activeTab != _allTab && !normalized.contains(_activeTab)) {
        _activeTab = _allTab;
      }
    });
    unawaited(_store.savePrefs(NewsPrefs(selectedCids: normalized)));
  }

  String _sectionName(String id) {
    if (id == NewsPrefs.internalNoticeId) return '校内通知';
    for (final section in _sections) {
      if (section.id == id) return section.name;
    }
    return '板块';
  }

  Future<void> _openItem(NewsItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NewsDetailPage(
          item: item,
          client: _client,
          baseUrl: _sectionOrigins[item.cid],
        ),
      ),
    );
    if (!mounted) return;
    if (!_isRead(item)) {
      _readIds.add(item.id);
      await _store.saveReadIds(_readIds);
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              _buildTabs(),
              const SizedBox(height: AppSpacing.xxs),
              Expanded(child: _buildBody()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return SecondaryPageHeader(
      title: '东大校刊',
      onBack: widget.onBack ?? () => Navigator.of(context).maybePop(),
      actions: [
        IconButton(
          tooltip: '清除未读',
          onPressed: _clearUnread,
          icon: const Icon(Icons.done_all_rounded, size: 20),
          color: AppColors.ink,
        ),
        IconButton(
          tooltip: '选择板块',
          onPressed: _openSections,
          icon: const Icon(Icons.tune_rounded, size: 20),
          color: AppColors.ink,
        ),
      ],
    );
  }

  Widget _buildTabs() {
    final tabs = <MapEntry<String, String>>[
      const MapEntry<String, String>(_allTab, '全部'),
      for (final id in _selected)
        MapEntry<String, String>(id, _sectionName(id)),
    ];
    return SizedBox(
      height: 46,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            itemCount: tabs.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.lg),
            itemBuilder: (context, index) {
              final tab = tabs[index];
              final active = tab.key == _activeTab;
              return Material(
                key: ValueKey<String>('news-tab-${tab.key}'),
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.small),
                  onTap: () {
                    if (_activeTab == tab.key) return;
                    setState(() => _activeTab = tab.key);
                    _loadActive(reset: true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          tab.value,
                          style: TextStyle(
                            fontSize: active ? 15 : 14.5,
                            height: 1.2,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: active ? AppColors.ink : AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 7),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                          width: active ? 18 : 0,
                          height: 3,
                          decoration: BoxDecoration(
                            color: active
                                ? AppColors.campusBlue
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_bootstrapping) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: AppColors.campusBlue,
        ),
      );
    }
    final items = _visibleItems;
    if (items.isEmpty) {
      if (_loading) {
        return Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.campusBlue,
          ),
        );
      }
      if (_error != null) return _buildError();
      return _buildEmpty();
    }
    return RefreshIndicator(
      color: AppColors.campusBlue,
      backgroundColor: AppColors.surface,
      onRefresh: () => _loadActive(reset: true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final horizontalPadding =
              constraints.maxWidth > _maxContentWidth + AppSpacing.md * 2
              ? (constraints.maxWidth - _maxContentWidth) / 2
              : AppSpacing.md;
          return ListView.builder(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              AppSpacing.xs,
              horizontalPadding,
              AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: items.length + 2,
            itemBuilder: (context, index) {
              if (index == 0) return _buildHeadline(items.first);
              if (index == 1) {
                return items.length > 1
                    ? _buildFeedHeader(items.length - 1)
                    : const SizedBox.shrink();
              }
              if (index == items.length + 1) return _buildFooter();
              final itemIndex = index - 1;
              return _buildRow(
                items[itemIndex],
                isLast: itemIndex == items.length - 1,
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildState({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
      children: [
        const SizedBox(height: 84),
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.blueWash,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 30, color: AppColors.campusBlue),
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              height: 1.3,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.muted,
            ),
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 16),
          Center(child: action),
        ],
      ],
    );
  }

  Widget _buildError() {
    return _buildState(
      icon: Icons.cloud_off_rounded,
      title: '加载失败',
      subtitle: _error ?? '',
      action: FilledButton.tonal(
        onPressed: () => _loadActive(reset: true),
        child: const Text('重试'),
      ),
    );
  }

  Widget _buildEmpty() {
    return _buildState(
      icon: Icons.auto_stories_outlined,
      title: '暂无内容',
      subtitle: '下拉刷新或选择更多板块',
    );
  }

  Widget _buildFooter() {
    final Widget content;
    if (_loading) {
      content = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: AppColors.campusBlue,
        ),
      );
    } else if (_activeCids.every(_exhaustedCid.contains)) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 24, height: 1, color: AppColors.line),
          const SizedBox(width: 10),
          Text(
            '已加载全部',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.4,
              color: AppColors.faint,
            ),
          ),
          const SizedBox(width: 10),
          Container(width: 24, height: 1, color: AppColors.line),
        ],
      );
    } else {
      content = const SizedBox(height: 18);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 26),
      child: Center(child: content),
    );
  }

  Widget _buildFeedHeader(int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, AppSpacing.xs, 4, 6),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 17,
            decoration: BoxDecoration(
              color: AppColors.campusBlue,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '最新动态',
            style: TextStyle(
              fontSize: 16.5,
              height: 1.2,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.1,
              color: AppColors.ink,
            ),
          ),
          const Spacer(),
          Text(
            '共 $count 则',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: AppColors.faint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeadline(NewsItem item) {
    final category = item.cname.isEmpty ? _sectionName(item.cid) : item.cname;
    final unread = !_isRead(item);
    final pigment = AppColors.pigmentFor(category);
    final pic = item.firstPic;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fallbackStart = isDark
        ? Color.alphaBlend(
            Colors.black.withValues(alpha: 0.32),
            AppColors.blueWash,
          )
        : AppColors.campusBlueDeep;
    final fallbackEnd = isDark
        ? Color.alphaBlend(
            AppColors.campusBlue.withValues(alpha: 0.36),
            AppColors.blueWash,
          )
        : AppColors.campusBlue;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: M3SurfaceCard(
        key: ValueKey<String>('news-item-${item.id}'),
        radius: AppRadii.overlay,
        onTap: () => _openItem(item),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = (width * 0.62).clamp(222.0, 340.0).toDouble();
            return SizedBox(
              width: width,
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [fallbackStart, fallbackEnd],
                      ),
                    ),
                  ),
                  if (pic != null)
                    _newsThumbnail(
                      context,
                      pic,
                      width,
                      height,
                      frameBuilder: (context, child, frame, wasSynchronous) {
                        if (wasSynchronous || frame != null) return child;
                        return const SizedBox.shrink();
                      },
                      errorBuilder: (context, error, stack) =>
                          const SizedBox.shrink(),
                    )
                  else
                    Positioned(
                      right: -18,
                      top: 12,
                      child: Icon(
                        Icons.auto_stories_rounded,
                        size: 188,
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.0, 0.34, 0.58, 1.0],
                        colors: [
                          Colors.transparent,
                          Color(0x0F000000),
                          Color(0x8A000000),
                          Color(0xDB000000),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    top: 16,
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _NewsTag(
                              label: category,
                              background: pigment.$1,
                              foreground: pigment.$2,
                            ),
                          ),
                        ),
                        if (unread) ...[
                          const SizedBox(width: 10),
                          _UnreadPill(
                            key: ValueKey<String>('news-unread-${item.id}'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: 18,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '本期头条',
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          item.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            height: 1.3,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.1,
                            color: Colors.white,
                            shadows: const [
                              Shadow(
                                color: Color(0x59000000),
                                blurRadius: 10,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.78),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              item.shortDate,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildRow(NewsItem item, {required bool isLast}) {
    final category = item.cname.isEmpty ? _sectionName(item.cid) : item.cname;
    final unread = !_isRead(item);
    final pigment = AppColors.pigmentFor(category);
    final pic = item.firstPic;
    final desc = item.desc.trim();
    final showSummary = pic == null && desc.isNotEmpty;
    return Column(
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey<String>('news-item-${item.id}'),
            borderRadius: BorderRadius.circular(AppRadii.small),
            onTap: () => _openItem(item),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (unread) ...[
                              Container(
                                key: ValueKey<String>('news-unread-${item.id}'),
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: AppColors.campusBlue,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                category,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.25,
                                  color: pigment.$2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 2.5,
                              height: 2.5,
                              decoration: BoxDecoration(
                                color: AppColors.faint.withValues(alpha: 0.7),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              item.shortDate,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.25,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                                color: AppColors.faint,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Text(
                          item.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            height: 1.42,
                            fontWeight: unread
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: AppColors.ink,
                          ),
                        ),
                        if (showSummary) ...[
                          const SizedBox(height: 6),
                          Text(
                            desc,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.55,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (pic != null) ...[
                    const SizedBox(width: 14),
                    _buildFeedThumb(context, pic),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (!isLast)
          Divider(
            height: 1,
            thickness: 1,
            indent: 4,
            endIndent: 4,
            color: AppColors.lineSoft,
          ),
      ],
    );
  }

  Widget _buildFeedThumb(BuildContext context, String url) {
    const width = 108.0;
    const height = 82.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: _newsThumbnail(
        context,
        url,
        width,
        height,
        frameBuilder: (context, child, frame, wasSynchronous) {
          if (wasSynchronous || frame != null) return child;
          return Container(
            width: width,
            height: height,
            color: AppColors.surfaceAlt,
          );
        },
        errorBuilder: (context, error, stack) => Container(
          width: width,
          height: height,
          color: AppColors.surfaceAlt,
          child: Center(
            child: Icon(
              Icons.image_not_supported_outlined,
              size: 22,
              color: AppColors.faint,
            ),
          ),
        ),
      ),
    );
  }
}
