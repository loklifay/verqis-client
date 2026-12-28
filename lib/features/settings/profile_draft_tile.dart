import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_list_tile.dart';
import 'settings_profiles_providers.dart';

/// The way into the draft of profile [profileId], which opens one where there
/// is none yet.
class ProfileDraftTile extends ConsumerWidget {
  const ProfileDraftTile({
    required this.profileId,
    this.inSection = false,
    super.key,
  });

  final String profileId;

  /// On a section's own screen it says first where the edits made there go.
  final bool inSection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final draft = ref.watch(profileDraftProvider(profileId))?.draft;
    final state = switch (draft) {
      null => l10n.profileDraftBeginHint,
      final draft when draft.isEmpty => l10n.profileDraftEmpty,
      final draft => l10n.profileDraftChanged(draft.touched.length),
    };
    void open() =>
        unawaited(context.push(AppRoutes.profileDraft, extra: profileId));
    return AppNavigationTile(
      icon: AppIcons.rename,
      title: draft == null
          ? l10n.profileDraftBegin
          : inSection
          ? l10n.profileDraftHere
          : l10n.profileDraftTitle,
      subtitle: state,
      onTap: () {
        if (draft == null) {
          ref.read(profileDraftsProvider.notifier).begin(profileId);
        }
        open();
      },
    );
  }
}
