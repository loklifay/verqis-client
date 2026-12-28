import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/toast/system_page.dart';

part 'local_network_access.g.dart';

/// Re-asked on resume: the permission can be given in system settings.
@riverpod
Future<bool> localNetworkGranted(Ref ref) async {
  final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return ref.watch(systemChannelProvider).localNetworkGranted();
}

/// Nothing until the answer is known to be no. [message] says what the screen
/// loses without the LAN. The banner explains what the system dialog does not.
/// [padding] goes with it, so a hidden banner leaves no gap.
class LocalNetworkAccessBanner extends ConsumerStatefulWidget {
  const LocalNetworkAccessBanner({
    required this.message,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final String message;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<LocalNetworkAccessBanner> createState() =>
      _LocalNetworkAccessBannerState();
}

class _LocalNetworkAccessBannerState
    extends ConsumerState<LocalNetworkAccessBanner>
    with SystemQuestion {
  bool _blocked = false;

  @override
  Widget build(BuildContext context) {
    if (ref.watch(localNetworkGrantedProvider).value != false) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final banner = AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.localNetworkAccessTitle,
      message: _blocked
          ? '${widget.message} ${l10n.networkNamesBlockedNearby}'
          : widget.message,
      action: _blocked
          ? AppButton(
              label: l10n.networkNamesOpenSettings,
              onPressed: () => unawaited(_openSettings(l10n)),
            )
          : AppButton(
              label: l10n.localNetworkAccessGrant,
              loading: asking,
              onPressed: () => unawaited(_ask(l10n)),
            ),
    );
    return Padding(padding: widget.padding, child: banner);
  }

  Future<void> _ask(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final answer = await askSystem(
      l10n,
      (system) => system.requestLocalNetwork(),
      granted: localNetworkGrantedProvider,
    );
    switch (answer) {
      case null || LocalNetworkAnswer.granted:
        break;
      case LocalNetworkAnswer.refused:
        toasts.warning(l10n.networkNamesRefused);
      case LocalNetworkAnswer.blocked:
        setState(() => _blocked = true);
    }
  }

  Future<void> _openSettings(AppLocalizations l10n) =>
      openSystemPage(ref, l10n, (system) => system.openAppSettings());
}
