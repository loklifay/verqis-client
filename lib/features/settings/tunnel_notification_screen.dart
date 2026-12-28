import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/notification_parts.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/accent_sliders.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'settings_providers.dart';

/// What the tunnel's notification on Android carries. A running session takes
/// a change without a reconnect.
class TunnelNotificationScreen extends ConsumerWidget {
  const TunnelNotificationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final parts = ref.watch(notificationPartsControllerProvider);
    final controller = ref.read(notificationPartsControllerProvider.notifier);
    final quiet = ref.watch(quietNotificationControllerProvider);
    final unsupported =
        ref.watch(notificationLiveUpdateSupportedProvider).value == false;
    final blocked = unsupported || quiet;

    return AppScreen(
      title: l10n.screenTunnelNotification,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppSection(
            label: l10n.notificationSectionDisplay,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SettingAnchor(
                    link: SettingLink.applicationNotificationQuiet,
                    child: AppSwitchTile(
                      title: l10n.settingsApplicationQuietNotification,
                      icon: AppIcons.quietNotification,
                      subtitle:
                          l10n.settingsApplicationQuietNotificationMessage,
                      value: quiet,
                      onChanged: (enabled) => ref
                          .read(quietNotificationControllerProvider.notifier)
                          .set(enabled: enabled),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationNotificationLiveUpdate,
                    child: AppSwitchTile(
                      title: l10n.notificationLiveUpdate,
                      icon: AppIcons.liveUpdate,
                      subtitle: unsupported
                          ? l10n.notificationLiveUpdateUnsupported
                          : quiet
                          ? l10n.notificationLiveUpdateQuiet
                          : l10n.notificationLiveUpdateMessage,
                      // The quiet one wins: the system never promotes it.
                      value: parts.liveUpdate && !blocked,
                      onChanged: blocked
                          ? null
                          : (on) =>
                                controller.set(parts.copyWith(liveUpdate: on)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AppSection(
            label: l10n.notificationSectionText,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SettingAnchor(
                    link: SettingLink.applicationNotificationSpeed,
                    child: AppSwitchTile(
                      title: l10n.notificationSpeed,
                      icon: AppIcons.notificationSpeed,
                      value: parts.speed,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(speed: on)),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationNotificationPing,
                    child: AppSwitchTile(
                      title: l10n.notificationPing,
                      icon: AppIcons.notificationPing,
                      subtitle: l10n.notificationPingMessage,
                      value: parts.ping,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(ping: on)),
                    ),
                  ),
                  AppReveal(child: parts.ping ? const _PingInterval() : null),
                  SettingAnchor(
                    link: SettingLink.applicationNotificationSessionTime,
                    child: AppSwitchTile(
                      title: l10n.notificationSessionTime,
                      icon: AppIcons.sessionTime,
                      value: parts.sessionTime,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(sessionTime: on)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AppSection(
            label: l10n.notificationSectionHeader,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SettingAnchor(
                    link: SettingLink.applicationNotificationServerName,
                    child: AppSwitchTile(
                      title: l10n.notificationServerName,
                      icon: AppIcons.server,
                      value: parts.serverName,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(serverName: on)),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationNotificationProtocol,
                    child: AppSwitchTile(
                      title: l10n.notificationProtocol,
                      icon: AppIcons.protocol,
                      value: parts.protocol,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(protocol: on)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AppSection(
            label: l10n.notificationSectionButtons,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SettingAnchor(
                    link: SettingLink.applicationNotificationReconnect,
                    child: AppSwitchTile(
                      title: l10n.notificationReconnect,
                      icon: AppIcons.reconnect,
                      value: parts.reconnect,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(reconnect: on)),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationNotificationNextServer,
                    child: AppSwitchTile(
                      title: l10n.notificationNextServer,
                      subtitle: l10n.notificationNextServerMessage,
                      icon: AppIcons.nextServer,
                      value: parts.nextServer,
                      onChanged: (on) =>
                          controller.set(parts.copyWith(nextServer: on)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Written when the thumb is let go: each write is a change the running
/// session is sent.
class _PingInterval extends ConsumerStatefulWidget {
  const _PingInterval();

  @override
  ConsumerState<_PingInterval> createState() => _PingIntervalState();
}

class _PingIntervalState extends ConsumerState<_PingInterval> {
  int? _dragged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final parts = ref.watch(notificationPartsControllerProvider);
    final seconds = _dragged ?? parts.pingSeconds;
    final title = l10n.notificationPingInterval;
    final value = l10n.notificationPingIntervalValue(seconds);
    const least = NotificationParts.leastPingSeconds;
    const most = NotificationParts.mostPingSeconds;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSliderLabel(title: title, value: value),
          Semantics(
            label: title,
            child: Slider(
              value: seconds.toDouble(),
              min: least.toDouble(),
              max: most.toDouble(),
              divisions: (most - least) ~/ NotificationParts.pingSecondsStep,
              label: value,
              semanticFormatterCallback: (chosen) =>
                  l10n.notificationPingIntervalValue(chosen.round()),
              onChanged: (chosen) => setState(() => _dragged = chosen.round()),
              onChangeEnd: (chosen) async {
                await ref
                    .read(notificationPartsControllerProvider.notifier)
                    .set(
                      ref
                          .read(notificationPartsControllerProvider)
                          .copyWith(pingSeconds: chosen.round()),
                    );
                if (mounted) setState(() => _dragged = null);
              },
            ),
          ),
        ],
      ),
    );
  }
}
