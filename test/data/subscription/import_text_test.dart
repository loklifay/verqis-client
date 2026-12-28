import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/subscription/import_text.dart';

import '../config/config_fixtures.dart';

const String _trojan =
    'trojan://secret@nl.example.org:443?security=tls#Amsterdam';
const String _second = 'trojan://other@de.example.org:443?security=tls#Berlin';

Object? _read(Result<TextImport> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final failure) => failure,
};

void main() {
  group('a pasted or scanned text', () {
    test('a link of another client to a subscription is one', () async {
      expect(
        _read(
          await readImportText(
            'happ://add/https://panel.example/sub/token#Provider',
          ),
        ),
        isA<SubscriptionImport>()
            .having(
              (read) => read.address,
              'address',
              'https://panel.example/sub/token',
            )
            .having((read) => read.name, 'name', 'Provider'),
      );
    });

    test('an https address is a subscription', () async {
      expect(
        _read(await readImportText('  https://panel.example/sub/token\n')),
        isA<SubscriptionImport>()
            .having(
              (read) => read.address,
              'address',
              'https://panel.example/sub/token',
            )
            .having((read) => read.name, 'name', isNull),
      );
    });

    test('one link keeps the preview', () async {
      expect(
        _read(await readImportText(_trojan)),
        isA<ConfigImport>().having(
          (read) => read.config.server.name,
          'name',
          'Amsterdam',
        ),
      );
    });

    test(
      'an Amnezia subscription key opens the portal, its JSON does not',
      () async {
        final json = jsonEncode({'api_key': 'x', 'config_version': 2});
        final key = encodeVpnLink(utf8.encode(json));

        expect(
          _read(await readImportText('  $key\n')),
          isA<PremiumKeyImport>().having((read) => read.key, 'key', key),
        );
        expect(
          _read(await readImportText(json)),
          const ConfigFailure(ConfigFailureReason.subscriptionNotSupported),
        );
      },
    );

    test('several links make servers, the unreadable named', () async {
      expect(
        _read(
          await readImportText(
            '$_trojan\n$_second\nsocks://dXNlcjpwYXNz@203.0.113.9:1080#Proxy',
          ),
        ),
        isA<ServersImport>()
            .having(
              (read) => [for (final server in read.servers) server.name],
              'names',
              ['Amsterdam', 'Berlin'],
            )
            .having((read) => read.skipped.single.name, 'skipped', 'Proxy'),
      );
    });

    test('an Outline key that refuses is the provider\'s word', () async {
      expect(
        _read(await readImportText('{"error": {"message": "Key expired"}}')),
        const SubscriptionFailure(
          SubscriptionFailureReason.provider,
          said: 'Key expired',
        ),
      );
    });

    test('a placeholder entry is the provider\'s word, not a server', () async {
      const placeholder =
          'vless://00000000-0000-0000-0000-000000000000@0.0.0.0:1'
          '?encryption=none&type=tcp&security=none#Expired';

      expect(
        _read(await readImportText(placeholder)),
        const SubscriptionFailure(
          SubscriptionFailureReason.provider,
          said: 'Expired',
        ),
      );
      expect(
        _read(await readImportText('$placeholder\n$_trojan')),
        isA<ServersImport>().having(
          (read) => [for (final server in read.servers) server.name],
          'names',
          ['Amsterdam'],
        ),
      );
    });

    test('a text long enough for another isolate reads the same', () async {
      final padding = '\n# ${'x' * 9000}';

      expect(
        _read(await readImportText('not a config$padding')),
        isA<ConfigFailure>(),
      );
      expect(
        _read(await readImportText('$wireGuardConf$padding')),
        isA<ConfigImport>().having(
          (read) => read.config.format,
          'format',
          ImportedConfigFormat.wireGuard,
        ),
      );
      final key = encodeVpnLink(
        utf8.encode(
          jsonEncode({
            'api_key': [for (var i = 0; i < 9000; i++) i * i * 7919],
          }),
        ),
      );
      expect(key.length, greaterThan(8192));
      expect(
        _read(await readImportText(key)),
        isA<PremiumKeyImport>().having((read) => read.key, 'key', key),
      );
    });

    test('incy import carries a .conf in base64', () async {
      final data = Uri.encodeComponent(
        base64.encode(utf8.encode(wireGuardConf)),
      );

      expect(
        _read(await readImportText('incy://import/$data')),
        isA<ConfigImport>().having(
          (read) => read.config.format,
          'format',
          ImportedConfigFormat.wireGuard,
        ),
      );
    });

    test('incy import carries several links', () async {
      final data = base64Url.encode(utf8.encode('$_trojan\n$_second'));

      expect(
        _read(await readImportText('incy://import/$data')),
        isA<ServersImport>().having(
          (read) => read.servers.length,
          'servers',
          2,
        ),
      );
    });

    test('incy add with an address is a subscription', () async {
      expect(
        _read(
          await readImportText(
            'incy://add/${Uri.encodeComponent('https://panel.example/sub')}',
          ),
        ),
        isA<SubscriptionImport>().having(
          (read) => read.address,
          'address',
          'https://panel.example/sub',
        ),
      );
    });

    test(
      'an incy link that does not open, or nothing at all, is refused',
      () async {
        expect(
          _read(await readImportText('incy://crypt1/AAEC')),
          const ConfigFailure(ConfigFailureReason.malformed),
        );
        expect(
          _read(await readImportText('not a config')),
          isA<ConfigFailure>(),
        );
      },
    );
  });
}
