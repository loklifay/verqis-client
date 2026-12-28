import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_codec.dart';
import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/data/config/qt_compression.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/import_channel.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/platform/fake_import_channel.dart';
import '../../data/platform/qr_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../wait_for.dart';

String _link(String name) => exportServerLink(
  decodeServer(
    id: 'ignored',
    json: amneziaServerJson(name: name),
  ),
);

/// A plain settings backup as the original writes it, one server inside.
String _backup(String name) => jsonEncode(<String, Object?>{
  StorageKeys.serversList: <Object?>[
    <String, Object?>{'description': name, 'hostName': '203.0.113.9'},
  ],
});

void main() {
  late FakeTunnelChannel channel;
  late FakeImportChannel imports;
  late InMemorySecureStore store;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    imports = FakeImportChannel();
    store = InMemorySecureStore();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          servers: store,
          localCopies: InMemorySecureStore(),
        ).overrides,
        importChannelProvider.overrideWithValue(imports),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await imports.dispose();
    await channel.dispose();
  });

  /// Frames only, `pumpAndSettle` runs the clock past a toast.
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a config handed over before anyone subscribed is not lost', (
    tester,
  ) async {
    imports.pending.add(ImportedText(_link('Пришедший ссылкой')));

    await pumpApp(tester);

    expect(imports.listens, 1);
    expect(find.text('Пришедший ссылкой'), findsOneWidget);
  });

  testWidgets('a config that arrives while the app runs opens the preview', (
    tester,
  ) async {
    await pumpApp(tester);

    imports.emit(_link('Пришедший позже'));
    await tester.pumpAndSettle();

    expect(find.text('Пришедший позже'), findsOneWidget);
  });

  testWidgets('the same link opened twice opens the preview twice', (
    tester,
  ) async {
    await pumpApp(tester);

    imports.emit(_link('Тот же сервер'));
    await tester.pumpAndSettle();
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.text('Тот же сервер'), findsNothing);

    imports.emit(_link('Тот же сервер'));
    await tester.pumpAndSettle();

    expect(find.text('Тот же сервер'), findsOneWidget);
  });

  testWidgets('a broken config becomes a message, not a screen', (
    tester,
  ) async {
    imports.pending.add(const ImportedText('vpn://not-a-config'));

    await pumpApp(tester);

    expect(find.text('The configuration could not be read.'), findsOneWidget);
    expect(find.text('Configuration'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('several shared links become servers of a new group', (
    tester,
  ) async {
    await pumpApp(tester);

    imports.emit(
      'trojan://secret@nl.example.org:443?security=tls#Amsterdam\n'
      'trojan://other@de.example.org:443?security=tls#Berlin',
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('2 servers added'), findsOneWidget);
    expect(find.text('The configuration could not be read.'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a picture of a code opens what the code holds', (tester) async {
    final codes = encodeQrChunks(
      qCompress(
        utf8.encode(jsonEncode(amneziaAdminServerJson(name: 'С картинки'))),
      ),
    );
    expect(codes, hasLength(1));
    final picture =
        await tester.runAsync(() => qrPng(codes.single)) ?? Uint8List(0);
    await pumpApp(tester);

    imports.emitFile(picture);
    await waitFor(
      tester,
      () => find.text('С картинки').evaluate().isNotEmpty,
      reason: 'the picture to be read',
    );
    await tester.pumpAndSettle();

    expect(find.text('С картинки'), findsOneWidget);
  });

  testWidgets('a backup file opens the restore, not the import', (
    tester,
  ) async {
    await pumpApp(tester);

    imports.emit(_backup('Амстердам'));
    await tester.pumpAndSettle();

    expect(find.text('Replace'), findsOneWidget);
    expect(find.text('The configuration could not be read.'), findsNothing);
  });

  testWidgets('a backup file of our own opens the restore too', (tester) async {
    final file = (await sealBackup(
      jsonDecode(_backup('Амстердам')) as Map<String, Object?>,
    ) as Success<Uint8List>).value;
    await pumpApp(tester);

    imports.emitFile(file);
    await tester.pumpAndSettle();

    expect(find.text('Replace'), findsOneWidget);
  });
}
