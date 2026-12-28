import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _FakeProbe {
  _FakeProbe(this.answer, this.hold);

  final ProbeResult Function(ProbeTarget target) answer;

  /// What a question waits on before it is answered.
  final Future<void> Function(ProbeTarget target)? hold;
  final List<ProbeTarget> asked = <ProbeTarget>[];

  /// The sizes of the XRay batches, in the order they were asked.
  final List<int> batches = <int>[];

  /// What each XRay batch was given, null for the runner's own.
  final List<Duration?> timeouts = <Duration?>[];

  /// What ends each XRay batch on the platform.
  final List<Future<void>?> untils = <Future<void>?>[];

  /// What stops each probe the runner was asked for.
  final List<Future<void>?> stops = <Future<void>?>[];

  Future<ProbeResult> call(ProbeTarget target, {Future<void>? until}) async {
    stops.add(until);
    asked.add(target);
    await hold?.call(target);
    return answer(target);
  }

  /// As the probe process does: the documents of one batch side by side.
  Future<List<ProbeResult>> xray(
    List<String> documents, {
    Duration? timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) {
    batches.add(documents.length);
    timeouts.add(timeout);
    untils.add(until);
    return Future.wait([
      for (final document in documents) call(XrayTarget(documents: [document])),
    ]);
  }
}

final class _Harness {
  _Harness(this.container, this.probe, this.channel);

  final ProviderContainer container;
  final _FakeProbe probe;
  final FakeTunnelChannel channel;

  /// What the device says it stands on.
  NetworkFingerprint? network;

  /// Said ahead of [network], one per look.
  List<NetworkFingerprint> networksAhead = <NetworkFingerprint>[];

  LivenessState get state => container.read(serverLivenessControllerProvider);

  Future<void> refresh({bool force = false}) => container
      .read(serverLivenessControllerProvider.notifier)
      .refresh(force: force);

  Future<void> addServer(String id, Map<String, Object?> json) => container
      .read(serversControllerProvider.notifier)
      .add(decodeServer(id: id, json: json));
}

Future<_Harness> _harness(
  ProbeResult Function(ProbeTarget target) answer, [
  Future<void> Function(ProbeTarget target)? hold,
  int width = 8,
]) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final probe = _FakeProbe(answer, hold);
  final channel = FakeTunnelChannel();
  _Harness? harness;
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      tunnelChannelProvider.overrideWithValue(channel),
      secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      listChecksStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trafficPolicyStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      probeRunnerProvider.overrideWithValue(probe.call),
      xrayProbeRunnerProvider.overrideWithValue(probe.xray),
      xrayProbeWidthProvider.overrideWithValue(width),
      currentNetworkProvider.overrideWith((ref) async {
        final ahead = harness?.networksAhead;
        final network = ahead != null && ahead.isNotEmpty
            ? ahead.removeAt(0)
            : harness?.network;
        return network == null
            ? null
            : (
                fingerprint: network,
                name: null,
                metered: false,
                routerMac: null,
              );
      }),
    ],
  );
  container.read(connectionStateControllerProvider);
  return harness = _Harness(container, probe, channel);
}

Future<void> _withHarness(
  Future<void> Function(_Harness harness) body, {
  ProbeResult Function(ProbeTarget target)? answer,
  Future<void> Function(ProbeTarget target)? hold,
  int width = 8,
}) async {
  final harness = await _harness(
    answer ?? (_) => const ProbeAnswered(Duration(milliseconds: 42)),
    hold,
    width,
  );
  try {
    await body(harness);
  } finally {
    harness.container.dispose();
    await harness.channel.dispose();
  }
}

/// An XRay server this device administers over SSH.
Map<String, Object?> _administeredXray() => {
  ...xrayIssuedServerJson(),
  'userName': 'root',
  'password': 'secret',
  'port': 22,
};

/// The container of [amneziaServerJson] under SSH, with a key of its own.
Map<String, Object?> _secondKey() {
  final json = amneziaAdminServerJson();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode({
    ...awgClientConfig(),
    'client_priv_key': 'bGcDe4FgHi5JkLmNoPqRsTuVwXyZa123456789bcde=',
  });
  return json;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a run', () {
    testWidgets(
      'asks every entrance and keeps the answer per server',
      (tester) => _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        await harness.refresh();

        expect(harness.probe.asked, hasLength(1));
        expect(
          harness.state.ofServer('a'),
          const ProbeAnswered(Duration(milliseconds: 42)),
        );
        expect(harness.state.running, isFalse);
      }),
    );

    testWidgets(
      'an entrance no probe can ask about is marked without being asked',
      (tester) => _withHarness((harness) async {
        await harness.addServer(
          'o',
          xrayIssuedServerJson(document: {'outbounds': <Object?>[]}),
        );
        await harness.refresh();

        expect(harness.probe.asked, isEmpty);
        expect(harness.state.ofServer('o'), isA<ProbeUnaskable>());
      }),
    );

    testWidgets(
      'a balancer answers with the fastest server it picks among',
      (tester) => _withHarness(
        (harness) async {
          await harness.addServer(
            'b',
            xrayIssuedServerJson(
              document: {
                'routing': {
                  'balancers': [
                    {
                      'tag': 'auto',
                      'selector': ['cand-'],
                      'fallbackTag': 'cand-01',
                    },
                  ],
                },
                'outbounds': [
                  {'protocol': 'vless', 'tag': 'cand-01'},
                  {'protocol': 'vless', 'tag': 'cand-02'},
                ],
              },
            ),
          );
          await harness.refresh();

          expect(harness.probe.batches, [2]);
          expect(
            harness.state.ofServer('b'),
            const ProbeAnswered(Duration(milliseconds: 60)),
          );
        },
        answer: (target) {
          if (target is! XrayTarget) return const ProbeSilence();
          final document =
              jsonDecode(target.documents.single) as Map<String, Object?>;
          final first = (document['outbounds']! as List).first as Map;
          return first['tag'] == 'cand-01'
              ? const ProbeSilence()
              : const ProbeAnswered(Duration(milliseconds: 60));
        },
      ),
    );

    testWidgets(
      'an XRay key without SSH is asked through the core, UDP or not',
      (tester) => _withHarness((harness) async {
        await harness.addServer('x', xrayIssuedServerJson());
        await harness.addServer(
          'h',
          xrayIssuedServerJson(document: hysteriaDocument()),
        );
        await harness.refresh();

        expect(harness.probe.asked, everyElement(isA<XrayTarget>()));
        expect(
          harness.state.ofServer('h'),
          const ProbeAnswered(Duration(milliseconds: 42)),
        );
        expect(
          harness.state.ofServer('x'),
          const ProbeAnswered(Duration(milliseconds: 42)),
        );
      }),
    );

    testWidgets(
      'XRay entrances are asked a batch at a time beside the handshakes',
      (tester) {
        var cores = 0;
        var mostCores = 0;
        var handshakes = 0;
        return _withHarness(
          (harness) async {
            await harness.addServer('x', _administeredXray());
            await harness.addServer('y', _administeredXray());
            await harness.addServer('a', amneziaServerJson());
            await harness.refresh();

            expect(harness.probe.asked.whereType<XrayTarget>(), hasLength(2));
            expect(harness.probe.batches, [2]);
            expect(mostCores, 2);
            expect(handshakes, 1);
            expect(
              harness.state.ofServer('y'),
              const ProbeAnswered(Duration(milliseconds: 300)),
            );
          },
          answer: (target) {
            if (target is HandshakeTarget) handshakes++;
            return const ProbeAnswered(Duration(milliseconds: 300));
          },
          hold: (target) async {
            if (target is! XrayTarget) return;
            cores++;
            if (cores > mostCores) mostCores = cores;
            for (var turn = 0; turn < 5; turn++) {
              await Future<void>.microtask(() {});
            }
            cores--;
          },
        );
      },
    );

    testWidgets(
      'the same peer and key is asked once, however many rows point at it',
      (tester) => _withHarness((harness) async {
        // Two servers out of one config: the same address, the same keys.
        await harness.addServer('a', amneziaServerJson());
        await harness.addServer('b', amneziaServerJson());
        await harness.refresh();

        expect(
          harness.probe.asked,
          hasLength(1),
          reason: 'two handshakes racing with one key have one of them dropped',
        );
        expect(
          harness.state.ofServer('b'),
          const ProbeAnswered(Duration(milliseconds: 42)),
        );
      }),
    );

    testWidgets(
      'another key to the same peer is asked after the first, not beside it',
      (tester) {
        var atPeer = 0;
        var mostAtPeer = 0;
        return _withHarness(
          (harness) async {
            // The administered server and a key issued from it: one container.
            await harness.addServer('key', amneziaServerJson());
            await harness.addServer('admin', _secondKey());
            await harness.refresh();

            expect(harness.probe.asked, hasLength(2));
            expect(mostAtPeer, 1);
            expect(
              harness.state.ofServer('admin'),
              const ProbeAnswered(Duration(milliseconds: 42)),
            );
          },
          hold: (target) async {
            atPeer++;
            if (atPeer > mostAtPeer) mostAtPeer = atPeer;
            for (var turn = 0; turn < 5; turn++) {
              await Future<void>.microtask(() {});
            }
            atPeer--;
          },
        );
      },
    );

    testWidgets(
      'a server with no entrance to ask is timed by its SSH port',
      (tester) => _withHarness((harness) async {
        await harness.addServer('admin', amneziaAdminServerJson());
        await harness.refresh();

        expect(harness.probe.asked.single, isA<SshPortTarget>());
        expect(
          harness.state.ofServer('admin'),
          const ProbeAnswered(Duration(milliseconds: 42)),
        );
      }),
    );

    testWidgets(
      'the SSH port is not asked where an entrance answers for the server',
      (tester) => _withHarness((harness) async {
        await harness.addServer('admin', {
          ...amneziaServerJson(),
          'userName': 'root',
          'password': 'secret',
        });
        await harness.refresh();

        expect(harness.probe.asked.single, isA<HandshakeTarget>());
      }),
    );

    testWidgets(
      'nothing is measured through a tunnel that is up',
      (tester) => _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        harness.channel.emitStatus(ConnectionStatus.connected);
        await tester.pump();

        await harness.refresh(force: true);

        expect(harness.probe.asked, isEmpty);
        expect(harness.state.checkedAt, isNull);
      }),
    );

    testWidgets(
      'measuring a part leaves the rest as old as they were',
      (tester) => _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        await harness.addServer('b', amneziaServerJson(host: '203.0.113.11'));
        final liveness = harness.container.read(
          serverLivenessControllerProvider.notifier,
        );
        await liveness.refresh(only: {'a'});
        const ofA = 'a|amnezia-awg|';
        final first = harness.state.measuredAt[ofA];
        expect(harness.state.measuredAt.keys, [ofA]);

        await liveness.refresh(force: true, only: {'b'});

        expect(harness.state.measuredAt[ofA], first);
        expect(
          harness.state.measuredAt.keys,
          unorderedEquals([ofA, 'b|amnezia-awg|']),
        );
      }),
    );

    test('an entrance not asked again stays as old beside one that was', () {
      final core = Completer<void>();
      return _withHarness(
        (harness) async {
          await harness.addServer('a', twoContainerServerJson());
          const awg = ConnectionVariant(
            serverId: 'a',
            containerName: 'amnezia-awg',
          );
          const xray = ConnectionVariant(
            serverId: 'a',
            containerName: 'amnezia-xray',
          );
          final long = DateTime.now().subtract(const Duration(hours: 1));
          final liveness = harness.container.read(
            serverLivenessControllerProvider.notifier,
          );
          liveness.state = LivenessState(
            results: {
              for (final way in [awg, xray])
                way.encode(): const ProbeAnswered(Duration(milliseconds: 5)),
            },
            measuredAt: {
              for (final way in [awg, xray]) way.encode(): long,
            },
          );

          final going = liveness.refresh(force: true, only: {'a'});
          await pumpEventQueue();
          liveness.cancel();
          await going;

          const fresh = {'a': Duration(milliseconds: 42)};
          expect(harness.state.freshAnswersOf([awg]), fresh);
          expect(harness.state.freshAnswersOf([xray]), isEmpty);
          expect(harness.state.freshAnswers(['a']), fresh);
          core.complete();
        },
        hold: (target) async {
          if (target is XrayTarget) await core.future;
        },
      );
    });

    test('the entrances of one batch come out as one state', () {
      return _withHarness((harness) async {
        for (var index = 0; index < 3; index++) {
          await harness.addServer('x$index', _administeredXray());
        }
        final published = <Map<String, ProbeResult>>[];
        harness.container.listen(serverLivenessControllerProvider, (
          previous,
          next,
        ) {
          if (next.results.isNotEmpty &&
              !identical(previous?.results, next.results)) {
            published.add(next.results);
          }
        });

        await harness.refresh(force: true);

        expect(harness.probe.batches, [3]);
        expect(published, hasLength(1));
        for (var index = 0; index < 3; index++) {
          expect(harness.state.ofServer('x$index'), isA<ProbeAnswered>());
        }
      });
    });

    test('a cancelled run keeps what came and hears nothing after', () {
      final late = Completer<void>();
      return _withHarness(
        (harness) async {
          await harness.addServer('a', amneziaServerJson());
          await harness.addServer('b', amneziaServerJson(host: '203.0.113.11'));
          final liveness = harness.container.read(
            serverLivenessControllerProvider.notifier,
          );
          final run = liveness.refresh(force: true);
          while (harness.state.ofServer('a') == null) {
            await Future<void>.delayed(Duration.zero);
          }

          liveness.cancel();

          expect(await run, isFalse);
          expect(harness.state.running, isFalse);
          late.complete();
          await Future<void>.delayed(Duration.zero);
          expect(harness.state.ofServer('a'), isA<ProbeAnswered>());
          expect(harness.state.ofServer('b'), isNull);
        },
        hold: (target) async {
          if (target case HandshakeTarget(host: '203.0.113.11')) {
            await late.future;
          }
        },
      );
    });

    test('a cancelled run stops the probe under way, not only hides it', () {
      final release = Completer<void>();
      return _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        final liveness = harness.container.read(
          serverLivenessControllerProvider.notifier,
        );
        final going = liveness.refresh(force: true);
        while (harness.probe.stops.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        var stopped = false;
        unawaited(harness.probe.stops.single?.then((_) => stopped = true));
        await Future<void>.delayed(Duration.zero);
        expect(stopped, isFalse);

        liveness.cancel();
        await Future<void>.delayed(Duration.zero);

        expect(stopped, isTrue);
        release.complete();
        expect(await going, isFalse);
      }, hold: (_) => release.future);
    });

    test(
      'a run its owner ended asks no further batch and lets the next start',
      () {
        final picked = Completer<void>();
        return _withHarness(
          (harness) async {
            for (var index = 0; index < xrayProbeCallsAtOnce * 2; index++) {
              await harness.addServer('x$index', _administeredXray());
            }
            final liveness = harness.container.read(
              serverLivenessControllerProvider.notifier,
            );

            final ran = await liveness.refresh(
              force: true,
              aroundTunnel: true,
              until: picked.future,
            );

            expect(ran, isFalse);
            expect(harness.probe.batches, hasLength(xrayProbeCallsAtOnce));
            expect(harness.state.running, isFalse);
            expect(await liveness.refresh(force: true), isTrue);
          },
          hold: (_) async {
            if (!picked.isCompleted) picked.complete();
            await Future<void>.delayed(Duration.zero);
          },
          width: 1,
        );
      },
    );

    test('a cancelled run ends its batches already asked, and no others', () {
      final release = Completer<void>();
      return _withHarness((harness) async {
        await harness.addServer('x0', _administeredXray());
        final liveness = harness.container.read(
          serverLivenessControllerProvider.notifier,
        );
        final going = liveness.refresh(force: true, aroundTunnel: true);
        while (harness.probe.untils.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        var ended = false;
        final until = harness.probe.untils.single;
        expect(until, isNotNull);
        unawaited(until?.then((_) => ended = true));

        await liveness.refresh(
          force: true,
          aroundTunnel: true,
          until: Future<void>.value(),
        );
        await Future<void>.delayed(Duration.zero);
        expect(ended, isFalse);

        liveness.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(ended, isTrue);
        release.complete();
        expect(await going, isFalse);
      }, hold: (_) => release.future);
    });

    test('an end asked by a run that never started spares the one going', () {
      final release = Completer<void>();
      return _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        final liveness = harness.container.read(
          serverLivenessControllerProvider.notifier,
        );
        final going = liveness.refresh(force: true);
        while (harness.probe.asked.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }

        final skipped = await liveness.refresh(
          force: true,
          until: Future<void>.value(),
        );
        await Future<void>.delayed(Duration.zero);

        expect(skipped, isFalse);
        expect(harness.state.running, isTrue);
        release.complete();
        expect(await going, isTrue);
      }, hold: (_) => release.future);
    });

    test('an answer is as old as the moment it came, not the run', () async {
      DateTime? released;
      await _withHarness(
        (harness) async {
          await harness.addServer('a', amneziaServerJson());
          await harness.refresh(force: true);

          final answered = released ?? DateTime(0);
          expect(released, isNotNull);
          expect(
            harness.state.measuredAt.values.single.isBefore(answered),
            isFalse,
          );
          expect(harness.state.checkedAt?.isBefore(answered), isTrue);
        },
        hold: (_) async {
          final entered = DateTime.now();
          while (!DateTime.now().isAfter(entered)) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          released = DateTime.now();
        },
      );
    });

    testWidgets(
      'a batch started after an answer waits by the slowest one',
      (tester) => _withHarness(
        (harness) async {
          for (var index = 0; index <= xrayProbeCallsAtOnce + 1; index++) {
            await harness.addServer('x$index', _administeredXray());
          }
          await harness.refresh(force: true);

          expect(harness.probe.timeouts, [
            for (var index = 0; index < xrayProbeCallsAtOnce; index++)
              const Duration(seconds: 8),
            const Duration(seconds: 3),
            const Duration(seconds: 3),
          ]);
        },
        answer: (_) => const ProbeAnswered(Duration(milliseconds: 300)),
        width: 1,
      ),
    );

    testWidgets(
      'a session coming up stops the run and drops what it was asking',
      (tester) {
        late _Harness running;
        return _withHarness(
          (harness) async {
            running = harness;
            for (var index = 0; index <= xrayProbeCallsAtOnce; index++) {
              await harness.addServer('x$index', _administeredXray());
            }
            await harness.refresh(force: true);

            expect(harness.probe.batches, hasLength(xrayProbeCallsAtOnce));
            for (var index = 0; index <= xrayProbeCallsAtOnce; index++) {
              expect(
                harness.state.ofServer('x$index'),
                isNot(isA<ProbeAnswered>()),
              );
            }
          },
          hold: (target) async {
            running.channel.emitStatus(ConnectionStatus.connecting);
            await Future<void>.microtask(() {});
          },
          width: 1,
        );
      },
    );

    for (final (name, servers) in [
      ('the next key of its peer', ['key', 'admin']),
      ('the time of an SSH port', ['ssh']),
    ]) {
      testWidgets('a session coming up stops the run before $name', (tester) {
        late _Harness running;
        return _withHarness(
          (harness) async {
            running = harness;
            for (final id in servers) {
              await harness.addServer(id, switch (id) {
                'key' => amneziaServerJson(),
                'admin' => _secondKey(),
                _ => amneziaAdminServerJson(),
              });
            }
            final ran = await harness.container
                .read(serverLivenessControllerProvider.notifier)
                .refresh(force: true);

            expect(ran, isFalse);
            expect(harness.probe.asked, hasLength(1));
            expect(harness.probe.stops.single, completes);
            expect(harness.state.running, isFalse);
            for (final id in servers) {
              expect(harness.state.ofServer(id), isNot(isA<ProbeAnswered>()));
            }
          },
          hold: (target) async {
            running.channel.emitStatus(ConnectionStatus.connecting);
            for (var turn = 0; turn < 5; turn++) {
              await Future<void>.microtask(() {});
            }
          },
        );
      });
    }

    testWidgets(
      'a second visit inside the throttle reuses what the first found',
      (tester) => _withHarness((harness) async {
        await harness.addServer('a', amneziaServerJson());
        await harness.refresh();
        await harness.refresh();

        expect(harness.probe.asked, hasLength(1));

        await harness.refresh(force: true);
        expect(harness.probe.asked, hasLength(2), reason: 'by hand it runs');
      }),
    );
  });

  group('what the badge shows', () {
    test('an answer beats silence, and the fastest answer wins', () {
      const slow = ConnectionVariant(serverId: 'a', containerName: 'one');
      const fast = ConnectionVariant(
        serverId: 'a',
        containerName: 'one',
        endpoint: '41234',
      );
      const silent = ConnectionVariant(serverId: 'a', containerName: 'two');

      const state = LivenessState(
        results: <String, ProbeResult>{
          'a|one|': ProbeAnswered(Duration(milliseconds: 90)),
          'a|one|41234': ProbeAnswered(Duration(milliseconds: 12)),
          'a|two|': ProbeSilence(),
        },
      );

      expect(
        state.ofServer('a'),
        const ProbeAnswered(Duration(milliseconds: 12)),
      );
      expect(
        state.ofVariant(slow),
        const ProbeAnswered(Duration(milliseconds: 90)),
      );
      expect(
        state.ofVariant(fast),
        const ProbeAnswered(Duration(milliseconds: 12)),
      );
      expect(state.ofVariant(silent), isA<ProbeSilence>());
    });

    test('a fresh answer counts only from an entrance of its own', () {
      final state = LivenessState(
        results: const <String, ProbeResult>{
          'a|one|': ProbeAnswered(Duration(milliseconds: 90)),
          'a|one|41234': ProbeAnswered(Duration(milliseconds: 12)),
          'b|one|': ProbeSilence(),
          'c|one|': ProbeAnswered(Duration(milliseconds: 30)),
        },
        machines: const <String, ProbeResult>{
          'b': ProbeAnswered(Duration(milliseconds: 5)),
        },
        measuredAt: {
          for (final entrance in ['a|one|', 'a|one|41234', 'b|one|'])
            entrance: DateTime.now(),
          'c|one|': DateTime.now().subtract(const Duration(minutes: 6)),
        },
      );

      expect(state.freshAnswers(['a', 'b', 'c']), {
        'a': const Duration(milliseconds: 12),
      });
    });

    test('a run over one server leaves the old answers of the rest old', () {
      final state = LivenessState(
        checkedAt: DateTime.now(),
        results: const <String, ProbeResult>{
          'a|one|': ProbeAnswered(Duration(milliseconds: 90)),
          'b|one|': ProbeAnswered(Duration(milliseconds: 12)),
          'c|one|': ProbeSilence(),
        },
        measuredAt: {
          for (final entrance in ['a|one|', 'c|one|']) entrance: DateTime.now(),
          'b|one|': DateTime.now().subtract(const Duration(minutes: 6)),
        },
      );

      expect(state.answeredVariants().map((way) => way.serverId), ['a']);
    });

    test('fresh answers keep the order the servers first answered in', () {
      final state = LivenessState(
        results: const <String, ProbeResult>{
          'b|one|': ProbeAnswered(Duration(milliseconds: 40)),
          'a|one|': ProbeAnswered(Duration(milliseconds: 20)),
          'b|two|': ProbeAnswered(Duration(milliseconds: 20)),
        },
        measuredAt: {
          for (final entrance in ['b|one|', 'a|one|', 'b|two|'])
            entrance: DateTime.now(),
        },
      );

      expect(state.freshAnswers(['a', 'b']).keys, ['b', 'a']);
      expect(
        state.freshAnswers(['a', 'b'])['b'],
        const Duration(milliseconds: 20),
      );
    });

    test('silence beats nothing to ask with', () {
      const state = LivenessState(
        results: <String, ProbeResult>{
          'a|one|': ProbeUnaskable('keys'),
          'a|two|': ProbeSilence(),
        },
      );

      expect(state.ofServer('a'), isA<ProbeSilence>());
      expect(state.ofServer('b'), isNull);

      const reversed = LivenessState(
        results: <String, ProbeResult>{
          'a|two|': ProbeSilence(),
          'a|one|': ProbeUnaskable('keys'),
        },
      );
      expect(reversed.ofServer('a'), isA<ProbeSilence>());
    });
  });

  group('an XRay probe', () {
    test('a run is summed up by why its entrances went silent', () {
      expect(
        xrayProbeSummary(const [
          ProbeAnswered(Duration(milliseconds: 40)),
          ProbeSilence('name=timeout address=closed'),
          ProbeSilence('name=timeout address=timeout'),
          ProbeSilence('name=timeout address=timeout'),
          ProbeUnaskable('core'),
        ]),
        'XRay entrances: 1 answered, 3 silent '
        '(2 × name=timeout address=timeout, 1 × name=timeout address=closed), '
        '1 not asked',
      );
    });

    Future<List<ProbeResult>> ask(FakeTunnelChannel channel) {
      final container = ProviderContainer(
        overrides: [tunnelChannelProvider.overrideWithValue(channel)],
      );
      addTearDown(container.dispose);
      return container.read(xrayProbeRunnerProvider)(const [
        '{"outbounds":[1]}',
        '{"outbounds":[2]}',
      ]);
    }

    test('answers each document the channel answered', () async {
      final channel = FakeTunnelChannel()
        ..xrayAnswer = const ProbeAnswered(Duration(milliseconds: 412));
      addTearDown(channel.dispose);

      expect(await ask(channel), [
        const ProbeAnswered(Duration(milliseconds: 412)),
        const ProbeAnswered(Duration(milliseconds: 412)),
      ]);
      expect(channel.xrayProbes, ['{"outbounds":[1]}', '{"outbounds":[2]}']);
    });

    test('XDRIVE is asked apart and longer, and answered in place', () async {
      const plain = '{"outbounds":[{"protocol":"vless"}]}';
      String drive(int port) =>
          '{"outbounds":[{"protocol":"vless","settings":{"port":$port},'
          '"streamSettings":{"network":"xdrive"}}]}';
      final channel = FakeTunnelChannel()
        ..xrayAnswerOf = (document) => document == plain
            ? const ProbeAnswered(Duration(milliseconds: 60))
            : const ProbeAnswered(Duration(seconds: 3));
      addTearDown(channel.dispose);
      final container = ProviderContainer(
        overrides: [tunnelChannelProvider.overrideWithValue(channel)],
      );
      addTearDown(container.dispose);

      final answers = await container.read(xrayProbeRunnerProvider)([
        drive(1),
        plain,
        drive(2),
      ]);

      expect(answers, [
        const ProbeAnswered(Duration(seconds: 3)),
        const ProbeAnswered(Duration(milliseconds: 60)),
        const ProbeAnswered(Duration(seconds: 3)),
      ]);
      expect(channel.xrayProbes, [plain, drive(1), drive(2)]);
      expect(channel.xrayTimeouts, [
        const Duration(seconds: 8),
        const Duration(seconds: 20),
      ]);
    });

    test(
      'that the platform cannot ask is not a server that is silent',
      () async {
        final channel = FakeTunnelChannel()
          ..xrayFailure = const TunnelFailure(
            TunnelFailureReason.channelMissing,
          );
        addTearDown(channel.dispose);

        expect(await ask(channel), everyElement(isA<ProbeUnaskable>()));
      },
    );
  });

  group('answers measured on one network', () {
    const home = NetworkFingerprint(
      transport: NetworkTransport.wifi,
      subnet: '192.168.0.0/24',
    );
    const mobile = NetworkFingerprint(transport: NetworkTransport.cellular);

    testWidgets(
      'stay while the device stands on it',
      (tester) => _withHarness((harness) async {
        harness.network = home;
        await harness.addServer('a', amneziaServerJson());
        await harness.refresh();

        await harness.container
            .read(serverLivenessControllerProvider.notifier)
            .forgetIfMoved();

        expect(harness.state.displayOf('a'), isA<ProbeAnswered>());
      }),
    );

    testWidgets(
      'are dropped once it stands on another',
      (tester) => _withHarness((harness) async {
        harness.network = home;
        await harness.addServer('a', amneziaServerJson());
        await harness.refresh();

        harness.network = mobile;
        await harness.container
            .read(serverLivenessControllerProvider.notifier)
            .forgetIfMoved();

        expect(harness.state.displayOf('a'), isNull);
      }),
    );

    testWidgets(
      'are not carried into a part measured after it moved mid-run',
      (tester) => _withHarness((harness) async {
        harness.network = home;
        await harness.addServer('a', amneziaServerJson());
        await harness.addServer('b', amneziaServerJson(host: '203.0.113.11'));
        final liveness = harness.container.read(
          serverLivenessControllerProvider.notifier,
        );
        await liveness.refresh(only: {'a'});

        harness
          ..networksAhead = [home]
          ..network = mobile;
        await liveness.refresh(force: true, only: {'b'});

        expect(harness.state.network, mobile);
        expect(harness.state.displayOf('a'), isNull);
        expect(harness.state.freshAnswers(['a', 'b']).keys, ['b']);
      }),
    );
  });

  test(
    'a batch waits six of the slowest answer, from three to eight seconds',
    () {
      expect(xrayBatchTimeout(null), const Duration(seconds: 8));
      expect(
        xrayBatchTimeout(const Duration(milliseconds: 200)),
        const Duration(seconds: 3),
      );
      expect(
        xrayBatchTimeout(const Duration(milliseconds: 900)),
        const Duration(milliseconds: 5400),
      );
      expect(
        xrayBatchTimeout(const Duration(seconds: 2)),
        const Duration(seconds: 8),
      );
    },
  );
}
