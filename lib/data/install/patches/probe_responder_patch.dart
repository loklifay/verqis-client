import 'dart:convert';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/awg_mimicry.dart';
import '../../config/config_keys.dart';
import '../../config/json_read.dart';
import '../../ssh/ssh_session.dart';
import '../iptables_rules.dart';
import '../legacy_names.dart';
import '../server_patch.dart';
import 'probe_responder_source.dart';

/// Answers a probe on the obfuscation port as the mimicked protocol would. Only
/// probe-shaped datagrams are redirected, conntrack restores the reply's port.
/// Off by default, as an unexpected answer is itself a tell.
final class ProbeResponderPatch implements ServerPatch {
  const ProbeResponderPatch();

  static const String tag = 'verqis-probe';

  /// A local port the redirected probe lands on. The reply leaves on the
  /// obfuscation port, which conntrack restores.
  static const int redirectPort = 9993;

  static const String scriptPath = '$verqisDirectory/probe-responder.py';
  static const String pidPath = '$verqisDirectory/probe-responder.pid';

  /// The AWG containers. A plain WireGuard one mimics nothing and is refused in
  /// [precheck].
  static const Set<DockerContainer> _containers = {
    DockerContainer.awg2,
    DockerContainer.awg,
    DockerContainer.awgAlt,
  };

  /// The hex signature of each probe and the packet offset it sits at, assuming
  /// a 20-byte IP header: UDP payload begins at byte 28.
  static const Map<String, ({String hex, int from})> _signatures = {
    'dns': (hex: '01000001', from: 30),
    'stun': (hex: '2112a442', from: 32),
    'quic': (hex: '00000001', from: 29),
    'dtls': (hex: '16fefd', from: 28),
    'sip': (hex: '4f5054494f4e5320', from: 28),
  };

  @override
  ServerPatchId get id => ServerPatchId.probeResponder;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => _containers;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (_kindOf(context) == null) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.probeResponderNoProfile,
      );
    }
    if (!await _canRedirect(context)) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.probeResponderUnavailable,
      );
    }
    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final kind = _kindOf(context);
    if (kind == null) {
      return const PatchApplication();
    }
    return PatchApplication(containerHook: _containerHook(context, kind));
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      '#!/bin/sh\n${_teardown(context.containerName)}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final rules = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'iptables -t nat -S PREROUTING 2>/dev/null',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  Future<bool> _canRedirect(ServerPatchContext context) async {
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_redirectProbeScript)}',
    );
    return result.stdout.contains('redirectable');
  }

  static String? _kindOf(ServerPatchContext context) {
    final profile = mimicryOf(context.container.protocolConfig.server);
    return profile == null ? null : probeResponderKind(profile);
  }

  static String _portOf(ServerPatchContext context) =>
      readString(context.container.protocolConfig.server, ConfigKeys.port) ??
      '';

  static String _tagOf(String container) => '$tag:$container:';

  static String _redirectRule(String container, String port, String kind) {
    final signature = _signatures[kind]!;
    final to = signature.from + signature.hex.length ~/ 2;
    return 'iptables -t nat -A PREROUTING -p udp --dport $port '
        '-m string --algo bm --from ${signature.from} --to $to '
        "--hex-string '|${signature.hex}|' "
        '-m comment --comment "${_tagOf(container)}" '
        '-j REDIRECT --to-ports $redirectPort';
  }

  static const String _redirectProbeScript =
      '''
iptables -t nat -N verqis-probe-test 2>/dev/null
iptables -t nat -A verqis-probe-test -p udp -m string --algo bm \\
  --from 28 --to 32 --hex-string '|16fefd|' -j REDIRECT --to-ports $redirectPort \\
  2>/dev/null && echo redirectable
iptables -t nat -F verqis-probe-test 2>/dev/null
iptables -t nat -X verqis-probe-test 2>/dev/null
exit 0
''';

  /// Re-run at every container start: it installs the interpreter if missing,
  /// lays the script down, points the redirect at it and restarts it.
  static String _containerHook(ServerPatchContext context, String kind) {
    final container = context.containerName;
    final port = _portOf(context);
    final encoded = base64.encode(utf8.encode(probeResponderSource));
    return '''
#!/bin/sh
# Written by the Verqis client: the obfuscation port answers a $kind probe.
command -v python3 >/dev/null 2>&1 || apk add --no-cache python3 >/dev/null 2>&1 || exit 0

mkdir -p $verqisDirectory
echo '$encoded' | base64 -d > $scriptPath

$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
${_redirectRule(container, port, kind)}

[ -f $pidPath ] && kill "\$(cat $pidPath)" 2>/dev/null
nohup python3 $scriptPath $redirectPort $kind >/dev/null 2>&1 &
echo \$! > $pidPath
''';
  }

  static String _teardown(String container) =>
      '''
[ -f $pidPath ] && kill "\$(cat $pidPath)" 2>/dev/null
rm -f $pidPath $scriptPath
$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
exit 0
''';
}
