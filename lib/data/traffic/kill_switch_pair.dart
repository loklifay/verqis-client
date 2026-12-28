import '../../core/result.dart';

/// The strict kill switch admits no local network past the tunnel, and the two
/// live in different stores: the step that loosens nothing goes first, so no
/// moment holds both, and a refused second step puts back the first.
Future<Result<void>> changeKillSwitchBesideLocalNetwork({
  required bool localNetwork,
  required bool localNetworkBefore,
  required Future<Result<void>> Function() changeMode,
  required Future<Result<void>> Function() restoreMode,
  required Future<Result<void>> Function({required bool enabled})
  setLocalNetwork,
}) async {
  final (first, second, undo) = localNetwork
      ? (changeMode, () => setLocalNetwork(enabled: true), restoreMode)
      : (
          () => setLocalNetwork(enabled: false),
          changeMode,
          () => setLocalNetwork(enabled: localNetworkBefore),
        );
  if (await first() case final Failure<void> refused) return refused;
  final done = await second();
  if (done case Failure()) await undo();
  return done;
}
