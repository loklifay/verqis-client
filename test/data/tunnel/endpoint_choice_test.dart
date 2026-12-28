import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/tunnel/endpoint_choice.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';

final InternetAddress _first = InternetAddress('198.51.100.7');
final InternetAddress _second = InternetAddress('198.51.100.8');

Map<String, Object?> _config({
  String protocol = 'awg',
  String host = 'vpn.example.org',
  bool hopping = false,
}) => <String, Object?>{
  'protocol': protocol,
  'hostName': host,
  '${protocol}_config_data': <String, Object?>{
    'hostName': host,
    'port': '51820',
    'client_priv_key': 'client',
    'server_pub_key': 'server',
    'Jc': '4',
  },
  if (hopping) 'portHopping': <String, Object?>{'ports': '20000-20100'},
};

/// Answers at [answering], anywhere else stays silent until the test ends.
final class _FakeServer {
  _FakeServer({this.answering});

  final InternetAddress? answering;
  final List<HandshakeTarget> asked = [];
  final Completer<ProbeResult> _never = Completer<ProbeResult>();

  Future<ProbeResult> probe(HandshakeTarget target) {
    asked.add(target);
    if (target.host != answering?.address) return _never.future;
    return Future.value(const ProbeAnswered(Duration.zero));
  }
}

Future<Map<String, Object?>> _choose(
  Map<String, Object?> config,
  _FakeServer server, {
  List<InternetAddress>? found,
  bool encrypted = true,
  Duration stagger = const Duration(milliseconds: 20),
  Duration budget = const Duration(seconds: 1),
}) => withAnsweringEndpoint(
  config,
  lookup: (_) async =>
      (addresses: found ?? [_first, _second], encrypted: encrypted),
  probe: server.probe,
  xrayProbe: (_) async => fail('an AmneziaWG start asked the core'),
  stagger: stagger,
  budget: budget,
);

String _kcp({String address = 'vpn.example.org'}) => jsonEncode({
  'outbounds': [
    {
      'protocol': 'vless',
      'settings': {'address': address, 'port': 443},
      'streamSettings': {'network': 'kcp', 'security': 'tls'},
    },
    {'protocol': 'freedom', 'tag': 'direct'},
  ],
});

Map<String, Object?> _xrayConfig(String document) => <String, Object?>{
  'protocol': 'xray',
  'hostName': 'vpn.example.org',
  'xray_config_data': <String, Object?>{'config': document},
};

/// The address each document dials, and an answer for it from [answers].
Future<(Map<String, Object?>, List<String>)> _chooseXray(
  Map<String, Object?> config,
  Map<String, ProbeResult> answers, {
  List<InternetAddress>? found,
}) async {
  final asked = <String>[];
  final chosen = await withAnsweringEndpoint(
    config,
    lookup: (_) async =>
        (addresses: found ?? [_first, _second], encrypted: true),
    probe: (_) async => fail('an XRay start asked for a handshake'),
    xrayProbe: (documents) async {
      asked.addAll(documents.map(_dialled));
      return [
        for (final document in documents)
          answers[_dialled(document)] ?? const ProbeSilence(),
      ];
    },
  );
  return (chosen, asked);
}

String _dialled(String document) {
  final decoded = jsonDecode(document) as Map<String, Object?>;
  final outbound = readObjectList(decoded, 'outbounds').first;
  return readString(readObject(outbound, 'settings'), 'address') ?? '';
}

void main() {
  test('a silent first address gives way to one that answers', () async {
    final chosen = await _choose(_config(), _FakeServer(answering: _second));

    expect(chosen[ConfigKeys.answeringAddress], '198.51.100.8');
  });

  test('the config keeps the name for every later attempt', () async {
    final chosen = await _choose(_config(), _FakeServer(answering: _second));

    expect(chosen['hostName'], 'vpn.example.org');
    expect(
      (chosen['awg_config_data']! as Map<String, Object?>)['hostName'],
      'vpn.example.org',
      reason: 'a session raised again looks the name up anew',
    );
  });

  test('the probe carries the keys, the port and the obfuscation', () async {
    final server = _FakeServer(answering: _first);

    await _choose(_config(), server);

    final target = server.asked.single;
    expect(target.port, 51820);
    expect(target.clientPrivateKey, 'client');
    expect(target.serverPublicKey, 'server');
    expect(target.obfuscation['Jc'], '4');
  });

  test('an answer within the stagger asks nothing else', () async {
    final server = _FakeServer(answering: _first);

    final chosen = await _choose(
      _config(),
      server,
      stagger: const Duration(seconds: 1),
    );

    expect(chosen[ConfigKeys.answeringAddress], '198.51.100.7');
    expect(server.asked.map((target) => target.host), ['198.51.100.7']);
  });

  test(
    'when none answers within the budget the config is left alone',
    () async {
      final config = _config();
      final server = _FakeServer();

      final chosen = await _choose(
        config,
        server,
        budget: const Duration(milliseconds: 100),
      );

      expect(chosen, same(config));
      expect(
        server.asked.map((target) => target.host),
        ['198.51.100.7', '198.51.100.8'],
        reason:
            'the stagger lapses before the budget does, and only the budget '
            'ends a start whose every address is silent',
      );
    },
  );

  test('nothing is probed where there is nothing to choose between', () async {
    final server = _FakeServer(answering: _first);
    final cases = {
      'a literal': _config(host: '203.0.113.5'),
      'port hopping': _config(hopping: true),
      'another protocol': _config(protocol: 'xray'),
    };

    for (final MapEntry(key: name, value: config) in cases.entries) {
      expect(await _choose(config, server), same(config), reason: name);
    }
    expect(server.asked, isEmpty);
  });

  test('the only address is handed on unasked, the name kept', () async {
    final server = _FakeServer(answering: _first);

    final chosen = await _choose(_config(), server, found: [_first, _first]);

    expect(chosen[ConfigKeys.answeringAddress], '198.51.100.7');
    expect(chosen['hostName'], 'vpn.example.org');
    expect(server.asked, isEmpty);
  });

  test('the only address is looked up again where it may mislead', () async {
    final server = _FakeServer(answering: _first);
    final config = _config();

    expect(
      await _choose(config, server, found: [_first], encrypted: false),
      same(config),
      reason: 'the network itself named it',
    );
    expect(
      await _choose(config, server, found: [InternetAddress('2001:db8::7')]),
      same(config),
      reason: 'the network may not reach IPv6',
    );
    expect(await _choose(config, server, found: const []), same(config));
  });

  test('a lookup that fails leaves the name to the engine', () async {
    final config = _config();

    final chosen = await withAnsweringEndpoint(
      config,
      lookup: (_) async => throw const SocketException('no such host'),
      probe: _FakeServer(answering: _first).probe,
      xrayProbe: (_) async => const [],
    );

    expect(chosen, same(config));
  });

  group('XRay over datagrams', () {
    test('dials the address that answered first through the core', () async {
      final (chosen, asked) = await _chooseXray(_xrayConfig(_kcp()), {
        '198.51.100.7': const ProbeAnswered(Duration(milliseconds: 90)),
        '198.51.100.8': const ProbeAnswered(Duration(milliseconds: 40)),
      });

      expect(asked, ['198.51.100.7', '198.51.100.8']);
      expect(chosen[ConfigKeys.answeringAddress], '198.51.100.8');
    });

    test('keeps the name in the document for every later attempt', () async {
      final (chosen, _) = await _chooseXray(_xrayConfig(_kcp()), {
        '198.51.100.8': const ProbeAnswered(Duration(milliseconds: 40)),
      });

      expect(chosen['hostName'], 'vpn.example.org');
      final document =
          (chosen['xray_config_data']! as Map<String, Object?>)['config']!
              as String;
      expect(document, _kcp(), reason: 'the engine pins the name it dials');
    });

    test('hands the only address on without asking the core', () async {
      final (chosen, asked) = await _chooseXray(
        _xrayConfig(_kcp()),
        const {},
        found: [_first],
      );

      expect(chosen[ConfigKeys.answeringAddress], '198.51.100.7');
      expect(asked, isEmpty);
    });

    test('is left to the core when no address answered', () async {
      final config = _xrayConfig(_kcp());

      final (chosen, _) = await _chooseXray(config, const {});

      expect(chosen, same(config));
    });

    test('is not asked about a transport over TCP', () async {
      final config = _xrayConfig(_kcp().replaceFirst('"kcp"', '"grpc"'));

      final (chosen, asked) = await _chooseXray(config, const {});

      expect(chosen, same(config));
      expect(asked, isEmpty);
    });
  });
}
