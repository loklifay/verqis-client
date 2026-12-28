import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/route_explanation.dart';
import '../install/tunnel_download.dart';
import '../install/tunnel_emitter.dart';
import '../ssh/closed_keys.dart';
import '../traffic/route_explainer.dart';
import '../traffic/tunnel_exit.dart';

const AppLogger _logger = AppLogger('speed');

/// Why the measurement did not run, or ran without an answer.
enum ServerSpeedRefusal {
  noSession,

  /// The tunnel moved or went down between phases: what was left to measure
  /// would have taken another path.
  sessionChanged,
  proxyMode,

  /// The tunnel address belongs to the exit, which the session reaches through
  /// another server.
  chained,

  /// A subscription, an imported config, or a protocol whose server image has
  /// no emitter.
  notOwnServer,

  /// No credentials, or a key still locked.
  noAccess,

  /// The server's tunnel address leaves the tunnel by this device's rules, the
  /// local network bypass most often.
  routedPast,

  /// The server was reached, but the emitter did not come up.
  noEmitter,
  unanswered,
}

enum ServerSpeedPhase { preparing, idle, download, upload }

/// Round trips of a fresh request, each its own connection.
@immutable
final class ResponseTimes {
  const ResponseTimes({required this.answered, required this.asked});

  /// In the order they were taken.
  final List<Duration> answered;
  final int asked;

  int get lost => asked - answered.length;

  Duration? get median {
    if (answered.isEmpty) return null;
    final sorted = [...answered]..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[middle];
    return (sorted[middle - 1] + sorted[middle]) ~/ 2;
  }

  /// The mean step between neighbours, as RFC 3550 smooths it, unsmoothed.
  Duration? get jitter {
    if (answered.length < 2) return null;
    var total = Duration.zero;
    for (var index = 1; index < answered.length; index++) {
      total += (answered[index] - answered[index - 1]).abs();
    }
    return total ~/ (answered.length - 1);
  }
}

/// A round of the upload, [elapsed] null when the server did not count it
/// whole in time.
typedef PostedRound = ({int bytes, Duration? elapsed});

extension PostedRoundRate on PostedRound {
  SpeedSample? get sample => switch (elapsed) {
    null => null,
    final Duration elapsed => (bytes: bytes, elapsed: elapsed),
  };

  /// Rounds double from 512 KiB, so a half is the only fraction.
  String get mebibytes {
    final value = bytes / (1024 * 1024);
    return value < 1 ? value.toStringAsFixed(1) : value.toStringAsFixed(0);
  }
}

@immutable
final class ServerSpeed {
  const ServerSpeed.refused(ServerSpeedRefusal this.refusal)
    : download = null,
      uploadRounds = const [],
      idle = null,
      downloading = null,
      uploading = null;

  const ServerSpeed.measured({
    required this.download,
    required this.uploadRounds,
    required ResponseTimes this.idle,
    required ResponseTimes this.downloading,
    required ResponseTimes this.uploading,
  }) : refusal = null;

  final ServerSpeedRefusal? refusal;

  /// Null when the pull brought back too little to judge.
  final SpeedSample? download;

  /// In the order posted, the first one not counted is the last.
  final List<PostedRound> uploadRounds;
  final ResponseTimes? idle;
  final ResponseTimes? downloading;
  final ResponseTimes? uploading;

  /// The largest round counted whole, null when not even the first was.
  SpeedSample? get upload =>
      uploadRounds.reversed.map((round) => round.sample).nonNulls.firstOrNull;

  /// How much longer than at rest the answers under [load] take, negative for
  /// quicker ones. Null when either was not measured.
  Duration? riseUnder(ResponseTimes? load) =>
      switch ((idle?.median, load?.median)) {
        (final rest?, final busy?) => busy - rest,
        _ => null,
      };

  /// Either direction is enough to slow, the upload more often: its queue sits
  /// in the modem. Holding takes both.
  AnswersUnderLoad get underLoad {
    final rises = [riseUnder(downloading), riseUnder(uploading)];
    if (rises.nonNulls.any((rise) => rise >= _bloatMargin)) {
      return AnswersUnderLoad.slowed;
    }
    return rises.contains(null)
        ? AnswersUnderLoad.unknown
        : AnswersUnderLoad.held;
  }
}

enum AnswersUnderLoad { held, slowed, unknown }

/// A chosen margin, not a measured one: smaller rises drown in the jitter of a
/// mobile link.
const Duration _bloatMargin = Duration(milliseconds: 100);

/// Kept until the application closes, so a later snapshot carries it.
@immutable
final class ServerSpeedRun {
  const ServerSpeedRun({required this.startedAt, this.phase, this.result});

  final DateTime startedAt;

  /// Null once [result] is in.
  final ServerSpeedPhase? phase;
  final ServerSpeed? result;

  bool get running => result == null;

  List<String> get lines => [
    diagnosticsRow('Measured', diagnosticsStamp(startedAt)),
    ...switch (result) {
      null => [diagnosticsRow('Result', 'still running')],
      ServerSpeed(:final ServerSpeedRefusal refusal) => [
        diagnosticsRow('Result', _refusal(refusal)),
      ],
      ServerSpeed(
        :final download,
        :final upload,
        :final uploadRounds,
        :final idle,
        :final downloading,
        :final uploading,
      ) =>
        [
          diagnosticsRow(
            'Download',
            _rate(download, 'too little came back to judge'),
          ),
          diagnosticsRow(
            'Upload',
            _rate(upload, 'not even the first round was counted'),
          ),
          if (uploadRounds.isNotEmpty)
            diagnosticsRow('Upload rounds', _rounds(uploadRounds)),
          diagnosticsRow('Idle response', _times(idle)),
          diagnosticsRow('Under download', _times(downloading)),
          diagnosticsRow('Under upload', _times(uploading)),
        ],
    },
  ];

  String get text => ['Verqis server speed', ...lines].join('\n');

  static String _rate(SpeedSample? sample, String missing) => switch (sample) {
    null => missing,
    final SpeedSample sample =>
      '${sample.megabitsPerSecond.toStringAsFixed(1)} Mbit/s, '
          '${sample.bytes} bytes in ${sample.elapsed.inMilliseconds} ms',
  };

  static String _rounds(List<PostedRound> rounds) => rounds
      .map(
        (round) => switch (round.sample) {
          null => '${round.mebibytes} MiB not counted',
          final SpeedSample sample =>
            '${round.mebibytes} MiB at '
                '${sample.megabitsPerSecond.toStringAsFixed(1)} Mbit/s',
        },
      )
      .join(', ');

  static String _times(ResponseTimes? times) {
    if (times == null) return 'not taken';
    final median = times.median;
    final jitter = times.jitter;
    return [
      if (median != null) 'median ${median.inMilliseconds} ms',
      if (jitter != null) 'jitter ${jitter.inMilliseconds} ms',
      '${times.answered.length} of ${times.asked} answered',
    ].join(', ');
  }

  static String _refusal(ServerSpeedRefusal refusal) => switch (refusal) {
    ServerSpeedRefusal.noSession => 'not measured: no session',
    ServerSpeedRefusal.sessionChanged =>
      'not measured: the session changed during the test',
    ServerSpeedRefusal.proxyMode => 'not measured: proxy mode',
    ServerSpeedRefusal.chained => 'not measured: a chained session',
    ServerSpeedRefusal.notOwnServer =>
      'not measured: not an own WireGuard-family server',
    ServerSpeedRefusal.noAccess => 'not measured: no SSH access',
    ServerSpeedRefusal.routedPast =>
      "not measured: the server's tunnel address leaves the tunnel",
    ServerSpeedRefusal.noEmitter => 'the emitter did not come up',
    ServerSpeedRefusal.unanswered => 'the server did not answer',
  };
}

/// The containers whose image runs the emitter: Alpine with a `busybox nc`
/// that takes `-e`.
bool _carriesTunnelEmitter(DockerContainer container) =>
    DockerContainer.wireGuardFamily.contains(container);

typedef ResponseClock = Future<Duration?> Function(Uri url);

/// Posts [bytes] to [url] and returns the time from the first byte sent to the
/// server's count of them, null unless the count came back whole within
/// [limit].
typedef UploadRound = Future<Duration?> Function(
  Uri url,
  int bytes,
  Duration limit,
);

/// Null when the engine cannot say, which the measurement treats as through.
typedef AddressRoute = Future<RouteDirection?> Function(String address);

@immutable
final class ServerSpeedSources {
  const ServerSpeedSources({
    required this.withSession,
    required this.downloader,
    required this.upload,
    required this.clock,
    required this.route,
  });

  final ServerSessionRunner withSession;
  final TunnelDownloader downloader;
  final UploadRound upload;
  final ResponseClock clock;
  final AddressRoute route;
}

/// The window is the cap of each direction, the 64 MiB payload ends a fast
/// pull before it.
const Duration _serverSpeedWindow = Duration(seconds: 10);

const int _firstUploadRound = 512 * 1024;

/// What the rounds may post in all, no more than the pull takes.
const int _uploadBudget = tunnelEmitterMegabytes * 1024 * 1024;

/// The most one measurement may spend, both directions.
const int serverSpeedMegabytes = tunnelEmitterMegabytes * 2;

const int _idleSamples = 5;
const Duration _sampleGap = Duration(milliseconds: 500);

/// Pulls the emitter's file through the tunnel, posts rounds back, and times
/// empty answers from the same emitter before and during both. The measured
/// server is the only party asked. [sessionChanged] is asked between phases.
Future<ServerSpeed> measureServerSpeed({
  required Server server,
  required DockerContainer container,
  required ServerSpeedSources sources,
  required void Function(ServerSpeedPhase phase) onPhase,
  required bool Function() sessionChanged,
  Duration window = _serverSpeedWindow,
  Duration sampleGap = _sampleGap,
}) async {
  if (!_carriesTunnelEmitter(container)) {
    return const ServerSpeed.refused(ServerSpeedRefusal.notOwnServer);
  }
  final credentials = server.credentials;
  if (credentials == null) {
    return const ServerSpeed.refused(ServerSpeedRefusal.notOwnServer);
  }
  if (closedKeysOf(credentials).server) {
    return const ServerSpeed.refused(ServerSpeedRefusal.noAccess);
  }

  onPhase(ServerSpeedPhase.preparing);
  final Uri? payload;
  try {
    payload = await sources.withSession(
      server,
      (session) => raiseTunnelEmitter(session: session, container: container),
    );
  } on AppFailure catch (failure) {
    _logger.failure('The emitter was not raised', failure);
    return const ServerSpeed.refused(ServerSpeedRefusal.unanswered);
  }
  if (payload == null) {
    return const ServerSpeed.refused(ServerSpeedRefusal.noEmitter);
  }

  const changed = ServerSpeed.refused(ServerSpeedRefusal.sessionChanged);
  try {
    if (sessionChanged()) return changed;
    final direction = await sources.route(payload.host);
    if (sessionChanged()) return changed;
    if (direction != null && direction != RouteDirection.tunnel) {
      return const ServerSpeed.refused(ServerSpeedRefusal.routedPast);
    }

    final ping = tunnelEmitterPing(payload);
    onPhase(ServerSpeedPhase.idle);
    final idle = <Duration>[];
    for (var index = 0; index < _idleSamples; index++) {
      if (index > 0) await Future<void>.delayed(sampleGap);
      if (await sources.clock(ping) case final Duration time) idle.add(time);
    }
    if (sessionChanged()) return changed;
    if (idle.isEmpty) {
      return const ServerSpeed.refused(ServerSpeedRefusal.unanswered);
    }

    onPhase(ServerSpeedPhase.download);
    final (download, downloading) = await _underLoad<SpeedSample?>(
      sources.downloader.pull(payload, limit: window),
      ping: ping,
      clock: sources.clock,
      sampleGap: sampleGap,
    );

    if (sessionChanged()) return changed;

    onPhase(ServerSpeedPhase.upload);
    final (uploadRounds, uploading) = await _underLoad<List<PostedRound>>(
      _uploadRounds(sources.upload, tunnelEmitterSink(payload), window),
      ping: ping,
      clock: sources.clock,
      sampleGap: sampleGap,
    );
    if (sessionChanged()) return changed;

    return ServerSpeed.measured(
      download: download,
      uploadRounds: uploadRounds,
      idle: ResponseTimes(answered: idle, asked: _idleSamples),
      downloading: downloading,
      uploading: uploading,
    );
  } finally {
    try {
      await sources.withSession(
        server,
        (session) => dropTunnelEmitter(session: session, container: container),
      );
    } on AppFailure catch (failure) {
      // The next raise sweeps by the mark, so a leftover does not outlive it.
      _logger.failure('The emitter was not taken down', failure);
    }
  }
}

/// Times empty answers while [load] runs. Sequential, so a slow answer delays
/// the next one and connections do not stack onto the queue being measured.
Future<(T, ResponseTimes)> _underLoad<T>(
  Future<T> load, {
  required Uri ping,
  required ResponseClock clock,
  required Duration sampleGap,
}) async {
  final answered = <Duration>[];
  var asked = 0;
  var running = true;
  final done = load.whenComplete(() => running = false);
  do {
    asked++;
    if (await clock(ping) case final Duration time) answered.add(time);
    if (!running) break;
    await Future<void>.delayed(sampleGap);
  } while (running);
  return (await done, ResponseTimes(answered: answered, asked: asked));
}

/// Doubles from 512 KiB while the next round should fit what is left of
/// [window] and of the budget. The largest round counted whole is the rate,
/// since only the server's count proves arrival.
Future<List<PostedRound>> _uploadRounds(
  UploadRound round,
  Uri sink,
  Duration window,
) async {
  final clock = Stopwatch()..start();
  final rounds = <PostedRound>[];
  var posted = 0;
  for (
    var size = _firstUploadRound;
    posted + size <= _uploadBudget;
    size *= 2
  ) {
    final left = window - clock.elapsed;
    if (left <= Duration.zero) break;
    final elapsed = await round(sink, size, left);
    rounds.add((bytes: size, elapsed: elapsed));
    if (elapsed == null) break;
    posted += size;
    if (elapsed * 2 > window - clock.elapsed) break;
  }
  return rounds;
}

const Duration _responseTimeout = Duration(seconds: 3);

/// From the request to the response head, connection included: a router that
/// terminates the flow answers the handshake itself, and only the whole round
/// trip measures the same thing on every engine.
Future<Duration?> timeTunnelResponse(Uri url) async {
  final client = HttpClient()..connectionTimeout = _responseTimeout;
  final clock = Stopwatch()..start();
  try {
    final request = await client.getUrl(url);
    request.persistentConnection = false;
    final response = await request.close().timeout(_responseTimeout);
    final elapsed = clock.elapsed;
    await response.drain<void>();
    return response.statusCode == HttpStatus.ok ? elapsed : null;
  } on TimeoutException {
    return null;
  } on Object catch (error, stackTrace) {
    _logger.warning('A round trip to the emitter failed', error, stackTrace);
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<Duration?> postTunnelRound(Uri url, int bytes, Duration limit) async {
  final client = HttpClient()..connectionTimeout = _responseTimeout;
  try {
    return await _postRound(client, url, bytes).timeout(limit);
  } on TimeoutException {
    return null;
  } on Object catch (error, stackTrace) {
    _logger.warning('An upload round to the emitter failed', error, stackTrace);
    return null;
  } finally {
    client.close(force: true);
  }
}

const int _uploadChunk = 64 * 1024;

Future<Duration?> _postRound(HttpClient client, Uri url, int bytes) async {
  final request = await client.postUrl(url);
  request
    ..persistentConnection = false
    ..contentLength = bytes;
  // From the first byte, as the pull: the connection is timed separately.
  final clock = Stopwatch()..start();
  await request.addStream(_filler(bytes));
  final response = await request.close();
  final elapsed = clock.elapsed;
  final counted = (await response.transform(utf8.decoder).join()).trim();
  if (response.statusCode != HttpStatus.ok || int.tryParse(counted) != bytes) {
    _logger.warning(
      'The emitter counted $counted of $bytes bytes (${response.statusCode})',
    );
    return null;
  }
  return elapsed;
}

/// Random, as the pulled payload is: nothing on the path gets to shrink it.
Stream<List<int>> _filler(int bytes) async* {
  final random = Random();
  final chunk = Uint8List(_uploadChunk);
  for (var index = 0; index < chunk.length; index++) {
    chunk[index] = random.nextInt(256);
  }
  for (var left = bytes; left > 0; left -= chunk.length) {
    yield left >= chunk.length ? chunk : Uint8List.sublistView(chunk, 0, left);
  }
}

/// The first verdict about the address, as a flow to it would be routed.
Future<RouteDirection?> routeOfAddress(
  RouteExplainer explainer,
  String address,
) async {
  final target = routeTargetOf(address);
  if (target == null) return null;
  try {
    final explanation = await explainer.ask(target);
    return explanation?.verdicts.firstOrNull?.direction;
  } on AppFailure catch (failure) {
    _logger.failure('The engine was not asked about the emitter', failure);
    return null;
  }
}
