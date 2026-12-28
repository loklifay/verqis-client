import 'dart:async';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';

/// In run order: Docker precedes the port probe, as `lsof` comes with it.
enum InstallStep {
  checkAccess,
  checkServer,
  installDocker,

  /// FreeBSD's in place of Docker: the kernel module and `awg-quick`.
  installPackages,
  checkPort,
  prepareHost,
  buildContainer,
  runContainer,
  configureContainer,
  setupFirewall,

  /// Never critical: a machine that refuses the key keeps its password. Steps
  /// follow it to prove the way in still works.
  issueAccessKey,
  startContainer,

  /// FreeBSD's in place of the container: the interface on the host.
  startTunnel,

  /// Before the client config, so the first access carries the patches too.
  applyPatches,
  issueClientConfig,
}

const List<InstallStep> _freeBsdOnly = <InstallStep>[
  InstallStep.installPackages,
  InstallStep.startTunnel,
];

final List<InstallStep> fullInstallPlan = <InstallStep>[
  for (final step in InstallStep.values)
    if (!_freeBsdOnly.contains(step)) step,
];

List<InstallStep> installPlanFor(
  DockerContainer container, {
  bool withAccessKey = false,
}) => <InstallStep>[
  for (final step in fullInstallPlan)
    if (switch (step) {
      InstallStep.checkPort => container.publishesPort,
      InstallStep.issueAccessKey => withAccessKey,
      _ => true,
    })
      step,
];

/// No image, no container and no patches: the host itself runs the tunnel.
List<InstallStep> freeBsdInstallPlan({required bool withAccessKey}) =>
    <InstallStep>[
      InstallStep.checkAccess,
      InstallStep.checkServer,
      InstallStep.installPackages,
      InstallStep.checkPort,
      InstallStep.configureContainer,
      InstallStep.setupFirewall,
      if (withAccessKey) InstallStep.issueAccessKey,
      InstallStep.startTunnel,
      InstallStep.issueClientConfig,
    ];

const List<InstallStep> clientOnlyPlan = <InstallStep>[
  InstallStep.checkAccess,
  InstallStep.checkServer,
  InstallStep.issueClientConfig,
];

List<InstallStep> clientOnlyPlanWith({required bool accessKey}) =>
    <InstallStep>[
      InstallStep.checkAccess,
      InstallStep.checkServer,
      if (accessKey) InstallStep.issueAccessKey,
      InstallStep.issueClientConfig,
    ];

sealed class InstallProgress {
  const InstallProgress();
}

final class InstallPending extends InstallProgress {
  const InstallPending();
}

final class InstallRunning extends InstallProgress {
  const InstallRunning(this.plan, this.step, {this.isServerBusy = false});

  final List<InstallStep> plan;
  final InstallStep step;

  /// The package manager holds its lock, so the step waits.
  final bool isServerBusy;

  int get position => plan.indexOf(step) + 1;
}

final class InstallSucceeded extends InstallProgress {
  const InstallSucceeded(this.server, {this.accessKeyFailure});

  final Server server;

  /// Why the machine refused the key. The password still works.
  final AppFailure? accessKeyFailure;
}

final class InstallFailed extends InstallProgress {
  const InstallFailed(this.plan, this.step, this.failure);

  final List<InstallStep> plan;
  final InstallStep step;
  final AppFailure failure;
}

final class InstallCancelled extends InstallProgress {
  const InstallCancelled();
}

/// The process died mid-install. How far the server got is unknown.
final class InstallInterrupted extends InstallProgress {
  const InstallInterrupted();
}

/// An identity rather than a name, so it can be named in the current language.
sealed class InstallTarget {
  const InstallTarget();
}

final class ProtocolInstall extends InstallTarget {
  const ProtocolInstall(this.container);

  final DockerContainer container;
}

final class ServiceInstall extends InstallTarget {
  const ServiceInstall(this.service);

  final ServiceContainer service;
}

/// The machine as it stands, with nothing installed on it.
final class ServerAdoption extends InstallTarget {
  const ServerAdoption();
}

@immutable
final class InstallJob {
  const InstallJob({
    required this.target,
    required this.hostName,
    required this.route,
    this.addsServer = false,
    this.serverId,
  });

  final InstallTarget target;
  final String hostName;

  /// A new entry in the list rather than a change to a stored one.
  final bool addsServer;

  /// The stored entry a protocol is added to.
  final String? serverId;

  /// A route rather than a callback: the mark is drawn above the router.
  final String route;
}

@immutable
final class InstallActivity {
  const InstallActivity({required this.job, required this.progress});

  const InstallActivity.idle() : job = null, progress = const InstallPending();

  /// Null between installations. Outlives a failure until it is answered.
  final InstallJob? job;

  final InstallProgress progress;

  bool get isRunning => switch (progress) {
    InstallPending() || InstallRunning() => job != null,
    _ => false,
  };

  InstallActivity withProgress(InstallProgress progress) =>
      InstallActivity(job: job, progress: progress);
}

/// Stoppable between steps only.
abstract interface class CancellableInstall {
  void cancel();
}

/// Thrown between steps: closing the channel does not stop `docker build`.
@immutable
final class InstallationCancelled implements Exception {
  const InstallationCancelled();
}

/// What [CancellableInstall.cancel] trips: checked between steps, and it cuts a
/// [pause] short.
final class InstallCancellation {
  final Completer<void> _tripped = Completer<void>();

  bool get isCancelled => _tripped.isCompleted;

  void cancel() {
    if (!isCancelled) _tripped.complete();
  }

  void ensureRunning() {
    if (isCancelled) throw const InstallationCancelled();
  }

  Future<void> pause(Duration delay) async {
    final elapsed = Completer<void>();
    final timer = Timer(delay, elapsed.complete);
    await Future.any([elapsed.future, _tripped.future]);
    timer.cancel();
    ensureRunning();
  }
}
