import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/home_list_look.dart';
import '../../domain/settings/server_list_look.dart';
import '../../app/theme/look_preferences.dart';

part 'home_list_look_providers.g.dart';

const String _skinKey = 'homeList.skin';
const String _pingStyleKey = 'homeList.pingStyle';
const String _tintedFigureKey = 'homeList.tintedFigure';
const String _foldersKey = 'homeList.folders';
const String _showAddressKey = 'homeList.showAddress';
const String _statusDotKey = 'homeList.statusDot';
const String _protocolColumnKey = 'homeList.protocolColumn';
const String _regionChipsKey = 'homeList.regionChips';
const String _heightKey = 'homeList.height';
const String _railLabelsKey = 'homeList.railLabels';
const String _backingKey = 'homeList.backing';
const String _openFoldersKey = 'homeList.openFolders';

/// Chosen on the dropdown's settings screen, so a reset of the settings takes
/// them.
const Set<String> homeListLookPreferenceKeys = <String>{
  _skinKey,
  _pingStyleKey,
  _tintedFigureKey,
  _foldersKey,
  _showAddressKey,
  _statusDotKey,
  _protocolColumnKey,
  _regionChipsKey,
  _heightKey,
  _railLabelsKey,
  _backingKey,
};

/// The folders the dropdown was closed with: state, not a setting.
const Set<String> homeListStatePreferenceKeys = <String>{_openFoldersKey};

@Riverpod(keepAlive: true)
class HomeListLookController extends _$HomeListLookController {
  @override
  HomeListLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = HomeListLook();
    final named = preferences.named;
    bool flag(String key, bool fallback) =>
        preferences.getBool(key) ?? fallback;

    return HomeListLook(
      skin: named(HomeListSkin.values, _skinKey, defaults.skin),
      pingStyle: named(PingStyle.values, _pingStyleKey, defaults.pingStyle),
      tintedFigure: flag(_tintedFigureKey, defaults.tintedFigure),
      folders: named(HomeListFolders.values, _foldersKey, defaults.folders),
      showAddress: flag(_showAddressKey, defaults.showAddress),
      statusDot: flag(_statusDotKey, defaults.statusDot),
      protocolColumn: flag(_protocolColumnKey, defaults.protocolColumn),
      regionChips: flag(_regionChipsKey, defaults.regionChips),
      height: named(HomeListHeight.values, _heightKey, defaults.height),
      railLabels: flag(_railLabelsKey, defaults.railLabels),
      backing: named(HomeListBacking.values, _backingKey, defaults.backing),
    );
  }

  Future<void> setSkin(HomeListSkin skin) async {
    state = state.copyWith(skin: skin);
    await _persistName(_skinKey, skin);
  }

  Future<void> setPingStyle(PingStyle style) async {
    state = state.copyWith(pingStyle: style);
    await _persistName(_pingStyleKey, style);
  }

  Future<void> setTintedFigure(bool on) async {
    state = state.copyWith(tintedFigure: on);
    await _persist(_tintedFigureKey, on);
  }

  Future<void> setFolders(HomeListFolders folders) async {
    state = state.copyWith(folders: folders);
    await _persistName(_foldersKey, folders);
  }

  Future<void> setShowAddress(bool on) async {
    state = state.copyWith(showAddress: on);
    await _persist(_showAddressKey, on);
  }

  Future<void> setStatusDot(bool on) async {
    state = state.copyWith(statusDot: on);
    await _persist(_statusDotKey, on);
  }

  Future<void> setProtocolColumn(bool on) async {
    state = state.copyWith(protocolColumn: on);
    await _persist(_protocolColumnKey, on);
  }

  Future<void> setRegionChips(bool on) async {
    state = state.copyWith(regionChips: on);
    await _persist(_regionChipsKey, on);
  }

  Future<void> setHeight(HomeListHeight height) async {
    state = state.copyWith(height: height);
    await _persistName(_heightKey, height);
  }

  Future<void> setRailLabels(bool on) async {
    state = state.copyWith(railLabels: on);
    await _persist(_railLabelsKey, on);
  }

  Future<void> setBacking(HomeListBacking backing) async {
    state = state.copyWith(backing: backing);
    await _persistName(_backingKey, backing);
  }

  Future<void> _persist(String key, bool value) =>
      ref.read(sharedPreferencesProvider).persistBool(key, value);

  Future<void> _persistName(String key, Enum value) =>
      ref.read(sharedPreferencesProvider).persistString(key, value.name);
}

/// The folders the dropdown last stood with open, for
/// [HomeListFolders.remembered]. A folder that is gone stays harmlessly.
@Riverpod(keepAlive: true)
class HomeListOpenFoldersController extends _$HomeListOpenFoldersController {
  @override
  Set<String> build() => {
    ...?ref.watch(lookPreferencesProvider).getStringList(_openFoldersKey),
  };

  Future<void> remember(Set<String> open) async {
    if (open.length == state.length && open.containsAll(state)) return;
    state = {...open};
    await ref.read(sharedPreferencesProvider).persistStringList(
      _openFoldersKey,
      [...open],
    );
  }
}
