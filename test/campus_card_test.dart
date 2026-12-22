import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/network/campus_card_client.dart';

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

AuthSession _session() => AuthSession(
  studentId: '20260001',
  displayName: '测试同学',
  cookies: const {'personal.neu.edu.cn': 'SESS=card'},
  createdAt: DateTime.utc(2026, 12, 22),
  source: 'cas',
);

void main() {
  group('parseCampusCardItemRef', () {
    test('matches card.balance key first', () {
      final ref = parseCampusCardItemRef({
        'e': 0,
        'd': {
          'data': [
            {'id': '1', 'key': 'net.balance', 'name': '网费余额', 'unit': '元'},
            {'id': '9', 'key': 'card.balance', 'name': '校园卡余额', 'unit': '元'},
          ],
        },
      });
      expect(ref, isNotNull);
      expect(ref!.id, '9');
      expect(ref.unit, '元');
    });

    test('falls back to Chinese name match and returns null when missing', () {
      final ref = parseCampusCardItemRef({
        'e': 0,
        'd': {
          'data': [
            {'id': '15', 'key': 'other', 'name': '一卡通余额'},
          ],
        },
      });
      expect(ref, isNotNull);
      expect(ref!.id, '15');
      expect(
        parseCampusCardItemRef({
          'e': 0,
          'd': {'data': []},
        }),
        isNull,
      );
    });
  });

  group('parseCampusCardDetail', () {
    test('parses numeric strings, numbers, prefixed text, and masks', () {
      final s = parseCampusCardDetail({
        'e': 0,
        'd': {
          'data': {'value': '52.30', 'unit': '元'},
        },
      });
      expect(s.balance, 52.30);
      expect(s.formattedAmount, '52.30');
      expect(s.isMasked, isFalse);

      final n = parseCampusCardDetail({
        'e': 0,
        'd': {
          'data': {'value': 18.5},
        },
      });
      expect(n.balance, 18.5);
      expect(n.formattedAmount, '18.50');

      final p = parseCampusCardDetail({
        'e': 0,
        'd': {
          'data': {'value': '¥36.0元'},
        },
      });
      expect(p.balance, 36.0);
      expect(p.formattedAmount, '36.00');

      final m = parseCampusCardDetail({
        'e': 0,
        'd': {
          'data': {'value': '****'},
        },
      });
      expect(m.balance, isNull);
      expect(m.isMasked, isTrue);
      expect(m.formattedAmount, '****');
    });

    test('throws on unrecognized format', () {
      expect(
        () => parseCampusCardDetail({
          'e': 0,
          'd': {
            'data': {'value': '暂无'},
          },
        }),
        throwsA(isA<CampusCardQueryException>()),
      );
    });
  });

  test('CampusCardClient fetches items then detail by id', () async {
    final adapter = _MockAdapter((options) async {
      if (options.uri.path.endsWith('/personal/frontend/data/items')) {
        return _jsonResponse({
          'e': 0,
          'd': {
            'data': [
              {'id': 'card_42', 'key': 'card.balance', 'name': '校园卡余额'},
            ],
          },
        });
      }
      if (options.uri.path.endsWith('/personal/frontend/data/detail')) {
        expect(options.uri.queryParameters['id'], 'card_42');
        return _jsonResponse({
          'e': 0,
          'd': {
            'data': {'value': '88.64', 'unit': '元'},
          },
        });
      }
      return _jsonResponse({'e': 0, 'd': {}});
    });
    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = adapter;
    final client = CampusCardClient(_session(), dio: dio);
    final reading = await client.fetchBalance();
    expect(reading.balance, 88.64);
    expect(reading.formattedAmount, '88.64');
    expect(
      adapter.requests.map((r) => r.uri.path).toList(),
      [
        '/portal/personal/frontend/data/items',
        '/portal/personal/frontend/data/detail',
      ],
    );
  });

  test('CampusCardCache saves, isolates, and notifies listeners', () async {
    final dir = Directory.systemTemp.createTempSync('campus_card_cache_');
    final file = File('${dir.path}/campus_card_cache.json');
    final cache = CampusCardCache(store: CampusCardCacheStore(candidates: [file]));
    var notified = 0;
    void listener() => notified++;
    campusCardBalanceChanged.addListener(listener);
    try {
      final reading = CampusCardReading(
        balance: 66.5,
        rawValue: '66.50',
        unit: '元',
        isMasked: false,
        fetchedAt: DateTime(2026, 12, 22, 16, 50),
      );
      await cache.save('A', reading);
      expect(notified, 1);
      expect(cache.readingFor('A')?.formattedAmount, '66.50');
      expect(cache.readingFor('B'), isNull);

      final loaded = await CampusCardCacheStore(candidates: [file]).read();
      expect(loaded?.balance, 66.5);
    } finally {
      campusCardBalanceChanged.removeListener(listener);
      await cache.clear('A');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });
}
