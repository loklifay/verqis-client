import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_pipe_owner.dart';
import 'package:verqis_client/data/desktop/service_socket.dart';
import 'package:flutter_test/flutter_test.dart';

/// A file ends the way a pipe whose far end is gone does.
void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('service_socket');
    addTearDown(() => directory.delete(recursive: true));
  });

  Future<ServiceSocket> socketOf(String content) async {
    final file = File('${directory.path}/lines');
    await file.writeAsString(content);
    final socket = LineServiceSocket.over(await file.open());
    addTearDown(socket.close);
    return socket;
  }

  Future<List<String>> linesOf(ServiceSocket socket) async {
    final lines = <String>[];
    for (
      var line = await socket.read();
      line != null;
      line = await socket.read()
    ) {
      lines.add(line);
    }
    return lines;
  }

  test('several lines in one chunk are handed out one at a time', () async {
    final socket = await socketOf('first\nsecond\nthird\n');

    expect(await linesOf(socket), <String>['first', 'second', 'third']);
  });

  test('a line longer than the chunk arrives whole', () async {
    final long = 'x' * 40000;
    final socket = await socketOf('$long\nafter\n');

    expect(await linesOf(socket), <String>[long, 'after']);
  });

  test('a buffer grown for a large answer is let go once it is read', () async {
    final long = 'x' * 1000000;
    final file = File('${directory.path}/lines');
    await file.writeAsString('$long\nfirst\nsecond\n');
    final socket = LineServiceSocket.over(await file.open());
    addTearDown(socket.close);

    expect(await linesOf(socket), <String>[long, 'first', 'second']);
    expect(socket.capacity, lessThan(long.length ~/ 4));
  });

  test('a large answer takes its buffer along before the next read', () async {
    final long = 'x' * 1000000;
    final file = File('${directory.path}/lines');
    await file.writeAsString('$long\n');
    final socket = LineServiceSocket.over(await file.open());
    addTearDown(socket.close);

    expect(await socket.read(), long);

    expect(socket.capacity, lessThan(long.length ~/ 4));
  });

  test(
    'the carriage return of a service on Windows is not part of the line',
    () async {
      final socket = await socketOf('first\r\nsecond\r\n');

      expect(await linesOf(socket), <String>['first', 'second']);
    },
  );

  test('a character split across chunks is not broken', () async {
    // The multi-byte character straddles the 8 KiB read boundary.
    final head = 'a' * 8191;
    final socket = await socketOf('$head€\nafter\n');

    expect(await linesOf(socket), <String>['$head€', 'after']);
  });

  test('a tail without a newline is not a line', () async {
    final socket = await socketOf('first\nunfinished');

    expect(await linesOf(socket), <String>['first']);
  });

  test('an empty line is a line', () async {
    final socket = await socketOf('\nfirst\n');

    expect(await linesOf(socket), <String>['', 'first']);
  });

  group('the guard on the pipe', () {
    test('an owner that is not the service is refused', () {
      for (final owner in <ServicePipeOwner>[
        ServicePipeOwner.unprivileged,
        ServicePipeOwner.unknown,
      ]) {
        expect(
          () => LineServiceSocket.refuseAnImpostor(owner, lenient: false),
          throwsA(const TunnelFailure(TunnelFailureReason.serviceImpostor)),
          reason: owner.name,
        );
      }
    }, skip: !Platform.isWindows);

    test('the same owner is only a warning where the build decides', () {
      expect(
        () => LineServiceSocket.refuseAnImpostor(ServicePipeOwner.unprivileged),
        returnsNormally,
      );
    }, skip: !Platform.isWindows);

    test('the service itself and an absent pipe pass the guard', () {
      for (final owner in <ServicePipeOwner>[
        ServicePipeOwner.privileged,
        ServicePipeOwner.absent,
        ServicePipeOwner.busy,
      ]) {
        expect(
          () => LineServiceSocket.refuseAnImpostor(owner, lenient: false),
          returnsNormally,
          reason: owner.name,
        );
      }
    }, skip: !Platform.isWindows);
  });
}
