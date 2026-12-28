import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_bleed.dart';
import 'app_even_row.dart';
import 'app_pressable.dart';
import 'app_reveal.dart';
import 'app_selection.dart';
import 'chosen_row.dart';
import 'private_text.dart';
import 'raised_ground.dart';
import 'text_measure.dart';

@immutable
class AppChoice<T> {
  const AppChoice({
    required this.value,
    required this.title,
    this.caption,
    this.description,
    this.figure,
    this.icon,
    this.leading,
    this.titlePrivacy,
    this.captionPrivacy,
    this.descriptionPrivacy,
    this.enabled = true,
  });

  final T value;
  final String title;

  /// Under the title of a row whether chosen or not: the fact the choices are
  /// compared by. Tiles have none.
  final String? caption;

  /// A short reading at the end of a row's title line, such as a measured
  /// time. It never wraps, the title does. Tiles have none.
  final String? figure;

  /// Shown under the chosen one only, or always under a disabled one.
  final String? description;

  final IconData? icon;

  /// The mark of the thing chosen, such as a server icon, not a row glyph.
  final Widget? leading;

  /// Covering only the row would leave the whole picker list one tap away.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? captionPrivacy;
  final PrivacyCategory? descriptionPrivacy;

  /// A disabled choice is still drawn, with its description saying what would
  /// enable it.
  final bool enabled;
}

/// Two or three short choices as tiles in a row, the chosen one raised with an
/// accent bar and its description under the row. Too narrow or large text
/// gives an [AppChoiceList]. Carries its own inset.
class AppChoiceTiles<T> extends StatelessWidget {
  const AppChoiceTiles({
    required this.choices,
    required this.value,
    required this.onChanged,
    this.flush = false,
    super.key,
  }) : assert(
         choices.length >= 2 && choices.length <= 3,
         'Four or more choices are an AppChoiceList',
       );

  final List<AppChoice<T>> choices;
  final T value;
  final ValueChanged<T>? onChanged;

  /// On a stage, whose padding already insets what stands on it.
  final bool flush;

  /// Two tiles carry the icon beside the title, three above it.
  static const double _minTileWidthBeside = 140;
  static const double _minTileWidthAbove = 96;

  /// A title broken over two lines reads as two words apart: rows say it
  /// whole.
  bool _titlesFit(BuildContext context, double width) {
    final spacing = context.spacing;
    final beside = choices.length == 2;
    final tile =
        (width - spacing.sm * (choices.length - 1)) / choices.length -
        2 * spacing.md;
    final style = beside ? context.typography.body : context.typography.label;
    return choices.every((choice) {
      final marked = beside && (choice.icon != null || choice.leading != null);
      final room = tile - (marked ? AppIconSize.md + spacing.sm : 0);
      return lineWidthOf(context, choice.title, style) <= room;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth - (flush ? 0 : 2 * context.spacing.md);
      final fits =
          AppEvenRow.fits(
            context,
            width: width,
            count: choices.length,
            minChildWidth: choices.length == 2
                ? _minTileWidthBeside
                : _minTileWidthAbove,
          ) &&
          _titlesFit(context, width);
      return fits
          ? _TileRow<T>(
              choices: choices,
              value: value,
              onChanged: onChanged,
              flush: flush,
            )
          : AppChoiceList<T>(
              choices: choices,
              value: value,
              onChanged: onChanged,
              flush: flush,
            );
    },
  );
}

class _TileRow<T> extends StatefulWidget {
  const _TileRow({
    required this.choices,
    required this.value,
    required this.onChanged,
    required this.flush,
  });

  final List<AppChoice<T>> choices;
  final T value;
  final ValueChanged<T>? onChanged;
  final bool flush;

  @override
  State<_TileRow<T>> createState() => _TileRowState<T>();
}

class _TileRowState<T> extends State<_TileRow<T>>
    with SingleTickerProviderStateMixin, _FollowedSelection<_TileRow<T>> {
  @override
  int get _count => widget.choices.length;

  @override
  int get _selected =>
      widget.choices.indexWhere((choice) => choice.value == widget.value);

  @override
  void didUpdateWidget(_TileRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow(
      oldWidget.choices.indexWhere((choice) => choice.value == oldWidget.value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final motion = context.motion;
    final choices = widget.choices;
    final callback = widget.onChanged;
    final selected = _selected;
    final description = selected < 0 ? null : choices[selected].description;

    final tiles = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusTraversalGroup(
          child: _FillFollow(
            target: selected < 0 ? null : _keys[selected],
            fill: _liftOf(context),
            bar: colors.accent,
            radius: context.radii.mdAll,
            progress: _flow,
            trail: _trail,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, choice) in choices.indexed) ...[
                    if (index > 0) SizedBox(width: spacing.sm),
                    Expanded(
                      child: _ChoiceSemantics(
                        selected: index == selected,
                        enabled: choice.enabled,
                        child: AppPressable(
                          onTap: callback == null || !choice.enabled
                              ? null
                              : () => callback(choice.value),
                          child: KeyedSubtree(
                            key: _keys[index],
                            child: _Tile(
                              choice: choice,
                              selected: index == selected,
                              beside: choices.length == 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: motion.select,
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.topStart,
            children: [...previous, ?current],
          ),
          child: description == null
              ? SizedBox.shrink(key: ValueKey<int>(selected))
              : Padding(
                  key: ValueKey<int>(selected),
                  padding: EdgeInsetsDirectional.only(
                    top: spacing.md,
                    start: spacing.xs,
                    end: spacing.xs,
                  ),
                  child: _Description(
                    text: description,
                    privacy: choices[selected].descriptionPrivacy,
                    color: colors.textSecondary,
                  ),
                ),
        ),
      ],
    );
    return widget.flush
        ? tiles
        : Padding(padding: EdgeInsets.all(spacing.md), child: tiles);
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.choice,
    required this.selected,
    required this.beside,
  });

  final AppChoice<Object?> choice;
  final bool selected;

  final bool beside;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;

    return _Chosen(
      selected: selected,
      builder: (context, on) {
        final glyph = _Mark._of(
          choice: choice,
          color: Color.lerp(colors.textSecondary, colors.accentText, on),
        );
        // Swells as the fill pours in or out, and settles where it began.
        final mark = glyph == null
            ? null
            : Transform.scale(
                scale: 1 + 0.15 * math.sin(math.pi * on),
                child: glyph,
              );
        final title = _Title(
          choice: choice,
          style: _chosenWeight(
            beside ? typography.body : typography.label,
            on,
          ).copyWith(color: colors.textPrimary),
        );
        return Opacity(
          opacity: choice.enabled || selected ? 1 : controlDisabledOpacity,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsets.all(spacing.md),
              child: beside
                  ? Row(
                      children: [
                        ?mark,
                        if (mark != null) SizedBox(width: spacing.sm),
                        Expanded(child: title),
                      ],
                    )
                  : switch (mark) {
                      final Widget mark => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          mark,
                          SizedBox(height: spacing.lg),
                          const Spacer(),
                          title,
                        ],
                      ),
                      null => Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: title,
                      ),
                    },
            ),
          ),
        );
      },
    );
  }
}

/// Choices as rows, the chosen one a [ChosenRow] with its description
/// unfolded inside. The raised ground and its bar travel to what was chosen.
/// Carries its own inset.
class AppChoiceList<T> extends StatefulWidget {
  const AppChoiceList({
    required this.choices,
    required this.value,
    required this.onChanged,
    this.flush = false,
    super.key,
  });

  final List<AppChoice<T>> choices;
  final T value;
  final ValueChanged<T>? onChanged;

  /// Among other content inset by `spacing.lg`, such as fields on a card or a
  /// stage: the rows reach out across that inset, so their text stands on the
  /// line of the rest.
  final bool flush;

  @override
  State<AppChoiceList<T>> createState() => _AppChoiceListState<T>();
}

class _AppChoiceListState<T> extends State<AppChoiceList<T>>
    with SingleTickerProviderStateMixin, _FollowedSelection<AppChoiceList<T>> {
  @override
  int get _count => widget.choices.length;

  @override
  int get _selected =>
      widget.choices.indexWhere((choice) => choice.value == widget.value);

  @override
  void didUpdateWidget(AppChoiceList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow(
      oldWidget.choices.indexWhere((choice) => choice.value == oldWidget.value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final callback = widget.onChanged;
    final selected = _selected;
    final inset = context.spacing.xs;

    final list = FocusTraversalGroup(
      child: _FillFollow(
        target: selected < 0 ? null : _keys[selected],
        fill: _liftOf(context),
        bar: context.colors.accent,
        radius: context.radii.mdAll,
        progress: _flow,
        trail: _trail,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, choice) in widget.choices.indexed)
                _ChoiceLine(
                  choice: choice,
                  selected: index == selected,
                  onTap: callback == null || !choice.enabled
                      ? null
                      : () => callback(choice.value),
                  fillKey: _keys[index],
                ),
            ],
          ),
        ),
      ),
    );
    return widget.flush
        ? AppBleed(extent: context.spacing.lg, child: list)
        : list;
  }
}

/// One row of a choice, for a list that interleaves other rows or builds its
/// rows lazily. Its fill changes in place rather than travelling.
class AppChoiceRow<T> extends StatelessWidget {
  const AppChoiceRow({
    required this.choice,
    required this.selected,
    required this.onTap,
    this.flush = false,
    super.key,
  });

  final AppChoice<T> choice;
  final bool selected;
  final VoidCallback? onTap;

  /// As [AppChoiceList.flush].
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final line = _ChoiceLine(
      choice: choice,
      selected: selected,
      onTap: choice.enabled ? onTap : null,
      fillKey: null,
    );
    return flush ? AppBleed(extent: context.spacing.lg, child: line) : line;
  }
}

class _ChoiceLine extends StatelessWidget {
  const _ChoiceLine({
    required this.choice,
    required this.selected,
    required this.onTap,
    required this.fillKey,
  });

  final AppChoice<Object?> choice;
  final bool selected;
  final VoidCallback? onTap;

  /// Where a list paints the travelling fill, null paints this row's own.
  final GlobalKey? fillKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final radius = context.radii.mdAll;
    final key = fillKey;
    final caption = choice.caption;
    final description = choice.description;
    final figure = choice.figure;
    final unfolded = selected || !choice.enabled;

    final line = _Chosen(
      selected: selected,
      builder: (context, on) {
        final mark = _Mark._of(
          choice: choice,
          color: Color.lerp(colors.textSecondary, colors.accentText, on),
        );
        final title = _Title(
          choice: choice,
          style: _chosenWeight(
            typography.body,
            on,
          ).copyWith(color: colors.textPrimary),
        );
        final content = Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacing.lg - spacing.xs,
            vertical: spacing.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (mark != null) ...[mark, SizedBox(width: spacing.md)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (figure == null)
                      title
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(child: title),
                          SizedBox(width: spacing.md),
                          Text(
                            figure,
                            maxLines: 1,
                            style: typography.label.copyWith(
                              color: colors.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    if (caption != null)
                      _Description(
                        text: caption,
                        privacy: choice.captionPrivacy,
                        color: colors.textSecondary,
                      ),
                    if (description != null)
                      AppReveal(
                        child: unfolded
                            ? Padding(
                                padding: EdgeInsets.only(top: spacing.xs),
                                child: _Description(
                                  text: description,
                                  privacy: choice.descriptionPrivacy,
                                  color: colors.textSecondary,
                                ),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
        return ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: key == null
              ? ChosenRow(
                  on: selected,
                  ground: _liftOf(context),
                  child: content,
                )
              : content,
        );
      },
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
      child: _ChoiceSemantics(
        selected: selected,
        enabled: choice.enabled,
        child: Opacity(
          // A chosen option stays readable even when it can no longer be chosen.
          opacity: choice.enabled || selected ? 1 : controlDisabledOpacity,
          child: AppPressable(
            onTap: onTap,
            borderRadius: radius,
            child: key == null ? line : KeyedSubtree(key: key, child: line),
          ),
        ),
      ),
    );
  }
}

/// One of a mutually exclusive group, as a radio button is.
class _ChoiceSemantics extends StatelessWidget {
  const _ChoiceSemantics({
    required this.selected,
    required this.enabled,
    required this.child,
  });

  final bool selected;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    selected: selected,
    enabled: enabled,
    child: child,
  );
}

/// [style] carried [on] of the way to the semibold of a chosen name.
TextStyle _chosenWeight(TextStyle style, double on) {
  final from = (style.fontWeight ?? FontWeight.normal).value.toDouble();
  final weight = lerpDouble(from, FontWeight.w600.value, on) ?? from;
  return style.copyWith(
    fontWeight: FontWeight.lerp(style.fontWeight, FontWeight.w600, on),
    fontVariations: [FontVariation('wght', weight)],
  );
}

/// How far [selected] has gone into the accent, 0 to 1, over `motion.select`.
class _Chosen extends StatelessWidget {
  const _Chosen({required this.selected, required this.builder});

  final bool selected;
  final Widget Function(BuildContext context, double on) builder;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: motion.select,
      curve: motion.standard,
      builder: (context, on, _) => builder(context, on),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark._({required this.choice, required this.color});

  final AppChoice<Object?> choice;
  final Color? color;

  /// Null where the choice has neither an icon nor a picture.
  static Widget? _of({
    required AppChoice<Object?> choice,
    required Color? color,
  }) => choice.leading == null && choice.icon == null
      ? null
      : _Mark._(choice: choice, color: color);

  /// A picture takes the fill's colour as its ambient icon and text colour.
  @override
  Widget build(BuildContext context) => switch (choice.leading) {
    final Widget picture => IconTheme.merge(
      data: IconThemeData(color: color),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: color),
        child: picture,
      ),
    ),
    null => Icon(choice.icon, size: AppIconSize.md, color: color),
  };
}

class _Title extends StatelessWidget {
  const _Title({required this.choice, required this.style});

  final AppChoice<Object?> choice;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => switch (choice.titlePrivacy) {
    final PrivacyCategory category => PrivateText(
      choice.title,
      category: category,
      style: style,
      overflow: TextOverflow.ellipsis,
    ),
    null => Text(choice.title, style: style),
  };
}

class _Description extends StatelessWidget {
  const _Description({
    required this.text,
    required this.privacy,
    required this.color,
  });

  final String text;
  final PrivacyCategory? privacy;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = context.typography.label.copyWith(color: color);
    final Widget line = switch (privacy) {
      final PrivacyCategory category => PrivateText(
        text,
        category: category,
        style: style,
        overflow: TextOverflow.ellipsis,
      ),
      null => Text(text, style: style),
    };
    return SizedBox(width: double.infinity, child: line);
  }
}

/// On or off, for picking several where [AppChoiceTiles] picks one: on is
/// filled with the accent. Laid out by [AppToggleGrid].
class AppToggleTile extends StatelessWidget {
  const AppToggleTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.description,
    super.key,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Up to two lines.
  final String? description;

  static const int _descriptionLines = 2;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final motion = context.motion;
    final radius = context.radii.mdAll;
    final callback = onChanged;
    final note = description;

    return Semantics(
      toggled: value,
      enabled: callback != null,
      child: Opacity(
        opacity: callback == null ? controlDisabledOpacity : 1,
        child: AppPressable(
          borderRadius: radius,
          onTap: callback == null ? null : () => callback(!value),
          child: AnimatedContainer(
            duration: motion.select,
            curve: motion.standard,
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            padding: EdgeInsets.all(spacing.md),
            decoration: BoxDecoration(
              color: value ? colors.accent : _liftOf(context),
              borderRadius: radius,
            ),
            child: _Chosen(
              selected: value,
              builder: (context, on) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        icon,
                        size: AppIconSize.md,
                        color: Color.lerp(
                          colors.textSecondary,
                          colors.onAccent,
                          on,
                        ),
                      ),
                      SizedBox(width: spacing.sm),
                      Expanded(
                        child: Text(
                          title,
                          style: typography.body.copyWith(
                            color: Color.lerp(
                              colors.textPrimary,
                              colors.onAccent,
                              on,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (note != null) ...[
                    SizedBox(height: spacing.xs),
                    Text(
                      note,
                      maxLines: _descriptionLines,
                      overflow: TextOverflow.ellipsis,
                      style: typography.label.copyWith(
                        color: Color.lerp(
                          colors.textSecondary,
                          colors.onAccent,
                          on,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Equal cells in rows: two across on a phone, more on a wide window, one
/// under large text. Each row is as tall as its tallest cell.
class AppToggleGrid extends StatelessWidget {
  const AppToggleGrid({
    required this.children,
    this.minCellWidth = defaultMinCellWidth,
    super.key,
  });

  final List<Widget> children;
  final double minCellWidth;

  static const double defaultMinCellWidth = 160;

  /// Columns for [width]: never fewer than two unless the text is large.
  static int columnsFor(
    BuildContext context, {
    required double width,
    double minCellWidth = defaultMinCellWidth,
  }) {
    if (isLargeText(context)) return 1;
    final gap = context.spacing.sm;
    return math.max(2, ((width + gap) / (minCellWidth + gap)).floor());
  }

  @override
  Widget build(BuildContext context) {
    final gap = context.spacing.sm;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = columnsFor(
          context,
          width: constraints.maxWidth,
          minCellWidth: minCellWidth,
        );
        final rows = (children.length / columns).ceil();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var row = 0; row < rows; row++) ...[
              if (row > 0) SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var column = 0; column < columns; column++) ...[
                      if (column > 0) SizedBox(width: gap),
                      Expanded(
                        child: row * columns + column < children.length
                            ? children[row * columns + column]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Where the fill was last drawn, and where it set off from.
class _FillTrail {
  Rect? drawn;
  Rect? from;
}

mixin _FollowedSelection<W extends StatefulWidget>
    on State<W>, SingleTickerProviderStateMixin<W> {
  late final AnimationController _flow = AnimationController(
    vsync: this,
    value: 1,
  );
  final _FillTrail _trail = _FillTrail();
  List<GlobalKey> _keys = const [];

  int get _count;
  int get _selected;

  @override
  void initState() {
    super.initState();
    _keys = List.generate(_count, (_) => GlobalKey());
  }

  /// Sets the fill off from where it stands toward the new selection.
  void _follow(int before) {
    if (_keys.length != _count) {
      _keys = List.generate(_count, (_) => GlobalKey());
    }
    if (before == _selected) return;
    _trail.from = _trail.drawn;
    _flow
      ..duration = context.motion.flow
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }
}

/// Paints under its child the fill on [target] with a [ChosenRow]'s bar,
/// pouring there from where it stood: the leading edge runs ahead, the fill
/// thins while stretched, and the trailing edge catches up.
class _FillFollow extends SingleChildRenderObjectWidget {
  const _FillFollow({
    required this.target,
    required this.fill,
    required this.bar,
    required this.radius,
    required this.progress,
    required this.trail,
    required super.child,
  });

  final GlobalKey? target;
  final Color fill;
  final Color bar;
  final BorderRadius radius;
  final Animation<double> progress;
  final _FillTrail trail;

  @override
  _RenderFillFollow createRenderObject(BuildContext context) =>
      _RenderFillFollow(
        target: target,
        fill: fill,
        bar: bar,
        spacing: context.spacing,
        radii: context.radii,
        textDirection: Directionality.of(context),
        radius: radius,
        progress: progress,
        trail: trail,
        curve: context.motion.standard,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFillFollow renderObject,
  ) => renderObject
    ..target = target
    ..fill = fill
    ..bar = bar
    ..spacing = context.spacing
    ..radii = context.radii
    ..textDirection = Directionality.of(context)
    ..radius = radius
    ..progress = progress
    ..trail = trail
    ..curve = context.motion.standard;
}

class _RenderFillFollow extends RenderProxyBox {
  _RenderFillFollow({
    required this._target,
    required this._fill,
    required this._bar,
    required this._spacing,
    required this._radii,
    required this._textDirection,
    required this._radius,
    required this._progress,
    required this._trail,
    required this._curve,
  });

  GlobalKey? _target;
  set target(GlobalKey? value) {
    if (value == _target) return;
    _target = value;
    markNeedsPaint();
  }

  Color _fill;
  set fill(Color value) {
    if (value == _fill) return;
    _fill = value;
    markNeedsPaint();
  }

  Color _bar;
  set bar(Color value) {
    if (value == _bar) return;
    _bar = value;
    markNeedsPaint();
  }

  AppSpacing _spacing;
  set spacing(AppSpacing value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsPaint();
  }

  AppRadii _radii;
  set radii(AppRadii value) {
    if (value == _radii) return;
    _radii = value;
    markNeedsPaint();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsPaint();
  }

  BorderRadius _radius;
  set radius(BorderRadius value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  Animation<double> _progress;
  set progress(Animation<double> value) {
    if (value == _progress) return;
    if (attached) {
      _progress.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _progress = value;
    markNeedsPaint();
  }

  _FillTrail _trail;
  set trail(_FillTrail value) => _trail = value;

  Curve _curve;
  set curve(Curve value) => _curve = value;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress.removeListener(markNeedsPaint);
    super.detach();
  }

  Rect? _rectOf(GlobalKey? key) {
    final box = key?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(this),
      Offset.zero & box.size,
    );
  }

  Rect? _current() {
    final target = _rectOf(_target);
    final from = _trail.from;
    if (target == null || from == null || _progress.value >= 1) return target;
    final t = _progress.value;
    final lead = Interval(0, 0.55, curve: _curve).transform(t);
    final lag = Interval(0.3, 1, curve: _curve).transform(t);
    double edge(double start, double end, {required bool leads}) =>
        lerpDouble(start, end, leads ? lead : lag) ?? end;
    final right = target.center.dx >= from.center.dx;
    final down = target.center.dy >= from.center.dy;
    final across =
        (target.center.dx - from.center.dx).abs() >=
        (target.center.dy - from.center.dy).abs();
    final thin = _spacing.xs * (lead - lag).clamp(0.0, 1.0);
    return Rect.fromLTRB(
      edge(from.left, target.left, leads: !right) + (across ? 0 : thin),
      edge(from.top, target.top, leads: !down) + (across ? thin : 0),
      edge(from.right, target.right, leads: right) - (across ? 0 : thin),
      edge(from.bottom, target.bottom, leads: down) - (across ? thin : 0),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final rect = _current();
    _trail.drawn = rect;
    if (rect != null) {
      final shifted = rect.shift(offset);
      canvas.drawRRect(_radius.toRRect(shifted), Paint()..color = _fill);
      canvas.drawRRect(
        ChosenRow.barOf(
          shifted,
          spacing: _spacing,
          radii: _radii,
          textDirection: _textDirection,
        ),
        Paint()..color = _bar,
      );
    }
    super.paint(context, offset);
  }
}

/// The step a chosen option takes above its ground: on a raised modal the
/// raised tone would vanish into it.
Color _liftOf(BuildContext context) => RaisedGround.of(context)
    ? context.colors.raisedLift
    : context.colors.surfaceRaised;
