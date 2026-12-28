import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/traffic/dns_transport_effect.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/resolver_check.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../home/connection_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'dns_transport_labels.dart';
import 'proxy_providers.dart';
import 'settings_profiles_providers.dart';

part 'dns_pair_providers.g.dart';

const AppLogger _logger = AppLogger('dns');

/// The two fields as typed. [judged] shows what is wrong with them, from the
/// first attempt to save or check until the next edit.
typedef TypedResolverPair = ({String primary, String secondary, bool judged});

/// Null until a field or a preset departs from the stored pair. It lives with
/// the screen and belongs to one profile's own section.
@riverpod
class ResolverPairDraft extends _$ResolverPairDraft {
  @override
  TypedResolverPair? build() {
    ref.watch(
      editedSettingsProfileProvider.select(
        (profile) => (profile?.id, profile?.owns(ProfileSection.dns)),
      ),
    );
    return null;
  }

  void type({required String primary, required String secondary}) =>
      state = (primary: primary, secondary: secondary, judged: false);

  void judge() {
    if (state case (:final primary, :final secondary, judged: _)) {
      state = (primary: primary, secondary: secondary, judged: true);
    }
  }

  void drop() => state = null;
}

/// A pair typed and not stored.
@immutable
final class PendingResolverPair {
  const PendingResolverPair({
    required this.primary,
    required this.secondary,
    required this.primaryInvalid,
    required this.secondaryInvalid,
    required this.addresses,
    required this.transport,
    required this.acting,
  });

  /// Null for an empty field, which leaves the place to the app's default.
  final String? primary;
  final String? secondary;

  final bool primaryInvalid;
  final bool secondaryInvalid;

  /// What a session on a server with no DNS of its own would ask, in its order.
  /// Empty while a field is not an address.
  final List<String> addresses;

  /// As that session would carry the questions, not as chosen.
  final DnsTransport transport;

  /// What a session on the active server would ask, null where none is chosen,
  /// empty where the network's resolvers answer in place of any pair.
  final List<String>? acting;

  bool get valid => !primaryInvalid && !secondaryInvalid;
}

@riverpod
PendingResolverPair? pendingResolverPair(Ref ref) {
  final typed = ref.watch(resolverPairDraftProvider);
  final policy = ref.watch(editedTrafficPolicyProvider);
  if (typed == null || policy == null) return null;
  final primary = _addressOf(typed.primary);
  final secondary = _addressOf(typed.secondary);
  final primaryInvalid = primary == null && typed.primary.trim().isNotEmpty;
  final secondaryInvalid =
      secondary == null && typed.secondary.trim().isNotEmpty;
  final valid = !primaryInvalid && !secondaryInvalid;
  if (valid &&
      primary == policy.primaryDns &&
      secondary == policy.secondaryDns) {
    return null;
  }

  final drafted = valid
      ? policy.copyWith(resolvers: (primary: primary, secondary: secondary))
      : policy;
  final server = ref.watch(activeServerProvider);
  final protocol = ref.watch(activeProtocolProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  return PendingResolverPair(
    primary: primary,
    secondary: secondary,
    primaryInvalid: primaryInvalid,
    secondaryInvalid: secondaryInvalid,
    addresses: valid ? {...resolversOf(null, drafted)}.toList() : const [],
    transport: effectiveDnsTransport(
      null,
      drafted,
      protocol: protocol,
      onDesktop: onDesktop,
    ),
    acting: switch (server) {
      null => null,
      _
          when systemDnsActs(
            policy.systemDns,
            onDesktop: onDesktop,
            protocol: protocol,
          ) =>
        const [],
      final server => {...resolversOf(server, drafted)}.toList(),
    },
  );
}

String? _addressOf(String typed) => normalizeCidr(typed)?.split('/').first;

/// The phone's router speaks no QUIC, and neither does an older service.
@riverpod
bool quicPairChecked(Ref ref) =>
    ref.watch(onDesktopHostProvider) &&
    serviceCan(ref, (client) => client.checksQuic);

/// What the live session said of a pair, and of which network and server.
@immutable
final class ResolverPairReading {
  const ResolverPairReading({
    required this.asked,
    this.answers = const {},
    this.serverId,
    this.network,
  });

  final List<String> asked;

  /// Null for an address the session could not ask.
  final Map<String, ResolverCheck?> answers;

  final String? serverId;
  final NetworkTransport? network;

  bool get running => answers.length < asked.length;

  /// The one being asked.
  String? get asking => running ? asked[answers.length] : null;

  List<String> get silent => [
    for (final MapEntry(:key, :value) in answers.entries)
      if (value != null && !value.answers) key,
  ];

  int get answering => [
    for (final check in answers.values)
      if (check?.answers ?? false) check,
  ].length;

  ResolverPairReading _with(String address, ResolverCheck? check) =>
      ResolverPairReading(
        asked: asked,
        answers: {...answers, address: check},
        serverId: serverId,
        network: network,
      );
}

/// Asks resolvers through the live session. A reading goes with the session and
/// the network it was taken on.
mixin _ResolverAsking
    on AnyNotifier<ResolverPairReading?, ResolverPairReading?> {
  _PairRun? _run;

  /// Called from `build`, which starts over on another session or network.
  void _forgetWithTheGround() {
    _run = null;
    ref
      ..watch(
        connectionStateControllerProvider.select(
          (status) => status == ConnectionStatus.connected,
        ),
      )
      ..watch(
        runningSessionControllerProvider.select(
          (session) => (session?.serverId, session?.container),
        ),
      )
      ..watch(
        serviceNetworkControllerProvider.select(
          (network) => network?.fingerprint,
        ),
      )
      ..listen(
        networkReachabilityControllerProvider,
        (_, _) => unawaited(_dropOnAnotherNetwork()),
      );
    // Android names its network only when asked.
    final lifecycle = AppLifecycleListener(
      onShow: () => unawaited(_dropOnAnotherNetwork()),
    );
    ref.onDispose(lifecycle.dispose);
  }

  /// One address after the other, as together they would queue in the same
  /// tunnel.
  Future<void> _ask(List<String> addresses, DnsTransport transport) async {
    if (addresses.isEmpty || (state?.running ?? false)) return;
    final run = _PairRun();
    _run = null;
    ref.onDispose(run.end);
    final channel = ref.read(tunnelChannelProvider);
    final running = ref.read(runningSessionControllerProvider);
    state = ResolverPairReading(asked: addresses, serverId: running?.serverId);

    final network = await freshNetworkFingerprint(ref);
    if (run.over) return;
    run.network = network;
    _run = run;
    var reading = ResolverPairReading(
      asked: addresses,
      serverId: running?.serverId,
      network: network?.transport,
    );
    state = reading;
    for (final address in addresses) {
      ResolverCheck? check;
      try {
        check = await channel.checkResolver(
          address,
          transport,
          until: run.ended,
        );
      } on AppFailure catch (failure) {
        _logger.debug('A resolver was not checked: $failure');
      }
      if (run.over) return;
      state = reading = reading._with(address, check);
    }
    await _dropOnAnotherNetwork();
  }

  Future<void> _dropOnAnotherNetwork() async {
    final run = _run;
    if (run == null) return;
    final now = await freshNetworkFingerprint(ref);
    if (run.over || now == run.network) return;
    run.end();
    _run = null;
    state = null;
  }
}

/// Checks the pending pair. The reading goes with the pair and the transport
/// too.
@riverpod
class ResolverPairCheck extends _$ResolverPairCheck with _ResolverAsking {
  @override
  ResolverPairReading? build() {
    ref.watch(
      pendingResolverPairProvider.select(
        (pair) => (pair?.addresses.join(' '), pair?.transport),
      ),
    );
    _forgetWithTheGround();
    return null;
  }

  Future<void> check() async {
    final pair = ref.read(pendingResolverPairProvider);
    if (pair != null) await _ask(pair.addresses, pair.transport);
  }
}

/// The resolvers a session would ask, tried under a transport not chosen.
/// [unfit] says why the session would not carry it.
typedef TransportTrial = ({List<String> addresses, DnsTransportEffect? unfit});

@riverpod
TransportTrial transportTrial(Ref ref, DnsTransport transport) {
  final policy = (ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty)
      .copyWith(dnsTransport: transport);
  final server = ref.watch(activeServerProvider);
  final addresses = {...resolversOf(server, policy)}.toList();
  final protocol = ref.watch(activeProtocolProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  final effect = dnsTransportEffect(
    policy,
    primaryResolver: addresses.first,
    protocol: protocol,
    onDesktop: onDesktop,
    viaProxy: ref.watch(activeProxyProfileProvider).enabled,
  );
  return (
    addresses: addresses,
    unfit: switch (effect) {
      DnsTransportEffect.off =>
        systemDnsActs(
              policy.systemDns,
              onDesktop: onDesktop,
              protocol: protocol,
            )
            ? DnsTransportEffect.systemDns
            : null,
      _ => dnsTransportActs(effect) ? null : effect,
    },
  );
}

@riverpod
class TransportCheck extends _$TransportCheck with _ResolverAsking {
  @override
  ResolverPairReading? build(DnsTransport transport) {
    ref.watch(
      transportTrialProvider(transport)
          .select((trial) => (trial.addresses.join(' '), trial.unfit)),
    );
    _forgetWithTheGround();
    return null;
  }

  Future<void> check() async {
    final (:addresses, :unfit) = ref.read(transportTrialProvider(transport));
    if (unfit == null) await _ask(addresses, transport);
  }
}

final class _PairRun {
  final Completer<void> _gone = Completer<void>();
  NetworkFingerprint? network;

  bool get over => _gone.isCompleted;

  Future<void> get ended => _gone.future;

  void end() {
    if (!over) _gone.complete();
  }
}
