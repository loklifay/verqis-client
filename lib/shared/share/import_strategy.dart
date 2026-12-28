import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import '../widgets/app_button.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_reveal.dart';
import '../widgets/app_screen.dart';
import '../widgets/app_selection.dart';
import '../widgets/private_text.dart';
import '../widgets/app_modal.dart';

/// One box of the import question, ticked to begin with. While its [parent]
/// is off it is greyed out and not taken.
@immutable
final class ImportOption<T> {
  const ImportOption({
    required this.value,
    required this.label,
    this.parent,
    this.examples = const [],
    this.more = 0,
  });

  final T value;
  final String label;
  final T? parent;

  /// The first few values behind the box, opened on request. [more] counts the
  /// rest.
  final List<String> examples;
  final int more;
}

/// What [importExamples] shows of a part.
const int _exampleCount = 10;

/// The first [_exampleCount] of [values] and how many of the [count] are left
/// over. A lazy [values] is read no further than the last example.
({List<String> examples, int more}) importExamples(
  Iterable<String> values, {
  required int count,
}) {
  final examples = values.take(_exampleCount).toList();
  return (examples: examples, more: count - examples.length);
}

typedef ImportChoice<T> = ({bool replace, Set<T> chosen});

/// True replaces, false adds, null walks away. The answers are stacked: in most
/// of the nineteen locales they do not fit in a row. [notices] are said while
/// there is still a way out.
Future<bool?> askImportStrategy({
  required BuildContext context,
  required String title,
  required String message,
  required String appendLabel,
  required String replaceLabel,
  List<Widget> notices = const [],
}) async {
  final choice = await askImportChoice<Never>(
    context: context,
    title: title,
    message: message,
    appendLabel: appendLabel,
    replaceLabel: replaceLabel,
    notices: notices,
  );
  return choice?.replace;
}

/// [askImportStrategy] with [options] to tick. [ImportChoice.chosen] holds only
/// the boxes that count, so a child under an unticked parent is left out.
Future<ImportChoice<T>?> askImportChoice<T>({
  required BuildContext context,
  required String title,
  required String message,
  required String appendLabel,
  required String replaceLabel,
  List<Widget> notices = const [],
  List<ImportOption<T>> options = const [],
}) => showAppDialog<ImportChoice<T>>(
  context: context,
  builder: (context) => _ImportDialog<T>(
    title: title,
    message: message,
    appendLabel: appendLabel,
    replaceLabel: replaceLabel,
    notices: notices,
    options: options,
  ),
);

class _ImportDialog<T> extends StatefulWidget {
  const _ImportDialog({
    required this.title,
    required this.message,
    required this.appendLabel,
    required this.replaceLabel,
    required this.notices,
    required this.options,
  });

  final String title;
  final String message;
  final String appendLabel;
  final String replaceLabel;
  final List<Widget> notices;
  final List<ImportOption<T>> options;

  @override
  State<_ImportDialog<T>> createState() => _ImportDialogState<T>();
}

class _ImportDialogState<T> extends State<_ImportDialog<T>> {
  late final Set<T> _ticked = {
    for (final option in widget.options) option.value,
  };

  bool _counts(ImportOption<T> option) =>
      _ticked.contains(option.value) &&
      (option.parent == null || _ticked.contains(option.parent));

  Set<T> get _chosen => {
    for (final option in widget.options)
      if (_counts(option)) option.value,
  };

  bool get _anything => widget.options.isEmpty || _chosen.isNotEmpty;

  void _answer({required bool replace}) =>
      Navigator.of(context).pop((replace: replace, chosen: _chosen));

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return AppDialog(
      icon: AppIcons.download,
      title: widget.title,
      message: widget.message,
      // A direct child of the dialog's column, so a long list scrolls.
      content: Flexible(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final notice in widget.notices) ...[
                notice,
                SizedBox(height: spacing.lg),
              ],
              if (widget.options.isNotEmpty) ...[
                for (final option in widget.options)
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: option.parent == null ? 0 : spacing.lg,
                    ),
                    child: _OptionRow(
                      option: option,
                      ticked: _ticked.contains(option.value),
                      onChanged:
                          option.parent == null ||
                              _ticked.contains(option.parent)
                          ? (checked) => setState(
                              () => checked
                                  ? _ticked.add(option.value)
                                  : _ticked.remove(option.value),
                            )
                          : null,
                    ),
                  ),
                SizedBox(height: spacing.lg),
              ],
              AppButton(
                label: widget.appendLabel,
                onPressed: _anything ? () => _answer(replace: false) : null,
              ),
              SizedBox(height: spacing.sm),
              AppButton(
                label: widget.replaceLabel,
                variant: AppButtonVariant.danger,
                onPressed: _anything ? () => _answer(replace: true) : null,
              ),
            ],
          ),
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _OptionRow<T> extends StatefulWidget {
  const _OptionRow({
    required this.option,
    required this.ticked,
    required this.onChanged,
  });

  final ImportOption<T> option;
  final bool ticked;
  final ValueChanged<bool>? onChanged;

  @override
  State<_OptionRow<T>> createState() => _OptionRowState<T>();
}

class _OptionRowState<T> extends State<_OptionRow<T>> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final option = widget.option;
    final box = AppCheckboxTile(
      title: option.label,
      value: widget.ticked,
      onChanged: widget.onChanged,
    );
    if (option.examples.isEmpty) return box;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: box),
            AppIconButton(
              icon: _open ? AppIcons.collapse : AppIcons.expand,
              tooltip: l10n.importPreviewShow,
              onPressed: () => setState(() => _open = !_open),
            ),
          ],
        ),
        AppReveal(
          child: _open
              ? Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: context.spacing.lg,
                    bottom: context.spacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PrivateText(
                        option.examples.join('\n'),
                        category: PrivacyCategory.rules,
                        style: context.typography.mono.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                      if (option.more > 0)
                        Text(
                          l10n.importPreviewMore(option.more),
                          style: context.typography.label.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                    ],
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
