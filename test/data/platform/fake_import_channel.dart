import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/data/platform/import_channel.dart';

/// Stands in for `ImportPlugin`: [pending] waited for an engine, [emit] arrives live.
final class FakeImportChannel implements ImportChannel {
  FakeImportChannel() {
    _controller = StreamController<ImportArrival>.broadcast(
      onListen: () {
        listens++;
        pending.forEach(_controller.add);
        pending.clear();
      },
    );
  }

  late final StreamController<ImportArrival> _controller;

  final List<ImportArrival> pending = <ImportArrival>[];

  int listens = 0;

  void emit(String config, {String? source, bool trusted = false}) =>
      _controller.add(ImportedText(config, source: source, trusted: trusted));

  void emitFile(Uint8List bytes) => _controller.add(ImportedFile(bytes));

  @override
  Stream<ImportArrival> get arrivals => _controller.stream;

  /// Close after the listening container: the future waits for the subscription.
  Future<void> dispose() => _controller.close();
}
