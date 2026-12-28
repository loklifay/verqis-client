import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_selection.dart';
import '../settings/dns_providers.dart';

/// A setting of the server read off the container, like the refusal list.
/// [file] is what it was read from, which the write is made over.
class AmneziaDnsRecursion extends ConsumerStatefulWidget {
  const AmneziaDnsRecursion({
    required this.serverId,
    required this.recursive,
    required this.file,
    super.key,
  });

  final String serverId;
  final bool recursive;
  final String file;

  @override
  ConsumerState<AmneziaDnsRecursion> createState() =>
      _AmneziaDnsRecursionState();
}

class _AmneziaDnsRecursionState extends ConsumerState<AmneziaDnsRecursion> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppSwitchTile(
      title: l10n.dnsRecursionTitle,
      value: widget.recursive,
      onChanged: _busy ? null : (recursive) => _set(recursive, l10n),
    );
  }

  Future<void> _set(bool recursive, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final result = await ref
        .read(dnsControllerProvider.notifier)
        .setAmneziaDnsRecursion(
          widget.serverId,
          recursive: recursive,
          replacing: widget.file,
        );
    if (mounted) setState(() => _busy = false);
    switch (result) {
      case Success():
        toasts.success(l10n.dnsRecursionApplied);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}
