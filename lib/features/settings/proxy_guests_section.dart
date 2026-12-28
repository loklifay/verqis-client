import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/private_cover.dart';
import '../../shared/widgets/qr_codes_view.dart';
import '../home/connection_providers.dart';
import 'privacy_providers.dart';
import 'proxy_links.dart';
import 'proxy_providers.dart';

/// The invitations of the running port. Nothing where it takes none: the port
/// of this device alone, XRay's own, or a service older than invitations.
class ProxyGuestsSection extends ConsumerWidget {
  const ProxyGuestsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final guests = ref.watch(proxyGuestsProvider);
    return AppReveal(
      child: guests == null
          ? null
          : AppSection(
              label: l10n.proxyGuestsGroup,
              footnote: AppHint(title: l10n.proxyGuestsMessage),
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final guest in guests)
                      _GuestRow(key: ValueKey(guest.id), guest: guest),
                    AppListTile(
                      icon: AppIcons.create,
                      title: l10n.proxyGuestInvite,
                      onTap: () => unawaited(
                        showAppSheet<void>(
                          context: context,
                          title: l10n.proxyGuestInvite,
                          builder: (context) => const _InviteSheet(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

String _termOf(BuildContext context, ProxyGuest guest) {
  final l10n = AppLocalizations.of(context);
  return switch (guest.until) {
    null => l10n.proxyGuestTermSession,
    final until => l10n.proxyGuestUntil(
      MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(until.toLocal())),
    ),
  };
}

class _GuestRow extends ConsumerStatefulWidget {
  const _GuestRow({required this.guest, super.key});

  final ProxyGuest guest;

  @override
  ConsumerState<_GuestRow> createState() => _GuestRowState();
}

class _GuestRowState extends ConsumerState<_GuestRow> {
  bool _revoking = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final guest = widget.guest;
    final term = _termOf(context, guest);
    return AppListTile(
      icon: AppIcons.iconGuest,
      title: l10n.proxyGuestName(guest.id),
      subtitle: guest.localNetwork ? '$term · ${l10n.proxyGuestLocal}' : term,
      trailing: AppButton(
        label: l10n.clientsRevoke,
        semanticsLabel:
            '${l10n.clientsRevoke}, ${l10n.proxyGuestName(guest.id)}',
        variant: AppButtonVariant.text,
        loading: _revoking,
        onPressed: () => unawaited(_revoke(l10n)),
      ),
    );
  }

  Future<void> _revoke(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _revoking = true);
    final ended = await ref
        .read(proxyGuestsProvider.notifier)
        .revoke(widget.guest.id);
    if (ended case Failure(:final failure)) toasts.failure(failure, l10n);
    if (mounted) setState(() => _revoking = false);
  }
}

/// Asks for the terms, then shows the credentials once: they live in this sheet.
class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet();

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  ProxyGuestTerm _term = ProxyGuestTerm.hour;
  bool _localNetwork = false;
  bool _inviting = false;
  ProxyInvitation? _invitation;

  @override
  Widget build(BuildContext context) {
    if (_invitation case final invitation?) {
      return _Invitation(invitation: invitation);
    }
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSegmented<ProxyGuestTerm>(
          segments: [
            for (final term in ProxyGuestTerm.values)
              AppSegment(
                value: term,
                label: switch (term.lifetime) {
                  null => l10n.proxyGuestTermSession,
                  final lifetime => l10n.unitHoursShort(lifetime.inHours),
                },
              ),
          ],
          value: _term,
          onChanged: (term) => setState(() => _term = term),
        ),
        SizedBox(height: spacing.md),
        AppCard(
          padding: EdgeInsets.zero,
          child: AppSwitchTile(
            icon: AppIcons.serverAddress,
            title: l10n.proxyGuestLocal,
            subtitle: l10n.proxyGuestLocalMessage,
            value: _localNetwork,
            onChanged: (open) => setState(() => _localNetwork = open),
          ),
        ),
        SizedBox(height: spacing.md),
        AppButton(
          label: l10n.proxyGuestInvite,
          loading: _inviting,
          onPressed: () => unawaited(_invite(l10n)),
        ),
      ],
    );
  }

  Future<void> _invite(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _inviting = true);
    final invited = await ref
        .read(proxyGuestsProvider.notifier)
        .invite(_term, localNetwork: _localNetwork);
    switch (invited) {
      case Success(value: null):
        toasts.warning(l10n.proxyGuestRefused);
      case Success(:final value):
        if (mounted) setState(() => _invitation = value);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
    if (mounted) setState(() => _inviting = false);
  }
}

/// Follows the port while open, as the network it is heard on may change. An
/// invitation over stays over, whatever takes its number later.
class _Invitation extends ConsumerStatefulWidget {
  const _Invitation({required this.invitation});

  final ProxyInvitation invitation;

  @override
  ConsumerState<_Invitation> createState() => _InvitationState();
}

class _InvitationState extends ConsumerState<_Invitation> {
  /// Named by the port, or the port was away since: a list without the guest
  /// tells its end from then on. Before, the list may be older than the guest.
  bool _expected = false;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(proxyGuestsProvider, (_, guests) {
      final named = guests?.any((guest) => guest.id == widget.invitation.id);
      if (named == false && _expected && !_over) setState(() => _over = true);
      if (named != false) _expected = true;
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    if (_over) return AppHint(title: l10n.proxyGuestOver);
    final invitation = widget.invitation;
    final guest = ref.watch(
      proxyGuestsProvider.select(
        (guests) =>
            guests?.where((guest) => guest.id == invitation.id).firstOrNull,
      ),
    );
    final session = ref.watch(proxySessionControllerProvider);
    if (!session.running || session.unreachable) {
      return AppHint(
        title: session.running ? l10n.proxyNoLanAddress : l10n.proxyNotRunning,
      );
    }
    final address = ref.watch(proxyAddressProvider);
    final ProxyInvitation(:user, :password) = invitation;
    final telegram = telegramProxyLink(
      address,
      profile: ProxyProfile(user: user, password: password),
      web: true,
    ).toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppListTile(
          icon: AppIcons.iconGuest,
          title: l10n.proxyGuestName(invitation.id),
          subtitle: guest == null
              ? l10n.proxyGuestChecking
              : _termOf(context, guest),
        ),
        SizedBox(height: spacing.sm),
        Center(
          child: PrivateCover(
            category: PrivacyCategory.secrets,
            child: QrCodesView(codes: [telegram]),
          ),
        ),
        SizedBox(height: spacing.xs),
        Text(
          l10n.proxyTelegramQrHint,
          textAlign: TextAlign.center,
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
        SizedBox(height: spacing.md),
        AppHint(title: l10n.proxyGuestOnce),
        SizedBox(height: spacing.sm),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (title, text) in [
                ('Telegram', telegram),
                ('HTTP', 'http://$user:$password@$address'),
                ('SOCKS5', 'socks5h://$user:$password@$address'),
                (l10n.proxyUser, user),
                (l10n.proxyPassword, password),
              ])
                AppListTile(
                  icon: AppIcons.copy,
                  title: title,
                  subtitle: text,
                  subtitlePrivacy: PrivacyCategory.secrets,
                  onTap: () => unawaited(copyText(ref, l10n, text)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
