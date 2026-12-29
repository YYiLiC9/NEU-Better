import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../core/models/news_models.dart';
import '../../core/platform/external_url.dart';
import '../../core/network/news_client.dart';
import 'news_html.dart';

/// 原生新闻详情：杂志式标题区 + 圆角阅读卡片 + HTML 转块渲染（段落/图片/标题/列表）。
///
/// 标题直接排在应用画布上，正文收进抬升的阅读面；分类色标与列表页共用粉彩色板。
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
      if (NewsClient.isGraduateArticleId(widget.item.id) &&
          _articleUrl != null) {
        setState(() {
          _loading = false;
          _error = null;
        });
        _startExternalFetch();
        return;
      }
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

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final articleUrl = _articleUrl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.ink,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          systemOverlayStyle: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
          automaticallyImplyLeading: false,
          leadingWidth: 62,
          leading: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Center(
              child: _NewsBackButton(
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          actions: [
            if (articleUrl != null)
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Center(
                  child: TextButton(
                    key: const Key('news-open-original'),
                    onPressed: _openOriginal,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.campusBlue,
                      backgroundColor: AppColors.surface,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('查看原文'),
                  ),
                ),
              ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                20,
                2,
                20,
                40 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                _buildArticleHeader(detail),
                M3SurfaceCard(
                  radius: AppRadii.overlay,
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_loading)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 48),
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.campusBlue,
                            ),
                          ),
                        )
                      else if (_error != null)
                        _buildError()
                      else if (_blocks.isNotEmpty)
                        NewsArticleBody(
                          blocks: _blocks,
                          baseItem: widget.item,
                          onOpenUrl: widget.openUrl,
                        )
                      else if (_externalLoading)
                        _buildExternalLoading()
                      else if (articleUrl != null)
                        _buildExternalFallback()
                      else
                        NewsArticleBody(
                          blocks: const <NewsBlock>[],
                          baseItem: widget.item,
                          onOpenUrl: widget.openUrl,
                        ),
                    ],
                  ),
                ),
                if (detail != null && detail.attachments.isNotEmpty)
                  ..._buildAttachments(detail),
                if (articleUrl != null) ...[
                  const SizedBox(height: 20),
                  Center(
                    child: TextButton.icon(
                      onPressed: _openOriginal,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.campusBlue,
                        backgroundColor: AppColors.surface,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('查看原文'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildArticleHeader(NewsDetail? detail) {
    final source = (detail != null && detail.cname.isNotEmpty)
        ? detail.cname
        : widget.item.cname;
    final author = (detail != null && detail.author.isNotEmpty)
        ? detail.author
        : widget.item.author;
    final time = (detail != null && detail.publishTime.isNotEmpty)
        ? detail.publishTime
        : widget.item.publishTime;
    final title = (detail != null && detail.title.isNotEmpty)
        ? detail.title
        : widget.item.title;
    final meta = <String>[
      if (author.isNotEmpty) author,
      if (time.isNotEmpty) time,
    ].join(' · ');
    final pigment = AppColors.pigmentFor(source.isEmpty ? '东大校刊' : source);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (source.isNotEmpty) ...[
          Row(
            children: [
              Container(
                width: 3,
                height: 13,
                decoration: BoxDecoration(
                  color: pigment.$2,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  source,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: pigment.$2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        Text(
          title,
          style: TextStyle(
            fontSize: 26,
            height: 1.28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: AppColors.ink,
          ),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.campusBlue,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  meta,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.1,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildError() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.blueWash,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.cloud_off_rounded,
              size: 26,
              color: AppColors.campusBlue,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '详情加载失败',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _error ?? '',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(onPressed: _load, child: const Text('重试')),
          if (_articleUrl != null) ...[
            const SizedBox(height: 4),
            TextButton(
              key: const Key('news-open-original-error'),
              onPressed: _openOriginal,
              child: const Text('打开原文'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExternalLoading() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(height: 12),
          Text(
            '正在加载原文…',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildExternalFallback() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          M3IconBadge(
            icon: Icons.open_in_new_rounded,
            color: AppColors.campusBlue,
            size: 48,
            iconSize: 22,
            radius: AppRadii.small,
          ),
          const SizedBox(height: 12),
          Text(
            '该新闻正文需在原网页查看',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.45,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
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

  List<Widget> _buildAttachments(NewsDetail detail) {
    final base = _effectiveBase(detail);
    final urls = <String>[];
    for (final raw in detail.attachments) {
      final resolved = _resolveAgainst(raw, base);
      if (resolved.isNotEmpty) urls.add(normalizeNewsUrl(resolved));
    }
    if (urls.isEmpty) return const <Widget>[];
    return <Widget>[
      const SizedBox(height: 24),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 16,
              decoration: BoxDecoration(
                color: AppColors.campusBlue,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '附件',
              style: TextStyle(
                fontSize: 16,
                height: 1.2,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.1,
                color: AppColors.ink,
              ),
            ),
          ],
        ),
      ),
      for (final url in urls)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _NewsLinkCard(
            icon: Icons.attach_file_rounded,
            label: _urlFileName(url).isEmpty ? url : _urlFileName(url),
            onTap: () => _openUrl(url),
          ),
        ),
    ];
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
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            '（暂无正文）',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ),
      );
    }
    const maxWidth = 680.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final block in widget.blocks) _buildBlock(context, block),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBlock(BuildContext context, NewsBlock block) {
    final bodyStyle = TextStyle(
      fontSize: 15,
      height: 1.75,
      letterSpacing: 0.1,
      color: AppColors.ink,
    );
    switch (block.kind) {
      case NewsBlockKind.image:
        final url = block.url;
        if (url == null || url.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.card),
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
                    child: const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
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
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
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
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: Text.rich(
            TextSpan(children: _spans(block, fontWeight: FontWeight.w700)),
            style: TextStyle(
              fontSize: block.level <= 2 ? 17.5 : 16,
              height: 1.4,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.1,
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
                '• ',
                style: bodyStyle.copyWith(color: AppColors.campusBlue),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(children: _spans(block)),
                  style: bodyStyle,
                ),
              ),
            ],
          ),
        );
      case NewsBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text.rich(TextSpan(children: _spans(block)), style: bodyStyle),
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

class _NewsBackButton extends StatelessWidget {
  const _NewsBackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '返回',
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.cardShadow,
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: AppColors.surface,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 18,
                color: AppColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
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
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.blueWash,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surface,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.cardShadow,
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Icon(icon, size: 19, color: AppColors.campusBlue),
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
                    height: 1.35,
                    fontWeight: FontWeight.w700,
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
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            Icons.arrow_forward_rounded,
            size: 18,
            color: AppColors.campusBlue,
          ),
        ],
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
