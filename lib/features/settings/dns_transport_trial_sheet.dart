import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/message_kind.dart';
import 'dns_pair_providers.dart';
import 'dns_pair_scene.dart';
import 'dns_transport_labels.dart';

/// Tries the resolvers in effect under a transport other than [chosen], which
/// stays as it is.
Future<void> showTransportTrialSheet(
  BuildContext context, {
  required DnsTransport chosen,
}) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).dnsTransportTry,
  builder: (context) => _TransportTrial(
    transports: [
      for (final transport in DnsTransport.values)
        if (transport != chosen) transport,
    ],
  ),
);

class _TransportTrial extends ConsumerStatefulWidget {
  const _TransportTrial({required this.transports});

  final List<DnsTransport> transports;

  @override
  ConsumerState<_TransportTrial> createState() => _TransportTrialState();
}

class _TransportTrialState extends ConsumerState<_TransportTrial> {
  late DnsTransport _tried = widget.transports.first;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (:addresses, :unfit) = ref.watch(transportTrialProvider(_tried));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppChoiceList<DnsTransport>(
          value: _tried,
          choices: [
            for (final transport in widget.transports)
              AppChoice<DnsTransport>(
                value: transport,
                title: dnsTransportName(l10n, transport),
                caption: dnsTransportCaption(l10n, transport),
              ),
          ],
          onChanged: (transport) => setState(() => _tried = transport),
        ),
        SizedBox(height: context.spacing.lg),
        if (unfit != null)
          AppBanner(
            kind: AppMessageKind.info,
            message: l10n.dnsTransportTryUnfit,
            detail: dnsTransportEffectMessage(l10n, unfit),
          )
        else
          ResolversStage(
            title: dnsTransportName(l10n, _tried),
            unchecked: l10n.dnsTransportTryUnchecked,
            addresses: addresses,
            transport: _tried,
            reading: ref.watch(transportCheckProvider(_tried)),
            onCheck: () => unawaited(
              ref.read(transportCheckProvider(_tried).notifier).check(),
            ),
          ),
      ],
    );
  }
}
