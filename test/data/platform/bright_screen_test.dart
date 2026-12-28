import 'dart:typed_data';

import 'package:verqis_client/data/platform/bright_screen.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:flutter_test/flutter_test.dart';

final class _WindowChannel extends SystemChannelDefaults {
  bool bright = false;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setBrightScreen({required bool enabled}) async {
    bright = enabled;
    return true;
  }
}

void main() {
  group('the bright screen', () {
    test('stays bright until the last code on it is gone', () async {
      final channel = _WindowChannel();
      final screen = BrightScreen(channel);

      final void Function() first = screen.hold();
      final void Function() second = screen.hold();
      await pumpEventQueue();
      expect(channel.bright, isTrue);

      first();
      await pumpEventQueue();
      expect(channel.bright, isTrue);

      second();
      await pumpEventQueue();
      expect(channel.bright, isFalse);
    });

    test('a release called twice does not let go of another hold', () async {
      final channel = _WindowChannel();
      final screen = BrightScreen(channel);

      final void Function() first = screen.hold();
      screen.hold();
      first();
      first();
      await pumpEventQueue();

      expect(channel.bright, isTrue);
    });
  });
}
