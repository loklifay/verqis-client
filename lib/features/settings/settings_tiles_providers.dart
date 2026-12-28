import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_stores.dart';
import '../../data/settings/preference_writes.dart';
import '../traffic/traffic_providers.dart';
import 'settings_tile.dart';

part 'settings_tiles_providers.g.dart';

const Set<String> settingsTilesPreferenceKeys = <String>{
  settingsTilesPreferenceKey,
};

/// The tiles pinned over the settings' groups, in the order they stand.
@Riverpod(keepAlive: true)
class SettingsTilesController extends _$SettingsTilesController {
  /// Until the person arranges them: split tunnelling alone, and only where
  /// its rules are set.
  @override
  List<SettingsTile> build() {
    if (ref
            .watch(sharedPreferencesProvider)
            .getStringList(settingsTilesPreferenceKey)
        case final stored?) {
      return [for (final tile in stored) ?SettingsTile.decode(tile)];
    }
    final policy = ref.watch(activeTrafficPolicyProvider);
    return [
      if (policy.rulesEnabled ||
          policy.appListActs(onDesktop: ref.watch(onDesktopHostProvider)))
        const SettingsTile(
          SwitchTile(SettingsSwitch.splitTunneling),
          SettingsTileSize.small,
        ),
    ];
  }

  Future<void> pin(SettingsTileContent content) async {
    if (state.any((tile) => tile.content == content)) return;
    await _store([...state, SettingsTile(content, content.sizes.first)]);
  }

  Future<void> unpin(SettingsTileContent content) => _store([
    for (final tile in state)
      if (tile.content != content) tile,
  ]);

  Future<void> resize(SettingsTileContent content) => _store([
    for (final tile in state) tile.content == content ? tile.resized() : tile,
  ]);

  Future<void> move(int from, int to) {
    final tiles = [...state];
    tiles.insert(to, tiles.removeAt(from));
    return _store(tiles);
  }

  Future<void> _store(List<SettingsTile> tiles) async {
    state = tiles;
    await ref.read(sharedPreferencesProvider).persistStringList(
      settingsTilesPreferenceKey,
      [for (final tile in tiles) tile.encode()],
    );
  }
}
