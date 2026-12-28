import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../config/json_read.dart';
import '../desktop/service_protocol.dart';

/// What the service holds of zapret2's winws2, which the Windows DPI bypass
/// runs. Downloaded on request and never shipped: antivirus software flags
/// WinDivert.
enum DpiComponent {
  absent,
  installed,

  /// An antivirus took files away.
  blocked,

  /// An arm64 machine, or a platform without the service.
  unsupported,

  /// The service did not answer.
  unknown;

  static DpiComponent parse(Object? value) => switch (value) {
    'absent' => DpiComponent.absent,
    'installed' => DpiComponent.installed,
    'blocked' => DpiComponent.blocked,
    _ => DpiComponent.unsupported,
  };
}

@immutable
final class DpiEngineStatus {
  const DpiEngineStatus({
    this.component = DpiComponent.unsupported,
    this.version = '',
    this.failure,
  });

  factory DpiEngineStatus.fromJson(Map<String, Object?> json) =>
      DpiEngineStatus(
        component: DpiComponent.parse(json['component']),
        version: readString(json, 'version') ?? '',
        failure: switch (readString(json, 'failure')) {
          final String word when word.isNotEmpty => DpiEngineFailure(
            dpiEngineFailureReasonOf(word),
          ),
          _ => null,
        },
      );

  static const DpiEngineStatus unknown = DpiEngineStatus(
    component: DpiComponent.unknown,
  );

  final DpiComponent component;

  /// The zapret2 release installed, or the one an install would bring.
  final String version;

  /// Why the last install or removal failed, the elevated helper reports only
  /// that it did.
  final DpiEngineFailure? failure;

  bool get ready => component == DpiComponent.installed;

  @override
  bool operator ==(Object other) =>
      other is DpiEngineStatus &&
      other.component == component &&
      other.version == version &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(component, version, failure);
}
