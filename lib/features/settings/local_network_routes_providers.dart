import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/traffic/local_network_route.dart';

part 'local_network_routes_providers.g.dart';

/// As the service last named them, empty where it names none.
@Riverpod(keepAlive: true)
class UnreachableGatewaysController extends _$UnreachableGatewaysController {
  @override
  List<LocalNetworkRoute> build() => const <LocalNetworkRoute>[];

  void report(List<LocalNetworkRoute> routes) {
    if (listEquals(routes, state)) return;
    state = routes;
  }
}

/// Whether the live session's interface still routes the local networks it
/// was built for, as the service last said.
@Riverpod(keepAlive: true)
class LocalNetworksBehindController extends _$LocalNetworksBehindController {
  @override
  bool build() => false;

  void report({required bool behind}) => state = behind;
}
