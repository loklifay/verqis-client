import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/domain/commands/app_command.dart';
import 'package:verqis_client/domain/commands/command_link.dart';

AppCommand? _commandOf(String link) => switch (parseCommandLink(link)) {
  CommandLink(:final command) => command,
  _ => null,
};

void main() {
  group('a verqis:// command link', () {
    test('names the tunnel commands by their bare word', () {
      expect(_commandOf('verqis://connect'), const ConnectCommand());
      expect(_commandOf('verqis://disconnect'), const DisconnectCommand());
      expect(_commandOf(' verqis://toggle/ '), const ToggleCommand());
    });

    test('names the server it switches to by id', () {
      expect(
        _commandOf('verqis://server/3f9a01c2'),
        const SwitchServerCommand('3f9a01c2'),
      );
    });

    test('opens the server list by its bare word', () {
      expect(_commandOf('verqis://servers'), const OpenServersCommand());
      expect(parseCommandLink('verqis://servers/a'), isA<BrokenCommandLink>());
    });

    test('names every section it resets', () {
      expect(
        _commandOf('verqis://reset?sections=rules,dns'),
        const ResetCommand({
          CommandResetSection.rules,
          CommandResetSection.dns,
        }),
      );
    });

    test('is refused when its arguments do not make the command', () {
      for (final link in [
        'verqis://server',
        'verqis://server/a/b',
        'verqis://connect/now',
        'verqis://reset',
        'verqis://reset?sections=',
        'verqis://reset?sections=rules,settings',
      ]) {
        expect(parseCommandLink(link), isA<BrokenCommandLink>(), reason: link);
      }
    });

    test('leaves keys and other links to the import', () {
      final key = encodeVpnLink('{"containers":[]}'.codeUnits)
          .replaceFirst('vpn://', 'verqis://');

      for (final text in [
        key,
        'verqis://eyJjb250YWluZXJzIjpbXX0',
        'verqis://Connect',
        'verqis://connected',
        'verqis://open',
        'verqis://open/com.example.office',
        'verqis://open?package=com.example.office&server=a',
        'vpn://connect',
        'https://example.com/connect',
      ]) {
        expect(parseCommandLink(text), isA<NotCommandLink>(), reason: text);
      }
    });

    test('reads back the link written for it', () {
      for (final command in const <AppCommand>[
        ConnectCommand(),
        DisconnectCommand(),
        ToggleCommand(),
        SwitchServerCommand('id with/slash'),
        OpenServersCommand(),
        ResetCommand({
          CommandResetSection.killSwitch,
          CommandResetSection.trustedNetworks,
        }),
      ]) {
        expect(_commandOf(commandLinkOf(command)), command);
      }
    });
  });
}
