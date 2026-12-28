import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_card.dart';
import 'app_stage.dart';

export 'app_stage.dart' show AppStatusTone;

final class AppStatusStep {
  const AppStatusStep({
    required this.icon,
    required this.title,
    this.detail,
    this.tone = AppStatusTone.neutral,
    this.monospace = false,
    this.titlePrivacy,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final AppStatusTone tone;

  /// For a [title] that is an address.
  final bool monospace;

  /// Null means the title says nothing worth covering, such as a role.
  final PrivacyCategory? titlePrivacy;

  /// Where the setting that decides this step stands.
  final VoidCallback? onTap;
}

/// What is in force, read left to right before any control below it: the path
/// something takes, one step a link.
class AppStatusChain extends StatelessWidget {
  const AppStatusChain({
    required String this.label,
    required this.steps,
    this.caption,
    super.key,
  }) : _onStage = false;

  /// The links alone, as the child of an `AppStage`: the stage names them
  /// and says how they stand.
  const AppStatusChain.onStage({required this.steps, super.key})
    : label = null,
      caption = null,
      _onStage = true;

  final String? label;
  final List<AppStatusStep> steps;
  final String? caption;
  final bool _onStage;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final arrow = AppIcons.forwardOf(Directionality.of(context));
    final name = label;
    final note = caption;

    final links = Wrap(
      spacing: spacing.xs,
      runSpacing: spacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var index = 0; index < steps.length; index++) ...[
          if (index > 0)
            ExcludeSemantics(
              child: Icon(arrow, size: AppIconSize.sm, color: colors.textMuted),
            ),
          AppStageWell(
            icon: steps[index].icon,
            title: steps[index].title,
            detail: steps[index].detail,
            tone: steps[index].tone,
            monospace: steps[index].monospace,
            titlePrivacy: steps[index].titlePrivacy,
            onTap: steps[index].onTap,
            leads: false,
          ),
        ],
      ],
    );
    if (_onStage) return links;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name != null) ...[
            Text(
              name,
              style: context.typography.label.copyWith(color: colors.textMuted),
            ),
            SizedBox(height: spacing.sm),
          ],
          links,
          if (note != null) ...[
            SizedBox(height: spacing.md),
            Text(
              note,
              style: context.typography.label.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
