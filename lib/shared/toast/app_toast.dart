import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import '../widgets/accent_edge.dart';
import '../widgets/app_glyph_button.dart';
import '../widgets/message_kind.dart';
import '../widgets/private_text.dart';
import 'toast_queue.dart';

class AppToast extends ConsumerStatefulWidget {
  const AppToast({required this.message, super.key});

  final ToastMessage message;

  @override
  ConsumerState<AppToast> createState() => _AppToastState();
}

class _AppToastState extends ConsumerState<AppToast>
    with TickerProviderStateMixin {
  late final AnimationController _timer = AnimationController(
    vsync: this,
    duration: widget.message.duration,
  );
  late final AnimationController _presence = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  bool _leaving = false;
  bool _acted = false;

  /// What keeps the clock standing: the pointer over it, each finger on it, the
  /// focus inside, and each part a screen reader stands on.
  final Set<Object> _holds = {};

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener(_onTimerStatus);
    if (!widget.message.busy) _timer.forward();
    _presence.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _presence.duration = context.motion.toast;
  }

  /// A repeat restarts the clock.
  @override
  void didUpdateWidget(AppToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message.busy) return;
    if (widget.message.repeats != oldWidget.message.repeats && !_leaving) {
      _timer.reset();
      _run();
    }
  }

  @override
  void dispose() {
    _timer.removeStatusListener(_onTimerStatus);
    _timer.dispose();
    _presence.dispose();
    super.dispose();
  }

  void _onTimerStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _leave();
  }

  void _leave() {
    if (_leaving) return;
    _leaving = true;
    _timer.stop();
    _presence.reverse().whenComplete(() {
      if (!mounted) return;
      ref.read(toastQueueProvider.notifier).dismiss(widget.message.id);
    });
  }

  void _run() {
    if (!_leaving && !widget.message.busy && _holds.isEmpty) _timer.forward();
  }

  void _hold(Object reason) {
    _holds.add(reason);
    if (!_leaving) _timer.stop();
  }

  void _release(Object reason) {
    if (_holds.remove(reason)) _run();
  }

  /// Once, though the button stays under the finger while the toast fades.
  void _act() {
    if (_acted) return;
    _acted = true;
    widget.message.onAction?.call();
    _leave();
  }

  _ReaderHold _heldOn(_ToastPart part) =>
      (gained: () => _hold(part), lost: () => _release(part));

  void _onVerticalDragEnd(DragEndDetails details) {
    if ((details.primaryVelocity ?? 0) < -200) _leave();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final message = widget.message;
    final accent = message.kind.color(colors);
    final description = message.description;
    final actionLabel = message.actionLabel;
    final onText = _heldOn(_ToastPart.text);

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) =>
          focused ? _hold(_ToastPart.focus) : _release(_ToastPart.focus),
      child: MouseRegion(
        onEnter: (_) => _hold(_ToastPart.pointer),
        onExit: (_) => _release(_ToastPart.pointer),
        child: Listener(
          onPointerDown: (event) => _hold(event.pointer),
          onPointerUp: (event) => _release(event.pointer),
          onPointerCancel: (event) => _release(event.pointer),
          child: GestureDetector(
            onVerticalDragEnd: _onVerticalDragEnd,
            child: FadeTransition(
              opacity: _presence,
              child: SizeTransition(
                sizeFactor: _presence,
                // The gap to the next toast collapses with this one.
                child: Padding(
                  padding: EdgeInsets.only(bottom: spacing.sm),
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.3),
                      end: Offset.zero,
                    ).animate(_presence),
                    child: Dismissible(
                      key: ValueKey('swipe-${message.id}'),
                      direction: DismissDirection.horizontal,
                      // The size transition above already closes the gap.
                      resizeDuration: null,
                      onDismissed: (_) => _leave(),
                      child: AccentEdge(
                        color: accent,
                        radius: context.radii.sm,
                        remaining: ReverseAnimation(_timer),
                        // The text carries the vertical inset, not this padding.
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: spacing.md,
                            end: spacing.xs,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (message.busy)
                                SizedBox.square(
                                  dimension: AppIconSize.md,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: accent,
                                  ),
                                )
                              else
                                Icon(
                                  message.kind.icon,
                                  size: AppIconSize.md,
                                  color: accent,
                                ),
                              SizedBox(width: spacing.md),
                              Expanded(
                                child: Semantics(
                                  container: true,
                                  liveRegion: true,
                                  onDidGainAccessibilityFocus: onText.gained,
                                  onDidLoseAccessibilityFocus: onText.lost,
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      vertical: spacing.md,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          message.repeats > 1 &&
                                                  message.countRepeats
                                              ? '${message.title}  ×${message.repeats}'
                                              : message.title,
                                          style: typography.label.copyWith(
                                            color: colors.textPrimary,
                                          ),
                                        ),
                                        if (description != null)
                                          PrivateText(
                                            description,
                                            category:
                                                message.descriptionPrivacy,
                                            style: typography.label.copyWith(
                                              color: colors.textSecondary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (actionLabel != null)
                                _ToastAction(
                                  label: actionLabel,
                                  icon: message.actionIcon,
                                  color: accent,
                                  held: _heldOn(_ToastPart.action),
                                  onPressed: _act,
                                ),
                              _ToastClose(
                                held: _heldOn(_ToastPart.close),
                                onPressed: _leave,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _ToastPart { pointer, focus, text, action, close }

typedef _ReaderHold = ({VoidCallback gained, VoidCallback lost});

class _ToastAction extends StatelessWidget {
  const _ToastAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.held,
    required this.onPressed,
  });

  final String label;
  final IconData? icon;
  final Color color;
  final _ReaderHold held;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final glyph = icon;
    if (glyph != null) {
      return Semantics(
        container: true,
        button: true,
        label: label,
        onDidGainAccessibilityFocus: held.gained,
        onDidLoseAccessibilityFocus: held.lost,
        child: AppGlyphButton(
          icon: glyph,
          color: color,
          onPressed: onPressed,
          tooltip: null,
        ),
      );
    }
    return MergeSemantics(
      child: Semantics(
        onDidGainAccessibilityFocus: held.gained,
        onDidLoseAccessibilityFocus: held.lost,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            label,
            style: context.typography.label.copyWith(color: color),
          ),
        ),
      ),
    );
  }
}

class _ToastClose extends StatelessWidget {
  const _ToastClose({required this.held, required this.onPressed});

  final _ReaderHold held;
  final VoidCallback onPressed;

  @override
  // No `Tooltip`: the toast layer has no `Overlay`.
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: AppLocalizations.of(context).commonClose,
    onDidGainAccessibilityFocus: held.gained,
    onDidLoseAccessibilityFocus: held.lost,
    child: Padding(
      padding: EdgeInsetsDirectional.only(start: context.spacing.sm),
      child: AppGlyphButton(
        icon: AppIcons.close,
        size: AppIconSize.sm,
        color: context.colors.textMuted,
        onPressed: onPressed,
        tooltip: null,
      ),
    ),
  );
}
