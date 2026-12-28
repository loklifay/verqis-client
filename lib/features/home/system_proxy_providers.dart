import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/desktop/system_proxy.dart';
import 'connection_fallback_providers.dart';

export '../../data/desktop/system_proxy.dart';

part 'system_proxy_providers.g.dart';

/// WinINet exists on Windows only.
@Riverpod(keepAlive: true)
bool systemProxySupported(Ref ref) => Platform.isWindows;

@Riverpod(keepAlive: true)
SystemProxyCheck systemProxyCheck(Ref ref) =>
    ref.watch(systemProxySupportedProvider)
    ? checkSystemProxy
    : () async => const NoSystemProxy();

/// Nothing announces a change of the setting, so it is read again when the
/// window comes back and whenever the session changes state.
@Riverpod(keepAlive: true)
Future<SystemProxyFinding> systemProxy(Ref ref) {
  final check = ref.watch(systemProxyCheckProvider);
  final lifecycle = AppLifecycleListener(
    onResume: ref.invalidateSelf,
    onShow: ref.invalidateSelf,
  );
  ref.onDispose(lifecycle.dispose);
  ref.listen(displayedConnectionStatusProvider, (previous, next) {
    if (previous != next) ref.invalidateSelf();
  });
  return check();
}
