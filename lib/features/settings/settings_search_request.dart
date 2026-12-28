import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'settings_search_request.g.dart';

/// The accelerator is pressed above the navigator, often before the field
/// exists, so it leaves a request.
@Riverpod(keepAlive: true)
class SettingsSearchRequest extends _$SettingsSearchRequest {
  @override
  bool build() => false;

  void ask() => state = true;

  /// Whether there was a request to answer. Taking it clears it.
  bool take() {
    final asked = state;
    state = false;
    return asked;
  }
}
