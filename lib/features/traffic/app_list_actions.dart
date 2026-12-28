import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/share/file_exchange.dart';
import '../../data/share/share_providers.dart';
import '../../data/traffic/app_list_codec.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/share/import_strategy.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/settings_profiles_providers.dart';
import 'apps_providers.dart';
import 'rule_labels.dart';
import 'traffic_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';

/// Which screen's list a file carries: one file format, each screen its half.
enum AppListKind { split, blocked }

/// [share] hands the file over instead of asking for a place to put it.
Future<void> exportAppList(
  BuildContext context,
  WidgetRef ref, {
  bool share = false,
  AppListKind kind = AppListKind.split,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;

  final (packages, paths) = switch (kind) {
    AppListKind.split => (policy.appPackages, policy.appPaths),
    AppListKind.blocked => (policy.blockedAppPackages, policy.blockedAppPaths),
  };
  if (packages.isEmpty && paths.isEmpty) {
    toasts.error(l10n.appListExportEmpty);
    return;
  }

  final listed = {...packages, ...paths};
  final groupOf = {
    for (final MapEntry(:key, :value) in policy.appGroupOf.entries)
      if (listed.contains(key)) key: value,
  };
  final text = switch (kind) {
    AppListKind.split => encodeAppList(
      mode: policy.appsMode,
      packages: packages,
      paths: paths,
      groups: policy.appGroups,
      groupOf: groupOf,
    ),
    AppListKind.blocked => encodeAppList(
      blockedPackages: packages,
      blockedPaths: paths,
      blockedNetworks: policy.blockedAppNetworks,
      groups: policy.appGroups,
      groupOf: groupOf,
    ),
  };
  if (share) {
    await ref
        .read(fileExchangeProvider)
        .shareTextFile(fileName: appListFileName, text: text);
    return;
  }

  final saved = await ref
      .read(fileExchangeProvider)
      .saveTextFile(fileName: appListFileName, text: text);
  if (savedMessage(toasts, l10n, saved, l10n.appListExported)
      case final message?) {
    toasts.success(message);
  }
}

Future<void> importAppList(
  BuildContext context,
  WidgetRef ref, {
  AppListKind kind = AppListKind.split,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final onDesktop = ref.read(onDesktopHostProvider);
  final target = (profileId: ref.read(editedProfileIdProvider));

  final text = await pickTextFile(ref, l10n, extensions: const ['json']);
  if (text == null || !context.mounted) return;

  final AppListChoice choice;
  switch (decodeAppList(text)) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return;
    case Success(:final value):
      choice = value;
  }

  final (packages, paths) = switch (kind) {
    AppListKind.split => (choice.packages, choice.paths),
    AppListKind.blocked => (choice.blockedPackages, choice.blockedPaths),
  };
  final incoming = onDesktop ? paths : packages;
  final foreign = onDesktop ? packages : paths;
  if (incoming.isEmpty) {
    toasts.error(
      foreign.isEmpty
          ? l10n.appListImportEmpty
          : l10n.appListImportOtherPlatform(foreign.length),
    );
    return;
  }

  final absent = await _notHere(ref, incoming, onDesktop: onDesktop);
  if (!context.mounted) return;
  final kept = [
    for (final entry in incoming)
      if (!absent.missing.contains(entry)) entry,
  ];
  if (kept.isEmpty) {
    await _sayNothingLands(context, l10n, absent.missing);
    return;
  }

  final policy =
      ref.read(targetTrafficPolicyProvider(target)) ?? TrafficPolicy.empty;
  final replace = await askImportStrategy(
    context: context,
    title: l10n.appListImportTitle,
    message: l10n.appListImportMessage(incoming.length),
    appendLabel: l10n.appListImportAppend,
    replaceLabel: l10n.appListImportReplace,
    notices: [
      if (choice.mode case final AppsMode mode
          when kind == AppListKind.split && mode != policy.appsMode)
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.appListImportMode(appsModeLabel(mode, l10n)),
        ),
      if (absent.missing.isNotEmpty)
        _NamedApps(
          message: l10n.appListMissing(absent.missing.length),
          names: absent.missing,
        ),
      if (absent.unreachable.isNotEmpty)
        _NamedApps(
          message: l10n.appListUnreachable(absent.unreachable.length),
          names: absent.unreachable,
        ),
    ],
  );
  if (replace == null || !context.mounted) return;

  final stored = await ref
      .read(trafficPolicyControllerProvider.notifier)
      .takeAppList(
        kept,
        onDesktop: onDesktop,
        blocked: kind == AppListKind.blocked,
        blockedNetworks: choice.blockedNetworks,
        groups: choice.groups,
        groupOf: choice.groupOf,
        replace: replace,
        mode: choice.mode,
        target: target,
      );
  switch (stored) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success():
      toasts.success(l10n.appListImported(kept.length));
  }
}

/// Paths on a detached volume are [unreachable], not missing. Both lists are
/// empty until the catalogue arrives, or every package would read as missing.
Future<({List<String> missing, List<String> unreachable})> _notHere(
  WidgetRef ref,
  List<String> incoming, {
  required bool onDesktop,
}) async {
  if (onDesktop) {
    final exchange = ref.read(fileExchangeProvider);
    final missing = <String>[];
    final unreachable = <String>[];
    for (final path in incoming) {
      switch (await exchange.presenceOf(path)) {
        case PathPresence.here:
          break;
        case PathPresence.gone:
          missing.add(path);
        case PathPresence.volumeAway:
          unreachable.add(path);
      }
    }
    return (missing: missing, unreachable: unreachable);
  }

  final installed = ref.read(installedAppsProvider).value;
  if (installed == null) {
    return (missing: const <String>[], unreachable: const <String>[]);
  }
  final present = {for (final app in installed) app.packageName};
  return (
    missing: [
      for (final package in incoming)
        if (!present.contains(package)) package,
    ],
    unreachable: const <String>[],
  );
}

Future<void> _sayNothingLands(
  BuildContext context,
  AppLocalizations l10n,
  List<String> missing,
) => showAppDialog<void>(
  context: context,
  builder: (context) => AppDialog(
    icon: AppIcons.download,
    title: l10n.appListImport,
    content: _NamedApps(
      message: l10n.appListMissing(missing.length),
      names: missing,
    ),
    answers: [
      AppAnswer(
        label: l10n.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  ),
);

/// Packages dropped from an import are named, not just counted.
class _NamedApps extends StatelessWidget {
  const _NamedApps({required this.message, required this.names});

  final String message;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          style: typography.body.copyWith(color: colors.textSecondary),
        ),
        SizedBox(height: context.spacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 140),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final name in names)
                  PrivateText(
                    name,
                    category: PrivacyCategory.rules,
                    style: typography.label.copyWith(color: colors.textMuted),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
