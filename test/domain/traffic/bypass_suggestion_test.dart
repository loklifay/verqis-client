import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/traffic/bypass_suggestion.dart';

void main() {
  group('what looks like a domestic service', () {
    test('a package under a known prefix', () {
      expect(bypassSignalsOf('ru.sberbankmobile'), {
        BypassSignal.domesticPackage,
      });
      expect(bypassSignalsOf('com.vkontakte.android'), {
        BypassSignal.domesticPackage,
      });
    });

    test('an application installed from a domestic store', () {
      expect(bypassSignalsOf('org.example.shop', installer: 'ru.vk.store'), {
        BypassSignal.domesticStore,
      });
    });

    test('both signals are named when both are there', () {
      expect(bypassSignalsOf('ru.example.bank', installer: 'ru.vk.store'), {
        BypassSignal.domesticPackage,
        BypassSignal.domesticStore,
      });
    });

    test('nothing else, wherever it came from', () {
      expect(
        bypassSignalsOf(
          'org.mozilla.firefox',
          installer: 'com.android.vending',
        ),
        isEmpty,
      );
      expect(bypassSignalsOf('com.rucksack.app'), isEmpty);
    });
  });
}
