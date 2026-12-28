import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/subscription/incy_link.dart';

/// `@incy/link-encoder`'s own pinned vector: the key is right when it opens.
const String _pinned =
    'incy://crypt1/AAECAwQFBgcICQoLNyIQL3rDwRZqnyoD8pGKSLXP6o8NdSXQVSSALNbbUyIr'
    '__tWGFUexdIfKvvmDnuDGbmBvuppfNef6aKNZUwOm4c-Sg';

/// The same key and IV around a payload that carries the name `My Provider`.
const String _named =
    'incy://crypt1/AAECAwQFBgcICQoLNyILfyzDtk0iuywc98LBArSYpIMdfyifH2qNdsHETTdw'
    'tftXVw0e3scdKLWvAm7OTqeS-yPFbeMHLrr7TT7dsFCYlGoZD2Rll2_T0a4dqA';

Matcher _subscription(String address, {String? name}) => isA<IncySubscription>()
    .having((link) => link.address, 'address', address)
    .having((link) => link.name, 'name', name);

Matcher _import(String data) =>
    isA<IncyImport>().having((link) => link.data, 'data', data);

void main() {
  group('an incy link', () {
    test('crypt1 opens with the key INCY publishes', () async {
      expect(
        await readIncyLink(_pinned),
        _subscription('https://sub.example.com/test-vector'),
      );
    });

    test('crypt1 carries the name the provider gave', () async {
      expect(
        await readIncyLink(_named),
        _subscription('https://sub.example.com/named', name: 'My Provider'),
      );
    });

    test('a crypt1 payload changed on the way does not open', () async {
      final last = _pinned.length - 10;
      final flipped = _pinned[last] == 'A' ? 'B' : 'A';
      final tampered =
          '${_pinned.substring(0, last)}$flipped${_pinned.substring(last + 1)}';

      expect(await readIncyLink(tampered), isNull);
      expect(await readIncyLink('incy://crypt1/AAEC'), isNull);
    });

    test('add takes an address escaped whole or as it is', () async {
      expect(
        await readIncyLink(
          'incy://add/https%3A%2F%2Fpanel.example%2Fsub%2Ftoken',
        ),
        _subscription('https://panel.example/sub/token'),
      );
      expect(
        await readIncyLink('INCY://add/https://panel.example/sub?token=a%2Bb'),
        _subscription('https://panel.example/sub?token=a%2Bb'),
      );
    });

    test('add with a config and import read as data', () async {
      expect(
        await readIncyLink('incy://add/vless://id@host:443#A'),
        _import('vless://id@host:443#A'),
      );
      expect(
        await readIncyLink('incy://import/W0ludGVyZmFjZV0%3D'),
        _import('W0ludGVyZmFjZV0='),
      );
    });

    test('an action with nothing to import is not read', () async {
      expect(await readIncyLink('incy://connect'), isNull);
      expect(await readIncyLink('incy://routing/add/e30='), isNull);
      expect(await readIncyLink('incy://import/'), isNull);
      expect(await readIncyLink('https://panel.example/sub'), isNull);
    });
  });
}
