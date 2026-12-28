import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/traffic/control_routes.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import 'control_labels.dart';
import 'control_routes_providers.dart';
import 'list_checks_providers.dart';
import 'rule_labels.dart';
import 'traffic_providers.dart';

/// Where the update the category [groupId] is kept from is answered.
String heldUpdateLocation(String groupId) => Uri(
  path: AppRoutes.heldUpdate,
  queryParameters: {'id': groupId},
).toString();

/// A fetched list held back by the control names: what it would change, which
/// rule does it, and the answer.
class HeldUpdateScreen extends ConsumerStatefulWidget {
  const HeldUpdateScreen({required this.groupId, super.key});

  final String groupId;

  @override
  ConsumerState<HeldUpdateScreen> createState() => _HeldUpdateScreenState();
}

class _HeldUpdateScreenState extends ConsumerState<HeldUpdateScreen> {
  bool _busy = false;

  /// [answer] succeeds with false when another update came in place of the one
  /// shown, which then stays on the screen for an answer of its own.
  Future<void> _answer(Future<Result<bool>> Function() answer) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final answered = await answer();
    if (!mounted) return;
    setState(() => _busy = false);
    switch (answered) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: false):
        toasts.info(l10n.providerRulesVersionChanged);
      case Success(value: true):
        await Navigator.of(context).maybePop();
    }
  }

  Future<void> _pin(ControlCheck check) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final pinned = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .pinControlRoute(check);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (pinned) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        toasts.success(l10n.splitRuleAdded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final review = ref.watch(heldUpdateReviewProvider(widget.groupId));
    final shown = review.value;
    final menu = [
      AppMenuItem(
        label: l10n.screenControlNames,
        icon: AppIcons.activeCard,
        onSelected: () => unawaited(context.push<void>(AppRoutes.controlNames)),
      ),
    ];
    if (shown == null) {
      return AppScreen(
        title: l10n.heldUpdateTitle,
        menu: menu,
        child: review.isLoading
            ? const Center(child: AppProgress())
            : AppEmptyState(
                icon: AppIcons.namedList,
                title: review.hasError
                    ? l10n.heldUpdateTitle
                    : l10n.controlNamesNoneHeld,
                actionLabel: review.hasError ? l10n.commonRetry : null,
                onAction: review.hasError
                    ? () => ref.invalidate(
                        heldUpdateReviewProvider(widget.groupId),
                      )
                    : null,
              ),
      );
    }

    final held = shown.held;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final checks = ref.read(listChecksControllerProvider.notifier);
    return AppScreen(
      title: l10n.heldUpdateTitle,
      menu: menu,
      bottom: _Answers(
        busy: _busy,
        onKeep: () =>
            unawaited(_answer(() => checks.skip(widget.groupId, held))),
        onAccept: () => unawaited(
          _answer(() => controller.acceptHeldUpdate(widget.groupId, held)),
        ),
      ),
      child: _Review(
        shown: shown,
        onPin: _busy ? null : (check) => unawaited(_pin(check)),
      ),
    );
  }
}

class _Review extends ConsumerWidget {
  const _Review({required this.shown, required this.onPin});

  final HeldReview shown;
  final ValueChanged<ControlCheck>? onPin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final (:held, :group, :review) = shown;
    final (:before, :after, :added, :removed) = review.change;
    final policies = ref.watch(controlledPoliciesNowProvider);
    final turned = [
      for (final check in review.checks)
        if (check.turned) check,
    ];
    final checks = [
      ...turned,
      for (final check in review.checks)
        if (!check.turned) check,
    ];
    final covered = ref.watch(privacyHidesProvider(PrivacyCategory.rules));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStage(
          title: covered ? l10n.ruleGroup : group.name,
          status: l10n.heldUpdateLoaded(
            agoLabel(l10n, DateTime.now().difference(held.fetchedAt)),
          ),
          tone: AppStatusTone.warning,
          child: AppStageWell(
            icon: AppIcons.namedList,
            title: l10n.heldUpdateChange(before, after),
            detail: l10n.heldUpdateCounts(added, removed),
          ),
        ),
        SizedBox(height: spacing.md),
        if (turned.firstOrNull case final first?)
          _Cause(check: first, policies: policies, onPin: onPin)
        else
          AppBanner(
            kind: AppMessageKind.success,
            message: l10n.heldUpdateClear,
          ),
        if (checks.isNotEmpty) ...[
          SizedBox(height: spacing.lg),
          AppSection(
            label:
                '${l10n.screenControlNames} · '
                '${l10n.heldUpdateTurned(turned.length)}',
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: spacing.md,
                children: [
                  for (final check in checks)
                    _CheckedName(check: check, policies: policies),
                ],
              ),
            ),
          ),
        ],
        SizedBox(height: spacing.sm),
        AppHint(title: l10n.heldUpdateLocal, text: l10n.heldUpdateLocalNote),
      ],
    );
  }
}

TrafficPolicy _policyOf(List<ControlledPolicy> policies, String? profileId) =>
    policies
        .where((entry) => entry.profileId == profileId)
        .map((entry) => entry.policy)
        .firstOrNull ??
    TrafficPolicy.empty;

/// The first name turned and the rule that turns it. Once it is pinned, the
/// next one takes its place.
class _Cause extends StatelessWidget {
  const _Cause({
    required this.check,
    required this.policies,
    required this.onPin,
  });

  final ControlCheck check;
  final List<ControlledPolicy> policies;
  final ValueChanged<ControlCheck>? onPin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pin = onPin;
    final decision = controlDecision(
      check.after,
      _policyOf(policies, check.profileId),
      l10n,
    );
    return AppBanner(
      kind: AppMessageKind.warning,
      title: switch ((check.after.rule, check.after.entry)) {
        (null, _) => l10n.heldUpdateByRemoval,
        (_, (value: _, zone: true)) => l10n.heldUpdateByZone,
        (_, (value: _, zone: false)) => l10n.heldUpdateByName,
        _ => l10n.heldUpdateByRule,
      },
      message: l10n.controlNamesExpected(
        ruleDirectionLabel(check.expected, l10n),
      ),
      detail: '${favoriteLabel(check.stray ?? check.name)}: $decision',
      detailPrivacy: PrivacyCategory.rules,
      action: AppButton(
        label: l10n.heldUpdatePin,
        variant: AppButtonVariant.tonal,
        onPressed: pin == null ? null : () => pin(check),
      ),
    );
  }
}

class _CheckedName extends ConsumerWidget {
  const _CheckedName({required this.check, required this.policies});

  final ControlCheck check;
  final List<ControlledPolicy> policies;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final muted = context.typography.label.copyWith(color: colors.textMuted);
    final policy = _policyOf(policies, check.profileId);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          PrivateText(
            favoriteLabel(check.name),
            category: PrivacyCategory.rules,
            style: context.typography.body,
          ),
          if (policies.length > 1)
            Text(controlColumnName(ref, check.profileId, l10n), style: muted),
          PrivateText(
            l10n.heldUpdateNow(controlDecision(check.before, policy, l10n)),
            category: PrivacyCategory.rules,
            style: muted,
          ),
          PrivateText(
            l10n.heldUpdateThen(controlDecision(check.after, policy, l10n)),
            category: PrivacyCategory.rules,
            style: check.turned ? muted.copyWith(color: colors.warning) : muted,
          ),
        ],
      ),
    );
  }
}

class _Answers extends StatelessWidget {
  const _Answers({
    required this.busy,
    required this.onKeep,
    required this.onAccept,
  });

  final bool busy;
  final VoidCallback onKeep;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.only(top: spacing.md),
      child: Row(
        children: [
          Expanded(
            child: AppButton(
              label: l10n.heldUpdateKeep,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: busy ? null : onKeep,
            ),
          ),
          SizedBox(width: spacing.sm),
          Expanded(
            child: AppButton(
              label: l10n.providerRulesAccept,
              expand: true,
              loading: busy,
              onPressed: busy ? null : onAccept,
            ),
          ),
        ],
      ),
    );
  }
}
