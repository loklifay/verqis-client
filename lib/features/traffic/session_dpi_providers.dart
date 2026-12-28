import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/result.dart';
import '../../data/traffic/session_dpi.dart';
import '../home/connection_providers.dart';

part 'session_dpi_providers.g.dart';

/// Null for a session whose config this window cannot read, and with none up.
@riverpod
SessionDpi? liveSessionDpi(Ref ref) =>
    switch (ref.watch(liveSessionConfigProvider)) {
      LiveSessionRead(:final config) => sessionDpiOf(config),
      NoLiveSession() || LiveSessionUnread() => null,
    };

/// The next connection's, null while it cannot be built.
@riverpod
SessionDpi? nextSessionDpi(Ref ref) =>
    switch (ref.watch(activeTunnelConfigProvider)) {
      Success(:final value) => sessionDpiOf(value),
      _ => null,
    };
