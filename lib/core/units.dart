/// Binary, as `wg show` and phones count.
const int bytesInGigabyte = 1024 * 1024 * 1024;

/// Decimal, as `tc` takes it.
const int kbitsInMbit = 1000;

enum VolumeUnit { kilobytes, megabytes, gigabytes }

/// One decimal below ten, none above or for whole numbers. Returns the unit,
/// not the word, since the app and the console binary localize separately.
({VolumeUnit unit, String value}) scaleVolume(int bytes) {
  const int kilobyte = 1024;
  const int megabyte = kilobyte * 1024;
  if (bytes >= bytesInGigabyte) {
    return (
      unit: VolumeUnit.gigabytes,
      value: _number(bytes / bytesInGigabyte),
    );
  }
  if (bytes >= megabyte) {
    return (unit: VolumeUnit.megabytes, value: _number(bytes / megabyte));
  }
  return (unit: VolumeUnit.kilobytes, value: _number(bytes / kilobyte));
}

String _number(double value) =>
    value.toStringAsFixed(value < 10 && value != value.roundToDouble() ? 1 : 0);
