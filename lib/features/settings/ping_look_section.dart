import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';

/// How a list of servers draws its pings. A null callback greys a choice the
/// list does not draw.
class PingLookSection extends StatelessWidget {
  const PingLookSection({
    required this.style,
    required this.tintedFigure,
    required this.onStyle,
    required this.onTintedFigure,
    super.key,
  });

  final PingStyle style;
  final bool tintedFigure;
  final ValueChanged<PingStyle>? onStyle;
  final ValueChanged<bool>? onTintedFigure;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.serverListPing,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.all(context.spacing.md),
              child: AppChoiceTiles<PingStyle>(
                flush: true,
                choices: [
                  AppChoice(
                    value: PingStyle.bars,
                    title: l10n.serverListPingBars,
                    icon: AppIcons.pingBars,
                  ),
                  AppChoice(
                    value: PingStyle.figure,
                    title: l10n.serverListPingFigure,
                    icon: AppIcons.pingFigure,
                  ),
                  AppChoice(
                    value: PingStyle.mixed,
                    title: l10n.serverListPingMixed,
                    icon: AppIcons.pingMixed,
                  ),
                ],
                value: style,
                onChanged: onStyle,
              ),
            ),
            AppSwitchTile(
              title: l10n.serverListTintedFigure,
              icon: AppIcons.tintedFigure,
              value: tintedFigure,
              onChanged: onTintedFigure,
            ),
          ],
        ),
      ),
    );
  }
}
