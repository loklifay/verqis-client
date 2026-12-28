import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/locale_resolution.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';

part 'command_shortcut_labels.g.dart';

const AppLogger _logger = AppLogger('commands');

String serverShortcutId(String serverId) => 'server.$serverId';

/// A launcher shows it to anyone, so a name the streamer mode hides gives way
/// to a word that tells nothing.
String serverShortcutLabel(
  Server server, {
  required ServerGroup? group,
  required PrivacySettings privacy,
  required AppLocalizations l10n,
}) {
  final category = serverNamePrivacy(server, group: group);
  return category != null && privacy.hides(category)
      ? l10n.linkShortcutServer
      : server.name;
}

/// Android alone pins commands.
@Riverpod(keepAlive: true)
bool commandShortcutLabelsKept(Ref ref) => commandShortcutsSupported;

/// Keeps the pinned server shortcuts under the names the streamer mode leaves,
/// told at every start as well.
@Riverpod(keepAlive: true)
class CommandShortcutLabels extends _$CommandShortcutLabels {
  Map<String, String>? _told;
  Future<void> _telling = Future<void>.value();

  @override
  void build() {
    if (!ref.watch(commandShortcutLabelsKeptProvider)) return;
    final servers = ref.watch(
      serversControllerProvider.select((state) => state.value),
    );
    final privacy = ref.watch(privacyControllerProvider);
    final l10n = lookupAppLocalizations(
      appLocaleOf(ref.watch(languageControllerProvider).languageCode),
    );
    if (servers == null) return;
    final labels = {
      for (final server in servers.servers)
        serverShortcutId(server.id): serverShortcutLabel(
          server,
          group: servers.catalog.groupOf(server.id),
          privacy: privacy,
          l10n: l10n,
        ),
    };
    if (mapEquals(labels, _told)) return;
    _told = labels;
    _telling = _telling.then((_) => _tell(labels, l10n));
  }

  Future<void> _tell(Map<String, String> labels, AppLocalizations l10n) async {
    if (!ref.mounted || !identical(labels, _told)) return;
    var renamed = false;
    try {
      renamed = await ref
          .read(systemChannelProvider)
          .renameCommandShortcuts(labels);
    } on AppFailure catch (failure) {
      _logger.failure('The pinned shortcuts were not renamed', failure);
    }
    if (renamed || !ref.mounted) return;
    ref
        .read(toastQueueProvider.notifier)
        .warning(l10n.linkShortcutRenameRefused);
  }
}
