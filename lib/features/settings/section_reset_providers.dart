import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/backup/backup_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../traffic/traffic_providers.dart';
import 'settings_profiles_providers.dart';

part 'section_reset_providers.g.dart';

/// The reset by section of the settings screen and of a `verqis://reset` link.
@Riverpod(keepAlive: true)
class SectionReset extends _$SectionReset {
  @override
  void build() {}

  Future<SectionsReset> reset(
    Set<BackupSection> sections, {
    bool copyFirst = true,
  }) async {
    final repository = await ref.read(backupRepositoryProvider.future);
    final outcome = await repository.resetSections(
      sections,
      copyFirst: copyFirst,
    );
    // A refusal may come after a section was written, so screens follow the disk.
    ref
      ..invalidate(trafficPolicyControllerProvider)
      ..invalidate(settingsProfilesControllerProvider)
      ..invalidate(networkRulesControllerProvider);
    await ref.read(settingsProfilesControllerProvider.future);
    return outcome;
  }
}
