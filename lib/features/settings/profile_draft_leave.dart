import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_dialog.dart';
import 'settings_profiles_providers.dart';

/// Asks before the app closes over drafts of profiles, which live only in its
/// memory. True at once where there is nothing to lose or nowhere to ask.
Future<bool> confirmLosingDrafts(WidgetRef ref) async {
  if (ref.read(unappliedDraftsProvider).isEmpty) return true;
  final context = ref
      .read(routerProvider)
      .routerDelegate
      .navigatorKey
      .currentContext;
  if (context == null || !context.mounted) return true;
  final l10n = AppLocalizations.of(context);
  return showAppConfirm(
    context: context,
    title: l10n.profileDraftLeaveTitle,
    message: l10n.profileDraftLeaveMessage,
    confirmLabel: l10n.commonClose,
    icon: AppIcons.warning,
  );
}
