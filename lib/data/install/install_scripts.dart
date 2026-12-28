import 'dart:convert';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'docker_output.dart';
import 'host_tuning.dart';
import 'install_output.dart';

const AppLogger _logger = AppLogger('install');

/// The scripts an install runs over one session, each with its variables put
/// in. A shown one prints to [output].
final class InstallScripts {
  const InstallScripts(this._session, this._registry, this.output);

  final SshSession _session;
  final ScriptRegistry _registry;
  final InstallOutput? output;

  Future<SshCommandResult> shared(
    SharedScript script,
    Map<String, String> vars, {
    bool shown = false,
  }) async => _run(await _registry.shared(script), vars, shown: shown);

  Future<SshCommandResult> freeBsd(
    FreeBsdScript script,
    Map<String, String> vars, {
    bool shown = false,
  }) async => _run(await _registry.freeBsd(script), vars, shown: shown);

  Future<SshCommandResult> forContainer(
    ContainerScript script,
    DockerContainer container,
    Map<String, String> vars, {
    bool shown = false,
  }) async =>
      _run(await _registry.forContainer(script, container), vars, shown: shown);

  /// The login answers and [userName] may use sudo.
  Future<void> checkAccess(String userName) async {
    await checkConnection(_session, _registry);
    await checkUserInSudo(_session, _registry, userName: userName);
  }

  Future<void> prepareHost(Map<String, String> vars) async {
    output?.startStep();
    await shared(SharedScript.prepareHost, vars, shown: true);
  }

  /// Docker installed, or declared on NixOS, and Podman's restart unit on.
  Future<void> ensureDocker(
    HostKind? host,
    Map<String, String> vars, {
    required bool needsModernKernel,
  }) async {
    switch (host) {
      case HostKind.nixos:
        await checkDeclaredDocker(_session);
      // Null is FreeBSD, which never reaches Docker.
      case HostKind.packageManaged || null:
        final docker = await shared(
          SharedScript.installDocker,
          vars,
          shown: true,
        );
        raiseDockerFailure(
          dockerInstallFailure(
            docker.output,
            needsModernKernel: needsModernKernel,
          ),
          'Docker could not be installed',
          docker.output,
        );
    }
    await _session.run(podmanRestartCommand);
  }

  Future<void> replaceDockerfile(String folder, String content) async {
    final dockerfile = '$folder/Dockerfile';
    await _session.run('sudo rm -f $dockerfile');
    await _session.uploadFile(dockerfile, utf8.encode(content));
  }

  Future<void> buildImage(Map<String, String> vars) async {
    final built = await shared(SharedScript.buildContainer, vars, shown: true);
    final unexplained = built.exitCode == 0
        ? null
        : const ServerFailure(ServerFailureReason.dockerFailed);
    raiseDockerFailure(
      containerBuildFailure(built.output) ?? unexplained,
      'The image did not build',
      built.output,
    );
  }

  /// The host firewall, and the tuning of it that has to outlive a restart.
  Future<void> secureHost(Map<String, String> vars) async {
    await shared(SharedScript.setupHostFirewall, vars, shown: true);
    await installHostTuning(_session);
  }

  Future<SshCommandResult> _run(
    String template,
    Map<String, String> vars, {
    required bool shown,
  }) => _session.runScript(
    replaceVars(template, vars),
    onOutput: shown ? output?.add : null,
  );
}

/// Throws [failure] after logging Docker's own words, which the screen omits.
void raiseDockerFailure(AppFailure? failure, String stage, String output) {
  if (failure == null) return;
  final tail = dockerFailureTail(output);
  if (tail.isNotEmpty) _logger.warning('$stage:\n${tail.join('\n')}');
  throw failure;
}
