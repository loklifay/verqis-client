import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/connection_endpoint.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/ssh/known_hosts.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/tunnel/probe_result.dart';
import '../../data/tunnel/probe_target.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../share/share_providers.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/connection_providers.dart';
import 'liveness_providers.dart';
import 'server_labels.dart';
import 'servers_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';

enum _EndpointAnswer { answered, silent, unchecked }

/// Every way in of [endpoint] asked on [moved]. Answered wins over silence: a
/// filtered entrance beside one that answers is still the server found.
Future<_EndpointAnswer> _askEndpoint(
  ProbeRunner probe,
  Server moved,
  ConnectionEndpoint endpoint,
) async {
  final results = await Future.wait([
    for (final way in endpoint.ways)
      if (probeTargetFor(
            moved,
            ConnectionVariant(
              serverId: moved.id,
              containerName: way.containerName,
              entrance: way.entrance ?? XrayEntrance.main,
            ),
          )
          case final target?)
        probe(target),
  ]);
  if (results.any((result) => result is ProbeAnswered)) {
    return _EndpointAnswer.answered;
  }
  if (results.any((result) => result is ProbeSilence)) {
    return _EndpointAnswer.silent;
  }
  return _EndpointAnswer.unchecked;
}

typedef _Typed = ({ConnectionEndpoint endpoint, bool machineMoved});

/// Kept whatever the probe says: a server switched off for the move is still
/// where its owner says it is. Nothing is asked while the tunnel is up, as the
/// probe would measure the tunnel.
Future<void> editConnectionEndpoint(
  BuildContext context,
  WidgetRef ref,
  Server server,
) async {
  final current = connectionEndpointOf(server);
  if (current == null) return;
  final l10n = AppLocalizations.of(context);
  final servers = ref.read(serversControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final probe = ref.read(probeRunnerProvider);
  final connect = ref.read(sshConnectProvider);
  final knownHosts = ref.read(knownHostsRepositoryProvider.future);
  final router = ref.read(routerProvider);
  final issued = ref.read(issuedConfigsControllerProvider.notifier);
  final stale = ref.read(staleAccessesControllerProvider.notifier);
  final tunnelDown = ref.read(connectionStateControllerProvider).isDown;

  final typed = await showAppDialog<_Typed>(
    context: context,
    builder: (context) => _EndpointDialog(server: server, current: current),
  );
  if (typed == null) return;
  final (:endpoint, :machineMoved) = typed;
  final credentials = server.credentials;
  // A machine left behind by an earlier move of the way in alone moves now.
  final movesMachine =
      machineMoved && credentials != null && endpoint.host != server.hostName;
  if (endpoint == current && !movesMachine) return;

  if (movesMachine) {
    await (await knownHosts).carry(from: server.hostName, to: endpoint.host);
  }
  final moved = withEndpoint(server, endpoint, machineMoved: movesMachine);
  final checking = tunnelDown
      ? toasts.working(l10n.serverEndpointChecking)
      : null;
  final (answer, refused) = await (
    tunnelDown
        ? _askEndpoint(probe, moved, endpoint)
        : Future.value(_EndpointAnswer.unchecked),
    tunnelDown && movesMachine
        ? _askMachine(connect, await knownHosts, endpoint.host, credentials)
        : Future<AppFailure?>.value(),
  ).wait;
  if (checking != null) toasts.dismiss(checking);
  final result = await servers.replace(moved);
  switch ((result, answer)) {
    case (Failure(:final failure), _):
      toasts.failure(failure, l10n);
    case (Success(), _EndpointAnswer.answered):
      toasts.success(l10n.serverEndpointAnswered);
    case (Success(), _EndpointAnswer.silent):
      toasts.warning(
        l10n.serverEndpointSilent,
        description: l10n.serverEndpointSilentMessage,
      );
    case (Success(), _EndpointAnswer.unchecked):
      toasts.success(
        l10n.commonSaved,
        description: tunnelDown ? null : l10n.serverEndpointUnchecked,
      );
  }
  if (result is! Success) return;
  // Silence over SSH adds nothing to a server that did not answer at all.
  if (refused != null &&
      !(answer == _EndpointAnswer.silent && _isSilence(refused))) {
    toasts.failure(refused, l10n);
  }
  if (!movesMachine) return;
  final reissued = await issued.moveHost(
    server,
    from: server.hostName,
    to: endpoint.host,
  );
  for (final access in reissued) {
    await stale.add(access);
  }
  for (final container in moved.tunnelContainers) {
    final address = OutboundAddressPatch.addressOf(
      container.settingsOfPatch(ServerPatchId.outboundAddress),
    );
    if (address == null || address == endpoint.host) continue;
    toasts.warning(
      l10n.serverEndpointOutboundPinned,
      description: l10n.serverEndpointOutboundPinnedMessage(address),
      descriptionPrivacy: PrivacyCategory.addresses,
      actionLabel: l10n.serverEndpointOutboundOpen,
      onAction: () => unawaited(
        router.push(
          '${AppRoutes.outboundAddress}?id=${moved.id}'
          '&container=${container.containerName}',
        ),
      ),
    );
  }
}

/// The machine at its new address, holding the key it had at the old one: a
/// session that opens has proven both the key and the sign-in.
Future<AppFailure?> _askMachine(
  SshConnect connect,
  KnownHostsRepository knownHosts,
  String hostName,
  ServerCredentials credentials,
) async {
  try {
    final session = await connect(
      hostName: hostName,
      credentials: credentials,
      checkHostKey: knownHosts,
    );
    await session.close();
    return null;
  } on AppFailure catch (failure) {
    return failure;
  }
}

bool _isSilence(AppFailure failure) =>
    failure is SshFailure &&
    (failure.reason == SshFailureReason.timeout ||
        failure.reason == SshFailureReason.unreachable);

/// Owns its controllers, as the text dialog does: the exit animation still
/// builds the fields after `showDialog` returns.
class _EndpointDialog extends StatefulWidget {
  const _EndpointDialog({required this.server, required this.current});

  final Server server;
  final ConnectionEndpoint current;

  @override
  State<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends State<_EndpointDialog> {
  late final TextEditingController _host = TextEditingController(
    text: widget.current.host,
  );
  late final List<TextEditingController> _ports = [
    for (final way in widget.current.ways)
      TextEditingController(text: '${way.port}'),
  ];

  bool _tried = false;
  bool _machineMoved = true;

  @override
  void dispose() {
    _host.dispose();
    for (final port in _ports) {
      port.dispose();
    }
    super.dispose();
  }

  static int? _portOf(String text) => switch (int.tryParse(text.trim())) {
    final port? when port >= 1 && port <= 65535 => port,
    _ => null,
  };

  void _submit() {
    final host = normalizePublicHost(_host.text);
    final ports = [for (final port in _ports) _portOf(port.text)];
    if (host == null || ports.contains(null)) {
      setState(() => _tried = true);
      return;
    }
    Navigator.of(context).pop((
      endpoint: ConnectionEndpoint(
        host: host,
        ways: [
          for (final (index, way) in widget.current.ways.indexed)
            way.withPort(ports[index] ?? way.port),
        ],
      ),
      machineMoved: _machineMoved,
    ));
  }

  String _labelOf(EndpointWay way, AppLocalizations l10n) {
    final container = widget.server.tunnelContainerNamed(way.containerName);
    final label = container == null
        ? way.containerName
        : entranceLabel(widget.server, container, l10n);
    final entrance = way.entrance;
    final entrances = widget.current.ways
        .where((other) => other.containerName == way.containerName)
        .length;
    return entrance == null || entrances < 2
        ? label
        : '$label · ${entranceName(entrance, l10n)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final ways = widget.current.ways;

    return AppDialog(
      icon: AppIcons.serverAddress,
      title: l10n.serverEndpointTitle,
      message: l10n.serverEndpointMessage,
      // The dialog's own column does not scroll, and the keyboard takes half.
      content: Flexible(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppTextField(
                controller: _host,
                header: l10n.serverDetailsHost,
                hint: l10n.serverPublicHostHint,
                errorText: _tried && normalizePublicHost(_host.text) == null
                    ? l10n.serverPublicHostInvalid
                    : null,
                privacy: PrivacyCategory.addresses,
                monospace: true,
                autofocus: true,
                textInputAction: ways.isEmpty
                    ? TextInputAction.done
                    : TextInputAction.next,
                onSubmitted: ways.isEmpty ? (_) => _submit() : null,
              ),
              for (final (index, way) in ways.indexed) ...[
                SizedBox(height: spacing.sm),
                AppTextField(
                  controller: _ports[index],
                  header: _labelOf(way, l10n),
                  errorText: _tried && _portOf(_ports[index].text) == null
                      ? l10n.setupSettingsPortInvalid
                      : null,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  monospace: true,
                  textInputAction: index == ways.length - 1
                      ? TextInputAction.done
                      : TextInputAction.next,
                  onSubmitted: index == ways.length - 1
                      ? (_) => _submit()
                      : null,
                ),
              ],
              if (widget.server.credentials != null) ...[
                SizedBox(height: spacing.sm),
                AppSwitchTile(
                  title: l10n.serverEndpointMachineMoved,
                  subtitle: _machineMoved
                      ? l10n.serverEndpointMachineMovedNote
                      : l10n.serverEndpointSshNote,
                  value: _machineMoved,
                  flush: true,
                  onChanged: (value) => setState(() => _machineMoved = value),
                ),
              ],
            ],
          ),
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonApply, onPressed: _submit),
      ],
    );
  }
}
