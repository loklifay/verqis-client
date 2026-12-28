import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/config_import.dart';
import '../../data/config/qr_chunks.dart';
import '../../data/platform/qr_picture.dart';
import '../../data/share/share_providers.dart';
import '../../data/subscription/import_text.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../servers/premium_providers.dart';
import '../servers/servers_providers.dart';
import '../servers/skipped_nodes.dart';
import '../servers/subscription_actions.dart';
import '../traffic/site_list_actions.dart';

/// The desktop has no camera, so the entry point is absent there.
bool get canScanQrCodes => Platform.isAndroid || Platform.isIOS;

const List<String> _configFileExtensions = [
  'vpn',
  'conf',
  'cfg',
  'json',
  'ovpn',
];

Future<void> importFromFile(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final text = await pickTextFile(ref, l10n, extensions: _configFileExtensions);
  if (text == null || !context.mounted) return;

  await openImportedText(
    context,
    ref,
    text,
    refused: (failure) => toasts.failure(failure, l10n),
  );
}

/// Opens [text] as a subscription, the preview of one config, or a new group.
/// True once it did. Unreadable text goes to [refused], a failed subscription
/// to a toast. [replace] opens in place of the asking screen.
Future<bool> openImportedText(
  BuildContext context,
  WidgetRef ref,
  String text, {
  required void Function(AppFailure failure) refused,
  bool replace = false,
}) async {
  final read = await readImportText(text);
  if (!context.mounted) return false;
  switch (read) {
    case Failure(:final failure):
      refused(failure);
      return false;
    case Success(
      value: SubscriptionImport(
        :final address,
        :final name,
        :final serverResolvers,
      ),
    ):
      return addSubscription(
        context,
        ref,
        address: address,
        name: name,
        serverResolvers: serverResolvers,
        replace: replace,
      );
    case Success(value: ConfigImport(:final config)):
      final router = GoRouter.of(context);
      unawaited(
        replace
            ? router.pushReplacement(AppRoutes.importPreview, extra: config)
            : router.push(AppRoutes.importPreview, extra: config),
      );
      return true;
    case Success(value: ServersImport(:final servers, :final skipped)):
      return _addServers(context, ref, servers, skipped, replace: replace);
    case Success(value: PremiumKeyImport())
        when !ref.read(premiumOfferedProvider):
      refused(
        const ConfigFailure(ConfigFailureReason.subscriptionNotSupported),
      );
      return false;
    case Success(value: PremiumKeyImport(:final key)):
      final router = GoRouter.of(context);
      unawaited(
        replace
            ? router.pushReplacement(AppRoutes.premiumConnect, extra: key)
            : router.push(AppRoutes.premiumConnect, extra: key),
      );
      return true;
  }
}

/// A screen that opens the text it holds as an import, showing a refusal
/// under its field and holding its button while the text opens.
mixin TextImportOpening<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  bool opening = false;
  String? importError;

  Future<void> openText(String text) async {
    final l10n = AppLocalizations.of(context);
    setState(() => opening = true);
    await openImportedText(
      context,
      ref,
      text,
      refused: (failure) => importError = failure.localized(l10n),
    );
    if (mounted) setState(() => opening = false);
  }
}

/// No preview: one screen per server of a list is a chore.
Future<bool> _addServers(
  BuildContext context,
  WidgetRef ref,
  List<Server> servers,
  List<SkippedNode> skipped, {
  required bool replace,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final router = GoRouter.of(context);
  final skips = ref.read(importSkipsProvider.notifier);
  final added = await ref
      .read(serversControllerProvider.notifier)
      .addGroupWith(importGroupName(context, l10n), servers);
  switch (added) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return false;
    case Success(:final value):
      toasts.success(
        l10n.importServersAdded(servers.length),
        description: skipped.isEmpty
            ? null
            : l10n.subscriptionSkipped(skipped.length),
      );
      skips.leave(value, skipped);
      final group = '${AppRoutes.serverGroup}?id=$value';
      unawaited(replace ? router.pushReplacement(group) : router.push(group));
      return true;
  }
}

/// A series may be spread over several pictures picked in any order.
Future<void> importFromPicture(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final codes = <String>[];
  var read = 0;
  await for (final picture in ref.read(fileExchangeProvider).readImageFiles()) {
    read++;
    codes.addAll(await readQrFromPicture(picture));
  }
  if (read == 0 || !context.mounted) return;

  await openQrCodes(
    codes,
    toasts: toasts,
    l10n: l10n,
    onConfig: (config) => context.push(AppRoutes.importPreview, extra: config),
    onText: (text) => openImportedText(
      context,
      ref,
      text,
      refused: (failure) => toasts.failure(failure, l10n),
    ),
  );
}

/// Hands what the [codes] of one or several pictures carry to [onConfig] or
/// [onText]. No code, a series short of some, or a broken one is a toast.
Future<void> openQrCodes(
  List<String> codes, {
  required ToastQueue toasts,
  required AppLocalizations l10n,
  required Future<void> Function(ImportedConfig config) onConfig,
  required Future<void> Function(String text) onText,
}) async {
  switch (resolveQrCodes(codes)) {
    case QrAssembled(:final payload):
      switch (importConfigFromBytes(payload)) {
        case Success(:final value):
          await onConfig(value);
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
    case QrPlain(:final text):
      await onText(text);
    case QrIncomplete(:final received, :final total):
      toasts.error(l10n.importQrProgress(received, total));
    case QrNone():
      toasts.error(l10n.importQrPictureNoCode);
  }
}
