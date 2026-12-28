import 'package:material_ui/material_ui.dart';

import '../../app/navigation_tabs.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';

extension AppTabLook on AppTab {
  IconData get icon => switch (this) {
    AppTab.home => AppIcons.iconHome,
    AppTab.servers => AppIcons.server,
    AppTab.share => AppIcons.share,
    AppTab.splitTunneling => AppIcons.splitTunneling,
    AppTab.diagnostics => AppIcons.diagnostics,
    AppTab.settings => AppIcons.settings,
  };

  String label(AppLocalizations l10n) => switch (this) {
    AppTab.home => l10n.navHome,
    AppTab.servers => l10n.screenServers,
    AppTab.share => l10n.screenShare,
    AppTab.splitTunneling => l10n.screenSplitTunneling,
    AppTab.diagnostics => l10n.screenDiagnostics,
    AppTab.settings => l10n.screenSettings,
  };
}

class AppTabLift extends StatelessWidget {
  const AppTabLift({required this.tab, super.key});

  final AppTab tab;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IgnorePointer(
      child: Material(
        color: colors.surfaceRaised,
        shape: const CircleBorder(),
        elevation: 8,
        shadowColor: colors.scrim,
        child: SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Icon(tab.icon, size: AppIconSize.md, color: colors.accentText),
        ),
      ),
    );
  }
}
