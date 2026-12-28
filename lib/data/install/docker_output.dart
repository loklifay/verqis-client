/// The substrings come from the original's bug reports, not from Docker's
/// documentation.
library;

import '../../core/errors.dart';
import '../../core/text/ansi.dart';

final RegExp _kernelVersion = RegExp(r'Linux\s+(\d+)\.(\d+)');

final RegExp _notFound = RegExp(
  r'^.*(?:sudo:|docker:).*not found.*$',
  multiLine: true,
);

/// AmneziaWG needs a kernel new enough for its module. Older ones fail later,
/// during the handshake, where the reason is invisible.
AppFailure? dockerInstallFailure(
  String output, {
  required bool needsModernKernel,
}) {
  if (needsModernKernel) {
    final match = _kernelVersion.firstMatch(output);
    if (match != null) {
      final major = int.parse(match.group(1)!);
      final minor = int.parse(match.group(2)!);
      if (major < 4 || (major == 4 && minor < 14)) {
        return const ServerFailure(ServerFailureReason.kernelTooOld);
      }
    }
  }
  if (output.contains('lock')) {
    return const SshFailure(SshFailureReason.packageManagerBusy);
  }
  if (output.contains('Container runtime is not supported')) {
    return const ServerFailure(ServerFailureReason.unsupportedDistribution);
  }
  if (_notFound.hasMatch(output)) {
    return const ServerFailure(ServerFailureReason.dockerMissing);
  }
  // Printed when `docker info` fails twice, podman has no `docker.service`.
  if (output.contains('Container runtime service not running')) {
    return const ServerFailure(ServerFailureReason.dockerNotRunning);
  }
  return null;
}

/// The last two are podman's wording, otherwise a build that never ran reads
/// as a success.
AppFailure? containerBuildFailure(String output) {
  if (output.contains("doesn't work on cgroups v2") ||
      output.contains('cgroup mountpoint does not exist')) {
    return const ServerFailure(ServerFailureReason.dockerCgroups);
  }
  if (output.contains('have reached') && output.contains('pull rate limit')) {
    return const ServerFailure(ServerFailureReason.dockerPullRateLimit);
  }
  if (output.contains('we now block all IP addresses')) {
    return const ServerFailure(ServerFailureReason.dockerRegionBlocked);
  }
  if (output.contains('returned a non-zero code') ||
      output.contains('failed to solve') ||
      output.contains('Unable to find image') ||
      output.contains("Couldn't connect to server") ||
      output.contains('Error: creating build container') ||
      output.contains('Error: building at STEP')) {
    return const ServerFailure(ServerFailureReason.dockerFailed);
  }
  return null;
}

/// The last non-blank lines, each cut after its last carriage return.
List<String> dockerFailureTail(String output, {int lines = 20}) {
  final kept = <String>[];
  for (final line in output.split('\n')) {
    final painted = line.substring(line.lastIndexOf('\r') + 1).trimRight();
    if (painted.trim().isEmpty) continue;
    kept.add(painted);
  }
  return kept.length <= lines ? kept : kept.sublist(kept.length - lines);
}

/// A taken name is our own container to remove, unlike a taken port.
AppFailure? containerRunFailure(String output) {
  if (output.contains('is already in use by container')) {
    return const ServerFailure(ServerFailureReason.containerNameTaken);
  }
  if (output.contains('address already in use')) {
    return const ServerFailure(ServerFailureReason.portInUse);
  }
  if (output.contains('invalid publish') ||
      output.contains('Unable to find image') ||
      output.contains('No such image')) {
    return const ServerFailure(ServerFailureReason.dockerFailed);
  }
  return null;
}

/// The `[!] ERROR:` line of a configure script, or XRay's failed key pair.
/// `[!] WARNING` is not a refusal.
String? containerScriptError(String output) {
  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('[!] ERROR:') ||
        trimmed == 'verqis_xray_keygen=failed') {
      return trimmed;
    }
  }
  return null;
}

/// A long output containing "is not running" is a log, not a verdict.
AppFailure? containerMissingFailure(String output, String containerName) {
  if (!output.toLowerCase().contains('error response from daemon')) return null;
  final lower = output.toLowerCase();
  if (lower.contains('no such container') &&
      lower.contains(containerName.toLowerCase())) {
    return const ServerFailure(ServerFailureReason.containerMissing);
  }
  if (output.length < 700 && lower.contains('is not running')) {
    return const ServerFailure(ServerFailureReason.containerMissing);
  }
  return null;
}

final RegExp _buildStep = RegExp(
  r'^(?:Step \d+/\d+ :|STEP \d+/\d+:|#\d+ \[[^\]]*\d+/\d+\])',
);

final RegExp _failureLine = RegExp(
  r'^(?:(?:#\d+ )?ERROR\b|Error:|E: )|returned a non-zero code',
);

/// Steps of the classic builder, podman and BuildKit, and failures of those
/// and apt. A line the program coloured itself keeps its colours.
AnsiLine markDockerLine(AnsiLine line) {
  if (line.runs.any((run) => run.style != AnsiStyle.plain)) return line;
  final text = line.text;
  final style = switch (text) {
    _ when _buildStep.hasMatch(text) => const AnsiStyle(
      color: AnsiColor.blue,
      bold: true,
    ),
    _ when _failureLine.hasMatch(text) => const AnsiStyle(color: AnsiColor.red),
    _ => null,
  };
  return style == null ? line : AnsiLine([(text: text, style: style)]);
}
