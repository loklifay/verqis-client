import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import '../ssh/fake_ssh_session.dart';
import '../storage/in_memory_secure_store.dart';

/// What the command printed on a server in Russia, in the order
/// the requests finished. Its hoster carries claude.ai out through Germany.
const String refusedAnswer =
    '-\topenai-trace\t200\t\tloc=RU|\n'
    '-\tyoutube\t200\t\tnot available in your country|"GL":"RU"|\n'
    '-\tgemini\t200\t\t,2,1,200,"RUS"|\n'
    '-\topenai\t403\t\tunsupported_country|\n'
    '-\tspotify\t301\thttps://www.spotify.com/int/why-not-available/\t\n'
    '-\tclaude-trace\t200\t\tloc=DE|\n'
    '-\tnetflix\t403\t\t\n';

/// The same services from an exit in Finland. OpenAI refuses a datacenter
/// address with a 403 that says nothing about the country.
const String servedAnswer =
    '-\topenai\t403\t\t\n'
    '-\topenai-trace\t200\t\tloc=FI|\n'
    '-\tclaude-trace\t200\t\tloc=FI|\n'
    '-\tgemini\t200\t\t,2,1,200,"FIN"|\n'
    '-\tyoutube\t200\t\t"GL":"FI"|\n'
    '-\tnetflix\t302\thttps://www.netflix.com/fi-en/\t\n'
    '-\tspotify\t200\t\t\n';

const ServerCredentials _credentials = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

ContainerConfig _entrance(String name, {String? pinned}) => ContainerConfig(
  containerName: name,
  protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
  patches: {
    if (pinned != null)
      ServerPatchId.outboundAddress: {OutboundAddressPatch.addressKey: pinned},
  },
);

Server _server({List<ContainerConfig> containers = const []}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: containers,
  defaultContainerName: '',
  credentials: _credentials,
);

List<ExitAnswers> _exitsOf(
  String output, {
  List<String> pinned = const [],
  bool warp = false,
}) => switch (readServiceCheck(output, pinned: pinned, warp: warp)) {
  ServicesAnswered(:final exits) => exits,
  CurlMissing() => fail('curl was reported missing'),
};

List<ServiceAnswer> _answersOf(String output) =>
    _exitsOf(output).single.answers;

void main() {
  group('reading the answer', () {
    test('a refused region is read service by service', () {
      expect(_answersOf(refusedAnswer), [
        (
          service: CheckedService.chatGpt,
          reach: ServiceReach.unsupported,
          region: 'RU',
        ),
        (
          service: CheckedService.claude,
          reach: ServiceReach.available,
          region: 'DE',
        ),
        (
          service: CheckedService.gemini,
          reach: ServiceReach.unsupported,
          region: 'RUS',
        ),
        (
          service: CheckedService.youTubePremium,
          reach: ServiceReach.unsupported,
          region: 'RU',
        ),
        (
          service: CheckedService.netflix,
          reach: ServiceReach.unsupported,
          region: null,
        ),
        (
          service: CheckedService.spotify,
          reach: ServiceReach.unsupported,
          region: null,
        ),
      ]);
    });

    test('a served region is read service by service', () {
      expect(_answersOf(servedAnswer), [
        (
          service: CheckedService.chatGpt,
          reach: ServiceReach.available,
          region: 'FI',
        ),
        (
          service: CheckedService.claude,
          reach: ServiceReach.available,
          region: 'FI',
        ),
        (
          service: CheckedService.gemini,
          reach: ServiceReach.available,
          region: 'FIN',
        ),
        (
          service: CheckedService.youTubePremium,
          reach: ServiceReach.available,
          region: 'FI',
        ),
        (
          service: CheckedService.netflix,
          reach: ServiceReach.available,
          region: 'FI',
        ),
        (
          service: CheckedService.spotify,
          reach: ServiceReach.available,
          region: null,
        ),
      ]);
    });

    test('claude refuses by the region it placed the server in', () {
      final answers = _answersOf('-\tclaude-trace\t200\t\tloc=RU|\n');

      expect(
        answers[CheckedService.claude.index].reach,
        ServiceReach.unsupported,
      );
    });

    /// Curl prints 000 where it got no answer.
    test('a request that got no answer is unanswered', () {
      final answers = _answersOf(
        '-\topenai\t000\t\t\n-\tnetflix\t000\t\t\n-\tclaude-trace\t000\t\t\n',
      );

      expect(
        answers.map((answer) => answer.reach),
        everyElement(ServiceReach.unanswered),
      );
    });

    test('a page that answered without its sign is unanswered', () {
      final answers = _answersOf('-\tgemini\t200\t\t\n-\tyoutube\t302\t\t\n');

      expect(
        answers[CheckedService.gemini.index].reach,
        ServiceReach.unanswered,
      );
      expect(
        answers[CheckedService.youTubePremium.index].reach,
        ServiceReach.unanswered,
      );
    });

    /// The shell of some servers strips the trailing tabs of the last line.
    test('a line cut after its status is still read', () {
      final answers = _answersOf('-\tnetflix\t403');

      expect(
        answers[CheckedService.netflix.index].reach,
        ServiceReach.unsupported,
      );
    });

    test('a server without curl says so', () {
      expect(readServiceCheck('nocurl\n'), isA<CurlMissing>());
    });

    test('each pinned address is an exit of its own', () {
      final exits = _exitsOf(
        '$refusedAnswer${servedAnswer.replaceAll('-\t', '203.0.113.11\t')}',
        pinned: ['203.0.113.11'],
      );

      expect(exits.map((exit) => exit.source), [null, '203.0.113.11']);
      expect(exits.first.answers, _answersOf(refusedAnswer));
      expect(exits.last.answers, _answersOf(servedAnswer));
    });

    test('WARP is an exit of its own, after the pinned ones', () {
      final exits = _exitsOf(
        '$refusedAnswer${servedAnswer.replaceAll('-\t', 'warp\t')}',
        pinned: ['203.0.113.11'],
        warp: true,
      );

      expect(exits.map((exit) => exit.route), [
        ExitRoute.machine,
        ExitRoute.pinned,
        ExitRoute.warp,
      ]);
      expect(exits.last.source, isNull);
      expect(exits.first.answers, _answersOf(refusedAnswer));
      expect(exits.last.answers, _answersOf(servedAnswer));
    });

    test('a pinned address that left no answer is unanswered', () {
      final exits = _exitsOf(refusedAnswer, pinned: ['203.0.113.11']);

      expect(
        exits.last.answers.map((answer) => answer.reach),
        everyElement(ServiceReach.unanswered),
      );
    });
  });

  group('the addresses an entrance leaves by', () {
    test('entrances pinned to one address share it', () {
      final first = _entrance('amnezia-awg', pinned: '203.0.113.11');
      final second = _entrance('verqis-awg-alt', pinned: '203.0.113.11');

      expect(pinnedExitsOf(_server(containers: [first, second])), {
        '203.0.113.11': [first, second],
      });
    });

    test('the address the server is reached at is its own route', () {
      final server = _server(
        containers: [_entrance('amnezia-awg', pinned: '203.0.113.10')],
      );

      expect(pinnedExitsOf(server), isEmpty);
    });

    test('an entrance leaving the way the machine does is not pinned', () {
      expect(pinnedExitsOf(_server(containers: [_entrance('a')])), isEmpty);
    });

    /// What is pinned is written into a shell line, and the check runs `-4`.
    test('only an IPv4 literal is taken', () {
      final server = _server(
        containers: [
          _entrance('a', pinned: '2001:db8::1'),
          _entrance('b', pinned: r'1.2.3.4; rm -rf $HOME'),
        ],
      );

      expect(pinnedExitsOf(server), isEmpty);
    });
  });

  group('asking the server', () {
    late FakeSshSession session;
    late ProviderContainer container;

    setUp(() {
      session = FakeSshSession();
      container = ProviderContainer(
        overrides: [
          knownHostsStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          sshSessionPoolProvider.overrideWithValue(
            SshSessionPool(idle: Duration.zero),
          ),
          sshConnectProvider.overrideWithValue(
            ({
              required String hostName,
              required credentials,
              checkHostKey,
            }) async => session,
          ),
        ],
      );
    });

    tearDown(() => container.dispose());

    Future<ServiceCheck> check(Server server) =>
        container.read(Provider((ref) => checkServices(ref, server)));

    test('every service is asked in one command', () async {
      session.answer(serviceCheckCommand(), stdout: refusedAnswer);

      expect(await check(_server()), isA<ServicesAnswered>());
      expect(session.commands, [serviceCheckCommand()]);
      expect(session.isClosed, isTrue);
    });

    test('a pinned address is asked in the same command', () async {
      final server = _server(
        containers: [_entrance('amnezia-awg', pinned: '203.0.113.11')],
      );
      session.answer('for s in', stdout: refusedAnswer);

      final exits = switch (await check(server)) {
        ServicesAnswered(:final exits) => exits,
        CurlMissing() => fail('curl was reported missing'),
      };

      expect(session.commands, [
        serviceCheckCommand(['203.0.113.11']),
      ]);
      expect(exits.map((exit) => exit.source), [null, '203.0.113.11']);
    });

    test('a server with the WARP exit is asked through it too', () async {
      final xray = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
        patches: const {
          ServerPatchId.warpExit: {
            'services': ['netflix'],
          },
        },
      );
      session
        ..answer(serviceCheckCommand(), stdout: refusedAnswer)
        ..answer(
          warpServiceCheckCommand(xray),
          stdout: servedAnswer.replaceAll('-\t', 'warp\t'),
        );

      final exits = switch (await check(_server(containers: [xray]))) {
        ServicesAnswered(:final exits) => exits,
        CurlMissing() => fail('curl was reported missing'),
      };

      expect(session.commands, [
        serviceCheckCommand(),
        warpServiceCheckCommand(xray),
      ]);
      expect(exits.map((exit) => exit.route), [
        ExitRoute.machine,
        ExitRoute.warp,
      ]);
      expect(exits.last.answers, _answersOf(servedAnswer));
    });

    test('WARP is asked in the container, by the inbound that leads to it', () {
      final command = warpServiceCheckCommand(_entrance('amnezia-xray'));
      expect(command, startsWith('sudo docker exec -i amnezia-xray sh -c '));
      expect(command, contains('--socks5-hostname 127.0.0.1:9060'));
      expect(command, contains('for s in warp; do'));
    });

    test('an AmneziaWG container is asked by its WARP interface', () {
      final command = warpServiceCheckCommand(_entrance('amnezia-awg2'));
      expect(command, startsWith('sudo docker exec -i amnezia-awg2 sh -c '));
      expect(command, contains('--interface warp0'));
      expect(command, isNot(contains('--socks5-hostname')));
    });

    test('a session that fails is the failure of the check', () async {
      session.failWith(
        serviceCheckCommand(),
        const SshFailure(SshFailureReason.timeout),
      );

      await expectLater(check(_server()), throwsA(isA<SshFailure>()));
    });
  });
}
