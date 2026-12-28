import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/ip/local_networks.dart';
import '../../core/result.dart';
import '../../data/backup/webdav_account.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../networks/local_network_access.dart';
import 'webdav_providers.dart';

class WebDavScreen extends ConsumerStatefulWidget {
  const WebDavScreen({super.key});

  @override
  ConsumerState<WebDavScreen> createState() => _WebDavScreenState();
}

/// A certificate the system does not vouch for, waiting to be trusted for
/// [candidate].
typedef _Untrusted = ({
  WebDavAccount candidate,
  String certificate,
  bool changed,
});

class _WebDavScreenState extends ConsumerState<WebDavScreen> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _seeded = false;
  bool _busy = false;
  bool _forgetting = false;
  String? _addressError;
  _Untrusted? _untrusted;

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final loaded = ref.watch(webDavAccountControllerProvider);
    if (loaded.isLoading) {
      return AppScreen(
        title: l10n.screenWebDav,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final account = loaded.value;
    if (!_seeded) {
      _seeded = true;
      _address.text = account?.folder.toString() ?? '';
      _user.text = account?.user ?? '';
      _password.text = account?.password ?? '';
    }
    final untrusted = _untrusted;

    return AppScreen(
      title: l10n.screenWebDav,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSection(
            label: l10n.webDavAccountSection,
            footnote: AppHint(
              title: l10n.webDavMessage,
              text: l10n.webDavCertificateHint,
            ),
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppTextField(
                    controller: _address,
                    header: l10n.webDavAddress,
                    hint:
                        'https://cloud.example.com/remote.php/dav/files/user/',
                    helper: l10n.webDavAddressHelper,
                    errorText: _addressError,
                    keyboardType: TextInputType.url,
                    monospace: true,
                    privacy: PrivacyCategory.addresses,
                    enabled: !_busy,
                  ),
                  ValueListenableBuilder(
                    valueListenable: _address,
                    builder: (context, typed, _) =>
                        isLanHost(parseWebDavFolder(typed.text)?.host ?? '')
                        ? LocalNetworkAccessBanner(
                            message: l10n.localNetworkWebDavDenied,
                            padding: EdgeInsets.only(top: spacing.md),
                          )
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(height: spacing.md),
                  AppTextField(
                    controller: _user,
                    header: l10n.webDavUser,
                    literal: true,
                    privacy: PrivacyCategory.secrets,
                    enabled: !_busy,
                  ),
                  SizedBox(height: spacing.md),
                  AppTextField(
                    controller: _password,
                    header: l10n.webDavPassword,
                    obscureText: true,
                    enabled: !_busy,
                  ),
                  if (account?.certificate case final String certificate) ...[
                    SizedBox(height: spacing.md),
                    Text(
                      l10n.webDavPinned,
                      style: context.typography.label.copyWith(
                        color: context.colors.textSecondary,
                      ),
                    ),
                    SizedBox(height: spacing.xs),
                    PrivateText(
                      readableCertificate(certificate),
                      category: PrivacyCategory.secrets,
                      style: context.typography.mono,
                    ),
                  ],
                  SizedBox(height: spacing.lg),
                  AppButton(
                    label: l10n.webDavConnect,
                    icon: AppIcons.webDav,
                    expand: true,
                    loading: _busy,
                    onPressed: _busy || untrusted != null ? null : _connect,
                  ),
                  AppReveal(
                    child: untrusted == null
                        ? null
                        : Padding(
                            padding: EdgeInsets.only(top: spacing.md),
                            child: _TrustQuestion(
                              certificate: untrusted.certificate,
                              changed: untrusted.changed,
                              onTrust: _trust,
                              onCancel: () => setState(() => _untrusted = null),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
          // The finger that held it may still be down when the account is gone.
          AppReveal(
            child: account == null
                ? null
                : Padding(
                    padding: EdgeInsets.only(top: spacing.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppHoldButton(
                          label: l10n.webDavForget,
                          icon: AppIcons.delete,
                          confirmMessage: l10n.webDavForgetMessage,
                          loading: _forgetting,
                          onConfirmed: _busy
                              ? null
                              : () => unawaited(_forget()),
                        ),
                        SizedBox(height: spacing.xs),
                        AppHint(title: l10n.webDavForgetMessage),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _connect() async {
    final l10n = AppLocalizations.of(context);
    final folder = parseWebDavFolder(_address.text);
    if (folder == null) {
      setState(() => _addressError = l10n.webDavAddressInvalid);
      return;
    }
    setState(() => _addressError = null);
    final typed = WebDavAccount(
      folder: folder,
      user: _user.text.trim(),
      password: _password.text,
    );
    final stored = ref.read(webDavAccountControllerProvider).value;
    await _check(
      stored != null && stored.sameServerAs(typed)
          ? typed.withCertificate(stored.certificate)
          : typed,
    );
  }

  void _trust() {
    final untrusted = _untrusted;
    if (untrusted == null || _busy) return;
    setState(() => _untrusted = null);
    unawaited(
      _check(untrusted.candidate.withCertificate(untrusted.certificate)),
    );
  }

  /// A certificate the system does not vouch for waits for its answer under
  /// the button, with no request in flight meanwhile.
  Future<void> _check(WebDavAccount candidate) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    try {
      switch (await ref
          .read(webDavAccountControllerProvider.notifier)
          .connect(candidate)) {
        case Success():
          toasts.success(l10n.webDavConnected);
          if (mounted) unawaited(Navigator.of(context).maybePop());
        case Failure(failure: final WebDavFailure refusal)
            when refusal.certificate.isNotEmpty:
          if (!mounted) return;
          setState(
            () => _untrusted = (
              candidate: candidate,
              certificate: refusal.certificate,
              changed: refusal.reason == WebDavFailureReason.certificateChanged,
            ),
          );
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = _forgetting = true);
    try {
      switch (await ref
          .read(webDavAccountControllerProvider.notifier)
          .forget()) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success():
          toasts.success(l10n.webDavForgotten);
          _address.clear();
          _user.clear();
          _password.clear();
          if (mounted) setState(() => _untrusted = null);
      }
    } finally {
      if (mounted) setState(() => _busy = _forgetting = false);
    }
  }
}

/// Whether to pin a certificate the system does not vouch for, by the
/// fingerprint the server itself shows.
class _TrustQuestion extends StatelessWidget {
  const _TrustQuestion({
    required this.certificate,
    required this.changed,
    required this.onTrust,
    required this.onCancel,
  });

  final String certificate;
  final bool changed;
  final VoidCallback onTrust;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(
          kind: AppMessageKind.warning,
          title: changed ? l10n.webDavTrustChangedTitle : l10n.webDavTrustTitle,
          message: l10n.webDavTrustMessage,
        ),
        SizedBox(height: spacing.md),
        PrivateText(
          readableCertificate(certificate),
          category: PrivacyCategory.secrets,
          style: context.typography.mono,
        ),
        SizedBox(height: spacing.md),
        AppEvenRow(
          children: [
            AppButton(
              label: l10n.commonCancel,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: onCancel,
            ),
            AppButton(
              label: l10n.webDavTrust,
              expand: true,
              onPressed: onTrust,
            ),
          ],
        ),
      ],
    );
  }
}
