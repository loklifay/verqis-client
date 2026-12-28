import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/config_import.dart';
import '../../data/config/geo_codes.dart';
import '../../data/config/xray_validation.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/ssh/closed_keys.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../servers/server_labels.dart';
import '../servers/server_switch.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import 'import_preview_providers.dart';

/// Nothing is stored until confirmed: an imported config can carry an OpenVPN
/// container that runs commands on the device.
class ImportPreviewScreen extends ConsumerStatefulWidget {
  const ImportPreviewScreen({this.imported, super.key});

  final ImportedConfig? imported;

  @override
  ConsumerState<ImportPreviewScreen> createState() =>
      _ImportPreviewScreenState();
}

class _ImportPreviewScreenState extends ConsumerState<ImportPreviewScreen> {
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _jumpPassphrase = TextEditingController();

  bool _saving = false;

  /// Off by default: the entries come from whoever handed the file over.
  bool _knockAllowed = false;

  AppFailure? _keyFailure;

  @override
  void dispose() {
    _passphrase.dispose();
    _jumpPassphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final imported = widget.imported;

    return imported == null
        ? AppScreen(
            title: l10n.screenImportPreview,
            child: AppEmptyState(
              icon: AppIcons.textKey,
              title: l10n.screenImportPreview,
              message: l10n.importPreviewNothing,
            ),
          )
        : _preview(context, l10n, imported);
  }

  /// xray-core refuses a whole configuration over one missing set, and only
  /// when the tunnel is raised.
  List<String> _unknownSets(Server server) {
    final sets = ref.watch(geoSetsProvider).value;
    if (sets == null) return const <String>[];

    final asked = geoCodesInRouting(server);
    return <String>[
      for (final code in asked.countries)
        if (!sets.knowsCountry(code)) 'geoip:$code',
      for (final code in asked.categories)
        if (!sets.knowsCategory(code)) 'geosite:$code',
    ]..sort();
  }

  bool _namesSets(Server server) {
    final asked = geoCodesInRouting(server);
    return asked.countries.isNotEmpty || asked.categories.isNotEmpty;
  }

  Widget _preview(
    BuildContext context,
    AppLocalizations l10n,
    ImportedConfig imported,
  ) {
    final server = imported.server;
    final warning = imported.warning;
    final unknownSets = _unknownSets(server);
    final closed = _closedKeysOf(server);
    final passphrasesTyped =
        (!closed.server || _passphrase.text.isNotEmpty) &&
        (!closed.jumpHost || _jumpPassphrase.text.isNotEmpty);
    final refusal = carriesXrayDocument(server)
        ? ref.watch(importRefusalProvider(server))
        : const AsyncData<ConfigFailure?>(null);
    final refused = refusal.value;

    final knocks = server.knock.entries.isNotEmpty;
    final tablesMissing =
        _namesSets(server) && ref.watch(geoTablesMissingProvider);
    final stale = staleRealityFingerprintIn(server);
    final gap = SizedBox(height: context.spacing.lg);
    final (status, tone) = switch (refusal) {
      AsyncLoading() => (l10n.importPreviewChecking, AppStatusTone.neutral),
      _ when refused != null => (
        l10n.importPreviewRefusedStatus,
        AppStatusTone.danger,
      ),
      _
          when warning != null ||
              knocks ||
              tablesMissing ||
              unknownSets.isNotEmpty ||
              stale != null ||
              imported.wantsNoVerification =>
        (l10n.importPreviewAttention, AppStatusTone.warning),
      _ => (l10n.importPreviewReady, AppStatusTone.good),
    };

    return AppScreen(
      title: l10n.screenImportPreview,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStage(
            title: l10n.importPreviewStageTitle,
            status: status,
            tone: tone,
            child: _Contents(server: server),
          ),
          if (refused != null) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.error,
              message: refused.localized(l10n),
            ),
          ],
          if (warning != null) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.importOpenVpnWarningTitle,
              message: warning.dangerousLines.isEmpty
                  ? l10n.importOpenVpnWarningMessage
                  : '${l10n.importOpenVpnWarningMessage}\n\n'
                        '${l10n.importOpenVpnWarningLines}\n'
                        '${warning.dangerousLines.join('\n')}',
            ),
          ],
          if (knocks) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.importKnockTitle,
              message: l10n.importKnockMessage,
              detail: server.knock.endpoints.join('\n'),
              detailPrivacy: PrivacyCategory.addresses,
            ),
            SizedBox(height: context.spacing.sm),
            AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.importKnockAllow,
                value: _knockAllowed,
                onChanged: (value) => setState(() => _knockAllowed = value),
              ),
            ),
          ],
          if (tablesMissing) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.geoTablesTitle,
              message: l10n.importGeoTablesMissing,
            ),
          ] else if (unknownSets.isNotEmpty) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.importUnknownSetsTitle,
              message: <String>[
                l10n.importUnknownSetsMessage,
                unknownSets.join(', '),
              ].join('\n\n'),
            ),
          ],
          if (stale != null) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.importStaleFingerprintTitle,
              message: l10n.importStaleFingerprintMessage(stale),
            ),
          ],
          if (imported.wantsNoVerification) ...[
            gap,
            AppBanner(
              kind: AppMessageKind.warning,
              title: l10n.importUncheckedCertificateTitle,
              message: l10n.importUncheckedCertificateMessage,
            ),
          ],
          if (closed != noClosedKeys) ...[
            gap,
            AppSection(
              label: l10n.importPassphraseSection,
              footnote: AppHint(
                title: l10n.importPassphraseTitle,
                text: l10n.importPassphraseMessage,
              ),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (closed.server)
                      AppTextField(
                        controller: _passphrase,
                        header: l10n.setupPassphraseLabel,
                        obscureText: true,
                        enabled: !_saving,
                        errorText: closed.jumpHost
                            ? null
                            : _keyFailureText(l10n),
                        onChanged: (_) => setState(() => _keyFailure = null),
                      ),
                    if (closed.server && closed.jumpHost)
                      SizedBox(height: context.spacing.md),
                    if (closed.jumpHost)
                      AppTextField(
                        controller: _jumpPassphrase,
                        header: l10n.setupJumpHostPassphraseTitle,
                        obscureText: true,
                        enabled: !_saving,
                        errorText: _keyFailureText(l10n),
                        onChanged: (_) => setState(() => _keyFailure = null),
                      ),
                  ],
                ),
              ),
            ),
          ],
          SizedBox(height: context.spacing.xl),
          AppButton(
            label: l10n.importPreviewAdd,
            expand: true,
            loading: _saving || refusal.isLoading,
            onPressed:
                _saving ||
                    refusal.isLoading ||
                    refused != null ||
                    !passphrasesTyped
                ? null
                : () => _add(imported),
          ),
        ],
      ),
    );
  }

  String? _keyFailureText(AppLocalizations l10n) =>
      _keyFailure?.localized(l10n);

  static ClosedKeys _closedKeysOf(Server server) =>
      switch (server.credentials) {
        final credentials? => closedKeysOf(credentials),
        null => noClosedKeys,
      };

  Future<Server> _opened(Server server) async {
    final credentials = server.credentials;
    if (credentials == null) return server;
    final closed = closedKeysOf(credentials);
    return server.copyWith(
      credentials: await openCredentials(credentials, (
        server: closed.server ? _passphrase.text : null,
        jumpHost: closed.jumpHost ? _jumpPassphrase.text : null,
      )),
    );
  }

  Future<void> _add(ImportedConfig imported) async {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);

    setState(() {
      _saving = true;
      _keyFailure = null;
    });
    final Server server;
    try {
      server = await _opened(imported.server);
    } on AppFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _keyFailure = failure;
        });
      }
      return;
    }
    if (!mounted) return;
    final added = server.knock.isEmpty
        ? server
        : server.copyWith(knock: server.knock.copyWith(allowed: _knockAllowed));
    final result = await ref
        .read(serversControllerProvider.notifier)
        .add(
          added,
          activate: ref.read(connectionStateControllerProvider).isDown,
        );
    if (!mounted) return;
    setState(() => _saving = false);

    switch (result) {
      case Success():
        announceAddedServer(context, ref, added);
        router.go(AppRoutes.home);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// What the config brings, as the server list will show it.
class _Contents extends StatelessWidget {
  const _Contents({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gap = SizedBox(height: context.spacing.sm);
    final limit = server.defaultContainer?.keyLimit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppEvenRow(
          children: [
            AppStageWell(
              icon: AppIcons.server,
              title: server.name,
              detail: l10n.importPreviewName,
              titlePrivacy: serverNamePrivacy(server, group: null),
            ),
            AppStageWell(
              icon: AppIcons.site,
              title: server.hostName,
              detail: l10n.importPreviewHost,
              monospace: true,
              titlePrivacy: PrivacyCategory.addresses,
            ),
          ],
        ),
        gap,
        AppEvenRow(
          children: [
            AppStageWell(
              icon: AppIcons.protocol,
              title: protocolLabel(server.defaultContainer, l10n),
              detail: l10n.importPreviewProtocol,
            ),
            AppStageWell(
              icon: AppIcons.service,
              title: '${server.containers.length}',
              detail: l10n.importPreviewContainers,
            ),
          ],
        ),
        if (limit != null) ...[
          gap,
          AppStageWell(
            icon: AppIcons.quota,
            title: describeAccessLimit(l10n, limit),
            detail: l10n.keyLimitTitle,
          ),
        ],
      ],
    );
  }
}
