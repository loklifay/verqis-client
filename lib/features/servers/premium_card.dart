import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/server/premium_account.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../icons/chosen_icon_view.dart';
import 'premium_actions.dart';
import 'premium_providers.dart';
import 'subscription_card.dart';

/// What the gateway last said about the subscription, as the card of an
/// ordinary one has it.
class PremiumCard extends ConsumerStatefulWidget {
  const PremiumCard({required this.group, super.key});

  final ServerGroup group;

  @override
  ConsumerState<PremiumCard> createState() => _PremiumCardState();
}

class _PremiumCardState extends ConsumerState<PremiumCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final source = switch (group.source) {
      final PremiumSource source => source,
      _ => null,
    };
    if (source == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final locale = Localizations.localeOf(context).toString();
    final dates = DateFormat.yMMMd(locale);
    final busy = ref.watch(
      premiumControllerProvider.select((busy) => busy.contains(group.id)),
    );
    // Without the gateway's key the card shows what was last read, no action.
    final offered = ref.watch(premiumOfferedProvider);
    final account = source.account;
    final failure = source.failure;
    final updated = source.updatedAt;
    final updatedText = updated == null
        ? l10n.subscriptionNeverUpdated
        : l10n.subscriptionUpdatedAt(
            DateFormat.yMMMd(locale).add_Hm().format(updated),
          );
    final ends = account?.endsAt;
    final notice = expiryNoticeAt(ends, DateTime.now());
    final (status, tone) = switch ((ends, notice, failure)) {
      (final DateTime end, ExpiryNotice.ended, _) => (
        l10n.premiumEnded(dates.format(end.toLocal())),
        AppStatusTone.danger,
      ),
      (_, _, _?) => (l10n.subscriptionUpdateFailed, AppStatusTone.warning),
      (final DateTime end, ExpiryNotice.soon, null) => (
        l10n.premiumEnds(dates.format(end.toLocal())),
        AppStatusTone.warning,
      ),
      (final DateTime end, _, null) => (
        l10n.premiumEnds(dates.format(end.toLocal())),
        AppStatusTone.good,
      ),
      (null, _, null) => (null, AppStatusTone.neutral),
    };
    final devices = switch ((account?.activeDevices, account?.maxDevices)) {
      (final int active, final int max) => _DevicesCount(
        active: active,
        max: max,
      ),
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStage(
          title: l10n.subscriptionStage,
          status: status,
          tone: tone,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (devices != null || offered)
                AppEvenRow(
                  children: [
                    ?devices,
                    if (offered)
                      _ProtocolWell(group: group, source: source, busy: busy),
                  ],
                ),
              if (devices != null || offered) SizedBox(height: spacing.sm),
              AppStageWell(
                title: busy && offered
                    ? l10n.subscriptionUpdating
                    : updatedText,
                onTap: busy || !offered ? null : () => unawaited(_refresh()),
                action: busy || !offered
                    ? null
                    : (glyph: AppIcons.refresh, hint: l10n.subscriptionUpdate),
              ),
            ],
          ),
        ),
        if (!offered) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.info,
            message: l10n.failurePremiumNotOffered,
          ),
        ],
        if (notice != null) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: notice == ExpiryNotice.ended
                ? AppMessageKind.error
                : AppMessageKind.warning,
            message: l10n.premiumRenewNote,
            action: offered && (account?.renewable ?? false)
                ? AppButton(
                    label: l10n.premiumRenew,
                    variant: AppButtonVariant.text,
                    onPressed: () =>
                        unawaited(openPremiumRenewal(context, ref, group.id)),
                  )
                : null,
          ),
        ],
        if (offered &&
            source.country == null &&
            (account?.devicesExhausted ?? false)) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.premiumDevicesFull,
          ),
        ],
        if (offered && failure != null) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.warning,
            message: PremiumFailure(failure).localized(l10n),
          ),
        ],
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
              busy: busy,
              offered: offered,
              onReplaceKey: () => unawaited(_replaceKey()),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _refresh() => refreshPremium(context, ref, widget.group.id);

  Future<void> _replaceKey() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final key = await showTextDialog(
      context,
      title: l10n.premiumReplaceKey,
      header: l10n.premiumKeyHeader,
      hint: 'vpn://...',
      obscureText: true,
    );
    if (key == null || key.trim().isEmpty || !mounted) return;
    final result = await ref
        .read(premiumControllerProvider.notifier)
        .replaceKey(widget.group.id, key);
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

class _DevicesCount extends StatelessWidget {
  const _DevicesCount({required this.active, required this.max});

  final int active;
  final int max;

  @override
  Widget build(BuildContext context) => AppStageWell(
    icon: AppIcons.devicePhone,
    title: AppLocalizations.of(context).premiumDevices(active, max),
    tone: active >= max ? AppStatusTone.warning : AppStatusTone.neutral,
    fill: max <= 0 ? null : (active / max).clamp(0, 1).toDouble(),
  );
}

/// What the country holding the place offers, both before any. Another
/// protocol is issued in the same slot at the next connection.
class _ProtocolWell extends ConsumerWidget {
  const _ProtocolWell({
    required this.group,
    required this.source,
    required this.busy,
  });

  final ServerGroup group;
  final PremiumSource source;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final offered =
        source.account?.countryWithCode(source.country)?.issuable ??
        PremiumProtocol.values;
    return Builder(
      builder: (context) => AppStageWell(
        icon: AppIcons.security,
        title: _protocolLabel(source.protocol),
        detail: l10n.premiumProtocol,
        onTap: () {
          if (context.findRenderObject() case final RenderBox box
              when box.hasSize) {
            unawaited(
              showAppMenu(
                context: context,
                at: box.localToGlobal(box.size.center(Offset.zero)),
                entries: [
                  for (final protocol in offered)
                    AppMenuItem(
                      label: _protocolLabel(protocol),
                      icon: protocol == source.protocol ? AppIcons.check : null,
                      enabled: !busy && protocol != source.protocol,
                      onSelected: () =>
                          unawaited(setPremiumProtocol(ref, group, protocol)),
                    ),
                ],
              ),
            );
          }
        },
      ),
    );
  }
}

String _protocolLabel(PremiumProtocol protocol) => switch (protocol) {
  PremiumProtocol.awg => 'AmneziaWG',
  PremiumProtocol.vless => 'VLESS',
};

class _Settings extends ConsumerWidget {
  const _Settings({
    required this.group,
    required this.source,
    required this.busy,
    required this.offered,
    required this.onReplaceKey,
  });

  final ServerGroup group;
  final PremiumSource source;
  final bool busy;
  final bool offered;
  final VoidCallback onReplaceKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final account = source.account;
    final labels =
        ref.watch(premiumFileLabelsProvider(group.id)).value ??
        const <String, PremiumFileLabel>{};
    final support = account?.support;
    final groups = <Widget>[
      if (offered)
        AppSection(
          label: l10n.subscriptionSectionUpdates,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _IntervalTile(group: group, source: source),
                AppSwitchTile(
                  title: l10n.subscriptionRefreshOnLaunch,
                  value: source.refreshesOnLaunch,
                  onChanged: (refreshes) => unawaited(
                    ref
                        .read(premiumControllerProvider.notifier)
                        .setRefreshesOnLaunch(group.id, refreshes: refreshes),
                  ),
                ),
              ],
            ),
          ),
        ),
      if (account != null && account.devices.isNotEmpty)
        AppSection(
          label: l10n.premiumDevicesTitle,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final device in account.devices)
                  _DeviceRow(
                    groupId: group.id,
                    device: device,
                    busy: busy,
                    revocable: offered,
                    locale: locale,
                  ),
              ],
            ),
          ),
        ),
      if (offered && account != null)
        AppSection(
          label: l10n.premiumRouterFiles,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final file in account.issued)
                  if (file.isCountryConfig)
                    _RouterFileRow(
                      groupId: group.id,
                      account: account,
                      file: file,
                      label: labels[file.code],
                      busy: busy,
                      locale: locale,
                    ),
                AppListTile(
                  title: l10n.premiumRouterFileGet,
                  icon: AppIcons.exportConfig,
                  onTap: busy
                      ? null
                      : () => unawaited(
                          showPremiumRouterFile(context, ref, group.id),
                        ),
                ),
              ],
            ),
          ),
        ),
      AppSection(
        label: l10n.premiumSectionAccount,
        footnote: AppHint(
          title: l10n.experimentalPremiumTitle,
          text: l10n.experimentalPremiumMessage,
        ),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (offered && (account?.renewable ?? false))
                AppListTile(
                  title: l10n.premiumRenew,
                  icon: AppIcons.site,
                  onTap: () =>
                      unawaited(openPremiumRenewal(context, ref, group.id)),
                ),
              if (support != null && !support.isEmpty)
                _Support(support: support),
              const _SupportTag(),
              if (offered)
                AppListTile(
                  title: l10n.premiumReplaceKey,
                  icon: AppIcons.textKey,
                  onTap: busy ? null : onReplaceKey,
                ),
            ],
          ),
        ),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: context.spacing.lg,
      children: groups,
    );
  }
}

/// An installation the subscription counts, this one marked. A tap unfolds
/// the hold that unlinks it: the device loses access at once.
class _DeviceRow extends ConsumerStatefulWidget {
  const _DeviceRow({
    required this.groupId,
    required this.device,
    required this.busy,
    required this.revocable,
    required this.locale,
  });

  final String groupId;
  final PremiumIssue device;
  final bool busy;
  final bool revocable;
  final String locale;

  @override
  ConsumerState<_DeviceRow> createState() => _DeviceRowState();
}

class _DeviceRowState extends ConsumerState<_DeviceRow> {
  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final device = widget.device;
    final own =
        device.installation == ref.watch(premiumInstallationProvider).value;
    ref.watch(connectionStateControllerProvider);
    final carried = own && carriesPremiumGroup(ref, widget.groupId);
    final consequence = carried
        ? '${l10n.premiumRevokeDeviceMessage} ${l10n.premiumTunnelGoesDown}'
        : l10n.premiumRevokeDeviceMessage;
    final open = _unfolded && widget.revocable;

    return _Unfolding(
      row: Semantics(
        expanded: widget.revocable ? open : null,
        child: AppListTile(
          title: own
              ? l10n.premiumThisDevice
              : device.os ?? device.installation ?? device.code,
          subtitle: [
            device.name ?? device.code,
            if (device.downloadedAt case final at?)
              DateFormat.yMMMd(widget.locale).format(at.toLocal()),
          ].join(' · '),
          icon: AppIcons.devicePhone,
          trailing: widget.revocable
              ? Icon(
                  open ? AppIcons.collapse : AppIcons.expand,
                  size: AppIconSize.md,
                  color: context.colors.textMuted,
                )
              : null,
          onTap: widget.revocable
              ? () => setState(() => _unfolded = !_unfolded)
              : null,
        ),
      ),
      open: open,
      hold: AppHoldButton(
        label: l10n.premiumRevokeDevice,
        icon: AppIcons.delete,
        confirmTitle: l10n.premiumRevokeDeviceTitle,
        confirmMessage: consequence,
        loading: widget.busy,
        onConfirmed: widget.busy
            ? null
            : () {
                setState(() => _unfolded = false);
                unawaited(
                  revokePremiumDevice(context, ref, widget.groupId, device),
                );
              },
      ),
      consequence: consequence,
    );
  }
}

enum _FileWork { again, revoke }

/// A country's file for a router. Its menu unfolds the hold of what it does,
/// since either puts the router out.
class _RouterFileRow extends ConsumerStatefulWidget {
  const _RouterFileRow({
    required this.groupId,
    required this.account,
    required this.file,
    required this.label,
    required this.busy,
    required this.locale,
  });

  final String groupId;
  final PremiumAccount account;
  final PremiumIssue file;
  final PremiumFileLabel? label;
  final bool busy;
  final String locale;

  @override
  ConsumerState<_RouterFileRow> createState() => _RouterFileRowState();
}

class _RouterFileRowState extends ConsumerState<_RouterFileRow> {
  _FileWork? _unfolded;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final file = widget.file;
    final work = _unfolded;
    final label = widget.label;
    final country =
        widget.account.countryWithCode(file.code) ??
        PremiumCountry(code: file.code, name: file.name ?? file.code);
    final whom = label?.name ?? '';
    final date = switch (file.downloadedAt) {
      final at? => DateFormat.yMMMd(widget.locale).format(at.toLocal()),
      null => null,
    };
    final chosen = file.isStale ? null : label?.icon;

    return _Unfolding(
      row: AppMenuAnchor(
        opensOnTap: true,
        entries: [
          AppMenuItem(
            label: l10n.serverMenuRename,
            icon: AppIcons.rename,
            onSelected: () => unawaited(
              renamePremiumFile(context, ref, widget.groupId, file.code, label),
            ),
          ),
          AppMenuItem(
            label: l10n.serverMenuIcon,
            icon: AppIcons.appearance,
            onSelected: () => unawaited(
              showPremiumFileIconPicker(
                context,
                ref,
                widget.groupId,
                file.code,
                label,
              ),
            ),
          ),
          AppMenuItem(
            label: l10n.premiumRouterFileAgain,
            icon: AppIcons.refresh,
            enabled: !widget.busy,
            onSelected: () => setState(
              () =>
                  _unfolded = work == _FileWork.again ? null : _FileWork.again,
            ),
          ),
          AppMenuItem(
            label: l10n.premiumRouterFileRevoke,
            icon: AppIcons.delete,
            danger: true,
            enabled: !widget.busy,
            onSelected: () => setState(
              () => _unfolded = work == _FileWork.revoke
                  ? null
                  : _FileWork.revoke,
            ),
          ),
        ],
        child: AppListTile(
          title: whom.isEmpty ? country.name : whom,
          subtitle: file.isStale
              ? l10n.premiumRouterFileStale
              : whom.isEmpty
              ? date
              : [country.name, ?date].join(' · '),
          icon: chosen != null
              ? null
              : file.isStale
              ? AppIcons.warning
              : AppIcons.file,
          leading: chosen == null
              ? null
              : ChosenIconView(icon: chosen, size: AppIconSize.md),
          trailing: Icon(
            AppIcons.expand,
            size: AppIconSize.md,
            color: context.colors.textMuted,
          ),
        ),
      ),
      open: work != null,
      hold: switch (work) {
        _FileWork.again => AppHoldButton(
          label: l10n.premiumRouterFileAgain,
          icon: AppIcons.refresh,
          tone: context.colors.warning,
          confirmTitle: l10n.premiumRouterFileTitle(country.name),
          confirmMessage: l10n.premiumRouterFileMessage,
          loading: widget.busy,
          onConfirmed: widget.busy
              ? null
              : () {
                  setState(() => _unfolded = null);
                  unawaited(
                    getPremiumRouterFile(
                      context,
                      ref,
                      widget.groupId,
                      country,
                      label: label,
                    ),
                  );
                },
        ),
        _ => AppHoldButton(
          label: l10n.premiumRouterFileRevoke,
          icon: AppIcons.delete,
          confirmTitle: l10n.premiumRouterFileRevokeTitle,
          confirmMessage: l10n.premiumRouterFileRevokeMessage,
          loading: widget.busy,
          onConfirmed: widget.busy
              ? null
              : () {
                  setState(() => _unfolded = null);
                  unawaited(
                    revokePremiumRouterFile(context, ref, widget.groupId, file),
                  );
                },
        ),
      },
      consequence: work == _FileWork.again
          ? l10n.premiumRouterFileMessage
          : l10n.premiumRouterFileRevokeMessage,
    );
  }
}

/// A row and, under it while [open], what it does said in a line and held to
/// confirm.
class _Unfolding extends StatelessWidget {
  const _Unfolding({
    required this.row,
    required this.open,
    required this.hold,
    required this.consequence,
  });

  final Widget row;
  final bool open;
  final AppHoldButton hold;
  final String consequence;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        AppReveal(
          child: open
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppHint(title: consequence),
                      SizedBox(height: spacing.sm),
                      hold,
                    ],
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

class _Support extends ConsumerWidget {
  const _Support({required this.support});

  final PremiumSupport support;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final links = [
      for (final (value, label) in [
        (support.telegram, support.telegram),
        (support.email, support.email),
        (support.website, support.websiteName ?? support.website),
      ])
        if ((value == null ? null : premiumSupportLink(value), label) case (
          final link?,
          final label?,
        ))
          (link: link, label: label),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final link in links)
          AppListTile(
            title: l10n.subscriptionSupport,
            subtitle: link.label,
            icon: AppIcons.support,
            onTap: () => unawaited(
              openPremiumSupport(ref, link.link, l10n.linkOpenFailed),
            ),
          ),
      ],
    );
  }
}

/// The id the gateway counts this installation by, for the support team to
/// find it.
class _SupportTag extends ConsumerWidget {
  const _SupportTag();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installation = ref.watch(premiumInstallationProvider).value;
    if (installation == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      title: l10n.premiumSupportTag,
      subtitle: installation,
      subtitlePrivacy: PrivacyCategory.secrets,
      icon: AppIcons.supportTag,
      trailing: Icon(
        AppIcons.copy,
        size: AppIconSize.md,
        color: context.colors.textMuted,
      ),
      onTap: () => unawaited(copyText(ref, l10n, installation)),
    );
  }
}

/// The gateway names no interval, so its choice is not offered.
class _IntervalTile extends ConsumerWidget {
  const _IntervalTile({required this.group, required this.source});

  final ServerGroup group;
  final PremiumSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(premiumControllerProvider.notifier);
    return AppMenuTile(
      entries: [
        for (final interval in SubscriptionInterval.values)
          if (interval != SubscriptionInterval.provider)
            AppMenuItem(
              label: subscriptionIntervalLabel(l10n, interval),
              icon: interval == source.interval ? AppIcons.check : null,
              onSelected: () =>
                  unawaited(controller.setInterval(group.id, interval)),
            ),
      ],
      title: l10n.subscriptionInterval,
      subtitle: subscriptionIntervalLabel(l10n, source.interval),
      icon: AppIcons.subscription,
    );
  }
}
