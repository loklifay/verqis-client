import 'package:material_ui/material_ui.dart';

import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_dialog.dart';
import 'app_modal.dart';
import 'app_text_field.dart';

/// Null is «dismissed», an empty string a cleared field.
Future<String?> showTextDialog(
  BuildContext context, {
  required String title,
  String? header,
  String? message,
  String? hint,
  String? current,
  bool obscureText = false,
  bool trim = true,
  PrivacyCategory? privacy,
  IconData? icon,
  String? subject,
}) => showAppDialog<String>(
  context: context,
  builder: (context) => _TextDialog(
    title: title,
    header: header,
    message: message,
    hint: hint,
    current: current,
    obscureText: obscureText,
    trim: trim,
    privacy: privacy,
    icon: icon ?? (obscureText ? AppIcons.textKey : AppIcons.rename),
    subject: subject,
  ),
);

/// Owns the controller: disposing it when `showDialog` returns would kill it
/// while the exit animation still builds the field.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.obscureText,
    required this.trim,
    required this.icon,
    this.subject,
    this.header,
    this.message,
    this.hint,
    this.current,
    this.privacy,
  });

  final String title;
  final bool obscureText;
  final bool trim;
  final String? header;
  final String? message;
  final String? hint;
  final String? current;
  final PrivacyCategory? privacy;
  final IconData icon;
  final String? subject;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() =>
      Navigator.of(context)
          .pop(widget.trim ? _controller.text.trim() : _controller.text);

  @override
  Widget build(BuildContext context) => AppDialog(
    title: widget.title,
    message: widget.message,
    icon: widget.icon,
    subject: widget.subject,
    content: AppTextField(
      controller: _controller,
      header: widget.header,
      hint: widget.hint,
      obscureText: widget.obscureText,
      privacy: widget.privacy,
      autofocus: true,
      onSubmitted: (_) => _submit(),
    ),
    answers: [
      AppAnswer.dismiss(
        label: MaterialLocalizations.of(context).cancelButtonLabel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      AppAnswer(
        label: AppLocalizations.of(context).commonApply,
        onPressed: _submit,
      ),
    ],
  );
}
