import 'package:verqis_client/data/platform/haptics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String?> asked = [];

  setUp(() {
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            asked.add(call.arguments as String?);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('what the device is asked for', () {
    test('a press is the lightest of them', () async {
      await vibrate(AppHaptic.press);

      expect(asked, ['HapticFeedbackType.lightImpact']);
    });

    test('a step of a wheel is the click of a selection', () async {
      await vibrate(AppHaptic.selection);

      expect(asked, ['HapticFeedbackType.selectionClick']);
    });

    test('a tunnel that came up is one beat', () async {
      await vibrate(AppHaptic.connected);

      expect(asked, ['HapticFeedbackType.mediumImpact']);
    });

    test('a pause that began is the beat of arriving', () async {
      await vibrate(AppHaptic.paused);

      expect(asked, ['HapticFeedbackType.mediumImpact']);
    });

    test('one that did not is two', () async {
      await vibrate(AppHaptic.failed);

      expect(asked, [
        'HapticFeedbackType.heavyImpact',
        'HapticFeedbackType.heavyImpact',
      ]);
    });
  });
}
