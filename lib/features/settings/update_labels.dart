import '../../l10n/app_localizations.dart';
import 'update_providers.dart';

String updateProgressLabel(UpdateInstalling state, AppLocalizations l10n) =>
    state.total > 0
    ? l10n.updateDownloading(
        (state.received * 100 ~/ state.total).clamp(0, 100),
      )
    : l10n.updatePreparing;
