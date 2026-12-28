import '../../domain/connection/ipv6_mode.dart';
import '../../l10n/app_localizations.dart';
import '../home/connection_providers.dart';

/// Why the session runs another mode than the one chosen, or the next
/// connection's where it differs. Null where the session runs what was chosen.
String? ipv6InEffectNote(
  AppLocalizations l10n,
  Ipv6Mode chosen,
  Ipv6InEffect inEffect,
) {
  final label = ipv6StateLabel(l10n, inEffect.mode);
  if (inEffect.unread) return l10n.connectionIpv6InEffectUnread(label);
  if (inEffect.next case final next?) {
    return l10n.connectionIpv6InEffectPending(
      label,
      ipv6StateLabel(l10n, next),
    );
  }
  if (inEffect.ownRoutes) return l10n.connectionIpv6InEffectOwnRoutes(label);
  if (inEffect.mode == chosen) return null;
  // No mode but the one chosen carries the family, save for want of IPv4.
  if (inEffect.mode == Ipv6Mode.tunnel) {
    return l10n.connectionIpv6InEffectOnlyAddress(label);
  }
  return inEffect.onXray
      ? l10n.connectionIpv6InEffectXray(label)
      : l10n.connectionIpv6InEffectNoAddress(label);
}

/// The mode as a state: «blocked», not «block».
String ipv6StateLabel(AppLocalizations l10n, Ipv6Mode mode) => switch (mode) {
  Ipv6Mode.tunnel => l10n.connectionIpv6Tunnel,
  Ipv6Mode.bypass => l10n.connectionIpv6Bypass,
  Ipv6Mode.block => l10n.connectionIpv6Blocked,
};
