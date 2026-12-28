import 'dart:async';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/split_driver.dart';

/// The driver as a value the test sets, so no screen waits on a socket.
final class FakeSplitDriver implements SplitDriver {
  FakeSplitDriver({
    this.installed = false,
    this.reason = SplitDriverReason.none,
  });

  bool installed;
  bool active = false;
  bool partial = false;
  bool returnable = false;
  SplitDriverReason reason;

  /// Chosen paths the service says nothing holds.
  List<String> rejected = const <String>[];

  /// Adapters whose networks the service says the chosen programs miss.
  List<String> unreached = const <String>[];

  /// The chosen folders as the service found them.
  List<SplitFolder> folders = const <SplitFolder>[];
  int? programLimit;

  /// Set to make the next install fail.
  AppFailure? nextFailure;

  int installs = 0;
  int uninstalls = 0;

  /// Whether each takeover kept the original from starting with Windows.
  final List<bool> takes = <bool>[];

  /// Whether the last call said the person had answered the question about a
  /// helper sitting where this account may write.
  bool exposureAccepted = false;

  /// What the machine is running, as the test says it is.
  List<InstalledApp> running = const <InstalledApp>[];

  /// Holds every status answer until completed, as a slow service does.
  Completer<void>? held;

  @override
  Future<SplitDriverStatus> status() async {
    await held?.future;
    return SplitDriverStatus(
      installed: installed,
      active: active,
      partial: partial,
      reason: reason,
      rejected: rejected,
      unreached: unreached,
      folders: folders,
      programLimit: programLimit,
      returnable: returnable,
    );
  }

  @override
  Future<Result<void>> install({bool acceptExposure = false}) async {
    exposureAccepted = acceptExposure;
    installs++;
    final failure = nextFailure;
    if (failure != null) {
      nextFailure = null;
      return Result.failure(failure);
    }
    installed = true;
    return const Result.success(null);
  }

  @override
  Future<Result<void>> uninstall({bool acceptExposure = false}) async {
    exposureAccepted = acceptExposure;
    uninstalls++;
    installed = false;
    return const Result.success(null);
  }

  @override
  Future<Result<void>> take({
    required bool manual,
    bool acceptExposure = false,
  }) async {
    takes.add(manual);
    final failure = nextFailure;
    if (failure != null) {
      nextFailure = null;
      return Result.failure(failure);
    }
    returnable = reason == SplitDriverReason.original;
    reason = SplitDriverReason.none;
    return const Result.success(null);
  }

  @override
  Future<Result<void>> giveBack({bool acceptExposure = false}) async {
    returnable = false;
    reason = SplitDriverReason.original;
    return const Result.success(null);
  }

  @override
  Future<List<InstalledApp>> runningPrograms() async => running;
}
