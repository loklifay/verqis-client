import '../core/logging/redaction.dart';
import '../domain/connection/connection_state.dart';
import '../domain/server/server.dart';
import '../domain/server/server_catalog.dart';
import '../domain/settings/privacy.dart';

/// What stands in for a hidden value, in lines and in JSON alike.
const String hiddenValue = '•••';

/// Whatever streamer mode says: what an agent reads goes to its provider.
/// Server names stay, since «connect to Germany» is the point. Rules stay,
/// since an agent that edits them has to see them.
const CliPrivacy agentPrivacy = CliPrivacy(
  PrivacySettings(
    enabled: true,
    categories: {
      PrivacyCategory.addresses,
      PrivacyCategory.secrets,
      PrivacyCategory.links,
      PrivacyCategory.logs,
      PrivacyCategory.accessNames,
      PrivacyCategory.deviceNames,
    },
  ),
);

/// Streamer mode as the console applies it: by kind of value, as the window
/// does. Ids stay, so scripts keep working on them.
final class CliPrivacy {
  const CliPrivacy(this.settings);

  final PrivacySettings settings;

  String serverName(Server server, {required ServerGroup? group}) =>
      switch (serverNamePrivacy(server, group: group)) {
        final PrivacyCategory category when settings.hides(category) =>
          hiddenValue,
        _ => server.name,
      };

  String host(String host) => _hidden(PrivacyCategory.addresses, host);

  String groupName(ServerGroup group) =>
      _hidden(groupNamePrivacy(group), group.name);

  String sessionName(RunningSession session, String name) => _hidden(
    session.nameIsAddress ? PrivacyCategory.addresses : PrivacyCategory.names,
    name,
  );

  String accessName(String name) => _hidden(PrivacyCategory.accessNames, name);

  String deviceName(String name) => _hidden(PrivacyCategory.deviceNames, name);

  bool get hidesConfig => settings.hides(PrivacyCategory.links);

  List<String> logLines(List<String> lines) =>
      settings.hides(PrivacyCategory.logs)
      ? [for (final line in lines) redactSensitive(line)]
      : lines;

  String _hidden(PrivacyCategory category, String value) =>
      settings.hides(category) ? hiddenValue : value;
}
