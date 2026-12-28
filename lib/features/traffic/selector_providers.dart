import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';

part 'selector_providers.g.dart';

/// `selectorId=serverId` entries: the device's own, kept out of the policy so
/// a switch in the sheet neither edits a profile nor writes a backup entry.
const String _selectorChoicesKey = 'selectors.choices';

const Set<String> selectorPreferenceKeys = <String>{_selectorChoicesKey};

/// The server picked by hand in each manual selector on this device.
@Riverpod(keepAlive: true)
class SelectorChoices extends _$SelectorChoices {
  @override
  Map<String, String> build() {
    final stored =
        ref
            .watch(sharedPreferencesProvider)
            .getStringList(_selectorChoicesKey) ??
        const [];
    return {
      for (final entry in stored)
        if (entry.indexOf('=') case final at when at > 0)
          entry.substring(0, at): entry.substring(at + 1),
    };
  }

  Future<void> choose(String selectorId, String serverId) async {
    if (state[selectorId] == serverId) return;
    state = {...state, selectorId: serverId};
    await ref.read(sharedPreferencesProvider).persistStringList(
      _selectorChoicesKey,
      [for (final MapEntry(:key, :value) in state.entries) '$key=$value'],
    );
  }
}
