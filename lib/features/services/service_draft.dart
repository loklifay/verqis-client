import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';

part 'service_draft.g.dart';

/// Held here rather than in the route: a link cannot carry the settings map.
@immutable
final class ServiceDraft {
  const ServiceDraft({
    required this.server,
    required this.service,
    required this.settings,
  });

  final Server server;
  final ServiceContainer service;
  final Map<String, Object?> settings;
}

/// Kept alive: nothing listens between the screen that fills it and the one
/// that reads it.
@Riverpod(keepAlive: true)
class ServiceDraftController extends _$ServiceDraftController {
  @override
  ServiceDraft? build() => null;

  void start({
    required Server server,
    required ServiceContainer service,
    required Map<String, Object?> settings,
  }) => state = ServiceDraft(
    server: server,
    service: service,
    settings: settings,
  );
}
