import 'package:material_ui/material_ui.dart';

/// Where [focusable], also lights up under focus and answers Enter and Space.
class HoverTarget extends StatefulWidget {
  const HoverTarget({
    super.key,
    required this.onPressed,
    required this.builder,
    this.focusable = true,
  });

  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, bool highlighted) builder;
  final bool focusable;

  @override
  State<HoverTarget> createState() => _HoverTargetState();
}

class _HoverTargetState extends State<HoverTarget> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final cursor = enabled
        ? SystemMouseCursors.click
        : SystemMouseCursors.basic;
    final target = GestureDetector(
      onTap: widget.onPressed,
      child: widget.builder(context, _hovered || _focused),
    );
    if (!widget.focusable) {
      return MouseRegion(
        cursor: cursor,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: target,
      );
    }
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: cursor,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed?.call();
            return null;
          },
        ),
      },
      child: target,
    );
  }
}
