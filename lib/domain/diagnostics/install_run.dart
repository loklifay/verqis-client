import 'package:meta/meta.dart';

import 'diagnostics_snapshot.dart';

/// One run of the setup bundle as its Burn log tells it. [result] and [exit]
/// are HRESULTs, `0x0` for success, and [result] is null for a run that stopped
/// before applying.
@immutable
final class InstallRun {
  const InstallRun({
    required this.started,
    this.version,
    this.action,
    this.result,
    this.exit,
    this.failedPackage,
    this.error,
    this.restart,
  });

  final DateTime started;
  final String? version;
  final String? action;
  final String? result;
  final String? exit;
  final String? failedPackage;
  final String? error;
  final String? restart;

  @override
  bool operator ==(Object other) =>
      other is InstallRun &&
      other.started == started &&
      other.version == version &&
      other.action == action &&
      other.result == result &&
      other.exit == exit &&
      other.failedPackage == failedPackage &&
      other.error == error &&
      other.restart == restart;

  @override
  int get hashCode => Object.hash(
    started,
    version,
    action,
    result,
    exit,
    failedPackage,
    error,
    restart,
  );
}

const String _succeeded = '0x0';

String diagnosticsInstallRow(InstallRun run) {
  final what = [?run.action, ?run.version].join(' ');
  final outcome = switch (run.result) {
    null when run.exit != null => 'stopped before applying, exit ${run.exit}',
    null => 'did not finish',
    _succeeded when run.restart == null || run.restart == 'None' => 'done',
    _succeeded => 'done, restart ${run.restart}',
    final String result => [
      'failed $result',
      if (run.failedPackage case final String package) 'in $package',
      if (run.error case final String error when error != result)
        'error $error',
    ].join(' '),
  };
  return '  ${diagnosticsStamp(run.started)}  '
      '${what.isEmpty ? 'run' : what}: $outcome';
}
