import 'dart:async';

import 'package:go_router/go_router.dart';

import 'setting_links.dart';

extension SettingNavigation on GoRouter {
  /// Usable above the navigator, never stacks the top screen twice.
  void openSetting(SettingLink link) {
    final current = state.uri;
    if (current.path != link.route) {
      unawaited(push<void>(link.location));
      return;
    }
    if (link.isScreen || current.toString() == link.location) return;
    unawaited(pushReplacement<void>(link.location));
  }
}
