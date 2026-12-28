import 'dart:typed_data';

import 'package:meta/meta.dart';

/// A tar of the directories a container's identity lives in. Everything else is
/// in the stored record and put back by installing with it.
@immutable
final class ContainerArchive {
  const ContainerArchive({required this.containerName, required this.archive});

  /// The docker name, so tunnels and services are handled alike.
  final String containerName;

  final Uint8List archive;

  int get bytes => archive.length;
}

/// Taken whole before anything is installed, so an unreadable snapshot stops
/// the move while the old machine still answers.
@immutable
final class ServerSnapshot {
  const ServerSnapshot({required this.containers, required this.takenAt});

  static const ServerSnapshot empty = ServerSnapshot._empty();

  const ServerSnapshot._empty()
    : containers = const <ContainerArchive>[],
      takenAt = null;

  final List<ContainerArchive> containers;

  /// Null only for [ServerSnapshot.empty].
  final DateTime? takenAt;

  bool get isEmpty => containers.isEmpty;

  int get bytes {
    var total = 0;
    for (final container in containers) {
      total += container.bytes;
    }
    return total;
  }

  ContainerArchive? archiveOf(String containerName) {
    for (final archive in containers) {
      if (archive.containerName == containerName) return archive;
    }
    return null;
  }
}
