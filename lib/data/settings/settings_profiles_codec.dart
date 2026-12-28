import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/mtu.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/settings_profile.dart';
import '../config/json_read.dart';
import '../traffic/traffic_policy_codec.dart';

abstract final class _ProfileKeys {
  static const String profiles = 'profiles';
  static const String servers = 'servers';
  static const String groups = 'groups';
  static const String id = 'id';
  static const String name = 'name';
  static const String icon = 'icon';
  static const String rules = 'rules';
  static const String apps = 'apps';
  static const String dns = 'dns';
  static const String network = 'network';
}

/// The keys of [ProfileSection.network], which no policy document holds.
abstract final class ProfileNetworkKeys {
  static const String ipv6 = 'ipv6';
  static const String mtu = 'mtu';
}

/// One key over the whole document, so a backup can carry it beside the others.
const String settingsProfilesKey = 'Verqis/settingsProfiles';

SettingsProfiles readStoredProfiles(Map<String, Object?> document) =>
    decodeSettingsProfiles(readObject(document, settingsProfilesKey));

Map<String, Object?> storedProfilesDocument(SettingsProfiles profiles) => {
  settingsProfilesKey: encodeSettingsProfiles(profiles),
};

/// A section is written with the keys the policy document uses for it, so one
/// codec reads both.
Map<String, Object?> encodeSettingsProfiles(SettingsProfiles profiles) =>
    <String, Object?>{
      _ProfileKeys.profiles: [
        for (final profile in profiles.profiles) _encodeProfile(profile),
      ],
      _ProfileKeys.servers: profiles.servers,
      _ProfileKeys.groups: profiles.groups,
    };

/// A profile without an id or a name is dropped, and so is a second one under
/// an id already read. An assignment survives its profile and reads as none.
SettingsProfiles decodeSettingsProfiles(Map<String, Object?> json) {
  final seen = <String>{};
  return SettingsProfiles(
    profiles: [
      for (final entry in readObjectList(json, _ProfileKeys.profiles))
        if (_decodeProfile(entry) case final SettingsProfile profile
            when seen.add(profile.id))
          profile,
    ],
    servers: _assignments(json, _ProfileKeys.servers),
    groups: _assignments(json, _ProfileKeys.groups),
  );
}

Map<String, Object?> _encodeProfile(
  SettingsProfile profile,
) => <String, Object?>{
  _ProfileKeys.id: profile.id,
  _ProfileKeys.name: profile.name,
  _ProfileKeys.icon: ?profile.icon?.storedValue,
  _ProfileKeys.rules: ?encodeProfileSection(profile, ProfileSection.rules),
  _ProfileKeys.apps: ?encodeProfileSection(profile, ProfileSection.apps),
  _ProfileKeys.dns: ?encodeProfileSection(profile, ProfileSection.dns),
  _ProfileKeys.network: ?encodeProfileSection(profile, ProfileSection.network),
};

/// Null where the profile inherits [section]. Two profiles hold one section
/// alike when these are written alike.
Map<String, Object?>? encodeProfileSection(
  SettingsProfile profile,
  ProfileSection section,
) => switch (section) {
  ProfileSection.rules => switch (profile.rules) {
    final rules? => encodeSessionRules(rules),
    null => null,
  },
  ProfileSection.apps => switch (profile.apps) {
    final apps? => encodeSessionApps(apps),
    null => null,
  },
  ProfileSection.dns => switch (profile.dns) {
    final dns? => encodeSessionDns(dns),
    null => null,
  },
  ProfileSection.network => switch (profile.network) {
    final network? => <String, Object?>{
      ProfileNetworkKeys.ipv6: network.ipv6.name,
      ProfileNetworkKeys.mtu: ?network.mtu,
    },
    null => null,
  },
};

SettingsProfile? _decodeProfile(Map<String, Object?> json) {
  final id = readString(json, _ProfileKeys.id);
  final name = readString(json, _ProfileKeys.name);
  if (id == null || id.isEmpty || name == null) return null;
  Map<String, Object?>? part(String key) =>
      json[key] is Map<String, Object?> ? readObject(json, key) : null;
  return SettingsProfile(
    id: id,
    name: name,
    icon: ChosenIcon.parse(readString(json, _ProfileKeys.icon)),
    rules: switch (part(_ProfileKeys.rules)) {
      final rules? => decodeSessionRules(rules),
      null => null,
    },
    apps: switch (part(_ProfileKeys.apps)) {
      final apps? => decodeSessionApps(apps),
      null => null,
    },
    dns: switch (part(_ProfileKeys.dns)) {
      final dns? => decodeSessionDns(dns),
      null => null,
    },
    network: switch (part(_ProfileKeys.network)) {
      final network? => _decodeNetwork(network),
      null => null,
    },
  );
}

SessionNetwork _decodeNetwork(Map<String, Object?> json) => SessionNetwork(
  ipv6:
      enumNamed(Ipv6Mode.values, readString(json, ProfileNetworkKeys.ipv6)) ??
      Ipv6Mode.block,
  mtu: switch (readInt(json, ProfileNetworkKeys.mtu)) {
    final int size when isMtuSetting(size) => size,
    _ => null,
  },
);

Map<String, String> _assignments(Map<String, Object?> json, String key) => {
  for (final MapEntry(:key, :value) in readObject(json, key).entries)
    if (value is String && value.isNotEmpty) key: value,
};
