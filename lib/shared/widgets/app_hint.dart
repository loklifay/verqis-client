import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_pressable.dart';
import 'app_reveal.dart';
import 'private_text.dart';

/// A quiet line explaining what is around it, unfolding [text] in place.
/// What needs attention or action is an `AppBanner`.
class AppHint extends ConsumerStatefulWidget {
  const AppHint({
    required this.title,
    this.text,
    this.textPrivacy,
    this.rememberAs,
    super.key,
  });

  final String title;
  final String? text;

  /// Covers the unfolded [text] where it shows values rather than explains.
  final PrivacyCategory? textPrivacy;

  /// Keeps the hint unfolded for the session. A literal, since the text
  /// changes with the language.
  final String? rememberAs;

  @override
  ConsumerState<AppHint> createState() => _AppHintState();
}

class _AppHintState extends ConsumerState<AppHint> {
  bool _local = false;

  bool get _open {
    final name = widget.rememberAs;
    return name == null
        ? _local
        : ref.watch(_unfoldedNotesProvider).contains(name);
  }

  void _toggle() {
    final name = widget.rememberAs;
    if (name == null) {
      setState(() => _local = !_local);
      return;
    }
    ref.read(_unfoldedNotesProvider.notifier).toggle(name);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final style = context.typography.label.copyWith(
      color: colors.textSecondary,
    );
    final paragraph = widget.text;

    final line = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.xs,
        vertical: spacing.xs,
      ),
      child: Row(
        children: [
          Icon(AppIcons.info, size: AppIconSize.sm, color: colors.textMuted),
          SizedBox(width: spacing.sm),
          Expanded(child: Text(widget.title, style: style)),
          if (paragraph != null) ...[
            SizedBox(width: spacing.sm),
            Icon(
              _open ? AppIcons.collapse : AppIcons.expand,
              size: AppIconSize.sm,
              color: colors.textMuted,
            ),
          ],
        ],
      ),
    );
    if (paragraph == null) return line;

    final open = _open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: AppPressable(
            onTap: _toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: line,
              ),
            ),
          ),
        ),
        AppReveal(
          child: open
              ? Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: spacing.xs + AppIconSize.sm + spacing.sm,
                    end: spacing.xs,
                    bottom: spacing.sm,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: PrivateText(
                      paragraph,
                      category: widget.textPrivacy,
                      style: style,
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// For the session only.
final _unfoldedNotesProvider = NotifierProvider<_UnfoldedNotes, Set<String>>(
  _UnfoldedNotes.new,
);

class _UnfoldedNotes extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void toggle(String name) => state = state.contains(name)
      ? (state.toSet()..remove(name))
      : (state.toSet()..add(name));
}
