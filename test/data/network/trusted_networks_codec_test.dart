import 'package:verqis_client/data/network/trusted_networks_codec.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:flutter_test/flutter_test.dart';

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

void main() {
  test('a network reads back as itself, caption and name included', () {
    const networks = [
      TrustedNetwork(fingerprint: _home, label: 'Home', name: 'FRITZ!Box'),
      TrustedNetwork(
        fingerprint: NetworkFingerprint(transport: NetworkTransport.cellular),
      ),
    ];

    final restored = decodeTrustedNetworks(encodeTrustedNetworks(networks));

    expect(restored, networks);
  });

  test('the fingerprint is the key, and a name does not become one', () {
    const unnamed = TrustedNetwork(fingerprint: _home);
    const named = TrustedNetwork(fingerprint: _home, name: 'FRITZ!Box');

    final stored = decodeTrustedNetworks(encodeTrustedNetworks([unnamed]));
    final renamed = decodeTrustedNetworks(encodeTrustedNetworks([named]));

    expect(stored.single.fingerprint, renamed.single.fingerprint);
    expect(stored.single.name, isNull);
    expect(renamed.single.name, 'FRITZ!Box');
  });

  test('an absent caption and an absent name are not written', () {
    final document = encodeTrustedNetworks(const [
      TrustedNetwork(fingerprint: _home),
    ]);

    final entry = (document[NetworkKeys.networks]! as List).single;

    expect(entry, <String, Object?>{
      'transport': 'wifi',
      'subnet': '192.168.1.0/24',
      'gateway': '192.168.1.1',
    });
  });

  test('a mobile network carries neither subnet nor router', () {
    final document = encodeTrustedNetworks(const [
      TrustedNetwork(
        fingerprint: NetworkFingerprint(transport: NetworkTransport.cellular),
      ),
    ]);

    expect((document[NetworkKeys.networks]! as List).single, {
      'transport': 'cellular',
    });
  });

  test('an unknown transport drops its entry and keeps the rest', () {
    final document = <String, Object?>{
      NetworkKeys.networks: [
        <String, Object?>{'transport': 'satellite', 'subnet': '10.0.0.0/24'},
        <String, Object?>{'transport': 'wifi', 'subnet': '192.168.1.0/24'},
      ],
    };

    final restored = decodeTrustedNetworks(document);

    expect(restored, hasLength(1));
    expect(restored.single.fingerprint.subnet, '192.168.1.0/24');
  });

  test('nothing stored is no networks rather than a failure', () {
    expect(decodeTrustedNetworks(const <String, Object?>{}), isEmpty);
    expect(
      decodeTrustedNetworks(const <String, Object?>{'networks': 'nonsense'}),
      isEmpty,
    );
  });

  test('the config carries the fingerprint the document stores', () {
    final stored =
        (encodeTrustedNetworks(const [
                  TrustedNetwork(fingerprint: _home, label: 'Home'),
                ])[NetworkKeys.networks]!
                as List)
            .single;

    expect(encodeFingerprint(_home), {
      for (final field in (stored as Map<String, Object?>).entries)
        if (field.key != NetworkKeys.label) field.key: field.value,
    });
  });
}
