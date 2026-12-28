import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/ip/local_networks.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/install/amnezia_dns_upstream.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/ssh/script_registry.dart';
import '../../data/ssh/script_vars.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/public_resolvers.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';

part 'dns_providers.g.dart';

const AppLogger _logger = AppLogger('dns');

/// [health] and [silentUpstream] are null while the probes still run.
/// [silentUpstream]'s value is null where the resolvers were not asked one by
/// one.
typedef AmneziaDnsReading = ({
  Result<AmneziaDnsForwarding> forwarding,
  Result<DnsHealth>? health,
  Result<Set<UpstreamResolver>?>? silentUpstream,
  Result<RefusedZoneList> refusedZones,
  Result<bool> outdatedImage,
});

/// Asked each time the screen opens, in one SSH session, as fail2ban counts
/// every refused login. A failing part carries its own failure.
@riverpod
Stream<AmneziaDnsReading> amneziaDnsReading(Ref ref, String serverId) async* {
  final server = ref
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  if (server == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }
  final session = await openServerSession(ref, server);
  try {
    final forwarding = await _part(() => readAmneziaDnsForwarding(session));
    final AmneziaDnsReading files = (
      forwarding: forwarding,
      health: null,
      silentUpstream: null,
      refusedZones: await _part(() => readRefusedZones(session)),
      outdatedImage: await _part(() => isAmneziaDnsImageOutdated(session)),
    );
    yield files;
    final health = await _part(() => probeAmneziaDns(session));
    yield (
      forwarding: files.forwarding,
      health: health,
      silentUpstream: await _part(
        () async => switch (forwarding) {
          Success(
            value: (
              upstream: final UpstreamZone zone,
              recursive: false,
              file: _,
              ipv6: _,
            ),
          ) =>
            silentUpstream(session, zone),
          _ => null,
        },
      ),
      refusedZones: files.refusedZones,
      outdatedImage: files.outdatedImage,
    );
  } finally {
    await session.close();
  }
}

Future<Result<T>> _part<T>(Future<T> Function() read) async {
  try {
    return Result.success(await read());
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  }
}

@riverpod
class DnsController extends _$DnsController {
  @override
  void build() {}

  /// Writes the refusal list into the container and restarts it, over
  /// [replacing] alone: a list changed elsewhere since is read again instead.
  Future<Result<void>> applyRefusedZones(
    String serverId,
    List<String> names, {
    required String replacing,
  }) => _writeOnServer(
    serverId,
    (session) =>
        writeRefusedZones(session: session, names: names, replacing: replacing),
  );

  /// Rewrites the root forward-zone over [replacing] alone and restarts the
  /// resolver.
  Future<Result<void>> setAmneziaDnsRecursion(
    String serverId, {
    required bool recursive,
    required String replacing,
  }) => _writeOnServer(
    serverId,
    (session) => writeAmneziaDnsRecursion(
      session: session,
      recursive: recursive,
      replacing: replacing,
    ),
  );

  /// False where [replacing] recursed. The screen reads it again either way,
  /// and the health with it. A set that does not answer the server is
  /// written only [unchecked].
  Future<Result<bool>> setAmneziaDnsUpstream(
    String serverId,
    List<UpstreamResolver> resolvers, {
    required String replacing,
    bool unchecked = false,
  }) async {
    var applied = false;
    final written = await _writeOnServer(
      serverId,
      (session) async => applied = await writeAmneziaDnsUpstream(
        session: session,
        resolvers: resolvers,
        replacing: replacing,
        unchecked: unchecked,
      ),
    );
    return switch (written) {
      Success() => Result.success(applied),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// Builds the image again over the running resolver, which keeps answering
  /// until the swap. The settings live in the data volume and stay.
  Future<Result<void>> rebuildAmneziaDnsImage(String serverId) => keepingAlive(
    ref,
    () async {
      final server = _server(serverId);
      if (server == null) {
        return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
      }
      const scripts = ScriptRegistry();
      const folder = ServiceContainer.amneziaDns;
      final dockerfile = await scripts.forFolder(
        ContainerScript.dockerfile,
        folder.scriptFolder,
      );
      final runContainer = replaceVars(
        await scripts.forFolder(
          ContainerScript.runContainer,
          folder.scriptFolder,
        ),
        baseVarsFor(hostName: server.hostName, containerName: folder.wireName),
      );
      return _writeOnServer(
        serverId,
        (session) => rebuildAmneziaDnsImageOn(
          session: session,
          dockerfile: dockerfile,
          runContainer: runContainer,
        ),
      );
    },
  );

  /// Kept alive for the whole write, as the screens only read the notifier. A
  /// file changed elsewhere is read again as well as one written.
  Future<Result<void>> _writeOnServer(
    String serverId,
    Future<void> Function(SshSession session) write,
  ) async {
    final server = _server(serverId);
    if (server?.credentials == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final held = ref.keepAlive();
    try {
      await withServerSession(ref, server!, write);
      ref.invalidate(amneziaDnsReadingProvider(serverId));
      return const Result.success(null);
    } on AppFailure catch (failure) {
      if (failure case ServerFailure(
        reason: ServerFailureReason.changedElsewhere,
      )) {
        ref.invalidate(amneziaDnsReadingProvider(serverId));
      }
      return Result.failure(failure);
    } finally {
      held.close();
    }
  }

  /// Switches the resolver on everywhere and records it on [serverId], where a
  /// scan of another screen may have found it first. Takes the server id: the
  /// installing screen's server is not always the active one.
  Future<Result<void>> useAmneziaDnsOf(String serverId) async {
    final server = _server(serverId);
    if (server == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final held = ref.keepAlive();
    try {
      final switched = await ref
          .read(trafficPolicyControllerProvider.notifier)
          .setUseAmneziaDns(enabled: true);
      if (switched case Failure()) return switched;
      final recorded = withAmneziaDnsService(server);
      if (identical(recorded, server)) return switched;
      return await ref
          .read(serversControllerProvider.notifier)
          .replace(recorded);
    } finally {
      held.close();
    }
  }

  /// Clears resolvers a connection key wrote onto the server record: otherwise
  /// they beat the settings field for the life of the server.
  Future<Result<void>> clearServerResolver(String serverId) async {
    final server = _server(serverId);
    if (server == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    return ref
        .read(serversControllerProvider.notifier)
        .replace(
          server.copyWith(clearPrimaryDns: true, clearSecondaryDns: true),
        );
  }

  Server? _server(String serverId) =>
      ref.read(serversControllerProvider).value?.servers.withId(serverId);
}

/// Who answers names now. [session] is null with none running and for one whose
/// resolver is unknown. [apart] while the settings would raise the next session
/// otherwise, a session of unknown resolver included.
typedef ResolverInUse = ({bool running, SessionResolver? session, bool apart});

@riverpod
ResolverInUse resolverInUse(Ref ref) {
  final live = ref.watch(liveSessionConfigProvider);
  final session = switch (live) {
    NoLiveSession() => null,
    LiveSessionRead(:final config) => sessionResolverOf(config),
    LiveSessionUnread() => reportedResolverOf(
      ref.watch(runningSessionControllerProvider),
    ),
  };
  final running = live is! NoLiveSession;
  return (
    running: running,
    session: session,
    apart:
        running &&
        switch (ref.watch(activeTunnelConfigProvider)) {
          Success(:final value) => sessionResolverOf(value) != session,
          _ => true,
        },
  );
}

/// How long each of [publicResolvers] and [ownResolverOf] took to answer
/// through the live tunnel, by primary address, null for one that kept quiet.
/// An address with no entry was not asked.
sealed class ResolverTimings {
  const ResolverTimings();
}

final class _TimingsUnasked extends ResolverTimings {
  const _TimingsUnasked();
}

final class TimingsRunning extends ResolverTimings {
  const TimingsRunning();
}

/// No session to ask through, or an engine that cannot. Says nothing about the
/// resolvers.
final class TimingsUnavailable extends ResolverTimings {
  const TimingsUnavailable();
}

final class TimingsMeasured extends ResolverTimings {
  const TimingsMeasured(this.byAddress);

  final Map<String, Duration?> byAddress;
}

final Stopwatch _monotonic = Stopwatch()..start();

/// The clock a resolver is timed by, held still by tests.
@Riverpod(keepAlive: true)
Duration Function() resolverClock(Ref ref) =>
    () => _monotonic.elapsed;

@riverpod
class ResolverTimingsController extends _$ResolverTimingsController {
  /// Times of another path say nothing of this one, so a session that ends or
  /// moves to another entrance takes them along.
  @override
  ResolverTimings build() {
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
      );
    return const _TimingsUnasked();
  }

  /// One after another, as together they would queue in the same tunnel.
  Future<void> measure() async {
    if (state is TimingsRunning) return;
    state = const TimingsRunning();
    // A rebuild replaces it, which ends the series.
    final session = ref;
    final channel = ref.read(tunnelChannelProvider);
    final clock = ref.read(resolverClockProvider);
    final times = <String, Duration?>{};
    final own = switch (ref.read(editedTrafficPolicyProvider)) {
      final policy? => ownResolverOf(policy),
      null => null,
    };
    for (final address in [
      for (final resolver in publicResolvers) resolver.primary,
      ?own,
    ]) {
      final started = clock();
      final bool? answered;
      try {
        answered = await channel.probeResolver(address);
      } on AppFailure catch (failure) {
        _logger.failure('A resolver was not timed', failure);
        if (session.mounted) state = const TimingsUnavailable();
        return;
      }
      if (!session.mounted) return;
      if (answered == null) {
        state = const TimingsUnavailable();
        return;
      }
      times[address] = answered ? clock() - started : null;
    }
    state = TimingsMeasured(times);
  }
}

/// The primary set here that no preset carries, null for a local one too, which
/// the tunnel does not reach.
String? ownResolverOf(TrafficPolicy policy) {
  final primary = policy.primaryDns;
  if (primary == null) return null;
  if (publicResolvers.any((resolver) => resolver.primary == primary)) {
    return null;
  }
  final address = InternetAddress.tryParse(primary);
  if (address == null || isLocalAddress(address)) return null;
  return primary;
}
