import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';

/// Two names at most: the system user alone holds a hundred packages.
/// The VPN and the strict guard decide by uid, so one chosen package of a
/// group takes the rest along. An unchosen one says it is not left out.
String sharesNetworkText(
  AppLocalizations l10n,
  List<InstalledApp> others, {
  required bool checked,
  required Set<String> chosen,
}) {
  final deciding = [
    for (final other in others)
      if (chosen.contains(other.packageName)) other.label,
  ];
  if (!checked && deciding.isNotEmpty) {
    return l10n.splitFollowsChosen(deciding.join(', '));
  }
  final names = [for (final app in others.take(2)) app.label].join(', ');
  final rest = others.length - 2;
  return rest > 0
      ? l10n.splitSharesNetworkMore(names, rest)
      : l10n.splitSharesNetwork(names);
}
