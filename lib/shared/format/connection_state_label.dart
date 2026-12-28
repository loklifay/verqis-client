import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';

/// Shared by the home ring, the tray panel and the tray tooltip. A pause and a
/// session carrying nothing back are not tunnel states, so they are not here.
String connectionStateLabel(
  AppLocalizations l10n,
  ConnectionStatus status, {
  ConnectingStage stage = ConnectingStage.initial,
}) => switch (status) {
  ConnectionStatus.connected => l10n.homeStateConnected,
  ConnectionStatus.connecting => switch (stage) {
    ConnectingStage.initial => l10n.homeStateConnecting,
    ConnectingStage.reconnecting => l10n.homeStateReconnecting,
    ConnectingStage.waitingForNetwork => l10n.homeStateWaitingForNetwork,
  },
  ConnectionStatus.disconnecting => l10n.homeStateDisconnecting,
  ConnectionStatus.failed => l10n.homeStateError,
  ConnectionStatus.disconnected => l10n.homeStateDisconnected,
};
