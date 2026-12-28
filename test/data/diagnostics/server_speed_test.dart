import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/diagnostics/server_speed.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/tunnel_download.dart';
import 'package:verqis_client/data/install/tunnel_emitter.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';

import '../ssh/closed_key_fixture.dart';
import '../ssh/fake_ssh_session.dart';

const ServerCredentials _credentials = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

Server _server({ServerCredentials? credentials = _credentials}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: const [],
  defaultContainerName: '',
  credentials: credentials,
);

FakeSshSession _session() => FakeSshSession()
  ..containerFiles[containerPathsOf(DockerContainer.awg).config] =
      '[Interface]\nAddress = 10.8.1.1/24\n';

/// Holds the pull open until the test lets it go, so answers under load have
/// time to be taken.
final class _HeldDownloader implements TunnelDownloader {
  final Completer<SpeedSample?> release = Completer<SpeedSample?>();
  final List<Uri> pulled = <Uri>[];

  @override
  Future<SpeedSample?> pull(Uri url, {required Duration limit}) {
    pulled.add(url);
    return release.future;
  }
}

/// A measurement with these medians in milliseconds, null for no answers.
ServerSpeed _speed({
  int? idle = 30,
  int? downloading = 30,
  int? uploading = 30,
}) {
  ResponseTimes times(int? median) => ResponseTimes(
    answered: [if (median != null) Duration(milliseconds: median)],
    asked: 1,
  );
  return ServerSpeed.measured(
    download: null,
    uploadRounds: const [],
    idle: times(idle),
    downloading: times(downloading),
    uploading: times(uploading),
  );
}

/// 50 Mbit/s for every round.
Duration? _fiftyMegabits(int bytes) => Duration(microseconds: bytes * 8 ~/ 50);

void main() {
  late FakeSshSession session;
  late _HeldDownloader downloader;
  late List<Uri> timed;
  late List<Duration?> answers;
  late RouteDirection? direction;
  late List<ServerSpeedPhase> phases;
  late List<({Uri url, int bytes})> posted;
  late bool moved;

  setUp(() {
    session = _session();
    downloader = _HeldDownloader();
    timed = [];
    answers = [];
    direction = RouteDirection.tunnel;
    phases = [];
    posted = [];
    moved = false;
  });

  /// Answers 20 ms until the pull starts, then [loadedAnswer], releasing the
  /// pull after three answers under load, then [uploadAnswer] while posting.
  Future<ServerSpeed> measure({
    Server? server,
    DockerContainer container = DockerContainer.awg,
    Duration? idleAnswer = const Duration(milliseconds: 20),
    Duration? loadedAnswer = const Duration(milliseconds: 40),
    Duration? uploadAnswer = const Duration(milliseconds: 60),
    SpeedSample? sample = const (
      bytes: 12500000,
      elapsed: Duration(seconds: 1),
    ),
    Duration? Function(int bytes) round = _fiftyMegabits,
    Duration window = const Duration(seconds: 10),
  }) => measureServerSpeed(
    server: server ?? _server(),
    container: container,
    sampleGap: Duration.zero,
    window: window,
    onPhase: phases.add,
    sessionChanged: () => moved,
    sources: ServerSpeedSources(
      withSession: <T>(server, action) => action(session),
      downloader: downloader,
      upload: (url, bytes, limit) async {
        posted.add((url: url, bytes: bytes));
        return round(bytes);
      },
      route: (address) async => direction,
      clock: (url) async {
        timed.add(url);
        if (phases.last == ServerSpeedPhase.upload) return uploadAnswer;
        if (downloader.pulled.isEmpty) {
          answers.add(idleAnswer);
          return idleAnswer;
        }
        answers.add(loadedAnswer);
        if (answers.length - 5 >= 3 && !downloader.release.isCompleted) {
          downloader.release.complete(sample);
        }
        return loadedAnswer;
      },
    ),
  );

  group('measuring', () {
    test(
      'pulls the payload and times empty answers at rest and under load',
      () async {
        final speed = await measure();

        expect(speed.refusal, isNull);
        expect(downloader.pulled.single.path, '/payload.bin');
        expect(timed.map((url) => url.path).toSet(), {'/ping'});
        expect(timed.first.host, '10.8.1.1');
        expect(speed.download?.megabitsPerSecond, 100);
        expect(speed.idle?.answered, hasLength(5));
        expect(speed.idle?.median, const Duration(milliseconds: 20));
        expect(speed.downloading?.answered, hasLength(greaterThanOrEqualTo(3)));
        expect(speed.downloading?.median, const Duration(milliseconds: 40));
        expect(phases, [
          ServerSpeedPhase.preparing,
          ServerSpeedPhase.idle,
          ServerSpeedPhase.download,
          ServerSpeedPhase.upload,
        ]);
      },
    );

    test('posts to the sink of the same emitter after the pull', () async {
      final speed = await measure();

      expect(posted.map((round) => round.url.path).toSet(), {'/sink'});
      expect(posted.first.url.host, '10.8.1.1');
      expect(speed.upload?.megabitsPerSecond, closeTo(50, 0.01));
      expect(speed.uploading?.median, const Duration(milliseconds: 60));
    });

    test(
      'doubles the rounds within the payload and takes the largest',
      () async {
        final speed = await measure(
          round: (bytes) => const Duration(milliseconds: 1),
        );

        expect(posted.first.bytes, 512 * 1024);
        expect(posted.last.bytes, 32 * 1024 * 1024);
        expect(
          posted.fold<int>(0, (sum, round) => sum + round.bytes),
          lessThanOrEqualTo(tunnelEmitterMegabytes * 1024 * 1024),
        );
        expect(speed.upload?.bytes, 32 * 1024 * 1024);
      },
    );

    test('a round that would not fit what is left is not started', () async {
      await measure(
        window: const Duration(seconds: 1),
        round: (bytes) => const Duration(milliseconds: 600),
      );

      expect(posted, hasLength(1));
    });

    test('a round the server did not count whole ends the upload', () async {
      final speed = await measure(
        round: (bytes) => bytes > 1024 * 1024 ? null : _fiftyMegabits(bytes),
      );

      expect(posted, hasLength(3));
      expect(speed.upload?.bytes, 1024 * 1024);
      expect(speed.uploadRounds.map((round) => round.elapsed != null), [
        true,
        true,
        false,
      ]);
    });

    test('no round counted keeps the rest of the measurement', () async {
      final speed = await measure(round: (bytes) => null);

      expect(speed.refusal, isNull);
      expect(speed.upload, isNull);
      expect(speed.download?.megabitsPerSecond, 100);
    });

    test('takes the emitter down afterwards', () async {
      await measure();

      final start = session.commands.lastIndexWhere(
        (command) => command.contains('nc -lk'),
      );
      final drop = session.commands.lastIndexWhere(
        (command) => command.contains('pkill -f'),
      );
      expect(drop, greaterThan(start));
    });

    test('an emitter that never answers is a server that did not', () async {
      final speed = await measure(idleAnswer: null);

      expect(speed.refusal, ServerSpeedRefusal.unanswered);
      expect(downloader.pulled, isEmpty);
    });

    test(
      'a pull that brought back too little keeps the answer times',
      () async {
        final speed = await measure(sample: null);

        expect(speed.refusal, isNull);
        expect(speed.download, isNull);
        expect(speed.idle?.median, const Duration(milliseconds: 20));
      },
    );
  });

  group('refusing', () {
    test('a container without the emitter is not dialled', () async {
      final speed = await measure(container: DockerContainer.xray);

      expect(speed.refusal, ServerSpeedRefusal.notOwnServer);
      expect(session.commands, isEmpty);
    });

    test('a server without credentials is not dialled', () async {
      final speed = await measure(server: _server(credentials: null));

      expect(speed.refusal, ServerSpeedRefusal.notOwnServer);
      expect(session.commands, isEmpty);
    });

    test('a key closed by its passphrase is not dialled', () async {
      final speed = await measure(
        server: _server(
          credentials: _credentials.copyWith(secretData: closedKey),
        ),
      );

      expect(speed.refusal, ServerSpeedRefusal.noAccess);
      expect(session.commands, isEmpty);
    });

    test('an emitter that did not come up is said so', () async {
      session.answer('pgrep', exitCode: 1);

      final speed = await measure();

      expect(speed.refusal, ServerSpeedRefusal.noEmitter);
      expect(timed, isEmpty);
    });

    /// The local network bypass covers `10.0.0.0/8`, where the tunnel address
    /// lives: the pull would go to the local network instead.
    test('a tunnel address the rules send past is not pulled from', () async {
      direction = RouteDirection.bypass;

      final speed = await measure();

      expect(speed.refusal, ServerSpeedRefusal.routedPast);
      expect(timed, isEmpty);
      expect(session.commands.last, contains('rm -rf'));
    });

    test('a session that moved during the pull posts nothing and reports no '
        'speed', () async {
      unawaited(downloader.release.future.then((_) => moved = true));

      final speed = await measure();

      expect(speed.refusal, ServerSpeedRefusal.sessionChanged);
      expect(posted, isEmpty);
      expect(phases, isNot(contains(ServerSpeedPhase.upload)));
      expect(session.commands.last, contains('rm -rf'));
    });

    test('an engine that cannot say is taken as through', () async {
      direction = null;

      expect((await measure()).refusal, isNull);
    });
  });

  group('answer times', () {
    test('the median of an even count is the mean of the middle two', () {
      const times = ResponseTimes(
        answered: [
          Duration(milliseconds: 40),
          Duration(milliseconds: 10),
          Duration(milliseconds: 30),
          Duration(milliseconds: 20),
        ],
        asked: 5,
      );

      expect(times.median, const Duration(milliseconds: 25));
      expect(times.lost, 1);
    });

    test('jitter is the mean step between neighbours', () {
      const times = ResponseTimes(
        answered: [
          Duration(milliseconds: 10),
          Duration(milliseconds: 30),
          Duration(milliseconds: 20),
        ],
        asked: 3,
      );

      expect(times.jitter, const Duration(milliseconds: 15));
    });

    test('nothing answered has no median and no jitter', () {
      const times = ResponseTimes(answered: [], asked: 4);

      expect(times.median, isNull);
      expect(times.jitter, isNull);
    });

    test('answers slowed by a hundred milliseconds under load are bloat', () {
      expect(_speed(downloading: 129).underLoad, AnswersUnderLoad.held);
      expect(_speed(downloading: 130).underLoad, AnswersUnderLoad.slowed);
      expect(_speed(uploading: 130).underLoad, AnswersUnderLoad.slowed);
    });

    test('answers hold under load only once both directions were timed', () {
      for (final unmeasured in [
        _speed(idle: null),
        _speed(downloading: null),
        _speed(uploading: null),
        _speed(downloading: null, uploading: null),
      ]) {
        expect(unmeasured.underLoad, AnswersUnderLoad.unknown);
      }
      expect(
        _speed(downloading: null, uploading: 130).underLoad,
        AnswersUnderLoad.slowed,
        reason: 'one direction is enough to tell a slowdown',
      );
    });

    test('each direction is set against the answers at rest', () {
      final speed = _speed(downloading: 42, uploading: null);

      expect(
        speed.riseUnder(speed.downloading),
        const Duration(milliseconds: 12),
      );
      expect(speed.riseUnder(speed.uploading), isNull);
    });
  });

  group('an upload round', () {
    late HttpServer sink;
    late String Function(int read) answer;
    late bool silent;

    setUp(() async {
      answer = (read) => '$read';
      silent = false;
      sink = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      sink.listen((request) async {
        var read = 0;
        await for (final chunk in request) {
          read += chunk.length;
        }
        if (silent) return;
        request.response.write(answer(read));
        await request.response.close();
      });
    });

    tearDown(() => sink.close(force: true));

    Uri url() => Uri.parse('http://127.0.0.1:${sink.port}/sink');

    test('is timed when the server counted every byte', () async {
      final elapsed = await postTunnelRound(
        url(),
        300 * 1024,
        const Duration(seconds: 5),
      );

      expect(elapsed, isNotNull);
    });

    /// What left the socket is not what arrived: only the count proves it.
    test('a count short of what was posted is no round', () async {
      answer = (read) => '${read - 1}';

      expect(
        await postTunnelRound(url(), 300 * 1024, const Duration(seconds: 5)),
        isNull,
      );
    });

    test('a server that never answers is no round', () async {
      silent = true;

      expect(
        await postTunnelRound(
          url(),
          64 * 1024,
          const Duration(milliseconds: 300),
        ),
        isNull,
      );
    });
  });

  group('the snapshot section', () {
    final startedAt = DateTime.utc(2026, 10, 24, 12);

    test('names a refusal', () {
      final run = ServerSpeedRun(
        startedAt: startedAt,
        result: const ServerSpeed.refused(ServerSpeedRefusal.routedPast),
      );

      expect(run.lines.last, contains('leaves the tunnel'));
    });

    test('carries both speeds and every answer time', () {
      final run = ServerSpeedRun(
        startedAt: startedAt,
        result: const ServerSpeed.measured(
          download: (bytes: 12500000, elapsed: Duration(seconds: 1)),
          uploadRounds: [],
          idle: ResponseTimes(answered: [Duration(milliseconds: 20)], asked: 5),
          downloading: ResponseTimes(answered: [], asked: 3),
          uploading: ResponseTimes(
            answered: [Duration(milliseconds: 90)],
            asked: 2,
          ),
        ),
      );

      expect(run.text, contains('100.0 Mbit/s'));
      expect(run.text, contains('not even the first round'));
      expect(run.text, contains('median 20 ms'));
      expect(run.text, contains('1 of 5 answered'));
      expect(run.text, contains('0 of 3 answered'));
      expect(run.text, contains('1 of 2 answered'));
      expect(run.text, isNot(contains('Upload rounds')));
    });

    test('lists every upload round, the uncounted one too', () {
      final run = ServerSpeedRun(
        startedAt: startedAt,
        result: const ServerSpeed.measured(
          download: null,
          uploadRounds: [
            (bytes: 512 * 1024, elapsed: Duration(milliseconds: 100)),
            (bytes: 1024 * 1024, elapsed: Duration(milliseconds: 160)),
            (bytes: 2 * 1024 * 1024, elapsed: null),
          ],
          idle: ResponseTimes(answered: [], asked: 5),
          downloading: ResponseTimes(answered: [], asked: 1),
          uploading: ResponseTimes(answered: [], asked: 1),
        ),
      );

      expect(
        run.text,
        contains(
          'Upload rounds   0.5 MiB at 41.9 Mbit/s, 1 MiB at 52.4 Mbit/s, '
          '2 MiB not counted',
        ),
      );
      expect(run.text, contains('Upload          52.4 Mbit/s'));
    });
  });
}
