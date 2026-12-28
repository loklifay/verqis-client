import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../data/config/protocol_codec.dart';
import '../../data/install/server_mover.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import 'entrance_port_providers.dart';
import 'server_labels.dart';
import '../../shared/widgets/app_modal.dart';

/// The containers whose one published port a rebuild can move.
/// An XRay's other entrances keep ports of their own.
const Set<DockerContainer> _movable = {
  DockerContainer.awg,
  DockerContainer.awg2,
  DockerContainer.awgAlt,
  DockerContainer.wireGuard,
  DockerContainer.xray,
};

bool canMoveEntrancePort(Server server, ContainerConfig container) =>
    server.credentials != null &&
    _movable.contains(container.container) &&
    stockPortOf(container) != null;

/// The port and, while a move runs, its stage in place of it.
class EntrancePortTile extends ConsumerWidget {
  const EntrancePortTile({
    required this.server,
    required this.container,
    super.key,
  });

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final running = ref.watch(
      entrancePortControllerProvider.select(
        (state) => switch (state) {
          (:final containerName, progress: MigrationRunning(:final stage))
              when containerName == container.containerName =>
            stage,
          _ => null,
        },
      ),
    );
    return AppNavigationTile(
      title: l10n.serverEntrancePortTitle,
      subtitle: switch (running) {
        final stage? => migrationStageLabel(l10n, stage),
        null => '${stockPortOf(container) ?? ''}',
      },
      icon: AppIcons.entrancePort,
      onTap: () {
        if (running != null) return;
        unawaited(_moveEntrancePort(context, ref, server, container));
      },
    );
  }
}

Future<void> _moveEntrancePort(
  BuildContext context,
  WidgetRef ref,
  Server server,
  ContainerConfig container,
) async {
  final current = stockPortOf(container);
  if (current == null) return;
  final l10n = AppLocalizations.of(context);
  // Read after the waits below, which can outlast this screen.
  final scope = ProviderScope.containerOf(context, listen: false);
  final toasts = scope.read(toastQueueProvider.notifier);
  final controller = scope.read(entrancePortControllerProvider.notifier);

  final port = await showAppDialog<int>(
    context: context,
    builder: (context) => _PortDialog(current: current),
  );
  if (port == null || port == current) return;

  final checking = toasts.working(l10n.serverEntrancePortChecking);
  final EntrancePortCheck found;
  try {
    found = await controller.check(server, container, port);
  } on AppFailure catch (failure) {
    toasts.failure(failure, l10n);
    return;
  } finally {
    toasts.dismiss(checking);
  }
  if (found.holder case final holder?) {
    toasts.warning(l10n.serverEntrancePortTaken(port, holder));
    return;
  }
  if (!context.mounted) return;
  final agreed = await showAppConfirm(
    context: context,
    title: l10n.serverEntrancePortConfirm(port),
    icon: AppIcons.entrancePort,
    confirmLabel: l10n.serverEntrancePortApply,
    message: [
      l10n.serverEntrancePortConfirmMessage,
      if (found.issued > 0) l10n.serverEntrancePortIssued(found.issued),
      l10n.serverFirewallNotice,
    ].join('\n\n'),
  );
  if (!agreed) return;

  final working = toasts.working(l10n.serverEntrancePortRunning);
  await controller.run(
    server,
    container.containerName,
    port,
    title: l10n.serverEntrancePortRunning,
    stageText: (stage) => migrationStageLabel(l10n, stage),
    failureText: (failure) => failure.localized(l10n),
  );
  toasts.dismiss(working);
  switch (scope.read(entrancePortControllerProvider)?.progress) {
    case MigrationSucceeded():
      toasts.success(
        l10n.serverEntrancePortDone(port),
        description: found.issued > 0 ? l10n.serverEntrancePortOthers : null,
      );
    case MigrationFailed(:final failure, :final notRolledBack):
      toasts.show(
        failure.expected ? AppMessageKind.warning : AppMessageKind.error,
        failure.localized(l10n),
        description: switch (notRolledBack) {
          null => null,
          [] => l10n.serverRebuildRolledBack,
          final left => l10n.serverRebuildRollbackFailed(left.join(', ')),
        },
      );
    case MigrationCancelled() || MigrationRunning() || null:
      break;
  }
}

/// Owns its controller, as the text dialog does.
class _PortDialog extends StatefulWidget {
  const _PortDialog({required this.current});

  final int current;

  @override
  State<_PortDialog> createState() => _PortDialogState();
}

class _PortDialogState extends State<_PortDialog> {
  late final TextEditingController _port = TextEditingController(
    text: '${widget.current}',
  );

  bool _tried = false;

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  int? get _typed => switch (int.tryParse(_port.text.trim())) {
    final port? when port >= 1 && port <= 65535 => port,
    _ => null,
  };

  void _submit() {
    final port = _typed;
    if (port == null) {
      setState(() => _tried = true);
      return;
    }
    Navigator.of(context).pop(port);
  }

  /// Clear of the ports that services and the original's defaults sit on.
  void _random() => setState(() {
    _tried = false;
    _port.text = '${20000 + Random.secure().nextInt(40000)}';
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      icon: AppIcons.entrancePort,
      title: l10n.serverEntrancePortTitle,
      message: l10n.serverEntrancePortMessage,
      content: AppTextField(
        controller: _port,
        header: l10n.setupSettingsPort,
        errorText: _tried && _typed == null
            ? l10n.setupSettingsPortInvalid
            : null,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        monospace: true,
        autofocus: true,
        onSubmitted: (_) => _submit(),
      ),
      answers: [
        AppAnswer.dismiss(
          label: l10n.serverEntrancePortRandom,
          onPressed: _random,
        ),
        AppAnswer.alternative(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonApply, onPressed: _submit),
      ],
    );
  }
}
