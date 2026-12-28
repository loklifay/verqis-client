import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/server_screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';

import 'tui_harness.dart';

void main() {
  late TuiHarness harness;

  setUp(() => harness = TuiHarness());

  tearDown(() => harness.close());

  Future<void> openServer(String name) async => harness.open(
    TuiServerScreen(harness.app, await harness.server(name), null),
  );

  test('the card says where the server is and what it speaks', () async {
    await openServer('Office');

    expect(harness.console.text, contains('203.0.113.10'));
    expect(
      harness.console.text,
      contains(
        harness.strings.serverProtocolVersioned(
          protocol: harness.strings.serverProtocolAwg,
          version: '1.0',
        ),
      ),
    );

    await harness.quit();
  });

  test('a server that is not the active one is made active on Enter', () async {
    await openServer('Office');

    await harness.console.key(TuiKey.enter);

    expect(await harness.activeServerId(), 'office');
    expect(
      harness.console.text,
      contains('${harness.strings.cliActiveServer}: Office'),
    );
    await harness.fixture.service.heard(ServiceProtocol.methodReload);
    expect(harness.methods, contains(ServiceProtocol.methodReload));

    await harness.quit();
  });

  test('the active server offers its accesses first', () async {
    await openServer('Home');

    expect(
      harness.console.text,
      contains('● ${harness.strings.cliActiveServer}'),
    );
    await harness.console.key(TuiKey.enter);

    expect(
      harness.console.screen.first,
      contains('${harness.strings.screenShare} · Home'),
    );

    await harness.quit();
  });
}
