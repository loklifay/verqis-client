import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ip/ssh_address.dart';
import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/ip/local_networks.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/message_kind.dart';
import '../../data/ssh/known_hosts.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_glyph_button.dart';
import 'expired_password_sheet.dart';
import 'passphrase_dialog.dart';
import 'setup_providers.dart';
import 'ssh_credentials_fields.dart';
import 'ssh_jump_host_fields.dart';
import '../networks/local_network_access.dart';
import '../traffic/strict_kill_switch_banner.dart';

/// One field for the secret: a password and a key are told apart by the text.
class SetupCredentialsScreen extends ConsumerStatefulWidget {
  const SetupCredentialsScreen({super.key});

  @override
  ConsumerState<SetupCredentialsScreen> createState() =>
      _SetupCredentialsScreenState();
}

class _SetupCredentialsScreenState
    extends ConsumerState<SetupCredentialsScreen> {
  final TextEditingController _host = TextEditingController();
  final TextEditingController _port = TextEditingController(text: '22');
  final TextEditingController _user = TextEditingController(text: 'root');
  final TextEditingController _secret = TextEditingController();
  final JumpHostControllers _jump = JumpHostControllers();

  bool _checking = false;
  bool _throughJumpHost = false;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    final jumpHost = ref.read(setupControllerProvider).jumpHost;
    _throughJumpHost = jumpHost != null;
    _jump.fill(jumpHost);
  }

  @override
  void dispose() {
    _host.dispose();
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
    final failure = _failure;
    final draft = ref.watch(setupControllerProvider);
    final exists = ref.watch(serverAlreadyExistsProvider(draft.hostName));

    return AppScreen(
      title: l10n.screenSetupCredentials,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StrictKillSwitchBanner(),
          AppSection(
            label: l10n.setupCredentialsLogin,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppCard(
                  child: SshCredentialsFields(
                    host: _host,
                    port: _port,
                    user: _user,
                    secret: _secret,
                    autofocus: true,
                    onChanged: _update,
                  ),
                ),
                SizedBox(height: spacing.md),
                AppCard(
                  padding: EdgeInsets.zero,
                  child: SshJumpHostFields(
                    controllers: _jump,
                    enabled: _throughJumpHost,
                    onEnabledChanged: _toggleJumpHost,
                    onChanged: _update,
                  ),
                ),
              ],
            ),
          ),
          if (exists) ...[
            SizedBox(height: spacing.lg),
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.setupCredentialsExists,
            ),
          ],
          if (isLanHost(draft.hostName))
            LocalNetworkAccessBanner(
              message: l10n.localNetworkServerDenied,
              padding: EdgeInsets.only(top: spacing.lg),
            ),
          if (failure != null) ...[
            SizedBox(height: spacing.lg),
            if (ref.watch(setupControllerProvider).hostKeySighting
                case final sighting?
                when failure ==
                    const SshFailure(SshFailureReason.hostKeyUnconfirmed))
              _NewHostKey(
                sighting: sighting,
                onTrust: _checking ? null : _trustHostKey,
              )
            // Trusting a new host key is not taken back by anything on screen.
            else if (failure ==
                const SshFailure(SshFailureReason.hostKeyRejected))
              AppBanner(
                kind: AppMessageKind.warning,
                title: l10n.setupHostKeyTitle,
                message: l10n.setupHostKeyMessage,
                hold: AppHoldButton(
                  label: l10n.setupHostKeyForget,
                  icon: AppIcons.delete,
                  confirmTitle: l10n.setupHostKeyTitle,
                  confirmMessage: l10n.setupHostKeyMessage,
                  onConfirmed: _forgetHostKey,
                ),
              )
            else if (PasswordHolder.of(failure) case final holder?)
              ExpiredPasswordBanner(
                holder: holder,
                onChange: _checking ? null : () => _changePassword(holder),
              )
            else
              AppBanner(
                kind: AppMessageKind.error,
                message: failure.localized(l10n),
              ),
          ],
          SizedBox(height: spacing.xl),
          AppButton(
            label: l10n.setupCredentialsCheck,
            expand: true,
            loading: _checking,
            onPressed: _checking ? null : _check,
          ),
        ],
      ),
    );
  }

  /// Every keystroke reaches the draft, so the duplicate warning shows while
  /// the address is typed.
  void _update() {
    final controller = ref.read(setupControllerProvider.notifier);
    final address = parseSshAddress(_host.text);
    controller.updateAccess(
      hostName: address.host,
      port: address.port ?? int.tryParse(_port.text.trim()) ?? 22,
      userName: _user.text.trim(),
      secret: _secret.text.trim(),
    );
    controller.updateJumpHost(_throughJumpHost ? _jump.value : null);
    if (_failure != null) setState(() => _failure = null);
  }

  void _toggleJumpHost(bool wanted) {
    setState(() => _throughJumpHost = wanted);
    _update();
  }

  Future<void> _check() async {
    final router = GoRouter.of(context);
    final controller = ref.read(setupControllerProvider.notifier);

    final passphrases = await askKeyPassphrases(
      context,
      ref.read(setupControllerProvider).credentials,
    );
    if (passphrases == null || !mounted) return;

    setState(() => _checking = true);
    final result = switch (await controller.openKeys(passphrases)) {
      Failure(:final failure) => Result<bool>.failure(failure),
      Success(value: final opened) => await _checkOpened(controller, opened),
    };
    if (!mounted) return;
    setState(() => _checking = false);

    switch (result) {
      case Success(value: true):
        await router.push(AppRoutes.setupAdding);
      case Success(value: false):
        await router.push(AppRoutes.setupProtocols);
      case Failure(:final failure):
        setState(() => _failure = failure);
    }
  }

  /// The fields show the opened keys, or a closed one would be copied back.
  Future<Result<bool>> _checkOpened(
    SetupController controller,
    ServerCredentials opened,
  ) {
    _secret.text = opened.secretData;
    _jump.fill(opened.jumpHost);
    return controller.checkAccess();
  }

  /// The wizard carries on with the new password once the server took it.
  Future<void> _changePassword(PasswordHolder holder) async {
    final draft = ref.read(setupControllerProvider);
    final controller = ref.read(setupControllerProvider.notifier);
    final changed = await showExpiredPasswordSheet(
      context,
      asksCurrent: asksCurrentPassword(
        holder.account(draft.hostName, draft.credentials).credentials,
      ),
      change: (newPassword, currentPassword) => controller
          .changeExpiredPassword(newPassword, currentPassword, holder: holder),
    );
    if (changed == null || !mounted) return;
    _secret.text = changed.secretData;
    _jump.fill(changed.jumpHost);
    setState(() => _failure = null);
    await _check();
  }

  void _forgetHostKey() => unawaited(_forgetHostKeyNow());

  void _trustHostKey() => unawaited(_trustHostKeyNow());

  Future<void> _trustHostKeyNow() async {
    try {
      await ref.read(setupControllerProvider.notifier).trustHostKey();
    } on AppFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
      return;
    }
    if (!mounted) return;
    setState(() => _failure = null);
    await _check();
  }

  Future<void> _forgetHostKeyNow() async {
    await ref.read(setupControllerProvider.notifier).forgetHostKey();
    if (!mounted) return;
    setState(() => _failure = null);
  }
}

/// The key of a machine never seen before, trusted only by a hold: grouped by
/// four so it can be read aloud against the server's own.
class _NewHostKey extends StatelessWidget {
  const _NewHostKey({required this.sighting, required this.onTrust});

  final HostKeySighting sighting;
  final VoidCallback? onTrust;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.setupHostKeyNewTitle,
            style: typography.label.copyWith(color: colors.textPrimary),
          ),
          SizedBox(height: spacing.xs),
          Text(
            l10n.setupHostKeyNewType(_hostKeyTypeName(sighting.type)),
            style: typography.label.copyWith(color: colors.textMuted),
          ),
          SizedBox(height: spacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  _groupedFingerprint(sighting.fingerprint),
                  style: typography.mono.copyWith(
                    color: colors.textPrimary,
                    height: 1.6,
                  ),
                ),
              ),
              Consumer(
                builder: (context, ref, _) => AppGlyphButton(
                  icon: AppIcons.copy,
                  color: colors.textSecondary,
                  tooltip: l10n.commonCopy,
                  onPressed: () =>
                      unawaited(copyText(ref, l10n, sighting.fingerprint)),
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.md),
          AppHoldButton(
            label: l10n.setupHostKeyNewTrust,
            icon: AppIcons.check,
            confirmTitle: l10n.setupHostKeyNewTitle,
            confirmMessage: l10n.setupHostKeyNewMessage,
            onConfirmed: onTrust,
          ),
        ],
      ),
    );
  }
}

/// `ED25519`, `ECDSA P-256`, `RSA`: how the server's own tools name the type.
String _hostKeyTypeName(String type) => switch (type) {
  'ssh-ed25519' => 'ED25519',
  'ssh-rsa' => 'RSA',
  'ecdsa-sha2-nistp256' => 'ECDSA P-256',
  'ecdsa-sha2-nistp384' => 'ECDSA P-384',
  'ecdsa-sha2-nistp521' => 'ECDSA P-521',
  _ => type,
};

/// The base64 of `SHA256:` in fours, the prefix said by the line above it.
String _groupedFingerprint(String fingerprint) {
  final digest = fingerprint.startsWith('SHA256:')
      ? fingerprint.substring('SHA256:'.length)
      : fingerprint;
  return [
    for (var at = 0; at < digest.length; at += 4)
      digest.substring(at, at + 4 > digest.length ? digest.length : at + 4),
  ].join(' ');
}
