import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors.dart';
import '../../core/https_url.dart';
import '../../core/result.dart';
import '../../data/platform/link_opener.dart';
import '../../data/subscription/subscription_link.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_text_dialog.dart';
import 'server_group_actions.dart';
import 'subscription_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';

/// Asks for the address unless given one, loads it under a dialog that cannot
/// be dismissed, and opens the new group in place of the screen when
/// [replace]. True once it is added.
Future<bool> addSubscription(
  BuildContext context,
  WidgetRef ref, {
  String? address,
  String? name,
  List<String> serverResolvers = const [],
  bool replace = false,
  bool sendsDeviceId = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final controller = ref.read(subscriptionsControllerProvider.notifier);
  final typed =
      address ??
      await showTextDialog(
        context,
        title: l10n.setupSourceSubscriptionTitle,
        header: l10n.subscriptionAddressLabel,
        hint: 'https://',
      );
  if (typed == null || typed.isEmpty || !context.mounted) return false;
  // Another client's link is read for the address it opens, anything else is refused as typed.
  final target = await readSubscriptionAddress(typed);
  if (!context.mounted) return false;
  final url = target?.address ?? typed;
  final title = name ?? target?.name;

  // The dialog goes on the root navigator, as `showDialog` puts it there.
  final navigator = Navigator.of(context, rootNavigator: true);
  final router = GoRouter.of(context);
  unawaited(
    showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AppDialog(
          icon: AppIcons.subscription,
          title: l10n.subscriptionAdding,
          content: const AppBusy(),
          answers: const [],
        ),
      ),
    ),
  );
  final added = await controller.add(
    url,
    name: title,
    sendsDeviceId: sendsDeviceId,
    serverResolvers: serverResolvers.isNotEmpty
        ? serverResolvers
        : subscriptionResolversOf(typed),
  );
  navigator.pop();
  switch (added) {
    case Success(:final value):
      final group = '${AppRoutes.serverGroup}?id=$value';
      unawaited(replace ? router.pushReplacement(group) : router.push(group));
      return true;
    // A panel counting devices refuses a request without one by 404 or x-hwid headers.
    case Failure(
          failure: final SubscriptionFailure failure &&
              SubscriptionFailure(
                reason: SubscriptionFailureReason.refused ||
                    SubscriptionFailureReason.deviceIdRequired,
              ),
        )
        when !sendsDeviceId:
      toasts.warning(
        failure.localized(l10n),
        description: l10n.subscriptionDeviceIdHint,
        actionLabel: l10n.subscriptionRetryWithDeviceId,
        onAction: () {
          if (!context.mounted) return;
          unawaited(
            addSubscription(
              context,
              ref,
              address: url,
              name: title,
              replace: replace,
              sendsDeviceId: true,
            ),
          );
        },
      );
      return false;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return false;
  }
}

Future<void> refreshSubscription(
  BuildContext context,
  WidgetRef ref,
  String groupId,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final refreshed = await ref
      .read(subscriptionsControllerProvider.notifier)
      .refresh(groupId);
  switch (refreshed) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success(value: final changes?):
      toasts.success(subscriptionChangesText(l10n, changes));
    case Success():
      break;
  }
}

String subscriptionChangesText(
  AppLocalizations l10n,
  SubscriptionChanges changes,
) => changes.isEmpty
    ? l10n.subscriptionNoChanges
    : l10n.subscriptionChanges(changes.added, changes.changed, changes.removed);

/// Its servers go with it: without the provider they are somebody else's.
/// The undo puts both back.
Future<void> deleteSubscription(
  BuildContext context,
  WidgetRef ref,
  ServerGroup group,
) async {
  final l10n = AppLocalizations.of(context);
  await deleteGroupWithUndo(
    ref,
    l10n,
    group,
    withServers: true,
    deleted: l10n.subscriptionDeleted,
  );
}

/// Only an `https` address the provider named is ever opened.
Future<void> openProviderLink(
  BuildContext context,
  WidgetRef ref,
  String address,
) async {
  final failed = AppLocalizations.of(context).linkOpenFailed;
  final toasts = ref.read(toastQueueProvider.notifier);
  final url = httpsUrl(address);
  final opened = url != null && await ref.read(linkOpenerProvider)(url);
  if (!opened) toasts.warning(failed);
}
