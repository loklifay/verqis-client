import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';

/// English where the system names no supported language, as `C` and `POSIX`
/// do on Linux: Flutter's own fallback is the first supported locale.
Locale resolveAppLocale(List<Locale>? preferred, Iterable<Locale> supported) {
  final languages = {for (final locale in supported) locale.languageCode};
  final named =
      preferred?.any((locale) => languages.contains(locale.languageCode)) ??
      false;
  if (!named) return const Locale('en');
  return basicLocaleListResolution(preferred, supported);
}

/// What the window speaks, for words made where no context is. A null [chosen]
/// is the device language.
Locale appLocaleOf(String? chosen) => resolveAppLocale(
  chosen == null ? PlatformDispatcher.instance.locales : [Locale(chosen)],
  AppLocalizations.supportedLocales,
);
