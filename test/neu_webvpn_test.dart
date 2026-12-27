import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/network/neu_webvpn_client.dart';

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
}
