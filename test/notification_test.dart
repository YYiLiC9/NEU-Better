import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/network/notification_client.dart';
import 'package:neu_better_pro/core/network/notification_models.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/notifications/notification_page.dart';
import 'package:neu_better_pro/features/notifications/notification_store.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

AuthSession _testSession() => AuthSession(
  studentId: '20269999',
  displayName: '测试',
  cookies: const {'personal.neu.edu.cn': 'SESS=test'},
  createdAt: DateTime.utc(2026, 12, 22),
  source: 'cas',
);

void main() {
  group('parseCounts', () {
    test('reads noReadCount and count', () {
      final counts = parseCounts({
        'e': 0,
        'd': {'noReadCount': 8, 'count': 10, 'readCount': 2},
      });
      expect(counts.noRead, 8);
      expect(counts.total, 10);
    });

    test('falls back safely on malformed payload', () {
      final counts = parseCounts(null);
      expect(counts.noRead, 0);
      expect(counts.total, 0);
    });
  });

  group('parseIndex', () {
    test('parses list items with fields', () {
      final items = parseIndex({
        'e': 0,
        'd': {
          'list': [
            {
              'log_id': 101,
              'has_read': false,
              'time': '2026-11-18 09:30:00',
              'source_name': '学生工作处',
              'ucs_type_name': '通知',
              'title': '关于选课的通知',
              'content': '请于本周内完成选课',
              'url': '',
            },
            {
              'log_id': 102,
              'has_read': 1,
              'time': '2026-11-17 08:00:00',
              'ucs_type_name': '公告',
              'title': '停水公告',
              'content': '   ',
            },
          ],
        },
      });
      expect(items, hasLength(2));
      expect(items.first.logId, 101);
      expect(items.first.read, isFalse);
      expect(items.first.sourceName, '学生工作处');
      expect(items.first.time, DateTime(2026, 11, 18, 9, 30));
      expect(items.first.preview, '请于本周内完成选课');
      expect(items[1].read, isTrue);
      expect(items[1].sourceName, '公告');
    });

    test('skips items without log_id and handles empty list', () {
      expect(
        parseIndex({
          'd': {
            'list': [
              {'title': 'no id'},
            ],
          },
        }),
        isEmpty,
      );
      expect(parseIndex(null), isEmpty);
    });
  });

  group('NotificationStore', () {
    late Directory dir;
    late File file;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('notify_store_');
      file = File('${dir.path}/notification_state.json');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('round-trips baseline, notified ids and local reads', () async {
      final store = NotificationStore(candidates: [file]);
      await store.load();
      store.setBaseline(5);
      expect(store.takeNewUnnotified([1, 2]), [1, 2]);
      expect(store.takeNewUnnotified([1, 2]), isEmpty);
      await store.markLocalRead(2);
      await store.save();
      expect(store.isRead(2, serverRead: false), isTrue);

      final restored = NotificationStore(candidates: [file]);
      await restored.load();
      expect(restored.lastNoRead, 5);
      expect(restored.notifiedIds, {1, 2});
      expect(restored.isRead(2, serverRead: false), isTrue);
      expect(restored.takeNewUnnotified([1, 2, 3]), [3]);
    });

    test('corrupt state falls back to empty', () async {
      file.writeAsStringSync('{not json');
      final store = NotificationStore(candidates: [file]);
      await store.load();
      expect(store.lastNoRead, 0);
      expect(store.notifiedIds, isEmpty);
    });
  });

  group('AppSettings.notifySources', () {
    test('builtin sources default on, plugin sources default off', () {
      final controller = AppSettingsController(initial: const AppSettings());
      expect(controller.notifyEnabled('campus'), isTrue);
      expect(controller.notifyEnabled('dorm'), isTrue);
      expect(controller.notifyEnabled('mail'), isTrue);
      expect(controller.notifyEnabled('plugin:library'), isFalse);
    });

    test('explicit map overrides defaults', () {
      final controller = AppSettingsController(
        initial: const AppSettings(notifySources: {'campus': false, 'plugin:library': true}),
      );
      expect(controller.notifyEnabled('campus'), isFalse);
      expect(controller.notifyEnabled('plugin:library'), isTrue);
      expect(controller.notifySources['campus'], isFalse);
    });
  });

  group('parseTodos', () {
    test('parses todo payload with negative id, node and url resolution', () {
      final page = parseTodos({
        'e': 0,
        'd': {
          'total': 3,
          'list': [
            {
              'task_id': 't-1001',
              'third_app_name': '研究生请假审批',
              'third_inst_name': '李明请假申请',
              'node_name': ['提交申请', '导师审核'],
              'percent': 50,
              'inst_created': '2026-12-22 10:15:00.123',
              'form_mobile_url_view': '/personal/form/1001',
            },
            {
              'third_app_id': '42',
              'title': '离校手续',
              'cur_node_name': '学院确认',
              'create_time': 1797900000,
            },
          ],
        },
      });
      expect(page.total, 3);
      expect(page.items, hasLength(2));
      expect(page.items.first.isTodo, isTrue);
      expect(page.items.first.logId, lessThan(0));
      expect(page.items.first.title, '研究生请假审批');
      expect(page.items.first.typeName, '导师审核');
      expect(page.items.first.progress, 50);
      expect(page.items.first.sourceName, '一号通 · 我的待办');
      expect(
        page.items.first.url,
        'https://personal.neu.edu.cn/portal/personal/form/1001',
      );
      expect(page.items.first.content, contains('李明请假申请'));
      expect(page.items.first.content, contains('办理进度：50%'));
      expect(page.items[1].logId, lessThan(0));
      expect(
        page.items[1].url,
        'https://personal.neu.edu.cn/portal/pages/mimipath/mimipath?appId=42',
      );
      expect(page.items[1].time, isNotNull);
    });

    test('filters completed items from apply list', () {
      final page = parseTodos({
        'e': 0,
        'd': {
          'list': [
            {
              'third_app_name': '在办报销',
              'node_name': ['财务初审'],
              'percent': 40,
            },
            {
              'third_app_name': '已完结申请',
              'node_name': ['已办结'],
              'percent': 80,
            },
            {
              'third_app_name': '满进度申请',
              'node_name': ['归档'],
              'percent': 100,
            },
          ],
        },
      }, isApply: true);
      expect(page.items, hasLength(1));
      expect(page.items.first.title, '在办报销');
      expect(page.items.first.sourceName, '一号通 · 在办事项');
      expect(page.total, 1);
    });
  });

  group('NotificationClient todos & markRead guard', () {
    test('merges todo and active apply endpoints and deduplicates', () async {
      final adapter = _MockAdapter((options) async {
        if (options.uri.path.endsWith('/personal/frontend/task')) {
          return _jsonResponse({
            'e': 0,
            'd': {
              'total': 1,
              'list': [
                {
                  'third_app_name': '学籍异动审批',
                  'third_inst_name': '审批单 A',
                  'node_name': ['学院审核'],
                  'percent': 50,
                  'inst_created': '2026-12-22 09:00:00',
                },
              ],
            },
          });
        }
        if (options.uri.path.endsWith('/personal/frontend/task/apply')) {
          return _jsonResponse({
            'e': 0,
            'd': {
              'list': [
                {
                  'third_app_name': '学籍异动审批',
                  'third_inst_name': '审批单 A',
                  'node_name': ['学院审核'],
                  'percent': 50,
                  'inst_created': '2026-12-22 09:00:00',
                },
                {
                  'third_app_name': '实验室准入申请',
                  'node_name': ['导师审核'],
                  'percent': 30,
                  'inst_created': '2026-12-21 15:00:00',
                },
              ],
            },
          });
        }
        return _jsonResponse({'e': 0, 'd': {}});
      });
      final dio = Dio(BaseOptions(responseType: ResponseType.plain))
        ..httpClientAdapter = adapter;
      final client = NotificationClient(_testSession(), dio: dio);

      final result = await client.allTodos();
      expect(result.items, hasLength(2));
      expect(result.total, 2);
      expect(
        adapter.requests.map((r) => r.uri.path).toSet(),
        containsAll([
          '/portal/personal/frontend/task',
          '/portal/personal/frontend/task/apply',
        ]),
      );

      // 负值待办 ID 绝不向 UCS 发送已读 PUT 请求。
      adapter.requests.clear();
      expect(await client.markRead([result.items.first.logId]), isTrue);
      expect(adapter.requests, isEmpty);
    });

    test('survives single endpoint failure', () async {
      final adapter = _MockAdapter((options) async {
        if (options.uri.path.endsWith('/personal/frontend/task')) {
          return _jsonResponse({'e': 500, 'm': '服务繁忙'});
        }
        return _jsonResponse({
          'e': 0,
          'd': {
            'list': [
              {
                'third_app_name': '在办事项兜底',
                'node_name': ['审批中'],
                'percent': 20,
              },
            ],
          },
        });
      });
      final dio = Dio(BaseOptions(responseType: ResponseType.plain))
        ..httpClientAdapter = adapter;
      final client = NotificationClient(_testSession(), dio: dio);

      final result = await client.allTodos();
      expect(result.items, hasLength(1));
      expect(result.items.first.title, '在办事项兜底');
    });
  });

  testWidgets('NotificationPage switches between 消息 and 我的待办 tabs', (
    tester,
  ) async {
    final adapter = _MockAdapter((options) async {
      if (options.uri.path.endsWith('/countData')) {
        return _jsonResponse({
          'e': 0,
          'd': {'noReadCount': 0, 'count': 1},
        });
      }
      if (options.uri.path.endsWith('/index')) {
        return _jsonResponse({
          'e': 0,
          'd': {
            'list': [
              {
                'log_id': 1,
                'has_read': true,
                'title': '校园网维护通知',
                'content': '今晚维护',
                'source_name': '信息化处',
              },
            ],
          },
        });
      }
      if (options.uri.path.endsWith('/personal/frontend/task')) {
        return _jsonResponse({
          'e': 0,
          'd': {
            'total': 1,
            'list': [
              {
                'task_id': 't-9',
                'third_app_name': '奖学金评定确认',
                'third_inst_name': '2026 年度确认单',
                'node_name': ['待本人确认'],
                'percent': 60,
                'form_mobile_url_view': 'https://personal.neu.edu.cn/portal/',
              },
            ],
          },
        });
      }
      if (options.uri.path.endsWith('/personal/frontend/task/apply')) {
        return _jsonResponse({'e': 0, 'd': {'list': []}});
      }
      return _jsonResponse({'e': 0, 'd': {}});
    });
    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = adapter;
    final client = NotificationClient(_testSession(), dio: dio);
    final dir = Directory.systemTemp.createTempSync('notify_page_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final store = NotificationStore(
      candidates: [File('${dir.path}/state.json')],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: NotificationPage(
            session: _testSession(),
            client: client,
            localState: Future.value(store),
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 20 && find.text('校园网维护通知').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('校园网维护通知'), findsOneWidget);
    expect(find.text('我的待办 (1)'), findsOneWidget);

    await tester.tap(find.text('我的待办 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('奖学金评定确认'), findsOneWidget);
    expect(find.text('待本人确认 · 60%'), findsOneWidget);

    await tester.tap(find.text('奖学金评定确认'));
    await tester.pumpAndSettle();
    expect(find.text('待办详情'), findsOneWidget);
    expect(find.text('前往一号通办理'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
