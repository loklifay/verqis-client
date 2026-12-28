import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';

import '../tunnel/fake_tunnel_channel.dart';
import 'fake_service.dart';

/// The tunnel and the desktop service as a whole-app test sees them: a fake
/// channel and a client talking to an in-memory service, never the machine's
/// pipe.
final class TestService {
  const TestService({
    required this.channel,
    this.client,
    this.service,
    this.status = ServiceStatus.ready,
    this.statuses,
  });

  /// The test disposes it, as it creates it.
  final FakeTunnelChannel channel;

  /// Null for one over a fresh [FakeService], owned by the container. One from
  /// `setUp` is awaited ready there, or its failure at dispose goes uncaught.
  final ServiceClient? client;

  /// The service the container's own client talks to when [client] is null.
  final FakeService? service;

  /// What the service is said to be, null for a host without one.
  final ServiceStatus? status;

  /// Given instead of [status] by a test that changes it as it goes.
  final Stream<ServiceStatus>? statuses;

  List<Override> get overrides => [
    tunnelChannelProvider.overrideWithValue(channel),
    switch (client) {
      final client? => serviceClientProvider.overrideWithValue(client),
      null => serviceClientProvider.overrideWith((ref) {
        final client = ServiceClient((service ?? FakeService()).connect);
        ref.onDispose(() => unawaited(client.dispose()));
        return client;
      }),
    },
    desktopServiceStatusProvider.overrideWith(
      (ref) =>
          statuses ??
          switch (status) {
            final status? => Stream.value(status),
            null => const Stream<ServiceStatus>.empty(),
          },
    ),
  ];
}
