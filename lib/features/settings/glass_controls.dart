import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/accent_sliders.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_surface.dart';
import 'appearance_screen.dart';

String _recipeName(GlassRecipe recipe, AppLocalizations l10n) =>
    switch (recipe) {
      GlassRecipe.clear => l10n.glassRecipeClear,
      GlassRecipe.frosted => l10n.glassRecipeFrosted,
      GlassRecipe.dense => l10n.glassRecipeDense,
      GlassRecipe.acrylic => l10n.glassRecipeAcrylic,
      GlassRecipe.liquid => l10n.glassRecipeLiquid,
    };

String _caption(GlassRecipe recipe, AppLocalizations l10n) => switch (recipe) {
  GlassRecipe.clear => l10n.glassRecipeClearCaption,
  GlassRecipe.frosted => l10n.glassRecipeFrostedCaption,
  GlassRecipe.dense => l10n.glassRecipeDenseCaption,
  GlassRecipe.acrylic => l10n.glassRecipeAcrylicCaption,
  GlassRecipe.liquid => l10n.glassRecipeLiquidCaption,
};

class GlassRecipeChoice extends StatelessWidget {
  const GlassRecipeChoice({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final GlassRecipe value;
  final ValueChanged<GlassRecipe> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppChoiceList<GlassRecipe>(
      choices: [
        for (final recipe in GlassRecipe.values)
          AppChoice(
            value: recipe,
            title: _recipeName(recipe, l10n),
            caption: _caption(recipe, l10n),
          ),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}

String _partName(GlassPart part, AppLocalizations l10n) => switch (part) {
  GlassPart.cards => l10n.glassPartCards,
  GlassPart.bars => l10n.glassPartBars,
  GlassPart.overlays => l10n.glassPartOverlays,
  GlassPart.toasts => l10n.glassPartToasts,
  GlassPart.homeList => l10n.homeListSettings,
};

/// Which panes draw the rim, each on its own.
class GlassEdgesChoice extends StatelessWidget {
  const GlassEdgesChoice({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final Set<GlassPart> value;
  final void Function(GlassPart part, bool on) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final part in GlassPart.values)
          AppCheckboxTile(
            title: _partName(part, l10n),
            value: value.contains(part),
            onChanged: (on) => onChanged(part, on),
          ),
      ],
    );
  }
}

/// Blur, density and grain of a custom theme's glass. A drag shows in the
/// preview as it goes and is kept when let go: each kept value rewrites the
/// stored themes and rebuilds the app's theme.
class GlassTuning extends StatefulWidget {
  const GlassTuning({
    required this.look,
    required this.dark,
    required this.onDragged,
    required this.onCommitted,
    super.key,
  });

  final GlassLook look;
  final bool dark;

  /// Null when the drag has ended.
  final ValueChanged<GlassLook?> onDragged;
  final ValueChanged<GlassLook> onCommitted;

  @override
  State<GlassTuning> createState() => _GlassTuningState();
}

class _GlassTuningState extends State<GlassTuning> {
  GlassLook? _dragged;

  void _drag(GlassLook look) {
    setState(() => _dragged = look);
    widget.onDragged(look);
  }

  void _commit() {
    final look = _dragged;
    setState(() => _dragged = null);
    widget.onDragged(null);
    if (look != null) widget.onCommitted(look);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final look = _dragged ?? widget.look;
    final finish = look.finishOf(dark: widget.dark);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _GlassSlider(
            title: l10n.glassBlur,
            share: finish.blur / GlassLook.maxBlur,
            onChanged: (share) =>
                _drag(look.copyWith(blur: share * GlassLook.maxBlur)),
            onChangeEnd: _commit,
          ),
          _GlassSlider(
            title: l10n.glassTint,
            share: finish.tint,
            minimum: GlassLook.minTint,
            maximum: GlassLook.maxTint,
            onChanged: (share) => _drag(look.copyWith(tint: share)),
            onChangeEnd: _commit,
          ),
          _GlassSlider(
            title: l10n.glassGrain,
            share: finish.grain / GlassLook.maxGrain,
            onChanged: (share) =>
                _drag(look.copyWith(grain: share * GlassLook.maxGrain)),
            onChangeEnd: _commit,
          ),
        ],
      ),
    );
  }
}

/// In whole percent of its range, as the other appearance sliders.
class _GlassSlider extends StatelessWidget {
  const _GlassSlider({
    required this.title,
    required this.share,
    required this.onChanged,
    required this.onChangeEnd,
    this.minimum = 0,
    this.maximum = 1,
  });

  final String title;
  final double share;
  final double minimum;
  final double maximum;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final percent = (share * 100).round();
    final value = l10n.glassSliderValue(percent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSliderLabel(title: title, value: value),
        Semantics(
          label: title,
          child: Slider(
            value: share.clamp(minimum, maximum),
            min: minimum,
            max: maximum,
            label: value,
            semanticFormatterCallback: (chosen) =>
                l10n.glassSliderValue((chosen * 100).round()),
            onChanged: onChanged,
            onChangeEnd: (_) => onChangeEnd(),
          ),
        ),
      ],
    );
  }
}

/// [palette] wearing [glass] over its own background, with the home screen's
/// ring behind the card so the glass has something to show. Blurred as a pane
/// that floats over the ring would blur it.
class GlassPreview extends StatelessWidget {
  const GlassPreview({
    required this.palette,
    required this.glass,
    required this.fontFamily,
    super.key,
  });

  final AppColors palette;
  final GlassLook? glass;
  final String fontFamily;

  @override
  Widget build(BuildContext context) {
    final theme = buildAppTheme(
      palette: palette,
      fontFamily: fontFamily,
      glass: glass,
      blurs: context.blurs,
    );
    return Theme(
      data: theme,
      child: Builder(
        builder: (context) {
          const card = AppearancePreview();
          final finish = context.glass;
          return CustomPaint(
            painter: _Ring(colors: context.colors),
            child: Padding(
              padding: EdgeInsets.all(context.spacing.md),
              child: finish == null || !context.blurs
                  ? card
                  : ClipRRect(
                      borderRadius: context.radii.lgAll,
                      child: BackdropFilter(
                        filter: glassFilterOf(finish),
                        child: card,
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring({required this.colors});

  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(20)),
      Paint()..color = colors.background,
    );
    final radius = size.height * 0.45;
    canvas.drawCircle(
      Offset(size.width * 0.7, size.height * 0.3),
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = colors.accentText,
    );
  }

  @override
  bool shouldRepaint(_Ring oldDelegate) => oldDelegate.colors != colors;
}
