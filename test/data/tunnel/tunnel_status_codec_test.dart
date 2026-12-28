import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/settings/proxy_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_status_codec.dart';
import 'package:verqis_client/domain/connection/session_terms.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/local_network_route.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the status of the tunnel', () {
    test('every state the platform sends has a name here', () {
      for (final state in <String, ConnectionStatus>{
        'connected': ConnectionStatus.connected,
        'connecting': ConnectionStatus.connecting,
        'disconnecting': ConnectionStatus.disconnecting,
        'disconnected': ConnectionStatus.disconnected,
        'reconnecting': ConnectionStatus.connecting,
        'something else': ConnectionStatus.disconnected,
      }.entries) {
        expect(
          parseTunnelStatus({'state': state.key}).status,
          state.value,
          reason: state.key,
        );
      }
    });

    test('a reconnect is connecting that says why', () {
      expect(
        parseTunnelStatus({'state': 'reconnecting'}).stage,
        ConnectingStage.reconnecting,
      );
      expect(
        parseTunnelStatus({'state': 'connecting'}).stage,
        ConnectingStage.initial,
      );
    });

    test('a start held for a network is connecting that says why', () {
      final status = parseTunnelStatus({'state': 'waiting'});

      expect(status.status, ConnectionStatus.connecting);
      expect(status.stage, ConnectingStage.waitingForNetwork);
    });

    test('the other tunnels on the machine travel by name', () {
      final status = parseTunnelStatus({
        'state': 'connecting',
        'foreignTunnels': [
          {
            'name': 'CloudflareWARP',
            'description': 'Cloudflare WARP Interface Tunnel',
            'families': ['ipv4', 'ipv6'],
          },
          {'name': 'OpenVPN TAP', 'description': ''},
          {'description': 'an adapter with no name'},
        ],
      });

      expect(status.foreignTunnels, const [
        ForeignTunnel(
          name: 'CloudflareWARP',
          description: 'Cloudflare WARP Interface Tunnel',
        ),
        ForeignTunnel(name: 'OpenVPN TAP'),
      ]);
      expect(
        status.foreignTunnels.first.label,
        'Cloudflare WARP Interface Tunnel',
      );
      expect(status.foreignTunnels.last.label, 'OpenVPN TAP');
      expect(parseTunnelStatus({'state': 'connected'}).foreignTunnels, isEmpty);
    });

    test('the networks whose gateway no adapter holds travel whole', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'unreachableGateways': [
          {'network': '10.50.0.0/16', 'gateway': '192.168.10.1'},
          {'network': '10.60.0.0/16'},
        ],
      });

      expect(status.unreachableGateways, const [
        LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
      ]);
      expect(
        parseTunnelStatus({'state': 'connected'}).unreachableGateways,
        isEmpty,
      );
    });

    test('the running session travels as its config named it', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'session': {'description': '', 'protocol': 'xray'},
      });

      expect(status.session, const RunningSession(protocol: VpnProtocol.xray));
      expect(parseTunnelStatus({'state': 'connected'}).session, isNull);
    });

    test('the server the session leaves by travels as an address', () {
      final entered = parseTunnelStatus({
        'state': 'connected',
        'entry': '203.0.113.5',
      });

      expect(entered.entry, InternetAddress('203.0.113.5'));
      expect(parseTunnelStatus({'state': 'connected'}).entry, isNull);
      expect(
        parseTunnelStatus({'state': 'connected', 'entry': 'nonsense'}).entry,
        isNull,
      );
    });

    test('what the engine of the session holds travels beside it', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'killSwitchPrograms': 3,
        'session': {
          'serverId': 'home',
          'variant': 'home|amnezia-xray||cut',
          'ipv6': 'bypass',
          'resolver': {
            'address': '9.9.9.9',
            'transport': 'tls',
            'systemDns': true,
          },
        },
      });

      expect(
        status.session,
        const RunningSession(
          serverId: 'home',
          variant: 'home|amnezia-xray||cut',
          ipv6: Ipv6Mode.bypass,
          resolver: (
            address: '9.9.9.9',
            transport: DnsTransport.tls,
            systemDns: true,
          ),
        ),
      );
      expect(status.killSwitchPrograms, 3);
      final unknown = parseTunnelStatus({
        'state': 'connected',
        'killSwitchPrograms': -1,
        'session': {
          'serverId': 'home',
          'ipv6': 'sideways',
          'resolver': {'transport': 'carrier pigeon'},
        },
      });
      expect(unknown.session?.ipv6, isNull);
      expect(unknown.session?.resolver?.transport, isNull);
      expect(unknown.killSwitchPrograms, 0);
    });

    test('the state of the name filters travels or is absent', () {
      for (final guard in <String?, DnsGuard>{
        'active': DnsGuard.active,
        'failed': DnsGuard.failed,
        'off': DnsGuard.off,
        null: DnsGuard.off,
        'something else': DnsGuard.off,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'connected',
            if (guard.key != null) 'dnsGuard': guard.key,
          }).dnsGuard,
          guard.value,
          reason: guard.key ?? 'absent',
        );
      }
    });

    test('whether a rule by name acts travels on its own', () {
      for (final routing in <String?, NameRoutingState>{
        'active': NameRoutingState.active,
        'degraded': NameRoutingState.degraded,
        'failed': NameRoutingState.failed,
        'off': NameRoutingState.off,
        null: NameRoutingState.off,
        'something else': NameRoutingState.off,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'connected',
            if (routing.key != null) 'nameRouting': routing.key,
          }).nameRouting,
          routing.value,
          reason: routing.key ?? 'absent',
        );
      }
    });

    test('the filters and the routing are read apart', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'dnsGuard': 'active',
        'nameRouting': 'failed',
      });

      expect(status.dnsGuard, DnsGuard.active);
      expect(status.nameRouting, NameRoutingState.failed);
    });

    test('a failure the service lays again is read apart from the rest', () {
      expect(
        parseTunnelStatus({
          'state': 'connected',
          'nameRouting': 'failed',
          'routesOwed': true,
        }).nameRouting,
        NameRoutingState.retrying,
      );
      expect(
        parseTunnelStatus({
          'state': 'connected',
          'nameRouting': 'active',
          'routesOwed': true,
        }).nameRouting,
        NameRoutingState.active,
      );
    });

    test('what the kill switch is doing travels or is absent', () {
      for (final killSwitch in <String?, KillSwitchState>{
        'blocking': KillSwitchState.blocking,
        'tunnel': KillSwitchState.tunnel,
        'waiting': KillSwitchState.waiting,
        'failed': KillSwitchState.failed,
        'orphaned': KillSwitchState.orphaned,
        'kept': KillSwitchState.kept,
        'switched_off': KillSwitchState.switchedOff,
        'off': KillSwitchState.off,
        null: KillSwitchState.off,
        'something else': KillSwitchState.off,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'disconnected',
            if (killSwitch.key != null) 'killSwitch': killSwitch.key,
          }).killSwitch,
          killSwitch.value,
          reason: killSwitch.key ?? 'absent',
        );
      }
    });

    test('what the kill switch falls short of travels or is nothing', () {
      for (final shortfall in <String?, KillSwitchShortfall>{
        'boot': KillSwitchShortfall.bootTime,
        'service': KillSwitchShortfall.service,
        'outdated': KillSwitchShortfall.outdated,
        'children': KillSwitchShortfall.children,
        'driver': KillSwitchShortfall.driver,
        null: KillSwitchShortfall.none,
        'something else': KillSwitchShortfall.none,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'disconnected',
            if (shortfall.key != null) 'killSwitchShortfall': shortfall.key,
          }).killSwitchShortfall,
          shortfall.value,
          reason: shortfall.key ?? 'absent',
        );
      }
    });

    test('a block that left programs out travels with its counts', () {
      expect(
        parseTunnelStatus({
          'state': 'connected',
          'appBlock': 'active',
          'appBlockNamed': 2,
          'appBlockAsked': 3,
        }).appBlockShortfall,
        (named: 2, asked: 3),
      );
      expect(
        parseTunnelStatus({
          'state': 'connected',
          'appBlock': 'active',
          'appBlockAsked': 3,
        }).appBlockShortfall,
        (named: 0, asked: 3),
        reason: 'the service leaves a zero out',
      );
      expect(
        parseTunnelStatus({'state': 'connected', 'appBlock': 'active'})
            .appBlockShortfall,
        isNull,
      );
    });

    test('the invisibility on the local network travels or is off', () {
      for (final invisibility in <String?, InvisibilityState>{
        'active': InvisibilityState.active,
        'failed': InvisibilityState.failed,
        null: InvisibilityState.off,
        'something else': InvisibilityState.off,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'connected',
            if (invisibility.key != null) 'invisibility': invisibility.key,
          }).invisibility,
          invisibility.value,
          reason: invisibility.key ?? 'absent',
        );
      }
    });

    test('the state of the network travels or is unknown', () {
      for (final network in <String?, NetworkReachability>{
        'validated': NetworkReachability.validated,
        'unvalidated': NetworkReachability.unvalidated,
        'portal': NetworkReachability.portal,
        'unknown': NetworkReachability.unknown,
        null: NetworkReachability.unknown,
        'something else': NetworkReachability.unknown,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'disconnected',
            if (network.key != null) 'network': network.key,
          }).network,
          network.value,
          reason: network.key ?? 'absent',
        );
      }
    });

    test('the session began when the service says it did', () {
      expect(
        parseTunnelStatus({'state': 'connected', 'connectedForMillis': 90000})
            .connectedFor,
        const Duration(minutes: 1, seconds: 30),
      );
      expect(parseTunnelStatus(null).connectedFor, Duration.zero);
    });

    test('a pause rides beside the state rather than inside it', () {
      final status = parseTunnelStatus({
        'state': 'disconnected',
        'pauseLeftMillis': 300000,
      });

      expect(status.status, ConnectionStatus.disconnected);
      expect(status.pauseLeft, const Duration(minutes: 5));
    });

    test('the next try rides beside the state, absent while none is timed', () {
      final status = parseTunnelStatus({
        'state': 'disconnected',
        'retryLeftMillis': 45000,
        'retryWaitMillis': 60000,
      });

      expect(status.status, ConnectionStatus.disconnected);
      expect(status.retryLeft, const Duration(seconds: 45));
      expect(status.retryWait, const Duration(minutes: 1));
      expect(status.networkHeld, isFalse);
      expect(parseTunnelStatus({'state': 'disconnected'}).retryLeft, isNull);
    });

    test('no pause is spelled as a zero and as nothing at all', () {
      expect(
        parseTunnelStatus({'state': 'connected', 'pauseLeftMillis': 0})
            .pauseLeft,
        isNull,
      );
      expect(parseTunnelStatus({'state': 'connected'}).pauseLeft, isNull);
      expect(parseTunnelStatus(null).pauseLeft, isNull);
    });

    test('the apps the service let through travel by package, and a stray '
        'entry is dropped', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'appsLetThrough': {'com.example.game': 1756400000000, 'bad': 'soon'},
      });

      expect(status.appsLetThrough, {
        'com.example.game': DateTime.fromMillisecondsSinceEpoch(
          1756400000000,
          isUtc: true,
        ),
      });
      expect(parseTunnelStatus({'state': 'connected'}).appsLetThrough, isEmpty);
    });

    test('always-on and lockdown are unknown unless they are said', () {
      final said = parseTunnelStatus({
        'state': 'connected',
        'alwaysOn': true,
        'lockdown': false,
      });
      expect(said.systemAlwaysOn, isTrue);
      expect(said.systemLockdown, isFalse);

      final unsaid = parseTunnelStatus({'state': 'connected'});
      expect(unsaid.systemAlwaysOn, isNull);
      expect(unsaid.systemLockdown, isNull);
    });
  });

  group('the counters of the tunnel', () {
    test('four numbers arrive as two pairs', () {
      final statistics = parseTunnelStatistics({
        'rxBytes': 4096,
        'txBytes': 2048,
        'bypassRxBytes': 512,
        'bypassTxBytes': 256,
      });

      expect(statistics.receivedBytes, 4096);
      expect(statistics.sentBytes, 2048);
      expect(statistics.bypassReceivedBytes, 512);
      expect(statistics.bypassSentBytes, 256);
    });

    test('two numbers leave the second pair at nothing', () {
      final statistics = parseTunnelStatistics({
        'rxBytes': 4096,
        'txBytes': 2048,
      });

      expect(statistics.receivedBytes, 4096);
      expect(statistics.bypassReceivedBytes, 0);
      expect(statistics.bypassSentBytes, 0);
    });

    test('the handshake arrives in seconds and zero means never', () {
      final statistics = parseTunnelStatistics({
        'rxBytes': 1,
        'lastHandshakeSeconds': 1756400000,
      });

      expect(
        statistics.lastHandshake,
        DateTime.fromMillisecondsSinceEpoch(1756400000 * 1000),
      );
      expect(
        parseTunnelStatistics({'rxBytes': 1, 'lastHandshakeSeconds': 0})
            .lastHandshake,
        isNull,
      );
      expect(parseTunnelStatistics({'rxBytes': 1}).lastHandshake, isNull);
    });

    test('the time it was read arrives in milliseconds, absent before', () {
      expect(
        parseTunnelStatistics({'rxBytes': 1, 'sampledAtMillis': 81250})
            .sampledAt,
        const Duration(milliseconds: 81250),
      );
      expect(
        parseTunnelStatistics({'rxBytes': 1, 'sampledAtMillis': 0}).sampledAt,
        isNull,
      );
      expect(parseTunnelStatistics({'rxBytes': 1}).sampledAt, isNull);
    });

    test('the classifier says where its names came from', () {
      final statistics = parseTunnelStatistics({
        'rxBytes': 1,
        'nameSource': 'resolver',
        'slowFlows': 81,
        'unnamedFlows': 3,
        'crowdedFlows': 2,
      });

      expect(statistics.nameSource, NameSource.resolver);
      expect(statistics.slowFlows, 81);
      expect(statistics.unnamedFlows, 3);
      expect(statistics.crowdedFlows, 2);
    });

    test('what nothing on the device opened arrives as its own number', () {
      expect(
        parseTunnelStatistics({'rxBytes': 1, 'unsolicitedFlows': 4})
            .unsolicitedFlows,
        4,
      );
      expect(parseTunnelStatistics({'rxBytes': 1}).unsolicitedFlows, 0);
    });

    test('a platform that classifies nothing says nothing about names', () {
      expect(
        parseTunnelStatistics({'rxBytes': 1}).nameSource,
        NameSource.unknown,
      );
      expect(
        parseTunnelStatistics({'nameSource': 'none'}).nameSource,
        NameSource.unknown,
      );
      expect(
        parseTunnelStatistics({'nameSource': 'sniffed'}).nameSource,
        NameSource.sniffed,
      );
      expect(
        parseTunnelStatistics({'nameSource': 'ignored'}).nameSource,
        NameSource.ignored,
      );
      expect(
        parseTunnelStatistics({'nameSource': 'observed'}).nameSource,
        NameSource.observed,
      );
    });

    test('the links of the session arrive apart from its traffic', () {
      final statistics = parseTunnelStatistics({
        'txBytes': 2048,
        'channels': 2,
        'secondChannelMetered': true,
        'primaryChannelSentBytes': 2048,
        'primaryChannelReceivedBytes': 512,
        'secondChannelSentBytes': 1024,
        'secondChannelReceivedBytes': 256,
      });

      expect(statistics.channels, 2);
      expect(statistics.secondChannelMetered, isTrue);
      expect(statistics.primaryChannelSentBytes, 2048);
      expect(statistics.primaryChannelReceivedBytes, 512);
      expect(statistics.secondChannelSentBytes, 1024);
      expect(statistics.secondChannelReceivedBytes, 256);
    });

    test('a platform without a second link says nothing about one', () {
      final statistics = parseTunnelStatistics({'rxBytes': 1});

      expect(statistics.channels, 0);
      expect(statistics.secondChannelMetered, isFalse);
      expect(statistics.secondChannelSentBytes, 0);
      expect(statistics.interfaceMtu, 0);
    });

    test(
      'the size of the interface arrives beside what it would have been',
      () {
        final statistics = parseTunnelStatistics({
          'rxBytes': 1,
          'interfaceMtu': 1220,
          'soleInterfaceMtu': 1420,
        });

        expect(statistics.interfaceMtu, 1220);
        expect(statistics.soleInterfaceMtu, 1420);
      },
    );

    test('a stage of the bypass arrives only as counts under plain labels', () {
      final statistics = parseTunnelStatistics({
        'dpiStages': jsonEncode([
          {
            'engine': 'router',
            'path': '6u',
            'mark': 'content',
            'decided': 4,
            'short': {'name': 2, 'blocked.example': 9},
            'silent': 'many',
          },
          {'engine': 'router', 'path': '4t', 'mark': 'blocked.example'},
          {'engine': 'router', 'path': '198.51.100.7', 'mark': 'policy'},
          {'engine': 'Router', 'path': '4t', 'mark': 'policy'},
          {'engine': 'router', 'path': '4t', 'mark': 'policy', 'decided': -1},
          'router 4t policy',
        ]),
      });

      expect(statistics.dpiStages, const [
        DpiStage(
          engine: 'router',
          path: '6u',
          mark: 'content',
          decided: 4,
          short: {'name': 2},
        ),
      ]);
      expect(
        parseTunnelStatistics({'dpiStages': '{not json'}).dpiStages,
        isEmpty,
      );
    });

    test('a bundle of the wrong shape counts as nothing', () {
      final statistics = parseTunnelStatistics({'rxBytes': 'many'});

      expect(statistics.receivedBytes, 0);
      expect(parseTunnelStatistics(null).sentBytes, 0);
      expect(
        parseTunnelStatistics({'nameSource': 7}).nameSource,
        NameSource.unknown,
      );
    });
  });

  /// The desktop service and the Android channel send the same shape.
  group('the network under the tunnel', () {
    test('the fingerprint and the name arrive together', () {
      final status = parseTunnelStatus({
        'state': 'connected',
        'currentNetwork': {
          'transport': 'wifi',
          'subnet': '192.168.1.0/24',
          'gateway': '192.168.1.1',
          'name': 'FRITZ!Box',
        },
      });

      expect(
        status.currentNetwork?.fingerprint,
        const NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        ),
      );
      expect(status.currentNetwork?.name, 'FRITZ!Box');
    });

    /// A wired network has no name, and a mobile one has no subnet either.
    test('what a network has none of is simply absent', () {
      final wired = parseTunnelStatus({
        'state': 'connected',
        'currentNetwork': {'transport': 'ethernet', 'subnet': '10.0.0.0/24'},
      });

      expect(wired.currentNetwork?.name, isNull);
      expect(wired.currentNetwork?.fingerprint.gateway, isNull);
      expect(
        parseTunnelStatus({
          'state': 'connected',
          'currentNetwork': {'transport': 'cellular'},
        }).currentNetwork?.fingerprint.subnet,
        isNull,
      );
    });

    test('a network nothing answered for is nothing', () {
      expect(
        parseTunnelStatus({'state': 'disconnected'}).currentNetwork,
        isNull,
      );
      expect(
        parseTunnelStatus({
          'state': 'disconnected',
          'currentNetwork': {'transport': 'starlink'},
        }).currentNetwork,
        isNull,
      );
      expect(
        parseTunnelStatus({'state': 'disconnected', 'currentNetwork': 'wifi'})
            .currentNetwork,
        isNull,
      );
    });

    test('a rule holding the tunnel down says so', () {
      expect(
        parseTunnelStatus({'state': 'disconnected', 'downByRule': true})
            .downInTrustedNetwork,
        isTrue,
      );
      expect(
        parseTunnelStatus({'state': 'disconnected'}).downInTrustedNetwork,
        isFalse,
      );
    });

    test('a stop somebody asked for is told from a fall', () {
      expect(
        parseTunnelStatus({'state': 'disconnected', 'stopAsked': true})
            .stopAsked,
        isTrue,
      );
      expect(parseTunnelStatus({'state': 'disconnected'}).stopAsked, isFalse);
    });

    test('a setting the service could not write down is told', () {
      expect(
        parseTunnelStatus({
          'state': 'disconnected',
          'unsaved': ['networkRules'],
        }).unsaved,
        isTrue,
      );
      for (final unsaved in <Object?>[null, <Object?>[], 'networkRules']) {
        expect(
          parseTunnelStatus({'state': 'disconnected', 'unsaved': unsaved})
              .unsaved,
          isFalse,
        );
      }
    });

    test('what the resolver of the session turned out to be travels', () {
      for (final resolver in <String?, ResolverState>{
        'active': ResolverState.active,
        'no_local_resolver': ResolverState.noLocalResolver,
        'failed': ResolverState.failed,
        'off': ResolverState.off,
        null: ResolverState.off,
        'something else': ResolverState.off,
      }.entries) {
        expect(
          parseTunnelStatus({
            'state': 'connected',
            if (resolver.key != null) 'resolver': resolver.key,
          }).resolver,
          resolver.value,
          reason: resolver.key ?? 'absent',
        );
      }
    });
  });

  /// Written by each platform from what it really sends, so a key renamed on
  /// the other side fails here.
  group('the files the platforms write', () {
    // Skipped when the client is cloned without the service beside it.
    const service = '../verqis-service/internal/rpc/testdata';
    final noService = File('$service/status.json').existsSync()
        ? false
        : 'no service beside this repository';
    Object? read(String path) => jsonDecode(File(path).readAsStringSync());

    test('the status of the service reads in full', () {
      final status = parseTunnelStatus(read('$service/status.json'));

      expect(status.status, ConnectionStatus.connected);
      expect(status.connectedFor, const Duration(seconds: 90));
      expect(status.dnsGuard, DnsGuard.active);
      expect(status.nameRouting, NameRoutingState.retrying);
      expect(status.resolver, ResolverState.noLocalResolver);
      expect(status.settling, isTrue);
      expect(status.killSwitch, KillSwitchState.tunnel);
      expect(status.killSwitchShortfall, KillSwitchShortfall.bootTime);
      expect(status.killSwitchPrograms, 2);
      expect(status.invisibility, InvisibilityState.failed);
      expect(status.appBlock, AppBlockState.active);
      expect(status.appBlockShortfall, (named: 3, asked: 4));
      expect(status.network, NetworkReachability.portal);
      expect(status.pauseLeft, const Duration(minutes: 5));
      expect(status.killSwitchLifted, isTrue);
      expect(status.killSwitchTrialLeft, const Duration(seconds: 90));
      expect(status.retryLeft, const Duration(seconds: 45));
      expect(status.retryWait, const Duration(minutes: 1));
      expect(status.networkHeld, isTrue);
      expect(status.downForPortal, isTrue);
      expect(
        status.currentNetwork?.fingerprint,
        const NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        ),
      );
      expect(status.currentNetwork?.name, 'FRITZ!Box');
      expect(status.downInTrustedNetwork, isTrue);
      expect(status.stopAsked, isTrue);
      expect(status.stops, 3);
      expect(status.unsaved, isTrue);
      expect(status.unanswered, isTrue);
      expect(status.starved, isTrue);
      expect(
        status.proxy,
        ProxySession(
          listening: '0.0.0.0:1080',
          shared: true,
          reachable: '192.168.1.20',
          addresses: const [
            ProxyAddress(
              address: '192.168.1.20',
              transport: NetworkTransport.wifi,
            ),
            ProxyAddress(
              address: '10.0.0.20',
              transport: NetworkTransport.ethernet,
            ),
          ],
          clients: 2,
          guests: [
            ProxyGuest(
              id: '2',
              until: DateTime.fromMillisecondsSinceEpoch(1756403600000),
              localNetwork: true,
            ),
          ],
        ),
      );
      expect(status.foreignTunnels, const [
        ForeignTunnel(
          name: 'CloudflareWARP',
          description: 'Cloudflare WARP Interface Tunnel',
        ),
      ]);
      expect(status.dpiEngine, DpiEngineState.blocked);
      expect(
        status.session,
        const RunningSession(
          serverId: 'a3f1c2',
          container: 'amnezia-xray',
          name: '203.0.113.10',
          protocol: VpnProtocol.xray,
          nameIsAddress: true,
          ipv6: Ipv6Mode.bypass,
          resolver: (
            address: '1.1.1.1',
            transport: DnsTransport.https,
            systemDns: true,
          ),
          baseServerId: 'b7e402',
          baseContainer: 'amnezia-awg',
          movedByNetwork: true,
          terms: SessionTerms(
            serverId: 'a3f1c2',
            anchorServerId: 'b7e402',
            endpointPort: 51830,
            answers: {'c5d310': Duration(milliseconds: 42)},
          ),
        ),
      );
      expect(status.configDigest, '5f1d0c3e');
    }, skip: noService);

    test('the networks the service would share a port on read in full', () {
      final answer = read('$service/proxy_addresses.json');

      expect(
        decodeProxyAddresses(
          answer is Map<String, Object?> ? answer['addresses'] : null,
        ),
        const [
          ProxyAddress(
            address: '192.168.1.20',
            transport: NetworkTransport.wifi,
          ),
          ProxyAddress(
            address: '10.0.0.20',
            transport: NetworkTransport.ethernet,
          ),
        ],
      );
    }, skip: noService);

    test('the counters of the service read in full', () {
      final statistics = parseTunnelStatistics(
        read('$service/statistics.json'),
      );

      expect(statistics.receivedBytes, 4096);
      expect(statistics.sentBytes, 2048);
      expect(statistics.bypassReceivedBytes, 8192);
      expect(statistics.bypassSentBytes, 512);
      expect(
        statistics.lastHandshake,
        DateTime.fromMillisecondsSinceEpoch(1756400000 * 1000),
      );
      expect(statistics.hopPort, 51830);
      expect(statistics.hops, 7);
      expect(statistics.hopReverts, 2);
      expect(statistics.hopRejected, 3);
      expect(statistics.coverBytes, 1024);
      expect(statistics.coverReach, CoverReach.silent);
      expect(statistics.interfaceMtu, 1400);
      expect(statistics.interfaceMtuIpv4, 1420);
      expect(statistics.interfaceMtuIpv6, 1400);
      expect(statistics.postQuantum, PostQuantumState.active);
      expect(statistics.resolverQueries, 412);
      expect(statistics.resolverFailed, 3);
      expect(statistics.resolverServerFailures, 2);
      expect(statistics.resolverRefusals, 4);
      expect(statistics.sampledAt, const Duration(milliseconds: 81250));
    }, skip: noService);

    test('the status of the Android channel reads in full', () {
      final status = parseTunnelStatus(
        read('android/app/src/test/resources/tunnel_status.json'),
      );

      expect(status.status, ConnectionStatus.connected);
      expect(status.connectedFor, const Duration(seconds: 90));
      expect(status.pauseLeft, const Duration(minutes: 5));
      expect(status.systemAlwaysOn, isTrue);
      expect(status.systemLockdown, isFalse);
      expect(status.downInTrustedNetwork, isTrue);
      expect(status.stopAsked, isTrue);
      expect(status.unanswered, isTrue);
      expect(status.starved, isTrue);
      expect(status.localNetworksBehind, isTrue);
      expect(status.appsBehind, isTrue);
      expect(status.network, NetworkReachability.portal);
      expect(
        status.proxy,
        const ProxySession(
          listening: '0.0.0.0:1080',
          shared: true,
          reachable: '192.168.1.20',
          addresses: [
            ProxyAddress(
              address: '192.168.1.20',
              transport: NetworkTransport.wifi,
            ),
            ProxyAddress(
              address: '192.168.42.129',
              transport: NetworkTransport.ethernet,
            ),
          ],
          clients: 2,
        ),
      );
      expect(
        status.session,
        const RunningSession(
          serverId: 'flat',
          container: 'amnezia-awg',
          name: '203.0.113.10',
          protocol: VpnProtocol.awg,
          nameIsAddress: true,
          ipv6: Ipv6Mode.block,
          resolver: (
            address: '1.1.1.1',
            transport: DnsTransport.https,
            systemDns: true,
          ),
          baseServerId: 'home',
          baseContainer: 'amnezia-xray',
          movedByNetwork: true,
          terms: SessionTerms(
            serverId: 'flat',
            anchorServerId: 'office',
            endpointPort: 51830,
            answers: {'cabin': Duration(milliseconds: 42)},
          ),
        ),
      );
      expect(status.configDigest, '5f1d0c3e');
    });

    test('the counters of the Android channel read in full', () {
      final statistics = parseTunnelStatistics(
        read('android/protocolApi/src/test/resources/tunnel_statistics.json'),
      );

      expect(statistics.receivedBytes, 4096);
      expect(statistics.sentBytes, 2048);
      expect(statistics.bypassReceivedBytes, 512);
      expect(statistics.bypassSentBytes, 256);
      expect(
        statistics.lastHandshake,
        DateTime.fromMillisecondsSinceEpoch(1756400000 * 1000),
      );
      expect(statistics.nameSource, NameSource.resolver);
      expect(statistics.autoBypassNames, ['blocked.example', 'also.example']);
      expect(statistics.stalledNames, ['stalled.example']);
      expect(statistics.slowFlows, 81);
      expect(statistics.unnamedFlows, 3);
      expect(statistics.crowdedFlows, 2);
      expect(statistics.unsolicitedFlows, 4);
      expect(
        statistics.pastTunnelFailures,
        const PastTunnelFailures(
          unopened: 6,
          reset: 5,
          silent: 9,
          frozen: 2,
          injected: 1,
        ),
      );
      expect(statistics.hopPort, 20043);
      expect(statistics.hops, 7);
      expect(statistics.hopReverts, 1);
      expect(statistics.hopRejected, 2);
      expect(statistics.channels, 2);
      expect(statistics.secondChannelMetered, isTrue);
      expect(statistics.primaryChannelSentBytes, 1024);
      expect(statistics.primaryChannelReceivedBytes, 768);
      expect(statistics.secondChannelSentBytes, 1024);
      expect(statistics.secondChannelReceivedBytes, 512);
      expect(statistics.secondChannelFailures, 3);
      expect(
        statistics.secondChannelLastReceived,
        DateTime.fromMillisecondsSinceEpoch(1756400000123),
      );
      expect(statistics.channelRebuilds, 4);
      expect(statistics.brokenChannels, 1);
      expect(statistics.secondChannel, SecondChannelState.tooSmall);
      expect(statistics.secondChannelHeld, const Duration(seconds: 95));
      expect(statistics.sampledAt, const Duration(milliseconds: 734400125));
      expect(statistics.interfaceMtu, 1220);
      expect(statistics.soleInterfaceMtu, 1420);
      expect(statistics.coverBytes, 65536);
      expect(statistics.coverReach, CoverReach.answering);
      expect(statistics.postQuantum, PostQuantumState.active);
      expect(statistics.resolverQueries, 412);
      expect(statistics.resolverBypassed, 5);
      expect(statistics.resolverFailed, 3);
      expect(statistics.resolverSpare, 17);
      expect(statistics.resolverServerFailures, 2);
      expect(statistics.resolverRefusals, 4);
      expect(statistics.dpiTreated, 9);
      expect(statistics.dpiShort, 3);
      expect(statistics.dpiLastShort, 'segment');
      expect(statistics.dpiStages, const [
        DpiStage(
          engine: 'router',
          path: '4t',
          mark: 'a1b2c3d4e5f6',
          decided: 12,
          treated: 11,
          short: {'segment': 1},
          answered: 9,
          silent: 1,
          frozen: 1,
        ),
      ]);
      expect(statistics.strictSplit, StrictSplitState.unsupported);
      expect(statistics.appBlock, AppBlockState.active);
      expect(statistics.appBlockRefused, {'com.example.game': 312});
      expect(statistics.strictSplitRefused, 7);
    });
  });
}
