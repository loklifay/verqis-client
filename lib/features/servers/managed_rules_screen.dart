import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/managed_rules_codec.dart';
import '../../data/install/managed_rules_dns.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_screen.dart';
import '../traffic/key_bound_card.dart';
import '../traffic/rule_sheet.dart';
import 'missing_server_screen.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';

/// The owner's draft of the set the devices fetch. Nothing reaches the server
/// before it is published. An empty [containerName] is the whole server's
/// set, which AmneziaDNS answers.
class ManagedRulesScreen extends ConsumerStatefulWidget {
  const ManagedRulesScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<ManagedRulesScreen> createState() => _ManagedRulesScreenState();
}

class _ManagedRulesScreenState extends ConsumerState<ManagedRulesScreen> {
  List<TrafficRule>? _draft;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);
    final record = server == null
        ? null
        : _whole
        ? amneziaDnsRecordOf(server)
        : server.tunnelContainerNamed(widget.containerName);
    if (server == null || record == null) {
      return MissingServerScreen(
        title: l10n.managedRulesTitle,
        icon: AppIcons.splitTunneling,
      );
    }
    final published = record.hasPatch(ServerPatchId.managedRules);
    final current = decodeManagedRules(
      record.settingsOfPatch(ServerPatchId.managedRules),
    );
    final draft = _draft ?? current;
    final busy = ref
        .watch(serverPatchesControllerProvider(widget.serverId))
        .isLoading;
    final changed = !published || !_sameDirections(draft, current);

    return AppScreen(
      title: l10n.managedRulesTitle,
      subtitle: _whole ? null : entranceSubtitle(server, record, l10n),
      scrollable: false,
      create: [
        AppMenuItem(
          label: l10n.splitAddRule,
          icon: AppIcons.splitTunneling,
          onSelected: () => unawaited(_addRule(draft)),
        ),
      ],
      menu: [
        if (published)
          AppMenuItem(
            label: l10n.managedRulesRemove,
            icon: AppIcons.delete,
            danger: true,
            enabled: !busy,
            onSelected: () => unawaited(_remove(l10n, current)),
          ),
      ],
      bottom: Padding(
        padding: EdgeInsets.all(spacing.lg),
        child: AppButton(
          label: l10n.managedRulesPublish,
          expand: true,
          onPressed: busy || !changed
              ? null
              : () => unawaited(_publish(l10n, draft)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(
            title: l10n.managedRulesHint,
            text: _whole
                ? l10n.managedRulesIntroServer
                : l10n.managedRulesIntro,
            rememberAs: 'managed-rules',
          ),
          SizedBox(height: spacing.md),
          Expanded(
            child: draft.isEmpty
                ? AppEmptyState(
                    icon: AppIcons.splitTunneling,
                    title: l10n.managedRulesEmptyTitle,
                    message: l10n.managedRulesEmptyMessage,
                  )
                : AppCard(
                    padding: EdgeInsets.symmetric(vertical: spacing.sm),
                    child: ListView.builder(
                      itemCount: draft.length,
                      itemBuilder: (context, index) => KeyRuleRow(
                        rule: draft[index],
                        onRemove: () => setState(
                          () => _draft = [...draft]..removeAt(index),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _addRule(List<TrafficRule> draft) async {
    final rule = await askForRule(context, ref);
    if (rule == null || !mounted) return;
    // Equal by kind and value: another direction replaces the rule in place.
    setState(
      () => _draft = [
        for (final held in draft) held == rule ? rule : held,
        if (!draft.contains(rule)) rule,
      ],
    );
  }

  bool get _whole => widget.containerName.isEmpty;

  /// An XRay entrance that still drops anything but names is opened first, on
  /// the owner's word: it restarts.
  Future<void> _publish(AppLocalizations l10n, List<TrafficRule> draft) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final toasts = scope.read(toastQueueProvider.notifier);
    var openXray = false;
    if (_whole) {
      switch (await withScopedServerPatches(
        scope,
        widget.serverId,
        (patches) => patches.xrayBlocksManagedRules(),
      )) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
          return;
        case Success(value: true):
          if (!mounted) return;
          openXray = await showAppConfirm(
            context: context,
            title: l10n.managedRulesXrayTitle,
            message: l10n.managedRulesXrayMessage,
            icon: AppIcons.rulesFromServer,
            confirmLabel: l10n.managedRulesXrayConfirm,
          );
          if (!openXray) return;
        case Success():
          break;
      }
    }
    if (!await _write(scope, l10n, draft, openXray: openXray)) return;
    toasts.success(l10n.managedRulesPublished);
    if (mounted) setState(() => _draft = null);
  }

  /// Taken off at once: the devices keep what they accepted either way, and
  /// publishing the same set again undoes it.
  Future<void> _remove(
    AppLocalizations l10n,
    List<TrafficRule> published,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    if (!await _write(scope, l10n, null)) return;
    if (mounted) setState(() => _draft = null);
    scope
        .read(toastQueueProvider.notifier)
        .undoable(
          l10n.managedRulesRemoved,
          description: l10n.managedRulesRemoveMessage,
          undoLabel: l10n.commonUndo,
          onUndo: () => unawaited(_write(scope, l10n, published)),
        );
  }

  Future<bool> _write(
    ProviderContainer scope,
    AppLocalizations l10n,
    List<TrafficRule>? rules, {
    bool openXray = false,
  }) => writeServerPatches(
    scope,
    l10n,
    widget.serverId,
    working: rules == null
        ? l10n.managedRulesRemoving
        : l10n.managedRulesPublishing,
    write: (patches) => _whole
        ? patches.setServerManagedRules(rules, openXray: openXray)
        : patches.setManagedRules(widget.containerName, rules),
  );

  /// Rules are equal by kind and value alone, so the direction is compared too.
  static bool _sameDirections(List<TrafficRule> a, List<TrafficRule> b) =>
      listEquals(a, b) &&
      [
        for (final (index, rule) in a.indexed)
          rule.direction == b[index].direction,
      ].every((same) => same);
}
