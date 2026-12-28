import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/ids.dart';
import '../../core/text/punycode.dart';
import '../protocol/protocol_config.dart';
import '../protocol/vpn_protocol.dart';
import '../service/service_container.dart';
import '../traffic/key_bound_rules.dart';
import '../traffic/managed_rules.dart';
import 'access_limit.dart';
import 'fallback_scope.dart';
import 'knock.dart';
import 'multihop.dart';
import 'obfuscation_handover.dart';
import '../icons/chosen_icon.dart';
import 'server_patch.dart';
import 'traffic_cover.dart';

/// The Amnezia config format has no server id, so an import gets one.
String newServerId() => newLocalId();

@immutable
final class ServerCredentials {
  const ServerCredentials({
    required this.userName,
    required this.secretData,
    this.port = 22,
    this.jumpHost,
  });

  final String userName;
  final String secretData;
  final int port;

  /// Null for a machine reached directly.
  final SshJumpHost? jumpHost;

  ServerCredentials copyWith({
    String? userName,
    String? secretData,
    int? port,
    SshJumpHost? jumpHost,
    bool clearJumpHost = false,
  }) => ServerCredentials(
    userName: userName ?? this.userName,
    secretData: secretData ?? this.secretData,
    port: port ?? this.port,
    jumpHost: clearJumpHost ? null : (jumpHost ?? this.jumpHost),
  );

  @override
  bool operator ==(Object other) =>
      other is ServerCredentials &&
      other.userName == userName &&
      other.secretData == secretData &&
      other.port == port &&
      other.jumpHost == jumpHost;

  @override
  int get hashCode => Object.hash(userName, secretData, port, jumpHost);
}

/// One hop, the way `ssh -J` does it: the session runs inside a channel opened
/// on the bastion.
@immutable
final class SshJumpHost {
  const SshJumpHost({required this.hostName, required this.credentials});

  final String hostName;
  final ServerCredentials credentials;

  @override
  bool operator ==(Object other) =>
      other is SshJumpHost &&
      other.hostName == hostName &&
      other.credentials == credentials;

  @override
  int get hashCode => Object.hash(hostName, credentials);
}

enum ContainerReadiness {
  ready,

  /// An admin config with no client half, the setup wizard generates it.
  needsInstall,

  unsupportedProtocol,

  /// Not a tunnel at all, so not a kind of unsupported.
  service,
}

/// [containerName] is kept as it arrived so an unknown container survives
/// storage and export.
@immutable
final class ContainerConfig {
  const ContainerConfig({
    required this.containerName,
    required this.protocolConfig,
    this.patches = const {},
    this.keyBoundRules = KeyBoundRules.empty,
    this.issuedRules = KeyBoundRules.empty,
    this.keyLimit,
    this.cover = TrafficCover.off,
    this.multihopExit,
    this.clientEntry,
    this.middleHops = const [],
    this.spareEntry,
    this.tunnelSubnets = const [],
    this.managedRules,
    this.obfuscationSource,
    this.secondObfuscation,
  });

  final String containerName;
  final ProtocolConfig protocolConfig;

  /// Rules that arrived inside this config, laid over the device policy while it
  /// is in use.
  final KeyBoundRules keyBoundRules;

  /// Rules attached to the next access issued from this container: what will be
  /// sent, where [keyBoundRules] is what was received.
  final KeyBoundRules issuedRules;

  /// The server enforces it, so this device only reports it.
  final AccessLimit? keyLimit;

  /// Per container, as cover needs something inside the tunnel to answer an
  /// echo.
  final TrafficCover cover;

  /// XRay only: the WireGuard family keeps the pair in its patch settings.
  /// Local state, stripped on export like the patches.
  final MultihopExit? multihopExit;

  /// The first hop this container's session runs inside. Local state, kept
  /// through a subscription update and stripped on export.
  final ClientEntry? clientEntry;

  /// The servers between [clientEntry] and this one, in the order they are
  /// reached. Local state like it, and none of it stands without it.
  final List<ClientEntry> middleHops;

  /// The first hop tried when [clientEntry] is silent, never in place of none.
  /// Local state like it.
  final ClientEntry? spareEntry;

  /// Declared by hand for a config that arrived without its server's subnet.
  /// A family named here is not guessed.
  final List<String> tunnelSubnets;

  /// The mark of a key whose server keeps a rule set for it. Travels.
  final ManagedRulesSource? managedRules;

  /// The mark of a key whose container answers the next obfuscation set
  /// before it is switched. Travels.
  final ObfuscationSource? obfuscationSource;

  /// Local state: the fallback tries it when the set in [protocolConfig] gets
  /// no handshake.
  final SecondObfuscation? secondObfuscation;

  /// Presence is the flag. Per container because «IPv6» means something
  /// different to each container on one machine.
  final Map<ServerPatchId, Map<String, Object?>> patches;

  /// Every server a session goes through before this one, the first first.
  List<ClientEntry> get hopsBefore => switch (clientEntry) {
    null => const [],
    final entry => [entry, ...middleHops],
  };

  /// This container with its session going through [hops], a spare entry kept
  /// while there is one to stand in for.
  ContainerConfig goingThrough(List<ClientEntry> hops) => copyWith(
    clientEntry: hops.firstOrNull,
    clearClientEntry: hops.isEmpty,
    middleHops: hops.skip(1).toList(),
    clearSpareEntry:
        hops.isEmpty || hops.any((hop) => hop.serverId == spareEntry?.serverId),
  );

  /// This container entered through [spareEntry]. Null without a second entry.
  ContainerConfig? get throughSpareEntry {
    final spare = spareEntry;
    if (spare == null ||
        clientEntry == null ||
        hopsBefore.any((hop) => hop.serverId == spare.serverId)) {
      return null;
    }
    return copyWith(clientEntry: spare);
  }

  bool hasPatch(ServerPatchId id) => patches.containsKey(id);

  Map<String, Object?> settingsOfPatch(ServerPatchId id) =>
      patches[id] ?? const {};

  /// The name is the container's identity, so it is not copyable.
  /// [clearMultihopExit] exists because a null cannot mean «no exit».
  ContainerConfig copyWith({
    ProtocolConfig? protocolConfig,
    Map<ServerPatchId, Map<String, Object?>>? patches,
    KeyBoundRules? keyBoundRules,
    KeyBoundRules? issuedRules,
    AccessLimit? keyLimit,
    TrafficCover? cover,
    MultihopExit? multihopExit,
    bool clearMultihopExit = false,
    ClientEntry? clientEntry,
    bool clearClientEntry = false,
    List<ClientEntry>? middleHops,
    ClientEntry? spareEntry,
    bool clearSpareEntry = false,
    List<String>? tunnelSubnets,
    ManagedRulesSource? managedRules,
    bool clearManagedRules = false,
    ObfuscationSource? obfuscationSource,
    SecondObfuscation? secondObfuscation,
    bool clearSecondObfuscation = false,
  }) => ContainerConfig(
    containerName: containerName,
    protocolConfig: protocolConfig ?? this.protocolConfig,
    patches: patches ?? this.patches,
    keyBoundRules: keyBoundRules ?? this.keyBoundRules,
    issuedRules: issuedRules ?? this.issuedRules,
    keyLimit: keyLimit ?? this.keyLimit,
    cover: cover ?? this.cover,
    multihopExit: clearMultihopExit ? null : multihopExit ?? this.multihopExit,
    clientEntry: clearClientEntry ? null : clientEntry ?? this.clientEntry,
    middleHops: middleHops ?? this.middleHops,
    spareEntry: clearSpareEntry ? null : spareEntry ?? this.spareEntry,
    tunnelSubnets: tunnelSubnets ?? this.tunnelSubnets,
    managedRules: clearManagedRules ? null : managedRules ?? this.managedRules,
    obfuscationSource: obfuscationSource ?? this.obfuscationSource,
    secondObfuscation: clearSecondObfuscation
        ? null
        : secondObfuscation ?? this.secondObfuscation,
  );

  /// Replaces what it kept before, as idempotent as applying on the server.
  ContainerConfig withPatch(
    ServerPatchId id, [
    Map<String, Object?> settings = const {},
  ]) => copyWith(patches: {...patches, id: settings});

  ContainerConfig withoutPatch(ServerPatchId id) => copyWith(
    patches: {
      for (final entry in patches.entries)
        if (entry.key != id) entry.key: entry.value,
    },
  );

  DockerContainer? get container => DockerContainer.fromWireName(containerName);

  /// Services and tunnels share one list because the original's config does.
  ServiceContainer? get service => ServiceContainer.fromWireName(containerName);

  /// A service has no client half to split off.
  Map<String, Object?> get serviceSettings => protocolConfig.server;

  ContainerReadiness get readiness {
    if (service != null) return ContainerReadiness.service;
    final protocol = container?.protocol;
    if (protocol == null || !protocol.isSupportedByTunnel) {
      return ContainerReadiness.unsupportedProtocol;
    }
    return protocolConfig.isConnectable
        ? ContainerReadiness.ready
        : ContainerReadiness.needsInstall;
  }

  bool get isConnectable => readiness == ContainerReadiness.ready;
}

@immutable
final class Server {
  const Server({
    required this.id,
    required this.name,
    required this.hostName,
    required this.containers,
    this.defaultContainerName,
    this.credentials,
    this.dns1,
    this.dns2,
    this.icon,
    this.accessKey,
    this.publicHost,
    this.hidden = false,
    this.knock = ServerKnock.none,
    this.fallbackScope = FallbackScope.standard,
    this.namesOnDeviceUntil,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String hostName;
  final List<ContainerConfig> containers;
  final String? defaultContainerName;
  final ServerCredentials? credentials;
  final String? dns1;
  final String? dns2;

  /// Null means never chosen.
  final ChosenIcon? icon;

  /// The whole `authorized_keys` line, or null when none was put there: it proves
  /// the key is ours and is the string to delete when revoking it.
  final String? accessKey;

  /// Null while keys carry [hostName]. Lets a server installed by address move
  /// without reissuing every key. Nothing checks where the name points.
  final String? publicHost;

  /// Hidden from the quick picker only, the server in use stays on screen.
  final bool hidden;

  /// The agreement arrives separately from the config and is never exported.
  final ServerKnock knock;

  final FallbackScope fallbackScope;

  /// Until then an XRay session resolves destination names on the device and
  /// hands the server addresses: its exit was seen to stall on names alone.
  final DateTime? namesOnDeviceUntil;

  final Map<String, Object?> raw;

  /// Its flag icon, else the flag its name starts with.
  String? get country => switch (icon) {
    FlagIcon(:final countryCode) => countryCode,
    _ => flagOfName(name)?.countryCode,
  };

  bool namesOnDeviceAt(DateTime now) =>
      namesOnDeviceUntil?.isAfter(now) ?? false;

  /// A machine of one's own has them before any protocol, a Premium country
  /// only once it is connected.
  bool get hasSettings => credentials != null || containers.isNotEmpty;

  /// Services share the list because the original's config keeps one array.
  List<ContainerConfig> get tunnelContainers => [
    for (final container in containers)
      if (container.service == null) container,
  ];

  List<ContainerConfig> get serviceContainers => [
    for (final container in containers)
      if (container.service != null) container,
  ];

  ContainerConfig? get defaultContainer {
    final tunnels = tunnelContainers;
    for (final container in tunnels) {
      if (container.containerName == defaultContainerName) return container;
    }
    return tunnels.firstOrNull;
  }

  /// Whether [containerName] is the way in chosen, as null always is.
  bool entersBy(String? containerName) =>
      containerName == null || containerName == defaultContainer?.containerName;

  /// Null when a remembered choice outlives what it named. A choice remembered
  /// under a container's older name still finds it.
  ContainerConfig? tunnelContainerNamed(String name) {
    final current = DockerContainer.currentWireName(name);
    for (final container in tunnelContainers) {
      if (container.containerName == current) return container;
    }
    return null;
  }

  /// Keeps the server's identity. A same-named container is replaced, and the
  /// one just installed becomes the default.
  Server withContainers(
    List<ContainerConfig> installed, {
    required String defaultContainerName,
  }) => copyWith(
    containers: [
      for (final existing in containers)
        if (!installed.any(
          (entry) => entry.containerName == existing.containerName,
        ))
          existing,
      ...installed,
    ],
    defaultContainerName: defaultContainerName,
  );

  /// Leaves the default container alone.
  Server withContainer(ContainerConfig container) => copyWith(
    containers: [
      for (final existing in containers)
        if (existing.containerName == container.containerName)
          container
        else
          existing,
    ],
  );

  /// A name that is no tunnel here changes nothing: a service is never the
  /// default container.
  Server withDefaultContainer(String containerName) =>
      tunnelContainerNamed(containerName) == null
      ? this
      : copyWith(defaultContainerName: containerName);

  /// For a server left without a tunnel.
  Server withoutDefaultContainer() => copyWith(clearDefaultContainer: true);

  /// A service is never the default container.
  Server withService(ContainerConfig service) => copyWith(
    containers: [
      for (final existing in containers)
        if (existing.containerName != service.containerName) existing,
      service,
    ],
  );

  /// Removing the default falls back to whatever tunnel is left.
  Server withoutContainer(String containerName) => copyWith(
    containers: [
      for (final existing in containers)
        if (existing.containerName != containerName) existing,
    ],
  );

  /// Keeps the identity, credentials and host key: clearing is almost always the
  /// first half of reinstalling.
  Server withoutContainers() => copyWith(containers: const []);

  /// Keeps everything else, or the accesses already given out would be dead. The
  /// key put on the old machine is not on the new one.
  Server movedTo({
    required String hostName,
    required ServerCredentials credentials,
  }) => copyWith(
    hostName: hostName,
    credentials: credentials,
    clearAccessKey: true,
  );

  /// This device dials elsewhere. With SSH the machine keeps the address its
  /// session opens unless [machineMoved]. A name that was only the old address
  /// follows the new one wherever the record moves.
  Server withConnectionEndpoint({
    required String hostName,
    required List<ContainerConfig> containers,
    bool machineMoved = false,
  }) {
    final moves = credentials == null || machineMoved;
    return copyWith(
      name: moves && name == this.hostName ? hostName : name,
      hostName: moves ? hostName : this.hostName,
      containers: containers,
    );
  }

  /// An imported file edited in place: the endpoint and resolvers come from the
  /// new text, everything set in the app stays. A name that was only the old
  /// address follows the new one.
  Server withEditedFile({
    required String hostName,
    required ContainerConfig container,
    required String? dns1,
    required String? dns2,
  }) => withContainer(container).copyWith(
    name: name == this.hostName ? hostName : name,
    hostName: hostName,
    dns1: dns1,
    dns2: dns2,
    clearPrimaryDns: dns1 == null,
    clearSecondaryDns: dns2 == null,
  );

  /// The one place that carries the fields over. A null keeps the field, so
  /// emptying one takes its flag. [withDefaultContainer] checks the name first.
  Server copyWith({
    String? name,
    String? hostName,
    List<ContainerConfig>? containers,
    String? defaultContainerName,
    ServerCredentials? credentials,
    String? dns1,
    String? dns2,
    ChosenIcon? icon,
    String? accessKey,
    String? publicHost,
    bool? hidden,
    ServerKnock? knock,
    FallbackScope? fallbackScope,
    DateTime? namesOnDeviceUntil,
    bool clearDefaultContainer = false,
    bool clearPrimaryDns = false,
    bool clearSecondaryDns = false,
    bool clearAccessKey = false,
    bool clearPublicHost = false,
    bool clearNamesOnDevice = false,
  }) => Server(
    id: id,
    name: name ?? this.name,
    hostName: hostName ?? this.hostName,
    containers: containers ?? this.containers,
    defaultContainerName: clearDefaultContainer
        ? null
        : defaultContainerName ?? this.defaultContainerName,
    credentials: credentials ?? this.credentials,
    dns1: clearPrimaryDns ? null : dns1 ?? this.dns1,
    dns2: clearSecondaryDns ? null : dns2 ?? this.dns2,
    icon: icon ?? this.icon,
    accessKey: clearAccessKey ? null : accessKey ?? this.accessKey,
    publicHost: clearPublicHost ? null : publicHost ?? this.publicHost,
    hidden: hidden ?? this.hidden,
    knock: knock ?? this.knock,
    fallbackScope: fallbackScope ?? this.fallbackScope,
    namesOnDeviceUntil: clearNamesOnDevice
        ? null
        : namesOnDeviceUntil ?? this.namesOnDeviceUntil,
    raw: raw,
  );
}

/// Null for neither a name nor an address. Stored in punycode, a dotless name
/// is refused because a key handed out with it does not travel.
String? normalizePublicHost(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (InternetAddress.tryParse(trimmed) != null) return trimmed;
  final name = toAsciiDomain(trimmed);
  return name != null && name.contains('.') ? name : null;
}

extension ServersById on Iterable<Server> {
  /// A screen reached by a link can outlive the record it was opened for.
  Server? withId(String? id) {
    if (id == null) return null;
    for (final server in this) {
      if (server.id == id) return server;
    }
    return null;
  }

  /// [withId] for each of [ids] in their order, an unknown one left out.
  List<Server> withIds(Iterable<String> ids) {
    final servers = byId();
    return [for (final id in ids) ?servers[id]];
  }

  /// [withId] for many lookups over one list.
  Map<String, Server> byId() {
    final found = <String, Server>{};
    for (final server in this) {
      found.putIfAbsent(server.id, () => server);
    }
    return found;
  }
}
