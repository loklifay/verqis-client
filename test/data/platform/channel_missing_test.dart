import 'package:verqis_client/data/platform/channel_missing.dart';
import 'package:verqis_client/data/platform/pigeon/dpi_probe.g.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Against the generated code, since what pigeon writes is what this guards.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.verqis_client.DpiProbeHostApi.end',
    DpiProbeHostApi.pigeonChannelCodec,
  );

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler(channel, null);
  });

  Future<PlatformException> failureOf(Future<void> call) async {
    try {
      await call;
    } on PlatformException catch (error) {
      return error;
    }
    fail('the call did not fail');
  }

  test('a host with nobody on the channel is a missing channel', () async {
    final error = await failureOf(DpiProbeHostApi().end(1));

    expect(isChannelMissing(error), isTrue);
  });

  test('a host that refused is not', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler(
          channel,
          (_) async => <Object?>['probe_failed', 'refused', null],
        );

    final error = await failureOf(DpiProbeHostApi().end(1));

    expect(error.code, 'probe_failed');
    expect(isChannelMissing(error), isFalse);
  });
}
