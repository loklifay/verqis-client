import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/desktop/desktop_providers.dart';
import '../../app/desktop/desktop_shell.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/accent.dart';
import '../../app/theme/custom_font_providers.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../app/theme/wallpaper_providers.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/share/share_providers.dart';
import '../../data/wallpaper/wallpaper_picture.dart';
import '../../domain/settings/field_style.dart';
import '../../domain/settings/haze_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/accent_hex_field.dart';
import '../../shared/widgets/accent_picker.dart';
import '../../shared/widgets/accent_preview.dart';
import '../../shared/widgets/accent_sliders.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_fold_strip.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../../shared/widgets/theme_reveal.dart';
import 'app_mark_section.dart';
import 'field_style_providers.dart';
import 'switch_look_screen.dart';
import 'switch_style_providers.dart';
import 'connect_button_placement.dart';
import 'navigation_panel_settings.dart';
import 'theme_gallery.dart';
import 'wallpaper_frame_dialog.dart';
import 'widget_look_providers.dart';

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppScreen(
      title: l10n.screenAppearance,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          const _Themes(),
          SettingAnchor(
            link: SettingLink.appearanceAccent,
            child: AppSection(
              label: l10n.appearanceAccent,
              child: const _Accent(),
            ),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceFont,
            child: _FontSettings(),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceWallpaper,
            child: _WallpaperSettings(),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceConnectButton,
            child: ConnectButtonSettings(),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceHomeFeatures,
            child: _HomeFeaturesSettings(),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceNavigation,
            child: NavigationPanelSettings(),
          ),
          const _Skins(),
          SettingAnchor(
            link: SettingLink.appearanceAppIcon,
            child: AppSection(
              label: l10n.appearanceAppIcon,
              child: const AppMarkSection(),
            ),
          ),
          const SettingAnchor(
            link: SettingLink.appearanceHomeWidget,
            child: _HomeWidgetSettings(),
          ),
          if (isDesktopShellSupported) ...[
            const SettingAnchor(
              link: SettingLink.appearanceInterfaceScale,
              child: _InterfaceScaleSettings(),
            ),
            const SettingAnchor(
              link: SettingLink.appearanceWindowButtons,
              child: _WindowButtonsSettings(),
            ),
          ],
        ],
      ),
    );
  }
}

/// The screens that restyle one part of the app, each its own skin.
class _Skins extends StatelessWidget {
  const _Skins();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    return AppSection(
      label: l10n.appearanceSkins,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingAnchor(
              link: SettingLink.appearanceServerList,
              child: AppNavigationTile(
                title: l10n.serverListSettings,
                icon: AppIcons.server,
                onTap: () =>
                    router.openSetting(SettingLink.appearanceServerList),
              ),
            ),
            SettingAnchor(
              link: SettingLink.appearanceHomeList,
              child: AppNavigationTile(
                title: l10n.homeListSettings,
                icon: AppIcons.homeScreen,
                onTap: () => router.openSetting(SettingLink.appearanceHomeList),
              ),
            ),
            if (appTrafficSupported)
              SettingAnchor(
                link: SettingLink.appearanceAppMonitor,
                child: AppNavigationTile(
                  title: l10n.appMonitorTitle,
                  icon: AppIcons.appMonitor,
                  onTap: () =>
                      router.openSetting(SettingLink.appearanceAppMonitor),
                ),
              ),
            SettingAnchor(
              link: SettingLink.appearanceModals,
              child: AppNavigationTile(
                title: l10n.modalLookSettings,
                icon: AppIcons.windowRestore,
                onTap: () => router.openSetting(SettingLink.appearanceModals),
              ),
            ),
            SettingAnchor(
              link: SettingLink.appearanceGlass,
              child: AppNavigationTile(
                title: l10n.appearanceThemeGlass,
                subtitle: l10n.glassLookSettingsMessage,
                icon: AppIcons.blur,
                onTap: () => router.openSetting(SettingLink.appearanceGlass),
              ),
            ),
            SettingAnchor(
              link: SettingLink.appearancePanel,
              child: AppNavigationTile(
                title: l10n.panelLookSettings,
                subtitle: l10n.panelLookSettingsMessage,
                icon: AppIcons.collapsePanelOf(Directionality.of(context)),
                onTap: () => router.openSetting(SettingLink.appearancePanel),
              ),
            ),
            SettingAnchor(
              link: SettingLink.appearanceSettingsTiles,
              child: AppNavigationTile(
                title: l10n.settingsTilesLook,
                icon: AppIcons.viewGrid,
                onTap: () =>
                    router.openSetting(SettingLink.appearanceSettingsTiles),
              ),
            ),
            const SettingAnchor(
              link: SettingLink.appearanceSwitches,
              child: _SwitchLook(),
            ),
            const SettingAnchor(
              link: SettingLink.appearanceFields,
              child: _FieldStyles(),
            ),
          ],
        ),
      ),
    );
  }
}

/// The mode and the gallery are one block: the gallery is what the mode
/// switches between.
class _Themes extends StatelessWidget {
  const _Themes();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingAnchor(
          link: SettingLink.appearanceTheme,
          child: AppSection(
            label: l10n.appearanceTheme,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppListTile(
                title: l10n.appearanceThemeMode,
                icon: AppIcons.appearance,
                trailing: const _ThemeModeToggle(),
              ),
            ),
          ),
        ),
        SizedBox(height: context.spacing.lg),
        const SettingAnchor(
          link: SettingLink.appearanceThemes,
          child: ThemeGallery(),
        ),
      ],
    );
  }
}

/// The presets first and the dials behind «Own»: most people pick a colour,
/// and the dials open on their own for one no preset is.
class _Accent extends ConsumerStatefulWidget {
  const _Accent();

  @override
  ConsumerState<_Accent> createState() => _AccentState();
}

class _AccentState extends ConsumerState<_Accent> with AccentPreview {
  bool _own = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final accentSlot = slotAccentControllerProvider(
      Theme.of(context).brightness,
    );
    final accent = ref.watch(accentSlot);
    final preset = AccentPreset.values.any(
      (preset) => preset.settings.resembles(accent),
    );
    final dials = _own || !preset;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingAnchor(
            link: SettingLink.appearancePresets,
            child: _AccentPresets(
              selected: accent,
              own: dials,
              onOwn: () => setState(() => _own = !_own),
              onPreset: () => setState(() => _own = false),
            ),
          ),
          if (dials) ...[
            SizedBox(height: spacing.lg),
            AppSliderLabel(
              title: l10n.appearanceHue,
              value: l10n.appearanceHueValue(accent.hue.round()),
            ),
            AccentHueSlider(
              hue: accent.hue,
              semanticLabel: l10n.appearanceHue,
              onChanged: (hue) => previewAccent(
                ref.read(accentSlot.notifier),
                accent.copyWith(hue: hue),
              ),
              onCommitted: (_) => keepAccent(),
            ),
            SizedBox(height: spacing.lg),
            AppSliderLabel(
              title: l10n.appearanceSaturation,
              value: l10n.appearanceSaturationValue(
                (accent.saturation * 100).round(),
              ),
            ),
            AccentSaturationSlider(
              hue: accent.hue,
              saturation: accent.saturation,
              semanticLabel: l10n.appearanceSaturation,
              onChanged: (saturation) => previewAccent(
                ref.read(accentSlot.notifier),
                accent.copyWith(saturation: saturation),
              ),
              onCommitted: (_) => keepAccent(),
            ),
            SizedBox(height: spacing.xl),
            AccentHexField(onPick: () => showAccentPicker(context)),
          ],
        ],
      ),
    );
  }
}

/// The new mode spreads from the icon that chose it.
class _ThemeModeToggle extends ConsumerWidget {
  const _ThemeModeToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppIconSegmented<ThemeMode>(
      value: ref.watch(themeModeControllerProvider),
      onSelected: (mode, segment) => ThemeRevealHost.run(
        segment,
        () => unawaited(
          ref.read(themeModeControllerProvider.notifier).select(mode),
        ),
      ),
      segments: [
        AppIconSegment(
          value: ThemeMode.system,
          icon: AppIcons.themeSystem,
          label: l10n.appearanceThemeSystem,
        ),
        AppIconSegment(
          value: ThemeMode.light,
          icon: AppIcons.themeLight,
          label: l10n.appearanceThemeLight,
        ),
        AppIconSegment(
          value: ThemeMode.dark,
          icon: AppIcons.themeDark,
          label: l10n.appearanceThemeDark,
        ),
      ],
    );
  }
}

class _FontSettings extends ConsumerStatefulWidget {
  const _FontSettings();

  @override
  ConsumerState<_FontSettings> createState() => _FontSettingsState();
}

class _FontSettingsState extends ConsumerState<_FontSettings> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final font = ref.watch(customFontControllerProvider).value;

    return AppSection(
      label: l10n.appearanceFont,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppStageWell.picture(
              picture: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    font?.name ?? appFontFamily,
                    style: context.typography.label.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                  SizedBox(height: context.spacing.sm),
                  // Tabular digits, as the session timer draws them.
                  Text(
                    l10n.appearanceFontSample,
                    style: context.typography.body.copyWith(
                      color: context.colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '00:14:22  1 234 567 890',
                    style: context.typography.title.copyWith(
                      color: context.colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: context.spacing.md),
            Wrap(
              spacing: context.spacing.sm,
              runSpacing: context.spacing.sm,
              children: [
                AppButton(
                  label: l10n.appearanceFontChoose,
                  icon: AppIcons.file,
                  variant: AppButtonVariant.tonal,
                  loading: _busy,
                  onPressed: _busy ? null : _choose,
                ),
                if (font != null)
                  AppButton(
                    label: l10n.appearanceFontReset,
                    variant: AppButtonVariant.text,
                    onPressed: _busy
                        ? null
                        : () => ref
                              .read(customFontControllerProvider.notifier)
                              .clear(),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _choose() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final picked = await ref
        .read(fileExchangeProvider)
        .readFile(extensions: const ['ttf', 'otf', 'ttc']);
    final result = switch (picked) {
      Success(value: final Uint8List bytes) =>
        await ref.read(customFontControllerProvider.notifier).use(bytes),
      Success() => const Result<void>.success(null),
      Failure(:final failure) => Result<void>.failure(failure),
    };
    if (!mounted) return;
    setState(() => _busy = false);
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _WallpaperSettings extends ConsumerStatefulWidget {
  const _WallpaperSettings();

  @override
  ConsumerState<_WallpaperSettings> createState() => _WallpaperSettingsState();
}

class _WallpaperSettingsState extends ConsumerState<_WallpaperSettings> {
  bool _busy = false;
  bool _advanced = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final kind = ref.watch(wallpaperKindControllerProvider);
    final stored = ref.watch(shownWallpaperProvider) != null;
    final tuned = switch (kind) {
      WallpaperKind.picture => stored,
      WallpaperKind.blobs || WallpaperKind.haze => true,
      WallpaperKind.none => false,
    };

    return AppSection(
      label: l10n.appearanceWallpaper,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppChoiceList<WallpaperKind>(
              choices: [
                AppChoice(
                  value: WallpaperKind.none,
                  title: l10n.appearanceWallpaperNone,
                  icon: AppIcons.close,
                ),
                AppChoice(
                  value: WallpaperKind.picture,
                  title: l10n.appearanceWallpaperPicture,
                  icon: AppIcons.picture,
                ),
                AppChoice(
                  value: WallpaperKind.blobs,
                  title: l10n.appearanceWallpaperBlobs,
                  icon: AppIcons.blur,
                ),
                AppChoice(
                  value: WallpaperKind.haze,
                  title: l10n.appearanceWallpaperHaze,
                  icon: AppIcons.iconCloud,
                ),
              ],
              value: kind,
              onChanged: (chosen) => unawaited(_pick(chosen)),
            ),
            AppReveal(
              child: kind == WallpaperKind.picture
                  ? Padding(
                      padding: EdgeInsets.all(spacing.lg),
                      child: Wrap(
                        spacing: spacing.sm,
                        runSpacing: spacing.sm,
                        children: [
                          AppButton(
                            label: l10n.appearanceWallpaperChoose,
                            icon: AppIcons.picture,
                            variant: AppButtonVariant.tonal,
                            loading: _busy,
                            onPressed: _busy ? null : _choose,
                          ),
                          if (stored)
                            AppButton(
                              label: l10n.appearanceWallpaperFrame,
                              variant: AppButtonVariant.text,
                              onPressed: _busy ? null : _frame,
                            ),
                          if (stored)
                            AppButton(
                              label: l10n.commonDelete,
                              variant: AppButtonVariant.text,
                              onPressed: _busy ? null : _delete,
                            ),
                        ],
                      ),
                    )
                  : null,
            ),
            AppReveal(
              child: tuned
                  ? AppFoldStrip(
                      label: l10n.commonAdvanced,
                      caption: l10n.commonAdvanced,
                      expanded: _advanced,
                      onToggle: () => setState(() => _advanced = !_advanced),
                      child: Padding(
                        padding: EdgeInsets.only(top: spacing.sm),
                        child: _WallpaperOptions(kind: kind),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  /// A picture asked for before one is stored is chosen at once.
  Future<void> _pick(WallpaperKind kind) async {
    await ref.read(wallpaperKindControllerProvider.notifier).select(kind);
    if (kind != WallpaperKind.picture || !mounted) return;
    // A picture hidden since the start is not read yet.
    final stored = await ref.read(wallpaperControllerProvider.future);
    if (stored != null || !mounted) return;
    if (ref.read(wallpaperKindControllerProvider) == kind) await _choose();
  }

  /// The picture stays in memory for as long as the toast offers it back.
  void _delete() {
    final picture = ref.read(wallpaperControllerProvider).value;
    if (picture == null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final wallpaper = ref.read(wallpaperControllerProvider.notifier);
    final focus = ref.read(wallpaperFocusControllerProvider);
    final cleared = wallpaper.clear();
    toasts.undoable(
      l10n.appearanceWallpaperRemoved,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(() async {
        // The file is deleted last, and a quick undo must not lose to it.
        await cleared;
        final result = await wallpaper.use(picture, focus: focus);
        if (result case Failure(:final failure)) toasts.failure(failure, l10n);
      }()),
    );
  }

  Future<void> _choose() => _busyWith(() async {
    switch (await ref.read(fileExchangeProvider).readImageFile()) {
      case Success(value: final Uint8List picked):
        return _framed(
          picked,
          WallpaperFocus.centre,
          (wallpaper, image, framing) => wallpaper.useImage(
            image,
            quarterTurns: framing.quarterTurns,
            focus: framing.focus,
          ),
        );
      case Success():
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  });

  Future<void> _frame() => _busyWith(() async {
    final current = ref.read(wallpaperControllerProvider).value;
    if (current == null) return const Result.success(null);
    return _framed(
      current,
      ref.read(wallpaperFocusControllerProvider),
      (wallpaper, image, framing) => wallpaper.reframe(
        image,
        quarterTurns: framing.quarterTurns,
        focus: framing.focus,
      ),
    );
  });

  /// Hands [keep] the framing with the pixels it was made on. A failure when no
  /// picture decodes from [picture], nothing is kept when the dialog is
  /// dismissed.
  Future<Result<void>> _framed(
    Uint8List picture,
    WallpaperFocus focus,
    Future<Result<void>> Function(
      WallpaperController wallpaper,
      ui.Image image,
      WallpaperFraming framing,
    )
    keep,
  ) async {
    final image = await decodeWallpaper(picture);
    if (image == null) {
      return const Result.failure(FileFailure(FileFailureReason.notAPicture));
    }
    try {
      if (!mounted) return const Result.success(null);
      final wallpaper = ref.read(wallpaperControllerProvider.notifier);
      final framing = await showWallpaperFrameDialog(
        context,
        image.clone(),
        focus: focus,
      );
      if (framing == null) return const Result.success(null);
      return await keep(wallpaper, image, framing);
    } finally {
      image.dispose();
    }
  }

  Future<void> _busyWith(Future<Result<void>> Function() action) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final result = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

/// What the chosen kind is tuned with beyond the choice itself.
class _WallpaperOptions extends ConsumerWidget {
  const _WallpaperOptions({required this.kind});

  final WallpaperKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kind == WallpaperKind.blobs) const _BlobSettings(haze: false),
        if (kind == WallpaperKind.haze) const _BlobSettings(haze: true),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
          child: const _FadeSlider(),
        ),
        if (kind == WallpaperKind.picture)
          AppSwitchTile(
            title: l10n.appearanceWallpaperBlur,
            icon: AppIcons.blur,
            value: ref.watch(wallpaperBlurControllerProvider),
            onChanged: (blurred) => ref
                .read(wallpaperBlurControllerProvider.notifier)
                .select(blurred),
          ),
      ],
    );
  }
}

class _BlobSettings extends ConsumerWidget {
  const _BlobSettings({required this.haze});

  final bool haze;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppChoiceTiles<BlobTone>(
          choices: [
            AppChoice(
              value: BlobTone.accent,
              title: l10n.appearanceBlobToneAccent,
            ),
            AppChoice(
              value: BlobTone.shades,
              title: l10n.appearanceBlobToneShades,
              description: l10n.appearanceBlobToneShadesCaption,
            ),
          ],
          value: ref.watch(blobToneControllerProvider),
          onChanged: (tone) => unawaited(
            ref.read(blobToneControllerProvider.notifier).select(tone),
          ),
        ),
        if (haze) const _HazeSettings(),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.lg),
          child: const _PatternSlider(),
        ),
        if (!haze)
          AppSwitchTile(
            title: l10n.appearanceBlobsMoving,
            value: ref.watch(blobsMovingControllerProvider),
            onChanged: (moving) => unawaited(
              ref.read(blobsMovingControllerProvider.notifier).select(moving),
            ),
          ),
      ],
    );
  }
}

/// A preset sets the four sliders, and moving one makes the haze one's own.
/// A slider shows on the haze while held and is written when let go.
class _HazeSettings extends ConsumerWidget {
  const _HazeSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(hazeLookControllerProvider);
    final controller = ref.read(hazeLookControllerProvider.notifier);

    Widget slider(
      String title,
      double value,
      HazeLook Function(double value) change,
    ) {
      String valueOf(double share) =>
          l10n.hazeSliderValue((share * 100).round());
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSliderLabel(title: title, value: valueOf(value)),
          Semantics(
            label: title,
            child: Slider(
              value: value,
              label: valueOf(value),
              semanticFormatterCallback: valueOf,
              onChanged: (chosen) => controller.preview(change(chosen)),
              onChangeEnd: (_) => unawaited(controller.keep()),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppChoiceList<HazePreset>(
          choices: [
            AppChoice(value: HazePreset.live, title: l10n.hazePresetLive),
            AppChoice(value: HazePreset.vivid, title: l10n.hazePresetVivid),
            AppChoice(value: HazePreset.pulse, title: l10n.hazePresetPulse),
            AppChoice(
              value: HazePreset.own,
              title: l10n.hazePresetOwn,
              caption: l10n.hazePresetOwnCaption,
            ),
          ],
          value: look.preset,
          onChanged: (preset) => unawaited(controller.usePreset(preset)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              slider(
                l10n.hazeSpeed,
                look.speed,
                (value) => look.copyWith(speed: value),
              ),
              slider(
                l10n.hazeSwirl,
                look.swirl,
                (value) => look.copyWith(swirl: value),
              ),
              slider(
                l10n.hazeVividness,
                look.vividness,
                (value) => look.copyWith(vividness: value),
              ),
              slider(
                l10n.hazePulse,
                look.pulse,
                (value) => look.copyWith(pulse: value),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Each step is a layout of its own, written as it moves.
class _PatternSlider extends ConsumerWidget {
  const _PatternSlider();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final title = l10n.appearanceBlobPattern;
    final pattern = ref.watch(blobPatternControllerProvider);
    String valueOf(int number) =>
        l10n.appearanceBlobPatternValue(number, BlobPatternController.last);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSliderLabel(title: title, value: valueOf(pattern)),
        Semantics(
          label: title,
          child: Slider(
            value: pattern.toDouble(),
            min: BlobPatternController.first.toDouble(),
            max: BlobPatternController.last.toDouble(),
            divisions: BlobPatternController.last - BlobPatternController.first,
            label: valueOf(pattern),
            semanticFormatterCallback: (chosen) => valueOf(chosen.round()),
            onChanged: (chosen) => unawaited(
              ref
                  .read(blobPatternControllerProvider.notifier)
                  .select(chosen.round()),
            ),
          ),
        ),
      ],
    );
  }
}

/// Whole percent, as the offset sliders: the slider hands back what it was
/// given only for integers.
class _FadeSlider extends ConsumerWidget {
  const _FadeSlider();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final title = l10n.appearanceWallpaperFade;
    final percent = ref.watch(wallpaperFadeControllerProvider);
    final value = l10n.appearanceWallpaperFadeValue(percent);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSliderLabel(title: title, value: value),
        Semantics(
          label: title,
          child: Slider(
            value: percent.toDouble(),
            min: WallpaperFadeController.minimum.toDouble(),
            max: WallpaperFadeController.maximum.toDouble(),
            divisions:
                WallpaperFadeController.maximum -
                WallpaperFadeController.minimum,
            label: value,
            semanticFormatterCallback: (chosen) =>
                l10n.appearanceWallpaperFadeValue(chosen.round()),
            onChanged: (chosen) => ref
                .read(wallpaperFadeControllerProvider.notifier)
                .select(chosen.round()),
          ),
        ),
      ],
    );
  }
}

/// Nothing where there is no widget. The value is written when the thumb is
/// let go: each write repaints every widget on the home screen.
class _HomeWidgetSettings extends ConsumerStatefulWidget {
  const _HomeWidgetSettings();

  @override
  ConsumerState<_HomeWidgetSettings> createState() =>
      _HomeWidgetSettingsState();
}

class _HomeWidgetSettingsState extends ConsumerState<_HomeWidgetSettings> {
  int? _dragged;

  @override
  Widget build(BuildContext context) {
    final stored = ref.watch(widgetTransparencyControllerProvider).value;
    if (stored == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final title = l10n.appearanceWidgetTransparency;
    final percent = _dragged ?? stored;
    final value = l10n.appearanceWidgetTransparencyValue(percent);
    const step = WidgetTransparencyController.step;
    const maximum = WidgetTransparencyController.maximum;

    return AppSection(
      label: l10n.appearanceHomeWidget,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSliderLabel(title: title, value: value),
            Semantics(
              label: title,
              child: Slider(
                value: percent.toDouble(),
                max: maximum.toDouble(),
                divisions: maximum ~/ step,
                label: value,
                semanticFormatterCallback: (chosen) =>
                    l10n.appearanceWidgetTransparencyValue(chosen.round()),
                onChanged: (chosen) =>
                    setState(() => _dragged = chosen.round()),
                onChangeEnd: (chosen) async {
                  await ref
                      .read(widgetTransparencyControllerProvider.notifier)
                      .select(chosen.round());
                  if (mounted) setState(() => _dragged = null);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeFeaturesSettings extends ConsumerWidget {
  const _HomeFeaturesSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.appearanceHomeFeatures,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppSwitchTile(
          title: l10n.appearanceHomeFeaturesShow,
          subtitle: l10n.appearanceHomeFeaturesMessage,
          icon: AppIcons.homeScreen,
          value: ref.watch(homeFeaturesShownControllerProvider),
          onChanged: (shown) => ref
              .read(homeFeaturesShownControllerProvider.notifier)
              .set(shown: shown),
        ),
      ),
    );
  }
}

class _InterfaceScaleSettings extends ConsumerWidget {
  const _InterfaceScaleSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.appearanceInterfaceScale,
      child: AppCard(
        child: AppSegmented<int>(
          segments: [
            for (final percent in InterfaceScaleController.steps)
              AppSegment(
                value: percent,
                label: l10n.appearanceInterfaceScaleValue(percent),
              ),
          ],
          value: ref.watch(interfaceScaleControllerProvider),
          onChanged: (percent) => ref
              .read(interfaceScaleControllerProvider.notifier)
              .select(percent),
        ),
      ),
    );
  }
}

class _WindowButtonsSettings extends ConsumerWidget {
  const _WindowButtonsSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.appearanceWindowButtons,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppChoiceTiles<WindowButtonsPlacement>(
              flush: true,
              choices: [
                AppChoice(
                  value: WindowButtonsPlacement.left,
                  title: l10n.appearanceWindowButtonsLeft,
                ),
                AppChoice(
                  value: WindowButtonsPlacement.right,
                  title: l10n.appearanceWindowButtonsRight,
                ),
              ],
              value: ref.watch(windowButtonsPlacementControllerProvider),
              onChanged: (placement) => ref
                  .read(windowButtonsPlacementControllerProvider.notifier)
                  .select(placement),
            ),
            SizedBox(height: context.spacing.sm),
            AppChoiceTiles<WindowButtonsStyle>(
              flush: true,
              choices: [
                AppChoice(
                  value: WindowButtonsStyle.dots,
                  title: l10n.appearanceWindowButtonsDots,
                ),
                AppChoice(
                  value: WindowButtonsStyle.icons,
                  title: l10n.appearanceWindowButtonsIcons,
                ),
              ],
              value: ref.watch(windowButtonsStyleControllerProvider),
              onChanged: (style) => ref
                  .read(windowButtonsStyleControllerProvider.notifier)
                  .select(style),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccentPresets extends ConsumerWidget {
  const _AccentPresets({
    required this.selected,
    required this.own,
    required this.onOwn,
    required this.onPreset,
  });

  final AccentSettings selected;

  /// The dials are open, so the «Own» circle reads as chosen.
  final bool own;
  final VoidCallback onOwn;
  final VoidCallback onPreset;

  /// The drawn circle, pressed through a [kMinInteractiveDimension] box.
  static const double _size = 40;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;

    String labelFor(AccentPreset preset) => switch (preset) {
      AccentPreset.neutral => l10n.appearancePresetNeutral,
      AccentPreset.blue => l10n.appearancePresetBlue,
      AccentPreset.violet => l10n.appearancePresetViolet,
      AccentPreset.green => l10n.appearancePresetGreen,
      AccentPreset.orange => l10n.appearancePresetOrange,
      AccentPreset.pink => l10n.appearancePresetPink,
    };

    final gap = context.spacing.md - (kMinInteractiveDimension - _size);

    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          for (final (index, preset) in _fitting(
            constraints.maxWidth,
            gap,
          ).indexed) ...[
            if (index > 0) SizedBox(width: gap),
            Tooltip(
              message: labelFor(preset),
              child: Builder(
                builder: (circle) => Semantics(
                  button: true,
                  selected: preset.settings.resembles(selected),
                  label: labelFor(preset),
                  child: GestureDetector(
                    onTap: () => ThemeRevealHost.run(circle, () {
                      onPreset();
                      unawaited(
                        ref
                            .read(
                              slotAccentControllerProvider(
                                Theme.of(context).brightness,
                              ).notifier,
                            )
                            .select(preset.settings),
                      );
                    }),
                    child: SizedBox.square(
                      dimension: kMinInteractiveDimension,
                      child: Center(
                        child: Container(
                          width: _size,
                          height: _size,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accentFill(preset.settings, colors),
                            border: !own && preset.settings.resembles(selected)
                                ? Border.all(
                                    color: colors.textPrimary,
                                    width: 3,
                                  )
                                : null,
                          ),
                          child: !own && preset.settings.resembles(selected)
                              ? Icon(
                                  AppIcons.check,
                                  size: AppIconSize.md,
                                  color: accentForeground(
                                    accentFill(preset.settings, colors),
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          SizedBox(width: gap),
          Tooltip(
            message: l10n.appearanceAccentOwn,
            child: Semantics(
              button: true,
              selected: own,
              label: l10n.appearanceAccentOwn,
              child: GestureDetector(
                onTap: onOwn,
                child: SizedBox.square(
                  dimension: kMinInteractiveDimension,
                  child: Center(
                    child: Container(
                      width: _size,
                      height: _size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const SweepGradient(
                          colors: [
                            Color(0xFFE53935),
                            Color(0xFFFDD835),
                            Color(0xFF43A047),
                            Color(0xFF1E88E5),
                            Color(0xFF8E24AA),
                            Color(0xFFE53935),
                          ],
                        ),
                        border: own
                            ? Border.all(color: colors.textPrimary, width: 3)
                            : null,
                      ),
                      child: Icon(
                        AppIcons.customPalette,
                        size: AppIconSize.md,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One row, never two: the presets past the width give way from the end,
  /// but neutral and «Own» stay, and so does the chosen one, in the last place.
  List<AccentPreset> _fitting(double width, double gap) {
    final room = ((width + gap) / (kMinInteractiveDimension + gap)).floor() - 1;
    final presets = AccentPreset.values;
    if (room >= presets.length) return presets;
    final shown = presets.take(math.max(1, room)).toList();
    final chosen = presets.where(
      (preset) => preset.settings.resembles(selected),
    );
    if (!own &&
        shown.length > 1 &&
        chosen.isNotEmpty &&
        !shown.contains(chosen.first)) {
      shown.last = chosen.first;
    }
    return shown;
  }
}

class AppearancePreview extends StatelessWidget {
  const AppearancePreview({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final l10n = AppLocalizations.of(context);

    return AppCard(
      raised: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.accentText,
                ),
              ),
              SizedBox(width: spacing.sm),
              Text(
                l10n.homeStateConnected,
                style: context.typography.body.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.lg),
          Wrap(
            spacing: spacing.md,
            runSpacing: spacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: spacing.xl,
                  vertical: spacing.md,
                ),
                decoration: BoxDecoration(
                  color: colors.accent,
                  borderRadius: context.radii.mdAll,
                ),
                child: Text(
                  l10n.homeConnect,
                  style: context.typography.label.copyWith(
                    color: colors.onAccent,
                  ),
                ),
              ),
              Text(
                l10n.appearancePreview,
                style: context.typography.label.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Names the skin worn, so the row says what the screen behind it holds.
class _SwitchLook extends ConsumerWidget {
  const _SwitchLook();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppNavigationTile(
      title: l10n.appearanceSwitches,
      subtitle: switchSkinName(
        ref.watch(switchStyleControllerProvider.select((style) => style.skin)),
        l10n,
      ),
      icon: AppIcons.appearance,
      onTap: () =>
          GoRouter.of(context).openSetting(SettingLink.appearanceSwitches),
    );
  }
}

String _fieldStyleName(FieldStyle style, AppLocalizations l10n) =>
    switch (style) {
      FieldStyle.classic => l10n.fieldStyleClassic,
      FieldStyle.well => l10n.fieldStyleWell,
      FieldStyle.plate => l10n.fieldStylePlate,
      FieldStyle.row => l10n.fieldStyleRow,
    };

class _FieldStyles extends ConsumerWidget {
  const _FieldStyles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      icon: AppIcons.textFields,
      title: l10n.appearanceFields,
      subtitle: _fieldStyleName(ref.watch(fieldStyleControllerProvider), l10n),
      onTap: () => unawaited(
        showAppSheet<void>(
          context: context,
          title: l10n.appearanceFields,
          icon: AppIcons.textFields,
          builder: (context) => const _FieldStyleSheet(),
        ),
      ),
    );
  }
}

class _FieldStyleSheet extends ConsumerWidget {
  const _FieldStyleSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: context.spacing.lg,
      children: [
        AppChoiceList<FieldStyle>(
          choices: [
            for (final style in FieldStyle.values)
              AppChoice(value: style, title: _fieldStyleName(style, l10n)),
          ],
          value: ref.watch(fieldStyleControllerProvider),
          onChanged: (style) => unawaited(
            ref.read(fieldStyleControllerProvider.notifier).set(style),
          ),
        ),
        AppTextField(header: l10n.modalSampleField, hint: l10n.appTitle),
      ],
    );
  }
}
