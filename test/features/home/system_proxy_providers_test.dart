import 'package:verqis_client/data/desktop/system_proxy.dart';
import 'package:verqis_client/features/home/system_proxy_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a proxy in use', () {
    test('is the own proxy mode when it names only its port', () {
      const inUse = SystemProxyInUse(
        SystemProxySetting(
          servers: [
            (host: '127.0.0.1', port: 2080),
            (host: 'localhost', port: 2080),
          ],
        ),
      );

      expect(inUse.isOnly(2080), isTrue);
      expect(inUse.isOnly(3067), isFalse);
    });

    test('is somebody else once a script or another host joins it', () {
      const scripted = SystemProxyInUse(
        SystemProxySetting(
          servers: [(host: '127.0.0.1', port: 2080)],
          autoConfigUrl: 'http://127.0.0.1/proxy.pac',
        ),
      );
      const remote = SystemProxyInUse(
        SystemProxySetting(servers: [(host: 'proxy.test', port: 2080)]),
      );

      expect(scripted.isOnly(2080), isFalse);
      expect(remote.isOnly(2080), isFalse);
    });

    test('is somebody else on the IPv6 loopback, where the own one never '
        'listens', () {
      const sixOnly = SystemProxyInUse(
        SystemProxySetting(servers: [(host: '::1', port: 2080)]),
      );
      const both = SystemProxyInUse(
        SystemProxySetting(
          servers: [(host: '127.0.0.1', port: 2080), (host: '::1', port: 2080)],
        ),
      );

      expect(sixOnly.isOnly(2080), isFalse);
      expect(both.isOnly(2080), isFalse);
    });
  });
}
