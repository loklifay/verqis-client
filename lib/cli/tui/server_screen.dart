import '../../core/result.dart';
import '../../data/config/awg_generator.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';

import 'accesses_screen.dart';
import 'app.dart';
import 'screen.dart';
import 'terminal.dart';
import 'text.dart';

final class TuiServerScreen extends TuiScreen {
  TuiServerScreen(this.app, this.server, this.group);

  final TuiApp app;
  final Server server;
  final ServerGroup? group;

  bool _active = false;

  @override
  String get title =>
      '${app.strings.screenServerDetails} · '
      '${app.commands.privacy.serverName(server, group: group)}';

  @override
  List<TuiRow> get rows => <TuiRow>[
    TuiRow.text(
      app.strings.serverDetailsHost,
      value: app.commands.privacy.host(server.hostName),
    ),
    TuiRow.text(app.strings.serverDetailsProtocol, value: _protocolWord),
    TuiRow.text(
      app.strings.serverDetailsContainers,
      value: '${server.containers.length}',
    ),
    TuiRow.blank,
    TuiRow(
      _active
          ? dim('● ${app.strings.cliActiveServer}')
          : app.strings.homeServerPick,
      selectable: !_active,
    ),
    TuiRow(app.strings.screenShare),
  ];

  @override
  List<String> get hints => <String>[
    '[↵] ${app.strings.cliChange}',
    '[←] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    final loaded = await app.workspace.loadServers();
    if (loaded case Success(:final value)) {
      _active = value.activeServerId == server.id;
    }
    if (cursor < 4) moveTo(4);
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async =>
      press.key == TuiKey.enter ? forward() : TuiOutcome.stay;

  @override
  Future<TuiOutcome> forward() async {
    switch (cursor) {
      case 4:
        await _activate();
        return TuiOutcome.stay;
      case 5:
        return TuiOutcome.push(TuiAccessesScreen(app, server, group));
      default:
        return TuiOutcome.stay;
    }
  }

  Future<void> _activate() async {
    if (await app.workspace.servers.markActive(server.id) case Success()) {
      await app.workspace.tellTheWindow();
      await load();
      app.say(
        '${app.strings.cliActiveServer}: '
        '${app.commands.privacy.serverName(server, group: group)}',
      );
    }
  }

  String get _protocolWord =>
      switch (server.defaultContainer?.container?.protocol) {
        VpnProtocol.awg => _awgWord,
        VpnProtocol.wireGuard => app.strings.serverProtocolWireGuard,
        VpnProtocol.xray => app.strings.serverProtocolXray,
        VpnProtocol.openVpn => app.strings.serverProtocolOpenVpn,
        null => dim(app.strings.serverStateNoProtocol),
        _ => app.strings.serverProtocolUnknown,
      };

  String get _awgWord {
    final name = app.strings.serverProtocolAwg;
    if (server.defaultContainer?.protocolConfig
        case final AwgProtocolConfig config) {
      if (awgVersionOfConfig(config) case final version?) {
        return app.strings.serverProtocolVersioned(
          protocol: name,
          version: version.wireName,
        );
      }
    }
    return name;
  }
}
