import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/control_routes.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_pill.dart';
import '../../shared/widgets/private_text.dart';
import 'control_labels.dart';
import 'control_name_sheet.dart';
import 'control_routes_providers.dart';
import 'rule_labels.dart';

/// How a name stands in one column: what is expected, where it goes now and
/// the held update that would turn it.
typedef _Cell = ({
  RuleDirection? expected,
  ControlCheck? now,
  ({String list, ControlCheck check})? turned,
});

typedef _Row = ({String name, List<_Cell> cells});

extension on _Cell {
  /// Where it goes now in place of what is expected.
  RuleDirection? get strayWay => switch (now?.before.way) {
    final way? when way != expected => way,
    _ => null,
  };
}

extension on _Row {
  bool get isBroken => cells.any((cell) => cell.turned != null);
}

/// The control names against the sets of rules, a column each. A press on a
/// row opens it for editing.
class ControlNamesTable extends ConsumerWidget {
  const ControlNamesTable({
    required this.names,
    required this.columns,
    required this.held,
    super.key,
  });

  final List<String> names;
  final List<ControlledPolicy> columns;
  final List<HeldCategory> held;

  static const double _nameWidth = 112;
  static const double _columnWidth = 84;

  /// The next column shows its edge on a phone, which is what says it scrolls.
  static const double _pinnedNameWidth = 128;
  static const double _pinnedColumnWidth = 92;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = <(String?, String), ControlCheck>{
      for (final check
          in ref.watch(controlRoutesNowProvider).value ??
              const <ControlCheck>[])
        (check.profileId, check.name): check,
    };
    final turned = <(String?, String), ({String list, ControlCheck check})>{};
    for (final (:group, held: _) in held) {
      final review = ref.watch(heldUpdateReviewProvider(group.id)).value;
      for (final check in review?.review.checks ?? const <ControlCheck>[]) {
        if (!check.turned) continue;
        turned.putIfAbsent((
          check.profileId,
          check.name,
        ), () => (list: group.name, check: check));
      }
    }
    final rows = <_Row>[
      for (final name in names)
        (
          name: name,
          cells: [
            for (final (:profileId, :policy) in columns)
              (
                expected: policy.controlRoutes[name],
                now: now[(profileId, name)],
                turned: turned[(profileId, name)],
              ),
          ],
        ),
    ];
    final heads = [
      for (final (:profileId, policy: _) in columns)
        columns.length == 1
            ? l10n.ruleDirection
            : controlColumnName(ref, profileId, l10n),
    ];

    return AppCard(
      padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(100) / 100;
          final room = constraints.maxWidth - 2 * context.spacing.lg;
          return room >= (_nameWidth + _columnWidth * columns.length) * scale
              ? _WholeTable(heads: heads, rows: rows)
              : _PinnedTable(
                  heads: heads,
                  rows: rows,
                  nameWidth: math.min(
                    _pinnedNameWidth * scale + context.spacing.lg,
                    constraints.maxWidth * 0.45,
                  ),
                  columnWidth: _pinnedColumnWidth * scale,
                );
        },
      ),
    );
  }
}

class _WholeTable extends StatelessWidget {
  const _WholeTable({required this.heads, required this.rows});

  final List<String> heads;
  final List<_Row> rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Line(
          name: _Head(l10n.ruleDraftFavoriteHint),
          cells: [for (final head in heads) _Head(head, centred: true)],
        ),
        for (final row in rows)
          _Ground(
            broken: row.isBroken,
            child: AppPressable(
              onTap: () =>
                  unawaited(showControlNameSheet(context, name: row.name)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Line(
                    name: _Name(row.name),
                    cells: [for (final cell in row.cells) _Way(cell)],
                  ),
                  _Notes(row: row, heads: heads),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.name, required this.cells});

  final Widget name;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.lg,
        vertical: spacing.md,
      ),
      child: Row(
        children: [
          Expanded(flex: 5, child: name),
          for (final cell in cells)
            Expanded(flex: 4, child: Center(child: cell)),
        ],
      ),
    );
  }
}

/// The names stay in place and the columns scroll beside them. Every row is of
/// one height, or the two halves would part, so the notes go under the table.
class _PinnedTable extends StatefulWidget {
  const _PinnedTable({
    required this.heads,
    required this.rows,
    required this.nameWidth,
    required this.columnWidth,
  });

  final List<String> heads;
  final List<_Row> rows;
  final double nameWidth;
  final double columnWidth;

  @override
  State<_PinnedTable> createState() => _PinnedTableState();
}

class _PinnedTableState extends State<_PinnedTable> {
  final ScrollController _columns = ScrollController();

  @override
  void dispose() {
    _columns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final height = math.max(
      kMinInteractiveDimension,
      MediaQuery.textScalerOf(context).scale(_twoLines) + spacing.sm * 2,
    );
    void edit(_Row row) =>
        unawaited(showControlNameSheet(context, name: row.name));
    Widget slot(Widget child) => SizedBox(height: height, child: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: widget.nameWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  slot(_PinnedName(child: _Head(l10n.ruleDraftFavoriteHint))),
                  for (final row in widget.rows)
                    _Ground(
                      broken: row.isBroken,
                      child: slot(
                        AppPressable(
                          onTap: () => edit(row),
                          child: _PinnedName(child: _Name(row.name)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Scrollbar(
                controller: _columns,
                child: SingleChildScrollView(
                  controller: _columns,
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    children: [
                      slot(
                        _PinnedCells(
                          width: widget.columnWidth,
                          cells: [
                            for (final head in widget.heads)
                              _Head(head, centred: true),
                          ],
                        ),
                      ),
                      for (final row in widget.rows)
                        _Ground(
                          broken: row.isBroken,
                          child: slot(
                            // The name beside it takes the focus and the reader.
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              excludeFromSemantics: true,
                              onTap: () => edit(row),
                              child: _PinnedCells(
                                width: widget.columnWidth,
                                cells: [
                                  for (final cell in row.cells)
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: _Way(cell),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        for (final row in widget.rows)
          _Notes(row: row, heads: widget.heads, named: true),
      ],
    );
  }

  /// Two lines of the label style before the text scale.
  static const double _twoLines = 40;
}

class _PinnedName extends StatelessWidget {
  const _PinnedName({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Padding(
      padding: EdgeInsetsDirectional.only(
        start: context.spacing.lg,
        end: context.spacing.xs,
      ),
      child: child,
    ),
  );
}

class _PinnedCells extends StatelessWidget {
  const _PinnedCells({required this.width, required this.cells});

  final double width;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final cell in cells)
        SizedBox(
          width: width,
          child: Center(child: cell),
        ),
    ],
  );
}

class _Ground extends StatelessWidget {
  const _Ground({required this.broken, required this.child});

  final bool broken;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: broken
        ? context.colors.wash(context.colors.danger)
        : Colors.transparent,
    child: child,
  );
}

class _Head extends StatelessWidget {
  const _Head(this.text, {this.centred = false});

  final String text;
  final bool centred;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    textAlign: centred ? TextAlign.center : TextAlign.start,
    style: context.typography.label.copyWith(color: context.colors.textMuted),
  );
}

class _Name extends StatelessWidget {
  const _Name(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => PrivateText(
    favoriteLabel(name),
    category: PrivacyCategory.rules,
    revealable: false,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: context.typography.label.copyWith(color: context.colors.textPrimary),
  );
}

/// What is expected, or as a pill what comes of it instead.
class _Way extends StatelessWidget {
  const _Way(this.cell);

  final _Cell cell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final style = context.typography.label;
    final (:expected, now: _, :turned) = cell;
    if (expected == null) {
      return Text(
        l10n.controlNamesUnset,
        textAlign: TextAlign.center,
        style: style.copyWith(color: colors.textMuted),
      );
    }
    final (way, tone) = switch ((turned?.check.after.way, cell.strayWay)) {
      (final way?, _) => (way, AppStatusTone.danger),
      (null, final way?) => (way, AppStatusTone.warning),
      (null, null) => (expected, null),
    };
    final text = controlWayShort(way, l10n);
    return tone == null
        ? Text(text, style: style.copyWith(color: colors.textSecondary))
        : AppStatusPill(text: text, tone: tone);
  }
}

/// Why a cell does not say what is expected of it.
class _Notes extends StatelessWidget {
  const _Notes({required this.row, required this.heads, this.named = false});

  final _Row row;
  final List<String> heads;

  /// Set where the note does not stand under its own name.
  final bool named;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final notes = [
      for (final (index, cell) in row.cells.indexed)
        if (_reasonOf(cell, l10n) case final reason?)
          [
            if (named) favoriteLabel(row.name),
            if (heads.length > 1) heads[index],
            reason,
          ].join(' · '),
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.lg,
        named ? spacing.sm : 0,
        spacing.lg,
        spacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final note in notes)
            PrivateText(
              note,
              category: PrivacyCategory.rules,
              revealable: named,
              style: context.typography.label.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  static String? _reasonOf(_Cell cell, AppLocalizations l10n) {
    final (:expected, :now, :turned) = cell;
    if (expected == null) return null;
    final String why;
    if (turned case (:final list, check: _)) {
      why = l10n.controlNamesByUpdate(list);
    } else if (cell.strayWay case final way?) {
      why = l10n.heldUpdateNow(ruleDirectionLabel(way, l10n));
    } else if (now != null && now.before.way == null) {
      why = l10n.controlNamesUnsettled;
    } else {
      return null;
    }
    final wanted = l10n.controlNamesExpected(
      ruleDirectionLabel(expected, l10n),
    );
    return '$wanted · $why';
  }
}
