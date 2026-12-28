import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/server_list_look.dart';
import '../../app/theme/look_preferences.dart';

part 'server_list_look_providers.g.dart';

const String _skinKey = 'serverList.skin';
const String _pingStyleKey = 'serverList.pingStyle';
const String _tintedFigureKey = 'serverList.tintedFigure';
const String _usageBarKey = 'serverList.usageBar';
const String _activeCardKey = 'serverList.activeCard';
const String _jumpToActiveKey = 'serverList.jumpToActive';
const String _statusDotKey = 'serverList.statusDot';
const String _dividersKey = 'serverList.dividers';
const String _showAddressKey = 'serverList.showAddress';
const String _byPingKey = 'serverList.byPing';
const String _openFoldersKey = 'serverList.openFolders';
const String _favoritesFolderKey = 'serverList.favoritesFolder';

/// Chosen by hand, on the list or its settings screen, so a reset of the
/// settings takes them.
const Set<String> serverListLookPreferenceKeys = <String>{
  _skinKey,
  _pingStyleKey,
  _tintedFigureKey,
  _usageBarKey,
  _activeCardKey,
  _jumpToActiveKey,
  _statusDotKey,
  _dividersKey,
  _showAddressKey,
  _byPingKey,
  _favoritesFolderKey,
};

/// The folders left open, which is list state and not a setting.
const Set<String> serverListStatePreferenceKeys = <String>{_openFoldersKey};

@Riverpod(keepAlive: true)
class ServerListLookController extends _$ServerListLookController {
  @override
  ServerListLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = ServerListLook();
    final named = preferences.named;
    bool flag(String key, bool fallback) =>
        preferences.getBool(key) ?? fallback;

    return ServerListLook(
      skin: named(ServerListSkin.values, _skinKey, defaults.skin),
      pingStyle: named(PingStyle.values, _pingStyleKey, defaults.pingStyle),
      tintedFigure: flag(_tintedFigureKey, defaults.tintedFigure),
      usageBar: flag(_usageBarKey, defaults.usageBar),
      activeCard: flag(_activeCardKey, defaults.activeCard),
      jumpToActive: flag(_jumpToActiveKey, defaults.jumpToActive),
      statusDot: flag(_statusDotKey, defaults.statusDot),
      dividers: flag(_dividersKey, defaults.dividers),
      showAddress: flag(_showAddressKey, defaults.showAddress),
      byPing: flag(_byPingKey, defaults.byPing),
    );
  }

  Future<void> setSkin(ServerListSkin skin) async {
    state = state.copyWith(skin: skin);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_skinKey, skin.name);
  }

  Future<void> setPingStyle(PingStyle style) async {
    state = state.copyWith(pingStyle: style);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_pingStyleKey, style.name);
  }

  Future<void> setTintedFigure(bool on) async {
    state = state.copyWith(tintedFigure: on);
    await _persist(_tintedFigureKey, on);
  }

  Future<void> setUsageBar(bool on) async {
    state = state.copyWith(usageBar: on);
    await _persist(_usageBarKey, on);
  }

  Future<void> setActiveCard(bool on) async {
    state = state.copyWith(activeCard: on);
    await _persist(_activeCardKey, on);
  }

  Future<void> setJumpToActive(bool on) async {
    state = state.copyWith(jumpToActive: on);
    await _persist(_jumpToActiveKey, on);
  }

  Future<void> setStatusDot(bool on) async {
    state = state.copyWith(statusDot: on);
    await _persist(_statusDotKey, on);
  }

  Future<void> setDividers(bool on) async {
    state = state.copyWith(dividers: on);
    await _persist(_dividersKey, on);
  }

  Future<void> setShowAddress(bool on) async {
    state = state.copyWith(showAddress: on);
    await _persist(_showAddressKey, on);
  }

  Future<void> setByPing(bool on) async {
    state = state.copyWith(byPing: on);
    await _persist(_byPingKey, on);
  }

  Future<void> _persist(String key, bool value) =>
      ref.read(sharedPreferencesProvider).persistBool(key, value);
}

/// The folders open in place on the server list. A removed folder stays in the
/// set harmlessly until it is toggled.
@Riverpod(keepAlive: true)
class OpenFoldersController extends _$OpenFoldersController {
  @override
  Set<String> build() => {
    ...?ref.watch(lookPreferencesProvider).getStringList(_openFoldersKey),
  };

  Future<void> toggle(String groupId) => _set(
    state.contains(groupId)
        ? ({...state}..remove(groupId))
        : {...state, groupId},
  );

  Future<void> open(String groupId) async {
    if (state.contains(groupId)) return;
    await _set({...state, groupId});
  }

  Future<void> _set(Set<String> open) async {
    state = open;
    await ref.read(sharedPreferencesProvider).persistStringList(
      _openFoldersKey,
      [...open],
    );
  }
}

/// The folder a press on «Favorites» opens, null for every group's. A
/// removed folder is forgotten by whoever finds it gone.
@Riverpod(keepAlive: true)
class FavoritesFolderController extends _$FavoritesFolderController {
  @override
  String? build() =>
      ref.watch(lookPreferencesProvider).getString(_favoritesFolderKey);

  Future<void> remember(String? groupId) async {
    if (state == groupId) return;
    state = groupId;
    final preferences = ref.read(sharedPreferencesProvider);
    await (groupId == null
        ? preferences.forget(_favoritesFolderKey)
        : preferences.persistString(_favoritesFolderKey, groupId));
  }
}
