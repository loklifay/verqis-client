import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../core/text/punycode.dart';
import '../../data/traffic/rule_list_index.dart';
import '../../domain/traffic/rule_list.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'rule_labels.dart';
import 'rule_list_providers.dart';
import 'traffic_providers.dart';

/// A request to bring [entry] of [list] into view: its category opens and
/// its summary searches for the entry. Compared by identity, one per press.
final class RuleListReveal {
  RuleListReveal({required this.list, required this.entry});

  /// Of [RuleKind.list].
  final TrafficRule list;
  final RuleListEntry entry;
}

/// A fetched list as one block of a category: what its file holds, its first
/// lines and a search through all of it. A sliver, so results build lazily.
class RuleListSummary extends ConsumerStatefulWidget {
  const RuleListSummary({
    super.key,
    required this.rule,
    required this.file,
    required this.exceptions,
    required this.unsupported,
    this.dimmed = false,
    this.reveal,
  });

  /// Of [RuleKind.list].
  final TrafficRule rule;

  /// Null where the policy describes no file by the rule's digest.
  final RuleListFile? file;

  /// The AdBlock `@@` file, pointing the other way from the list.
  final bool exceptions;

  final RuleUnsupportedReason? unsupported;

  /// Inside a switched-off category.
  final bool dimmed;

  /// Owned by the screen. The summary of the asked list answers and clears it.
  final ValueNotifier<RuleListReveal?>? reveal;

  @override
  ConsumerState<RuleListSummary> createState() => _RuleListSummaryState();
}

class _RuleListSummaryState extends ConsumerState<RuleListSummary> {
  static const Duration _typingPause = Duration(milliseconds: 300);
  static const int _firstLines = 5;

  final TextEditingController _query = TextEditingController();
  final FocusNode _field = FocusNode();
  final GlobalKey _header = GlobalKey();
  Timer? _typing;

  /// Null while nothing is asked, when the first lines show.
  RuleListMatches? _found;

  /// The entry a [RuleListReveal] brought here, above the matches until the
  /// query is typed over.
  RuleListEntry? _pinned;

  /// Drops the answer to a query typed over before it arrived.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    widget.reveal?.addListener(_revealAsked);
    // Mounted by the request itself when the category was folded.
    _revealAsked();
  }

  @override
  void didUpdateWidget(RuleListSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rule.value != widget.rule.value) _pinned = null;
    if (oldWidget.reveal == widget.reveal) return;
    oldWidget.reveal?.removeListener(_revealAsked);
    widget.reveal?.addListener(_revealAsked);
  }

  @override
  void dispose() {
    widget.reveal?.removeListener(_revealAsked);
    _typing?.cancel();
    _field.dispose();
    _query.dispose();
    super.dispose();
  }

  void _revealAsked() {
    final asked = widget.reveal?.value;
    if (asked == null || asked.list.value != widget.rule.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(asked));
  }

  /// After a frame, so the opened category has a size to scroll to.
  void _show(RuleListReveal asked) {
    final reveal = widget.reveal;
    if (!mounted || reveal == null || !identical(reveal.value, asked)) return;
    reveal.value = null;
    final shown = toUnicodeDomain(asked.entry.value);
    _query.text = shown;
    setState(() => _pinned = asked.entry);
    _changed(shown);
    // A field not built yet, while the file is read, takes the focus when it is.
    _field.requestFocus();
    if (_header.currentContext case final header?) {
      final motion = context.motion;
      unawaited(
        Scrollable.ensureVisible(
          header,
          alignment: 0.1,
          duration: motion.screen,
          curve: motion.standard,
        ),
      );
    }
  }

  void _changed(String text) {
    _typing?.cancel();
    _typing = Timer(_typingPause, () => unawaited(_search(text)));
  }

  Future<void> _search(String text) async {
    final asked = ++_asked;
    if (text.trim().isEmpty) {
      setState(() => _found = null);
      return;
    }
    final index = ref.read(ruleListIndexProvider(widget.rule.value)).value;
    if (index == null) return;
    final found = await ref.read(ruleListSearchProvider)(index, text);
    if (!mounted || asked != _asked) return;
    setState(() => _found = found);
  }

  @override
  Widget build(BuildContext context) {
    final digest = widget.rule.value;
    ref.listen(ruleListIndexProvider(digest), (_, next) {
      if (next.value != null && _query.text.trim().isNotEmpty) {
        unawaited(_search(_query.text));
      }
    });
    final index = ref.watch(ruleListIndexProvider(digest));
    final loaded = index.value;
    final found = _found;
    final pinned = _pinned;
    final matched =
        found?.entries ??
        [
          if (loaded != null)
            for (final entry in [
              for (final zone in loaded.zones.take(_firstLines))
                (value: zone, zone: true),
              for (final name in loaded.names.take(_firstLines))
                (value: name, zone: false),
            ].take(_firstLines))
              entry,
        ];
    final entries = pinned == null || matched.isEmpty
        ? matched
        : [
            pinned,
            ...matched.where((entry) => entry != pinned),
          ].take(matched.length).toList();

    return SliverOpacity(
      opacity: widget.dimmed ? 0.5 : 1,
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: _Header(
              key: _header,
              rule: widget.rule,
              file: widget.file,
              exceptions: widget.exceptions,
              unsupported: widget.unsupported,
              index: index,
              query: _query,
              field: _field,
              onQuery: (text) {
                if (_pinned != null) setState(() => _pinned = null);
                _changed(text);
              },
            ),
          ),
          SliverList.builder(
            itemCount: entries.length,
            itemBuilder: (context, position) => _EntryRow(
              entry: entries[position],
              list: widget.rule,
              pinned: entries[position] == pinned,
            ),
          ),
          if (found != null) SliverToBoxAdapter(child: _Matches(found: found)),
        ],
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    super.key,
    required this.rule,
    required this.file,
    required this.exceptions,
    required this.unsupported,
    required this.index,
    required this.query,
    required this.field,
    required this.onQuery,
  });

  final TrafficRule rule;
  final RuleListFile? file;
  final bool exceptions;
  final RuleUnsupportedReason? unsupported;
  final AsyncValue<RuleListIndex?> index;
  final TextEditingController query;
  final FocusNode field;
  final ValueChanged<String> onQuery;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final label = context.typography.label;
    final title = exceptions ? l10n.ruleListExceptions : l10n.ruleKindList;
    final held = file;
    final zones = held == null
        ? 0
        : held.zones.values.fold(0, (sum, count) => sum + count);
    final summary = [
      if (held != null && held.names > 0) l10n.ruleListNames(held.names),
      if (zones > 0) l10n.ruleListZones(zones),
      ruleDirectionLabel(
        rule.direction.withoutTheBypass(
          enabled: ref.watch(dpiBypassEnabledControllerProvider),
        ),
        l10n,
      ),
    ].join(' · ');
    final reason = unsupported;

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        spacing.lg,
        spacing.sm,
        spacing.sm,
        spacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: context.typography.body.copyWith(
                        color: reason == null
                            ? colors.textPrimary
                            : colors.textMuted,
                      ),
                    ),
                    SizedBox(height: spacing.xs),
                    Text(
                      summary,
                      style: label.copyWith(color: colors.textMuted),
                    ),
                    if (reason != null)
                      Padding(
                        padding: EdgeInsets.only(top: spacing.xs),
                        child: Text(
                          ruleUnsupportedLabel(reason, l10n),
                          style: label.copyWith(color: colors.warning),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: spacing.sm),
              // Its own semantics node, so the switch does not merge into the row.
              Semantics(
                container: true,
                child: AppSwitch(
                  label: title,
                  value: rule.enabled,
                  onChanged: (value) => unawaited(
                    ref
                        .read(trafficPolicyControllerProvider.notifier)
                        .toggleRule(rule, enabled: value),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.sm),
          switch (index) {
            AsyncData(value: _?) => Padding(
              padding: EdgeInsetsDirectional.only(end: spacing.sm),
              child: AppTextField(
                controller: query,
                focusNode: field,
                hint: l10n.ruleListSearch,
                onChanged: onQuery,
                privacy: PrivacyCategory.rules,
              ),
            ),
            AsyncData() || AsyncError() => Text(
              l10n.ruleListAbsent,
              style: label.copyWith(color: colors.warning),
            ),
            AsyncLoading() => Text(
              l10n.ruleListReading,
              style: label.copyWith(color: colors.textMuted),
            ),
          },
        ],
      ),
    );
  }
}

/// A line of the list. Its menu turns the name the other way by a rule written
/// by hand, which wins over the list at the same name.
class _EntryRow extends ConsumerWidget {
  const _EntryRow({
    required this.entry,
    required this.list,
    required this.pinned,
  });

  final RuleListEntry entry;
  final TrafficRule list;
  final bool pinned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final shown = toUnicodeDomain(entry.value);
    final kind = entry.zone ? RuleKind.zone : RuleKind.domain;
    final other = list.direction == RuleDirection.tunnel
        ? RuleDirection.bypass
        : RuleDirection.tunnel;

    return AppMenuAnchor(
      opensOnTap: true,
      entries: [
        AppMenuItem(
          label: l10n.commonCopy,
          icon: AppIcons.copy,
          onSelected: () => unawaited(copyText(ref, l10n, shown)),
        ),
        AppMenuItem(
          label: other.leavesTunnel
              ? l10n.splitAnswerToBypass
              : l10n.splitAnswerToTunnel,
          icon: AppIcons.splitTunneling,
          onSelected: () => unawaited(_except(ref, l10n, kind, other)),
        ),
      ],
      child: Semantics(
        selected: pinned ? true : null,
        child: Container(
          color: pinned ? colors.accent.withValues(alpha: 0.12) : null,
          padding: EdgeInsetsDirectional.fromSTEB(
            spacing.lg,
            spacing.xs,
            spacing.lg,
            spacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: PrivateText(
                  shown,
                  category: PrivacyCategory.rules,
                  style: context.typography.mono.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              SizedBox(width: spacing.sm),
              Text(
                ruleKindLabel(kind, l10n),
                style: context.typography.label.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _except(
    WidgetRef ref,
    AppLocalizations l10n,
    RuleKind kind,
    RuleDirection direction,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final rule = parseRule(
      kind: kind,
      value: entry.value,
      direction: direction,
    );
    if (rule == null) return;
    switch (await ref
        .read(trafficPolicyControllerProvider.notifier)
        .addRule(rule)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        toasts.success(l10n.splitRuleAdded);
    }
  }
}

/// Said under the results: a query that found nothing, or more than is shown.
class _Matches extends StatelessWidget {
  const _Matches({required this.found});

  final RuleListMatches found;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shown = found.entries.length;
    final text = switch (found.total) {
      0 => l10n.ruleListNothingFound,
      final total when total > shown => l10n.ruleListMatchesCapped(
        shown,
        total,
      ),
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.lg,
        spacing.xs,
        spacing.lg,
        spacing.sm,
      ),
      child: Text(
        text,
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
      ),
    );
  }
}
