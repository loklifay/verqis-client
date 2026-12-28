import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/ssh/private_key.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/privacy_providers.dart';

/// A password and a private key share one field, told apart by their text: a
/// password is dotted, a key stays readable to show it arrived whole.
class SshSecretField extends StatefulWidget {
  const SshSecretField({
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.stored = false,
    this.enabled = true,
    super.key,
  });

  final TextEditingController controller;

  /// Under the field while it holds no key it can name.
  final String hint;

  final VoidCallback onChanged;

  /// A secret read from storage stands behind its description until revealed.
  final bool stored;

  final bool enabled;

  @override
  State<SshSecretField> createState() => _SshSecretFieldState();
}

class _SshSecretFieldState extends State<SshSecretField> {
  /// A key fits whole, and a password or a stored secret keeps the same room.
  static const _lines = 4;

  /// Cached so reading a key costs a paste rather than a keystroke.
  PrivateKeyDescription? _key;
  String _read = '';
  bool _concealed = false;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_describe);
    _read = widget.controller.text;
    _key = describePrivateKey(_read);
    _concealed = widget.stored && _read.trim().isNotEmpty;
  }

  @override
  void didUpdateWidget(SshSecretField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_describe);
    widget.controller.addListener(_describe);
    _describe();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_describe);
    super.dispose();
  }

  /// Not a key and on one line: what a password looks like while it is typed.
  static bool _dotted(String text) =>
      text.isNotEmpty && !text.contains('\n') && !isPrivateKey(text);

  /// A moved caret notifies too, so the text is compared before parsing.
  void _describe() {
    final text = widget.controller.text;
    if (text == _read) return;
    final dottedBefore = _dotted(_read);
    _read = text;
    final description = describePrivateKey(text);
    final concealed = _concealed && text.trim().isNotEmpty;
    if (description?.label == _key?.label &&
        description?.supported == _key?.supported &&
        description?.encrypted == _key?.encrypted &&
        concealed == _concealed &&
        _dotted(text) == dottedBefore) {
      return;
    }
    setState(() {
      _key = description;
      _concealed = concealed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final key = _key;
    final warning = key != null && !key.supported
        ? l10n.failureSshPrivateKeyFormatUnsupported
        : null;

    if (_concealed) {
      return AppTextField(
        header: l10n.setupCredentialsSecret,
        hint: key?.label ?? _unnamed(l10n),
        warningText: warning,
        readOnly: true,
        enabled: widget.enabled,
        maxLines: _lines,
        suffix: _RevealButton(revealed: false, onPressed: _reveal),
      );
    }

    final dotted = !_shown && _dotted(widget.controller.text);
    // `Actions` stays either way, or the focus would drop.
    return Actions(
      actions: {
        if (dotted)
          PasteTextIntent: CallbackAction<PasteTextIntent>(
            onInvoke: (_) => _pasteKeepingLines(),
          ),
      },
      child: AppTextField(
        controller: widget.controller,
        privacy: PrivacyCategory.secrets,
        header: l10n.setupCredentialsSecret,
        helper: _helper(l10n),
        warningText: warning,
        obscureText: dotted,
        enabled: widget.enabled,
        maxLines: _lines,
        monospace: true,
        suffix: dotted || _shown
            ? _RevealButton(revealed: _shown, onPressed: _toggle)
            : null,
        onChanged: (_) => widget.onChanged(),
      ),
    );
  }

  String _unnamed(AppLocalizations l10n) => isPrivateKey(_read)
      ? l10n.setupCredentialsStoredKey
      : l10n.setupCredentialsStoredPassword;

  String _helper(AppLocalizations l10n) {
    final key = _key;
    if (key == null || !key.supported) return widget.hint;
    return key.encrypted
        ? l10n.setupCredentialsKeyEncrypted(key.label)
        : key.label;
  }

  void _reveal() => setState(() {
    _concealed = false;
    _shown = true;
  });

  void _toggle() {
    if (!_shown) {
      _reveal();
      return;
    }
    setState(() {
      _shown = false;
      _concealed = widget.stored && _read.trim().isNotEmpty;
    });
  }

  Future<void> _pasteKeepingLines() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text ?? '';
    if (pasted.isEmpty || !mounted) return;
    final controller = widget.controller;
    if (isPrivateKey(pasted)) {
      final key = pasted.trim();
      controller.value = TextEditingValue(
        text: key,
        selection: TextSelection.collapsed(offset: key.length),
      );
    } else {
      final selection = controller.selection.isValid
          ? controller.selection
          : TextSelection.collapsed(offset: controller.text.length);
      controller.value = controller.value.replaced(
        selection,
        pasted.replaceAll('\n', ''),
      );
    }
    widget.onChanged();
  }
}

class _RevealButton extends StatelessWidget {
  const _RevealButton({required this.revealed, required this.onPressed});

  final bool revealed;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppIconButton(
      icon: revealed ? AppIcons.hide : AppIcons.reveal,
      tooltip: revealed ? l10n.commonHide : l10n.commonReveal,
      onPressed: onPressed,
    );
  }
}
