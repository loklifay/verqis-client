import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme/accent.dart';
import '../../app/theme/app_themes.dart';
import '../../app/theme/glass_providers.dart';
import '../../app/theme/photo_themes.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/share/share_providers.dart';
import '../../data/wallpaper/photo_sample.dart';
import '../../domain/settings/glass_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/theme_reveal.dart';
import 'wallpaper_frame_dialog.dart';

/// The built-in themes, one group per brightness, each the choice for its
/// slot, one's own below them, each worn in the slot of its brightness.
class ThemeGallery extends ConsumerWidget {
  const ThemeGallery({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final custom = ref.watch(customThemesControllerProvider);
    final accent = ref.watch(accentControllerProvider);
    final glass = ref.watch(glassLookControllerProvider);

    Widget group(String title, List<Widget> cards) => AppSection(
      label: title,
      child: Wrap(spacing: spacing.md, runSpacing: spacing.md, children: cards),
    );

    List<Widget> builtIn(Brightness slot) {
      final chosen = ref.watch(themeSlotControllerProvider(slot));
      return [
        for (final theme in BuiltInTheme.values)
          if (theme.brightness == slot)
            _ThemeCard(
              name: _builtInThemeName(l10n, theme),
              palette: builtInPalette(theme, accent),
              glass: theme.glass ? glass : null,
              selected:
                  !custom.any(
                    (own) => own.id == chosen && own.brightness == slot,
                  ) &&
                  _resolvedBuiltIn(slot, chosen) == theme,
              onSelect: (origin) => _choose(origin, ref, slot, theme.name),
              entries: [
                AppMenuItem(
                  label: l10n.appearanceThemeDuplicate,
                  icon: AppIcons.copy,
                  onSelected: () => unawaited(
                    _addAndEdit(
                      context,
                      ref,
                      name: l10n.appearanceThemeCopyName(
                        _builtInThemeName(l10n, theme),
                      ),
                      colors: builtInPalette(theme, accent),
                      glass: theme.glass ? glass : null,
                    ),
                  ),
                ),
              ],
            ),
      ];
    }

    final create = _createEntries(context, ref);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        group(l10n.appearanceThemesLight, builtIn(Brightness.light)),
        SizedBox(height: spacing.lg),
        group(l10n.appearanceThemesDark, builtIn(Brightness.dark)),
        SizedBox(height: spacing.lg),
        if (custom.isEmpty)
          group(l10n.appearanceThemesOwn, [_NewThemeStrip(entries: create)])
        else
          group(l10n.appearanceThemesOwn, [
            for (final theme in custom)
              _ThemeCard(
                name: _customThemeName(l10n, theme),
                palette: theme.colors,
                glass: theme.glass,
                brightness: theme.brightness,
                selected:
                    theme.id ==
                    ref.watch(themeSlotControllerProvider(theme.brightness)),
                onSelect: (origin) =>
                    _choose(origin, ref, theme.brightness, theme.id),
                entries: _customEntries(context, ref, theme),
              ),
            _NewThemeCard(entries: create),
          ]),
      ],
    );
  }

  /// Every theme there is can be the base, the copy starts in its colours.
  static List<AppMenuEntry> _createEntries(
    BuildContext context,
    WidgetRef ref,
  ) {
    final l10n = AppLocalizations.of(context);
    final accent = ref.watch(accentControllerProvider);
    final glass = ref.watch(glassLookControllerProvider);
    AppMenuItem basedOn(
      String name,
      AppColors colors,
      Brightness brightness,
      GlassLook? look,
    ) => AppMenuItem(
      label: l10n.appearanceThemeBasedOn(name),
      icon: brightness == Brightness.light
          ? AppIcons.themeLight
          : AppIcons.themeDark,
      onSelected: () => unawaited(
        _addAndEdit(
          context,
          ref,
          name: l10n.appearanceThemeCopyName(name),
          colors: colors,
          glass: look,
        ),
      ),
    );
    return [
      for (final theme in BuiltInTheme.values)
        basedOn(
          _builtInThemeName(l10n, theme),
          builtInPalette(theme, accent),
          theme.brightness,
          theme.glass ? glass : null,
        ),
      for (final theme in ref.watch(customThemesControllerProvider))
        basedOn(
          _customThemeName(l10n, theme),
          theme.colors,
          theme.brightness,
          theme.glass,
        ),
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.appearanceThemeFromFile,
        icon: AppIcons.file,
        onSelected: () => unawaited(_importFromFile(context, ref)),
      ),
      AppMenuItem(
        label: l10n.appearanceThemeFromClipboard,
        icon: AppIcons.paste,
        onSelected: () => unawaited(_importFromClipboard(context, ref)),
      ),
      AppMenuItem(
        label: l10n.appearanceThemeFromPhoto,
        icon: AppIcons.picture,
        onSelected: () => unawaited(_createFromPhoto(context, ref)),
      ),
    ];
  }

  static void _choose(
    BuildContext origin,
    WidgetRef ref,
    Brightness slot,
    String id,
  ) => ThemeRevealHost.run(
    origin,
    () => unawaited(
      ref.read(themeSlotControllerProvider(slot).notifier).select(id),
    ),
  );

  static List<AppMenuEntry> _customEntries(
    BuildContext context,
    WidgetRef ref,
    CustomTheme theme,
  ) {
    final l10n = AppLocalizations.of(context);
    return [
      AppMenuItem(
        label: l10n.appearanceThemeEdit,
        icon: AppIcons.rename,
        onSelected: () => unawaited(_openEditor(context, theme.id)),
      ),
      AppMenuItem(
        label: l10n.appearanceThemeDuplicate,
        icon: AppIcons.copy,
        onSelected: () => unawaited(
          _addAndEdit(
            context,
            ref,
            name: l10n.appearanceThemeCopyName(_customThemeName(l10n, theme)),
            colors: theme.colors,
            glass: theme.glass,
          ),
        ),
      ),
      AppMenuItem(
        label: l10n.commonSaveToFile,
        icon: AppIcons.exportConfig,
        onSelected: () => unawaited(
          saveTextAsFile(
            ref,
            l10n,
            fileName: _fileName(_customThemeName(l10n, theme)),
            text: encodeThemeFile(theme),
          ),
        ),
      ),
      AppMenuItem(
        label: l10n.commonCopy,
        icon: AppIcons.copy,
        onSelected: () =>
            unawaited(copyText(ref, l10n, encodeThemeFile(theme))),
      ),
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.commonDelete,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => unawaited(_delete(context, ref, theme)),
      ),
    ];
  }

  static Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CustomTheme theme,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final themes = ref.read(customThemesControllerProvider.notifier);
    final index = ref.read(customThemesControllerProvider).indexOf(theme);
    final wornBy = await themes.remove(theme.id);
    toasts.undoable(
      l10n.appearanceThemeDeleted,
      description: _customThemeName(l10n, theme),
      undoLabel: l10n.commonUndo,
      onUndo: () =>
          unawaited(themes.putBack(theme, index: index, wornBy: wornBy)),
    );
  }

  /// Characters no file system takes are dropped.
  static String _fileName(String name) {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '').trim();
    return '${safe.isEmpty ? 'theme' : safe}.$themeFileExtension';
  }
}

String _builtInThemeName(AppLocalizations l10n, BuiltInTheme theme) =>
    switch (theme) {
      BuiltInTheme.light => l10n.appearanceThemeLight,
      BuiltInTheme.dark => l10n.appearanceThemeDark,
      BuiltInTheme.black => l10n.appearanceThemeBlack,
      BuiltInTheme.glassLight => l10n.appearanceThemeGlassLight,
      BuiltInTheme.glassBlack => l10n.appearanceThemeGlassBlack,
    };

String _customThemeName(AppLocalizations l10n, CustomTheme theme) =>
    theme.name.isEmpty ? l10n.appearanceThemeDefaultName : theme.name;

/// The built-in a slot shows when it names no theme of its brightness.
BuiltInTheme _resolvedBuiltIn(Brightness slot, String chosen) =>
    BuiltInTheme.values.firstWhere(
      (theme) => theme.name == chosen && theme.brightness == slot,
      orElse: () => BuiltInTheme.fallbackFor(slot),
    );

/// Worn at once in its slot and opened in the editor.
Future<void> _addAndEdit(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required AppColors colors,
  required GlassLook? glass,
}) async {
  final theme = await _add(ref, name: name, colors: colors, glass: glass);
  if (!context.mounted) return;
  await _openEditor(context, theme.id);
}

Future<CustomTheme> _add(
  WidgetRef ref, {
  required String name,
  required AppColors colors,
  required GlassLook? glass,
  bool wear = true,
}) async {
  final themes = ref.read(customThemesControllerProvider.notifier);
  final theme = CustomTheme(
    id: themes.freshId(),
    name: freeThemeName([
      for (final own in ref.read(customThemesControllerProvider)) own.name,
    ], name),
    colors: colors,
    glass: glass,
  );
  await themes.save(theme);
  if (wear) {
    await ref
        .read(themeSlotControllerProvider(theme.brightness).notifier)
        .select(theme.id);
  }
  return theme;
}

/// The colour of a spot of a photo, as a light theme and a dark one. Neither
/// is worn, and the photo is read here and kept nowhere.
Future<void> _createFromPhoto(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final themes = ref.read(customThemesControllerProvider.notifier);
  final Uint8List picked;
  switch (await ref.read(fileExchangeProvider).readImageFile()) {
    case Success(value: final Uint8List photo):
      picked = photo;
    case Success():
      return;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return;
  }
  final image = await decodePhoto(picked);
  if (image == null) {
    toasts.failure(const FileFailure(FileFailureReason.notAPicture), l10n);
    return;
  }
  final Color? sample;
  try {
    if (!context.mounted) return;
    final framing = await showColorPointDialog(context, image.clone());
    if (framing == null) return;
    sample = await samplePhoto(
      image,
      framing.focus,
      quarterTurns: framing.quarterTurns,
    );
  } finally {
    image.dispose();
  }
  if (sample == null) {
    toasts.failure(const FileFailure(FileFailureReason.notAPicture), l10n);
    return;
  }
  final pair = photoThemes(sample);
  final light = await _add(
    ref,
    name: l10n.appearanceThemePhotoLight,
    colors: pair.light,
    glass: null,
    wear: false,
  );
  final dark = await _add(
    ref,
    name: l10n.appearanceThemePhotoDark,
    colors: pair.dark,
    glass: null,
    wear: false,
  );
  toasts.undoable(
    l10n.appearanceThemePairAdded,
    undoLabel: l10n.commonUndo,
    onUndo: () => unawaited(themes.removeAll({light.id, dark.id})),
  );
  if (!context.mounted) return;
  await _openEditor(context, light.id);
}

Future<void> _openEditor(BuildContext context, String id) =>
    context.push('${AppRoutes.themeEditor}?id=$id');

Future<void> _importFromFile(BuildContext context, WidgetRef ref) async {
  final text = await pickTextFile(
    ref,
    AppLocalizations.of(context),
    extensions: const [themeFileExtension, 'json'],
  );
  if (text == null || !context.mounted) return;
  await _import(context, ref, text);
}

Future<void> _importFromClipboard(BuildContext context, WidgetRef ref) async {
  final text = await pasteText(ref, AppLocalizations.of(context));
  if (text == null || !context.mounted) return;
  await _import(context, ref, text);
}

Future<void> _import(BuildContext context, WidgetRef ref, String text) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final decoded = decodeThemeFile(
    text,
    id: ref.read(customThemesControllerProvider.notifier).freshId(),
  );
  if (decoded == null) {
    toasts.error(l10n.appearanceThemeInvalid);
    return;
  }
  final legible = _legible(decoded.colors);
  final slot = ref.read(
    themeSlotControllerProvider(decoded.brightness).notifier,
  );
  final theme = await _add(
    ref,
    name: decoded.name.isEmpty ? l10n.appearanceThemeDefaultName : decoded.name,
    colors: decoded.colors,
    glass: decoded.glass,
    wear: legible,
  );
  if (!legible) {
    toasts.warning(
      l10n.appearanceThemeIllegible,
      description: _customThemeName(l10n, theme),
      actionLabel: l10n.commonApply,
      onAction: () => unawaited(slot.select(theme.id)),
    );
    return;
  }
  toasts.success(
    l10n.appearanceThemeAdded,
    description: _customThemeName(l10n, theme),
  );
}

/// Whether the main text can be made out, which the way back to another theme
/// needs. Far below what the editor asks of a theme.
bool _legible(AppColors colors) => [
  colors.background,
  colors.surface,
].every((ground) => contrastRatio(colors.textPrimary, ground) >= 3);

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.name,
    required this.palette,
    required this.selected,
    required this.onSelect,
    required this.entries,
    this.glass,
    this.brightness,
  });

  static const double width = 104;
  static const double _height = 72;

  final String name;
  final AppColors palette;
  final GlassLook? glass;
  final bool selected;

  /// Marked on one's own themes, whose group mixes both slots.
  final Brightness? brightness;

  /// With the card, for what spreads from it.
  final void Function(BuildContext origin) onSelect;

  final List<AppMenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final radii = context.radii;

    return Builder(
      builder: (card) => Semantics(
        button: true,
        selected: selected,
        label: name,
        child: AppMenuAnchor(
          entries: entries,
          onTap: () => onSelect(card),
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: _height,
                  padding: EdgeInsets.all(spacing.sm),
                  decoration: BoxDecoration(
                    color: palette.background,
                    borderRadius: radii.mdAll,
                    border: Border.all(
                      color: selected
                          ? colors.accentText
                          : colors.surfaceRaised,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: _Miniature(
                    palette: palette,
                    glass: glass,
                    selected: selected,
                    brightness: brightness,
                  ),
                ),
                SizedBox(height: spacing.xs),
                ExcludeSemantics(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: context.typography.label.copyWith(
                      color: selected
                          ? colors.textPrimary
                          : colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A glass one shows a ring through it.
class _Miniature extends StatelessWidget {
  const _Miniature({
    required this.palette,
    required this.glass,
    required this.selected,
    required this.brightness,
  });

  final AppColors palette;
  final GlassLook? glass;
  final bool selected;
  final Brightness? brightness;

  @override
  Widget build(BuildContext context) {
    final radii = context.radii;
    final spacing = context.spacing;

    Widget bar(Color color, double widthFactor) => FractionallySizedBox(
      widthFactor: widthFactor,
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        height: 5,
        decoration: BoxDecoration(color: color, borderRadius: radii.smAll),
      ),
    );

    final finish = glass?.finishOf(dark: palette.isDark);
    return Stack(
      children: [
        if (finish != null)
          PositionedDirectional(
            end: -spacing.sm,
            top: -spacing.sm,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: palette.accentText, width: 3),
              ),
            ),
          ),
        Container(
          padding: EdgeInsets.all(spacing.xs + 2),
          decoration: BoxDecoration(
            color: switch (finish) {
              final finish? => palette.surface.withValues(alpha: finish.tint),
              null => palette.surface,
            },
            borderRadius: radii.smAll,
            border: switch (finish) {
              final finish? when finish.edge > 0 => Border.all(
                color: palette.textPrimary.withValues(alpha: finish.edge / 2),
              ),
              _ => null,
            },
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              bar(palette.textPrimary, 0.7),
              SizedBox(height: spacing.xs),
              bar(palette.textSecondary, 0.45),
              const Spacer(),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  width: 28,
                  height: 10,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: radii.pillAll,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (brightness case final brightness?)
          PositionedDirectional(
            end: spacing.xs,
            top: spacing.xs,
            child: Icon(
              brightness == Brightness.light
                  ? AppIcons.themeLight
                  : AppIcons.themeDark,
              size: AppIconSize.sm,
              color: palette.textSecondary,
            ),
          ),
        if (selected)
          PositionedDirectional(
            end: spacing.xs,
            bottom: spacing.xs,
            child: Icon(
              AppIcons.check,
              size: AppIconSize.sm,
              color: palette.accentText,
            ),
          ),
      ],
    );
  }
}

/// The way to a theme of one's own, the size of the themes beside it.
class _NewThemeCard extends StatelessWidget {
  const _NewThemeCard({required this.entries});

  final List<AppMenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final label = AppLocalizations.of(context).appearanceThemeNew;

    return Semantics(
      button: true,
      label: label,
      child: AppMenuAnchor(
        entries: entries,
        opensOnTap: true,
        child: SizedBox(
          width: _ThemeCard.width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: _ThemeCard._height,
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: context.radii.mdAll,
                ),
                child: Icon(
                  AppIcons.create,
                  size: AppIconSize.md,
                  color: colors.textSecondary,
                ),
              ),
              SizedBox(height: spacing.xs),
              ExcludeSemantics(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: context.typography.label.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// While there is none of one's own: a line, not an empty card's height.
class _NewThemeStrip extends StatelessWidget {
  const _NewThemeStrip({required this.entries});

  final List<AppMenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = AppLocalizations.of(context).appearanceThemeNew;

    return Semantics(
      button: true,
      label: label,
      child: AppMenuAnchor(
        entries: entries,
        opensOnTap: true,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          width: double.infinity,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: context.radii.mdAll,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                AppIcons.create,
                size: AppIconSize.sm,
                color: colors.textSecondary,
              ),
              SizedBox(width: context.spacing.sm),
              ExcludeSemantics(
                child: Text(
                  label,
                  style: context.typography.label.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
