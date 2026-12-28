import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/privacy_providers.dart';
import 'missing_server_screen.dart';
import 'outbound_address_providers.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';

/// Chosen from the machine: `iptables` accepts an address that is not up, and
/// nothing answers on it.
class OutboundAddressScreen extends ConsumerStatefulWidget {
  const OutboundAddressScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<OutboundAddressScreen> createState() =>
      _OutboundAddressScreenState();
}

class _OutboundAddressScreenState extends ConsumerState<OutboundAddressScreen> {
  /// Null is the patch not applied.
  String? _chosen;
  bool _separateEgress = false;
  bool _seeded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final opened = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.screenOutboundAddress,
        icon: AppIcons.server,
      );
    }
    final (:server, :container) = opened;
    _seed(container);

    final addresses = ref.watch(serverAddressesProvider(widget.serverId));
    final busy = ref
        .watch(serverPatchesControllerProvider(widget.serverId))
        .isLoading;
    final current =
        OutboundAddressPatch.addressOf(
          container.settingsOfPatch(ServerPatchId.outboundAddress),
        ) ??
        server.hostName;

    return AppScreen(
      title: l10n.screenOutboundAddress,
      subtitle: entranceSubtitle(opened.server, opened.container, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppStage(
            title: l10n.outboundAddressCurrent,
            child: AppStageWell(
              icon: AppIcons.transportWired,
              title: current,
              monospace: true,
              titlePrivacy: PrivacyCategory.addresses,
              onTap: () => unawaited(copyText(ref, l10n, current)),
              action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSection(
                label: l10n.outboundAddressChoice,
                footnote: AppHint(title: l10n.outboundAddressMessage),
                child: switch (addresses) {
                  AsyncData(:final value) => _Choice(
                    server: server,
                    addresses: value,
                    chosen: _chosen,
                    onChanged: (address) => setState(() => _chosen = address),
                  ),
                  AsyncError() => AppBanner(
                    kind: AppMessageKind.error,
                    message: l10n.outboundAddressUnreadable,
                    action: AppButton(
                      label: l10n.commonRetry,
                      variant: AppButtonVariant.text,
                      onPressed: () => ref.invalidate(
                        serverAddressesProvider(widget.serverId),
                      ),
                    ),
                  ),
                  _ => const AppBusy(),
                },
              ),
              if (_chosen != null) ...[
                SizedBox(height: spacing.lg),
                AppSection(
                  label: l10n.outboundKeys,
                  footnote: AppHint(title: l10n.outboundSeparateEgressMessage),
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: AppSwitchTile(
                      title: l10n.outboundSeparateEgress,
                      value: _separateEgress,
                      onChanged: (value) =>
                          setState(() => _separateEgress = value),
                    ),
                  ),
                ),
              ],
              SizedBox(height: spacing.xl),
              AppButton(
                label: l10n.commonSave,
                expand: true,
                loading: busy,
                onPressed: busy || addresses.value == null
                    ? null
                    : () => unawaited(_save(l10n)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Once: watching would undo a choice whenever the server list is written.
  void _seed(ContainerConfig container) {
    if (_seeded) return;
    _seeded = true;
    final settings = container.settingsOfPatch(ServerPatchId.outboundAddress);
    _chosen = OutboundAddressPatch.addressOf(settings);
    _separateEgress = OutboundAddressPatch.separatesEgress(settings);
  }

  Future<void> _save(AppLocalizations l10n) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final saved = await writeServerPatches(
      scope,
      l10n,
      widget.serverId,
      working: l10n.outboundAddressWriting,
      write: (patches) => patches.setOutboundAddress(
        widget.containerName,
        _chosen,
        separateEgress: _separateEgress,
      ),
    );
    if (!saved) return;
    scope.read(toastQueueProvider.notifier).success(l10n.outboundAddressSaved);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.server,
    required this.addresses,
    required this.chosen,
    required this.onChanged,
  });

  final Server server;
  final List<String> addresses;
  final String? chosen;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    if (addresses.length < 2) {
      return AppBanner(
        kind: AppMessageKind.info,
        message: l10n.outboundAddressSingle,
      );
    }

    return AppCard(
      padding: EdgeInsets.zero,
      child: AppChoiceList<String>(
        choices: [
          AppChoice(
            // «Not pinned».
            value: '',
            title: l10n.outboundAddressDefault,
            caption: server.hostName,
            captionPrivacy: PrivacyCategory.addresses,
          ),
          for (final address in addresses)
            AppChoice(
              value: address,
              title: address,
              titlePrivacy: PrivacyCategory.addresses,
            ),
        ],
        value: chosen ?? '',
        onChanged: (value) => onChanged(value.isEmpty ? null : value),
      ),
    );
  }
}
