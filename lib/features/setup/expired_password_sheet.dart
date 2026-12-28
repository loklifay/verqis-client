import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';

/// [currentPassword] is null unless the sheet asked for it.
typedef PasswordChange = Future<Result<ServerCredentials>> Function(
  String newPassword,
  String? currentPassword,
);

/// The credentials that open the machine after [change], or null when the
/// sheet was left. [asksCurrent] adds a field for the password the app does
/// not hold, of an account it signs in to by key.
Future<ServerCredentials?> showExpiredPasswordSheet(
  BuildContext context, {
  required PasswordChange change,
  bool asksCurrent = false,
}) => showAppSheet<ServerCredentials>(
  context: context,
  title: AppLocalizations.of(context).sshPasswordChange,
  builder: (context) =>
      _ExpiredPasswordSheet(change: change, asksCurrent: asksCurrent),
);

class _ExpiredPasswordSheet extends StatefulWidget {
  const _ExpiredPasswordSheet({
    required this.change,
    required this.asksCurrent,
  });

  final PasswordChange change;
  final bool asksCurrent;

  @override
  State<_ExpiredPasswordSheet> createState() => _ExpiredPasswordSheetState();
}

class _ExpiredPasswordSheetState extends State<_ExpiredPasswordSheet> {
  final TextEditingController _current = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _repeat = TextEditingController();
  bool _mismatch = false;
  bool _changing = false;
  AppFailure? _failure;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  /// Not trimmed: a space is a character of a password.
  Future<void> _submit() async {
    final password = _password.text;
    final current = widget.asksCurrent ? _current.text : null;
    if (password.isEmpty || current == '' || _changing) return;
    if (password != _repeat.text) {
      setState(() => _mismatch = true);
      return;
    }
    setState(() {
      _changing = true;
      _failure = null;
    });
    final result = await widget.change(password, current);
    if (!mounted) return;
    switch (result) {
      case Success(:final value):
        Navigator.of(context).pop(value);
      case Failure(:final failure):
        setState(() {
          _changing = false;
          _failure = failure;
        });
    }
  }

  void _edited(String _) {
    if (_mismatch || _failure != null) {
      setState(() {
        _mismatch = false;
        _failure = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final failure = _failure;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asksCurrent) ...[
          AppTextField(
            header: l10n.sshPasswordChangeCurrent,
            controller: _current,
            obscureText: true,
            revealable: true,
            autofocus: true,
            enabled: !_changing,
            privacy: PrivacyCategory.secrets,
            textInputAction: TextInputAction.next,
            onChanged: _edited,
          ),
          SizedBox(height: spacing.sm),
        ],
        AppTextField(
          header: l10n.sshPasswordChangeNew,
          controller: _password,
          obscureText: true,
          revealable: true,
          autofocus: !widget.asksCurrent,
          enabled: !_changing,
          privacy: PrivacyCategory.secrets,
          textInputAction: TextInputAction.next,
          onChanged: _edited,
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.sshPasswordChangeRepeat,
          controller: _repeat,
          obscureText: true,
          revealable: true,
          enabled: !_changing,
          privacy: PrivacyCategory.secrets,
          errorText: _mismatch ? l10n.sshPasswordChangeMismatch : null,
          textInputAction: TextInputAction.done,
          onChanged: _edited,
          onSubmitted: (_) => _submit(),
        ),
        SizedBox(height: spacing.md),
        AppBanner(
          kind: AppMessageKind.info,
          message: l10n.sshPasswordChangeNote,
        ),
        if (failure != null) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.error,
            message: failure.localized(l10n),
          ),
        ],
        SizedBox(height: spacing.lg),
        AppButton(
          label: l10n.sshPasswordChangeSubmit,
          expand: true,
          loading: _changing,
          onPressed: _changing ? null : _submit,
        ),
      ],
    );
  }
}

class ExpiredPasswordBanner extends StatelessWidget {
  const ExpiredPasswordBanner({
    required this.holder,
    required this.onChange,
    super.key,
  });

  final PasswordHolder holder;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      title: switch (holder) {
        PasswordHolder.server => l10n.sshPasswordExpiredTitle,
        PasswordHolder.jumpHost => l10n.sshJumpPasswordExpiredTitle,
      },
      message: switch (holder) {
        PasswordHolder.server => l10n.sshPasswordExpiredMessage,
        PasswordHolder.jumpHost => l10n.sshJumpPasswordExpiredMessage,
      },
      action: AppButton(
        label: l10n.sshPasswordChange,
        variant: AppButtonVariant.text,
        onPressed: onChange,
      ),
    );
  }
}
