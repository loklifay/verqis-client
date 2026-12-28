import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import 'background_work_providers.dart';
import '../../shared/toast/system_page.dart';

/// A question not answered yet, or that the system cannot answer, asks for
/// nothing.
bool backgroundWorkMissing(WidgetRef ref) =>
    !(ref.watch(backgroundWorkAllowedProvider).value ?? true);

/// Opens the system's own question, and the answer is read again on return.
Future<void> askForBackgroundWork(WidgetRef ref, AppLocalizations l10n) =>
    openSystemPage(ref, l10n, (system) => system.requestBatteryExemption());

/// Shows nothing once the system has agreed. The caller decides that the
/// feature that needs it is on.
class BackgroundWorkNotice extends ConsumerWidget {
  const BackgroundWorkNotice({
    super.key,
    required this.message,
    this.padding = EdgeInsets.zero,
  });

  final String message;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!backgroundWorkMissing(ref)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: padding,
      child: AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.backgroundWorkTitle,
        message: message,
        action: AppButton(
          label: l10n.backgroundWorkAllow,
          onPressed: () => unawaited(askForBackgroundWork(ref, l10n)),
        ),
      ),
    );
  }
}
