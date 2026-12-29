import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/models/news_models.dart';
import '../../core/network/news_client.dart';
import 'news_detail_page.dart';
import 'news_sections_page.dart';
import 'news_store.dart';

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

/// 新闻主页面：与通知、邮件、成绩与校车模块一致的 M3 / HyperOS 卡片布局。
///
/// 统一头部 + 横向胶囊板块标签（全部 / 已选板块）+ 新闻卡片列表（首条头条大图卡 + 其余图文行卡）。
/// 支持下拉刷新、上拉分页、未读标记与清除、板块订阅筛选。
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
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('已清除未读')));
  }

  Future<void> _openSections() async {
    final result = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute<List<String>>(
        builder: (_) =>
            NewsSectionsPage(sections: _sections, initialSelected: _selected),
      ),
    );
    if (result == null) return;
    final normalized = NewsPrefs(
      selectedCids: result,
    ).normalized(_sections.map((s) => s.id));
    await _store.savePrefs(NewsPrefs(selectedCids: normalized));
    setState(() {
      _selected = normalized;
      if (_activeTab != _allTab && !normalized.contains(_activeTab)) {
        _activeTab = _allTab;
      }
    });
    await _loadActive(reset: true);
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

  bool get _compact => MediaQuery.sizeOf(context).width < 760;

  @override
  Widget build(BuildContext context) {
    final embedded = widget.onBack != null;
    final pageBackground = Theme.of(context).scaffoldBackgroundColor;
    final hasItems = _visibleItems.isNotEmpty;
    final header = SecondaryPageHeader(
      title: '新闻',
      onBack: widget.onBack,
      actions: [
        TextButton(
          onPressed: _clearUnread,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.muted,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const StadiumBorder(),
            backgroundColor: AppColors.surfaceAlt,
            textStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: const Text('清除未读'),
        ),
        const SizedBox(width: 2),
        IconButton(
          onPressed: _openSections,
          tooltip: '选择板块',
          color: AppColors.muted,
          icon: const Icon(Icons.tune_rounded, size: 20),
        ),
        IconButton(
          onPressed: _loading ? null : () => _loadActive(reset: true),
          tooltip: '刷新新闻',
          color: AppColors.muted,
          icon: _loading && hasItems
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.campusBlue,
                  ),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        _buildTabs(),
        const SizedBox(height: 6),
        Expanded(child: _buildBody()),
      ],
    );

    if (embedded) {
      return ColoredBox(color: pageBackground, child: content);
    }

    return Scaffold(
      backgroundColor: pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showWindowsTitleBar) const WindowsTitleBar(),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  Widget _buildTabs() {
    final scheme = Theme.of(context).colorScheme;
    final horizontalPad = _compact ? 16.0 : 24.0;
    final tabs = <MapEntry<String, String>>[
      const MapEntry<String, String>(_allTab, '全部'),
      for (final id in _selected)
        MapEntry<String, String>(id, _sectionName(id)),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxContentWidth),
        child: SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 4),
            itemCount: tabs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final tab = tabs[index];
              final active = tab.key == _activeTab;
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey<String>('news-tab-${tab.key}'),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  onTap: () {
                    if (_activeTab == tab.key) return;
                    setState(() => _activeTab = tab.key);
                    _loadActive(reset: true);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? scheme.primaryContainer
                          : AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                    child: Text(
                      tab.value,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active ? scheme.primary : AppColors.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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
          strokeWidth: 2.2,
          color: AppColors.campusBlue,
        ),
      );
    }
    final items = _visibleItems;
    if (items.isEmpty) {
      if (_loading) {
        return Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: AppColors.campusBlue,
          ),
        );
      }
      if (_error != null) {
        return _buildError();
      }
      return _buildEmpty();
    }
    final horizontalPad = _compact ? 16.0 : 24.0;
    return RefreshIndicator(
      color: AppColors.campusBlue,
      onRefresh: () => _loadActive(reset: true),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
          child: ListView.separated(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              4,
              horizontalPad,
              28 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: items.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              if (index == items.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: _loading
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.campusBlue,
                            ),
                          )
                        : Text(
                            _activeCids.every(_exhaustedCid.contains)
                                ? '已加载全部'
                                : '',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.faint,
                            ),
                          ),
                  ),
                );
              }
              final item = items[index];
              return index == 0 ? _buildHeadline(item) : _buildRow(item);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildError() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: M3SurfaceCard(
              radius: AppRadii.card,
              color: AppColors.surface,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  M3IconBadge(
                    icon: Icons.cloud_off_rounded,
                    color: AppColors.danger,
                    size: 48,
                    iconSize: 24,
                    radius: AppRadii.small,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '加载失败',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  if ((_error ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.tonal(
                    onPressed: () => _loadActive(reset: true),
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

  Widget _buildEmpty() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: M3SurfaceCard(
              radius: AppRadii.card,
              color: AppColors.surface,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  M3IconBadge(
                    icon: Icons.article_outlined,
                    color: AppColors.campusBlue,
                    size: 48,
                    iconSize: 24,
                    radius: AppRadii.small,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '暂无内容',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '下拉刷新或选择更多板块',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonal(
                    onPressed: _openSections,
                    child: const Text('选择板块'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeadline(NewsItem item) {
    final read = _isRead(item);
    final sectionLabel = item.cname.isEmpty ? _sectionName(item.cid) : item.cname;
    return M3SurfaceCard(
      key: ValueKey<String>('news-item-${item.id}'),
      radius: AppRadii.card,
      color: AppColors.surface,
      onTap: () => _openItem(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (item.firstPic != null)
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final maxHeight = _compact ? 220.0 : 260.0;
                final height = (width * 9 / 16).clamp(140.0, maxHeight);
                return SizedBox(
                  width: width,
                  height: height,
                  child: _newsThumbnail(
                    context,
                    item.firstPic!,
                    width,
                    height,
                    frameBuilder: (context, child, frame, wasSynchronous) {
                      if (wasSynchronous || frame != null) return child;
                      return ColoredBox(color: AppColors.surfaceAlt);
                    },
                    errorBuilder: (context, error, stack) => ColoredBox(
                      color: AppColors.surfaceAlt,
                      child: Center(
                        child: Icon(
                          Icons.image_not_supported_outlined,
                          size: 26,
                          color: AppColors.faint,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: ShapeDecoration(
                        color: AppColors.blueWash,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        sectionLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.campusBlueDeep,
                        ),
                      ),
                    ),
                    if (!read) ...[
                      const SizedBox(width: 8),
                      Container(
                        key: ValueKey<String>('news-unread-${item.id}'),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: AppColors.campusBlue,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (item.shortDate.isNotEmpty)
                      Text(
                        item.shortDate,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.faint,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.35,
                    fontWeight: read ? FontWeight.w600 : FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                if (item.desc.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(NewsItem item) {
    final read = _isRead(item);
    final sectionLabel = item.cname.isEmpty ? _sectionName(item.cid) : item.cname;
    final hasThumb = item.firstPic != null;
    return M3SurfaceCard(
      key: ValueKey<String>('news-item-${item.id}'),
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(14),
      onTap: () => _openItem(item),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!read)
                      Padding(
                        padding: const EdgeInsets.only(top: 7, right: 7),
                        child: Container(
                          key: ValueKey<String>('news-unread-${item.id}'),
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: AppColors.campusBlue,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.35,
                          fontWeight: read ? FontWeight.w500 : FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (item.desc.isNotEmpty && !hasThumb) ...[
                  const SizedBox(height: 5),
                  Text(
                    item.desc,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppColors.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: ShapeDecoration(
                        color: AppColors.blueWash,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        sectionLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.campusBlueDeep,
                        ),
                      ),
                    ),
                    if (item.shortDate.isNotEmpty)
                      Text(
                        item.shortDate,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.faint,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (hasThumb) ...[
            const SizedBox(width: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.small),
              child: _newsThumbnail(
                context,
                item.firstPic!,
                96,
                72,
                errorBuilder: (context, error, stack) => Container(
                  width: 96,
                  height: 72,
                  color: AppColors.surfaceAlt,
                  child: Icon(
                    Icons.image_not_supported_outlined,
                    size: 20,
                    color: AppColors.faint,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
