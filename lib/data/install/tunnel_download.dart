import 'dart:io';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('autotune');

typedef SpeedSample = ({int bytes, Duration elapsed});

extension SpeedSampleRate on SpeedSample {
  double get megabitsPerSecond {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (seconds <= 0) return 0;
    return bytes * 8 / 1000000 / seconds;
  }
}

abstract interface class TunnelDownloader {
  /// Reads from [url] for at most [limit]. Null when nothing usable came back.
  Future<SpeedSample?> pull(Uri url, {required Duration limit});
}

/// Below this the number measures the handshake, not the channel.
const int _leastUsefulBytes = 256 * 1024;

final class HttpTunnelDownloader implements TunnelDownloader {
  const HttpTunnelDownloader();

  @override
  Future<SpeedSample?> pull(Uri url, {required Duration limit}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 1;

    try {
      final request = await client.getUrl(url);
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        _logger.warning('The emitter answered ${response.statusCode}');
        return null;
      }

      // From the first byte: the handshake is measured separately.
      Stopwatch? clock;
      var bytes = 0;
      await for (final chunk in response.timeout(
        limit,
        onTimeout: (sink) {
          sink.close();
        },
      )) {
        clock ??= Stopwatch()..start();
        bytes += chunk.length;
        if (clock.elapsed >= limit) break;
      }

      final elapsed = clock?.elapsed ?? Duration.zero;
      if (bytes < _leastUsefulBytes || elapsed <= Duration.zero) return null;
      return (bytes: bytes, elapsed: elapsed);
    } on Object catch (error, stackTrace) {
      _logger.warning('The pull through the tunnel failed', error, stackTrace);
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
