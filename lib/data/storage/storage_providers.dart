import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/preferences.dart';
import '../../app/theme/custom_font_providers.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/wallpaper_providers.dart';
import '../../core/result.dart';
import '../backup/backup_repository.dart';
import '../backup/local_copies.dart';
import '../backup/webdav_account.dart';
import '../icons/icon_images_repository.dart';
import '../network/trusted_networks_repository.dart';
import '../settings/mcp_access_repository.dart';
import '../settings/preference_stores.dart';
import '../settings/proxy_repository.dart';
import '../settings/settings_profiles_repository.dart';
import '../subscription/provider_rules_repository.dart';
import '../ssh/known_hosts.dart';
import '../traffic/list_checks_repository.dart';
import '../traffic/traffic_repository.dart';
import 'app_reset.dart';
import 'chosen_file_store.dart';
import 'encrypted_file_store.dart';
import 'platform_storage.dart';
import 'secure_store.dart';
import 'servers_repository.dart';
import 'storage_documents.dart';
import '../../core/file_paths.dart';

export 'storage_documents.dart';

part 'storage_providers.g.dart';

@Riverpod(keepAlive: true)
Future<SecureStore> secureStore(Ref ref) => _store(EncryptedDocument.servers);

@Riverpod(keepAlive: true)
Future<SecureStore> knownHostsStore(Ref ref) =>
    _store(EncryptedDocument.knownHosts);

@Riverpod(keepAlive: true)
Future<SecureStore> trafficPolicyStore(Ref ref) =>
    _store(EncryptedDocument.trafficPolicy);

@Riverpod(keepAlive: true)
Future<SecureStore> settingsProfilesStore(Ref ref) =>
    _store(EncryptedDocument.settingsProfiles);

@Riverpod(keepAlive: true)
Future<SecureStore> listChecksStore(Ref ref) =>
    _store(EncryptedDocument.listChecks);

@Riverpod(keepAlive: true)
Future<SecureStore> trustedNetworksStore(Ref ref) =>
    _store(EncryptedDocument.trustedNetworks);

@Riverpod(keepAlive: true)
Future<SecureStore> issuedConfigsStore(Ref ref) =>
    _store(EncryptedDocument.issuedConfigs);

@Riverpod(keepAlive: true)
Future<SecureStore> staleAccessesStore(Ref ref) =>
    _store(EncryptedDocument.staleAccesses);

@Riverpod(keepAlive: true)
Future<SecureStore> savedAwgSetsStore(Ref ref) =>
    _store(EncryptedDocument.savedAwgSets);

@Riverpod(keepAlive: true)
Future<SecureStore> savedXraySetsStore(Ref ref) =>
    _store(EncryptedDocument.savedXraySets);

@Riverpod(keepAlive: true)
Future<SecureStore> awgTuningStore(Ref ref) =>
    _store(EncryptedDocument.awgTuning);

@Riverpod(keepAlive: true)
Future<SecureStore> providerRulesStore(Ref ref) =>
    _store(EncryptedDocument.providerRules);

@Riverpod(keepAlive: true)
Future<SecureStore> receivedProviderRulesStore(Ref ref) =>
    _store(EncryptedDocument.receivedProviderRules);

@Riverpod(keepAlive: true)
Future<SecureStore> proxyProfileStore(Ref ref) =>
    _store(EncryptedDocument.proxyProfile);

@Riverpod(keepAlive: true)
Future<SecureStore> mcpAccessStore(Ref ref) =>
    _store(EncryptedDocument.mcpAccess);

@Riverpod(keepAlive: true)
Future<SecureStore> webDavStore(Ref ref) => _store(EncryptedDocument.webDav);

@Riverpod(keepAlive: true)
Future<SecureStore> iconImagesStore(Ref ref) =>
    _store(EncryptedDocument.iconImages);

@Riverpod(keepAlive: true)
Future<SecureStore> deviceStore(Ref ref) => _store(EncryptedDocument.device);

@Riverpod(keepAlive: true)
Future<SecureStore> premiumStore(Ref ref) => _store(EncryptedDocument.premium);

@Riverpod(keepAlive: true)
Future<SecureStore> gatewayMirrorsStore(Ref ref) =>
    _store(EncryptedDocument.gatewayMirrors);

/// Null where this host keeps no files.
@Riverpod(keepAlive: true)
Future<SecureStore?> localCopiesStore(Ref ref) async {
  final directory = await platformSupportDirectoryOrNone();
  return directory == null
      ? null
      : _storeIn(directory, EncryptedDocument.localCopies);
}

Future<SecureStore> _store(EncryptedDocument document) async =>
    _storeIn(await platformSupportDirectory(), document);

SecureStore _storeIn(Directory directory, EncryptedDocument document) =>
    EncryptedFileStore(
      platformSecretKeyStore(directory),
      File(pathIn(directory.path, document.fileName)),
    );

/// What the reset deletes. The Premium installation stays, or the next start
/// would take a second device slot of the subscription.
List<String> get resetDocumentNames => [
  for (final document in EncryptedDocument.values) document.fileName,
  ...chosenFileNames,
];

@Riverpod(keepAlive: true)
Future<AppReset> appReset(Ref ref) async {
  final directory = await platformSupportDirectory();
  File inside(String name) => File(pathIn(directory.path, name));
  return AppReset(
    documents: [
      for (final document in EncryptedDocument.values)
        inside(document.fileName),
    ],
    files: [for (final name in chosenFileNames) inside(name)],
    secretKey: platformSecretKeyStore(directory),
    preferences: ref.watch(sharedPreferencesProvider),
  );
}

@Riverpod(keepAlive: true)
Future<IconImagesRepository> iconImagesRepository(Ref ref) async =>
    IconImagesRepository(await ref.watch(iconImagesStoreProvider.future));

@Riverpod(keepAlive: true)
Future<ServersRepository> serversRepository(Ref ref) async =>
    ServersRepository(await ref.watch(secureStoreProvider.future));

@Riverpod(keepAlive: true)
Future<KnownHostsRepository> knownHostsRepository(Ref ref) async =>
    KnownHostsRepository(await ref.watch(knownHostsStoreProvider.future));

@Riverpod(keepAlive: true)
Future<ProxyRepository> proxyRepository(Ref ref) async =>
    ProxyRepository(await ref.watch(proxyProfileStoreProvider.future));

@Riverpod(keepAlive: true)
Future<McpAccessRepository> mcpAccessRepository(Ref ref) async =>
    McpAccessRepository(await ref.watch(mcpAccessStoreProvider.future));

@Riverpod(keepAlive: true)
Future<WebDavAccountRepository> webDavAccountRepository(Ref ref) async =>
    WebDavAccountRepository(await ref.watch(webDavStoreProvider.future));

@Riverpod(keepAlive: true)
Future<ProviderRulesRepository> providerRulesRepository(Ref ref) async =>
    ProviderRulesRepository(
      accepted: await ref.watch(providerRulesStoreProvider.future),
      received: await ref.watch(receivedProviderRulesStoreProvider.future),
    );

@Riverpod(keepAlive: true)
Future<TrafficRepository> trafficRepository(Ref ref) async =>
    TrafficRepository(await ref.watch(trafficPolicyStoreProvider.future));

@Riverpod(keepAlive: true)
Future<ListChecksRepository> listChecksRepository(Ref ref) async =>
    ListChecksRepository(await ref.watch(listChecksStoreProvider.future));

@Riverpod(keepAlive: true)
Future<SettingsProfilesRepository> settingsProfilesRepository(Ref ref) async =>
    SettingsProfilesRepository(
      await ref.watch(settingsProfilesStoreProvider.future),
    );

@Riverpod(keepAlive: true)
Future<TrustedNetworksRepository> trustedNetworksRepository(Ref ref) async =>
    TrustedNetworksRepository(
      await ref.watch(trustedNetworksStoreProvider.future),
    );

@Riverpod(keepAlive: true)
Future<BackupRepository> backupRepository(Ref ref) async => BackupRepository(
  servers: await ref.watch(secureStoreProvider.future),
  policy: await ref.watch(trafficPolicyStoreProvider.future),
  profiles: await ref.watch(settingsProfilesStoreProvider.future),
  networks: await ref.watch(trustedNetworksStoreProvider.future),
  icons: await ref.watch(iconImagesStoreProvider.future),
  awgSets: await ref.watch(savedAwgSetsStoreProvider.future),
  xraySets: await ref.watch(savedXraySetsStoreProvider.future),
  providerRules: await ref.watch(providerRulesStoreProvider.future),
  tiles: PreferenceListStore(
    ref.watch(sharedPreferencesProvider),
    preferenceKey: settingsTilesPreferenceKey,
    entryKey: settingsTilesBackupKey,
  ),
  look: PreferenceMapStore(
    ref.watch(sharedPreferencesProvider),
    keys: lookPreferenceKeys,
    entryKey: lookBackupKey,
  ),
  lookFiles: ChosenFilesStore({
    wallpaperBackupKey: ref.watch(wallpaperStoreProvider),
    interfaceFontBackupKey: ref.watch(customFontStoreProvider),
  }),
  copies: LocalCopies(await ref.watch(localCopiesStoreProvider.future)),
);

/// Newest first. Invalidated by whoever keeps a copy.
@Riverpod(keepAlive: true)
Future<Result<List<LocalCopy>>> localCopies(Ref ref) async =>
    LocalCopies(await ref.watch(localCopiesStoreProvider.future)).read();
