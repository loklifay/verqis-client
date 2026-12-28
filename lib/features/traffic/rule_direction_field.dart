import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../settings/settings_providers.dart';
import 'rule_labels.dart';

/// Where a rule sends what it names. The fourth direction is a tick under
/// «past the tunnel», shown while DPI bypass is on: four equal tiles cut the
/// longest label in half.
class RuleDirectionField extends ConsumerWidget {
  const RuleDirectionField({
    required this.direction,
    required this.onChanged,
    super.key,
  });

  final RuleDirection direction;
  final ValueChanged<RuleDirection> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSection(
          label: l10n.ruleDirection,
          child: AppChoiceTiles<RuleDirection>(
            flush: true,
            choices: [
              for (final (direction, icon) in const [
                (RuleDirection.tunnel, AppIcons.security),
                (RuleDirection.bypass, AppIcons.transport),
                (RuleDirection.block, AppIcons.appBlock),
              ])
                AppChoice(
                  value: direction,
                  icon: icon,
                  title: ruleDirectionLabel(direction, l10n),
                ),
            ],
            value: direction == RuleDirection.bypassDpi
                ? RuleDirection.bypass
                : direction,
            onChanged: onChanged,
          ),
        ),
        if (direction.leavesTunnel &&
            ref.watch(dpiBypassEnabledControllerProvider)) ...[
          SizedBox(height: spacing.sm),
          AppCheckboxTile(
            flush: true,
            title: l10n.ruleBypassDpi,
            subtitle: l10n.ruleBypassDpiNote,
            value: direction == RuleDirection.bypassDpi,
            onChanged: (enabled) => onChanged(
              enabled ? RuleDirection.bypassDpi : RuleDirection.bypass,
            ),
          ),
        ],
      ],
    );
  }
}

Future<RuleDirection?> askForDirection(
  BuildContext context, {
  required RuleDirection initial,
}) => showAppSheet<RuleDirection>(
  context: context,
  title: AppLocalizations.of(context).splitRedirect,
  builder: (context) => _DirectionQuestion(initial: initial),
);

class _DirectionQuestion extends StatefulWidget {
  const _DirectionQuestion({required this.initial});

  final RuleDirection initial;

  @override
  State<_DirectionQuestion> createState() => _DirectionQuestionState();
}

class _DirectionQuestionState extends State<_DirectionQuestion> {
  late RuleDirection _direction = widget.initial;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      RuleDirectionField(
        direction: _direction,
        onChanged: (direction) => setState(() => _direction = direction),
      ),
      SizedBox(height: context.spacing.xl),
      AppButton(
        label: AppLocalizations.of(context).commonNext,
        expand: true,
        onPressed: () => Navigator.of(context).pop(_direction),
      ),
    ],
  );
}
