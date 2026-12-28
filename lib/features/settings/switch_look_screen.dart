import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/switch_style.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'switch_style_providers.dart';

String switchSkinName(SwitchSkin skin, AppLocalizations l10n) => switch (skin) {
  SwitchSkin.rocker => l10n.switchStyleRocker,
  SwitchSkin.round => l10n.switchStyleRound,
  SwitchSkin.marked => l10n.switchStyleMarked,
  SwitchSkin.thread => l10n.switchStyleThread,
  SwitchSkin.segments => l10n.switchStyleSegments,
  SwitchSkin.outline => l10n.switchStyleOutline,
  SwitchSkin.labelled => l10n.switchStyleLabelled,
  SwitchSkin.custom => l10n.appMonitorSkinCustom,
};

/// How switches and the checkboxes beside them look: a skin, or every choice
/// of it at hand, a change to any of which makes the look the user's own.
class SwitchLookScreen extends ConsumerWidget {
  const SwitchLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final style = ref.watch(switchStyleControllerProvider);
    final controller = ref.read(switchStyleControllerProvider.notifier);
    final look = style.look;
    void edit(SwitchLook Function(SwitchLook) change) =>
        unawaited(controller.edit(change));
    Widget tiles<T>(
      String label,
      List<AppChoice<T>> choices,
      T value,
      ValueChanged<T>? onChanged,
    ) => AppSection(
      label: label,
      child: AppCard(
        child: AppChoiceTiles<T>(
          flush: true,
          choices: choices,
          value: value,
          onChanged: onChanged,
        ),
      ),
    );

    return AppScreen(
      title: l10n.appearanceSwitches,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          const _Preview(),
          SettingAnchor(
            link: SettingLink.appearanceSwitchesSkin,
            child: AppSection(
              label: l10n.serverListSkin,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: AppChoiceList<SwitchSkin>(
                  choices: [
                    for (final skin in SwitchSkin.values)
                      AppChoice(
                        value: skin,
                        title: switchSkinName(skin, l10n),
                        description: skin == SwitchSkin.custom
                            ? l10n.appMonitorLookCustomHint
                            : null,
                        leading: _Sample(look: skin.preset ?? style.custom),
                      ),
                  ],
                  value: style.skin,
                  onChanged: (skin) => unawaited(controller.setSkin(skin)),
                ),
              ),
            ),
          ),
          tiles<SwitchShape>(
            l10n.switchLookShape,
            [
              AppChoice(
                value: SwitchShape.round,
                title: l10n.switchShapeRound,
                leading: _Sample(look: look.copyWith(shape: SwitchShape.round)),
              ),
              AppChoice(
                value: SwitchShape.rect,
                title: l10n.switchShapeRect,
                leading: _Sample(look: look.copyWith(shape: SwitchShape.rect)),
              ),
            ],
            look.shape,
            (shape) => edit((look) => look.copyWith(shape: shape)),
          ),
          tiles<SwitchTrack>(
            l10n.switchLookTrack,
            [
              AppChoice(
                value: SwitchTrack.regular,
                title: l10n.switchTrackRegular,
                leading: _Sample(
                  look: look.copyWith(track: SwitchTrack.regular),
                ),
              ),
              AppChoice(
                value: SwitchTrack.thin,
                title: l10n.switchTrackThin,
                leading: _Sample(look: look.copyWith(track: SwitchTrack.thin)),
              ),
            ],
            look.track,
            (track) => edit((look) => look.copyWith(track: track)),
          ),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSwitchTile(
                  title: l10n.switchLookFilled,
                  icon: AppIcons.appearance,
                  value: look.filled,
                  onChanged: look.drawsFillChoice
                      ? (on) => edit((look) => look.copyWith(filled: on))
                      : null,
                ),
                AppSwitchTile(
                  title: l10n.switchLookGlow,
                  subtitle: l10n.switchLookGlowMessage(
                    l10n.appearanceThemeGlass,
                  ),
                  icon: AppIcons.blur,
                  value: look.glow,
                  onChanged: context.glass == null
                      ? null
                      : (on) => edit((look) => look.copyWith(glow: on)),
                ),
              ],
            ),
          ),
          AppSection(
            label: l10n.switchLookMarks,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppChoiceList<SwitchMarks>(
                choices: [
                  for (final (marks, title) in [
                    (SwitchMarks.none, l10n.switchMarksNone),
                    (SwitchMarks.ringBar, l10n.switchMarksRingBar),
                    (SwitchMarks.crossCheck, l10n.switchMarksCrossCheck),
                    (SwitchMarks.track, l10n.switchMarksTrack),
                  ])
                    AppChoice(
                      value: marks,
                      title: title,
                      enabled: look.allows(marks),
                      leading: _Sample(look: look.copyWith(marks: marks)),
                    ),
                ],
                value: look.marks,
                onChanged: (marks) =>
                    edit((look) => look.copyWith(marks: marks)),
              ),
            ),
          ),
          tiles<SwitchThumb>(
            l10n.switchLookThumb,
            [
              AppChoice(
                value: SwitchThumb.knob,
                title: l10n.switchThumbKnob,
                leading: _Sample(look: look.copyWith(thumb: SwitchThumb.knob)),
              ),
              AppChoice(
                value: SwitchThumb.half,
                title: l10n.switchThumbHalf,
                leading: _Sample(look: look.copyWith(thumb: SwitchThumb.half)),
              ),
            ],
            look.thumb,
            look.drawsThumbChoice
                ? (thumb) => edit((look) => look.copyWith(thumb: thumb))
                : null,
          ),
        ],
      ),
    );
  }
}

/// Switches and boxes in the look worn, to be pressed and watched turning.
class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final List<bool> _switches = [false, true];
  final List<bool> _boxes = [false, true];

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return AppCard(
      padding: EdgeInsets.symmetric(vertical: spacing.sm),
      child: Wrap(
        alignment: WrapAlignment.spaceEvenly,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (index, value) in _switches.indexed)
            AppSwitch(
              value: value,
              onChanged: (on) => setState(() => _switches[index] = on),
              label: null,
            ),
          AppSwitch(value: true, onChanged: null, label: null),
          for (final (index, value) in _boxes.indexed)
            AppCheckbox(
              value: value,
              onChanged: (on) => setState(() => _boxes[index] = on),
              label: null,
            ),
        ],
      ),
    );
  }
}

/// A switch, on, drawn in [look] whatever the app's own. Too small to press.
class _Sample extends StatelessWidget {
  const _Sample({required this.look});

  final SwitchLook look;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controls = theme.extension<AppControls>() ?? const AppControls();
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Theme(
          data: theme.copyWith(
            extensions: [
              for (final extension in theme.extensions.values)
                if (extension is! AppControls) extension,
              controls.copyWith(switchLook: look),
            ],
          ),
          child: AppSwitch(value: true, onChanged: (_) {}, label: null),
        ),
      ),
    );
  }
}
