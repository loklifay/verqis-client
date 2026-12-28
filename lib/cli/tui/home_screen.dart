import 'dart:async';
import 'dart:math' as math;

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../core/units.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/storage/servers_repository.dart';
import '../../data/tunnel/tunnel_channel.dart';
import '../../data/tunnel/tunnel_status_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/server.dart';
import '../../shared/format/session_duration.dart';
import '../failure_text.dart';
import '../privacy.dart';
import '../runner.dart';
import 'app.dart';
import 'logs_screen.dart';
import 'rules_screen.dart';
import 'screen.dart';
import 'server_screen.dart';
import 'settings_screen.dart';
import 'terminal.dart';
import 'text.dart';

final class TuiHomeScreen extends TuiScreen {
  TuiHomeScreen(this.app);

  final TuiApp app;

  TunnelStatus _status = TunnelStatus.disconnected;
  TunnelStatistics? _statistics;
  ServersSnapshot _servers = ServersSnapshot.empty;
  AppFailure? _unloaded;

  /// Counted, since the rows above come and go with the session.
  int get _firstServer {
    final first = rows.indexWhere((row) => row.selectable);
    return first < 0 ? 0 : first;
  }

  @override
  String get title => app.strings.screenHome;

  @override
  bool get ticks => true;

  @override
  List<TuiRow> get rows {
    final privacy = app.commands.privacy;
    final groups = _servers.catalog.groupsByServer();
    return <TuiRow>[
      TuiRow.text(_stateLine(privacy)),
      if (_sessionLine.isNotEmpty) TuiRow.text(_sessionLine),
      if (_trafficLine.isNotEmpty) TuiRow.text(_trafficLine),
      TuiRow.blank,
      TuiRow.section(app.strings.screenServers),
      if (_unloaded case final AppFailure failure) ...[
        TuiRow.text(red(storageProblem(app.strings, failure).title)),
        TuiRow.text(dim(storageProblem(app.strings, failure).message)),
      ] else if (_servers.servers.isEmpty)
        TuiRow.text(dim(app.strings.serversEmptyTitle))
      else
        for (final server in _servers.servers)
          TuiRow(
            '${server.id == _servers.activeServerId ? '●' : ' '} '
            '${privacy.serverName(server, group: groups[server.id])}',
            value: dim(privacy.host(server.hostName)),
          ),
    ];
  }

  @override
  List<String> get hints => <String>[
    '[↵] ${app.strings.homeConnect}',
    '[d] ${app.strings.homeDisconnect}',
    '[p] ${app.strings.homePause}',
    '[→] ${app.strings.screenServerDetails}',
    '[s] ${app.strings.screenSettings}',
    '[t] ${app.strings.screenSiteSplit}',
    '[l] ${app.strings.screenLogging}',
    '[q] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    final loaded = await app.workspace.loadServers();
    switch (loaded) {
      case Success(:final value):
        _servers = value;
        _unloaded = null;
      case Failure(:final failure):
        _unloaded = failure;
    }
    _status = await _readStatus();
    await app.workspace.service.wantStatistics(wanted: true);
    moveTo(math.max(cursor, _firstServer));
  }

  @override
  void onNotification(String method, Map<String, Object?> params) {
    switch (method) {
      case ServiceProtocol.notifyState:
        _status = parseTunnelStatus(params);
      case ServiceProtocol.notifyStatistics:
        _statistics = parseTunnelStatistics(params);
      case ServiceProtocol.notifyError:
        app.say(
          describeFailure(app.strings, failureSaid(params)) ??
              app.strings.homeStateError,
        );
    }
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async {
    final chosen = _highlighted;
    if (press.key == TuiKey.enter) {
      if (chosen == null) return TuiOutcome.stay;
      app.say(app.strings.homeStateConnecting);
      final result = await app.commands.connect(chosen.id);
      app.say(result.lines.join(' '));
      await load();
      return TuiOutcome.stay;
    }
    switch (press.code) {
      case VirtualKey.d:
        app.say((await app.commands.disconnect()).lines.join(' '));
        _status = await _readStatus();
      case VirtualKey.p:
        await _pause();
      case VirtualKey.r:
        app.say((await app.commands.resume()).lines.join(' '));
        _status = await _readStatus();
      case VirtualKey.s:
        return TuiOutcome.push(TuiSettingsScreen(app));
      case VirtualKey.t:
        return TuiOutcome.push(TuiRulesScreen(app));
      case VirtualKey.l:
        return TuiOutcome.push(TuiLogsScreen(app));
      case VirtualKey.q:
        return TuiOutcome.quit;
    }
    return TuiOutcome.stay;
  }

  @override
  Future<TuiOutcome> forward() async {
    final chosen = _highlighted;
    if (chosen == null) return TuiOutcome.stay;
    return TuiOutcome.push(
      TuiServerScreen(app, chosen, _servers.catalog.groupOf(chosen.id)),
    );
  }

  Server? get _highlighted {
    final index = cursor - _firstServer;
    if (index < 0 || index >= _servers.servers.length) return null;
    return _servers.servers[index];
  }

  Future<void> _pause() async {
    final typed = await app.ask(app.strings.cliCommandPause);
    if (typed == null) return;
    final length = parseCliDuration(typed);
    if (length == null) {
      app.say(app.strings.cliBadDuration(value: typed));
      return;
    }
    app.say((await app.commands.pause(length)).lines.join(' '));
    _status = await _readStatus();
  }

  Future<TunnelStatus> _readStatus() async {
    try {
      final answer = await app.workspace.service.call(
        ServiceProtocol.methodStatus,
      );
      return parseTunnelStatus(answer);
    } on Object {
      return TunnelStatus.disconnected;
    }
  }

  String _stateLine(CliPrivacy privacy) {
    final active = _servers.servers
        .where((Server server) => server.id == _servers.activeServerId)
        .firstOrNull;
    final word = switch (_status.status) {
      ConnectionStatus.connecting ||
      ConnectionStatus.disconnected when _status.retryLeft != null => yellow(
        app.strings.homeStateReconnectingIn(
          left: formatCountdown(_status.retryLeft ?? Duration.zero),
        ),
      ),
      ConnectionStatus.connected when !_status.settling => green(
        app.strings.homeStateConnected,
      ),
      ConnectionStatus.connected ||
      ConnectionStatus.connecting => yellow(app.strings.homeStateConnecting),
      ConnectionStatus.disconnecting => yellow(
        app.strings.homeStateDisconnecting,
      ),
      ConnectionStatus.failed => red(app.strings.homeStateError),
      ConnectionStatus.disconnected => dim(app.strings.homeStateDisconnected),
    };
    final paused = _status.pauseLeft != null
        ? ' · ${app.strings.homeStatePaused}'
        : '';
    final name =
        app.commands.foreignSessionTitle(_status, active?.id, privacy) ??
        (active == null
            ? null
            : privacy.serverName(
                active,
                group: _servers.catalog.groupOf(active.id),
              ));
    return name == null ? '$word$paused' : '$word$paused · ${bold(name)}';
  }

  String get _sessionLine => _status.connectedFor > Duration.zero
      ? dim('${app.strings.homeSessionTotal}: ${_clock(_status.connectedFor)}')
      : '';

  String get _trafficLine {
    final statistics = _statistics;
    if (statistics == null || _status.status != ConnectionStatus.connected) {
      return '';
    }
    return dim(
      '↓ ${_volume(statistics.receivedBytes)}'
      '   ↑ ${_volume(statistics.sentBytes)}',
    );
  }

  String _volume(int bytes) {
    final scaled = scaleVolume(bytes);
    return switch (scaled.unit) {
      VolumeUnit.gigabytes => app.strings.unitGigabytes(value: scaled.value),
      VolumeUnit.megabytes => app.strings.unitMegabytes(value: scaled.value),
      VolumeUnit.kilobytes => app.strings.unitKilobytes(value: scaled.value),
    };
  }
}

String _clock(Duration length) {
  final minutes = length.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = length.inSeconds.remainder(60).toString().padLeft(2, '0');
  return length.inHours > 0
      ? '${length.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
}
