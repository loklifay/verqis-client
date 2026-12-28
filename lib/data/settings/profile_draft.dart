import 'dart:convert';

import 'package:meta/meta.dart';

import '../../domain/settings/settings_profile.dart';
import 'settings_profiles_codec.dart';

/// Edits of a profile's sections kept apart from the stored profile until they
/// are applied together. The name, the picture and the servers are no part of
/// it: those are stored at once.
@immutable
final class ProfileDraft {
  ProfileDraft({required this.base, required this.edited});

  ProfileDraft.of(SettingsProfile stored) : base = stored, edited = stored;

  /// What each section was before its first edit here.
  final SettingsProfile base;

  /// The profile as the draft would leave it.
  final SettingsProfile edited;

  late final Set<ProfileSection> touched = _sectionsApart(base, edited);

  bool get isEmpty => touched.isEmpty;

  /// Edits made to [edited] and nothing stored.
  ProfileDraft revised(SettingsProfile edited) =>
      ProfileDraft(base: base, edited: edited);

  /// Over [stored] as it stands now: a section not edited here, or stored
  /// meanwhile as it was edited, follows the stored one.
  ProfileDraft over(SettingsProfile stored) {
    final kept = touched.intersection(_sectionsApart(stored, edited));
    return ProfileDraft(
      base: stored.withSectionsOf(base, kept),
      edited: stored.withSectionsOf(edited, kept),
    );
  }

  /// The sections edited here and changed in [stored] since.
  Set<ProfileSection> conflictsWith(SettingsProfile stored) =>
      touched.intersection(_sectionsApart(stored, base));

  /// [section] settled with [stored]: the draft's stands over it, or goes.
  ProfileDraft settled(
    ProfileSection section,
    SettingsProfile stored, {
    required bool keepDraft,
  }) => ProfileDraft(
    base: base.withSectionsOf(stored, {section}),
    edited: keepDraft ? edited : edited.withSectionsOf(stored, {section}),
  );
}

/// The sections two profiles do not hold alike.
Set<ProfileSection> _sectionsApart(
  SettingsProfile one,
  SettingsProfile other,
) => {
  for (final section in ProfileSection.values)
    if (!_alike(one, other, section)) section,
};

bool _alike(
  SettingsProfile one,
  SettingsProfile other,
  ProfileSection section,
) {
  if (identical(_sectionOf(one, section), _sectionOf(other, section))) {
    return true;
  }
  return jsonEncode(encodeProfileSection(one, section)) ==
      jsonEncode(encodeProfileSection(other, section));
}

Object? _sectionOf(SettingsProfile profile, ProfileSection section) =>
    switch (section) {
      ProfileSection.rules => profile.rules,
      ProfileSection.apps => profile.apps,
      ProfileSection.dns => profile.dns,
      ProfileSection.network => profile.network,
    };
