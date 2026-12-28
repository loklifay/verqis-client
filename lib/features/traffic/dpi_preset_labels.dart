import '../../data/traffic/dpi_presets.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';

String dpiPresetTitle(DpiPreset preset, AppLocalizations l10n) =>
    switch (preset) {
      DpiPreset.name => l10n.dpiPresetName,
      DpiPreset.records => l10n.dpiPresetRecords,
      DpiPreset.disorder => l10n.dpiPresetDisorder,
      DpiPreset.fake => l10n.dpiPresetFake,
      DpiPreset.everything => l10n.dpiPresetEverything,
    };

/// winws2 and nfqws2 have no TLS records, so a set loses them there.
String dpiPresetNote(
  DpiPreset preset,
  AppLocalizations l10n, {
  required bool onDesktop,
}) => switch (preset) {
  DpiPreset.name => l10n.dpiPresetNameNote,
  DpiPreset.records when onDesktop => l10n.dpiPresetRecordsDesktopNote,
  DpiPreset.records => l10n.dpiPresetRecordsNote,
  DpiPreset.disorder => l10n.dpiPresetDisorderNote,
  DpiPreset.fake => l10n.dpiPresetFakeNote,
  DpiPreset.everything => l10n.dpiPresetEverythingNote,
};

/// What the ready sets are told apart by before one is chosen.
String? dpiPresetCaption(DpiPreset preset, AppLocalizations l10n) =>
    switch (preset) {
      DpiPreset.name => l10n.dpiPresetNameCaption,
      DpiPreset.fake || DpiPreset.everything => l10n.dpiPresetFakesCaption,
      DpiPreset.records || DpiPreset.disorder => null,
    };

/// A ready set by its name, anything else by what it does.
String dpiStrategyLabel(DpiStrategy strategy, AppLocalizations l10n) {
  if (strategy.isEmpty) return l10n.dpiPresetOff;
  if (DpiPreset.of(strategy) case final DpiPreset preset) {
    return dpiPresetTitle(preset, l10n);
  }
  // The decoy hop limit is named: two candidates differ in nothing else.
  return [
    strategy.tls.split.join(' + '),
    if (strategy.tls.records.isNotEmpty)
      'records ${strategy.tls.records.join(' + ')}',
    if (strategy.tls.disorder) 'disorder',
    if (strategy.tls.outOfBand) 'oob',
    if (strategy.tls.outOfBandData) 'disoob',
    if (strategy.tls.tlsMinor != 0) 'tlsminor',
    if (strategy.tls.fake) _dpiFakeLabel(strategy.tls),
  ].where((part) => part.isNotEmpty).join(', ');
}

/// The hop limit and the name are named: candidates differ in nothing else.
String _dpiFakeLabel(DpiStream stream) => [
  'fake',
  if (stream.fakeHops > 0) '${stream.fakeHops}',
  if (stream.fakeRepeats > 0) '×${stream.fakeRepeats + 1}',
  if (stream.fakeName.isNotEmpty && stream.fakeName != whitelistedFakeName)
    stream.fakeName,
].join(' ');
