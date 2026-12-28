import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:verqis_client/data/platform/qr_decode.dart';
import 'package:verqis_client/data/platform/qr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers nothing and stays up until it is killed.
void _silent(SendPort replies) => ReceivePort();

void main() {
  test('a scanner closed before its decoder started stops the decoder and '
      'the frame waiting on it', () async {
    final started = Completer<void>();
    final exited = ReceivePort();
    addTearDown(exited.close);
    final worker = DecodeWorker(
      spawn: (replies) async {
        await started.future;
        return Isolate.spawn(_silent, replies, onExit: exited.sendPort);
      },
    );

    final decoding = worker.decode(
      LuminanceFrame(bytes: Uint8List(4), width: 2, height: 2, rowStride: 2),
    );
    await pumpEventQueue();
    worker.dispose();
    started.complete();

    expect(await decoding.timeout(const Duration(seconds: 10)), isEmpty);
    await exited.first.timeout(const Duration(seconds: 10));
  });
}
