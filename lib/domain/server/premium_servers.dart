import 'fallback_scope.dart';
import 'knock.dart';
import 'premium_account.dart';
import 'server.dart';
import '../icons/chosen_icon.dart';

/// The id a country of a Premium group stands under: the same at every
/// reading of the account, so a pin, a choice and a measurement outlive it.
String premiumServerId(String groupId, String country) => '$groupId.$country';

/// The country a server of [groupId] stands for, null for one that is not.
String? premiumCountryOf(String groupId, String serverId) =>
    serverId.startsWith('$groupId.')
    ? serverId.substring(groupId.length + 1)
    : null;

/// Locations the gateway lists for networks that let only listed addresses
/// through. It names them as a country (`gl`, "Greenland [WL]"), whose flag
/// they do not stand for.
const Set<String> _allowlistCodes = {'gl'};

bool isPremiumAllowlist(String groupId, String serverId) =>
    _allowlistCodes.contains(premiumCountryOf(groupId, serverId));

ChosenIcon premiumIcon(String code, String flag) =>
    _allowlistCodes.contains(code)
    ? const SymbolIcon(IconSymbol.shield)
    : FlagIcon(flag);

/// One server per country. Only [issuedCountry]'s holds a config: [issued] if
/// just got, else the one held, under the country's id or in any member of an
/// older group. [allowlistName] stands for the gateway's allowlist entrance.
List<Server> premiumServers({
  required String groupId,
  required List<PremiumCountry> countries,
  required List<Server> current,
  required String allowlistName,
  String? issuedCountry,
  Server? issued,
}) {
  final byId = {for (final server in current) server.id: server};
  final holder = issuedCountry == null
      ? null
      : issued ??
            switch (byId[premiumServerId(groupId, issuedCountry)]) {
              final Server server when server.containers.isNotEmpty => server,
              _ =>
                current
                    .where(
                      (server) =>
                          server.containers.isNotEmpty &&
                          premiumCountryOf(groupId, server.id) == null,
                    )
                    .firstOrNull,
            };
  Server country(String code, String name, String flag) {
    final id = premiumServerId(groupId, code);
    final config = code == issuedCountry ? holder : null;
    return Server(
      id: id,
      name: _allowlistCodes.contains(code) ? allowlistName : name,

      hostName: config?.hostName ?? '',
      containers: config?.containers ?? const [],
      defaultContainerName: config?.defaultContainerName,
      dns1: config?.dns1,
      dns2: config?.dns2,
      icon: premiumIcon(code, flag),

      hidden: byId[id]?.hidden ?? false,
      knock: config?.knock ?? ServerKnock.none,
      fallbackScope: byId[id]?.fallbackScope ?? FallbackScope.standard,
      namesOnDeviceUntil: byId[id]?.namesOnDeviceUntil,
      raw: config?.raw ?? const {},
    );
  }

  final listed = {for (final place in countries) place.code};
  return [
    for (final place in countries)
      country(place.code, place.name, place.flagCode),
    // A country gone from the list keeps its server while it holds the config.
    if ((issuedCountry, holder) case (final code?, final kept?)
        when !listed.contains(code))
      country(
        code,
        byId[premiumServerId(groupId, code)]?.name ?? kept.name,
        code.split('-').first.toLowerCase(),
      ),
  ];
}
