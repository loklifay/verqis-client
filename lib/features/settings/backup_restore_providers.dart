import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/app_icon.dart';
import '../../app/theme/look_preferences.dart';
import '../../app/theme/theme_providers.dart';
import '../../core/result.dart';
import '../../data/backup/backup_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../icons/icon_images_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../protocols/awg_sets_providers.dart';
import '../protocols/xray_sets_providers.dart';
import '../servers/provider_rules_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'backup_parts.dart';
import 'settings_profiles_providers.dart';
import 'settings_tiles_providers.dart';

part 'backup_restore_providers.g.dart';

/// Kept alive past the screen that asks: what a restore wrote is always read
/// again.
@Riverpod(keepAlive: true)
class BackupRestore extends _$BackupRestore {
  @override
  void build() {}

  /// [into] files the new rules of a restore that adds. Succeeds with the
  /// count of servers skipped for a later version.
  Future<Result<int>> restore(
    Map<String, Object?> entries,
    RestoreChoice choice, {
    required RuleGroup into,
  }) async {
    final repository = await ref.read(backupRepositoryProvider.future);
    final markBefore = ref.read(appMarkControllerProvider);
    try {
      return await repository.restore(
        entries,
        replace: choice.replace,
        sections: choice.sections,
        keepRule: choice.keepRule,
        // Replacing, the file is the whole list, so no rule is new.
        into: choice.replace ? null : into,
      );
    } finally {
      // A failed restore has written the documents before it.
      if (ref.mounted) await _reread(entries, choice, markBefore);
    }
  }

  Future<void> _reread(
    Map<String, Object?> entries,
    RestoreChoice choice,
    AppMarkSettings markBefore,
  ) async {
    if (choice.replace) ref.invalidate(localCopiesProvider);
    ref
      ..invalidate(serversControllerProvider)
      ..invalidate(iconImagesControllerProvider)
      ..invalidate(providerRulesControllerProvider)
      ..invalidate(trafficPolicyControllerProvider)
      ..invalidate(settingsProfilesControllerProvider)
      ..invalidate(networkRulesControllerProvider)
      ..invalidate(savedAwgSetsControllerProvider)
      ..invalidate(savedXraySetsControllerProvider)
      ..invalidate(settingsTilesControllerProvider);
    if (sectionsTaken(
      entries,
      choice.sections,
    ).any(const {BackupSection.look, BackupSection.lookFiles}.contains)) {
      ref.read(lookPreferencesProvider.notifier).reread();
      unawaited(
        ref.read(appMarkControllerProvider.notifier).applySince(markBefore),
      );
    }
    // A backup carries a list's link alone, so the restored lists are fetched now.
    unawaited(
      ref.read(trafficPolicyControllerProvider.notifier).fetchUnfetched(),
    );
    await ref.read(settingsProfilesControllerProvider.future);
  }
}
