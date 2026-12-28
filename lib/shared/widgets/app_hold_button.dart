import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/haptics.dart';
import '../../domain/settings/privacy.dart';
import '../../features/settings/settings_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_button.dart';
import 'app_dialog.dart';
import 'app_reveal.dart';
import 'app_selection.dart';
import 'focus_ring.dart';

/// Confirms what cannot be taken back by being held: the track fills from its
/// start for [holdDuration] and fires once full. Let go earlier, it drains
/// with nothing done. A screen reader cannot hold, so its tap asks in a dialog.
class AppHoldButton extends ConsumerStatefulWidget {
  const AppHoldButton({
    required this.label,
    required this.onConfirmed,
    this.icon,
    this.tone,
    this.confirmTitle,
    this.confirmTitlePrivacy,
    this.confirmMessage,
    this.loading = false,
    this.asks = true,
    super.key,
  });

  final String label;
  final VoidCallback? onConfirmed;
  final IconData? icon;

  /// `danger` when null.
  final Color? tone;

  /// Off inside a dialog that is itself the question: a screen reader, which
  /// cannot hold, confirms with a tap instead of being asked again.
  final bool asks;

  /// What the dialog asks a screen reader, [label] when null.
  final String? confirmTitle;
  final PrivacyCategory? confirmTitlePrivacy;
  final String? confirmMessage;

  /// The work the hold started is under way: a spinner stands in the icon's
  /// place and the button does not take another hold.
  final bool loading;

  /// A safety delay, so reduced motion keeps it.
  static const Duration holdDuration = Duration(milliseconds: 1200);

  @override
  ConsumerState<AppHoldButton> createState() => _AppHoldButtonState();
}

class _AppHoldButtonState extends ConsumerState<AppHoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: AppHoldButton.holdDuration,
  )..addListener(_onFill);
  final FocusNode _focus = FocusNode(debugLabel: 'AppHoldButton');

  bool _holding = false;
  bool _fired = false;
  bool _hinted = false;

  bool get _enabled => widget.onConfirmed != null && !widget.loading;

  /// Read here: a finger still down when the button leaves the tree releases
  /// it after the element is deactivated.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fill.reverseDuration = context.motion.select;
  }

  @override
  void dispose() {
    _fill.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFill() {
    if (_fill.value < 1 || !_holding || _fired) return;
    _fired = true;
    ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
    setState(() => _hinted = false);
    widget.onConfirmed?.call();
  }

  void _press() {
    if (!_enabled || _holding) return;
    _holding = true;
    _fired = false;
    unawaited(_fill.forward());
  }

  void _release() {
    if (!_holding) return;
    _holding = false;
    if (!_fired) setState(() => _hinted = true);
    unawaited(_fill.reverse());
  }

  Future<void> _confirmByDialog() async {
    final confirmed = await showAppConfirm(
      context: context,
      title: widget.confirmTitle ?? widget.label,
      titlePrivacy: widget.confirmTitlePrivacy,
      message: widget.confirmMessage,
      confirmLabel: widget.label,
      icon: widget.icon,
      danger: true,
    );
    if (confirmed && mounted) widget.onConfirmed?.call();
  }

  static final Set<LogicalKeyboardKey> _holdKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_holdKeys.contains(event.logicalKey)) return KeyEventResult.ignored;
    switch (event) {
      case KeyDownEvent():
        _press();
      case KeyUpEvent():
        _release();
      case KeyRepeatEvent():
        break;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final radius = context.radii.mdAll;
    final tone = widget.tone ?? colors.danger;
    final glyph = widget.icon;

    final track = AnimatedBuilder(
      animation: _fill,
      builder: (context, child) => DecoratedBox(
        decoration: BoxDecoration(color: colors.wash(tone)),
        child: Stack(
          children: [
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: _fill.value,
                child: ColoredBox(color: colors.flood(tone)),
              ),
            ),
            ?child,
          ],
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacing.lg,
            vertical: spacing.md,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.loading)
                AppButtonSpinner(
                  color: colors.textPrimary,
                  size: AppIconSize.md,
                )
              else if (glyph != null)
                Icon(glyph, size: AppIconSize.md, color: colors.textPrimary),
              if (widget.loading || glyph != null) SizedBox(width: spacing.sm),
              Flexible(
                child: Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  style: typography.label.copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          enabled: _enabled,
          label: widget.label,
          onTap: !_enabled
              ? null
              : widget.asks
              ? () => unawaited(_confirmByDialog())
              : widget.onConfirmed,
          excludeSemantics: true,
          child: Opacity(
            opacity: _enabled || widget.loading ? 1 : controlDisabledOpacity,
            child: FocusRing(
              borderRadius: radius,
              child: Focus(
                focusNode: _focus,
                canRequestFocus: _enabled,
                onKeyEvent: _onKey,
                onFocusChange: (focused) {
                  if (!focused) _release();
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (_) => _press(),
                  onTapUp: (_) => _release(),
                  onTapCancel: _release,
                  child: ClipRRect(borderRadius: radius, child: track),
                ),
              ),
            ),
          ),
        ),
        AppReveal(
          child: _hinted
              ? Padding(
                  padding: EdgeInsets.only(top: spacing.sm),
                  child: Text(
                    AppLocalizations.of(context).commonHoldToConfirm,
                    textAlign: TextAlign.center,
                    style: typography.label.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
