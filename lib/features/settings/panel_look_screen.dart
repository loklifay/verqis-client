import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/panel_frame.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/accent_sliders.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/chosen_row.dart';
import '../../shared/widgets/focus_ring.dart';
import '../../shared/widgets/setting_anchor.dart';

/// How the navigation panel beside the screen stands, each way drawn as a
/// thumbnail of the window.
class PanelLookScreen extends ConsumerWidget {
  const PanelLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final frame = ref.watch(panelFrameControllerProvider);
    final labels = !ref.watch(sidebarCollapsedControllerProvider);

    return AppScreen(
      title: l10n.panelLookSettings,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingAnchor(
            link: SettingLink.appearancePanelFrame,
            child: AppSection(
              label: l10n.panelLookFrame,
              child: _FrameTiles(
                value: frame,
                labels: labels,
                onChanged: (frame) => unawaited(
                  ref.read(panelFrameControllerProvider.notifier).select(frame),
                ),
              ),
            ),
          ),
          SizedBox(height: spacing.lg),
          SettingAnchor(
            link: SettingLink.appearancePanelLabels,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.panelLookLabels,
                subtitle: l10n.panelLookLabelsMessage,
                value: labels,
                onChanged: (on) {
                  if (on == labels) return;
                  unawaited(
                    ref
                        .read(sidebarCollapsedControllerProvider.notifier)
                        .toggle(),
                  );
                },
              ),
            ),
          ),
          SizedBox(height: spacing.lg),
          const SettingAnchor(
            link: SettingLink.appearancePanelListWidth,
            child: _ListWidthSettings(),
          ),
        ],
      ),
    );
  }
}

/// The same width the border beside the list moves. Shown while held, written
/// once let go.
class _ListWidthSettings extends ConsumerStatefulWidget {
  const _ListWidthSettings();

  @override
  ConsumerState<_ListWidthSettings> createState() => _ListWidthSettingsState();
}

class _ListWidthSettingsState extends ConsumerState<_ListWidthSettings> {
  double? _held;

  Future<void> _write(int width) =>
      ref.read(paneListWidthControllerProvider.notifier).select(width);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final stored = ref.watch(paneListWidthControllerProvider);
    final width = _held ?? stored.toDouble();
    String valueOf(double width) => numbers.format(width.round());

    return AppSection(
      label: l10n.paneListWidth,
      footnote: AppHint(title: l10n.paneListWidthMessage),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSliderLabel(title: l10n.paneListWidth, value: valueOf(width)),
            Semantics(
              label: l10n.paneListWidth,
              child: Slider(
                value: width,
                min: PaneListWidthController.minimum.toDouble(),
                max: PaneListWidthController.maximum.toDouble(),
                divisions:
                    (PaneListWidthController.maximum -
                        PaneListWidthController.minimum) ~/
                    _step,
                label: valueOf(width),
                semanticFormatterCallback: valueOf,
                onChanged: (chosen) => setState(() => _held = chosen),
                onChangeEnd: (chosen) async {
                  await _write(chosen.round());
                  if (mounted) setState(() => _held = null);
                },
              ),
            ),
            if (stored != PaneListWidthController.fallback)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: AppButton(
                  label: l10n.paneListWidthReset,
                  variant: AppButtonVariant.text,
                  onPressed: () =>
                      unawaited(_write(PaneListWidthController.fallback)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const int _step = 10;

String _frameName(AppLocalizations l10n, PanelFrame frame) => switch (frame) {
  PanelFrame.attached => l10n.panelFrameAttached,
  PanelFrame.top => l10n.panelFrameTop,
  PanelFrame.centre => l10n.panelFrameCentre,
  PanelFrame.apart => l10n.panelFrameApart,
};

/// Two by two: four thumbnails side by side are too small to tell apart.
class _FrameTiles extends StatelessWidget {
  const _FrameTiles({
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final PanelFrame value;
  final bool labels;
  final ValueChanged<PanelFrame> onChanged;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    Widget tile(PanelFrame frame) => Expanded(
      child: _FrameTile(
        frame: frame,
        labels: labels,
        selected: frame == value,
        onTap: () => onChanged(frame),
      ),
    );
    return AppCard(
      padding: EdgeInsets.all(spacing.sm),
      child: Column(
        children: [
          for (final (index, pair) in const [
            (PanelFrame.attached, PanelFrame.top),
            (PanelFrame.centre, PanelFrame.apart),
          ].indexed) ...[
            if (index > 0) SizedBox(height: spacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tile(pair.$1),
                SizedBox(width: spacing.sm),
                tile(pair.$2),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FrameTile extends StatelessWidget {
  const _FrameTile({
    required this.frame,
    required this.labels,
    required this.selected,
    required this.onTap,
  });

  final PanelFrame frame;
  final bool labels;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final name = _frameName(AppLocalizations.of(context), frame);

    // Merged: the thumbnail says nothing, the name below it says it all.
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: FocusRing(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: context.radii.mdAll,
              child: ChosenRow(
                on: selected,
                child: Padding(
                  padding: EdgeInsets.all(spacing.md),
                  child: Column(
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 10,
                        child: _Schematic(frame: frame, labels: labels),
                      ),
                      SizedBox(height: spacing.sm),
                      Text(
                        name,
                        textAlign: TextAlign.center,
                        style: context.typography.body.copyWith(
                          color: selected
                              ? colors.textPrimary
                              : colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The window in miniature: where the panel's pieces stand beside lines of a
/// screen.
class _Schematic extends StatelessWidget {
  const _Schematic({required this.frame, required this.labels});

  final PanelFrame frame;
  final bool labels;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _SchematicPainter(
      frame: frame,
      labels: labels,
      piece: context.colors.textMuted.withValues(alpha: 0.6),
      ground: context.colors.textMuted.withValues(alpha: 0.14),
      rightToLeft: Directionality.of(context) == TextDirection.rtl,
    ),
  );
}

class _SchematicPainter extends CustomPainter {
  const _SchematicPainter({
    required this.frame,
    required this.labels,
    required this.piece,
    required this.ground,
    required this.rightToLeft,
  });

  final PanelFrame frame;
  final bool labels;
  final Color piece;
  final Color ground;
  final bool rightToLeft;

  @override
  void paint(Canvas canvas, Size size) {
    if (rightToLeft) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final unit = size.height / 16;
    final groundPaint = Paint()..color = ground;
    final piecePaint = Paint()..color = piece;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(unit * 1.5)),
      groundPaint,
    );

    final panel = size.width * (labels ? 0.26 : 0.1);
    final inset = frame.floating ? unit : 0.0;
    if (!frame.floating) {
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(0, 0, panel, size.height),
          topLeft: Radius.circular(unit * 1.5),
          bottomLeft: Radius.circular(unit * 1.5),
        ),
        groundPaint,
      );
    } else {
      final width = panel - inset;
      final mark = unit * 1.6;
      final tabs = unit * 4;
      final bottom = unit * 3;
      void block(double top, double height) => canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(inset, top, width, height),
          Radius.circular(unit * 0.8),
        ),
        piecePaint,
      );
      final markTop = inset;
      block(markTop, mark);
      final below = markTop + mark + unit;
      switch (frame) {
        case PanelFrame.top:
          block(below, tabs);
          block(below + tabs + unit, bottom);
        case PanelFrame.centre:
          final group = tabs + unit + bottom;
          final top = below + (size.height - inset - below - group) / 2;
          block(top, tabs);
          block(top + tabs + unit, bottom);
        case PanelFrame.apart || PanelFrame.attached:
          block(below, tabs);
          block(size.height - inset - bottom, bottom);
      }
    }

    final start = panel + unit * 1.5;
    final lines = Paint()..color = ground;
    for (var line = 0; line < 5; line++) {
      final end = size.width - unit * (line.isEven ? 2 : 5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            start,
            unit * (2.5 + line * 2.4),
            end,
            unit * (3.5 + line * 2.4),
          ),
          Radius.circular(unit / 2),
        ),
        lines,
      );
    }
  }

  @override
  bool shouldRepaint(_SchematicPainter oldDelegate) =>
      frame != oldDelegate.frame ||
      labels != oldDelegate.labels ||
      piece != oldDelegate.piece ||
      ground != oldDelegate.ground ||
      rightToLeft != oldDelegate.rightToLeft;
}
