import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/settings_providers.dart';
import 'rule_labels.dart';

/// A rule of a set not taken yet, with [note] as a warning under it.
class RulePreview extends ConsumerWidget {
  const RulePreview({required this.rule, this.note, super.key});

  final TrafficRule rule;
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PrivateText(
          rule.displayValue,
          category: PrivacyCategory.rules,
          style: context.typography.body,
        ),
        Text(
          ruleSubtitle(
            rule,
            null,
            l10n,
            bypass: ref.watch(dpiBypassEnabledControllerProvider),
          ),
          style: context.typography.label.copyWith(color: colors.textMuted),
        ),
        if (note case final String note)
          Text(
            note,
            style: context.typography.label.copyWith(color: colors.warning),
          ),
      ],
    );
  }
}
