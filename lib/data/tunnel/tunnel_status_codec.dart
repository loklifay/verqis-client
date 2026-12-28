import 'dart:convert';
import 'dart:io';

import '../../domain/connection/connection_state.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/traffic_cover.dart';
import '../settings/proxy_codec.dart';
import '../network/trusted_networks_codec.dart';
import '../../domain/traffic/local_network_route.dart';
import 'tunnel_channel.dart';
import '../config/json_read.dart';
import 'session_terms_codec.dart';

/// Android's EventChannel and the desktop service's notification share these
/// keys, so one parser reads both.
TunnelStatus parseTunnelStatus(Object? event) {
  final map = event is Map ? event : const <Object?, Object?>{};
  return TunnelStatus(
    stage: switch (map['state']) {
      'reconnecting' => ConnectingStage.reconnecting,
      'waiting' => ConnectingStage.waitingForNetwork,
      _ => ConnectingStage.initial,
    },
    status: switch (map['state']) {
      'connected' => ConnectionStatus.connected,
      'connecting' => ConnectionStatus.connecting,
      'disconnecting' => ConnectionStatus.disconnecting,
      'reconnecting' || 'waiting' => ConnectionStatus.connecting,
      _ => ConnectionStatus.disconnected,
    },
    connectedFor: Duration(
      milliseconds: switch (map['connectedForMillis']) {
        final int millis => millis,
        _ => 0,
      },
    ),
    dnsGuard: switch (map['dnsGuard']) {
      'active' => DnsGuard.active,
      'failed' => DnsGuard.failed,
      _ => DnsGuard.off,
    },
    nameRouting: switch (map['nameRouting']) {
      'active' => NameRoutingState.active,
      'degraded' => NameRoutingState.degraded,
      'failed' when map['routesOwed'] == true => NameRoutingState.retrying,
      'failed' => NameRoutingState.failed,
      _ => NameRoutingState.off,
    },
    // no_local_resolver: names meant to pass the tunnel are asked inside it.
    resolver: switch (map['resolver']) {
      'active' => ResolverState.active,
      'no_local_resolver' => ResolverState.noLocalResolver,
      'failed' => ResolverState.failed,
      _ => ResolverState.off,
    },
    settling: map['settling'] == true,
    killSwitch: switch (map['killSwitch']) {
      'blocking' => KillSwitchState.blocking,
      'tunnel' => KillSwitchState.tunnel,
      'waiting' => KillSwitchState.waiting,
      'failed' => KillSwitchState.failed,
      'orphaned' => KillSwitchState.orphaned,
      'kept' => KillSwitchState.kept,
      'switched_off' => KillSwitchState.switchedOff,
      _ => KillSwitchState.off,
    },
    appBlock: AppBlockState.fromWire(map['appBlock']),
    // The service leaves out a zero, so only the count asked marks a shortfall.
    appBlockShortfall: switch (map['appBlockAsked']) {
      final int asked when asked > 0 => (
        named: switch (map['appBlockNamed']) {
          final int named => named,
          _ => 0,
        },
        asked: asked,
      ),
      _ => null,
    },
    invisibility: switch (map['invisibility']) {
      'active' => InvisibilityState.active,
      'failed' => InvisibilityState.failed,
      _ => InvisibilityState.off,
    },
    killSwitchShortfall: switch (map['killSwitchShortfall']) {
      'boot' => KillSwitchShortfall.bootTime,
      'service' => KillSwitchShortfall.service,
      'outdated' => KillSwitchShortfall.outdated,
      'children' => KillSwitchShortfall.children,
      'driver' => KillSwitchShortfall.driver,
      _ => KillSwitchShortfall.none,
    },
    // Absent is «no answer», or a chain would never start where none reports.
    network: switch (map['network']) {
      'validated' => NetworkReachability.validated,
      'unvalidated' => NetworkReachability.unvalidated,
      'portal' => NetworkReachability.portal,
      _ => NetworkReachability.unknown,
    },
    pauseLeft: switch (map['pauseLeftMillis']) {
      final int millis when millis > 0 => Duration(milliseconds: millis),
      _ => null,
    },
    killSwitchLifted: map['killSwitchLifted'] == true,
    killSwitchTrialLeft: switch (map['killSwitchTrialLeftMillis']) {
      final int millis when millis > 0 => Duration(milliseconds: millis),
      _ => null,
    },
    retryLeft: switch (map['retryLeftMillis']) {
      final int millis when millis > 0 => Duration(milliseconds: millis),
      _ => null,
    },
    retryWait: switch (map['retryWaitMillis']) {
      final int millis when millis > 0 => Duration(milliseconds: millis),
      _ => null,
    },
    networkHeld: map['networkHeld'] == true,
    systemAlwaysOn: switch (map['alwaysOn']) {
      final bool on => on,
      _ => null,
    },
    systemLockdown: switch (map['lockdown']) {
      final bool on => on,
      _ => null,
    },
    downInTrustedNetwork: map['downByRule'] == true,
    downForPortal: map['downForPortal'] == true,
    stopAsked: map['stopAsked'] == true,
    stops: switch (map['stops']) {
      final int stops => stops,
      _ => 0,
    },
    unsaved: switch (map['unsaved']) {
      final List<Object?> names => names.isNotEmpty,
      _ => false,
    },
    unanswered: map['unanswered'] == true,
    starved: map['starved'] == true,
    localNetworksBehind: map['localNetworksBehind'] == true,
    appsBehind: map['appsBehind'] == true,
    currentNetwork: decodeObservedNetwork(map['currentNetwork']),
    proxy: decodeProxySession(map['proxy']),
    foreignTunnels: _foreignTunnels(map['foreignTunnels']),
    unreachableGateways: _routes(map['unreachableGateways']),
    dpiEngine: switch (map['dpiEngine']) {
      'starting' => DpiEngineState.starting,
      'running' => DpiEngineState.running,
      'failed' => DpiEngineState.failed,
      'blocked' => DpiEngineState.blocked,
      'absent' => DpiEngineState.absent,
      'unsupported' => DpiEngineState.unsupported,
      _ => DpiEngineState.off,
    },
    session: _session(map['session']),
    killSwitchPrograms: switch (map['killSwitchPrograms']) {
      final int programs when programs > 0 => programs,
      _ => 0,
    },
    configDigest: switch (map['configDigest']) {
      final String digest when digest.isNotEmpty => digest,
      _ => null,
    },
    appsLetThrough: _appsLetThrough(map['appsLetThrough']),
    entry: switch (map['entry']) {
      final String address => InternetAddress.tryParse(address),
      _ => null,
    },
  );
}

Map<String, DateTime> _appsLetThrough(Object? value) => {
  if (value is Map)
    for (final MapEntry(:key, :value) in value.entries)
      if ((key, value) case (final String app, final int millis))
        app: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
};

RunningSession? _session(Object? value) {
  if (value is! Map) return null;
  String? text(Object? key) => switch (value[key]) {
    final String text when text.isNotEmpty => text,
    _ => null,
  };
  return RunningSession(
    serverId: text('serverId'),
    container: text('container'),
    variant: text('variant'),
    name: text('description'),
    protocol: switch (text('protocol')) {
      final String name => VpnProtocol.fromWireName(name),
      null => null,
    },
    nameIsAddress: value['nameIsAddress'] == true,
    ipv6: enumNamed(Ipv6Mode.values, text('ipv6')),
    resolver: switch (value['resolver']) {
      final Map<Object?, Object?> resolver => (
        address: switch (resolver['address']) {
          final String address when address.isNotEmpty => address,
          _ => null,
        },
        transport: switch (resolver['transport']) {
          final String word => enumNamed(DnsTransport.values, word),
          _ => null,
        },
        systemDns: resolver['systemDns'] == true,
      ),
      _ => null,
    },
    baseServerId: text('baseServerId'),
    baseContainer: text('baseContainer'),
    movedByNetwork: value['movedByNetwork'] == true,
    terms: decodeSessionTerms(value['terms'], serverId: text('serverId')),
  );
}

List<LocalNetworkRoute> _routes(Object? value) => switch (value) {
  final List<Object?> entries => <LocalNetworkRoute>[
    for (final entry in entries)
      if (entry case {
        'network': final String network,
        'gateway': final String gateway,
      })
        LocalNetworkRoute(network: network, gateway: gateway),
  ],
  _ => const <LocalNetworkRoute>[],
};

List<ForeignTunnel> _foreignTunnels(Object? value) => switch (value) {
  final List<Object?> entries => <ForeignTunnel>[
    for (final entry in entries)
      if (entry case {'name': final String name})
        ForeignTunnel(
          name: name,
          description: switch (entry) {
            {'description': final String text} when text.isNotEmpty => text,
            _ => null,
          },
        ),
  ],
  _ => const <ForeignTunnel>[],
};

/// One name per line: the router's binding carries no lists.
List<String> _parseNames(Object? value) {
  if (value is! String || value.isEmpty) return const [];
  return [
    for (final line in value.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

/// A JSON object of package to count, anything else counts nothing.
Map<String, int> _refusedByApp(Object? value) {
  if (value is! String || value.isEmpty) return const {};
  final decoded = decodeJsonObject(value);
  if (decoded == null) return const {};
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      if (value is int) key: value,
  };
}

/// What a stage may be named by: the words the router uses and the marks the
/// client gave its sets. Anything else could be a name and drops the stage.
final RegExp _stageLabel = RegExp(r'^[a-z0-9]{1,32}$');

const Set<String> _shortfalls = {
  'position',
  'records',
  'name',
  'segment',
  'rebuild',
  'socket',
  'unapplied',
};

/// A JSON list of stages, counts that are not counts read as none.
List<DpiStage> _dpiStages(Object? value) {
  if (value is! String || value.isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(value);
  } on FormatException {
    return const [];
  }
  if (decoded is! List<Object?>) return const [];
  int count(Object? value) => value is int && value > 0 ? value : 0;
  return [
    for (final entry in decoded)
      if (entry
          case {
            'engine': final String engine,
            'path': final String path,
            'mark': final String mark,
          }
          when _stageLabel.hasMatch(engine) &&
              _stageLabel.hasMatch(path) &&
              _stageLabel.hasMatch(mark))
        if (DpiStage(
              engine: engine,
              path: path,
              mark: mark,
              decided: count(entry['decided']),
              unopened: count(entry['unopened']),
              treated: count(entry['treated']),
              short: switch (entry['short']) {
                final Map<String, Object?> reasons => {
                  for (final MapEntry(:key, :value) in reasons.entries)
                    if (_shortfalls.contains(key) && count(value) > 0)
                      key: count(value),
                },
                _ => const {},
              },
              answered: count(entry['answered']),
              silent: count(entry['silent']),
              reset: count(entry['reset']),
              frozen: count(entry['frozen']),
              injected: count(entry['injected']),
            )
            case final stage when !stage.isEmpty)
          stage,
  ];
}

TunnelStatistics parseTunnelStatistics(Object? event) {
  final map = event is Map ? event : const <Object?, Object?>{};
  int? counted(Object? value) => value is int ? value : null;
  int bytes(Object? value) => counted(value) ?? 0;
  // Seconds, as UAPI reports them, zero means no handshake yet.
  final handshake = bytes(map['lastHandshakeSeconds']);
  return TunnelStatistics(
    receivedBytes: bytes(map['rxBytes']),
    sentBytes: bytes(map['txBytes']),
    bypassReceivedBytes: bytes(map['bypassRxBytes']),
    bypassSentBytes: bytes(map['bypassTxBytes']),
    selectorReceivedBytes: bytes(map['selectorRxBytes']),
    selectorSentBytes: bytes(map['selectorTxBytes']),
    lastHandshake: handshake <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(handshake * 1000),
    nameSource: switch (map['nameSource']) {
      'resolver' => NameSource.resolver,
      'ignored' => NameSource.ignored,
      'observed' => NameSource.observed,
      'sniffed' => NameSource.sniffed,
      _ => NameSource.unknown,
    },
    slowFlows: bytes(map['slowFlows']),
    unnamedFlows: bytes(map['unnamedFlows']),
    crowdedFlows: bytes(map['crowdedFlows']),
    unsolicitedFlows: bytes(map['unsolicitedFlows']),
    pastTunnelFailures: PastTunnelFailures(
      unopened: bytes(map['unopenedFlows']),
      reset: bytes(map['resetFlows']),
      silent: bytes(map['silentFlows']),
      frozen: bytes(map['frozenFlows']),
      injected: bytes(map['injectedFlows']),
    ),
    hopPort: bytes(map['hopPort']),
    hops: bytes(map['hops']),
    hopReverts: bytes(map['hopReverts']),
    hopRejected: bytes(map['hopRejected']),
    channels: bytes(map['channels']),
    secondChannelMetered: map['secondChannelMetered'] == true,
    primaryChannelSentBytes: bytes(map['primaryChannelSentBytes']),
    primaryChannelReceivedBytes: bytes(map['primaryChannelReceivedBytes']),
    secondChannelSentBytes: bytes(map['secondChannelSentBytes']),
    secondChannelReceivedBytes: bytes(map['secondChannelReceivedBytes']),
    secondChannelFailures: bytes(map['secondChannelFailures']),
    secondChannelLastReceived: switch (bytes(
      map['secondChannelLastReceivedMillis'],
    )) {
      final int millis when millis > 0 => DateTime.fromMillisecondsSinceEpoch(
        millis,
      ),
      _ => null,
    },
    channelRebuilds: bytes(map['channelRebuilds']),
    brokenChannels: bytes(map['brokenChannels']),
    secondChannel: SecondChannelState.fromWire(map['secondChannel']),
    secondChannelHeld: Duration(
      milliseconds: bytes(map['secondChannelHeldMillis']),
    ),
    interfaceMtu: bytes(map['interfaceMtu']),
    interfaceMtuIpv4: bytes(map['interfaceMtuIpv4']),
    interfaceMtuIpv6: bytes(map['interfaceMtuIpv6']),
    soleInterfaceMtu: bytes(map['soleInterfaceMtu']),
    autoBypassNames: _parseNames(map['autoBypassNames']),
    stalledNames: _parseNames(map['stalledNames']),
    coverBytes: bytes(map['coverBytes']),
    coverReach: CoverReach.fromCode(bytes(map['coverAnswering'])),
    postQuantum: PostQuantumState.fromCode(bytes(map['postQuantum'])),
    resolverQueries: bytes(map['resolverQueries']),
    resolverBypassed: bytes(map['resolverBypassed']),
    resolverFailed: bytes(map['resolverFailed']),
    resolverSpare: bytes(map['resolverSpare']),
    resolverServerFailures: counted(map['resolverServerFailures']),
    resolverRefusals: counted(map['resolverRefusals']),
    dpiTreated: bytes(map['dpiTreated']),
    dpiShort: bytes(map['dpiShort']),
    dpiLastShort: switch (map['dpiLastShort']) {
      final String reason => reason,
      _ => '',
    },
    dpiStages: _dpiStages(map['dpiStages']),
    strictSplit: StrictSplitState.fromWire(map['strictSplit']),
    appBlock: AppBlockState.fromWire(map['appBlock']),
    appBlockRefused: _refusedByApp(map['appBlockRefused']),
    strictSplitRefused: bytes(map['strictSplitRefused']),
    sampledAt: switch (bytes(map['sampledAtMillis'])) {
      final int millis when millis > 0 => Duration(milliseconds: millis),
      _ => null,
    },
  );
}
