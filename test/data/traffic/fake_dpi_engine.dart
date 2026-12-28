import 'dart:async';

import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';

/// The Windows service's component, held in memory: an install lands at once,
/// or fails as [refusal] says.
final class FakeDpiEngine implements DpiEngine {
  FakeDpiEngine([
    this.held = const DpiEngineStatus(
      component: DpiComponent.absent,
      version: '1.0.5.2',
    ),
  ]);

  DpiEngineStatus held;
  Result<void>? refusal;
  final List<String> actions = [];

  /// Set, each action waits for it before it answers.
  Completer<void>? gate;

  @override
  Future<DpiEngineStatus> status() async => held;

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<Result<void>> install({bool acceptExposure = false}) async {
    actions.add(acceptExposure ? 'install anyway' : 'install');
    await gate?.future;
    if (refusal case final Result<void> refused) return refused;
    held = DpiEngineStatus(
      component: DpiComponent.installed,
      version: held.version,
    );
    return const Result.success(null);
  }

  @override
  Future<Result<void>> remove({bool acceptExposure = false}) async {
    actions.add(acceptExposure ? 'remove anyway' : 'remove');
    await gate?.future;
    if (refusal case final Result<void> refused) return refused;
    held = DpiEngineStatus(
      component: DpiComponent.absent,
      version: held.version,
    );
    return const Result.success(null);
  }
}
