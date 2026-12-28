import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/config/json_read.dart';
import 'theme_providers.dart';

part 'look_preferences.g.dart';

/// What every look of the app reads its choices through, so a restored look
/// is read again by all of them at once.
@Riverpod(keepAlive: true)
class LookPreferences extends _$LookPreferences {
  @override
  SharedPreferencesWithCache build() => ref.watch(sharedPreferencesProvider);

  void reread() => ref.notifyListeners();
}

extension LookReads on SharedPreferencesWithCache {
  /// [fallback] for a name none of [values] carries, an absent one included.
  T named<T extends Enum>(List<T> values, String key, T fallback) =>
      enumNamed(values, getString(key)) ?? fallback;
}
