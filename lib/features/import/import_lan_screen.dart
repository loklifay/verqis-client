import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../app/router.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/qr_codes_view.dart';
import '../home/connection_fallback_providers.dart';
import '../networks/local_network_access.dart';
import '../settings/privacy_providers.dart';
import 'lan_import_providers.dart';
import 'lan_page.dart';

class ImportLanScreen extends ConsumerStatefulWidget {
  const ImportLanScreen({super.key});

  @override
  ConsumerState<ImportLanScreen> createState() => _ImportLanScreenState();
}

class _ImportLanScreenState extends ConsumerState<ImportLanScreen> {
  @override
  void initState() {
    super.initState();
    // The provider cannot change while the tree watching it is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open();
    });
  }

  void _open() => unawaited(
    ref
        .read(lanImportControllerProvider.notifier)
        .open(
          LanPageContent(
            l10n: AppLocalizations.of(context),
            language: Localizations.localeOf(context).toLanguageTag(),
            rightToLeft: Directionality.of(context) == TextDirection.rtl,
            light: ref.read(themePaletteProvider(Brightness.light)),
            dark: ref.read(themePaletteProvider(Brightness.dark)),
            mode: ref.read(themeModeControllerProvider),
          ),
        ),
  );

  Future<void> _preview(LanImportReceived received) async {
    await context.push(AppRoutes.importPreview, extra: received.config);
    if (mounted) _open();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ref.listen(lanImportControllerProvider, (previous, next) {
      if (next is LanImportReceived) unawaited(_preview(next));
    });
    final state = ref.watch(lanImportControllerProvider);

    return AppScreen(
      title: l10n.screenImportLan,
      child: switch (state) {
        LanImportOpening() || LanImportReceived() => const AppBusy(),
        LanImportOpen() => _Open(state: state),
        LanImportNoNetwork() => _Closed(
          kind: AppMessageKind.warning,
          message: l10n.importLanNoNetwork,
          onRetry: _open,
        ),
        LanImportFailed() => _Closed(
          kind: AppMessageKind.error,
          message: l10n.importLanFailed,
          onRetry: _open,
        ),
        LanImportClosed() => _Closed(
          kind: AppMessageKind.info,
          message: l10n.importLanExpired,
          onRetry: _open,
        ),
      },
    );
  }
}

class _Open extends ConsumerWidget {
  const _Open({required this.state});

  static const double _codeSide = 280;

  final LanImportOpen state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final tunnelUp =
        ref.watch(displayedConnectionStatusProvider) ==
        ConnectionStatus.connected;
    final until = DateFormat.Hm(Localizations.localeOf(context).toString())
        .format(state.until);
    final link = state.link.toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LocalNetworkAccessBanner(
          message: l10n.localNetworkLanImportDenied,
          padding: EdgeInsets.only(bottom: spacing.lg),
        ),
        AppBanner(
          kind: AppMessageKind.important,
          message: l10n.importLanUnencrypted,
        ),
        SizedBox(height: spacing.lg),
        AppStage(
          title: l10n.importLanUntil(until),
          status: l10n.importLanWaiting,
          tone: AppStatusTone.good,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppStageWell.picture(
                picture: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: _codeSide),
                    child: QrCodesView(codes: [link]),
                  ),
                ),
              ),
              SizedBox(height: spacing.sm),
              AppStageWell(
                icon: AppIcons.site,
                title: link,
                detail: l10n.importLanBrowser,
                monospace: true,
                titlePrivacy: PrivacyCategory.addresses,
                onTap: () => unawaited(copyText(ref, l10n, link)),
                action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
              ),
              if (state.hasOtherAddress) ...[
                SizedBox(height: spacing.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AppButton(
                    label: l10n.importLanOtherAddress,
                    icon: AppIcons.refresh,
                    variant: AppButtonVariant.text,
                    onPressed: () => unawaited(
                      ref
                          .read(lanImportControllerProvider.notifier)
                          .nextAddress(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(
          title: l10n.importLanInstructions,
          text: l10n.importLanInstructionsMore,
        ),
        if (tunnelUp) AppHint(title: l10n.importLanTunnelUp),
      ],
    );
  }
}

class _Closed extends StatelessWidget {
  const _Closed({
    required this.kind,
    required this.message,
    required this.onRetry,
  });

  final AppMessageKind kind;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: kind,
      message: message,
      action: AppButton(label: l10n.importLanRestart, onPressed: onRetry),
    );
  }
}
