import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/navigation_tabs.dart';
import '../../app/routes.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/local_session.dart';
import '../../domain/settings/settings_profile.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_pill.dart';
import '../../shared/widgets/panes.dart';
import '../../shared/widgets/search_field.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import 'privacy_providers.dart';
import 'profile_draft_tile.dart';
import 'setting_registry.dart';
import 'setting_search.dart';
import 'settings_profiles_providers.dart';
import 'settings_profiles_row.dart';
import 'settings_tiles.dart';
import 'settings_tiles_providers.dart';
import 'settings_search_request.dart';
import 'update_labels.dart';
import 'update_providers.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({this.list = false, super.key});

  /// Beside the section it opens, not on the route's own screen.
  final bool list;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final FocusNode _search = FocusNode();
  String _query = '';
  bool _editing = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// After the frame: the request often arrives with this screen. Riverpod
  /// pauses a copy under another route, so it never sees it.
  void _answerSearchRequest() {
    if (!mounted) return;
    if (ref.read(settingsSearchRequestProvider.notifier).take()) {
      _search.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (!widget.list && PaneScope.maybeOf(context) != null) {
      return PanePlaceholder(
        icon: AppIcons.settings,
        title: l10n.settingsPaneEmpty,
      );
    }
    final spacing = context.spacing;
    final router = GoRouter.of(context);
    final shareApart = ref
        .watch(navigationTabsControllerProvider)
        .tabs
        .contains(AppTab.share);
    String routeOf(SettingLink link) => link == SettingLink.share && shareApart
        ? AppRoutes.settingsShare
        : link.route;
    void open(SettingLink link) {
      final route = routeOf(link);
      if (route == link.route) {
        widget.list ? router.go(link.location) : router.openSetting(link);
      } else {
        widget.list ? router.go(route) : unawaited(router.push<void>(route));
      }
    }

    final path = widget.list ? GoRouterState.of(context).uri.path : null;
    final server = ref.watch(activeServerProvider);
    final nameHidden = switch (server) {
      final server? => switch (ref.serverNamePrivacyOf(server)) {
        final category? => ref.watch(privacyHidesProvider(category)),
        null => false,
      },
      null => true,
    };
    final profilesOn = ref.watch(profilesEnabledControllerProvider);
    final edited = profilesOn ? ref.watch(editedSettingsProfileProvider) : null;
    final drafted = edited == null
        ? const <ProfileSection>{}
        : ref.watch(profileDraftProvider(edited.id))?.draft.touched ??
              const <ProfileSection>{};
    String groupLabel(SettingGroup group) => switch (group) {
      SettingGroup.tunnel when edited != null => [
        l10n.settingsGroupTunnel,
        l10n.settingsGroupProfile(
          PrivateText.textOf(ref, edited.name, settingsProfileNamePrivacy),
        ),
      ].join(' · '),
      SettingGroup.tunnel => [
        l10n.settingsGroupTunnel,
        if (server != null && !nameHidden) serverTitle(server, l10n),
        if (server != null && !server.isLocalSession)
          if (server.defaultContainer case final container?)
            protocolLabel(container, l10n),
      ].join(' · '),
      SettingGroup.application => l10n.settingsGroupApplication,
      SettingGroup.data => l10n.settingsGroupData,
    };
    if (ref.watch(settingsSearchRequestProvider)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _answerSearchRequest(),
      );
    }

    final searching = _query.trim().isNotEmpty;
    final editable =
        !searching &&
        (_editing || ref.watch(settingsTilesControllerProvider).isNotEmpty);

    return AppScreen(
      title: l10n.screenSettings,
      showBack: widget.list ? false : null,
      actions: [
        if (editable)
          AppScreenAction(
            icon: _editing ? AppIcons.check : AppIcons.rename,
            tooltip: _editing ? l10n.commonDone : l10n.settingsTilesEdit,
            onPressed: () => setState(() => _editing = !_editing),
          ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: SearchField(
            hint: l10n.settingsSearchHint,
            query: _query,
            focusNode: _search,
            onQuery: (value) => setState(() => _query = value),
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: spacing.md)),
        if (!searching) ...[
          SliverToBoxAdapter(
            child: _UpdateBanner(onOpen: () => open(SettingLink.aboutUpdates)),
          ),
          SliverToBoxAdapter(
            child: SettingsTiles(
              editing: _editing,
              onEditing: (editing) => setState(() => _editing = editing),
              onOpen: open,
            ),
          ),
          if (edited != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: spacing.md),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: ProfileDraftTile(profileId: edited.id),
                ),
              ),
            ),
          for (final group in SettingGroup.values)
            if ([
                  for (final link in group.links)
                    if (settingOffered(link, ref.watch)) link,
                ]
                case final links when links.isNotEmpty)
              SliverToBoxAdapter(
                child: _Group(
                  label: groupLabel(group),
                  children: [
                    for (final link in links)
                      _LinkTile(
                        link: link,
                        scope: switch (edited) {
                          final profile? => profileScopeOf(link, profile, l10n),
                          null => null,
                        },
                        drafted: sectionsOf(link).any(drafted.contains),
                        selected:
                            path != null &&
                            (path == routeOf(link) ||
                                path.startsWith('${routeOf(link)}/')),
                        onTap: () => open(link),
                      ),
                  ],
                ),
              ),
          if (profilesOn)
            const SliverToBoxAdapter(child: SettingsProfilesRow()),
        ] else
          _Results(
            query: _query,
            result: searchOfferedSettings(context, ref, _query),
            edited: edited,
            editedName: edited == null
                ? null
                : PrivateText.textOf(
                    ref,
                    edited.name,
                    settingsProfileNamePrivacy,
                  ),
            onOpen: open,
          ),
      ],
    );
  }
}

class _UpdateBanner extends ConsumerWidget {
  const _UpdateBanner({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    final release = state.offered;
    if (release == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final note = switch (state) {
      final UpdateInstalling installing => updateProgressLabel(
        installing,
        l10n,
      ),
      _ => l10n.settingsUpdateWhere(l10n.screenAbout),
    };
    final colors = context.colors;
    final spacing = context.spacing;
    final installing = state is UpdateInstalling;
    return Padding(
      padding: EdgeInsets.only(bottom: spacing.md),
      child: Material(
        color: colors.accent,
        borderRadius: context.radii.lgAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: EdgeInsets.all(spacing.md),
            child: Row(
              children: [
                Icon(AppIcons.autoUpdate, color: colors.onAccent),
                SizedBox(width: spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.updateAvailable(release.version.toString()),
                        style: context.typography.body.copyWith(
                          color: colors.onAccent,
                        ),
                      ),
                      Text(
                        note,
                        style: context.typography.label.copyWith(
                          color: colors.onAccent.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!installing) ...[
                  SizedBox(width: spacing.sm),
                  AppButton(
                    label: l10n.updateInstallNow,
                    variant: AppButtonVariant.tonal,
                    onPressed: () => unawaited(
                      ref.read(updateControllerProvider.notifier).install(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under a profile being edited, the row says whose its settings are, and
/// what belongs to the device fades without closing.
class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.link,
    required this.scope,
    required this.drafted,
    required this.selected,
    required this.onTap,
  });

  static const double deviceOpacity = 0.45;

  final SettingLink link;
  final ProfileScope? scope;

  /// Edited in the profile's draft and not applied.
  final bool drafted;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final labels = link.labels(l10n);
    final scope = this.scope;
    final tile = AppNavigationTile(
      title: labels.title,
      subtitle: scope?.subtitle ?? labels.description,
      mark: drafted
          ? AppStatusPill(
              text: l10n.profileDraftMark,
              tone: AppStatusTone.warning,
            )
          : null,
      subtitleMark: scope != null && scope.own
          ? Icon(
              AppIcons.statusDot,
              size: AppIconSize.sm,
              color: context.colors.accentText,
            )
          : null,
      icon: link.icon,
      selected: selected,
      onTap: onTap,
    );
    return scope != null && scope.device
        ? Opacity(opacity: deviceOpacity, child: tile)
        : tile;
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: context.spacing.md),
    child: AppSection(
      label: label,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(children: children),
      ),
    ),
  );
}

/// What the query would find once another setting is turned on, each leading to
/// that one.
class _Waiting extends ConsumerWidget {
  const _Waiting({required this.query, required this.onOpen});

  final String query;
  final ValueChanged<SettingLink> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final waiting = [
      for (final link in searchWaitingSettings(context, ref, query).found)
        if (settingWaitingFor(link, ref.watch) case final wanted?)
          (link: link, wanted: wanted),
    ];
    if (waiting.isEmpty) {
      return SliverToBoxAdapter(
        child: AppEmptyState(
          icon: AppIcons.search,
          title: l10n.commonNothingFound,
        ),
      );
    }
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: context.radii.lgAll,
      ),
      sliver: SliverList.builder(
        itemCount: waiting.length,
        itemBuilder: (context, index) {
          final (:link, :wanted) = waiting[index];
          return AppNavigationTile(
            icon: link.icon,
            title: link.labels(l10n).title,
            subtitle: l10n.settingsSearchWaits(wanted.labels(l10n).title),
            onTap: () => onOpen(wanted),
          );
        },
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.result,
    required this.edited,
    required this.editedName,
    required this.onOpen,
  });

  final String query;
  final SettingSearchResult result;

  /// The profile the screens edit and its name as shown, null for the
  /// standard settings.
  final SettingsProfile? edited;
  final String? editedName;
  final ValueChanged<SettingLink> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (:found, :retyped) = result;
    if (found.isEmpty) return _Waiting(query: query, onOpen: onOpen);

    final separator = Directionality.of(context) == TextDirection.rtl
        ? ' ‹ '
        : ' › ';
    final list = DecoratedSliver(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: context.radii.lgAll,
      ),
      sliver: SliverList.builder(
        itemCount: found.length,
        itemBuilder: (context, index) {
          final link = found[index];
          final labels = link.labels(l10n);
          final ancestors = link.ancestors;
          final scope = switch (edited) {
            final profile? => profileScopeOfResult(link, profile, l10n),
            null => null,
          };
          final way = ancestors.isEmpty
              ? labels.description
              : [for (final ancestor in ancestors) ancestor.labels(l10n).title]
                    .join(separator);
          final tile = AppNavigationTile(
            icon: link.icon,
            title: labels.title,
            subtitle: scope == null ? way : [?way, scope.subtitle].join(' · '),
            subtitleMark: scope != null && scope.own
                ? Icon(
                    AppIcons.statusDot,
                    size: AppIconSize.sm,
                    color: context.colors.accentText,
                  )
                : null,
            onTap: () => onOpen(link),
          );
          return scope != null && scope.device
              ? Opacity(opacity: _LinkTile.deviceOpacity, child: tile)
              : tile;
        },
      ),
    );
    if (retyped == null && edited == null) return list;
    return SliverMainAxisGroup(
      slivers: [
        if (editedName case final name?)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: context.spacing.sm),
              child: Text(
                [
                  l10n.settingsGroupTunnel,
                  l10n.settingsGroupProfile(name),
                ].join(' · '),
                style: context.typography.label.copyWith(
                  color: context.colors.textMuted,
                ),
              ),
            ),
          ),
        if (retyped != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: context.spacing.sm),
              child: AppHint(title: l10n.settingsSearchOtherLayout(retyped)),
            ),
          ),
        list,
      ],
    );
  }
}
