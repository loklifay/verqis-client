import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('import');

const String _channelName = 'io.verqis.client/import';

/// A link or shared text comes as text, a file the system opened, as its
/// bytes, since a backup is not text.
sealed class ImportArrival {
  const ImportArrival();
}

final class ImportedText extends ImportArrival {
  const ImportedText(this.text, {this.source, this.trusted = false});

  final String text;

  /// Who the sender says it is. Shown, never trusted.
  final String? source;

  /// Set only by the app's own home screen shortcuts, which nothing else starts.
  final bool trusted;
}

final class ImportedFile extends ImportArrival {
  const ImportedFile(this.bytes);

  final Uint8List bytes;
}

abstract interface class ImportChannel {
  Stream<ImportArrival> get arrivals;
}

/// The native side holds the first arrival until something subscribes, so a
/// cold start from a link imports it. A text comes as a map, a file as bytes.
final class AndroidImportChannel implements ImportChannel {
  AndroidImportChannel({EventChannel? events})
    : _events = events ?? const EventChannel(_channelName);

  final EventChannel _events;

  Stream<ImportArrival>? _arrivals;

  @override
  Stream<ImportArrival> get arrivals => _arrivals ??= _events
      .receiveBroadcastStream()
      .map<ImportArrival?>(
        (event) => switch (event) {
          {
            'text': final String text,
            'source': final String? source,
            'trusted': final bool trusted,
          }
              when text.isNotEmpty =>
            ImportedText(text, source: source, trusted: trusted),
          final Uint8List bytes when bytes.isNotEmpty => ImportedFile(bytes),
          _ => null,
        },
      )
      .where((arrival) => arrival != null)
      .cast<ImportArrival>()
      .handleError((Object error, StackTrace stackTrace) {
        _logger.warning('Import event stream error', error, stackTrace);
      })
      .asBroadcastStream();
}

/// Windows starts the executable with a `vpn://` link on its command line, and
/// a second copy hands it to the running one, so both paths feed one stream.
/// A file dragged onto the window joins it as its bytes.
final class DesktopImportChannel implements ImportChannel {
  DesktopImportChannel({
    required this.launches,
    this.launchLink,
    this.drops = const Stream<List<String>>.empty(),
  });

  /// Past this a dropped file is not a config, a backup or a picture of a
  /// code, and is not read into memory to find that out.
  static const int droppedLimit = 16 * 1024 * 1024;

  final Stream<String> launches;

  final Stream<List<String>> drops;

  /// Yielded to the first listener only, so a second one does not import it
  /// again.
  final String? launchLink;

  bool _launched = false;
  Stream<ImportArrival>? _arrivals;

  @override
  Stream<ImportArrival> get arrivals =>
      _arrivals ??= _merged().asBroadcastStream();

  Stream<ImportArrival> _merged() {
    final sources = <StreamSubscription<ImportArrival>>[];
    late final StreamController<ImportArrival> merged;
    merged = StreamController<ImportArrival>(
      onListen: () => sources.addAll([
        for (final source in [_read(), drops.asyncExpand(_readDropped)])
          source.listen(merged.add, onError: merged.addError),
      ]),
      onCancel: () =>
          Future.wait([for (final source in sources) source.cancel()]),
    );
    return merged.stream;
  }

  Stream<ImportArrival> _readDropped(List<String> paths) async* {
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.length() > droppedLimit) {
          _logger.warning('A dropped file was too large to read');
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) yield ImportedFile(bytes);
      } on FileSystemException catch (error) {
        // The path names the person's files: only the failure is logged.
        _logger.warning('A dropped file could not be read: ${error.message}');
      }
    }
  }

  Stream<ImportArrival> _read() async* {
    final link = launchLink;
    if (link != null && !_launched) {
      _launched = true;
      yield ImportedText(link);
    }

    await for (final link in launches) {
      yield ImportedText(link);
    }
  }
}

String? launchLinkOf(List<String> arguments) {
  for (final argument in arguments) {
    if (argument.startsWith('-')) continue;
    if (argument.contains('://')) return argument;
  }
  return null;
}

final class NoImportChannel implements ImportChannel {
  const NoImportChannel();

  @override
  Stream<ImportArrival> get arrivals => const Stream<ImportArrival>.empty();
}
