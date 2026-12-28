import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/traffic/control_routes.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import 'control_labels.dart';
import 'control_routes_providers.dart';
import 'rule_labels.dart';
import 'traffic_providers.dart';

/// Where [name] is to go under every set of rules, or a new name without one.
Future<void> showControlNameSheet(BuildContext context, {String? name}) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<void>(
    context: context,
    title: name == null ? l10n.controlNamesAdd : favoriteLabel(name),
    titlePrivacy: name == null ? null : PrivacyCategory.rules,
    builder: (context) => _ControlNameSheet(name: name),
  );
}

/// One name in every column at once. Nothing is stored until it is saved.
class _ControlNameSheet extends ConsumerStatefulWidget {
  const _ControlNameSheet({required this.name});

  final String? name;

  @override
  ConsumerState<_ControlNameSheet> createState() => _ControlNameSheetState();
}

class _ControlNameSheetState extends ConsumerState<_ControlNameSheet> {
  static const List<RuleDirection?> _ways = [
    null,
    RuleDirection.tunnel,
    RuleDirection.bypass,
    RuleDirection.block,
  ];

  final TextEditingController _text = TextEditingController();

  /// What was chosen here, by the profile of the column.
  final Map<String?, RuleDirection?> _chosen = {};
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  RuleDirection? _wayIn(ControlledPolicy column) =>
      _chosen.containsKey(column.profileId)
      ? _chosen[column.profileId]
      : column.policy.controlRoutes[widget.name];

  Future<void> _save(List<ControlledPolicy> columns) async {
    final l10n = AppLocalizations.of(context);
    final name = widget.name ?? normalizeFavorite(_text.text);
    if (name == null) {
      setState(() => _problem = l10n.ruleDraftFavoriteInvalid);
      return;
    }
    final changed = [
      for (final column in columns)
        if (_chosen.containsKey(column.profileId)) column,
    ];
    final full = changed.any(
      (column) =>
          _chosen[column.profileId] != null &&
          !column.policy.favorites.contains(name) &&
          column.policy.favorites.length >= favoritesLimit,
    );
    if (full) {
      setState(() => _problem = l10n.ruleDraftFavoritesFull(favoritesLimit));
      return;
    }
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    await _store([
      for (final (:profileId, policy: _) in changed)
        () => controller.setControlRoute(
          name,
          _chosen[profileId],
          target: (profileId: profileId),
        ),
    ]);
  }

  Future<void> _remove(List<ControlledPolicy> columns, String name) {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    return _store([
      for (final (:profileId, :policy) in columns)
        if (policy.favorites.contains(name))
          () => controller.removeControlName(
            name,
            target: (profileId: profileId),
          ),
    ]);
  }

  Future<void> _store(List<Future<Result<void>> Function()> writes) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    for (final write in writes) {
      if (await write() case Failure(:final failure)) {
        toasts.failure(failure, l10n);
        if (mounted) setState(() => _busy = false);
        return;
      }
    }
    if (mounted) await Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final columns = ref.watch(controlledPoliciesNowProvider);
    final name = widget.name;
    final problem = _problem;
    String label(RuleDirection? way) =>
        way == null ? l10n.controlNamesUnset : ruleDirectionLabel(way, l10n);
    final ready = name == null
        ? _chosen.values.any((way) => way != null)
        : _chosen.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (name == null) ...[
          AppTextField(
            controller: _text,
            hint: l10n.ruleDraftFavoriteHint,
            errorText: problem,
            privacy: PrivacyCategory.rules,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_problem != null) setState(() => _problem = null);
            },
          ),
          SizedBox(height: spacing.md),
        ],
        for (final column in columns)
          AppMenuTile(
            title: columns.length == 1
                ? l10n.controlNamesWhere
                : controlColumnName(ref, column.profileId, l10n),
            subtitle: label(_wayIn(column)),
            entries: [
              for (final way in _ways)
                AppMenuItem(
                  label: label(way),
                  checked: _wayIn(column) == way,
                  onSelected: () =>
                      setState(() => _chosen[column.profileId] = way),
                ),
            ],
          ),
        if (name != null && problem != null)
          Text(
            problem,
            style: context.typography.label.copyWith(
              color: context.colors.danger,
            ),
          ),
        SizedBox(height: spacing.lg),
        AppButton(
          label: name == null ? l10n.commonAdd : l10n.commonSave,
          expand: true,
          loading: _busy,
          onPressed: _busy || !ready ? null : () => unawaited(_save(columns)),
        ),
        if (name != null) ...[
          SizedBox(height: spacing.sm),
          AppButton(
            label: l10n.ruleDraftFavoriteRemove,
            variant: AppButtonVariant.text,
            expand: true,
            onPressed: _busy ? null : () => unawaited(_remove(columns, name)),
          ),
        ],
      ],
    );
  }
}
