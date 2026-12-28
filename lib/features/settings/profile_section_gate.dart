import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/session_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_selection.dart';
import '../traffic/traffic_providers.dart';
import 'profile_draft_tile.dart';
import 'settings_profiles_providers.dart';

/// While a profile is edited: whether [section] is its own. Off, the screen
/// shows the standard settings and they do not change here.
class ProfileSectionSwitch extends ConsumerWidget {
  const ProfileSectionSwitch({required this.section, super.key});

  final ProfileSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(editedSettingsProfileProvider);
    if (profile == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final own = profile.owns(section);
    final drafted = ref.watch(profileDraftProvider(profile.id)) != null;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          AppSwitchTile(
            title: l10n.settingsProfileOwnSwitch,
            subtitle: switch ((section, own)) {
              (ProfileSection.network, true) => l10n.settingsSectionNetworkOwn,
              (ProfileSection.network, false) =>
                l10n.settingsSectionNetworkInherited,
              (_, true) => l10n.settingsProfileOwnOn,
              (_, false) => l10n.settingsProfileOwnOff,
            },
            icon: AppIcons.protocolSettings,
            value: own,
            onChanged: (wanted) =>
                _set(context, ref, profile, own: wanted, drafted: drafted),
          ),
          if (drafted) ProfileDraftTile(profileId: profile.id, inSection: true),
        ],
      ),
    );
  }

  /// Giving a section back erases the profile's copy, so it is asked first. A
  /// draft erases nothing until it is applied.
  Future<void> _set(
    BuildContext context,
    WidgetRef ref,
    SettingsProfile profile, {
    required bool own,
    required bool drafted,
  }) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    if (!own && !drafted) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.settingsProfileRevertTitle,
        message: l10n.settingsProfileRevertMessage,
        confirmLabel: l10n.settingsProfileRevert,
        danger: true,
      );
      if (!confirmed) return;
    }
    final standard =
        ref.read(trafficPolicyControllerProvider).value?.session ??
        const SessionPolicy();
    final written = await ref
        .read(profileDraftsProvider.notifier)
        .setSectionOwned(
          profile.id,
          section,
          own: own,
          standard: standard,
          standardNetwork: ref.read(standardSessionNetworkProvider),
        );
    if (written case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

/// [child] faded and closed to touch and focus while the edited profile takes
/// [section] from the standard settings.
class ProfileSectionLock extends ConsumerWidget {
  const ProfileSectionLock({
    required this.section,
    required this.child,
    super.key,
  });

  static const double _lockedOpacity = 0.45;

  final ProfileSection section;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked = ref.watch(
      editedSettingsProfileProvider.select(
        (profile) => profile != null && !profile.owns(section),
      ),
    );
    if (!locked) return child;
    return ExcludeFocus(
      child: IgnorePointer(
        child: Opacity(opacity: _lockedOpacity, child: child),
      ),
    );
  }
}

/// A whole screen of [section]: the switch above, the rest locked under it.
/// [padding] is the screen's own horizontal inset, for a list drawn edge to
/// edge.
class ProfileSectionFrame extends ConsumerWidget {
  const ProfileSectionFrame({
    required this.section,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.fills = false,
    super.key,
  });

  final ProfileSection section;
  final Widget child;
  final EdgeInsets padding;

  /// The child takes the height left, as a list drawn edge to edge does.
  final bool fills;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(editedSettingsProfileProvider) == null) return child;
    final locked = ProfileSectionLock(section: section, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: fills ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: padding.left,
            right: padding.right,
            bottom: context.spacing.md,
          ),
          child: ProfileSectionSwitch(section: section),
        ),
        if (fills) Expanded(child: locked) else locked,
      ],
    );
  }
}
