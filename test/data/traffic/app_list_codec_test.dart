import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_codec.dart';
import 'package:verqis_client/data/traffic/app_list_codec.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

AppListChoice _read(String text) =>
    (decodeAppList(text) as Success<AppListChoice>).value;

void main() {
  group('writing the choice', () {
    test('goes out in the keys a backup already carries', () {
      final written = jsonDecode(
        encodeAppList(
          mode: AppsMode.onlyListed,
          packages: const ['com.bank.app'],
          paths: const [r'C:\Program Files\Browser\browser.exe'],
        ),
      ) as Map<String, Object?>;

      expect(written[PolicyKeys.appsMode], 'onlyListed');
      expect(written[PolicyKeys.appPackages], ['com.bank.app']);
      expect(written[PolicyKeys.appPaths], [
        r'C:\Program Files\Browser\browser.exe',
      ]);
    });

    test('and comes back as it went out', () {
      final read = _read(
        encodeAppList(
          mode: AppsMode.allExceptListed,
          packages: const ['com.bank.app', 'ru.post'],
          paths: const [],
        ),
      );

      expect(read.mode, AppsMode.allExceptListed);
      expect(read.packages, ['com.bank.app', 'ru.post']);
      expect(read.paths, isEmpty);
    });

    test('the blocking screen writes its list alone, without a mode', () {
      final text = encodeAppList(
        blockedPackages: const ['com.example.game'],
        blockedPaths: const [r'C:\Games\game.exe'],
      );
      final written = jsonDecode(text) as Map<String, Object?>;
      final read = _read(text);

      expect(written.containsKey(PolicyKeys.appsMode), isFalse);
      expect(written.containsKey(PolicyKeys.appPackages), isFalse);
      expect(read.mode, isNull);
      expect(read.packages, isEmpty);
      expect(read.blockedPackages, ['com.example.game']);
      expect(read.blockedPaths, [r'C:\Games\game.exe']);
    });

    test('a blocked app goes out with its network', () {
      final read = _read(
        encodeAppList(
          blockedPackages: const ['com.example.game'],
          blockedNetworks: const {'com.example.game': AppBlockNetwork.wifi},
        ),
      );

      expect(read.blockedNetworks, {'com.example.game': AppBlockNetwork.wifi});
    });

    test('carries the groups the apps are filed under', () {
      final read = _read(
        encodeAppList(
          mode: AppsMode.allExceptListed,
          packages: const ['com.bank.app', 'ru.post'],
          paths: const [],
          groups: const [AppGroup(id: 'a1', name: 'Banks', enabled: false)],
          groupOf: const {'com.bank.app': 'a1'},
        ),
      );

      expect(read.groups.single.name, 'Banks');
      expect(read.groups.single.enabled, isFalse);
      expect(read.groupOf, {'com.bank.app': 'a1'});
    });
  });

  group('reading a file', () {
    test('a whole backup is read for its applications alone', () {
      final read = _read(
        jsonEncode(<String, Object?>{
          'Servers/serversList': <Object?>[],
          PolicyKeys.policy: <String, Object?>{
            PolicyKeys.appsMode: 'onlyListed',
            PolicyKeys.appPackages: <String>['com.bank.app'],
          },
        }),
      );

      expect(read.mode, AppsMode.onlyListed);
      expect(read.packages, ['com.bank.app']);
    });

    test('the settings of the original are read too', () {
      final read = _read(
        jsonEncode(<String, Object?>{
          LegacyPolicyKeys.appsRouteMode: 1,
          LegacyPolicyKeys.forwardApps: <Object?>[
            <String, Object?>{'packageName': 'com.bank.app'},
            <String, Object?>{'appPath': r'C:\Program Files\Mail\mail.exe'},
          ],
        }),
      );

      expect(read.mode, AppsMode.onlyListed);
      expect(read.packages, ['com.bank.app']);
      expect(read.paths, [r'C:\Program Files\Mail\mail.exe']);
    });

    test('a file that does not say the mode leaves it unsaid', () {
      final read = _read(
        jsonEncode(<String, Object?>{
          PolicyKeys.appPackages: <String>['com.bank.app'],
        }),
      );

      expect(read.mode, isNull);
      expect(read.packages, ['com.bank.app']);
    });

    test('a mode no screen offers is not read', () {
      final read = _read(
        jsonEncode(<String, Object?>{
          PolicyKeys.appsMode: 'all',
          PolicyKeys.appPackages: <String>['com.bank.app'],
        }),
      );

      expect(read.mode, isNull);
    });

    test('a document from before the two lists were split is split now', () {
      final read = _read(
        jsonEncode(<String, Object?>{
          PolicyKeys.legacyApps: <String>[
            'com.bank.app',
            r'C:\Program Files\Mail\mail.exe',
          ],
        }),
      );

      expect(read.packages, ['com.bank.app']);
      expect(read.paths, [r'C:\Program Files\Mail\mail.exe']);
    });

    test('a file with nothing of the kind in it reads as an empty choice', () {
      final read = _read(jsonEncode(<String, Object?>{'something': 'else'}));

      expect(read.packages, isEmpty);
      expect(read.paths, isEmpty);
    });

    test('a file that is not JSON is refused', () {
      expect(
        decodeAppList('not a document'),
        const Failure<AppListChoice>(
          ConfigFailure(ConfigFailureReason.malformed),
        ),
      );
    });

    test('a backup behind a passphrase asks for one', () {
      expect(
        decodeAppList(jsonEncode(<String, Object?>{BackupKeys.envelope: 1})),
        const Failure<AppListChoice>(
          ConfigFailure(ConfigFailureReason.passphraseRequired),
        ),
      );
    });
  });
}
