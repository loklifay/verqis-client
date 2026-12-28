import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/private_text.dart';
import 'liveness_marks.dart';
import 'server_labels.dart';
import 'server_row_parts.dart';
import 'servers_providers.dart';

/// Where the active server's row is: its index among the list's rows, set by
/// the list each build, and the key its row carries while it is built.
class JumpTracker {
  final GlobalKey activeKey = GlobalKey();

  /// Below zero while the list has no such row.
  int activeIndex = -1;

  /// Of the list, to guess where an unbuilt row stands.
  int rowCount = 0;

  /// Up or down while the row is out of sight, null while it is seen.
  final ValueNotifier<AxisDirection?> away = ValueNotifier(null);

  void dispose() => away.dispose();
}

/// The list, and over its foot a way back to the active server's row while
/// that row is scrolled out of sight.
class JumpToActive extends StatefulWidget {
  const JumpToActive({
    required this.tracker,
    required this.controller,
    required this.inset,
    required this.child,
    super.key,
  });

  final JumpTracker tracker;
  final ScrollController controller;

  /// The list's own bottom padding, which the floating bar stands in.
  final double inset;
  final Widget child;

  @override
  State<JumpToActive> createState() => _JumpToActiveState();
}

class _JumpToActiveState extends State<JumpToActive> {
  final GlobalKey _viewport = GlobalKey();

  JumpTracker get _tracker => widget.tracker;

  void _measure() {
    if (!mounted) return;
    final index = _tracker.activeIndex;
    final list = _viewport.currentContext?.findRenderObject();
    if (index < 0 || list is! RenderBox || !widget.controller.hasClients) {
      _tracker.away.value = null;
      return;
    }
    final row = _tracker.activeKey.currentContext?.findRenderObject();
    if (row is RenderBox && row.attached && row.hasSize) {
      final top = row.localToGlobal(Offset.zero, ancestor: list).dy;
      final bottom = top + row.size.height;
      _tracker.away.value = bottom <= 0
          ? AxisDirection.up
          : top >= list.size.height - widget.inset
          ? AxisDirection.down
          : null;
      return;
    }
    // Not built: a lazy list builds only what is near the viewport.
    final position = widget.controller.position;
    final estimate = _estimateOffset(position, index);
    _tracker.away.value = estimate < position.pixels
        ? AxisDirection.up
        : AxisDirection.down;
  }

  double _estimateOffset(ScrollPosition position, int index) {
    final total = position.maxScrollExtent + position.viewportDimension;
    final count = _tracker.rowCount;
    return count <= 0 ? 0 : total * index / count;
  }

  Future<void> _jump() async {
    final motion = context.motion;
    final row = _tracker.activeKey.currentContext;
    if (row != null) {
      await Scrollable.ensureVisible(
        row,
        alignment: 0.3,
        duration: motion.isInstant ? Duration.zero : motion.screen,
        curve: motion.standard,
      );
      return;
    }
    final position = widget.controller.position;
    final estimate = _estimateOffset(
      position,
      _tracker.activeIndex,
    ).clamp(position.minScrollExtent, position.maxScrollExtent);
    widget.controller.jumpTo(estimate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final built = _tracker.activeKey.currentContext;
      if (built != null && built.mounted) {
        unawaited(Scrollable.ensureVisible(built, alignment: 0.3));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _measure();
            return false;
          },
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (_) {
              _measure();
              return false;
            },
            child: KeyedSubtree(key: _viewport, child: widget.child),
          ),
        ),
        PositionedDirectional(
          start: 0,
          end: 0,
          bottom: widget.inset + context.spacing.md,
          child: ValueListenableBuilder<AxisDirection?>(
            valueListenable: _tracker.away,
            builder: (context, away, _) => away == null
                ? const SizedBox.shrink()
                : Center(
                    child: _Pill(away: away, onPressed: _jump),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Pill extends ConsumerWidget {
  const _Pill({required this.away, required this.onPressed});

  final AxisDirection away;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Server? server = ref.watch(activeServerProvider);
    if (server == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    return Semantics(
      button: true,
      label: l10n.serverListJumpToActive,
      child: AppPressable(
        onTap: onPressed,
        borderRadius: context.radii.pillAll,
        child: Material(
          color: colors.surfaceRaised,
          elevation: 6,
          borderRadius: context.radii.pillAll,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.md,
              vertical: spacing.sm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ServerMarkIcon(
                  server: server,
                  size: AppIconSize.md,
                  color: colors.textSecondary,
                ),
                SizedBox(width: spacing.sm),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width / 2,
                  ),
                  child: PrivateText(
                    serverTitle(server, l10n),
                    category: ref.serverNamePrivacyOf(server),
                    style: context.typography.label.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontVariations: const [FontVariation('wght', 600)],
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(width: spacing.sm),
                LivenessBuilder(
                  serverId: server.id,
                  builder: (context, status) =>
                      PingBars(status: status, height: AppIconSize.sm * 0.8),
                ),
                SizedBox(width: spacing.sm),
                Icon(
                  away == AxisDirection.up
                      ? AppIcons.moveUp
                      : AppIcons.moveDown,
                  size: AppIconSize.sm,
                  color: colors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
