import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/desktop/tray_clicks.dart';

void main() {
  late Duration now;
  late TrayClicks clicks;

  setUp(() {
    now = Duration.zero;
    clicks = TrayClicks(
      echoTime: const Duration(milliseconds: 500),
      clock: () => now,
    );
  });

  void after(int milliseconds) => now += Duration(milliseconds: milliseconds);

  group('the right button on the tray icon', () {
    test('toggles the panel while nothing dismissed it', () {
      expect(clicks.takeMenu(), isTrue);
      after(100);
      expect(clicks.takeMenu(), isTrue);
    });

    /// The blur of the panel arrives before the press that caused it.
    test('the press that dismissed the panel does not open it again', () {
      clicks.panelDismissed();
      after(100);

      expect(clicks.takeMenu(), isFalse);
    });

    test('a press long after the panel was dismissed opens it', () {
      clicks.panelDismissed();
      after(900);

      expect(clicks.takeMenu(), isTrue);
    });

    test('only one press is taken for the echo', () {
      clicks.panelDismissed();
      after(100);
      clicks.takeMenu();
      after(100);

      expect(clicks.takeMenu(), isTrue);
    });
  });
}
