import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/haptics.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../home/connect_button.dart';
import '../home/home_screen.dart';
import '../home/home_stage.dart';
import 'connect_button_look.dart';
import 'settings_providers.dart';

const int _minimum = ConnectButtonOffsetController.minimum;
const int _maximum = ConnectButtonOffsetController.maximum;

/// The look, the offsets to a percent, and the way to the home screen to place them by
/// hand.
class ConnectButtonSettings extends ConsumerWidget {
  const ConnectButtonSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final idle = ref.watch(connectButtonOffsetControllerProvider);
    final raised = ref.watch(connectedButtonOffsetControllerProvider);

    return AppSection(
      label: l10n.appearanceConnectButton,
      child: AppCard(
        padding: EdgeInsets.fromLTRB(
          spacing.lg,
          spacing.sm,
          spacing.lg,
          spacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ConnectButtonLook(),
            _OffsetRow(
              label: l10n.homeStateDisconnected,
              icon: AppIcons.stateDisconnected,
              percent: idle,
              onStep: (delta) => unawaited(
                ref
                    .read(connectButtonOffsetControllerProvider.notifier)
                    .select(
                      ref.read(connectButtonOffsetControllerProvider) + delta,
                    ),
              ),
            ),
            _OffsetRow(
              label: l10n.homeStateConnected,
              icon: AppIcons.stateConnected,
              percent: raised,
              onStep: (delta) => unawaited(
                ref
                    .read(connectedButtonOffsetControllerProvider.notifier)
                    .select(
                      ref.read(connectedButtonOffsetControllerProvider) + delta,
                    ),
              ),
            ),
            SizedBox(height: spacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                label: l10n.appearanceConnectButtonPlace,
                icon: AppIcons.dragHandle,
                variant: AppButtonVariant.tonal,
                onPressed: () => unawaited(
                  context.push<void>(
                    AppRoutes.connectButtonPlacement,
                    extra: MediaQuery.paddingOf(context).bottom,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OffsetRow extends StatelessWidget {
  const _OffsetRow({
    required this.label,
    required this.icon,
    required this.percent,
    required this.onStep,
  });

  final String label;
  final IconData icon;
  final int percent;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final foreground = context.colors.textPrimary;

    return Row(
      children: [
        Icon(icon, size: AppIconSize.md, color: foreground),
        SizedBox(width: context.spacing.md),
        Expanded(
          child: Text(
            label,
            style: context.typography.body.copyWith(color: foreground),
          ),
        ),
        _Stepper(percent: percent, onStep: onStep),
      ],
    );
  }
}

/// A percent a press, for the place a drag only comes near.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.percent, required this.onStep});

  final int percent;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RepeatingArrow(
          icon: AppIcons.raise,
          tooltip: l10n.appearanceConnectButtonRaise,
          onStep: percent > _minimum ? () => onStep(-1) : null,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44),
          child: Text(
            l10n.appearanceConnectButtonOffsetValue(percent),
            textAlign: TextAlign.center,
            style: context.typography.label.copyWith(
              color: context.colors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        _RepeatingArrow(
          icon: AppIcons.lower,
          tooltip: l10n.appearanceConnectButtonLower,
          onStep: percent < _maximum ? () => onStep(1) : null,
        ),
      ],
    );
  }
}

/// Held, it keeps stepping until let go. The pointer is read raw, as a long
/// press would fight the tooltip's own for the arena.
class _RepeatingArrow extends StatefulWidget {
  const _RepeatingArrow({
    required this.icon,
    required this.tooltip,
    required this.onStep,
  });

  final IconData icon;
  final String tooltip;

  /// Null at the end of the range, which also stops a repeat under way.
  final VoidCallback? onStep;

  @override
  State<_RepeatingArrow> createState() => _RepeatingArrowState();
}

class _RepeatingArrowState extends State<_RepeatingArrow> {
  static const Duration _delay = Duration(milliseconds: 400);
  static const Duration _interval = Duration(milliseconds: 50);

  Timer? _timer;

  /// The release that ends a repeat is no tap of its own.
  bool _repeated = false;

  void _press() {
    _stop();
    _repeated = false;
    _timer = Timer(_delay, () {
      _timer = Timer.periodic(_interval, (_) => _repeat());
      _repeat();
    });
  }

  void _repeat() {
    final step = widget.onStep;
    if (step == null) return _stop();
    _repeated = true;
    step();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didUpdateWidget(_RepeatingArrow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onStep == null) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.onStep;
    return Listener(
      onPointerDown: step == null ? null : (_) => _press(),
      onPointerUp: (_) => _stop(),
      onPointerCancel: (_) => _stop(),
      child: AppGlyphButton(
        icon: widget.icon,
        color: context.colors.textSecondary,
        tooltip: widget.tooltip,
        onPressed: step == null
            ? null
            : () {
                if (!_repeated) step();
              },
      ),
    );
  }
}

/// The home screen itself, inert and played in the chosen state, where the
/// ring is held and moved. Nothing is kept until applied. The panel stands in
/// the band of the bottom bar, so the ring lands where it will.
class ConnectButtonPlacementScreen extends ConsumerStatefulWidget {
  const ConnectButtonPlacementScreen({required this.shellBottom, super.key});

  /// The bottom inset the shell hands its screens, a bottom bar included.
  final double shellBottom;

  @override
  ConsumerState<ConnectButtonPlacementScreen> createState() =>
      _ConnectButtonPlacementScreenState();
}

class _ConnectButtonPlacementScreenState
    extends ConsumerState<ConnectButtonPlacementScreen> {
  final GlobalKey _stage = GlobalKey();
  final _PercentDrag _drag = _PercentDrag();

  late final int _idleBefore = ref.read(connectButtonOffsetControllerProvider);
  late final int _raisedBefore = ref.read(
    connectedButtonOffsetControllerProvider,
  );
  late int _idle = _idleBefore;
  late int _raised = _raisedBefore;
  bool _connected = false;

  bool _holding = false;
  double _travel = 0;
  double _freeRoom = 0;

  int get _percent => _connected ? _raised : _idle;

  bool get _changed => _idle != _idleBefore || _raised != _raisedBefore;

  void _move(int delta) {
    final chosen = (_percent + delta).clamp(_minimum, _maximum);
    setState(() {
      if (_connected) {
        _raised = chosen;
      } else {
        _idle = chosen;
      }
    });
  }

  /// Where the played ring is: inert, it answers no hit test of its own.
  Rect? _ring() {
    Rect? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget is ConnectButton) {
        if (element.renderObject case final RenderBox box when box.hasSize) {
          found = box.localToGlobal(Offset.zero) & box.size;
        }
        return;
      }
      element.visitChildren(visit);
    }

    _stage.currentContext?.visitChildElements(visit);
    return found;
  }

  void _hold(LongPressStartDetails details) {
    final ring = _ring();
    if (ring == null ||
        !ring.inflate(context.spacing.lg).contains(details.globalPosition)) {
      return;
    }
    _holding = true;
    _travel = 0;
    _drag.reset();
    ref.read(hapticsControllerProvider.notifier).play(AppHaptic.selection);
  }

  void _follow(LongPressMoveUpdateDetails details) {
    if (!_holding) return;
    final travel = details.offsetFromOrigin.dy;
    final whole = _drag.take(travel - _travel, _freeRoom);
    _travel = travel;
    if (whole != 0) _move(whole);
  }

  void _letGo() => _holding = false;

  Future<void> _apply() async {
    await (
      ref.read(connectButtonOffsetControllerProvider.notifier).select(_idle),
      ref
          .read(connectedButtonOffsetControllerProvider.notifier)
          .select(_raised),
    ).wait;
    if (!mounted) return;
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final media = MediaQuery.of(context);
    final system = media.padding.bottom;
    final band = math.max(
      widget.shellBottom - system,
      kMinInteractiveDimension + spacing.sm * 2,
    );
    final stage = media.copyWith(
      padding: media.padding.copyWith(bottom: system + band),
      viewPadding: media.viewPadding.copyWith(bottom: system + band),
    );
    final percent = l10n.appearanceConnectButtonOffsetValue(_percent);

    return Material(
      color: context.colors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            label: l10n.appearanceConnectButton,
            value: percent,
            increasedValue: l10n.appearanceConnectButtonOffsetValue(
              math.min(_percent + 5, _maximum),
            ),
            decreasedValue: l10n.appearanceConnectButtonOffsetValue(
              math.max(_percent - 5, _minimum),
            ),
            onIncrease: () => _move(5),
            onDecrease: () => _move(-5),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: _hold,
              onLongPressMoveUpdate: _follow,
              onLongPressEnd: (_) => _letGo(),
              onLongPressCancel: _letGo,
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: IgnorePointer(
                    child: MediaQuery(
                      data: stage,
                      child: HomeStage(
                        key: _stage,
                        connected: _connected,
                        offset: _percent,
                        onFreeRoom: (room) => _freeRoom = room,
                        child: const HomeScreen(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: spacing.sm,
            top: media.padding.top + spacing.md,
            child: AppGlyphButton(
              icon: AppIcons.backOf(Directionality.of(context)),
              color: context.colors.textPrimary,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => context.pop(),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: system,
            height: band,
            child: _Panel(
              connected: _connected,
              percent: percent,
              changed: _changed,
              onState: (connected) => setState(() => _connected = connected),
              onReset: () => setState(() {
                _idle = _idleBefore;
                _raised = _raisedBefore;
              }),
              onApply: () => unawaited(_apply()),
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.connected,
    required this.percent,
    required this.changed,
    required this.onState,
    required this.onReset,
    required this.onApply,
  });

  final bool connected;
  final String percent;
  final bool changed;
  final ValueChanged<bool> onState;
  final VoidCallback onReset;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colors = context.colors;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: spacing.lg),
      child: Row(
        children: [
          AppIconSegmented<bool>(
            value: connected,
            onSelected: (connected, _) => onState(connected),
            segments: [
              AppIconSegment(
                value: false,
                icon: AppIcons.stateDisconnected,
                label: l10n.homeStateDisconnected,
              ),
              AppIconSegment(
                value: true,
                icon: AppIcons.stateConnected,
                label: l10n.homeStateConnected,
              ),
            ],
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                percent,
                style: context.typography.subtitle.copyWith(
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          AppGlyphButton(
            icon: AppIcons.undo,
            color: colors.textSecondary,
            tooltip: l10n.commonReset,
            onPressed: changed ? onReset : null,
          ),
          SizedBox(width: spacing.xs),
          AppButton(
            label: l10n.commonApply,
            onPressed: changed ? onApply : null,
          ),
        ],
      ),
    );
  }
}

/// Pixels of a drag as whole percent, the fraction kept for the next move:
/// the whole range spans the free room once each way.
class _PercentDrag {
  double _carried = 0;

  void reset() => _carried = 0;

  int take(double pixels, double freeRoom) {
    if (freeRoom <= 0) return 0;
    _carried += pixels * 200 / freeRoom;
    final whole = _carried.truncate();
    _carried -= whole;
    return whole;
  }
}
