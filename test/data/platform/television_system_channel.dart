import 'dart:typed_data';

import 'package:verqis_client/data/platform/system_channel.dart';

/// Android TV: a remote instead of touch, no camera, stubbed document pickers.
final class TelevisionSystemChannel extends SystemChannelDefaults {
  const TelevisionSystemChannel();

  @override
  Future<DeviceTraits> deviceTraits() async => const DeviceTraits(
    isTelevision: true,
    hasCamera: false,
    opensDocuments: false,
    createsDocuments: false,
    supportsIkev2: true,
  );

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}
