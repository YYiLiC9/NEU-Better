import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/models/news_models.dart';
import '../../core/network/news_client.dart';
import '../../core/platform/external_url.dart';
import 'news_html.dart';

/// 原生新闻详情：统一 M3 卡片布局（标题元信息卡 + 正文卡 + 附件卡）。
///
/// 内容不使用 WebView；正文为空且存在原文地址时自动抓取外部原文，
/// 失败后提示在原网页查看；「查看原文」在必要时打开原文网页。
class NewsDetailPage extends StatefulWidget {
  const NewsDetailPage({
    super.key,
    required this.item,
    this.client,
    this.initialDetail,
    this.baseUrl,
    this.openUrl,
  });

  final NewsItem item;
  final NewsClient? client;
  final NewsDetail? initialDetail;

  /// 列表页提供的栏目站点基准地址（如 `https://cos.neu.edu.cn`）。
  final String? baseUrl;

  /// 测试注入：打开外部链接（默认走 [ExternalUrl.open]）。
  final void Function(String url)? openUrl;

  @override
  State<NewsDetailPage> createState() => _NewsDetailPageState();
}

class _NewsDetailPageState extends State<NewsDetailPage> {
  static const double _maxContentWidth = 760;

  late final NewsClient _client;
  NewsDetail? _detail;
  List<NewsBlock> _blocks = const <NewsBlock>[];
  bool _loading = true;
  String? _error;
  bool _externalLoading = false;
  int _externalToken = 0;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? NewsClient();
    _detail = widget.initialDetail;
    if (_detail != null) {
      final base = _effectiveBase(_detail);
      _blocks = parseNewsHtml(_detail!.contentHtml, baseUrl: base);
      _loading = false;
      if (_blocks.isEmpty) _startExternalFetch();
    } else {
      _load();
    }
    _markRead();
  }

  Future<void> _load() async {
    _externalToken++;
    setState(() {
      _loading = true;
      _error = null;
      _externalLoading = false;
    });
    try {
      final detail = await _client.detail(widget.item.id);
      if (!mounted) return;
      final base = _effectiveBase(detail);
      final blocks = parseNewsHtml(detail.contentHtml, baseUrl: base);
      setState(() {
        _detail = detail;
        _blocks = blocks;
        _loading = false;
      });
      if (blocks.isEmpty) _startExternalFetch();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  static String? _originOf(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final isDefaultPort =
        (scheme == 'http' && uri.port == 80) ||
        (scheme == 'https' && uri.port == 443);
    if (uri.hasPort && !isDefaultPort) {
      return '${uri.scheme}://${uri.host}:${uri.port}';
    }
    return '${uri.scheme}://${uri.host}';
  }

  static String? _validBase(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return trimmed;
  }

  String _effectiveBase(NewsDetail? detail) {
    return _originOf(detail?.url ?? '') ??
        _originOf(widget.item.url) ??
        _validBase(widget.baseUrl) ??
        defaultNewsBaseUrl;
  }

  static String _resolveAgainst(String url, String base) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return trimmed;
    }
    try {
      return Uri.parse(base).resolve(trimmed).toString();
    } catch (_) {
      return trimmed;
    }
  }

  /// 解析后的绝对原文地址（相对 detail.url 也会按基准地址补全）。
  String? get _articleUrl {
    final detailUrl = _detail?.url.trim() ?? '';
    final raw = detailUrl.isNotEmpty ? detailUrl : widget.item.url.trim();
    if (raw.isEmpty) return null;
    final resolved = _resolveAgainst(raw, _effectiveBase(_detail));
    if (resolved.isEmpty) return null;
    return normalizeNewsUrl(resolved);
  }

  void _startExternalFetch() {
    final url = _articleUrl;
    if (url == null || url.isEmpty) return;
    final token = ++_externalToken;
    _externalLoading = true;
    unawaited(_fetchExternalArticle(token, url));
  }

  Future<void> _fetchExternalArticle(int token, String url) async {
    final article = await _client.fetchExternalArticle(normalizeNewsUrl(url));
    if (!mounted || token != _externalToken) return;
    final blocks = article == null
        ? const <NewsBlock>[]
        : parseNewsHtml(article.html, baseUrl: article.finalUrl);
    setState(() {
      _externalLoading = false;
      if (article != null && blocks.isNotEmpty) {
        _blocks = blocks;
      }
    });
  }

  void _retryExternal() {
    if (_articleUrl == null) return;
    setState(_startExternalFetch);
  }

  void _openUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final handler = widget.openUrl;
    if (handler != null) {
      handler(trimmed);
    } else {
      unawaited(ExternalUrl.open(trimmed));
    }
  }

  void _markRead() {
    // best-effort：减少服务端未读角标，失败忽略。
    _client.markRead(widget.item.id).catchError((_) {});
  }

  bool get _compact => MediaQuery.sizeOf(context).width < 760;

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final articleUrl = _articleUrl;
    final pageBackground = Theme.of(context).scaffoldBackgroundColor;
    final horizontalPad = _compact ? 16.0 : 24.0;
    return Scaffold(
      backgroundColor: pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showWindowsTitleBar) const WindowsTitleBar(),
            SecondaryPageHeader(
              title: '新闻详情',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                if (articleUrl != null)
                  TextButton(
                    key: const Key('news-open-original'),
                    onPressed: _openOriginal,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.campusBlue,
                      textStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('查看原文'),
                  ),
              ],
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: _maxContentWidth,
                  ),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad,
                      6,
                      horizontalPad,
                      36 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      if (detail != null) ...[
                        _buildMetaCard(detail),
                        const SizedBox(height: 12),
                      ],
                      if (_loading)
                        M3SurfaceCard(
                          radius: AppRadii.card,
                          color: AppColors.surface,
                          padding: const EdgeInsets.symmetric(vertical: 48),
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: AppColors.campusBlue,
                            ),
                          ),
                        )
                      else if (_error != null)
                        _buildError()
                      else if (_blocks.isNotEmpty)
                        M3SurfaceCard(
                          radius: AppRadii.card,
                          color: AppColors.surface,
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                          child: NewsArticleBody(
                            blocks: _blocks,
                            baseItem: widget.item,
                            onOpenUrl: widget.openUrl,
                          ),
                        )
                      else if (_externalLoading)
                        _buildExternalLoading()
                      else if (articleUrl != null)
                        _buildExternalFallback()
                      else
                        M3SurfaceCard(
                          radius: AppRadii.card,
                          color: AppColors.surface,
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                          child: NewsArticleBody(
                            blocks: const <NewsBlock>[],
                            baseItem: widget.item,
                            onOpenUrl: widget.openUrl,
                          ),
                        ),
                      if (detail != null && detail.attachments.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _buildAttachmentsCard(detail),
                      ],
                      if (articleUrl != null) ...[
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.tonalIcon(
                            onPressed: _openOriginal,
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 17,
                            ),
                            label: const Text('查看原文'),
                          ),
                        ),
                      ],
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

  Widget _buildMetaCard(NewsDetail detail) {
    final source = detail.cname.isEmpty ? widget.item.cname : detail.cname;
    final author = detail.author.isEmpty ? widget.item.author : detail.author;
    final meta = <String>[
      if (source.isNotEmpty) source,
      if (author.isNotEmpty) author,
      if (detail.publishTime.isNotEmpty) detail.publishTime,
    ].join(' · ');
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (source.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: ShapeDecoration(
                color: AppColors.blueWash,
                shape: const StadiumBorder(),
              ),
              child: Text(
                source,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.campusBlueDeep,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            detail.title.isEmpty ? widget.item.title : detail.title,
            style: TextStyle(
              fontSize: 19,
              height: 1.35,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              meta,
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.faint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildError() {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          M3IconBadge(
            icon: Icons.cloud_off_rounded,
            color: AppColors.danger,
            size: 46,
            iconSize: 22,
            radius: AppRadii.small,
          ),
          const SizedBox(height: 12),
          Text(
            '详情加载失败',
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
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.tonal(onPressed: _load, child: const Text('重试')),
              if (_articleUrl != null)
                TextButton(
                  key: const Key('news-open-original-error'),
                  onPressed: _openOriginal,
                  child: const Text('打开原文'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExternalLoading() {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 34),
      child: Column(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: AppColors.campusBlue,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '正在加载原文…',
            style: TextStyle(fontSize: 13.5, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildExternalFallback() {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          M3IconBadge(
            icon: Icons.open_in_new_rounded,
            color: AppColors.campusBlue,
            size: 46,
            iconSize: 22,
            radius: AppRadii.small,
          ),
          const SizedBox(height: 12),
          Text(
            '该新闻正文需在原网页查看',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton(
                key: const Key('news-open-external'),
                onPressed: _openOriginal,
                child: const Text('打开原文'),
              ),
              OutlinedButton(
                key: const Key('news-retry-external'),
                onPressed: _retryExternal,
                child: const Text('重试'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAttachmentsCard(NewsDetail detail) {
    final base = _effectiveBase(detail);
    final urls = <String>[];
    for (final raw in detail.attachments) {
      final resolved = _resolveAgainst(raw, base);
      if (resolved.isNotEmpty) urls.add(normalizeNewsUrl(resolved));
    }
    if (urls.isEmpty) return const SizedBox.shrink();
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '附件',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < urls.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _NewsLinkCard(
              icon: Icons.attach_file_rounded,
              label: _urlFileName(urls[i]).isEmpty
                  ? urls[i]
                  : _urlFileName(urls[i]),
              onTap: () => _openUrl(urls[i]),
            ),
          ],
        ],
      ),
    );
  }

  void _openOriginal() {
    final url = _articleUrl;
    if (url == null) return;
    _openUrl(url);
  }
}

/// 纯原生 HTML 块渲染：段落 / 标题 / 图片 / 列表项 / PDF / 媒体。
class NewsArticleBody extends StatefulWidget {
  const NewsArticleBody({
    super.key,
    required this.blocks,
    this.baseItem,
    this.onOpenUrl,
  });

  final List<NewsBlock> blocks;
  final NewsItem? baseItem;

  /// 测试注入：打开外部链接（默认走 [ExternalUrl.open]）。
  final void Function(String url)? onOpenUrl;

  @override
  State<NewsArticleBody> createState() => _NewsArticleBodyState();
}

class _NewsArticleBodyState extends State<NewsArticleBody> {
  final Map<String, TapGestureRecognizer> _linkRecognizers =
      <String, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
    super.dispose();
  }

  void _openUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final handler = widget.onOpenUrl;
    if (handler != null) {
      handler(trimmed);
    } else {
      unawaited(ExternalUrl.open(trimmed));
    }
  }

  TapGestureRecognizer _recognizerFor(String href) {
    return _linkRecognizers.putIfAbsent(href, () {
      final recognizer = TapGestureRecognizer();
      recognizer.onTap = () => _openUrl(href);
      return recognizer;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.blocks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(
            '（暂无正文）',
            style: TextStyle(fontSize: 13.5, color: AppColors.muted),
          ),
        ),
      );
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final block in widget.blocks) _buildBlock(context, block),
        ],
      ),
    );
  }

  Widget _buildBlock(BuildContext context, NewsBlock block) {
    switch (block.kind) {
      case NewsBlockKind.image:
        final url = block.url;
        if (url == null || url.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.small),
            child: GestureDetector(
              key: const Key('news-image'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _openImageViewer(context, url),
              child: Image.network(
                url,
                width: double.infinity,
                fit: BoxFit.fitWidth,
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return Container(
                    height: 160,
                    color: AppColors.surfaceAlt,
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
                  );
                },
                errorBuilder: (context, error, stack) => Container(
                  height: 120,
                  color: AppColors.surfaceAlt,
                  child: Center(
                    child: Text(
                      '图片加载失败',
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      case NewsBlockKind.pdf:
        final url = block.url;
        if (url == null || url.isEmpty) return const SizedBox.shrink();
        final label = _blockLabel(block, fallback: 'PDF 文档');
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _NewsLinkCard(
            key: const Key('news-pdf-card'),
            icon: Icons.picture_as_pdf_outlined,
            label: label,
            subtitle: label == 'PDF 文档' ? null : 'PDF 文档',
            onTap: () => _openUrl(url),
          ),
        );
      case NewsBlockKind.media:
        final url = block.url;
        if (url == null || url.isEmpty) return const SizedBox.shrink();
        final caption = block.caption?.trim() ?? '';
        final label = _blockLabel(block, fallback: '媒体');
        final fileName = _urlFileName(url);
        final isVideo = caption == '视频' || _looksLikeVideo(url);
        final subtitle =
            caption.isNotEmpty && fileName.isNotEmpty && fileName != caption
            ? fileName
            : null;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _NewsLinkCard(
            key: const Key('news-media-card'),
            icon: isVideo
                ? Icons.play_circle_outline_rounded
                : Icons.ondemand_video_rounded,
            label: label,
            subtitle: subtitle,
            onTap: () => _openUrl(url),
          ),
        );
      case NewsBlockKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 10),
          child: Text.rich(
            TextSpan(
              children: _spans(block, fontWeight: FontWeight.w700),
            ),
            style: TextStyle(
              fontSize: block.level <= 2 ? 16 : 15,
              height: 1.4,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        );
      case NewsBlockKind.listItem:
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '· ',
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.65,
                  fontWeight: FontWeight.w700,
                  color: AppColors.campusBlue,
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(children: _spans(block)),
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.65,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
        );
      case NewsBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text.rich(
            TextSpan(children: _spans(block)),
            style: TextStyle(
              fontSize: 14.5,
              height: 1.65,
              color: AppColors.ink,
            ),
          ),
        );
    }
  }

  String _blockLabel(NewsBlock block, {required String fallback}) {
    final caption = block.caption?.trim() ?? '';
    if (caption.isNotEmpty) return caption;
    final file = _urlFileName(block.url ?? '');
    return file.isNotEmpty ? file : fallback;
  }

  List<InlineSpan> _spans(NewsBlock block, {FontWeight? fontWeight}) {
    return <InlineSpan>[
      for (final span in block.spans)
        if (span.href != null && span.href!.isNotEmpty)
          TextSpan(
            text: span.text,
            recognizer: _recognizerFor(span.href!),
            mouseCursor: SystemMouseCursors.click,
            style: TextStyle(
              fontWeight: span.bold ? FontWeight.w700 : fontWeight,
              fontStyle: span.italic ? FontStyle.italic : FontStyle.normal,
              color: AppColors.campusBlue,
              decoration: TextDecoration.underline,
            ),
          )
        else
          TextSpan(
            text: span.text,
            style: TextStyle(
              fontWeight: span.bold ? FontWeight.w700 : fontWeight,
              fontStyle: span.italic ? FontStyle.italic : FontStyle.normal,
            ),
          ),
    ];
  }

  void _openImageViewer(BuildContext context, String url) {
    Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (context, animation, secondaryAnimation) =>
            _NewsImageViewer(url: url),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }
}

String _urlFileName(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  final path = (uri != null && uri.path.isNotEmpty)
      ? uri.path
      : trimmed.split('?').first;
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return '';
  final last = segments.last;
  try {
    return Uri.decodeComponent(last);
  } catch (_) {
    return last;
  }
}

bool _looksLikeVideo(String url) {
  final uri = Uri.tryParse(url);
  final path = (uri?.path ?? url).toLowerCase();
  return path.endsWith('.mp4') ||
      path.endsWith('.m3u8') ||
      path.endsWith('.mov') ||
      path.endsWith('.webm') ||
      path.endsWith('.flv');
}

class _NewsLinkCard extends StatelessWidget {
  const _NewsLinkCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sub = subtitle?.trim() ?? '';
    return Material(
      color: AppColors.surfaceAlt,
      borderRadius: BorderRadius.circular(AppRadii.small),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              M3IconBadge(
                icon: icon,
                color: AppColors.campusBlue,
                size: 38,
                iconSize: 20,
                radius: AppRadii.small,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewsImageViewer extends StatelessWidget {
  const _NewsImageViewer({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('news-image-viewer'),
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Center(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return const Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      );
                    },
                    errorBuilder: (context, error, stack) => const Center(
                      child: Text(
                        '图片加载失败',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
