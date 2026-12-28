import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../shared/icons/app_icons.dart';
import '../../data/tunnel/probe_result.dart';
import '../../l10n/app_localizations.dart';
import 'liveness_providers.dart';

enum LivenessDot { none, filled, pulse }

/// What a row says of its server's last check: a measured answer, a silence,
/// a check underway, or a server that cannot be asked.
typedef LivenessStatus = ({
  String label,
  Color color,
  LivenessDot dot,

  /// Bars lit out of four, none for anything but an answer.
  int bars,
});

const Duration _quick = Duration(milliseconds: 120);
const Duration _slow = Duration(milliseconds: 350);

/// Null while there is nothing to show yet.
LivenessStatus? _statusOf(
  BuildContext context, {
  required ProbeResult? liveness,
  required bool running,
}) {
  final l10n = AppLocalizations.of(context);
  final colors = context.colors;
  return switch (liveness) {
    ProbeAnswered(:final roundTrip, :final exchanges) => (
      label: l10n.serverLivenessAnswered(roundTrip.inMilliseconds),
      color: switch (roundTrip) {
        _ when roundTrip <= _quick * exchanges => colors.success,
        _ when roundTrip <= _slow * exchanges => colors.textSecondary,
        _ => colors.warning,
      },
      dot: LivenessDot.filled,
      bars: switch (roundTrip) {
        _ when roundTrip <= _quick * exchanges ~/ 2 => 4,
        _ when roundTrip <= _quick * exchanges => 3,
        _ when roundTrip <= _slow * exchanges => 2,
        _ => 1,
      },
    ),
    ProbeSilence() => (
      label: l10n.serverLivenessSilent,
      color: colors.danger,
      dot: LivenessDot.filled,
      bars: 0,
    ),
    ProbeUnaskable() => (
      label: l10n.serverLivenessNotChecked,
      color: colors.textMuted,
      dot: LivenessDot.none,
      bars: 0,
    ),
    null when running => (
      label: l10n.serverLivenessChecking,
      color: colors.warning,
      dot: LivenessDot.pulse,
      bars: 0,
    ),
    _ => null,
  };
}

/// Reads one server's liveness and renders it, so an answer rebuilds nothing
/// else of the row.
class LivenessBuilder extends ConsumerWidget {
  const LivenessBuilder({
    required this.serverId,
    required this.builder,
    this.empty = const SizedBox.shrink(),
    super.key,
  });

  final String serverId;
  final Widget Function(BuildContext context, LivenessStatus status) builder;

  /// While there is nothing to show yet.
  final Widget empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:running, :liveness) = ref.watch(
      serverLivenessControllerProvider.select(
        (state) =>
            (running: state.running, liveness: state.displayOf(serverId)),
      ),
    );
    final status = _statusOf(context, liveness: liveness, running: running);
    if (status == null) return empty;
    return builder(context, status);
  }
}

/// The status as a badge over a server's mark: the colour alone, ringed in
/// [ring] so it reads apart from the mark under it.
class LivenessBadge extends StatelessWidget {
  const LivenessBadge({required this.status, required this.ring, super.key});

  final LivenessStatus status;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    if (status.dot == LivenessDot.none) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(shape: BoxShape.circle, color: ring),
      child: _StatusDot(
        color: status.color,
        pulse: status.dot == LivenessDot.pulse,
      ),
    );
  }
}

/// Four bars rising by speed. A silence or a check underway dims all four in
/// its colour, so the row still says something with no figure beside it.
class PingBars extends StatelessWidget {
  const PingBars({required this.status, this.height, super.key});

  final LivenessStatus status;

  /// Of the tallest bar, a label's line height by default.
  final double? height;

  static const int count = 4;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tallest = height ?? AppIconSize.sm;
    final width = tallest / 4.5;
    final idle = switch (status.dot) {
      LivenessDot.pulse || LivenessDot.filled when status.bars == 0 =>
        status.color.withValues(alpha: 0.4),
      _ => colors.surfaceRaised,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var bar = 0; bar < count; bar++) ...[
          if (bar > 0) SizedBox(width: width / 2),
          SizedBox(
            width: width,
            height: tallest * (bar + 1.5) / (count + 0.5),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bar < status.bars ? status.color : idle,
                borderRadius: BorderRadius.circular(width / 2),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StatusDot extends StatefulWidget {
  const _StatusDot({required this.color, required this.pulse});

  final Color color;
  final bool pulse;

  @override
  State<_StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<_StatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diameter = context.spacing.sm;
    final active = widget.pulse && !context.motion.isInstant;
    if (active && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!active && _controller.isAnimating) {
      _controller
        ..stop()
        ..value = 0;
    }

    final dot = DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
    );
    if (!widget.pulse) {
      return SizedBox(width: diameter, height: diameter, child: dot);
    }

    return SizedBox(
      width: diameter,
      height: diameter,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final value = active ? _controller.value : 0.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: (1 - value) * 0.5,
                child: Transform.scale(scale: 1 + value * 1.2, child: child),
              ),
              child!,
            ],
          );
        },
        child: dot,
      ),
    );
  }
}
