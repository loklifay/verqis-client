import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/premium/premium_access.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';

import '../config/config_fixtures.dart';

void main() {
  group('premiumAccess', () {
    PremiumAccess access({String? whom, ChosenIcon? icon}) =>
        switch (premiumAccess(
          awgConf,
          country: 'Netherlands',
          whom: whom,
          icon: icon,
        )) {
          Success(:final value) => value,
          Failure(:final failure) => fail('not built: $failure'),
        };

    test('the key imports as the country named for whom it is', () {
      const icon = SymbolIcon(IconSymbol.mobile);
      final key = access(whom: 'Masha', icon: icon).key;

      expect(key.text, startsWith('vpn://'));
      final imported = switch (importConfigFromText(key.text)) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('not imported: $failure'),
      };
      expect(imported.name, 'Netherlands · Masha');
      expect(imported.icon, icon);
      expect(imported.containers.single.containerName, 'amnezia-awg');
    });

    test('without a name the key is the country alone', () {
      final imported = switch (importConfigFromText(access().key.text)) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('not imported: $failure'),
      };

      expect(imported.name, 'Netherlands');
    });

    test('the file is the protocol\'s own', () {
      final file = access(whom: 'Masha').file;

      expect(file.text, contains('[Interface]'));
      expect(file.fileName, endsWith('.conf'));
      expect(file.qrCodes, isNotEmpty);
    });

    test('a text that is no config is refused', () {
      expect(
        premiumAccess('not a config', country: 'Netherlands'),
        isA<Failure<PremiumAccess>>(),
      );
    });
  });
}
