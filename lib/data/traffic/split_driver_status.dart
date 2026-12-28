import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/errors.dart';
import '../config/json_read.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';

@immutable
final class SplitDriverStatus {
  const SplitDriverStatus({
    this.installed = false,
    this.active = false,
    this.partial = false,
    this.reason = SplitDriverReason.none,
    this.tracked = const <String>[],
    this.rejected = const <String>[],
    this.unreached = const <String>[],
    this.folders = const <SplitFolder>[],
    this.programLimit,
    this.returnable = false,
    this.answered = true,
  });

  /// Android splits in `VpnService`, Linux and macOS have no engine.
  static const SplitDriverStatus absent = SplitDriverStatus(
    reason: SplitDriverReason.unsupported,
  );

  /// The service could not be asked.
  static const SplitDriverStatus unread = SplitDriverStatus(answered: false);

  factory SplitDriverStatus.fromJson(Map<String, Object?> json) =>
      SplitDriverStatus(
        installed: json['installed'] == true,
        active: json['active'] == true,
        partial: json['partial'] == true,
        reason: SplitDriverReason.parse(json['reason']),
        tracked: readStringList(json, 'tracked'),
        rejected: readStringList(json, 'rejected'),
        unreached: _adapterNames(json),
        folders: [
          for (final folder in readObjectList(json, 'folders'))
            if (SplitFolder.fromJson(folder) case final SplitFolder read) read,
        ],
        programLimit: readInt(json, 'programLimit'),
        returnable: json['returnable'] == true,
      );

  final bool installed;

  /// A policy is in the driver at this moment.
  final bool active;

  /// Chosen programs started now may miss the policy: Linux is not hearing
  /// them start, and the service is trying again.
  final bool partial;

  final SplitDriverReason reason;

  /// Differs from the chosen programs when one started after the policy went
  /// in, nothing else reveals it.
  final List<String> tracked;

  /// Chosen and held by nothing: the driver or the kill switch could not name
  /// the file, as on a drive that is gone.
  final List<String> rejected;

  /// Other adapters whose networks the chosen programs cannot reach: the
  /// driver sends them out by the main network alone.
  final List<String> unreached;

  /// The chosen folders of the policy in force, with what each came to.
  final List<SplitFolder> folders;

  /// How many programs one list may hand on, folders' contents included, null
  /// from a service that does not say.
  final int? programLimit;

  /// The original client's service is stopped since its driver was taken.
  final bool returnable;

  final bool answered;

  /// The original client holds the driver and can be asked to let it go.
  bool get takeable =>
      reason == SplitDriverReason.original ||
      reason == SplitDriverReason.originalDriver;

  /// Nobody else holds the driver.
  bool get usable => reason == SplitDriverReason.none;

  /// An answer that names the driver's state, rather than a failed read of it
  /// by the window or by the service of the SCM.
  bool get confirmed => answered && reason != SplitDriverReason.noAccess;

  /// Unconfirmed counts as ready: a dropped policy sends the chosen programs
  /// the other way, while the service takes the session down when its driver
  /// refuses the policy.
  bool get ready => !confirmed || (usable && installed);

  @override
  bool operator ==(Object other) =>
      other is SplitDriverStatus &&
      other.installed == installed &&
      other.active == active &&
      other.partial == partial &&
      other.reason == reason &&
      other.answered == answered &&
      listsEqual(other.tracked, tracked) &&
      listsEqual(other.rejected, rejected) &&
      listsEqual(other.unreached, unreached) &&
      listsEqual(other.folders, folders) &&
      other.programLimit == programLimit &&
      other.returnable == returnable;

  @override
  int get hashCode => Object.hash(
    installed,
    active,
    partial,
    reason,
    answered,
    Object.hashAll(tracked),
    Object.hashAll(rejected),
    Object.hashAll(unreached),
    Object.hashAll(folders),
    programLimit,
    returnable,
  );
}

/// One chosen folder, by the path the list spells it with.
@immutable
final class SplitFolder {
  const SplitFolder({
    required this.path,
    required this.programs,
    this.truncated = false,
  });

  /// Null without a path to match a row by.
  static SplitFolder? fromJson(Map<String, Object?> json) =>
      switch (readString(json, 'path')) {
        final String path => SplitFolder(
          path: path,
          programs: readInt(json, 'programs') ?? 0,
          truncated: readBool(json, 'truncated') ?? false,
        ),
        null => null,
      };

  final String path;

  /// None for a folder gone or unreadable.
  final int programs;

  /// The service's limit left some of them out.
  final bool truncated;

  @override
  bool operator ==(Object other) =>
      other is SplitFolder &&
      other.path == path &&
      other.programs == programs &&
      other.truncated == truncated;

  @override
  int get hashCode => Object.hash(path, programs, truncated);
}

/// The window's and the console's one read of the driver's state.
Future<SplitDriverStatus> askSplitDriver(ServiceClient service) async {
  try {
    return SplitDriverStatus.fromJson(
      await service.call(ServiceProtocol.methodSplitTunnelStatus),
    );
  } on AppFailure {
    return SplitDriverStatus.unread;
  }
}

List<String> _adapterNames(Map<String, Object?> json) => [
  for (final adapter in readObjectList(json, 'unreached'))
    if (readString(adapter, 'name') ?? readString(adapter, 'description')
        case final String name)
      name,
];
