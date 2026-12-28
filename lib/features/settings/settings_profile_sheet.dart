import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/settings_profile.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../icons/chosen_icon_view.dart';
import '../icons/icon_picker.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import '../../shared/widgets/app_hint.dart';
import 'settings_profiles_providers.dart';

/// The name, the picture and the servers of one profile, and its deletion.
Future<void> showSettingsProfileSheet(
  BuildContext context,
  SettingsProfile profile,
) => showAppSheet<void>(
  context: context,
  title: profile.name,
  titlePrivacy: settingsProfileNamePrivacy,
  builder: (context) => _ProfileSheet(id: profile.id),
);

/// The profile [server] runs under, chosen in a sheet. Its own only: one given
/// to its group shows as the choice of none.
Future<void> chooseServerProfile(
  BuildContext context,
  WidgetRef ref,
  Server server,
) {
  final l10n = AppLocalizations.of(context);
  final profiles = ref.read(settingsProfilesControllerProvider).value;
  final grouped =
      ref.read(serversControllerProvider).value?.catalog.groupOf(server.id) !=
      null;
  return _showProfileChooser(
    context,
    subject: serverTitle(server, l10n),
    subjectPrivacy: ref.serverNamePrivacyOf(server),
    inherits: grouped
        ? l10n.settingsProfileAsGroup
        : l10n.settingsProfileStandard,
    current: profiles?.byId(profiles.servers[server.id])?.id,
    onChosen: (id) => ref
        .read(settingsProfilesControllerProvider.notifier)
        .assignServer(server.id, id),
  );
}

Future<void> chooseGroupProfile(
  BuildContext context,
  WidgetRef ref,
  ServerGroup group,
) {
  final l10n = AppLocalizations.of(context);
  final profiles = ref.read(settingsProfilesControllerProvider).value;
  return _showProfileChooser(
    context,
    subject: group.name,
    subjectPrivacy: groupNamePrivacy(group),
    inherits: l10n.settingsProfileStandard,
    current: profiles?.byId(profiles.groups[group.id])?.id,
    onChosen: (id) => ref
        .read(settingsProfilesControllerProvider.notifier)
        .assignGroup(group.id, id),
  );
}

/// What [server]'s own profile row says: its profile, or where it inherits
/// from, which names nobody.
({String text, PrivacyCategory? privacy}) serverProfileLabel(
  WidgetRef ref,
  Server server,
  AppLocalizations l10n,
) {
  final profiles = ref.watch(settingsProfilesControllerProvider).value;
  if (profiles?.byId(profiles.servers[server.id]) case final profile?) {
    return (text: profile.name, privacy: settingsProfileNamePrivacy);
  }
  final grouped =
      ref.watch(serversControllerProvider).value?.catalog.groupOf(server.id) !=
      null;
  return (
    text: grouped ? l10n.settingsProfileAsGroup : l10n.settingsProfileStandard,
    privacy: null,
  );
}

/// Which profile [subject] runs under. [inherits] names the choice of none:
/// its group's for a server in one, the standard settings otherwise.
Future<void> _showProfileChooser(
  BuildContext context, {
  required String subject,
  required PrivacyCategory? subjectPrivacy,
  required String inherits,
  required String? current,
  required Future<Result<void>> Function(String? profileId) onChosen,
}) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).settingsProfileFor(subject),
  titlePrivacy: subjectPrivacy,
  builder: (context) =>
      _Chooser(inherits: inherits, current: current, onChosen: onChosen),
);

class _ProfileSheet extends ConsumerStatefulWidget {
  const _ProfileSheet({required this.id});

  final String id;

  @override
  ConsumerState<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends ConsumerState<_ProfileSheet> {
  final TextEditingController _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _name.text =
        ref
            .read(settingsProfilesControllerProvider)
            .value
            ?.byId(widget.id)
            ?.name ??
        '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  SettingsProfilesController get _profiles =>
      ref.read(settingsProfilesControllerProvider.notifier);

  /// A failure is said where it happened and the sheet stays.
  Future<bool> _report(Future<Result<void>> write) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final written = await write;
    if (written case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final profiles = ref.watch(settingsProfilesControllerProvider).value;
    final profile = profiles?.byId(widget.id);
    if (profiles == null || profile == null) return const SizedBox.shrink();
    final state = ref.watch(serversControllerProvider).value;
    final catalog = state?.catalog ?? ServerCatalog.empty;
    final servers = {
      for (final server in state?.servers ?? const <Server>[])
        if (!server.isLocalSession) server.id: server,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Semantics(
              button: true,
              label: l10n.settingsProfileIconTitle,
              excludeSemantics: true,
              child: AppPressable(
                onTap: () => showIconPicker(
                  context: context,
                  title: l10n.settingsProfileIconTitle,
                  selected: profile.icon,
                  pictures: true,
                  onPicked: (icon) => _profiles.setIcon(profile.id, icon),
                ),
                child: _ProfileDisc(profile: profile, size: 56),
              ),
            ),
            SizedBox(width: spacing.md),
            Expanded(
              child: AppTextField(
                header: l10n.settingsProfileName,
                controller: _name,
                privacy: settingsProfileNamePrivacy,
                onCommit: (name) =>
                    name.trim().isNotEmpty && name.trim() != profile.name
                    ? _report(_profiles.rename(profile.id, name.trim()))
                    : name.trim().isNotEmpty,
              ),
            ),
          ],
        ),
        SizedBox(height: spacing.lg),
        if (catalog.groups.isNotEmpty) ...[
          AppSection(
            label: l10n.settingsProfileGroups,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final group in catalog.groups)
                    AppCheckboxTile(
                      title: group.name,
                      titlePrivacy: groupNamePrivacy(group),
                      subtitle: group.subscription != null || group.isManaged
                          ? l10n.settingsProfileKindSubscription
                          : l10n.settingsProfileKindFolder,
                      leading: ChosenIconView(
                        icon: group.icon,
                        fallback: const SymbolIcon(IconSymbol.cloud),
                        size: AppIconSize.md,
                      ),
                      value: profiles.groups[group.id] == profile.id,
                      onChanged: (given) => _report(
                        _profiles.assignGroup(
                          group.id,
                          given ? profile.id : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: spacing.md),
        ],
        if (servers.isNotEmpty) ...[
          AppSection(
            label: l10n.settingsProfileServers,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final id in catalog.serverIds)
                    if (servers[id] case final server?)
                      AppCheckboxTile(
                        title: serverTitle(server, l10n),
                        titlePrivacy: ref.serverNamePrivacyOf(server),
                        subtitle: protocolLabel(server.defaultContainer, l10n),
                        leading: ChosenIconView(
                          icon: server.icon,
                          fallback: const SymbolIcon(IconSymbol.server),
                          size: AppIconSize.md,
                        ),
                        value: profiles.servers[server.id] == profile.id,
                        onChanged: (given) => _report(
                          _profiles.assignServer(
                            server.id,
                            given ? profile.id : null,
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
          SizedBox(height: spacing.lg),
        ],
        AppHoldButton(
          label: l10n.settingsProfileDelete,
          icon: AppIcons.delete,
          tone: context.colors.danger,
          confirmTitle: l10n.settingsProfileDeleteTitle(profile.name),
          confirmTitlePrivacy: settingsProfileNamePrivacy,
          confirmMessage: l10n.settingsProfileDeleteMessage,
          onConfirmed: () async {
            final navigator = Navigator.of(context);
            if (await _report(_profiles.delete(profile.id)) &&
                navigator.mounted) {
              navigator.pop();
            }
          },
        ),
        SizedBox(height: spacing.xs),
        AppHint(title: l10n.settingsProfileDeleteMessage),
      ],
    );
  }
}

class _Chooser extends ConsumerWidget {
  const _Chooser({
    required this.inherits,
    required this.current,
    required this.onChosen,
  });

  final String inherits;
  final String? current;
  final Future<Result<void>> Function(String? profileId) onChosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final profiles =
        ref.watch(settingsProfilesControllerProvider).value?.profiles ??
        const <SettingsProfile>[];
    Future<void> choose(String? id) async {
      final navigator = Navigator.of(context);
      final toasts = ref.read(toastQueueProvider.notifier);
      final chosen = await onChosen(id);
      switch (chosen) {
        case Success():
          if (navigator.mounted) navigator.pop();
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
    }

    Widget? mark(bool chosen) =>
        chosen ? Icon(AppIcons.check, color: context.colors.accentText) : null;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppListTile(
            title: inherits,
            leading: const ChosenIconView(
              icon: SymbolIcon(IconSymbol.globe),
              size: AppIconSize.md,
            ),
            selected: current == null,
            trailing: mark(current == null),
            onTap: () => choose(null),
          ),
          for (final profile in profiles)
            AppListTile(
              title: profile.name,
              titlePrivacy: settingsProfileNamePrivacy,
              leading: _ProfileDisc(profile: profile, size: 32),
              selected: current == profile.id,
              trailing: mark(current == profile.id),
              onTap: () => choose(profile.id),
            ),
        ],
      ),
    );
  }
}

class _ProfileDisc extends StatelessWidget {
  const _ProfileDisc({required this.profile, required this.size});

  final SettingsProfile? profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.surfaceRaised,
        ),
        child: Center(
          child: ChosenIconView(
            icon: profile?.icon,
            fallback: SymbolIcon(
              profile == null ? IconSymbol.globe : IconSymbol.server,
            ),
            size: size / 2,
          ),
        ),
      ),
    );
  }
}
