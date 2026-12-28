import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/toast/toast_queue.dart';
import 'trusted_networks_providers.dart';
import '../../shared/toast/system_page.dart';

/// A page before the system dialog: asked unexplained, the location permission
/// is refused, and after a second refusal the system stops asking.
class NetworkNamesScreen extends ConsumerStatefulWidget {
  const NetworkNamesScreen({super.key});

  @override
  ConsumerState<NetworkNamesScreen> createState() => _NetworkNamesScreenState();
}

class _NetworkNamesScreenState extends ConsumerState<NetworkNamesScreen>
    with SystemQuestion {
  /// Set once the system will not ask again.
  NetworkNamesAnswer? _blocked;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Null while the one-shot check is in flight.
    final supported = ref.watch(networkNamesSupportedProvider).value;
    final granted = ref.watch(networkNamesGrantedProvider).value ?? false;
    ref.listen(networkNamesGrantedProvider, (previous, next) {
      if (previous?.value == false && next.value == true) {
        unawaited(_nameCurrent());
      }
    });

    final blocked = _blocked;

    return AppScreen(
      title: l10n.screenNetworkNames,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (supported == true && !granted && blocked != null) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: switch (blocked) {
                NetworkNamesAnswer.locationBlocked =>
                  l10n.networkNamesBlockedLocation,
                _ => l10n.networkNamesBlockedNearby,
              },
              action: AppButton(
                label: l10n.networkNamesOpenSettings,
                onPressed: () => unawaited(_openSettings(l10n)),
              ),
            ),
            SizedBox(height: context.spacing.lg),
          ],
          AppStage(
            title: l10n.networkNamesStageTitle,
            status: supported == null
                ? null
                : supported && granted
                ? l10n.networkNamesOn
                : l10n.trustedNetworksNamesHint,
            tone: supported == true && granted
                ? AppStatusTone.good
                : AppStatusTone.neutral,
            child: supported == true && !granted && blocked == null
                ? AppButton(
                    label: l10n.networkNamesGrant,
                    icon: AppIcons.rename,
                    expand: true,
                    loading: asking,
                    onPressed: () => unawaited(_ask(l10n)),
                  )
                : null,
          ),
          SizedBox(height: context.spacing.sm),
          AppHint(
            title: supported == false
                ? l10n.networkNamesUnsupported
                : l10n.networkNamesIntro,
          ),
          AppHint(
            title: l10n.networkNamesKeepsTitle,
            text: l10n.networkNamesKeeps,
          ),
        ],
      ),
    );
  }

  Future<void> _ask(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final answer = await askSystem(
      l10n,
      (system) => system.requestNetworkNames(),
      granted: networkNamesGrantedProvider,
    );
    switch (answer) {
      case null || NetworkNamesAnswer.granted:
        break;
      case NetworkNamesAnswer.refused:
        toasts.warning(l10n.networkNamesRefused);
      case NetworkNamesAnswer.nearbyDevicesBlocked ||
          NetworkNamesAnswer.locationBlocked:
        setState(() => _blocked = answer);
    }
  }

  Future<void> _openSettings(AppLocalizations l10n) =>
      openSystemPage(ref, l10n, (system) => system.openAppSettings());

  Future<void> _nameCurrent() async {
    ref.invalidate(currentNetworkProvider);
    final current = await ref.read(currentNetworkProvider.future);
    if (current == null || !mounted) return;
    await ref
        .read(trustedNetworksControllerProvider.notifier)
        .observed(current);
  }
}
