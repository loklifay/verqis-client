import 'dart:convert';

import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../config/config_keys.dart';

/// Beyond this many characters the far end of the circle is left out: the list
/// travels to the Android service in one message.
const int serverCircleBudgetChars = 128000;

/// [built] with the configs «Change server» steps through, from the one after
/// [activeId] round to it, in the order [activeId]'s group is shown.
Result<Map<String, Object?>> withServerCircle(
  Result<Map<String, Object?>> built, {
  required String activeId,
  required ServerCatalog catalog,
  required Map<String, Server> servers,
  required Result<Map<String, Object?>> Function(Server server) configOf,
}) {
  if (built case Failure()) return built;
  final group = catalog.groupOf(activeId);
  // A Premium server is issued when raised, nothing here could build it.
  if (group?.source is PremiumSource) return built;
  final members = [
    for (final id in switch (group) {
      final group? => group.pinnedFirst(group.serverIds, (id) => id),
      null => [
        for (final entry in catalog.entries)
          if (entry case ServerEntry(:final serverId)) serverId,
      ],
    })
      if (servers[id] case final server? when !server.hidden || id == activeId)
        server,
  ];
  final at = members.indexWhere((server) => server.id == activeId);
  if (at < 0 || members.length < 2) return built;
  final entries = <Map<String, Object?>>[];
  var spent = 0;
  for (var step = 1; step <= members.length; step++) {
    final server = members[(at + step) % members.length];
    if (configOf(server) case Success(:final value)) {
      final entry = <String, Object?>{'config': value};
      spent += jsonEncode(entry).length;
      if (spent > serverCircleBudgetChars) break;
      entries.add(entry);
    }
  }
  if (entries.length < 2) return built;
  return switch (built) {
    Success(:final value) => Result.success({
      ...value,
      ConfigKeys.serverCircle: entries,
    }),
    _ => built,
  };
}
