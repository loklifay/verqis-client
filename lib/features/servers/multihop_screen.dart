import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/multihop_chain.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/server/multihop.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_chain.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../traffic/traffic_providers.dart';
import 'chain_stay_card.dart';
import 'missing_server_screen.dart';
import 'multihop_providers.dart';
import 'patch_labels.dart';
import 'server_labels.dart';
import 'servers_providers.dart';

class MultihopScreen extends ConsumerStatefulWidget {
  const MultihopScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<MultihopScreen> createState() => _MultihopScreenState();
}

class _MultihopScreenState extends ConsumerState<MultihopScreen> {
  ChainCandidate? _exit;
  Set<String>? _chosen;
  List<String>? _stayCountries;
  List<String>? _staySubnets;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(
      multihopControllerProvider(widget.serverId, widget.containerName),
    );

    return switch (view) {
      AsyncData(:final value) => _body(context, l10n, value),
      AsyncError() => MissingServerScreen(
        title: l10n.patchMultihopTitle,
        icon: AppIcons.iconNetwork,
      ),
      _ => AppScreen(title: l10n.patchMultihopTitle, child: const AppBusy()),
    };
  }

  Widget _body(BuildContext context, AppLocalizations l10n, MultihopView view) {
    final spacing = context.spacing;
    final busy = ref
        .watch(
          multihopControllerProvider(widget.serverId, widget.containerName),
        )
        .isLoading;
    final chosen = _chosen ?? _seedChosen(view);
    final exit = _exit ?? _seedExit(view);
    final countries = _stayCountries ?? view.stay.countries;
    final subnets = _staySubnets ?? view.stay.subnets;
    final warnings = [
      if (view.isChained && view.exitServer == null) l10n.multihopExitMissing,
      if (view.exitHalf == MultihopExitHalf.gone) l10n.multihopExitHalfGone,
    ];

    return AppScreen(
      title: l10n.patchMultihopTitle,
      subtitle: entranceSubtitle(view.server, view.container, l10n),
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final warning in warnings) ...[
            AppBanner(kind: AppMessageKind.warning, message: warning),
            SizedBox(height: spacing.lg),
          ],
          AppSectionColumns(
            blocks: [
              _Path(view: view),
              if (view.candidates.isEmpty)
                AppBanner(
                  kind: AppMessageKind.info,
                  message: l10n.multihopNeedsSecondServer,
                )
              else ...[
                AppSection(
                  label: l10n.multihopExitTitle,
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: _ExitRow(
                      exit: exit,
                      onTap: busy || view.isChained
                          ? null
                          : () => unawaited(_pickExit(l10n, view, exit)),
                    ),
                  ),
                ),
                if (!view.isXray)
                  AppSection(
                    label: l10n.multihopWho,
                    child: _Accesses(
                      view: view,
                      chosen: chosen,
                      onChanged: busy
                          ? null
                          : (address, wanted) => setState(() {
                              _chosen = {
                                for (final entry in chosen)
                                  if (entry != address) entry,
                                if (wanted) address,
                              };
                            }),
                    ),
                  ),
                if (!view.isXray)
                  AppSection(
                    label: l10n.multihopStayTitle,
                    child: ChainStayCard(
                      countries: countries,
                      subnets: subnets,
                      onCountries: busy
                          ? null
                          : (value) => setState(() => _stayCountries = value),
                      onSubnets: busy
                          ? null
                          : (value) => setState(() => _staySubnets = value),
                    ),
                  ),
                _Actions(
                  view: view,
                  busy: busy,
                  onEnable: exit == null
                      ? null
                      : () => unawaited(
                          _enable(l10n, exit, chosen, countries, subnets),
                        ),
                  onSave: () =>
                      unawaited(_save(l10n, chosen, countries, subnets)),
                  onDisable: () => unawaited(_disable(l10n, view)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _keyOf(ChainCandidate candidate) =>
      '${candidate.server.id}/${candidate.container.containerName}';

  Future<void> _pickExit(
    AppLocalizations l10n,
    MultihopView view,
    ChainCandidate? current,
  ) async {
    final catalog = ref.read(serversControllerProvider).value?.catalog;
    final picked = await showAppSheet<String>(
      context: context,
      title: l10n.multihopExitTitle,
      builder: (context) => AppChoiceList<String>(
        flush: true,
        choices: [
          for (final candidate in view.candidates)
            AppChoice(
              value: _keyOf(candidate),
              title: candidate.server.name,
              titlePrivacy: serverNamePrivacy(
                candidate.server,
                group: catalog?.groupOf(candidate.server.id),
              ),
              caption: protocolLabel(candidate.container, l10n),
            ),
        ],
        value: current == null ? '' : _keyOf(current),
        onChanged: (value) => Navigator.of(context).pop(value),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _exit = view.candidates
          .where((candidate) => _keyOf(candidate) == picked)
          .firstOrNull;
    });
  }

  ChainCandidate? _seedExit(MultihopView view) {
    final exit = view.exit;
    if (exit == null) return null;
    for (final candidate in view.candidates) {
      if (candidate.server.id == exit.serverId &&
          candidate.container.containerName == exit.container) {
        return candidate;
      }
    }
    return null;
  }

  Set<String> _seedChosen(MultihopView view) {
    if (view.isChained) return view.chosen.toSet();
    final own = view.ownAddress;
    return own == null ? const {} : {own};
  }

  MultihopController get _controller => ref.read(
    multihopControllerProvider(widget.serverId, widget.containerName).notifier,
  );

  Future<Result<T>> _working<T>(
    String label,
    Future<Result<T>> Function() write,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final id = toasts.working(label);
    try {
      return await write();
    } finally {
      toasts.dismiss(id);
    }
  }

  Future<void> _enable(
    AppLocalizations l10n,
    ChainCandidate exit,
    Set<String> chosen,
    List<String> countries,
    List<String> subnets,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await _working(
      l10n.multihopEnabling,
      () => _controller.enable(
        exit,
        chosen.toList(),
        stayCountries: countries,
        staySubnets: subnets,
      ),
    );
    switch (result) {
      case Success():
        toasts.success(l10n.multihopEnabled);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _save(
    AppLocalizations l10n,
    Set<String> chosen,
    List<String> countries,
    List<String> subnets,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await _working(
      l10n.multihopSaving,
      () => _controller.setScope(
        chosen.toList(),
        stayCountries: countries,
        staySubnets: subnets,
      ),
    );
    switch (result) {
      case Success():
        toasts.success(l10n.multihopSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  /// XRay keeps the chain in this device's record alone, so taking it apart
  /// is undone by writing it back. The WireGuard family revokes an access on
  /// the exit, and a new one would be another key, so that is held.
  Future<void> _disable(AppLocalizations l10n, MultihopView view) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final scope = ProviderScope.containerOf(context, listen: false);
    final provider = multihopControllerProvider(
      widget.serverId,
      widget.containerName,
    );
    final previous = _seedExit(view);
    final result = await _working(l10n.multihopDisabling, _controller.disable);
    if (mounted) {
      setState(() {
        _exit = null;
        _chosen = null;
        _stayCountries = null;
        _staySubnets = null;
      });
    }
    switch (result) {
      case Success(value: MultihopRemoval.done) when view.isXray:
        if (previous == null) {
          toasts.success(l10n.multihopDisabled);
          return;
        }
        toasts.undoable(
          l10n.multihopDisabled,
          undoLabel: l10n.commonUndo,
          onUndo: () async {
            final held = scope.listen(provider, (_, _) {});
            try {
              await scope.read(provider.future);
              final restored = await scope
                  .read(provider.notifier)
                  .enable(previous, const []);
              if (restored case Failure(:final failure)) {
                toasts.failure(failure, l10n);
              }
            } finally {
              held.close();
            }
          },
        );
      case Success(value: MultihopRemoval.done):
        toasts.success(l10n.multihopDisabled);
      case Success():
        toasts.warning(l10n.multihopExitLeftAccess);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// The way traffic takes now: through the entry alone, or on to the exit.
/// The third line appears when the config uses the entry's own resolver,
/// which keeps every lookup on the entry.
class _Path extends ConsumerWidget {
  const _Path({required this.view});

  final MultihopView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final resolver = effectiveResolver(
      view.server,
      ref.watch(serverTrafficPolicyProvider(view.server.id)),
    );
    final onEntry =
        resolver.source == ResolverSource.amneziaDns ||
        resolver.source == ResolverSource.server;
    final answering = switch (view.health) {
      MultihopLinkHealth(interfaceUp: false) => false,
      MultihopLinkHealth(handshakeAge: Duration()) => true,
      _ => false,
    };
    final exitTone = switch (view.isXray) {
      _ when view.exitHalf == MultihopExitHalf.gone => AppStatusTone.warning,
      _ when view.exitServer == null => AppStatusTone.warning,
      true => AppStatusTone.good,
      false when answering => AppStatusTone.good,
      false => AppStatusTone.warning,
    };

    final exitServer = view.exitServer;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStage(
          title: l10n.multihopPathTitle,
          status: view.isChained
              ? [
                  patchStateLabel(view.state, l10n),
                  if (!view.isXray) _health(l10n),
                ].join(' · ')
              : l10n.multihopNotChained,
          tone: view.isChained ? exitTone : AppStatusTone.neutral,
          child: AppStatusChain.onStage(
            steps: [
              AppStatusStep(
                icon: ref.watch(onDesktopHostProvider)
                    ? AppIcons.deviceComputer
                    : AppIcons.devicePhone,
                title: l10n.dnsChainDevice,
              ),
              AppStatusStep(
                icon: AppIcons.server,
                title: view.server.name,
                titlePrivacy: ref.serverNamePrivacyOf(view.server),
                detail: l10n.multihopChainEntry,
              ),
              if (view.isChained)
                AppStatusStep(
                  icon: AppIcons.server,
                  title: exitServer?.name ?? l10n.multihopChainExit,
                  titlePrivacy: exitServer == null
                      ? null
                      : ref.serverNamePrivacyOf(exitServer),
                  detail: exitServer == null ? null : l10n.multihopChainExit,
                  tone: exitTone,
                ),
              AppStatusStep(icon: AppIcons.site, title: l10n.multihopChainNet),
            ],
          ),
        ),
        AppHint(
          title: l10n.multihopWhoSees,
          text: [
            l10n.multihopEntrySees,
            l10n.multihopExitSees,
            if (!view.stay.isEmpty) l10n.multihopEntrySeesStay,
            if (onEntry) l10n.multihopEntrySeesNames,
          ].join('\n\n'),
        ),
      ],
    );
  }

  /// A link that never handshaked is a dead exit, not a fresh one.
  String _health(AppLocalizations l10n) => switch (view.health) {
    MultihopLinkHealth(interfaceUp: false) => l10n.multihopHealthSilent,
    MultihopLinkHealth(handshakeAge: final Duration age) =>
      l10n.multihopHealthAnswered(agoLabel(l10n, age)),
    _ => l10n.multihopHealthSilent,
  };
}

class _ExitRow extends ConsumerWidget {
  const _ExitRow({required this.exit, required this.onTap});

  final ChainCandidate? exit;

  /// Null once the chain stands: the exit is changed by taking it apart.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final picked = exit;
    final title = picked?.server.name ?? l10n.multihopExitPick;
    final privacy = picked == null
        ? null
        : ref.serverNamePrivacyOf(picked.server);
    final subtitle = picked == null
        ? null
        : protocolLabel(picked.container, l10n);
    final tap = onTap;

    return tap == null
        ? AppListTile(
            title: title,
            titlePrivacy: privacy,
            subtitle: subtitle,
            icon: AppIcons.server,
          )
        : AppNavigationTile(
            title: title,
            titlePrivacy: privacy,
            subtitle: subtitle,
            icon: AppIcons.server,
            onTap: tap,
          );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.view,
    required this.busy,
    required this.onEnable,
    required this.onSave,
    required this.onDisable,
  });

  final MultihopView view;
  final bool busy;
  final VoidCallback? onEnable;
  final VoidCallback onSave;
  final VoidCallback onDisable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    if (!view.isChained) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(
            title: view.isXray
                ? l10n.multihopXrayHint
                : l10n.patchMultihopWarning,
          ),
          SizedBox(height: spacing.sm),
          AppButton(
            label: l10n.multihopEnable,
            expand: true,
            loading: busy,
            onPressed: busy ? null : onEnable,
          ),
        ],
      );
    }

    if (view.isXray) {
      return AppButton(
        label: l10n.multihopDisable,
        variant: AppButtonVariant.tonal,
        expand: true,
        loading: busy,
        onPressed: busy ? null : onDisable,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          label: l10n.commonSave,
          expand: true,
          loading: busy,
          onPressed: busy ? null : onSave,
        ),
        SizedBox(height: spacing.lg),
        AppHint(title: l10n.multihopDisableConfirm),
        SizedBox(height: spacing.sm),
        AppHoldButton(
          label: l10n.multihopDisable,
          icon: AppIcons.delete,
          tone: context.colors.danger,
          confirmMessage: l10n.multihopDisableConfirm,
          loading: busy,
          onConfirmed: busy ? null : onDisable,
        ),
      ],
    );
  }
}

class _Accesses extends ConsumerWidget {
  const _Accesses({
    required this.view,
    required this.chosen,
    required this.onChanged,
  });

  final MultihopView view;
  final Set<String> chosen;
  final void Function(String address, bool wanted)? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final own = view.ownAddress;
    final rows = <(String address, ServerClient client)>[
      for (final client in view.accesses)
        if (client.addresses.firstOrNull case final String address)
          (address, client),
    ];

    if (rows.isEmpty) {
      return AppBanner(
        kind: AppMessageKind.info,
        message: l10n.clientsEmptyMessage,
      );
    }

    final changed = onChanged;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (address, client) in rows)
            AppCheckboxTile(
              title: address == own
                  ? '${PrivateText.textOf(ref, client.name, PrivacyCategory.accessNames)}'
                        ' · ${l10n.multihopThisDevice}'
                  : client.name,
              titlePrivacy: address == own ? null : PrivacyCategory.accessNames,
              subtitle: address,
              subtitlePrivacy: PrivacyCategory.addresses,
              value: chosen.contains(address),
              onChanged: changed == null
                  ? null
                  : (wanted) => changed(address, wanted),
            ),
        ],
      ),
    );
  }
}
