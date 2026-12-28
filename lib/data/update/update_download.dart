import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/dart.dart';
import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/update/update_release.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('update');

typedef UpdateProgress = void Function(int received, int total);

/// Waited before each try in a row that brought nothing new.
const List<Duration> _retryPauses = [
  Duration(seconds: 1),
  Duration(seconds: 3),
  Duration(seconds: 6),
];

/// Taken only if the size and then the SHA-256 match the signed manifest. [into]
/// holds this release alone: a file a refused install left is taken as it is,
/// and a shorter one is what a lost connection left to go on from.
Future<Result<File>> downloadUpdateAsset(
  UpdateAsset asset,
  Directory into, {
  required UpdateProgress onProgress,
  @visibleForTesting List<Duration> retryPauses = _retryPauses,
}) async {
  final file = File(pathIn(into.path, asset.name));
  await _dropAllBut(into, file);
  if (await _matches(file, asset)) {
    onProgress(asset.size, asset.size);
    return Result.success(file);
  }
  final progress = ReceivePort();
  progress.listen((received) {
    if (received is int) onProgress(received, asset.size);
  });
  try {
    await into.create(recursive: true);
    final outcome = await _fetchAside(
      asset,
      file.path,
      retryPauses,
      progress.sendPort,
    );
    switch (outcome) {
      case _Fetched():
        return Result.success(file);
      case _Refused(:final reason):
        return Result.failure(UpdateFailure(reason));
      case _Unreachable(:final error):
        _logger.warning('The release did not download: $error');
        return const Result.failure(
          UpdateFailure(UpdateFailureReason.unreachable),
        );
    }
  } on Object catch (error) {
    _logger.warning('The release did not download: $error');
    await _drop(file);
    return const Result.failure(UpdateFailure(UpdateFailureReason.unreachable));
  } finally {
    progress.close();
  }
}

/// A 300 MB release hashed on the UI isolate stalls frames for up to 80 ms.
Future<_Outcome> _fetchAside(
  UpdateAsset asset,
  String path,
  List<Duration> pauses,
  SendPort progress,
) => Isolate.run(() => _fetch(asset, File(path), pauses, progress));

/// Goes on from what [file] holds for as long as the tries bring more of it.
/// Joined parts of the wrong digest are fetched once more, from the start.
Future<_Outcome> _fetch(
  UpdateAsset asset,
  File file,
  List<Duration> pauses,
  SendPort progress,
) async {
  var furthest = await _lengthOf(file);
  if (furthest >= asset.size) {
    await _drop(file);
    furthest = 0;
  }
  var gained = false;
  var startedOver = false;
  var fruitless = 0;
  while (true) {
    final joined = furthest > 0;
    final outcome = await _fetchRest(asset, file, progress);
    switch (outcome) {
      case _Fetched():
        return outcome;
      case _Refused(reason: UpdateFailureReason.digestMismatch):
        await _drop(file);
        if (!joined || startedOver) return outcome;
        startedOver = true;
        furthest = 0;
      case _Refused():
        return outcome;
      case _Unreachable():
        final length = await _lengthOf(file);
        if (length > furthest) {
          furthest = length;
          gained = true;
          fruitless = 0;
        }
        if (!gained || fruitless == pauses.length) return outcome;
        await Future<void>.delayed(pauses[fruitless++]);
    }
  }
}

Future<_Outcome> _fetchRest(
  UpdateAsset asset,
  File file,
  SendPort progress,
) async {
  const silence = Duration(seconds: 30);
  final client = HttpClient()..connectionTimeout = silence;
  try {
    final from = await _lengthOf(file);
    final request = await client.getUrl(asset.url);
    if (from > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
    final response = await request.close().timeout(silence);
    final offHttps = response.redirects.any(
      (redirect) => redirect.location.scheme != 'https',
    );
    final resumes =
        from > 0 && response.statusCode == HttpStatus.partialContent;
    final elsewhere =
        response.statusCode == HttpStatus.requestedRangeNotSatisfiable ||
        (resumes && !_startsAt(response, from));
    if (offHttps ||
        elsewhere ||
        !(resumes || response.statusCode == HttpStatus.ok)) {
      response.drain<void>().ignore();
      return _Refused(
        elsewhere && !offHttps
            ? UpdateFailureReason.digestMismatch
            : UpdateFailureReason.refused,
      );
    }

    final hashing = const DartSha256().newHashSink();
    if (resumes) await file.openRead().forEach(hashing.add);
    final sink = file.openWrite(
      mode: resumes ? FileMode.append : FileMode.write,
    );
    var received = resumes ? from : 0;
    var reported = -1;
    try {
      await for (final chunk in response.timeout(silence)) {
        received += chunk.length;
        if (received > asset.size) {
          return const _Refused(UpdateFailureReason.digestMismatch);
        }
        hashing.add(chunk);
        sink.add(chunk);
        // One message per whole percent, the finest step the screen shows.
        final percent = received * 100 ~/ asset.size;
        if (percent != reported) {
          reported = percent;
          progress.send(received);
        }
      }
    } finally {
      await sink.close();
    }
    hashing.close();
    final hash = _hex((await hashing.hash()).bytes);
    if (received != asset.size || hash != asset.sha256) {
      return const _Refused(UpdateFailureReason.digestMismatch);
    }
    return const _Fetched();
  } on FileSystemException catch (error) {
    // A full disk gets its space back.
    await _drop(file);
    return _Unreachable('$error');
  } on Object catch (error) {
    return _Unreachable('$error');
  } finally {
    client.close(force: true);
  }
}

bool _startsAt(HttpClientResponse response, int offset) =>
    response.headers
        .value(HttpHeaders.contentRangeHeader)
        ?.startsWith('bytes $offset-') ??
    false;

Future<int> _lengthOf(File file) async =>
    await file.exists() ? await file.length() : 0;

/// Crosses back from the worker as plain data: its logger and failures stay
/// on this side.
sealed class _Outcome {
  const _Outcome();
}

final class _Fetched extends _Outcome {
  const _Fetched();
}

final class _Refused extends _Outcome {
  const _Refused(this.reason);

  final UpdateFailureReason reason;
}

final class _Unreachable extends _Outcome {
  const _Unreachable(this.error);

  final String error;
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

Future<bool> _matches(File file, UpdateAsset asset) async {
  try {
    if (!await file.exists() || await file.length() != asset.size) {
      return false;
    }
    final path = file.path;
    final hash = await Isolate.run(() async {
      final hashing = const DartSha256().newHashSink();
      await File(path).openRead().forEach(hashing.add);
      hashing.close();
      return _hex((await hashing.hash()).bytes);
    });
    return hash == asset.sha256;
  } on FileSystemException catch (error) {
    _logger.warning('A downloaded release could not be read: $error');
    return false;
  }
}

Future<void> _dropAllBut(Directory into, File keep) async {
  try {
    if (!await into.exists()) return;
    await for (final entry in into.list()) {
      if (entry.path != keep.path) await entry.delete(recursive: true);
    }
  } on FileSystemException catch (error) {
    _logger.warning('An earlier release stayed behind: $error');
  }
}

Future<void> _drop(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException catch (error) {
    _logger.warning('A partial download stayed behind: $error');
  }
}
