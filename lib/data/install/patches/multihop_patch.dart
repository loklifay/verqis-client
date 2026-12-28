import 'dart:convert';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/multihop.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/multihop_codec.dart';
import '../../ssh/ssh_session.dart';
import '../clients_table.dart';
import '../container_paths.dart';
import '../iptables_rules.dart';
import '../multihop_link.dart';
import '../server_patch.dart';
import '../side_interface.dart';

/// Sends the listed accesses of this entry out through a second server. The
/// hop interface lives inside the container. The exit is unpatched, so it
/// never sees the entry's client addresses.
final class MultihopPatch implements ServerPatch {
  const MultihopPatch();

  static const String tag = 'verqis-multihop';

  /// The mark equals the routing table number.
  static const int table = 51821;
  static const String mark = '0x51821';

  /// Marks connections from the uplink so replies leave the way they came,
  /// otherwise a forwarded port on a chained access breaks silently.
  static const String uplinkMark = '0x51822';

  static const SideInterface hop = SideInterface(
    name: hopInterface,
    table: table,
    mark: mark,
  );

  @override
  ServerPatchId get id => ServerPatchId.multihop;

  @override
  PatchControl get control => PatchControl.withScreen;

  /// Only `amneziawg-go` images, whose `awg-quick` reaches every kind of exit.
  @override
  Set<DockerContainer> get containers => const {
    DockerContainer.awg2,
    DockerContainer.awgAlt,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (context.container.hasPatch(ServerPatchId.warpExit)) {
      return const PatchPrecheck.blocked(PatchFailureReason.chainBesideWarp);
    }
    if (decodeMultihop(context.settings) == null) {
      return const PatchPrecheck.blocked(PatchFailureReason.chainExitNotChosen);
    }

    final tools = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      "'command -v awg-quick > /dev/null && ip rule list > /dev/null "
      "&& echo ready'",
    );
    if (!tools.stdout.contains('ready')) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerLacksChainTools,
      );
    }
    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final link = decodeMultihop(context.settings);
    if (link == null) {
      await remove(context);
      return const PatchApplication();
    }

    final directory = _directoryOf(context);
    await context.session.uploadTextToContainer(
      context.containerName,
      link.config,
      '$directory/$hopInterface.conf',
    );
    await context.session.uploadTextToContainer(
      context.containerName,
      _junkScript(link),
      '$directory/junk',
    );
    await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'chmod 600 $directory/$hopInterface.conf $directory/junk',
    );

    return PatchApplication(
      settings: encodeMultihop(link),
      containerHook: _containerHook(
        context,
        link,
        directory,
        await _markedOf(context, link),
      ),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    final directory = _directoryOf(context);
    await context.session.runScriptInContainer(context.containerName, '''
#!/bin/sh
$dropTaggedHelper
$dropTagged6Helper
${hop.dropRulesHelper}
${hop.lowerIn(directory)}drop_rules
ip route flush table ${MultihopPatch.table} > /dev/null 2>&1 || true
ip -6 route flush table ${MultihopPatch.table} > /dev/null 2>&1 || true
${_dropMarks(context.containerName)}
${dropTaggedRules('nat', 'POSTROUTING', tag, context.containerName)}
${hop.rpFilterRestore(directory)}rm -rf $directory
exit 0
''');
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final link = decodeMultihop(context.settings);
    if (link == null) return ServerPatchState.absent;

    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      "'ip link show $hopInterface > /dev/null 2>&1 && echo up; "
      "iptables -t mangle -S PREROUTING 2>/dev/null; "
      "ip6tables -t mangle -S PREROUTING 2>/dev/null'",
    );
    final output = answer.stdout;
    if (output.trim().isEmpty) return ServerPatchState.unknown;
    if (!const LineSplitter().convert(output).contains('up')) {
      return ServerPatchState.absent;
    }

    for (final address in await _markedOf(context, link)) {
      if (!hasTaggedRule(
        output,
        tag,
        context.containerName,
        suffix: _tagSuffix(address),
      )) {
        return ServerPatchState.absent;
      }
    }
    return ServerPatchState.applied;
  }

  /// Every rule can be in place while the exit is dead. WireGuard has no echo,
  /// so the handshake age and counters are all there is.
  Future<MultihopLinkHealth> linkHealth(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      "'awg show $hopInterface latest-handshakes; "
      "echo ---; awg show $hopInterface transfer'",
    );
    return linkHealthIn(answer.stdout, now: DateTime.now());
  }

  /// A handshake of `0` means never and becomes a null age, not «just now».
  static MultihopLinkHealth linkHealthIn(
    String output, {
    required DateTime now,
  }) {
    final sections = output.split('---');
    final handshakes = sections.first;
    final transfer = sections.length > 1 ? sections[1] : '';
    if (handshakes.trim().isEmpty && transfer.trim().isEmpty) {
      return MultihopLinkHealth.down;
    }

    Duration? age;
    for (final line in const LineSplitter().convert(handshakes)) {
      final seconds = int.tryParse(line.trim().split(RegExp(r'\s+')).last);
      if (seconds == null || seconds <= 0) continue;
      final since = now.difference(
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
      );
      if (age == null || since < age) age = since;
    }

    var received = 0;
    var sent = 0;
    for (final line in const LineSplitter().convert(transfer)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 3) continue;
      received += int.tryParse(fields[fields.length - 2]) ?? 0;
      sent += int.tryParse(fields.last) ?? 0;
    }

    return MultihopLinkHealth(
      interfaceUp: true,
      handshakeAge: age,
      received: received,
      sent: sent,
    );
  }

  static String _directoryOf(ServerPatchContext context) =>
      '${containerDirectoryOf(context.docker)}/multihop';

  static String _tagOf(String container) => '$tag:$container:';

  static bool _isIpv6(String address) => address.contains(':');

  /// Bracketed for IPv6, as a colon ends no address of that family.
  static String _tagSuffix(String address) =>
      _isIpv6(address) ? '[$address]:' : '$address:';

  /// The chosen addresses, which name an access by its first one, with the
  /// IPv6 its peer holds beside them. Asked of the server each time, as an
  /// access may gain a second address after it was chosen.
  static Future<Set<String>> _markedOf(
    ServerPatchContext context,
    MultihopLink link,
  ) async {
    final config = await context.session.readTextFromContainer(
      context.containerName,
      containerPathsOf(context.docker).config,
    );
    return {...link.addresses, ...ipv6BesideIn(config, link.addresses)};
  }

  static String _dropMarks(String container) => [
    for (final secondFamily in const [false, true])
      dropTaggedRules(
        'mangle',
        'PREROUTING',
        tag,
        container,
        secondFamily: secondFamily,
      ),
  ].join('\n');

  static String _junkScript(MultihopLink link) {
    if (link.signatures.isEmpty) return '';
    final buffer = StringBuffer();
    for (final entry in link.signatures.entries) {
      buffer.writeln(
        'awg set $hopInterface ${entry.key} ${quoteForShell(entry.value)}',
      );
    }
    return buffer.toString();
  }

  /// `throw` ends the lookup in this table, so the address falls through to the
  /// entry's own default route and its `MASQUERADE`. The old set goes first.
  static String _stayRoutes(ChainStay stay) {
    const clear =
        'ip route flush table $table type throw > /dev/null 2>&1 || true\n';
    if (stay.packedRanges.isEmpty) return clear;
    return '''
${clear}base64 -d <<'STAY' | gunzip \\
  | sed 's/.*/route replace throw & table $table/' \\
  | ip -force -batch - > /dev/null 2>&1 || true
${stay.packedRanges}
STAY
''';
  }

  /// The MTU is the uplink's minus the packet cost.
  static String _containerHook(
    ServerPatchContext context,
    MultihopLink link,
    String directory,
    Set<String> marked,
  ) {
    final container = context.containerName;
    final tunnel = context.tunnelInterface;
    final tagged = _tagOf(container);
    final buffer = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('# Written by the Verqis client: the MultiHop chain patch,')
      ..writeln('# re-applied at every start.')
      ..writeln()
      ..write(dropTaggedHelper)
      ..write(dropTagged6Helper)
      ..write(hop.dropRulesHelper)
      ..writeln()
      ..writeln('dir=$directory')
      ..writeln(r'''uplink=$(ip route show default \
  | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)''')
      ..writeln(r'[ -n "$uplink" ] || exit 1')
      ..writeln()
      ..write(hop.raise)
      ..writeln(r'[ -s "$dir/junk" ] && sh "$dir/junk"')
      ..writeln()
      ..write(hop.rpFilterExemption(directory))
      ..writeln()
      ..writeln(r'''link_mtu=$(ip link show "$uplink" \
  | sed -n 's/.* mtu \([0-9]*\).*/\1/p' | head -n 1)''')
      ..writeln(r'if [ -n "$link_mtu" ]; then')
      ..writeln(
        '  ip link set dev $hopInterface mtu '
        '\$((link_mtu - ${link.packetCost}))',
      )
      ..writeln('fi')
      ..writeln()
      ..writeln('ip route replace default dev $hopInterface table $table')
      // An immediate refusal sends the application to IPv4 at once.
      ..writeln('ip -6 route replace unreachable default table $table')
      ..write(_stayRoutes(link.stay))
      ..writeln()
      ..writeln('drop_rules')
      ..writeln(
        'ip rule add fwmark $mark lookup main suppress_prefixlength 0 '
        'priority 100',
      )
      ..writeln('ip rule add fwmark $mark lookup $table priority 101')
      ..writeln(
        'ip -6 rule add fwmark $mark lookup main suppress_prefixlength 0 '
        'priority 100',
      )
      ..writeln('ip -6 rule add fwmark $mark lookup $table priority 101')
      ..writeln()
      ..writeln(_dropMarks(container))
      ..writeln(dropTaggedRules('nat', 'POSTROUTING', tag, container))
      ..writeln(
        'iptables -t mangle -A PREROUTING -i "\$uplink" '
        '-m comment --comment "${tagged}uplink:" '
        '-j CONNMARK --set-mark $uplinkMark',
      )
      ..writeln(
        'iptables -t mangle -A PREROUTING -i $tunnel '
        '-m comment --comment "${tagged}restore:" -j CONNMARK --restore-mark',
      )
      ..writeln(
        'iptables -t mangle -A PREROUTING -i $tunnel '
        '-m mark --mark $uplinkMark '
        '-m comment --comment "${tagged}keep:" -j RETURN',
      );

    void markAll(String binary, Iterable<String> addresses, String indent) {
      for (final address in addresses) {
        buffer.writeln(
          '$indent$binary -t mangle -A PREROUTING -i $tunnel -s $address '
          '-m comment --comment "$tagged${_tagSuffix(address)}" '
          '-j MARK --set-mark $mark',
        );
      }
    }

    markAll('iptables', marked.where((address) => !_isIpv6(address)), '');
    final second = marked.where(_isIpv6);
    if (second.isNotEmpty) {
      // No connection is let back out: ports are forwarded over IPv4 alone.
      buffer.writeln('if command -v ip6tables > /dev/null 2>&1; then');
      markAll('ip6tables', second, '  ');
      buffer.writeln('fi');
    }

    return (buffer
          ..writeln()
          ..writeln(
            'iptables -t nat -A POSTROUTING -o $hopInterface '
            '-m comment --comment "${tagged}snat:" '
            '-j SNAT --to-source ${link.address}',
          )
          ..writeln()
          ..writeln('exit 0'))
        .toString();
  }
}
