import 'dart:ui';

import '../../data/desktop/desktop_window.dart';
import '../../data/desktop/single_instance.dart';
import '../../data/settings/preference_reader.dart';
import '../../data/settings/session_preferences.dart';
import '../../l10n/app_localizations.dart';
import '../locale_resolution.dart';

/// A second copy hands its start to the running one and leaves, alerting in the
/// language of [preferences] or [system] when a link was not taken.
/// False when the running copy ended and [claimAgain] took its lock.
Future<bool> leaveForRunningCopy(
  DesktopWindow window, {
  String? link,
  required Future<PreferenceReader> Function() preferences,
  required InstanceClaim Function() claimAgain,
  List<Locale>? system,
}) async {
  if (await handOverToRunningCopy(window, link: link)) return true;
  if (claimAgain() is InstanceLockHeld) return false;
  if (link == null) return true;
  final strings = await _strings(preferences, system);
  await window.alert(
    title: strings.appTitle,
    message: strings.launchLinkNotHandedOver,
  );
  return true;
}

/// A copy that cannot tell whether another runs does not start, and says why
/// rather than vanishing.
Future<void> refuseWithoutLock(
  DesktopWindow window, {
  required String? code,
  required Future<PreferenceReader> Function() preferences,
  List<Locale>? system,
}) async {
  final strings = await _strings(preferences, system);
  await window.alert(
    title: strings.appTitle,
    message: strings.launchLockUnavailable(code ?? '?'),
  );
}

Future<AppLocalizations> _strings(
  Future<PreferenceReader> Function() preferences,
  List<Locale>? system,
) async {
  final chosen = storedLanguage(await preferences()).languageCode;
  return loadAppLocalizations(
    resolveAppLocale(
      chosen == null
          ? system ?? PlatformDispatcher.instance.locales
          : [Locale(chosen)],
      AppLocalizations.supportedLocales,
    ),
  );
}
