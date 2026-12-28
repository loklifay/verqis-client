import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import '../icons/app_icons.dart';
import 'app_text_field.dart';

/// Owns its controller, so a screen wanting only the query need not dispose one.
class SearchField extends StatefulWidget {
  const SearchField({
    required this.hint,
    required this.onQuery,
    this.query = '',
    this.monospace = false,
    this.focusNode,
    this.trailing,
    this.privacy,
    super.key,
  });

  final String hint;
  final ValueChanged<String> onQuery;

  /// Set where the searched text is monospace too.
  final bool monospace;

  /// The query outlives the field, which would otherwise disagree with it.
  final String query;

  final FocusNode? focusNode;

  /// What the query found, such as a count.
  final Widget? trailing;

  /// Set where the searched text is covered, as the query quotes it.
  final PrivacyCategory? privacy;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppTextField(
    controller: _controller,
    focusNode: widget.focusNode,
    hint: widget.hint,
    monospace: widget.monospace,
    privacy: widget.privacy,
    prefix: Icon(
      AppIcons.search,
      size: AppIconSize.md,
      color: context.colors.textMuted,
    ),
    suffix: widget.trailing,
    onChanged: widget.onQuery,
  );
}
