import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/privacy_providers.dart';

/// Dots of the same length, as a blur is partly reversible from a paused frame.
/// Held down, the value shows only while held. A double tap reveals it,
/// selectable, until a second double tap or the screen is left.
class PrivateText extends ConsumerStatefulWidget {
  const PrivateText(
    this.value, {
    required this.category,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.selectable = false,
    this.revealable = true,
    super.key,
  });

  /// A cap: more dots say nothing more and would wrap.
  static const int maximumDots = 24;

  /// Runes, so a covered Cyrillic name keeps its length.
  static String dotsFor(String value) =>
      '•' * value.runes.length.clamp(1, maximumDots);

  /// [value] as [category] leaves it, for a label that is no text of its own:
  /// a tooltip, a sentence, what a screen reader hears.
  static String textOf(
    WidgetRef ref,
    String value,
    PrivacyCategory? category,
  ) => category != null && ref.watch(privacyHidesProvider(category))
      ? dotsFor(value)
      : value;

  final String value;

  /// Null for text that is not about this device.
  final PrivacyCategory? category;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  /// Offered only while nothing is hidden: the selection would carry the value.
  final bool selectable;

  /// False under a row that answers a tap: a double tap would hold that tap
  /// back by the double-tap timeout. Holding still shows the value.
  final bool revealable;

  @override
  ConsumerState<PrivateText> createState() => _PrivateTextState();
}

class _PrivateTextState extends ConsumerState<PrivateText> {
  bool _held = false;

  /// Kept apart from [_held]: a peek lasts the press, this lasts the screen.
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final covers =
        category != null && ref.watch(privacyHidesProvider(category));
    final hidden = covers && !_held && !_revealed;

    if (!hidden) {
      // Revealed or never covered: the value may be selected and copied.
      final selectable = widget.selectable || _revealed;
      final text = selectable
          ? SelectableText(
              widget.value,
              style: widget.style,
              maxLines: widget.maxLines,
              textAlign: widget.textAlign,
            )
          : Text(
              widget.value,
              style: widget.style,
              maxLines: widget.maxLines,
              overflow: widget.overflow,
              textAlign: widget.textAlign,
            );
      if (_held) return _hold(text);
      if (_revealed) {
        return GestureDetector(
          onDoubleTap: () => setState(() => _revealed = false),
          child: text,
        );
      }
      return text;
    }

    return _hold(
      Text(
        PrivateText.dotsFor(widget.value),
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        textAlign: widget.textAlign,
      ),
      onDoubleTap: widget.revealable
          ? () => setState(() => _revealed = true)
          : null,
    );
  }

  Widget _hold(Widget child, {VoidCallback? onDoubleTap}) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onDoubleTap: onDoubleTap,
    onLongPressStart: (_) => setState(() => _held = true),
    onLongPressEnd: (_) => setState(() => _held = false),
    onLongPressCancel: () => setState(() => _held = false),
    child: child,
  );
}
