import 'package:verqis_client/data/platform/global_hotkey_channel.dart';
import 'package:verqis_client/data/platform/windows_virtual_keys.dart';
import 'package:verqis_client/domain/settings/app_hotkey.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _methods = MethodChannel('io.verqis.client/hotkey');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String> asked = [];

  setUp(() {
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_methods, (call) async {
          asked.add(call.method);
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_methods, null);
  });

  group('what the Windows runner is asked for', () {
    test('a combination with a virtual key registers', () async {
      final registered = await WindowsGlobalHotkeyChannel().register(
        const Hotkey(LogicalKeyboardKey.keyK, control: true),
      );

      expect(registered, isTrue);
      expect(asked, ['registerHotkey']);
    });

    // The contract: a refusal leaves no registration behind, the old one included.
    test('one with no virtual key takes the previous one away', () async {
      expect(windowsVirtualKey(LogicalKeyboardKey.f13), isNull);

      final registered = await WindowsGlobalHotkeyChannel().register(
        const Hotkey(LogicalKeyboardKey.f13, control: true),
      );

      expect(registered, isFalse);
      expect(asked, ['unregisterHotkey']);
    });
  });
}
