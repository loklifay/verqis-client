import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/connection/connection_state.dart';
import '../../data/subscription/subscription_link.dart';
import '../../data/tunnel/server_resolvers.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_fill_bar.dart';
import '../../shared/widgets/app_folded_text.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_pill.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/text_measure.dart';
import '../home/connection_providers.dart';
import 'server_group_actions.dart';
import 'provider_rules_providers.dart';
import 'servers_providers.dart';
import 'skipped_nodes.dart';
import 'subscription_actions.dart';
import 'subscription_providers.dart';

/// What the provider says about the subscription, and what can be done here.
class SubscriptionCard extends ConsumerStatefulWidget {
  const SubscriptionCard({required this.group, super.key});

  final ServerGroup group;

  @override
  ConsumerState<SubscriptionCard> createState() => _SubscriptionCardState();
}

class _SubscriptionCardState extends ConsumerState<SubscriptionCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final source = group.subscription;
    if (source == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final dates = DateFormat.yMMMd(Localizations.localeOf(context).toString());
    final now = DateTime.now();
    final failure = source.failure;
    final paused = source.pausedAt(now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Overview(group: group, source: source, now: now),
        if (failure != null)
          Padding(
            padding: EdgeInsets.only(top: spacing.md),
            child: AppBanner(
              kind: AppMessageKind.warning,
              message: [
                failure.localized(l10n),
                if (source.failingSince case final since? when paused)
                  l10n.subscriptionPausedMessage(dates.format(since)),
              ].join('\n'),
            ),
          ),
        _StaleSession(group: group),
        _ProviderRulesNotice(groupId: group.id),
        SizedBox(height: spacing.md),
        AppExpandableSection(
          id: 'details',
          icon: AppIcons.settings,
          title: l10n.subscriptionDetails,
          expanded: _open,
          detached: true,
          onToggle: (_) => setState(() => _open = !_open),
          child: Padding(
            padding: EdgeInsets.only(bottom: spacing.md),
            child: _Settings(
              group: group,
              source: source,
              updating: ref.watch(
                subscriptionsControllerProvider.select(
                  (running) => running.contains(group.id),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The day without the year while it is this year's, and the time.
String _moment(String locale, DateTime time, DateTime now) =>
    (time.year == now.year ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale))
        .add_Hm()
        .format(time);

class _Overview extends ConsumerWidget {
  const _Overview({
    required this.group,
    required this.source,
    required this.now,
  });

  final ServerGroup group;
  final SubscriptionSource source;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final arrival = source.arrival;
    final usage = arrival.usage;
    final expire = usage?.expire;
    final refill = usage?.refill;
    final announce = arrival.announce;
    final announceUrl = arrival.announceUrl;
    final ended = expire != null && !expire.isAfter(now);
    final (String? status, AppStatusTone tone) = switch ((
      ended,
      source.failure,
      arrival.updatedAt,
    )) {
      (true, _, _) => (l10n.subscriptionStatusExpired, AppStatusTone.danger),
      (false, _?, _) => (l10n.subscriptionStatusFailing, AppStatusTone.warning),
      (false, null, _?) => (l10n.subscriptionStatusActive, AppStatusTone.good),
      (false, null, null) => (null, AppStatusTone.neutral),
    };

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: spacing.sm,
            runSpacing: spacing.xs,
            children: [
              Text(
                l10n.subscriptionStage,
                style: typography.subtitle.copyWith(color: colors.textPrimary),
              ),
              if (status != null) AppStatusPill(text: status, tone: tone),
            ],
          ),
          if (usage != null) ...[
            SizedBox(height: spacing.lg),
            _Volume(usage: usage),
          ],
          const _Rule(),
          if (expire != null) _Term(expire: expire, now: now),
          if (refill != null && refill.isAfter(now))
            _Refill(refill: refill, now: now),
          _Update(group: group, source: source, now: now),
          if (announce != null) ...[
            const _Rule(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: lineHeightOf(context, _announceStyle(context)),
                  child: Icon(
                    AppIcons.info,
                    size: AppIconSize.sm,
                    color: colors.textMuted,
                  ),
                ),
                SizedBox(width: spacing.sm),
                Expanded(
                  child: AppFoldedText(
                    announce,
                    style: _announceStyle(context),
                  ),
                ),
              ],
            ),
            if (announceUrl != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AppButton(
                  label: l10n.subscriptionAnnounceMore,
                  variant: AppButtonVariant.text,
                  onPressed: () =>
                      unawaited(openProviderLink(context, ref, announceUrl)),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

TextStyle _announceStyle(BuildContext context) =>
    context.typography.label.copyWith(color: context.colors.textSecondary);

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: context.spacing.md),
    child: Divider(
      height: 1,
      thickness: 1,
      color: context.colors.textMuted.withValues(alpha: AppColors.washShare),
    ),
  );
}

class _Volume extends StatelessWidget {
  const _Volume({required this.usage});

  final SubscriptionUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final locale = Localizations.localeOf(context).toString();
    final total = usage.total;
    final capped = total != null && total > 0;
    final share = capped ? (usage.used / total).clamp(0, 1).toDouble() : null;
    final full = share != null && share >= 1;
    final tint = full ? colors.danger : colors.textSecondary;
    final used = formatVolume(l10n, usage.used);
    final figure = typography.title.copyWith(
      color: full ? colors.danger : colors.textPrimary,
    );
    final quiet = typography.body.copyWith(color: colors.textSecondary);
    final (download, upload) = (usage.download, usage.upload);

    final headline = capped
        ? _usageSpans(
            l10n.subscriptionUsage(_mark, formatVolume(l10n, total)),
            used: TextSpan(text: used, style: figure),
            style: quiet,
          )
        : TextSpan(
            children: [
              TextSpan(text: used, style: figure),
              TextSpan(text: ' ${l10n.subscriptionUnlimited}', style: quiet),
            ],
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: Text.rich(headline)),
            if (share != null) ...[
              SizedBox(width: spacing.sm),
              Text(
                NumberFormat.percentPattern(locale).format(share),
                style: typography.label.copyWith(color: tint),
              ),
            ],
          ],
        ),
        if (share != null) ...[
          SizedBox(height: spacing.sm),
          ExcludeSemantics(
            child: AppFillBar(
              share: share,
              tint: full ? colors.danger : colors.accent,
              thickness: 6,
            ),
          ),
        ],
        if (capped || (download != null && upload != null)) ...[
          SizedBox(height: spacing.sm),
          Row(
            children: [
              if (capped)
                Expanded(
                  child: Text(
                    l10n.subscriptionLeft(
                      formatVolume(l10n, math.max(0, total - usage.used)),
                    ),
                    style: typography.label.copyWith(color: tint),
                  ),
                )
              else
                const Spacer(),
              if ((download, upload) case (final down?, final up?)) ...[
                _Flow(
                  icon: AppIcons.download,
                  value: formatVolume(l10n, down),
                  label: l10n.subscriptionDownloaded,
                ),
                SizedBox(width: spacing.md),
                _Flow(
                  icon: AppIcons.upload,
                  value: formatVolume(l10n, up),
                  label: l10n.subscriptionUploaded,
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// Stands for the used volume while the message is split around it, so a
/// language that names the cap first keeps its order.
const String _mark = '\u0000';

TextSpan _usageSpans(
  String message, {
  required TextSpan used,
  required TextStyle style,
}) {
  final at = message.indexOf(_mark);
  return TextSpan(
    children: [
      if (at > 0) TextSpan(text: message.substring(0, at), style: style),
      used,
      if (at + _mark.length < message.length)
        TextSpan(text: message.substring(at + _mark.length), style: style),
    ],
  );
}

class _Flow extends StatelessWidget {
  const _Flow({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String Function(String value) label;

  @override
  Widget build(BuildContext context) {
    final muted = context.colors.textMuted;
    return Semantics(
      container: true,
      label: label(value),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.sm, color: muted),
          Text(value, style: context.typography.label.copyWith(color: muted)),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.title,
    required this.detail,
    this.tone = AppStatusTone.neutral,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String detail;
  final AppStatusTone tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final end = trailing;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.md, color: colors.textSecondary),
          SizedBox(width: spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: context.typography.body.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  detail,
                  style: context.typography.label.copyWith(
                    color: tone.color(colors),
                  ),
                ),
              ],
            ),
          ),
          if (end != null) ...[SizedBox(width: spacing.sm), end],
        ],
      ),
    );
  }
}

/// Until when, and how many days are left by the calendar.
class _Term extends StatelessWidget {
  const _Term({required this.expire, required this.now});

  final DateTime expire;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final dates = DateFormat.yMMMd(Localizations.localeOf(context).toString());
    final end = expire.toLocal();
    final days = DateUtils.dateOnly(end)
        .difference(DateUtils.dateOnly(now))
        .inDays;
    final (detail, tone) = switch (expiryNoticeAt(expire, now)) {
      ExpiryNotice.ended => (
        l10n.subscriptionStatusExpired,
        AppStatusTone.danger,
      ),
      _ when days <= 0 => (l10n.subscriptionEndsToday, AppStatusTone.warning),
      ExpiryNotice.soon => (
        l10n.subscriptionDaysLeft(days),
        AppStatusTone.warning,
      ),
      null => (l10n.subscriptionDaysLeft(days), AppStatusTone.neutral),
    };
    return _Fact(
      icon: AppIcons.deadline,
      title: l10n.subscriptionValidUntil(dates.format(end)),
      detail: detail,
      tone: tone,
    );
  }
}

/// When the traffic counts from zero again, by the hour on the day itself.
class _Refill extends StatelessWidget {
  const _Refill({required this.refill, required this.now});

  final DateTime refill;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final at = refill.toLocal();
    final days = DateUtils.dateOnly(at)
        .difference(DateUtils.dateOnly(now))
        .inDays;
    return _Fact(
      icon: AppIcons.quota,
      title: l10n.subscriptionRefillOn(DateFormat.yMMMd(locale).format(at)),
      detail: days == 0
          ? DateFormat.jm(locale).format(at)
          : l10n.subscriptionDaysLeft(days),
    );
  }
}

class _Update extends ConsumerWidget {
  const _Update({required this.group, required this.source, required this.now});

  final ServerGroup group;
  final SubscriptionSource source;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final updating = ref.watch(
      subscriptionsControllerProvider.select(
        (running) => running.contains(group.id),
      ),
    );
    final arrival = source.arrival;
    final last = arrival.updatedAt;
    final step = source.every;
    final title = switch (last) {
      _ when updating => l10n.subscriptionUpdating,
      null => l10n.subscriptionNeverUpdated,
      final time when arrival.fromFallback =>
        l10n.subscriptionUpdatedFromFallback(_moment(locale, time, now)),
      final time => l10n.subscriptionUpdatedAt(_moment(locale, time, now)),
    };
    final (detail, tone) = switch ((source.pausedAt(now), step, last)) {
      (true, _, _) => (l10n.subscriptionPausedTitle, AppStatusTone.warning),
      (false, null, _) => (
        l10n.subscriptionIntervalManual,
        AppStatusTone.neutral,
      ),
      (false, final every?, final time?) when time.add(every).isAfter(now) => (
        l10n.subscriptionNextIn(
          _waitText(l10n, time.add(every).difference(now)),
        ),
        AppStatusTone.neutral,
      ),
      _ => (l10n.subscriptionNextSoon, AppStatusTone.neutral),
    };
    return _Fact(
      icon: AppIcons.autoUpdate,
      title: title,
      detail: detail,
      tone: tone,
      trailing: AppSquareButton(
        icon: AppIcons.refresh,
        label: updating ? l10n.subscriptionUpdating : l10n.subscriptionUpdate,
        loading: updating,
        onPressed: () => unawaited(refreshSubscription(context, ref, group.id)),
      ),
    );
  }
}

/// Whole hours rounded up, or minutes under the last hour.
String _waitText(AppLocalizations l10n, Duration wait) {
  final minutes = (wait.inSeconds / 60).ceil();
  if (minutes < 60) return l10n.unitMinutesShort(minutes);
  return l10n.unitHoursShort((minutes / 60).ceil());
}

class _Settings extends StatelessWidget {
  const _Settings({
    required this.group,
    required this.source,
    required this.updating,
  });

  final ServerGroup group;
  final SubscriptionSource source;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final arrival = source.arrival;
    final support = arrival.supportUrl;
    final site = arrival.webPageUrl;
    final changes = arrival.changes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSection(
          label: l10n.subscriptionSectionUpdates,
          footnote: changes == null
              ? null
              : _Note(
                  text: l10n.subscriptionLastChanges(
                    subscriptionChangesText(l10n, changes),
                  ),
                ),
          child: _Rows(
            children: [
              _IntervalTile(group: group, source: source),
              _LaunchTile(group: group, source: source),
              _AddressTile(group: group, source: source, busy: updating),
              _FallbackTile(group: group, source: source),
            ],
          ),
        ),
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.screenServers,
          footnote: _KeptServer(group: group, kept: changes?.kept),
          child: _Rows(
            children: [
              _TitleTile(group: group, source: source),
              _PickTile(group: group, source: source),
              _ServerResolversTile(group: group, source: source),
              if (arrival.skipped.isNotEmpty)
                SkippedNodes(nodes: arrival.skipped, managed: true),
            ],
          ),
        ),
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.subscriptionSectionProvider,
          child: _Rows(
            children: [
              if (support != null)
                _ProviderLinkTile(
                  title: l10n.subscriptionSupport,
                  icon: AppIcons.support,
                  address: support,
                ),
              if (site != null)
                _ProviderLinkTile(
                  title: l10n.subscriptionWebsite,
                  icon: AppIcons.site,
                  address: site,
                ),
              _ProviderRulesTile(groupId: group.id),
              _UserAgentTile(group: group, source: source),
              _DeviceIdTile(group: group, source: source, busy: updating),
            ],
          ),
        ),
      ],
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(start: context.spacing.xs),
    child: Text(
      text,
      style: context.typography.label.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  );
}

class _ProviderLinkTile extends ConsumerWidget {
  const _ProviderLinkTile({
    required this.title,
    required this.icon,
    required this.address,
  });

  final String title;
  final IconData icon;
  final String address;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppListTile(
    title: title,
    icon: icon,
    onTap: () => unawaited(openProviderLink(context, ref, address)),
  );
}

/// A version waiting for an answer, or why the last offer was not taken.
class _ProviderRulesNotice extends ConsumerWidget {
  const _ProviderRulesNotice({required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rules = ref.watch(
      providerRulesControllerProvider.select((state) => state.value?[groupId]),
    );
    final refusal = rules?.refusal;
    if (rules?.waiting != null) {
      return Padding(
        padding: EdgeInsets.only(top: context.spacing.md),
        child: AppBanner(
          kind: AppMessageKind.info,
          title: l10n.providerRulesWaitingTitle,
          message: l10n.providerRulesWaitingMessage,
          action: AppButton(
            label: l10n.providerRulesReview,
            variant: AppButtonVariant.text,
            onPressed: () => unawaited(
              context.push('${AppRoutes.subscriptionRules}?id=$groupId'),
            ),
          ),
        ),
      );
    }
    if (refusal == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.providerRulesRefusedTitle,
        message: switch (refusal.reason) {
          ProviderRulesRefusalReason.unreadable =>
            l10n.providerRulesRefusedUnreadable,
          ProviderRulesRefusalReason.foreignFormat =>
            l10n.providerRulesRefusedForeign,
          ProviderRulesRefusalReason.unsupportedVersion =>
            l10n.providerRulesRefusedVersion,
          ProviderRulesRefusalReason.badRule => l10n.providerRulesRefusedRule(
            refusal.value ?? '',
          ),
          ProviderRulesRefusalReason.dpiDirection =>
            l10n.providerRulesRefusedDpi(refusal.value ?? ''),
          ProviderRulesRefusalReason.badTable => l10n.providerRulesRefusedTable(
            refusal.value ?? '',
          ),
          ProviderRulesRefusalReason.tableMismatch =>
            l10n.providerRulesRefusedTableMismatch(refusal.value ?? ''),
          ProviderRulesRefusalReason.tableUnreachable =>
            l10n.providerRulesRefusedTableUnreachable(refusal.value ?? ''),
          ProviderRulesRefusalReason.tableTooLarge =>
            l10n.providerRulesRefusedTableTooLarge(refusal.value ?? ''),
        },
      ),
    );
  }
}

/// The accepted set: its own switch, apart from the device's rules switch.
class _ProviderRulesTile extends ConsumerWidget {
  const _ProviderRulesTile({required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rules = ref.watch(
      providerRulesControllerProvider.select((state) => state.value?[groupId]),
    );
    final accepted = rules?.accepted;
    if (rules == null || accepted == null) return const SizedBox.shrink();
    return AppListTile(
      title: l10n.providerRulesTitle,
      subtitle: l10n.providerRulesCount(accepted.rules.length),
      icon: AppIcons.splitTunneling,
      onTap: () =>
          unawaited(context.push('${AppRoutes.subscriptionRules}?id=$groupId')),
      trailing: AppSwitch(
        value: rules.enabled,
        label: l10n.providerRulesTitle,
        onChanged: (enabled) => unawaited(
          ref
              .read(providerRulesControllerProvider.notifier)
              .setEnabled(groupId, enabled: enabled),
        ),
      ),
    );
  }
}

/// The provider changed the server of the live session. The toast that says
/// so passes, this stays until the session is raised again.
class _StaleSession extends ConsumerWidget {
  const _StaleSession({required this.group});

  final ServerGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drifted = ref.watch(tunnelConfigDriftProvider);
    final connected =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    final active = ref.watch(
      activeServerProvider.select((server) => server?.id),
    );
    if (!drifted || !connected || !group.serverIds.contains(active)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: AppBanner(
        kind: AppMessageKind.tip,
        message: l10n.subscriptionStaleSession,
        action: AppButton(
          label: l10n.commonReconnect,
          variant: AppButtonVariant.tonal,
          onPressed: () => unawaited(
            ref.read(connectionStateControllerProvider.notifier).reconnect(),
          ),
        ),
      ),
    );
  }
}

class _KeptServer extends ConsumerWidget {
  const _KeptServer({required this.group, required this.kept});

  final ServerGroup group;
  final String? kept;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers.withId(kept),
      ),
    );
    if (server == null || !group.serverIds.contains(server.id)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(start: context.spacing.xs),
      child: PrivateText(
        AppLocalizations.of(context).subscriptionKeptServer(server.name),
        category: serverNamePrivacy(server, group: group),
        style: context.typography.label.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    );
  }
}

class _IntervalTile extends ConsumerWidget {
  const _IntervalTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(subscriptionsControllerProvider.notifier);
    return AppMenuTile(
      entries: [
        for (final interval in SubscriptionInterval.values)
          AppMenuItem(
            label: subscriptionIntervalLabel(l10n, interval),
            icon: interval == source.interval ? AppIcons.check : null,
            onSelected: () =>
                unawaited(controller.setInterval(group.id, interval)),
          ),
      ],
      title: l10n.subscriptionInterval,
      subtitle: _settingOriginText(
        l10n,
        source.intervalOrigin,
        switch (source.every) {
          null => l10n.subscriptionIntervalManual,
          final every => l10n.subscriptionIntervalHours(every.inHours),
        },
      ),
      icon: AppIcons.subscription,
    );
  }
}

class _TitleTile extends ConsumerWidget {
  const _TitleTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final origin = source.titleOrigin;
    return AppMenuTile(
      entries: [
        AppMenuItem(
          label: l10n.serverMenuRename,
          icon: AppIcons.rename,
          onSelected: () => unawaited(renameGroup(context, ref, group)),
        ),
        if (origin == SettingOrigin.here)
          AppMenuItem(
            label: l10n.subscriptionTitleFollow,
            icon: AppIcons.refresh,
            onSelected: () => unawaited(() async {
              final followed = await ref
                  .read(subscriptionsControllerProvider.notifier)
                  .followTitle(group.id);
              if (followed case Failure(:final failure)) {
                toasts.failure(failure, l10n);
              }
            }()),
          ),
      ],
      title: l10n.subscriptionTitle,
      subtitle: _settingOriginText(l10n, origin, group.name),
      subtitlePrivacy: groupNamePrivacy(group),
      icon: AppIcons.rename,
    );
  }
}

class _PickTile extends ConsumerWidget {
  const _PickTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(subscriptionsControllerProvider.notifier);
    return AppMenuTile(
      entries: [
        for (final pick in SubscriptionPick.values)
          AppMenuItem(
            label: _label(l10n, pick),
            icon: pick == source.pick ? AppIcons.check : null,
            onSelected: () => unawaited(() async {
              final changed = await controller.setPick(group.id, pick);
              if (changed case Failure(:final failure)) {
                toasts.failure(failure, l10n);
              }
            }()),
          ),
      ],
      title: l10n.subscriptionPick,
      subtitle: _label(l10n, source.pick),
      icon: AppIcons.measure,
    );
  }

  static String _label(AppLocalizations l10n, SubscriptionPick pick) =>
      switch (pick) {
        SubscriptionPick.chosen => l10n.subscriptionPickChosen,
        SubscriptionPick.fastest => l10n.subscriptionPickFastest,
      };
}

/// Another client's link is read for the address it opens, as when adding.
class _AddressTile extends ConsumerWidget {
  const _AddressTile({
    required this.group,
    required this.source,
    required this.busy,
  });

  final ServerGroup group;
  final SubscriptionSource source;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      title: l10n.subscriptionAddress,
      subtitle: source.url,
      subtitlePrivacy: PrivacyCategory.links,
      icon: AppIcons.subscriptionAddress,
      onTap: busy ? null : () => unawaited(_replace(context, ref)),
    );
  }

  Future<void> _replace(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final typed = await showTextDialog(
      context,
      title: l10n.subscriptionAddressReplace,
      header: l10n.subscriptionAddressLabel,
      hint: 'https://',
      current: source.url,
    );
    if (typed == null || typed.isEmpty) return;
    final target = await readSubscriptionAddress(typed);
    final replaced = await ref
        .read(subscriptionsControllerProvider.notifier)
        .replaceAddress(group.id, target?.address ?? typed);
    if (replaced case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _FallbackTile extends ConsumerWidget {
  const _FallbackTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final own = source.fallbackUrl;
    return AppListTile(
      title: l10n.subscriptionFallback,
      subtitle:
          own ??
          (source.fallback == null
              ? l10n.subscriptionFallbackNone
              : l10n.subscriptionFallbackFromProvider),
      subtitlePrivacy: own == null ? null : PrivacyCategory.links,
      icon: AppIcons.subscriptionAddress,
      onTap: () => unawaited(_edit(context, ref)),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final typed = await showTextDialog(
      context,
      title: l10n.subscriptionFallback,
      message: l10n.subscriptionFallbackHint,
      hint: 'https://',
      current: source.fallbackUrl,
    );
    if (typed == null) return;
    final target = typed.trim().isEmpty
        ? null
        : await readSubscriptionAddress(typed);
    final saved = await ref
        .read(subscriptionsControllerProvider.notifier)
        .setFallbackAddress(group.id, target?.address ?? typed);
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _ServerResolversTile extends ConsumerWidget {
  const _ServerResolversTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final named = source.serverResolvers;
    return AppListTile(
      title: l10n.subscriptionServerResolvers,
      subtitle: named.isEmpty
          ? l10n.subscriptionServerResolversBuiltIn
          : named.join(', '),
      icon: AppIcons.dns,
      onTap: () => unawaited(_edit(context, ref)),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final typed = await showTextDialog(
      context,
      title: l10n.subscriptionServerResolvers,
      message: l10n.subscriptionServerResolversHint,
      hint: 'tls://8.8.8.8, https://1.1.1.1/dns-query',
      current: source.serverResolvers.join(', '),
    );
    if (typed == null) return;
    final items = typed
        .split(RegExp(r'[\s,]+'))
        .where((item) => item.isNotEmpty);
    final resolvers = [for (final item in items) encryptedResolverUrl(item)];
    if (resolvers.contains(null)) {
      toasts.warning(l10n.subscriptionServerResolversInvalid);
      return;
    }
    final saved = await ref
        .read(subscriptionsControllerProvider.notifier)
        .setServerResolvers(group.id, resolvers.nonNulls.toSet().toList());
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _LaunchTile extends ConsumerWidget {
  const _LaunchTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final refreshes = source.refreshesOnLaunch;
    return AppSwitchTile(
      title: l10n.subscriptionRefreshOnLaunch,
      subtitle: _settingOriginText(
        l10n,
        source.launchOrigin,
        refreshes ? l10n.commonOn : l10n.commonOff,
      ),
      icon: AppIcons.refresh,
      value: refreshes,
      onChanged: (refreshes) async {
        final changed = await ref
            .read(subscriptionsControllerProvider.notifier)
            .setRefreshesOnLaunch(group.id, refreshes: refreshes);
        if (changed case Failure(:final failure)) {
          toasts.failure(failure, l10n);
        }
      },
    );
  }
}

/// Agents of the clients whose answer is links or XRay JSON. Clash and
/// sing-box get an answer this application cannot read. Versions are the
/// releases of 2026-11-27, each client's own build for this platform.
List<({String label, String agent})> get _agents =>
    switch (defaultTargetPlatform) {
      TargetPlatform.android => const [
        (label: 'Happ', agent: 'Happ/4.11.2'),
        (label: 'v2rayNG', agent: 'v2rayNG/2.3.15'),
        (label: 'v2RayTun', agent: 'v2raytun/5.0.0'),
        (label: 'Streisand', agent: 'Streisand/1.7.1'),
      ],
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        (label: 'Happ', agent: 'Happ/6.4.0'),
        (label: 'INCY', agent: 'INCY/2.7.4'),
        (label: 'Streisand', agent: 'Streisand/1.7.1'),
      ],
      _ => const [
        (label: 'Happ', agent: 'Happ/4.8.3'),
        (label: 'v2rayN', agent: 'v2rayN/7.25.6'),
        (label: 'v2RayTun', agent: 'v2raytun/5.0.0'),
        (label: 'Streisand', agent: 'Streisand/1.7.1'),
      ],
    };

class _UserAgentTile extends ConsumerWidget {
  const _UserAgentTile({required this.group, required this.source});

  final ServerGroup group;
  final SubscriptionSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = source.userAgent;
    final preset = _agents.where((entry) => entry.agent == current).firstOrNull;
    return AppMenuTile(
      entries: [
        AppMenuItem(
          label: _ownAgent,
          icon: current == null ? AppIcons.check : null,
          onSelected: () => unawaited(_set(ref, l10n, null)),
        ),
        for (final entry in _agents)
          AppMenuItem(
            label: entry.label,
            icon: entry.agent == current ? AppIcons.check : null,
            onSelected: () => unawaited(_set(ref, l10n, entry.agent)),
          ),
        AppMenuItem(
          label: l10n.subscriptionUserAgentCustom,
          icon: current != null && preset == null ? AppIcons.check : null,
          onSelected: () => unawaited(_custom(context, ref)),
        ),
      ],
      title: l10n.subscriptionUserAgent,
      subtitle: _settingOriginText(
        l10n,
        source.userAgentOrigin,
        current == null ? _ownAgent : preset?.label ?? current,
      ),
      icon: AppIcons.userAgent,
    );
  }

  static const String _ownAgent = 'Verqis';

  Future<void> _custom(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final typed = await showTextDialog(
      context,
      title: l10n.subscriptionUserAgent,
      message: l10n.subscriptionUserAgentHint,
      current: source.userAgent,
    );
    if (typed == null) return;
    await _set(ref, l10n, typed);
  }

  Future<void> _set(WidgetRef ref, AppLocalizations l10n, String? agent) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final changed = await ref
        .read(subscriptionsControllerProvider.notifier)
        .setUserAgent(group.id, agent);
    if (changed case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _DeviceIdTile extends ConsumerWidget {
  const _DeviceIdTile({
    required this.group,
    required this.source,
    required this.busy,
  });

  final ServerGroup group;
  final SubscriptionSource source;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(subscriptionsControllerProvider.notifier);
    return AppSwitchTile(
      title: l10n.subscriptionDeviceId,
      subtitle: l10n.subscriptionDeviceIdHint,
      icon: AppIcons.security,
      value: source.sendsDeviceId,
      onChanged: busy
          ? null
          : (sends) async {
              final changed = await controller.setSendsDeviceId(
                group.id,
                sends: sends,
              );
              if (changed case Failure(:final failure)) {
                toasts.failure(failure, l10n);
              }
            },
    );
  }
}

String subscriptionIntervalLabel(
  AppLocalizations l10n,
  SubscriptionInterval interval,
) => switch (interval) {
  SubscriptionInterval.provider => l10n.subscriptionIntervalProvider,
  SubscriptionInterval.manual => l10n.subscriptionIntervalManual,
  SubscriptionInterval.hours6 => l10n.subscriptionIntervalHours(6),
  SubscriptionInterval.hours12 => l10n.subscriptionIntervalHours(12),
  SubscriptionInterval.hours24 => l10n.subscriptionIntervalHours(24),
};

String _settingOriginText(
  AppLocalizations l10n,
  SettingOrigin origin,
  String value,
) => switch (origin) {
  SettingOrigin.application => l10n.subscriptionOriginApplication(value),
  SettingOrigin.provider => l10n.subscriptionOriginProvider(value),
  SettingOrigin.here => l10n.subscriptionOriginHere(value),
};

/// What is used of what, and until when. [dates] formats the expiry.
String usageText(
  AppLocalizations l10n,
  SubscriptionUsage usage,
  DateFormat dates,
) {
  final total = usage.total;
  final used = formatVolume(l10n, usage.used);
  final expire = usage.expire;
  return [
    if (total != null && total > 0)
      l10n.subscriptionUsage(used, formatVolume(l10n, total))
    else
      l10n.subscriptionUsed(used),
    if (expire != null)
      expire.isBefore(DateTime.now())
          ? l10n.subscriptionExpiredOn(dates.format(expire))
          : l10n.subscriptionExpiresOn(dates.format(expire)),
  ].join(' · ');
}
