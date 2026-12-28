import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/app_themes.dart';
import '../../app/theme/custom_font_providers.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/color_picker_sheet.dart';
import '../../shared/widgets/message_kind.dart';
import 'appearance_screen.dart';
import 'glass_controls.dart';

/// Every change is kept as it is made, as on the other settings screens, but
/// the name once it is typed out. The app wears it at once when the theme is
/// the one in its slot.
class ThemeEditorScreen extends ConsumerStatefulWidget {
  const ThemeEditorScreen({required this.id, super.key});

  final String id;

  @override
  ConsumerState<ThemeEditorScreen> createState() => _ThemeEditorScreenState();
}

class _ThemeEditorScreenState extends ConsumerState<ThemeEditorScreen> {
  late final TextEditingController _name = TextEditingController(
    text: _theme?.name ?? '',
  );

  /// Read before [dispose], where a ref no longer answers.
  late final CustomThemesController _themes = ref.read(
    customThemesControllerProvider.notifier,
  );

  /// The glass while a slider is held, shown before it is kept.
  GlassLook? _draggedGlass;

  CustomTheme? get _theme {
    for (final theme in ref.read(customThemesControllerProvider)) {
      if (theme.id == widget.id) return theme;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _themes;
  }

  @override
  void dispose() {
    unawaited(_themes.keep());
    _name.dispose();
    super.dispose();
  }

  void _change(CustomTheme Function(CustomTheme theme) edit) {
    final theme = _theme;
    if (theme == null) return;
    unawaited(_themes.save(edit(theme)));
  }

  void _rename(String name) {
    final theme = _theme;
    if (theme == null) return;
    _themes.preview(
      theme.copyWith(
        name: name.trim().characters.take(CustomTheme.nameLimit).toString(),
      ),
    );
  }

  Future<bool> _keepName(String _) async {
    await _themes.keep();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final theme = ref
        .watch(customThemesControllerProvider)
        .where((theme) => theme.id == widget.id)
        .firstOrNull;

    if (theme == null) {
      return AppScreen(
        title: l10n.appearanceThemeEditor,
        child: AppEmptyState(
          icon: AppIcons.appearance,
          title: l10n.commonNothingFound,
        ),
      );
    }

    final fontFamily =
        ref.watch(customFontControllerProvider).value?.family ?? appFontFamily;

    return AppScreen(
      title: l10n.appearanceThemeEditor,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTextField(
                header: l10n.appearanceThemeName,
                hint: l10n.appearanceThemeDefaultName,
                controller: _name,
                textInputAction: TextInputAction.done,
                onChanged: _rename,
                onCommit: _keepName,
              ),
              _MovedBanner(theme: theme),
              SizedBox(height: spacing.lg),
              Theme(
                data: buildAppTheme(
                  palette: theme.colors,
                  fontFamily: fontFamily,
                  glass: _draggedGlass ?? theme.glass,
                  blurs: context.blurs,
                ),
                child: const _ThemePreview(),
              ),
            ],
          ),
          AppSection(
            label: l10n.appearanceThemeGlass,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: _GlassOptions(
                theme: theme,
                onChanged: (glass) =>
                    _change((theme) => theme.withGlass(glass)),
                onDragged: (glass) => setState(() => _draggedGlass = glass),
              ),
            ),
          ),
          AppReveal(
            child: switch (theme.glass) {
              final glass? => AppSection(
                label: l10n.glassEdges,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: GlassEdgesChoice(
                    value: glass.edges,
                    onChanged: (part, on) => _change(
                      (theme) => theme.withGlass(glass.withEdge(part, on: on)),
                    ),
                  ),
                ),
              ),
              null => null,
            },
          ),
          for (final group in ThemeRoleGroup.values)
            AppSection(
              label: _groupName(l10n, group),
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final role in ThemeRole.values)
                      if (role.group == group)
                        _RoleTile(
                          role: role,
                          colors: theme.colors,
                          onPicked: (color) => _change(
                            (theme) => theme.copyWith(
                              colors: role.apply(theme.colors, color),
                            ),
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

/// Glass switched on starts from the recipe the built-in Glass themes wear by
/// default. Each change of recipe starts its numbers afresh.
class _GlassOptions extends StatelessWidget {
  const _GlassOptions({
    required this.theme,
    required this.onChanged,
    required this.onDragged,
  });

  final CustomTheme theme;
  final ValueChanged<GlassLook?> onChanged;
  final ValueChanged<GlassLook?> onDragged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final glass = theme.glass;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSwitchTile(
          title: l10n.appearanceThemeGlass,
          value: glass != null,
          onChanged: (on) => onChanged(on ? const GlassLook() : null),
        ),
        AppReveal(
          child: switch (glass) {
            final glass? => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassRecipeChoice(
                  value: glass.recipe,
                  onChanged: (recipe) => onChanged(glass.withRecipe(recipe)),
                ),
                GlassTuning(
                  look: glass,
                  dark: theme.colors.isDark,
                  onDragged: onDragged,
                  onCommitted: onChanged,
                ),
              ],
            ),
            null => null,
          },
        ),
      ],
    );
  }
}

/// A slot keeps the id of a theme whose background crossed over, and wears
/// the built-in until the theme is put on where it now belongs or comes back.
class _MovedBanner extends ConsumerWidget {
  const _MovedBanner({required this.theme});

  final CustomTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = theme.brightness;
    final former = now == Brightness.dark ? Brightness.light : Brightness.dark;
    final left = ref.watch(themeSlotControllerProvider(former)) == theme.id;
    final worn = ref.watch(themeSlotControllerProvider(now)) == theme.id;
    if (!left || worn) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.lg),
      child: AppBanner(
        kind: AppMessageKind.info,
        message: switch (now) {
          Brightness.dark => l10n.appearanceThemeMovedDark,
          Brightness.light => l10n.appearanceThemeMovedLight,
        },
        action: AppButton(
          label: l10n.commonApply,
          variant: AppButtonVariant.tonal,
          onPressed: () => unawaited(
            ref
                .read(themeSlotControllerProvider(now).notifier)
                .select(theme.id),
          ),
        ),
      ),
    );
  }
}

String _groupName(AppLocalizations l10n, ThemeRoleGroup group) =>
    switch (group) {
      ThemeRoleGroup.backgrounds => l10n.appearanceThemeGroupBackgrounds,
      ThemeRoleGroup.text => l10n.appearanceThemeGroupText,
      ThemeRoleGroup.buttons => l10n.appearanceThemeGroupButtons,
      ThemeRoleGroup.states => l10n.appearanceThemeGroupStates,
    };

String _themeRoleName(AppLocalizations l10n, ThemeRole role) => switch (role) {
  ThemeRole.background => l10n.appearanceRoleBackground,
  ThemeRole.surface => l10n.appearanceRoleSurface,
  ThemeRole.surfaceRaised => l10n.appearanceRoleSurfaceRaised,
  ThemeRole.surfaceSunken => l10n.appearanceRoleSurfaceSunken,
  ThemeRole.textPrimary => l10n.appearanceRoleTextPrimary,
  ThemeRole.textSecondary => l10n.appearanceRoleTextSecondary,
  ThemeRole.textMuted => l10n.appearanceRoleTextMuted,
  ThemeRole.accent => l10n.appearanceRoleAccent,
  ThemeRole.onAccent => l10n.appearanceRoleOnAccent,
  ThemeRole.accentText => l10n.appearanceRoleAccentText,
  ThemeRole.danger => l10n.appearanceRoleDanger,
  ThemeRole.warning => l10n.appearanceRoleWarning,
  ThemeRole.success => l10n.appearanceRoleSuccess,
  ThemeRole.info => l10n.appearanceRoleInfo,
  ThemeRole.emphasis => l10n.appearanceRoleEmphasis,
};

class _RoleTile extends StatelessWidget {
  const _RoleTile({
    required this.role,
    required this.colors,
    required this.onPicked,
  });

  final ThemeRole role;
  final AppColors colors;
  final ValueChanged<Color> onPicked;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final color = role.of(colors);
    final hex = formatAccentHex(color);
    final weakest = role.weakestIn(colors);
    final readable = role.readableIn(colors);

    return AppListTile(
      title: _themeRoleName(l10n, role),
      subtitle: readable || weakest == null
          ? hex
          : '$hex · ${l10n.appearanceThemeLowContrastOn(_themeRoleName(l10n, weakest.against), weakest.ratio.toStringAsFixed(1))}',
      leading: Container(
        width: AppIconSize.lg,
        height: AppIconSize.lg,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: context.colors.textMuted),
        ),
      ),
      trailing: readable
          ? null
          : Icon(
              AppIcons.warning,
              size: AppIconSize.md,
              color: context.colors.warning,
            ),
      onTap: () => unawaited(
        showColorPicker(
          context: context,
          title: _themeRoleName(l10n, role),
          initial: color,
          onPicked: onPicked,
          noticeFor: (candidate) {
            final weakest = role.weakestAffectedIn(
              role.apply(colors, candidate),
            );
            if (weakest == null) return null;
            return l10n.appearanceThemeLowContrastOn(
              _themeRoleName(l10n, weakest.against),
              weakest.ratio.toStringAsFixed(1),
            );
          },
        ),
      ),
    );
  }
}

/// On the theme's own background, with its status colours under it.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return Container(
      padding: EdgeInsets.all(spacing.md),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: context.radii.lgAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppearancePreview(),
          SizedBox(height: spacing.md),
          ExcludeSemantics(
            child: Wrap(
              spacing: spacing.md,
              children: [
                Icon(
                  AppIcons.error,
                  size: AppIconSize.md,
                  color: colors.danger,
                ),
                Icon(
                  AppIcons.warning,
                  size: AppIconSize.md,
                  color: colors.warning,
                ),
                Icon(
                  AppIcons.success,
                  size: AppIconSize.md,
                  color: colors.success,
                ),
                Icon(AppIcons.info, size: AppIconSize.md, color: colors.info),
                Icon(
                  AppIcons.tip,
                  size: AppIconSize.md,
                  color: colors.emphasis,
                ),
                Text(
                  formatAccentHex(colors.accentText),
                  style: context.typography.mono.copyWith(
                    color: colors.accentText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
