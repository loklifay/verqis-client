import 'package:meta/meta.dart';

import '../../domain/server/port_forwarding.dart';
import '../ssh/container_runtime.dart';
import '../ssh/ssh_session.dart';
import 'iptables_rules.dart';

/// A forwarding rule this app did not add: shown, never touched.
@immutable
final class ForeignForward {
  const ForeignForward({
    required this.transport,
    required this.ports,
    required this.target,
  });

  final String transport;
  final String ports;
  final String target;
}

/// Only `PREROUTING`: Docker's own ports live in the `DOCKER` chain.
Future<List<ForeignForward>> readForeignForwards(SshSession session) async {
  final result = await session.run(preroutingRules);
  return parseForeignForwards(result.stdout);
}

List<ForeignForward> parseForeignForwards(String rules) {
  final foreign = <ForeignForward>[];
  for (final line in rules.split('\n')) {
    if (!line.contains('-j DNAT')) continue;
    if (ownRuleTags.any(line.contains)) continue;

    final target = RegExp(r'--to-destination\s+(\S+)').firstMatch(line);
    final ports = RegExp(r'--dport\s+(\S+)').firstMatch(line);
    final transport = RegExp(r'-p\s+(\S+)').firstMatch(line);
    if (target == null) continue;

    foreign.add(
      ForeignForward(
        transport: transport?.group(1) ?? '',
        ports: ports?.group(1) ?? '',
        target: target.group(1)!,
      ),
    );
  }
  return foreign;
}

/// What already holds any of [wanted], named, or null. A foreign `DNAT` rule
/// counts too, as the earlier rule in the chain wins. Rules tagged any of
/// [ownTags] are not a conflict.
Future<String?> portConflictOn(
  SshSession session,
  Iterable<PortRange> wanted, {
  required List<String> ownTags,
}) async {
  for (final entry in (await busyPortsOn(session)).entries) {
    for (final range in wanted) {
      if (range.contains(entry.key)) return '${entry.key} (${entry.value})';
    }
  }

  final rules = await session.run(preroutingRules);
  for (final line in rules.stdout.split('\n')) {
    if (!line.contains('-j DNAT')) continue;
    if (ownTags.any(line.contains)) continue;
    if (dportRangeOf(line) case final PortRange taken) {
      if (!wanted.any(taken.overlaps)) continue;
      final target = RegExp(r'--to-destination\s+(\S+)')
          .firstMatch(line)
          ?.group(1);
      return target == null ? '$taken' : '$taken ($target)';
    }
  }

  return null;
}

/// What listens on this machine, by port, on [transport] alone when named.
/// One call for all ports: `lsof` is slow on a busy server.
Future<Map<int, String>> busyPortsOn(
  SshSession session, {
  String? transport,
}) async {
  return switch (await session.runtime()) {
    DockerRuntime() => parseBusyPorts(
      (await session.run(_busyPortsCommand)).stdout,
      transport: transport,
    ),
    FreeBsdHostRuntime() => parseSockstat(
      (await session.run(_sockstatCommand)).stdout,
      transport: transport,
    ),
  };
}

const String _busyPortsCommand =
    'sudo lsof -i -P -n 2>/dev/null || sudo ss -lntupH 2>/dev/null || true';

const String _sockstatCommand = 'sudo sockstat -46l 2>/dev/null || true';

/// `USER COMMAND PID FD PROTO LOCAL FOREIGN`. A kernel socket, such as the
/// one `if_amn` binds, is owned by `?`.
Map<int, String> parseSockstat(String output, {String? transport}) {
  final ports = <int, String>{};
  for (final line in output.split('\n')) {
    final columns = line.trim().split(RegExp(r'\s+'));
    if (columns.length < 6) continue;
    final proto = columns[4].toLowerCase();
    if (!proto.startsWith('tcp') && !proto.startsWith('udp')) continue;
    if (transport != null && !proto.startsWith(transport)) continue;
    final local = columns[5];
    final port = int.tryParse(local.substring(local.lastIndexOf(':') + 1));
    if (port == null || port < minimumPort || port > maximumPort) continue;
    ports[port] ??= columns[1];
  }
  return ports;
}

/// Reads both the `lsof` table and the `ss` output.
Map<int, String> parseBusyPorts(String output, {String? transport}) {
  final ports = <int, String>{};

  for (final line in output.split('\n')) {
    if (line.trim().isEmpty) continue;
    final columns = line.trim().split(RegExp(r'\s+'));

    final holder = RegExp(r'users:\(\("([^"]+)"').firstMatch(line);
    if (holder != null) {
      if (transport != null && columns.first.toLowerCase() != transport) {
        continue;
      }
      for (final port in _listeningPortsIn(line)) {
        ports[port] ??= holder.group(1)!;
      }
      continue;
    }

    if (columns.length < 2 || int.tryParse(columns[1]) == null) continue;
    if (transport != null && !columns.contains(transport.toUpperCase())) {
      continue;
    }
    if (!line.contains('LISTEN') && !line.contains('UDP')) continue;
    for (final port in _listeningPortsIn(line)) {
      ports[port] ??= columns.first;
    }
  }

  return ports;
}

/// The peer after `->` of a connected `lsof` socket holds nothing here.
Iterable<int> _listeningPortsIn(String line) sync* {
  final local = line.split('->').first;
  for (final match in RegExp(r':(\d{1,5})\b').allMatches(local)) {
    final port = int.tryParse(match.group(1)!);
    if (port != null && port >= minimumPort && port <= maximumPort) yield port;
  }
}
