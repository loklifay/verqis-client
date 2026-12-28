import '../../l10n/app_localizations.dart';

const int _kilobyte = 1024;
const int _megabyte = _kilobyte * 1024;
const int _gigabyte = _megabyte * 1024;

String formatByteRate(int bytesPerSecond, AppLocalizations l10n) {
  if (bytesPerSecond < _kilobyte) {
    return l10n.unitBytesPerSecond('$bytesPerSecond');
  }
  if (bytesPerSecond < _megabyte) {
    return l10n.unitKilobytesPerSecond(_scaled(bytesPerSecond, _kilobyte));
  }
  if (bytesPerSecond < _gigabyte) {
    return l10n.unitMegabytesPerSecond(_scaled(bytesPerSecond, _megabyte));
  }
  return l10n.unitGigabytesPerSecond(_scaled(bytesPerSecond, _gigabyte));
}

String formatByteAmount(int bytes, AppLocalizations l10n) {
  if (bytes < _kilobyte) return l10n.unitBytes('$bytes');
  if (bytes < _megabyte) return l10n.unitKilobytes(_scaled(bytes, _kilobyte));
  if (bytes < _gigabyte) return l10n.unitMegabytes(_scaled(bytes, _megabyte));
  return l10n.unitGigabytes(_scaled(bytes, _gigabyte));
}

String _scaled(int bytes, int unit) {
  final value = bytes / unit;
  return value.toStringAsFixed(value < 10 ? 1 : 0);
}

enum ByteScale { kilobytes, megabytes, gigabytes }

int _sizeOf(ByteScale scale) => switch (scale) {
  ByteScale.kilobytes => _kilobyte,
  ByteScale.megabytes => _megabyte,
  ByteScale.gigabytes => _gigabyte,
};

/// The figure alone, always with one decimal so a column lines up. The unit
/// comes from [byteScaleUnit].
String formatByteFigure(num bytes, ByteScale scale) =>
    (bytes / _sizeOf(scale)).toStringAsFixed(1);

/// The unit's word as the localized amounts write it, without a figure.
String byteScaleUnit(
  ByteScale scale,
  AppLocalizations l10n, {
  bool perSecond = false,
}) => switch ((scale, perSecond)) {
  (ByteScale.kilobytes, false) => l10n.unitKilobytes(''),
  (ByteScale.megabytes, false) => l10n.unitMegabytes(''),
  (ByteScale.gigabytes, false) => l10n.unitGigabytes(''),
  (ByteScale.kilobytes, true) => l10n.unitKilobytesPerSecond(''),
  (ByteScale.megabytes, true) => l10n.unitMegabytesPerSecond(''),
  (ByteScale.gigabytes, true) => l10n.unitGigabytesPerSecond(''),
}.trim();
