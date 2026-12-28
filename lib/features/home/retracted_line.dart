import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_pressable.dart';
import '../settings/update_providers.dart';

/// Under the button, which every opening of the app passes: a withdrawn
/// release is rare and has to be seen, not looked for.
class RetractedLine extends ConsumerWidget {
  const RetractedLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(retractionControllerProvider) == null) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final style = context.typography.label.copyWith(color: colors.danger);

    return Padding(
      padding: EdgeInsets.only(top: spacing.sm),
      child: Center(
        child: Semantics(
          button: true,
          child: AppPressable(
            borderRadius: context.radii.pillAll,
            color: colors.danger.withValues(alpha: 0.14),
            onTap: () => GoRouter.of(context).openSetting(
              // Only a build that installs updates has the section to land on.
              ref.read(updatesSupportedProvider)
                  ? SettingLink.aboutUpdates
                  : SettingLink.aboutVersion,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: spacing.md,
                vertical: spacing.sm,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.retracted, size: 18, color: colors.danger),
                  SizedBox(width: spacing.sm),
                  Flexible(
                    child: Text(
                      '${l10n.retractedLine} · ${l10n.updateInstallNow}',
                      style: style,
                    ),
                  ),
                  Icon(
                    AppIcons.forwardOf(Directionality.of(context)),
                    size: 18,
                    color: colors.danger,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
