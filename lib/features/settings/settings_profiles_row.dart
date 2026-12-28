import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/settings_profile.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../domain/settings/privacy.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../icons/chosen_icon_view.dart';
import 'setting_registry.dart';
import 'settings_profile_sheet.dart';
import 'settings_profiles_providers.dart';

/// How a settings link reads while [profile] is edited.
typedef ProfileScope = ({String subtitle, bool own, bool device});

ProfileScope profileScopeOf(
  SettingLink link,
  SettingsProfile profile,
  AppLocalizations l10n,
) {
  ProfileScope whole(ProfileSection section) => profile.owns(section)
      ? (subtitle: l10n.settingsSectionOwn, own: true, device: false)
      : (subtitle: l10n.settingsSectionInherited, own: false, device: false);
  return switch (link) {
    SettingLink.connection =>
      profile.owns(ProfileSection.network)
          ? (subtitle: l10n.settingsSectionNetworkOwn, own: true, device: false)
          : (
              subtitle: l10n.settingsSectionNetworkInherited,
              own: false,
              device: false,
            ),
    SettingLink.dns => whole(ProfileSection.dns),
    SettingLink.splitTunneling => switch ((
      profile.owns(ProfileSection.rules),
      profile.owns(ProfileSection.apps),
    )) {
      (true, true) => whole(ProfileSection.rules),
      (true, false) => (
        subtitle: l10n.settingsSectionRulesOwn,
        own: true,
        device: false,
      ),
      (false, true) => (
        subtitle: l10n.settingsSectionAppsOwn,
        own: true,
        device: false,
      ),
      (false, false) => whole(ProfileSection.rules),
    },
    _ => (subtitle: l10n.settingsSectionDevice, own: false, device: true),
  };
}

/// The sections of a profile the screen behind [link] edits.
Set<ProfileSection> sectionsOf(SettingLink link) => switch (link) {
  SettingLink.connection => const {ProfileSection.network},
  SettingLink.dns => const {ProfileSection.dns},
  SettingLink.splitTunneling => const {
    ProfileSection.rules,
    ProfileSection.apps,
  },
  _ => const {},
};

/// How a search result reads while [profile] is edited. Null where its screen
/// mixes owners and one line would claim too much.
ProfileScope? profileScopeOfResult(
  SettingLink link,
  SettingsProfile profile,
  AppLocalizations l10n,
) => switch (link.top) {
  SettingLink.connection => switch (link) {
    SettingLink.connectionMtu || SettingLink.connectionIpv6 =>
      profile.owns(ProfileSection.network)
          ? (subtitle: l10n.settingsSectionOwn, own: true, device: false)
          : (
              subtitle: l10n.settingsSectionInherited,
              own: false,
              device: false,
            ),
    SettingLink.connection => null,
    _ => (subtitle: l10n.settingsSectionDevice, own: false, device: true),
  },
  SettingLink.splitTunneling
      when profile.owns(ProfileSection.rules) !=
          profile.owns(ProfileSection.apps) =>
    null,
  final top => profileScopeOf(top, profile, l10n),
};

/// The profiles as a row of pictures at the foot of the settings: a tap picks
/// what the screens above edit.
class SettingsProfilesRow extends ConsumerWidget {
  const SettingsProfilesRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final profiles =
        ref.watch(settingsProfilesControllerProvider).value?.profiles ??
        const <SettingsProfile>[];
    final edited = ref.watch(editedProfileIdProvider);
    final editor = ref.read(editedProfileIdProvider.notifier);
    return Padding(
      padding: EdgeInsets.only(bottom: spacing.md),
      child: AppSection(
        label: l10n.settingsProfiles,
        footnote: Text(
          l10n.settingsProfilesHint,
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
        child: AppCard(
          child: Wrap(
            spacing: spacing.sm,
            runSpacing: spacing.sm,
            children: [
              _Avatar(
                name: l10n.settingsProfileStandard,
                picture: const ChosenIconView(
                  icon: SymbolIcon(IconSymbol.globe),
                  size: AppIconSize.md,
                ),
                chosen: edited == null,
                onTap: () => editor.edit(null),
              ),
              for (final profile in profiles)
                _Avatar(
                  name: PrivateText.textOf(
                    ref,
                    profile.name,
                    settingsProfileNamePrivacy,
                  ),
                  picture: ChosenIconView(
                    icon: profile.icon,
                    fallback: const SymbolIcon(IconSymbol.server),
                    size: AppIconSize.md,
                  ),
                  chosen: edited == profile.id,
                  onTap: () => editor.edit(profile.id),
                  onLongPress: () => showSettingsProfileSheet(context, profile),
                ),
              _Avatar(
                name: l10n.settingsProfileNew,
                picture: Icon(
                  AppIcons.create,
                  color: context.colors.textSecondary,
                ),
                outlined: true,
                onTap: () => _create(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The new profile is the one edited next.
  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final name = await showTextDialog(
      context,
      title: l10n.settingsProfileNewTitle,
      header: l10n.settingsProfileName,
      privacy: settingsProfileNamePrivacy,
    );
    if (name == null || name.isEmpty) return;
    final created = await container
        .read(settingsProfilesControllerProvider.notifier)
        .create(name);
    switch (created) {
      case Success(:final value):
        container.read(editedProfileIdProvider.notifier).edit(value.id);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.name,
    required this.picture,
    required this.onTap,
    this.onLongPress,
    this.chosen = false,
    this.outlined = false,
  });

  static const double _disc = 44;
  static const double _width = 76;

  final String name;
  final Widget picture;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool chosen;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return Semantics(
      button: true,
      selected: chosen,
      label: name,
      excludeSemantics: true,
      onLongPress: onLongPress,
      child: AppPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: _width,
          child: Column(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: chosen ? colors.accentText : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: SizedBox.square(
                    dimension: _disc,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: outlined ? null : colors.surfaceRaised,
                        border: outlined
                            ? Border.all(color: colors.textMuted)
                            : null,
                      ),
                      child: Center(child: picture),
                    ),
                  ),
                ),
              ),
              SizedBox(height: spacing.xs),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.typography.label.copyWith(
                  color: chosen ? colors.textPrimary : colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
