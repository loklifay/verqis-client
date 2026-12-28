import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../config/json_read.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../platform/system_channel.dart';
import 'program_path.dart';

/// Who moved the bytes, in the terms the split list names applications by.
sealed class AppTrafficOwner {
  const AppTrafficOwner();
}

final class ProgramOwner extends AppTrafficOwner {
  const ProgramOwner({
    required this.path,
    required this.name,
    this.sandboxed = false,
  });

  final String path;

  /// The file name.
  final String name;

  /// Run by Flatpak or Snap, which the split by program cannot reach.
  final bool sandboxed;

  @override
  bool operator ==(Object other) =>
      other is ProgramOwner && programKey(other.path) == programKey(path);

  @override
  int get hashCode => programKey(path).hashCode;
}

/// Shared by every package of one shared user.
final class UidOwner extends AppTrafficOwner {
  const UidOwner(this.uid);

  final int uid;

  @override
  bool operator ==(Object other) => other is UidOwner && other.uid == uid;

  @override
  int get hashCode => uid.hashCode;
}

@immutable
final class AppTrafficCount {
  const AppTrafficCount({
    required this.owner,
    required this.received,
    required this.sent,
  });

  final AppTrafficOwner owner;
  final int received;
  final int sent;
}

/// Bytes since [since] over [networkTypes]. A reading where either differs
/// counted over from zero.
@immutable
final class AppTrafficReading {
  const AppTrafficReading({
    required this.since,
    required this.counts,
    this.sampledAt,
    this.networkTypes = const {},
  });

  final DateTime since;
  final List<AppTrafficCount> counts;

  /// The Android network types summed, empty where the source has one count.
  final Set<int> networkTypes;

  /// When the counts were read on the source's monotonic clock, null where
  /// the source does not say, and the reading's arrival stands in for it.
  final Duration? sampledAt;
}

/// Nothing is written down: counting starts when the first reading is asked
/// for and ends with the source.
abstract interface class AppTrafficSource {
  /// How often a reading can differ from the one before.
  Duration get period;

  /// Whether a permission the person has not given stands in the way.
  Future<bool> needsAccess();

  /// Opens where that permission is given, false where there is no such page.
  Future<bool> requestAccess();

  Future<AppTrafficReading> read();
}

/// The service counts only while asked, so asking is also what keeps it going.
final class ServiceAppTrafficSource implements AppTrafficSource {
  ServiceAppTrafficSource(this._client, {String? ownExecutable})
    : _own = programKey(ownExecutable ?? Platform.resolvedExecutable);

  final ServiceClient _client;

  /// The service hides itself, and this window is hidden here.
  final String _own;

  @override
  Duration get period => const Duration(seconds: 1);

  @override
  Future<bool> needsAccess() async => false;

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<AppTrafficReading> read() async {
    final answer = await _client.call(ServiceProtocol.methodAppTraffic);
    return AppTrafficReading(
      since: DateTime.fromMillisecondsSinceEpoch(
        readInt(answer, 'sinceMillis') ?? 0,
      ),
      counts: [
        for (final row in readObjectList(answer, 'programs'))
          if (readString(row, 'path') case final String path
              when programKey(path) != _own)
            AppTrafficCount(
              owner: ProgramOwner(
                path: path,
                name: readString(row, 'name') ?? path,
                sandboxed: readBool(row, 'sandboxed') ?? false,
              ),
              received: readInt(row, 'received') ?? 0,
              sent: readInt(row, 'sent') ?? 0,
            ),
      ],
      sampledAt: switch (readInt(answer, 'sampledAtMillis')) {
        final int millis when millis > 0 => Duration(milliseconds: millis),
        _ => null,
      },
    );
  }
}

/// Since local midnight, from the totals the system keeps by uid: there is
/// something to show at once, and a new day counts over from zero.
final class AndroidAppTrafficSource implements AppTrafficSource {
  AndroidAppTrafficSource(this._channel, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final SystemChannel _channel;
  final DateTime Function() _now;

  /// The system polls at most once in 15 seconds, and a query sooner than
  /// that pushes the next poll back as well.
  @override
  Duration get period => const Duration(seconds: 16);

  @override
  Future<bool> needsAccess() async => !await _channel.usageAccessGranted();

  @override
  Future<bool> requestAccess() => _channel.openUsageAccessSettings();

  @override
  Future<AppTrafficReading> read() async {
    final now = _now();
    final midnight = DateTime(now.year, now.month, now.day);
    final reading = await _channel.uidTraffic(start: midnight);
    return AppTrafficReading(
      since: midnight,
      networkTypes: reading.networkTypes,
      counts: [
        for (final row in reading.rows)
          if (row.received + row.sent > 0)
            AppTrafficCount(
              owner: UidOwner(row.uid),
              received: row.received,
              sent: row.sent,
            ),
      ],
    );
  }
}

final class UnsupportedAppTrafficSource implements AppTrafficSource {
  const UnsupportedAppTrafficSource();

  @override
  Duration get period => const Duration(seconds: 1);

  @override
  Future<bool> needsAccess() async => false;

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<AppTrafficReading> read() =>
      throw const PlatformFailure(PlatformFailureReason.channelMissing);
}
