import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/subscription/import_text.dart';
import '../../data/subscription/incy_link.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../import/import_actions.dart';
import '../import/lan_import_providers.dart';
import '../servers/premium_providers.dart';
import '../../shared/share/text_handoff.dart';

class SetupSourceScreen extends ConsumerWidget {
  const SetupSourceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final device = ref.watch(deviceTraitsControllerProvider);
    final ways = <_Way>[
      (
        icon: AppIcons.install,
        title: l10n.setupSourceDeployTitle,
        detail: l10n.setupSourceDeployMessage,
        open: () => unawaited(context.push(AppRoutes.setupCredentials)),
      ),
      if (canScanQrCodes && device.hasCamera)
        (
          icon: AppIcons.qrCode,
          title: l10n.setupSourceQrTitle,
          detail: l10n.setupSourceQrMessage,
          open: () => unawaited(context.push(AppRoutes.importQr)),
        ),
      if (canReceiveOverLan(device))
        (
          icon: AppIcons.fromPhone,
          title: l10n.setupSourceLanTitle,
          detail: l10n.setupSourceLanMessage,
          open: () => unawaited(context.push(AppRoutes.importLan)),
        ),
    ];

    return AppScreen(
      title: l10n.screenSetupSource,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _PastedKey(),
          SizedBox(height: spacing.lg),
          AppSection(
            label: l10n.setupSourceOtherWays,
            child: AppCard(child: _Ways(ways: ways)),
          ),
          SizedBox(height: spacing.lg),
          const _MoreWays(),
        ],
      ),
    );
  }
}

typedef _Way = ({
  IconData icon,
  String title,
  String detail,
  VoidCallback open,
});

/// Every kind of text in one field, told apart by what it is rather than by a
/// choice made first: a key, a document, a subscription, a list of servers.
class _PastedKey extends ConsumerStatefulWidget {
  const _PastedKey();

  @override
  ConsumerState<_PastedKey> createState() => _PastedKeyState();
}

class _PastedKeyState extends ConsumerState<_PastedKey> with TextImportOpening {
  final TextEditingController _text = TextEditingController();

  /// The reading of what is typed waits for the typing to pause.
  Timer? _settle;

  TextImport? _read;

  @override
  void dispose() {
    _settle?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final kind = _read;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            controller: _text,
            privacy: PrivacyCategory.links,
            header: l10n.setupSourcePasteHeader,
            hint: l10n.importTextKeyHint,
            errorText: importError,
            maxLines: 4,
            monospace: true,
            onChanged: _onChanged,
          ),
          if (kind != null) ...[
            SizedBox(height: spacing.sm),
            AppStatusLine(
              text: _kindLabel(ref, kind, l10n),
              tone: AppStatusTone.good,
            ),
          ],
          SizedBox(height: spacing.md),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: l10n.commonPaste,
                  icon: AppIcons.paste,
                  variant: AppButtonVariant.tonal,
                  onPressed: () => unawaited(_paste()),
                ),
              ),
              SizedBox(width: spacing.sm),
              Expanded(
                child: AppButton(
                  label: l10n.importContinue,
                  loading: opening,
                  onPressed: _text.text.trim().isEmpty || opening
                      ? null
                      : () => unawaited(_continue()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _onChanged(String value) {
    setState(() {
      importError = null;
      _read = null;
    });
    _settle?.cancel();
    if (value.trim().isEmpty) return;
    _settle = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_recognise(value)),
    );
  }

  /// A link of another client is opened only on «Continue»: reading it asks a
  /// server, and typing must not.
  Future<void> _recognise(String value) async {
    if (isIncyLink(value)) return;
    final read = await readImportText(value);
    if (!mounted || _text.text != value) return;
    final offered = ref.read(premiumOfferedProvider);
    setState(
      () => _read = switch (read) {
        Success(value: PremiumKeyImport()) when !offered => null,
        Success(:final value) => value,
        Failure() => null,
      },
    );
  }

  Future<void> _paste() => pasteInto(context, ref, _text, _onChanged);

  Future<void> _continue() => openText(_text.text);
}

String _kindLabel(WidgetRef ref, TextImport kind, AppLocalizations l10n) =>
    switch (kind) {
      SubscriptionImport() => l10n.setupSourceReadSubscription,
      ConfigImport(:final config) => l10n.setupSourceReadConfig(
        PrivateText.textOf(
          ref,
          config.server.name,
          serverNamePrivacy(config.server, group: null),
        ),
      ),
      ServersImport(:final servers) => l10n.setupSourceReadServers(
        servers.length,
      ),
      PremiumKeyImport() => l10n.setupSourceReadPremium,
    };

class _Ways extends StatelessWidget {
  const _Ways({required this.ways});

  /// Narrower, a well folds its title and its line a word at a time.
  static const double _minWidth = 220;

  final List<_Way> ways;

  @override
  Widget build(BuildContext context) {
    final wells = [
      for (final way in ways)
        AppStageWell(
          icon: way.icon,
          title: way.title,
          detail: way.detail,
          onTap: way.open,
        ),
    ];
    return wells.length == 1
        ? wells.single
        : AppEvenRow(minChildWidth: _minWidth, children: wells);
  }
}

/// Rare enough to wait folded: a file, a picture, a system profile, a paid
/// service.
class _MoreWays extends ConsumerStatefulWidget {
  const _MoreWays();

  @override
  ConsumerState<_MoreWays> createState() => _MoreWaysState();
}

class _MoreWaysState extends ConsumerState<_MoreWays> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final device = ref.watch(deviceTraitsControllerProvider);

    return AppExpandableSection(
      id: 'more',
      icon: AppIcons.more,
      title: l10n.setupSourceMoreWays,
      expanded: _expanded,
      onToggle: (_) => setState(() => _expanded = !_expanded),
      child: Column(
        children: [
          // A television may answer the picker with a stub.
          if (device.opensDocuments) ...[
            AppNavigationTile(
              icon: AppIcons.file,
              title: l10n.setupSourceFileTitle,
              subtitle: l10n.setupSourceFileMessage,
              flush: true,
              onTap: () => importFromFile(context, ref),
            ),
            AppNavigationTile(
              icon: AppIcons.picture,
              title: l10n.setupSourceQrPictureTitle,
              subtitle: l10n.setupSourceQrPictureMessage,
              flush: true,
              onTap: () => importFromPicture(context, ref),
            ),
          ],
          if (Platform.isAndroid && device.supportsIkev2)
            AppNavigationTile(
              icon: AppIcons.protocol,
              title: l10n.setupSourceIkev2Title,
              subtitle: l10n.setupSourceIkev2Message,
              flush: true,
              onTap: () => context.push(AppRoutes.protocolIkev2),
            ),
          if (ref.watch(premiumOfferedProvider))
            AppNavigationTile(
              icon: AppIcons.subscription,
              title: l10n.setupSourcePremiumTitle,
              subtitle: l10n.setupSourcePremiumMessage,
              flush: true,
              onTap: () => context.push(AppRoutes.premiumConnect),
            ),
        ],
      ),
    );
  }
}
