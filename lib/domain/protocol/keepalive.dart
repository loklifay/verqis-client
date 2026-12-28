/// WireGuard gives it sixteen bits.
const int maximumKeepalive = 65535;

/// Empty, seconds, or a range `a-b` redrawn per packet. Spaces in a range are
/// refused: the engine parses `25 - 35` as written and fails.
bool isKeepalive(String value) {
  if (value.isEmpty) return true;
  return switch ([for (final part in value.split('-')) _seconds(part)]) {
    [int()] => true,
    [final int low, final int high] => low <= high,
    _ => false,
  };
}

final RegExp _digits = RegExp(r'^\d{1,5}$');

int? _seconds(String text) {
  if (!_digits.hasMatch(text)) return null;
  final seconds = int.parse(text);
  return seconds <= maximumKeepalive ? seconds : null;
}
