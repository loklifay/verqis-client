import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_providers.dart';
import '../settings/background_work_notice.dart';
import '../settings/privacy_providers.dart';
import '../traffic/traffic_providers.dart';
import 'network_labels.dart';
import 'network_servers_section.dart';
import 'trusted_networks_providers.dart';

/// Only the current network can be added: listing networks would need the
/// permission this feature does without.
class TrustedNetworksScreen extends ConsumerWidget {
  const TrustedNetworksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final networks =
        ref.watch(trustedNetworksControllerProvider).value ?? const [];
    final current = ref.watch(currentNetworkProvider);
    final inService = ref.watch(networkRulesInServiceProvider);

    return AppScreen(
      title: l10n.screenTrustedNetworks,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (networks.isNotEmpty &&
              ref.watch(
                systemAlwaysOnControllerProvider.select(
                  (it) => it.alwaysOn == true,
                ),
              ))
            Padding(
              padding: EdgeInsets.only(bottom: spacing.lg),
              child: AppBanner(
                kind: AppMessageKind.warning,
                title: l10n.trustedNetworksAlwaysOnTitle,
                message: l10n.trustedNetworksAlwaysOnMessage,
              ),
            ),
          if (networks.isNotEmpty) const _StrictKillSwitchWarning(),
          if (networks.isNotEmpty)
            BackgroundWorkNotice(
              message: l10n.backgroundWorkNetworks,
              padding: EdgeInsets.only(bottom: spacing.lg),
            ),
          AppSectionColumns.single(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingAnchor(
                    link: SettingLink.trustedNetworksCurrent,
                    child: _CurrentNetwork(
                      current: current,
                      networks: networks,
                    ),
                  ),
                  SizedBox(height: spacing.sm),
                  AppHint(
                    title: l10n.trustedNetworksLimitsTitle,
                    text: inService
                        ? l10n.trustedNetworksLimitsServiceMessage
                        : l10n.trustedNetworksLimitsMessage,
                    rememberAs: 'trusted-networks-limits',
                  ),
                ],
              ),
              SettingAnchor(
                link: SettingLink.trustedNetworksSaved,
                child: _Saved(networks: networks, current: current.value),
              ),
              NetworkServersSection(current: current.value?.fingerprint),
            ],
          ),
        ],
      ),
    );
  }
}

/// Takes [gone] out of the list at once and offers it back to its places.
Future<void> _forget(
  WidgetRef ref,
  AppLocalizations l10n,
  List<TrustedNetwork> gone, {
  required String title,
  String? description,
  PrivacyCategory? descriptionPrivacy,
}) async {
  final controller = ref.read(trustedNetworksControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final before = ref.read(trustedNetworksControllerProvider).value ?? const [];
  final removed = gone.length == 1
      ? await controller.forget(gone.single)
      : await controller.forgetAll();
  if (removed case Failure(:final failure)) {
    toasts.failure(failure, l10n);
    return;
  }

  Future<void> restore() async {
    if (await controller.restore(gone, before: before) case Failure(
      :final failure,
    )) {
      toasts.failure(failure, l10n);
    }
  }

  toasts.undoable(
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    undoLabel: l10n.commonUndo,
    onUndo: () => unawaited(restore()),
  );
}

class _CurrentNetwork extends ConsumerStatefulWidget {
  const _CurrentNetwork({required this.current, required this.networks});

  final AsyncValue<ObservedNetwork?> current;
  final List<TrustedNetwork> networks;

  @override
  ConsumerState<_CurrentNetwork> createState() => _CurrentNetworkState();
}

class _CurrentNetworkState extends ConsumerState<_CurrentNetwork> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final network = widget.current.value;

    if (network == null) {
      final loading = widget.current.isLoading;
      return AppStage(
        title: l10n.trustedNetworksCurrent,
        status: loading ? null : l10n.trustedNetworksNoNetwork,
        child: loading ? const AppProgress() : null,
      );
    }

    final routersRead = ref.watch(networkRulesInServiceProvider);
    final saved = widget.networks
        .where((entry) => entry.covers(network, routersRead: routersRead))
        .firstOrNull;
    final namesake =
        saved == null &&
        widget.networks.any(
          (entry) => entry.fingerprint == network.fingerprint,
        );
    final bindable =
        saved != null && saved.routerMac == null && network.routerMac != null;
    final held = ref.watch(trustedNetworkHoldControllerProvider);

    return AppStage(
      title: l10n.trustedNetworksCurrent,
      status: switch ((saved, held)) {
        (null, _) => l10n.trustedNetworksStatusOther,
        (_, true) => l10n.trustedNetworksStatusHeld,
        (_, false) => l10n.trustedNetworksStatusTrusted,
      },
      tone: saved == null ? AppStatusTone.neutral : AppStatusTone.good,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppStageWell(
            icon: transportIcon(network.fingerprint.transport),
            title:
                network.name ??
                transportLabel(l10n, network.fingerprint.transport),
            titlePrivacy: network.name == null ? null : PrivacyCategory.names,
            detail: fingerprintDetails(l10n, network.fingerprint),
            detailPrivacy: PrivacyCategory.addresses,
          ),
          SizedBox(height: spacing.md),
          if (namesake) ...[
            AppStatusLine(
              text: network.routerMac == null
                  ? l10n.trustedNetworksRouterSilent
                  : l10n.trustedNetworksOtherRouter,
              tone: AppStatusTone.warning,
            ),
            SizedBox(height: spacing.sm),
          ],
          if (bindable) ...[
            AppButton(
              label: l10n.trustedNetworksBindRouter,
              expand: true,
              onPressed: _busy
                  ? null
                  : () => unawaited(_run(() => _bind(l10n, network))),
            ),
            SizedBox(height: spacing.sm),
          ],
          if (saved case final entry?)
            AppButton(
              label: l10n.trustedNetworksForget,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: _busy
                  ? null
                  : () => unawaited(_run(() => _untrust(l10n, entry))),
            )
          else
            AppButton(
              label: l10n.trustedNetworksTrust,
              icon: AppIcons.trustedNetworks,
              expand: true,
              onPressed: _busy
                  ? null
                  : () => unawaited(_run(() => _trust(context, l10n, network))),
            ),
        ],
      ),
    );
  }

  /// Disabled rather than spinning: a spinner under the strict kill switch's
  /// question would turn for as long as the question is open.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bind(AppLocalizations l10n, ObservedNetwork network) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    if (await ref
            .read(trustedNetworksControllerProvider.notifier)
            .bindToRouter(network)
        case Failure(:final failure)) {
      toasts.failure(failure, l10n);
    }
  }

  Future<void> _untrust(AppLocalizations l10n, TrustedNetwork entry) => _forget(
    ref,
    l10n,
    [entry],
    title: l10n.trustedNetworksForgotten,
    description: entry.title,
    descriptionPrivacy: entry.title == null ? null : PrivacyCategory.names,
  );

  /// Under the strict kill switch «no tunnel here» means «no network here».
  Future<void> _trust(
    BuildContext context,
    AppLocalizations l10n,
    ObservedNetwork network,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    if (ref.read(networkRulesInServiceProvider) &&
        ref.read(activeTrafficPolicyProvider).killSwitch ==
            KillSwitchMode.strict) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.trustedNetworksSoftensKillSwitchTitle,
        message: l10n.trustedNetworksSoftensKillSwitchMessage,
        icon: AppIcons.killSwitch,
        confirmLabel: l10n.commonApply,
      );
      if (!confirmed) return;
      await ref
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.soft);
    }
    if (await ref
            .read(trustedNetworksControllerProvider.notifier)
            .trust(network)
        case Failure(:final failure)) {
      toasts.failure(failure, l10n);
    }
  }
}

class _Saved extends ConsumerWidget {
  const _Saved({required this.networks, required this.current});

  final List<TrustedNetwork> networks;
  final ObservedNetwork? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rulesInService = ref.watch(networkRulesInServiceProvider);
    final names = !rulesInService;
    final named =
        ref.watch(networkNamesSupportedProvider).value == true &&
        ref.watch(networkNamesGrantedProvider).value == true;

    return AppSection(
      label: l10n.trustedNetworksSaved,
      action: networks.length > 1
          ? AppButton(
              label: l10n.trustedNetworksForgetAll,
              variant: AppButtonVariant.text,
              onPressed: () => unawaited(
                _forget(
                  ref,
                  l10n,
                  networks,
                  title: l10n.trustedNetworksForgottenAll,
                ),
              ),
            )
          : null,
      footnote: names
          ? AppStatusLine(
              text: named ? l10n.networkNamesOn : l10n.trustedNetworksNamesHint,
              tone: named ? AppStatusTone.good : AppStatusTone.neutral,
              tapHint: l10n.screenNetworkNames,
              onTap: () =>
                  GoRouter.of(context)
                      .openSetting(SettingLink.trustedNetworksNames),
            )
          : null,
      child: networks.isEmpty
          ? AppHint(
              title: l10n.trustedNetworksEmpty,
              text: l10n.trustedNetworksEmptyMessage,
            )
          : AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final network in networks)
                    _NetworkTile(
                      network: network,
                      isCurrent: switch (current) {
                        final here? => network.covers(
                          here,
                          routersRead: rulesInService,
                        ),
                        null => false,
                      },
                    ),
                ],
              ),
            ),
    );
  }
}

/// For a contradiction made by turning the mode on afterwards or restoring a
/// list onto a machine already blocking everything.
class _StrictKillSwitchWarning extends ConsumerWidget {
  const _StrictKillSwitchWarning();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(networkRulesInServiceProvider)) {
      return const SizedBox.shrink();
    }
    if (ref.watch(
          activeTrafficPolicyProvider.select((policy) => policy.killSwitch),
        ) !=
        KillSwitchMode.strict) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.lg),
      child: AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.trustedNetworksStrictKillSwitchTitle,
        message: l10n.trustedNetworksStrictKillSwitchMessage,
        action: AppButton(
          label: l10n.trustedNetworksSoftenKillSwitch,
          onPressed: () => unawaited(
            ref
                .read(trafficPolicyControllerProvider.notifier)
                .setKillSwitch(KillSwitchMode.soft),
          ),
        ),
      ),
    );
  }
}

class _NetworkTile extends ConsumerWidget {
  const _NetworkTile({required this.network, required this.isCurrent});

  final TrustedNetwork network;
  final bool isCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final title = network.title;

    return AppListTile(
      icon: transportIcon(network.fingerprint.transport),
      title: title ?? transportLabel(l10n, network.fingerprint.transport),
      titlePrivacy: title == null ? null : PrivacyCategory.names,
      subtitle: [
        fingerprintDetails(l10n, network.fingerprint),
        if (network.routerMac != null) l10n.trustedNetworksBound,
      ].join(' · '),
      subtitlePrivacy: PrivacyCategory.addresses,
      selected: isCurrent,
      onTap: () => _rename(context, ref),
      trailing: AppGlyphButton(
        icon: AppIcons.delete,
        color: context.colors.danger,
        tooltip: l10n.trustedNetworksForget,
        onPressed: () => unawaited(
          _forget(
            ref,
            l10n,
            [network],
            title: l10n.trustedNetworksForgotten,
            description: title,
            descriptionPrivacy: title == null ? null : PrivacyCategory.names,
          ),
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(trustedNetworksControllerProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final label = await showTextDialog(
      context,
      title: l10n.trustedNetworksRenameTitle,
      message: l10n.trustedNetworksRenameMessage,
      hint: l10n.trustedNetworksRenameHint,
      current: network.label ?? '',
    );
    if (label == null) return;
    await controller.rename(network, label);
  }
}
