import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/message_kind.dart';
import 'server_group_actions.dart';

typedef InactiveGroup = ({ServerGroup group, InactiveSubscription inactive});

/// Subscriptions that no longer work at [now], in the order shown.
List<InactiveGroup> inactiveSubscriptions(
  ServerCatalog catalog,
  DateTime now,
) => [
  for (final group in catalog.groups)
    if (group.subscription?.inactiveAt(now) case final inactive?)
      (group: group, inactive: inactive),
];

/// Shown only while there is something to clear away.
class InactiveSubscriptionsBanner extends ConsumerWidget {
  const InactiveSubscriptionsBanner({required this.inactive, super.key});

  final List<InactiveGroup> inactive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.inactiveSubscriptionsTitle,
      message: l10n.inactiveSubscriptionsMessage,
      action: AppButton(
        label: l10n.inactiveSubscriptionsReview,
        variant: AppButtonVariant.text,
        onPressed: () => unawaited(_review(context, ref, inactive)),
      ),
    );
  }
}

Future<void> _review(
  BuildContext context,
  WidgetRef ref,
  List<InactiveGroup> inactive,
) async {
  final l10n = AppLocalizations.of(context);
  final chosen = await showAppSheet<List<String>>(
    context: context,
    title: l10n.inactiveSubscriptionsTitle,
    scrolls: false,
    builder: (context) => _InactiveSheet(inactive: inactive),
  );
  if (chosen == null || chosen.isEmpty || !context.mounted) return;
  await deleteGroupsWithUndo(
    ref,
    l10n,
    chosen,
    withServers: true,
    deleted: (taken) => l10n.inactiveSubscriptionsDeleted(taken.groups.length),
  );
}

class _InactiveSheet extends StatefulWidget {
  const _InactiveSheet({required this.inactive});

  final List<InactiveGroup> inactive;

  @override
  State<_InactiveSheet> createState() => _InactiveSheetState();
}

class _InactiveSheetState extends State<_InactiveSheet> {
  late final Set<String> _checked = {
    for (final entry in widget.inactive) entry.group.id,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString());

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: spacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.inactiveSubscriptionsHint),
          SizedBox(height: spacing.sm),
          Flexible(
            child: SingleChildScrollView(
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (:group, :inactive) in widget.inactive)
                      AppCheckboxTile(
                        title: group.name,
                        titlePrivacy: groupNamePrivacy(group),
                        subtitle: switch (inactive.reason) {
                          InactiveReason.expired => l10n.subscriptionExpiredOn(
                            date.format(inactive.since.toLocal()),
                          ),
                          InactiveReason.failing =>
                            l10n.subscriptionNotUpdatedSince(
                              date.format(inactive.since.toLocal()),
                            ),
                        },
                        value: _checked.contains(group.id),
                        onChanged: (checked) => setState(
                          () => checked
                              ? _checked.add(group.id)
                              : _checked.remove(group.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(height: spacing.md),
          AppButton(
            label: l10n.commonDelete,
            variant: AppButtonVariant.danger,
            expand: true,
            onPressed: _checked.isEmpty
                ? null
                : () => Navigator.of(context).pop([
                    for (final entry in widget.inactive)
                      if (_checked.contains(entry.group.id)) entry.group.id,
                  ]),
          ),
        ],
      ),
    );
  }
}
