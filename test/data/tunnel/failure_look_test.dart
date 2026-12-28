import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_flavour.dart';
import 'package:verqis_client/data/tunnel/failure_look.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';

import '../config/config_fixtures.dart';

const ServerGreeting _accepted = ServerGreeting(own: GreetingAnswer.accepted);

FailureLook? _look(Map<String, Object?> json, {String? container}) {
  final server = decodeServer(id: 'a', json: json);
  return failureLookAt(
    server,
    ConnectionVariant(
      serverId: server.id,
      containerName: container ?? server.containers.first.containerName,
    ),
  );
}

FailureLook _xray({
  Map<String, Object?>? document,
  Map<String, Object?> more = const {},
}) =>
    _look({...xrayIssuedServerJson(document: document), ...more}) ??
    (throw TestFailure('nothing to look at'));

Map<String, Object?> _administered({String host = '203.0.113.20'}) => {
  'hostName': host,
  'userName': 'root',
  'password': 'secret',
  'port': 2222,
};

/// A network of canned answers that writes down what it was asked.
final class _Network {
  List<InternetAddress> addresses = [InternetAddress('203.0.113.20')];
  Map<String, ServerDoor> doors = {};
  ServerGreeting? greeting = _accepted;
  AppFailure? refused;
  ProbeResult through = const ProbeSilence();
  FreezeVerdict freeze = FreezeVerdict.held;

  final List<String> looked = [];
  final List<List<String>> knocked = [];
  final List<String> greeted = [];
  final List<ProbeTarget> asked = [];

  FailureSources get sources => FailureSources(
    lookup: (host) async {
      looked.add(host);
      if (addresses.isEmpty) throw const SocketException('no such name');
      return (addresses: addresses, encrypted: false);
    },
    reach: ({doors = const [], document}) async {
      if (refused case final failure?) throw failure;
      if (document != null) {
        greeted.add(document);
        return ServerReach(greeting: greeting);
      }
      knocked.add(doors);
      return ServerReach(
        doors: [
          for (final door in doors) this.doors[door] ?? ServerDoor.silent,
        ],
      );
    },
    through: (target) async {
      asked.add(target);
      return through;
    },
    freezes: (documents) async => [for (final _ in documents) freeze],
  );

  Future<List<FailureLayers>> ask(FailureLook look) async {
    final reports = <FailureLayers>[];
    await findFailure(look, sources, report: reports.add);
    return reports;
  }

  Future<FailureCause?> cause(FailureLook look) async =>
      (await ask(look)).last.cause;
}

void main() {
  group('what is asked of an entrance', () {
    test('REALITY is greeted at the server and compared with SSH', () {
      final look = _xray(more: _administered());

      expect(look.opening, EntranceOpening.reality);
      expect((look.host, look.port), ('203.0.113.20', 443));
      expect(look.document, isNotNull);
      expect(look.machinePorts, [2222]);
      expect(look.machineKnown, isTrue);
    });

    test('a machine with no other port known is tried at a common one', () {
      final look = _xray();

      expect(look.machinePorts, [80], reason: '443 is the entrance itself');
      expect(look.machineKnown, isFalse);
    });

    test('SSH at another address says nothing of this one', () {
      final look = _xray(more: _administered(host: '198.51.100.7'));

      expect(look.machinePorts, [80]);
    });

    test('AmneziaWG is compared with the XRay entrance beside it', () {
      final look = _look(twoContainerServerJson(host: '203.0.113.20'));

      expect(look?.opening, EntranceOpening.silent);
      expect(look?.document, isNull);
      expect(look?.machinePorts, [443]);
      expect(look?.machineKnown, isTrue);
    });

    test('XRay over UDP is not greeted', () {
      final look = _xray(document: hysteriaDocument());

      expect(look.opening, EntranceOpening.silent);
      expect(look.document, isNull);
      expect(look.machinePorts, [443]);
    });

    test('a chain is asked at the server the device dials', () {
      final last = xrayDocument(host: '198.51.100.7');
      final [outbound as Map<String, Object?>] = last['outbounds']! as List;
      final first = <String, Object?>{
        ...(xrayDocument()['outbounds']! as List).first as Map<String, Object?>,
        'tag': 'hop',
      };
      (outbound['streamSettings']! as Map<String, Object?>)['sockopt'] = {
        'dialerProxy': 'hop',
      };
      final look = _xray(
        document: {
          'outbounds': [outbound, first],
        },
      );

      expect(look.host, '203.0.113.20');
      expect(xrayDialledOf(look.document ?? '')?.host, '203.0.113.20');
    });

    test('a protocol nothing can be asked of has no look', () {
      expect(_look(openVpnServerJson()), isNull);
    });
  });

  group('findFailure', () {
    late _Network network;

    setUp(() => network = _Network());

    test('asks the machine and the entrance in one look', () async {
      network.doors = {
        '203.0.113.20:443': ServerDoor.open,
        '203.0.113.20:2222': ServerDoor.open,
      };

      final cause = await network.cause(_xray(more: _administered()));

      expect(cause, FailureCause.nothingThrough);
      expect(network.knocked, [
        ['203.0.113.20:443', '203.0.113.20:2222'],
      ]);
      expect(network.greeted, hasLength(1));
      expect(network.looked, isEmpty, reason: 'an address needs no lookup');
    });

    test('a shut door is not greeted', () async {
      network.doors = {'203.0.113.20:443': ServerDoor.refused};

      expect(await network.cause(_xray()), FailureCause.portClosed);
      expect(network.greeted, isEmpty);
    });

    test('a name is asked once and gives way to its address', () async {
      network.doors = {'203.0.113.20:443': ServerDoor.open};
      final look = _xray(document: xrayDocument(host: 'vpn.example.org'));

      final reports = await network.ask(look);

      expect(network.looked, ['vpn.example.org']);
      expect(reports.last.name, ServerNameAnswer.found);
      expect(xrayDialledOf(network.greeted.single)?.host, '203.0.113.20');
      final through = network.asked.whereType<XrayTarget>().single;
      expect(
        jsonDecode(through.documents.single).toString(),
        isNot(contains('vpn.')),
      );
    });

    test('a name with no address or one of no server ends the look', () async {
      final look = _xray(document: xrayDocument(host: 'vpn.example.org'));

      network.addresses = [];
      expect(await network.cause(look), FailureCause.nameMissing);
      for (final placed in ['127.0.0.1', '0.0.0.0', '198.18.0.7', '::1']) {
        network.addresses = [InternetAddress(placed)];
        expect(await network.cause(look), FailureCause.nameMisled);
      }
      expect(network.knocked, isEmpty);
      expect(network.asked, isEmpty);
    });

    test('a server at home by its name is a server', () async {
      network
        ..addresses = [InternetAddress('192.168.1.10')]
        ..doors = {'192.168.1.10:443': ServerDoor.open};

      final reports = await network.ask(
        _xray(document: xrayDocument(host: 'home.example.org')),
      );

      expect(reports.last.name, ServerNameAnswer.found);
    });

    test('IPv4 is asked before IPv6', () async {
      network.addresses = [
        InternetAddress('2001:db8::20'),
        InternetAddress('203.0.113.20'),
      ];

      await network.ask(_xray(document: xrayDocument(host: 'a.example.org')));

      expect(network.knocked.single.first, '203.0.113.20:443');
    });

    test('an IPv6 address is knocked on in brackets', () async {
      await network.ask(_xray(document: xrayDocument(host: '2001:db8::20')));

      expect(network.knocked.single.first, '[2001:db8::20]:443');
    });

    test('an answer that stalls on a long page is a freeze', () async {
      network
        ..through = const ProbeAnswered(Duration(milliseconds: 60))
        ..freeze = FreezeVerdict.frozen;

      expect(await network.cause(_xray()), FailureCause.frozen);

      network.freeze = FreezeVerdict.unknown;
      expect(await network.cause(_xray()), FailureCause.none);
    });

    test('a platform that cannot look leaves the cause unnamed', () async {
      network
        ..refused = const TunnelFailure(TunnelFailureReason.channelMissing)
        ..through = const ProbeUnaskable('core');

      expect(await network.cause(_xray()), FailureCause.unasked);
    });

    test(
      'each answer is reported as it comes, the last one complete',
      () async {
        network.doors = {'203.0.113.20:443': ServerDoor.open};

        final reports = await network.ask(_xray());

        expect(reports.first.door, isNull);
        expect(reports.where((it) => it.complete), hasLength(1));
        expect(reports.last.complete, isTrue);
        expect(reports.map((it) => it.greeting).nonNulls, isNotEmpty);
      },
    );

    test('what a snapshot gets says each layer in a word', () async {
      network.doors = {'203.0.113.20:443': ServerDoor.open};

      final layers = (await network.ask(_xray())).last;

      expect(layers.facts, {
        'Entrance': 'reality',
        'Port': 'open',
        'Greeting': 'accepted',
        'Another name': '-',
        'With no key': '-',
        'Through': 'silent',
        'Other ports': 'silent, a guessed one',
        'Cause': 'nothingThrough',
      });
    });
  });
}
