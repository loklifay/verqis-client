import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/modal_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../../shared/widgets/breakpoints.dart';
import 'modal_look_providers.dart';

/// How dialogs and sheets look, seen on a dialog drawn in place and tried on
/// real ones.
class ModalLookScreen extends ConsumerWidget {
  const ModalLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(modalLookControllerProvider);
    final controller = ref.read(modalLookControllerProvider.notifier);

    return AppScreen(
      title: l10n.modalLookSettings,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppSection(label: l10n.serverListPreview, child: const _Preview()),
          AppSection(label: l10n.modalTry, child: const _Tries()),
          SettingAnchor(
            link: SettingLink.appearanceModalsSkin,
            child: AppSection(
              label: l10n.serverListSkin,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: _SkinChoice(
                  value: look.skin,
                  onChanged: (skin) => unawaited(controller.setSkin(skin)),
                ),
              ),
            ),
          ),
          AppSection(
            label: '${l10n.modalSkinOptions} · ${_skinName(look.skin, l10n)}',
            child: _SkinOptions(look: look),
          ),
          AppSection(
            label: l10n.modalButtons,
            child: _AnswerOptions(look: look),
          ),
          SettingAnchor(
            link: SettingLink.appearanceModalsCommon,
            child: AppSection(
              label: l10n.modalLookCommon,
              child: _CommonOptions(look: look),
            ),
          ),
        ],
      ),
    );
  }
}

String _skinName(ModalSkin skin, AppLocalizations l10n) => switch (skin) {
  ModalSkin.dock => l10n.modalSkinDock,
  ModalSkin.glass => l10n.modalSkinGlass,
  ModalSkin.row => l10n.modalSkinRow,
  ModalSkin.halo => l10n.modalSkinHalo,
};

class _SkinChoice extends StatelessWidget {
  const _SkinChoice({required this.value, required this.onChanged});

  final ModalSkin value;
  final ValueChanged<ModalSkin> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppChoiceList<ModalSkin>(
      choices: [
        AppChoice(
          value: ModalSkin.dock,
          title: l10n.modalSkinDock,
          caption: l10n.modalSkinDockCaption,
          icon: AppIcons.devicePhone,
        ),
        AppChoice(
          value: ModalSkin.glass,
          title: l10n.modalSkinGlass,
          caption: l10n.modalSkinGlassCaption,
          icon: AppIcons.blur,
        ),
        AppChoice(
          value: ModalSkin.row,
          title: l10n.modalSkinRow,
          caption: l10n.modalSkinRowCaption,
          icon: AppIcons.listCompact,
        ),
        AppChoice(
          value: ModalSkin.halo,
          title: l10n.modalSkinHalo,
          caption: l10n.modalSkinHaloCaption,
          icon: AppIcons.iconDay,
        ),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}

class _Named<T> extends StatelessWidget {
  const _Named({
    required this.label,
    required this.choices,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<AppChoice<T>> choices;
  final T value;

  /// Null where the choice does not apply to what else is chosen.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.all(spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: spacing.xs,
              bottom: spacing.sm,
            ),
            child: Text(
              label,
              style: context.typography.label.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
          if (choices.length > 3)
            AppChoiceList<T>(
              choices: choices,
              value: value,
              onChanged: onChanged,
            )
          else
            AppChoiceTiles<T>(
              flush: true,
              choices: choices,
              value: value,
              onChanged: onChanged,
            ),
        ],
      ),
    );
  }
}

List<AppChoice<T>> _levels<T>(
  AppLocalizations l10n,
  (T light, T normal, T strong) values,
) => [
  AppChoice(value: values.$1, title: l10n.modalLevelLight),
  AppChoice(value: values.$2, title: l10n.modalLevelNormal),
  AppChoice(value: values.$3, title: l10n.modalLevelStrong),
];

class _SkinOptions extends ConsumerWidget {
  const _SkinOptions({required this.look});

  final ModalLook look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(modalLookControllerProvider.notifier);

    // A wide window stands the dock at its side, where neither shape applies.
    final docksBelow = AppLayout.of(context) == AppLayout.compact;

    final children = switch (look.skin) {
      ModalSkin.dock => [
        AppSwitchTile(
          title: l10n.modalDockFullWidth,
          icon: AppIcons.devicePhone,
          value: look.dockFullWidth,
          onChanged: docksBelow
              ? (on) => unawaited(controller.setDockFullWidth(on))
              : null,
        ),
        AppSwitchTile(
          title: l10n.modalDockToBottom,
          icon: AppIcons.lower,
          value: look.dockToBottom,
          onChanged: docksBelow
              ? (on) => unawaited(controller.setDockToBottom(on))
              : null,
        ),
        AppSwitchTile(
          title: l10n.modalDockSubject,
          icon: AppIcons.rename,
          value: look.dockSubject,
          onChanged: (on) => unawaited(controller.setDockSubject(on)),
        ),
      ],
      ModalSkin.glass => [
        _Named<GlassBlur>(
          label: l10n.modalGlassBlur,
          choices: _levels(l10n, (
            GlassBlur.light,
            GlassBlur.medium,
            GlassBlur.strong,
          )),
          value: look.glassBlur,
          onChanged: (blur) => unawaited(controller.setGlassBlur(blur)),
        ),
        _Named<GlassSurface>(
          label: l10n.modalGlassSurface,
          choices: [
            AppChoice(
              value: GlassSurface.frosted,
              title: l10n.modalGlassFrosted,
            ),
            AppChoice(value: GlassSurface.clear, title: l10n.modalGlassClear),
          ],
          value: look.glassSurface,
          onChanged: (surface) =>
              unawaited(controller.setGlassSurface(surface)),
        ),
      ],
      ModalSkin.row => [
        AppSwitchTile(
          title: l10n.modalRowLift,
          icon: AppIcons.listCompact,
          value: look.rowLift,
          onChanged: (on) => unawaited(controller.setRowLift(on)),
        ),
      ],
      ModalSkin.halo => [
        _Named<HaloGlow>(
          label: l10n.modalHaloGlow,
          choices: [
            AppChoice(value: HaloGlow.quiet, title: l10n.modalHaloQuiet),
            AppChoice(value: HaloGlow.bright, title: l10n.modalHaloBright),
          ],
          value: look.haloGlow,
          onChanged: (glow) => unawaited(controller.setHaloGlow(glow)),
        ),
        _Named<HaloBadge>(
          label: l10n.modalHaloBadge,
          choices: [
            AppChoice(value: HaloBadge.accent, title: l10n.modalToneAccent),
            AppChoice(
              value: HaloBadge.action,
              title: l10n.modalHaloBadgeAction,
            ),
          ],
          value: look.haloBadge,
          onChanged: (badge) => unawaited(controller.setHaloBadge(badge)),
        ),
      ],
    };

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _CommonOptions extends ConsumerWidget {
  const _CommonOptions({required this.look});

  final ModalLook look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(modalLookControllerProvider.notifier);
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSwitchTile(
            title: l10n.modalToneOnTop,
            icon: AppIcons.customPalette,
            value: look.toneOnTop,
            onChanged: (on) => unawaited(controller.setToneOnTop(on)),
          ),
          _Named<ModalToneSource>(
            label: l10n.modalToneSource,
            choices: [
              AppChoice(
                value: ModalToneSource.accent,
                title: l10n.modalToneAccent,
              ),
              AppChoice(
                value: ModalToneSource.meaning,
                title: l10n.modalToneMeaning,
              ),
            ],
            value: look.toneSource,
            onChanged: (source) => unawaited(controller.setToneSource(source)),
          ),
          _Named<ModalScrim>(
            label: l10n.modalScrim,
            choices: _levels(l10n, (
              ModalScrim.light,
              ModalScrim.normal,
              ModalScrim.strong,
            )),
            value: look.scrim,
            onChanged: (scrim) => unawaited(controller.setScrim(scrim)),
          ),
          AppSwitchTile(
            title: l10n.modalTitleIcon,
            icon: AppIcons.picture,
            value: look.titleIcon,
            onChanged: (on) => unawaited(controller.setTitleIcon(on)),
          ),
        ],
      ),
    );
  }
}

/// Rows, not buttons: the row skin opens under what was pressed.
class _Tries extends ConsumerWidget {
  const _Tries();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppListTile(
            title: l10n.modalTryConfirm,
            icon: AppIcons.delete,
            onTap: () => unawaited(
              showAppConfirm(
                context: context,
                title: l10n.modalSampleTitle,
                message: l10n.modalSampleMessage,
                confirmLabel: l10n.commonDelete,
                icon: AppIcons.delete,
                subject: l10n.appTitle,
                danger: true,
              ),
            ),
          ),
          AppListTile(
            title: l10n.modalTryInput,
            icon: AppIcons.rename,
            onTap: () => unawaited(
              showTextDialog(
                context,
                title: l10n.modalTryInput,
                header: l10n.modalSampleField,
                current: l10n.appTitle,
                subject: l10n.appTitle,
              ),
            ),
          ),
          AppListTile(
            title: l10n.modalTrySheet,
            icon: AppIcons.appearance,
            onTap: () => unawaited(
              showAppSheet<void>(
                context: context,
                title: l10n.serverListSkin,
                icon: AppIcons.appearance,
                builder: (context) => const _SkinSheet(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The skin choice again, in a sheet that changes as it is picked.
class _SkinSheet extends ConsumerWidget {
  const _SkinSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) => _SkinChoice(
    value: ref.watch(modalLookControllerProvider).skin,
    onChanged: (skin) =>
        unawaited(ref.read(modalLookControllerProvider.notifier).setSkin(skin)),
  );
}

/// A sample dialog over a sketch of a list, in the skin as it stands. The
/// second row is the one it was opened from.
class _Preview extends StatelessWidget {
  const _Preview();

  static const double _height = 400;
  static const double _row = 56;
  static const int _rows = 5;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: ClipRRect(
          borderRadius: context.radii.lgAll,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, _height);
              final row = Rect.fromLTWH(
                spacing.lg,
                spacing.lg + _row,
                size.width - 2 * spacing.lg,
                _row,
              );
              return SizedBox.fromSize(
                size: size,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    size: size,
                    padding: EdgeInsets.zero,
                    viewPadding: EdgeInsets.zero,
                    viewInsets: EdgeInsets.zero,
                  ),
                  child: ColoredBox(
                    color: context.colors.background,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Padding(
                          padding: EdgeInsets.all(spacing.lg),
                          child: Column(
                            children: [
                              for (var index = 0; index < _rows; index++)
                                const _SketchRow(height: _row),
                            ],
                          ),
                        ),
                        ModalAnchorScope(
                          rect: row,
                          child: AppDialog(
                            title: l10n.modalSampleTitle,
                            message: l10n.modalSampleMessage,
                            icon: AppIcons.delete,
                            subject: l10n.appTitle,
                            danger: true,
                            answers: [
                              AppAnswer.dismiss(
                                label: MaterialLocalizations.of(context)
                                    .cancelButtonLabel,
                                onPressed: () {},
                              ),
                              AppAnswer(
                                label: l10n.commonDelete,
                                onPressed: () {},
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SketchRow extends StatelessWidget {
  const _SketchRow({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    Widget bar(double width, Color color) => Container(
      width: width,
      height: 8,
      decoration: BoxDecoration(
        color: color,
        borderRadius: context.radii.pillAll,
      ),
    );
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: spacing.lg),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: colors.surfaceRaised,
                shape: BoxShape.circle,
              ),
            ),
            SizedBox(width: spacing.md),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(120, colors.surfaceRaised),
                SizedBox(height: spacing.xs),
                bar(72, colors.surface),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnswerOptions extends ConsumerWidget {
  const _AnswerOptions({required this.look});

  final ModalLook look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(modalLookControllerProvider.notifier);
    final layout = look.answerLayout;
    final bar = layout == ModalAnswerLayout.bar;
    final buttons = !bar && layout != ModalAnswerLayout.cross;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Named<ModalAnswerLayout>(
            label: l10n.modalButtons,
            choices: [
              AppChoice(
                value: ModalAnswerLayout.stacked,
                title: l10n.modalButtonsStacked,
                icon: AppIcons.viewList,
              ),
              AppChoice(
                value: ModalAnswerLayout.pair,
                title: l10n.modalAnswersPair,
                icon: AppIcons.viewGrid,
              ),
              AppChoice(
                value: ModalAnswerLayout.bar,
                title: l10n.modalAnswersBar,
                icon: AppIcons.dividers,
              ),
              AppChoice(
                value: ModalAnswerLayout.cross,
                title: l10n.modalAnswersCross,
                icon: AppIcons.close,
              ),
            ],
            value: layout,
            onChanged: (picked) =>
                unawaited(controller.setAnswerLayout(picked)),
          ),
          _Named<ModalCancelStyle>(
            label: l10n.modalCancelStyle,
            choices: [
              AppChoice(
                value: ModalCancelStyle.text,
                title: l10n.modalCancelText,
              ),
              AppChoice(
                value: ModalCancelStyle.button,
                title: l10n.modalCancelButton,
              ),
            ],
            value: look.cancelStyle,
            onChanged: buttons
                ? (style) => unawaited(controller.setCancelStyle(style))
                : null,
          ),
          _Named<ModalActionStyle>(
            label: l10n.modalActionStyle,
            choices: [
              AppChoice(
                value: ModalActionStyle.filled,
                title: l10n.modalActionFilled,
              ),
              AppChoice(
                value: ModalActionStyle.soft,
                title: l10n.modalActionSoft,
              ),
            ],
            value: look.actionStyle,
            onChanged: bar
                ? null
                : (style) => unawaited(controller.setActionStyle(style)),
          ),
          AppSwitchTile(
            title: l10n.modalActionIcon,
            icon: AppIcons.picture,
            value: look.actionIcon,
            onChanged: bar
                ? null
                : (on) => unawaited(controller.setActionIcon(on)),
          ),
          AppSwitchTile(
            title: l10n.modalHoldDanger,
            icon: AppIcons.delete,
            value: look.holdDanger,
            onChanged: bar
                ? null
                : (on) => unawaited(controller.setHoldDanger(on)),
          ),
        ],
      ),
    );
  }
}
