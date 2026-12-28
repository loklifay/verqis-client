import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// Above this text scale a row of tiles stops fitting its labels.
const double _largeTextScale = 1.3;

bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > _largeTextScale;

/// Two or three blocks side by side at equal width and the height of the
/// tallest, stacked instead once a block would be narrower than
/// [minChildWidth] or the text is large.
class AppEvenRow extends StatelessWidget {
  const AppEvenRow({
    required this.children,
    this.minChildWidth = defaultMinChildWidth,
    super.key,
  });

  final List<Widget> children;
  final double minChildWidth;

  static const double defaultMinChildWidth = 120;

  /// Whether [count] blocks fit side by side in [width].
  static bool fits(
    BuildContext context, {
    required double width,
    required int count,
    double minChildWidth = defaultMinChildWidth,
  }) {
    if (isLargeText(context)) return false;
    final gap = context.spacing.sm;
    return (width - gap * (count - 1)) / count >= minChildWidth;
  }

  @override
  Widget build(BuildContext context) {
    final gap = context.spacing.sm;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!fits(
          context,
          width: constraints.maxWidth,
          count: children.length,
          minChildWidth: minChildWidth,
        )) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: gap,
            children: children,
          );
        }
        final cell =
            (constraints.maxWidth - gap * (children.length - 1)) /
            children.length;
        return _CellWidth(
          width: cell,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: [for (final child in children) Expanded(child: child)],
            ),
          ),
        );
      },
    );
  }

  /// The width each block gets side by side, so a block can lay itself out for
  /// it where an intrinsic height forbids measuring. Null outside such a row.
  static double? cellWidthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CellWidth>()?.width;
}

class _CellWidth extends InheritedWidget {
  const _CellWidth({required this.width, required super.child});

  final double width;

  @override
  bool updateShouldNotify(_CellWidth oldWidget) => width != oldWidget.width;
}
