import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/traffic/rule_translation.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import 'rule_labels.dart';
import 'rule_list_providers.dart';
import 'traffic_providers.dart';

/// Read from the engine when opened and dropped with the sheet: the names are
/// the device's traffic, kept nowhere on this side.
Future<void> showRecentNamesSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).splitRecentTitle,
  scrolls: false,
  builder: (context) => const _RecentNames(),
);

/// The same names, chosen into the favorites a draft of the rules is checked
/// against instead of into rules.
Future<void> showRecentFavoritesSheet(BuildContext context) =>
    showAppSheet<void>(
      context: context,
      title: AppLocalizations.of(context).ruleDraftFromRecent,
      scrolls: false,
      builder: (context) => const _RecentNames(favorites: true),
    );

class _RecentNames extends ConsumerStatefulWidget {
  const _RecentNames({this.favorites = false});

  final bool favorites;

  @override
  ConsumerState<_RecentNames> createState() => _RecentNamesState();
}

class _RecentNamesState extends ConsumerState<_RecentNames> {
  late final Future<List<String>?> _names = ref
      .read(tunnelChannelProvider)
      .recentNames();

  final Set<String> _chosen = <String>{};
  late RuleDirection _direction =
      (ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty)
          .listedDirection;
  bool _busy = false;

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final rules = [
      for (final name in _chosen)
        ?parseRule(kind: RuleKind.zone, value: name, direction: _direction),
    ];
    setState(() => _busy = true);
    final stored = widget.favorites
        ? await controller.editFavorites(
            (favorites) => [...favorites, ..._chosen],
          )
        : await controller.importRules(rules, replace: false);
    if (!mounted) return;
    switch (stored) {
      case Failure(:final failure):
        setState(() => _busy = false);
        toasts.failure(failure, l10n);
      case Success():
        if (!widget.favorites) {
          toasts.success(l10n.splitRulesImported(rules.length));
        }
        Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final inset = EdgeInsets.symmetric(horizontal: spacing.lg);
    final policy =
        ref.watch(decidingTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final rules = policy.rulesInForce;
    final lists = ref.watch(ruleListLookupProvider);

    Widget note(String text) => Padding(
      padding: inset,
      child: Text(
        text,
        style: context.typography.body.copyWith(
          color: context.colors.textMuted,
        ),
      ),
    );

    return FutureBuilder<List<String>?>(
      future: _names,
      builder: (context, snapshot) => switch (snapshot) {
        AsyncSnapshot(connectionState: ConnectionState.waiting) => const Center(
          child: AppProgress(),
        ),
        AsyncSnapshot(data: null) => note(l10n.splitRecentUnavailable),
        AsyncSnapshot(data: final names?) when names.isEmpty => note(
          l10n.splitRecentNone,
        ),
        AsyncSnapshot(data: final names?) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: names.length,
                itemBuilder: (context, index) {
                  final name = names[index];
                  final decided = decideName(rules, name, lists: lists).rule;
                  return AppCheckboxTile(
                    title: name,
                    titlePrivacy: PrivacyCategory.rules,
                    subtitle: ruleDirectionLabel(
                      decided?.direction ?? policy.defaultInForce,
                      l10n,
                    ),
                    value: _chosen.contains(name),
                    onChanged: _busy
                        ? null
                        : (checked) => setState(
                            () => checked
                                ? _chosen.add(name)
                                : _chosen.remove(name),
                          ),
                  );
                },
              ),
            ),
            if (!widget.favorites) ...[
              SizedBox(height: spacing.md),
              Padding(
                padding: inset,
                child: AppSegmented<RuleDirection>(
                  segments: [
                    for (final direction in const [
                      RuleDirection.tunnel,
                      RuleDirection.bypass,
                    ])
                      AppSegment(
                        value: direction,
                        label: ruleDirectionLabel(direction, l10n),
                      ),
                  ],
                  value: _direction,
                  onChanged: (direction) =>
                      setState(() => _direction = direction),
                ),
              ),
            ],
            SizedBox(height: spacing.md),
            Padding(
              padding: inset,
              child: AppButton(
                label: l10n.splitRecentAdd(_chosen.length),
                loading: _busy,
                expand: true,
                onPressed: _chosen.isEmpty || _busy
                    ? null
                    : () => unawaited(_add()),
              ),
            ),
          ],
        ),
      },
    );
  }
}
