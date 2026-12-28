import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import 'update_providers.dart';

class UpdateNotice extends ConsumerStatefulWidget {
  const UpdateNotice({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends ConsumerState<UpdateNotice> {
  /// Once per release in a run: the hourly tick finds the same one again.
  String? _announced;

  @override
  void initState() {
    super.initState();
    // After the first frame: a provider written during build splits the tree.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pending = ref.read(updateControllerProvider.notifier).start();
      if (pending == null || pending.arrived) return;
      ref
          .read(toastQueueProvider.notifier)
          .warning(
            AppLocalizations.of(context)
                .updateNotArrived(pending.promised.toString()),
          );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(updateControllerProvider, (previous, next) {
      if (next is! UpdateAvailable) return;
      if (previous is! UpdateChecking && previous is! UpdateAwaiting) return;
      final version = next.release.version.toString();
      if (version == _announced) return;
      _announced = version;
      final l10n = AppLocalizations.of(context);
      ref
          .read(toastQueueProvider.notifier)
          .info(
            l10n.updateAvailable(version),
            actionLabel: l10n.updateShow,
            onAction: () =>
                ref.read(routerProvider).openSetting(SettingLink.aboutUpdates),
          );
    });
    return widget.child;
  }
}
