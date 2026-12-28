import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import 'control_name_sheet.dart';
import 'control_names_table.dart';
import 'control_routes_providers.dart';
import 'held_update_screen.dart';
import 'traffic_providers.dart';

/// The names a list update may not reroute: where each is to go under every
/// set of rules, and the updates held back for it.
class ControlNamesScreen extends ConsumerWidget {
  const ControlNamesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final checks = ref.watch(
      trafficPolicyControllerProvider.select(
        (policy) => policy.value?.checksListUpdates,
      ),
    );
    if (checks == null) {
      return AppScreen(
        title: l10n.screenControlNames,
        child: const Center(child: AppProgress()),
      );
    }
    final columns = ref.watch(controlledPoliciesNowProvider);
    final held = ref.watch(heldUpdatesProvider);
    final names = <String>{
      for (final (profileId: _, :policy) in columns) ...policy.favorites,
    }.toList();
    final sources = <String>{
      for (final (profileId: _, :policy) in columns)
        for (final group in policy.groups)
          if (group.isFetched) group.id,
    };

    return AppScreen(
      title: l10n.screenControlNames,
      create: [
        AppMenuItem(
          label: l10n.controlNamesAdd,
          icon: AppIcons.create,
          onSelected: () => unawaited(showControlNameSheet(context)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStage(
            title: l10n.controlNamesCheck,
            status: held.isNotEmpty
                ? l10n.controlNamesWaiting(held.length, sources.length)
                : checks
                ? l10n.controlNamesNoneHeld
                : l10n.splitOff,
            tone: held.isNotEmpty
                ? AppStatusTone.warning
                : checks
                ? AppStatusTone.good
                : AppStatusTone.neutral,
            value: checks,
            onChanged: (enabled) => unawaited(_switch(ref, l10n, enabled)),
          ),
          SizedBox(height: spacing.md),
          if (names.isEmpty)
            AppEmptyState(
              icon: AppIcons.activeCard,
              title: l10n.controlNamesEmpty,
              message: l10n.controlNamesMessage,
            )
          else
            AppSection(
              label: l10n.controlNamesWhere,
              child: ControlNamesTable(
                names: names,
                columns: columns,
                held: held,
              ),
            ),
          if (held.isNotEmpty) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.controlNamesHeld,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [for (final entry in held) _HeldRow(entry: entry)],
                ),
              ),
            ),
          ],
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.controlNamesPrivate),
        ],
      ),
    );
  }

  static Future<void> _switch(
    WidgetRef ref,
    AppLocalizations l10n,
    bool enabled,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .setChecksListUpdates(enabled: enabled);
    if (stored case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _HeldRow extends ConsumerWidget {
  const _HeldRow({required this.entry});

  final HeldCategory entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (:group, :held) = entry;
    final turned = ref.watch(
      heldUpdateReviewProvider(group.id).select(
        (review) =>
            review.value?.review.checks.where((check) => check.turned).length,
      ),
    );
    final subtitle = [
      if (turned != null) l10n.heldUpdateTurned(turned),
      l10n.heldUpdateAge(agoLabel(l10n, DateTime.now().difference(held.since))),
    ].join(' · ');
    void open() => unawaited(context.push<void>(heldUpdateLocation(group.id)));
    // Beside large text a button leaves the name no room.
    if (isLargeText(context)) {
      return AppNavigationTile(
        icon: AppIcons.namedList,
        title: group.name,
        titlePrivacy: PrivacyCategory.rules,
        subtitle: subtitle,
        onTap: open,
      );
    }
    return AppListTile(
      icon: AppIcons.namedList,
      title: group.name,
      titlePrivacy: PrivacyCategory.rules,
      subtitle: subtitle,
      trailing: AppButton(
        label: l10n.heldUpdateDecide,
        variant: AppButtonVariant.tonal,
        onPressed: open,
      ),
    );
  }
}
