import '../../domain/connection/live_answer.dart';
import '../../l10n/app_localizations.dart';

/// Null for a reason that says nothing a person could act on.
String? liveWaitLabel(LiveWait wait, AppLocalizations l10n) => switch (wait) {
  LiveWait.rulesSwitch => l10n.liveWaitRulesSwitch,
  LiveWait.appMode => l10n.liveWaitAppMode,
  LiveWait.nameRefusal => l10n.liveWaitNameRefusal,
  LiveWait.resolver => l10n.liveWaitResolver,
  LiveWait.localNetwork => l10n.liveWaitLocalNetwork,
  LiveWait.dns => l10n.liveWaitDns,
  LiveWait.ipv6 => l10n.liveWaitIpv6,
  LiveWait.engine => l10n.liveWaitEngine,
  LiveWait.server => l10n.liveWaitServer,
  LiveWait.other => null,
};
