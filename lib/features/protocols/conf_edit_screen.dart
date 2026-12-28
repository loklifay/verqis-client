import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/config_import.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';

/// The `.conf` an imported AmneziaWG or WireGuard config came from, read back
/// by the same parser as an import.
class ConfEditScreen extends ConsumerStatefulWidget {
  const ConfEditScreen({
    required this.protocol,
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final VpnProtocol protocol;
  final String serverId;
  final String containerName;

  @override
  ConsumerState<ConfEditScreen> createState() => _ConfEditScreenState();
}

class _ConfEditScreenState extends ConsumerState<ConfEditScreen> {
  final TextEditingController _text = TextEditingController();

  bool _loaded = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final held = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    final server = held?.server;
    final container = held?.container;
    final conf = container == null ? null : importedConfOf(container);

    if (server == null || container == null || conf == null) {
      return AppScreen(
        title: l10n.confEditTitle,
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: l10n.confEditTitle,
          message: l10n.protocolNoServer,
        ),
      );
    }

    if (!_loaded) {
      _loaded = true;
      _text.text = conf;
    }

    return AppScreen(
      title: l10n.confEditTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.confEditNote),
          SizedBox(height: context.spacing.sm),
          AppTextField(
            privacy: PrivacyCategory.links,
            controller: _text,
            errorText: _error,
            maxLines: 18,
            monospace: true,
            enabled: !_saving,
            onChanged: (_) => setState(() => _error = null),
          ),
          SizedBox(height: context.spacing.lg),
          AppButton(
            label: l10n.commonSave,
            expand: true,
            loading: _saving,
            onPressed: _saving || _text.text == conf
                ? null
                : () => _save(server, container),
          ),
        ],
      ),
    );
  }

  Future<void> _save(Server server, ContainerConfig container) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);

    final Server updated;
    switch (withEditedConf(server, container.containerName, _text.text)) {
      case Success(:final value):
        updated = value;
      case Failure(:final failure):
        setState(() => _error = failure.localized(l10n));
        return;
    }

    setState(() => _saving = true);
    final result = await ref
        .read(serversControllerProvider.notifier)
        .replace(updated);
    if (!mounted) return;
    setState(() => _saving = false);

    switch (result) {
      case Success():
        // Synchronously past `connected`, so the drift notice stays quiet.
        if (server.id == ref.read(activeServerProvider)?.id &&
            _isUp(ref.read(connectionStateControllerProvider))) {
          unawaited(
            ref.read(connectionStateControllerProvider.notifier).reconnect(),
          );
        }
        toasts.success(l10n.protocolSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

bool _isUp(ConnectionStatus status) =>
    status == ConnectionStatus.connected ||
    status == ConnectionStatus.connecting;
