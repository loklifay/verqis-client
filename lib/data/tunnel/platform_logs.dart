import 'package:meta/meta.dart';

/// [system] is what only the platform buffer holds, on Android the Go runtime
/// and crashes. Each is cut to its own tail, so a busy buffer cannot push the
/// tunnel's own lines out.
@immutable
final class PlatformLogs {
  const PlatformLogs({
    this.header = '',
    this.own = '',
    this.ownBytes,
    this.system = '',
    this.cutOlder = false,
  });

  static const PlatformLogs none = PlatformLogs(ownBytes: 0);

  /// The device and the system, where the platform says.
  final String header;
  final String own;

  /// The size of [own] in UTF-8, null where no file of the tunnel is bounded.
  final int? ownBytes;
  final String system;

  /// Older lines of [own] were left out to keep it within the size limit.
  final bool cutOlder;

  String get text => [
    if (header.isNotEmpty) header,
    if (own.isNotEmpty) own,
    if (system.isNotEmpty) 'LOGCAT:\n$system',
  ].join('\n');
}
