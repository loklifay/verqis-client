import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import 'app_section_columns.dart';
import 'app_split_divider.dart';

/// Two lists side by side, each scrolling on its own: what stands outside the
/// categories at the start, the categories at the end. The gap between them
/// is an [AppSplitDivider] whose middle is an even split.
class AppPairedLists extends ConsumerStatefulWidget {
  const AppPairedLists({
    required this.start,
    required this.end,
    required this.column,
    required this.bottom,
    this.top,
    super.key,
  });

  /// Whether a body [column] leaves inside [width] has room for two readable
  /// lists.
  static bool fits(BuildContext context, double width, EdgeInsets column) =>
      width - column.horizontal >=
      2 * AppSectionColumns.minColumnWidth + context.spacing.lg;

  /// Slivers. The start list takes the screen's own scroll controller.
  final List<Widget> start;
  final List<Widget> end;

  /// The screen's measure, as `AppScreen.edgeToEdge` hands it.
  final EdgeInsets column;

  /// Under both lists, so each passes under the floating bar.
  final EdgeInsets bottom;

  /// Across the whole [column] and still while the lists scroll, so both
  /// start level. Brings its own gap, scrolls itself past half the height.
  final Widget? top;

  @override
  ConsumerState<AppPairedLists> createState() => _AppPairedListsState();
}

class _AppPairedListsState extends ConsumerState<AppPairedLists> {
  final ScrollController _end = ScrollController();

  /// The split under a dragging pointer, written once the pointer lets go.
  final ValueNotifier<double?> _dragged = ValueNotifier(null);

  @override
  void dispose() {
    _end.dispose();
    _dragged.dispose();
    super.dispose();
  }

  Future<void> _write(int percent) =>
      ref.read(pairedListsSplitControllerProvider.notifier).select(percent);

  @override
  Widget build(BuildContext context) {
    final gap = context.spacing.lg;
    final column = widget.column.resolve(Directionality.of(context));
    final stored = ref.watch(pairedListsSplitControllerProvider);
    final l10n = AppLocalizations.of(context);
    final percents = NumberFormat.percentPattern(
      Localizations.localeOf(context).toString(),
    );
    final lists = LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth - column.horizontal - gap;
        final bounds = _SplitBounds.of(room);
        return ValueListenableBuilder(
          valueListenable: _dragged,
          builder: (context, dragged, _) {
            final share = bounds.clamp(dragged ?? stored / 100);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: column.left + room * share,
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsetsDirectional.only(start: column.left)
                            .add(widget.bottom),
                        sliver: SliverMainAxisGroup(slivers: widget.start),
                      ),
                    ],
                  ),
                ),
                AppSplitDivider(
                  width: gap,
                  label: l10n.pairedListsDivider,
                  resetLabel: l10n.pairedListsDividerCenter,
                  value: bounds.percentOf(share),
                  lowest: bounds.lowest,
                  highest: bounds.highest,
                  step: 2,
                  valueText: (percent) => percents.format(percent / 100),
                  onDrag: (delta) => _dragged.value = bounds.clamp(
                    (_dragged.value ?? share) + delta / room,
                  ),
                  onRelease: () async {
                    final released = _dragged.value;
                    if (released == null) return;
                    await _write(bounds.percentOf(released));
                    if (mounted) _dragged.value = null;
                  },
                  onSelect: (percent) => _write(bounds.clampPercent(percent)),
                  onReset: () => _write(PairedListsSplitController.middle),
                ),
                Expanded(
                  child: CustomScrollView(
                    controller: _end,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsetsDirectional.only(end: column.right)
                            .add(widget.bottom),
                        sliver: SliverMainAxisGroup(slivers: widget.end),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    final top = widget.top;
    if (top == null) return lists;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
            // Not primary: the screen's controller belongs to the start list.
            child: SingleChildScrollView(
              primary: false,
              padding: EdgeInsets.only(left: column.left, right: column.right),
              child: top,
            ),
          ),
          Expanded(child: lists),
        ],
      ),
    );
  }
}

/// Where the split may stand so that each list keeps a readable width.
@immutable
final class _SplitBounds {
  const _SplitBounds(this.lowest, this.highest);

  factory _SplitBounds.of(double room) {
    if (room <= 0) return const _SplitBounds(50, 50);
    final narrowest = (AppSectionColumns.minColumnWidth / room * 100).ceil();
    final lowest = math.max(PairedListsSplitController.minimum, narrowest);
    final highest = math.min(PairedListsSplitController.maximum, 100 - lowest);
    // A room too tight for two readable lists still splits them evenly.
    if (lowest > highest) return const _SplitBounds(50, 50);
    return _SplitBounds(lowest, highest);
  }

  final int lowest;
  final int highest;

  double clamp(double share) => share.clamp(lowest / 100, highest / 100);

  int clampPercent(int percent) => percent.clamp(lowest, highest);

  int percentOf(double share) => clampPercent((share * 100).round());
}
