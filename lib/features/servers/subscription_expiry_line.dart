import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/private_text.dart';
import 'servers_providers.dart';

/// Under the server picker: the subscription the chosen server belongs to
/// ends soon, or has ended.
class SubscriptionExpiryLine extends ConsumerWidget {
  const SubscriptionExpiryLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(
      serversControllerProvider.select((state) {
        final snapshot = state.value;
        final active = snapshot?.activeServer?.id;
        if (snapshot == null || active == null) return null;
        final group = snapshot.catalog.groupOf(active);
        final expire = group?.expiresAt;
        if (group == null || expire == null) return null;
        return (name: group.name, expire: expire);
      }),
    );
    if (notice == null) return const SizedBox.shrink();
    final state = expiryNoticeAt(notice.expire, DateTime.now());
    if (state == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .format(notice.expire.toLocal());
    final ended = state == ExpiryNotice.ended;

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: PrivateText(
        ended
            ? l10n.subscriptionExpiredNotice(notice.name, date)
            : l10n.subscriptionExpiresSoon(notice.name, date),
        category: PrivacyCategory.subscriptionNames,
        style: context.typography.label.copyWith(
          color: ended ? context.colors.danger : context.colors.warning,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
