import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/data/settings/preference_stores.dart';
import 'package:verqis_client/features/settings/settings_tile.dart';
import 'package:verqis_client/features/settings/settings_tiles_providers.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/look_preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_codec.dart';
import 'package:verqis_client/data/backup/backup_repository.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:verqis_client/data/backup/webdav_account.dart';
import 'package:verqis_client/data/backup/webdav_client.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/features/settings/webdav_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_selection_bar.dart';
import 'package:verqis_client/features/settings/backup_parts.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/settings/backup_screen.dart';
import 'package:verqis_client/shared/widgets/app_section.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/platform/television_system_channel.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

/// A backup file as the screen reads it: plain JSON, one server in it.
String _backupOf(String id, String name) => jsonEncode(<String, Object?>{
  StorageKeys.serversList: <Object?>[
    <String, Object?>{
      storedServerIdKey: id,
      'description': name,
      'hostName': '203.0.113.9',
      'userName': 'root',
    },
  ],
  StorageKeys.defaultServerId: id,
});

/// One folder in memory.
final class FakeWebDavClient implements WebDavClient {
  Uint8List? stored;
  DateTime? writtenAt;
  AppFailure? refusal;

  /// The storage carries files and gives no date of them.
  bool dateless = false;

  /// Until then no date is given.
  Future<void>? dateHeldBy;

  int checks = 0;
  int uploads = 0;

  /// A certificate the system does not vouch for, or null for one it does.
  String? presented;

  Result<T> _answer<T>(T value) {
    final failure = refusal;
    return failure == null ? Result.success(value) : Result.failure(failure);
  }

  @override
  Future<Result<void>> check(WebDavAccount account) async {
    checks++;
    final certificate = presented;
    if (certificate != null && account.certificate != certificate) {
      return Result.failure(
        WebDavFailure(
          account.certificate == null
              ? WebDavFailureReason.untrusted
              : WebDavFailureReason.certificateChanged,
          certificate: certificate,
        ),
      );
    }
    return _answer<void>(null);
  }

  @override
  Future<Result<void>> upload(WebDavAccount account, Uint8List backup) async {
    uploads++;
    final answer = _answer<void>(null);
    if (answer case Success()) {
      stored = backup;
      writtenAt = DateTime(2026, 9, 24, 18, 40);
    }
    return answer;
  }

  @override
  Future<Result<DateTime?>> lastUpload(WebDavAccount account) async {
    if (dateHeldBy case final held?) await held;
    return dateless
        ? const Result.failure(WebDavFailure(WebDavFailureReason.refused))
        : _answer(writtenAt);
  }

  @override
  Future<Result<Uint8List>> download(WebDavAccount account) async {
    final file = stored;
    if (file == null) {
      return const Result.failure(WebDavFailure(WebDavFailureReason.noBackup));
    }
    return _answer(file);
  }
}

final RuleListWrite _listed = writeRuleList(
  names: ['cdn.example'],
  zones: ['ads.example'],
);

final RuleGroup _ads = RuleGroup.named(
  'Ads',
  source: RuleSource(
    url: 'https://lists.example/ads.txt',
    direction: RuleDirection.bypass,
    schedule: RuleSourceSchedule.manual,
    updatedAt: DateTime(2026, 12, 1),
    lists: [_listed.description],
  ),
);

/// A fetched category with its list, as this device keeps it.
TrafficPolicy _fetchedPolicy() => TrafficPolicy(
  rulesEnabled: true,
  groups: [_ads],
  rules: [
    TrafficRule(
      kind: RuleKind.list,
      value: _listed.description.digest,
      direction: RuleDirection.bypass,
      groupId: _ads.id,
      table: _listed.tableDigest,
    ),
  ],
);

final WebDavAccount _account = WebDavAccount(
  folder: Uri.parse('https://cloud.example.com/dav/'),
  user: 'anna',
  password: 'секрет',
);

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange picker;
  late InMemorySecureStore servers;
  late InMemorySecureStore policy;
  late InMemorySecureStore networks;
  late InMemorySecureStore webDav;
  late InMemorySecureStore copies;
  late FakeWebDavClient storage;
  late ProviderContainer container;

  /// What the lists fetched since the start asked for, each answered with one name.
  late List<Uri> fetched;

  Future<void> build({bool television = false}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        fileExchangeProvider.overrideWithValue(picker),
        ...TestStores(
          servers: servers,
          trafficPolicy: policy,
          trustedNetworks: networks,
          webDav: webDav,
          localCopies: copies,
        ).overrides,
        hostResolverProvider.overrideWithValue(
          (name) async => ['198.51.100.7'],
        ),
        webDavClientProvider.overrideWithValue(storage),
        ruleListReaderProvider.overrideWithValue(
          (digest) async =>
              digest == _listed.description.digest ? _listed.file : null,
        ),
        ruleSourceFetchProvider.overrideWithValue((url) async {
          fetched.add(url);
          return (body: 'fetched.example\n', failure: null);
        }),
        if (television)
          systemChannelProvider.overrideWithValue(
            const TelevisionSystemChannel(),
          ),
      ],
    );
    await container.read(deviceTraitsControllerProvider.notifier).load();
  }

  setUp(() async {
    channel = FakeTunnelChannel();
    picker = FakeFileExchange();
    servers = InMemorySecureStore();
    policy = InMemorySecureStore();
    networks = InMemorySecureStore();
    webDav = InMemorySecureStore();
    copies = InMemorySecureStore();
    storage = FakeWebDavClient();
    fetched = [];
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester, String route) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  Future<void> openBackup(WidgetTester tester) =>
      open(tester, AppRoutes.backup);

  Future<WebDavAccount?> storedAccount() async =>
      (await WebDavAccountRepository(webDav).load() as Success<WebDavAccount?>)
          .value;

  Future<List<String>> storedNames() async {
    final document =
        (await servers.load() as Success<Map<String, Object?>>).value;
    return [
      for (final entry in readObjectList(document, StorageKeys.serversList))
        readString(entry, 'description') ?? '',
    ];
  }

  Future<void> putOneHere() => servers.save(<String, Object?>{
    StorageKeys.serversList: <Object?>[
      <String, Object?>{
        storedServerIdKey: 'here',
        'description': 'Берлин',
        'hostName': '198.51.100.7',
        'userName': 'root',
      },
    ],
    StorageKeys.defaultServerId: 'here',
  });

  group('saving a backup', () {
    Future<void> save(
      WidgetTester tester, {
      List<String> tap = const [],
    }) async {
      for (final label in tap) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      final button = find.widgetWithText(AppButton, 'Save a backup');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('writes a file of our own that opens back', (tester) async {
      await putOneHere();
      await openBackup(tester);

      await save(tester);

      final saved = picker.saved.single;
      expect(
        saved.fileName,
        matches(RegExp(r'^verqis-\d{4}-\d{2}-\d{2}\.backup$')),
      );
      expect(ascii.decode(saved.bytes.sublist(0, 8)), 'VERQISBK');
      final opened = await (await BackupFile.read(saved.bytes)).open();
      expect(
        [
          for (final server in readObjectList(
            (opened as Success<Map<String, Object?>>).value,
            StorageKeys.serversList,
          ))
            readString(server, 'description'),
        ],
        ['Берлин'],
      );
    });

    testWidgets('a large backup is packed apart from the screen', (
      tester,
    ) async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          for (var index = 0; index < 400; index++)
            <String, Object?>{
              storedServerIdKey: 'server-$index',
              'description': 'Сервер $index ${'·' * 200}',
              'hostName': '198.51.100.${index % 250}',
              'userName': 'root',
            },
        ],
        StorageKeys.defaultServerId: 'server-0',
      });
      await openBackup(tester);

      await tester.tap(find.widgetWithText(AppButton, 'Save a backup'));
      // Packed on an isolate: the fake clock does not deliver its answer.
      await tester.pump(const Duration(seconds: 1));
      expect(picker.saved, isEmpty);
      await waitFor(tester, () => picker.saved.isNotEmpty);
      await tester.pumpAndSettle();

      final opened = await tester.runAsync(
        () async => (await BackupFile.read(picker.saved.single.bytes)).open(),
      );
      expect(
        readObjectList(
          (opened as Success<Map<String, Object?>>).value,
          StorageKeys.serversList,
        ),
        hasLength(400),
      );
    });

    testWidgets('with nothing ticked there is nothing to save', (tester) async {
      await putOneHere();
      await openBackup(tester);

      await save(tester, tap: ['Servers: 1']);

      expect(picker.saved, isEmpty);
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Save a backup'))
            .onPressed,
        isNull,
      );
    });

    testWidgets('only the parts left ticked go into the file', (tester) async {
      await putOneHere();
      await policy.save({
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(primaryDns: '9.9.9.9'),
        ),
      });
      await openBackup(tester);

      await save(tester, tap: ['DNS settings']);

      final opened = await (await BackupFile.read(picker.saved.single.bytes))
          .open();
      final document = (opened as Success<Map<String, Object?>>).value;
      expect(document[backupSectionsKey], isNot(contains('dns')));
      expect(document[backupSectionsKey], contains('servers'));
    });

    testWidgets('a copy for AmneziaVPN is the JSON the original restores', (
      tester,
    ) async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          {...amneziaServerJson(name: 'Берлин'), storedServerIdKey: 'here'},
        ],
        StorageKeys.defaultServerId: 'here',
      });
      await openBackup(tester);

      await save(tester, tap: ['AmneziaVPN']);

      final saved = picker.saved.single;
      expect(saved.fileName, 'AmneziaVPN.backup');
      final document = jsonDecode(saved.text) as Map<String, Object?>;
      expect(document[StorageKeys.serversList], isA<String>());
      expect(document[StorageKeys.defaultServerId], 'here');
    });

    testWidgets('a copy AmneziaVPN would restore nothing from is not written', (
      tester,
    ) async {
      await servers.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[
          {
            storedServerIdKey: 'here',
            'hostName': '203.0.113.20',
            'containers': [
              {'container': 'amnezia-olcrtc', 'olcrtc': <String, Object?>{}},
            ],
          },
        ],
      });
      await openBackup(tester);
      final shown = <(String, String?)>[];
      container.listen(
        toastQueueProvider,
        (_, next) => shown.addAll([
          for (final toast in next.visible) (toast.title, toast.description),
        ]),
      );

      await save(tester, tap: ['AmneziaVPN']);

      expect(picker.saved, isEmpty);
      expect(shown.toSet(), {
        (
          'AmneziaVPN can restore nothing of what is ticked',
          'Left out, with no protocol AmneziaVPN knows: 1',
        ),
      });
    });

    testWidgets('a copy for AmneziaVPN carries a name with its addresses', (
      tester,
    ) async {
      await putOneHere();
      await policy.save({
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rulesEnabled: true,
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
      await openBackup(tester);

      await save(tester, tap: ['AmneziaVPN']);

      final document =
          jsonDecode(picker.saved.single.text) as Map<String, Object?>;
      expect(document[LegacyPolicyKeys.routeMode], 2);
      expect(document[LegacyPolicyKeys.exceptSites], {
        'example.ru': ['198.51.100.7'],
      });
    });

    testWidgets(
      'a copy for AmneziaVPN carries each name of a fetched list without its addresses',
      (tester) async {
        await putOneHere();
        await policy.save({
          PolicyKeys.policy: encodeTrafficPolicy(_fetchedPolicy()),
        });
        await openBackup(tester);

        await tester.tap(find.text('AmneziaVPN'));
        await tester.pumpAndSettle();
        final button = find.widgetWithText(AppButton, 'Save a backup');
        await tester.ensureVisible(button);
        await tester.tap(button);
        // The list file is read on another isolate, which runs in real time.
        await waitFor(tester, () => picker.saved.isNotEmpty);
        await tester.pumpAndSettle();

        final document =
            jsonDecode(picker.saved.single.text) as Map<String, Object?>;
        expect(document[LegacyPolicyKeys.exceptSites], {
          'ads.example': <String>[],
          'cdn.example': <String>[],
        });
      },
    );
  });

  /// Chooses replacing in the unfolded restore and holds it to the end.
  Future<void> openReplacing(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Replace'));
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Replace what is ticked'));
    await tester.pumpAndSettle();
  }

  /// The spinner of a write under way never settles.
  Future<void> leave(WidgetTester tester) async {
    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(BackupScreen), findsNothing);
  }

  Future<void> replace(WidgetTester tester) async {
    await openReplacing(tester);
    await tester.holdToConfirm(find.text('Replace what is ticked'));
    await tester.pumpAndSettle();
  }

  Future<void> pickBackup(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, 'Restore from a file'));
    await tester.pumpAndSettle();
  }

  group('restoring a backup', () {
    testWidgets('adding brings what the file has and keeps what is here', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(await storedNames(), ['Берлин', 'Амстердам']);
      expect(find.text('Replace'), findsNothing, reason: 'the restore folds');
    });

    testWidgets('a restored list is fetched at once, whatever its schedule', (
      tester,
    ) async {
      await openBackup(tester);

      picker.pickedText = jsonEncode({
        PolicyKeys.policy: encodeTrafficPolicy(
          _fetchedPolicy().withoutFetchedLists(),
        ),
      });
      await pickBackup(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(fetched, [Uri.parse('https://lists.example/ads.txt')]);
    });

    for (final (how, refusal) in [
      ('', null),
      (
        ' and failed later',
        const StorageFailure(StorageFailureReason.writeFailed),
      ),
    ]) {
      testWidgets('a restore whose screen was left is read again all the '
          'same$how', (tester) async {
        await putOneHere();
        await openBackup(tester);
        await container.read(serversControllerProvider.future);
        policy.saveFailure = refusal;
        picker.pickedText = jsonEncode({
          ...jsonDecode(_backupOf('there', 'Амстердам'))
              as Map<String, Object?>,
          PolicyKeys.policy: encodeTrafficPolicy(
            TrafficPolicy(primaryDns: '9.9.9.9'),
          ),
        });
        await pickBackup(tester);
        await openReplacing(tester);
        final written = Completer<void>();
        servers.writesHeldBy = written.future;
        await tester.holdToConfirm(find.text('Replace what is ticked'));

        await leave(tester);
        written.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(await storedNames(), ['Амстердам']);
        final shown = await container.read(serversControllerProvider.future);
        expect(shown.servers.map((server) => server.id), ['there']);
        expect(
          find.text(
            refusal == null
                ? 'Settings restored'
                : 'The changes could not be saved.',
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('a restore that stopped halfway shows what it wrote', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);
      await container.read(serversControllerProvider.future);
      policy.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      picker.pickedText = jsonEncode({
        ...jsonDecode(_backupOf('there', 'Амстердам')) as Map<String, Object?>,
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(primaryDns: '9.9.9.9'),
        ),
      });
      await pickBackup(tester);
      await replace(tester);

      expect(await storedNames(), ['Амстердам']);
      final shown = await container.read(serversControllerProvider.future);
      expect(shown.servers.map((server) => server.id), ['there']);
    });

    testWidgets('replacing takes a full hold and drops what is here', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      final hold = find.text('Replace what is ticked');
      await tester.ensureVisible(hold);
      await tester.pumpAndSettle();
      await tester.holdToConfirm(
        hold,
        duration: AppHoldButton.holdDuration ~/ 2,
      );
      await tester.pumpAndSettle();
      expect(await storedNames(), ['Берлин'], reason: 'let go too early');

      await tester.holdToConfirm(hold);
      await tester.pumpAndSettle();

      expect(await storedNames(), ['Амстердам']);
    });

    for (final replacing in [true, false]) {
      testWidgets(
        'servers of networks ${replacing ? 'replaced' : 'added'} are in '
        'force at once and outlive the next choice',
        (tester) async {
          const office = NetworkFingerprint(
            transport: NetworkTransport.wifi,
            subnet: '10.0.0.0/24',
          );
          List<(NetworkTransport, String)> chosen(
            List<NetworkServerRule> rules,
          ) => [for (final rule in rules) (rule.transport, rule.serverId)];
          final here = container.read(
            networkServersControllerProvider.notifier,
          );
          await here.choose(NetworkTransport.cellular, serverId: 'here');
          await openBackup(tester);
          await container.read(networkServersControllerProvider.future);

          picker.pickedText = jsonEncode(
            TrustedNetworksRepository.encode((
              trusted: const [TrustedNetwork(fingerprint: office)],
              servers: const [
                NetworkServerRule(
                  transport: NetworkTransport.wifi,
                  fingerprint: office,
                  serverId: 'there',
                ),
              ],
            )),
          );
          await pickBackup(tester);
          if (replacing) {
            await replace(tester);
          } else {
            await tester.tap(find.widgetWithText(AppButton, 'Add'));
            await tester.pumpAndSettle();
          }

          final restored = [
            if (!replacing) (NetworkTransport.cellular, 'here'),
            (NetworkTransport.wifi, 'there'),
          ];
          expect(
            chosen(
              await container.read(networkServersControllerProvider.future),
            ),
            restored,
          );

          await here.choose(NetworkTransport.ethernet, serverId: 'here');
          final stored =
              (await TrustedNetworksRepository(networks).loadAll()
                      as Success<NetworkRules>)
                  .value;
          expect(chosen(stored.servers), [
            ...restored,
            (NetworkTransport.ethernet, 'here'),
          ]);
        },
      );
    }

    testWidgets('the tiles in a file take the place of the ones here', (
      tester,
    ) async {
      await openBackup(tester);

      picker.pickedText = jsonEncode(<String, Object?>{
        ...jsonDecode(_backupOf('there', 'Амстердам')) as Map<String, Object?>,
        settingsTilesBackupKey: ['link.dns@small'],
      });
      await pickBackup(tester);
      expect(find.text('Settings tiles: 1'), findsOneWidget);
      await replace(tester);

      expect(container.read(settingsTilesControllerProvider), const [
        SettingsTile(LinkTile(SettingLink.dns), SettingsTileSize.small),
      ]);
    });

    testWidgets('a restored look takes over at once', (tester) async {
      await openBackup(tester);

      picker.pickedText = jsonEncode(<String, Object?>{
        ...jsonDecode(_backupOf('there', 'Амстердам')) as Map<String, Object?>,
        lookBackupKey: {
          'appearance.themeMode': {'string': 'dark'},
        },
      });
      await pickBackup(tester);
      expect(find.text('Look'), findsOneWidget);
      await replace(tester);

      expect(container.read(themeModeControllerProvider), ThemeMode.dark);
    });

    testWidgets('a restore without the look leaves it unread', (tester) async {
      await openBackup(tester);
      var rereads = 0;
      container.listen(lookPreferencesProvider, (_, _) => rereads++);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      await replace(tester);

      expect(await storedNames(), ['Амстердам']);
      expect(rereads, 0);
    });

    testWidgets('a part left unticked stays as it is, even on a replace', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      expect(
        find.widgetWithText(AppCheckboxTile, 'Trusted networks: 0'),
        findsNothing,
        reason: 'a part the file does not hold would only be emptied',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(BackupRestorePanel),
          matching: find.widgetWithText(AppCheckboxTile, 'Servers: 1'),
        ),
      );
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();

      final hold = find.widgetWithText(AppHoldButton, 'Replace what is ticked');
      expect(
        tester.widget<AppHoldButton>(hold).onConfirmed,
        isNull,
        reason: 'nothing is left ticked',
      );
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(await storedNames(), ['Берлин']);
    });

    testWidgets('walking away from the restore changes nothing', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(await storedNames(), ['Берлин']);
      expect(find.text('Replace'), findsNothing);
    });

    testWidgets('a sealed file asks for its passphrase in place', (
      tester,
    ) async {
      await putOneHere();
      final sealed = await tester.runAsync(
        () => sealBackup(
          jsonDecode(_backupOf('there', 'Амстердам')) as Map<String, Object?>,
          passphrase: 'пароль',
        ),
      );
      picker.pickedBytes = (sealed as Success<Uint8List>).value;
      await openBackup(tester);

      await pickBackup(tester);
      expect(
        find.text('This backup is protected by a passphrase.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(BackupRestorePanel),
          matching: find.byType(TextField),
        ),
        'пароль',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(AppButton, 'Open'));
      // The passphrase is applied on an isolate, whose answer is a real event.
      await waitFor(tester, () => find.text('Replace').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(await storedNames(), ['Берлин', 'Амстердам']);
    });
  });

  testWidgets('a television saves into Downloads and opens no file', (
    tester,
  ) async {
    container.dispose();
    await build(television: true);
    picker.downloadsName = 'verqis-2026-12-12 (1).backup';
    await putOneHere();
    await openBackup(tester);

    expect(find.text('Restore from a file'), findsNothing);
    expect(find.widgetWithText(AppSection, 'WebDAV storage'), findsOneWidget);

    final button = find.widgetWithText(AppButton, 'Save a backup');
    await tester.ensureVisible(button);
    await tester.tap(button);
    // Packed on an isolate: the fake clock does not deliver its answer.
    await waitFor(tester, () => picker.saved.isNotEmpty);

    expect(picker.saved, hasLength(1));
    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      contains('Saved to Downloads: verqis-2026-12-12 (1).backup'),
    );
  });

  group('the WebDAV storage', () {
    testWidgets('uploads only a file wrapped in a passphrase', (tester) async {
      await WebDavAccountRepository(webDav).save(_account);
      await putOneHere();
      await openBackup(tester);

      final upload = find.widgetWithText(AppButton, 'Upload to storage');
      await tester.ensureVisible(upload);
      expect(tester.widget<AppButton>(upload).onPressed, isNull);

      await tester.enterText(find.byType(TextField).first, 'пароль');
      await tester.pumpAndSettle();
      await tester.tap(upload);
      await tester.pump();
      await tester.tap(upload, warnIfMissed: false);
      // The passphrase is applied on an isolate, whose answer is a real event.
      await waitFor(tester, () => storage.stored != null);
      await tester.pumpAndSettle();

      expect(storage.stored, isNotNull);
      final stored = await BackupFile.read(storage.stored ?? Uint8List(0));
      expect(stored.needsPassphrase, isTrue);
      expect(find.text('Sep 24 18:40'), findsOneWidget);
      expect(storage.uploads, 1, reason: 'a second press while it runs');
    });

    testWidgets('uploads what was begun though the screen was left', (
      tester,
    ) async {
      await WebDavAccountRepository(webDav).save(_account);
      await putOneHere();
      await openBackup(tester);
      await tester.enterText(find.byType(TextField).first, 'пароль');
      await tester.pumpAndSettle();
      final upload = find.widgetWithText(AppButton, 'Upload to storage');
      await tester.ensureVisible(upload);
      await tester.tap(upload);

      await leave(tester);
      await waitFor(tester, () => storage.stored != null);
      await tester.pumpAndSettle();

      expect(storage.uploads, 1);
    });

    group('a copy already in it', () {
      const question = 'Replace the copy in the storage?';

      Future<void> press(WidgetTester tester) async {
        final upload = find.widgetWithText(AppButton, 'Upload to storage');
        await tester.ensureVisible(upload);
        await tester.tap(upload);
        await tester.pump();
      }

      Future<void> uploaded(WidgetTester tester, int times) async {
        await waitFor(tester, () => storage.uploads == times);
        await tester.pumpAndSettle();
      }

      Future<void> asked(WidgetTester tester) async {
        await tester.pumpAndSettle();
        expect(find.text(question), findsOneWidget);
      }

      Future<void> openWithPassphrase(WidgetTester tester) async {
        await WebDavAccountRepository(webDav).save(_account);
        await putOneHere();
        await openBackup(tester);
        await tester.enterText(find.byType(TextField).first, 'пароль');
        await tester.pumpAndSettle();
      }

      testWidgets('that this device never saw is replaced only by a hold', (
        tester,
      ) async {
        storage
          ..stored = Uint8List(1)
          ..writtenAt = DateTime(2026, 9, 20, 10, 5);
        await openWithPassphrase(tester);

        await press(tester);
        await asked(tester);
        expect(find.textContaining('Sep 20, 2026 10:05'), findsWidgets);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(storage.uploads, 0);

        await press(tester);
        await asked(tester);
        await tester.holdToConfirm(
          find.widgetWithText(AppHoldButton, 'Replace'),
        );
        await uploaded(tester, 1);
      });

      testWidgets('left by this device goes unasked until another writes', (
        tester,
      ) async {
        await openWithPassphrase(tester);
        await press(tester);
        await uploaded(tester, 1);
        await press(tester);
        await uploaded(tester, 2);

        storage.writtenAt = DateTime(2026, 9, 25, 9);
        await press(tester);

        await asked(tester);
        expect(storage.uploads, 2);
      });

      testWidgets('is asked about after an upload whose date was not read', (
        tester,
      ) async {
        await openWithPassphrase(tester);
        await press(tester);
        await uploaded(tester, 1);
        storage.dateless = true;
        // A storage that names no date is written to as before.
        await press(tester);
        await uploaded(tester, 2);
        storage.dateless = false;

        await press(tester);

        await asked(tester);
      });

      testWidgets('is known once restored, and not once only opened', (
        tester,
      ) async {
        storage
          ..stored = utf8.encode(_backupOf('there', 'Амстердам'))
          ..writtenAt = DateTime(2026, 9, 20, 10, 5);
        await openWithPassphrase(tester);
        final restore = find.widgetWithText(AppButton, 'Restore from storage');
        await tester.ensureVisible(restore);
        await tester.tap(restore);
        await tester.pumpAndSettle();

        await press(tester);
        await asked(tester);
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        await replace(tester);
        await press(tester);

        await uploaded(tester, 1);
      });

      testWidgets('stays when the screen was left before the question', (
        tester,
      ) async {
        storage
          ..stored = Uint8List(1)
          ..writtenAt = DateTime(2026, 9, 20, 10, 5);
        await openWithPassphrase(tester);
        final upload = find.widgetWithText(AppButton, 'Upload to storage');
        await tester.ensureVisible(upload);
        final answered = Completer<void>();
        storage.dateHeldBy = answered.future;
        await tester.tap(upload);
        await leave(tester);
        answered.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(storage.uploads, 0);
        expect(find.text('Backup not uploaded'), findsOneWidget);
      });
    });

    testWidgets("asks for the passphrase under the original's format too", (
      tester,
    ) async {
      await WebDavAccountRepository(webDav).save(_account);
      await putOneHere();
      await openBackup(tester);

      final original = find.text('AmneziaVPN');
      await tester.ensureVisible(original);
      await tester.tap(original);
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      await tester.ensureVisible(field);
      await tester.enterText(field, 'пароль');
      await tester.pumpAndSettle();

      final upload = find.widgetWithText(AppButton, 'Upload to storage');
      expect(tester.widget<AppButton>(upload).onPressed, isNotNull);
    });

    testWidgets('says there is nothing in it yet', (tester) async {
      await WebDavAccountRepository(webDav).save(_account);
      await openBackup(tester);

      expect(find.text('No copy yet'), findsOneWidget);
    });

    testWidgets('restoring from it puts its servers back', (tester) async {
      await WebDavAccountRepository(webDav).save(_account);
      await putOneHere();
      storage.stored = utf8.encode(_backupOf('there', 'Амстердам'));
      await openBackup(tester);

      final restore = find.widgetWithText(AppButton, 'Restore from storage');
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      await replace(tester);

      expect(await storedNames(), ['Амстердам']);
    });

    testWidgets('an account is kept only once the storage took it', (
      tester,
    ) async {
      await open(tester, AppRoutes.webDav);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://cloud.example.com/dav');
      await tester.enterText(fields.at(1), 'anna');
      await tester.enterText(fields.at(2), 'секрет');
      final connect = find.widgetWithText(AppButton, 'Check and save');

      storage.refusal = const WebDavFailure(WebDavFailureReason.unauthorized);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(await storedAccount(), isNull);

      storage.refusal = null;
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(await storedAccount(), _account);
    });

    testWidgets('a certificate confirmed by its fingerprint is kept', (
      tester,
    ) async {
      storage.presented = 'ab12cd';
      await open(tester, AppRoutes.webDav);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://nas.example.com/dav');
      await tester.enterText(fields.at(1), 'anna');
      await tester.enterText(fields.at(2), 'секрет');
      await tester.tap(find.widgetWithText(AppButton, 'Check and save'));
      await tester.pumpAndSettle();

      expect(find.text('AB:12:CD'), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, 'Trust'));
      await tester.pumpAndSettle();

      expect((await storedAccount())?.certificate, 'ab12cd');
    });

    testWidgets('a replaced certificate is asked about again', (tester) async {
      await WebDavAccountRepository(webDav)
          .save(_account.withCertificate('ab12cd'));
      storage.presented = 'ef34';
      await open(tester, AppRoutes.webDav);
      await tester.tap(find.widgetWithText(AppButton, 'Check and save'));
      await tester.pumpAndSettle();

      expect(
        find.text("The storage's certificate has changed"),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect((await storedAccount())?.certificate, 'ab12cd');
    });

    testWidgets('the storage is disconnected only by a full hold', (
      tester,
    ) async {
      await WebDavAccountRepository(webDav).save(_account);
      await open(tester, AppRoutes.webDav);

      final forget = find.text('Disconnect the storage');
      await tester.ensureVisible(forget);
      await tester.pumpAndSettle();
      await tester.holdToConfirm(
        forget,
        duration: AppHoldButton.holdDuration ~/ 2,
      );
      await tester.pumpAndSettle();
      expect(await storedAccount(), _account);

      await tester.holdToConfirm(forget);
      await tester.pumpAndSettle();
      expect(await storedAccount(), isNull);
    });

    testWidgets('an address with a password in it is not sent anywhere', (
      tester,
    ) async {
      await open(tester, AppRoutes.webDav);
      await tester.enterText(
        find.byType(TextField).first,
        'https://anna:secret@cloud.example.com/dav/',
      );
      await tester.tap(find.widgetWithText(AppButton, 'Check and save'));
      await tester.pumpAndSettle();

      expect(storage.checks, 0);
      expect(
        find.text(
          'An address like https://... with no user name or password in it',
        ),
        findsOneWidget,
      );
    });
  });

  group('local copies', () {
    LocalCopy copyAt(int hour, String subject) => LocalCopy(
      takenAt: DateTime.utc(2026, 9, 24, hour),
      reason: LocalCopyReason.serverDeleted,
      subject: subject,
      entries: jsonDecode(_backupOf('here', subject)) as Map<String, Object?>,
    );

    Future<List<String?>> storedCopies() async => [
      for (final copy
          in (await LocalCopies(copies).read() as Success<List<LocalCopy>>)
              .value)
        copy.subject,
    ];

    testWidgets('a copy kept before a replace puts back what it replaced', (
      tester,
    ) async {
      await putOneHere();
      await openBackup(tester);

      picker.pickedText = _backupOf('there', 'Амстердам');
      await pickBackup(tester);
      await replace(tester);
      expect(await storedNames(), ['Амстердам']);

      final copy = find.text('Before a restore that replaced what was stored');
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      await replace(tester);

      expect(await storedNames(), ['Берлин']);
    });

    testWidgets('a copy names its subscription under the subscriptions', (
      tester,
    ) async {
      await LocalCopies(copies).add(
        LocalCopy(
          takenAt: DateTime.utc(2026, 9, 24),
          reason: LocalCopyReason.subscriptionTrimmed,
          subject: 'Provider',
          entries: const {},
        ),
      );
      await openBackup(tester);
      final copy = find.text('Before updating Provider');
      expect(copy, findsOneWidget);

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategories({PrivacyCategory.subscriptionNames});
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();
      expect(copy, findsNothing);
    });

    testWidgets('several copies go in one write and come back from the toast', (
      tester,
    ) async {
      for (final (hour, name) in [(1, 'Берлин'), (2, 'Рига'), (3, 'Осло')]) {
        await LocalCopies(copies).add(copyAt(hour, name));
      }
      await openBackup(tester);
      final writes = copies.saves;

      final select = find.widgetWithText(AppButton, 'Select');
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Before deleting Осло'));
      await tester.tap(find.text('Before deleting Берлин'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(copies.saves, writes + 1);
      expect(await storedCopies(), ['Рига']);
      expect(find.text('2 copies deleted'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(await storedCopies(), ['Осло', 'Рига', 'Берлин']);
    });

    testWidgets('copies deleted while the screen is left can still come '
        'back', (tester) async {
      await LocalCopies(copies).add(copyAt(1, 'Берлин'));
      await openBackup(tester);
      final select = find.widgetWithText(AppButton, 'Select');
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Before deleting Берлин'));
      await tester.pumpAndSettle();
      final written = Completer<void>();
      copies.writesHeldBy = written.future;
      await tester.tap(find.byTooltip('Delete'));

      await leave(tester);
      written.complete();
      final undo = find.bySemanticsLabel('Undo');
      await waitFor(tester, () => undo.evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 300));

      expect(await storedCopies(), isEmpty);
      await tester.tap(undo);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(await storedCopies(), ['Берлин']);
    });

    testWidgets('holding a copy starts selecting with it picked', (
      tester,
    ) async {
      await LocalCopies(copies).add(copyAt(1, 'Берлин'));
      await openBackup(tester);

      final copy = find.text('Before deleting Берлин');
      await tester.ensureVisible(copy);
      await tester.longPress(copy);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an empty list of servers leads to the newest copy', (
      tester,
    ) async {
      await LocalCopies(copies).add(copyAt(12, 'Берлин'));
      await open(tester, AppRoutes.home);

      final hint = find.widgetWithText(AppButton, 'Open local copies');
      await tester.ensureVisible(hint);
      await tester.tap(hint);
      await tester.pumpAndSettle();

      expect(find.text('Before deleting Берлин'), findsOneWidget);
    });
  });
}
