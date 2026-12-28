import 'package:meta/meta.dart';

import 'config_keys.dart';
import 'json_read.dart';

/// Bytes a set costs that carry no payload, for breaking ties between sets, not
/// the wire-exact cost. Kept as two numbers, as they are paid at different rates.
@immutable
final class AwgOverhead implements Comparable<AwgOverhead> {
  const AwgOverhead({required this.perPacket, required this.perHandshake});

  static const AwgOverhead none = AwgOverhead(perPacket: 0, perHandshake: 0);

  /// `S4` plus the average content padding.
  final int perPacket;

  /// Average `Jc` junk plus `S1` and `S2`. `S3` is left out: it is paid only by
  /// a server under load.
  final int perHandshake;

  @override
  int compareTo(AwgOverhead other) => perPacket != other.perPacket
      ? perPacket - other.perPacket
      : perHandshake - other.perHandshake;

  @override
  bool operator ==(Object other) =>
      other is AwgOverhead &&
      other.perPacket == perPacket &&
      other.perHandshake == perHandshake;

  @override
  int get hashCode => Object.hash(perPacket, perHandshake);

  @override
  String toString() =>
      'AwgOverhead($perPacket/packet, $perHandshake/handshake)';
}

/// Counted rather than measured: a few bytes per packet drown in channel noise.
AwgOverhead awgObfuscationOverhead(Map<String, Object?> settings) {
  final junkCount = _mean(settings, ConfigKeys.junkPacketCount);
  final junkLow = _mean(settings, ConfigKeys.junkPacketMinSize);
  final junkHigh = _mean(settings, ConfigKeys.junkPacketMaxSize);

  return AwgOverhead(
    perPacket:
        _mean(settings, ConfigKeys.transportPacketJunkSize) +
        _mean(settings, ConfigKeys.contentPaddingAddition),
    perHandshake:
        (junkCount * (junkLow + junkHigh) / 2).round() +
        _mean(settings, ConfigKeys.initPacketJunkSize) +
        _mean(settings, ConfigKeys.responsePacketJunkSize),
  );
}

/// The midpoint of an `a-b` range. Absent or unreadable is zero.
int _mean(Map<String, Object?> settings, String key) {
  final value = (readString(settings, key) ?? '').trim();
  if (value.isEmpty) return 0;
  if (int.tryParse(value) case final int single) {
    return single < 0 ? 0 : single;
  }

  final parts = value.split('-');
  if (parts.length != 2) return 0;
  final low = int.tryParse(parts.first.trim());
  final high = int.tryParse(parts.last.trim());
  if (low == null || high == null || low < 0 || high < 0) return 0;
  return ((low + high) / 2).round();
}
