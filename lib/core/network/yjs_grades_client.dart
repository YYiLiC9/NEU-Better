import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../models/grade_models.dart';
import 'neu_cas_client.dart';
import 'neu_service_session.dart';

/// 成绩查询过程中可向用户直接展示的异常。
class GradesQueryException implements Exception {
  const GradesQueryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 新研究生教务系统（`yjs.neu.edu.cn`，Wisedu `gsapp` EMAP）原生成绩查询客户端。
///
/// 复用与 [YjsTimetableClient] 一致的 CAS SSO → `getUserInfo.do` →
/// `changeAppRole_yjs.do` → `getCanVisitAppList.do` 会话引导流程：
/// 1. 主链路：进入 `wdcjapp`（或动态匹配到的成绩应用），分页拉取
///    `xscjcx.do` 全部已出分课程，并按需拉取 `cjfzdjcx.do` 等级分制字典；
/// 2. 辅助链路（best-effort）：复用同一会话拉取当前开放学期的选课列表
///    （`wdkbapp` 的 `xsjxrwcx.do` / `xspkjgcx.do`），与已出分课程去重合并为
///    「待出分」状态，任何辅助链路失败均不阻断主成绩返回。
class YjsGradesClient {
  static const service =
      'https://yjs.neu.edu.cn/gsapp/sys/yjsemaphome/portal/index.do';

  static const _pageSize = 100;
  static const _maxPages = 20;

  static const _defaultGradeEndpoints = <String>[
    '/gsapp/sys/wdcjapp/modules/wdcj/xscjcx.do',
    '/gsapp/sys/wdcjapp/modules/xscjcx/xscjcx.do',
    '/gsapp/sys/wdcjapp/modules/xscjcx/jdjscjcx.do',
    '/gsapp/sys/xscjglapp/modules/xscjcx/xscjcx_dqx.do',
  ];

  /// 使用当前登录会话免密拉取研究生课程成绩。
  ///
  /// 会话过期时抛出 [SessionExpiredException]，交由上层用已保存凭据兜底。
  Future<GradesSnapshot> fetchWithSession({
    required AuthSession session,
    Dio? dio,
  }) async {
    final login = await NeuServiceSession().establish(
      sessionCookies: session.cookies,
      service: service,
      targetHost: 'yjs.neu.edu.cn',
    );
    final cookies = NeuServiceSession.cookieMapFor(
      NeuServiceSession.parseCookieJar(login.cookies),
      'yjs.neu.edu.cn',
    );
    return fetchWithCookies(
      studentId: session.studentId,
      cookies: cookies,
      dio: dio,
    );
  }

  /// 使用账号密码重新走 CAS SSO 拉取成绩（用于会话过期后的兜底恢复）。
  Future<GradesSnapshot> fetchWithCredentials({
    required String username,
    required String password,
    String? studentId,
    Dio? dio,
  }) async {
    final cas = await NeuCasClient().login(
      username: username,
      password: password,
      service: service,
    );
    final cookies = <String, String>{};
    for (final entry in cas.cookies.entries) {
      if (entry.key != 'yjs.neu.edu.cn' &&
          !entry.key.endsWith('.yjs.neu.edu.cn')) {
        continue;
      }
      for (final part in entry.value.split(';')) {
        final trimmed = part.trim();
        final equals = trimmed.indexOf('=');
        if (equals <= 0) continue;
        final name = trimmed.substring(0, equals).trim();
        final value = trimmed.substring(equals + 1).trim();
        if (name.isNotEmpty && value.isNotEmpty) {
          cookies[name] = value;
        }
      }
    }
    return fetchWithCookies(
      studentId: (studentId ?? '').trim().isNotEmpty
          ? studentId!.trim()
          : username.trim(),
      cookies: cookies,
      dio: dio,
    );
  }

  /// 使用已建立的 `yjs.neu.edu.cn` Cookie jar 拉取完整成绩快照。
  ///
  /// 拆分出来便于测试注入 mock [Dio]。
  Future<GradesSnapshot> fetchWithCookies({
    required String studentId,
    required Map<String, String> cookies,
    Dio? dio,
  }) async {
    final jar = Map<String, String>.from(cookies);
    final client = dio ?? _createDio();
    final ownsClient = dio == null;
    try {
      final baseHeaders = <String, String>{
        'X-Requested-With': 'XMLHttpRequest',
        'Origin': 'https://yjs.neu.edu.cn',
        'Referer': service,
        'Content-Type': Headers.formUrlEncodedContentType,
        'Accept': 'application/json, text/javascript, */*; q=0.01',
      };

      final infoResponse = await client.post<String>(
        '/gsapp/sys/yjsemaphome/modules/pubWork/getUserInfo.do',
        data: '',
        options: Options(headers: {
          ...baseHeaders,
          'cookie': _cookieHeader(jar),
        }),
      );
      _captureCookies(jar, infoResponse.headers);
      final userInfo = _decodeMap(infoResponse.data);
      final userData = userInfo?['data'];
      final roleId = userData is Map ? _firstRoleId(userData['grouplist']) : null;
      if (roleId == null || roleId.isEmpty) {
        throw const GradesQueryException('该账号没有研究生系统身份');
      }

      final roleResponse = await client.post<String>(
        '/gsapp/sys/yjsemaphome/modules/pubWork/changeAppRole_yjs.do',
        data: {'_yhz': roleId},
        options: Options(headers: {
          ...baseHeaders,
          'cookie': _cookieHeader(jar),
        }),
      );
      _captureCookies(jar, roleResponse.headers);

      final appsResponse = await client.post<String>(
        '/gsapp/sys/yjsemaphome/modules/pubWork/getCanVisitAppList.do',
        data: 'KEYWORD=',
        options: Options(headers: {
          ...baseHeaders,
          'cookie': _cookieHeader(jar),
        }),
      );
      _captureCookies(jar, appsResponse.headers);
      final appsJson = _decodeMap(appsResponse.data);
      final gradeApp = _findGradeApp(appsJson);
      final appCode = gradeApp?.appCode ?? 'wdcjapp';
      final appIndex = gradeApp?.appIndex;

      final shellUrl = _shellUrl(appCode, roleId, appIndex);
      final shellResponse = await client.get<String>(
        shellUrl,
        options: Options(headers: {
          'cookie': _cookieHeader(jar),
          'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
          'Referer': service,
        }),
      );
      _captureCookies(jar, shellResponse.headers);
      jar.putIfAbsent('EMAP_LANG', () => 'zh');

      final candidates = _buildGradeEndpointCandidates(appCode);
      String? resolvedEndpoint;
      String? resolvedAppCode;
      List<Map<String, dynamic>> rawGradeRows = const [];

      for (final path in candidates) {
        final pageResult = await _fetchAllGradeRows(
          dio: client,
          headers: baseHeaders,
          cookies: jar,
          referer: 'https://yjs.neu.edu.cn$shellUrl',
          path: path,
        );
        if (pageResult != null) {
          resolvedEndpoint = path;
          resolvedAppCode = _extractAppCode(path) ?? appCode;
          rawGradeRows = pageResult;
          break;
        }
      }

      if (resolvedEndpoint == null) {
        throw const GradesQueryException('未能读取研究生教务成绩接口，请确认已连接校园网或 VPN 后重试');
      }

      List<Map<String, dynamic>> levelRows = const [];
      if (rawGradeRows.isNotEmpty && _needsGradeDictionary(rawGradeRows)) {
        levelRows = await _fetchGradeDictionary(
          dio: client,
          headers: baseHeaders,
          cookies: jar,
          referer: 'https://yjs.neu.edu.cn$shellUrl',
          appCode: resolvedAppCode ?? appCode,
        );
      }

      final graded = YjsGradesParser.parseGradeRows(
        rawGradeRows,
        levelRows: levelRows,
      );

      final selected = await _fetchSelectedCoursesBestEffort(
        dio: client,
        headers: baseHeaders,
        cookies: jar,
        roleId: roleId,
        hintedTerm: _inferTermHint(userData),
      );

      final merged = YjsGradesParser.mergeCourses(
        graded: graded,
        selected: selected,
      );

      final trainingPlan = await _fetchTrainingPlanBestEffort(
        dio: client,
        headers: baseHeaders,
        cookies: jar,
        roleId: roleId,
        appsJson: appsJson,
      );

      return GradesSnapshot(
        studentId: studentId.trim(),
        updatedAt: DateTime.now(),
        courses: merged,
        trainingPlan: trainingPlan,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  Dio _createDio() => Dio(
    BaseOptions(
      baseUrl: 'https://yjs.neu.edu.cn',
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 40),
      responseType: ResponseType.plain,
      followRedirects: true,
      validateStatus: (status) => status != null && status < 500,
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/157.0.0.0 Safari/537.36 Edg/157.0.0.0',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
      },
    ),
  );

  List<String> _buildGradeEndpointCandidates(String appCode) {
    final result = <String>[
      '/gsapp/sys/wdcjapp/modules/wdcj/xscjcx.do',
      if (appCode != 'wdcjapp') ...[
        '/gsapp/sys/$appCode/modules/wdcj/xscjcx.do',
        '/gsapp/sys/$appCode/modules/xscjcx/xscjcx_dqx.do',
      ],
      ..._defaultGradeEndpoints,
    ];
    final unique = <String>[];
    for (final path in result) {
      if (!unique.contains(path)) unique.add(path);
    }
    return unique;
  }

  Future<List<Map<String, dynamic>>?> _fetchAllGradeRows({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String referer,
    required String path,
  }) async {
    final allRows = <Map<String, dynamic>>[];
    final seenWids = <String>{};
    int? expectedTotal;

    for (var page = 1; page <= _maxPages; page++) {
      Response<String> response;
      try {
        response = await dio.post<String>(
          path,
          data: 'pageSize=$_pageSize&pageNumber=$page',
          options: Options(headers: {
            ...headers,
            'cookie': _cookieHeader(cookies),
            'Referer': referer,
          }),
        );
      } catch (error) {
        debugPrint('[yjs_grades] endpoint $path page $page failed: $error');
        return page == 1 ? null : allRows;
      }
      _captureCookies(cookies, response.headers);
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 400) {
        return page == 1 ? null : allRows;
      }
      final body = response.data ?? '';
      if (body.trim().isEmpty || body.contains('<html')) {
        return page == 1 ? null : allRows;
      }
      final decoded = _decodeMap(body);
      if (decoded == null) return page == 1 ? null : allRows;
      final code = '${decoded['code'] ?? ''}'.trim();
      if (code == '404' || code == '500') return page == 1 ? null : allRows;

      final table = YjsGradesParser.extractTable(decoded);
      if (table == null) return page == 1 ? null : allRows;

      expectedTotal ??= table.totalSize;
      if (table.rows.isEmpty) break;

      var addedInPage = 0;
      for (final row in table.rows) {
        final wid = '${row['WID'] ?? row['ID'] ?? ''}'.trim();
        if (wid.isNotEmpty && !seenWids.add(wid)) continue;
        allRows.add(row);
        addedInPage++;
      }

      if (addedInPage == 0) break;
      if (expectedTotal != null && allRows.length >= expectedTotal) break;
      if (table.rows.length < _pageSize && expectedTotal == null) break;
    }

    return allRows;
  }

  bool _needsGradeDictionary(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final system = '${row['CJFZDM'] ?? ''}'.trim();
      if (system.isNotEmpty && system != '0') return true;
      final scoreText = YjsGradesParser.rawScoreDisplay(row);
      if (scoreText.isNotEmpty && double.tryParse(scoreText) == null) {
        return true;
      }
    }
    return false;
  }

  Future<List<Map<String, dynamic>>> _fetchGradeDictionary({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String referer,
    required String appCode,
  }) async {
    try {
      final response = await dio.post<String>(
        '/gsapp/sys/$appCode/modules/wdcj/cjfzdjcx.do',
        data: '',
        options: Options(headers: {
          ...headers,
          'cookie': _cookieHeader(cookies),
          'Referer': referer,
        }),
      );
      _captureCookies(cookies, response.headers);
      if ((response.statusCode ?? 0) < 200 || (response.statusCode ?? 0) >= 400) {
        return const [];
      }
      final decoded = _decodeMap(response.data);
      if (decoded == null) return const [];
      final table = YjsGradesParser.extractTable(decoded, preferredKey: 'cjfzdjcx');
      return table?.rows ?? const [];
    } catch (error) {
      debugPrint('[yjs_grades] grade dictionary skipped: $error');
      return const [];
    }
  }

  Future<List<CourseGrade>> _fetchSelectedCoursesBestEffort({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String roleId,
    required String? hintedTerm,
  }) async {
    try {
      final appUrl =
          '/gsapp/sys/wdkbapp/*default/index.do?THEME=blue&min=1'
          '&_yhz=${Uri.encodeQueryComponent(roleId)}';
      final shell = await dio.get<String>(
        appUrl,
        options: Options(headers: {
          'cookie': _cookieHeader(cookies),
          'Referer': service,
        }),
      );
      _captureCookies(cookies, shell.headers);
      final referer = 'https://yjs.neu.edu.cn$appUrl';

      final terms = await _fetchOpenTerms(
        dio: dio,
        headers: headers,
        cookies: cookies,
        referer: referer,
        hintedTerm: hintedTerm,
      );

      final result = <CourseGrade>[];
      for (final term in terms) {
        final taskRows = await _postTableRows(
          dio: dio,
          headers: headers,
          cookies: cookies,
          referer: referer,
          path: '/gsapp/sys/wdkbapp/modules/xskcb/xsjxrwcx.do',
          data: 'XNXQDM=${Uri.encodeQueryComponent(term)}',
          preferredKey: 'xsjxrwcx',
        );
        List<Map<String, dynamic>> rows = taskRows;
        if (rows.isEmpty) {
          rows = await _postTableRows(
            dio: dio,
            headers: headers,
            cookies: cookies,
            referer: referer,
            path: '/gsapp/sys/wdkbapp/modules/xskcb/xspkjgcx.do',
            data: 'XNXQDM=${Uri.encodeQueryComponent(term)}&*order=-ZCBH',
            preferredKey: 'xspkjgcx',
          );
        }
        if (rows.isNotEmpty) {
          result.addAll(
            YjsGradesParser.parseSelectedRows(rows, fallbackTermCode: term),
          );
          break;
        }
      }
      return result;
    } catch (error) {
      debugPrint('[yjs_grades] selected courses skipped: $error');
      return const [];
    }
  }

  Future<List<String>> _fetchOpenTerms({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String referer,
    required String? hintedTerm,
  }) async {
    final rows = await _postTableRows(
      dio: dio,
      headers: headers,
      cookies: cookies,
      referer: referer,
      path: '/gsapp/sys/wdkbapp/modules/xskcb/kfdxnxqcx.do',
      data: '',
      preferredKey: 'kfdxnxqcx',
    );
    final ordered = <String>[];
    String? current;
    final all = <String>[];
    for (final row in rows) {
      final code = YjsGradesParser._pick(row, const ['DM', 'XNXQDM']);
      if (!RegExp(r'^\d{5}$').hasMatch(code)) continue;
      if (!all.contains(code)) all.add(code);
      if ('${row['SFDQXQ'] ?? ''}'.trim() == '1') current = code;
    }
    all.sort((a, b) => b.compareTo(a));
    if (current != null) ordered.add(current);
    if (hintedTerm != null && !ordered.contains(hintedTerm)) {
      ordered.add(hintedTerm);
    }
    for (final code in all) {
      if (!ordered.contains(code)) ordered.add(code);
    }
    if (ordered.isEmpty) {
      ordered.add(_defaultCurrentTermCode(DateTime.now()));
    }
    return ordered.take(2).toList();
  }

  Future<List<Map<String, dynamic>>> _postTableRows({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String referer,
    required String path,
    required String data,
    String? preferredKey,
  }) async {
    try {
      final response = await dio.post<String>(
        path,
        data: data,
        options: Options(headers: {
          ...headers,
          'cookie': _cookieHeader(cookies),
          'Referer': referer,
        }),
      );
      _captureCookies(cookies, response.headers);
      if ((response.statusCode ?? 0) < 200 || (response.statusCode ?? 0) >= 400) {
        return const [];
      }
      final decoded = _decodeMap(response.data);
      if (decoded == null) return const [];
      final table = YjsGradesParser.extractTable(
        decoded,
        preferredKey: preferredKey,
      );
      return table?.rows ?? const [];
    } catch (error) {
      debugPrint('[yjs_grades] helper $path failed: $error');
      return const [];
    }
  }

  Future<GraduateTrainingPlan?> _fetchTrainingPlanBestEffort({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String roleId,
    required Map<String, dynamic>? appsJson,
  }) async {
    try {
      final planApp = _findTrainingPlanApp(appsJson);
      final candidates = <({String appCode, String menuCode, String? appIndex})>[
        if (planApp != null)
          (
            appCode: planApp.appCode,
            menuCode: (planApp.menuCode != null && planApp.menuCode!.isNotEmpty)
                ? planApp.menuCode!
                : 'wdpyjh',
            appIndex: planApp.appIndex,
          ),
        (appCode: 'wdpyjhapp', menuCode: 'wdpyjh', appIndex: null),
      ];
      final uniqueCandidates =
          <({String appCode, String menuCode, String? appIndex})>[];
      final seenKeys = <String>{};
      for (final c in candidates) {
        if (seenKeys.add('${c.appCode}|${c.menuCode}')) {
          uniqueCandidates.add(c);
        }
      }

      for (final candidate in uniqueCandidates) {
        final shellUrl = _shellUrl(
          candidate.appCode,
          roleId,
          candidate.appIndex,
        );
        try {
          final shellResp = await dio.get<String>(
            shellUrl,
            options: Options(headers: {
              'cookie': _cookieHeader(cookies),
              'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
              'Referer': service,
            }),
          );
          _captureCookies(cookies, shellResp.headers);
        } catch (error) {
          debugPrint(
            '[yjs_grades] plan shell ${candidate.appCode} failed: $error',
          );
        }
        final referer = 'https://yjs.neu.edu.cn$shellUrl';
        final base =
            '/gsapp/sys/${Uri.encodeComponent(candidate.appCode)}'
            '/modules/${Uri.encodeComponent(candidate.menuCode)}';

        final infoJson = await _fetchPlanEndpointJson(
          dio: dio,
          headers: headers,
          cookies: cookies,
          referer: referer,
          path: '$base/wdxx.do',
        );
        final statsJson = await _fetchPlanEndpointJson(
          dio: dio,
          headers: headers,
          cookies: cookies,
          referer: referer,
          path: '$base/wdkclbtj.do',
        );
        final coursesJson = await _fetchPlanEndpointJson(
          dio: dio,
          headers: headers,
          cookies: cookies,
          referer: referer,
          path: '$base/wdfakcxx.do',
        );

        final parsed = YjsGradesParser.parseTrainingPlan(
          infoJson: infoJson,
          statsJson: statsJson,
          coursesJson: coursesJson,
        );
        if (parsed != null) return parsed;
      }
      return null;
    } catch (error) {
      debugPrint('[yjs_grades] training plan skipped: $error');
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchPlanEndpointJson({
    required Dio dio,
    required Map<String, String> headers,
    required Map<String, String> cookies,
    required String referer,
    required String path,
  }) async {
    Future<Map<String, dynamic>?> tryRequest({required bool post}) async {
      try {
        final response = post
            ? await dio.post<String>(
                path,
                data: '',
                options: Options(headers: {
                  ...headers,
                  'cookie': _cookieHeader(cookies),
                  'Referer': referer,
                }),
              )
            : await dio.get<String>(
                path,
                options: Options(headers: {
                  'cookie': _cookieHeader(cookies),
                  'Referer': referer,
                  'X-Requested-With': 'XMLHttpRequest',
                  'Accept': 'application/json, text/javascript, */*; q=0.01',
                }),
              );
        _captureCookies(cookies, response.headers);
        final status = response.statusCode ?? 0;
        if (status < 200 || status >= 400) return null;
        final body = response.data ?? '';
        if (body.trim().isEmpty || body.contains('<html')) return null;
        final decoded = _decodeMap(body);
        if (decoded == null) return null;
        if (_isValidPlanPayload(decoded)) return decoded;
        return null;
      } catch (error) {
        debugPrint(
          '[yjs_grades] plan endpoint ${post ? "POST" : "GET"} $path failed: $error',
        );
        return null;
      }
    }

    final getResult = await tryRequest(post: false);
    if (getResult != null) return getResult;
    return tryRequest(post: true);
  }

  bool _isValidPlanPayload(Map<String, dynamic> decoded) {
    if (decoded.containsKey('success')) {
      return decoded['success'] == true;
    }
    final code = '${decoded['code'] ?? ''}'.trim();
    if (code == '404' || code == '500') return false;
    if (code == '0' && decoded['datas'] != null) return true;
    return decoded.containsKey('reMapData') ||
        decoded.containsKey('reListData') ||
        decoded.containsKey('fakcxx');
  }

  ({String appCode, String? appIndex, String? menuCode})? _findTrainingPlanApp(
    Object? root,
  ) {
    final matches =
        <({String appCode, String? appIndex, String? menuCode, int priority})>[];
    void walk(Object? node) {
      if (node is Map) {
        final code = '${node['YYDM'] ?? ''}'.trim();
        final name = '${node['YYMC'] ?? ''}'.trim();
        if (code.isNotEmpty) {
          int? priority;
          if (code == 'wdpyjhapp') {
            priority = 0;
          } else if (code.startsWith('wdpyjh') ||
              code == 'grpyjhapp' ||
              code == 'pyjhapp') {
            priority = 1;
          } else if ((name.contains('培养计划') || name.contains('个人培养')) &&
              !name.contains('审批') &&
              !name.contains('维护')) {
            priority = 2;
          }
          if (priority != null) {
            String? index;
            String? menuCode;
            final menus = node['caidanList'];
            if (menus is List && menus.isNotEmpty && menus.first is Map) {
              final firstMenu = menus.first as Map;
              final rawIndex = firstMenu['index'];
              if (rawIndex is String && rawIndex.trim().isNotEmpty) {
                index = rawIndex.trim();
              }
              final rawMenu = firstMenu['caidandm'];
              if (rawMenu is String && rawMenu.trim().isNotEmpty) {
                menuCode = rawMenu.trim();
              }
            }
            matches.add((
              appCode: code,
              appIndex: index,
              menuCode: menuCode,
              priority: priority,
            ));
          }
        }
        for (final value in node.values) {
          walk(value);
        }
      } else if (node is List) {
        for (final value in node) {
          walk(value);
        }
      }
    }

    walk(root);
    if (matches.isEmpty) return null;
    matches.sort((a, b) => a.priority.compareTo(b.priority));
    final best = matches.first;
    return (
      appCode: best.appCode,
      appIndex: best.appIndex,
      menuCode: best.menuCode,
    );
  }

  ({String appCode, String? appIndex})? _findGradeApp(Object? root) {
    final matches = <({String appCode, String? appIndex, int priority})>[];
    void walk(Object? node) {
      if (node is Map) {
        final code = '${node['YYDM'] ?? ''}'.trim();
        final name = '${node['YYMC'] ?? ''}'.trim();
        if (code.isNotEmpty) {
          int? priority;
          if (code == 'wdcjapp') {
            priority = 0;
          } else if (code == 'xscjglapp' || code == 'cjcxapp') {
            priority = 1;
          } else if (name.contains('成绩') && !name.contains('录入')) {
            priority = 2;
          }
          if (priority != null) {
            String? index;
            final menus = node['caidanList'];
            if (menus is List && menus.isNotEmpty && menus.first is Map) {
              final rawIndex = (menus.first as Map)['index'];
              if (rawIndex is String && rawIndex.trim().isNotEmpty) {
                index = rawIndex.trim();
              }
            }
            matches.add((appCode: code, appIndex: index, priority: priority));
          }
        }
        for (final value in node.values) {
          walk(value);
        }
      } else if (node is List) {
        for (final value in node) {
          walk(value);
        }
      }
    }

    walk(root);
    if (matches.isEmpty) return null;
    matches.sort((a, b) => a.priority.compareTo(b.priority));
    final best = matches.first;
    return (appCode: best.appCode, appIndex: best.appIndex);
  }

  String _shellUrl(String appCode, String roleId, String? appIndex) {
    final buf = StringBuffer(
      '/gsapp/sys/${Uri.encodeComponent(appCode)}/*default/index.do?min=1'
      '&_yhz=${Uri.encodeQueryComponent(roleId)}',
    );
    if (appIndex != null && appIndex.isNotEmpty) {
      buf.write('&gid_=${Uri.encodeQueryComponent(appIndex)}');
    }
    return buf.toString();
  }

  String? _extractAppCode(String path) {
    final match = RegExp(r'/gsapp/sys/([^/]+)/').firstMatch(path);
    return match?.group(1);
  }

  String? _inferTermHint(Object? data) {
    if (data is! Map) return null;
    final words = '${data['welcomeWords'] ?? ''}';
    final match = RegExp(r'(\d{4})\s*[-–]\s*\d{4}\s*(秋|春|夏)').firstMatch(words);
    if (match != null) {
      final year = match.group(1)!;
      final suffix = switch (match.group(2)) {
        '秋' => '1',
        '春' => '2',
        '夏' => '3',
        _ => '1',
      };
      return '$year$suffix';
    }
    return null;
  }

  String _defaultCurrentTermCode(DateTime now) {
    // 8–12 月归当年秋季学期 (YYYY1)，1 月归上年秋季学期，2–7 月归上年春季学期 (YYYY-1)2。
    if (now.month >= 8) return '${now.year}1';
    if (now.month == 1) return '${now.year - 1}1';
    return '${now.year - 1}2';
  }

  Map<String, dynamic>? _decodeMap(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (error) {
      debugPrint('[yjs_grades] JSON decode failed: $error');
      return null;
    }
  }

  String? _firstRoleId(Object? rawGroups) {
    dynamic groups = rawGroups;
    if (groups is String) {
      if (groups.trim().isEmpty) return null;
      try {
        groups = jsonDecode(groups);
      } catch (_) {
        return null;
      }
    }
    if (groups is! List || groups.isEmpty) return null;
    final first = groups.first;
    if (first is! Map) return null;
    for (final key in const ['ROLEID', 'roleId', 'id', 'yhzid']) {
      final value = first[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  String _cookieHeader(Map<String, String> cookies) =>
      cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

  void _captureCookies(Map<String, String> cookies, Headers headers) {
    final rawHeaders = headers['set-cookie'];
    if (rawHeaders == null) return;
    for (final raw in rawHeaders) {
      for (final part in raw.split(RegExp(r',(?=[^;]+=)'))) {
        final first = part.split(';').first.trim();
        final equals = first.indexOf('=');
        if (equals <= 0) continue;
        final name = first.substring(0, equals).trim();
        final value = first.substring(equals + 1).trim();
        if (name.isNotEmpty && value.isNotEmpty) cookies[name] = value;
      }
    }
  }
}

/// 解析 `yjs.neu.edu.cn` EMAP 成绩与选课响应的纯工具类。
abstract final class YjsGradesParser {
  /// 从 EMAP 信封 `{"code":"0","datas":{"<action>":{"rows":[...],"totalSize":N}}}`
  /// 中提取表格行与总条数；无合法表结构时返回 null。
  static ({List<Map<String, dynamic>> rows, int? totalSize})? extractTable(
    Map<String, dynamic> root, {
    String? preferredKey,
  }) {
    final datas = root['datas'];
    if (datas is List) {
      final rows = datas
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      return (rows: rows, totalSize: rows.length);
    }
    if (datas is! Map) return null;

    Map<String, dynamic>? candidate;
    if (preferredKey != null && datas[preferredKey] is Map) {
      candidate = Map<String, dynamic>.from(datas[preferredKey] as Map);
    } else {
      for (final value in datas.values) {
        if (value is Map && value['rows'] is List) {
          candidate = Map<String, dynamic>.from(value);
          break;
        }
      }
    }
    if (candidate == null) return null;
    final rawRows = candidate['rows'];
    if (rawRows is! List) return null;
    final rows = rawRows
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
    final total = _asInt(candidate['totalSize']);
    return (rows: rows, totalSize: total);
  }

  /// 读取成绩行中原始的显示文本。
  static String rawScoreDisplay(Map<String, dynamic> row) => _pick(row, const [
    'CJXSZ',
    'XSZCJMC',
    'ZCJ',
    'CJ',
    'KCCJ',
  ]);

  /// 解析 `wdcjapp` 成绩行并结合可选分制等级字典补全显示值、折算分与绩点。
  static List<CourseGrade> parseGradeRows(
    List<Map<String, dynamic>> rows, {
    List<Map<String, dynamic>> levelRows = const [],
  }) {
    final seenIds = <String>{};
    final result = <CourseGrade>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final courseName = _pick(row, const ['KCMC', 'KCM', 'COURSE_NAME']);
      if (courseName.isEmpty) continue;

      final courseCode = _pick(row, const ['KCDM', 'KCH', 'COURSE_CODE']);
      final termCode = _pick(row, const ['XNXQDM', 'XNXQ']);
      final termDisplay = _pick(row, const ['XNXQDM_DISPLAY', 'XNXQMC']);
      final termName = termDisplay.isNotEmpty
          ? termDisplay
          : formatGradeTermName(termCode);

      final scoreSystemCode = _pick(row, const ['CJFZDM']);
      final scoreSystemDisplay = _pick(row, const [
        'CJFZDM_DISPLAY',
        'CJFZMC',
      ]);
      final rawCode = _pick(row, const ['CJ']);
      final level = _matchLevel(
        levelRows: levelRows,
        systemCode: scoreSystemCode,
        rawCode: rawCode,
        displayed: _pick(row, const ['CJXSZ', 'XSZCJMC']),
      );

      final scoreText = _firstNonEmpty([
        _pick(row, const ['CJXSZ', 'XSZCJMC']),
        level != null ? _pick(level, const ['MC']) : '',
        _pick(row, const ['ZCJ', 'CJ', 'KCCJ']),
      ]);
      if (scoreText.isEmpty) continue;

      final directNumeric = _parseHundredScore(scoreText) ??
          _parseHundredScore(_pick(row, const ['ZCJ', 'KCCJ']));
      final equivScore = _parseHundredScore(
            _pick(row, const ['DYBFZCJ', 'BFZCJ']),
          ) ??
          (level != null
              ? _parseHundredScore(_pick(level, const ['DYBFZCJ']))
              : null);
      final gradePoint = _asDouble(
            _pick(row, const ['JDZ', 'JD', 'GP', 'KCJD']),
          ) ??
          (level != null
              ? _asDouble(_pick(level, const ['DYJDZ', 'JDZ']))
              : null);

      final sfyx = _pick(row, const ['SFYX', 'SFYX_DISPLAY']);
      final isEffective = sfyx != '0' && sfyx != '否' && sfyx.toUpperCase() != 'N';

      final sfjg = _pick(row, const ['SFJG', 'SFTG', 'SFJG_DISPLAY']);
      final isPassed = _resolvePassed(
        sfjg: sfjg,
        scoreText: scoreText,
        numericScore: directNumeric ?? equivScore,
      );

      final credits = _asDouble(_pick(row, const ['XF', 'KCXF', 'CREDIT']));
      final hours = _asDouble(_pick(row, const ['XS', 'ZXS', 'KCXS', 'HOURS']));

      final baseId = _firstNonEmpty([
        _pick(row, const ['WID', 'ID']),
        '${termCode}_${courseCode.isNotEmpty ? courseCode : normalizeCourseKey(courseName)}',
      ]);
      final id = seenIds.add(baseId) ? baseId : '$baseId#$i';

      result.add(
        CourseGrade(
          id: id,
          courseCode: courseCode,
          courseName: courseName,
          termCode: termCode,
          termName: termName,
          credits: credits,
          hours: hours,
          status: CourseGradeStatus.graded,
          scoreText: scoreText,
          numericScore: directNumeric,
          equivalentScore: equivScore,
          gradePoint: gradePoint,
          scoreSystem: scoreSystemDisplay.isNotEmpty
              ? scoreSystemDisplay
              : scoreSystemCode,
          isPassed: isPassed,
          isEffective: isEffective,
          category: _pick(row, const ['KCLBMC', 'KCLBDM_DISPLAY', 'KCLB']),
          nature: _pick(row, const ['KCXZMC', 'KCXZDM_DISPLAY', 'KCXZ']),
          studyMode: _pick(row, const ['XDFSMC', 'XDFSDM_DISPLAY', 'CXCKDM_DISPLAY']),
          examType: _pick(row, const [
            'KSLXMC',
            'KSLXDM_DISPLAY',
            'KHFSMC',
            'KHFSDM_DISPLAY',
          ]),
          teacher: _pick(row, const ['RKJS', 'SKJS', 'JSXM', 'DGJS']),
          publishedAt: _extractDate(_pick(row, const ['FBSJ', 'LRRQ', 'CZSJ'])),
          remark: _pick(row, const ['BZSM', 'BZ']),
        ),
      );
    }
    return result;
  }

  /// 解析 `wdpyjhapp` 的培养方案信息、分类学分要求与方案课程明细。
  ///
  /// 兼容零框架信封（`{success, reMapData, reListData, fakcxx}`）与标准
  /// EMAP `datas` 信封（`{code: '0', datas: ...}`）。均无有效数据时返回 null。
  static GraduateTrainingPlan? parseTrainingPlan({
    Map<String, dynamic>? infoJson,
    Map<String, dynamic>? statsJson,
    Map<String, dynamic>? coursesJson,
  }) {
    var info = const GraduateTrainingPlanInfo();
    if (infoJson != null) {
      Map<String, dynamic>? infoRow;
      final reMap = infoJson['reMapData'];
      if (reMap is Map) {
        final xsxx = reMap['XSXX'];
        if (xsxx is Map) {
          infoRow = Map<String, dynamic>.from(xsxx);
        } else {
          infoRow = Map<String, dynamic>.from(reMap);
        }
      } else {
        final table = extractTable(infoJson);
        if (table != null && table.rows.isNotEmpty) {
          infoRow = table.rows.first;
        } else if (infoJson['datas'] is Map) {
          infoRow = Map<String, dynamic>.from(infoJson['datas'] as Map);
        }
      }
      if (infoRow != null) {
        info = GraduateTrainingPlanInfo(
          planName: _pick(infoRow, const ['FAMC', 'PYFAMC']),
          planCode: _pick(infoRow, const ['FADM', 'PYFADM']),
          major: _pick(infoRow, const ['ZYDM_DISPLAY', 'ZYMC']),
          college: _pick(infoRow, const ['YXDM_DISPLAY', 'YXMC']),
          grade: _pick(infoRow, const ['NJDM_DISPLAY', 'NJ']),
          degreeLevel: _pick(infoRow, const ['PYCCDM_DISPLAY', 'PYCCMC']),
          auditStatus: _pick(infoRow, const ['SHZT_DISPLAY', 'SHZTMC']),
        );
      }
    }

    var requiredTotal = 0.0;
    final categories = <TrainingCategoryRequirement>[];
    if (statsJson != null) {
      final reMap = statsJson['reMapData'];
      if (reMap is Map) {
        requiredTotal = _asDouble(reMap['ZDXF']) ?? 0;
      }
      final rawList = statsJson['reListData'] is List
          ? statsJson['reListData'] as List
          : extractTable(statsJson)?.rows;
      if (rawList != null) {
        for (final entry in rawList) {
          if (entry is! Map) continue;
          final row = Map<String, dynamic>.from(entry);
          final code = _pick(row, const ['DM', 'KCLBDM']);
          final name = _pick(row, const ['MC', 'KCLBDM_DISPLAY', 'KCLBMC']);
          if (code.isEmpty && name.isEmpty) continue;
          final req = _asDouble(_pick(row, const ['ZDXF', 'YQXF'])) ?? 0;
          categories.add(
            TrainingCategoryRequirement(
              code: code.isNotEmpty ? code : name,
              name: name.isNotEmpty ? name : code,
              requiredCredits: req >= 0 ? req : 0,
              plannedCredits: _asDouble(_pick(row, const ['YXXF'])),
              plannedCourseCount: _asInt(row['YXMS']),
            ),
          );
        }
      }
    }

    final courses = <TrainingPlanCourse>[];
    if (coursesJson != null) {
      final rawList = coursesJson['fakcxx'] is List
          ? coursesJson['fakcxx'] as List
          : (coursesJson['reListData'] is List
                ? coursesJson['reListData'] as List
                : extractTable(coursesJson)?.rows);
      if (rawList != null) {
        for (final entry in rawList) {
          if (entry is! Map) continue;
          final row = Map<String, dynamic>.from(entry);
          final courseName = _pick(row, const ['KCMC', 'KCM']);
          final courseCode = _pick(row, const ['KCDM', 'KCH']);
          if (courseName.isEmpty && courseCode.isEmpty) continue;
          final sfkzyDisplay = _pick(row, const ['SFKZY_DISPLAY']);
          final sfkzy = _pick(row, const ['SFKZY']);
          final outOfPlan = sfkzyDisplay == '方案外' || sfkzy == '0';
          final credits = _asDouble(_pick(row, const ['XF', 'KCXF'])) ?? 0;
          courses.add(
            TrainingPlanCourse(
              courseCode: courseCode,
              courseName: courseName,
              categoryCode: _pick(row, const ['KCLBDM', 'DM']),
              categoryName: _pick(row, const ['KCLBDM_DISPLAY', 'KCLBMC']),
              credits: credits >= 0 ? credits : 0,
              outOfPlan: outOfPlan,
              remark: _pick(row, const ['BZ', 'BZSM']),
              stage: _pick(row, const ['KCSYCC_DISPLAY']),
            ),
          );
        }
      }
    }

    final plan = GraduateTrainingPlan(
      info: info,
      requiredTotalCredits: requiredTotal >= 0 ? requiredTotal : 0,
      categories: categories,
      courses: courses,
    );
    return plan.hasData ? plan : null;
  }

  /// 解析选课 / 排课表行，去重生成 `pending` 待出分课程列表。
  static List<CourseGrade> parseSelectedRows(
    List<Map<String, dynamic>> rows, {
    String fallbackTermCode = '',
  }) {
    final byKey = <String, CourseGrade>{};
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final courseName = _pick(row, const ['KCMC', 'KCM', 'COURSE_NAME']);
      if (courseName.isEmpty) continue;
      final courseCode = _pick(row, const ['KCDM', 'KCH', 'COURSE_CODE']);
      final termCode = _firstNonEmpty([
        _pick(row, const ['XNXQDM', 'XNXQ']),
        fallbackTermCode,
      ]);
      final termName = _firstNonEmpty([
        _pick(row, const ['XNXQDM_DISPLAY', 'XNXQMC']),
        formatGradeTermName(termCode),
      ]);
      final dedupKey = courseCode.isNotEmpty
          ? '${termCode}_code_${courseCode.toLowerCase()}'
          : '${termCode}_name_${normalizeCourseKey(courseName)}';
      if (byKey.containsKey(dedupKey)) continue;

      byKey[dedupKey] = CourseGrade(
        id: 'pending_$dedupKey',
        courseCode: courseCode,
        courseName: courseName,
        termCode: termCode,
        termName: termName,
        credits: _asDouble(_pick(row, const ['XF', 'KCXF', 'CREDIT'])),
        hours: _asDouble(_pick(row, const ['XS', 'ZXS', 'KCXS', 'HOURS'])),
        status: CourseGradeStatus.pending,
        category: _pick(row, const ['KCLBMC', 'KCLBDM_DISPLAY', 'KCLB']),
        nature: _pick(row, const ['KCXZMC', 'KCXZDM_DISPLAY', 'KCXZ']),
        examType: _pick(row, const [
          'KSLXMC',
          'KSLXDM_DISPLAY',
          'KHFSMC',
          'KHFSDM_DISPLAY',
        ]),
        teacher: _pick(row, const ['RKJS', 'SKJS', 'JSXM', 'DGJS']),
      );
    }
    return byKey.values.toList();
  }

  /// 将已出分课程与已选课程合并：
  /// - 同课程已出分时优先保留成绩记录，并用选课信息补全空缺的教师/学分/学时/类别；
  /// - 仅尚未出分的已选课程追加为 `pending`。
  static List<CourseGrade> mergeCourses({
    required List<CourseGrade> graded,
    required List<CourseGrade> selected,
  }) {
    if (selected.isEmpty) return graded;
    final merged = List<CourseGrade>.from(graded);
    final byCode = <String, int>{};
    final byName = <String, int>{};

    for (var i = 0; i < merged.length; i++) {
      final course = merged[i];
      if (course.courseCode.trim().isNotEmpty) {
        byCode['${course.termCode.trim()}|${course.courseCode.trim().toLowerCase()}'] = i;
      }
      byName['${course.termCode.trim()}|${normalizeCourseKey(course.courseName)}'] = i;
    }

    for (final candidate in selected) {
      final term = candidate.termCode.trim();
      final codeKey = candidate.courseCode.trim().isNotEmpty
          ? '$term|${candidate.courseCode.trim().toLowerCase()}'
          : null;
      final nameKey = '$term|${normalizeCourseKey(candidate.courseName)}';

      final matchedIndex =
          (codeKey != null ? byCode[codeKey] : null) ?? byName[nameKey];
      if (matchedIndex != null) {
        final existing = merged[matchedIndex];
        merged[matchedIndex] = existing.copyWith(
          credits: existing.credits ?? candidate.credits,
          hours: existing.hours ?? candidate.hours,
          teacher: existing.teacher.isNotEmpty
              ? existing.teacher
              : candidate.teacher,
          category: existing.category.isNotEmpty
              ? existing.category
              : candidate.category,
          nature: existing.nature.isNotEmpty
              ? existing.nature
              : candidate.nature,
          examType: existing.examType.isNotEmpty
              ? existing.examType
              : candidate.examType,
        );
        continue;
      }

      final newIndex = merged.length;
      merged.add(candidate);
      if (codeKey != null) byCode[codeKey] = newIndex;
      byName[nameKey] = newIndex;
    }

    return merged;
  }

  static Map<String, dynamic>? _matchLevel({
    required List<Map<String, dynamic>> levelRows,
    required String systemCode,
    required String rawCode,
    required String displayed,
  }) {
    if (levelRows.isEmpty) return null;
    final matches = <Map<String, dynamic>>[];
    for (final level in levelRows) {
      final levelSystem = _pick(level, const ['CJFZDM']);
      if (systemCode.isNotEmpty &&
          levelSystem.isNotEmpty &&
          levelSystem != systemCode) {
        continue;
      }
      final dm = _pick(level, const ['DM']);
      final mc = _pick(level, const ['MC']);
      if ((rawCode.isNotEmpty && dm == rawCode) ||
          (displayed.isNotEmpty && mc == displayed)) {
        matches.add(level);
      }
    }
    return matches.length == 1 ? matches.first : null;
  }

  static bool _resolvePassed({
    required String sfjg,
    required String scoreText,
    required double? numericScore,
  }) {
    final normalizedFlag = sfjg.trim().toUpperCase();
    if (normalizedFlag == '0' ||
        normalizedFlag == '否' ||
        normalizedFlag == 'N') {
      return false;
    }
    if (normalizedFlag == '1' ||
        normalizedFlag == '是' ||
        normalizedFlag == 'Y') {
      return true;
    }
    if (scoreText.contains('不及格') ||
        scoreText.contains('不合格') ||
        scoreText.contains('未通过') ||
        scoreText.contains('旷考') ||
        scoreText.contains('缺考') ||
        scoreText.contains('作弊')) {
      return false;
    }
    if (numericScore != null && numericScore < 60) {
      return false;
    }
    return true;
  }

  static double? _parseHundredScore(String raw) {
    final value = _asDouble(raw);
    if (value == null || !value.isFinite || value < 0 || value > 100) {
      return null;
    }
    return value;
  }

  static String _extractDate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final match = RegExp(r'\d{4}[-/]\d{1,2}[-/]\d{1,2}').firstMatch(trimmed);
    if (match != null) return match.group(0)!.replaceAll('/', '-');
    return trimmed;
  }

  static String _pick(Map<String, dynamic> row, List<String> keys) {
    for (final key in keys) {
      final value = row[key];
      if (value != null && value.toString().trim().isNotEmpty) {
        return value.toString().trim();
      }
    }
    return '';
  }

  static String _firstNonEmpty(List<String> values) {
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }

  static double? _asDouble(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      final value = raw.toDouble();
      return value.isFinite ? value : null;
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final parsed = double.tryParse(text);
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  static int? _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }
}
