import 'package:meta/meta.dart';

import '../../core/ids.dart';
import '../connection/ipv6_mode.dart';
import '../icons/chosen_icon.dart';
import '../traffic/session_policy.dart';

/// The parts of the settings a profile can hold of its own, each taken whole.
enum ProfileSection { rules, apps, dns, network }

/// The session's settings that are preferences rather than traffic policy.
@immutable
final class SessionNetwork {
  const SessionNetwork({this.ipv6 = Ipv6Mode.block, this.mtu});

  final Ipv6Mode ipv6;

  /// Null means the protocol's own.
  final int? mtu;
}

/// Settings for some servers that differ from the standard ones. A section
/// left null is inherited from the standard settings as they are at the time.
@immutable
final class SettingsProfile {
  const SettingsProfile({
    required this.id,
    required this.name,
    this.icon,
    this.rules,
    this.apps,
    this.dns,
    this.network,
  });

  /// Inherits every section until one is made its own.
  SettingsProfile.named(this.name, {this.icon})
    : id = newLocalId(),
      rules = null,
      apps = null,
      dns = null,
      network = null;

  final String id;
  final String name;
  final ChosenIcon? icon;
  final SessionRules? rules;
  final SessionApps? apps;
  final SessionDns? dns;
  final SessionNetwork? network;

  bool owns(ProfileSection section) => switch (section) {
    ProfileSection.rules => rules != null,
    ProfileSection.apps => apps != null,
    ProfileSection.dns => dns != null,
    ProfileSection.network => network != null,
  };

  SessionPolicy over(SessionPolicy standard) => SessionPolicy(
    rules: rules ?? standard.rules,
    apps: apps ?? standard.apps,
    dns: dns ?? standard.dns,
  );

  SessionNetwork overNetwork(SessionNetwork standard) => network ?? standard;

  /// [section] taken from [standard] as it stands now, or given back to it
  /// when [own] is false.
  SettingsProfile withSection(
    ProfileSection section, {
    required bool own,
    required SessionPolicy standard,
    required SessionNetwork standardNetwork,
  }) => SettingsProfile(
    id: id,
    name: name,
    icon: icon,
    rules: section == ProfileSection.rules
        ? (own ? rules ?? standard.rules : null)
        : rules,
    apps: section == ProfileSection.apps
        ? (own ? apps ?? standard.apps : null)
        : apps,
    dns: section == ProfileSection.dns
        ? (own ? dns ?? standard.dns : null)
        : dns,
    network: section == ProfileSection.network
        ? (own ? network ?? standardNetwork : null)
        : network,
  );

  /// [sections] as [other] has them, whether its own or inherited.
  SettingsProfile withSectionsOf(
    SettingsProfile other,
    Set<ProfileSection> sections,
  ) {
    T? taken<T>(ProfileSection section, T? own, T? others) =>
        sections.contains(section) ? others : own;
    return SettingsProfile(
      id: id,
      name: name,
      icon: icon,
      rules: taken(ProfileSection.rules, rules, other.rules),
      apps: taken(ProfileSection.apps, apps, other.apps),
      dns: taken(ProfileSection.dns, dns, other.dns),
      network: taken(ProfileSection.network, network, other.network),
    );
  }

  SettingsProfile copyWith({
    String? name,
    ({ChosenIcon? icon})? chosenIcon,
    SessionRules? rules,
    SessionApps? apps,
    SessionDns? dns,
    SessionNetwork? network,
  }) => SettingsProfile(
    id: id,
    name: name ?? this.name,
    icon: chosenIcon == null ? icon : chosenIcon.icon,
    rules: rules ?? this.rules,
    apps: apps ?? this.apps,
    dns: dns ?? this.dns,
    network: network ?? this.network,
  );
}

/// Every profile and what it is given to. A server's own profile outranks its
/// group's, and either outranks the standard settings.
@immutable
final class SettingsProfiles {
  const SettingsProfiles({
    this.profiles = const [],
    this.servers = const {},
    this.groups = const {},
  });

  static const SettingsProfiles empty = SettingsProfiles();

  final List<SettingsProfile> profiles;

  /// Server id to profile id.
  final Map<String, String> servers;

  /// Group id to profile id, a subscription and a folder alike.
  final Map<String, String> groups;

  /// What the profiles wear, the categories they hold of their own included.
  Iterable<ChosenIcon?> get icons => [
    for (final profile in profiles) ...[
      profile.icon,
      for (final group in [...?profile.rules?.groups]) group.icon,
    ],
  ];

  SettingsProfile? byId(String? id) {
    if (id == null) return null;
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// Null is the standard settings. An assignment to a profile that is gone
  /// counts as none, so the group's or the standard one takes over.
  SettingsProfile? forServer(String serverId, {String? groupId}) =>
      byId(servers[serverId]) ?? byId(groupId == null ? null : groups[groupId]);

  /// Replaces the profile under the same id, or adds it last.
  SettingsProfiles withProfile(SettingsProfile profile) => SettingsProfiles(
    profiles: [
      for (final existing in profiles)
        existing.id == profile.id ? profile : existing,
      if (byId(profile.id) == null) profile,
    ],
    servers: servers,
    groups: groups,
  );

  /// The profile goes, and whatever it was given to falls back.
  SettingsProfiles without(String id) => SettingsProfiles(
    profiles: [
      for (final profile in profiles)
        if (profile.id != id) profile,
    ],
    servers: {
      for (final MapEntry(:key, :value) in servers.entries)
        if (value != id) key: value,
    },
    groups: {
      for (final MapEntry(:key, :value) in groups.entries)
        if (value != id) key: value,
    },
  );

  /// A null [profileId] gives the server back to its group's or the standard.
  SettingsProfiles withServer(String serverId, String? profileId) =>
      SettingsProfiles(
        profiles: profiles,
        servers: _assigned(servers, serverId, profileId),
        groups: groups,
      );

  SettingsProfiles withGroup(String groupId, String? profileId) =>
      SettingsProfiles(
        profiles: profiles,
        servers: servers,
        groups: _assigned(groups, groupId, profileId),
      );

  static Map<String, String> _assigned(
    Map<String, String> assignments,
    String key,
    String? profileId,
  ) => {
    for (final MapEntry(key: existing, :value) in assignments.entries)
      if (existing != key) existing: value,
    key: ?profileId,
  };
}
