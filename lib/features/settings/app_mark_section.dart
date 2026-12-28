import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_icon.dart';
import '../../app/theme/gradient_field.dart';
import '../../app/theme/icon_gradient.dart';
import '../../app/theme/mark_raster.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/platform/platform_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/accent_sliders.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/brand_mark.dart';

/// The mark, the launcher icon and the window icon are one picture, so a tile
/// is drawn with the arithmetic that painted the launcher's file.
class AppMarkSection extends ConsumerStatefulWidget {
  const AppMarkSection({super.key});

  @override
  ConsumerState<AppMarkSection> createState() => _AppMarkSectionState();
}

class _AppMarkSectionState extends ConsumerState<AppMarkSection> {
  static const String _sectionId = 'appMark';

  bool _expanded = false;
  late _Draft _draft = _Draft.from(ref.read(appMarkControllerProvider));

  /// Device-local: nothing the generator holds reaches the launcher until the
  /// button under it is pressed.
  late bool _mixing = ref.read(appMarkControllerProvider).useCustom;

  /// Followed by the chips but not the preview: repainting a palette on every
  /// pointer move drops a frame per move, so the draft takes it on drag end.
  int? _dragging;

  final Random _random = Random();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final settings = ref.watch(appMarkControllerProvider);

    return AppExpandableSection(
      id: _sectionId,
      leading: const BrandMark(size: AppIconSize.lg),
      title: markLabel(l10n, settings),
      subtitle: Platform.isAndroid
          ? _backdropLabel(l10n, settings.backdrop)
          : Platform.isWindows
          ? l10n.appearanceAppIconWindowTitle
          : null,
      expanded: _expanded,
      onToggle: (_) => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (Platform.isAndroid) ...[
            AppSection(
              label: l10n.appearanceAppIconBackdrop,
              child: AppSegmented<AppIconBackdrop>(
                segments: [
                  for (final backdrop in AppIconBackdrop.values)
                    AppSegment<AppIconBackdrop>(
                      value: backdrop,
                      label: _backdropLabel(l10n, backdrop),
                    ),
                ],
                value: settings.backdrop,
                onChanged: (backdrop) =>
                    _apply(settings.copyWith(backdrop: backdrop)),
              ),
            ),
            SizedBox(height: spacing.lg),
          ],
          AppSection(
            label: l10n.appearanceAppIconPresets,
            child: Wrap(
              spacing: spacing.sm,
              runSpacing: spacing.sm,
              children: [
                for (final mark in AppIconMark.values)
                  _MarkTile(
                    label: markName(l10n, mark),
                    paint: AppMarkSettings(
                      mark: mark,
                      backdrop: settings.backdrop,
                    ),
                    backdrop: settings.backdrop,
                    selected:
                        !_mixing &&
                        !settings.useCustom &&
                        settings.mark == mark,
                    onTap: () {
                      setState(() => _mixing = false);
                      _apply(settings.copyWith(mark: mark, useCustom: false));
                    },
                  ),
                _CustomTile(
                  backdrop: settings.backdrop,
                  selected: _mixing,
                  onTap: () => setState(() => _mixing = true),
                ),
              ],
            ),
          ),
          if (_mixing) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.appearanceAppIconCustom,
              child: _Generator(
                draft: _draft,
                dragging: _dragging,
                backdrop: settings.backdrop,
                worn: settings.useCustom && settings.custom == _draft.gradient,
                onDraft: (draft) => setState(() {
                  _draft = draft;
                  _dragging = null;
                }),
                onDragging: (colour) => setState(() => _dragging = colour),
                onApply: () => _apply(
                  settings.copyWith(custom: _draft.gradient, useCustom: true),
                ),
                onShuffle: () => setState(() {
                  _draft = _draft.shuffled(_random);
                  _dragging = null;
                }),
                onPin: _pin,
              ),
            ),
          ],
          if (Platform.isWindows) ...[
            SizedBox(height: spacing.md),
            AppHint(title: l10n.appearanceAppIconWindowNote),
          ],
        ],
      ),
    );
  }

  void _apply(AppMarkSettings settings) {
    unawaited(ref.read(appMarkControllerProvider.notifier).select(settings));
  }

  /// A shortcut is the only way a drawn palette reaches an Android launcher:
  /// package icons are fixed at build time.
  Future<void> _pin() async {
    final l10n = AppLocalizations.of(context);
    final title = l10n.appTitle;
    final backdrop = ref.read(appMarkControllerProvider).backdrop;

    final toasts = ref.read(toastQueueProvider.notifier);
    final bool pinned;
    try {
      pinned = await ref
          .read(systemChannelProvider)
          .pinIconShortcut(
            await _shortcutIcon(rootBundle, _draft.gradient, backdrop),
            title,
          );
    } on PlatformFailure {
      if (mounted) toasts.warning(l10n.appearanceAppIconPinRefused);
      return;
    }
    if (!mounted) return;

    if (pinned) {
      toasts.success(
        l10n.appearanceAppIconPinnedTitle,
        description: l10n.appearanceAppIconPinnedMessage,
      );
    } else {
      toasts.warning(l10n.appearanceAppIconPinRefused);
    }
  }
}

/// The launcher masks this and keeps the outer quarter for parallax. The glow
/// is a blur here and a Gaussian in the generator, so only a close likeness.
Future<Uint8List> _shortcutIcon(
  AssetBundle bundle,
  IconGradient gradient,
  AppIconBackdrop backdrop,
) async {
  const double edge = 432;
  const double artworkOnLayer = 72 / 108 * 0.76;
  const double halo = 0.017;
  const double haloOpacity = 0.55;

  final source = await decodeMark(bundle, artwork: false);
  final field = await GradientFields.instance.resolve(gradient);

  const canvas = Rect.fromLTWH(0, 0, edge, edge);
  final markEdge = edge * artworkOnLayer / brandMarkArtworkShare;
  final mark = Rect.fromCenter(
    center: canvas.center,
    width: markEdge,
    height: markEdge,
  );

  final recorder = ui.PictureRecorder();
  final painter = Canvas(recorder);
  painter.drawRect(canvas, Paint()..color = Color(0xFF000000 | backdrop.tile));
  painter.saveLayer(
    canvas,
    Paint()
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: edge * halo,
        sigmaY: edge * halo,
      )
      ..color = const Color(0xFFFFFFFF).withValues(alpha: haloOpacity),
  );
  paintMark(painter, mark, source, field: field);
  painter.restore();
  paintMark(painter, mark, source, field: field);

  try {
    return await encodeFrame(recorder.endRecording(), edge.round());
  } finally {
    source.dispose();
  }
}

/// No caption, as eighteen tiles do not fit a card. The name is what a long
/// press and a screen reader answer with.
class _MarkTile extends StatelessWidget {
  const _MarkTile({
    required this.label,
    required this.paint,
    required this.backdrop,
    required this.selected,
    required this.onTap,
    this.passing = false,
  });

  static const double _edge = 56;

  /// The corner the generator cuts into the real tile, as a share of its edge.
  static const double _corner = 0.272;

  final String label;
  final AppMarkSettings paint;
  final AppIconBackdrop backdrop;
  final bool selected;
  final VoidCallback onTap;

  /// Set on the one tile whose palette changes while a finger is down.
  final bool passing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final tiled = Platform.isAndroid;
    final tile = tiled ? Color(0xFF000000 | backdrop.tile) : colors.surface;
    final ink = tiled
        ? (backdrop == AppIconBackdrop.dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF000000))
        : colors.textPrimary;

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_edge * _corner),
          child: Container(
            width: _edge,
            height: _edge,
            decoration: BoxDecoration(
              color: tile,
              borderRadius: BorderRadius.circular(_edge * _corner),
              border: selected
                  ? Border.all(color: colors.textPrimary, width: 3)
                  : null,
            ),
            alignment: Alignment.center,
            child: BrandMark(
              size: _edge * 0.62,
              paint: paint,
              passing: passing,
              color: paint.isSilhouette ? ink : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a pipette, as the generator below already shows the palette.
class _CustomTile extends StatelessWidget {
  const _CustomTile({
    required this.backdrop,
    required this.selected,
    required this.onTap,
  });

  final AppIconBackdrop backdrop;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = AppLocalizations.of(context).appearanceAppIconCustom;
    final tiled = Platform.isAndroid;
    final tile = tiled ? Color(0xFF000000 | backdrop.tile) : colors.surface;
    final ink = tiled
        ? (backdrop == AppIconBackdrop.dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF000000))
        : colors.textPrimary;
    final corner = BorderRadius.circular(_MarkTile._edge * _MarkTile._corner);

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: corner,
          child: Container(
            width: _MarkTile._edge,
            height: _MarkTile._edge,
            decoration: BoxDecoration(
              color: tile,
              borderRadius: corner,
              border: selected
                  ? Border.all(color: colors.textPrimary, width: 3)
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(
              AppIcons.customPalette,
              size: AppIconSize.md,
              color: ink,
            ),
          ),
        ),
      ),
    );
  }
}

/// The palette being built, not in use until it is applied.
@immutable
class _Draft {
  const _Draft({
    required this.derived,
    required this.seed,
    required this.tones,
    required this.points,
    required this.selected,
  });

  factory _Draft.from(AppMarkSettings settings) {
    final base =
        settings.custom ??
        settings.mark.gradient ??
        iconGradientPresets.values.first;
    return _Draft(
      derived: false,
      seed: base.colours.first,
      tones: base.colours.length,
      points: base.colours,
      selected: 0,
    );
  }

  final bool derived;
  final int seed;
  final int tones;
  final List<int> points;
  final int selected;

  IconGradient get gradient =>
      IconGradient(derived ? derivedPalette(seed, tones) : points);

  int get colour => derived ? seed : points[selected];

  bool get canAdd => !derived && points.length < maxPaletteColours;

  bool get canRemove => !derived && points.length > minPaletteColours;

  _Draft withColour(int colour) => derived
      ? copyWith(seed: colour)
      : copyWith(points: <int>[...points]..[selected] = colour);

  _Draft added() => copyWith(
    points: <int>[...points, derivedPalette(points.last, 2).last],
    selected: points.length,
  );

  _Draft removed() => copyWith(
    points: <int>[...points]..removeAt(selected),
    selected: min(selected, points.length - 2),
  );

  _Draft shuffled(Random random) {
    final palette = randomPalette(random, derived ? 1 : points.length);
    return derived
        ? copyWith(seed: palette.first)
        : copyWith(points: palette, selected: 0);
  }

  _Draft copyWith({
    bool? derived,
    int? seed,
    int? tones,
    List<int>? points,
    int? selected,
  }) => _Draft(
    derived: derived ?? this.derived,
    seed: seed ?? this.seed,
    tones: tones ?? this.tones,
    points: points ?? this.points,
    selected: selected ?? this.selected,
  );
}

class _Generator extends StatelessWidget {
  const _Generator({
    required this.draft,
    required this.dragging,
    required this.backdrop,
    required this.worn,
    required this.onDraft,
    required this.onDragging,
    required this.onApply,
    required this.onShuffle,
    required this.onPin,
  });

  final _Draft draft;
  final int? dragging;
  final AppIconBackdrop backdrop;
  final bool worn;
  final ValueChanged<_Draft> onDraft;
  final ValueChanged<int> onDragging;
  final VoidCallback onApply;
  final VoidCallback onShuffle;
  final Future<void> Function() onPin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final live = switch (dragging) {
      final int colour => draft.withColour(colour).gradient,
      null => draft.gradient,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSegmented<bool>(
          segments: [
            AppSegment<bool>(
              value: true,
              label: l10n.appearanceAppIconFromColour,
            ),
            AppSegment<bool>(
              value: false,
              label: l10n.appearanceAppIconOwnPoints,
            ),
          ],
          value: draft.derived,
          onChanged: (derived) => onDraft(draft.copyWith(derived: derived)),
        ),
        SizedBox(height: spacing.md),
        Row(
          children: [
            _MarkTile(
              label: l10n.appearanceAppIconUsePalette,
              paint: AppMarkSettings(
                backdrop: backdrop,
                custom: live,
                useCustom: true,
              ),
              backdrop: backdrop,
              passing: dragging != null,
              selected: worn,
              onTap: onApply,
            ),
            SizedBox(width: spacing.md),
            Expanded(
              child: draft.derived
                  ? _Tones(draft: draft, onDraft: onDraft)
                  : _Points(draft: draft, dragging: dragging, onDraft: onDraft),
            ),
          ],
        ),
        SizedBox(height: spacing.md),
        _ColourSliders(
          colour: dragging ?? draft.colour,
          onDragging: onDragging,
          onCommitted: (value) => onDraft(draft.withColour(value)),
        ),
        SizedBox(height: spacing.md),
        _HexField(
          colour: dragging ?? draft.colour,
          onChanged: (value) => onDraft(draft.withColour(value)),
        ),
        SizedBox(height: spacing.md),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: l10n.appearanceAppIconUsePalette,
                icon: AppIcons.check,
                expand: true,
                onPressed: worn ? null : onApply,
              ),
            ),
            SizedBox(width: spacing.sm),
            AppSquareButton(
              icon: AppIcons.paletteShuffle,
              label: l10n.appearanceAppIconRandom,
              onPressed: onShuffle,
            ),
            if (Platform.isAndroid) ...[
              SizedBox(width: spacing.sm),
              AppSquareButton(
                icon: AppIcons.homeScreen,
                label: l10n.appearanceAppIconPin,
                onPressed: () => unawaited(onPin()),
              ),
            ],
          ],
        ),
        if (Platform.isAndroid) ...[
          SizedBox(height: spacing.sm),
          Text(
            l10n.appearanceAppIconCustomNote,
            style: context.typography.label.copyWith(
              color: context.colors.textMuted,
            ),
          ),
        ],
      ],
    );
  }
}

class _Tones extends StatelessWidget {
  const _Tones({required this.draft, required this.onDraft});

  final _Draft draft;
  final ValueChanged<_Draft> onDraft;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.appearanceAppIconTones,
          style: context.typography.label.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        SizedBox(height: context.spacing.sm),
        AppSegmented<int>(
          segments: [
            for (
              var count = minPaletteColours;
              count <= maxPaletteColours;
              count++
            )
              AppSegment<int>(value: count, label: '$count'),
          ],
          value: draft.tones,
          onChanged: (tones) => onDraft(draft.copyWith(tones: tones)),
        ),
      ],
    );
  }
}

class _Points extends StatelessWidget {
  const _Points({
    required this.draft,
    required this.dragging,
    required this.onDraft,
  });

  static const double _chip = 32;

  final _Draft draft;
  final int? dragging;
  final ValueChanged<_Draft> onDraft;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;

    return Wrap(
      spacing: spacing.sm,
      runSpacing: spacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (index, point) in draft.points.indexed)
          Semantics(
            button: true,
            selected: index == draft.selected,
            label: l10n.appearanceAppIconPoint(index + 1),
            child: GestureDetector(
              onTap: () => onDraft(draft.copyWith(selected: index)),
              child: Container(
                width: _chip,
                height: _chip,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(
                    0xFF000000 |
                        (index == draft.selected ? dragging ?? point : point),
                  ),
                  border: index == draft.selected
                      ? Border.all(color: colors.textPrimary, width: 3)
                      : null,
                ),
              ),
            ),
          ),
        if (draft.canAdd)
          _ChipButton(
            icon: AppIcons.paletteAdd,
            label: l10n.appearanceAppIconAddPoint,
            onTap: () => onDraft(draft.added()),
          ),
        if (draft.canRemove)
          _ChipButton(
            icon: AppIcons.paletteRemove,
            label: l10n.appearanceAppIconRemovePoint,
            onTap: () => onDraft(draft.removed()),
          ),
      ],
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: _Points._chip,
            height: _Points._chip,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceRaised,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: AppIconSize.sm, color: colors.textPrimary),
          ),
        ),
      ),
    );
  }
}

/// Holds hue, saturation and brightness itself: a colour cannot answer for all
/// three, since white is every hue and black every saturation too.
class _ColourSliders extends StatefulWidget {
  const _ColourSliders({
    required this.colour,
    required this.onDragging,
    required this.onCommitted,
  });

  final int colour;
  final ValueChanged<int> onDragging;
  final ValueChanged<int> onCommitted;

  @override
  State<_ColourSliders> createState() => _ColourSlidersState();
}

class _ColourSlidersState extends State<_ColourSliders> {
  late HSVColor _colour = _hsv(widget.colour);

  static HSVColor _hsv(int colour) =>
      HSVColor.fromColor(Color(0xFF000000 | colour));

  static int _rgb(HSVColor colour) => colour.toColor().toARGB32() & 0xFFFFFF;

  @override
  void didUpdateWidget(covariant _ColourSliders old) {
    super.didUpdateWidget(old);
    // Its own answer coming back is not re-read: that loses the hue of a grey.
    if (widget.colour != _rgb(_colour)) _colour = _hsv(widget.colour);
  }

  void _dragged(HSVColor colour) {
    setState(() => _colour = colour);
    widget.onDragging(_rgb(colour));
  }

  void _committed(HSVColor colour) {
    setState(() => _colour = colour);
    widget.onCommitted(_rgb(colour));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colour = _colour;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppGradientSlider(
          value: colour.hue,
          maximum: 360,
          semanticLabel: l10n.appearanceHue,
          semanticValue: '${colour.hue.round()}°',
          gradient: LinearGradient(
            colors: <Color>[
              for (var stop = 0; stop <= 12; stop++)
                HSVColor.fromAHSV(
                  1,
                  stop * 360 / 12 % 360,
                  colour.saturation,
                  colour.value,
                ).toColor(),
            ],
          ),
          onChanged: (hue) => _dragged(colour.withHue(hue % 360)),
          onCommitted: (hue) => _committed(colour.withHue(hue % 360)),
        ),
        SizedBox(height: spacing.sm),
        AppGradientSlider(
          value: colour.saturation,
          maximum: 1,
          semanticLabel: l10n.appearanceSaturation,
          semanticValue: '${(colour.saturation * 100).round()}%',
          gradient: LinearGradient(
            colors: <Color>[
              HSVColor.fromAHSV(1, colour.hue, 0, colour.value).toColor(),
              HSVColor.fromAHSV(1, colour.hue, 1, colour.value).toColor(),
            ],
          ),
          onChanged: (value) => _dragged(colour.withSaturation(value)),
          onCommitted: (value) => _committed(colour.withSaturation(value)),
        ),
        SizedBox(height: spacing.sm),
        AppGradientSlider(
          value: colour.value,
          maximum: 1,
          semanticLabel: l10n.appearanceAppIconBrightness,
          semanticValue: '${(colour.value * 100).round()}%',
          gradient: LinearGradient(
            colors: <Color>[
              HSVColor.fromAHSV(1, colour.hue, colour.saturation, 0).toColor(),
              HSVColor.fromAHSV(1, colour.hue, colour.saturation, 1).toColor(),
            ],
          ),
          onChanged: (value) => _dragged(colour.withValue(value)),
          onCommitted: (value) => _committed(colour.withValue(value)),
        ),
      ],
    );
  }
}

String _backdropLabel(AppLocalizations l10n, AppIconBackdrop backdrop) =>
    switch (backdrop) {
      AppIconBackdrop.dark => l10n.appearanceAppIconBackdropDark,
      AppIconBackdrop.light => l10n.appearanceAppIconBackdropLight,
    };

/// What the section says it is set to while it is folded shut.
@visibleForTesting
String markLabel(AppLocalizations l10n, AppMarkSettings settings) =>
    settings.useCustom
    ? l10n.appearanceAppIconCustom
    : markName(l10n, settings.mark);

@visibleForTesting
String markName(AppLocalizations l10n, AppIconMark mark) => switch (mark) {
  AppIconMark.silhouette => l10n.appearanceAppIconSilhouette,
  AppIconMark.legacy => l10n.appearanceAppIconOriginal,
  AppIconMark.ocean => l10n.appearanceAppIconOcean,
  AppIconMark.sunset => l10n.appearanceAppIconSunset,
  AppIconMark.mint => l10n.appearanceAppIconMint,
  AppIconMark.candy => l10n.appearanceAppIconCandy,
  AppIconMark.lime => l10n.appearanceAppIconLime,
  AppIconMark.peach => l10n.appearanceAppIconPeach,
  AppIconMark.grape => l10n.appearanceAppIconGrape,
  AppIconMark.fire => l10n.appearanceAppIconFire,
  AppIconMark.ice => l10n.appearanceAppIconIce,
  AppIconMark.neon => l10n.appearanceAppIconNeon,
  AppIconMark.berry => l10n.appearanceAppIconBerry,
  AppIconMark.cosmic => l10n.appearanceAppIconCosmic,
  AppIconMark.spring => l10n.appearanceAppIconSpring,
  AppIconMark.gold => l10n.appearanceAppIconGold,
  AppIconMark.aurora => l10n.appearanceAppIconAurora,
  AppIconMark.bordeaux => l10n.appearanceAppIconBordeaux,
  AppIconMark.mono => l10n.appearanceAppIconMono,
};

/// Follows the sliders only while not typed into, or the caret would jump
/// mid-word.
class _HexField extends StatefulWidget {
  const _HexField({required this.colour, required this.onChanged});

  final int colour;
  final ValueChanged<int> onChanged;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.text = formatHexColour(widget.colour);
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _HexField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.colour != old.colour) {
      _controller.text = formatHexColour(widget.colour);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _apply(_controller.text);
  }

  void _apply(String input) {
    final colour = parseHexColour(input);
    if (colour == null) {
      setState(
        () => _error = AppLocalizations.of(context).appearanceHexInvalid,
      );
      return;
    }
    setState(() => _error = null);
    _controller.text = formatHexColour(colour);
    widget.onChanged(colour);
  }

  @override
  Widget build(BuildContext context) => AppTextField(
    header: AppLocalizations.of(context).appearanceAppIconColour,
    controller: _controller,
    focusNode: _focus,
    errorText: _error,
    monospace: true,
    textInputAction: TextInputAction.done,
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp('[#0-9A-Fa-f]')),
      LengthLimitingTextInputFormatter(7),
    ],
    onSubmitted: _apply,
  );
}
