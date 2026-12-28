import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/share/share_providers.dart';
import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/search_field.dart';
import 'diagnostics_providers.dart';
import 'privacy_providers.dart';

const String _fileName = 'verqis-diagnostics.txt';

/// The snapshot itself: a section at a time, searched, collected again on
/// demand. Nothing is sent. The file is sealed to the developer's key as a file
/// or share, and left clear when copied.
class SnapshotScreen extends ConsumerStatefulWidget {
  const SnapshotScreen({super.key});

  @override
  ConsumerState<SnapshotScreen> createState() => _SnapshotScreenState();
}

class _SnapshotScreenState extends ConsumerState<SnapshotScreen> {
  String _query = '';

  /// Opened by hand. A search opens every section with a match on its own.
  final Set<DiagnosticsTopic> _open = {};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final snapshot = ref.watch(diagnosticsSnapshotProvider);
    final value = snapshot.value;
    final sealed = switch (ref.watch(sealedDiagnosticsProvider).value) {
      (:final of, :final envelope) when identical(of, value) => envelope,
      _ => null,
    };
    final needle = _query.trim().toLowerCase();

    return AppScreen(
      title: l10n.screenSnapshot,
      actions: [
        AppScreenAction(
          icon: AppIcons.refresh,
          tooltip: l10n.diagnosticsRecollect,
          busy: snapshot.isLoading,
          onPressed: () => ref.invalidate(diagnosticsSnapshotProvider),
        ),
        AppScreenAction(
          icon: AppIcons.copy,
          tooltip: l10n.commonCopy,
          onPressed: value == null
              ? null
              : () => unawaited(copyText(ref, l10n, value.text)),
        ),
      ],
      bottom: Row(
        children: [
          ...[
            Expanded(
              child: AppButton(
                label: l10n.loggingExport,
                icon: AppIcons.exportConfig,
                variant: AppButtonVariant.tonal,
                onPressed: sealed == null
                    ? null
                    : () => unawaited(
                        saveTextAsFile(
                          ref,
                          l10n,
                          fileName: _fileName,
                          text: sealed,
                        ),
                      ),
              ),
            ),
            SizedBox(width: spacing.sm),
          ],
          Expanded(
            child: AppButton(
              label: l10n.commonShare,
              icon: AppIcons.share,
              variant: AppButtonVariant.tonal,
              onPressed: sealed == null
                  ? null
                  : () => unawaited(
                      ref
                          .read(fileExchangeProvider)
                          .shareTextFile(fileName: _fileName, text: sealed),
                    ),
            ),
          ),
        ],
      ),
      edgeToEdge: (context, column, end) => switch (snapshot) {
        AsyncValue(isLoading: true, value: null) => const Center(
          child: AppProgress(),
        ),
        AsyncValue(value: final DiagnosticsSnapshot taken) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: column,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppHint(
                    title: l10n.diagnosticsCollectedAt(
                      MaterialLocalizations.of(context).formatTimeOfDay(
                        TimeOfDay.fromDateTime(taken.collectedAt),
                        alwaysUse24HourFormat: true,
                      ),
                    ),
                    text: l10n.diagnosticsSealedNote,
                  ),
                  SizedBox(height: spacing.sm),
                  SearchField(
                    hint: l10n.diagnosticsSearch,
                    query: _query,
                    onQuery: (query) => setState(() => _query = query),
                  ),
                  SizedBox(height: spacing.md),
                ],
              ),
            ),
            Expanded(
              child: _Sections(
                sections: taken.sections,
                needle: needle,
                open: _open,
                padding: column + end,
                onToggle: (topic) => setState(
                  () => _open.contains(topic)
                      ? _open.remove(topic)
                      : _open.add(topic),
                ),
              ),
            ),
          ],
        ),
        _ => Padding(
          padding: column + end,
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: AppBanner(
              kind: AppMessageKind.error,
              message: l10n.diagnosticsFailed,
              action: AppButton(
                label: l10n.diagnosticsRecollect,
                variant: AppButtonVariant.tonal,
                onPressed: () => ref.invalidate(diagnosticsSnapshotProvider),
              ),
            ),
          ),
        ),
      },
    );
  }
}

class _Sections extends StatelessWidget {
  const _Sections({
    required this.sections,
    required this.needle,
    required this.open,
    required this.padding,
    required this.onToggle,
  });

  final List<DiagnosticsSection> sections;
  final String needle;
  final Set<DiagnosticsTopic> open;
  final EdgeInsets padding;
  final ValueChanged<DiagnosticsTopic> onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shown = [
      for (final section in sections)
        if (_linesOf(section) case final lines
            when needle.isEmpty || lines.isNotEmpty)
          (section: section, lines: lines),
    ];
    if (shown.isEmpty) {
      return Padding(
        padding: padding,
        child: AppEmptyState(
          icon: AppIcons.search,
          title: l10n.commonNothingFound,
        ),
      );
    }

    final spacing = context.spacing;
    final colors = context.colors;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              for (final (:section, :lines) in shown) ...[
                SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: section.topic.title,
                    count: lines.length,
                    open: needle.isNotEmpty || open.contains(section.topic),
                    onToggle: () => onToggle(section.topic),
                  ),
                ),
                // The log section alone runs to thousands of lines.
                AppSliverReveal(
                  key: ValueKey(section.topic),
                  sliver: needle.isNotEmpty || open.contains(section.topic)
                      ? SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            spacing.md,
                            spacing.xs,
                            spacing.md,
                            spacing.md,
                          ),
                          sliver: SliverList.builder(
                            itemCount: lines.length,
                            itemBuilder: (context, index) => PrivateText(
                              lines[index],
                              category: PrivacyCategory.addresses,
                              selectable: true,
                              style: context.typography.mono.copyWith(
                                color: section.absence == null
                                    ? colors.textPrimary
                                    : colors.textMuted,
                              ),
                            ),
                          ),
                        )
                      : null,
                ),
                SliverToBoxAdapter(child: SizedBox(height: spacing.sm)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Every line while nothing is searched. The absence counts as a line.
  List<String> _linesOf(DiagnosticsSection section) {
    final all = [?section.absence, ...section.lines];
    if (needle.isEmpty) return all;
    return [
      for (final line in all)
        if (line.toLowerCase().contains(needle)) line,
    ];
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    required this.open,
    required this.onToggle,
  });

  final String title;
  final int count;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.zero,
      child: AppListTile(
        icon: open ? AppIcons.collapse : AppIcons.expand,
        title: title,
        onTap: onToggle,
        trailing: Text(
          '$count',
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
      ),
    );
  }
}
