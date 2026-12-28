import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/private_text.dart';
import '../home/connection_providers.dart';
import 'server_labels.dart';
import 'servers_providers.dart';

/// What the service runs when it is not the server chosen here.
/// The choice above stays the one for the next connection.
class ForeignSessionLine extends ConsumerWidget {
  const ForeignSessionLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(foreignSessionProvider);
    if (session == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final known = switch (session.serverId) {
      final String id => ref.watch(serverByIdProvider(id)),
      null => null,
    };
    final name = _nameOf(session);
    final style = context.typography.label.copyWith(
      color: context.colors.warning,
    );

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: Row(
        children: [
          Flexible(
            child: Text(
              l10n.homeForeignSession,
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (name != null) ...[
            SizedBox(width: context.spacing.xs),
            Flexible(
              child: PrivateText(
                name,
                category: known == null
                    ? _namePrivacy(session)
                    : ref.serverNamePrivacyOf(known),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(' · ', style: style),
          ] else
            SizedBox(width: context.spacing.xs),
          Text(protocolName(session.protocol, l10n), style: style),
        ],
      ),
    );
  }
}

/// Null for the local session, which the protocol already names, and for a
/// config that carried no name.
String? _nameOf(RunningSession session) =>
    session.protocol == VpnProtocol.local ? null : session.name;

/// Without the server at hand only the service saw its address.
PrivacyCategory _namePrivacy(RunningSession session) =>
    session.nameIsAddress ? PrivacyCategory.addresses : PrivacyCategory.names;
