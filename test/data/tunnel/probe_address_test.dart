import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/tunnel/probe_address.dart';

void main() {
  test('an address is itself, of either family', () async {
    expect(await probeAddress('127.0.0.1'), InternetAddress.loopbackIPv4);
    expect(await probeAddress('::1'), InternetAddress.loopbackIPv6);
  });

  test('a name that resolves nowhere has none', () async {
    expect(
      await probeAddress(
        'nowhere.test',
        lookup: (host) => Future.error(SocketException('no such host')),
      ),
      isNull,
    );
  });

  test('a name the resolver answers with nothing has none', () async {
    expect(
      await probeAddress('nowhere.test', lookup: (host) async => const []),
      isNull,
    );
  });

  test('a name is the first address the resolver gives', () async {
    final answers = [InternetAddress('192.0.2.7'), InternetAddress('::2')];

    expect(
      await probeAddress('some.test', lookup: (host) async => answers),
      answers.first,
    );
  });
}
