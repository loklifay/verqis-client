import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'sshd_guard.dart';

/// `00` is read before `50-cloudimg-settings.conf`, whose
/// `PasswordAuthentication yes` cloud images ship: sshd takes the first value.
const String sshPasswordAuthFile = '/etc/ssh/sshd_config.d/00-verqis-auth.conf';

const AppLogger _logger = AppLogger('ssh-password-login');

const String _begin = '# verqis-auth begin';
const String _end = '# verqis-auth end';

/// `ChallengeResponseAuthentication` rather than its newer name
/// `KbdInteractiveAuthentication`: OpenSSH before 8.7 knows only the first,
/// later ones take it as an alias. Without it PAM still takes a password.
const List<String> _directives = [
  'PasswordAuthentication no',
  'ChallengeResponseAuthentication no',
];

const SshdGuard sshPasswordAuthGuard = SshdGuard('verqis-ssh-auth-guard');

@immutable
final class SshPasswordAuthProbe {
  const SshPasswordAuthProbe({
    required this.passwordLogin,
    required this.includesDirectory,
    required this.declared,
    required this.systemd,
  });

  /// What sshd runs with, after every include: a password by either method.
  final bool passwordLogin;
  final bool includesDirectory;
  final bool declared;

  /// The guard is a systemd timer. Without one nothing here is offered.
  final bool systemd;
}

/// Read-only.
const String _passwordAuthProbeCommand = '''
echo "include=\$(grep -qsE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\\.d/\\*\\.conf' /etc/ssh/sshd_config && echo yes || echo no)"
echo "declared=\$( [ -L /etc/ssh/sshd_config ] && ! sudo test -w "\$(readlink -f /etc/ssh/sshd_config)" && echo yes || echo no)"
echo "systemd=\$(command -v systemd-run >/dev/null 2>&1 && echo yes || echo no)"
sudo sshd -T 2>/dev/null | grep -iE '^(passwordauthentication|kbdinteractiveauthentication|challengeresponseauthentication) '
''';

SshPasswordAuthProbe sshPasswordAuthProbeOf(String output) {
  var includes = false;
  var declared = false;
  var systemd = false;
  bool? passwordLogin;
  for (final line in output.split('\n')) {
    final words = line.trim().toLowerCase().split(RegExp(r'\s+'));
    if (words.length == 1) {
      if (words.single == 'include=yes') includes = true;
      if (words.single == 'declared=yes') declared = true;
      if (words.single == 'systemd=yes') systemd = true;
      continue;
    }
    if (words.length != 2) continue;
    if (const {
      'passwordauthentication',
      'kbdinteractiveauthentication',
      'challengeresponseauthentication',
    }.contains(words.first)) {
      passwordLogin = (passwordLogin ?? false) || words.last == 'yes';
    }
  }
  if (passwordLogin == null) {
    throw const ServerFailure(ServerFailureReason.sshConfigUnreadable);
  }
  return SshPasswordAuthProbe(
    passwordLogin: passwordLogin,
    includesDirectory: includes,
    declared: declared,
    systemd: systemd,
  );
}

Future<SshPasswordAuthProbe> probeSshPasswordAuth(SshSession session) async {
  final result = await session.run(_passwordAuthProbeCommand);
  return sshPasswordAuthProbeOf(result.output);
}

const String _reloadCommand =
    'for unit in ssh sshd; do systemctl is-active --quiet \$unit.service '
    '&& sudo systemctl reload \$unit.service; done; true\n';

/// Writes the directives. `sshd -t` and the reload are the caller's next steps.
String sshPasswordAuthOffCommand(SshPasswordAuthProbe probe) {
  if (probe.includesDirectory) {
    final lines = [
      '# Written by Verqis: keys only',
      ..._directives,
    ].map((line) => '"$line"').join(' ');
    return 'sudo mkdir -p /etc/ssh/sshd_config.d\n'
        'printf "%s\\n" $lines | sudo tee $sshPasswordAuthFile >/dev/null\n';
  }
  final block = [_begin, ..._directives, _end].join(r'\n');
  return 'sudo sed -i "1i $block" /etc/ssh/sshd_config\n';
}

/// Prints `valid` only when sshd would start with what is on disk.
const String _configTestCommand =
    'sudo sshd -t >/dev/null 2>&1 && echo valid\n';

/// Needs no probe and is harmless on a machine with nothing of ours, so the
/// paths that give the password back run it unconditionally. One command per
/// line and no single quote: the guard runs it inside them.
const String sshPasswordAuthOnCommand =
    'sudo rm -f $sshPasswordAuthFile\n'
    'sudo grep -q "^$_begin" /etc/ssh/sshd_config && '
    'sudo sed -i "/^$_begin/,/^$_end/d" /etc/ssh/sshd_config\n'
    '$_reloadCommand';

/// Off is proved by [login], a new session by key, before the guard stands
/// down. Anything short of that is taken back over [session].
Future<void> turnPasswordLoginOff({
  required SshSession session,
  required Future<SshSession> Function() login,
  ScriptRegistry scripts = const ScriptRegistry(),
}) async {
  final probe = await probeSshPasswordAuth(session);
  if (probe.declared) {
    throw const ServerFailure(ServerFailureReason.sshConfigDeclared);
  }
  await sshPasswordAuthGuard.arm(session, sshPasswordAuthOnCommand);
  await session.run(sshPasswordAuthOffCommand(probe));

  final AppFailure? refusal;
  final tested = await session.run(_configTestCommand);
  if (!tested.output.split('\n').any((line) => line.trim() == 'valid')) {
    refusal = const ServerFailure(ServerFailureReason.sshConfigInvalid);
  } else {
    await session.run(_reloadCommand);
    refusal = (await probeSshPasswordAuth(session)).passwordLogin
        ? const ServerFailure(ServerFailureReason.passwordLoginStillOn)
        : await _keyRefused(login, scripts);
  }

  if (refusal != null) {
    _logger.failure('Password sign-in is turned back on', refusal);
    await session.run(sshPasswordAuthOnCommand);
  }
  await sshPasswordAuthGuard.standDown(session);
  if (refusal != null) throw refusal;
}

/// Null when a new session gets in by the key alone.
Future<AppFailure?> _keyRefused(
  Future<SshSession> Function() login,
  ScriptRegistry scripts,
) async {
  SshSession? proof;
  try {
    proof = await login();
    await checkConnection(proof, scripts);
    return null;
  } on AppFailure catch (failure) {
    return failure;
  } finally {
    await proof?.close();
  }
}
