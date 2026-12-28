import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/share/lan_key_receiver.dart';
import '../../l10n/app_localizations.dart';

const String lanPageAsset = 'assets/lan_import/page.html';

/// What the phone's page shows: the device's language, both of its palettes,
/// and the mode it is in now, which the page starts in.
final class LanPageContent {
  const LanPageContent({
    required this.l10n,
    required this.language,
    required this.rightToLeft,
    required this.light,
    required this.dark,
    required this.mode,
  });

  final AppLocalizations l10n;
  final String language;
  final bool rightToLeft;
  final AppColors light;
  final AppColors dark;
  final ThemeMode mode;
}

/// Leaves [LanPage.nonceMark] for the receiver. A name the template does not
/// carry is caught by the test.
LanPage lanPageOf(String template, LanPageContent content) {
  final l10n = content.l10n;
  const escape = HtmlEscape();
  final values = <String, String>{
    'lang': escape.convert(content.language),
    'dir': content.rightToLeft ? 'rtl' : 'ltr',
    'theme': switch (content.mode) {
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
    },
    'light': _cssVariables(content.light),
    'dark': _cssVariables(content.dark),
    'lightBackground': _css(content.light.background),
    'darkBackground': _css(content.dark.background),
    for (final (name, text) in [
      ('title', l10n.lanPageTitle),
      ('lead', l10n.lanPageLead),
      ('key', l10n.lanPageKey),
      ('or', l10n.lanPageOr),
      ('choose', l10n.lanPageChoose),
      ('clear', l10n.lanPageClear),
      ('send', l10n.lanPageSend),
      ('privacy', l10n.lanPagePrivacy),
      ('theme_label', l10n.appearanceTheme),
      ('theme_system', l10n.appearanceThemeSystem),
      ('theme_light', l10n.appearanceThemeLight),
      ('theme_dark', l10n.appearanceThemeDark),
    ])
      name: escape.convert(text),
    // A `</script>` inside a string would end the script early.
    'strings': jsonEncode({
      'send': l10n.lanPageSend,
      'sending': l10n.lanPageSending,
      'empty': l10n.lanPageEmpty,
      'unreachable': l10n.lanPageUnreachable,
    }).replaceAll('<', r'<'),
  };
  final html = template.replaceAllMapped(
    RegExp(r'\{\{(\w+)\}\}'),
    (match) => match[0] == LanPage.nonceMark
        ? LanPage.nonceMark
        : values[match[1]] ?? (throw ArgumentError('No value for ${match[0]}')),
  );
  return LanPage(
    html: html,
    sent: l10n.lanPageSent,
    rejected: l10n.lanPageRejected,
    unreachable: l10n.lanPageUnreachable,
  );
}

String _cssVariables(AppColors colors) => [
  for (final (name, color) in [
    ('bg', colors.background),
    ('surface', colors.surface),
    ('raised', colors.surfaceRaised),
    ('sunken', colors.surfaceSunken),
    ('text', colors.textPrimary),
    ('text2', colors.textSecondary),
    ('muted', colors.textMuted),
    ('accent', colors.accent),
    ('on-accent', colors.onAccent),
    ('accent-text', colors.accentText),
    ('danger', colors.danger),
    ('success', colors.success),
  ])
    '--$name: ${_css(color)};',
].join(' ');

String _css(Color color) {
  final argb = color.toARGB32();
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  final alpha = argb >>> 24;
  return alpha == 0xFF
      ? '#$rgb'
      : '#$rgb${alpha.toRadixString(16).padLeft(2, '0')}';
}
