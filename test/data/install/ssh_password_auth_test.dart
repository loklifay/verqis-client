import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/ssh_password_auth.dart';

/// `sshd -T` of OpenSSH 10 on Debian 13, with the lines the probe adds.
const String _debian =
    'include=yes\ndeclared=no\nsystemd=yes\n'
    'passwordauthentication yes\nkbdinteractiveauthentication no\n';

void main() {
  group('the probe', () {
    test('a password by either method is password sign-in', () {
      final probe = sshPasswordAuthProbeOf(
        'include=yes\nsystemd=yes\n'
        'passwordauthentication no\nkbdinteractiveauthentication yes\n',
      );

      expect(probe.passwordLogin, isTrue);
    });

    test('OpenSSH before 8.7 names keyboard-interactive the old way', () {
      final probe = sshPasswordAuthProbeOf(
        'include=no\nsystemd=yes\n'
        'passwordauthentication no\nchallengeresponseauthentication no\n',
      );

      expect(probe.passwordLogin, isFalse);
      expect(probe.includesDirectory, isFalse);
    });

    test('a stock Debian machine takes a password', () {
      final probe = sshPasswordAuthProbeOf(_debian);

      expect(probe.passwordLogin, isTrue);
      expect(probe.includesDirectory, isTrue);
      expect(probe.systemd, isTrue);
      expect(probe.declared, isFalse);
    });

    test('nothing from sshd -T is not taken for an answer', () {
      expect(
        () => sshPasswordAuthProbeOf('include=yes\nsystemd=yes\n'),
        throwsA(const ServerFailure(ServerFailureReason.sshConfigUnreadable)),
      );
    });
  });

  group('turning it off', () {
    test('writes a file read before the cloud image\'s own', () {
      final command = sshPasswordAuthOffCommand(
        sshPasswordAuthProbeOf(_debian),
      );

      expect(command, contains(sshPasswordAuthFile));
      expect(sshPasswordAuthFile, contains('/00-'));
      expect(command, contains('PasswordAuthentication no'));
      expect(command, contains('ChallengeResponseAuthentication no'));
    });

    test('without the include, goes at the top of sshd_config', () {
      final command = sshPasswordAuthOffCommand(
        sshPasswordAuthProbeOf(_debian.replaceFirst('include=yes', '')),
      );

      expect(command, contains('sed -i "1i'));
      expect(command, contains('/etc/ssh/sshd_config'));
    });

    test('is undone by a command the guard can quote', () {
      expect(sshPasswordAuthOnCommand, isNot(contains("'")));
      expect(sshPasswordAuthOnCommand, contains('rm -f $sshPasswordAuthFile'));
      expect(
        sshPasswordAuthGuard.armCommand(sshPasswordAuthOnCommand),
        contains('--unit=${sshPasswordAuthGuard.unit}'),
      );
    });
  });
}
