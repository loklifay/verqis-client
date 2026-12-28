import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/settings/settings_tiles_skin.dart';
import '../../domain/traffic/rule_group.dart';
import '../../core/result.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/connection_state_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reorder_grid.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/search_field.dart';
import '../home/connect_readiness.dart';
import '../home/connection_fallback_providers.dart';
import '../home/pause_control.dart';
import '../home/connection_providers.dart';
import '../home/home_features.dart';
import '../traffic/dpi_bypass_actions.dart';
import '../traffic/kill_switch_actions.dart';
import '../traffic/traffic_providers.dart';
import 'proxy_actions.dart';
import 'proxy_providers.dart';
import 'settings_providers.dart';
import 'setting_registry.dart';
import 'setting_search.dart';
import 'settings_tile.dart';
import 'settings_tile_faces.dart';
import 'settings_tiles_skin_providers.dart';
import 'settings_tiles_providers.dart';

/// A tile stays pinned where its subject is not offered, but is not shown.
bool _offered(SettingsTileContent content, ProviderReader read) =>
    switch (content) {
      StatusTile(status: SettingsStatus.ports) => settingOffered(
        SettingLink.ports,
        read,
      ),
      StatusTile() => true,
      SwitchTile(:final which) => settingOffered(which.link, read),
      LinkTile(:final link) => settingOffered(link, read),
    };

String _titleOf(
  SettingsTileContent content,
  AppLocalizations l10n,
) => switch (content) {
  StatusTile(status: SettingsStatus.connection) => l10n.settingsTileConnection,
  StatusTile(status: SettingsStatus.ports) => l10n.screenPortForwarding,
  StatusTile(status: SettingsStatus.server) => l10n.settingsTileServer,
  StatusTile(status: SettingsStatus.traffic) => l10n.settingsTileTraffic,
  SwitchTile(which: SettingsSwitch.killSwitch) => l10n.screenKillSwitch,
  SwitchTile(which: SettingsSwitch.dpiBypass) => l10n.screenDpiBypass,
  SwitchTile(which: SettingsSwitch.splitTunneling) => l10n.screenSplitTunneling,
  SwitchTile(which: SettingsSwitch.proxy) => l10n.screenProxy,
  SwitchTile(which: SettingsSwitch.dnsTunnelOnly) => l10n.dnsTunnelOnly,
  SwitchTile(which: SettingsSwitch.autoConnect) =>
    l10n.settingsApplicationAutoConnect,
  LinkTile(:final link) => link.labels(l10n).title,
};

IconData _iconOf(SettingsTileContent content) => switch (content) {
  StatusTile(status: SettingsStatus.connection) => AppIcons.stateConnected,
  StatusTile(status: SettingsStatus.ports) => AppIcons.entrancePort,
  StatusTile(status: SettingsStatus.server) => AppIcons.server,
  StatusTile(status: SettingsStatus.traffic) => AppIcons.appMonitor,
  SwitchTile(which: SettingsSwitch.killSwitch) => AppIcons.killSwitch,
  SwitchTile(which: SettingsSwitch.dpiBypass) => AppIcons.dpiBypass,
  SwitchTile(which: SettingsSwitch.splitTunneling) => AppIcons.splitTunneling,
  SwitchTile(which: SettingsSwitch.proxy) => AppIcons.connection,
  SwitchTile(which: SettingsSwitch.dnsTunnelOnly) => AppIcons.tunnelOnlyDns,
  SwitchTile(which: SettingsSwitch.autoConnect) => AppIcons.autoConnect,
  LinkTile(:final link) => link.icon,
};

String _sizeLabel(SettingsTileSize size, AppLocalizations l10n) =>
    switch (size) {
      SettingsTileSize.small => l10n.settingsTileSizeSmall,
      SettingsTileSize.wide => l10n.settingsTileSizeWide,
      SettingsTileSize.full => l10n.settingsTileSizeFull,
    };

/// The tiles pinned over the groups of Settings, or an offer to pin one.
class SettingsTiles extends ConsumerWidget {
  const SettingsTiles({
    required this.editing,
    required this.onEditing,
    required this.onOpen,
    super.key,
  });

  final bool editing;
  final ValueChanged<bool> onEditing;
  final ValueChanged<SettingLink> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final controller = ref.read(settingsTilesControllerProvider.notifier);
    final shown = [
      for (final (index, tile)
          in ref.watch(settingsTilesControllerProvider).indexed)
        if (_offered(tile.content, ref.watch)) (index: index, tile: tile),
    ];
    if (shown.isEmpty && !editing) {
      return Padding(
        padding: EdgeInsets.only(bottom: spacing.md),
        child: const _Offer(),
      );
    }

    final skin = ref.watch(settingsTilesSkinControllerProvider);
    final router = GoRouter.of(context);
    void open(SettingsTileContent content) => switch (content) {
      StatusTile(status: SettingsStatus.connection) => router.go(
        AppRoutes.home,
      ),
      StatusTile(status: SettingsStatus.ports) => onOpen(SettingLink.ports),
      StatusTile(status: SettingsStatus.server) => router.go(AppRoutes.servers),
      StatusTile(status: SettingsStatus.traffic) => router.go(AppRoutes.home),
      SwitchTile(:final which) => onOpen(which.link),
      LinkTile(:final link) => onOpen(link),
    };

    return Padding(
      padding: EdgeInsets.only(bottom: spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Joined(
            joined: skin == SettingsTilesSkin.panel && !editing,
            builder: (gap, dividers) => AppReorderGrid(
              ids: [for (final (:tile, index: _) in shown) tile.content.key],
              spans: [for (final (:tile, index: _) in shown) tile.size.span],
              rowHeight: settingsTileRowHeight(context, skin),
              gap: gap,
              dividers: dividers,
              movable: editing,
              borderRadius: context.radii.lgAll,
              moveEarlierLabel: l10n.settingsTileMoveEarlier,
              moveLaterLabel: l10n.settingsTileMoveLater,
              onMove: (from, to) => unawaited(
                controller.move(shown[from].index, shown[to].index),
              ),
              builder: (context, index, span) {
                final tile = shown[index].tile;
                final content = tile.content;
                return _Plaque(
                  tile: tile,
                  skin: skin,
                  editing: editing,
                  onOpen: () => open(content),
                  onEdit: () => onEditing(true),
                  onRemove: () => unawaited(controller.unpin(content)),
                  onResize: content.sizes.length > 1
                      ? () => unawaited(controller.resize(content))
                      : null,
                );
              },
            ),
          ),
          if (editing) ...[
            if (shown.isNotEmpty) SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.settingsTilesAdd,
              icon: AppIcons.create,
              variant: AppButtonVariant.soft,
              expand: true,
              onPressed: () => unawaited(_showPicker(context)),
            ),
            SizedBox(height: spacing.sm),
            Text(
              l10n.settingsTilesEditHint,
              style: context.typography.label.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Offer extends StatelessWidget {
  const _Offer();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    return AppCard(
      onTap: () => unawaited(_showPicker(context)),
      padding: EdgeInsets.all(spacing.md),
      child: Row(
        children: [
          Icon(AppIcons.create, color: colors.accentText),
          SizedBox(width: spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.settingsTilesAdd,
                  style: context.typography.body.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  l10n.settingsTilesEmpty,
                  style: context.typography.label.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Plaque extends ConsumerWidget {
  const _Plaque({
    required this.tile,
    required this.skin,
    required this.editing,
    required this.onOpen,
    required this.onEdit,
    required this.onRemove,
    required this.onResize,
  });

  final SettingsTile tile;
  final SettingsTilesSkin skin;
  final bool editing;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final VoidCallback? onResize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final content = tile.content;
    final title = _titleOf(content, l10n);
    final status = ref.watch(displayedConnectionStatusProvider);
    final on = switch (content) {
      SwitchTile(:final which) => _switchOn(ref, which),
      StatusTile(status: SettingsStatus.connection) =>
        status == ConnectionStatus.connected ||
            status == ConnectionStatus.connecting,
      _ => null,
    };
    final lit = on ?? false;
    final connection = content == const StatusTile(SettingsStatus.connection);
    final (VoidCallback? onTap, VoidCallback? onLongPress) = switch (content) {
      _ when editing => (null, null),
      SwitchTile(which: SettingsSwitch.killSwitch)
          when !ref.watch(onDesktopHostProvider) =>
        (onOpen, onOpen),
      SwitchTile(:final which) => (
        () => unawaited(_toggle(context, ref, which, on: lit)),
        onOpen,
      ),
      StatusTile(status: SettingsStatus.connection)
          when ref.watch(connectBlockProvider) != null ||
              status == ConnectionStatus.disconnecting =>
        (onOpen, onOpen),
      StatusTile(status: SettingsStatus.connection) => (
        () => unawaited(pressConnect(ref, l10n)),
        onOpen,
      ),
      _ => (onOpen, onEdit),
    };
    final Widget card = SettingsTileFace(
      skin: skin,
      tile: tile,
      icon: connection
          ? (lit ? AppIcons.stateConnected : AppIcons.stateDisconnected)
          : _iconOf(content),
      title: connection
          ? connectionStateLabel(
              l10n,
              status,
              stage: ref.watch(connectingStageControllerProvider),
            )
          : title,
      on: on,
      grounded: editing,
      onTap: onTap,
      onLongPress: onLongPress,
    );
    final switched = on == null
        ? card
        : Semantics(toggled: on, label: title, child: card);
    if (!editing) return switched;
    final resize = onResize;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: switched),
        PositionedDirectional(
          top: -8,
          start: -8,
          child: _Badge(
            icon: AppIcons.tileRemove,
            color: colors.danger,
            glyph: colors.onAccent,
            label: l10n.settingsTileRemove(title),
            onPressed: onRemove,
          ),
        ),
        if (resize != null)
          PositionedDirectional(
            bottom: 0,
            end: 0,
            child: _Badge(
              icon: AppIcons.tileResize,
              color: colors.surfaceRaised,
              glyph: colors.textSecondary,
              label: l10n.settingsTileResize(title),
              onPressed: resize,
            ),
          ),
      ],
    );
  }
}

bool _switchOn(WidgetRef ref, SettingsSwitch which) => switch (which) {
  SettingsSwitch.killSwitch =>
    ref
        .watch(homeFeaturesProvider)
        .any(
          (state) =>
              state.feature == HomeFeature.killSwitch && state.on == true,
        ),
  SettingsSwitch.dpiBypass => ref.watch(dpiBypassEnabledControllerProvider),
  SettingsSwitch.splitTunneling =>
    ref.watch(editedTrafficPolicyProvider)?.rulesEnabled ?? false,
  SettingsSwitch.proxy => ref.watch(activeProxyProfileProvider).enabled,
  SettingsSwitch.dnsTunnelOnly =>
    ref.watch(editedTrafficPolicyProvider)?.tunnelOnlyDns ?? false,
  SettingsSwitch.autoConnect => ref.watch(autoConnectControllerProvider),
};

/// Through what the section's own switch runs, its questions included.
Future<void> _toggle(
  BuildContext context,
  WidgetRef ref,
  SettingsSwitch which, {
  required bool on,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policies = ref.read(trafficPolicyControllerProvider.notifier);
  Future<void> reported(Future<Result<void>> write) async {
    if (await write case Failure(:final failure)) toasts.failure(failure, l10n);
  }

  switch (which) {
    case SettingsSwitch.killSwitch:
      await chooseKillSwitchMode(
        context,
        ref,
        on ? KillSwitchMode.off : lastKillSwitchMode(ref),
      );
    case SettingsSwitch.dpiBypass:
      await setDpiBypass(context, ref, enabled: !on);
    case SettingsSwitch.splitTunneling:
      await reported(policies.setRulesEnabled(enabled: !on));
    case SettingsSwitch.proxy:
      await chooseProxyMode(
        context,
        ref,
        on ? ProxyMode.off : lastProxyMode(ref),
        wasEnabled: on,
      );
    case SettingsSwitch.dnsTunnelOnly:
      await reported(policies.setTunnelOnlyDns(enabled: !on));
    case SettingsSwitch.autoConnect:
      await ref.read(autoConnectControllerProvider.notifier).set(enabled: !on);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.icon,
    required this.color,
    required this.glyph,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final Color color;
  final Color glyph;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 30,
    child: Stack(
      alignment: Alignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: const SizedBox.square(dimension: 22),
        ),
        AppGlyphButton(
          icon: icon,
          color: glyph,
          size: 14,
          extent: 30,
          tooltip: label,
          semanticLabel: label,
          onPressed: onPressed,
        ),
      ],
    ),
  );
}

/// Stays open for one tile after another. A pinned one is taken off again.
Future<void> _showPicker(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).settingsTilesAdd,
  icon: AppIcons.create,
  builder: (context) => const _Picker(),
);

class _Picker extends ConsumerStatefulWidget {
  const _Picker();

  @override
  ConsumerState<_Picker> createState() => _PickerState();
}

class _PickerState extends ConsumerState<_Picker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final pinned = {
      for (final tile in ref.watch(settingsTilesControllerProvider))
        tile.content,
    };
    final controller = ref.read(settingsTilesControllerProvider.notifier);
    Widget row(SettingsTileContent content, {String? subtitle}) {
      final on = pinned.contains(content);
      return AppListTile(
        icon: _iconOf(content),
        title: _titleOf(content, l10n),
        subtitle:
            subtitle ??
            [for (final size in content.sizes) _sizeLabel(size, l10n)]
                .join(' · '),
        trailing: Icon(
          on ? AppIcons.check : AppIcons.create,
          color: on ? context.colors.success : context.colors.accentText,
        ),
        selected: on,
        onTap: () =>
            unawaited(on ? controller.unpin(content) : controller.pin(content)),
      );
    }

    final search = SearchField(
      hint: l10n.settingsSearchHint,
      query: _query,
      onQuery: (value) => setState(() => _query = value),
    );
    if (_query.trim().isNotEmpty) {
      final (:found, retyped: _) = searchOfferedSettings(context, ref, _query);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          SizedBox(height: spacing.md),
          if (found.isEmpty)
            AppEmptyState(icon: AppIcons.search, title: l10n.commonNothingFound)
          else
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final link in found)
                    row(LinkTile(link), subtitle: settingWhere(link, l10n)),
                ],
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        search,
        SizedBox(height: spacing.md),
        AppSection(
          label: l10n.settingsTilesSwitches,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final which in SettingsSwitch.values)
                  if (_offered(SwitchTile(which), ref.watch))
                    row(SwitchTile(which)),
              ],
            ),
          ),
        ),
        SizedBox(height: spacing.md),
        AppSection(
          label: l10n.settingsTilesStatus,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final status in SettingsStatus.values)
                  if (_offered(StatusTile(status), ref.watch))
                    row(StatusTile(status)),
              ],
            ),
          ),
        ),
        SizedBox(height: spacing.md),
        AppSection(
          label: l10n.settingsTilesLinks,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final group in SettingGroup.values)
                  for (final link in group.links)
                    if (settingOffered(link, ref.watch)) row(LinkTile(link)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The tiles on one card with hairlines between them, or each on its own.
class _Joined extends StatelessWidget {
  const _Joined({required this.joined, required this.builder});

  final bool joined;
  final Widget Function(double? gap, Color? dividers) builder;

  @override
  Widget build(BuildContext context) {
    if (!joined) return builder(null, null);
    return AppCard(
      padding: EdgeInsets.zero,
      child: builder(1, context.colors.surfaceRaised),
    );
  }
}

/// A fixed few tiles as [skin] draws them, read from the live state, to
/// choose a skin by.
class SettingsTilesPreview extends StatelessWidget {
  const SettingsTilesPreview({required this.skin, super.key});

  final SettingsTilesSkin skin;

  static const List<SettingsTile> _sample = [
    SettingsTile(StatusTile(SettingsStatus.connection), SettingsTileSize.wide),
    SettingsTile(SwitchTile(SettingsSwitch.killSwitch), SettingsTileSize.small),
    SettingsTile(SwitchTile(SettingsSwitch.dpiBypass), SettingsTileSize.small),
    SettingsTile(StatusTile(SettingsStatus.server), SettingsTileSize.wide),
    SettingsTile(
      SwitchTile(SettingsSwitch.splitTunneling),
      SettingsTileSize.small,
    ),
    SettingsTile(LinkTile(SettingLink.appearance), SettingsTileSize.small),
    SettingsTile(StatusTile(SettingsStatus.traffic), SettingsTileSize.full),
  ];

  static void _nothing() {}

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ExcludeFocus(
      child: IgnorePointer(
        child: _Joined(
          joined: skin == SettingsTilesSkin.panel,
          builder: (gap, dividers) => AppReorderGrid(
            ids: [for (final tile in _sample) tile.content.key],
            spans: [for (final tile in _sample) tile.size.span],
            rowHeight: settingsTileRowHeight(context, skin),
            gap: gap,
            dividers: dividers,
            onMove: (_, _) {},
            builder: (context, index, _) => _Plaque(
              tile: _sample[index],
              skin: skin,
              editing: false,
              onOpen: _nothing,
              onEdit: _nothing,
              onRemove: _nothing,
              onResize: null,
            ),
          ),
        ),
      ),
    ),
  );
}
