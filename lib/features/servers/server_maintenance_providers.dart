import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/container_scan.dart';
import '../../data/install/host_tuning.dart';
import '../../data/install/install_foreground.dart';
import '../../data/install/install_output.dart';
import '../../data/install/protocol_dependents.dart';
import '../../data/install/server_maintenance.dart';
import '../../data/install/server_packages.dart';
import '../../data/install/xray_own_site.dart';
import '../../data/install/xray_server_apply.dart';
import '../../data/install/xray_site_check.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/ssh/container_runtime.dart';
import '../../data/ssh/host_checks.dart';
import '../../data/ssh/script_registry.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../networks/trusted_networks_providers.dart';
import '../share/share_providers.dart';
import 'autotune_providers.dart';
import 'servers_providers.dart';

part 'server_maintenance_providers.g.dart';

/// Runs whenever a session is open anyway, so a container installed elsewhere
/// does not stay invisible.
@Riverpod(keepAlive: true)
class ServerScanController extends _$ServerScanController {
  @override
  Future<void> build() async {}

  /// Once per server per run, otherwise every card visit is an SSH login.
  final Set<String> _scanned = <String>{};

  Future<Result<void>> rescan(Server server, {bool force = true}) async {
    if (server.credentials == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    if (!force && !_scanned.add(server.id)) {
      return const Success<void>(null);
    }
    _scanned.add(server.id);
    state = const AsyncLoading();
    try {
      final (
        updated,
        dnsBlocked,
        deadSite,
        ownSite,
        host,
      ) = await withServerSession(ref, server, (session) async {
        final scan = await scanServer(session);
        final system = await session.hostSystem();
        final xray = scan.containers.any(
          (found) => found.container == DockerContainer.xray,
        );
        return (
          await foldScanIntoServer(
            session: session,
            server: server,
            scan: scan,
          ),
          xray &&
              scan.hasAmneziaDns &&
              await xrayBlocksAmneziaDns(session, DockerContainer.xray),
          xray ? await deadRealitySite(session, DockerContainer.xray) : null,
          xray ? await readXrayOwnSite(session, DockerContainer.xray) : null,
          (
            system: system,
            kind: system == HostSystem.freeBsd
                ? HostKind.packageManaged
                : await hostKindOf(session),
          ),
        );
      });
      ref
          .read(xrayDnsBlockControllerProvider.notifier)
          .note(server.id, blocked: dnsBlocked);
      ref
          .read(xrayDeadSiteControllerProvider.notifier)
          .note(server.id, deadSite);
      ref.read(serverHostControllerProvider.notifier).note(server.id, host);
      ref.read(xrayOwnSiteControllerProvider.notifier).note(server.id, ownSite);
      state = const AsyncData(null);
      return await ref
          .read(serversControllerProvider.notifier)
          .replace(updated);
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    }
  }
}

typedef ServerHost = ({HostSystem system, HostKind kind});

/// What each server's machine runs, as this run's scans found it: an action
/// the machine cannot take is hidden once known, and refused before then.
@Riverpod(keepAlive: true)
class ServerHostController extends _$ServerHostController {
  @override
  Map<String, ServerHost> build() => const <String, ServerHost>{};

  void note(String serverId, ServerHost host) {
    if (state[serverId] == host) return;
    state = {...state, serverId: host};
  }
}

/// Servers whose XRay drops queries to AmneziaDNS, as this run's scans found
/// them: a fact about the machine at that moment, so never stored.
@Riverpod(keepAlive: true)
class XrayDnsBlockController extends _$XrayDnsBlockController {
  @override
  Set<String> build() => const <String>{};

  void note(String serverId, {required bool blocked}) {
    if (blocked == state.contains(serverId)) return;
    state = blocked
        ? {...state, serverId}
        : {
            for (final id in state)
              if (id != serverId) id,
          };
  }

  Future<Result<void>> fix(Server server) async {
    try {
      await withServerSession(
        ref,
        server,
        (session) => allowAmneziaDnsOn(session, DockerContainer.xray),
      );
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
    note(server.id, blocked: false);
    return const Success<void>(null);
  }
}

/// The REALITY sites this run's scans found dead, by server: like
/// [XrayDnsBlockController], never stored.
@Riverpod(keepAlive: true)
class XrayDeadSiteController extends _$XrayDeadSiteController {
  @override
  Map<String, String> build() => const <String, String>{};

  void note(String serverId, String? site) {
    if (state[serverId] == site) return;
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (key != serverId) key: value,
      serverId: ?site,
    };
  }
}

/// What stands behind REALITY on servers with a site of their own, as this
/// run found or left it: like [XrayDnsBlockController], never stored.
@Riverpod(keepAlive: true)
class XrayOwnSiteController extends _$XrayOwnSiteController {
  @override
  Map<String, XrayOwnSiteState> build() => const <String, XrayOwnSiteState>{};

  void note(String serverId, XrayOwnSiteState? site) {
    if (state[serverId] == site) return;
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (key != serverId) key: value,
      serverId: ?site,
    };
  }

  Future<Result<void>> publish(Server server, List<XrayOwnSiteFile> files) =>
      _on(
        server,
        (session) => publishXrayOwnSite(session, DockerContainer.xray, files),
      );

  Future<Result<void>> clearPages(Server server) =>
      _on(server, (session) async {
        await removeXrayOwnSitePages(session, DockerContainer.xray);
        return readXrayOwnSite(session, DockerContainer.xray);
      });

  Future<Result<void>> _on(
    Server server,
    Future<XrayOwnSiteState> Function(SshSession session) act,
  ) async {
    try {
      note(server.id, await withServerSession(ref, server, act));
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
    return const Success<void>(null);
  }
}

/// All are refused while a tunnel is up.
@riverpod
class ServerMaintenanceController extends _$ServerMaintenanceController {
  @override
  Future<void> build() async {}

  Future<Result<void>> reboot(Server server) =>
      _run(server, (session) => rebootServer(session));

  /// False when the machine took the files but refused part of the hook.
  Future<Result<bool>> applyTuning(Server server) async {
    var hookApplied = false;
    final result = await _run(server, (session) async {
      hookApplied = await applyHostTuning(session);
    });
    return switch (result) {
      Success() => Result.success(hookApplied),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// Holds the process in the foreground on Android: a channel cut halfway can
  /// leave the package manager with half its packages configured.
  Future<Result<RebootNeed>> updatePackages(
    Server server, {
    required InstallNotice notice,
    required InstallOutput output,
  }) async {
    final held = ref.keepAlive();
    final foreground = ref.read(installForegroundProvider);
    await foreground.show(
      title: notice.title,
      text: notice.running,
      step: 0,
      steps: 0,
    );
    var need = RebootNeed.unknown;
    Result<void> result = const Result.failure(
      ServerFailure(ServerFailureReason.packagesUpdateFailed),
    );
    try {
      result = await _run(server, (session) async {
        need = await updateServerPackages(session, onOutput: output.add);
      });
    } finally {
      held.close();
      await switch (result) {
        Success() => foreground.stop(),
        Failure() => foreground.failed(
          title: notice.title,
          text: notice.failed,
        ),
      };
    }
    return switch (result) {
      Success() => Result.success(need),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// Also takes the key off the machine, so the stored key is dropped and only
  /// the address and account remain.
  Future<Result<void>> clear(Server server) => keepingAlive(ref, () async {
    var withoutKey = false;
    final result = await _run(server, (session) async {
      withoutKey = await clearServer(
        session: session,
        scripts: const ScriptRegistry(),
        server: server,
      );
    });
    if (result case Failure()) return result;

    final cleared = server.withoutContainers();
    return ref
        .read(serversControllerProvider.notifier)
        .replace(
          withoutKey
              ? cleared.copyWith(
                  credentials: server.credentials?.copyWith(secretData: ''),
                  clearAccessKey: true,
                )
              : cleared,
        );
  });

  Future<Result<void>> _run(
    Server server,
    Future<void> Function(SshSession session) action,
  ) => keepingAlive(ref, () async {
    state = const AsyncLoading();
    try {
      await withServerSession(ref, server, action);
      state = const AsyncData(null);
      return const Success<void>(null);
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    }
  });
}

/// What keeps [container] on its server, as this device's records stand.
@riverpod
List<ProtocolDependent> protocolDependents(
  Ref ref,
  String serverId,
  String containerName,
) {
  final servers = ref.watch(serversControllerProvider).value?.servers;
  final server = servers?.withId(serverId);
  final container = server?.tunnelContainerNamed(containerName);
  if (servers == null || server == null || container == null) return const [];
  return dependentsOf(
    server: server,
    container: container,
    servers: servers,
    networkRules: ref.watch(networkServersControllerProvider).value ?? const [],
  );
}

/// Any protocol, the last one too. Also forgets the issued client halves,
/// pending accesses and tuning journal of that container.
@riverpod
class ProtocolRemovalController extends _$ProtocolRemovalController {
  @override
  Future<void> build() async {}

  Future<Result<void>> remove(Server server, ContainerConfig container) async {
    final held = ref.keepAlive();
    state = const AsyncLoading();
    try {
      final dependents = dependentsOf(
        server: server,
        container: container,
        servers: (await ref.read(serversControllerProvider.future)).servers,
        networkRules: await ref.read(networkServersControllerProvider.future),
      );
      if (dependents.isNotEmpty) {
        state = const AsyncData(null);
        return const Result.failure(
          ServerFailure(ServerFailureReason.protocolInUse),
        );
      }
      final updated = await withServerSession(
        ref,
        server,
        (session) => removeProtocol(
          session: session,
          scripts: const ScriptRegistry(),
          server: server,
          container: container,
        ),
      );
      final saved = await ref
          .read(serversControllerProvider.notifier)
          .replace(updated);
      await _forget(server.id, container.containerName);
      state = const AsyncData(null);
      return saved;
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    } finally {
      held.close();
    }
  }

  Future<void> _forget(String serverId, String containerName) async {
    await ref
        .read(issuedConfigsControllerProvider.notifier)
        .clear(serverId, containerName);
    await ref
        .read(staleAccessesControllerProvider.notifier)
        .clear(serverId, containerName);
    await ref
        .read(tuningJournalControllerProvider.notifier)
        .clear(serverId, containerName);
  }
}

@riverpod
class ServiceRemovalController extends _$ServiceRemovalController {
  @override
  Future<void> build() async {}

  Future<Result<void>> remove(Server server, ServiceContainer service) =>
      keepingAlive(ref, () async {
        state = const AsyncLoading();
        try {
          final updated = await withServerSession(
            ref,
            server,
            (session) => removeService(
              session: session,
              scripts: const ScriptRegistry(),
              server: server,
              service: service,
            ),
          );
          state = const AsyncData(null);
          return await ref
              .read(serversControllerProvider.notifier)
              .replace(updated);
        } on AppFailure catch (failure) {
          state = const AsyncData(null);
          return Result.failure(failure);
        }
      });
}
