import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_pressable.dart';
import 'text_measure.dart';

/// A paragraph cut to [maxLines], with a switch under it to show the rest and
/// fold it again. The switch shows only when something is cut.
class AppFoldedText extends StatefulWidget {
  const AppFoldedText(
    this.text, {
    required this.style,
    this.maxLines = 3,
    super.key,
  });

  final String text;
  final TextStyle style;
  final int maxLines;

  @override
  State<AppFoldedText> createState() => _AppFoldedTextState();
}

class _AppFoldedTextState extends State<AppFoldedText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cut = exceedsLines(
          context,
          widget.text,
          widget.style,
          maxLines: widget.maxLines,
          maxWidth: constraints.maxWidth,
        );
        final folded = cut && !_open;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.text,
              style: widget.style,
              maxLines: folded ? widget.maxLines : null,
              overflow: folded ? TextOverflow.ellipsis : null,
            ),
            if (cut)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  button: true,
                  expanded: _open,
                  child: AppPressable(
                    borderRadius: context.radii.smAll,
                    onTap: () => setState(() => _open = !_open),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _open ? l10n.commonShowLess : l10n.commonShowAll,
                            style: context.typography.label.copyWith(
                              color: colors.accentText,
                            ),
                          ),
                          SizedBox(width: spacing.xs),
                          Icon(
                            _open ? AppIcons.collapse : AppIcons.expand,
                            size: AppIconSize.sm,
                            color: colors.accentText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
