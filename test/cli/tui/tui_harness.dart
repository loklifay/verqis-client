import 'dart:io';

import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/cli/tui/app.dart';
import 'package:verqis_client/cli/tui/screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/domain/server/server.dart';

import '../cli_fixture.dart';
import 'fake_console.dart';

final class TuiHarness {
  TuiHarness._(this.fixture, this.console, this.app);

  factory TuiHarness({
    Map<String, Object?>? servers,
    Directory? handover,
    File? preferences,
  }) {
    final fixture = CliFixture(
      servers: servers,
      handover: handover,
      preferences: preferences,
    );
    final console = FakeConsole();
    return TuiHarness._(
      fixture,
      console,
      TuiApp(
        terminal: console,
        workspace: fixture.workspace,
        commands: fixture.commands(),
        strings: CliStrings.of('en'),
      ),
    );
  }

  final CliFixture fixture;
  final FakeConsole console;
  final TuiApp app;

  Future<void> running = Future<void>.value();

  CliStrings get strings => app.strings;

  List<String> get methods => <String>[
    for (final request in fixture.service.requests) '${request['method']}',
  ];

  Future<void> open(TuiScreen screen) async {
    running = app.run(screen);
    await console.settle();
  }

  Future<void> quit() async {
    await console.key(TuiKey.quit);
    await running;
  }

  Future<Server> server(String name) async =>
      switch (await fixture.workspace.loadServers()) {
        Success(:final value) => value.servers.firstWhere(
          (Server server) => server.name == name,
        ),
        Failure() => throw StateError('the stored servers would not read'),
      };

  Future<String?> activeServerId() async =>
      switch (await fixture.workspace.loadServers()) {
        Success(:final value) => value.activeServerId,
        Failure() => null,
      };

  Future<void> close() async {
    console.dispose();
    await fixture.close();
  }
}
