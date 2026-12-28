import 'dart:convert';

import '../../../core/digest.dart';
import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/port_forwarding.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/port_forwarding_codec.dart';
import '../../config/protocol_codec.dart';
import '../../ssh/script_registry.dart';
import '../../ssh/ssh_session.dart';
import '../host_go_tool.dart';
import '../host_ports.dart';
import '../iptables_rules.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';

/// Forwards public ports to a device inside the tunnel in two hops, machine to
/// container and container to tunnel, as the host has no route into the tunnel
/// subnet. The pool takes the first hop, the in-container port mapper the second.
final class PortForwardingPatch implements ServerPatch {
  const PortForwardingPatch({this.scripts = const ScriptRegistry()});

  final ScriptRegistry scripts;

  static const String tag = forwardingRuleTag;

  static const HostGoTool _mapper = HostGoTool(
    name: 'portmap',
    package: './daemon',
    builtMarker: 'portmap-built',
  );

  static const String mapperInContainer = '/usr/local/bin/verqis-portmap';
  static const String mapperDirectoryInContainer = '$verqisDirectory/portmap';
  static const String policyPath = '$mapperDirectoryInContainer/policy';
  static const String leasesPath = '$mapperDirectoryInContainer/leases.json';

  /// Where the mapper answers inside the tunnel: `8454` and `5351` on the Go
  /// side, the second being NAT-PMP's own.
  static const int apiPort = 8454;
  static const int natPmpPort = 5351;

  static const String _poolSuffix = 'pool';

  static String directoryOf(String container) =>
      '$verqisDirectory/portmap/$container';

  /// Owns its rules inside the container apart from the patch's own, which
  /// the container hook drops and lays again at every start.
  static String mapperTag(String container) => 'verqis-portmap:$container:';

  @override
  ServerPatchId get id => ServerPatchId.portForwarding;

  @override
  PatchControl get control => PatchControl.withScreen;

  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final forwarding = decodePortForwarding(context.settings);
    if (forwarding.isEmpty) return const PatchPrecheck.ready();

    final claimed = [
      for (final rule in forwarding.rules) ...rule.ports,
      ...forwarding.pool,
    ];
    if (_firstOverlap(claimed) case final PortRange range) {
      return PatchPrecheck.blocked(
        PatchFailureReason.portInUse,
        detail: '$range',
      );
    }
    if (await portPublisherOn(context.session) == PortPublisher.unknown) {
      return const PatchPrecheck.blocked(PatchFailureReason.runtimeNotDocker);
    }

    final conflict = await portConflictOn(
      context.session,
      claimed,
      ownTags: ruleTagsOf(tag, context.containerName),
    );
    if (conflict != null) {
      return PatchPrecheck.blocked(
        PatchFailureReason.portInUse,
        detail: conflict,
      );
    }

    return const PatchPrecheck.ready(notices: {PatchNotice.internetExposure});
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final forwarding = decodePortForwarding(context.settings);
    if (forwarding.isEmpty) {
      await remove(context);
      return const PatchApplication();
    }

    await _dropVanished(context, forwarding.rules);
    if (forwarding.pool.isEmpty) {
      await _stopMapper(context);
    } else {
      await _buildMapper(context);
    }

    return PatchApplication(
      settings: encodePortForwarding(forwarding),
      containerHook: _containerHook(context, forwarding),
      hostHook: _hostHook(context, forwarding),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(
      'sudo sh -c '
      '${quoteForShell(_dropAllOnHost(context.containerName, context))}',
    );
    await context.session.runScriptInContainer(
      context.containerName,
      _dropAllInContainer(context.containerName),
    );
    // A pool taken away earlier stopped the mapper with it.
    if (decodePortForwarding(context.settings).pool.isNotEmpty) {
      await _stopMapper(context);
    }
  }

  /// Checks both hops: a reinstall silently drops the container's half.
  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final forwarding = decodePortForwarding(context.settings);
    if (forwarding.isEmpty) return ServerPatchState.absent;

    final host = await context.session.run(preroutingRules);
    if (host.stdout.trim().isEmpty) return ServerPatchState.unknown;

    final inside = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'iptables -t nat -S PREROUTING 2>/dev/null || true',
    );
    if (inside.stdout.trim().isEmpty) return ServerPatchState.unknown;

    final container = context.containerName;
    for (final rule in forwarding.rules) {
      if (!hasTaggedRule(host.stdout, tag, container, suffix: rule.id) ||
          !hasTaggedRule(inside.stdout, tag, container, suffix: rule.id)) {
        return ServerPatchState.absent;
      }
    }
    if (forwarding.pool.isNotEmpty) {
      if (!hasTaggedRule(host.stdout, tag, container, suffix: _poolSuffix)) {
        return ServerPatchState.absent;
      }
      final running = await context.session.run(
        'sudo docker exec $container pgrep -f $mapperInContainer '
        '> /dev/null 2>&1 < /dev/null && echo running || echo stopped',
      );
      if (running.stdout.trim() != 'running') return ServerPatchState.absent;
    }
    return ServerPatchState.applied;
  }

  static PortRange? _firstOverlap(List<PortRange> ranges) {
    for (var i = 0; i < ranges.length; i++) {
      for (var j = i + 1; j < ranges.length; j++) {
        if (ranges[i].overlaps(ranges[j])) return ranges[j];
      }
    }
    return null;
  }

  /// Terminated, since `amnezia-awg` is a prefix of `amnezia-awg2`.
  static String _containerTag(String container) => '$tag:$container:';

  static String _ruleTag(String container, String ruleId) =>
      '${_containerTag(container)}$ruleId';

  /// Built once per source: every grant applies the patch again, and a Go
  /// build on a small machine takes minutes.
  Future<void> _buildMapper(ServerPatchContext context) async {
    final sources = await scripts.portmap();
    final revision = sourceRevision(sources);
    final directory = directoryOf(context.containerName);
    final current = await context.session.run(
      'sudo cat $directory/revision 2>/dev/null || true',
    );
    final present = await context.session.run(
      'sudo test -x $directory/portmap && echo present || true',
    );
    if (current.stdout.trim() == revision &&
        present.stdout.trim() == 'present') {
      return;
    }

    await _mapper.build(
      context.session,
      directory: directory,
      sources: sources,
    );
    await writeHostFile(
      context.session,
      '$directory/revision',
      '$revision\n',
      mode: '0644',
    );
  }

  static String sourceRevision(Map<String, String> sources) => sha256Hex(
    utf8.encode(
      [
        for (final name in sources.keys.toList()..sort())
          '$name\n${sources[name]}',
      ].join('\n'),
    ),
  );

  Future<void> _stopMapper(ServerPatchContext context) async {
    final container = context.containerName;
    await context.session.run(
      'sudo docker exec $container pkill -f $mapperInContainer < /dev/null; '
      'sudo docker exec $container rm -rf $mapperInContainer '
      '$mapperDirectoryInContainer < /dev/null; '
      'sudo rm -rf ${directoryOf(container)}; true',
    );
    await context.session.runScriptInContainer(
      container,
      _dropMapperRules(container),
    );
  }

  /// Drops everything by the shared tag, then lays the current set, otherwise
  /// a removed rule would be left open with nothing naming it.
  static String _hostHook(
    ServerPatchContext context,
    PortForwarding forwarding,
  ) {
    final container = context.containerName;
    final buffer = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('# Written by the Verqis client: the host half of the')
      ..writeln('# port forwarding patch for $container.')
      ..writeln()
      ..write(dropTaggedHelper)
      ..writeln()
      ..write(
        containerAddressLookup(
          container,
          publishedPort: stockPortOf(context.container),
        ),
      )
      ..writeln()
      ..write(uplinkLookup)
      ..writeln()
      ..writeln(dropTaggedRules('nat', 'PREROUTING', tag, container))
      ..writeln(dropTaggedRules('filter', 'DOCKER-USER', tag, container))
      // Docker drops what it did not publish unless `DOCKER-USER` lets it through.
      ..writeln(
        'docker_user=\$(iptables -S DOCKER-USER > /dev/null 2>&1 && echo yes)',
      );

    void hop(String tagged, String transport, PortRange range, String to) =>
        buffer
          ..writeln(
            'iptables -t nat -A PREROUTING -i "\$uplink" -p $transport '
            '--dport ${range.rulePorts} '
            '-m comment --comment "$tagged" '
            '-j DNAT --to-destination "\$address:$to"',
          )
          ..writeln(
            '[ -z "\$docker_user" ] || iptables -A DOCKER-USER '
            '-d "\$address" -p $transport --dport ${range.rulePorts} '
            '-m comment --comment "$tagged" -j ACCEPT',
          );

    for (final rule in forwarding.rules) {
      for (final transport in rule.protocol.transports) {
        for (final range in rule.ports) {
          hop(
            _ruleTag(container, rule.id),
            transport,
            range,
            range.destinationPorts,
          );
        }
      }
    }
    if (forwarding.pool.isEmpty) return buffer.toString();

    for (final transport in ForwardedProtocol.both.transports) {
      for (final range in forwarding.pool) {
        hop(
          _ruleTag(container, _poolSuffix),
          transport,
          range,
          range.destinationPorts,
        );
      }
    }
    buffer
      ..writeln()
      ..write(_mapperStart(context, forwarding.pool));
    return buffer.toString();
  }

  /// The address NAT-PMP reports is the one the machine leaves by. Behind a
  /// provider's NAT it is private, and the app shows its own.
  static String _mapperStart(ServerPatchContext context, List<PortRange> pool) {
    final container = context.containerName;
    final directory = directoryOf(container);
    return '''
binary=$directory/portmap
[ -x "\$binary" ] || exit 0
waited=0
while [ "\$(docker inspect -f '{{.State.Running}}' $container 2>/dev/null)" != true ]; do
  waited=\$((waited + 1))
  [ \$waited -ge 60 ] && exit 1
  sleep 1
done
public=\$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \\([0-9.]*\\).*/\\1/p')
docker exec $container pkill -f $mapperInContainer < /dev/null
docker exec $container mkdir -p $mapperDirectoryInContainer < /dev/null
docker cp "\$binary" $container:$mapperInContainer < /dev/null || exit 1
docker exec -d $container $mapperInContainer -interface ${context.tunnelInterface} -pool ${formatPortList(pool).replaceAll(' ', '')} -policy $policyPath -state $leasesPath -tag ${mapperTag(container)} -public "\$public" < /dev/null
''';
  }

  static String _containerHook(
    ServerPatchContext context,
    PortForwarding forwarding,
  ) {
    final container = context.containerName;
    final buffer = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('# Written by the Verqis client: the port forwarding patch,')
      ..writeln('# re-applied at every start.')
      ..writeln()
      ..write(dropTaggedHelper)
      ..writeln()
      ..writeln(dropTaggedRules('nat', 'PREROUTING', tag, container))
      ..writeln(dropTaggedRules('filter', 'FORWARD', tag, container));

    for (final rule in forwarding.rules) {
      final tagged = _ruleTag(container, rule.id);
      for (final transport in rule.protocol.transports) {
        for (final range in rule.ports) {
          buffer
            ..writeln(
              // Not from the tunnel, or a device's own traffic to a remote port of that number is turned back.
              'iptables -t nat -A PREROUTING ! -i ${context.tunnelInterface} '
              '-p $transport --dport ${range.rulePorts} '
              '-m comment --comment "$tagged" '
              '-j DNAT --to-destination '
              '${rule.targetAddress}:${range.destinationPorts}',
            )
            ..writeln(
              'iptables -A FORWARD -o ${context.tunnelInterface} '
              '-d ${rule.targetAddress} -p $transport '
              '--dport ${range.rulePorts} '
              '-m comment --comment "$tagged" -j ACCEPT',
            );
        }
      }
    }

    if (forwarding.pool.isNotEmpty) {
      // Read by the mapper at every request, so a grant holds at once.
      buffer
        ..writeln()
        ..writeln('mkdir -p $mapperDirectoryInContainer')
        ..writeln("cat > $policyPath.new <<'POLICY'")
        ..write(policyText(forwarding.grants))
        ..writeln('POLICY')
        ..writeln('mv $policyPath.new $policyPath');
    }
    return buffer.toString();
  }

  /// One `<address> <limit>` line per grant, zero is no limit.
  static String policyText(Map<String, int> grants) =>
      [for (final MapEntry(:key, :value) in grants.entries) '$key $value\n']
          .join();

  /// Tracked connections go too, otherwise they outlive the rule.
  static String _dropAllOnHost(String container, ServerPatchContext context) {
    final buffer = StringBuffer()
      ..write(dropTaggedHelper)
      ..write(conntrackFlushHelper)
      ..writeln(dropTaggedRules('nat', 'PREROUTING', tag, container))
      ..writeln(dropTaggedRules('filter', 'DOCKER-USER', tag, container));

    final forwarding = decodePortForwarding(context.settings);
    for (final rule in forwarding.rules) {
      for (final transport in rule.protocol.transports) {
        for (final range in rule.ports) {
          buffer.writeln(
            'flush_conntrack $transport ${range.from} ${range.to}',
          );
        }
      }
    }
    for (final transport in ForwardedProtocol.both.transports) {
      for (final range in forwarding.pool) {
        buffer.writeln('flush_conntrack $transport ${range.from} ${range.to}');
      }
    }

    return (buffer..writeln('exit 0')).toString();
  }

  /// Flushes the tracked connections of rules no longer in the set, read off
  /// the machine: the hooks drop such rules without their connections.
  Future<void> _dropVanished(
    ServerPatchContext context,
    List<ForwardingRule> rules,
  ) async {
    final live = await context.session.run(preroutingRules);
    final kept = {
      for (final variant in ruleTagsOf(tag, context.containerName)) ...{
        for (final rule in rules) '$variant${rule.id}',
        '$variant$_poolSuffix',
      },
    };
    final ours = RegExp(
      '--comment "((?:${ruleTagsOf(tag, context.containerName).map(RegExp.escape).join('|')})[^"]*)"',
    );

    final script = StringBuffer();
    for (final line in live.stdout.split('\n')) {
      final tagged = ours.firstMatch(line)?.group(1);
      if (tagged == null || kept.contains(tagged)) continue;
      final transport = RegExp(r'-p (\w+)').firstMatch(line)?.group(1);
      final ports = dportRangeOf(line);
      if (transport == null || ports == null) continue;

      script
        ..writeln("drop_tagged nat PREROUTING '$tagged'")
        ..writeln("drop_tagged filter DOCKER-USER '$tagged'")
        ..writeln('flush_conntrack $transport ${ports.from} ${ports.to}');
    }
    if (script.isEmpty) return;

    await context.session.run(
      'sudo sh -c '
      '${quoteForShell('$dropTaggedHelper$conntrackFlushHelper$script'
      'exit 0\n')}',
    );
  }

  static String _dropAllInContainer(String container) =>
      '''
#!/bin/sh
$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
${dropTaggedRules('filter', 'FORWARD', tag, container)}
exit 0
''';

  /// The mapper's own, left behind when it is stopped rather than told.
  static String _dropMapperRules(String container) {
    final prefix = mapperTag(container);
    return '''
#!/bin/sh
for chain in "nat PREROUTING" "filter FORWARD"; do
  set -- \$chain
  iptables -t "\$1" -S "\$2" 2>/dev/null | grep -F -e '$prefix' \\
    | sed 's/^-A /-D /' | while read -r rule; do
        eval "iptables -w -t \$1 \$rule"
      done
done
exit 0
''';
  }
}
