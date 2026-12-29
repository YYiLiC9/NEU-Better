import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'news_article_html.dart';
import '../models/news_models.dart';

/// 新闻接口异常（网络 / 业务错误）。
class NewsException implements Exception {
  const NewsException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// 外部新闻原文（已提取正文容器内的 HTML 与最终地址）。
class NewsExternalArticle {
  const NewsExternalArticle({required this.html, required this.finalUrl});

  final String html;
  final String finalUrl;
}

/// 校园新闻只读客户端：匿名 GET `personal.neu.edu.cn/portal/news/frontend`。
///
/// 接口（已实测匿名可读）：
/// - 栏目 `default/module?system=news`
/// - 列表 `default/news-list?system=news&cid=<cid>&page=1&pageSize=20`
/// - 详情 `default/<id>?system=news`
/// - 标记已读 `POST default/read-article/<id>`（可选，失败忽略）
class NewsClient {
  NewsClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              sendTimeout: const Duration(seconds: 8),
              headers: const <String, dynamic>{
                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36',
                'Accept': 'application/json, text/plain, */*',
              },
            ),
          );

  static const String baseUrl =
      'https://personal.neu.edu.cn/portal/news/frontend';
  static const String system = 'news';

  /// 研究生院门户镜像已停更，改读官网两个栏目。
  static const String graduateSectionId = '4a6c1b11e5d46df85f8c678ebbe72642';
  static const String graduateIdPrefix = 'graduate-';

  static const String _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  final Dio _dio;

  /// 栏目列表（失败抛 [NewsException]）。
  Future<List<NewsSection>> sections() async {
    final data = await _getJson('/default/module', <String, dynamic>{
      'system': system,
    });
    return parseNewsSections(data);
  }

  /// 某栏目某页新闻。
  Future<NewsListResult> list(
    String cid, {
    int page = 1,
    int pageSize = 20,
  }) async {
    if (cid == graduateSectionId) {
      return _listGraduate(page: page, pageSize: pageSize);
    }
    final data = await _getJson('/default/news-list', <String, dynamic>{
      'system': system,
      'cid': cid,
      'page': page,
      'pageSize': pageSize,
    });
    return parseNewsList(data);
  }

  /// 合并研究生院官网“新闻动态”和“通知公告”的同一页。
  Future<NewsListResult> _listGraduate({
    required int page,
    required int pageSize,
  }) async {
    final pages = await Future.wait(<Future<_GraduatePage>>[
      _fetchGraduatePage('/gzdt', page),
      _fetchGraduatePage('/tzgg', page),
    ]);
    if (pages.every((item) => !item.ok)) {
      throw const NewsException('研究生院官网暂时无法访问');
    }
    final items = <String, NewsItem>{};
    for (final page in pages) {
      final html = page.html;
      if (html == null) continue;
      for (final item in parseGraduateNewsItems(
        html,
        baseUrl: 'http://www.graduate.neu.edu.cn',
        cid: graduateSectionId,
      )) {
        items.putIfAbsent(item.id, () => item);
      }
    }
    final ordered = items.values.toList()
      ..sort((a, b) {
        final byDate = b.publishTime.compareTo(a.publishTime);
        if (byDate != 0) return byDate;
        return b.id.compareTo(a.id);
      });
    var total = 0;
    for (final page in pages) {
      total += page.total ?? 0;
    }
    if (total < ordered.length) total = ordered.length + pageSize;
    return NewsListResult(items: ordered, total: total);
  }

  Future<_GraduatePage> _fetchGraduatePage(String column, int page) async {
    final suffix = page <= 1 ? 'list' : 'list$page';
    final url = 'http://www.graduate.neu.edu.cn$column/$suffix.htm';
    try {
      final response = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
          receiveTimeout: const Duration(seconds: 12),
          headers: const <String, dynamic>{
            'User-Agent': _browserUserAgent,
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          },
        ),
      );
      if (response.statusCode != 200) {
        return const _GraduatePage(ok: true);
      }
      final data = response.data;
      if (data == null || data.isEmpty) {
        return const _GraduatePage(ok: true);
      }
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      final html = utf8.decode(bytes);
      return _GraduatePage(
        ok: true,
        html: html,
        total: parseGraduateNewsTotal(html),
      );
    } catch (_) {
      return const _GraduatePage(ok: false);
    }
  }

  /// 详情。
  Future<NewsDetail> detail(String id) async {
    if (isGraduateArticleId(id)) {
      throw const NewsException('研究生院官网新闻');
    }
    final data = await _getJson('/default/$id', <String, dynamic>{
      'system': system,
    });
    final detail = parseNewsDetail(data);
    if (detail == null) {
      throw const NewsException('新闻详情为空');
    }
    return detail;
  }

  /// 抓取外部新闻原文：GET 页面后提取正文容器 HTML。
  ///
  /// 仅接受 UTF-8 页面；非 200、非 UTF-8、无正文容器或任何异常均静默返回 null。
  Future<NewsExternalArticle?> fetchExternalArticle(String url) async {
    final target = url.trim();
    if (target.isEmpty) return null;
    try {
      final response = await _dio.get<List<int>>(
        target,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
          headers: const <String, dynamic>{
            'User-Agent': _browserUserAgent,
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          },
        ),
      );
      if (response.statusCode != 200) return null;
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      final charset = _declaredCharset(
        response.headers.value(Headers.contentTypeHeader),
        bytes,
      );
      if (charset != null && !_isUtf8Charset(charset)) return null;
      final String html;
      try {
        html = utf8.decode(bytes);
      } catch (_) {
        return null;
      }
      final article = extractNewsArticleHtml(html);
      if (article == null) return null;
      final finalUrl = response.realUri.toString();
      return NewsExternalArticle(
        html: article,
        finalUrl: finalUrl.isEmpty ? target : finalUrl,
      );
    } catch (_) {
      return null;
    }
  }

  static String? _declaredCharset(String? contentType, Uint8List bytes) {
    if (contentType != null && contentType.isNotEmpty) {
      final match = RegExp(
        r'charset\s*=\s*"?([^";\s]+)',
        caseSensitive: false,
      ).firstMatch(contentType);
      final charset = match?.group(1)?.trim().toLowerCase();
      if (charset != null && charset.isNotEmpty) return charset;
    }
    final head = latin1.decode(
      bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
      allowInvalid: true,
    );
    final meta = RegExp(
      r'''<meta[^>]+charset\s*=\s*['"]?([^'"\s/>;]+)''',
      caseSensitive: false,
    ).firstMatch(head);
    final charset = meta?.group(1)?.trim().toLowerCase();
    return (charset == null || charset.isEmpty) ? null : charset;
  }

  static bool _isUtf8Charset(String charset) {
    final normalized = charset.toLowerCase().replaceAll('_', '-');
    return normalized == 'utf-8' || normalized == 'utf8';
  }

  /// 研究生院官网条目没有门户详情，阅读状态只保存在本地。
  static bool isGraduateArticleId(String id) => id.startsWith(graduateIdPrefix);

  /// 标记已读：best-effort，失败忽略（未登录时服务端会报错）。
  Future<void> markRead(String id) async {
    if (isGraduateArticleId(id)) return;
    try {
      await _dio.post<Object?>(
        '$baseUrl/default/read-article/$id',
        data: <String, dynamic>{'system': system},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
    } catch (_) {
      // 忽略：仅用于减少未读角标，不影响阅读。
    }
  }

  Future<Object?> _getJson(String path, Map<String, dynamic> query) async {
    Response<Object?> response;
    try {
      response = await _dio.get<Object?>(
        '$baseUrl$path',
        queryParameters: query,
        options: Options(
          responseType: ResponseType.json,
          followRedirects: false,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
    } on DioException catch (error) {
      throw NewsException('网络请求失败：${error.message ?? error.type.name}');
    }
    final data = response.data;
    if (data is! Map) {
      throw const NewsException('接口返回格式异常');
    }
    final code = data['e'];
    if (code is int && code != 0) {
      throw NewsException((data['m'] ?? '接口返回错误').toString(), code: code);
    }
    return data;
  }

  /// 测试辅助：允许用纯 JSON 字符串手工构造响应。
  static Object? decodeJson(String source) => jsonDecode(source);
}

class _GraduatePage {
  const _GraduatePage({required this.ok, this.html, this.total});

  final bool ok;
  final String? html;
  final int? total;
}

/// 解析研究生院官网 `list.htm` / `listN.htm` 中的新闻条目。
///
/// 官网列表只有标题与日期，因此摘要、图片和作者留空。
List<NewsItem> parseGraduateNewsItems(
  String html, {
  required String baseUrl,
  required String cid,
}) {
  final itemPattern = RegExp(
    r'''<li\b[^>]*class=["'][^"']*\bnews\b[^"']*["'][^>]*>[\s\S]*?'''
    r'''<span\b[^>]*class=["'][^"']*\bnews_title\b[^"']*["'][^>]*>\s*'''
    r'''<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>[\s\S]*?'''
    r'''<span\b[^>]*class=["'][^"']*\bnews_meta\b[^"']*["'][^>]*>([\s\S]*?)</span>''',
    caseSensitive: false,
  );
  final items = <NewsItem>[];
  for (final match in itemPattern.allMatches(html)) {
    final href = match.group(1)?.trim() ?? '';
    final title = _graduatePlainText(match.group(2) ?? '');
    final date = _graduatePlainText(match.group(3) ?? '');
    if (href.isEmpty || title.isEmpty) continue;
    final url = _graduateAbsoluteUrl(href, baseUrl);
    if (url.isEmpty) continue;
    items.add(
      NewsItem(
        id: '${NewsClient.graduateIdPrefix}${_graduateArticleKey(url)}',
        title: title,
        desc: '',
        picurls: const <String>[],
        publishTime: date,
        cname: '研究生院',
        author: '',
        reader: 0,
        hasRead: false,
        url: url,
        cid: cid,
      ),
    );
  }
  return items;
}

/// 解析官网分页里的“总共 N 记录”。
int? parseGraduateNewsTotal(String html) {
  final match = RegExp(r'总共[\s\S]{0,120}?(\d[\d,]*)[\s\S]{0,40}?记录')
      .firstMatch(html);
  final raw = match?.group(1)?.replaceAll(',', '');
  return raw == null ? null : int.tryParse(raw);
}

String _graduateAbsoluteUrl(String href, String baseUrl) {
  final uri = Uri.tryParse(href);
  if (uri == null) return '';
  if (uri.hasScheme) return uri.toString();
  return Uri.parse(baseUrl).resolveUri(uri).toString();
}

String _graduateArticleKey(String url) {
  final match = RegExp(r'c\d+a\d+', caseSensitive: false).firstMatch(url);
  if (match != null) return match.group(0)!.toLowerCase();
  final path = Uri.tryParse(url)?.path ?? url;
  return path.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
}

String _graduatePlainText(String input) {
  final withoutTags = input.replaceAll(RegExp(r'<[^>]+>'), ' ');
  final decoded = _decodeGraduateEntities(withoutTags);
  return decoded.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _decodeGraduateEntities(String input) {
  var result = input;
  result = result.replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (match) {
    final raw = match.group(2) ?? '';
    final radix = (match.group(1) ?? '').isEmpty ? 10 : 16;
    final code = int.tryParse(raw, radix: radix);
    if (code == null || code <= 0 || code > 0x10FFFF) return match.group(0)!;
    return String.fromCharCode(code);
  });
  return result
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
}
