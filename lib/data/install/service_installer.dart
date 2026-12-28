import 'dart:io';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../config/config_keys.dart';
import '../config/service_settings.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'container_scan.dart';
import 'container_startup.dart';
import 'dns_configurator.dart';
import 'docker_output.dart';
import 'freebsd_host.dart';
import 'image_architecture.dart';
import 'install_output.dart';
import 'install_scripts.dart';
import 'install_step.dart';
import 'package_manager_wait.dart';

const AppLogger _logger = AppLogger('install');

List<InstallStep> serviceInstallPlan(ServiceContainer service) => [
  InstallStep.checkAccess,
  InstallStep.checkServer,
  InstallStep.installDocker,
  if (service.defaultPort != null) InstallStep.checkPort,
  InstallStep.prepareHost,
  InstallStep.buildContainer,
  InstallStep.runContainer,
  InstallStep.configureContainer,
  InstallStep.setupFirewall,
  if (service.hasStartupScript || service == ServiceContainer.amneziaDns)
    InstallStep.startContainer,
];

/// Folds the service into the server without changing its default container.
final class ServiceInstaller implements CancellableInstall {
  ServiceInstaller(
    this._session, {
    this.scripts = const ScriptRegistry(),
    this.retryDelay = const Duration(seconds: 10),
    this.packageManagerAttempts = 30,
    this.listenCheckDelay = const Duration(seconds: 1),
    this.listenCheckAttempts = 6,
    this.output,
  }) : _scripts = InstallScripts(_session, scripts, output);

  /// Hears Docker, the host, the image and the firewall. The run and configure
  /// scripts of a service carry its credentials.
  final InstallOutput? output;

  final SshSession _session;
  final InstallScripts _scripts;
  final ScriptRegistry scripts;
  final Duration retryDelay;
  final int packageManagerAttempts;

  /// How long to give `start.sh` to bind its port, and how often to look: a
  /// crashed script leaves `docker exec -d` reporting success over no listener.
  final Duration listenCheckDelay;
  final int listenCheckAttempts;

  final InstallCancellation _cancellation = InstallCancellation();

  @override
  void cancel() => _cancellation.cancel();

  Stream<InstallProgress> install({
    required Server server,
    required ServiceContainer service,
    required Map<String, Object?> settings,
  }) async* {
    final plan = serviceInstallPlan(service);
    var step = InstallStep.checkAccess;

    try {
      final credentials = server.credentials;
      if (credentials == null) {
        throw const ConfigFailure(ConfigFailureReason.missing);
      }

      yield InstallRunning(plan, step);
      await _scripts.checkAccess(credentials.userName);
      _ensureRunning();

      step = InstallStep.checkServer;
      yield InstallRunning(plan, step);
      await requireDocker(_session);
      final host = await hostKindOf(_session);
      if (host == HostKind.packageManaged) {
        await for (final busy in waitForPackageManager(
          _session,
          scripts,
          plan: plan,
          step: step,
          attempts: packageManagerAttempts,
          retryDelay: retryDelay,
          cancellation: _cancellation,
        )) {
          yield busy;
        }
      }
      final running = (await scanServer(_session)).services
          .where((entry) => entry.service == service)
          .firstOrNull;
      _ensureRunning();

      if (running == null) {
        await checkImageMachine(_session, service.scriptFolder);
        _ensureRunning();
      }

      final prepared = _withGeneratedCredentials(service, settings);
      if (!canInstallService(service, prepared)) {
        throw const ConfigFailure(ConfigFailureReason.missing);
      }
      final vars = <String, String>{
        ...baseVarsFor(
          hostName: server.hostName,
          containerName: service.wireName,
        ),
        ...serviceVars(service, prepared),
        if (service == ServiceContainer.tProxy)
          r'$SERVER_IP_ADDRESS': _natAddressOf(server.hostName),
      };

      step = InstallStep.installDocker;
      yield InstallRunning(plan, step);
      output?.startStep();
      await _scripts.ensureDocker(host, vars, needsModernKernel: false);
      _ensureRunning();

      if (service == ServiceContainer.mtProxy ||
          service == ServiceContainer.telemt ||
          service == ServiceContainer.tProxy) {
        await _scripts.shared(SharedScript.installConntrack, vars);
        _ensureRunning();
      }

      final port = servicePort(prepared, service.defaultPort ?? '');
      final httpPort = service == ServiceContainer.tProxy
          ? serviceSetting(prepared, ServiceSettingKeys.tProxyHttpPort)
          : null;
      if (service.defaultPort != null) {
        step = InstallStep.checkPort;
        yield InstallRunning(plan, step);
        // A leftover own container holds the port until `buildContainer`.
        for (final wanted in {port, ?httpPort}) {
          if (running?.hostPorts.contains(wanted) ?? false) continue;
          await checkPortIsFree(_session, port: wanted, transportProto: 'tcp');
        }
        _ensureRunning();
      }

      step = InstallStep.prepareHost;
      yield InstallRunning(plan, step);
      await _scripts.prepareHost(vars);
      _ensureRunning();

      step = InstallStep.buildContainer;
      yield InstallRunning(plan, step);
      output?.startStep();
      await _scripts.shared(SharedScript.removeContainer, vars);
      await _scripts.replaceDockerfile(
        '/opt/amnezia/${service.wireName}',
        await _script(ContainerScript.dockerfile, service),
      );
      await _scripts.buildImage(vars);
      _ensureRunning();

      step = InstallStep.runContainer;
      yield InstallRunning(plan, step);
      final started = await _session.runScript(
        replaceVars(await _script(ContainerScript.runContainer, service), vars),
      );
      raiseDockerFailure(
        containerRunFailure(started.output),
        'The container did not start',
        started.output,
      );
      _ensureRunning();

      step = InstallStep.configureContainer;
      yield InstallRunning(plan, step);
      final configured = await _session.runScriptInContainer(
        service.wireName,
        replaceVars(
          await _script(ContainerScript.configureContainer, service),
          vars,
        ),
        shell: service.scriptShell,
      );
      raiseDockerFailure(
        containerMissingFailure(configured.output, service.wireName),
        'The container went away',
        configured.output,
      );
      if (containerScriptError(configured.output) case final String refusal) {
        _logger.warning('${service.wireName} refused: $refusal');
        throw const ServerFailure(ServerFailureReason.containerRefused);
      }
      _ensureRunning();

      step = InstallStep.setupFirewall;
      yield InstallRunning(plan, step);
      output?.startStep();
      await _scripts.secureHost(vars);
      _ensureRunning();

      if (service.hasStartupScript) {
        step = InstallStep.startContainer;
        yield InstallRunning(plan, step);
        await runContainerStartup(
          _session,
          container: service.wireName,
          script: replaceVars(
            await _script(ContainerScript.startup, service),
            vars,
          ),
        );
        _ensureRunning();
        if (service.bindsPortOnStart) {
          await _ensureServiceListens(service, port);
        }
      }

      // Every config of the server is pointed at it next.
      if (service == ServiceContainer.amneziaDns) {
        step = InstallStep.startContainer;
        yield InstallRunning(plan, step);
        switch (await probeAmneziaDns(_session)) {
          // A cache just started is empty: its answer came from upstream.
          case DnsHealth.ready ||
              DnsHealth.upstreamUnchecked ||
              DnsHealth.upstreamUnconfirmed:
            break;
          case DnsHealth.upstreamClosed ||
              DnsHealth.upstreamUnanswered ||
              DnsHealth.upstreamSilent:
            throw const ServerFailure(
              ServerFailureReason.resolverUpstreamUnreachable,
            );
          // The data volume outlives a reinstall, recursion with it.
          case DnsHealth.rootsClosed || DnsHealth.rootsSilent:
            throw const ServerFailure(
              ServerFailureReason.resolverRecursionUnreachable,
            );
          case DnsHealth.dnssecBogus || DnsHealth.dnssecClock:
            throw const ServerFailure(
              ServerFailureReason.resolverDnssecRejected,
            );
          case DnsHealth.down:
            throw const ServerFailure(ServerFailureReason.resolverDown);
        }
        _ensureRunning();
      }

      final installed = <String, Object?>{
        ...prepared,
        if (service.defaultPort != null) ConfigKeys.port: port,
        ServiceSettingKeys.tProxyHttpPort: ?httpPort,
        ...readServiceReport(service, configured.output),
      };
      await writeServiceSnapshot(
        session: _session,
        service: service,
        settings: installed,
      );

      yield InstallSucceeded(
        server.withService(
          ContainerConfig(
            containerName: service.wireName,
            protocolConfig: OpaqueProtocolConfig(
              server: installed,
              client: const {},
              protocolName: service.settingsKey,
            ),
          ),
        ),
      );
    } on InstallationCancelled {
      yield const InstallCancelled();
    } on AppFailure catch (failure) {
      yield InstallFailed(plan, step, failure);
    }
  }

  Future<String> _script(ContainerScript script, ServiceContainer service) =>
      scripts.forFolder(script, service.scriptFolder);

  /// `docker exec -d` returns when the script is launched, not when it binds,
  /// and a crashed `start.sh` leaves the container up with no listener. Reads
  /// `/proc/net/tcp`(`6`) for a `0A` (LISTEN) socket on [port].
  Future<void> _ensureServiceListens(
    ServiceContainer service,
    String port,
  ) async {
    final hex = _listenPortHex(port);
    if (hex == null) return;
    final command =
        'sudo docker exec ${service.wireName} sh -c '
        '"cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | '
        'grep -iqE \':$hex [0-9A-Fa-f]+:[0-9A-Fa-f]+ 0A \' '
        '&& echo UP || echo DOWN"';
    for (var attempt = 0; attempt < listenCheckAttempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(listenCheckDelay);
        _ensureRunning();
      }
      final result = await _session.run(command);
      if (result.output.split('\n').map((line) => line.trim()).contains('UP')) {
        return;
      }
    }
    _logger.warning(
      '${service.wireName} bound no listener on $port after start',
    );
    throw const ServerFailure(ServerFailureReason.serviceNotListening);
  }

  /// `/proc/net/tcp` writes the port as uppercase four-digit hex.
  static String? _listenPortHex(String port) {
    final number = int.tryParse(port);
    if (number == null || number < 1 || number > 65535) return null;
    return number.toRadixString(16).toUpperCase().padLeft(4, '0');
  }

  void _ensureRunning() {
    _cancellation.ensureRunning();
  }
}

/// SFTP and SOCKS5 take their credentials as arguments, so they are made here.
Map<String, Object?> _withGeneratedCredentials(
  ServiceContainer service,
  Map<String, Object?> settings,
) {
  if (service != ServiceContainer.sftp &&
      service != ServiceContainer.socks5Proxy) {
    return settings;
  }
  final defaultUser = service == ServiceContainer.sftp
      ? ServiceDefaults.sftpUserName
      : ServiceDefaults.socks5UserName;
  return {
    ...settings,
    ConfigKeys.userName: switch (settings[ConfigKeys.userName]) {
      final String name when name.isNotEmpty => name,
      _ => defaultUser,
    },
    ConfigKeys.password: switch (settings[ConfigKeys.password]) {
      final String password when password.isNotEmpty => password,
      _ => newSecret(),
    },
  };
}

final RegExp _secretLine = RegExp(
  r'\[\*\]\s+Secret:\s+([0-9a-fA-F]{32})',
  caseSensitive: false,
);
final RegExp _tgLinkLine = RegExp(
  r'\[\*\]\s+tg://\s+link:\s+(tg://(?:web)?proxy\?\S+)',
);
final RegExp _tmeLinkLine = RegExp(
  r'\[\*\]\s+t\.me\s+link:\s+https://t\.me(/(?:web)?proxy\?\S+)',
);

/// Settings the configure script printed: the Telegram secret and links, or
/// the Tor site's onion address as the whole output.
Map<String, Object?> readServiceReport(
  ServiceContainer service,
  String output,
) => switch (service) {
  ServiceContainer.torWebsite => {
    ServiceSettingKeys.site: output.replaceAll('\n', '').trim(),
  },
  ServiceContainer.mtProxy => _telegramReport(
    output,
    secretKey: ServiceSettingKeys.mtProxySecret,
    tgLinkKey: ServiceSettingKeys.mtProxyTgLink,
    tmeLinkKey: ServiceSettingKeys.mtProxyTmeLink,
  ),
  ServiceContainer.telemt => _telegramReport(
    output,
    secretKey: ServiceSettingKeys.telemtSecret,
    tgLinkKey: ServiceSettingKeys.telemtTgLink,
    tmeLinkKey: ServiceSettingKeys.telemtTmeLink,
  ),
  ServiceContainer.tProxy => _telegramReport(
    output,
    secretKey: ServiceSettingKeys.tProxySecret,
    tgLinkKey: ServiceSettingKeys.tProxyTgLink,
    tmeLinkKey: ServiceSettingKeys.tProxyTmeLink,
  ),
  ServiceContainer.sftp ||
  ServiceContainer.socks5Proxy ||
  ServiceContainer.amneziaDns => const {},
};

Map<String, Object?> _telegramReport(
  String output, {
  required String secretKey,
  required String tgLinkKey,
  required String tmeLinkKey,
}) => {
  if (_secretLine.firstMatch(output) case final RegExpMatch match)
    secretKey: match.group(1)!,
  if (_tgLinkLine.firstMatch(output) case final RegExpMatch match)
    tgLinkKey: match.group(1)!,
  if (_tmeLinkLine.firstMatch(output) case final RegExpMatch match)
    tmeLinkKey: '$telegramLinkHost${match.group(1)!}',
};

/// `--nat-info` takes only IPv4. Given nothing, mtproto-proxy looks it up.
String _natAddressOf(String hostName) =>
    InternetAddress.tryParse(hostName)?.type == InternetAddressType.IPv4
    ? hostName
    : '';
