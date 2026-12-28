import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/docker_output.dart';
import '../../data/install/install_foreground.dart';
import '../../data/install/install_output.dart';
import '../../data/install/server_packages.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../setup/install_output_panel.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_progress.dart';
import 'server_maintenance_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';

/// Null once a failure has been shown and closed.
Future<RebootNeed?> showPackagesUpdate(BuildContext context, Server server) =>
    showAppDialog<RebootNeed>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PackagesUpdateDialog(server: server),
    );

/// Cannot be dismissed while the package manager runs. A failure stays open
/// with the output beside it.
class _PackagesUpdateDialog extends ConsumerStatefulWidget {
  const _PackagesUpdateDialog({required this.server});

  final Server server;

  @override
  ConsumerState<_PackagesUpdateDialog> createState() =>
      _PackagesUpdateDialogState();
}

class _PackagesUpdateDialogState extends ConsumerState<_PackagesUpdateDialog> {
  final InstallOutput _output = InstallOutput(mark: markDockerLine);
  bool _started = false;
  AppFailure? _failure;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_update(AppLocalizations.of(context)));
  }

  @override
  void dispose() {
    _output.dispose();
    super.dispose();
  }

  Future<void> _update(AppLocalizations l10n) async {
    final result = await ref
        .read(serverMaintenanceControllerProvider.notifier)
        .updatePackages(
          widget.server,
          notice: InstallNotice(
            title: l10n.serverPackagesNoticeTitle,
            running: l10n.serverPackagesUpdating,
            failed: l10n.serverPackagesNoticeFailed,
          ),
          output: _output,
        );
    if (!mounted) return;
    switch (result) {
      case Success(:final value):
        Navigator.of(context).pop(value);
      case Failure(:final failure):
        setState(() => _failure = failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failure = _failure;

    return PopScope(
      canPop: failure != null,
      child: AppDialog(
        icon: AppIcons.update,
        title: failure == null
            ? l10n.serverPackagesUpdating
            : l10n.serverPackagesNoticeFailed,
        message: failure?.localized(l10n),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (failure == null) ...[
              const AppProgress(),
              SizedBox(height: context.spacing.md),
            ],
            SizedBox(height: 220, child: InstallOutputLines(output: _output)),
          ],
        ),
        answers: [
          if (failure != null)
            AppAnswer.dismiss(
              label: l10n.commonClose,
              onPressed: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }
}
