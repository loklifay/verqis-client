import 'dart:io';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:verqis_client/app/theme/custom_font_providers.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/storage/chosen_file_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/settings/diagnostics_providers.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';

import 'in_memory_secure_store.dart';
import 'memory_file_store.dart';

/// Every store the app keeps on disk, in memory. A real one waits on
/// `path_provider` until the real clock runs, and its retries outlive the test.
/// A store may be swapped after the container exists until it is first read.
final class TestStores {
  TestStores({
    SecureStore? servers,
    SecureStore? knownHosts,
    SecureStore? trafficPolicy,
    SecureStore? settingsProfiles,
    SecureStore? listChecks,
    SecureStore? trustedNetworks,
    SecureStore? issuedConfigs,
    SecureStore? staleAccesses,
    SecureStore? savedAwgSets,
    SecureStore? savedXraySets,
    SecureStore? providerRules,
    SecureStore? receivedProviderRules,
    SecureStore? awgTuning,
    SecureStore? proxyProfile,
    SecureStore? mcpAccess,
    SecureStore? webDav,
    SecureStore? iconImages,
    SecureStore? device,
    SecureStore? premium,
    SecureStore? gatewayMirrors,
    this.localCopies,
    GeoTablesStore? geoTables,
    ChosenFileStore? font,
    ChosenFileStore? wallpaper,
  }) : servers = servers ?? InMemorySecureStore(),
       knownHosts = knownHosts ?? InMemorySecureStore(),
       trafficPolicy = trafficPolicy ?? InMemorySecureStore(),
       settingsProfiles = settingsProfiles ?? InMemorySecureStore(),
       listChecks = listChecks ?? InMemorySecureStore(),
       trustedNetworks = trustedNetworks ?? InMemorySecureStore(),
       issuedConfigs = issuedConfigs ?? InMemorySecureStore(),
       staleAccesses = staleAccesses ?? InMemorySecureStore(),
       savedAwgSets = savedAwgSets ?? InMemorySecureStore(),
       savedXraySets = savedXraySets ?? InMemorySecureStore(),
       providerRules = providerRules ?? InMemorySecureStore(),
       receivedProviderRules = receivedProviderRules ?? InMemorySecureStore(),
       awgTuning = awgTuning ?? InMemorySecureStore(),
       proxyProfile = proxyProfile ?? InMemorySecureStore(),
       mcpAccess = mcpAccess ?? InMemorySecureStore(),
       webDav = webDav ?? InMemorySecureStore(),
       iconImages = iconImages ?? InMemorySecureStore(),
       device = device ?? InMemorySecureStore(),
       premium = premium ?? InMemorySecureStore(),
       gatewayMirrors = gatewayMirrors ?? InMemorySecureStore(),
       geoTables = geoTables ?? const GeoTablesStore(_noDirectory),
       font = font ?? MemoryFileStore(),
       wallpaper = wallpaper ?? MemoryFileStore();

  SecureStore servers;
  SecureStore knownHosts;
  SecureStore trafficPolicy;
  SecureStore settingsProfiles;
  SecureStore listChecks;
  SecureStore trustedNetworks;
  SecureStore issuedConfigs;
  SecureStore staleAccesses;
  SecureStore savedAwgSets;
  SecureStore savedXraySets;
  SecureStore providerRules;
  SecureStore receivedProviderRules;
  SecureStore awgTuning;
  SecureStore proxyProfile;
  SecureStore mcpAccess;
  SecureStore webDav;
  SecureStore iconImages;
  SecureStore device;
  SecureStore premium;
  SecureStore gatewayMirrors;

  /// Null, as on a host that keeps no files, unless a test wants the copies.
  SecureStore? localCopies;

  GeoTablesStore geoTables;
  ChosenFileStore font;
  ChosenFileStore wallpaper;

  List<Override> get overrides => [
    secureStoreProvider.overrideWith((ref) async => servers),
    knownHostsStoreProvider.overrideWith((ref) async => knownHosts),
    trafficPolicyStoreProvider.overrideWith((ref) async => trafficPolicy),
    settingsProfilesStoreProvider.overrideWith((ref) async => settingsProfiles),
    listChecksStoreProvider.overrideWith((ref) async => listChecks),
    trustedNetworksStoreProvider.overrideWith((ref) async => trustedNetworks),
    issuedConfigsStoreProvider.overrideWith((ref) async => issuedConfigs),
    staleAccessesStoreProvider.overrideWith((ref) async => staleAccesses),
    savedAwgSetsStoreProvider.overrideWith((ref) async => savedAwgSets),
    savedXraySetsStoreProvider.overrideWith((ref) async => savedXraySets),
    providerRulesStoreProvider.overrideWith((ref) async => providerRules),
    receivedProviderRulesStoreProvider.overrideWith(
      (ref) async => receivedProviderRules,
    ),
    awgTuningStoreProvider.overrideWith((ref) async => awgTuning),
    proxyProfileStoreProvider.overrideWith((ref) async => proxyProfile),
    mcpAccessStoreProvider.overrideWith((ref) async => mcpAccess),
    webDavStoreProvider.overrideWith((ref) async => webDav),
    iconImagesStoreProvider.overrideWith((ref) async => iconImages),
    deviceStoreProvider.overrideWith((ref) async => device),
    premiumStoreProvider.overrideWith((ref) async => premium),
    gatewayMirrorsStoreProvider.overrideWith((ref) async => gatewayMirrors),
    localCopiesStoreProvider.overrideWith((ref) async => localCopies),
    geoTablesStoreProvider.overrideWithValue(geoTables),
    providerGeoTablesStoreProvider.overrideWithValue(
      ProviderGeoTablesStore(_noDirectory),
    ),
    ruleListStoreProvider.overrideWithValue(RuleListStore(_noDirectory)),
    customFontStoreProvider.overrideWithValue(font),
    wallpaperStoreProvider.overrideWithValue(wallpaper),
    manualInstallsProvider.overrideWith((ref) async => null),
  ];
}

Future<Directory?> _noDirectory() async => null;
