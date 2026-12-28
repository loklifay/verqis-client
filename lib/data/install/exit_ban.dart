import 'dart:convert';

import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/exit_ban.dart';
import '../config/json_read.dart';
import 'container_paths.dart';

const String exitBansKey = 'bans';

/// SMTP between mail servers. Mail applications submit by 465 and 587.
const int mailExchangePort = 25;

/// Zones end a name whole, [names] take themselves and every name under them.
typedef BannedNames = ({List<String> zones, List<String> names});

const Map<ExitBan, BannedNames> _bannedNames = {
  ExitBan.vk: (
    zones: [],
    names: [
      'vk.com',
      'vk.ru',
      'vk.me',
      'vk.cc',
      'vkvideo.ru',
      'userapi.com',
      'vkuser.net',
      'vkuservideo.net',
      'vkuseraudio.net',
      'ok.ru',
      'okcdn.ru',
      'mycdn.me',
      'mail.ru',
      'max.ru',
      'oneme.ru',
    ],
  ),
  ExitBan.russia: (
    zones: ['ru', 'su', 'xn--p1ai'],
    names: ['yandex.com', 'yandex.net', 'yastatic.net'],
  ),
};

BannedNames bannedNamesOf(Set<ExitBan> bans) => (
  zones: [for (final ban in _ordered(bans)) ...?_bannedNames[ban]?.zones],
  names: [for (final ban in _ordered(bans)) ...?_bannedNames[ban]?.names],
);

/// A name in either list, as XRay's router takes it.
List<String> bannedDomainsOf(Set<ExitBan> bans) {
  final (:zones, :names) = bannedNamesOf(bans);
  return [for (final name in zones.followedBy(names)) 'domain:$name'];
}

/// Names of a newer client are left out.
Set<ExitBan> decodeExitBans(Map<String, Object?> settings) => {
  for (final name in readStringList(settings, exitBansKey))
    ?ExitBan.values.asNameMap()[name],
};

Map<String, Object?> encodeExitBans(Set<ExitBan> bans) => {
  exitBansKey: [for (final ban in _ordered(bans)) ban.name],
};

/// Read by every write of XRay's `server.json`, which lays the rules from it.
String exitBanPathOf(DockerContainer container) =>
    '${containerDirectoryOf(container)}/exit-ban.json';

String encodeExitBanFile(Set<ExitBan> bans) =>
    '${jsonEncode(encodeExitBans(bans))}\n';

Set<ExitBan> decodeExitBanFile(String text) =>
    decodeExitBans(decodeJsonObject(text) ?? const {});

Iterable<ExitBan> _ordered(Set<ExitBan> bans) =>
    ExitBan.values.where(bans.contains);
