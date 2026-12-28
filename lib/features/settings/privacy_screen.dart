import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../protection/protection_providers.dart';
import 'privacy_providers.dart';
import '../../shared/toast/system_page.dart';

class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final notification = ref.watch(tunnelNotificationSupportedProvider);
    final secureScreen =
        ref.watch(secureScreenSupportedProvider).value ?? false;

    return AppScreen(
      title: l10n.screenPrivacy,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionColumns.single(
            blocks: [
              SettingAnchor(
                link: SettingLink.privacyMode,
                child: _ModeStage(notification: notification),
              ),
              if (notification || secureScreen)
                _ScreenGroup(
                  notification: notification,
                  secureScreen: secureScreen,
                ),
              if (ref.watch(userCheckSupportedProvider).value ?? false)
                const SettingAnchor(
                  link: SettingLink.privacyProtection,
                  child: _ProtectionGroup(),
                ),
              if (ref.watch(locationOverrideSupportedProvider))
                const _LocationGroup(),
            ],
          ),
        ],
      ),
    );
  }
}

/// The categories in the order the sample lists them, the notification only
/// where there is a server to name.
List<PrivacyCategory> _shownCategories({required bool notification}) => [
  for (final category in PrivacyCategory.values)
    if (category != PrivacyCategory.notification || notification) category,
];

class _ModeStage extends ConsumerStatefulWidget {
  const _ModeStage({required this.notification});

  final bool notification;

  @override
  ConsumerState<_ModeStage> createState() => _ModeStageState();
}

class _ModeStageState extends ConsumerState<_ModeStage> {
  /// Picked here rather than read off the categories: a person who picks their
  /// own set may well start from what a preset covers.
  bool _own = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final privacy = ref.watch(privacyControllerProvider);
    final controller = ref.read(privacyControllerProvider.notifier);
    final preset = _own ? null : PrivacyPreset.matching(privacy.categories);
    final shown = _shownCategories(notification: widget.notification);
    final hidden = shown.where(privacy.categories.contains).length;
    final own = privacy.own;
    final ownApart = own != null && !setEquals(own, privacy.categories);

    return AppStage(
      title: l10n.privacyMode,
      status: privacy.enabled
          ? l10n.privacyHiddenCount(hidden, shown.length)
          : l10n.privacyModeMessage,
      tone: privacy.enabled ? AppStatusTone.good : AppStatusTone.neutral,
      value: privacy.enabled,
      onChanged: (enabled) =>
          unawaited(controller.setEnabled(enabled: enabled)),
      child: privacy.enabled
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppChoiceTiles<PrivacyPreset?>(
                  flush: true,
                  choices: [
                    AppChoice(
                      value: PrivacyPreset.stream,
                      title: l10n.privacyPresetStream,
                      icon: AppIcons.iconVideo,
                    ),
                    AppChoice(
                      value: PrivacyPreset.support,
                      title: l10n.privacyPresetSupport,
                      icon: AppIcons.support,
                    ),
                    AppChoice(
                      value: null,
                      title: l10n.privacyPresetOwn,
                      description: l10n.privacyPresetOwnMessage,
                      icon: AppIcons.filter,
                    ),
                  ],
                  value: preset,
                  onChanged: (chosen) {
                    setState(() => _own = chosen == null);
                    if (chosen != null) {
                      unawaited(controller.setCategories(chosen.categories));
                    }
                  },
                ),
                AppReveal(
                  child: ownApart
                      ? Padding(
                          padding: EdgeInsets.only(top: context.spacing.sm),
                          child: AppButton(
                            label: l10n.privacyOwnReturn,
                            icon: AppIcons.undo,
                            variant: AppButtonVariant.tonal,
                            expand: true,
                            onPressed: () => unawaited(controller.returnOwn()),
                          ),
                        )
                      : null,
                ),
                SizedBox(height: context.spacing.md),
                AppStageWell.picture(
                  inset: false,
                  picture: _Sample(
                    categories: shown,
                    hidden: privacy.categories,
                    onToggle: (category, {required hidden}) => unawaited(
                      controller.setCategory(category, hidden: hidden),
                    ),
                  ),
                ),
                SizedBox(height: context.spacing.sm),
                AppHint(title: l10n.privacyHoldToShow),
              ],
            )
          : null,
    );
  }
}

/// Made-up values through the same [PrivateText] the screens use, a line per
/// category. Pressing a line hides or shows its category.
class _Sample extends StatelessWidget {
  const _Sample({
    required this.categories,
    required this.hidden,
    required this.onToggle,
  });

  final List<PrivacyCategory> categories;
  final Set<PrivacyCategory> hidden;
  final void Function(PrivacyCategory category, {required bool hidden})
  onToggle;

  /// A name and its sample side by side, each still on a line or two.
  static const double _minColumnWidth = 360;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final lines = [
            for (final category in categories)
              _SampleLine(
                category: category,
                hidden: hidden.contains(category),
                onToggle: onToggle,
              ),
          ];
          if (constraints.maxWidth < 2 * _minColumnWidth + context.spacing.lg) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: lines,
            );
          }
          final half = (lines.length + 1) ~/ 2;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, column) in [
                lines.sublist(0, half),
                lines.sublist(half),
              ].indexed) ...[
                if (index > 0) SizedBox(width: context.spacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: column,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    ),
  );
}

class _SampleLine extends StatelessWidget {
  const _SampleLine({
    required this.category,
    required this.hidden,
    required this.onToggle,
  });

  final PrivacyCategory category;
  final bool hidden;
  final void Function(PrivacyCategory category, {required bool hidden})
  onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final name = Text(
      _privacyCategoryLabel(category, l10n),
      style: typography.label.copyWith(color: colors.textSecondary),
    );
    final sample = ExcludeSemantics(
      child: PrivateText(
        _sampleOf(category, l10n),
        category: category,
        revealable: false,
        textAlign: isLargeText(context) ? TextAlign.start : TextAlign.end,
        // Dots are one word, and only a line of them says anything.
        maxLines: hidden ? 1 : null,
        overflow: hidden ? TextOverflow.fade : null,
        style: _monospaced.contains(category)
            ? typography.mono
            : typography.body,
      ),
    );
    final glyph = ExcludeSemantics(
      child: Icon(
        hidden ? AppIcons.hide : AppIcons.reveal,
        size: AppIconSize.sm,
        color: hidden ? colors.textPrimary : colors.textMuted,
      ),
    );

    return Semantics(
      toggled: hidden,
      child: AppPressable(
        onTap: () => onToggle(category, hidden: !hidden),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.md,
              vertical: spacing.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: isLargeText(context)
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [name, sample],
                        )
                      // Halves: either side may be the long one in some locale.
                      : Row(
                          children: [
                            Expanded(child: name),
                            SizedBox(width: spacing.md),
                            Expanded(child: sample),
                          ],
                        ),
                ),
                SizedBox(width: spacing.md),
                glyph,
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const Set<PrivacyCategory> _monospaced = {
    PrivacyCategory.addresses,
    PrivacyCategory.secrets,
    PrivacyCategory.links,
    PrivacyCategory.rules,
    PrivacyCategory.logs,
  };
}

/// A log line is written in English whatever the language of the interface.
String _sampleOf(PrivacyCategory category, AppLocalizations l10n) =>
    switch (category) {
      PrivacyCategory.addresses => '203.0.113.7:5182',
      PrivacyCategory.secrets => 'kF3q9xZ2...Lw=',
      PrivacyCategory.links => 'vpn://AAAB6nicbZ...',
      PrivacyCategory.rules => '*.example.com',
      PrivacyCategory.logs => 'Handshake with 203.0.113.7',
      PrivacyCategory.names => l10n.privacySampleServer,
      PrivacyCategory.subscriptionServerNames =>
        l10n.privacySampleSubscriptionServer,
      PrivacyCategory.accessNames => l10n.privacySampleAccess,
      PrivacyCategory.deviceNames => l10n.privacySampleDevice,
      PrivacyCategory.groupNames => l10n.privacySampleGroup,
      PrivacyCategory.subscriptionNames => l10n.privacySampleSubscription,
      PrivacyCategory.notification => l10n.privacySampleServer,
    };

class _ScreenGroup extends ConsumerWidget {
  const _ScreenGroup({required this.notification, required this.secureScreen});

  final bool notification;
  final bool secureScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.privacyScreenSection,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            if (notification)
              SettingAnchor(
                link: SettingLink.privacyLockScreenNotification,
                child: AppSwitchTile(
                  title: l10n.privacyLockScreenNotification,
                  icon: AppIcons.lockScreen,
                  subtitle: l10n.privacyLockScreenNotificationMessage,
                  value: ref.watch(lockScreenNotificationControllerProvider),
                  onChanged: (hidden) => unawaited(
                    ref
                        .read(lockScreenNotificationControllerProvider.notifier)
                        .setHidden(hidden: hidden),
                  ),
                ),
              ),
            if (secureScreen)
              SettingAnchor(
                link: SettingLink.privacySecureScreen,
                child: AppSwitchTile(
                  title: l10n.privacySecureScreen,
                  icon: AppIcons.noScreenshots,
                  subtitle: ref.watch(secureScreenRefusedProvider)
                      ? l10n.privacySecureScreenRefused
                      : l10n.privacySecureScreenMessage,
                  value: ref.watch(secureScreenControllerProvider),
                  onChanged: (enabled) => unawaited(
                    ref
                        .read(secureScreenControllerProvider.notifier)
                        .setEnabled(enabled: enabled),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProtectionGroup extends ConsumerWidget {
  const _ProtectionGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final protection = ref.watch(protectionControllerProvider);
    final controller = ref.read(protectionControllerProvider.notifier);
    return AppSection(
      label: l10n.protectionSection,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSwitchTile(
              title: l10n.protectionApp,
              icon: AppIcons.lockScreen,
              subtitle: l10n.protectionAppMessage,
              value: protection.app,
              onChanged: (enabled) => unawaited(
                controller.setApp(
                  enabled: enabled,
                  reason: l10n.protectionReason,
                ),
              ),
            ),
            AppSwitchTile(
              title: l10n.protectionSecrets,
              icon: AppIcons.hide,
              subtitle: l10n.protectionSecretsMessage,
              value: protection.secrets,
              onChanged: (enabled) => unawaited(
                controller.setSecrets(
                  enabled: enabled,
                  reason: l10n.protectionReason,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocationGroup extends ConsumerWidget {
  const _LocationGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final enabled = ref.watch(locationOverrideControllerProvider);
    final status = enabled ? ref.watch(locationOverrideStatusProvider) : null;

    return AppSection(
      label: l10n.privacyLocationSection,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status == LocationOverrideStatus.viaProxy)
            AppHint(
              title: l10n.privacyLocationOverrideViaProxy,
              text: l10n.privacyLocationOverrideViaProxyMessage,
            ),
          if (status == LocationOverrideStatus.noCountry)
            AppHint(title: l10n.privacyLocationOverrideNoCountry),
          AppHint(title: l10n.privacyLocationOverrideDetectable),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingAnchor(
            link: SettingLink.privacyLocationOverride,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.privacyLocationOverride,
                icon: AppIcons.location,
                subtitle: l10n.privacyLocationOverrideMessage,
                value: enabled,
                onChanged: (enabled) => unawaited(
                  ref
                      .read(locationOverrideControllerProvider.notifier)
                      .setEnabled(enabled: enabled),
                ),
              ),
            ),
          ),
          if (status == LocationOverrideStatus.notChosen) ...[
            SizedBox(height: context.spacing.md),
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.privacyLocationOverrideNotChosen,
              message: l10n.privacyLocationOverrideNotChosenMessage,
              action: AppButton(
                label: l10n.privacyLocationOverrideOpen,
                onPressed: () => unawaited(_openDeveloperSettings(ref, l10n)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The choice is read again on the way back.
Future<void> _openDeveloperSettings(WidgetRef ref, AppLocalizations l10n) =>
    openSystemPage(ref, l10n, (system) => system.openDeveloperSettings());

String _privacyCategoryLabel(PrivacyCategory category, AppLocalizations l10n) =>
    switch (category) {
      PrivacyCategory.addresses => l10n.privacyCategoryAddresses,
      PrivacyCategory.secrets => l10n.privacyCategorySecrets,
      PrivacyCategory.links => l10n.privacyCategoryLinks,
      PrivacyCategory.rules => l10n.privacyCategoryRules,
      PrivacyCategory.logs => l10n.privacyCategoryLogs,
      PrivacyCategory.names => l10n.privacyCategoryNames,
      PrivacyCategory.subscriptionServerNames =>
        l10n.privacyCategorySubscriptionServerNames,
      PrivacyCategory.accessNames => l10n.privacyCategoryAccessNames,
      PrivacyCategory.deviceNames => l10n.privacyCategoryDeviceNames,
      PrivacyCategory.groupNames => l10n.privacyCategoryGroupNames,
      PrivacyCategory.subscriptionNames =>
        l10n.privacyCategorySubscriptionNames,
      PrivacyCategory.notification => l10n.privacyCategoryNotification,
    };
