import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/network/neu_webvpn_client.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

void main() {
  group('NeuWebVpn URL encoding', () {
    test('matches live NEU Wengine AES-128-CFB vector', () {
      final got = encryptUrlToWebVpn(
        'https://personal.neu.edu.cn/portal/schedule/frontend/calendar/calendar',
      );
      expect(
        got,
        contains(
          '62304135386136393339346365373340'
          'a0e4b62c85cb47d1bc166e66c800d19283ef83',
        ),
      );
      expect(got, endsWith('/portal/schedule/frontend/calendar/calendar'));
      expect(got.contains('personal.neu.edu.cn'), isFalse);
    });

    test('wraps ecard URL keeping path, query, and port', () {
      final got = encryptUrlToWebVpn(
        'http://ecard.neu.edu.cn/selfsearch/User/baseinfo.aspx?ticket=ST-1',
      );
      expect(
        got,
        startsWith('https://webvpn.neu.edu.cn/http/62304135386136393339346365373340'),
      );
      expect(got, contains('/selfsearch/User/baseinfo.aspx?ticket=ST-1'));
      expect(got.contains('ecard.neu.edu.cn'), isFalse);

      final withPort = encryptUrlToWebVpn('http://jwxt.neu.edu.cn:8080/jwapp');
      expect(withPort, startsWith('https://webvpn.neu.edu.cn/http-8080/'));
      expect(withPort, endsWith('/jwapp'));
    });

    test('is idempotent for already wrapped URLs and detects intranet hosts', () {
      const wrapped = 'https://webvpn.neu.edu.cn/http/abc/foo';
      expect(encryptUrlToWebVpn(wrapped), wrapped);
      expect(isIntranetHost('ecard.neu.edu.cn'), isTrue);
      expect(isIntranetHost('JWXT.NEU.EDU.CN:80'), isTrue);
      expect(isIntranetHost('219.216.96.4'), isTrue);
      expect(isIntranetHost('personal.neu.edu.cn'), isFalse);
      expect(isIntranetUrl('http://ecard.neu.edu.cn/selflogin/login.aspx'), isTrue);
    });
  });

  group('NeuWebVpnSession cache', () {
    tearDown(NeuWebVpnSession.clearAll);

    test('reuses cached jar without network requests, isolates copies, and invalidates cleanly', () async {
      var requests = 0;
      final dio = Dio(
        BaseOptions(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      )..httpClientAdapter = _StubAdapter((options) async {
          requests++;
          if (options.uri.host == 'pass.neu.edu.cn') {
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [
                  'https://webvpn.neu.edu.cn/login?cas_login=true&ticket=ST-$requests',
                ],
              },
            );
          }
          return ResponseBody.fromString(
            '<html>ok</html>',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              'set-cookie': ['wengine_vpn_ticket=tk-$requests; Path=/'],
            },
          );
        });

      var now = DateTime(2026, 12, 27, 20, 0);
      final session = AuthSession(
        studentId: '20260099',
        displayName: '缓存测试',
        cookies: const {'pass.neu.edu.cn': 'CASTGC=TGT-cache'},
        createdAt: DateTime.utc(2026, 12, 27),
        source: 'cas',
      );
      final vpn = NeuWebVpnSession(dio: dio, now: () => now);

      final first = await vpn.establish(session: session);
      final requestsAfterFirst = requests;
      expect(requestsAfterFirst, greaterThan(0));
      expect(first['webvpn.neu.edu.cn']?['wengine_vpn_ticket'], isNotEmpty);

      // Mutate returned copy and ensure cache stays intact.
      first['webvpn.neu.edu.cn']?['wengine_vpn_ticket'] = 'mutated';

      now = now.add(const Duration(minutes: 5));
      final second = await vpn.establish(session: session);
      expect(requests, requestsAfterFirst);
      expect(second['webvpn.neu.edu.cn']?['wengine_vpn_ticket'], isNot('mutated'));

      // Invalidate forces a fresh SSO round-trip.
      NeuWebVpnSession.invalidate('20260099');
      await vpn.establish(session: session);
      expect(requests, greaterThan(requestsAfterFirst));
    });
  });
}
