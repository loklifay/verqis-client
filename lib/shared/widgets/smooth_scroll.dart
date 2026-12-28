import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// Sits inside the scrollable, so its listener wins the pointer signal before
/// the scrollable can jump. Glides via `jumpTo` on a ticker: `animateTo` marks
/// the position as scrolling, whose `IgnorePointer` would take the next notch.
class SmoothScroll extends StatefulWidget {
  const SmoothScroll({
    required this.controller,
    required this.child,
    super.key,
  });

  static const Duration duration = Duration(milliseconds: 140);

  final ScrollController controller;
  final Widget child;

  @override
  State<SmoothScroll> createState() => _SmoothScrollState();
}

class _SmoothScrollState extends State<SmoothScroll>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: SmoothScroll.duration,
  )..addListener(_apply);

  double _from = 0;
  double _to = 0;

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  void _apply() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    final value = Curves.easeOutCubic.transform(_glide.value);
    position.jumpTo(
      (_from + (_to - _from) * value).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _onPointerDown(PointerDownEvent event) => _glide.stop();

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (position.maxScrollExtent <= 0) return;

    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final base = _glide.isAnimating ? _to : position.pixels;
      final target = (base + event.scrollDelta.dy).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (target == position.pixels) return;

      if (context.motion.isInstant) {
        position.jumpTo(target);
        return;
      }

      _from = position.pixels;
      _to = target;
      _glide.forward(from: 0);
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    // Translucent, so the empty parts of a screen answer the wheel too.
    behavior: HitTestBehavior.translucent,
    onPointerSignal: _onSignal,
    onPointerDown: _onPointerDown,
    child: widget.child,
  );
}
