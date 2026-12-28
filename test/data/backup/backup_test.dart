import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_codec.dart';
import 'package:verqis_client/data/backup/backup_repository.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/saved_awg_sets.dart';
import 'package:verqis_client/data/config/saved_xray_sets.dart';
import 'package:verqis_client/data/config/server_catalog_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/icons/icon_images_repository.dart';
import 'package:verqis_client/data/network/trusted_networks_codec.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/data/settings/preference_stores.dart';
import 'package:verqis_client/data/storage/chosen_file_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/data/subscription/provider_rules_repository.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/in_memory_secure_store.dart';

Map<String, Object?> _entries() => <String, Object?>{
  StorageKeys.serversList: <Object?>[
    <String, Object?>{'description': 'Берлин', 'password': 'secret'},
  ],
  StorageKeys.defaultServerId: 'server-1',
  PolicyKeys.policy: <String, Object?>{'rulesEnabled': true},
};

Future<Uint8List> _sealed(
  Map<String, Object?> entries, {
  String passphrase = '',
}) async => switch (await sealBackup(entries, passphrase: passphrase)) {
  Success(:final value) => value,
  Failure(:final failure) => fail('the backup was not made: $failure'),
};

void main() {
  group('the file itself', () {
    Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));

    Future<Map<String, Object?>> opened(
      Uint8List file, {
      String passphrase = '',
    }) async => (await (await BackupFile.read(
      file,
    )).open(passphrase: passphrase) as Success<Map<String, Object?>>).value;

    Future<AppFailure> refused(
      Uint8List file, {
      String passphrase = '',
    }) async => (await (await BackupFile.read(
      file,
    )).open(passphrase: passphrase) as Failure<Map<String, Object?>>).failure;

    test('a backup of ours begins with its own signature', () async {
      final file = await _sealed(_entries());

      expect(ascii.decode(file.sublist(0, 8)), 'VERQISBK');
      expect((await BackupFile.read(file)).needsPassphrase, isFalse);
    });

    test('a plain backup is compressed, not readable as text', () async {
      final file = await _sealed(_entries());

      expect(
        utf8.decode(file, allowMalformed: true),
        isNot(contains('Берлин')),
      );
    });

    test('a plain backup reads back as itself', () async {
      final entries = await opened(await _sealed(_entries()));

      expect(entries[StorageKeys.defaultServerId], 'server-1');
      expect(
        [
          for (final server in readObjectList(entries, StorageKeys.serversList))
            readString(server, 'description'),
        ],
        ['Берлин'],
      );
    });

    test('a backup is told apart from a server configuration', () async {
      Future<bool> recognized(Uint8List bytes) async =>
          (await BackupFile.read(bytes)).recognized;

      expect(await recognized(await _sealed(_entries())), isTrue);
      expect(
        await recognized(await _sealed(_entries(), passphrase: 'пароль')),
        isTrue,
      );
      expect(
        await recognized(bytesOf('\u{FEFF}\n ${jsonEncode(_entries())}')),
        isTrue,
      );
      expect(await recognized(bytesOf('[Interface]\n[Peer]')), isFalse);
      expect(
        await recognized(
          bytesOf(jsonEncode(<String, Object?>{'containers': <Object?>[]})),
        ),
        isFalse,
      );
    });

    test('a sealed backup hides what it carries', () async {
      final file = await _sealed(_entries(), passphrase: 'пароль от копии');

      expect((await BackupFile.read(file)).needsPassphrase, isTrue);
      final text = latin1.decode(file);
      expect(text, isNot(contains('secret')));
    });

    test('a sealed backup reads back with the passphrase', () async {
      final file = await _sealed(_entries(), passphrase: 'пароль от копии');

      final entries = await opened(file, passphrase: 'пароль от копии');

      expect(entries[StorageKeys.defaultServerId], 'server-1');
    });

    test('a sealed backup without a passphrase asks for one', () async {
      final file = await _sealed(_entries(), passphrase: 'пароль');

      expect(
        await refused(file),
        const ConfigFailure(ConfigFailureReason.passphraseRequired),
      );
    });

    test('a wrong passphrase is told apart from a broken file', () async {
      final file = await _sealed(_entries(), passphrase: 'пароль');

      expect(
        await refused(file, passphrase: 'не тот'),
        const ConfigFailure(ConfigFailureReason.passphraseWrong),
      );
      expect(
        await refused(bytesOf('not a backup at all')),
        const ConfigFailure(ConfigFailureReason.backupUnreadable),
      );
      expect(
        await refused(file.sublist(0, 20), passphrase: 'пароль'),
        const ConfigFailure(ConfigFailureReason.backupUnreadable),
      );
    });

    test('a changed header does not open with the right passphrase', () async {
      final file = await _sealed(_entries(), passphrase: 'пароль');
      final iterations = ByteData.sublistView(file, 10, 14);
      iterations.setUint32(0, iterations.getUint32(0) - 1);

      expect(
        await refused(file, passphrase: 'пароль'),
        const ConfigFailure(ConfigFailureReason.passphraseWrong),
      );
    });

    test('a file of a later format is refused as one', () async {
      final file = await _sealed(_entries());
      file[8] = 2;

      expect(
        await refused(file),
        const ConfigFailure(ConfigFailureReason.backupLaterFormat),
      );
    });

    test('two sealed backups of the same data differ', () async {
      final first = await _sealed(_entries(), passphrase: 'пароль');
      final second = await _sealed(_entries(), passphrase: 'пароль');

      expect(first, isNot(second));
    });

    test('a compatible backup writes the servers list as a string, as the '
        'original does', () {
      final decoded = jsonDecode(
        encodeCompatibleBackup(_entries()),
      ) as Map<String, Object?>;

      expect(
        decoded[StorageKeys.serversList],
        isA<String>(),
        reason: 'the original keeps it as JSON text, so the file must match',
      );
    });

    test('a backup written by the original brings its servers back', () async {
      // The original serializes `Servers/serversList` as JSON text, not an array.
      final amnezia = jsonEncode(<String, Object?>{
        StorageKeys.serversList: jsonEncode(<Object?>[
          <String, Object?>{
            'description': 'Берлин',
            storedServerIdKey: 'server-1',
          },
        ]),
        StorageKeys.defaultServerId: 'server-1',
      });

      final servers = readObjectList(
        await opened(bytesOf(amnezia)),
        StorageKeys.serversList,
      );

      expect(
        [for (final server in servers) readString(server, 'description')],
        ['Берлин'],
      );
    });

    test('the XRay sets travel as text too, and come back a list', () async {
      final entries = <String, Object?>{
        ..._entries(),
        savedXraySetsKey: SavedXraySets.empty
            .saved(
              SavedXraySet.of(
                name: 'XHTTP TLS',
                settings: const {XraySettingKeys.transport: 'xhttp'},
                createdAt: DateTime.utc(2026, 10, 17),
              ),
            )
            .toJson(),
      };
      final text = encodeCompatibleBackup(entries);

      expect(
        (jsonDecode(text) as Map<String, Object?>)[savedXraySetsKey],
        isA<String>(),
      );
      expect(SavedXraySets.countIn(await opened(bytesOf(text))), 1);
    });

    group('at the bound of what unpacks', () {
      // Text that gzip packs to almost nothing, as a crafted file would.
      Map<String, Object?> sized(int bytes) => <String, Object?>{
        'filler': 'a' * (bytes - '{"filler":""}'.length),
      };

      Uint8List packedAsOurs(Map<String, Object?> entries) =>
          (BytesBuilder()
                ..add(ascii.encode('VERQISBK'))
                ..add(const [1, 0])
                ..add(gzip.encode(utf8.encode(jsonEncode(entries)))))
              .toBytes();

      const limit = 64 * 1024 * 1024;

      test('a plain backup just within it opens', () async {
        final entries = await opened(await _sealed(sized(limit)));

        expect((entries['filler']! as String).length, greaterThan(limit - 20));
      });

      test('a plain backup past it is refused as too large', () async {
        expect(
          await refused(packedAsOurs(sized(limit + 1))),
          const FileFailure(FileFailureReason.tooLarge),
        );
      });

      test('a sealed backup just within it opens', () async {
        final file = await _sealed(sized(limit), passphrase: 'пароль');

        final entries = await opened(file, passphrase: 'пароль');
        expect(entries.keys, ['filler']);
      });

      test('a backup past it is not made', () async {
        expect(
          await sealBackup(sized(limit + 1)),
          isA<Failure<Uint8List>>().having(
            (failure) => failure.failure,
            'failure',
            const FileFailure(FileFailureReason.tooLarge),
          ),
        );
      });
    });

    test(
      'a count of iterations the format never writes is refused unworked',
      () async {
        final file = await _sealed(_entries(), passphrase: 'пароль');
        ByteData.sublistView(file, 10, 14).setUint32(0, 0xFFFFFFFF);
        final envelope = bytesOf(
          jsonEncode(<String, Object?>{
            BackupKeys.envelope: 1,
            BackupKeys.salt: base64.encode(List<int>.filled(16, 1)),
            BackupKeys.nonce: base64.encode(List<int>.filled(12, 2)),
            BackupKeys.mac: base64.encode(List<int>.filled(16, 3)),
            BackupKeys.data: base64.encode(const [4]),
            BackupKeys.iterations: 0x7FFFFFFF,
          }),
        );

        for (final broken in [file, envelope]) {
          expect(
            await refused(broken, passphrase: 'пароль'),
            const ConfigFailure(ConfigFailureReason.backupUnreadable),
          );
        }
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test('a JSON backup of an earlier build still opens', () async {
      final plain = bytesOf(jsonEncode(_entries()));

      expect((await opened(plain))[StorageKeys.defaultServerId], 'server-1');
    });
  });

  group('what goes in and what comes back', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late InMemorySecureStore networks;
    late InMemorySecureStore tiles;
    late BackupRepository repository;

    setUp(() {
      servers = InMemorySecureStore();
      policy = InMemorySecureStore();
      networks = InMemorySecureStore();
      tiles = InMemorySecureStore();
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: InMemorySecureStore(),
        networks: networks,
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: tiles,
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
    });

    Future<List<String>> restoredTiles(
      Map<String, Object?> entries, {
      required List<String> here,
      required bool replace,
    }) async {
      final elsewhere = InMemorySecureStore();
      await elsewhere.save({settingsTilesBackupKey: here});
      await BackupRepository(
        servers: InMemorySecureStore(),
        policy: InMemorySecureStore(),
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: elsewhere,
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      ).restore(entries, replace: replace);
      return switch (await elsewhere.load()) {
        Success(:final value) => readStringList(value, settingsTilesBackupKey),
        Failure() => fail('expected a document'),
      };
    }

    test('the settings tiles travel and replace the ones elsewhere', () async {
      await tiles.save({
        settingsTilesBackupKey: ['link.dns@small', 'status.server@wide'],
      });

      final entries = switch (await repository.collect()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };

      expect(describeBackup(entries).settingsTiles, 2);
      expect(
        await restoredTiles(
          entries,
          here: ['status.traffic@full'],
          replace: true,
        ),
        ['link.dns@small', 'status.server@wide'],
      );
    });

    test('adding keeps the tiles arranged here', () async {
      expect(
        await restoredTiles(
          {
            settingsTilesBackupKey: ['link.dns@small'],
          },
          here: ['status.traffic@full'],
          replace: false,
        ),
        ['status.traffic@full'],
      );
    });

    test(
      'adding the look takes only the choices made here not at all',
      () async {
        final look = InMemorySecureStore();
        await look.save({
          lookBackupKey: {
            'appearance.themeMode': {'string': 'light'},
          },
        });
        await BackupRepository(
          servers: InMemorySecureStore(),
          policy: InMemorySecureStore(),
          profiles: InMemorySecureStore(),
          networks: InMemorySecureStore(),
          icons: InMemorySecureStore(),
          awgSets: InMemorySecureStore(),
          xraySets: InMemorySecureStore(),
          providerRules: InMemorySecureStore(),
          tiles: InMemorySecureStore(),
          look: look,
          lookFiles: InMemorySecureStore(),
          copies: LocalCopies(InMemorySecureStore()),
        ).restore({
          lookBackupKey: {
            'appearance.themeMode': {'string': 'dark'},
            'appearance.accentHue': {'double': 210.0},
          },
        }, replace: false);

        final stored = switch (await look.load()) {
          Success(:final value) => readObject(value, lookBackupKey),
          Failure() => fail('expected a document'),
        };
        expect(stored, {
          'appearance.themeMode': {'string': 'light'},
          'appearance.accentHue': {'double': 210.0},
        });
      },
    );

    group('adding the look joins the own themes', () {
      Map<String, Object?> gallery(List<CustomTheme> themes) => {
        'appearance.customThemes': {
          'string': jsonEncode([
            for (final theme in themes) themeToJson(theme, withId: true),
          ]),
        },
      };

      Future<Map<String, Object?>> added(
        Map<String, Object?> here,
        Map<String, Object?> incoming,
      ) async {
        final look = InMemorySecureStore();
        await look.save({lookBackupKey: here});
        await BackupRepository(
          servers: InMemorySecureStore(),
          policy: InMemorySecureStore(),
          profiles: InMemorySecureStore(),
          networks: InMemorySecureStore(),
          icons: InMemorySecureStore(),
          awgSets: InMemorySecureStore(),
          xraySets: InMemorySecureStore(),
          providerRules: InMemorySecureStore(),
          tiles: InMemorySecureStore(),
          look: look,
          lookFiles: InMemorySecureStore(),
          copies: LocalCopies(InMemorySecureStore()),
        ).restore({lookBackupKey: incoming}, replace: false);
        return switch (await look.load()) {
          Success(:final value) => readObject(value, lookBackupKey),
          Failure() => fail('expected a document'),
        };
      }

      List<String> names(Map<String, Object?> look) => [
        for (final entry in jsonDecode(
          (look['appearance.customThemes'] as Map<String, Object?>)['string']!
              as String,
        ) as List<Object?>)
          (entry as Map<String, Object?>)['name']! as String,
      ];

      const lightHere = CustomTheme(
        id: 'custom:a',
        name: 'Day',
        colors: AppColors.light,
      );
      const darkThere = CustomTheme(
        id: 'custom:b',
        name: 'Night',
        colors: AppColors.dark,
      );

      test('a dark theme from the file joins a light one here', () async {
        final look = await added(
          {
            ...gallery([lightHere]),
            'appearance.lightTheme': {'string': 'custom:a'},
          },
          {
            ...gallery([darkThere]),
            'appearance.darkTheme': {'string': 'custom:b'},
          },
        );

        expect(names(look), ['Day', 'Night']);
        expect(look['appearance.lightTheme'], {'string': 'custom:a'});
        expect(look['appearance.darkTheme'], {'string': 'custom:b'});
      });

      test('adding the same file again leaves one copy of each', () async {
        final file = {
          ...gallery([darkThere]),
          'appearance.darkTheme': {'string': 'custom:b'},
        };
        final once = await added(gallery([lightHere]), file);
        final twice = await added(once, file);

        expect(names(twice), ['Day', 'Night']);
      });

      test(
        'another palette under a taken id is kept under a free one',
        () async {
          final look = await added(gallery([lightHere]), {
            ...gallery([
              const CustomTheme(
                id: 'custom:a',
                name: 'Other',
                colors: AppColors.dark,
              ),
            ]),
            'appearance.darkTheme': {'string': 'custom:a'},
          });

          expect(names(look), ['Day', 'Other']);
          expect(look['appearance.darkTheme'], {'string': 'custom:a-2'});
        },
      );

      test(
        'a slot naming a theme of the other brightness is dropped',
        () async {
          final look = await added({}, {
            ...gallery([darkThere]),
            'appearance.lightTheme': {'string': 'custom:b'},
          });

          expect(look.containsKey('appearance.lightTheme'), isFalse);
          expect(names(look), ['Night']);
        },
      );
    });

    test('a copy kept before a replace leaves the heavy files out', () async {
      final copies = LocalCopies(InMemorySecureStore());
      final files = InMemorySecureStore();
      await files.save({wallpaperBackupKey: 'AQID'});
      final repository = BackupRepository(
        servers: InMemorySecureStore(),
        policy: InMemorySecureStore(),
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: files,
        copies: copies,
      );

      await repository.keepCopy(LocalCopyReason.restoreReplaced);

      final kept = switch (await copies.read()) {
        Success(:final value) => value.single.entries,
        Failure() => fail('expected a copy'),
      };
      expect(kept.containsKey(wallpaperBackupKey), isFalse);
      final collected = switch (await repository.collect()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(collected[wallpaperBackupKey], 'AQID');
    });

    test('a file from before the tiles leaves them be', () async {
      expect(
        await restoredTiles(
          _entries(),
          here: ['link.dns@small'],
          replace: true,
        ),
        ['link.dns@small'],
      );
    });

    test('the trusted networks travel with everything else', () async {
      await networks.save(<String, Object?>{
        NetworkKeys.trustedNetworks: <String, Object?>{
          'networks': [
            <String, Object?>{'transport': 'wifi', 'subnet': '192.168.1.0/24'},
          ],
        },
      });

      final collected = await repository.collect();
      final entries = switch (collected) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(entries.containsKey(NetworkKeys.trustedNetworks), isTrue);

      final elsewhere = InMemorySecureStore();
      final elsewhereServers = InMemorySecureStore();
      final elsewherePolicy = InMemorySecureStore();
      await BackupRepository(
        servers: elsewhereServers,
        policy: elsewherePolicy,
        profiles: InMemorySecureStore(),
        networks: elsewhere,
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      ).restore(entries, replace: true);

      final restored = switch (await elsewhere.load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(restored.keys, [NetworkKeys.trustedNetworks]);
    });

    test('the accepted provider sets go where the servers go', () async {
      BackupRepository over(SecureStore rules) => BackupRepository(
        servers: InMemorySecureStore(),
        policy: InMemorySecureStore(),
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: rules,
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
      final here = InMemorySecureStore();
      await here.save({
        ProviderRulesKeys.accepted: {
          'kept': {'enabled': false},
          'only-here': {'enabled': true},
        },
      });
      final there = InMemorySecureStore();
      await there.save({
        ProviderRulesKeys.accepted: {
          'kept': {'enabled': true},
          'only-there': {'enabled': true},
        },
      });

      final entries = switch (await over(there)
          .collect(sections: {BackupSection.servers})) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      await over(here).restore(entries, replace: false);

      final merged = switch (await here.load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(merged[ProviderRulesKeys.accepted], {
        'kept': {'enabled': false},
        'only-here': {'enabled': true},
        'only-there': {'enabled': true},
      });
    });

    test('the marks of the sets on go with the servers and join the ones '
        'here', () async {
      BackupRepository over(SecureStore servers) => BackupRepository(
        servers: servers,
        policy: InMemorySecureStore(),
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
      final here = InMemorySecureStore();
      await here.save({
        StorageKeys.ruleSetsOn: ['only-here', 'both'],
      });
      final there = InMemorySecureStore();
      await there.save({
        StorageKeys.ruleSetsOn: ['both', 'only-there'],
      });

      final entries = switch (await over(there)
          .collect(sections: {BackupSection.servers})) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      await over(here).restore(entries, replace: false);

      final merged = switch (await here.load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect((merged[StorageKeys.ruleSetsOn]! as List).toSet(), {
        'only-here',
        'both',
        'only-there',
      });

      final unmarked = InMemorySecureStore();
      await over(unmarked).restore(entries, replace: false);
      final unknown = switch (await unmarked.load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(unknown.containsKey(StorageKeys.ruleSetsOn), isFalse);
    });

    test('both documents become one', () async {
      await servers.save(<String, Object?>{
        StorageKeys.defaultServerId: 'server-1',
      });
      await policy.save(<String, Object?>{
        PolicyKeys.policy: <String, Object?>{'rulesEnabled': true},
      });

      final collected = await repository.collect();

      final entries = (collected as Success<Map<String, Object?>>).value;
      expect(entries[StorageKeys.defaultServerId], 'server-1');
      expect(entries.containsKey(PolicyKeys.policy), isTrue);
    });

    test('restoring splits them back where they live', () async {
      await repository.restore(_entries(), replace: true);

      final storedServers =
          (await servers.load() as Success<Map<String, Object?>>).value;
      final storedPolicy =
          (await policy.load() as Success<Map<String, Object?>>).value;

      expect(storedServers[StorageKeys.defaultServerId], 'server-1');
      expect(storedServers.containsKey(PolicyKeys.policy), isFalse);
      expect(storedPolicy.containsKey(PolicyKeys.policy), isTrue);
      expect(storedPolicy.containsKey(StorageKeys.serversList), isFalse);
    });

    test('restoring replaces rather than merges', () async {
      await servers.save(<String, Object?>{
        StorageKeys.defaultServerId: 'old',
        StorageKeys.serversList: <Object?>['old server'],
      });

      await repository.restore(<String, Object?>{
        StorageKeys.defaultServerId: 'new',
      }, replace: true);

      final stored =
          (await servers.load() as Success<Map<String, Object?>>).value;
      expect(stored[StorageKeys.defaultServerId], 'new');
      expect(stored.containsKey(StorageKeys.serversList), isFalse);
    });

    test('a store that will not read stops the backup', () async {
      servers.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );

      final collected = await repository.collect();

      expect(collected, isA<Failure<Map<String, Object?>>>());
      expect(
        (collected as Failure<Map<String, Object?>>).failure,
        const StorageFailure(StorageFailureReason.unreadable),
      );
    });
  });

  group('adding a backup to what is here', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late InMemorySecureStore profiles;
    late InMemorySecureStore networks;
    late InMemorySecureStore tiles;
    late BackupRepository repository;

    setUp(() {
      servers = InMemorySecureStore();
      policy = InMemorySecureStore();
      profiles = InMemorySecureStore();
      networks = InMemorySecureStore();
      tiles = InMemorySecureStore();
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: profiles,
        networks: networks,
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: tiles,
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
    });

    Future<Map<String, Object?>> document(InMemorySecureStore store) async =>
        (await store.load() as Success<Map<String, Object?>>).value;

    test(
      'a profile only in the file is added, one here and its place stay',
      () async {
        await profiles.save(
          storedProfilesDocument(
            const SettingsProfiles(
              profiles: [SettingsProfile(id: 'p1', name: 'Here')],
              servers: {'s1': 'p1'},
            ),
          ),
        );

        await repository.restore(
          storedProfilesDocument(
            const SettingsProfiles(
              profiles: [
                SettingsProfile(id: 'p1', name: 'File'),
                SettingsProfile(id: 'p2', name: 'Abroad'),
              ],
              servers: {'s1': 'p2', 's2': 'p2'},
            ),
          ),
          replace: false,
          sections: {BackupSection.profiles},
        );

        final restored = readStoredProfiles(await document(profiles));
        expect(restored.profiles.map((profile) => profile.name), [
          'Here',
          'Abroad',
        ]);
        expect(restored.servers, {'s1': 'p1', 's2': 'p2'});
      },
    );

    test('a reset of the profiles leaves none', () async {
      await profiles.save(
        storedProfilesDocument(
          const SettingsProfiles(
            profiles: [SettingsProfile(id: 'p1', name: 'Here')],
          ),
        ),
      );

      final reset = await repository.resetSections({BackupSection.profiles});

      expect(reset.reset, {BackupSection.profiles});
      expect(readStoredProfiles(await document(profiles)).profiles, isEmpty);
    });

    test('a server the file names is added beside the ones here', () async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{storedServerIdKey: 'here', 'description': 'Берлин'},
        ],
        StorageKeys.defaultServerId: 'here',
      });

      await repository.restore(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{
            storedServerIdKey: 'here',
            'description': 'Другое имя',
          },
          <String, Object?>{
            storedServerIdKey: 'there',
            'description': 'Амстердам',
          },
        ],
        StorageKeys.defaultServerId: 'there',
      }, replace: false);

      final stored = readObjectList(
        await document(servers),
        StorageKeys.serversList,
      );
      expect(
        [for (final entry in stored) readString(entry, 'description')],
        ['Берлин', 'Амстердам'],
      );
      expect(
        (await document(servers))[StorageKeys.defaultServerId],
        'here',
        reason: 'the file chose the session for a device that had chosen one',
      );
    });

    test('a copy of the original added twice brings each server once, its '
        'default chosen', () async {
      const entries = <String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{
            originalServerIdKey: 'one',
            'description': 'Берлин',
          },
          <String, Object?>{
            originalServerIdKey: 'two',
            'description': 'Амстердам',
          },
        ],
        StorageKeys.defaultServerId: 'two',
      };

      await repository.restore(entries, replace: false);
      await repository.restore(entries, replace: false);

      final snapshot = switch (await ServersRepository(servers).load()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('$failure'),
      };
      expect(
        [for (final server in snapshot.servers) server.name],
        ['Берлин', 'Амстердам'],
      );
      expect(snapshot.activeServer?.name, 'Амстердам');
    });

    test('the groups of the file join the ones here', () async {
      await servers.save(<String, Object?>{
        StorageKeys.serversCatalog: encodeServerCatalog(
          const ServerCatalog([
            GroupEntry(ServerGroup(id: 'work', name: 'Работа')),
          ]),
        ),
      });

      await repository.restore(<String, Object?>{
        StorageKeys.serversCatalog: encodeServerCatalog(
          const ServerCatalog([
            GroupEntry(ServerGroup(id: 'work', name: 'Другое имя')),
            GroupEntry(ServerGroup(id: 'home', name: 'Дом')),
          ]),
        ),
      }, replace: false);

      expect(
        decodeServerCatalog(
          await document(servers),
          StorageKeys.serversCatalog,
        ).groups.map((group) => group.name),
        ['Работа', 'Дом'],
      );
    });

    test('a group here gains the servers new to it from the file, and a '
        'server here keeps its place', () async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{storedServerIdKey: 'a'},
          <String, Object?>{storedServerIdKey: 'c'},
        ],
        StorageKeys.serversCatalog: encodeServerCatalog(
          const ServerCatalog([
            GroupEntry(
              ServerGroup(id: 'work', name: 'Работа', serverIds: ['a']),
            ),
            ServerEntry('c'),
          ]),
        ),
      });

      await repository.restore(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{storedServerIdKey: 'a'},
          <String, Object?>{storedServerIdKey: 'b'},
          <String, Object?>{storedServerIdKey: 'c'},
        ],
        StorageKeys.serversCatalog: encodeServerCatalog(
          const ServerCatalog([
            GroupEntry(
              ServerGroup(
                id: 'work',
                name: 'Работа',
                serverIds: ['a', 'b', 'c'],
              ),
            ),
          ]),
        ),
      }, replace: false);

      final catalog = decodeServerCatalog(
        await document(servers),
        StorageKeys.serversCatalog,
      ).normalizedFor(['a', 'b', 'c']);
      expect(catalog.groupWithId('work')?.serverIds, ['a', 'b']);
      expect(catalog.placeOf('c'), (groupId: null, index: 1));
    });

    test(
      'a server of a later format version is left out and counted',
      () async {
        final restored = await repository.restore(<String, Object?>{
          StorageKeys.serversList: <Object?>[
            <String, Object?>{'description': 'Берлин', 'format_version': 1},
            <String, Object?>{'description': 'Амстердам', 'format_version': 2},
            <String, Object?>{'description': 'Рига'},
          ],
        }, replace: false);

        expect((restored as Success<int>).value, 1);
        expect(
          [
            for (final entry in readObjectList(
              await document(servers),
              StorageKeys.serversList,
            ))
              readString(entry, 'description'),
          ],
          ['Берлин', 'Рига'],
        );
      },
    );

    test(
      'a device that never chose a session takes the one in the file',
      () async {
        await repository.restore(<String, Object?>{
          StorageKeys.defaultServerId: 'there',
        }, replace: false);

        expect((await document(servers))[StorageKeys.defaultServerId], 'there');
      },
    );

    test('the favorites travel with the rules and are joined, '
        'those here first', () async {
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            favorites: ['example.ru', '198.51.100.7'],
            controlRoutes: const {'example.ru': RuleDirection.bypass},
          ),
        ),
      });
      final collected = (await repository.collect(
        sections: {BackupSection.rules},
      ) as Success<Map<String, Object?>>).value;
      expect(readStoredPolicy(collected).favorites, [
        'example.ru',
        '198.51.100.7',
      ]);

      await repository.restore(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            favorites: [
              'example.com',
              'example.ru',
              for (var index = 0; index < favoritesLimit; index++)
                'site$index.example',
            ],
            controlRoutes: const {
              'example.com': RuleDirection.tunnel,
              'example.ru': RuleDirection.block,
            },
          ),
        ),
      }, replace: false);

      expect(readStoredPolicy(await document(policy)).controlRoutes, {
        'example.ru': RuleDirection.bypass,
        'example.com': RuleDirection.tunnel,
      });
      final stored = readStoredPolicy(await document(policy)).favorites;
      expect(stored.take(3), ['example.ru', '198.51.100.7', 'example.com']);
      expect(stored, hasLength(favoritesLimit));
    });

    test('rules are folded in and the settings around them stay', () async {
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rules: [
              TrafficRule(
                kind: RuleKind.domain,
                value: 'example.ru',
                direction: RuleDirection.bypass,
              ),
            ],
            appsMode: AppsMode.onlyListed,
            appPackages: ['com.bank.app'],
          ),
        ),
      });

      await repository.restore(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rules: [
              TrafficRule(
                kind: RuleKind.domain,
                value: 'example.com',
                direction: RuleDirection.tunnel,
              ),
            ],
            appPackages: ['org.example.browser'],
            killSwitch: KillSwitchMode.strict,
          ),
        ),
      }, replace: false);

      final stored = readStoredPolicy(await document(policy));
      expect(
        [for (final rule in stored.rules) rule.value],
        ['example.ru', 'example.com'],
      );
      expect(stored.appPackages, ['com.bank.app', 'org.example.browser']);
      expect(stored.appsMode, AppsMode.onlyListed);
      expect(
        stored.killSwitch,
        KillSwitchMode.off,
        reason: 'a kill switch rode in under «add»',
      );
    });

    test('the settings of the original are folded in as a policy', () async {
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rules: [
              TrafficRule(
                kind: RuleKind.domain,
                value: 'example.ru',
                direction: RuleDirection.bypass,
              ),
            ],
          ),
        ),
      });

      await repository.restore(<String, Object?>{
        LegacyPolicyKeys.routeMode: 2,
        LegacyPolicyKeys.exceptSites: <String, Object?>{
          'example.com': <Object?>[],
        },
      }, replace: false);

      final stored = readStoredPolicy(await document(policy));
      expect(
        [for (final rule in stored.rules) rule.value],
        ['example.ru', 'example.com'],
      );
    });

    test('the trusted networks gain the ones they did not have', () async {
      const here = NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '192.168.1.0/24',
      );
      const elsewhere = NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '10.0.0.0/24',
      );
      await networks.save(<String, Object?>{
        NetworkKeys.trustedNetworks: encodeTrustedNetworks(const [
          TrustedNetwork(fingerprint: here, label: 'Дом'),
        ]),
      });

      await repository.restore(<String, Object?>{
        NetworkKeys.trustedNetworks: encodeTrustedNetworks(const [
          TrustedNetwork(fingerprint: here, label: 'Другое имя'),
          TrustedNetwork(fingerprint: elsewhere, label: 'Офис'),
        ]),
      }, replace: false);

      final stored = decodeTrustedNetworks(
        readObject(await document(networks), NetworkKeys.trustedNetworks),
      );
      expect([for (final network in stored) network.title], ['Дом', 'Офис']);
    });

    test(
      'the server chosen for a network outlives a merge of networks',
      () async {
        const home = NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
        );
        const office = NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '10.0.0.0/24',
        );
        final rules = TrustedNetworksRepository(networks);
        await rules.change(
          (rules) => (
            trusted: rules.trusted,
            servers: const [
              NetworkServerRule(
                transport: NetworkTransport.wifi,
                fingerprint: home,
                serverId: 'here',
              ),
            ],
          ),
        );

        await repository.restore(<String, Object?>{
          NetworkKeys.trustedNetworks: <String, Object?>{
            ...encodeTrustedNetworks(const [
              TrustedNetwork(fingerprint: office, label: 'Офис'),
            ]),
            NetworkKeys.servers: encodeNetworkServers(const [
              NetworkServerRule(
                transport: NetworkTransport.wifi,
                fingerprint: home,
                serverId: 'there',
              ),
              NetworkServerRule(
                transport: NetworkTransport.wifi,
                fingerprint: office,
                serverId: 'office',
              ),
            ]),
          },
        }, replace: false);

        final stored = (await rules.loadAll() as Success<NetworkRules>).value;
        expect(
          [for (final rule in stored.servers) rule.serverId],
          ['here', 'office'],
        );
        expect(stored.trusted.single.label, 'Офис');
      },
    );
  });

  group('restoring part of a backup', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late BackupRepository repository;

    setUp(() {
      servers = InMemorySecureStore();
      policy = InMemorySecureStore();
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
    });

    Future<Map<String, Object?>> document(InMemorySecureStore store) async =>
        (await store.load() as Success<Map<String, Object?>>).value;

    /// The original's flat settings: a name and an address past the tunnel.
    Map<String, Object?> original() => <String, Object?>{
      StorageKeys.serversList: <Object?>[
        <String, Object?>{
          storedServerIdKey: 'there',
          'description': 'Амстердам',
        },
      ],
      LegacyPolicyKeys.sitesEnabled: true,
      LegacyPolicyKeys.routeMode: 2,
      LegacyPolicyKeys.exceptSites: <String, Object?>{
        'example.ru': <Object?>['198.51.100.7'],
        '203.0.113.7': '',
      },
      LegacyPolicyKeys.forwardApps: <Object?>[
        <String, Object?>{'packageName': 'com.example.bank'},
      ],
    };

    test('it is counted the way the question names it', () {
      final contents = describeBackup(original());

      expect(contents.servers, 1);
      expect(contents.rules.map((rule) => rule.displayValue), [
        'example.ru',
        '203.0.113.7/32',
      ]);
      expect(contents.names, 1);
      expect(contents.addresses, 1);
      expect(contents.policy, isTrue);
      expect(contents.trustedNetworks, 0);
    });

    test('a part left unticked is not touched, even by «replace»', () async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          <String, Object?>{storedServerIdKey: 'here', 'description': 'Берлин'},
        ],
      });
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            appPackages: ['org.mozilla.firefox'],
            killSwitch: KillSwitchMode.strict,
          ),
        ),
      });

      await repository.restore(
        original(),
        replace: true,
        sections: {BackupSection.rules},
      );

      expect(
        readObjectList(
          await document(servers),
          StorageKeys.serversList,
        ).map((entry) => readString(entry, 'description')),
        ['Берлин'],
      );
      final stored = readStoredPolicy(await document(policy));
      expect(stored.rules, hasLength(2));
      expect(stored.appPackages, ['org.mozilla.firefox']);
      expect(stored.killSwitch, KillSwitchMode.strict);
    });

    test('the addresses stay behind when only the names are taken', () async {
      await repository.restore(
        original(),
        replace: false,
        sections: {BackupSection.rules},
        keepRule: (rule) => rule.kind.aboutAName,
      );

      final stored = readStoredPolicy(await document(policy));
      expect(stored.rules.map((rule) => rule.value), ['example.ru']);
      expect(
        stored.rulesEnabled,
        isFalse,
        reason: '«add» keeps the switch as it was here',
      );
    });

    test('what is new is filed under a category of its own', () async {
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rules: [
              TrafficRule(
                kind: RuleKind.zone,
                value: 'example.ru',
                direction: RuleDirection.tunnel,
              ),
            ],
          ),
        ),
      });
      const imported = RuleGroup(id: 'imported', name: 'Import');

      await repository.restore(original(), replace: false, into: imported);

      final stored = readStoredPolicy(await document(policy));
      expect(stored.groups, [imported]);
      expect(stored.rules.map((rule) => (rule.value, rule.groupId)), [
        ('example.ru', null),
        ('203.0.113.7/32', 'imported'),
      ]);

      await repository.restore(
        original(),
        replace: false,
        into: const RuleGroup(id: 'again', name: 'Import'),
      );
      expect(readStoredPolicy(await document(policy)).groups, [
        imported,
      ], reason: 'a second import with nothing new left an empty category');
    });
  });

  group('saving part of what is here', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late BackupRepository repository;

    setUp(() async {
      servers = InMemorySecureStore();
      policy = InMemorySecureStore();
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
      await servers.save(_entries());
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rules: [
              TrafficRule(
                kind: RuleKind.domain,
                value: 'example.ru',
                direction: RuleDirection.bypass,
              ),
            ],
            killSwitch: KillSwitchMode.strict,
          ),
        ),
      });
    });

    Future<Map<String, Object?>> collected(Set<BackupSection> sections) async =>
        (await repository.collect(
          sections: sections,
        ) as Success<Map<String, Object?>>).value;

    test('everything carries no list of what it holds', () async {
      final all = await collected({...BackupSection.values});

      expect(all.containsKey(backupSectionsKey), isFalse);
      expect(heldSections(all), {...BackupSection.values});
    });

    test('a section left out is not in the file', () async {
      final rules = await collected({BackupSection.rules});

      expect(rules.containsKey(StorageKeys.serversList), isFalse);
      expect(heldSections(rules), {BackupSection.rules});
      final saved = readStoredPolicy(rules);
      expect([for (final rule in saved.rules) rule.value], ['example.ru']);
      expect(
        saved.killSwitch,
        TrafficPolicy().killSwitch,
        reason: 'a part not chosen goes as a new installation has it',
      );
    });

    test('a category filled from a list goes as its address alone', () async {
      final group = RuleGroup.named(
        'Public',
        source: RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
          schedule: RuleSourceSchedule.weekly,
          viaTunnel: true,
          updatedAt: DateTime(2026, 12, 1),
          lists: [RuleListFile(digest: 'a' * 64, names: 1)],
        ),
      );
      final fetched = TrafficPolicy(
        groups: [group],
        rules: [
          TrafficRule(
            kind: RuleKind.list,
            value: 'a' * 64,
            direction: RuleDirection.bypass,
            groupId: group.id,
            table: 'b' * 64,
          ),
          TrafficRule(
            kind: RuleKind.ip,
            value: '203.0.113.0/24',
            direction: RuleDirection.bypass,
            groupId: group.id,
          ),
          const TrafficRule(
            kind: RuleKind.domain,
            value: 'example.ru',
            direction: RuleDirection.bypass,
          ),
        ],
      );
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(fetched),
      });
      final profiles = InMemorySecureStore(
        entries: storedProfilesDocument(
          SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'abroad',
                name: 'Abroad',
                rules: fetched.session.rules,
              ),
            ],
          ),
        ),
      );
      final all =
          (await BackupRepository(
                    servers: servers,
                    policy: policy,
                    profiles: profiles,
                    networks: InMemorySecureStore(),
                    icons: InMemorySecureStore(),
                    awgSets: InMemorySecureStore(),
                    xraySets: InMemorySecureStore(),
                    providerRules: InMemorySecureStore(),
                    tiles: InMemorySecureStore(),
                    look: InMemorySecureStore(),
                    lookFiles: InMemorySecureStore(),
                    copies: LocalCopies(InMemorySecureStore()),
                  ).collect()
                  as Success<Map<String, Object?>>)
              .value;

      final saved = readStoredPolicy(all);
      expect(
        saved.groups.single.source,
        const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
          schedule: RuleSourceSchedule.weekly,
          viaTunnel: true,
        ),
      );
      expect([for (final rule in saved.rules) rule.value], ['example.ru']);
      final copy = readStoredProfiles(all).profiles.single.rules;
      expect(copy?.groups.single.source?.lists, isEmpty);
      expect(copy?.rules.map((rule) => rule.value), ['example.ru']);
      expect(describeBackup(all).sources, 1);
    });

    test('a part the file does not hold is not restored over', () async {
      final rules = await collected({BackupSection.rules});
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(killSwitch: KillSwitchMode.strict),
        ),
      });

      await repository.restore(rules, replace: true);

      final stored = readStoredPolicy(
        (await policy.load() as Success<Map<String, Object?>>).value,
      );
      expect(stored.killSwitch, KillSwitchMode.strict);
      expect([for (final rule in stored.rules) rule.value], ['example.ru']);
      final kept =
          (await servers.load() as Success<Map<String, Object?>>).value;
      expect(
        readObjectList(kept, StorageKeys.serversList),
        isNotEmpty,
        reason: 'the servers were not in the file at all',
      );
      expect(kept.containsKey(backupSectionsKey), isFalse);
    });
  });

  group('pictures chosen as icons', () {
    final server = '$iconImageKeyPrefix${'a' * 64}';
    final category = '$iconImageKeyPrefix${'b' * 64}';
    final appGroup = '$iconImageKeyPrefix${'c' * 64}';
    final nobodys = '$iconImageKeyPrefix${'d' * 64}';
    late InMemorySecureStore icons;
    late BackupRepository repository;

    PictureIcon worn(String key) =>
        PictureIcon(key.substring(iconImageKeyPrefix.length));

    setUp(() async {
      icons = InMemorySecureStore(
        entries: {
          for (final key in [server, category, appGroup, nobodys]) key: 'AA==',
        },
      );
      repository = BackupRepository(
        servers: InMemorySecureStore(
          entries: <String, Object?>{
            StorageKeys.serversList: <Object?>[
              <String, Object?>{
                'description': 'Берлин',
                serverIconKey: worn(server).storedValue,
              },
            ],
          },
        ),
        profiles: InMemorySecureStore(),
        policy: InMemorySecureStore(
          entries: <String, Object?>{
            PolicyKeys.policy: encodeTrafficPolicy(
              TrafficPolicy(
                groups: [
                  RuleGroup(id: 'g1', name: 'Work', icon: worn(category)),
                ],
                appGroups: [
                  AppGroup(id: 'a1', name: 'Banks', icon: worn(appGroup)),
                ],
              ),
            ),
          },
        ),
        networks: InMemorySecureStore(),
        icons: icons,
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
    });

    Future<Map<String, Object?>> collected(Set<BackupSection> sections) async =>
        (await repository.collect(
          sections: sections,
        ) as Success<Map<String, Object?>>).value;

    Iterable<String> picturesIn(Map<String, Object?> entries) =>
        entries.keys.where((key) => key.startsWith(iconImageKeyPrefix));

    test('a category only a profile holds brings its picture', () async {
      final profiled = '$iconImageKeyPrefix${'e' * 64}';
      await icons.save({nobodys: 'AA==', profiled: 'AA=='});
      await repository.profiles.save(
        storedProfilesDocument(
          SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'p1',
                name: 'Travel',
                icon: worn(profiled),
                rules: SessionRules(
                  groups: [
                    RuleGroup(id: 'g9', name: 'Maps', icon: worn(profiled)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

      expect(picturesIn(await collected({BackupSection.profiles})), [profiled]);
      expect(picturesIn(await collected({BackupSection.rules})), isEmpty);
    });

    Future<Iterable<String>> stored() async =>
        picturesIn((await icons.load() as Success<Map<String, Object?>>).value);

    test('each section carries the pictures it wears and no other', () async {
      expect(picturesIn(await collected({BackupSection.servers})), [server]);
      expect(picturesIn(await collected({BackupSection.rules})), [category]);
      expect(picturesIn(await collected({BackupSection.apps})), [appGroup]);
      expect(picturesIn(await collected({BackupSection.dns})), isEmpty);
      expect(
        picturesIn(await collected({...BackupSection.values})),
        unorderedEquals([server, category, appGroup]),
        reason: 'a picture nobody wears is left behind',
      );
    });

    test('the look brings the picture of the connect button', () async {
      await repository.look.save({
        lookBackupKey: {
          connectButtonPictureKey: {'string': worn(nobodys).storedValue},
        },
      });

      final look = await collected({BackupSection.look});
      expect(picturesIn(look), [nobodys]);
      expect(picturesIn(await collected({BackupSection.rules})), [category]);

      await icons.save(const {});
      await repository.restore(look, replace: false);
      expect(await stored(), [nobodys]);
    });

    test(
      'a file without servers still brings a category its picture',
      () async {
        final rules = await collected({BackupSection.rules});
        await icons.save(const {});

        await repository.restore(rules, replace: false);

        expect(await stored(), [category]);
      },
    );

    test(
      'restoring over what is here keeps the pictures the file lacks',
      () async {
        final servers = await collected({...BackupSection.values})
          ..remove(category)
          ..remove(appGroup);

        await repository.restore(
          servers,
          replace: true,
          sections: {BackupSection.servers},
        );

        expect(await stored(), containsAll([server, category, appGroup]));
      },
    );
  });

  group('resetting sections', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late InMemorySecureStore networks;
    late InMemorySecureStore kept;
    late BackupRepository repository;

    setUp(() async {
      servers = InMemorySecureStore(entries: _entries());
      policy = InMemorySecureStore();
      networks = InMemorySecureStore();
      kept = InMemorySecureStore();
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: InMemorySecureStore(),
        networks: networks,
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(kept),
      );
      await policy.save(<String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            appPackages: ['org.mozilla.firefox'],
            primaryDns: '9.9.9.9',
            killSwitch: KillSwitchMode.strict,
            favorites: ['example.com'],
          ),
        ),
      });
      await networks.save(<String, Object?>{
        NetworkKeys.trustedNetworks: encodeTrustedNetworks(const [
          TrustedNetwork(
            fingerprint: NetworkFingerprint(
              transport: NetworkTransport.wifi,
              subnet: '192.168.1.0/24',
            ),
            label: 'Дом',
          ),
        ]),
      });
    });

    Future<Map<String, Object?>> document(InMemorySecureStore store) async =>
        (await store.load() as Success<Map<String, Object?>>).value;

    test('a ticked section is as new, the rest and the servers stay', () async {
      final fresh = readStoredPolicy(const {});

      final reset = await repository.resetSections({
        BackupSection.killSwitch,
        BackupSection.apps,
      });

      expect(reset.failure, isNull);
      expect(reset.reset, {BackupSection.killSwitch, BackupSection.apps});
      final stored = readStoredPolicy(await document(policy));
      expect(stored.killSwitch, fresh.killSwitch);
      expect(stored.appPackages, fresh.appPackages);
      expect(stored.primaryDns, '9.9.9.9');
      expect(await document(servers), _entries());
      expect(
        decodeTrustedNetworks(
          readObject(await document(networks), NetworkKeys.trustedNetworks),
        ),
        hasLength(1),
      );
    });

    test(
      'the favorites go with the rules and stay with anything else',
      () async {
        await repository.resetSections({BackupSection.apps});
        expect(readStoredPolicy(await document(policy)).favorites, [
          'example.com',
        ]);

        await repository.resetSections({BackupSection.rules});
        expect(readStoredPolicy(await document(policy)).favorites, isEmpty);
      },
    );

    test('the trusted networks are emptied when ticked', () async {
      await repository.resetSections({BackupSection.trustedNetworks});

      expect(
        decodeTrustedNetworks(
          readObject(await document(networks), NetworkKeys.trustedNetworks),
        ),
        isEmpty,
      );
    });

    test('the servers chosen per network outlive the networks reset', () async {
      final rules = TrustedNetworksRepository(networks);
      await rules.change(
        (rules) => (
          trusted: rules.trusted,
          servers: const [
            NetworkServerRule(
              transport: NetworkTransport.cellular,
              serverId: 'a',
            ),
          ],
        ),
      );

      await repository.resetSections({BackupSection.trustedNetworks});

      final stored = (await rules.loadAll() as Success<NetworkRules>).value;
      expect(stored.trusted, isEmpty);
      expect(stored.servers.single.serverId, 'a');
    });

    test('a copy of what was there is kept first', () async {
      await repository.resetSections({BackupSection.rules});

      final [copy] =
          (await LocalCopies(kept).read() as Success<List<LocalCopy>>).value;
      expect(copy.reason, LocalCopyReason.beforeReset);
      expect(readStoredPolicy(copy.entries).killSwitch, KillSwitchMode.strict);
    });

    test('a refusal after the policy names what was reset', () async {
      networks.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final reset = await repository.resetSections({
        BackupSection.dns,
        BackupSection.trustedNetworks,
      });

      expect(reset.failure, isA<StorageFailure>());
      expect(reset.reset, {BackupSection.dns});
      expect(
        readStoredPolicy(await document(policy)).primaryDns,
        readStoredPolicy(const {}).primaryDns,
      );
    });

    test('the rest of a reset keeps no second copy', () async {
      networks.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      await repository.resetSections({
        BackupSection.rules,
        BackupSection.trustedNetworks,
      });
      networks.saveFailure = null;

      final rest = await repository.resetSections({
        BackupSection.trustedNetworks,
      }, copyFirst: false);

      expect(rest.failure, isNull);
      expect(
        (await LocalCopies(kept).read() as Success<List<LocalCopy>>).value,
        hasLength(1),
      );
    });

    test('nothing to reset keeps no copy', () async {
      await repository.resetSections(const {});

      expect(
        (await LocalCopies(kept).read() as Success<List<LocalCopy>>).value,
        isEmpty,
      );
    });
  });

  group('saved setting sets', () {
    late InMemorySecureStore awgSets;
    late InMemorySecureStore xraySets;
    late BackupRepository repository;

    setUp(() {
      awgSets = InMemorySecureStore();
      xraySets = InMemorySecureStore();
      repository = BackupRepository(
        servers: InMemorySecureStore(),
        policy: InMemorySecureStore(),
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: awgSets,
        xraySets: xraySets,
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(InMemorySecureStore()),
      );
    });

    SavedXraySet xraySet(String id, String name) => SavedXraySet(
      id: id,
      name: name,
      createdAt: DateTime.utc(2026, 10, 17),
      settings: const {XraySettingKeys.transport: 'xhttp'},
    );

    Future<void> keep({
      List<String> awg = const [],
      List<SavedXraySet> xray = const [],
    }) async {
      var awgList = SavedAwgSets.empty;
      for (final name in awg) {
        awgList = awgList.saved(name, const {ConfigKeys.junkPacketCount: '4'});
      }
      await SavedAwgSetsRepository(awgSets).save(awgList);
      var xrayList = SavedXraySets.empty;
      for (final set in xray) {
        xrayList = xrayList.saved(set);
      }
      await SavedXraySetsRepository(xraySets).save(xrayList);
    }

    Future<List<String>> awgNames() async =>
        (await SavedAwgSetsRepository(awgSets).load() as Success<SavedAwgSets>)
            .value
            .sets
            .map((set) => set.name)
            .toList();

    Future<List<String>> xrayNames() async =>
        (await SavedXraySetsRepository(xraySets).load()
                as Success<SavedXraySets>)
            .value
            .sets
            .map((set) => set.name)
            .toList();

    test('both kinds go into the file and are counted together', () async {
      await keep(awg: ['дом'], xray: [xraySet('a', 'XHTTP CDN')]);

      final entries =
          (await repository.collect() as Success<Map<String, Object?>>).value;

      expect(describeBackup(entries).settingSets, 2);
    });

    test(
      'adding keeps a set of ours over one of the file under its name',
      () async {
        await keep(awg: ['дом'], xray: [xraySet('a', 'наш')]);
        final file = <String, Object?>{
          ...await _setsOf(
            awg: ['дом', 'работа'],
            xray: [xraySet('a', 'их'), xraySet('b', 'второй')],
          ),
        };

        await repository.restore(
          file,
          replace: false,
          sections: {BackupSection.settingSets},
        );

        expect(await awgNames(), ['дом', 'работа']);
        expect(await xrayNames(), ['наш', 'второй']);
      },
    );

    test('left unticked, the sets here stay as they are', () async {
      await keep(awg: ['дом']);

      await repository.restore(
        await _setsOf(awg: ['работа']),
        replace: true,
        sections: {BackupSection.servers},
      );

      expect(await awgNames(), ['дом']);
    });
  });

  group('local copies', () {
    late InMemorySecureStore servers;
    late InMemorySecureStore policy;
    late InMemorySecureStore kept;
    late DateTime clock;
    late BackupRepository repository;

    setUp(() {
      servers = InMemorySecureStore(entries: _entries());
      policy = InMemorySecureStore();
      kept = InMemorySecureStore();
      clock = DateTime.utc(2026, 9, 24, 12);
      repository = BackupRepository(
        servers: servers,
        policy: policy,
        profiles: InMemorySecureStore(),
        networks: InMemorySecureStore(),
        icons: InMemorySecureStore(),
        awgSets: InMemorySecureStore(),
        xraySets: InMemorySecureStore(),
        providerRules: InMemorySecureStore(),
        tiles: InMemorySecureStore(),
        look: InMemorySecureStore(),
        lookFiles: InMemorySecureStore(),
        copies: LocalCopies(kept),
        now: () => clock,
      );
    });

    Future<List<LocalCopy>> copies() async =>
        (await LocalCopies(kept).read() as Success<List<LocalCopy>>).value;

    test('a copy holds what was stored and why it was taken', () async {
      await repository.keepCopy(
        LocalCopyReason.serverDeleted,
        subject: 'Берлин',
      );

      final [copy] = await copies();
      expect(copy.takenAt, clock);
      expect(copy.reason, LocalCopyReason.serverDeleted);
      expect(copy.subject, 'Берлин');
      expect(copy.entries[StorageKeys.defaultServerId], 'server-1');
    });

    test('only the newest five are kept, newest first', () async {
      for (var hour = 0; hour < 7; hour++) {
        clock = DateTime.utc(2026, 9, 24, hour);
        await repository.keepCopy(LocalCopyReason.serverDeleted);
      }

      expect(
        [for (final copy in await copies()) copy.takenAt.hour],
        [6, 5, 4, 3, 2],
      );
    });

    test('replacing everything keeps what it replaces', () async {
      await repository.restore(<String, Object?>{
        StorageKeys.defaultServerId: 'server-2',
      }, replace: true);

      final [copy] = await copies();
      expect(copy.reason, LocalCopyReason.restoreReplaced);
      expect(copy.entries[StorageKeys.defaultServerId], 'server-1');
    });

    group('a replacing restore that failed on the rules', () {
      final incoming = <String, Object?>{
        StorageKeys.defaultServerId: 'server-2',
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(primaryDns: '9.9.9.9'),
        ),
      };

      setUp(() async {
        policy.saveFailure = const StorageFailure(
          StorageFailureReason.writeFailed,
        );
        await repository.restore(incoming, replace: true);
        clock = clock.add(const Duration(minutes: 1));
      });

      Future<List<Object?>> defaultsKept() async => [
        for (final copy in await copies())
          copy.entries[StorageKeys.defaultServerId],
      ];

      test('keeps no copy of its half when tried again', () async {
        await repository.restore(incoming, replace: true);
        policy.saveFailure = null;
        clock = clock.add(const Duration(minutes: 1));
        final restored = await repository.restore(incoming, replace: true);

        expect(restored, isA<Success<int>>());
        expect(await defaultsKept(), ['server-1']);
      });

      test('keeps what was edited since', () async {
        await servers.save({StorageKeys.defaultServerId: 'server-3'});
        await repository.restore(incoming, replace: true);

        expect(await defaultsKept(), ['server-3', 'server-1']);
      });

      test('keeps its half once the first copy is deleted', () async {
        await repository.deleteCopies(await copies());
        await repository.restore(incoming, replace: true);

        expect(await defaultsKept(), ['server-2']);
      });

      test('is forgotten once it went through', () async {
        policy.saveFailure = null;
        await repository.restore(incoming, replace: true);
        clock = clock.add(const Duration(minutes: 1));
        await repository.restore(incoming, replace: true);

        expect(await defaultsKept(), ['server-2', 'server-1']);
      });
    });

    test('adding to what is here keeps no copy', () async {
      await repository.restore(<String, Object?>{
        StorageKeys.defaultServerId: 'server-2',
      }, replace: false);

      expect(await copies(), isEmpty);
    });

    test('a copy that cannot be kept does not stop the restore', () async {
      kept.saveFailure = const StorageFailure(StorageFailureReason.writeFailed);

      final restored = await repository.restore(<String, Object?>{
        StorageKeys.defaultServerId: 'server-2',
      }, replace: true);

      expect(restored, isA<Success<int>>());
      expect(
        readString(
          (await servers.load() as Success<Map<String, Object?>>).value,
          StorageKeys.defaultServerId,
        ),
        'server-2',
      );
    });

    test('one copy can be deleted, leaving the rest', () async {
      clock = DateTime.utc(2026, 9, 24, 1);
      await repository.keepCopy(
        LocalCopyReason.serverDeleted,
        subject: 'Берлин',
      );
      clock = DateTime.utc(2026, 9, 24, 2);
      await repository.keepCopy(LocalCopyReason.serverDeleted, subject: 'Рига');

      final before = await copies();
      expect(before, hasLength(2));

      await repository.deleteCopies([before.first]);

      expect([for (final copy in await copies()) copy.subject], ['Берлин']);
    });
  });
}

/// A backup file holding only setting sets, as another device collects them.
Future<Map<String, Object?>> _setsOf({
  List<String> awg = const [],
  List<SavedXraySet> xray = const [],
}) async {
  final awgStore = InMemorySecureStore();
  final xrayStore = InMemorySecureStore();
  var awgList = SavedAwgSets.empty;
  for (final name in awg) {
    awgList = awgList.saved(name, const {ConfigKeys.junkPacketCount: '4'});
  }
  await SavedAwgSetsRepository(awgStore).save(awgList);
  var xrayList = SavedXraySets.empty;
  for (final set in xray) {
    xrayList = xrayList.saved(set);
  }
  await SavedXraySetsRepository(xrayStore).save(xrayList);
  return <String, Object?>{
    ...(await awgStore.load() as Success<Map<String, Object?>>).value,
    ...(await xrayStore.load() as Success<Map<String, Object?>>).value,
  };
}
