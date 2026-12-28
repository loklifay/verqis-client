import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/desktop/desktop_providers.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/desktop/desktop_shell.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/search_field.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../commands/command_shortcuts.dart';
import '../networks/trusted_networks_providers.dart';
import '../icons/chosen_icon_view.dart';
import 'background_work_notice.dart';
import 'background_work_providers.dart';
import 'external_control_providers.dart';
import 'hotkey_providers.dart';
import 'mcp_providers.dart';
import 'privacy_providers.dart';
import 'reset_action.dart';
import 'settings_profiles_providers.dart';
import 'settings_providers.dart';

class ApplicationScreen extends ConsumerWidget {
  const ApplicationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final desktop = isDesktopShellSupported;
    final notification = ref.watch(tunnelNotificationSupportedProvider);
    final haptics = ref.watch(hapticsSupportedProvider);
    final mcp = ref.watch(mcpSupportedProvider);
    final language = ref.watch(languageControllerProvider);

    return AppScreen(
      title: l10n.screenApplication,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          SettingAnchor(
            link: SettingLink.applicationLanguage,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppNavigationTile(
                title: l10n.settingsApplicationLanguage,
                subtitle: _languageLabel(language, l10n),
                subtitleMark: switch (language.flag) {
                  final String flag => FlagView(
                    countryCode: flag,
                    size: AppIconSize.sm,
                  ),
                  null => null,
                },
                icon: AppIcons.language,
                onTap: () => unawaited(_showLanguagePicker(context)),
              ),
            ),
          ),
          AppSection(
            label: l10n.applicationSectionStart,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  if (desktop) ...[
                    const _StartMinimized(),
                    SettingAnchor(
                      link: SettingLink.applicationCloseToTray,
                      child: AppSwitchTile(
                        title: l10n.settingsApplicationCloseToTray,
                        icon: AppIcons.closeToTray,
                        value: ref.watch(closeToTrayControllerProvider),
                        onChanged: (enabled) => ref
                            .read(closeToTrayControllerProvider.notifier)
                            .set(enabled: enabled),
                      ),
                    ),
                  ],
                  const _AutoConnect(),
                  if (ref.watch(backgroundWorkSupportedProvider))
                    const _BackgroundWork(),
                  if (desktop && hasRendererChoice) const _LegacyRenderer(),
                ],
              ),
            ),
          ),
          if (notification || haptics)
            AppSection(
              label: l10n.applicationSectionFeedback,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    if (notification)
                      AppNavigationTile(
                        title: l10n.screenTunnelNotification,
                        icon: AppIcons.tunnelNotification,
                        onTap: () => GoRouter.of(context)
                            .openSetting(SettingLink.applicationNotification),
                      ),
                    if (haptics)
                      SettingAnchor(
                        link: SettingLink.applicationHaptics,
                        child: AppSwitchTile(
                          title: l10n.settingsApplicationHaptics,
                          icon: AppIcons.haptics,
                          value: ref.watch(hapticsControllerProvider),
                          onChanged: (enabled) => ref
                              .read(hapticsControllerProvider.notifier)
                              .set(enabled: enabled),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (Platform.isAndroid || mcp || desktop || linkCommandsSupported)
            AppSection(
              label: l10n.applicationSectionRemote,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    if (mcp)
                      AppNavigationTile(
                        title: l10n.screenMcp,
                        subtitle:
                            ref
                                    .watch(mcpAccessControllerProvider)
                                    .value
                                    ?.enabled ??
                                false
                            ? l10n.commonOn
                            : l10n.commonOff,
                        icon: AppIcons.service,
                        onTap: () =>
                            GoRouter.of(context)
                                .openSetting(SettingLink.applicationMcp),
                      ),
                    if (linkCommandsSupported)
                      SettingAnchor(
                        link: SettingLink.applicationLinkActions,
                        child: AppSwitchTile(
                          title: l10n.settingsApplicationLinkActions,
                          icon: AppIcons.linkCommands,
                          subtitle: l10n.settingsApplicationLinkActionsMessage,
                          value: ref.watch(linkActionsControllerProvider),
                          onChanged: (enabled) => ref
                              .read(linkActionsControllerProvider.notifier)
                              .set(enabled: enabled),
                        ),
                      ),
                    if (commandShortcutsSupported)
                      SettingAnchor(
                        link: SettingLink.applicationShortcut,
                        child: AppNavigationTile(
                          title: l10n.linkShortcutPin,
                          subtitle: l10n.linkShortcutMessage,
                          icon: AppIcons.homeScreen,
                          onTap: () =>
                              unawaited(chooseCommandShortcut(context, ref)),
                        ),
                      ),
                    if (desktop) const _HotkeysLink(),
                    if (Platform.isAndroid)
                      AppNavigationTile(
                        title: l10n.settingsApplicationExternalControl,
                        subtitle:
                            ref.watch(externalControlControllerProvider).enabled
                            ? l10n.commonOn
                            : l10n.commonOff,
                        icon: AppIcons.share,
                        onTap: () => GoRouter.of(
                          context,
                        ).openSetting(SettingLink.applicationExternalControl),
                      ),
                  ],
                ),
              ),
            ),
          AppSection(
            label: l10n.applicationSectionServers,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SettingAnchor(
                    link: SettingLink.applicationSshAsOpenSsh,
                    child: AppSwitchTile(
                      title: l10n.settingsApplicationSshAsOpenSsh,
                      icon: AppIcons.sshClient,
                      subtitle: l10n.settingsApplicationSshAsOpenSshMessage,
                      value: ref.watch(sshAsOpenSshControllerProvider),
                      onChanged: (enabled) => ref
                          .read(sshAsOpenSshControllerProvider.notifier)
                          .set(enabled: enabled),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationSubscriptionReminders,
                    child: AppSwitchTile(
                      title: l10n.settingsApplicationSubscriptionReminders,
                      icon: AppIcons.subscriptionReminders,
                      subtitle:
                          l10n.settingsApplicationSubscriptionRemindersMessage,
                      value: ref.watch(subscriptionRemindersControllerProvider),
                      onChanged: (enabled) => ref
                          .read(
                            subscriptionRemindersControllerProvider.notifier,
                          )
                          .set(enabled: enabled),
                    ),
                  ),
                  SettingAnchor(
                    link: SettingLink.applicationProfiles,
                    child: AppSwitchTile(
                      title: l10n.settingsApplicationProfiles,
                      icon: AppIcons.protocolSettings,
                      subtitle: l10n.settingsApplicationProfilesMessage,
                      value: ref.watch(profilesEnabledControllerProvider),
                      onChanged: (enabled) =>
                          unawaited(_setProfiles(ref, l10n, enabled)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const ResetGroup(),
        ],
      ),
    );
  }
}

/// Counts the system-wide combination with the window's.
class _HotkeysLink extends ConsumerWidget {
  const _HotkeysLink();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final inWindow = ref
        .watch(hotkeysControllerProvider)
        .values
        .where((hotkey) => hotkey != null)
        .length;
    final global = ref.watch(globalHotkeyControllerProvider) == null ? 0 : 1;

    return AppNavigationTile(
      title: l10n.settingsApplicationHotkeys,
      subtitle: l10n.applicationHotkeysCount(inWindow + global),
      icon: AppIcons.hotkeys,
      onTap: () =>
          GoRouter.of(context).openSetting(SettingLink.applicationHotkeys),
    );
  }
}

/// The trusted networks stand apart from the switch: they lower a tunnel
/// however it was raised.
class _AutoConnect extends ConsumerWidget {
  const _AutoConnect();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final switchTile = SettingAnchor(
      link: SettingLink.applicationAutoConnect,
      child: AppSwitchTile(
        title: l10n.settingsApplicationAutoConnect,
        subtitle: l10n.settingsApplicationAutoConnectMessage,
        icon: AppIcons.autoConnect,
        value: ref.watch(autoConnectControllerProvider),
        onChanged: (value) => ref
            .read(autoConnectControllerProvider.notifier)
            .set(enabled: value),
      ),
    );
    final refused = AppReveal(
      child: ref.watch(autoConnectRefusedProvider)
          ? AppListTile(
              title: l10n.settingsApplicationAutoConnectRefused,
              subtitle: l10n.settingsApplicationAutoConnectRefusedMessage,
              icon: AppIcons.warning,
              onTap: () => unawaited(
                ref.read(autoConnectControllerProvider.notifier).apply(),
              ),
            )
          : null,
    );
    if (!ref.watch(trustedNetworksSupportedProvider)) {
      return Column(children: [switchTile, refused]);
    }

    final count = ref.watch(trustedNetworksControllerProvider).value?.length;
    return Column(
      children: [
        switchTile,
        refused,
        AppNavigationTile(
          title: l10n.screenTrustedNetworks,
          subtitle: count == null ? null : l10n.applicationTrustedCount(count),
          icon: AppIcons.trustedNetworks,
          onTap: () =>
              GoRouter.of(context).openSetting(SettingLink.trustedNetworks),
        ),
      ],
    );
  }
}

/// Read again on every return: the answer is given on a system screen.
class _BackgroundWork extends ConsumerWidget {
  const _BackgroundWork();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (String subtitle, VoidCallback? onTap) = switch (ref.watch(
      backgroundWorkAllowedProvider,
    )) {
      AsyncValue(hasError: true) => (
        l10n.settingsApplicationBackgroundWorkUnknown,
        () => ref.invalidate(backgroundWorkAllowedProvider),
      ),
      AsyncValue(value: null) => (
        l10n.settingsApplicationBackgroundWorkChecking,
        null,
      ),
      AsyncValue(value: true) => (
        l10n.settingsApplicationBackgroundWorkAllowed,
        null,
      ),
      AsyncValue(value: false) => (
        l10n.settingsApplicationBackgroundWorkMissing,
        () => unawaited(askForBackgroundWork(ref, l10n)),
      ),
    };
    return SettingAnchor(
      link: SettingLink.applicationBackgroundWork,
      child: AppListTile(
        title: l10n.settingsApplicationBackgroundWork,
        subtitle: subtitle,
        icon: AppIcons.backgroundWork,
        onTap: onTap,
      ),
    );
  }
}

/// Starting in the tray means nothing without starting at all.
class _StartMinimized extends ConsumerWidget {
  const _StartMinimized();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final autostart = ref.watch(autostartControllerProvider);

    return Column(
      children: [
        SettingAnchor(
          link: SettingLink.applicationAutostart,
          child: AppSwitchTile(
            title: l10n.settingsApplicationAutostart,
            icon: AppIcons.autostart,
            value: autostart,
            onChanged: (enabled) => ref
                .read(autostartControllerProvider.notifier)
                .set(enabled: enabled),
          ),
        ),
        AppReveal(
          child: autostart
              ? SettingAnchor(
                  link: SettingLink.applicationStartMinimized,
                  child: AppSwitchTile(
                    title: l10n.settingsApplicationStartMinimized,
                    icon: AppIcons.startMinimized,
                    value: ref.watch(startMinimizedControllerProvider),
                    onChanged: (value) => ref
                        .read(startMinimizedControllerProvider.notifier)
                        .set(minimized: value),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// The renderer is picked when the window starts, hence the restart offer.
class _LegacyRenderer extends ConsumerWidget {
  const _LegacyRenderer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chosen = ref.watch(legacyRendererControllerProvider);
    final pending = chosen != ref.watch(startedOnLegacyRendererProvider);

    return Column(
      children: [
        SettingAnchor(
          link: SettingLink.applicationLegacyRenderer,
          child: AppSwitchTile(
            title: l10n.settingsApplicationLegacyRenderer,
            subtitle: l10n.settingsApplicationLegacyRendererMessage,
            icon: AppIcons.renderer,
            value: chosen,
            onChanged: (legacy) => ref
                .read(legacyRendererControllerProvider.notifier)
                .set(legacy: legacy),
          ),
        ),
        AppReveal(
          child: pending
              ? AppListTile(
                  title: l10n.settingsApplicationRestart,
                  subtitle: l10n.settingsApplicationRestartMessage,
                  icon: AppIcons.restart,
                  onTap: () => ref
                      .read(restartRequestControllerProvider.notifier)
                      .request(),
                )
              : null,
        ),
      ],
    );
  }
}

String _languageLabel(AppLanguage language, AppLocalizations l10n) =>
    language.endonym ?? l10n.languageSystem;

Future<void> _showLanguagePicker(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).languageTitle,
  scrolls: false,
  builder: (context) => const _LanguagePicker(),
);

class _LanguagePicker extends ConsumerStatefulWidget {
  const _LanguagePicker();

  @override
  ConsumerState<_LanguagePicker> createState() => _LanguagePickerState();
}

class _LanguagePickerState extends ConsumerState<_LanguagePicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final selected = ref.watch(languageControllerProvider);
    final needle = _query.trim().toLowerCase();
    final offered = [
      for (final language in AppLanguage.values)
        if (language.matches(needle) ||
            _languageLabel(language, l10n).toLowerCase().contains(needle))
          language,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.lg),
          child: SearchField(
            hint: l10n.languageSearch,
            onQuery: (value) => setState(() => _query = value),
          ),
        ),
        SizedBox(height: spacing.sm),
        Flexible(
          child: offered.isEmpty
              ? Padding(
                  padding: EdgeInsets.all(spacing.lg),
                  child: Text(
                    l10n.commonNothingFound,
                    style: context.typography.label.copyWith(
                      color: context.colors.textMuted,
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: spacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final language in offered)
                        AppChoiceRow<AppLanguage>(
                          choice: AppChoice(
                            value: language,
                            title: _languageLabel(language, l10n),
                            leading: switch (language.flag) {
                              final String flag => FlagView(
                                countryCode: flag,
                                size: AppIconSize.lg,
                              ),
                              null => const Icon(
                                AppIcons.language,
                                size: AppIconSize.md,
                              ),
                            },
                          ),
                          selected: language == selected,
                          onTap: () {
                            unawaited(
                              ref
                                  .read(languageControllerProvider.notifier)
                                  .select(language),
                            );
                            Navigator.of(context).pop();
                          },
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

Future<void> _setProfiles(
  WidgetRef ref,
  AppLocalizations l10n,
  bool enabled,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final changed = await ref
      .read(profilesEnabledControllerProvider.notifier)
      .set(enabled: enabled);
  if (changed case Failure(:final failure)) toasts.failure(failure, l10n);
}
