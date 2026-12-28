import '../../core/units.dart';
import '../../domain/server/access_limit.dart';
import '../../l10n/app_localizations.dart';

export '../../core/units.dart' show bytesInGigabyte, kbitsInMbit;

/// The scale is [scaleVolume]'s, this only picks the word.
String formatVolume(AppLocalizations l10n, int bytes) {
  final scaled = scaleVolume(bytes);
  return switch (scaled.unit) {
    VolumeUnit.gigabytes => l10n.unitGigabytes(scaled.value),
    VolumeUnit.megabytes => l10n.unitMegabytes(scaled.value),
    VolumeUnit.kilobytes => l10n.unitKilobytes(scaled.value),
  };
}

String formatRate(AppLocalizations l10n, int kbits) =>
    l10n.unitMbitPerSecond(_number(kbits / kbitsInMbit));

/// One line, for places that only report the limit.
String describeAccessLimit(AppLocalizations l10n, AccessLimit limit) => [
  if (limit.quotaBytes case final int quota)
    switch (limit.period) {
      QuotaPeriod.month => l10n.clientsQuotaPerMonth(formatVolume(l10n, quota)),
      QuotaPeriod.day => l10n.clientsQuotaPerDay(formatVolume(l10n, quota)),
    },
  if (limit.rateKbits case final int rate) formatRate(l10n, rate),
].join(' · ');

String _number(double value) =>
    value.toStringAsFixed(value < 10 && value != value.roundToDouble() ? 1 : 0);
