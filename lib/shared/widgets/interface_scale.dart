import 'package:flutter/widgets.dart';

/// Lays [child] out in a window [scale] times smaller and paints it [scale]
/// times larger. Wraps at every scale, 1 included, as a changing tree shape
/// would lose every screen's state.
class InterfaceScale extends StatelessWidget {
  const InterfaceScale({required this.scale, required this.child, super.key});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size / scale;

    return MediaQuery(
      data: media.copyWith(
        size: size,
        devicePixelRatio: media.devicePixelRatio * scale,
        padding: media.padding / scale,
        viewPadding: media.viewPadding / scale,
        viewInsets: media.viewInsets / scale,
        systemGestureInsets: media.systemGestureInsets / scale,
      ),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(size: size, child: child),
      ),
    );
  }
}
