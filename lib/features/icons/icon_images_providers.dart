import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/icons/icon_picture.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/settings_profile.dart';
import '../servers/servers_providers.dart';
import '../settings/connect_button_look_providers.dart';
import '../settings/settings_profiles_providers.dart';
import '../traffic/traffic_providers.dart';

part 'icon_images_providers.g.dart';

const AppLogger _logger = AppLogger('icons');

/// The pictures chosen as icons, by digest. An unreadable document reads as
/// none, so the icons fall back to the default one.
@Riverpod(keepAlive: true)
class IconImagesController extends _$IconImagesController {
  @override
  Future<Map<String, Uint8List>> build() async {
    final repository = await ref.watch(iconImagesRepositoryProvider.future);
    switch (await repository.load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.warning('The icon pictures could not be read', failure);
        return const {};
    }
  }

  /// Stores [crop] of [source], [side] pixels across. Pictures nothing in the
  /// app names any more are dropped on the way.
  Future<Result<PictureIcon>> add(
    Uint8List source, {
    IconCrop crop = IconCrop.whole,
    int side = iconPictureSide,
  }) async {
    final png = await squareIconPicture(source, crop: crop, side: side);
    if (png == null) {
      return const Result.failure(FileFailure(FileFailureReason.notAPicture));
    }
    final repository = await ref.read(iconImagesRepositoryProvider.future);
    final keep = _namedPictures();
    switch (await repository.put(png, keep: keep)) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        final current = state.value ?? const <String, Uint8List>{};
        state = AsyncData({
          for (final entry in current.entries)
            if (keep?.contains(entry.key) ?? true) entry.key: entry.value,
          value: png,
        });
        return Result.success(PictureIcon(value));
    }
  }

  /// Null while the servers, the traffic policy or the profiles are not read,
  /// so nothing is dropped blind.
  Set<String>? _namedPictures() {
    final servers = ref.read(serversControllerProvider).value;
    if (servers == null || servers.storageFailure != null) return null;
    final policy = ref.read(trafficPolicyControllerProvider).value;
    if (policy == null || identical(policy, unreadTrafficPolicy)) return null;
    final profiles = ref.read(settingsProfilesControllerProvider).value;
    if (profiles == null || identical(profiles, unreadSettingsProfiles)) {
      return null;
    }
    return picturesAmong([
      ref.read(connectButtonPictureControllerProvider),
      for (final server in servers.servers) server.icon,
      for (final group in servers.catalog.groups) group.icon,
      for (final group in policy.groups) group.icon,
      for (final group in policy.appGroups) group.icon,
      ...profiles.icons,
      ...SettingsProfiles(
        profiles: [
          for (final draft in ref.read(profileDraftsProvider).values)
            draft.edited,
        ],
      ).icons,
    ]);
  }
}
