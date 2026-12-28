import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/desktop/desktop_shell.dart';
import '../../app/project_links.dart';
import '../../app/routes.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../app/version.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/link_opener.dart';
import '../../data/update/update_key.dart';
import '../../domain/update/retraction.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/brand_mark.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'update_labels.dart';
import 'update_providers.dart';

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final updates = ref.watch(updatesSupportedProvider);

    return AppScreen(
      title: l10n.screenAbout,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RetractionNotice(updates: updates),
          if (updates) const _UpdateOffer(),
          AppSectionColumns.single(
            blocks: [
              SettingAnchor(
                link: SettingLink.aboutVersion,
                child: _AboutStage(updates: updates),
              ),
              if (updates)
                SettingAnchor(
                  link: SettingLink.aboutUpdates,
                  child: AppSection(
                    label: l10n.aboutUpdates,
                    child: AppCard(
                      padding: EdgeInsets.zero,
                      child: AppSwitchTile(
                        title: l10n.updateAutoCheck,
                        icon: AppIcons.autoUpdate,
                        subtitle: l10n.updateAutoCheckMessage,
                        value: ref.watch(updateAutoCheckControllerProvider),
                        onChanged: (enabled) => unawaited(
                          ref
                              .read(updateAutoCheckControllerProvider.notifier)
                              .set(enabled: enabled),
                        ),
                      ),
                    ),
                  ),
                ),
              AppSection(
                label: l10n.aboutHelpGroup,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      const SettingAnchor(
                        link: SettingLink.aboutReleaseNotes,
                        child: _ReleaseNotesTile(),
                      ),
                      AppNavigationTile(
                        title: l10n.screenIntro,
                        icon: AppIcons.info,
                        onTap: () =>
                            GoRouter.of(context)
                                .openSetting(SettingLink.aboutIntro),
                      ),
                    ],
                  ),
                ),
              ),
              const _LicenceGroup(),
            ],
          ),
        ],
      ),
    );
  }
}

/// A tap on the versions copies them together for a report.
class _AboutStage extends ConsumerWidget {
  const _AboutStage({required this.updates});

  final bool updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(updateControllerProvider);
    final onDesktop = ref.watch(desktopServiceStatusProvider).value != null;
    final service = onDesktop ? ref.watch(desktopServiceReleaseProvider) : null;
    final copied = onDesktop
        ? 'app $appVersion\nservice ${service ?? l10n.aboutServiceMissing}'
        : appVersion;
    void copy() => unawaited(copyText(ref, l10n, copied));
    final action = (glyph: AppIcons.copy, hint: l10n.commonCopy);
    final (status, tone) = updates
        ? _status(state, l10n)
        : (null, AppStatusTone.neutral);

    return AppStage(
      title: l10n.appTitle,
      status: status,
      tone: tone,
      trailing: const _SecretMark(child: _ArrivingMark()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppEvenRow(
            children: [
              AppStageWell(
                icon: AppIcons.version,
                title: appVersion,
                detail: l10n.aboutVersion,
                monospace: true,
                onTap: copy,
                action: action,
              ),
              if (onDesktop)
                AppStageWell(
                  icon: AppIcons.service,
                  title: service ?? l10n.aboutServiceMissing,
                  detail: l10n.aboutService,
                  tone: service == null
                      ? AppStatusTone.warning
                      : AppStatusTone.neutral,
                  monospace: service != null,
                  onTap: copy,
                  action: action,
                ),
            ],
          ),
          if (updates) _CheckButton(state: state),
        ],
      ),
    );
  }

  (String?, AppStatusTone) _status(UpdateState state, AppLocalizations l10n) =>
      switch (state) {
        UpdateIdle() => (null, AppStatusTone.neutral),
        UpdateChecking() => (l10n.updateChecking, AppStatusTone.neutral),
        UpdateAwaiting() => (l10n.updateAwaiting, AppStatusTone.neutral),
        UpdateCurrent() => (l10n.updateCurrent, AppStatusTone.good),
        UpdateAvailable() => (l10n.updateFound, AppStatusTone.warning),
        final UpdateInstalling installing => (
          updateProgressLabel(installing, l10n),
          AppStatusTone.neutral,
        ),
        UpdateHandedOver() => (
          isDesktopShellSupported
              ? l10n.updateHandedOverDesktop
              : l10n.updateHandedOverAndroid,
          AppStatusTone.neutral,
        ),
        UpdateFailed(:final failure) => (
          failure.localized(l10n),
          AppStatusTone.danger,
        ),
      };
}

/// Stands aside once a release is found: the offer above takes over.
class _CheckButton extends ConsumerWidget {
  const _CheckButton({required this.state});

  final UpdateState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.offered != null || state is UpdateHandedOver) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: AppButton(
        label: AppLocalizations.of(context).updateCheck,
        variant: AppButtonVariant.tonal,
        expand: true,
        loading: state is UpdateChecking,
        onPressed: state is UpdateChecking
            ? null
            : () => unawaited(
                ref.read(updateControllerProvider.notifier).check(),
              ),
      ),
    );
  }
}

/// Says why the running release was withdrawn. Where this build installs
/// nothing itself, it leads to the releases instead of the offer below.
class _RetractionNotice extends ConsumerWidget {
  const _RetractionNotice({required this.updates});

  final bool updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reason = ref.watch(retractionControllerProvider);
    final l10n = AppLocalizations.of(context);

    return AppReveal(
      child: reason == null
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: context.spacing.lg),
              child: AppBanner(
                kind: AppMessageKind.error,
                icon: AppIcons.retracted,
                title: l10n.retractedTitle(appRelease),
                message: switch (reason) {
                  RetractionReason.security => l10n.retractedSecurity,
                  RetractionReason.connection => l10n.retractedConnection,
                  RetractionReason.data => l10n.retractedData,
                  RetractionReason.other => l10n.retractedOther,
                },
                action: updates
                    ? null
                    : AppButton(
                        label: l10n.retractedReleasesPage,
                        variant: AppButtonVariant.danger,
                        onPressed: () => unawaited(
                          _openOrCopy(ref, l10n, latestReleasePage),
                        ),
                      ),
              ),
            ),
    );
  }
}

class _UpdateOffer extends ConsumerWidget {
  const _UpdateOffer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(updateControllerProvider);
    final release = state.offered;
    final installing = state is UpdateInstalling;

    return AppReveal(
      child: release == null
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: context.spacing.lg),
              child: AppBanner(
                kind: AppMessageKind.info,
                icon: AppIcons.update,
                title: l10n.updateAvailable(release.version.toString()),
                message: isDesktopShellSupported
                    ? l10n.updateInstallDesktop
                    : l10n.updateInstallAndroid,
                action: AppButton(
                  label: l10n.updateInstallNow,
                  loading: installing,
                  onPressed: installing
                      ? null
                      : () => unawaited(
                          ref.read(updateControllerProvider.notifier).install(),
                        ),
                ),
              ),
            ),
    );
  }
}

/// Seven presses in a row on the mark open the hidden game, with a hint at
/// the third and the fifth. A pause starts the count again.
class _SecretMark extends ConsumerStatefulWidget {
  const _SecretMark({required this.child});

  static const int presses = 7;
  static const Duration pause = Duration(seconds: 10);

  final Widget child;

  @override
  ConsumerState<_SecretMark> createState() => _SecretMarkState();
}

class _SecretMarkState extends ConsumerState<_SecretMark> {
  int _count = 0;
  DateTime? _last;

  void _press() {
    final now = DateTime.now();
    final last = _last;
    _last = now;
    _count = last == null || now.difference(last) > _SecretMark.pause
        ? 1
        : _count + 1;
    final left = _SecretMark.presses - _count;
    if (left == 4 || left == 2) {
      ref
          .read(toastQueueProvider.notifier)
          .info(AppLocalizations.of(context).aboutSecretHint(left));
    }
    if (left > 0) return;
    _count = 0;
    _last = null;
    unawaited(GoRouter.of(context).push(AppRoutes.tunnelGame));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: _press,
    child: widget.child,
  );
}

/// Grows into place once as the screen opens, and stands still after.
class _ArrivingMark extends StatefulWidget {
  const _ArrivingMark();

  static const double size = 56;
  static const double startScale = 0.8;

  @override
  State<_ArrivingMark> createState() => _ArrivingMarkState();
}

class _ArrivingMarkState extends State<_ArrivingMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _arrival = AnimationController(vsync: this);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final motion = context.motion;
    if (motion.isInstant) {
      _arrival.value = 1;
      return;
    }
    _arrival.duration = motion.engage;
    unawaited(_arrival.forward());
  }

  @override
  void dispose() {
    _arrival.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final grow = CurvedAnimation(parent: _arrival, curve: motion.emphasized);
    final fade = CurvedAnimation(parent: _arrival, curve: motion.decelerate);
    return FadeTransition(
      opacity: fade,
      child: ScaleTransition(
        scale: Tween<double>(
          begin: _ArrivingMark.startScale,
          end: 1,
        ).animate(grow),
        child: const BrandMark(size: _ArrivingMark.size),
      ),
    );
  }
}

class _ReleaseNotesTile extends ConsumerWidget {
  const _ReleaseNotesTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppListTile(
      title: l10n.aboutReleaseNotes,
      icon: AppIcons.releaseNotes,
      onTap: () => unawaited(_openOrCopy(ref, l10n, releaseNotes)),
    );
  }
}

class _LicenceGroup extends ConsumerWidget {
  const _LicenceGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.aboutLicence,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            AppListTile(
              title: l10n.aboutLicenceValue,
              icon: AppIcons.licence,
              onTap: () => unawaited(_openOrCopy(ref, l10n, licenceText)),
            ),
            AppListTile(
              title: l10n.aboutSource,
              subtitle: '${sourceRepository.host}${sourceRepository.path}',
              icon: AppIcons.sourceCode,
              onTap: () => unawaited(_openOrCopy(ref, l10n, sourceRepository)),
            ),
            AppNavigationTile(
              title: l10n.aboutLicences,
              icon: AppIcons.licences,
              onTap: () =>
                  GoRouter.of(context).openSetting(SettingLink.aboutLicences),
            ),
          ],
        ),
      ),
    );
  }
}

/// A device with nothing to open a link, a TV for one, gets it copied.
Future<void> _openOrCopy(WidgetRef ref, AppLocalizations l10n, Uri url) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  if (await ref.read(linkOpenerProvider)(url)) return;
  await Clipboard.setData(ClipboardData(text: url.toString()));
  toasts.success(l10n.commonCopied);
}
