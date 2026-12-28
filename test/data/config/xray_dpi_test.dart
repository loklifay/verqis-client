import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/xray_dpi.dart';
import 'package:verqis_client/data/config/xray_routing.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

List<Map<String, Object?>> _masksOf(Map<String, Object?>? outbound) =>
    readObjectList(
      readObject(
        readObject(outbound ?? const {}, 'streamSettings'),
        'finalmask',
      ),
      'tcp',
    );

Map<String, Object?> _settingsOf(Map<String, Object?> mask) =>
    readObject(mask, 'settings');

List<Map<String, Object?>> _noisesOf(Map<String, Object?>? outbound) {
  final masks = readObjectList(
    readObject(readObject(outbound ?? const {}, 'streamSettings'), 'finalmask'),
    'udp',
  );
  if (masks.isEmpty) return const [];
  expect(masks.single['type'], 'noise');
  return readObjectList(_settingsOf(masks.single), 'noise');
}

Map<String, Object?> _document({
  String network = 'tcp',
  String? security = 'reality',
  Map<String, Object?>? finalmask,
  List<Map<String, Object?>> after = const [],
}) => <String, Object?>{
  'outbounds': <Object?>[
    <String, Object?>{
      'protocol': 'vless',
      'streamSettings': <String, Object?>{
        'network': network,
        'security': ?security,
        'finalmask': ?finalmask,
      },
    },
    ...after,
  ],
};

void main() {
  group('what the core is told for the bypass on desktop', () {
    /// The lengths a loopback probe of this core received.
    test('positions counted from the start are cut exactly', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(tls: DpiStream(split: ['20', '7'], delayMillis: 40)),
        onDesktop: true,
      );

      expect(outbound?['tag'], XrayTags.directDpi);
      expect(outbound?['protocol'], 'freedom');
      final settings = _settingsOf(_masksOf(outbound).single);
      expect(settings['packets'], '1-1');
      expect(settings['lengths'], ['7-7', '13-13']);
      expect(settings['delays'], ['40-40', '40-40']);
      expect(settings['maxSplit'], 3);
    });

    test('a landmark becomes pieces too short to hold a name', () {
      final outbound = xrayDpiOutbound(
        DpiPreset.name.strategy,
        onDesktop: true,
      );

      final settings = _settingsOf(_masksOf(outbound).single);
      expect(settings['lengths'], ['1-8']);
      expect(settings['delays'], ['0-0', '0-0']);
      expect(settings['maxSplit'], 128);
    });

    test('an exact cut keeps its place ahead of the pieces', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(tls: DpiStream(split: ['1', '-1'], delayMillis: 5)),
        onDesktop: true,
      );

      final settings = _settingsOf(_masksOf(outbound).single);
      expect(settings['lengths'], ['1-1', '1-8']);
      expect(settings['delays'], ['5-5', '0-0']);
      expect(settings['maxSplit'], 129);
    });

    test('the start of an HTTP request is a count in all but name', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(http: DpiStream(split: ['method+2'])),
        onDesktop: true,
      );

      expect(_settingsOf(_masksOf(outbound).single)['lengths'], ['2-2']);
    });

    /// A position counts the record header, the core counts from past it.
    test('a record boundary is counted inside the handshake', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(tls: DpiStream(records: ['105'])),
        onDesktop: true,
      );

      final settings = _settingsOf(_masksOf(outbound).single);
      expect(settings['packets'], 'tlshello');
      expect(settings['lengths'], ['100-100']);
      expect(settings['delays'], ['0-0']);
      expect(settings['maxSplit'], 2);
    });

    test('records aimed at the name are cut to the end in one write', () {
      final outbound = xrayDpiOutbound(
        DpiPreset.records.strategy,
        onDesktop: true,
      );

      final masks = _masksOf(outbound);
      expect(masks, hasLength(2));
      expect(_settingsOf(masks.first)['packets'], 'tlshello');
      expect(_settingsOf(masks.first)['lengths'], ['1-8']);
      expect(_settingsOf(masks.first)['maxSplit'], 0);
      expect(_settingsOf(masks.last)['lengths'], ['1-1']);
    });

    test('the largest segment is a socket option of the outbound', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(maxSegment: 536),
        onDesktop: true,
      );

      expect(
        readObject(
          readObject(outbound ?? const {}, 'streamSettings'),
          'sockopt',
        ),
        {'tcpMaxSeg': 536},
      );
    });

    test('a fake datagram becomes noise, once per repeat', () {
      final outbound = xrayDpiOutbound(
        const DpiStrategy(datagram: DpiFake(repeats: 3)),
        onDesktop: true,
      );

      final noises = _noisesOf(outbound);
      expect(noises, hasLength(3));
      expect(noises.first, {'rand': '1200-1200'});
      expect(outbound?['settings'], isNull);
    });

    test('recorded bytes and zeroes go as they are', () {
      Map<String, Object?> noiseOf(DpiFake fake) => _noisesOf(
        xrayDpiOutbound(DpiStrategy(datagram: fake), onDesktop: true),
      ).single;

      expect(noiseOf(const DpiFake(payload: '0xc0ffee')), {
        'type': 'hex',
        'packet': 'c0ffee',
      });
      expect(noiseOf(const DpiFake(payload: DpiFake.zeroPayload, length: 3)), {
        'type': 'hex',
        'packet': '000000',
      });
    });

    test('the recorded decoy goes as its bytes', () {
      final noise = _noisesOf(
        xrayDpiOutbound(
          const DpiStrategy(datagram: DpiFake(payload: 'QUIC')),
          onDesktop: true,
        ),
      ).single;

      expect(noise['type'], 'base64');
      expect(
        base64Decode(noise['packet']! as String),
        File('server/dpi/blobs/quic_google_initial.bin').readAsBytesSync(),
      );
    });

    test('a payload that is neither bytes nor a known name is left out', () {
      expect(
        xrayDpiOutbound(
          const DpiStrategy(datagram: DpiFake(payload: 'dns')),
          onDesktop: true,
        ),
        isNull,
      );
    });

    test('what only a socket can do leaves nothing to say', () {
      expect(xrayDpiOutbound(DpiStrategy.none, onDesktop: true), isNull);
      expect(
        xrayDpiOutbound(
          const DpiStrategy(
            tls: DpiStream(outOfBand: true, disorder: true),
            datagram: DpiFake(payload: DpiFake.copyPayload),
          ),
          onDesktop: true,
        ),
        isNull,
      );
    });
  });

  group('what the app engine is given for the bypass on Android', () {
    test('the whole set rides on the outbound, past the core', () {
      const strategy = DpiStrategy(
        tls: DpiStream(split: ['midsld'], fake: true, disorder: true),
        datagram: DpiFake(repeats: 3),
      );

      final outbound = xrayDpiOutbound(strategy, onDesktop: false);

      expect(outbound?['tag'], XrayTags.directDpi);
      expect(outbound?['protocol'], 'freedom');
      expect(outbound?[xrayDpiField], encodeDpiStrategy(strategy));
      expect(outbound?['streamSettings'], isNull);
    });

    test(
      'the largest segment stays with the core, set before the connection',
      () {
        final outbound = xrayDpiOutbound(
          const DpiStrategy(maxSegment: 536),
          onDesktop: false,
        );

        expect(
          readObject(
            readObject(outbound ?? const {}, 'streamSettings'),
            'sockopt',
          ),
          {'tcpMaxSeg': 536},
        );
      },
    );

    test('no set is no outbound', () {
      expect(xrayDpiOutbound(DpiStrategy.none, onDesktop: false), isNull);
    });

    test('the handshake to the server is cut at its masked name', () {
      final first = readObjectList(
        withHandshakeCut(_document(), onDesktop: false),
        'outbounds',
      ).first;

      expect(first[xrayDpiField], encodeDpiStrategy(serverHandshakeCut));
      expect(_masksOf(first), isEmpty);
      expect(
        acceptsHandshakeCut(<String, Object?>{
          'outbounds': <Object?>[first],
        }),
        isFalse,
      );
    });
  });

  group('the handshake to the server cut in pieces', () {
    test('is laid under the connection to the server', () {
      final cut = withHandshakeCut(_document(), onDesktop: true);

      final settings = _settingsOf(
        _masksOf(readObjectList(cut, 'outbounds').first).single,
      );
      expect(settings['packets'], 'tlshello');
      expect(settings['length'], '1-8');
      expect(
        readObject(
          readObjectList(cut, 'outbounds').first,
          'streamSettings',
        )['security'],
        'reality',
      );
    });

    test('in a chain it is the entry that is cut', () {
      final chained = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'tag': XrayTags.proxy,
            'streamSettings': <String, Object?>{
              'network': 'tcp',
              'security': 'reality',
            },
          },
          <String, Object?>{
            'tag': XrayTags.entry,
            'streamSettings': <String, Object?>{
              'network': 'tcp',
              'security': 'reality',
            },
          },
        ],
      };

      final outbounds = readObjectList(
        withHandshakeCut(chained, onDesktop: true),
        'outbounds',
      );

      expect(_masksOf(outbounds.first), isEmpty);
      expect(_masksOf(outbounds.last), hasLength(1));
    });

    test('behind a balancer every server it may dial is cut', () {
      final balanced = <String, Object?>{
        ..._document(
          after: [
            <String, Object?>{
              'protocol': 'vless',
              'streamSettings': <String, Object?>{
                'network': 'grpc',
                'security': 'tls',
              },
            },
            <String, Object?>{
              'protocol': 'trojan',
              'streamSettings': <String, Object?>{
                'network': 'tcp',
                'security': 'tls',
              },
            },
            <String, Object?>{'protocol': 'freedom', 'tag': XrayTags.direct},
          ],
        ),
        'routing': <String, Object?>{
          'balancers': <Object?>[
            <String, Object?>{'tag': 'auto'},
          ],
        },
      };

      final outbounds = readObjectList(
        withHandshakeCut(balanced, onDesktop: true),
        'outbounds',
      );

      expect(
        [for (final outbound in outbounds) _masksOf(outbound).length],
        [1, 0, 1, 0],
      );
    });

    test('only a stream the core dials itself, under REALITY or TLS', () {
      expect(acceptsHandshakeCut(_document()), isTrue);
      expect(acceptsHandshakeCut(_document(network: 'raw')), isTrue);
      expect(acceptsHandshakeCut(_document(security: 'tls')), isTrue);
      expect(acceptsHandshakeCut(_document(network: 'xhttp')), isFalse);
      expect(acceptsHandshakeCut(_document(security: null)), isFalse);
      expect(
        acceptsHandshakeCut(_document(finalmask: const {'tcp': []})),
        isFalse,
      );
      expect(acceptsHandshakeCut(const {}), isFalse);
    });

    test('a document that cannot take it is left as it was', () {
      final document = _document(network: 'xhttp');

      expect(
        identical(withHandshakeCut(document, onDesktop: true), document),
        isTrue,
      );
    });

    test('the container is asked through the document it runs', () {
      ContainerConfig xray(Map<String, Object?> document) => ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: XrayProtocolConfig(
          server: const {},
          client: const {},
          protocolName: 'xray',
          clientConfig: XrayClientConfig(nativeConfig: jsonEncode(document)),
        ),
      );

      expect(containerAcceptsHandshakeCut(xray(xrayDocument())), isTrue);
      expect(
        containerAcceptsHandshakeCut(xray(_document(network: 'ws'))),
        isFalse,
      );
      expect(
        containerAcceptsHandshakeCut(
          const ContainerConfig(
            containerName: 'amnezia-xray',
            protocolConfig: XrayProtocolConfig(
              server: {},
              client: {},
              protocolName: 'xray',
              clientConfig: XrayClientConfig(nativeConfig: 'not a document'),
            ),
          ),
        ),
        isFalse,
      );
    });
  });
}
