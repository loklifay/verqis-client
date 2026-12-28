import '../../domain/server/access_limit.dart';
import 'json_read.dart';

/// Shared by the server table row and the container object of a handed-over
/// config.
abstract final class AccessLimitKeys {
  static const String quota = 'quotaBytes';
  static const String period = 'quotaPeriod';
  static const String rate = 'rateKbits';
}

/// The period travels only with a quota.
Map<String, Object?> encodeAccessLimit(AccessLimit limit) => <String, Object?>{
  if (limit.quotaBytes case final int quota) ...<String, Object?>{
    AccessLimitKeys.quota: quota,
    AccessLimitKeys.period: limit.period.wireName,
  },
  if (limit.rateKbits case final int rate) AccessLimitKeys.rate: rate,
};

/// Null for an unbounded access. Zero means no ceiling, as the shell spells it.
AccessLimit? decodeAccessLimit(Map<String, Object?> json) {
  final quota = readInt(json, AccessLimitKeys.quota);
  final rate = readInt(json, AccessLimitKeys.rate);
  if ((quota == null || quota <= 0) && (rate == null || rate <= 0)) return null;

  return AccessLimit(
    quotaBytes: quota != null && quota > 0 ? quota : null,
    period:
        QuotaPeriod.fromWireName(
          readString(json, AccessLimitKeys.period) ?? '',
        ) ??
        QuotaPeriod.month,
    rateKbits: rate != null && rate > 0 ? rate : null,
  );
}
