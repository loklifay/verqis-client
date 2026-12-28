import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/second_entrance.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../home/connection_providers.dart';
import 'server_labels.dart';
import 'server_switch.dart';
import 'servers_providers.dart';

/// Above the server picker, only for a server with more than one protocol to
/// connect with.
class ProtocolLine extends ConsumerWidget {
  const ProtocolLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(activeServerProvider);
    if (server == null || defaultContainerChoices(server).length < 2) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final carried = ref.watch(carriedContainerProvider(server.id));

    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.xs),
      child: Align(
        child: AppButton(
          label: l10n.homeProtocolIs(
            protocolInUse(server, l10n, carried: carried),
          ),
          icon: AppIcons.protocol,
          variant: AppButtonVariant.text,
          onPressed: () =>
              unawaited(pickProtocol(context, ref, server, current: carried)),
        ),
      ),
    );
  }
}

/// The server card asks the same question the home screen does. [current] is
/// marked in the list, the chosen protocol where it is null. Picking the chosen
/// one again brings back a session a fallback took elsewhere.
Future<void> pickProtocol(
  BuildContext context,
  WidgetRef ref,
  Server server, {
  String? current,
}) async {
  final l10n = AppLocalizations.of(context);
  final chosen = server.defaultContainerName ?? '';
  final picked = await showAppSheet<String>(
    context: context,
    title: l10n.serverDetailsProtocol,
    builder: (context) => AppChoiceList<String>(
      flush: true,
      choices: [
        for (final choice in defaultContainerChoices(server))
          AppChoice(
            value: choice.containerName,
            title: protocolLabel(choice, l10n, full: true),
          ),
      ],
      value: current ?? chosen,
      onChanged: (name) => Navigator.of(context).pop(name),
    ),
  );
  if (picked == null || !context.mounted) return;
  final carried = ref.read(carriedContainerProvider(server.id)) ?? chosen;
  if (picked == chosen && picked == carried) return;
  await switchProtocolIn(
    ProviderScope.containerOf(context, listen: false),
    l10n,
    server.id,
    picked,
  );
}
