import 'package:verqis_client/data/desktop/desktop_tray.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> fromRunner(String method, Object? arguments) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'io.verqis.client/tray',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, arguments),
            ),
            (_) {},
          );

  group('what the runner says on its own', () {
    test('an icon lost and added back is heard in that order', () async {
      final tray = ChannelDesktopTray();
      addTearDown(tray.dispose);
      final heard = <bool>[];
      final listening = tray.availability.listen(heard.add);
      addTearDown(listening.cancel);

      await fromRunner('available', false);
      await fromRunner('available', true);

      expect(heard, [false, true]);
    });

    test('a press is no word about the icon', () async {
      final tray = ChannelDesktopTray();
      addTearDown(tray.dispose);
      final heard = <bool>[];
      final presses = <TrayPress>[];
      final listening = tray.availability.listen(heard.add);
      final pressing = tray.presses.listen(presses.add);
      addTearDown(listening.cancel);
      addTearDown(pressing.cancel);

      await fromRunner('pressed', 'click');

      expect(presses, [TrayPress.click]);
      expect(heard, isEmpty);
    });
  });
}
