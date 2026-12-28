import '../../core/errors.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'install_step.dart';

/// Polls until the package manager lets go of its lock, reporting [step] as
/// busy between attempts. Read it with `await for`: through `yield*` its
/// failures arrive as stream errors, past the caller's `catch`.
Stream<InstallProgress> waitForPackageManager(
  SshSession session,
  ScriptRegistry scripts, {
  required List<InstallStep> plan,
  required InstallStep step,
  required int attempts,
  required Duration retryDelay,
  required InstallCancellation cancellation,
}) async* {
  for (var attempt = 0; ; attempt++) {
    switch (await checkPackageManager(session, scripts)) {
      case PackageManagerState.unsupported:
        throw const ServerFailure(ServerFailureReason.unsupportedDistribution);
      case PackageManagerState.free:
        return;
      case PackageManagerState.busy:
        if (attempt + 1 >= attempts) {
          throw const SshFailure(SshFailureReason.packageManagerBusy);
        }
    }
    yield InstallRunning(plan, step, isServerBusy: true);
    await cancellation.pause(retryDelay);
  }
}
