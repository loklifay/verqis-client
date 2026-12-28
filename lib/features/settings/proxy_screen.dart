import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/desktop_shell.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/platform/link_opener.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/traffic/rule_group.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_cover.dart';
import '../../shared/widgets/qr_codes_view.dart';
import '../home/connection_providers.dart';
import '../networks/local_network_access.dart';
import '../networks/network_labels.dart';
import '../traffic/traffic_providers.dart';
import 'proxy_actions.dart';
import 'proxy_guests_section.dart';
import 'proxy_links.dart';
import 'port_holder_label.dart';
import 'privacy_providers.dart';
import 'proxy_providers.dart';

class ProxyScreen extends ConsumerWidget {
  const ProxyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    if (!ref.watch(proxyModeSupportedProvider)) {
      return AppScreen(
        title: l10n.screenProxy,
        child: AppBanner(
          kind: AppMessageKind.info,
          message: l10n.proxyUnsupported,
        ),
      );
    }

    final profile = ref.watch(proxyProfileControllerProvider).value;
    if (profile == null) {
      return AppScreen(
        title: l10n.screenProxy,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    final enabled = profile.enabled;

    return AppScreen(
      title: l10n.screenProxy,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (enabled) const _KillSwitchConflict(),
          if (profile.shared ||
              ref.watch(
                proxySessionControllerProvider.select(
                  (session) => session.shared,
                ),
              ))
            LocalNetworkAccessBanner(
              message: l10n.proxyShareLocalNetworkDenied,
              padding: EdgeInsets.only(bottom: spacing.lg),
            ),
          AppSectionColumns.single(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ModeStage(
                    profile: profile,
                    onChanged: (mode) => unawaited(
                      chooseProxyMode(context, ref, mode, wasEnabled: enabled),
                    ),
                  ),
                  _StageNotes(profile: profile),
                ],
              ),
              AppReveal(child: enabled ? _Connecting(profile: profile) : null),
              const ProxyGuestsSection(),
              AppReveal(child: enabled ? const _ProxyCredentials() : null),
              AppReveal(
                child: enabled
                    ? AppSection(
                        label: l10n.proxySessionGroup,
                        child: AppCard(
                          padding: EdgeInsets.zero,
                          child: AppSwitchTile(
                            title: l10n.proxyRules,
                            icon: AppIcons.filter,
                            subtitle: l10n.proxyRulesMessage,
                            value: profile.rulesApply,
                            onChanged: (apply) => unawaited(
                              ref
                                  .read(proxyProfileControllerProvider.notifier)
                                  .setRulesApply(apply: apply),
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The kill switch screen has no setting while the mode is on, so the way out
/// is here. A port already running says nothing.
class _KillSwitchConflict extends ConsumerWidget {
  const _KillSwitchConflict();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeTrafficPolicyProvider).killSwitch ==
            KillSwitchMode.off ||
        ref.watch(proxySessionControllerProvider).running) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.lg),
      child: AppBanner(
        kind: AppMessageKind.warning,
        message: l10n.proxyKillSwitchConflict,
        action: AppButton(
          label: l10n.proxyKillSwitchTurnOff,
          variant: AppButtonVariant.text,
          onPressed: () => unawaited(turnOffKillSwitchForProxy(context, ref)),
        ),
      ),
    );
  }
}

/// Android 17 drops a neighbour's connection without the permission.
bool _withheld(WidgetRef ref, ProxySession session) =>
    session.running &&
    session.shared &&
    ref.watch(localNetworkGrantedProvider).value == false;

String _modeTitle(AppLocalizations l10n, ProxyMode mode) => switch (mode) {
  ProxyMode.off => l10n.proxyModeOff,
  ProxyMode.loopback => l10n.proxyModeLoopback,
  ProxyMode.share => l10n.proxyModeShare,
};

/// The mode, how the running port stands whatever is chosen since, and where a
/// client points.
class _ModeStage extends ConsumerWidget {
  const _ModeStage({required this.profile, required this.onChanged});

  final ProxyProfile profile;
  final ValueChanged<ProxyMode> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(proxySessionControllerProvider);
    final clients = session.clients;
    final (status, tone) = switch (session) {
      ProxySession(running: false) => (
        profile.enabled ? l10n.proxyNotRunning : l10n.proxyModeOffMessage,
        AppStatusTone.neutral,
      ),
      _ when session.unreachable || _withheld(ref, session) => (
        l10n.proxyStatusUnheard,
        AppStatusTone.warning,
      ),
      ProxySession(shared: true) when clients != null => (
        l10n.proxyClients(clients),
        AppStatusTone.good,
      ),
      _ => (l10n.proxyStatusOpen, AppStatusTone.good),
    };

    return AppStage(
      title: l10n.proxyStageTitle,
      status: status,
      tone: tone,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppChoiceTiles<ProxyMode>(
            flush: true,
            choices: [
              AppChoice(
                value: ProxyMode.off,
                title: _modeTitle(l10n, ProxyMode.off),
                icon: AppIcons.close,
              ),
              AppChoice(
                value: ProxyMode.loopback,
                title: _modeTitle(l10n, ProxyMode.loopback),
                icon: ref.watch(onDesktopHostProvider)
                    ? AppIcons.deviceComputer
                    : AppIcons.devicePhone,
                description: l10n.proxyModeLoopbackMessage,
              ),
              AppChoice(
                value: ProxyMode.share,
                title: _modeTitle(l10n, ProxyMode.share),
                icon: AppIcons.share,
                description: l10n.proxyModeShareMessage,
              ),
            ],
            value: profile.mode,
            onChanged: onChanged,
          ),
          AppReveal(
            child: profile.enabled || session.running
                ? Padding(
                    padding: EdgeInsets.only(top: context.spacing.md),
                    child: _Addresses(profile: profile),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// The running session's address, since the sharing mode binds `0.0.0.0`.
/// Before the start a shared port is named on the networks it would be heard on.
class _Addresses extends ConsumerWidget {
  const _Addresses({required this.profile});

  final ProxyProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(proxySessionControllerProvider);
    if (!session.running && profile.shared) {
      return _PlannedAddresses(port: profile.port);
    }
    // What is left to name is the bound address, which no client can dial.
    if (session.unreachable) {
      return AppHint(title: AppLocalizations.of(context).proxyNoLanAddress);
    }
    final address = session.running
        ? ref.watch(proxyAddressProvider)
        : profile.loopbackAddress;
    return _AddressWells(
      address: address,
      networks: session.running && session.shared
          ? session.addresses
          : const [],
      chosen: session.shareHost(ref.watch(proxyShareChoiceProvider)),
    );
  }
}

class _PlannedAddresses extends ConsumerWidget {
  const _PlannedAddresses({required this.port});

  final int port;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final networks = ref.watch(plannedShareNetworksProvider).value;
    if (networks == null) return const SizedBox.shrink();
    final host = shareHostAmong(networks, ref.watch(proxyShareChoiceProvider));
    if (host == null) {
      return AppHint(title: AppLocalizations.of(context).proxyNoLanAddress);
    }
    return _AddressWells(
      address: hostAndPort(host, port),
      networks: networks,
      chosen: host,
    );
  }
}

/// The choice of network appears only where there is one to make.
class _AddressWells extends StatelessWidget {
  const _AddressWells({
    required this.address,
    required this.networks,
    required this.chosen,
  });

  final String address;
  final List<ProxyAddress> networks;
  final String chosen;

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(height: context.spacing.sm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (networks.length > 1) ...[
          _ProxyNetworkChoice(networks: networks, chosen: chosen),
          gap,
        ],
        _AddressWell(url: 'socks5h://$address'),
        gap,
        // Chromium never sends a password to a SOCKS5 proxy, only to HTTP.
        _AddressWell(url: 'http://$address'),
      ],
    );
  }
}

class _AddressWell extends ConsumerWidget {
  const _AddressWell({required this.url});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppStageWell(
      title: url,
      monospace: true,
      titlePrivacy: PrivacyCategory.addresses,
      onTap: () => unawaited(copyText(ref, l10n, url)),
      action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
    );
  }
}

/// Wi-Fi and a cable at once give a neighbour on each its own address. Three at
/// most, as the control holds.
class _ProxyNetworkChoice extends ConsumerWidget {
  const _ProxyNetworkChoice({required this.networks, required this.chosen});

  final List<ProxyAddress> networks;
  final String chosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final networks = this.networks.take(3).toList();
    final hidden = ref.watch(privacyHidesProvider(PrivacyCategory.addresses));
    String label(ProxyAddress network) {
      final alike = [
        for (final other in networks)
          if (other.transport == network.transport) other.address,
      ];
      final transport = transportLabel(l10n, network.transport);
      if (alike.length == 1) return transport;
      return hidden
          ? '$transport ${alike.indexOf(network.address) + 1}'
          : network.address;
    }

    return AppSegmented<String>(
      segments: [
        for (final network in networks)
          AppSegment(value: network.address, label: label(network)),
      ],
      value: chosen,
      onChanged: ref.read(proxyShareChoiceProvider.notifier).choose,
    );
  }
}

/// What the port is, what of the choice waits for a reconnect, and what the
/// mode gives up, the running one as much as the chosen.
class _StageNotes extends ConsumerWidget {
  const _StageNotes({required this.profile});

  final ProxyProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(proxySessionControllerProvider);
    final live = ref.watch(liveProxyProfileProvider);
    final mode = session.running ? session.mode : profile.mode;
    // The stage and the banner above it already say why a neighbour is refused.
    final reachable = !session.unreachable && !_withheld(ref, session);
    final note = profile.enabled && session.running && reachable
        ? switch (live) {
            null => l10n.proxyLiveUnknown,
            final live
                when !live.copyWith(mode: profile.mode).sameListener(profile) =>
              l10n.proxyPendingReconnect,
            _ => null,
          }
        : null;

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mode != profile.mode)
            AppHint(
              title: l10n.proxyModePending(_modeTitle(l10n, profile.mode)),
            ),
          if (note != null) AppHint(title: note),
          AppHint(title: l10n.proxyMessage),
          // One place for what the mode gives up, the sharing price first.
          AppReveal(
            child: profile.enabled || session.running
                ? Padding(
                    padding: EdgeInsets.only(top: context.spacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppBanner(
                          kind: AppMessageKind.warning,
                          title: l10n.proxyLimitsTitle,
                          message: [
                            if (profile.shared || session.shared)
                              l10n.proxyShareWarning,
                            l10n.proxyNoKillSwitch,
                            l10n.proxyWebRtcMessage,
                          ].join('\n\n'),
                        ),
                        AppHint(
                          title: l10n.proxyWebRtcPolicyTitle,
                          text: l10n.proxyWebRtcPolicy,
                          rememberAs: 'proxy-webrtc',
                        ),
                      ],
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// Where else the port goes: Telegram and a shell, and which form of the
/// address a client takes.
class _Connecting extends ConsumerWidget {
  const _Connecting({required this.profile});

  final ProxyProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final running = ref.watch(
      proxySessionControllerProvider.select((session) => session.running),
    );
    // A running port answers to what it was raised with, not to an edit since.
    final credentials = running ? ref.watch(liveProxyProfileProvider) : profile;
    final rows = [
      if (_telegramTarget(ref) != null)
        AppListTile(
          icon: AppIcons.qrCode,
          title: l10n.proxyTelegram,
          onTap: () => unawaited(_showTelegram(context)),
        ),
      if (isDesktopShellSupported && credentials != null)
        AppListTile(
          icon: AppIcons.copy,
          title: l10n.proxyShellCommand,
          subtitle: l10n.proxyShellCommandMessage,
          onTap: () => unawaited(
            copyText(
              ref,
              l10n,
              proxyShellCommand(
                credentials,
                powerShell: defaultTargetPlatform == TargetPlatform.windows,
              ),
            ),
          ),
        ),
    ];
    final form = AppHint(
      title: l10n.proxyFormTitle,
      text: l10n.proxyForm,
      rememberAs: 'proxy-form',
    );
    if (rows.isEmpty) return form;

    return AppSection(
      label: l10n.proxyConnectGroup,
      footnote: form,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    );
  }
}

/// Null while there is no running port a client could be pointed at.
({String address, ProxyProfile profile})? _telegramTarget(WidgetRef ref) {
  final session = ref.watch(proxySessionControllerProvider);
  final live = ref.watch(liveProxyProfileProvider);
  if (live == null || session.unreachable || _withheld(ref, session)) {
    return null;
  }
  return (address: ref.watch(proxyAddressProvider), profile: live);
}

Future<void> _showTelegram(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).proxyTelegram,
  builder: (context) => const _TelegramSheet(),
);

/// Follows the port while open: a code of a network left behind leads nowhere.
class _TelegramSheet extends ConsumerWidget {
  const _TelegramSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final target = _telegramTarget(ref);
    if (target == null) {
      final session = ref.watch(proxySessionControllerProvider);
      return AppHint(
        title: switch (session) {
          ProxySession(running: false) => l10n.proxyNotRunning,
          _ when session.unreachable => l10n.proxyNoLanAddress,
          _ when _withheld(ref, session) => l10n.proxyStatusUnheard,
          _ => l10n.proxyLiveUnknown,
        },
      );
    }
    final (:address, :profile) = target;
    final web = telegramProxyLink(address, profile: profile, web: true);
    final app = telegramProxyLink(address, profile: profile);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // A neighbour scans it, a port only this machine hears has no one to.
        if (profile.shared) ...[
          Center(
            child: PrivateCover(
              category: PrivacyCategory.secrets,
              child: QrCodesView(codes: [web.toString()]),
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
        ],
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              AppListTile(
                icon: AppIcons.copy,
                title: l10n.proxyTelegramCopy,
                subtitle: web.toString(),
                subtitlePrivacy: PrivacyCategory.secrets,
                onTap: () => unawaited(copyText(ref, l10n, web.toString())),
              ),
              AppListTile(
                icon: AppIcons.share,
                title: l10n.proxyTelegramOpen,
                onTap: () async {
                  final toasts = ref.read(toastQueueProvider.notifier);
                  if (!await ref.read(linkOpenerProvider)(app)) {
                    toasts.warning(l10n.proxyTelegramMissing);
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Not optional: both engines refuse a port without them.
class _ProxyCredentials extends ConsumerStatefulWidget {
  const _ProxyCredentials();

  @override
  ConsumerState<_ProxyCredentials> createState() => _ProxyCredentialsState();
}

class _ProxyCredentialsState extends ConsumerState<_ProxyCredentials> {
  final TextEditingController _port = TextEditingController();
  final FocusNode _portFocus = FocusNode();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _seeded = false;
  String? _portError;

  /// Whether [_portError] is over somebody holding the port.
  bool _portTaken = false;

  /// The port a start was refused on: one changed since is untried.
  int? _refusedPort;

  @override
  void dispose() {
    _port.dispose();
    _portFocus.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final profile =
        ref.watch(proxyProfileControllerProvider).value ??
        ProxyProfile.disabled;
    // Seeded once: rewriting the fields from the store would take the cursor.
    if (!_seeded) {
      _seeded = true;
      _port.text = '${profile.port}';
      _user.text = profile.user;
      _password.text = profile.password;
      _refusedPort = profile.port;
    }
    // On the store's change alone: a rebuild must not undo what is being typed.
    ref
      ..listen(
        proxyProfileControllerProvider.select(
          (stored) => stored.value?.password,
        ),
        (_, stored) => _follow(_password, stored),
      )
      ..listen(
        proxyProfileControllerProvider.select((stored) => stored.value?.user),
        (_, stored) => _follow(_user, stored),
      );
    ref.listen<AppFailure?>(tunnelFailureControllerProvider, (_, failure) {
      if (_refusesPort(failure)) setState(() => _refusedPort = profile.port);
    });
    final refused =
        _refusesPort(ref.watch(tunnelFailureControllerProvider)) &&
        _refusedPort == profile.port &&
        _port.text == '${profile.port}' &&
        !ref.watch(proxySessionControllerProvider).running;
    final live = ref.watch(liveProxyProfileProvider);
    final userMissing = profile.enabled && profile.user.isEmpty;
    final passwordMissing = profile.enabled && profile.password.isEmpty;

    return AppSection(
      label: l10n.proxyAccessGroup,
      footnote: profile.complete
          ? null
          : AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.proxyIncomplete,
            ),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTextField(
              controller: _port,
              focusNode: _portFocus,
              header: l10n.proxyPort,
              keyboardType: TextInputType.number,
              errorText:
                  _portError ??
                  (refused
                      ? portTakenLabel(
                          l10n,
                          profile.port,
                          ref.watch(portHolderProvider(profile.port)).value,
                        )
                      : null),
              onCommit: _savePort,
            ),
            if (refused || (_portError != null && _portTaken))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AppButton(
                  label: l10n.proxyPortPick,
                  variant: AppButtonVariant.text,
                  onPressed: () => unawaited(_pickPort()),
                ),
              ),
            SizedBox(height: spacing.md),
            AppTextField(
              controller: _user,
              header: l10n.proxyUser,
              monospace: true,
              privacy: PrivacyCategory.secrets,
              errorText: userMissing ? l10n.proxyCredentialRequired : null,
              warningText: fitsHttpUser(_user.text)
                  ? _tooLong(l10n, _user.text)
                  : l10n.proxyUserColon,
              onChanged: (_) => setState(() {}),
              autofocus: userMissing,
              onCommit: (_) => _saveCredentials(),
            ),
            SizedBox(height: spacing.md),
            AppTextField(
              controller: _password,
              header: l10n.proxyPassword,
              monospace: true,
              obscureText: true,
              revealable: true,
              privacy: PrivacyCategory.secrets,
              errorText: passwordMissing ? l10n.proxyCredentialRequired : null,
              warningText: _tooLong(l10n, _password.text),
              onChanged: (_) => setState(() {}),
              autofocus: passwordMissing && !userMissing,
              onCommit: (_) => _saveCredentials(),
            ),
            SizedBox(height: spacing.md),
            AppButton(
              label: l10n.proxyRedrawPassword,
              variant: AppButtonVariant.tonal,
              onPressed: () => unawaited(
                ref
                    .read(proxyProfileControllerProvider.notifier)
                    .redrawPassword(),
              ),
            ),
            if (live != null &&
                (live.user, live.password) !=
                    (profile.user, profile.password)) ...[
              SizedBox(height: spacing.sm),
              AppButton(
                label: l10n.proxyCredentialsReturn,
                variant: AppButtonVariant.tonal,
                onPressed: () => unawaited(_returnCredentials(live)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String? _tooLong(AppLocalizations l10n, String value) =>
      fitsSocks5Credential(value) ? null : l10n.proxyCredentialTooLong;

  bool _refusesPort(AppFailure? failure) =>
      failure == const TunnelFailure(TunnelFailureReason.proxyPortUnavailable);

  static void _follow(TextEditingController field, String? stored) {
    if (stored != null && stored != field.text) field.text = stored;
  }

  /// The port waits in the field for Enter, where the usual check meets it.
  Future<void> _pickPort() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final port = await ref.read(portPickerProvider)();
    if (!mounted) return;
    if (port == null) {
      toasts.failure(
        const TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
        l10n,
      );
      return;
    }
    setState(() {
      _port.value = TextEditingValue(
        text: '$port',
        selection: TextSelection.collapsed(offset: '$port'.length),
      );
      _portError = null;
    });
    _portFocus.requestFocus();
  }

  Future<void> _returnCredentials(ProxyProfile live) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    _user.text = live.user;
    _password.text = live.password;
    final saved = await ref
        .read(proxyProfileControllerProvider.notifier)
        .setCredentials(user: live.user, password: live.password);
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }

  Future<bool> _savePort(String value) async {
    final l10n = AppLocalizations.of(context);
    final port = int.tryParse(value.trim()) ?? 0;
    if (port < 1 || port > 65535) {
      setState(() {
        _portError = l10n.proxyPortInvalid;
        _portTaken = false;
      });
      return false;
    }
    final controller = ref.read(proxyProfileControllerProvider.notifier);
    final taken = await controller.portTaken(
      port,
      live: ref.read(proxySessionControllerProvider),
    );
    if (!mounted) return false;
    if (taken) {
      final holder = await controller.holderOf(port);
      // The answer may be late for a port the field no longer names.
      if (!mounted || _port.text != value) return false;
      setState(() {
        _portError = portTakenLabel(l10n, port, holder);
        _portTaken = true;
      });
      return false;
    }
    setState(() => _portError = null);
    return (await controller.setPort(port)) is Success;
  }

  Future<bool> _saveCredentials() async {
    final saved = await ref
        .read(proxyProfileControllerProvider.notifier)
        .setCredentials(user: _user.text.trim(), password: _password.text);
    return saved is Success;
  }
}
