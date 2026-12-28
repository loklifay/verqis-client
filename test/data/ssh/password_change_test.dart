import 'package:dartssh2/dartssh2.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/password_change.dart';
import 'package:flutter_test/flutter_test.dart';

/// What sshd of Debian 13 prints on a PTY before it runs `passwd`.
const String _warning =
    'WARNING: Your password has expired.\r\n'
    'You must change your password now and log in again!\r\n';

/// Feeds [chunks] as they came from the server and keeps what was typed.
List<String> _talk(PasswdDialogue dialogue, List<String> chunks) => [
  for (final chunk in chunks) ?dialogue.hear(chunk),
];

void main() {
  group('the expiry warning', () {
    test('is what sshd prints on a channel with no terminal', () {
      expect(
        saysPasswordExpired(
          'WARNING: Your password has expired.\n'
          'Password change required but no TTY available.\n',
        ),
        isTrue,
      );
    });

    test('is not any word about a password', () {
      expect(saysPasswordExpired('sudo: a password is required\n'), isFalse);
    });
  });

  group('passwd', () {
    test('root is asked only for the new password, twice', () {
      final dialogue = PasswdDialogue(current: 'old', replacement: 'new');

      final typed = _talk(dialogue, [
        _warning,
        'New password: ',
        '\r\nRetype new password: ',
        '\r\n',
        'passwd: password updated successfully\r\n',
      ]);

      expect(typed, ['new', 'new']);
      expect(dialogue.outcome(0), isNull);
    });

    test('an account is asked for its current password first', () {
      final dialogue = PasswdDialogue(current: 'old', replacement: 'new');

      final typed = _talk(dialogue, [
        _warning,
        'Changing password for alice.\r\nCurrent password: ',
        '\r\n',
        'New password: ',
        '\r\nRetype new password: ',
        '\r\n',
        'passwd: password updated successfully\r\n',
      ]);

      expect(typed, ['old', 'new', 'new']);
      expect(dialogue.outcome(0), isNull);
    });

    test('a new password asked for again is refused in passwd\'s words', () {
      final dialogue = PasswdDialogue(current: 'old', replacement: 'abc');

      final typed = _talk(dialogue, [
        _warning,
        'Changing password for alice.\r\nCurrent password: ',
        '\r\n',
        'New password: ',
        '\r\nRetype new password: ',
        '\r\nYou must choose a longer password.\r\n',
        'New password: ',
      ]);

      expect(typed, ['old', 'abc', 'abc']);
      expect(dialogue.refused, isTrue);
      expect(
        dialogue.outcome(null),
        const SshFailure(
          SshFailureReason.newPasswordRejected,
          said: 'You must choose a longer password.',
        ),
      );
    });

    test('a failed exit is a refusal with what passwd said', () {
      final dialogue = PasswdDialogue(current: 'wrong', replacement: 'new');

      _talk(dialogue, [
        _warning,
        'Changing password for alice.\r\nCurrent password: ',
        '\r\n',
        'passwd: Authentication token manipulation error\r\n'
            'passwd: password unchanged\r\n',
      ]);

      expect(
        dialogue.outcome(10),
        const SshFailure(
          SshFailureReason.newPasswordRejected,
          said:
              'passwd: Authentication token manipulation error\n'
              'passwd: password unchanged',
        ),
      );
    });

    test('an account signed in by key has no current password to give', () {
      final dialogue = PasswdDialogue(current: null, replacement: 'new');

      final typed = _talk(dialogue, [
        _warning,
        'Changing password for alice.\r\nCurrent password: ',
      ]);

      expect(typed, isEmpty);
      expect(dialogue.refused, isTrue);
    });

    test('a channel sshd did not hand to passwd changed nothing', () {
      final dialogue = PasswdDialogue(current: 'old', replacement: 'new');

      _talk(dialogue, ['\r\n']);

      expect(
        dialogue.outcome(0),
        const SshFailure(SshFailureReason.commandFailed),
      );
    });
  });

  group('a change asked for inside the sign-in', () {
    test('without a new password, the sign-in fails as expired', () {
      final change = SignInPasswordChange('old');

      expect(change.answer('Password expired'), isNull);
      expect(
        change.failure,
        const SshFailure(SshFailureReason.passwordExpired),
      );
      expect(change.changed, isFalse);
    });

    test('with one, the old and the new are sent once', () {
      final change = SignInPasswordChange('old', replacement: 'new');

      final response = change.answer('Password expired');

      expect(response?.oldPassword, 'old');
      expect(response?.newPassword, 'new');
      expect(change.changed, isTrue);
      expect(change.failure, isNull);
    });

    test('asked again, the new one was refused in the server\'s words', () {
      final change = SignInPasswordChange('old', replacement: 'new');

      change.answer('Password expired');

      expect(change.answer('Password too short'), isNull);
      expect(
        change.failure,
        const SshFailure(
          SshFailureReason.newPasswordRejected,
          said: 'Password too short',
        ),
      );
      expect(change.changed, isFalse);
    });

    test('a server that never asks leaves the sign-in alone', () {
      final change = SignInPasswordChange('old', replacement: 'new');

      expect(change.failure, isNull);
      expect(change.changed, isFalse);
    });
  });

  group('keyboard-interactive', () {
    /// One prompt at a time, as PAM on Debian 13 sends them.
    SSHUserInfoRequest prompt(String text, {String instruction = ''}) =>
        SSHUserInfoRequest('', instruction, [SSHUserInfoPrompt(text, false)]);

    test('the password is given where PAM asks for it', () {
      final change = SignInPasswordChange('old');

      expect(change.answerPrompts(prompt('Password: ')), ['old']);
      expect(change.answerPrompts(SSHUserInfoRequest('', '', [])), isEmpty);
      expect(change.failure, isNull);
    });

    test('an expired one ends the sign-in as expired', () {
      final change = SignInPasswordChange('old');

      change.answerPrompts(prompt('Password: '));

      expect(
        change.answerPrompts(
          prompt(
            'You are required to change your password immediately '
            '(administrator enforced).\nNew password: ',
          ),
        ),
        isNull,
      );
      expect(
        change.failure,
        const SshFailure(SshFailureReason.passwordExpired),
      );
    });

    test('the new one is given twice, the current one where asked', () {
      final change = SignInPasswordChange('old', replacement: 'new');

      final typed = [
        change.answerPrompts(prompt('Password: ')),
        change.answerPrompts(prompt('Current password: ')),
        change.answerPrompts(prompt('New password: ')),
        change.answerPrompts(prompt('Retype new password: ')),
      ];

      expect(typed, [
        ['old'],
        ['old'],
        ['new'],
        ['new'],
      ]);
      expect(change.changed, isTrue);
    });

    test('asked for a third time, the new one was refused in PAM\'s words', () {
      final change = SignInPasswordChange('old', replacement: 'old');

      change.answerPrompts(prompt('Password: '));
      change.answerPrompts(prompt('New password: '));
      change.answerPrompts(prompt('Retype new password: '));

      expect(
        change.answerPrompts(
          prompt('The password has not been changed.\nNew password: '),
        ),
        isNull,
      );
      expect(
        change.failure,
        const SshFailure(
          SshFailureReason.newPasswordRejected,
          said: 'The password has not been changed.',
        ),
      );
    });

    test('a password asked again was wrong, and is not sent twice', () {
      final change = SignInPasswordChange('wrong');

      change.answerPrompts(prompt('Password: '));

      expect(change.answerPrompts(prompt('Password: ')), isNull);
    });

    test('a one-time code is not a password to give', () {
      final change = SignInPasswordChange('old');

      expect(change.answerPrompts(prompt('Verification code: ')), isNull);
    });
  });
}
