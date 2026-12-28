import 'package:meta/meta.dart';

/// Calendar, not sliding: checkable by looking, and needs no history.
enum QuotaPeriod {
  month('month'),
  day('day');

  const QuotaPeriod(this.wireName);

  final String wireName;

  static QuotaPeriod? fromWireName(String name) {
    for (final period in values) {
      if (period.wireName == name) return period;
    }
    return null;
  }
}

/// The chosen half. What was carried is counted by the server sweep in its own
/// file, so a sweep never overwrites an edit to the table of accesses.
@immutable
final class AccessLimit {
  const AccessLimit({
    this.quotaBytes,
    this.period = QuotaPeriod.month,
    this.rateKbits,
  });

  /// Null for no ceiling. Both directions count.
  final int? quotaBytes;

  final QuotaPeriod period;

  /// Null for as fast as the server can.
  final int? rateKbits;

  bool get isEmpty => quotaBytes == null && rateKbits == null;

  AccessLimit copyWith({
    int? quotaBytes,
    bool clearQuota = false,
    QuotaPeriod? period,
    int? rateKbits,
    bool clearRate = false,
  }) => AccessLimit(
    quotaBytes: clearQuota ? null : quotaBytes ?? this.quotaBytes,
    period: period ?? this.period,
    rateKbits: clearRate ? null : rateKbits ?? this.rateKbits,
  );

  @override
  bool operator ==(Object other) =>
      other is AccessLimit &&
      other.quotaBytes == quotaBytes &&
      other.period == period &&
      other.rateKbits == rateKbits;

  @override
  int get hashCode => Object.hash(AccessLimit, quotaBytes, period, rateKbits);

  @override
  String toString() =>
      'AccessLimit($quotaBytes bytes per ${period.wireName}, $rateKbits kbit/s)';
}
