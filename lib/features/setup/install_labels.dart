import '../../data/install/install_foreground.dart';
import '../../data/install/install_step.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../l10n/app_localizations.dart';
import '../servers/server_labels.dart';
import '../services/service_labels.dart';

String installTargetName(InstallTarget target, AppLocalizations l10n) =>
    switch (target) {
      ProtocolInstall(:final container) => protocolName(
        container.protocol,
        l10n,
      ),
      ServiceInstall(:final service) => serviceName(service, l10n),
      ServerAdoption() => l10n.setupAddingTarget,
    };

/// Built where the language is known: nothing below the widgets localizes.
InstallNotice installNoticeFor(InstallTarget target, AppLocalizations l10n) =>
    InstallNotice(
      title: installTargetName(target, l10n),
      running: l10n.installOngoing,
      failed: l10n.installFailedTitle,
    );

/// Exhaustive per protocol: one with nothing of its own gets no line, since a
/// borrowed one reads as an answer.
String? protocolPitch(VpnProtocol protocol, AppLocalizations l10n) =>
    switch (protocol) {
      VpnProtocol.awg => l10n.setupProtocolAwgMessage,
      VpnProtocol.wireGuard => l10n.setupProtocolWireGuardMessage,
      VpnProtocol.xray => l10n.setupProtocolXrayMessage,
      VpnProtocol.ssXray ||
      VpnProtocol.ikev2 ||
      VpnProtocol.openVpn ||
      VpnProtocol.local => null,
    };
