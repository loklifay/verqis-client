import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/tunnel/probe_result.dart';
import '../../domain/server/server.dart';
import 'liveness_providers.dart';
import 'subscription_arrangement.dart';

part 'ping_order.g.dart';

/// Reorders servers for show, the stored order untouched.
typedef ServerOrder = List<Server> Function(List<Server> servers);

/// By the last finished measurement: rows that moved with every answer of a
/// run would slip from under the finger.
@riverpod
class PingOrder extends _$PingOrder {
  @override
  ServerOrder build() {
    ref.listen(serverLivenessControllerProvider, (_, liveness) {
      if (!liveness.running) state = _orderOf(liveness);
    });
    return _orderOf(ref.read(serverLivenessControllerProvider));
  }

  static ServerOrder _orderOf(LivenessState liveness) {
    final Map<String, ProbeResult?> pings = {};
    ProbeResult? pingOf(Server server) =>
        pings.putIfAbsent(server.id, () => liveness.displayOf(server.id));
    return (servers) {
      final ordered = [...servers];
      mergeSort(
        ordered,
        compare: (left, right) => comparePings(pingOf(left), pingOf(right)),
      );
      return ordered;
    };
  }
}
