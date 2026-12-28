import 'dart:io';

import '../../domain/server/server.dart';
import '../../domain/server/traffic_cover.dart';
import 'json_read.dart';
import 'tunnel_subnets.dart';

/// Shared by storage and both platforms. A divergent key silently stops the
/// setting applying.
abstract final class TrafficCoverKeys {
  static const String mode = 'mode';
  static const String minSize = 'minSize';
  static const String maxSize = 'maxSize';
  static const String minPeriod = 'minPeriod';
  static const String maxPeriod = 'maxPeriod';
  static const String quietFor = 'quietFor';

  /// In the order worth trying. Named by the client: only the server record
  /// knows which address in its subnet answers.
  static const String targets = 'targets';
}

/// Sizes in bytes, periods in milliseconds. An unreadable profile is off: a
/// generator started by accident costs somebody by the megabyte.
TrafficCover decodeTrafficCover(Map<String, Object?> settings) {
  final mode = CoverMode.fromWireName(
    readString(settings, TrafficCoverKeys.mode) ?? '',
  );
  if (mode == null || mode == CoverMode.off) return TrafficCover.off;

  const TrafficCover fallback = TrafficCover.off;
  final cover = TrafficCover(
    mode: mode,
    minSize: readInt(settings, TrafficCoverKeys.minSize) ?? fallback.minSize,
    maxSize: readInt(settings, TrafficCoverKeys.maxSize) ?? fallback.maxSize,
    minPeriod: _milliseconds(
      settings,
      TrafficCoverKeys.minPeriod,
      fallback.minPeriod,
    ),
    maxPeriod: _milliseconds(
      settings,
      TrafficCoverKeys.maxPeriod,
      fallback.maxPeriod,
    ),
    quietFor: _milliseconds(
      settings,
      TrafficCoverKeys.quietFor,
      fallback.quietFor,
    ),
  );
  return cover.isValid ? cover : TrafficCover.off;
}

Map<String, Object?> encodeTrafficCover(TrafficCover cover) => {
  TrafficCoverKeys.mode: cover.mode.wireName,
  TrafficCoverKeys.minSize: cover.minSize,
  TrafficCoverKeys.maxSize: cover.maxSize,
  TrafficCoverKeys.minPeriod: cover.minPeriod.inMilliseconds,
  TrafficCoverKeys.maxPeriod: cover.maxPeriod.inMilliseconds,
  if (cover.mode == CoverMode.quiet)
    TrafficCoverKeys.quietFor: cover.quietFor.inMilliseconds,
};

Duration _milliseconds(
  Map<String, Object?> settings,
  String key,
  Duration fallback,
) {
  final value = readInt(settings, key);
  return value == null ? fallback : Duration(milliseconds: value);
}

/// Null for a container that covers nothing.
Map<String, Object?>? trafficCoverBlock(
  ContainerConfig container, {
  required List<String> resolvers,
}) {
  final cover = container.cover;
  if (!cover.isEnabled || !cover.isValid) return null;

  final targets = coverTargets(container, resolvers: resolvers);
  if (targets.isEmpty) return null;
  return {...encodeTrafficCover(cover), TrafficCoverKeys.targets: targets};
}

/// The tunnel gateway first, since its traffic never leaves the server. The
/// resolvers are the fallback.
List<String> coverTargets(
  ContainerConfig container, {
  required List<String> resolvers,
}) {
  return <String>{
    ...serverTunnelAddresses(
      container.protocolConfig,
      declared: container.tunnelSubnets,
    ),
    for (final resolver in resolvers)
      if (InternetAddress.tryParse(resolver) != null) resolver,
  }.toList();
}
