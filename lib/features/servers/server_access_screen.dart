import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/ssh/access_key.dart';
import '../../data/ssh/closed_keys.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/privacy_providers.dart';
import '../setup/expired_password_sheet.dart';
import '../setup/passphrase_dialog.dart';
import '../setup/ssh_credentials_fields.dart';
import '../setup/ssh_jump_host_fields.dart';
import 'missing_server_screen.dart';
import 'server_labels.dart';
import 'server_access_key_providers.dart';
import 'ssh_password_login_providers.dart';
import 'ssh_port_providers.dart';
import 'servers_providers.dart';

/// No address field: moving a server to another machine is a separate job.
class ServerAccessScreen extends ConsumerStatefulWidget {
  const ServerAccessScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<ServerAccessScreen> createState() => _ServerAccessScreenState();
}

class _ServerAccessScreenState extends ConsumerState<ServerAccessScreen> {
  final TextEditingController _port = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _secret = TextEditingController();
  final JumpHostControllers _jump = JumpHostControllers();

  bool _seeded = false;
  bool _checking = false;
  bool _opening = false;
  bool _keyWorking = false;
  bool _throughJumpHost = false;
  AppFailure? _failure;

  /// Null while nobody has asked. Empty is a different answer.
  List<String>? _found;

  @override
  void dispose() {
    _port.dispose();
    _user.dispose();
    _secret.dispose();
    _jump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);

    if (server?.credentials == null) {
      return MissingServerScreen(
        title: l10n.screenServerAccess,
        icon: AppIcons.settings,
      );
    }
    _seed(server!.credentials!);
    final failure = _failure;
    final busy = _checking || _opening || _keyWorking;

    return AppScreen(
      title: l10n.screenServerAccess,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          _AccessKeyStage(
            state: accessKeyStateOf(server),
            fingerprint: server.accessKey == null
                ? null
                : sshKeyFingerprint(server.accessKey!),
            canIssue: canIssueAccessKey(server),
            busy: busy,
            working: _keyWorking,
            asked: _found != null,
            stray: _strayOf(server),
            onIssue: () => _issueKey(server),
            onRevoke: () => _revokeKey(server),
            onInspect: () => _inspect(server),
            onRemoveStray: () => _removeStray(server),
            passwordLogin: _PasswordLogin(server: server, busy: busy),
          ),
          AppSection(
            label: l10n.serverAccessAccount,
            footnote: AppHint(title: l10n.serverAccessCheckedFirst),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppCard(
                  child: SshCredentialsFields(
                    port: _port,
                    user: _user,
                    secret: _secret,
                    stored: true,
                    onChanged: _clearFailure,
                  ),
                ),
                SizedBox(height: spacing.md),
                AppCard(
                  padding: EdgeInsets.zero,
                  child: SshJumpHostFields(
                    controllers: _jump,
                    enabled: _throughJumpHost,
                    stored: true,
                    onEnabledChanged: (wanted) {
                      setState(() => _throughJumpHost = wanted);
                      _clearFailure();
                    },
                    onChanged: _clearFailure,
                  ),
                ),
                if (failure != null) ...[
                  SizedBox(height: spacing.md),
                  if (failure ==
                      const SshFailure(SshFailureReason.hostKeyRejected))
                    AppBanner(
                      kind: AppMessageKind.warning,
                      title: l10n.setupHostKeyTitle,
                      message: l10n.setupHostKeyMessage,
                      action: AppButton(
                        label: l10n.setupHostKeyForget,
                        variant: AppButtonVariant.text,
                        onPressed: () => _forgetHostKey(server.hostName),
                      ),
                    )
                  else if (PasswordHolder.of(failure) case final holder?)
                    ExpiredPasswordBanner(
                      holder: holder,
                      onChange: busy
                          ? null
                          : () => _changePassword(server, holder),
                    )
                  else
                    AppBanner(
                      kind: AppMessageKind.error,
                      message: failure.localized(l10n),
                    ),
                ],
                SizedBox(height: spacing.md),
                AppButton(
                  label: l10n.serverAccessSave,
                  expand: true,
                  loading: _checking || _opening,
                  onPressed: busy ? null : () => _save(server),
                ),
              ],
            ),
          ),
          _SshPortSection(server: server, busy: busy, onMoved: _refill),
        ],
      ),
    );
  }

  /// Once: watching would overwrite typing whenever the server list is written.
  void _seed(ServerCredentials credentials) {
    if (_seeded) return;
    _seeded = true;
    _refill(credentials);
  }

  /// Otherwise the next save would write the old password back over the key.
  void _refill(ServerCredentials credentials) {
    _port.text = '${credentials.port}';
    _user.text = credentials.userName;
    _secret.text = credentials.secretData;
    _throughJumpHost = credentials.jumpHost != null;
    _jump.fill(credentials.jumpHost);
  }

  ServerCredentials get _typed => ServerCredentials(
    userName: _user.text.trim(),
    secretData: _secret.text.trim(),
    port: int.tryParse(_port.text.trim()) ?? 22,
    jumpHost: _throughJumpHost ? _jump.value : null,
  );

  List<String> _strayOf(Server server) => [
    for (final line in _found ?? const <String>[])
      if (line != server.accessKey) line,
  ];

  void _clearFailure() {
    if (_failure != null) setState(() => _failure = null);
  }

  /// Nothing is written until the machine has accepted the credentials.
  Future<void> _save(Server server) async {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final servers = ref.read(serversControllerProvider.notifier);

    final credentials = await _openTyped();
    if (credentials == null || !mounted) return;

    setState(() => _checking = true);
    final checked = await verifyServerAccess(
      connect: ref.read(sshConnectProvider),
      checkHostKey: await ref.read(knownHostsRepositoryProvider.future),
      hostName: server.hostName,
      credentials: credentials,
      inspect: (session) => session.hostSystem(),
    );
    if (!mounted) return;
    setState(() => _checking = false);

    switch (checked) {
      case Failure(:final failure):
        setState(() => _failure = failure);
      case Success():
        await servers.replace(server.copyWith(credentials: credentials));
        toasts.success(l10n.serverAccessSaved);
        if (router.canPop()) router.pop();
    }
  }

  /// The new password is stored before the check: the old one no longer opens
  /// the machine, whatever the check says.
  Future<void> _changePassword(Server server, PasswordHolder holder) async {
    final servers = ref.read(serversControllerProvider.notifier);
    final credentials = await _openTyped();
    if (credentials == null || !mounted) return;
    final knownHosts = await ref.read(knownHostsRepositoryProvider.future);
    if (!mounted) return;
    final change = ref.read(sshChangePasswordProvider);
    final changed = await showExpiredPasswordSheet(
      context,
      asksCurrent: asksCurrentPassword(
        holder.account(server.hostName, credentials).credentials,
      ),
      // Stored here: the sheet can be closed while the server takes it.
      change: (newPassword, currentPassword) async {
        final changed = await changeServerPassword(
          change: change,
          knownHosts: knownHosts,
          hostName: server.hostName,
          credentials: credentials,
          newPassword: newPassword,
          currentPassword: currentPassword,
          holder: holder,
        );
        if (changed case Success(:final value)) {
          await servers.replace(server.copyWith(credentials: value));
        }
        return changed;
      },
    );
    if (changed == null || !mounted) return;
    _refill(changed);
    setState(() => _failure = null);
    await _save(server.copyWith(credentials: changed));
  }

  /// Null when a passphrase was dismissed or a key would not open.
  Future<ServerCredentials?> _openTyped() async {
    final typed = _typed;
    final passphrases = await askKeyPassphrases(context, typed);
    if (passphrases == null || !mounted) return null;

    setState(() {
      _opening = true;
      _failure = null;
    });
    try {
      return await openCredentials(typed, passphrases);
    } on AppFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
      return null;
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  /// Afterwards the password is no longer kept anywhere.
  Future<void> _issueKey(Server server) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final credentials = await _openTyped();
    if (credentials == null || !mounted) return;
    final result = await _runKeyAction(
      (controller) => controller.issue(server, credentials: credentials),
    );
    if (result == null || !mounted) return;
    switch (result) {
      case Success():
        toasts.success(l10n.serverAccessKeyIssuedToast);
      case Failure(:final failure):
        setState(() => _failure = failure);
    }
  }

  /// The password is asked first: once the line is gone it is the only way in.
  Future<void> _revokeKey(Server server) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);

    final password = await showTextDialog(
      context,
      title: l10n.serverAccessKeyRevokeTitle,
      header: l10n.serverAccessKeyRevokePassword,
      obscureText: true,
      trim: false,
    );
    if (password == null || password.isEmpty || !mounted) return;

    final result = await _runKeyAction(
      (controller) => controller.revoke(server, password: password),
    );
    if (result == null || !mounted) return;
    switch (result) {
      case Success():
        toasts.success(l10n.serverAccessKeyRevokedToast);
      case Failure(:final failure):
        setState(() => _failure = failure);
    }
  }

  Future<void> _inspect(Server server) async {
    final credentials = await _openTyped();
    if (credentials == null || !mounted) return;
    final controller = ref.read(serverAccessKeyControllerProvider.notifier);
    setState(() {
      _keyWorking = true;
      _failure = null;
      _found = null;
    });
    final result = await controller.inspect(server, credentials: credentials);
    if (!mounted) return;
    setState(() {
      _keyWorking = false;
      switch (result) {
        case Success(:final value):
          _found = value;
        case Failure(:final failure):
          _failure = failure;
      }
    });
  }

  Future<void> _removeStray(Server server) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final stray = _strayOf(server);
    final credentials = await _openTyped();
    if (credentials == null || !mounted) return;
    final result = await _runKeyAction(
      (controller) => controller.removeStray(
        server,
        credentials: credentials,
        lines: stray,
      ),
    );
    if (result == null || !mounted) return;
    switch (result) {
      case Success():
        setState(() => _found = null);
        toasts.success(l10n.serverAccessKeyStrayRemoved);
      case Failure(:final failure):
        setState(() => _failure = failure);
    }
  }

  Future<Result<void>?> _runKeyAction(
    Future<Result<void>> Function(ServerAccessKeyController controller) action,
  ) async {
    final controller = ref.read(serverAccessKeyControllerProvider.notifier);
    setState(() {
      _keyWorking = true;
      _failure = null;
      _found = null;
    });
    final result = await action(controller);
    if (!mounted) return null;
    final stored = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId)
        ?.credentials;
    setState(() {
      _keyWorking = false;
      if (stored != null) _refill(stored);
    });
    return result;
  }

  Future<void> _forgetHostKey(String hostName) async {
    final knownHosts = await ref.read(knownHostsRepositoryProvider.future);
    await knownHosts.forget(hostName);
    if (!mounted) return;
    setState(() => _failure = null);
  }
}

/// A pasted key is not ours and must not be offered for removal.
class _AccessKeyStage extends ConsumerWidget {
  const _AccessKeyStage({
    required this.state,
    required this.fingerprint,
    required this.canIssue,
    required this.busy,
    required this.working,
    required this.asked,
    required this.stray,
    required this.onIssue,
    required this.onRevoke,
    required this.onInspect,
    required this.onRemoveStray,
    required this.passwordLogin,
  });

  final ServerAccessKeyState state;

  /// What `ssh-keygen -lf` prints for our line, null when there is none.
  final String? fingerprint;

  final bool canIssue;
  final bool busy;

  /// A key action of this stage is under way, rather than a save below.
  final bool working;

  final bool asked;

  final List<String> stray;
  final VoidCallback onIssue;
  final VoidCallback onRevoke;
  final VoidCallback onInspect;
  final VoidCallback onRemoveStray;
  final Widget passwordLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final issued = state == ServerAccessKeyState.issued;
    final print = fingerprint;
    // Any of them may be the way in of another device of the same person.
    final strayMessage = l10n.serverAccessKeyStrayMessage(
      {for (final line in stray) accessKeyDevice(line)}.join(', '),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStage(
          title: l10n.serverAccessKeySection,
          status: accessStateLabel(state, l10n),
          tone: issued ? AppStatusTone.good : AppStatusTone.neutral,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (print != null) ...[
                AppStageWell(
                  title: print,
                  detail: l10n.serverAccessKeyFingerprint,
                  monospace: true,
                  titlePrivacy: PrivacyCategory.secrets,
                  onTap: () => unawaited(copyText(ref, l10n, print)),
                  action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
                ),
                SizedBox(height: spacing.md),
              ],
              passwordLogin,
              SizedBox(height: spacing.md),
              if (stray.isNotEmpty) ...[
                AppBanner(
                  kind: AppMessageKind.warning,
                  title: l10n.serverAccessKeyStrayTitle,
                  message: strayMessage,
                  hold: AppHoldButton(
                    label: l10n.serverAccessKeyStrayRemove,
                    icon: AppIcons.delete,
                    confirmTitle: l10n.serverAccessKeyStrayTitle,
                    confirmMessage: strayMessage,
                    onConfirmed: busy ? null : onRemoveStray,
                  ),
                ),
                SizedBox(height: spacing.md),
              ] else if (asked) ...[
                AppStatusLine(text: l10n.serverAccessKeyNoStray),
                SizedBox(height: spacing.md),
              ],
              if (canIssue) ...[
                AppButton(
                  label: issued
                      ? l10n.serverAccessKeyReissue
                      : l10n.serverAccessKeyIssue,
                  icon: AppIcons.textKey,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  loading: working,
                  onPressed: busy ? null : onIssue,
                ),
                SizedBox(height: spacing.sm),
                AppButton(
                  label: l10n.serverAccessKeyInspect,
                  icon: AppIcons.search,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  onPressed: busy ? null : onInspect,
                ),
                if (issued) ...[
                  SizedBox(height: spacing.md),
                  AppHoldButton(
                    label: l10n.serverAccessKeyRevoke,
                    icon: AppIcons.delete,
                    confirmMessage: l10n.serverAccessKeyRevokeMessage,
                    onConfirmed: busy ? null : onRevoke,
                  ),
                  SizedBox(height: spacing.xs),
                  AppHint(title: l10n.serverAccessKeyRevokeMessage),
                ],
              ],
            ],
          ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(
          title: switch (state) {
            ServerAccessKeyState.issued => l10n.serverAccessKeyIssued,
            ServerAccessKeyState.pasted => l10n.serverAccessKeyForeign,
            ServerAccessKeyState.password => l10n.serverAccessKeyPassword,
          },
        ),
      ],
    );
  }
}

/// Asks the machine whether sshd takes a password, and turns it off where the
/// app itself gets in by key.
class _PasswordLogin extends ConsumerWidget {
  const _PasswordLogin({required this.server, required this.busy});

  final Server server;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final login = ref.watch(sshPasswordLoginProvider(server.id));
    final switching = ref.watch(sshPasswordLoginControllerProvider).isLoading;

    final hint = switch (login) {
      AsyncData(value: SshPasswordLogin.needsKey) =>
        l10n.sshPasswordLoginNeedsKey,
      AsyncData(value: SshPasswordLogin.unsupported) =>
        l10n.sshPasswordLoginUnsupported,
      AsyncError(:final AppFailure error) => error.localized(l10n),
      _ => l10n.sshPasswordLoginNote,
    };
    final value = switch (login) {
      AsyncData(value: SshPasswordLogin.off) => false,
      _ => true,
    };
    final settable = switch (login) {
      AsyncData(value: SshPasswordLogin.on || SshPasswordLogin.off) => true,
      _ => false,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSwitchTile(
          flush: true,
          title: l10n.sshPasswordLoginTitle,
          subtitle: switch (login) {
            AsyncData(value: SshPasswordLogin.off) => l10n.sshPasswordLoginOff,
            AsyncData(value: SshPasswordLogin.on) => l10n.sshPasswordLoginOn,
            _ => null,
          },
          value: value,
          onChanged: !settable || busy || switching
              ? null
              : (enabled) => unawaited(_set(context, ref, enabled: enabled)),
        ),
        SizedBox(height: spacing.xs),
        AppHint(title: hint),
      ],
    );
  }

  Future<void> _set(
    BuildContext context,
    WidgetRef ref, {
    required bool enabled,
  }) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(sshPasswordLoginControllerProvider.notifier)
        .set(server, enabled: enabled);
    switch (result) {
      case Success():
        toasts.success(
          enabled
              ? l10n.sshPasswordLoginOnToast
              : l10n.sshPasswordLoginOffToast,
        );
      case Failure(:final failure):
        toasts.error(failure.localized(l10n));
    }
  }
}

/// Moves the port `sshd` answers on, unlike the field above, which only says
/// which port is dialled.
class _SshPortSection extends ConsumerStatefulWidget {
  const _SshPortSection({
    required this.server,
    required this.busy,
    required this.onMoved,
  });

  final Server server;
  final bool busy;

  /// Otherwise the next save would write the old port back.
  final void Function(ServerCredentials credentials) onMoved;

  @override
  ConsumerState<_SshPortSection> createState() => _SshPortSectionState();
}

class _SshPortSectionState extends ConsumerState<_SshPortSection> {
  final TextEditingController _port = TextEditingController();
  bool _seeded = false;
  String? _error;

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final credentials = widget.server.credentials;
    if (credentials == null) return const SizedBox.shrink();
    if (!_seeded) {
      _seeded = true;
      _port.text = '${credentials.port}';
    }

    final moving = ref.watch(sshPortControllerProvider).isLoading;

    return AppSection(
      label: l10n.sshPortTitle,
      footnote: AppHint(
        title: l10n.sshPortMessage,
        text: l10n.sshPortSocketNote,
      ),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTextField(
              controller: _port,
              header: l10n.setupCredentialsPort,
              keyboardType: TextInputType.number,
              errorText: _error,
              enabled: !widget.busy && !moving,
              privacy: PrivacyCategory.addresses,
              onChanged: (_) => setState(() => _error = null),
            ),
            SizedBox(height: spacing.md),
            AppButton(
              label: l10n.sshPortApply,
              variant: AppButtonVariant.tonal,
              expand: true,
              loading: moving,
              onPressed: widget.busy || moving ? null : _move,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _move() async {
    final l10n = AppLocalizations.of(context);
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (port < 1 || port > 65535) {
      setState(() => _error = l10n.sshPortInvalid);
      return;
    }

    final result = await ref
        .read(sshPortControllerProvider.notifier)
        .move(widget.server, port: port);
    if (!mounted) return;

    switch (result) {
      case Success(:final value):
        final moved = value == SshPortOutcome.moved;
        if (moved) {
          final updated = ref
              .read(serversControllerProvider)
              .value
              ?.servers
              .withId(widget.server.id)
              ?.credentials;
          if (updated != null) widget.onMoved(updated);
        } else {
          _port.text = '${widget.server.credentials?.port ?? 22}';
        }
        final toasts = ref.read(toastQueueProvider.notifier);
        if (moved) {
          toasts.success(l10n.sshPortChanged);
        } else {
          toasts.warning(l10n.sshPortReverted);
        }
      case Failure(:final failure):
        setState(
          () => _error =
              failure == const ServerFailure(ServerFailureReason.portInUse)
              ? l10n.sshPortBusy
              : failure.localized(l10n),
        );
    }
  }
}
