import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/breakpoints.dart';
import '../../shared/widgets/search_field.dart';

import 'dart:async';

import 'liveness_actions.dart';
import 'liveness_providers.dart';
import 'missing_server_screen.dart';
import 'premium_card.dart';
import 'server_group_actions.dart';
import 'server_list_row.dart';
import 'servers_list.dart';
import 'servers_providers.dart';
import 'servers_screen.dart';
import 'skipped_nodes.dart';

import 'subscription_card.dart';
import 'subscription_view_sheet.dart';

/// One group's servers, rearranged here as on the main list. The group's own
/// actions sit behind the header menu.
class ServerGroupScreen extends ConsumerStatefulWidget {
  const ServerGroupScreen({required this.groupId, this.onLeave, super.key});

  final String groupId;

  /// Set where the group stands in the list beside its servers: back leads
  /// to every server, not down the navigator.
  final VoidCallback? onLeave;

  @override
  ConsumerState<ServerGroupScreen> createState() => _ServerGroupScreenState();
}

class _ServerGroupScreenState extends ConsumerState<ServerGroupScreen> {
  String _query = '';
  final ShownServers _shown = ShownServers();

  /// Of the paste that opened the group, gone with this visit.
  List<SkippedNode> _skipped = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final skipped = ref
          .read(importSkipsProvider.notifier)
          .take(widget.groupId);
      if (skipped.isNotEmpty) setState(() => _skipped = skipped);
      // A ping measured on the network the device has left says nothing here.
      unawaited(
        ref.read(serverLivenessControllerProvider.notifier).forgetIfMoved(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final groupId = widget.groupId;
    final group = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.catalog.groupWithId(groupId),
      ),
    );
    if (group == null) {
      return MissingServerScreen(
        title: AppLocalizations.of(context).screenServers,
        icon: AppIcons.group,
      );
    }
    final maxContentWidth = AppLayout.of(context).hasSidebar
        ? AppScreen.defaultContentWidth
        : double.infinity;

    return AppScreen(
      title: group.name,
      titlePrivacy: groupNamePrivacy(group),
      onBack: widget.onLeave,
      maxContentWidth: maxContentWidth,
      actions: [
        if (group.view case final view?)
          AppScreenAction(
            icon: AppIcons.filter,
            tooltip: AppLocalizations.of(context).subscriptionView,
            marked: view.filters,
            onPressed: () =>
                unawaited(showSubscriptionViewSheet(context, group.id)),
          ),
      ],
      menu: buildGroupMenu(context: context, ref: ref, group: group),
      quickActions: [if (group.isManaged) _measureAction(group)],
      edgeToEdge: (context, column, end) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: context.spacing.sm),
          if (group.view != null &&
              group.serverIds.length >= ServersScreen.searchFrom) ...[
            Padding(
              padding: column,
              child: SearchField(
                hint: AppLocalizations.of(context).serverGroupSearchHint,
                query: _query,
                onQuery: (value) => setState(() => _query = value),
              ),
            ),
            SizedBox(height: context.spacing.md),
          ],
          Expanded(
            child: ServersList(
              groupId: groupId,
              query: _query,
              shown: _shown,
              padding: rowsPadding(context, column) + end,
              header: switch (group.source) {
                null when _skipped.isEmpty => null,
                null => Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.spacing.lg,
                    0,
                    context.spacing.lg,
                    context.spacing.md,
                  ),
                  child: ImportSkipsCard(
                    nodes: _skipped,
                    onClose: () => setState(() => _skipped = const []),
                  ),
                ),
                SubscriptionSource() => Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.spacing.lg,
                    0,
                    context.spacing.lg,
                    context.spacing.md,
                  ),
                  child: SubscriptionCard(group: group),
                ),
                PremiumSource() => Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.spacing.lg,
                    0,
                    context.spacing.lg,
                    context.spacing.md,
                  ),
                  child: PremiumCard(group: group),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Only these servers: the list's own measurement leaves a subscription out.
  AppScreenAction _measureAction(ServerGroup group) => livenessAction(
    context,
    ref,
    tooltip: AppLocalizations.of(context).subscriptionMeasure,
    only: group.serverIds.toSet(),
    shown: _shown,
  );
}
