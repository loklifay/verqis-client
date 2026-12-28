import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/field_style.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'chosen_row.dart';
import 'focus_ring.dart';
import 'private_cover.dart';
import 'raised_ground.dart';
import 'remote_navigation.dart';
import 'text_measure.dart';

/// A button press leaves the field it was typed in focused and the keyboard
/// up over what the press brings. Focus anywhere else, as on a button the
/// remote reached, stays where it is.
void closeKeyboard() {
  final focused = FocusManager.instance.primaryFocus;
  if (focused?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
    focused?.unfocus();
  }
}

class AppTextField extends StatefulWidget {
  const AppTextField({
    this.header,
    this.hint,
    this.helper,
    this.errorText,
    this.warningText,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onCommit,
    this.prefix,
    this.suffix,
    this.keyboardType,
    this.inputFormatters,
    this.textInputAction,
    this.obscureText = false,
    this.revealable = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.maxLines = 1,
    this.monospace = false,
    this.bare = false,
    this.literal,
    this.privacy,
    super.key,
  });

  final String? header;
  final String? hint;
  final String? helper;
  final String? errorText;

  /// A legal but discouraged value. Shown only when there is no error.
  final String? warningText;

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Saves a changed value on Enter or when focus moves on, as a route closing
  /// over the field does. True marks it saved, on false the caller sets
  /// [errorText].
  final FutureOr<bool> Function(String value)? onCommit;

  final Widget? prefix;
  final Widget? suffix;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final bool obscureText;

  /// [obscureText] uncovered by the same eye as the streamer mode's dots, so
  /// the field never carries two.
  final bool revealable;

  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final int maxLines;
  final bool monospace;

  /// Inside a box that draws the ground and the border, such as a chip field.
  final bool bare;

  /// Text a machine reads: no autocorrection, suggestions or smart punctuation.
  /// Left null, a monospace, secret, address or number field is one.
  final bool? literal;

  /// Under the streamer mode the field shows dots: a pasted key is as readable
  /// on a recording as a printed one.
  final PrivacyCategory? privacy;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  /// Only when the caller has none: a covered multiline field is reached through
  /// its cover, which hands the focus somewhere.
  FocusNode? _ownFocusNode;

  bool _peeking = false;

  /// Kept apart from [_peeking]: a peek lasts the press, a tap on the eye lasts
  /// the screen, until a second tap covers it again.
  bool _revealed = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode());

  /// On a remote the field rests here between edits: the arrows reach it and
  /// pass it by without the keyboard coming up on the way, and OK starts the
  /// edit, as on any television.
  final FocusNode _shell = FocusNode(debugLabel: 'AppTextField');

  bool _remote = false;

  /// Only a field the edit leaves takes the focus back: the node also hears of
  /// focus moving elsewhere, such as into another tab.
  bool _editing = false;

  /// What [AppTextField.onCommit] last took, or what the field opened with.
  String _committed = '';

  /// Handed to [AppTextField.onCommit] and not answered yet: Enter and the
  /// focus leaving after it would otherwise hand it over twice.
  String? _committing;

  /// Until the next edit: the mark answers «did that go through».
  bool _saved = false;

  /// What the skinned looks mark. The classic one has the border for it.
  bool _focused = false;

  String get _text => widget.controller?.text ?? '';

  bool get _literal =>
      widget.literal ??
      (widget.monospace ||
          widget.obscureText ||
          _literalKeyboards.contains(widget.keyboardType?.index));

  @override
  void initState() {
    super.initState();
    _committed = _text;
    _focusNode.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(AppTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.focusNode ?? _ownFocusNode;
    if (previous != _focusNode) {
      previous?.removeListener(_onFocus);
      _focusNode.addListener(_onFocus);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _remote = RemoteNavigation.of(context);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocus);
    _ownFocusNode?.dispose();
    _shell.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focusNode.hasFocus) {
      _editing = true;
      return;
    }
    unawaited(_commit());
    if (_editing && _remote) {
      WidgetsBinding.instance.addPostFrameCallback(_rest);
    }
    _editing = false;
  }

  /// A keyboard closed by the system drops the focus to the screen, where the
  /// arrows have nothing to start from.
  void _rest(Duration _) {
    if (!mounted) return;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused is FocusScopeNode) _shell.requestFocus();
  }

  KeyEventResult _onRemoteKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_shell.hasPrimaryFocus) {
      if (!_starts.contains(key)) return KeyEventResult.ignored;
      if (widget.enabled && !widget.readOnly) _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      _shell.requestFocus();
      return KeyEventResult.handled;
    }
    final direction = switch (key) {
      LogicalKeyboardKey.arrowDown when _caretAtEdge(end: true) =>
        TraversalDirection.down,
      LogicalKeyboardKey.arrowUp when _caretAtEdge(end: false) =>
        TraversalDirection.up,
      _ => null,
    };
    if (direction == null) return KeyEventResult.ignored;
    if (!_shell.focusInDirection(direction)) _shell.requestFocus();
    return KeyEventResult.handled;
  }

  /// Short of the edge the arrow moves the caret a line, as it does anywhere.
  bool _caretAtEdge({required bool end}) {
    final controller = widget.controller;
    if (widget.maxLines == 1 || controller == null) return true;
    final selection = controller.selection;
    if (!selection.isValid || !selection.isCollapsed) return false;
    return selection.extentOffset == (end ? controller.text.length : 0);
  }

  static final Set<LogicalKeyboardKey> _starts = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  Future<void> _commit() async {
    final commit = widget.onCommit;
    final value = _text;
    if (commit == null || value == _committed || value == _committing) return;
    _committing = value;
    final saved = await commit(value);
    _committing = null;
    if (saved) _committed = value;
    if (!mounted || _text != value) return;
    setState(() => _saved = saved);
  }

  void _onChanged(String value) {
    if (_saved) setState(() => _saved = false);
    widget.onChanged?.call(value);
  }

  void _onSubmitted(String value) {
    widget.onSubmitted?.call(value);
    unawaited(_commit());
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.privacy;
    if (category == null) return _build(context, covering: null);
    return Consumer(
      builder: (context, ref, _) => _build(
        context,
        covering: ref.watch(privacyHidesProvider(category)) ? category : null,
      ),
    );
  }

  Widget _cover({required PrivacyCategory? panel, required Widget child}) =>
      panel == null
      ? child
      : PrivateCover(
          category: panel,
          onTap: _focusNode.requestFocus,
          child: child,
        );

  /// A tab out of sight keeps its screens built, and their fields would draw
  /// the arrows into it.
  Widget _onRemote(Widget field) => FocusRing(
    child: Focus(
      focusNode: _shell,
      canRequestFocus: _remote && TickerMode.valuesOf(context).enabled,
      skipTraversal: !_remote || !TickerMode.valuesOf(context).enabled,
      includeSemantics: false,
      onKeyEvent: _remote ? _onRemoteKey : null,
      child: ExcludeFocusTraversal(excluding: _remote, child: field),
    ),
  );

  Widget _build(BuildContext context, {required PrivacyCategory? covering}) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final radii = context.radii;
    final headerText = widget.header;
    final helperText = widget.helper;
    final suffix = _saved
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: AppLocalizations.of(context).commonSaved,
                child: Icon(
                  AppIcons.check,
                  size: AppIconSize.md,
                  color: colors.accentText,
                ),
              ),
              ?widget.suffix,
            ],
          )
        : widget.suffix;

    final error = widget.errorText;
    final warning = error == null ? widget.warningText : null;
    // An obscured field cannot be multiline, so a multiline one is covered whole.
    final panel = widget.maxLines > 1 ? covering : null;
    final hidden = widget.obscureText || (covering != null && panel == null);
    final eye = hidden && (widget.revealable || !widget.obscureText);
    final obscured = hidden && !(eye && (_peeking || _revealed));
    final restingBorder = OutlineInputBorder(
      borderRadius: radii.mdAll,
      borderSide: switch ((error, warning)) {
        (final String _, _) => BorderSide(color: colors.danger),
        (_, final String _) => BorderSide(color: colors.warning),
        _ => BorderSide.none,
      },
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: radii.mdAll,
      borderSide: BorderSide(
        color: error == null ? colors.accentText : colors.danger,
      ),
    );

    final look = widget.bare ? FieldStyle.classic : context.fieldStyle;
    final skinned = look != FieldStyle.classic;
    final inline =
        look == FieldStyle.row &&
        headerText != null &&
        widget.maxLines == 1 &&
        widget.prefix == null;
    final noBorder = widget.bare || skinned;
    final style = (widget.monospace ? typography.mono : typography.body)
        .copyWith(color: colors.textPrimary);
    final verticalPadding = spacing.md + 2;
    // Dots take one line, and a field that changed height as typing hid it would jump.
    final keptLines = obscured && widget.maxLines > 1;

    final field = TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      onChanged: widget.onCommit == null ? widget.onChanged : _onChanged,
      onSubmitted: widget.onCommit == null ? widget.onSubmitted : _onSubmitted,
      keyboardType: widget.keyboardType,
      autocorrect: !_literal,
      enableSuggestions: !_literal,
      smartDashesType: _literal ? SmartDashesType.disabled : null,
      smartQuotesType: _literal ? SmartQuotesType.disabled : null,
      inputFormatters: widget.inputFormatters,
      textInputAction: widget.textInputAction,
      textAlign: inline ? TextAlign.end : TextAlign.start,
      obscureText: obscured,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      maxLines: obscured ? 1 : widget.maxLines,
      textAlignVertical: keptLines ? TextAlignVertical.top : null,
      style: style,
      cursorColor: colors.accentText,
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: typography.body.copyWith(color: colors.textMuted),
        filled: !noBorder,
        fillColor: RaisedGround.of(context)
            ? colors.inset
            : colors.surfaceRaised,
        isDense: true,
        constraints: BoxConstraints(
          minHeight: keptLines
              ? widget.maxLines * lineHeightOf(context, style) +
                    2 * verticalPadding
              : kMinInteractiveDimension,
        ),
        contentPadding: EdgeInsetsDirectional.fromSTEB(
          inline
              ? spacing.sm
              : widget.bare
              ? spacing.md
              : spacing.lg,
          verticalPadding,
          widget.bare ? spacing.md : spacing.lg,
          verticalPadding,
        ),
        prefixIcon: widget.prefix,
        prefixIconConstraints: BoxConstraints(minWidth: spacing.xxl),
        suffixIcon: eye
            ? _PeekButton(
                suffix: suffix,
                revealed: _revealed,
                onHold: (held) => setState(() => _peeking = held),
                onToggle: () => setState(() => _revealed = !_revealed),
              )
            : suffix,
        suffixIconConstraints: BoxConstraints(minWidth: spacing.xxl),
        border: noBorder ? InputBorder.none : restingBorder,
        enabledBorder: noBorder ? InputBorder.none : restingBorder,
        disabledBorder: noBorder ? InputBorder.none : restingBorder,
        focusedBorder: noBorder ? InputBorder.none : focusedBorder,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (headerText != null && !inline) ...[
          Text(
            headerText,
            style: typography.label.copyWith(color: colors.textSecondary),
          ),
          SizedBox(height: spacing.sm),
        ],
        _cover(
          panel: panel,
          // The header stands apart from the text, so the field itself would be unnamed.
          child: _onRemote(
            Semantics(
              label: headerText,
              child: skinned
                  ? Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      includeSemantics: false,
                      onFocusChange: (focused) =>
                          setState(() => _focused = focused),
                      child: _FieldBox(
                        look: look,
                        mark: switch ((error, warning)) {
                          (final String _, _) => colors.danger,
                          (_, final String _) => colors.warning,
                          _ => _focused ? colors.accent : null,
                        },
                        lifted: _focused,
                        header: inline ? headerText : null,
                        child: field,
                      ),
                    )
                  : field,
            ),
          ),
        ),
        if (error != null) ...[
          SizedBox(height: spacing.xs),
          Text(error, style: typography.label.copyWith(color: colors.danger)),
        ] else if (warning != null) ...[
          SizedBox(height: spacing.xs),
          Text(
            warning,
            style: typography.label.copyWith(color: colors.warning),
          ),
        ] else if (helperText != null) ...[
          SizedBox(height: spacing.xs),
          Text(
            helperText,
            style: typography.label.copyWith(color: colors.textMuted),
          ),
        ],
      ],
    );
  }
}

/// The ground of a skinned field, a step above whatever it stands on, and the
/// bar of a chosen row while typed in or wrong.
class _FieldBox extends StatelessWidget {
  const _FieldBox({
    required this.look,
    required this.mark,
    required this.lifted,
    required this.header,
    required this.child,
  });

  final FieldStyle look;
  final Color? mark;
  final bool lifted;

  /// The label at the start of a row, the value at its end.
  final String? header;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radii = context.radii;
    final spacing = context.spacing;
    final motion = context.motion;
    final ground = groundOf(context);
    // The light palette's sunken tone sits next to its raised one.
    final well = colors.isDark ? colors.surfaceSunken : colors.background;
    final rest = switch ((look, ground)) {
      (_, Ground.raised) => colors.inset,
      (FieldStyle.well, _) => well,
      (_, Ground.card) => colors.surfaceRaised,
      _ => colors.surface,
    };
    final fill = lifted
        ? Color.alphaBlend(colors.textPrimary.withValues(alpha: 0.06), rest)
        : rest;
    final framed = look == FieldStyle.well && ground == Ground.page;
    final radius = ground == Ground.page && !framed ? radii.lgAll : radii.mdAll;
    final label = header;

    final box = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: mark == null ? 0 : 1),
      duration: motion.select,
      curve: motion.standard,
      builder: (context, shown, child) => CustomPaint(
        foregroundPainter: shown > 0 && mark != null
            ? ChosenRow.barPainter(
                context,
                mark!.withValues(alpha: mark!.a * shown),
              )
            : null,
        child: child,
      ),
      child: AnimatedContainer(
        duration: motion.select,
        curve: motion.standard,
        decoration: BoxDecoration(color: fill, borderRadius: radius),
        child: label == null
            ? child
            : Padding(
                padding: EdgeInsetsDirectional.only(start: spacing.lg),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        label,
                        style: context.typography.body.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(child: child),
                  ],
                ),
              ),
      ),
    );
    if (!framed) return box;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: radii.lgAll,
      ),
      child: Padding(padding: EdgeInsets.all(spacing.sm), child: box),
    );
  }
}

/// A tap on the eye uncovers the field until it is tapped again. A hold peeks
/// while held, like [PrivateText].
class _PeekButton extends StatelessWidget {
  const _PeekButton({
    required this.onHold,
    required this.onToggle,
    required this.revealed,
    this.suffix,
  });

  final ValueChanged<bool> onHold;
  final VoidCallback onToggle;
  final bool revealed;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        onLongPressStart: (_) => onHold(true),
        onLongPressEnd: (_) => onHold(false),
        onLongPressCancel: () => onHold(false),
        // Not a `Tooltip`: on touch it takes the same long press.
        child: Semantics(
          label: AppLocalizations.of(context).privacyHoldToShow,
          child: Icon(
            revealed ? AppIcons.reveal : AppIcons.privacy,
            size: AppIconSize.md,
            color: context.colors.textMuted,
          ),
        ),
      ),
      ?suffix,
    ],
  );
}

/// By [TextInputType.index]: `numberWithOptions` is a number all the same.
final Set<int> _literalKeyboards = {
  TextInputType.number.index,
  TextInputType.phone.index,
  TextInputType.datetime.index,
  TextInputType.emailAddress.index,
  TextInputType.url.index,
  TextInputType.visiblePassword.index,
};
