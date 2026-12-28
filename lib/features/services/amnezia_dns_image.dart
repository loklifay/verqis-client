import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/dns_providers.dart';

/// An image from before `tini`, offered to be built again.
class AmneziaDnsImage extends ConsumerStatefulWidget {
  const AmneziaDnsImage({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<AmneziaDnsImage> createState() => _AmneziaDnsImageState();
}

class _AmneziaDnsImageState extends ConsumerState<AmneziaDnsImage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      message: l10n.dnsImageOutdated,
      action: AppButton(
        label: l10n.dnsImageRebuild,
        variant: AppButtonVariant.tonal,
        loading: _busy,
        onPressed: _busy ? null : () => _rebuild(l10n),
      ),
    );
  }

  Future<void> _rebuild(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final result = await ref
        .read(dnsControllerProvider.notifier)
        .rebuildAmneziaDnsImage(widget.serverId);
    if (mounted) setState(() => _busy = false);
    switch (result) {
      case Success():
        toasts.success(l10n.dnsImageRebuilt);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}
