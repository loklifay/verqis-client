import 'package:flutter/widgets.dart';

import '../../app/theme/tokens/tokens.dart';

/// An outline around [child] while a keyboard or a remote has put focus on the
/// focusable right under it. A pointer never sees it, and a focusable nested
/// deeper, such as a row's switch, is not this ring's.
class FocusRing extends StatefulWidget {
  const FocusRing({
    required this.child,
    this.borderRadius,
    this.circle = false,
    super.key,
  });

  final Widget child;

  /// The child's own corners, [AppRadii.md] when null.
  final BorderRadius? borderRadius;

  final bool circle;

  static const double width = 2;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final FocusNode _node = FocusNode(
    debugLabel: 'FocusRing',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _ringed = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance
      ..addListener(_update)
      ..addHighlightModeListener(_onHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance
      ..removeListener(_update)
      ..removeHighlightModeListener(_onHighlightMode);
    _node.dispose();
    super.dispose();
  }

  void _onHighlightMode(FocusHighlightMode mode) => _update();

  void _update() {
    final manager = FocusManager.instance;
    final ringed =
        manager.highlightMode == FocusHighlightMode.traditional &&
        identical(manager.primaryFocus?.parent, _node);
    if (ringed != _ringed && mounted) setState(() => _ringed = ringed);
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    includeSemantics: false,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _ringed
          ? BoxDecoration(
              border: Border.all(
                color: context.colors.accentText,
                width: FocusRing.width,
              ),
              shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: widget.circle
                  ? null
                  : widget.borderRadius ?? context.radii.mdAll,
            )
          : const BoxDecoration(),
      child: widget.child,
    ),
  );
}
