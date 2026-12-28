import 'package:material_ui/material_ui.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import 'accent_sliders.dart';
import 'app_sheet.dart';
import 'app_text_field.dart';

/// Any colour, lightness included: unlike the accent, a colour of a theme of
/// one's own is taken as it is. [onPicked] hears a released slider or an
/// entered code. [noticeFor] is asked on every move and never stops a choice.
Future<void> showColorPicker({
  required BuildContext context,
  required String title,
  required Color initial,
  required ValueChanged<Color> onPicked,
  String? Function(Color color)? noticeFor,
}) => showAppSheet<void>(
  context: context,
  title: title,
  builder: (context) =>
      _ColorPicker(initial: initial, onPicked: onPicked, noticeFor: noticeFor),
);

class _ColorPicker extends StatefulWidget {
  const _ColorPicker({
    required this.initial,
    required this.onPicked,
    required this.noticeFor,
  });

  final Color initial;
  final ValueChanged<Color> onPicked;
  final String? Function(Color color)? noticeFor;

  @override
  State<_ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<_ColorPicker> {
  late HSLColor _color = HSLColor.fromColor(widget.initial);
  late final TextEditingController _hex = TextEditingController(
    text: formatAccentHex(widget.initial),
  );
  final FocusNode _hexFocus = FocusNode();
  String? _error;

  /// The code last reported, so that Enter and then leaving the field report
  /// it once.
  late String _reported = formatAccentHex(widget.initial);

  @override
  void initState() {
    super.initState();
    _hexFocus.addListener(_leaveField);
  }

  @override
  void dispose() {
    _hexFocus.removeListener(_leaveField);
    _hex.dispose();
    _hexFocus.dispose();
    super.dispose();
  }

  void _leaveField() {
    if (!_hexFocus.hasFocus && mounted) _enter(_hex.text);
  }

  void _move(HSLColor color) {
    setState(() {
      _color = color;
      _error = null;
    });
    // Even in focus: leaving the field would bring the old code back.
    _hex.text = formatAccentHex(color.toColor());
  }

  void _commit() => _report(_color.toColor());

  void _report(Color color) {
    _reported = formatAccentHex(color);
    widget.onPicked(color);
  }

  void _enter(String input) {
    final entered = parseHexColor(input);
    if (entered == null) {
      setState(
        () => _error = AppLocalizations.of(context).appearanceHexInvalid,
      );
      return;
    }
    setState(() {
      _error = null;
      _color = HSLColor.fromColor(entered);
    });
    if (formatAccentHex(entered) != _reported) _report(entered);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final color = _color;
    final notice = widget.noticeFor?.call(color.toColor());

    LinearGradient across(HSLColor Function(double t) at) => LinearGradient(
      colors: [for (var stop = 0; stop <= 12; stop++) at(stop / 12).toColor()],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: kMinInteractiveDimension,
          decoration: BoxDecoration(
            color: color.toColor(),
            borderRadius: context.radii.mdAll,
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: spacing.xl + spacing.sm),
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            child: Text(
              notice ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.typography.label.copyWith(
                color: context.colors.warning,
              ),
            ),
          ),
        ),
        AppSliderLabel(
          title: l10n.appearanceHue,
          value: l10n.appearanceHueValue(color.hue.round()),
        ),
        AppGradientSlider(
          value: color.hue,
          maximum: 360,
          gradient: across((t) => color.withHue(t * 360)),
          semanticLabel: l10n.appearanceHue,
          semanticValue: l10n.appearanceHueValue(color.hue.round()),
          onChanged: (hue) => _move(color.withHue(hue)),
          onCommitted: (_) => _commit(),
        ),
        SizedBox(height: spacing.lg),
        AppSliderLabel(
          title: l10n.appearanceSaturation,
          value: l10n.appearanceSaturationValue(
            (color.saturation * 100).round(),
          ),
        ),
        AppGradientSlider(
          value: color.saturation,
          maximum: 1,
          gradient: across(color.withSaturation),
          semanticLabel: l10n.appearanceSaturation,
          semanticValue: l10n.appearanceSaturationValue(
            (color.saturation * 100).round(),
          ),
          onChanged: (saturation) => _move(color.withSaturation(saturation)),
          onCommitted: (_) => _commit(),
        ),
        SizedBox(height: spacing.lg),
        AppSliderLabel(
          title: l10n.appearanceLightness,
          value: l10n.appearanceSaturationValue(
            (color.lightness * 100).round(),
          ),
        ),
        AppGradientSlider(
          value: color.lightness,
          maximum: 1,
          gradient: across(color.withLightness),
          semanticLabel: l10n.appearanceLightness,
          semanticValue: l10n.appearanceSaturationValue(
            (color.lightness * 100).round(),
          ),
          onChanged: (lightness) => _move(color.withLightness(lightness)),
          onCommitted: (_) => _commit(),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          header: l10n.appearanceHex,
          controller: _hex,
          focusNode: _hexFocus,
          errorText: _error,
          monospace: true,
          textInputAction: TextInputAction.done,
          onSubmitted: _enter,
        ),
      ],
    );
  }
}
