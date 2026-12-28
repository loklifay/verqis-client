import 'package:material_ui/material_ui.dart';

import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../servers/server_labels.dart';

/// A second protocol lets the key survive the first being blocked. In the
/// server's container order. The first ticked is what the receiver connects
/// with, and the last tick cannot be removed.
class ShareProtocolsWell extends StatelessWidget {
  const ShareProtocolsWell({
    required this.server,
    required this.chosen,
    required this.onChanged,
    super.key,
  });

  final Server server;

  final List<String> chosen;

  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final containers = server.tunnelContainers;
    final single = containers.length < 2;

    return AppStageWell(
      icon: AppIcons.protocol,
      title: [
        for (final container in containers)
          if (chosen.contains(container.containerName))
            entranceLabel(server, container, l10n),
      ].join(' · '),
      detail: l10n.shareProtocol,
      onTap: single ? null : () => _pick(context, containers, l10n),
    );
  }

  /// Every tick applies at once, so the sheet stays open and needs no confirming.
  Future<void> _pick(
    BuildContext context,
    List<ContainerConfig> containers,
    AppLocalizations l10n,
  ) => showAppSheet<void>(
    context: context,
    title: l10n.shareProtocol,
    builder: (context) => _ProtocolsSheet(
      server: server,
      containers: containers,
      chosen: chosen,
      onChanged: onChanged,
    ),
  );
}

class _ProtocolsSheet extends StatefulWidget {
  const _ProtocolsSheet({
    required this.server,
    required this.containers,
    required this.chosen,
    required this.onChanged,
  });

  final Server server;
  final List<ContainerConfig> containers;
  final List<String> chosen;
  final ValueChanged<List<String>> onChanged;

  @override
  State<_ProtocolsSheet> createState() => _ProtocolsSheetState();
}

class _ProtocolsSheetState extends State<_ProtocolsSheet> {
  late List<String> _chosen = [...widget.chosen];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppHint(title: l10n.shareProtocolsMessage),
        for (final container in widget.containers)
          AppCheckboxTile(
            flush: true,
            title: entranceLabel(widget.server, container, l10n),
            value: _chosen.contains(container.containerName),
            onChanged:
                _chosen.length == 1 && _chosen.contains(container.containerName)
                ? null
                : (checked) => _toggle(container.containerName, checked),
          ),
      ],
    );
  }

  void _toggle(String containerName, bool checked) {
    final chosen = [
      for (final container in widget.containers)
        if (container.containerName == containerName
            ? checked
            : _chosen.contains(container.containerName))
          container.containerName,
    ];
    setState(() => _chosen = chosen);
    widget.onChanged(chosen);
  }
}
