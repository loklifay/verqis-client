import 'package:meta/meta.dart';

import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// OpenVPN script directives that run commands on the importing machine, as in
/// `ImportController::checkForMaliciousStrings`.
const Set<String> _dangerousDirectives = {
  'up',
  'down',
  'tls-verify',
  'ipchange',
  'client-connect',
  'client-disconnect',
  'route-up',
  'route-pre-down',
  'learn-address',
  'auth-user-pass-verify',
};

/// An OpenVPN container warrants a warning on its own. [dangerousLines] names
/// the lines that would execute something.
@immutable
final class MaliciousConfigWarning {
  const MaliciousConfigWarning({required this.dangerousLines});

  final List<String> dangerousLines;
}

MaliciousConfigWarning? inspectForMaliciousStrings(Server server) {
  final lines = <String>[];
  var hasOpenVpn = false;

  for (final container in server.containers) {
    if (container.container?.protocol != VpnProtocol.openVpn) continue;
    hasOpenVpn = true;
    final text = readString(container.protocolConfig.client, ConfigKeys.config);
    if (text == null) continue;
    for (final rawLine in text.split('\n')) {
      final directive = rawLine.trim().split(RegExp(r'\s+')).first;
      if (_dangerousDirectives.contains(directive.toLowerCase())) {
        lines.add(rawLine.trim());
      }
    }
  }

  return hasOpenVpn ? MaliciousConfigWarning(dangerousLines: lines) : null;
}
