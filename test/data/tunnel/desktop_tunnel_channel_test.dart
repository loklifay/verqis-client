import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/tunnel/desktop_tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/settings/port_holder.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:flutter_test/flutter_test.dart';

import '../desktop/fake_service.dart';
import '../until.dart';

const Duration _tick = Duration(milliseconds: 20);

const Map<String, Object?> _config = <String, Object?>{
  'protocol': 'awg',
  'awg_config_data': <String, Object?>{'client_ip': '10.8.1.2'},
};

void main() {
  late FakeService service;
  late ServiceClient client;
  late DesktopTunnelChannel channel;

  setUp(() async {
    service = FakeService();
    client = ServiceClient(service.connect, _tick);
    channel = DesktopTunnelChannel(client);
    final ready = await pollUntil(
      const Duration(seconds: 10),
      _tick,
      () => client.status == ServiceStatus.ready,
    );
    if (!ready) fail('The client stayed ${client.status}, expected ready');
  });

  tearDown(() async {
    await channel.dispose();
    await client.dispose();
  });

  Map<String, Object?> lastRequest() => service.requests.last;

  group('calls', () {
    /// The ring buffer belongs to the service and is shared with the tunnel process.
    test('clearing the log asks the service to do it', () async {
      await channel.clearLogs();

      expect(lastRequest()['method'], ServiceProtocol.methodLogClear);
    });

    test('a log past its lifetime goes up to its end alone', () async {
      final until = DateTime.utc(2026, 12, 20);

      await channel.expireLogs(until);

      expect(lastRequest()['method'], ServiceProtocol.methodLogUntil);
      expect(lastRequest()['params'], {
        'untilMillis': until.millisecondsSinceEpoch,
      });
    });

    test('a service that knows no deadline drops the whole log', () async {
      service.nextError = const ServiceError(-32601, 'unknown method');

      await channel.expireLogs(DateTime.utc(2026, 12, 20));

      expect(lastRequest()['method'], ServiceProtocol.methodLogClear);
    });

    test('the config crosses the boundary unchanged', () async {
      await channel.start(_config);

      final request = lastRequest();
      expect(request['method'], ServiceProtocol.methodStart);
      expect((request['params']! as Map<String, Object?>)['config'], _config);
    });

    test('a document is asked about on a connection of its own', () async {
      service.validation = <String, Object?>{
        'rejection': <String, Object?>{
          'section': 'routing',
          'message': 'invalid field rule',
        },
      };

      expect(
        await channel.validateXray('{"outbounds":[]}'),
        const XrayRejection(section: 'routing', message: 'invalid field rule'),
      );
      final request = lastRequest();
      expect(request['method'], ServiceProtocol.methodValidateXray);
      expect(request['params'], <String, Object?>{
        'document': '{"outbounds":[]}',
      });
    });

    test('a document the core builds is null', () async {
      expect(await channel.validateXray('{"outbounds":[]}'), isNull);
    });

    Map<String, Object?> paramsOf(Map<String, Object?> request) =>
        request['params']! as Map<String, Object?>;

    Map<String, Object?> withoutOrder(Map<String, Object?> request) =>
        Map<String, Object?>.of(paramsOf(request))..remove('order');

    test('stop asks the service to bring the tunnel down', () async {
      await channel.stop();

      expect(lastRequest()['method'], ServiceProtocol.methodStop);
      expect(withoutOrder(lastRequest()), isEmpty);
    });

    test(
      'a stop is placed after the start this window sent before it',
      () async {
        await channel.start(_config);
        final start = paramsOf(lastRequest())['order']! as Map<String, Object?>;
        await channel.stop();
        final stop = paramsOf(lastRequest())['order']! as Map<String, Object?>;

        expect(stop['client'], start['client']);
        expect(stop['seq']! as int, greaterThan(start['seq']! as int));
      },
    );

    test('another window orders its commands apart', () async {
      await channel.stop();
      final first = paramsOf(lastRequest())['order']! as Map<String, Object?>;
      final other = DesktopTunnelChannel(client);
      addTearDown(other.dispose);
      await other.stop();
      final second = paramsOf(lastRequest())['order']! as Map<String, Object?>;

      expect(second['client'], isNot(first['client']));
    });

    test('a stop reaches the service while a start is still running', () async {
      service.unanswered.add(ServiceProtocol.methodStart);
      unawaited(channel.start(_config).catchError((Object _) {}));
      await service.heard(ServiceProtocol.methodStart);

      await channel.stop().timeout(const Duration(seconds: 5));

      expect(lastRequest()['method'], ServiceProtocol.methodStop);
    });

    test('a start still queued when a stop went is never sent', () async {
      service.unanswered.add(ServiceProtocol.methodStatus);
      final blocking = client.call(ServiceProtocol.methodStatus);
      final start = channel.start(_config);

      await channel.stop();
      service.release();
      await blocking;
      await start;

      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
    });

    test('a stop after running out asks for the network open', () async {
      await channel.stop(openNetwork: true);

      expect(withoutOrder(lastRequest()), <String, Object?>{
        'openNetwork': true,
      });
    });

    test('a stop before another server asks for the network held', () async {
      await channel.stop(switching: true);

      expect(withoutOrder(lastRequest()), <String, Object?>{'switching': true});
    });

    test('a stop for an errand of this app is not counted as asked', () async {
      await channel.stop(interim: true);

      expect(withoutOrder(lastRequest()), <String, Object?>{'interim': true});
    });

    test(
      'a pause carries its end and whether the network stays open',
      () async {
        final until = DateTime.fromMillisecondsSinceEpoch(1760000000000);

        await channel.pause(until, openNetwork: true);

        expect(lastRequest()['method'], ServiceProtocol.methodPause);
        expect(lastRequest()['params'], <String, Object?>{
          'untilMillis': 1760000000000,
          'openNetwork': true,
        });
      },
    );

    test('coming back from a pause asks the service to raise it now', () async {
      await channel.resumeNow();

      expect(lastRequest()['method'], ServiceProtocol.methodPauseResume);
    });

    test('hopping and cover switched off still reach the service', () async {
      await channel.setPortHopping(null);
      expect(lastRequest()['method'], ServiceProtocol.methodPortHopping);

      await channel.setTrafficCover(null, const <String>[]);
      expect(lastRequest()['method'], ServiceProtocol.methodTrafficCover);
    });

    test('a route is explained by the name and the addresses asked', () async {
      await channel.explainRoute('example.com', const <String>['192.0.2.1']);

      expect(lastRequest()['method'], ServiceProtocol.methodExplainRoute);
      expect(lastRequest()['params'], <String, Object?>{
        'name': 'example.com',
        'addresses': <Object?>['192.0.2.1'],
      });
    });

    test('a program asked about is named to the service', () async {
      await channel.explainRoute(
        'example.com',
        const <String>[],
        app: r'C:\Games\game.exe',
      );

      expect(lastRequest()['params'], <String, Object?>{
        'name': 'example.com',
        'addresses': <Object?>[],
        'program': r'C:\Games\game.exe',
      });
    });

    test('a live session is handed the config whole', () async {
      service.reconfigure = <String, Object?>{'applied': true};

      expect(await channel.reconfigure(_config), LiveAnswer.taken);
      expect(lastRequest()['method'], ServiceProtocol.methodReconfigure);
      expect(lastRequest()['params'], <String, Object?>{'config': _config});
    });

    test('a session that took nothing says so', () async {
      expect(await channel.reconfigure(_config), LiveAnswer.unknown);
    });

    // Skipped when the client is cloned without the service beside it.
    const fixtures = '../verqis-service/internal/rpc/testdata';
    final noService = File('$fixtures/reconfigure.json').existsSync()
        ? false
        : 'no service beside this repository';
    Map<String, Object?> written(String name) =>
        jsonDecode(File('$fixtures/$name').readAsStringSync())
            as Map<String, Object?>;

    test('a session that raised its way out anew says so', () async {
      service.reconfigure = written('reconfigure.json');

      expect(
        await channel.reconfigure(_config),
        const LiveAnswer(applied: true, flowsDropped: true),
      );
    }, skip: noService);

    test('a refused config names what it waits for', () async {
      service.reconfigure = written('reconfigure_waiting.json');

      expect(
        await channel.reconfigure(_config),
        const LiveAnswer(applied: false, waitsFor: LiveWait.appMode),
      );
    }, skip: noService);

    test('a reason this client has no word for is still a reason', () async {
      service.reconfigure = <String, Object?>{
        'applied': false,
        'waitsFor': 'something_new',
      };

      expect((await channel.reconfigure(_config)).waitsFor, LiveWait.other);
    });

    test('servers of networks a session took are said taken', () async {
      service.networkServers = written('network_servers.json');

      expect(await channel.setNetworkServers(const []), isTrue);
    }, skip: noService);

    test('servers of networks no session took are not', () async {
      service.networkServers = <String, Object?>{'taken': false};

      expect(await channel.setNetworkServers(const []), isFalse);
    });

    test('a resolver is asked about by its address', () async {
      service.resolverProbe = <String, Object?>{'answered': true};

      expect(await channel.probeResolver('172.29.172.254'), isTrue);
      expect(lastRequest()['method'], ServiceProtocol.methodProbeResolver);
      expect(lastRequest()['params'], <String, Object?>{
        'address': '172.29.172.254',
        'datagram': false,
      });

      await channel.probeResolver('1.1.1.1', datagram: true);
      expect(lastRequest()['params'], <String, Object?>{
        'address': '1.1.1.1',
        'datagram': true,
      });
    });

    test('a session that cannot ask says nothing about the resolver', () async {
      expect(await channel.probeResolver('172.29.172.254'), isNull);
    });

    test('a resolver is checked over the transport it names', () async {
      service.resolverCheck = written('resolver_check.json');

      final answered = await channel.checkResolver(
        '192.0.2.53',
        DnsTransport.https,
      );
      expect(answered?.answers, isTrue);
      expect(answered?.first, const Duration(milliseconds: 84));
      expect(answered?.repeat, const Duration(milliseconds: 19));
      expect(lastRequest()['method'], ServiceProtocol.methodCheckResolver);
      expect(lastRequest()['params'], <String, Object?>{
        'address': '192.0.2.53',
        'transport': 'https',
      });

      service.resolverCheck = written('resolver_check_refused.json');
      expect(
        await channel.checkResolver('192.0.2.53', DnsTransport.tls),
        const ResolverCheck(
          failedAt: ResolverStage.certificate,
          failure: ResolverStageFailure.name,
          issuedTo: 'dns.example.net',
        ),
      );
    }, skip: noService);

    test('a session that cannot check a resolver gives no verdict', () async {
      expect(
        await channel.checkResolver('192.0.2.53', DnsTransport.tls),
        isNull,
      );
    });

    test('a service before the check gives no verdict either', () async {
      service.nextError = const ServiceError(-32601, 'unknown method');

      expect(
        await channel.checkResolver('192.0.2.53', DnsTransport.tls),
        isNull,
      );
    });

    test('a port is asked about by its number', () async {
      service.portHolder = <String, Object?>{'pid': 4120, 'name': 'nginx.exe'};

      expect(
        await channel.portHolder(8080),
        const PortHolder(pid: 4120, name: 'nginx.exe'),
      );
      expect(lastRequest()['method'], ServiceProtocol.methodPortHolder);
      expect(lastRequest()['params'], <String, Object?>{'port': 8080});
    });

    test('a port nobody listens on has no holder', () async {
      expect(await channel.portHolder(8080), isNull);
    });

    test('a name is compared through the resolver it names', () async {
      service.resolverComparison = <String, Object?>{
        'tunnel': <String, Object?>{
          'resolver': '1.1.1.1',
          'status': 'answered',
          'rcode': 0,
          'addresses': <Object?>['104.16.0.1'],
        },
        'network': <String, Object?>{
          'resolver': '192.168.1.1',
          'status': 'answered',
          'rcode': 3,
        },
      };

      final comparison = await channel.compareResolvers(
        'example.com',
        '1.1.1.1',
      );

      expect(comparison?.verdict, ResolverVerdict.networkBlocks);
      expect(lastRequest()['method'], ServiceProtocol.methodCompareResolvers);
      expect(lastRequest()['params'], <String, Object?>{
        'name': 'example.com',
        'resolver': '1.1.1.1',
      });
    });

    test('the networks a shared port would be heard on are asked of the '
        'service', () async {
      service.proxyAddresses = <String, Object?>{
        'addresses': <Object?>[
          <String, Object?>{'address': '192.168.1.20', 'transport': 'wifi'},
          <String, Object?>{'address': 'fd00::5', 'transport': 'ethernet'},
        ],
      };

      expect(await channel.shareAddresses(), const [
        ProxyAddress(address: '192.168.1.20', transport: NetworkTransport.wifi),
        ProxyAddress(address: 'fd00::5', transport: NetworkTransport.ethernet),
      ]);
      expect(lastRequest()['method'], ServiceProtocol.methodProxyAddresses);
    });

    test('a guest goes over in seconds and comes back as taken', () async {
      const invitation = ProxyInvitation(
        id: '1',
        user: 'anna',
        password: 'guest',
        term: ProxyGuestTerm.hour,
        localNetwork: true,
      );
      expect(await channel.admitProxyGuest(invitation), isFalse);
      expect(lastRequest()['params'], <String, Object?>{
        'id': '1',
        'user': 'anna',
        'password': 'guest',
        'seconds': 3600,
        'localNetwork': true,
      });

      service.proxyGuest = <String, Object?>{'taken': true};
      expect(await channel.revokeProxyGuest('1'), isTrue);
      expect(lastRequest()['method'], ServiceProtocol.methodProxyGuestRevoke);
    });

    test('a session that cannot compare answers nothing', () async {
      expect(await channel.compareResolvers('example.com', '1.1.1.1'), isNull);
    });

    test('an entrance nobody answers behind is silence', () async {
      expect(
        await channel.probeXray(const [
          '{"outbounds":[]}',
        ], timeout: const Duration(seconds: 1)),
        [isA<ProbeSilence>()],
      );
      expect(lastRequest()['params'], <String, Object?>{
        'documents': <Object?>['{"outbounds":[]}'],
        'timeout': 1000,
        'atOnce': 1,
      });
    });

    test('a server is looked at in one call of its own', () async {
      service.serverReach = <String, Object?>{
        'doors': <Object?>['open'],
        'greeting': <String, Object?>{'own': 'cut', 'other': 'stranger'},
      };

      final reach = await channel.reachServer(
        doors: const ['203.0.113.20:443'],
        document: '{"outbounds":[]}',
        timeout: const Duration(seconds: 5),
      );

      expect(reach.doors, [ServerDoor.open]);
      expect(reach.greeting?.own, GreetingAnswer.cut);
      expect(lastRequest()['params'], <String, Object?>{
        'doors': <Object?>['203.0.113.20:443'],
        'document': '{"outbounds":[]}',
        'timeout': 5000,
      });
    });

    test('a batch its caller ended is unaskable, not silent', () async {
      service.silent = true;
      final until = Completer<void>();

      final answers = channel.probeXray(
        const ['{}', '{}'],
        timeout: const Duration(seconds: 1),
        until: until.future,
      );
      await pumpEventQueue();
      until.complete();

      expect(
        await answers,
        everyElement(
          isA<ProbeUnaskable>().having(
            (it) => it.reason,
            'reason',
            'cancelled',
          ),
        ),
      );
      expect(service.sockets.last.closed, isTrue);
    });

    test('an entrance that answered gives its round trip', () async {
      service.xrayProbe = <String, Object?>{
        'answers': <Object?>[
          <String, Object?>{'answered': true, 'roundTrip': 87},
        ],
      };

      expect(
        await channel.probeXray(const [
          '{}',
        ], timeout: const Duration(seconds: 1)),
        [const ProbeAnswered(Duration(milliseconds: 87))],
      );
    });

    test('a freeze check names its host and reads the frozen answer', () async {
      service.xrayProbe = <String, Object?>{
        'answers': <Object?>[
          <String, Object?>{'answered': false, 'frozen': true},
        ],
      };

      expect(
        await channel.checkXrayFreeze(
          const ['{}'],
          host: 'www.gstatic.com',
          timeout: const Duration(seconds: 12),
        ),
        [FreezeVerdict.frozen],
      );
      expect(lastRequest()['method'], ServiceProtocol.methodProbeXray);
      expect(lastRequest()['params'], <String, Object?>{
        'documents': <Object?>['{}'],
        'timeout': 12000,
        'atOnce': 1,
        'freezeHost': 'www.gstatic.com',
      });
    });

    test('a hand on the tunnel is told to the service', () async {
      await channel.holdNetworkRules();

      expect(lastRequest()['method'], ServiceProtocol.methodHoldNetworkRules);
    });

    test('deleted servers are named to the service by their ids', () async {
      await channel.forgetServers({'a', 'b'});

      expect(lastRequest()['method'], ServiceProtocol.methodForgetServers);
      expect(lastRequest()['params'], <String, Object?>{
        'serverIds': <Object?>['a', 'b'],
      });
    });

    test(
      'the server name is asked of the service with its resolvers',
      () async {
        final found = await channel.resolveServer('vpn.example', const [
          'tls://9.9.9.9:853',
        ]);

        expect(found.single.address, '203.0.113.7');
        expect(lastRequest()['method'], ServiceProtocol.methodResolveServer);
        expect(lastRequest()['params'], <String, Object?>{
          'host': 'vpn.example',
          'resolvers': <Object?>['tls://9.9.9.9:853'],
        });
      },
    );

    test('the service log comes back as one text', () async {
      service.log = <String>['first', 'second'];

      final logs = await channel.logs();

      expect(logs.own, 'first\nsecond');
      expect(await channel.isSavingLogs(), isTrue);
    });

    test('the diagnostics are asked on a connection of their own', () async {
      final opened = service.sockets.length;

      await channel.diagnostics();

      expect(lastRequest()['method'], ServiceProtocol.methodDiagnostics);
      expect(service.sockets, hasLength(opened + 1));
    });

    test('a status request reaches the stream', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 3000,
      };
      final statuses = <TunnelStatus>[];
      channel.status.listen(statuses.add);

      await channel.requestStatus();
      await until('the status', () => statuses.isNotEmpty);

      expect(statuses.single.status, ConnectionStatus.connected);
      expect(statuses.single.connectedFor, const Duration(seconds: 3));
    });

    test(
      'a status answered after a newer state was pushed is dropped',
      () async {
        final statuses = <TunnelStatus>[];
        channel.status.listen(statuses.add);
        service.unanswered.add(ServiceProtocol.methodStatus);

        final asked = channel.requestStatus();
        await service.heard(ServiceProtocol.methodStatus);
        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
          'connectedForMillis': 3000,
        });
        await until('the pushed state', () => statuses.isNotEmpty);
        service.release();
        await asked;
        await pumpEventQueue();

        expect(statuses.single.status, ConnectionStatus.connected);
      },
    );

    test(
      'a refused start becomes a failure, not an exception of its own',
      () async {
        service.nextError = const ServiceError(
          ServiceErrorCode.adapterFailed,
          'adapter_failed',
        );

        await expectLater(
          channel.start(_config),
          throwsA(const TunnelFailure(TunnelFailureReason.adapterFailed)),
        );
      },
    );
  });

  group('events', () {
    test('the state notification drives the status stream', () async {
      final statuses = <TunnelStatus>[];
      channel.status.listen(statuses.add);

      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connecting',
        'connectedForMillis': 0,
      });
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 1500,
      });
      await until('both states', () => statuses.length == 2);

      expect(statuses.map((status) => status.status), <ConnectionStatus>[
        ConnectionStatus.connecting,
        ConnectionStatus.connected,
      ]);
      expect(statuses.last.connectedFor, const Duration(milliseconds: 1500));
    });

    test('a stale handshake reads as reconnecting', () async {
      final statuses = <TunnelStatus>[];
      channel.status.listen(statuses.add);

      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'reconnecting',
        'connectedForMillis': 60000,
      });
      await until('the state', () => statuses.isNotEmpty);

      expect(statuses.single.stage, ConnectingStage.reconnecting);
      expect(statuses.single.status, ConnectionStatus.connecting);
    });

    test('counters arrive once somebody is listening for them', () async {
      final counters = <TunnelStatistics>[];
      channel.statistics.listen(counters.add);
      await until('the samples asked for', () => service.wantsStatistics);

      service.notify(ServiceProtocol.notifyStatistics, <String, Object?>{
        'rxBytes': 4096,
        'txBytes': 2048,
      });
      await until('the counters', () => counters.isNotEmpty);

      expect(counters.single.receivedBytes, 4096);
      expect(counters.single.sentBytes, 2048);
    });

    test('the service is told when the samples stop being watched', () async {
      final subscription = channel.statistics.listen((_) {});
      await until('the samples asked for', () => service.wantsStatistics);

      await subscription.cancel();

      await until('the samples dropped', () => !service.wantsStatistics);
    });

    test('nothing asks for the samples until something listens', () async {
      expect(service.wantsStatistics, isFalse);
    });

    test(
      'an error notification becomes an error on the status stream',
      () async {
        final failures = <Object>[];
        channel.status.listen(null, onError: failures.add);

        service.notify(ServiceProtocol.notifyError, <String, Object?>{
          'reason': 'invalid_config',
        });
        await until('the failure', () => failures.isNotEmpty);

        expect(
          failures.single,
          const ConfigFailure(ConfigFailureReason.malformed),
        );
      },
    );
  });

  group('a service that goes away', () {
    test('while the tunnel is up, it is reported', () async {
      final failures = <Object>[];
      final statuses = <TunnelStatus>[];
      channel.status.listen(statuses.add, onError: failures.add);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 0,
      });
      await until('the state', () => statuses.isNotEmpty);

      service.die();
      await until('the failure', () => failures.isNotEmpty);

      expect(
        failures.single,
        const TunnelFailure(TunnelFailureReason.engineStopped),
      );
    });

    test('while nothing is connected, it says nothing', () async {
      final failures = <Object>[];
      channel.status.listen(null, onError: failures.add);

      service.die();
      await until(
        'the client noticing',
        () => client.status != ServiceStatus.ready,
      );
      await pumpEventQueue();

      expect(failures, isEmpty);
    });

    test('in the middle of a start, it took the start with it', () async {
      service.silent = true;
      final starting = channel.start(_config);
      await service.heard(ServiceProtocol.methodStart);

      service.die();

      await expectLater(
        starting,
        throwsA(const TunnelFailure(TunnelFailureReason.engineStopped)),
      );
    });

    test('before a start is sent, it is a service that is missing', () async {
      service.die();
      await until(
        'the client noticing',
        () => client.status != ServiceStatus.ready,
      );

      await expectLater(
        channel.start(_config),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
    });
  });

  test('the request the service receives is a single JSON line', () async {
    await channel.start(_config);

    final written = service.sockets.first.written.last;
    expect(written, isNot(contains('\n')));
    expect(jsonDecode(written), isA<Map<String, Object?>>());
  });
}
