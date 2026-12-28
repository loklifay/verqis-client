import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app/version.dart';
import '../core/errors.dart';
import '../core/result.dart';
import '../core/units.dart';
import '../data/desktop/service_client.dart';
import '../data/desktop/service_protocol.dart';
import '../data/geo/geo_service_tables.dart';
import '../data/geo/geo_store.dart';
import '../data/geo/provider_geo_store.dart';
import '../data/network/network_servers_config.dart';
import '../data/platform/host_capabilities.dart' as capabilities;
import '../data/settings/preference_reader.dart';
import '../data/settings/session_preferences.dart';
import '../data/traffic/profile_policy.dart';
import '../data/traffic/rule_list_store.dart';
import '../data/traffic/split_driver_status.dart';
import '../data/tunnel/readable_tunnel_config.dart';
import '../data/tunnel/tunnel_channel.dart';
import '../data/tunnel/tunnel_status_codec.dart';
import '../domain/connection/connection_state.dart';
import '../data/storage/servers_repository.dart';
import '../domain/protocol/vpn_protocol.dart';
import '../domain/server/server.dart';
import '../domain/server/server_catalog.dart';
import '../domain/traffic/provider_rules.dart';
import '../domain/traffic/traffic_rule.dart';
import 'failure_text.dart';
import '../shared/format/session_duration.dart';
import 'l10n/cli_strings.g.dart';
import 'privacy.dart';
import 'result.dart';
import 'workspace.dart';

/// After this `connect` reports whatever state it sees, not a failure.
const Duration _settleWithin = Duration(seconds: 45);

/// Counters arrive once a second.
const Duration _sampleWithin = Duration(milliseconds: 1500);

/// Commands return a [CliResult], and the entry point picks lines or JSON.
final class CliCommands {
  CliCommands(
    this.workspace,
    this.strings, {
    this._privacy,
    this._settles = _settleWithin,
  });

  final CliWorkspace workspace;
  final CliStrings strings;
  final CliPrivacy? _privacy;
  final Duration _settles;

  /// Read again on every use: the TUI's settings screen can turn it on.
  CliPrivacy get privacy =>
      _privacy ??
      CliPrivacy(storedPrivacy(MapPreferences(workspace.preferences.read())));

  Future<CliResult> status() async {
    final TunnelStatus status;
    switch (await _status()) {
      case Success(:final value):
        status = value;
      case Failure(:final failure):
        return CliResult.failure(_describe(failure));
    }
    final servers = await _snapshot();
    final active = _activeOf(servers);
    final connected = status.status == ConnectionStatus.connected;
    final statistics = connected ? await _firstSample() : null;
    final split = connected ? await askSplitDriver(workspace.service) : null;
    final privacy = this.privacy;

    return CliResult(
      lines: [
        _headOf(status, active, servers?.catalog, privacy),
        if (status.connectedFor > Duration.zero)
          '${strings.homeSessionTotal}: ${_clock(status.connectedFor)}',
        if (statistics != null)
          '${strings.homeDownload}: ${_volume(statistics.receivedBytes)}'
              ' · ${strings.homeUpload}: ${_volume(statistics.sentBytes)}',
        if (split?.partial ?? false)
          '${strings.screenAppSplit}: ${strings.appSplitPartialTitle}',
      ],
      data: <String, Object?>{
        ..._stateData(status, active, servers?.catalog, privacy),
        if (statistics != null) ...<String, Object?>{
          'receivedBytes': statistics.receivedBytes,
          'sentBytes': statistics.sentBytes,
        },
        if (split != null && split.answered) 'splitPartial': split.partial,
      },
    );
  }

  /// A line per change of state until [until] completes, the first being the
  /// state at the start. Ends with a failure when the service goes away.
  Future<CliResult> watch({
    required void Function(CliResult change) emit,
    required Future<void> until,
  }) async {
    final ended = Completer<CliResult>();
    Map<String, Object?>? last;
    final servers = await _snapshot();

    void show(TunnelStatus status) {
      final active = _activeOf(servers);
      final privacy = this.privacy;
      final data = _stateData(status, active, servers?.catalog, privacy)
        ..remove('forMillis');
      if (_sameMap(data, last)) return;
      last = data;
      emit(
        CliResult(
          lines: [_headOf(status, active, servers?.catalog, privacy)],
          data: data,
        ),
      );
    }

    // The answer comes on another connection, so a pushed state may be newer.
    var pushed = false;
    final changes = workspace.service.notifications.listen((notification) {
      if (notification.method != ServiceProtocol.notifyState) return;
      pushed = true;
      show(parseTunnelStatus(notification.params));
    });
    var reached = false;
    final presence = workspace.service.statuses.listen((service) {
      if (service == ServiceStatus.ready) reached = true;
      if (service == ServiceStatus.unavailable &&
          reached &&
          !ended.isCompleted) {
        ended.complete(
          CliResult.failure(strings.failureTunnelServiceUnavailable),
        );
      }
    });
    try {
      final answer = await workspace.service.call(ServiceProtocol.methodStatus);
      if (!pushed) show(parseTunnelStatus(answer));
    } on AppFailure catch (failure) {
      await changes.cancel();
      await presence.cancel();
      return CliResult.failure(_describe(failure));
    }
    unawaited(
      until.then((_) {
        if (!ended.isCompleted) ended.complete(const CliResult());
      }),
    );
    try {
      return await ended.future;
    } finally {
      await changes.cancel();
      await presence.cancel();
    }
  }

  Future<CliResult> list() async => switch (await workspace.loadServers()) {
    Success(:final value) => _listed(value),
    Failure(:final failure) => _unloaded(failure),
  };

  CliResult _listed(ServersSnapshot servers) {
    if (servers.servers.isEmpty) {
      return CliResult(lines: [strings.serversEmptyTitle]);
    }
    final privacy = this.privacy;
    final groups = servers.catalog.groupsByServer();
    final byId = servers.servers.byId();
    String nameOf(Server server) =>
        privacy.serverName(server, group: groups[server.id]);
    final width = '${servers.servers.length}'.length;
    final numbers = {
      for (final (index, server) in servers.servers.indexed)
        server.id: index + 1,
    };
    String line(Server server, {required bool inGroup}) => [
      '${numbers[server.id]}'.padLeft(width),
      server.id == servers.activeServerId ? '*' : ' ',
      if (inGroup) ' ',
      nameOf(server),
      _protocolWord(server),
      privacy.host(server.hostName),
      if (server.id == servers.activeServerId) '(${strings.cliActiveServer})',
    ].join(' ');

    // Numbered in the order the window shows, so a group opens in place.
    return CliResult(
      lines: [
        for (final entry in servers.catalog.entries)
          ...switch (entry) {
            ServerEntry(:final serverId) => [
              if (byId[serverId] case final Server server)
                line(server, inGroup: false),
            ],
            GroupEntry(:final group) => [
              '${' ' * (width + 3)}${privacy.groupName(group)}:',
              for (final id in group.pinnedFirst(group.serverIds, (id) => id))
                if (byId[id] case final Server server)
                  line(server, inGroup: true),
            ],
          },
      ],
      data: <String, Object?>{
        'servers': [
          for (final server in servers.servers)
            <String, Object?>{
              'number': numbers[server.id],
              'id': server.id,
              'name': nameOf(server),
              'host': privacy.host(server.hostName),
              'protocol': server.defaultContainer?.container?.protocol.wireName,
              'active': server.id == servers.activeServerId,
              if (groups[server.id] case final group?)
                'group': privacy.groupName(group),
            },
        ],
      },
    );
  }

  /// A named server becomes the active one, so the window agrees.
  Future<CliResult> connect(String? name) async {
    final ServersSnapshot servers;
    switch (await workspace.loadServers()) {
      case Success(:final value):
        servers = value;
      case Failure(:final failure):
        return _unloaded(failure);
    }
    final chosen = _chosen(servers, name);
    if (chosen == null) return _notFound(name);

    // Checked before anything is stopped, so the running tunnel survives a failure.
    final Map<String, Object?> config;
    switch (await _configFor(chosen, servers)) {
      case Failure(:final failure):
        return _refused(failure);
      case Success(:final value):
        config = value;
    }

    // The service refuses a start over a live tunnel, after ending any pause.
    var status = await _status();
    if (status case Success(
      value: TunnelStatus(status: ConnectionStatus.disconnecting),
    )) {
      if (await _untilDown(stop: false) case final CliResult refusal) {
        return refusal;
      }
      status = await _status();
    }
    final TunnelStatus seen;
    switch (status) {
      case Success(:final value):
        seen = value;
      case Failure(:final failure):
        return CliResult.failure(_describe(failure));
    }
    final live =
        seen.pauseLeft == null &&
        (seen.status == ConnectionStatus.connected ||
            seen.status == ConnectionStatus.connecting);
    if (live) {
      final ours =
          seen.session?.belongsTo(chosen.id) ??
          chosen.id == servers.activeServerId;
      if (ours) {
        return _settled(
          chosen,
          servers,
          seen.isUp
              ? Result.success(seen)
              : await _waitForSession(startedHere: false),
        );
      }
    }
    // Before the stop, so a failure leaves the live session as it is.
    try {
      await _handTables(config);
    } on AppFailure catch (failure) {
      return CliResult.failure(_describe(failure));
    }
    if (live) {
      if (await _untilDown(stop: true) case final CliResult refusal) {
        return refusal;
      }
    }

    // After the stop, so an open window does not raise the new server too.
    var raised = servers;
    if (chosen.id != servers.activeServerId) {
      switch (await workspace.servers.markActive(chosen.id)) {
        case Failure(:final failure):
          return _unloaded(failure);
        case Success(:final value):
          raised = value;
      }
      await workspace.tellTheWindow();
    }
    return _start(chosen, raised, config);
  }

  /// Read-only, with secrets hidden as the window shows them.
  Future<CliResult> config(String? name) async {
    final ServersSnapshot servers;
    switch (await workspace.loadServers()) {
      case Success(:final value):
        servers = value;
      case Failure(:final failure):
        return _unloaded(failure);
    }
    final chosen = _chosen(servers, name);
    if (chosen == null) return _notFound(name);
    if (privacy.hidesConfig) {
      return CliResult.failure(strings.cliConfigHiddenByPrivacy);
    }

    switch (await _configFor(chosen, servers)) {
      case Failure(:final failure):
        return _refused(failure);
      case Success(:final value):
        final readable = readableTunnelConfig(value);
        return CliResult(
          lines: const JsonEncoder.withIndent('  ')
              .convert(readable)
              .split('\n'),
          data: <String, Object?>{
            'server': chosen.name,
            'serverId': chosen.id,
            'config': readable,
          },
        );
    }
  }

  /// Confirms nothing it did not hear from the service: an unanswered status
  /// is a failure, not a tunnel that is down.
  Future<CliResult> disconnect() async {
    final TunnelStatus status;
    switch (await _status()) {
      case Success(:final value):
        status = value;
      case Failure(:final failure):
        return CliResult.failure(_describe(failure));
    }
    // Sent with nothing up too: a window that lowered the session itself raises it again otherwise.
    if (status.status == ConnectionStatus.disconnected) {
      return _call(
        ServiceProtocol.methodStop,
        lines: [
          if (status.pauseLeft == null &&
              status.retryLeft == null &&
              !status.networkHeld)
            strings.cliNothingToDisconnect
          else
            strings.homeStateDisconnected,
        ],
        data: <String, Object?>{'state': ConnectionStatus.disconnected.name},
      );
    }
    // Answered once it is down: the service refuses a connect to a session still stopping.
    if (await _untilDown(stop: true) case final CliResult refusal) {
      return refusal;
    }
    return CliResult(
      lines: [strings.homeStateDisconnected],
      data: <String, Object?>{'state': ConnectionStatus.disconnected.name},
    );
  }

  Future<CliResult> toggle() async => switch (await _status()) {
    Failure(:final failure) => CliResult.failure(_describe(failure)),
    Success(
      value: TunnelStatus(
        status: ConnectionStatus.connected || ConnectionStatus.connecting,
      ),
    ) =>
      await disconnect(),
    Success() => await connect(null),
  };

  /// An unreadable policy refuses the pause: guessing «open» would lift a
  /// kill switch the person set to hold through it.
  Future<CliResult> pause(Duration length) async {
    final bool open;
    switch (await workspace.traffic.load()) {
      case Success(:final value):
        open = value.pauseLeavesNetworkOpen;
      case Failure(:final failure):
        return _unloaded(failure);
    }
    final until = DateTime.now().add(length);
    return _call(
      ServiceProtocol.methodPause,
      params: <String, Object?>{
        'untilMillis': until.millisecondsSinceEpoch,
        'openNetwork': open,
      },
      lines: [
        open ? strings.homeStatePausedOpen : strings.homeStatePausedClosed,
      ],
      data: <String, Object?>{'pausedUntil': until.toIso8601String()},
    );
  }

  /// Back now on the session the pause took down, waited for as [connect]
  /// waits.
  Future<CliResult> resume() async {
    final TunnelStatus status;
    switch (await _status()) {
      case Success(:final value):
        status = value;
      case Failure(:final failure):
        return CliResult.failure(_describe(failure));
    }
    if (status.pauseLeft == null) {
      return CliResult(lines: [strings.cliNothingToResume]);
    }
    final session = status.session;
    final servers = await _snapshot();
    final paused = servers?.servers
        .where(
          (Server server) =>
              session?.belongsTo(server.id) ??
              server.id == servers.activeServerId,
        )
        .firstOrNull;

    final settled = _waitForSession();
    try {
      await workspace.service.call(ServiceProtocol.methodPauseResume);
    } on AppFailure catch (failure) {
      settled.ignore();
      return CliResult.failure(_describe(failure));
    }
    return _settled(paused, servers, await settled);
  }

  Future<CliResult> logs(int lines) async {
    try {
      final answer = await workspace.service.call(ServiceProtocol.methodLog);
      final said = answer['lines'];
      final all = <String>[
        if (said is List)
          for (final line in said)
            if (line is String) line,
      ];
      final tail = privacy.logLines(
        all.length <= lines ? all : all.sublist(all.length - lines),
      );
      return CliResult(lines: tail, data: <String, Object?>{'lines': tail});
    } on AppFailure catch (failure) {
      return CliResult.failure(_describe(failure));
    }
  }

  /// `legacy` is Skia, `default` Impeller. Takes effect at the next start.
  CliResult renderer(String? name) {
    if (!capabilities.hasRendererChoice) {
      return CliResult.failure(strings.cliRendererUnsupported);
    }
    final choice = workspace.renderer;
    final legacy = switch (name) {
      null => choice.legacy,
      'legacy' => true,
      'default' => false,
      _ => null,
    };
    if (legacy == null) {
      return CliResult.failure(
        strings.cliBadRenderer(value: name ?? ''),
        code: CliExit.usage,
      );
    }
    if (name != null && !choice.setLegacy(legacy: legacy)) {
      return CliResult.failure(strings.failureStorageWriteFailed);
    }
    return CliResult(
      lines: [
        legacy ? strings.cliRendererLegacy : strings.cliRendererDefault,
        if (name != null) strings.cliRendererNextStart,
      ],
      data: <String, Object?>{'renderer': legacy ? 'legacy' : 'default'},
    );
  }

  Future<CliResult> version() async {
    String? service;
    try {
      final answer = await workspace.service.call(
        ServiceProtocol.methodVersion,
      );
      if (answer['service'] case final String version) service = version;
    } on AppFailure {
      // A missing service is reported by the absent line below.
    }
    return CliResult(
      lines: [
        'verqis $appVersion',
        if (service != null) 'verqis-service $service',
      ],
      data: <String, Object?>{
        'application': appVersion,
        'service': service,
        'protocol': ServiceProtocol.version,
      },
    );
  }

  Future<CliResult> gui(List<String> arguments) async {
    final executable = workspace.window;
    if (!executable.existsSync()) {
      return CliResult.failure(strings.cliGuiMissing, code: CliExit.notFound);
    }
    try {
      await Process.start(
        executable.path,
        arguments,
        mode: ProcessStartMode.detached,
        workingDirectory: executable.parent.path,
      );
    } on ProcessException catch (error) {
      return CliResult.failure('${strings.cliGuiFailed}: ${error.message}');
    }
    return CliResult(data: <String, Object?>{'started': executable.path});
  }

  CliResult help() => CliResult(
    lines: [
      strings.cliUsage,
      '',
      '${strings.cliCommands}:',
      ..._describeAll(<String, String>{
        'status': strings.cliCommandStatus,
        'watch': strings.cliCommandWatch,
        'list': strings.cliCommandList,
        'connect [server|N]': strings.cliCommandConnect,
        'config [server]': strings.cliCommandConfig,
        'disconnect': strings.cliCommandDisconnect,
        'toggle': strings.cliCommandToggle,
        'pause <30m>': strings.cliCommandPause,
        'resume': strings.cliCommandResume,
        'logs': strings.cliCommandLogs,
        'tui': strings.cliCommandTui,
        'mcp': strings.cliCommandMcp,
        'mcp token add <name> --level L': strings.cliCommandMcpToken,
        'mcp on|off': strings.cliCommandMcpSwitch,
        'gui': strings.cliCommandGui,
        if (capabilities.hasRendererChoice)
          'renderer [legacy|default]': strings.cliCommandRenderer,
        'version': strings.cliCommandVersion,
        'help': strings.cliCommandHelp,
      }),
      '',
      '${strings.cliOptions}:',
      ..._describeAll(<String, String>{
        '--json': strings.cliOptionJson,
        '--lines <n>': strings.cliOptionLines,
      }),
    ],
  );

  List<String> _describeAll(Map<String, String> entries) {
    final width = entries.keys
        .map((name) => name.length)
        .reduce((a, b) => a > b ? a : b);
    return [
      for (final entry in entries.entries)
        '  ${entry.key.padRight(width)}  ${entry.value}',
    ];
  }

  Future<CliResult> _start(
    Server server,
    ServersSnapshot servers,
    Map<String, Object?> config,
  ) async {
    final settled = _waitForSession();
    try {
      await workspace.service.call(
        ServiceProtocol.methodStart,
        <String, Object?>{'config': config},
      );
    } on AppFailure catch (failure) {
      settled.ignore();
      return CliResult.failure(_describe(failure));
    }
    return _settled(server, servers, await settled);
  }

  /// A reinstalled service has lost its copy of the tables while no window
  /// was open to send them back.
  Future<void> _handTables(Map<String, Object?> config) async {
    final (:tables, :lists) = sessionFilesIn(config);
    final service = ServiceGeoTables(workspace.service);
    Future<Directory> root() async => workspace.directory;
    await mirrorGeoTablesToService(service, GeoTablesStore(root));
    await handProviderTablesToService(
      service,
      ProviderGeoTablesStore(root),
      tables,
    );
    await handRuleListsToService(
      ServiceRuleLists(workspace.service),
      RuleListStore(root),
      lists,
    );
  }

  /// Names the session the service reports, which is [asked] unless a network
  /// rule or another client raised a different one meanwhile. [asked] is null
  /// for a session no stored server owns.
  CliResult _settled(
    Server? asked,
    ServersSnapshot? servers,
    Result<TunnelStatus> settled,
  ) {
    final TunnelStatus status;
    switch (settled) {
      case Success(:final value):
        status = value;
      case Failure(:final failure):
        return CliResult.failure(_describe(failure));
    }
    final session = status.session;
    final server = session == null || session.belongsTo(asked?.id)
        ? asked
        : servers?.servers
              .where((Server server) => session.belongsTo(server.id))
              .firstOrNull;
    final name = server != null
        ? _nameOf(server, servers?.catalog, privacy)
        : foreignSessionTitle(status, null, privacy);
    return CliResult(
      code: status.isUp ? CliExit.ok : CliExit.failed,
      lines: [
        <String>[_stateWord(status), ?name].join(' · '),
      ],
      data: <String, Object?>{
        'state': status.status.name,
        'server': name,
        'serverId': server?.id,
      },
    );
  }

  /// Null once the tunnel is down, otherwise the result to answer with. Without
  /// [stop] it waits out a stop somebody else sent.
  Future<CliResult?> _untilDown({required bool stop}) async {
    final down = Completer<void>();
    final subscription = workspace.service.notifications.listen((notification) {
      if (notification.method != ServiceProtocol.notifyState) return;
      final status = parseTunnelStatus(notification.params);
      if (status.status == ConnectionStatus.disconnected && !down.isCompleted) {
        down.complete();
      }
    });
    try {
      if (stop) {
        await workspace.service.call(ServiceProtocol.methodStop);
      } else {
        switch (await _status()) {
          case Failure(:final failure):
            return CliResult.failure(_describe(failure));
          // It came down between the first look and the subscription.
          case Success(
            value: TunnelStatus(status: ConnectionStatus.disconnected),
          ):
            return null;
          case Success():
        }
      }
      await down.future.timeout(_settles);
      return null;
    } on AppFailure catch (failure) {
      return CliResult.failure(_describe(failure));
    } on TimeoutException {
      return CliResult.failure(strings.homeStateDisconnecting);
    } finally {
      await subscription.cancel();
    }
  }

  /// [startedHere] is a start sent by this command: the service says it is
  /// down while it clears a pause and the kill switch ahead of it.
  Future<Result<TunnelStatus>> _waitForSession({
    bool startedHere = true,
  }) async {
    final settled = Completer<Result<TunnelStatus>>();
    var underWay = !startedHere;
    AppFailure? refused;
    void note(TunnelStatus status) {
      final resting = switch (status.status) {
        ConnectionStatus.connected => status.isUp,
        ConnectionStatus.failed => true,
        ConnectionStatus.disconnected => underWay,
        _ => false,
      };
      if (status.status == ConnectionStatus.connecting) underWay = true;
      if (resting && !settled.isCompleted) {
        final failure = refused;
        settled.complete(
          failure == null || status.status == ConnectionStatus.connected
              ? Result.success(status)
              : Result.failure(failure),
        );
      }
    }

    final subscription = workspace.service.notifications.listen((notification) {
      switch (notification.method) {
        case ServiceProtocol.notifyError:
          refused = failureSaid(notification.params);
        case ServiceProtocol.notifyState:
          note(parseTunnelStatus(notification.params));
      }
    });
    try {
      // It may have come up between the first look and the subscription.
      if (!startedHere) {
        switch (await _status()) {
          case Success(:final value):
            note(value);
          case final failure:
            return failure;
        }
      }
      return await settled.future.timeout(_settles, onTimeout: () => _status());
    } finally {
      await subscription.cancel();
    }
  }

  Future<TunnelStatistics?> _firstSample() async {
    final sample = Completer<TunnelStatistics>();
    final subscription = workspace.service.notifications.listen((notification) {
      if (notification.method != ServiceProtocol.notifyStatistics) return;
      if (!sample.isCompleted) {
        sample.complete(parseTunnelStatistics(notification.params));
      }
    });
    try {
      await workspace.service.wantStatistics(wanted: true);
      return await sample.future.timeout(
        _sampleWithin,
        onTimeout: () => throw TimeoutException(null),
      );
    } on Object {
      return null;
    } finally {
      await subscription.cancel();
      await workspace.service.wantStatistics(wanted: false);
    }
  }

  /// For the checks the console runs beside the commands, which read a
  /// service that does not answer as a tunnel that is not up.
  Future<TunnelStatus> tunnelStatus() async => switch (await _status()) {
    Success(:final value) => value,
    Failure() => TunnelStatus.disconnected,
  };

  /// Null when no sample came in time.
  Future<TunnelStatistics?> sample() => _firstSample();

  Future<Result<TunnelStatus>> _status() async {
    try {
      final answer = await workspace.service.call(ServiceProtocol.methodStatus);
      return Result.success(parseTunnelStatus(answer));
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  Future<ServersSnapshot?> _snapshot() async {
    final loaded = await workspace.loadServers();
    return switch (loaded) {
      Success(:final value) => value,
      Failure() => null,
    };
  }

  /// The reason and the system's code go to `--json` too: the words alone
  /// cannot tell a keychain that did not answer from one that is wrong.
  CliResult _unloaded(AppFailure failure) {
    final (:title, :message) = storageProblem(strings, failure);
    return CliResult(
      code: CliExit.failed,
      lines: [title, message],
      data: <String, Object?>{
        'error': title,
        if (failure is StorageFailure) ...{
          'reason': failure.reason.name,
          if (failure.detail case final String detail) 'detail': detail,
        },
      },
    );
  }

  Server? _chosen(ServersSnapshot servers, String? name) => name == null
      ? servers.servers
            .where((Server server) => server.id == servers.activeServerId)
            .firstOrNull
      : _find(servers, name);

  /// What `connect` raises [chosen] with and `config` prints, as the window
  /// sends it. An unreadable rule set store refuses only a server whose set is
  /// marked on.
  Future<Result<Map<String, Object?>>> _configFor(
    Server chosen,
    ServersSnapshot servers,
  ) async {
    final CliSession session;
    switch (await workspace.session()) {
      case Success(:final value):
        session = value;
      case Failure(:final failure):
        return Result.failure(failure);
    }
    final ruleSets = switch (await workspace.providerRules.load()) {
      Success(:final value) => value,
      Failure() => null,
    };
    final settings = session.settings;
    Result<Map<String, Object?>> configOf(
      Server server, {
      String? containerName,
    }) {
      final group = servers.catalog.groupOf(server.id);
      final List<TrafficRule> providerRules;
      switch (ruleSetsOfSession(
        ruleSets,
        marked: servers.ownersWithSetOn,
        serverId: server.id,
        groupId: group?.id,
      )) {
        case Success(:final value):
          providerRules = value;
        case Failure(:final failure):
          return Result.failure(failure);
      }
      return settings.configFor(
        server,
        profile: sessionProfile(
          session.profiles,
          servers.catalog,
          server,
          containerName: containerName,
        ),
        servers: servers.servers,
        containerName: containerName,
        fromSource: group?.isManaged ?? false,
        subscriptionResolvers: group?.subscription?.serverResolvers ?? const [],
        providerRules: providerRules,
      );
    }

    final built = configOf(chosen);
    return withNetworkServers(
      built,
      rules: session.networkServers,
      servers: servers.servers.byId(),
      configOf: (other, {containerName}) =>
          other.id == chosen.id && chosen.entersBy(containerName)
          ? built
          : configOf(other, containerName: containerName),
    );
  }

  /// A document that would not open says which and why, as `list` does.
  CliResult _refused(AppFailure failure) => failure is StorageFailure
      ? _unloaded(failure)
      : CliResult.failure(_describe(failure));

  CliResult _notFound(String? name) => name == null
      ? CliResult.failure(strings.homeNoServer, code: CliExit.notFound)
      : CliResult.failure(
          strings.cliUnknownServer(name: name),
          code: CliExit.notFound,
        );

  /// A name or id first, so a server called `2` is not taken for the second.
  Server? _find(ServersSnapshot servers, String name) {
    final needle = name.toLowerCase();
    for (final server in servers.servers) {
      if (server.name.toLowerCase() == needle || server.id == name) {
        return server;
      }
    }
    if (int.tryParse(name) case final int number
        when number >= 1 && number <= servers.servers.length) {
      return servers.servers[number - 1];
    }
    for (final server in servers.servers) {
      if (server.name.toLowerCase().startsWith(needle) ||
          server.hostName.toLowerCase() == needle) {
        return server;
      }
    }
    return null;
  }

  Future<CliResult> _call(
    String method, {
    Map<String, Object?>? params,
    required List<String> lines,
    required Map<String, Object?> data,
  }) async {
    try {
      await workspace.service.call(method, params);
      return CliResult(lines: lines, data: data);
    } on AppFailure catch (failure) {
      return CliResult.failure(_describe(failure));
    }
  }

  String _stateWord(TunnelStatus status) {
    if (status.pauseLeft != null) return strings.homeStatePaused;
    if (status.retryLeft case final left?) {
      return strings.homeStateReconnectingIn(left: formatCountdown(left));
    }
    return switch ((status.status, status.stage)) {
      (ConnectionStatus.connecting, ConnectingStage.reconnecting) =>
        strings.homeStateReconnecting,
      (ConnectionStatus.connecting, ConnectingStage.waitingForNetwork) =>
        strings.homeStateWaitingForNetwork,
      (ConnectionStatus.connected, _) when !status.settling =>
        strings.homeStateConnected,
      (ConnectionStatus.connected || ConnectionStatus.connecting, _) =>
        strings.homeStateConnecting,
      (ConnectionStatus.disconnecting, _) => strings.homeStateDisconnecting,
      (ConnectionStatus.failed, _) => strings.homeStateError,
      (ConnectionStatus.disconnected, _) => strings.homeStateDisconnected,
    };
  }

  /// The running session's name when it is not the server chosen here, null
  /// when it is or when the service names none.
  String? foreignSessionTitle(
    TunnelStatus status,
    String? activeServerId,
    CliPrivacy privacy,
  ) {
    final session = status.session;
    if (session == null || session.belongsTo(activeServerId)) return null;
    return switch (session.name) {
      final String name => privacy.sessionName(session, name),
      null => _protocolWordOf(session.protocol),
    };
  }

  /// The state word and whose session it is.
  String _headOf(
    TunnelStatus status,
    Server? active,
    ServerCatalog? catalog,
    CliPrivacy privacy,
  ) => [
    _stateWord(status),
    ?foreignSessionTitle(status, active?.id, privacy) ??
        (active == null ? null : _nameOf(active, catalog, privacy)),
  ].join(' · ');

  String _nameOf(Server server, ServerCatalog? catalog, CliPrivacy privacy) =>
      privacy.serverName(server, group: catalog?.groupOf(server.id));

  Map<String, Object?> _stateData(
    TunnelStatus status,
    Server? active,
    ServerCatalog? catalog,
    CliPrivacy privacy,
  ) {
    return <String, Object?>{
      'state': status.status.name,
      'settling': status.settling,
      'reconnecting': status.stage == ConnectingStage.reconnecting,
      'waitingForNetwork': status.stage == ConnectingStage.waitingForNetwork,
      'server': active == null ? null : _nameOf(active, catalog, privacy),
      'serverId': active?.id,
      'forMillis': status.connectedFor.inMilliseconds,
      'pausedUntil': switch (status.pauseLeft) {
        final left? => DateTime.now().add(left).toIso8601String(),
        null => null,
      },
      'retryAt': switch (status.retryLeft) {
        final left? => DateTime.now().add(left).toIso8601String(),
        null => null,
      },
      'killSwitch': status.killSwitch.name,
      'networkHeld': status.networkHeld,
      'network': status.network.name,
      if (status.session case final RunningSession session)
        'session': <String, Object?>{
          'serverId': session.serverId,
          'container': session.container,
          'name': switch (session.name) {
            final String name => privacy.sessionName(session, name),
            null => null,
          },
          'protocol': session.protocol?.wireName,
          if (session.ipv6 case final ipv6?) 'ipv6': ipv6.name,
          if (session.resolver case final resolver?)
            'resolver': <String, Object?>{
              'address': switch (resolver.address) {
                final String address => privacy.host(address),
                null => null,
              },
              'transport': resolver.transport?.name,
              'systemDns': resolver.systemDns,
            },
        },
      if (status.killSwitchPrograms > 0)
        'killSwitchPrograms': status.killSwitchPrograms,
    };
  }

  Server? _activeOf(ServersSnapshot? servers) => servers?.servers
      .where((Server server) => server.id == servers.activeServerId)
      .firstOrNull;

  String _protocolWord(Server server) =>
      _protocolWordOf(server.defaultContainer?.container?.protocol);

  String _protocolWordOf(VpnProtocol? protocol) => switch (protocol) {
    VpnProtocol.awg => strings.serverProtocolAwg,
    VpnProtocol.wireGuard => strings.serverProtocolWireGuard,
    VpnProtocol.xray => strings.serverProtocolXray,
    VpnProtocol.openVpn => strings.serverProtocolOpenVpn,
    VpnProtocol.local => strings.localSessionName,
    _ => strings.serverProtocolUnknown,
  };

  String _volume(int bytes) {
    final scaled = scaleVolume(bytes);
    return switch (scaled.unit) {
      VolumeUnit.gigabytes => strings.unitGigabytes(value: scaled.value),
      VolumeUnit.megabytes => strings.unitMegabytes(value: scaled.value),
      VolumeUnit.kilobytes => strings.unitKilobytes(value: scaled.value),
    };
  }

  String _describe(AppFailure failure) =>
      describeFailure(strings, failure) ?? strings.failureTunnelStartFailed;
}

String _clock(Duration length) {
  final minutes = length.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = length.inSeconds.remainder(60).toString().padLeft(2, '0');
  final hours = length.inHours;
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

bool _sameMap(Map<String, Object?> one, Map<String, Object?>? other) =>
    other != null && jsonEncode(one) == jsonEncode(other);
