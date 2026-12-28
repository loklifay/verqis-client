import 'dart:convert';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/exit_ban.dart';
import '../../../domain/server/server_patch.dart';
import '../../ssh/ssh_session.dart';
import '../container_paths.dart';
import '../exit_ban.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';
import '../xray_server_apply.dart';

/// Refuses the chosen destinations to every access of the container. Names are
/// read off the connection itself, and lookups are left alone: a device that
/// takes a site past the tunnel may still ask for its name through it.
final class ExitBanPatch implements ServerPatch {
  const ExitBanPatch();

  static const String tag = 'verqis-ban';
  static const String chain = 'verqis-ban';
  static const String namesChain = 'verqis-ban-names';
  static const String probeChain = 'verqis-ban-probe';

  /// A ClientHello with a post-quantum share takes two packets after the
  /// handshake, the rest is for retransmissions.
  static const int inspectedPackets = 8;

  /// First bytes of the extension that may follow the server name: those below
  /// 256, ALPS, ECH, renegotiation, and the sixteen GREASE values of RFC 8701.
  static final List<String> extensionStarts = [
    '00',
    '44',
    'fe',
    'ff',
    for (var value = 0; value < 16; value++)
      '${value.toRadixString(16)}a${value.toRadixString(16)}a',
  ];

  @override
  ServerPatchId get id => ServerPatchId.exitBan;

  @override
  PatchControl get control => PatchControl.withScreen;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (context.tunnelInterface.isEmpty) {
      final config = await _xrayConfig(context);
      if (config.trim().isEmpty) {
        return const PatchPrecheck.blocked(
          PatchFailureReason.containerUnreachable,
        );
      }
      final wanted = decodeExitBans(context.settings);
      return PatchPrecheck.ready(
        notices: withExitBans(config, wanted) == config && wanted.isNotEmpty
            ? const {}
            : const {PatchNotice.containerRestart},
      );
    }
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_toolsProbe)} 2>/dev/null',
    );
    if (answer.stdout.contains('ban_tools=1')) {
      return const PatchPrecheck.ready();
    }
    return PatchPrecheck.blocked(
      answer.stdout.contains('ban_tools=0')
          ? PatchFailureReason.exitBanUnavailable
          : PatchFailureReason.containerUnreachable,
    );
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final bans = decodeExitBans(context.settings);
    if (bans.isEmpty) throw const ConfigFailure(ConfigFailureReason.missing);
    if (context.tunnelInterface.isNotEmpty) {
      return PatchApplication(
        settings: encodeExitBans(bans),
        containerHook: tunnelHook(
          context.containerName,
          context.tunnelInterface,
          bans,
        ),
      );
    }
    await context.session.uploadTextToContainer(
      context.containerName,
      encodeExitBanFile(bans),
      exitBanPathOf(context.docker),
    );
    await _rewriteXray(context, bans);
    return PatchApplication(settings: encodeExitBans(bans));
  }

  /// The file first: a removal cut short leaves no bans for the next write.
  @override
  Future<void> remove(ServerPatchContext context) async {
    if (context.tunnelInterface.isNotEmpty) {
      await context.session.runScriptInContainer(
        context.containerName,
        tunnelTeardown(context.containerName),
      );
      return;
    }
    await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'rm -f ${exitBanPathOf(context.docker)} 2>/dev/null',
    );
    await _rewriteXray(context, const {});
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    if (context.tunnelInterface.isEmpty) {
      final config = await _xrayConfig(context);
      if (config.trim().isEmpty) return ServerPatchState.unknown;
      return hasExitBans(config)
          ? ServerPatchState.applied
          : ServerPatchState.absent;
    }
    final rules = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'iptables -S FORWARD 2>/dev/null',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  Future<void> _rewriteXray(
    ServerPatchContext context,
    Set<ExitBan> bans,
  ) async {
    final config = await _xrayConfig(context);
    if (config.trim().isEmpty || withExitBans(config, bans) == config) return;
    await applyXrayServerConfig(context.session, context.docker, config);
  }

  Future<String> _xrayConfig(ServerPatchContext context) => context.session
      .readTextFromContainer(context.containerName, xrayContainerPaths.config);

  static const String _toolsProbe =
      '''
command -v iptables-restore > /dev/null 2>&1 || { echo ban_tools=0; exit 0; }
iptables -N $probeChain 2>/dev/null
iptables -A $probeChain -p tcp -m multiport --dports 80,443 \\
  -m connbytes --connbytes 1:$inspectedPackets --connbytes-dir original \\
  --connbytes-mode packets -m string --algo bm --icase --hex-string '|2e|' \\
  -j REJECT --reject-with tcp-reset 2>/dev/null \\
  && echo ban_tools=1 || echo ban_tools=0
iptables -F $probeChain 2>/dev/null
iptables -X $probeChain 2>/dev/null
exit 0
''';

  /// `iptables-restore` swaps both chains whole, so a new choice never leaves
  /// a moment without the old one.
  static String tunnelHook(
    String container,
    String tunnelInterface,
    Set<ExitBan> bans,
  ) =>
      '''
#!/bin/sh
# Written by the Verqis client: destinations this server does not carry.

$dropTaggedHelper
$dropTagged6Helper
rules=\$(cat <<'RULES'
${_rulesOf(bans).join('\n')}
RULES
)
printf '%s\\n' "\$rules" | iptables-restore --noflush || exit 1
${dropTaggedRules('filter', 'FORWARD', tag, container)}
${_jump('iptables', container, tunnelInterface)}
if command -v ip6tables-restore > /dev/null 2>&1 \\
  && printf '%s\\n' "\$rules" | ip6tables-restore --noflush 2>/dev/null; then
${dropTaggedRules('filter', 'FORWARD', tag, container, secondFamily: true)}
${_jump('ip6tables', container, tunnelInterface)}
fi
exit 0
''';

  /// Ahead of the accept rule the stock `start.sh` lays.
  static String _jump(String binary, String container, String tunnel) =>
      '$binary -I FORWARD 1 -i $tunnel '
      '-m comment --comment "$tag:$container:" -j $chain';

  static String tunnelTeardown(String container) =>
      '''
#!/bin/sh
$dropTaggedHelper
$dropTagged6Helper
${dropTaggedRules('filter', 'FORWARD', tag, container)}
${dropTaggedRules('filter', 'FORWARD', tag, container, secondFamily: true)}
for binary in iptables ip6tables; do
  for name in $chain $namesChain; do
    "\$binary" -F "\$name" 2>/dev/null
  done
  for name in $chain $namesChain; do
    "\$binary" -X "\$name" 2>/dev/null
  done
done
exit 0
''';

  static List<String> _rulesOf(Set<ExitBan> bans) {
    final (:zones, :names) = bannedNamesOf(bans);
    final named = zones.isNotEmpty || names.isNotEmpty;
    return [
      '*filter',
      ':$chain - [0:0]',
      ':$namesChain - [0:0]',
      if (bans.contains(ExitBan.mail))
        '-A $chain -p tcp --dport $mailExchangePort '
            '-j REJECT --reject-with tcp-reset',
      if (named) ...[
        // QUIC encrypts the name, and a refused one falls back to TLS over TCP.
        '-A $chain -p udp --dport 443 -j REJECT',
        '-A $chain -p tcp -m multiport --dports 80,443 '
            '-m connbytes --connbytes 1:$inspectedPackets '
            '--connbytes-dir original --connbytes-mode packets -j $namesChain',
      ],
      for (final hex in namePatterns(zones: zones, names: names))
        '-A $namesChain -p tcp -m string --algo bm --icase '
            '--hex-string "|$hex|" -j REJECT --reject-with tcp-reset',
      'COMMIT',
    ];
  }

  /// A zone is matched with what follows the name, since `.ru` also starts a
  /// label. A whole name is matched with what precedes it.
  static List<String> namePatterns({
    required List<String> zones,
    required List<String> names,
  }) => [
    for (final zone in zones) ...[
      for (final start in extensionStarts) '${_hex('.$zone')}$start',
      '${_hex('.$zone')}0d0a',
    ],
    for (final name in names) ...[
      _hex('.$name'),
      '0000${name.length.toRadixString(16).padLeft(2, '0')}${_hex(name)}',
      _hex(': $name'),
    ],
  ];

  static String _hex(String text) => [
    for (final byte in ascii.encode(text))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
}
