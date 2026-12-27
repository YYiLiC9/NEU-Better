import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/models/grade_models.dart';
import 'package:neu_better_pro/core/network/yjs_grades_client.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/grades/grades_cache.dart';
import 'package:neu_better_pro/features/grades/grades_feed.dart';
import 'package:neu_better_pro/features/timetable/timetable_models.dart';

class _MockYjsAdapter implements HttpClientAdapter {
  _MockYjsAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

ResponseBody _json(Object body, {int status = 200, List<String>? setCookie}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        'set-cookie': ?setCookie,
      },
    );

void main() {
  test('YjsGradesClient fetches paginated grades, dictionary, and pending courses', () async {
    final requestedPaths = <String>[];
    String? gradeCookieHeader;
    String? gradeReferer;

    final dio = Dio(BaseOptions(baseUrl: 'https://yjs.neu.edu.cn'));
    dio.httpClientAdapter = _MockYjsAdapter((options) {
      requestedPaths.add(options.path);
      if (options.path.endsWith('getUserInfo.do')) {
        return _json({
          'data': {
            'grouplist': [
              {'ROLEID': 'STUDENT_ROLE'},
            ],
            'welcomeWords': '今天是12月26日 星期六,2026-2027秋季学期 第16周',
          },
        });
      }
      if (options.path.endsWith('changeAppRole_yjs.do')) {
        return _json({'code': '0'}, setCookie: ['_yhz=STUDENT_ROLE; Path=/']);
      }
      if (options.path.endsWith('getCanVisitAppList.do')) {
        return _json({
          'data': [
            {
              'YYDM': 'wdcjapp',
              'YYMC': '我的成绩',
              'caidanList': [
                {'index': 'menu-grades-1'},
              ],
            },
          ],
        });
      }
      if (options.path.contains('/wdcjapp/*default/index.do')) {
        return ResponseBody.fromString(
          '<html>ok</html>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
            'set-cookie': ['_WEU=weu-token; Path=/'],
          },
        );
      }
      if (options.path == '/gsapp/sys/wdcjapp/modules/wdcj/xscjcx.do') {
        gradeCookieHeader = options.headers['cookie']?.toString();
        gradeReferer = options.headers['Referer']?.toString();
        final data = options.data.toString();
        if (RegExp(r'(?:^|&)pageNumber=1(?:&|$)').hasMatch(data)) {
          return _json({
            'code': '0',
            'datas': {
              'xscjcx': {
                'totalSize': 101,
                'pageNumber': 1,
                'rows': [
                  {
                    'WID': 'g1',
                    'KCDM': 'C001',
                    'KCMC': '高等工程数学',
                    'XNXQDM': '20261',
                    'XF': '3',
                    'CJFZDM': '0',
                    'CJXSZ': '91',
                    'SFJG': '1',
                    'SFYX': '1',
                    'KCLBMC': '学位必修',
                    'FBSJ': '2026-12-20 10:00:00',
                  },
                  {
                    'WID': 'g2',
                    'KCDM': 'C002',
                    'KCMC': '学术写作',
                    'XNXQDM': '20261',
                    'XF': '2',
                    'CJFZDM': '1',
                    'CJ': 'A',
                    'CJXSZ': '优秀',
                    'SFJG': '1',
                    'SFYX': '1',
                  },
                ],
              },
            },
          });
        }
        if (RegExp(r'(?:^|&)pageNumber=2(?:&|$)').hasMatch(data)) {
          return _json({
            'code': '0',
            'datas': {
              'xscjcx': {
                'totalSize': 101,
                'pageNumber': 2,
                'rows': [
                  {
                    'WID': 'g3',
                    'KCDM': 'C003',
                    'KCMC': '机器学习基础',
                    'XNXQDM': '20252',
                    'XF': '2',
                    'CJFZDM': '0',
                    'CJXSZ': '55',
                    'SFJG': '0',
                    'SFYX': '1',
                  },
                ],
              },
            },
          });
        }
        return _json({
          'code': '0',
          'datas': {
            'xscjcx': {'totalSize': 101, 'pageNumber': 3, 'rows': []},
          },
        });
      }
      if (options.path == '/gsapp/sys/wdcjapp/modules/wdcj/cjfzdjcx.do') {
        return _json({
          'code': '0',
          'datas': {
            'cjfzdjcx': {
              'totalSize': 1,
              'rows': [
                {
                  'CJFZDM': '1',
                  'DM': 'A',
                  'MC': '优秀',
                  'DYBFZCJ': '95',
                  'DYJDZ': '4.0',
                },
              ],
            },
          },
        });
      }
      if (options.path.contains('/wdkbapp/*default/index.do')) {
        return ResponseBody.fromString('<html>kb</html>', 200);
      }
      if (options.path.endsWith('kfdxnxqcx.do')) {
        return _json({
          'code': '0',
          'datas': {
            'kfdxnxqcx': {
              'rows': [
                {'DM': '20261', 'SFDQXQ': '1'},
              ],
            },
          },
        });
      }
      if (options.path.endsWith('xsjxrwcx.do')) {
        return _json({
          'code': '0',
          'datas': {
            'xsjxrwcx': {
              'rows': [
                {
                  'KCDM': 'C001',
                  'KCMC': '高等工程数学',
                  'XNXQDM': '20261',
                  'XF': '3',
                  'JSXM': '王教授',
                },
                {
                  'KCDM': 'C004',
                  'KCMC': '计算机视觉',
                  'XNXQDM': '20261',
                  'XF': '2',
                  'JSXM': '赵教授',
                },
              ],
            },
          },
        });
      }
      return _json({'code': '404'}, status: 404);
    });

    final snapshot = await YjsGradesClient().fetchWithCookies(
      studentId: '20260001',
      cookies: {'GS_SESSIONID': 'init'},
      dio: dio,
    );

    expect(gradeCookieHeader, contains('EMAP_LANG=zh'));
    expect(gradeCookieHeader, contains('_WEU=weu-token'));
    expect(gradeCookieHeader, contains('_yhz=STUDENT_ROLE'));
    expect(gradeReferer, contains('gid_=menu-grades-1'));

    expect(snapshot.courses, hasLength(4));
    final math = snapshot.courses.firstWhere((c) => c.courseCode == 'C001');
    expect(math.isGraded, isTrue);
    expect(math.teacher, '王教授'); // 选课信息自动补全空缺教师
    final writing = snapshot.courses.firstWhere((c) => c.courseCode == 'C002');
    expect(writing.equivalentScore, 95);
    expect(writing.gradePoint, 4.0);
    final failed = snapshot.courses.firstWhere((c) => c.courseCode == 'C003');
    expect(failed.isPassed, isFalse);
    final pending = snapshot.courses.firstWhere((c) => c.courseCode == 'C004');
    expect(pending.status, CourseGradeStatus.pending);
    expect(requestedPaths, contains('/gsapp/sys/wdcjapp/modules/wdcj/cjfzdjcx.do'));
  });

  test('YjsGradesClient handles empty grades with selected courses and falls back endpoint', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://yjs.neu.edu.cn'));
    dio.httpClientAdapter = _MockYjsAdapter((options) {
      if (options.path.endsWith('getUserInfo.do')) {
        return _json({
          'data': {
            'grouplist': [
              {'ROLEID': 'ROLE1'},
            ],
          },
        });
      }
      if (options.path.endsWith('changeAppRole_yjs.do')) {
        return _json({'code': '0'});
      }
      if (options.path.endsWith('getCanVisitAppList.do')) {
        return _json({'data': []});
      }
      if (options.path.contains('/*default/index.do')) {
        return ResponseBody.fromString('ok', 200);
      }
      if (options.path == '/gsapp/sys/wdcjapp/modules/wdcj/xscjcx.do') {
        return _json({'code': '404'}, status: 404);
      }
      if (options.path == '/gsapp/sys/wdcjapp/modules/xscjcx/xscjcx.do') {
        return _json({
          'code': '0',
          'datas': {
            'xscjcx': {'totalSize': 0, 'rows': []},
          },
        });
      }
      if (options.path.endsWith('kfdxnxqcx.do')) {
        return _json({
          'code': '0',
          'datas': {
            'kfdxnxqcx': {
              'rows': [
                {'DM': '20261', 'SFDQXQ': '1'},
              ],
            },
          },
        });
      }
      if (options.path.endsWith('xsjxrwcx.do')) {
        return _json({
          'code': '0',
          'datas': {
            'xsjxrwcx': {
              'rows': [
                {'KCMC': '深度学习', 'XNXQDM': '20261', 'XF': '2'},
              ],
            },
          },
        });
      }
      return _json({'code': '404'}, status: 404);
    });

    final snapshot = await YjsGradesClient().fetchWithCookies(
      studentId: '20260002',
      cookies: {'S': '1'},
      dio: dio,
    );
    expect(snapshot.courses, hasLength(1));
    expect(snapshot.stats.gradedCount, 0);
    expect(snapshot.stats.pendingCount, 1);
    expect(snapshot.stats.weightedAverage, isNull);
  });

  test('YjsGradesClient throws friendly error when grouplist is empty', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://yjs.neu.edu.cn'));
    dio.httpClientAdapter = _MockYjsAdapter((options) {
      return _json({
        'data': {'grouplist': []},
      });
    });

    await expectLater(
      YjsGradesClient().fetchWithCookies(
        studentId: '20260003',
        cookies: {'S': '1'},
        dio: dio,
      ),
      throwsA(isA<GradesQueryException>()),
    );
  });

  test('GradesCacheStore isolates snapshots per account', () async {
    final dir = Directory.systemTemp.createTempSync('grades_cache_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    AccountScope.setAccount('20260011');
    final fileA = File('${dir.path}/grades_20260011.json');
    final fileB = File('${dir.path}/grades_20260022.json');
    final storeA = GradesCacheStore(candidates: [fileA]);
    final storeB = GradesCacheStore(candidates: [fileB]);

    await storeA.write(
      GradesSnapshot(
        studentId: '20260011',
        updatedAt: DateTime(2026, 12, 26),
        courses: const [
          CourseGrade(
            id: '1',
            courseName: '矩阵论',
            status: CourseGradeStatus.graded,
            scoreText: '89',
            numericScore: 89,
          ),
        ],
      ),
    );
    expect((await storeA.read())?.courses.single.courseName, '矩阵论');
    expect(await storeB.read(), isNull);

    await storeA.clear();
    expect(await storeA.read(), isNull);
  });

  test('YjsGradesClient discovers wdpyjhapp with GET 405 POST fallback and never blocks on 404', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://yjs.neu.edu.cn'));
    var statsPostUsed = false;
    dio.httpClientAdapter = _MockYjsAdapter((options) {
      if (options.path.endsWith('getUserInfo.do')) {
        return _json({
          'data': {
            'grouplist': [
              {'ROLEID': 'STUDENT_ROLE'},
            ],
          },
        });
      }
      if (options.path.endsWith('changeAppRole_yjs.do')) {
        return _json({'code': '0'});
      }
      if (options.path.endsWith('getCanVisitAppList.do')) {
        return _json({
          'data': [
            {
              'YYDM': 'wdcjapp',
              'YYMC': '我的成绩',
              'caidanList': [
                {'index': 'm-grade'},
              ],
            },
            {
              'YYDM': 'grpyjhapp',
              'YYMC': '个人培养计划',
              'caidanList': [
                {'index': 'm-plan', 'caidandm': 'grpyjh'},
              ],
            },
          ],
        });
      }
      if (options.path.contains('/*default/index.do')) {
        return ResponseBody.fromString('<html>ok</html>', 200);
      }
      if (options.path == '/gsapp/sys/wdcjapp/modules/wdcj/xscjcx.do') {
        return _json({
          'code': '0',
          'datas': {
            'xscjcx': {
              'totalSize': 1,
              'rows': [
                {
                  'WID': 'g1',
                  'KCDM': 'CS501',
                  'KCMC': '高级算法',
                  'XNXQDM': '20261',
                  'XF': '3',
                  'CJXSZ': '90',
                  'SFJG': '1',
                  'SFYX': '1',
                },
              ],
            },
          },
        });
      }
      if (options.path == '/gsapp/sys/grpyjhapp/modules/grpyjh/wdxx.do') {
        return _json({
          'success': true,
          'reMapData': {
            'XSXX': {
              'FAMC': '2026级硕士培养方案',
              'FADM': 'FA2026',
              'ZYDM_DISPLAY': '软件工程',
              'YXDM_DISPLAY': '软件学院',
              'NJDM_DISPLAY': '2026级',
              'PYCCDM_DISPLAY': '硕士',
              'SHZT_DISPLAY': '审核通过',
            },
          },
        });
      }
      if (options.path == '/gsapp/sys/grpyjhapp/modules/grpyjh/wdkclbtj.do') {
        if (options.method == 'GET') {
          return _json({'error': 'Method Not Allowed'}, status: 405);
        }
        statsPostUsed = true;
        return _json({
          'success': true,
          'reMapData': {'ZDXF': 24},
          'reListData': [
            {'DM': '1', 'MC': '学位必修', 'ZDXF': 14, 'YXXF': 6, 'YXMS': 2},
          ],
        });
      }
      if (options.path == '/gsapp/sys/grpyjhapp/modules/grpyjh/wdfakcxx.do') {
        return _json({
          'success': true,
          'fakcxx': [
            {
              'KCDM': 'CS501',
              'KCMC': '高级算法',
              'KCLBDM': '1',
              'KCLBDM_DISPLAY': '学位必修',
              'XF': 3,
              'SFKZY_DISPLAY': '方案内',
            },
          ],
        });
      }
      return _json({'code': '404'}, status: 404);
    });

    final snapshot = await YjsGradesClient().fetchWithCookies(
      studentId: '20260004',
      cookies: {'S': '1'},
      dio: dio,
    );
    expect(statsPostUsed, isTrue);
    expect(snapshot.trainingPlan?.info.planName, '2026级硕士培养方案');
    expect(snapshot.trainingPlan?.effectiveRequiredTotalCredits, 24);
    expect(snapshot.trainingProgress.earnedInPlan, 3);
  });

  test('GradesFeed preserves cached trainingPlan when remote omits it and merges timetable', () async {
    final dir = Directory.systemTemp.createTempSync('grades_feed_plan_test_');
    addTearDown(() async {
      AccountScope.setStorageRootForTest(null);
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    AccountScope.setStorageRootForTest(dir.path);
    AccountScope.setAccount('20260055');

    final cachedPlan = GraduateTrainingPlan(
      info: const GraduateTrainingPlanInfo(planName: '缓存培养方案'),
      requiredTotalCredits: 28,
      categories: const [
        TrainingCategoryRequirement(code: '1', name: '必修课', requiredCredits: 16),
      ],
    );
    await GradesCache.instance.save(
      '20260055',
      GradesSnapshot(
        studentId: '20260055',
        updatedAt: DateTime(2026, 12, 26),
        courses: const [],
        trainingPlan: cachedPlan,
      ),
    );

    final feed = GradesFeed(
      AuthSession(
        studentId: '20260055',
        displayName: '测试',
        cookies: const {},
        createdAt: DateTime.utc(2026, 12, 27),
        source: 'cas',
      ),
      client: _StubGradesClient(
        GradesSnapshot(
          studentId: '20260055',
          updatedAt: DateTime(2026, 12, 27),
          courses: const [
            CourseGrade(
              id: 'g1',
              courseCode: 'CS1',
              courseName: '操作系统',
              termCode: '20261',
              credits: 3,
              status: CourseGradeStatus.graded,
              scoreText: '88',
              numericScore: 88,
            ),
          ],
          trainingPlan: null,
        ),
      ),
      timetableSnapshot: () => const TimetableData(
        termName: '2026-2027秋季学期',
        totalWeeks: 16,
        currentWeek: 16,
        sessions: [
          CourseSession(
            id: 's1',
            name: '深度学习',
            teacher: '李老师',
            room: '浑南信息A',
            className: '1班',
            day: 1,
            startPeriod: 1,
            endPeriod: 2,
            weeks: {1, 2},
          ),
        ],
      ),
    );

    final refreshed = await feed.refresh();
    expect(refreshed.courses, hasLength(2));
    expect(refreshed.trainingPlan?.info.planName, '缓存培养方案');
    expect(refreshed.trainingPlan?.requiredTotalCredits, 28);
  });
}

class _StubGradesClient extends YjsGradesClient {
  _StubGradesClient(this.result);

  final GradesSnapshot result;

  @override
  Future<GradesSnapshot> fetchWithSession({
    required AuthSession session,
    Dio? dio,
  }) async => result;
}
