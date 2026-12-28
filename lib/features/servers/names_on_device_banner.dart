import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import 'servers_providers.dart';

/// While [Server.namesOnDeviceUntil] holds. Taken off, it reaches a session on
/// the server the way any edit of it does.
class NamesOnDeviceBanner extends ConsumerStatefulWidget {
  const NamesOnDeviceBanner({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<NamesOnDeviceBanner> createState() =>
      _NamesOnDeviceBannerState();
}

class _NamesOnDeviceBannerState extends ConsumerState<NamesOnDeviceBanner> {
  bool _removing = false;

  @override
  Widget build(BuildContext context) {
    final until = ref.watch(
      serversControllerProvider.select(
        (state) =>
            state.value?.servers.withId(widget.serverId)?.namesOnDeviceUntil,
      ),
    );
    if (until == null || !until.isAfter(DateTime.now())) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final shown = DateFormat.MMMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(until.toLocal());
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.lg),
      child: AppBanner(
        kind: AppMessageKind.info,
        title: l10n.serverNamesOnDeviceTitle,
        message: l10n.serverNamesOnDeviceMessage(shown),
        action: AppButton(
          label: l10n.serverNamesOnDeviceRemove,
          variant: AppButtonVariant.text,
          loading: _removing,
          onPressed: _removing ? null : () => unawaited(_remove()),
        ),
      ),
    );
  }

  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _removing = true);
    final removed = await ref
        .read(serversControllerProvider.notifier)
        .edit(
          widget.serverId,
          (server) => server.copyWith(clearNamesOnDevice: true),
        );
    if (mounted) setState(() => _removing = false);
    if (removed case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}
