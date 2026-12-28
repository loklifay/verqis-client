import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/settings/session_preferences.dart';
import '../../data/traffic/telegram_community.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../settings/settings_providers.dart';
import '../home/connection_providers.dart';

part 'telegram_community_providers.g.dart';

/// A cache rather than a setting: a reset of the settings keeps it.
const Set<String> telegramCommunityPreferenceKeys = <String>{
  dpiTelegramCommunityDomainsKey,
  dpiTelegramCommunityAtKey,
};

const Duration _refreshEvery = Duration(days: 1);

typedef TelegramCommunityFetch = Future<List<String>?> Function();

/// A seam so tests need no network.
@Riverpod(keepAlive: true)
TelegramCommunityFetch telegramCommunityFetch(Ref ref) =>
    () => fetchTelegramCommunity(via: ref.read(ownFetchProxyProvider));

/// The shared zones as last fetched, or as this build carries them.
@Riverpod(keepAlive: true)
class TelegramCommunityDomainsController
    extends _$TelegramCommunityDomainsController {
  @override
  List<String> build() => storedTelegramCommunityDomains(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  /// Asks only while the shared list is on, so a device that never turned it
  /// on never asks GitHub. A failure leaves what was there and is asked
  /// again on the next tick.
  Future<void> refreshIfDue() async {
    if (!ref.read(dpiTelegramCommunityControllerProvider)) return;
    final preferences = ref.read(sharedPreferencesProvider);
    final fetchedAt = preferences.getInt(dpiTelegramCommunityAtKey);
    if (fetchedAt != null &&
        DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(fetchedAt),
            ) <
            _refreshEvery) {
      return;
    }

    final domains = await ref.read(telegramCommunityFetchProvider)();
    if (!ref.mounted || domains == null) return;
    state = domains;
    await preferences.persistStringList(
      dpiTelegramCommunityDomainsKey,
      domains,
    );
    await preferences.persistInt(
      dpiTelegramCommunityAtKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }
}

/// What the relay tries before `kwsN.web.telegram.org`, as the screen shows it.
@Riverpod(keepAlive: true)
TelegramEndpoints telegramEndpoints(Ref ref) => TelegramEndpoints(
  fronting: ref.watch(dpiTelegramFrontingControllerProvider),
  workers: ref.watch(dpiTelegramWorkersControllerProvider),
  community: ref.watch(dpiTelegramCommunityControllerProvider)
      ? ref.watch(telegramCommunityDomainsControllerProvider)
      : const [],
);
