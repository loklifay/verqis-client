import 'package:verqis_client/data/desktop/system_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the ProxyServer value', () {
    test('one address serves every scheme', () {
      expect(parseProxyServer('127.0.0.1:3067'), [
        (host: '127.0.0.1', port: 3067),
      ]);
    });

    test('per scheme, each address is listed once', () {
      expect(
        parseProxyServer(
          'http=127.0.0.1:3067;https=127.0.0.1:3067;socks=proxy.test:1080',
        ),
        [(host: '127.0.0.1', port: 3067), (host: 'proxy.test', port: 1080)],
      );
    });

    test('a scheme in front and an IPv6 literal are read', () {
      expect(parseProxyServer('http://[::1]:8080/'), [
        (host: '::1', port: 8080),
      ]);
    });

    test('an entry without a port or with a bad one is left out', () {
      expect(parseProxyServer('proxy.test;http=proxy.test:0;:80'), isEmpty);
    });
  });

  group('a loopback host', () {
    test('is localhost or a loopback address', () {
      expect(isLoopbackHost('localhost'), isTrue);
      expect(isLoopbackHost('127.0.0.2'), isTrue);
      expect(isLoopbackHost('::1'), isTrue);
    });

    test('is not another machine', () {
      expect(isLoopbackHost('192.168.1.1'), isFalse);
      expect(isLoopbackHost('proxy.test'), isFalse);
    });
  });
}
