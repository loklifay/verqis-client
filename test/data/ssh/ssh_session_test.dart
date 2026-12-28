@TestOn('vm')
library;

import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('script splitting', () {
    test('a backslash joins the line with the next one', () {
      final commands = splitScript('first \\\nsecond\nthird');

      expect(commands, ['first \\\nsecond', 'third']);
    });

    test('comments and empty lines are dropped', () {
      final commands = splitScript('# a comment\n\nreal command\n');

      expect(commands, ['real command']);
    });

    test('carriage returns do not reach the server', () {
      final commands = splitScript('one\r\ntwo\r\n');

      expect(commands, ['one', 'two']);
    });

    test('the sudo check travels as a single command', () async {
      const registry = ScriptRegistry();

      final commands = splitScript(
        await registry.shared(SharedScript.checkUserInSudo),
      );

      expect(commands, hasLength(1));
    });

    test('the firewall script travels as several', () async {
      const registry = ScriptRegistry();

      final commands = splitScript(
        await registry.shared(SharedScript.setupHostFirewall),
      );

      expect(commands.length, greaterThan(1));
      expect(commands.any((command) => command.startsWith('#')), isFalse);
    });
  });

  group('what the remote shell is handed', () {
    test('the exec request is one word, whatever the login shell is', () {
      expect(remoteShell.trim().split(RegExp(r'\s')), hasLength(1));
    });

    test('a command becomes a line of its own', () {
      expect(shellInput('uname -a'), 'uname -a\n');
    });

    test('a command that is already a line is not given a second one', () {
      expect(shellInput('uname -a\n'), 'uname -a\n');
    });

    test('a continued command keeps its continuation', () async {
      const registry = ScriptRegistry();
      final commands = splitScript(
        await registry.shared(SharedScript.checkUserInSudo),
      );

      expect(shellInput(commands.single), endsWith('fi\n'));
      expect(shellInput(commands.single), contains('\\\n'));
    });
  });

  group('command output', () {
    test('stdout and stderr are read together', () {
      const result = SshCommandResult(
        stdout: 'out',
        stderr: 'err',
        exitCode: 0,
      );

      expect(result.output, 'outerr');
    });
  });
}
