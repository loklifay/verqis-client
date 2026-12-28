import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/platform/pigeon/dpi_probe.g.dart';
import 'package:verqis_client/data/traffic/dpi_probe.dart';
import 'package:verqis_client/data/traffic/dpi_probe_candidates.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_probe_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Milliseconds for an answer, a sentence for a refusal, null for silence.
typedef _Answer = Object? Function(String name, int candidate, int call);

/// The router's side of the channel. It answers by the candidate itself, as an
/// index into [dpiProbeCandidates], and by how many times the set was tried on
/// the name, so a set can answer only sometimes.
final class _ProbeHost extends DpiProbeHostApi {
  final List<
    ({
      String name,
      List<int> candidates,
      int timeoutMillis,
      bool firstOnly,
      int budgetMillis,
    })
  >
  probes = [];
  _Answer answer = (_, _, _) => null;

  /// Answers the confirmation on every address. [answer] is the quick pass's,
  /// and null leaves the confirmation to it.
  _Answer? confirm;
  Object? failure;
  void Function() onProbe = () {};

  /// Held until completed, for a probe to be in flight.
  Completer<void>? gate;

  /// Held until completed, for the start of a run to be in flight.
  Completer<void>? beginGate;

  /// What each name's answers say of HTTP/3, nothing for a missing name.
  Map<String, bool> http3 = {};

  /// The network a search holds, null for a device with none.
  int? network = 7;

  /// Every network a run began on, and every run a call named, in order.
  final List<int> named = [];
  final List<int> begun = [];
  final List<int> ended = [];
  final List<int> budgets = [];

  /// The call from which on, counted as it is made, the engine answers that
  /// the device moved.
  int? movesAt;

  /// The call from which on the run's budget is spent.
  int? overAt;

  /// Names whose every failure is the name's rather than the strategy's, and
  /// sets whose failures the engine says are so.
  Set<String> unreachable = {};
  Set<int> unreachableSets = {};

  /// Names the network's resolver answered only with non-public addresses.
  Set<String> spoofed = {};

  @override
  Future<int?> pinNetwork() async => network;

  @override
  Future<int> begin(int network, int budgetMillis) async {
    await beginGate?.future;
    named.add(network);
    budgets.add(budgetMillis);
    begun.add(begun.length + 1);
    return begun.length;
  }

  /// Names being walked right now, and the most of them at any one time.
  final List<String> walking = [];
  int widest = 0;

  static final List<String> _known = [
    for (final candidate in dpiProbeCandidates)
      jsonEncode(encodeDpiStrategy(candidate)),
  ];

  @override
  Future<String> probe(
    int run,
    String name,
    String candidates,
    int timeoutMillis,
    bool firstOnly,
    int budgetMillis,
  ) async {
    final walked = [
      for (final candidate in jsonDecode(candidates) as List)
        _known.indexOf(jsonEncode(candidate)),
    ];
    probes.add((
      name: name,
      candidates: walked,
      timeoutMillis: timeoutMillis,
      firstOnly: firstOnly,
      budgetMillis: budgetMillis,
    ));
    final position = probes.length;
    onProbe();
    walking.add(name);
    widest = walking.length > widest ? walking.length : widest;
    await Future<void>.delayed(Duration.zero);
    await gate?.future;
    walking.remove(name);
    final thrown = failure;
    if (thrown != null) throw thrown;

    int call(int candidate) => probes
        .where(
          (probe) => probe.name == name && probe.candidates.contains(candidate),
        )
        .length;
    if (movesAt case final int at when position >= at) {
      return jsonEncode({'results': <Object?>[], 'moved': true});
    }
    if (overAt case final int at when position >= at) {
      return jsonEncode({'results': <Object?>[], 'over': true});
    }
    final answering = firstOnly ? answer : confirm ?? answer;
    return jsonEncode({
      'results': [
        for (final (index, candidate) in walked.indexed)
          {
            ...switch (answering(name, candidate, call(candidate))) {
              final int millis => {
                'index': index,
                'ok': true,
                'millis': millis,
              },
              final String problem => {
                'index': index,
                'error': problem,
                if (unreachable.contains(name) ||
                    unreachableSets.contains(candidate))
                  'unreachable': true,
                if (spoofed.contains(name)) 'spoofed': true,
              },
              _ => {'index': index},
            },
            if (http3[name] case final bool offers) 'h3': offers,
          },
      ],
    });
  }

  /// Names asked about QUIC, in order. Null answers as the channel does where
  /// the router lacks the method.
  final List<String> quicAsked = [];
  bool? quicAnswers = true;
  bool quicMoves = false;
  void Function() onQuic = () {};

  @override
  Future<String> probeQuic(int run, String name, int timeoutMillis) async {
    quicAsked.add(name);
    onQuic();
    if (quicMoves) return jsonEncode({'ok': false, 'moved': true});
    return switch (quicAnswers) {
      true => jsonEncode({'ok': true, 'millis': 80}),
      false => jsonEncode({'ok': false, 'error': 'silenced'}),
      null => throw PlatformException(code: 'channel-error'),
    };
  }

  @override
  Future<void> end(int run) async => ended.add(run);
}

void main() {
  late ProviderContainer container;
  late _ProbeHost host;
  late List<Override> overrides;

  /// What the device stands on at each look, the last one for good.
  var networks = <ObservedNetwork>[];

  /// Holds the next look at the network until the test completes it.
  Completer<void>? lookHeld;
  var looking = Completer<void>();

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    host = _ProbeHost();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );

    overrides = [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestStores().overrides,
      dpiProbeChannelProvider.overrideWithValue(DpiProbeChannel(host)),
      currentNetworkProvider.overrideWith((ref) async {
        if (lookHeld case final held?) {
          lookHeld = null;
          looking.complete();
          await held.future;
        }
        return networks.length > 1
            ? networks.removeAt(0)
            : networks.firstOrNull;
      }),
    ];
    container = ProviderContainer(overrides: overrides);
  });

  tearDown(() {
    container.dispose();
    networks = [];
    lookHeld = null;
    looking = Completer<void>();
  });

  /// Held as the screen holds it: with nobody listening, the search would be
  /// disposed at its first wait.
  Future<DpiProbeState> run(String names) async {
    container.listen(dpiProbeControllerProvider, (_, _) {});
    await container.read(dpiProbeControllerProvider.notifier).run(names);
    return container.read(dpiProbeControllerProvider);
  }

  test('every candidate is handed over, in the order it is walked', () async {
    await run('Example.COM ');

    expect(
      host.probes.map((probe) => probe.name),
      everyElement('example.com'),
      reason: 'a name is matched in lower case everywhere else too',
    );
    expect(host.probes.map((probe) => probe.candidates), [
      for (var index = 0; index < dpiProbeCandidates.length; index++) [index],
    ], reason: 'the control goes first, and each candidate is a call');
    expect(host.probes.map((probe) => probe.firstOnly), [
      false,
      for (var index = 1; index < dpiProbeCandidates.length; index++) true,
    ], reason: 'the control asks every address, the quick pass the first');
    expect(
      host.probes.map((probe) => probe.timeoutMillis),
      everyElement(dpiProbeTimeout.inMilliseconds),
    );
    expect(host.budgets, [dpiProbeBudget.inMilliseconds]);
    expect(host.ended, [1], reason: 'a run is ended once it is done');
  });

  test('QUIC is asked once per name, after every round', () async {
    host.quicAnswers = false;

    final state = await run('a.example, b.example');

    expect(host.quicAsked, ['a.example', 'b.example']);
    final finished = state as DpiProbeFinished;
    expect(finished.quicSilenced, ['a.example', 'b.example']);
  });

  test(
    'an unanswered Initial of a name without HTTP/3 is not silenced',
    () async {
      host.answer = (_, _, _) => 20;
      host.http3 = {'plain.example': false, 'quic.example': true};
      host.quicAnswers = false;

      final finished = await run(
        'plain.example, quic.example, old.example',
      ) as DpiProbeFinished;

      expect(finished.quicUndeclared, ['plain.example']);
      expect(
        finished.quicSilenced,
        ['quic.example', 'old.example'],
        reason:
            'an engine that does not tell leaves the Initial as the verdict',
      );
    },
  );

  test('a router that cannot ask about QUIC leaves it unsaid', () async {
    host.quicAnswers = null;

    final finished = await run('a.example') as DpiProbeFinished;

    expect(finished.quic, isEmpty);
    expect(finished.quicUnchecked, isEmpty);
  });

  test('the budget keeps the QUIC of every name its longest', () {
    expect(
      dpiProbeQuicAtMost(dpiProbeQuicTimeout),
      const Duration(seconds: 20),
    );
    for (final (names, concurrency, seconds) in [
      (0, 1, 0),
      (1, 3, 20),
      (3, 3, 20),
      (5, 3, 40),
      (5, 1, 100),
    ]) {
      expect(
        dpiProbeQuicReserve(names, concurrency: concurrency),
        Duration(seconds: seconds),
        reason: '$names names by $concurrency',
      );
    }
  });

  test('a candidate is cut where the time kept for QUIC begins', () async {
    host.unreachable = {'gone.example'};
    host.answer = (_, _, _) => 'timeout';

    await run('gone.example');
    final alone = host.probes.single.budgetMillis;
    host.probes.clear();
    await run('a.example, b.example, c.example, d.example');

    expect(dpiProbeBudget.inMilliseconds - alone, greaterThanOrEqualTo(20_000));
    expect(
      dpiProbeBudget.inMilliseconds - host.probes.first.budgetMillis,
      greaterThanOrEqualTo(40_000),
      reason: 'four names by three take two waves',
    );
  });

  test('a name the budget never reached is owed its QUIC verdict', () async {
    host.answer = (_, _, _) => 'timeout';
    host.overAt = 2;

    final finished = await run('a.example, b.example') as DpiProbeFinished;

    expect(finished.unmeasured, {'b.example'});
    expect(finished.quic.keys, ['a.example']);
    expect(finished.quicUnchecked, {'b.example'});
  });

  test('dropping QUIC marks the ranked sets and the climb', () async {
    host.answer = (_, candidate, _) => candidate == 2 ? 40 : 'timeout';
    host.quicAnswers = false;
    await run('a.example');

    await container.read(dpiProbeControllerProvider.notifier).dropQuic();

    final finished = container.read(dpiProbeControllerProvider);
    expect((finished as DpiProbeFinished).quicDropped, isTrue);
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2].copyWith(blockQuic: true),
    ]);
  });

  test('the most reliable set leads, not the first to answer', () async {
    host.answer = (_, candidate, call) => switch (candidate) {
      2 when call == 1 => 40,
      3 => 12,
      _ => 'timeout',
    };

    final finished = await run('example.com') as DpiProbeFinished;

    expect(finished.winner?.strategy, dpiProbeCandidates[3]);
    expect(finished.winner?.succeeded, dpiProbeRounds);
    expect(finished.top.map((score) => score.strategy), [
      dpiProbeCandidates[3],
      dpiProbeCandidates[2],
    ], reason: 'the one that answered once is still the one to try next');
    expect(finished.answersUntouched, isFalse);
  });

  test(
    'a set opening more names ranks above one opening one more often',
    () async {
      host.answer = (name, candidate, _) => switch ((name, candidate)) {
        (_, 5) => 30,
        ('a.example', 2) => 10,
        _ => null,
      };

      final finished = await run('a.example, b.example') as DpiProbeFinished;

      expect(finished.winner?.strategy, dpiProbeCandidates[5]);
      expect(finished.winner?.namesPassed, 2);
      expect(finished.top[1].namesPassed, 1);
    },
  );

  test(
    'a set that never answered on a name is not tried on it again',
    () async {
      host.answer = (_, candidate, _) => candidate == 4 ? 20 : null;

      await run('example.com');

      expect(host.probes.map((probe) => probe.candidates), [
        for (var index = 0; index < dpiProbeCandidates.length; index++) [index],
        [4],
        [4],
      ]);
      expect(
        host.probes.skip(dpiProbeCandidates.length).map((p) => p.firstOnly),
        [false, false],
        reason: 'what answered the quick pass is confirmed on every address',
      );
    },
  );

  test('a name that answers untouched is said to need nothing', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate <= 1 ? 15 : null;

    final finished = await run('example.com') as DpiProbeFinished;

    expect(finished.answersUntouched, isTrue);
    expect(
      finished.winner,
      isNull,
      reason: 'every set was credited with the name, and none was tried on it',
    );
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ], reason: 'a climb is written only from sets that opened something');
  });

  test('a name that opens untouched is not walked any further', () async {
    host.answer = (name, candidate, _) =>
        name == 'open.example' || candidate == 4 ? 20 : null;

    final finished =
        await run('open.example, shut.example') as DpiProbeFinished;

    expect(
      host.probes
          .where((probe) => probe.name == 'open.example')
          .map((probe) => probe.candidates),
      everyElement([0]),
      reason: 'with the control through, no other set is told from another',
    );
    expect(finished.winner?.strategy, dpiProbeCandidates[4]);
    expect(finished.winner?.namesPassed, 2);
    expect(
      finished.winner?.elapsed,
      const Duration(milliseconds: 20),
      reason: 'a set is timed only where it ran',
    );
  });

  test('nothing answering is an answer of its own', () async {
    host.answer = (_, _, _) => 'timeout';

    final finished = await run('example.com') as DpiProbeFinished;

    expect(finished.winner, isNull);
    expect(finished.answersUntouched, isFalse);
  });

  test('a ranking becomes the climb a learned name walks', () async {
    host.answer = (_, candidate, _) => switch (candidate) {
      3 => 12,
      1 => 30,
      _ => null,
    };

    await run('example.com');

    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[1],
      dpiProbeCandidates[3],
    ]);
  });

  test('a ranking made under a session is the climb', () async {
    final tunnel = FakeTunnelChannel();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        ...overrides,
        tunnelChannelProvider.overrideWithValue(tunnel),
      ],
    );
    container.read(connectionStateControllerProvider);
    tunnel.emitStatus(ConnectionStatus.connected);
    await Future<void>.delayed(Duration.zero);
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;

    expect(await run('example.com'), isA<DpiProbeFinished>());
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[3],
    ], reason: 'the router ties a search to the network under the tunnel');
    await tunnel.dispose();
  });

  test('a stopped search asks nothing more and leaves the climb', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    host.onProbe = () {
      host.onProbe = () {};
      unawaited(container.read(dpiProbeControllerProvider.notifier).stop());
    };

    expect(
      await run('example.com, example.org'),
      isNot(isA<DpiProbeFinished>()),
    );
    expect(host.probes, hasLength(1), reason: 'the next batch is not begun');
    expect(host.quicAsked, isEmpty);
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('a stop during the last look at the network keeps nothing', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    final look = Completer<void>();
    host.onQuic = () => lookHeld = look;
    container.listen(dpiProbeControllerProvider, (_, _) {});
    final controller = container.read(dpiProbeControllerProvider.notifier);

    final running = controller.run('example.com');
    await looking.future;
    await controller.stop();
    look.complete();
    await running;

    expect(
      container.read(dpiProbeControllerProvider),
      isA<DpiProbeCancelled>(),
    );
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('a search that ranked nothing leaves the climb it found', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, _, _) => 'timeout';

    await run('example.com');

    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('a network changed between candidates drops the ranking', () async {
    networks = [
      for (final gateway in ['192.168.1.1', '10.0.0.1'])
        (
          fingerprint: NetworkFingerprint(
            transport: NetworkTransport.wifi,
            subnet: '${gateway.substring(0, gateway.lastIndexOf('.'))}.0/24',
            gateway: gateway,
          ),
          name: null,
          metered: false,
          routerMac: null,
        ),
    ];
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;

    expect(await run('example.com'), isA<DpiProbeNetworkChanged>());
    expect(host.probes, hasLength(1), reason: 'nothing was asked after it');
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('a network changed within a round stops it at the next name', () async {
    ObservedNetwork wifi(String gateway) => (
      fingerprint: NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '${gateway.substring(0, gateway.lastIndexOf('.'))}.0/24',
        gateway: gateway,
      ),
      name: null,
      metered: false,
      routerMac: null,
    );
    networks = [wifi('192.168.1.1'), wifi('10.0.0.1')];
    host.answer = (_, _, _) => 12;
    final names = [for (var index = 0; index < 8; index++) 'n$index.example'];

    expect(await run(names.join(' ')), isA<DpiProbeNetworkChanged>());
    expect(
      host.probes.length,
      lessThanOrEqualTo(DpiProbeChannel(host).concurrency),
      reason: 'no name was begun after the move was seen',
    );
    expect(host.quicAsked, isEmpty);
  });

  test('a network changed under the QUIC part drops the ranking', () async {
    ObservedNetwork wifi(String gateway) => (
      fingerprint: NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '${gateway.substring(0, gateway.lastIndexOf('.'))}.0/24',
        gateway: gateway,
      ),
      name: null,
      metered: false,
      routerMac: null,
    );
    networks = [wifi('192.168.1.1')];
    host.onQuic = () => networks = [wifi('10.0.0.1')];
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;

    expect(await run('example.com'), isA<DpiProbeNetworkChanged>());
    expect(host.quicAsked, ['example.com']);
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('every call names the network held when the search began', () async {
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;

    await run('a.example b.example');

    expect(host.named, [7], reason: 'the run holds it for every call');
    expect(host.quicAsked, hasLength(2));
  });

  test('a device with no network to search on says so', () async {
    host.network = null;

    final state = await run('example.com');

    expect(
      (state as DpiProbeFailed).failure,
      const DpiEngineFailure(DpiEngineFailureReason.noInterface),
    );
    expect(host.probes, isEmpty);
  });

  test('the engine leaving the held network drops the ranking', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    host.movesAt = 2;

    expect(await run('example.com'), isA<DpiProbeNetworkChanged>());
    expect(host.probes, hasLength(2), reason: 'nothing was asked after it');
    expect(host.quicAsked, isEmpty);
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('the engine leaving the network under QUIC drops the ranking', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    host.quicMoves = true;

    expect(await run('a.example b.example'), isA<DpiProbeNetworkChanged>());
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test("a failure that is the name's is told from the strategy's", () async {
    host.unreachable = {'gone.example'};
    host.answer = (_, _, _) => 'connection refused';
    final candidates = dpiProbeCandidates.take(2).toList();

    final search = DpiProbeRun(1, dpiProbeBudget);
    final answer = await DpiProbeChannel(host).probe(
      search,
      name: 'gone.example',
      candidates: candidates,
      timeout: dpiProbeTimeout,
      budget: dpiProbeBudget,
    );
    final refused = await DpiProbeChannel(host).probe(
      search,
      name: 'blocked.example',
      candidates: candidates,
      timeout: dpiProbeTimeout,
      budget: dpiProbeBudget,
    );

    expect(
      (answer as Success<DpiProbeAnswer>).value.outcomes.map(
        (outcome) => outcome.unreachable,
      ),
      [true, true],
    );
    expect(
      (refused as Success<DpiProbeAnswer>).value.outcomes.map(
        (outcome) => outcome.unreachable,
      ),
      [false, false],
    );
  });

  test(
    'several black holes end at the budget, apart from what was measured',
    () async {
      await container.read(dpiClimbOrderControllerProvider.notifier).set([
        dpiProbeCandidates[2],
      ]);
      host.overAt = 5;

      final finished =
          await run('a.example, b.example, c.example') as DpiProbeFinished;

      expect(finished.measured, 4);
      expect(
        finished.measured + finished.skipped,
        3 * dpiProbeCandidates.length,
        reason: 'every attempt of the quick pass is measured or skipped',
      );
      expect(finished.winner, isNull);
      expect(container.read(dpiClimbOrderControllerProvider), [
        dpiProbeCandidates[2],
      ]);
    },
  );

  test('a stop midway says so at once and ends the run', () async {
    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      dpiProbeCandidates[2],
    ]);
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    final gate = host.gate = Completer<void>();
    container.listen(dpiProbeControllerProvider, (_, _) {});
    final searching = container
        .read(dpiProbeControllerProvider.notifier)
        .run('example.com');
    await pumpEventQueue();
    expect(host.probes, hasLength(1));

    await container.read(dpiProbeControllerProvider.notifier).stop();

    expect(
      container.read(dpiProbeControllerProvider),
      isA<DpiProbeCancelled>(),
    );
    expect(host.ended, [1], reason: 'the engine is told before the call ends');
    gate.complete();
    await searching;
    expect(
      container.read(dpiProbeControllerProvider),
      isA<DpiProbeCancelled>(),
    );
    expect(host.probes, hasLength(1));
    expect(host.quicAsked, isEmpty);
    expect(container.read(dpiClimbOrderControllerProvider), [
      dpiProbeCandidates[2],
    ]);
  });

  test('a run that started after its stop is ended once, unasked', () async {
    final starting = host.beginGate = Completer<void>();
    container.listen(dpiProbeControllerProvider, (_, _) {});
    final searching = container
        .read(dpiProbeControllerProvider.notifier)
        .run('example.com');
    await pumpEventQueue();

    await container.read(dpiProbeControllerProvider.notifier).stop();
    expect(host.ended, isEmpty);
    starting.complete();
    await searching;

    expect(host.ended, [1]);
    expect(host.probes, isEmpty);
    expect(host.quicAsked, isEmpty);
    expect(
      container.read(dpiProbeControllerProvider),
      isA<DpiProbeCancelled>(),
    );
  });

  test(
    'a search begun right after a stop waits for the call in flight',
    () async {
      host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
      final gate = host.gate = Completer<void>();
      container.listen(dpiProbeControllerProvider, (_, _) {});
      final controller = container.read(dpiProbeControllerProvider.notifier);
      final first = controller.run('example.com');
      await pumpEventQueue();
      await controller.stop();

      final second = controller.run('example.org');
      await pumpEventQueue();
      expect(host.begun, [
        1,
      ], reason: 'the second run begins once the first call is back');
      host.gate = null;
      gate.complete();
      await Future.wait([first, second]);

      final finished = container.read(dpiProbeControllerProvider);
      expect((finished as DpiProbeFinished).names, ['example.org']);
      expect(finished.winner?.strategy, dpiProbeCandidates[3]);
      expect(host.begun, [1, 2]);
      expect(
        host.probes.where((probe) => probe.name == 'example.com'),
        hasLength(1),
      );
    },
  );

  test(
    'a set failing on the second address is shown but not climbed',
    () async {
      await container.read(dpiClimbOrderControllerProvider.notifier).set([
        dpiProbeCandidates[2],
      ]);
      host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
      host.confirm = (_, candidate, _) =>
          candidate == 3 ? 'IPv4: the connection froze mid-body' : null;

      final finished = await run('edge.example') as DpiProbeFinished;

      expect(finished.winner?.strategy, dpiProbeCandidates[3]);
      expect(finished.winner?.confirmed, 0);
      expect(finished.winner?.namesPassed, 0);
      expect(container.read(dpiClimbOrderControllerProvider), [
        dpiProbeCandidates[2],
      ], reason: 'the quick pass alone never asked the other addresses');
    },
  );

  test('an unreachable name counts against no set', () async {
    host.unreachable = {'gone.example'};
    host.answer = (name, candidate, _) => switch ((name, candidate)) {
      ('gone.example', _) => 'connection refused',
      (_, 3) => 12,
      _ => null,
    };

    final finished =
        await run('gone.example, shut.example') as DpiProbeFinished;

    expect(
      host.probes.where((probe) => probe.name == 'gone.example'),
      hasLength(1),
      reason: 'no set is tried where the control reached nothing',
    );
    expect(finished.unreachable, {'gone.example'});
    expect(finished.reached, 1);
    expect(finished.winner?.strategy, dpiProbeCandidates[3]);
    expect(finished.winner?.tried, dpiProbeRounds);
    expect(finished.winner?.namesPassed, 1);
    expect(host.quicAsked, ['shut.example']);
  });

  test('a name answered with a non-public address is told apart from one '
      'out of reach and counts against no set', () async {
    host.unreachable = {'gone.example', 'intranet.example'};
    host.spoofed = {'intranet.example'};
    host.answer = (name, candidate, _) => switch ((name, candidate)) {
      ('gone.example' || 'intranet.example', _) => 'no connection was made',
      (_, 3) => 12,
      _ => null,
    };

    final finished = await run(
      'gone.example, intranet.example, shut.example',
    ) as DpiProbeFinished;

    expect(finished.unreachable, {'gone.example', 'intranet.example'});
    expect(finished.spoofed, {'intranet.example'});
    expect(finished.reached, 1);
    expect(
      finished.scores.where((score) => score.tried > dpiProbeRounds),
      isEmpty,
    );
    expect(finished.winner?.strategy, dpiProbeCandidates[3]);
    expect(finished.winner?.tried, dpiProbeRounds);
    expect(finished.winner?.namesPassed, 1);
  });

  test(
    'a set reaching nothing where the control connected has failed',
    () async {
      host.unreachableSets = {5};
      host.answer = (_, candidate, _) => switch (candidate) {
        3 => 12,
        _ => 'i/o timeout',
      };

      final finished = await run('mss.example') as DpiProbeFinished;

      final dropping = finished.scores.firstWhere(
        (score) => score.strategy == dpiProbeCandidates[5],
      );
      expect(finished.unreachable, isEmpty);
      expect(dropping.tried, dpiProbeRounds);
      expect(dropping.succeeded, 0);
    },
  );

  test('each name walks the candidates from a point of its own', () async {
    await run('a.example, b.example');

    final second = host.probes
        .where((probe) => probe.name == 'b.example')
        .map((probe) => probe.candidates.single)
        .toList();
    final others = dpiProbeCandidates.length - 1;
    expect(second.first, 0, reason: 'the control still goes first');
    expect(second[1], 1 + others ~/ 2);
    expect(second.toSet(), hasLength(dpiProbeCandidates.length));
  });

  test('the progress moves with every candidate', () async {
    host.answer = (_, candidate, _) => candidate == 3 ? 12 : null;
    final seen = <DpiProbeProgress>[];
    container.listen(dpiProbeControllerProvider, (_, state) {
      if (state case DpiProbeRunning(:final progress) when seen.isEmpty) {
        progress.addListener(() => seen.add(progress.value));
      }
    });

    await run('example.com');

    final quick = [
      for (final progress in seen)
        if (progress.phase == DpiProbePhase.quick) progress.done,
    ];
    expect(quick.last, dpiProbeCandidates.length);
    expect(
      [
        for (final progress in seen)
          if (progress.phase == DpiProbePhase.confirm) progress.done,
      ].last,
      1,
    );
    expect(seen.last.phase, DpiProbePhase.quic);
    for (final (index, progress) in seen.indexed.skip(1)) {
      expect(progress.share, greaterThanOrEqualTo(seen[index - 1].share));
    }
  });

  test('a host with no search says so rather than finding nothing', () async {
    host.failure = PlatformException(code: 'channel-error');

    expect(await run('example.com'), isA<DpiProbeFailed>());
  });

  test('names are walked beside each other, never one name twice', () async {
    final twice = <String>[];
    host.answer = (name, _, _) {
      if (host.walking.where((walked) => walked == name).length > 1) {
        twice.add(name);
      }
      return 40;
    };

    await run('a.example, b.example, c.example, d.example');

    expect(host.widest, DpiProbeChannel(host).concurrency);
    expect(twice, isEmpty);
    expect(host.probes, hasLength(4 * dpiProbeRounds));
  });

  test('a name nobody typed starts nothing', () async {
    await run('   ');

    expect(host.probes, isEmpty);
  });

  test('what is not a name is skipped, and the names are capped', () async {
    await run(
      'localhost, a.example, a.example, b.example c.example '
      'd.example e.example f.example',
    );

    expect(
      {for (final probe in host.probes) probe.name},
      {'a.example', 'b.example', 'c.example', 'd.example', 'e.example'},
    );
  });
}
