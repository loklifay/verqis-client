import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/config/awg_generator.dart';
import '../../data/config/xray_flavour.dart';
import '../../data/install/second_entrance.dart';
import '../../data/install/server_mover.dart';
import '../../data/ssh/access_key.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../settings/privacy_providers.dart';
import 'servers_providers.dart';

PrivacyCategory? serverSubtitlePrivacy(Server server) =>
    server.isLocalSession ? null : PrivacyCategory.addresses;

extension ServerNamePrivacyOf on WidgetRef {
  /// [server]'s name category, watching its group alone.
  PrivacyCategory? serverNamePrivacyOf(Server server) => serverNamePrivacy(
    server,
    group: watch(
      serversControllerProvider.select(
        (state) => state.value?.catalog.groupOf(server.id),
      ),
    ),
  );
}

String serverTitle(Server server, AppLocalizations l10n) =>
    server.isLocalSession
    ? l10n.commonAlphaOf(l10n.localSessionName)
    : server.name;

/// The protocol the server is reached with: the one the tunnel rides, by its
/// entrance when a fallback raised another than the chosen, else the chosen.
String protocolInUse(
  Server server,
  AppLocalizations l10n, {
  required String? carried,
}) {
  final chosen = server.defaultContainer;
  final ridden = carried == null || carried == chosen?.containerName
      ? null
      : server.tunnelContainerNamed(carried);
  return ridden == null
      ? protocolLabel(chosen, l10n)
      : entranceLabel(server, ridden, l10n);
}

/// Null for the session with no server. A server that cannot connect says why
/// in place of its address. The address is returned apart, since only it is private.
({String label, String? address})? serverSubtitle(
  Server server,
  AppLocalizations l10n, {
  required String? carried,
}) {
  if (server.isLocalSession) return null;

  final container = server.defaultContainer;
  if (container == null) {
    return (label: l10n.serverStateNoProtocol, address: null);
  }

  final protocol = protocolInUse(server, l10n, carried: carried);
  final state = readinessLabel(container, l10n);

  if (state != null) return (label: '$protocol · $state', address: null);
  return (
    label: protocol,
    address: server.hostName.isEmpty ? null : server.hostName,
  );
}

/// Null when the server is ready, so the caller can fall back to the address.
String? readinessLabel(ContainerConfig container, AppLocalizations l10n) =>
    switch (container.readiness) {
      ContainerReadiness.needsInstall => l10n.serverStateNeedsInstall,
      ContainerReadiness.unsupportedProtocol => l10n.serverStateUnsupported,
      ContainerReadiness.ready || ContainerReadiness.service => null,
    };

/// XRay by what carries it, the engine alone where the document says nothing.
/// [full] names every part, the AmneziaWG version too, where there is room.
String protocolLabel(
  ContainerConfig? container,
  AppLocalizations l10n, {
  bool full = false,
}) => switch (container?.protocolConfig) {
  XrayProtocolConfig(:final clientConfig?) => _withCandidates(
    xrayFlavourOf(clientConfig.nativeConfig, short: !full) ??
        protocolName(container?.container?.protocol, l10n),
    xrayOtherCandidates(clientConfig.nativeConfig),
    l10n,
  ),
  final AwgProtocolConfig config when full => switch (awgVersionOfConfig(
    config,
  )) {
    final version? => l10n.serverProtocolVersioned(
      protocolName(container?.container?.protocol, l10n),
      version.wireName,
    ),
    null => protocolName(container?.container?.protocol, l10n),
  },
  _ => protocolName(container?.container?.protocol, l10n),
};

/// The protocol in a word, as a chip holds it: «AWG», «VLESS +2».
/// [protocolDetail] tells the rest.
String protocolTag(ContainerConfig? container, AppLocalizations l10n) =>
    switch (container?.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => switch ((
        xrayProtocolTagOf(clientConfig.nativeConfig) ??
            protocolName(container?.container?.protocol, l10n),
        xrayOtherCandidates(clientConfig.nativeConfig),
      )) {
        (final tag, 0) => tag,
        (final tag, final others) => l10n.serverProtocolTagMore(tag, others),
      },
      _ => switch (container?.container?.protocol) {
        VpnProtocol.awg => l10n.serverProtocolAwgTag,
        VpnProtocol.wireGuard => l10n.serverProtocolWireGuardTag,
        final protocol => protocolName(protocol, l10n),
      },
    };

/// What the chip of [container] opens to: the protocol named in full, then
/// the entrance's role and the balancer's size where they apply.
({String title, List<String> lines}) protocolDetail(
  Server server,
  ContainerConfig container,
  AppLocalizations l10n,
) {
  final native = switch (container.protocolConfig) {
    XrayProtocolConfig(:final clientConfig?) => clientConfig.nativeConfig,
    _ => null,
  };
  final title = native == null
      ? protocolLabel(container, l10n, full: true)
      : xrayFlavourOf(native) ??
            protocolName(container.container?.protocol, l10n);
  final others = native == null ? 0 : xrayOtherCandidates(native);
  final twoDoors =
      container.container?.protocol == VpnProtocol.awg &&
      awgEntrancesOf(server).length >= 2;
  return (
    title: title,
    lines: [
      if (twoDoors)
        container.container == DockerContainer.awgAlt
            ? l10n.serverEntranceSpare
            : l10n.serverEntrancePrimary,
      if (others > 0) l10n.serverProtocolBalanced(others + 1),
    ],
  );
}

String _withCandidates(String label, int others, AppLocalizations l10n) =>
    others == 0 ? label : '$label · ${l10n.serverMoreCandidates(others)}';

/// Told apart by role. The docker name is never shown: it would leak past the
/// streamer mode.
String entranceLabel(
  Server server,
  ContainerConfig container,
  AppLocalizations l10n,
) {
  final protocol = protocolLabel(container, l10n);
  if (container.container?.protocol != VpnProtocol.awg) return protocol;
  if (awgEntrancesOf(server).length < 2) return protocol;
  return container.container == DockerContainer.awgAlt
      ? '$protocol · ${l10n.serverEntranceSpare}'
      : '$protocol · ${l10n.serverEntrancePrimary}';
}

/// The heading over what belongs to one entrance: its engine, and the role where
/// two run the same one.
String entranceHeading(
  Server server,
  ContainerConfig container,
  AppLocalizations l10n,
) => container.container?.protocol == VpnProtocol.awg
    ? entranceLabel(server, container, l10n)
    : protocolName(container.container?.protocol, l10n);

/// [entranceHeading] under the title of a page about one entrance. Null where the
/// server has no other to take it for.
String? entranceSubtitle(
  Server server,
  ContainerConfig container,
  AppLocalizations l10n,
) => server.tunnelContainers.length < 2
    ? null
    : entranceHeading(server, container, l10n);

String entranceName(XrayEntrance entrance, AppLocalizations l10n) =>
    switch (entrance) {
      XrayEntrance.main => l10n.xrayEntranceMain,
      XrayEntrance.masque => l10n.serverProtocolMasque,
      XrayEntrance.xdrive => l10n.serverProtocolXdrive,
    };

String protocolName(VpnProtocol? protocol, AppLocalizations l10n) =>
    switch (protocol) {
      VpnProtocol.awg => l10n.serverProtocolAwg,
      VpnProtocol.wireGuard => l10n.serverProtocolWireGuard,
      VpnProtocol.xray || VpnProtocol.ssXray => l10n.serverProtocolXray,
      VpnProtocol.ikev2 => l10n.serverProtocolIkev2,
      VpnProtocol.openVpn => l10n.serverProtocolOpenVpn,
      VpnProtocol.local => l10n.localSessionName,
      null => l10n.serverProtocolUnknown,
    };

String accessStateLabel(ServerAccessKeyState state, AppLocalizations l10n) =>
    switch (state) {
      ServerAccessKeyState.issued => l10n.serverAccessStateIssued,
      ServerAccessKeyState.pasted => l10n.serverAccessStateForeign,
      ServerAccessKeyState.password => l10n.serverAccessStatePassword,
    };

String migrationStageLabel(AppLocalizations l10n, MigrationStage stage) =>
    switch (stage) {
      MigrationStage.reading => l10n.serverMoveStageReading,
      MigrationStage.installing => l10n.serverMoveStageInstalling,
      MigrationStage.restoring => l10n.serverMoveStageRestoring,
      MigrationStage.checking => l10n.serverMoveStageChecking,
      MigrationStage.rollingBack => l10n.serverMoveStageRollingBack,
      MigrationStage.retiring => l10n.serverMoveStageRetiring,
    };
