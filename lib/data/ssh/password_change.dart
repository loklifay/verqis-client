import 'package:dartssh2/dartssh2.dart';

import '../../core/errors.dart';

/// sshd's own words on every channel of an account whose password must change,
/// in English whatever the server's locale.
bool saysPasswordExpired(String output) =>
    output.contains('Your password has expired');

final RegExp _asksCurrent = RegExp(
  r'\b(current|old)\b|текущ|стар',
  caseSensitive: false,
);

/// Answers `passwd`, which sshd runs on a PTY in place of any command while
/// the password is expired. Prompts are told apart by what they ask for and
/// not by their order: root is not asked for the current password.
final class PasswdDialogue {
  PasswdDialogue({required this.current, required this.replacement});

  /// Null for an account signed in by key: a prompt for it is then refused.
  final String? current;
  final String replacement;

  final StringBuffer _line = StringBuffer();
  final List<String> _heard = [];
  bool _announced = false;
  int _currentAsked = 0;
  int _replacementAsked = 0;

  /// Lines before it are sshd's warning, not what `passwd` said.
  int? _firstAnswerAt;

  /// Set once a prompt comes back that was already answered. The channel is
  /// then closed.
  bool refused = false;

  /// What to type after [chunk], or null while no prompt waits.
  String? hear(String chunk) {
    for (final char in chunk.split('')) {
      if (char == '\n' || char == '\r') {
        _endLine();
      } else {
        _line.write(char);
      }
    }
    final prompt = _line.toString().trim();
    if (refused || !prompt.endsWith(':')) return null;
    _line.clear();
    final asksCurrent = _asksCurrent.hasMatch(prompt);
    final asked = asksCurrent ? ++_currentAsked : ++_replacementAsked;
    final answer = asksCurrent ? current : replacement;
    if (answer == null || asked > (asksCurrent ? 1 : 2)) {
      refused = true;
      return null;
    }
    _firstAnswerAt ??= _heard.length;
    return answer;
  }

  void _endLine() {
    final line = _line.toString().trim();
    _line.clear();
    if (line.isEmpty) return;
    if (saysPasswordExpired(line)) _announced = true;
    _heard.add(line);
  }

  /// Null when the password was changed, otherwise why not.
  SshFailure? outcome(int? exitCode) {
    _endLine();
    if (!_announced) return const SshFailure(SshFailureReason.commandFailed);
    if (!refused && exitCode == 0) return null;
    final said = _heard
        .skip(_firstAnswerAt ?? _heard.length)
        .toSet()
        .join('\n');
    return SshFailure(
      SshFailureReason.newPasswordRejected,
      said: said.isEmpty ? null : said,
    );
  }
}

final RegExp _asksNew = RegExp(r'\bnew\b|нов', caseSensitive: false);

final RegExp _asksPassword = RegExp(r'password|пароль', caseSensitive: false);

/// A password change asked for inside the sign-in, by RFC 4252 §8 (OpenSSH
/// never sends it) or by PAM over keyboard-interactive. Without a [replacement]
/// the sign-in fails as [SshFailureReason.passwordExpired].
final class SignInPasswordChange {
  SignInPasswordChange(this.current, {this.replacement});

  final String current;
  final String? replacement;

  bool _asked = false;
  String? _refusal;
  int _passwordAsked = 0;
  int _currentAsked = 0;
  int _replacementAsked = 0;

  /// The password has been changed by the time the sign-in succeeds.
  bool get changed => _asked && replacement != null && _refusal == null;

  SSHChangePasswordResponse? answer(String prompt) {
    final replacement = this.replacement;
    if (_asked && replacement != null) _refusal = prompt.trim();
    final first = !_asked;
    _asked = true;
    if (replacement == null || !first) return null;
    return SSHChangePasswordResponse(current, replacement);
  }

  /// Null gives keyboard-interactive up: a prompt that is not for a password,
  /// such as a one-time code, or a password asked again, which was wrong.
  List<String>? answerPrompts(SSHUserInfoRequest request) {
    final answers = <String>[];
    for (final prompt in request.prompts) {
      final text = prompt.promptText;
      if (_asksNew.hasMatch(text)) {
        _asked = true;
        final replacement = this.replacement;
        if (replacement == null) return null;
        if (++_replacementAsked > 2) {
          _refusal = _saidBefore(text, request.instruction);
          return null;
        }
        answers.add(replacement);
      } else if (_asksCurrent.hasMatch(text)) {
        if (++_currentAsked > 1) return null;
        answers.add(current);
      } else if (_asksPassword.hasMatch(text)) {
        if (++_passwordAsked > 1) return null;
        answers.add(current);
      } else {
        return null;
      }
    }
    return answers;
  }

  /// PAM puts its refusal on the lines above the prompt it asks again.
  static String _saidBefore(String prompt, String instruction) => [
    instruction,
    ...prompt.split('\n')..removeLast(),
  ].map((line) => line.trim()).where((line) => line.isNotEmpty).join('\n');

  /// Why the sign-in failed, when the change is the reason.
  SshFailure? get failure {
    if (!_asked) return null;
    if (replacement == null) {
      return const SshFailure(SshFailureReason.passwordExpired);
    }
    final refusal = _refusal;
    if (refusal == null) return null;
    return SshFailure(
      SshFailureReason.newPasswordRejected,
      said: refusal.isEmpty ? null : refusal,
    );
  }
}
