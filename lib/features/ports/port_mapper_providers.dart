import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/tunnel_subnets.dart';
import '../../data/net/port_mapper_client.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/preference_writes.dart';
import '../../app/theme/theme_providers.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';

part 'port_mapper_providers.g.dart';

const AppLogger _logger = AppLogger('ports');

const String _sessionPortNumbersKey = 'ports.sessionNumbers';

/// Learned from the servers, not chosen: a reset leaves them.
const Set<String> sessionPortPreferenceKeys = <String>{_sessionPortNumbersKey};

/// The mapper at [address] inside the tunnel, or null where a request to it
/// would leave the tunnel. Wired at the composition root only: a widget test
/// that raises a tunnel must not reach out.
typedef PortMapperReach = Future<PortMapper?> Function(String address);

@Riverpod(keepAlive: true)
PortMapperReach? portMapperReach(Ref ref) => null;

/// Long enough to outlive a missed renewal, short enough that a session gone
/// without a word frees the port soon.
const Duration _sessionPortLifetime = Duration(minutes: 3);
const Duration _sessionPortRenewal = Duration(minutes: 1);

/// The server and container of the settled session, for the mapper there.
typedef SessionTarget = ({String serverId, String address});

@Riverpod(keepAlive: true)
SessionTarget? portMapperTarget(Ref ref) {
  if (!ref.watch(sessionSettledProvider)) return null;
  final config = ref.watch(runningTunnelConfigProvider);
  if (config == null) return null;
  final serverId = readString(config, ConfigKeys.sessionServerId);
  final containerName = readString(config, ConfigKeys.sessionContainer);
  if (serverId == null || containerName == null) return null;
  final container = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId)
      ?.tunnelContainerNamed(containerName);
  if (container == null) return null;
  for (final address in serverTunnelAddresses(
    container.protocolConfig,
    declared: container.tunnelSubnets,
  )) {
    if (!address.contains(':')) return (serverId: serverId, address: address);
  }
  return null;
}

@Riverpod(keepAlive: true)
Future<PortMapper?> sessionPortMapper(Ref ref) async {
  final reach = ref.watch(portMapperReachProvider);
  final target = ref.watch(portMapperTargetProvider);
  if (reach == null || target == null) return null;
  return reach(target.address);
}

/// Null where the session's server runs no mapper or says nothing. Kept
/// alive: the settings list asks it whether to offer the screen.
@Riverpod(keepAlive: true)
class PortMapperStatusController extends _$PortMapperStatusController {
  @override
  Future<PortMapperStatus?> build() async {
    final mapper = await ref.watch(sessionPortMapperProvider.future);
    if (mapper == null) return null;
    return switch (await mapper.status()) {
      PortMapperGranted(:final value) => value,
      PortMapperRefused(refusal: PortMapperRefusal.forbidden) =>
        const PortMapperStatus(allowed: false, limit: 0, pool: [], leases: []),
      PortMapperRefused() => null,
    };
  }

  Future<PortMapperRefusal?> open({
    required ForwardedProtocol protocol,
    int? port,
    String name = '',
  }) async {
    final mapper = await ref.read(sessionPortMapperProvider.future);
    if (mapper == null) return PortMapperRefusal.silent;
    final answer = await mapper.open(
      protocol: protocol,
      port: port,
      name: name,
    );
    if (!ref.mounted) return null;
    ref.invalidateSelf();
    return switch (answer) {
      PortMapperGranted() => null,
      PortMapperRefused(:final refusal) => refusal,
    };
  }

  Future<PortMapperRefusal?> close(ForwardedProtocol protocol, int port) async {
    final mapper = await ref.read(sessionPortMapperProvider.future);
    if (mapper == null) return PortMapperRefusal.silent;
    final answer = await mapper.close(protocol, port);
    if (!ref.mounted) return null;
    ref.invalidateSelf();
    return switch (answer) {
      PortMapperGranted() => null,
      PortMapperRefused(:final refusal) => refusal,
    };
  }
}

@Riverpod(keepAlive: true)
class SessionPortEnabled extends _$SessionPortEnabled {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(sessionPortKey) ?? false;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(sessionPortKey, enabled);
  }
}

/// The number the session last held, by server id.
@Riverpod(keepAlive: true)
class SessionPortNumbers extends _$SessionPortNumbers {
  @override
  Map<String, int> build() => _numbersIn(
    ref.watch(sharedPreferencesProvider).getString(_sessionPortNumbersKey),
  );

  /// Numbers of servers gone from the list go with this write.
  Future<void> remember(String serverId, int number) async {
    if (state[serverId] == number) return;
    final servers = ref.read(serversControllerProvider).value?.servers;
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (servers == null || servers.withId(key) != null) key: value,
      serverId: number,
    };
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_sessionPortNumbersKey, jsonEncode(state));
  }

  static Map<String, int> _numbersIn(String? text) {
    if (text == null) return const {};
    try {
      return {
        if (jsonDecode(text) case final Map<String, Object?> stored)
          for (final MapEntry(:key, :value) in stored.entries)
            if (value is int) key: value,
      };
    } on FormatException catch (error) {
      _logger.warning('The ports of the sessions did not read', error);
      return const {};
    }
  }
}

/// Like Proton's: while on, the session holds one port of the pool for both
/// transports and renews it. The same number is asked for again on the same
/// server, so a program configured with it keeps working.
@Riverpod(keepAlive: true)
class SessionPort extends _$SessionPort {
  Timer? _renewal;

  @override
  PortLease? build() {
    ref.onDispose(() => _renewal?.cancel());
    _renewal?.cancel();
    if (!ref.watch(sessionPortEnabledProvider)) return null;
    final target = ref.watch(portMapperTargetProvider);
    if (target == null) return null;
    final mapper = ref.watch(sessionPortMapperProvider).value;
    if (mapper == null) return null;

    unawaited(_take(mapper, target.serverId));
    _renewal = Timer.periodic(
      _sessionPortRenewal,
      (_) => unawaited(_take(mapper, target.serverId)),
    );
    return null;
  }

  Future<void> _take(PortMapper mapper, String serverId) async {
    final last = ref.read(sessionPortNumbersProvider)[serverId];
    var answer = await _open(mapper, last);
    if (last != null &&
        answer is PortMapperRefused<List<PortLease>> &&
        const {
          PortMapperRefusal.taken,
          PortMapperRefusal.outsidePool,
        }.contains(answer.refusal)) {
      answer = await _open(mapper, null);
    }
    if (!ref.mounted) return;
    switch (answer) {
      case PortMapperGranted(value: [final PortLease lease, ...]):
        state = lease;
        await ref
            .read(sessionPortNumbersProvider.notifier)
            .remember(serverId, lease.external);
      case PortMapperGranted() || PortMapperRefused():
        state = null;
    }
  }

  Future<PortMapperAnswer<List<PortLease>>> _open(
    PortMapper mapper,
    int? port,
  ) => mapper.open(
    protocol: ForwardedProtocol.both,
    port: port,
    lifetime: _sessionPortLifetime,
  );
}
