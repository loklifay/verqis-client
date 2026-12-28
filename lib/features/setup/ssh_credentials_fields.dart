import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/privacy_providers.dart';
import 'ssh_secret_field.dart';

/// The controllers belong to the caller, which outlives this widget.
class SshCredentialsFields extends ConsumerStatefulWidget {
  const SshCredentialsFields({
    required this.port,
    required this.user,
    required this.secret,
    required this.onChanged,
    this.host,
    this.autofocus = false,
    this.stored = false,
    this.enabled = true,
    super.key,
  });

  /// Null for a stored machine: moving it to another address is another job.
  final TextEditingController? host;

  final TextEditingController port;
  final TextEditingController user;
  final TextEditingController secret;

  /// Called after every change, including the two buttons.
  final VoidCallback onChanged;

  final bool autofocus;

  /// See [SshSecretField.stored].
  final bool stored;

  final bool enabled;

  @override
  ConsumerState<SshCredentialsFields> createState() =>
      _SshCredentialsFieldsState();
}

class _SshCredentialsFieldsState extends ConsumerState<SshCredentialsFields> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final host = widget.host;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (host != null) ...[
          AppTextField(
            controller: host,
            header: l10n.setupCredentialsHost,
            hint: l10n.setupCredentialsHostHint,
            autofocus: widget.autofocus,
            enabled: widget.enabled,
            privacy: PrivacyCategory.addresses,
            keyboardType: TextInputType.url,
            onChanged: (_) => widget.onChanged(),
          ),
          SizedBox(height: spacing.lg),
        ],
        AppTextField(
          controller: widget.port,
          header: l10n.setupCredentialsPort,
          enabled: widget.enabled,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => widget.onChanged(),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: widget.user,
          header: l10n.setupCredentialsUser,
          literal: true,
          autofocus: widget.autofocus && host == null,
          enabled: widget.enabled,
          onChanged: (_) => widget.onChanged(),
        ),
        SizedBox(height: spacing.lg),
        SshSecretField(
          controller: widget.secret,
          hint: l10n.setupCredentialsSecretHint,
          stored: widget.stored,
          enabled: widget.enabled,
          onChanged: widget.onChanged,
        ),
        SizedBox(height: spacing.sm),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: l10n.commonPaste,
                icon: AppIcons.paste,
                variant: AppButtonVariant.text,
                expand: true,
                onPressed: widget.enabled ? () => _paste(context) : null,
              ),
            ),
            if (ref.watch(deviceTraitsControllerProvider).opensDocuments) ...[
              SizedBox(width: spacing.sm),
              Expanded(
                child: AppButton(
                  label: l10n.setupCredentialsKeyFile,
                  icon: AppIcons.file,
                  variant: AppButtonVariant.text,
                  expand: true,
                  onPressed: widget.enabled ? _pickFile : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> _paste(BuildContext context) =>
      pasteInto(context, ref, widget.secret, (_) => widget.onChanged());

  Future<void> _pickFile() async {
    final text = await pickTextFile(ref, AppLocalizations.of(context));
    final picked = text?.trim() ?? '';
    if (picked.isEmpty) return;
    widget.secret.text = picked;
    widget.onChanged();
  }
}
