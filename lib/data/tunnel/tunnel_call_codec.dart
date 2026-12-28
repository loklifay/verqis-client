import '../../domain/server/port_range.dart';
import '../../domain/server/traffic_cover.dart';
import '../config/port_range_codec.dart';
import '../config/traffic_cover_codec.dart';

/// Null sends an empty band, which the service reads as «stay». Android takes a
/// typed call.
Map<String, Object?> encodePortHoppingCall(PortHoppingPlan? plan) =>
    plan == null
    ? const {
        PortRangeKeys.from: 0,
        PortRangeKeys.to: 0,
        PortRangeKeys.minPeriod: 0,
        PortRangeKeys.maxPeriod: 0,
        PortRangeKeys.settleFor: 0,
      }
    : encodePortHoppingPlan(plan);

/// Null sends an empty mode, which the service reads as no cover.
Map<String, Object?> encodeTrafficCoverCall(
  TrafficCover? cover,
  List<String> targets,
) => {
  ...cover == null
      ? const {
          TrafficCoverKeys.mode: '',
          TrafficCoverKeys.minSize: 0,
          TrafficCoverKeys.maxSize: 0,
          TrafficCoverKeys.minPeriod: 0,
          TrafficCoverKeys.maxPeriod: 0,
        }
      : encodeTrafficCover(cover),
  TrafficCoverKeys.quietFor: cover?.quietFor.inMilliseconds ?? 0,
  TrafficCoverKeys.targets: targets,
};
