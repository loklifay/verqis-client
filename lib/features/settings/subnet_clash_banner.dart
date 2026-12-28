import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/tunnel_subnets.dart';
import '../../data/traffic/local_network_set.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_cover.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';

/// The subnet of the active server's tunnel over the network the device stands
/// on. Nothing where either is unknown. The network is asked again on every
/// visit: its provider lives as long as the app.
class SubnetClashBanner extends ConsumerStatefulWidget {
  const SubnetClashBanner({super.key});

  @override
  ConsumerState<SubnetClashBanner> createState() => _SubnetClashBannerState();
}

class _SubnetClashBannerState extends ConsumerState<SubnetClashBanner> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(currentNetworkProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final network = ref.watch(currentNetworkProvider).value;
    final container = ref.watch(activeServerProvider)?.defaultContainer;
    if (container == null) return const SizedBox.shrink();
    final clash = subnetClash(
      ref.watch(activeTrafficPolicyProvider),
      network?.fingerprint.subnet,
      tunnelSubnetSources(
        container.protocolConfig,
        declared: container.tunnelSubnets,
      ),
    );
    if (clash == null) return const SizedBox.shrink();

    final (:local, :tunnel, :inTunnel) = clash;
    final message = switch (tunnel.origin) {
      TunnelSubnetOrigin.server => l10n.connectionSubnetClashServer,
      TunnelSubnetOrigin.declared => l10n.connectionSubnetClashDeclared,
      TunnelSubnetOrigin.guessed => l10n.connectionSubnetClashGuessed,
    };
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: PrivateCover(
        category: PrivacyCategory.addresses,
        child: AppBanner(
          kind: AppMessageKind.warning,
          title: l10n.connectionSubnetClashTitle,
          message: message(local, tunnel.network, inTunnel.join(', ')),
        ),
      ),
    );
  }
}
