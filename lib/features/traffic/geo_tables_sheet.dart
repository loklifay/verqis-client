import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/geo/geo_download.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_tables.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import 'geo_tables_background.dart';
import 'geo_tables_providers.dart';

Future<void> showGeoTablesSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).geoTablesTitle,
  builder: (context) => const _GeoTables(),
);

class _GeoTables extends ConsumerWidget {
  const _GeoTables();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final installed = ref.watch(installedGeoTablesProvider).value;
    final (:step, :failure) = ref.watch(geoTablesControllerProvider);
    final busy = step != GeoTablesStep.idle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (installed == null)
          AppBanner(
            kind: AppMessageKind.tip,
            title: l10n.geoTablesMissing,
            message: l10n.geoTablesMissingMessage,
          )
        else
          _Installed(manifest: installed),
        if (failure != null) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.error,
            message: failure.localized(l10n),
          ),
        ],
        if (ref.watch(geoCountriesAwaitedProvider) case final awaited
            when awaited.isNotEmpty) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.geoCountriesAwaited(
              awaited.map((code) => code.toUpperCase()).join(', '),
            ),
          ),
        ],
        SizedBox(height: spacing.md),
        AppCard(
          padding: EdgeInsets.zero,
          child: AppNavigationTile(
            icon: AppIcons.geoTables,
            title: l10n.geoTablesCountries(
              ref.watch(geoCountriesProvider).length,
            ),
            onTap: () {
              Navigator.of(context).pop();
              unawaited(context.push(AppRoutes.geoCountries));
            },
          ),
        ),
        SizedBox(height: spacing.md),
        _Background(installed: installed != null),
        if (busy) ...[SizedBox(height: spacing.lg), _Progress(step: step)],
        SizedBox(height: spacing.lg),
        AppButton(
          label: installed == null
              ? l10n.geoTablesDownload(
                  formatByteAmount(geoDownloadEstimateBytes, l10n),
                )
              : l10n.geoTablesUpdate(
                  formatByteAmount(geoDownloadEstimateBytes, l10n),
                ),
          loading: busy,
          expand: true,
          onPressed: busy ? null : () => unawaited(_update(context, ref)),
        ),
        if (installed != null) ...[
          SizedBox(height: spacing.sm),
          AppHoldButton(
            label: l10n.geoTablesRemove,
            icon: AppIcons.delete,
            confirmTitle: l10n.geoTablesRemoveTitle,
            confirmMessage: l10n.geoTablesRemoveMessage,
            onConfirmed: busy ? null : () => unawaited(_remove(context, ref)),
          ),
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.geoTablesRemoveMessage),
        ],
        SizedBox(height: spacing.lg),
        AppHint(
          title: l10n.geoTablesSources(
            _named(GeoTableSource.geoip),
            _named(GeoTableSource.geosite),
          ),
        ),
      ],
    );
  }

  static String _named(GeoTableSource source) =>
      '${source.repository} (${source.licence})';

  Future<void> _update(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    await ref.read(geoTablesControllerProvider.notifier).update();
    if (ref.read(geoTablesControllerProvider).failure != null) return;
    toasts.success(l10n.geoTablesUpdated);
    offerGeoTablesReconnect(ref, l10n, l10n.commonAppliesAfterReconnect);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    await ref.read(geoTablesControllerProvider.notifier).remove();
    if (ref.read(geoTablesControllerProvider).failure != null) return;
    toasts.success(l10n.geoTablesRemoved);
    offerGeoTablesReconnect(ref, l10n, l10n.commonAppliesAfterReconnect);
  }
}

/// The engines read the tables once, at session start.
void offerGeoTablesReconnect(
  WidgetRef ref,
  AppLocalizations l10n,
  String message,
) {
  final connection = ref.read(connectionStateControllerProvider);
  if (connection != ConnectionStatus.connected) return;
  final controller = ref.read(connectionStateControllerProvider.notifier);
  ref
      .read(toastQueueProvider.notifier)
      .show(
        AppMessageKind.tip,
        message,
        actionLabel: l10n.commonReconnect,
        onAction: () => unawaited(controller.reconnect()),
        countRepeats: false,
      );
}

/// Only updates: the first download is always pressed for.
class _Background extends ConsumerWidget {
  const _Background({required this.installed});

  final bool installed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final enabled = ref.watch(geoBackgroundUpdateProvider);
    final (:checkedAt, :attemptedAt, :failure, installedAt: _) = ref.watch(
      geoTablesBackgroundProvider,
    );
    final locale = Localizations.localeOf(context).toString();
    String date(DateTime at) => DateFormat.yMMMd(locale).format(at);
    final status = switch ((failure, attemptedAt, checkedAt)) {
      (final reason?, final at?, _) => l10n.geoTablesBackgroundFailed(
        date(at),
        GeoTablesFailure(reason).localized(l10n),
      ),
      (null, _, final at?) => l10n.geoTablesBackgroundChecked(date(at)),
      _ => null,
    };

    return AppCard(
      padding: EdgeInsets.zero,
      child: AppSwitchTile(
        title: l10n.geoTablesBackground,
        subtitle: <String>[
          l10n.geoTablesBackgroundMessage,
          if (enabled && status != null) status,
        ].join('\n'),
        value: enabled,
        onChanged: installed ? (value) => unawaited(_set(ref, value)) : null,
      ),
    );
  }

  static Future<void> _set(WidgetRef ref, bool enabled) async {
    await ref.read(geoBackgroundUpdateProvider.notifier).set(enabled);
    if (enabled) {
      await ref.read(geoTablesBackgroundProvider.notifier).checkIfDue();
    }
  }
}

class _Installed extends StatelessWidget {
  const _Installed({required this.manifest});

  final GeoTablesManifest manifest;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.geoTablesSnapshot(
            DateFormat.yMMMd(locale).format(manifest.downloadedAt.toLocal()),
          ),
          style: context.typography.body,
        ),
        SizedBox(height: context.spacing.xs),
        Text(
          l10n.geoTablesContents(
            manifest.sets.countries.length,
            manifest.sets.carriedCategories.length,
            formatByteAmount(manifest.storedBytes, l10n),
          ),
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// Its own leaf, so a download chunk rebuilds nothing around it.
class _Progress extends ConsumerWidget {
  const _Progress({required this.step});

  final GeoTablesStep step;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (:received, :total) = ref.watch(geoDownloadProgressProvider);
    if (step != GeoTablesStep.downloading) {
      return AppProgress(label: l10n.geoTablesReading);
    }
    return AppProgress(
      value: total > 0 ? received / total : null,
      label: l10n.geoTablesProgress(
        formatByteAmount(received, l10n),
        formatByteAmount(total, l10n),
      ),
    );
  }
}
