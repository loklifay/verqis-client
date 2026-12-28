import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/install/port_reachability.dart';
import '../../data/install/telegram_proxy_check.dart';
import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../home/connection_providers.dart';
import 'telegram_proxy_providers.dart';

/// Asked on request, from the server and separately from this device: the two
/// stand at different points and answer different questions.
class TelegramProxyDiagnostics extends ConsumerStatefulWidget {
  const TelegramProxyDiagnostics({
    required this.serverId,
    required this.hostName,
    required this.service,
    required this.port,
    super.key,
  });

  final String serverId;
  final String hostName;
  final ServiceContainer service;
  final int port;

  @override
  ConsumerState<TelegramProxyDiagnostics> createState() =>
      _TelegramProxyDiagnosticsState();
}

class _TelegramProxyDiagnosticsState
    extends ConsumerState<TelegramProxyDiagnostics> {
  bool _asked = false;
  bool _knocking = false;
  ({PortReachability reachability, bool throughTunnel})? _knock;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final provider = telegramProxyCheckProvider(
      widget.serverId,
      widget.service,
    );
    final check = _asked ? ref.watch(provider) : null;
    final checking = check?.isLoading ?? false;

    return AppSection(
      label: l10n.telegramProxyCheckTitle,
      footnote: check == null
          ? AppHint(title: l10n.telegramProxyCheckHint)
          : null,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            switch (check) {
              null => const SizedBox.shrink(),
              AsyncData(:final value) => _ServerAnswer(
                check: value,
                port: widget.port,
              ),
              AsyncError(:final error) => AppStatusLine(
                text: error is AppFailure
                    ? error.localized(l10n)
                    : l10n.telegramProxyCheckUnread,
                tone: AppStatusTone.danger,
              ),
              _ => AppProgress(label: l10n.telegramProxyChecking),
            },
            if (check != null) SizedBox(height: spacing.md),
            AppButton(
              label: _asked
                  ? l10n.telegramProxyCheckAgain
                  : l10n.telegramProxyCheckRun,
              variant: AppButtonVariant.tonal,
              expand: true,
              loading: checking,
              onPressed: checking
                  ? null
                  : () => _asked
                        ? ref.invalidate(provider)
                        : setState(() => _asked = true),
            ),
            SizedBox(height: spacing.md),
            if (_knock case final knock?) ...[
              _Finding(
                ok: knock.reachability == PortReachability.open,
                text: switch (knock.reachability) {
                  PortReachability.open => l10n.telegramProxyKnockOpen(
                    widget.port,
                  ),
                  PortReachability.refused => l10n.telegramProxyKnockRefused(
                    widget.port,
                  ),
                  PortReachability.unreachable =>
                    l10n.telegramProxyKnockUnreachable(widget.port),
                  PortReachability.answeredByNetwork =>
                    l10n.telegramProxyKnockAnsweredByNetwork,
                },
                detail: knock.throughTunnel
                    ? l10n.telegramProxyKnockThroughTunnel
                    : l10n.telegramProxyKnockDirect,
              ),
              SizedBox(height: spacing.sm),
            ],
            AppButton(
              label: l10n.telegramProxyKnock,
              variant: AppButtonVariant.text,
              expand: true,
              loading: _knocking,
              onPressed: _knocking ? null : _knockFromHere,
            ),
          ],
        ),
      ),
    );
  }

  /// The knock is labelled with where it left from: through a tunnel into the
  /// same server it never meets the provider's firewall.
  Future<void> _knockFromHere() async {
    final connection = ref.read(connectionStateControllerProvider.notifier);
    final throughTunnel =
        !ref.read(connectionStateControllerProvider).isDown &&
        connection.carries(widget.serverId);
    final probe = ref.read(portProbeProvider);
    setState(() => _knocking = true);
    try {
      final reachability = await probe(widget.hostName, widget.port);
      if (!mounted) return;
      setState(
        () =>
            _knock = (reachability: reachability, throughTunnel: throughTunnel),
      );
    } finally {
      if (mounted) setState(() => _knocking = false);
    }
  }
}

class _ServerAnswer extends StatelessWidget {
  const _ServerAnswer({required this.check, required this.port});

  final TelegramProxyCheck check;
  final int port;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (!check.running) {
      return AppStatusLine(
        text: l10n.telegramProxyStopped,
        tone: AppStatusTone.danger,
      );
    }
    final spacing = context.spacing;
    final fetched = check.addressListFetched;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Finding(
          ok: check.listening,
          text: check.listening
              ? l10n.telegramProxyListening(port)
              : l10n.telegramProxyNotListening(port),
        ),
        SizedBox(height: spacing.xs),
        _Finding(
          ok:
              check.dataCenters.isNotEmpty &&
              check.dataCentersOpen == check.dataCenters.length,
          text: !check.dataCentersChecked
              ? l10n.telegramProxyDataCentersUnchecked
              : check.dataCenters.isEmpty
              ? l10n.telegramProxyDataCentersUnread
              : l10n.telegramProxyDataCenters(
                  check.dataCentersOpen,
                  check.dataCenters.length,
                ),
          detail: check.dataCenters.isEmpty
              ? null
              : l10n.telegramProxyDataCentersDetail,
        ),
        SizedBox(height: spacing.xs),
        _Finding(
          text: l10n.telegramProxyClients(check.clientAddresses),
          detail: l10n.telegramProxyClientsDetail,
        ),
        if (fetched != null) ...[
          SizedBox(height: spacing.xs),
          _Finding(
            text: l10n.telegramProxyAddressList(
              DateFormat.yMMMd(Localizations.localeOf(context).toString())
                  .add_Hm()
                  .format(fetched),
            ),
            detail: l10n.telegramProxyAddressListDetail,
          ),
        ],
      ],
    );
  }
}

/// [ok] null is a reading that is neither good nor bad, such as a count.
/// [detail] unfolds under it.
class _Finding extends StatelessWidget {
  const _Finding({required this.text, this.ok, this.detail});

  final String text;
  final bool? ok;
  final String? detail;

  @override
  Widget build(BuildContext context) => AppStatusLine(
    text: text,
    details: detail,
    tone: switch (ok) {
      true => AppStatusTone.good,
      false => AppStatusTone.warning,
      null => AppStatusTone.neutral,
    },
  );
}
