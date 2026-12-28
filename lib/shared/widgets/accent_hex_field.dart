import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import '../toast/toast_queue.dart';
import 'app_screen.dart';
import 'app_text_field.dart';

/// Shared by the appearance screen and the picker so the parsing exists once.
class AccentHexField extends ConsumerStatefulWidget {
  const AccentHexField({this.onPick, super.key});

  final VoidCallback? onPick;

  @override
  ConsumerState<AccentHexField> createState() => _AccentHexFieldState();
}

class _AccentHexFieldState extends ConsumerState<AccentHexField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _sync(Color accent) {
    if (_focus.hasFocus) return;
    final text = formatAccentHex(accent);
    if (_controller.text == text) return;
    _controller.value = TextEditingValue(text: text);
  }

  void _apply(String input) {
    final l10n = AppLocalizations.of(context);
    final parsed = parseAccentHex(input, context.colors);
    if (parsed == null) {
      setState(() => _error = l10n.appearanceHexInvalid);
      return;
    }
    setState(() => _error = null);
    ref
        .read(
          slotAccentControllerProvider(Theme.of(context).brightness).notifier,
        )
        .select(parsed.accent);
    if (parsed.lightnessAdjusted) {
      ref
          .read(toastQueueProvider.notifier)
          .info(
            l10n.appearanceHexAdjustedTitle,
            description: l10n.appearanceHexAdjustedMessage,
          );
    }
  }

  Future<void> _copy(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    await Clipboard.setData(ClipboardData(text: _controller.text));
    toasts.success(l10n.commonCopied);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pick = widget.onPick;
    _sync(context.colors.accent);

    return AppTextField(
      header: l10n.appearanceHex,
      controller: _controller,
      focusNode: _focus,
      errorText: _error,
      monospace: true,
      textInputAction: TextInputAction.done,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp('[#0-9A-Fa-f]')),
        LengthLimitingTextInputFormatter(7),
      ],
      onSubmitted: _apply,
      onChanged: (value) {
        if (value.replaceFirst('#', '').length == 6) _apply(value);
      },
      suffix: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pick != null)
            AppIconButton(
              icon: AppIcons.appearance,
              tooltip: l10n.appearancePickerTitle,
              onPressed: pick,
            ),
          AppIconButton(
            icon: AppIcons.copy,
            tooltip: l10n.commonCopy,
            onPressed: () => _copy(l10n),
          ),
        ],
      ),
    );
  }
}
