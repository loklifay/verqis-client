import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/file_paths.dart';
import 'package:verqis_client/data/storage/chosen_file_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('what the reset deletes', () {
    test('the copies it would restore and the chosen files go too', () {
      expect(
        resetDocumentNames,
        containsAll([
          EncryptedDocument.localCopies.fileName,
          EncryptedDocument.premium.fileName,
          ...chosenFileNames,
        ]),
      );
    });

    test('the Premium installation stays', () {
      expect(resetDocumentNames, isNot(contains(premiumInstallationFileName)));
    });

    test('is found by asking for the directory once', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final support = Directory.systemTemp.path;
      final asked = <String>[];
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            ..setMockMethodCallHandler(paths, (call) async {
              asked.add(call.method);
              return support;
            });
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferencesWithCache.create(
              cacheOptions: const SharedPreferencesWithCacheOptions(
                allowList: appPreferenceKeys,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final reset = await container.read(appResetProvider.future);

      expect(asked, ['getApplicationSupportDirectory']);
      expect(
        [
          for (final file in [...reset.documents, ...reset.files]) file.path,
        ],
        [for (final name in resetDocumentNames) pathIn(support, name)],
      );
    });

    test('no two documents share a file', () {
      expect(resetDocumentNames.toSet(), hasLength(resetDocumentNames.length));
    });
  });
}
