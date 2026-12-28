import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../data/backup/backup_codec.dart';
import '../../data/platform/import_channel.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/qr_picture.dart';
import '../../domain/commands/command_link.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../commands/link_commands.dart';
import 'import_actions.dart';

/// On the stream, since a provider stays quiet when one link opens twice.
/// A `verqis://` command goes to [runLinkCommand], the rest is imported.
class SystemImportListener extends ConsumerStatefulWidget {
  const SystemImportListener({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SystemImportListener> createState() =>
      _SystemImportListenerState();
}

class _SystemImportListenerState extends ConsumerState<SystemImportListener> {
  StreamSubscription<ImportArrival>? _arrivals;

  @override
  void initState() {
    super.initState();
    _arrivals = ref
        .read(importChannelProvider)
        .arrivals
        .listen((arrival) => unawaited(_arrived(arrival)));
  }

  @override
  void dispose() {
    unawaited(_arrivals?.cancel());
    super.dispose();
  }

  Future<void> _arrived(ImportArrival arrival) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    if (arrival case ImportedText(:final text, :final source, :final trusted)) {
      final command = parseCommandLink(text);
      if (command is! NotCommandLink) {
        final container = ProviderScope.containerOf(context, listen: false);
        await runLinkCommand(
          container,
          l10n,
          command,
          source: source,
          trusted: trusted,
        );
        return;
      }
    }
    final bytes = switch (arrival) {
      ImportedFile(:final bytes) => bytes,
      ImportedText(:final text) => Uint8List.fromList(utf8.encode(text)),
    };
    final backup = await BackupFile.read(bytes);
    if (!mounted) return;
    if (backup.recognized) {
      unawaited(ref.read(routerProvider).push(AppRoutes.backup, extra: backup));
      return;
    }
    if (arrival is ImportedFile && _isPicture(bytes)) {
      final List<String> codes = await readQrFromPicture(bytes);
      if (!mounted) return;
      await openQrCodes(
        codes,
        toasts: ref.read(toastQueueProvider.notifier),
        l10n: l10n,
        onConfig: (config) => ref
            .read(routerProvider)
            .push(AppRoutes.importPreview, extra: config),
        onText: (text) => _openText(text, l10n),
      );
      return;
    }
    await _openText(switch (arrival) {
      ImportedFile() => utf8.decode(bytes, allowMalformed: true),
      ImportedText(:final text) => text,
    }, l10n);
  }

  /// Shared text reads as typed text: an address or a list, not only one config.
  Future<void> _openText(String text, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final navigator = await navigatorOf(ref.read(routerProvider));
    if (navigator == null || !navigator.mounted || !mounted) return;
    await openImportedText(
      navigator,
      ref,
      text,
      refused: (failure) => toasts.failure(failure, l10n),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// PNG and JPEG by their first bytes. A config is text and starts with neither.
bool _isPicture(Uint8List bytes) =>
    (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) ||
    (bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF);
