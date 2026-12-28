import '../../l10n/app_localizations.dart';

/// Minutes below an hour, hours below a day, days above it. Nothing finer, so
/// the row does not change every second.
String agoLabel(AppLocalizations l10n, Duration ago) {
  if (ago.inHours < 1) {
    return l10n.momentMinutesAgo(ago.inMinutes < 1 ? 1 : ago.inMinutes);
  }
  return ago.inDays < 1
      ? l10n.momentHoursAgo(ago.inHours)
      : l10n.momentDaysAgo(ago.inDays);
}
