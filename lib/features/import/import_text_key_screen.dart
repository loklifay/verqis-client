import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../settings/privacy_providers.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import 'import_actions.dart';
import '../../shared/share/text_handoff.dart';

/// One field for a `vpn://` link, an Amnezia JSON document, a `wg0.conf`, a
/// list of links, a subscription address or an `incy://` link. The reader
/// tells them apart.
class ImportTextKeyScreen extends ConsumerStatefulWidget {
  const ImportTextKeyScreen({super.key});

  @override
  ConsumerState<ImportTextKeyScreen> createState() =>
      _ImportTextKeyScreenState();
}

class _ImportTextKeyScreenState extends ConsumerState<ImportTextKeyScreen>
    with TextImportOpening {
  final TextEditingController _controller = TextEditingController();

  bool _hasText = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppScreen(
      title: l10n.screenImportTextKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            privacy: PrivacyCategory.links,
            controller: _controller,
            header: l10n.importTextKeyHeader,
            hint: l10n.importTextKeyHint,
            errorText: importError,
            maxLines: 10,
            monospace: true,
            autofocus: true,
            onChanged: _onChanged,
          ),
          SizedBox(height: context.spacing.md),
          AppEvenRow(
            children: [
              AppButton(
                label: l10n.commonPaste,
                icon: AppIcons.paste,
                variant: AppButtonVariant.tonal,
                expand: true,
                onPressed: _paste,
              ),
              AppButton(
                label: l10n.importContinue,
                expand: true,
                onPressed: _hasText && !opening ? _continue : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _onChanged(String value) {
    final hasText = value.trim().isNotEmpty;
    if (hasText == _hasText && importError == null) return;
    setState(() {
      _hasText = hasText;
      importError = null;
    });
  }

  Future<void> _paste() => pasteInto(context, ref, _controller, _onChanged);

  Future<void> _continue() => openText(_controller.text);
}
