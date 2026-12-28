import 'dart:io';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/port_forwarding_codec.dart';
import '../../data/install/access_release.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/container_scan.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/install/issue_access.dart';
import '../../data/share/issued_configs.dart';
import '../../data/share/share_export.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/server_patch.dart';
import '../failure_text.dart';
import '../privacy.dart';
import 'app.dart';
import 'screen.dart';
import 'terminal.dart';
import 'text.dart';
import '../../core/file_paths.dart';

/// Talks to the server over SSH, opening a session per action so an idle
/// terminal holds no connection.
final class TuiAccessesScreen extends TuiScreen {
  TuiAccessesScreen(this.app, this.server, this.group);

  final TuiApp app;
  final Server server;
  final ServerGroup? group;

  List<ServerClient> _clients = const <ServerClient>[];
  String? _failure;
  bool _reading = false;

  /// Registered on the server but not yet both kept and written out. `r` hands
  /// it over again.
  _Issued? _unhanded;

  @override
  String get title =>
      '${app.strings.screenShare} · '
      '${app.commands.privacy.serverName(server, group: group)}';

  @override
  List<TuiRow> get rows {
    final failure = _failure;
    if (_reading) return <TuiRow>[TuiRow.text(dim('...'))];
    if (failure != null) return <TuiRow>[TuiRow.text(red(failure))];
    if (_clients.isEmpty) {
      return <TuiRow>[TuiRow.text(dim(app.strings.commonNothingFound))];
    }
    final privacy = app.commands.privacy;
    return <TuiRow>[
      for (final client in _clients)
        TuiRow(
          privacy.accessName(client.name),
          value: _describe(client, privacy),
        ),
    ];
  }

  @override
  List<String> get hints => <String>[
    '[a] ${app.strings.commonAdd}',
    '[d] ${app.strings.commonDelete}',
    '[r] ${app.strings.commonRetry}',
    '[←] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    final container = server.defaultContainer?.container;
    if (container == null || server.credentials == null) {
      _failure = app.strings.serverStateNoProtocol;
      return;
    }
    _reading = true;
    _failure = null;
    app.redraw();
    try {
      _clients = await _withSession((session) async {
        requireRunning(await scanServer(session), container);
        return readClients(
          session: session,
          container: container,
          now: DateTime.now(),
        );
      });
    } on AppFailure catch (failure) {
      _failure = _failureText(failure);
    } finally {
      _reading = false;
    }
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async {
    switch (press.code) {
      case VirtualKey.a:
        await _issue();
      case VirtualKey.d:
        await _revoke();
      case VirtualKey.r:
        if (_unhanded case final _Issued issued) await _handOver(issued);
        await load();
    }
    return TuiOutcome.stay;
  }

  /// Writes a file rather than printing a screenful of `vpn://` base64.
  Future<void> _issue() async {
    final container = server.defaultContainer;
    final docker = container?.container;
    if (container == null || docker == null) return;
    final name = await app.ask(app.strings.serverRenameLabel);
    if (name == null || name.isEmpty) return;

    app.say('...');
    try {
      final issued = await _withSession(
        (session) => issueAndRegisterClient(
          session: session,
          container: docker,
          hostName: endpointAddressOf(server, container),
          serverConfig: container.protocolConfig,
          name: name,
          now: DateTime.now(),
        ),
      );
      await _handOver(
        _Issued(
          name: name,
          clientId: issued.clientId,
          config: ContainerConfig(
            containerName: container.containerName,
            protocolConfig: issued.config,
          ),
        ),
      );
    } on AppFailure catch (failure) {
      app.say(red(_failureText(failure)));
    }
    await load();
  }

  Future<void> _handOver(_Issued issued) async {
    _unhanded = issued;
    if (!issued.remembered) {
      if (await _remember(issued.clientId, issued.config) case Failure()) {
        app.say(red(app.strings.failureStorageWriteFailed));
        return;
      }
      issued.remembered = true;
    }
    final File file;
    try {
      file = _write(issued.name, issued.config);
    } on FileSystemException catch (error) {
      app.say(red('${app.strings.failureStorageWriteFailed} ${error.message}'));
      return;
    }
    _unhanded = null;
    // The file is named after the access.
    app.say(app.commands.privacy.accessName(file.path));
  }

  String _failureText(AppFailure failure) =>
      describeFailure(app.strings, failure) ?? '$failure';

  Future<void> _revoke() async {
    final client = _highlighted;
    final docker = server.defaultContainer?.container;
    if (client == null || docker == null) return;
    final ContainerConfig? stored;
    try {
      stored = await _storedContainer();
    } on AppFailure catch (failure) {
      app.say(red(_failureText(failure)));
      return;
    }
    final forwarding = decodePortForwarding(
      stored?.settingsOfPatch(ServerPatchId.portForwarding) ?? const {},
    );
    final rules = forwarding.rulesTo(client.addresses);
    if (!await app.confirm(
      <String>[
        '${app.strings.commonDelete} '
            '${app.commands.privacy.accessName(client.name)}',
        if (rules.isNotEmpty)
          app.strings.clientsRevokePorts(
            ports: formatPortList([for (final rule in rules) ...rule.ports]),
          ),
        if (client.addresses.any(forwarding.grants.containsKey))
          app.strings.clientsRevokePortGrant,
      ].join('. '),
    )) {
      return;
    }
    app.say('...');
    try {
      await _withSession((session) => _revokeOver(session, docker, client));
    } on AppFailure catch (failure) {
      app.say(red(_failureText(failure)));
    }
    await load();
  }

  /// The order the window keeps: the ports first, the conditions last.
  Future<void> _revokeOver(
    SshSession session,
    DockerContainer docker,
    ServerClient client,
  ) async {
    final stored = await _storedContainer();
    if (stored == null) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }
    final clientIds = {client.clientId};
    final addresses = {
      ...client.addresses,
      ...await addressesOfAccesses(
        session: session,
        container: docker,
        clientIds: clientIds,
      ),
    };
    final closed = await closePortsTo(
      session: session,
      container: stored,
      docker: docker,
      addresses: addresses,
    );
    await _keep(stored, closed);
    await revokeClient(
      session: session,
      container: docker,
      clientId: client.clientId,
    );
    await _keep(
      closed,
      await dropConditionsOf(
        session: session,
        container: closed,
        docker: docker,
        clientIds: clientIds,
        addresses: addresses,
      ),
    );
  }

  /// As stored now: [server] is what it was when the screen opened.
  Future<ContainerConfig?> _storedContainer() async {
    final name = server.defaultContainer?.containerName;
    return switch (await app.workspace.loadServers()) {
      Success(:final value) when name != null =>
        value.servers.withId(server.id)?.tunnelContainerNamed(name),
      Success() => null,
      Failure(:final failure) => throw failure,
    };
  }

  Future<void> _keep(ContainerConfig before, ContainerConfig after) async {
    if (identical(before, after)) return;
    final saved = await app.workspace.servers.edit(
      server.id,
      (stored) => stored.withContainer(after),
    );
    if (saved case Failure(:final failure)) throw failure;
    await app.workspace.tellTheWindow();
  }

  /// Kept as the window keeps it, or the private key could not be shown again.
  Future<Result<void>> _remember(
    String? clientId,
    ContainerConfig config,
  ) async {
    if (clientId == null) return const Result.success(null);
    final saved = await app.workspace.issued.update(
      (issued) => issued.added(
        IssuedAccess(
          serverId: server.id,
          containerName: config.containerName,
          clientId: clientId,
        ),
        config,
      ),
    );
    if (saved is Success) await app.workspace.tellTheWindow();
    return saved;
  }

  File _write(String name, ContainerConfig config) {
    // One container, no credentials: a way in, not the machine.
    final payload = amneziaPayload(
      server.copyWith(name: name, containers: <ContainerConfig>[config]),
    );
    final file = File(
      pathIn(app.workspace.handoverDirectory.path, payload.fileName),
    );
    file.writeAsStringSync(payload.fileText);
    return file;
  }

  ServerClient? get _highlighted =>
      cursor >= 0 && cursor < _clients.length ? _clients[cursor] : null;

  Future<T> _withSession<T>(Future<T> Function(SshSession session) work) =>
      app.workspace.withServerSession(server, work);

  String _describe(ServerClient client, CliPrivacy privacy) => <String>[
    if (client.deviceName case final String device)
      dim(privacy.deviceName(device)),
    if (client.expiresAt case final DateTime until)
      yellow(until.toIso8601String().substring(0, 10)),
    if (client.paused) dim(app.strings.clientsPaused),
  ].join('  ');
}

final class _Issued {
  _Issued({required this.name, required this.clientId, required this.config});

  final String name;
  final String? clientId;
  final ContainerConfig config;
  bool remembered = false;
}
