import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'logging_providers.g.dart';

/// Separate sources, as their clocks differ and merging would invent an order.
/// On the desktop the tunnel writes into the service's ring.
enum LogSource { app, tunnel, service }

/// The source the log screen opens on, kept for the session.
@Riverpod(keepAlive: true)
class LogSourceController extends _$LogSourceController {
  @override
  LogSource build() => LogSource.app;

  void select(LogSource source) => state = source;
}

/// The size of the tunnel's own file as last read: measuring it means reading
/// the whole file, which only the log screen does.
@Riverpod(keepAlive: true)
class TunnelLogBytes extends _$TunnelLogBytes {
  @override
  int? build() => null;

  void measured(int bytes) => state = bytes;
}
