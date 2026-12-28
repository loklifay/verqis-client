import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/config/xray_settings.dart';
import '../../data/install/device_directory.dart';
import '../../data/install/patches/key_expiry_patch.dart';
import '../../data/ssh/private_key.dart';
import '../../data/share/share_export.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/device_names.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/breakpoints.dart';
import '../servers/server_picker_sheet.dart';
import '../icons/chosen_icon_view.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import 'clients_list.dart';
import 'clients_providers.dart';
import 'expiry_picker.dart';
import 'key_rules_providers.dart';
import 'share_picker_tile.dart';
import 'share_protocols_tile.dart';
import 'share_providers.dart';
import 'share_result_view.dart';
import '../traffic/strict_kill_switch_banner.dart';
import '../../shared/widgets/app_hint.dart';

enum _Tab { connection, users }

class ShareScreen extends ConsumerStatefulWidget {
  const ShareScreen({super.key});

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  final TextEditingController _clientName = TextEditingController();

  /// Empty means whatever the name above reduces to.
  final TextEditingController _deviceName = TextEditingController();

  _Tab _tab = _Tab.connection;
  String? _serverId;

  /// In the server's order. Null while nothing is ticked and the default stands.
  List<String>? _containerNames;

  /// Whose accesses the list shows. Null follows the first ticked protocol.
  String? _listedName;

  ShareFormat _format = ShareFormat.amnezia;
  bool _includeXdrive = false;

  /// Null for an access that lives forever.
  DateTime? _expiresAt;

  @override
  void dispose() {
    _clientName.dispose();
    _deviceName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final servers =
        ref.watch(serversControllerProvider).value?.servers ?? const <Server>[];

    if (servers.isEmpty) {
      return AppScreen(
        title: l10n.screenShare,
        child: AppEmptyState(
          icon: AppIcons.share,
          title: l10n.shareNoServersTitle,
          message: l10n.shareNoServersMessage,
        ),
      );
    }

    final server = _selectedServer(servers);
    final containers = _selectedContainers(server);
    final container = containers.firstOrNull;
    final sideBySide =
        AppLayout.of(context) == AppLayout.expanded && container != null;
    final connection = _ConnectionTab(
      server: server,
      containers: containers,
      servers: servers,
      format: _format,
      includeXdrive: _includeXdrive,
      clientName: _clientName,
      deviceName: _deviceName,
      expiresAt: _expiresAt,
      onServer: (id) => setState(() {
        _serverId = id;
        _containerNames = null;
        _listedName = null;
      }),
      onContainers: (names) => setState(() => _containerNames = names),
      onFormat: (format) => setState(() => _format = format),
      onXdrive: (include) => setState(() => _includeXdrive = include),
      onExpiry: (at) => setState(() => _expiresAt = at),
    );

    final listed = container == null
        ? null
        : server.tunnelContainerNamed(_listedName ?? '') ?? container;
    final users = listed == null
        ? null
        : _Users(
            server: server,
            listed: listed,
            onListed: (name) => setState(() => _listedName = name),
          );
    final refresh =
        users != null &&
            server.credentials != null &&
            (sideBySide || _tab == _Tab.users)
        ? () => ref
              .read(
                clientsControllerProvider(
                  server.id,
                  users.listed.containerName,
                ).notifier,
              )
              .refresh()
        : null;

    return AppScreen(
      title: l10n.screenShare,
      onRefresh: refresh,
      actions: [
        if (refresh != null)
          AppScreenAction(
            icon: AppIcons.refresh,
            tooltip: l10n.clientsRefresh,
            onPressed: () => unawaited(refresh()),
          ),
      ],
      maxContentWidth: sideBySide
          ? AppScreen.defaultContentWidth * 2
          : AppScreen.defaultContentWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StrictKillSwitchBanner(),
          if (users != null && sideBySide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: connection),
                SizedBox(width: context.spacing.xl),
                Expanded(child: users),
              ],
            )
          else ...[
            AppSegmented<_Tab>(
              segments: [
                AppSegment(
                  value: _Tab.connection,
                  label: l10n.shareTabConnection,
                  icon: AppIcons.shareConnection,
                ),
                AppSegment(
                  value: _Tab.users,
                  label: l10n.shareTabUsers,
                  icon: AppIcons.shareUsers,
                ),
              ],
              value: _tab,
              onChanged: (tab) => setState(() => _tab = tab),
            ),
            SizedBox(height: context.spacing.lg),
            if (users == null)
              AppEmptyState(
                icon: AppIcons.warning,
                title: l10n.shareNoContainerTitle,
                message: l10n.shareNoContainerMessage,
              )
            else if (_tab == _Tab.connection)
              connection
            else
              users,
          ],
        ],
      ),
    );
  }

  Server _selectedServer(List<Server> servers) =>
      servers.withId(_serverId) ??
      ref.read(activeServerProvider) ??
      servers.first;

  /// A name left over from another server is dropped: a tick belongs to its
  /// machine.
  List<ContainerConfig> _selectedContainers(Server server) {
    final names = _containerNames;
    if (names != null) {
      final chosen = [
        for (final container in server.tunnelContainers)
          if (names.contains(container.containerName)) container,
      ];
      if (chosen.isNotEmpty) return chosen;
    }
    final fallback = server.defaultContainer;
    return fallback == null ? const [] : [fallback];
  }
}

/// Each protocol keeps its own accesses, so a server with several says whose
/// the list is and lets another be chosen without touching what is issued.
class _Users extends StatelessWidget {
  const _Users({
    required this.server,
    required this.listed,
    required this.onListed,
  });

  final Server server;
  final ContainerConfig listed;
  final ValueChanged<String> onListed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final containers = server.tunnelContainers;
    if (containers.length < 2) {
      return ClientsList(server: server, container: listed);
    }
    final choices = [
      for (final container in containers)
        AppChoice<String>(
          value: container.containerName,
          title: entranceLabel(server, container, l10n),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSection(
          label: l10n.shareProtocol,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: choices.length <= 3
                ? AppChoiceTiles<String>(
                    choices: choices,
                    value: listed.containerName,
                    onChanged: onListed,
                  )
                : AppChoiceList<String>(
                    choices: choices,
                    value: listed.containerName,
                    onChanged: onListed,
                  ),
          ),
        ),
        SizedBox(height: context.spacing.lg),
        ClientsList(
          key: ValueKey(listed.containerName),
          server: server,
          container: listed,
        ),
      ],
    );
  }
}

class _ConnectionTab extends ConsumerStatefulWidget {
  const _ConnectionTab({
    required this.server,
    required this.containers,
    required this.servers,
    required this.format,
    required this.includeXdrive,
    required this.clientName,
    required this.deviceName,
    required this.expiresAt,
    required this.onServer,
    required this.onContainers,
    required this.onFormat,
    required this.onXdrive,
    required this.onExpiry,
  });

  final Server server;

  /// The first is what the receiver connects with.
  final List<ContainerConfig> containers;

  final List<Server> servers;
  final ShareFormat format;
  final bool includeXdrive;
  final TextEditingController clientName;
  final TextEditingController deviceName;
  final DateTime? expiresAt;
  final ValueChanged<String> onServer;
  final ValueChanged<List<String>> onContainers;
  final ValueChanged<ShareFormat> onFormat;
  final ValueChanged<bool> onXdrive;
  final ValueChanged<DateTime?> onExpiry;

  @override
  ConsumerState<_ConnectionTab> createState() => _ConnectionTabState();
}

class _ConnectionTabState extends ConsumerState<_ConnectionTab> {
  final GlobalKey _resultKey = GlobalKey();

  String? _nameError;
  String? _deviceError;

  /// Offered for as long as the field still holds its name.
  TakenName? _taken;

  /// What the last issue produced, shown under the button until closed: held
  /// here because a card beside it hands its own access through the same
  /// controller.
  SharePayload? _issued;

  @override
  void didUpdateWidget(_ConnectionTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) _issued = null;
    if (_asksOtherwiseThan(oldWidget)) {
      _taken = null;
      _nameError = null;
      _deviceError = null;
    }
  }

  /// What is said of a name holds for one server and one set of its protocols.
  bool _asksOtherwiseThan(_ConnectionTab asked) =>
      asked.server.id != widget.server.id ||
      !listEquals(
        [for (final container in asked.containers) container.containerName],
        [for (final container in widget.containers) container.containerName],
      );

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final container = widget.containers.first;
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final issuing = ref.watch(shareControllerProvider).isLoading;
    final issues = widget.containers.any(
      (entry) => issuesNewClient(server, entry),
    );
    // The protocol's own file holds one protocol.
    final hasNative =
        widget.containers.length == 1 &&
        nativeConfigOf(container.protocolConfig) != null;
    final hasMasque = widget.containers.length == 1 && offersMasque(container);
    final link = widget.containers.length == 1
        ? xrayShareLinkOf(container)
        : null;
    final format = switch (widget.format) {
      ShareFormat.native when hasNative => ShareFormat.native,
      ShareFormat.link when link != null => ShareFormat.link,
      ShareFormat.masque when hasMasque => ShareFormat.masque,
      _ => ShareFormat.amnezia,
    };
    final named = issues && widget.containers.any(sharesDeviceSubnet);
    final dated = issues && widget.containers.any(_offersDeadline);
    final keyRules = ref.watch(
      issuedRulesControllerProvider(server.id, container.containerName),
    );
    final issued = _issued;

    final rulesWell = AppStageWell(
      icon: AppIcons.splitTunneling,
      title: _keyRulesSummary(keyRules, l10n),
      detail: l10n.screenKeyRules,
      onTap: () => context.push(
        // Under whichever copy of this screen is open.
        Uri(
          path: '${GoRouterState.of(context).matchedLocation}/key-rules',
          queryParameters: {
            'id': server.id,
            'container': container.containerName,
          },
        ).toString(),
      ),
    );

    final stage = AppStage(
      title: l10n.shareStageTitle,
      status: issues ? l10n.shareStatusIssues : l10n.shareStatusCopies,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ServerWell(
            server: server,
            choosable: widget.servers.length > 1,
            onChanged: widget.onServer,
          ),
          SizedBox(height: spacing.sm),
          AppEvenRow(
            minChildWidth: _wellWidth,
            children: [
              ShareProtocolsWell(
                server: server,
                chosen: [
                  for (final entry in widget.containers) entry.containerName,
                ],
                onChanged: widget.onContainers,
              ),
              SharePickerWell<ShareFormat>(
                title: l10n.shareFormat,
                icon: AppIcons.file,
                value: format,
                options: [
                  AppChoice(
                    value: ShareFormat.amnezia,
                    title: l10n.shareFormatAmnezia,
                    caption: l10n.shareFormatAmneziaMessage,
                  ),
                  if (hasNative)
                    AppChoice(
                      value: ShareFormat.native,
                      title: l10n.shareFormatNative,
                      caption: l10n.shareFormatNativeMessage,
                    ),
                  if (link != null)
                    AppChoice(
                      value: ShareFormat.link,
                      title: l10n.shareFormatLink,
                      caption: link.lost.isEmpty
                          ? l10n.shareFormatLinkMessage
                          : l10n.shareFormatLinkLossy(link.lost.join(', ')),
                    ),
                  if (hasMasque)
                    AppChoice(
                      value: ShareFormat.masque,
                      title: l10n.shareFormatMasque,
                      caption: l10n.shareFormatMasqueMessage,
                    ),
                ],
                onChanged: widget.onFormat,
              ),
            ],
          ),
          SizedBox(height: spacing.sm),
          if (dated)
            AppEvenRow(
              minChildWidth: _wellWidth,
              children: [
                rulesWell,
                AppStageWell(
                  icon: AppIcons.deadline,
                  title: switch (widget.expiresAt) {
                    final DateTime deadline => formatDeadline(
                      context,
                      deadline,
                    ),
                    null => l10n.clientsExpiryNever,
                  },
                  detail: l10n.clientsExpiry,
                  onTap: () => unawaited(_pickDeadline()),
                ),
              ],
            )
          else
            rulesWell,
          // Said here because this choice decides whether the rules leave at all.
          if (keyRules.isNotEmpty && format != ShareFormat.amnezia) ...[
            SizedBox(height: spacing.sm),
            AppStatusLine(
              text: l10n.shareKeyRulesNative,
              tone: AppStatusTone.warning,
            ),
          ],
          if (format == ShareFormat.amnezia &&
              widget.containers.any(offersXdrive)) ...[
            SizedBox(height: spacing.sm),
            AppToggleTile(
              icon: AppIcons.iconStorage,
              title: l10n.shareIncludeXdrive,
              description: _xdriveWarning(l10n, widget.containers),
              value: widget.includeXdrive,
              onChanged: widget.onXdrive,
            ),
          ],
          if (issues) ...[
            SizedBox(height: spacing.lg),
            AppTextField(
              controller: widget.clientName,
              header: l10n.shareClientName,
              hint: l10n.shareClientNameHint,
              errorText: _nameError,
            ),
            if (_taken case final TakenName taken
                when taken.resendable.isNotEmpty)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.clientName,
                builder: (context, value, _) => value.text.trim() != taken.name
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: EdgeInsets.only(top: spacing.sm),
                        child: AppButton(
                          label: l10n.shareSendExisting,
                          variant: AppButtonVariant.tonal,
                          loading: issuing,
                          expand: true,
                          onPressed: issuing
                              ? null
                              : () => unawaited(_sendExisting(l10n, taken)),
                        ),
                      ),
              ),
          ],
          if (named) ...[
            SizedBox(height: spacing.md),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.clientName,
              builder: (context, value, _) => AppTextField(
                controller: widget.deviceName,
                header: l10n.clientsNetworkName,
                hint: derivedDeviceName(value.text),
                errorText: _deviceError,
                monospace: true,
              ),
            ),
          ],
          SizedBox(height: spacing.lg),
          AppButton(
            label: l10n.shareAction,
            icon: AppIcons.share,
            loading: issuing,
            expand: true,
            onPressed: issuing ? null : () => _share(l10n, named: named),
          ),
          AppReveal(
            child: issued == null
                ? null
                : Padding(
                    key: _resultKey,
                    padding: EdgeInsets.only(top: spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppStatusLine(
                          text: l10n.shareResultTitle,
                          tone: AppStatusTone.good,
                        ),
                        SizedBox(height: spacing.md),
                        ShareResultView(payload: issued),
                        SizedBox(height: spacing.sm),
                        AppButton(
                          label: l10n.commonClose,
                          variant: AppButtonVariant.text,
                          onPressed: () => setState(() => _issued = null),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stage,
        if (server.credentials != null) ...[
          SizedBox(height: spacing.lg),
          _FullAccess(server: server),
        ],
      ],
    );
  }

  Future<void> _pickDeadline() async {
    final chosen = await showDeadlineSheet(context, widget.expiresAt);
    if (chosen == null || !mounted) return;
    widget.onExpiry(chosen.at);
  }

  /// Collisions are checked only once the other tab has read the names off the
  /// server. Opening a session here for that would cost more than the check.
  Future<void> _share(AppLocalizations l10n, {required bool named}) async {
    closeKeyboard();
    final asked = widget;
    final containers = asked.containers;
    final name = widget.clientName.text.trim();
    final device = named
        ? withoutDeviceZone(widget.deviceName.text.trim())
        : '';
    if (device.isNotEmpty && deviceLabel(device) == null) {
      setState(() => _deviceError = l10n.clientsNameUnnameable);
      return;
    }
    if (named) {
      final known = ref
          .read(knownDeviceNamesProvider.notifier)
          .of(widget.server.id);
      // The tunnel name falls back to the access name, so the error goes under either field.
      if (device.isEmpty) {
        if (known.isTaken(name, clientId: '')) {
          setState(() => _nameError = l10n.clientsRenameTaken);
          return;
        }
      } else if (known.isTaken(device, clientId: '', chosen: true)) {
        setState(() => _deviceError = l10n.clientsRenameTaken);
        return;
      }
    }
    setState(() {
      _nameError = null;
      _deviceError = null;
      _taken = null;
      _issued = null;
    });

    final taken = await ref
        .read(shareControllerProvider.notifier)
        .share(
          ShareRequest(
            server: widget.server,
            containers: containers,
            format: switch (widget.format) {
              _ when containers.length > 1 => ShareFormat.amnezia,
              ShareFormat.native
                  when nativeConfigOf(containers.first.protocolConfig) !=
                      null =>
                ShareFormat.native,
              ShareFormat.link when xrayShareLinkOf(containers.first) != null =>
                ShareFormat.link,
              ShareFormat.masque when offersMasque(containers.first) =>
                ShareFormat.masque,
              _ => ShareFormat.amnezia,
            },
            clientName: name,
            deviceName: device.isEmpty ? null : device,
            expiresAt: widget.expiresAt,
            includeXdrive: widget.includeXdrive,
            // Written against the first protocol, applied to the whole key.
            keyBoundRules: ref.read(
              issuedRulesControllerProvider(
                widget.server.id,
                containers.first.containerName,
              ),
            ),
          ),
        );
    if (!mounted) return;
    if (taken != null) {
      if (_asksOtherwiseThan(asked)) return;
      setState(() {
        _nameError = l10n.shareAccessNameTaken;
        _taken = taken;
      });
      return;
    }
    _showIssued(l10n, asked.server);
  }

  Future<void> _sendExisting(AppLocalizations l10n, TakenName taken) async {
    closeKeyboard();
    final server = widget.server;
    setState(() => _issued = null);
    await ref
        .read(shareControllerProvider.notifier)
        .shareExisting(
          server: server,
          resent: taken.resendable,
          accessName: taken.name,
        );
    if (!mounted) return;
    _showIssued(l10n, server);
  }

  /// Brought to the top of the view, so the code can be shown across the table
  /// without scrolling for it. The key of a server left meanwhile is not shown.
  void _showIssued(AppLocalizations l10n, Server server) {
    final state = ref.read(shareControllerProvider);
    if (state case AsyncError(:final error)) {
      ref
          .read(toastQueueProvider.notifier)
          .error(
            error is AppFailure
                ? error.localized(l10n)
                : l10n.failureConfigMalformed,
          );
      return;
    }
    final payload = state.value;
    if (payload == null || server.id != widget.server.id) return;
    setState(() => _issued = payload);
    // Once unfolded: while it grows there is not yet room to scroll it up.
    final duration = context.motion.reveal;
    unawaited(
      Future<void>.delayed(duration, () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _resultKey.currentContext;
          if (target == null || !target.mounted) return;
          unawaited(Scrollable.ensureVisible(target, duration: duration));
        });
        WidgetsBinding.instance.scheduleFrame();
      }),
    );
  }
}

/// Narrower than this, two wells of a row stack: a server or a format name
/// would break a word a line.
const double _wellWidth = 200;

/// Two counts: only rules act on every platform, applications do not.
String _keyRulesSummary(KeyBoundRules rules, AppLocalizations l10n) {
  if (rules.isEmpty) return l10n.shareKeyRulesNone;
  return [
    if (rules.rules.isNotEmpty) l10n.splitRuleCount(rules.rules.length),
    if (rules.apps.isNotEmpty) l10n.keyAppsCount(rules.apps.length),
  ].join(' · ');
}

bool _offersDeadline(ContainerConfig container) =>
    switch (container.container) {
      final DockerContainer docker =>
        const KeyExpiryPatch().containers.contains(docker),
      null => false,
    };

/// What it hands over cannot be taken back, so it is held rather than asked.
class _FullAccess extends ConsumerStatefulWidget {
  const _FullAccess({required this.server});

  final Server server;

  @override
  ConsumerState<_FullAccess> createState() => _FullAccessState();
}

class _FullAccessState extends ConsumerState<_FullAccess> {
  final TextEditingController _passphrase = TextEditingController();

  bool _busy = false;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  /// Nothing to close for a password login or a key that already has a
  /// passphrase.
  bool get _canClose {
    final secret = widget.server.credentials?.secretData ?? '';
    return isPrivateKey(secret) && !isEncryptedPrivateKey(secret);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.shareFullAccessTitle,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_canClose) ...[
              AppTextField(
                controller: _passphrase,
                header: l10n.shareFullAccessPassphrase,
                helper: l10n.shareFullAccessPassphraseHelper,
                obscureText: true,
              ),
              SizedBox(height: context.spacing.lg),
            ],
            AppHoldButton(
              label: l10n.shareFullAccessAction,
              icon: AppIcons.textKey,
              confirmTitle: l10n.shareFullAccessConfirmTitle,
              confirmMessage: [
                l10n.shareFullAccessConfirmMessage,
                if (widget.server.accessKey != null)
                  l10n.shareFullAccessKeyNote,
              ].join('\n\n'),
              loading: _busy,
              onConfirmed: _busy ? null : () => unawaited(_share(l10n)),
            ),
            SizedBox(height: context.spacing.xs),
            AppHint(title: l10n.shareFullAccessConfirmMessage),
            if (widget.server.accessKey != null)
              AppHint(title: l10n.shareFullAccessKeyNote),
          ],
        ),
      ),
    );
  }

  Future<void> _share(AppLocalizations l10n) async {
    closeKeyboard();
    // Closing the key takes a second of bcrypt.
    setState(() => _busy = true);
    try {
      await ref
          .read(shareControllerProvider.notifier)
          .shareFullAccess(
            widget.server,
            passphrase: _canClose ? _passphrase.text : '',
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    await showShareResult(context, ref, l10n);
  }
}

/// Picks from the catalog, its groups and subscriptions opening in place.
class _ServerWell extends ConsumerWidget {
  const _ServerWell({
    required this.server,
    required this.choosable,
    required this.onChanged,
  });

  final Server server;
  final bool choosable;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppStageWell(
      leading: ChosenIconView(icon: server.icon, size: AppIconSize.md),
      title: server.name,
      detail: l10n.shareServer,
      titlePrivacy: ref.serverNamePrivacyOf(server),
      onTap: choosable ? () => unawaited(_pick(context)) : null,
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await pickServer(
      context,
      title: AppLocalizations.of(context).shareServer,
      selectedId: server.id,
    );
    if (picked != null) onChanged(picked);
  }
}

/// A Google folder and a bucket are lost to a receiver in different ways, and
/// a share of several servers may hold both.
String _xdriveWarning(AppLocalizations l10n, List<ContainerConfig> containers) {
  final grants = containers.map(offeredXdriveGrant).nonNulls;
  return [
    if (grants.any((grant) => grant is XrayGoogleDriveGrant))
      l10n.shareIncludeXdriveMessage,
    if (grants.any((grant) => grant is XrayS3Grant))
      l10n.shareIncludeXdriveS3Message,
  ].join(' ');
}
