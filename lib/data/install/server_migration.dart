/// Moving a server is reinstalling it and restoring what an install cannot
/// regenerate: keys, peers and secrets. Archives go through `docker cp` and are
/// read back with `od`, since images may lack `tar` and `base64`.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server_migration.dart';
import '../../domain/service/service_container.dart';
import '../config/json_read.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'dns_configurator.dart';
import 'docker_output.dart';
import 'freebsd_host.dart';
import 'server_config_file.dart';

/// An identity is kilobytes, anything this large is a stray log or cache.
const int migrationArchiveLimit = 8 * 1024 * 1024;

/// The whole directory, since a list of files would go stale.
String migratedPathOfContainer(DockerContainer container) =>
    containerDirectoryOf(container);

/// SFTP keeps its account in `docker run` arguments, so it has none.
String? migratedPathOfService(ServiceContainer service) => switch (service) {
  // The onion address is the key in this directory.
  ServiceContainer.torWebsite => '/var/lib/tor/hidden_service',

  // Every issued link carries the secret, and ACME limits reissuing TProxy's certificate.
  ServiceContainer.mtProxy ||
  ServiceContainer.telemt ||
  ServiceContainer.tProxy => '/data',

  ServiceContainer.socks5Proxy => '/usr/local/3proxy/conf',

  ServiceContainer.amneziaDns => AmneziaDns.dataDirectory,

  ServiceContainer.sftp => null,
};

Future<Result<ContainerArchive>> captureContainer(
  SshSession session,
  String containerName,
  String path,
) async {
  final temporary = '/tmp/verqis-move-${_token()}.tar';
  try {
    // A redirect rather than a pipe into `od` keeps docker's exit status.
    final copied = await session.run(
      'sudo -n docker cp ${_quoted('$containerName:$path/.')} - '
      '> $temporary',
    );
    if (copied.exitCode != 0) {
      return Failure(
        containerMissingFailure(copied.output, containerName) ??
            const ServerFailure(ServerFailureReason.migrationCaptureFailed),
      );
    }

    final size = await session.run('wc -c < $temporary');
    final bytes = int.tryParse(size.stdout.trim()) ?? 0;
    if (bytes > migrationArchiveLimit) {
      return const Failure(
        ServerFailure(ServerFailureReason.migrationArchiveTooLarge),
      );
    }

    final dump = await session.run('od -An -v -tx1 $temporary');
    final archive = _fromHex(dump.stdout);
    if (archive == null || archive.isEmpty) {
      return const Failure(
        ServerFailure(ServerFailureReason.migrationCaptureFailed),
      );
    }
    return Success(
      ContainerArchive(containerName: containerName, archive: archive),
    );
  } finally {
    // The archive holds the server's private key.
    await session.run('rm -f $temporary');
  }
}

/// Fails before anything is installed anywhere.
Future<Result<ServerSnapshot>> captureServer(
  SshSession session,
  Map<String, String> paths, {
  DateTime Function() now = DateTime.now,
}) async {
  try {
    await requireDocker(session);
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  }
  final archives = <ContainerArchive>[];
  for (final entry in paths.entries) {
    final captured = await captureContainer(session, entry.key, entry.value);
    switch (captured) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(value: final archive):
        archives.add(archive);
    }
  }
  return Success(ServerSnapshot(containers: archives, takenAt: now()));
}

/// Restarts afterwards: `awg-quick` reads its config only at start.
Future<Result<void>> restoreContainer(
  SshSession session,
  ContainerArchive archive, {
  required String into,
}) async {
  final temporary = '/tmp/verqis-move-${_token()}.tar';
  try {
    await session.uploadFile(temporary, archive.archive);

    final restored = await session.run(
      'sudo -n docker cp - ${_quoted('${archive.containerName}:$into')} '
      '< $temporary',
    );
    if (restored.exitCode != 0) {
      return const Failure(
        ServerFailure(ServerFailureReason.migrationRestoreFailed),
      );
    }

    final restarted = await session.run(
      'sudo -n docker restart ${_quoted(archive.containerName)}',
    );
    if (restarted.exitCode != 0) {
      return const Failure(ServerFailure(ServerFailureReason.dockerFailed));
    }
    return const Success(null);
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  } finally {
    await session.run('rm -f $temporary');
  }
}

/// The archive brings back the port it was taken on: [to] goes in place of
/// [from], and the container starts again to read it. An XRay inbound on any
/// other port is another entrance and keeps its own.
Future<Result<void>> movePortInContainer(
  SshSession session,
  DockerContainer container, {
  required int from,
  required int to,
}) async {
  final name = container.wireName;
  try {
    if (container.protocol == VpnProtocol.xray) {
      final path = xrayContainerPaths.config;
      final document = decodeJsonObject(
        await session.readTextFromContainer(name, path),
      );
      if (document == null) {
        return const Failure(
          ServerFailure(ServerFailureReason.migrationRestoreFailed),
        );
      }
      for (final inbound in readObjectList(document, 'inbounds')) {
        if (readInt(inbound, 'port') == from) inbound['port'] = to;
      }
      await session.uploadTextToContainer(
        name,
        const JsonEncoder.withIndent('  ').convert(document),
        path,
      );
    } else {
      await rewriteServerConfig(
        session,
        container,
        (conf) => conf.replaceFirstMapped(
          _listenPortLine,
          (match) => '${match[1]}$to',
        ),
      );
    }
    final restarted = await session.run(
      'sudo -n docker restart ${_quoted(name)}',
    );
    if (restarted.exitCode != 0) {
      return const Failure(ServerFailure(ServerFailureReason.dockerFailed));
    }
    return const Success(null);
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  }
}

final RegExp _listenPortLine = RegExp(
  r'^([ \t]*ListenPort[ \t]*=[ \t]*)\d+',
  multiLine: true,
);

/// Stopped, not removed, so the move can be undone with one command.
Future<Result<void>> retireServer(
  SshSession session,
  List<String> containerNames,
) async {
  final failures = <String>[];
  for (final name in containerNames) {
    final stopped = await session.run('sudo -n docker stop ${_quoted(name)}');
    if (stopped.exitCode != 0) failures.add(name);
  }
  return failures.isEmpty
      ? const Success(null)
      : const Failure(ServerFailure(ServerFailureReason.dockerFailed));
}

Uint8List? _fromHex(String dump) {
  final digits = dump.replaceAll(_notHex, '');
  if (digits.isEmpty || digits.length.isOdd) return null;

  final bytes = Uint8List(digits.length ~/ 2);
  for (var index = 0; index < bytes.length; index++) {
    final byte = int.tryParse(
      digits.substring(index * 2, index * 2 + 2),
      radix: 16,
    );
    if (byte == null) return null;
    bytes[index] = byte;
  }
  return bytes;
}

final RegExp _notHex = RegExp('[^0-9a-fA-F]');

String _token() {
  final random = Random.secure();
  return List<int>.generate(
    8,
    (_) => random.nextInt(16),
  ).map((digit) => digit.toRadixString(16)).join();
}

String _quoted(String value) => quoteForShell(value);
