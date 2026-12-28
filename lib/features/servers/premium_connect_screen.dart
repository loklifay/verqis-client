import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/privacy_providers.dart';
import 'premium_actions.dart';
import 'premium_providers.dart';
import '../../shared/share/text_handoff.dart';

/// The subscription key in, the group of its countries out. The portal is
/// asked only once the risk is accepted.
class PremiumConnectScreen extends ConsumerStatefulWidget {
  const PremiumConnectScreen({super.key, this.initialKey});

  /// A key the ordinary import recognised, still sent only on "Connect".
  final String? initialKey;

  @override
  ConsumerState<PremiumConnectScreen> createState() =>
      _PremiumConnectScreenState();
}

class _PremiumConnectScreenState extends ConsumerState<PremiumConnectScreen> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialKey,
  );

  String? _error;
  late bool _hasText = widget.initialKey?.trim().isNotEmpty ?? false;
  bool _connecting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppScreen(
      title: l10n.setupSourcePremiumTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            privacy: PrivacyCategory.links,
            controller: _controller,
            header: l10n.premiumKeyHeader,
            hint: 'vpn://...',
            errorText: _error,
            maxLines: 4,
            monospace: true,
            autofocus: true,
            onChanged: _onChanged,
          ),
          SizedBox(height: context.spacing.xs),
          AppHint(title: l10n.premiumKeyHelper),
          SizedBox(height: context.spacing.lg),
          AppButton(
            label: l10n.commonPaste,
            icon: AppIcons.paste,
            variant: AppButtonVariant.tonal,
            expand: true,
            onPressed: _connecting ? null : _paste,
          ),
          SizedBox(height: context.spacing.sm),
          AppButton(
            label: l10n.premiumConnect,
            expand: true,
            loading: _connecting,
            onPressed: _hasText && !_connecting ? _connect : null,
          ),
        ],
      ),
    );
  }

  void _onChanged(String value) {
    final hasText = value.trim().isNotEmpty;
    if (hasText == _hasText && _error == null) return;
    setState(() {
      _hasText = hasText;
      _error = null;
    });
  }

  Future<void> _paste() => pasteInto(context, ref, _controller, _onChanged);

  Future<void> _connect() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirmPremiumRisk(context, ref) || !mounted) return;
    setState(() => _connecting = true);
    final result = await ref
        .read(premiumControllerProvider.notifier)
        .connect(_controller.text, name: l10n.setupSourcePremiumTitle);
    if (!mounted) return;
    setState(() => _connecting = false);
    switch (result) {
      case Success(:final value):
        context.pushReplacement('${AppRoutes.serverGroup}?id=$value');
      case Failure(:final failure):
        setState(() => _error = failure.localized(l10n));
    }
  }
}
