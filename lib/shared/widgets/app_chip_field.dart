import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_glyph_button.dart';
import 'app_text_field.dart';
import 'private_text.dart';

/// A list kept as chips over the field that adds to it. Enter or the tick
/// hands [controller]'s text to [onSubmitted]. The caller takes what it accepts
/// and leaves the rest typed.
class AppChipField extends StatefulWidget {
  const AppChipField({
    required this.chips,
    required this.onRemove,
    required this.controller,
    required this.onSubmitted,
    this.onChanged,
    this.hint,
    this.errorText,
    this.monospace = false,
    this.privacy,
    this.inputFormatters,
    super.key,
  });

  final List<String> chips;
  final ValueChanged<String> onRemove;
  final TextEditingController controller;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String>? onChanged;
  final String? hint;
  final String? errorText;
  final bool monospace;
  final PrivacyCategory? privacy;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<AppChipField> createState() => _AppChipFieldState();
}

class _AppChipFieldState extends State<AppChipField> {
  final FocusNode _focus = FocusNode(debugLabel: 'AppChipField');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    super.dispose();
  }

  void _onFocus() => setState(() {});

  /// Enter would let the focus go, and the next entry usually follows.
  void _submit(String text) {
    widget.onSubmitted(text);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final error = widget.errorText;
    final border = switch ((error, _focus.hasFocus)) {
      (final String _, _) => Border.all(color: colors.danger),
      (_, true) => Border.all(color: colors.accentText),
      _ => null,
    };
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.all(spacing.xs),
          decoration: BoxDecoration(
            color: colors.surfaceSunken,
            borderRadius: context.radii.mdAll,
            border: border,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.chips.isNotEmpty)
                Wrap(
                  spacing: spacing.xs,
                  children: [
                    for (final chip in widget.chips)
                      _Chip(
                        text: chip,
                        monospace: widget.monospace,
                        privacy: widget.privacy,
                        onRemove: () => widget.onRemove(chip),
                      ),
                  ],
                ),
              AppTextField(
                bare: true,
                controller: widget.controller,
                focusNode: _focus,
                hint: widget.hint,
                monospace: widget.monospace,
                privacy: widget.privacy,
                inputFormatters: widget.inputFormatters,
                onChanged: widget.onChanged,
                onSubmitted: _submit,
                suffix: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: widget.controller,
                  builder: (context, value, _) => value.text.trim().isEmpty
                      ? const SizedBox.shrink()
                      : AppGlyphButton(
                          icon: AppIcons.check,
                          color: colors.accentText,
                          tooltip: l10n.commonAdd,
                          onPressed: () => _submit(value.text),
                        ),
                ),
              ),
            ],
          ),
        ),
        if (error != null) ...[
          SizedBox(height: spacing.xs),
          Text(
            error,
            style: context.typography.label.copyWith(color: colors.danger),
          ),
        ],
      ],
    );
  }
}

/// The cross keeps a full press target and overhangs the pill drawn under the
/// text, so the row of chips is as tall as the target rather than the pill.
class _Chip extends StatelessWidget {
  const _Chip({
    required this.text,
    required this.monospace,
    required this.privacy,
    required this.onRemove,
  });

  final String text;
  final bool monospace;
  final PrivacyCategory? privacy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    return CustomPaint(
      painter: _PillPainter(
        color: colors.surfaceRaised,
        height: kMinInteractiveDimension - spacing.md,
        radius: context.radii.pill,
        overhang: (kMinInteractiveDimension - AppIconSize.sm) / 2 - spacing.sm,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: spacing.md),
          PrivateText(
            text,
            category: privacy,
            style: (monospace ? typography.mono : typography.body).copyWith(
              color: colors.textPrimary,
            ),
          ),
          AppGlyphButton(
            icon: AppIcons.close,
            color: colors.textSecondary,
            size: AppIconSize.sm,
            tooltip: AppLocalizations.of(context).commonDelete,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _PillPainter extends CustomPainter {
  const _PillPainter({
    required this.color,
    required this.height,
    required this.radius,
    required this.overhang,
  });

  final Color color;
  final double height;
  final double radius;

  /// How far the cross's target reaches past the pill's end.
  final double overhang;

  @override
  void paint(Canvas canvas, Size size) {
    final top = (size.height - height) / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, top, size.width - overhang, height),
        Radius.circular(radius),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_PillPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.height != height ||
      oldDelegate.radius != radius ||
      oldDelegate.overhang != overhang;
}
