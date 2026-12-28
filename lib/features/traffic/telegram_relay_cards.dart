import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/link_opener.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/telegram_relay.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/port_holder_label.dart';
import '../settings/proxy_providers.dart';
import '../settings/settings_providers.dart';
import 'telegram_relay_providers.dart';

/// Desktop: the loopback port Telegram is pointed at once, and how it stands.
class TelegramPortCard extends ConsumerStatefulWidget {
  const TelegramPortCard({super.key});

  @override
  ConsumerState<TelegramPortCard> createState() => _TelegramPortCardState();
}

class _TelegramPortCardState extends ConsumerState<TelegramPortCard> {
  final TextEditingController _port = TextEditingController();
  String? _portError;
  Timer? _reread;

  static const Duration _rereadEvery = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    _port.text = '${ref.read(dpiTelegramPortControllerProvider).port}';
    ref.invalidate(telegramRelayStatusProvider);
    _reread = Timer.periodic(
      _rereadEvery,
      (_) => ref.invalidate(telegramRelayStatusProvider),
    );
  }

  @override
  void dispose() {
    _reread?.cancel();
    _port.dispose();
    super.dispose();
  }

  Future<bool> _savePort(String value) async {
    final port = int.tryParse(value.trim()) ?? 0;
    if (port < 1 || port > 65535) {
      setState(
        () => _portError = AppLocalizations.of(context).proxyPortInvalid,
      );
      return false;
    }
    setState(() => _portError = null);
    await ref.read(dpiTelegramPortControllerProvider.notifier).setPort(port);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final port = ref.watch(dpiTelegramPortControllerProvider);
    final link = telegramSocksLink(
      host: '127.0.0.1',
      port: '${port.port}',
      user: port.user,
      password: port.password,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PortState(),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.all(spacing.lg),
                child: AppTextField(
                  controller: _port,
                  header: l10n.proxyPort,
                  helper: l10n.dpiTelegramPortHelper,
                  keyboardType: TextInputType.number,
                  errorText: _portError,
                  onCommit: _savePort,
                ),
              ),
              if (port.hasCredentials) ...[
                AppListTile(
                  icon: AppIcons.share,
                  title: l10n.proxyTelegramOpen,
                  onTap: () async {
                    final toasts = ref.read(toastQueueProvider.notifier);
                    if (!await ref.read(linkOpenerProvider)(link)) {
                      toasts.warning(l10n.proxyTelegramMissing);
                    }
                  },
                ),
                AppListTile(
                  icon: AppIcons.copy,
                  title: l10n.proxyTelegramCopy,
                  subtitle: link.toString(),
                  subtitlePrivacy: PrivacyCategory.secrets,
                  onTap: () => unawaited(copyText(ref, l10n, link.toString())),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A leaf of its own: the state is read again every few seconds.
class _PortState extends ConsumerWidget {
  const _PortState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(telegramRelayStatusProvider).value;
    final spacing = context.spacing;
    // Only a refused or taken port needs action.
    final Widget said = switch (status) {
      TelegramRelayStatus(state: TelegramRelayState.listening, held: true) =>
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.dpiTelegramPortHeld,
        ),
      TelegramRelayStatus(state: TelegramRelayState.failed, :final port) =>
        AppBanner(
          kind: AppMessageKind.error,
          message: portTakenLabel(
            l10n,
            port ?? 0,
            port == null ? null : ref.watch(portHolderProvider(port)).value,
          ),
        ),
      TelegramRelayStatus(state: TelegramRelayState.listening, :final port) =>
        Padding(
          padding: EdgeInsetsDirectional.only(start: spacing.xs),
          child: AppStatusLine(
            text: l10n.dpiTelegramPortListening('127.0.0.1:${port ?? ''}'),
            tone: AppStatusTone.good,
          ),
        ),
      _ => Padding(
        padding: EdgeInsetsDirectional.only(start: spacing.xs),
        child: AppStatusLine(text: l10n.dpiTelegramPortOpening),
      ),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: spacing.sm),
      child: said,
    );
  }
}

/// Every datacenter through the endpoints above, the way the relay would go.
class TelegramCheckCard extends ConsumerWidget {
  const TelegramCheckCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colors = context.colors;
    final state = ref.watch(telegramCheckControllerProvider);
    final muted = context.typography.label.copyWith(color: colors.textMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppButton(
                label: l10n.dpiTelegramCheck,
                variant: AppButtonVariant.tonal,
                icon: AppIcons.search,
                loading: state is TelegramCheckRunning,
                onPressed: () => unawaited(
                  ref.read(telegramCheckControllerProvider.notifier).run(),
                ),
              ),
              ...switch (state) {
                TelegramCheckIdle() => const <Widget>[],
                TelegramCheckRunning() => [
                  SizedBox(height: spacing.sm),
                  Text(l10n.dpiTelegramChecking, style: muted),
                ],
                TelegramCheckFailed() => [
                  SizedBox(height: spacing.md),
                  AppBanner(
                    kind: AppMessageKind.error,
                    message: l10n.dpiTelegramCheckFailed,
                  ),
                ],
                TelegramCheckDone(:final outcome) when outcome.held => [
                  SizedBox(height: spacing.md),
                  AppBanner(
                    kind: AppMessageKind.warning,
                    message: l10n.dpiTelegramCheckHeld,
                  ),
                ],
                TelegramCheckDone(:final outcome) => [
                  for (final reach in outcome.datacenters) ...[
                    SizedBox(height: spacing.xs),
                    _ReachLine(reach: reach),
                  ],
                ],
              },
            ],
          ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(title: l10n.dpiTelegramCheckNote),
      ],
    );
  }
}

class _ReachLine extends StatelessWidget {
  const _ReachLine({required this.reach});

  final TelegramReach reach;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final reached = reach.failure == null;
    final text = switch ((reach.kind, reach.failure)) {
      (final kind?, null) => l10n.dpiTelegramCheckReached(
        reach.datacenter,
        switch (kind) {
          TelegramEndpointKind.fronting => l10n.dpiTelegramViaFronting,
          TelegramEndpointKind.worker => l10n.dpiTelegramViaWorker,
          TelegramEndpointKind.community => l10n.dpiTelegramViaCommunity,
          TelegramEndpointKind.direct => l10n.dpiTelegramViaDirect,
        },
        reach.elapsed.inMilliseconds,
      ),
      (_, TelegramReachFailure.silent) => l10n.dpiTelegramCheckSilent(
        reach.datacenter,
      ),
      (_, TelegramReachFailure.unfinished) => l10n.dpiTelegramCheckUnfinished(
        reach.datacenter,
      ),
      _ => l10n.dpiTelegramCheckUnreached(reach.datacenter),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          reached ? AppIcons.success : AppIcons.error,
          size: 16,
          color: reached ? colors.success : colors.danger,
        ),
        SizedBox(width: context.spacing.sm),
        Expanded(child: Text(text, style: context.typography.label)),
      ],
    );
  }
}
