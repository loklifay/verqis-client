import 'dart:io';

import 'package:meta/meta.dart';

import '../server/local_session.dart';
import '../server/server.dart';
import '../server/server_catalog.dart';

/// Categories that predate [privacyKnownCategoriesKey]: an older stored list
/// says nothing about later ones, which must not read as «off».
const Set<String> originalPrivacyCategories = <String>{
  'addresses',
  'secrets',
  'links',
  'names',
  'notification',
};

/// Kinds of thing, not screens: one address is private everywhere or
/// nowhere.
enum PrivacyCategory {
  addresses,

  secrets,

  links,

  /// Not the installed-applications picker: a picker of dots picks nothing.
  rules,

  /// Covered by redacting the text, not by drawing over it.
  logs,

  /// Off by default: without them the lists stop being usable.
  names,

  /// Apart from [names]: a provider's servers are mostly called after their
  /// countries, and covering them says nothing about one's own.
  subscriptionServerNames,

  /// On by default: an access name carries a person or their device.
  accessNames,

  /// Separate from [accessNames]: it can be typed over, so one says nothing
  /// about the other.
  deviceNames,

  /// Groups made here, a subscription's name is the provider's.
  groupNames,

  subscriptionNames,

  /// Cannot be drawn over: the setting rides in the config and takes effect on
  /// the next connection.
  notification,
}

/// Choices that come up again and again, anything else is the person's own.
enum PrivacyPreset {
  /// A stream goes out to strangers: everything there is to hide.
  stream({...PrivacyCategory.values}),

  /// A screenshot for support may show what is wrong, not how to get in.
  support({
    PrivacyCategory.addresses,
    PrivacyCategory.secrets,
    PrivacyCategory.links,
  });

  const PrivacyPreset(this.categories);

  final Set<PrivacyCategory> categories;

  static PrivacyPreset? matching(Set<PrivacyCategory> categories) {
    for (final preset in values) {
      if (preset.categories.length == categories.length &&
          preset.categories.containsAll(categories)) {
        return preset;
      }
    }
    return null;
  }
}

@immutable
final class PrivacySettings {
  const PrivacySettings({
    required this.enabled,
    required this.categories,
    this.own,
  });

  static const Set<PrivacyCategory> defaultCategories = {
    PrivacyCategory.addresses,
    PrivacyCategory.secrets,
    PrivacyCategory.links,
    PrivacyCategory.rules,
    PrivacyCategory.logs,
    PrivacyCategory.accessNames,
    PrivacyCategory.deviceNames,
  };

  static const PrivacySettings off = PrivacySettings(
    enabled: false,
    categories: defaultCategories,
  );

  final bool enabled;

  /// Kept while the mode is off, so turning it back on restores the choice.
  final Set<PrivacyCategory> categories;

  /// The last set that no preset covers, null before there was one.
  final Set<PrivacyCategory>? own;

  bool hides(PrivacyCategory category) =>
      enabled && categories.contains(category);

  PrivacySettings copyWith({bool? enabled}) => PrivacySettings(
    enabled: enabled ?? this.enabled,
    categories: categories,
    own: own,
  );

  /// [own] follows every set but a preset's, the one [categories] held included.
  PrivacySettings covering(Set<PrivacyCategory> chosen) => PrivacySettings(
    enabled: enabled,
    categories: chosen,
    own:
        [
          chosen,
          categories,
        ].where((set) => PrivacyPreset.matching(set) == null).firstOrNull ??
        own,
  );
}

/// A server nobody renamed is called by its address, and must be covered as
/// one. [group] is the one holding it, required so no caller forgets that a
/// subscription's servers are a category of their own.
PrivacyCategory? serverNamePrivacy(
  Server server, {
  required ServerGroup? group,
}) {
  if (server.isLocalSession) return null;
  if (server.name == server.hostName ||
      InternetAddress.tryParse(server.name) != null) {
    return PrivacyCategory.addresses;
  }
  return group?.isManaged ?? false
      ? PrivacyCategory.subscriptionServerNames
      : PrivacyCategory.names;
}

/// A settings profile gathers servers as a group does.
const PrivacyCategory settingsProfileNamePrivacy = PrivacyCategory.groupNames;

/// Who set the rules of a key: its sender's server unless typed over, and that
/// is called by its address until somebody renames it.
PrivacyCategory ruleIssuerPrivacy(String issuer) =>
    InternetAddress.tryParse(issuer) == null
    ? PrivacyCategory.names
    : PrivacyCategory.addresses;

PrivacyCategory groupNamePrivacy(ServerGroup group) => group.isManaged
    ? PrivacyCategory.subscriptionNames
    : PrivacyCategory.groupNames;
